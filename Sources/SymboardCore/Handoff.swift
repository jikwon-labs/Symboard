import Foundation

/// 넘겨주기: 보내는 노드의 CLI 에게 요약을 부탁하고, 그 답을 받는 노드에 넣는다.
public enum Handoff {
    public static let begin = "HANDOFF-BEGIN"
    public static let end = "HANDOFF-END"

    /// 보내는 노드에 넣을 요청문. 한 줄이라 붙여넣기 없이 바로 들어간다.
    public static func request(note: String) -> String {
        var s = "Summarize your work in this session so another agent can continue it: goal, what is done, what is left, key files, and any gotchas. "
        s += "Do not run tools or change files for this. Put the summary between a line with \(begin) and a line with \(end)."
        if !note.isEmpty { s += " Also note: \(note)" }
        return s
    }

    /// 받는 노드에 넣을 문장.
    public static func message(from source: String, summary: String) -> String {
        "Handoff from \"\(source)\". Continue from this summary:\n\n\(summary)"
    }

    /// 표시 사이 내용. 요청문이 다시 찍힌 것과 헷갈리지 않게 마지막 BEGIN 뒤의 END 까지를 쓴다.
    /// BEGIN 은 그 줄에 다른 글이 뒤따르지 않는 것만 본다. 요청문 메아리("… a line with HANDOFF-BEGIN and a line with …")는
    /// 같은 줄에 글이 이어져, 답에 표시가 없을 때 요청문 조각("and a line with")을 요약으로 넘기던 것을 막는다.
    public static func extractMarked(_ text: String) -> String? {
        var searchEnd = text.endIndex
        var found: Range<String.Index>?
        while let b = text.range(of: begin, options: .backwards, range: text.startIndex..<searchEnd) {
            let lineEnd = text[b.upperBound...].firstIndex(of: "\n") ?? text.endIndex
            if text[b.upperBound..<lineEnd].allSatisfy({ $0.isWhitespace }) { found = b; break }
            searchEnd = b.lowerBound
        }
        guard let b = found else { return nil }
        let rest = text[b.upperBound...]
        guard let e = rest.range(of: end) else { return nil }
        let body = rest[..<e.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }

    /// claude 대화 기록(jsonl)에서 마지막 사용자 입력 뒤 assistant 글을 이어 붙인다.
    public static func claudeLastReply(jsonl: String) -> String? {
        // 끝에서부터 사람이 친 마지막 user 줄까지만 본다(앞에서부터 모든 줄을 JSON 으로 풀면 큰 기록에서 1초 넘게 걸렸다).
        var parts: [String] = []
        for line in jsonl.split(separator: "\n").reversed() {
            // JSON 으로 풀기 전에 글자로 거른다. 공백 없는 꼴과 있는 꼴 둘 다.
            guard line.contains("\"user\"") || line.contains("\"assistant\"") else { continue }
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let type = obj["type"] as? String, let msg = obj["message"] as? [String: Any] else { continue }
            if type == "user" {
                // 도구 결과도 user 로 들어오므로 사람이 친 글일 때만 차례의 시작으로 본다.
                if msg["content"] is String { break }
                if let blocks = msg["content"] as? [[String: Any]], blocks.contains(where: { $0["type"] as? String == "text" }) { break }
            } else if type == "assistant", let blocks = msg["content"] as? [[String: Any]] {
                let texts = blocks.compactMap { b -> String? in
                    guard b["type"] as? String == "text", let t = b["text"] as? String, !t.isEmpty else { return nil }
                    return t
                }
                parts.insert(contentsOf: texts, at: 0)
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
    }

    /// 사람이 친 글로 보지 않는 것: `<…>` 로 시작하는 꼬리표(명령·환경 정보·시스템 안내), AGENTS.md 안내, 보드가 넣은 알림 줄.
    static func isTypedPrompt(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return !t.isEmpty && !t.hasPrefix("<") && !t.hasPrefix("# AGENTS.md") && !t.hasPrefix(WorkerReport.tag)
    }

    /// claude 대화 기록(jsonl)에서 사람이 마지막으로 친 글(그 콘솔이 받은 일). 끝 알림에 무슨 일이 끝났는지 적을 때 쓴다.
    public static func claudeLastPrompt(jsonl: String) -> String? {
        for line in jsonl.split(separator: "\n").reversed() {
            guard line.contains("\"user\"") else { continue }
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  obj["type"] as? String == "user", obj["isMeta"] as? Bool != true,
                  let msg = obj["message"] as? [String: Any] else { continue }
            if let text = msg["content"] as? String {
                if isTypedPrompt(text) { return text }
            } else if let blocks = msg["content"] as? [[String: Any]] {
                // 도구 결과(tool_result)는 글 블록이 없어 건너뛴다.
                let texts = blocks.compactMap { b -> String? in b["type"] as? String == "text" ? b["text"] as? String : nil }
                if let t = texts.first(where: isTypedPrompt) { return t }
            }
        }
        return nil
    }

    /// codex 세션 기록(jsonl)에서 사람이 마지막으로 친 글. 환경 정보·AGENTS.md 도 user 로 들어오므로 거른다.
    public static func codexLastPrompt(jsonl: String) -> String? {
        for line in jsonl.split(separator: "\n").reversed() {
            guard line.contains("\"user\"") else { continue }
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  obj["type"] as? String == "response_item",
                  let p = obj["payload"] as? [String: Any], p["type"] as? String == "message",
                  p["role"] as? String == "user", let blocks = p["content"] as? [[String: Any]] else { continue }
            let text = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
            if isTypedPrompt(text) { return text }
        }
        return nil
    }

    /// codex 세션 기록(jsonl)에서 마지막 assistant 글.
    public static func codexLastReply(jsonl: String) -> String? {
        // 끝에서부터 처음 만나는 assistant 글.
        for line in jsonl.split(separator: "\n").reversed() {
            guard line.contains("assistant") else { continue }
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  obj["type"] as? String == "response_item",
                  let p = obj["payload"] as? [String: Any], p["type"] as? String == "message",
                  p["role"] as? String == "assistant", let blocks = p["content"] as? [[String: Any]] else { continue }
            let text = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
            if !text.isEmpty { return text }
        }
        return nil
    }
}
