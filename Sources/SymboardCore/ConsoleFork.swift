import Foundation

/// 대화 갈래: claude 콘솔 A 의 대화를 복사해 옆에 A-1 콘솔을 연다.
/// A 에서 고른 글이 있으면 그 부분을 묻는 첫 질문을 바로 보낸다.
public enum ConsoleFork {
    /// 고른 글이 이보다 길면 자른다(첫 질문이 화면을 덮지 않게).
    public static let quoteLimit = 4000

    /// 원본 이름 뒤에 -1, -2… 를 붙인 아직 안 쓴 이름. 대소문자는 가리지 않는다.
    public static func childName(parent: String, used: Set<String>) -> String {
        let taken = Set(used.map { $0.lowercased() })
        var i = 1
        while taken.contains("\(parent)-\(i)".lowercased()) { i += 1 }
        return "\(parent)-\(i)"
    }

    /// 터미널에서 고른 글을 다듬는다. 줄 끝 공백, 앞뒤 빈 줄, claude 답 머리의 점(⏺)과 공통 들여쓰기를 걷어 낸다.
    /// 남는 글이 없으면 nil.
    public static func cleanQuote(_ raw: String, limit: Int = quoteLimit) -> String? {
        var lines = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
            .map { line -> String in
                var l = line
                while let last = l.last, last == " " || last == "\t" || last == "\u{a0}" { l.removeLast() }
                return l
            }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        while lines.last?.isEmpty == true { lines.removeLast() }
        guard !lines.isEmpty else { return nil }
        if let first = lines.first, let r = first.range(of: #"^\s*⏺\s?"#, options: .regularExpression) {
            lines[0] = String(repeating: " ", count: first.distance(from: first.startIndex, to: r.upperBound)) + first[r.upperBound...]
        }
        let indent = lines.filter { !$0.isEmpty }.map { $0.prefix { $0 == " " }.count }.min() ?? 0
        lines = lines.map { $0.isEmpty ? $0 : String($0.dropFirst(indent)) }
        var text = lines.joined(separator: "\n")
        if text.count > limit { text = String(text.prefix(limit)) + "…" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    /// 갈래 콘솔에 보낼 첫 질문. 에이전트에게 보내는 글이라 영어로 두고(10차-3), 답은 지금까지 쓴 말로 하게 한다.
    public static func prompt(quote: String) -> String {
        let quoted = quote.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> \($0)" }.joined(separator: "\n")
        return "About this part of your earlier reply:\n\n\(quoted)\n\n"
            + "Explain this part in more detail. Reply in the language we have been using."
    }
}
