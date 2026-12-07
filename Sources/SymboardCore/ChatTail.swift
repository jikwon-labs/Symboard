import Foundation

/// claude 세션 기록 파일 하나를 끝에서부터 따라 읽는다. 읽은 자리를 기억하고, 덜 쓴 마지막 줄은 다음에 잇는다.
public struct ChatTail: Sendable {
    public let path: String
    public var offset: UInt64 = 0
    var carry = Data()
    /// 처음 읽을 때 끝에서 이만큼만 읽는다(nil 이면 처음부터 전부). 긴 세션 기록은 수백 MB 라
    /// 통째로 읽고 JSON 으로 풀면 콘솔 하나에 1초 넘게 걸렸다.
    public let firstReadLimit: UInt64?
    /// 지금까지의 대화(마지막 ShareLink.chatHistoryLimit 줄).
    public var entries: [ShareLink.ChatEntry] = []

    public init(path: String, firstReadLimit: UInt64? = nil) {
        self.path = path
        self.firstReadLimit = firstReadLimit
    }

    /// 새로 붙은 줄을 읽어 대화 줄로 돌려준다. 파일이 줄었으면(새로 씀) 처음부터.
    public mutating func readNew() -> [ShareLink.ChatEntry] {
        guard let h = FileHandle(forReadingAtPath: path) else { return [] }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        if size < offset { offset = 0; carry = Data(); entries = [] }
        guard size > offset else { return [] }
        // 처음 읽기를 끝 부분으로 줄였으면, 잘린 첫 줄은 버린다.
        var dropFirstLine = false
        if offset == 0, let limit = firstReadLimit, size > limit {
            offset = size - limit
            dropFirstLine = true
        }
        try? h.seek(toOffset: offset)
        guard let data = try? h.readToEnd() else { return [] }
        offset += UInt64(data.count)
        var buf = carry + data
        if dropFirstLine {
            guard let nl = buf.firstIndex(of: 0x0A) else { carry = Data(); return [] }
            buf = buf[(nl + 1)...]
        }
        guard let lastNL = buf.lastIndex(of: 0x0A) else { carry = buf; return [] }
        carry = buf[(lastNL + 1)...]
        buf = buf[..<lastNL]
        let text = String(decoding: buf, as: UTF8.self)
        let fresh = ShareLink.chatEntries(fromJSONL: text.split(separator: "\n"))
        entries.append(contentsOf: fresh)
        if entries.count > ShareLink.chatHistoryLimit { entries.removeFirst(entries.count - ShareLink.chatHistoryLimit) }
        return fresh
    }
}
