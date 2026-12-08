import Foundation
import Testing
@testable import SymboardCore

/// 성능 점검 3차에서 바꾼 길이 예전과 같은 결과를 내는지.
@Suite struct PerfDeepDiveTests {
    /// 예전 구현: 조각마다 Foundation 으로 "\n\n\n" 을 "\n\n" 으로.
    static func oldSqueeze(_ s: String) -> String { s.replacingOccurrences(of: "\n\n\n", with: "\n\n") }

    @Test func squeezeMatchesOldReplacingOccurrences() {
        var rng = SystemRandomNumberGenerator()
        let alphabet: [UInt8] = [0x0A, 0x0A, 0x0A, 0x61, 0x20, 0xEA, 0xB0, 0x80]
        for _ in 0..<500 {
            let n = Int.random(in: 0..<40, using: &rng)
            var bytes = (0..<n).map { _ in alphabet.randomElement(using: &rng)! }
            // 깨진 UTF-8 이 섞이지 않게 한글 바이트는 묶어서 넣는다.
            bytes = bytes.filter { $0 < 0x80 }
            if Bool.random(using: &rng) { bytes += [0xEA, 0xB0, 0x80] + Array(repeating: 0x0A, count: Int.random(in: 0..<8, using: &rng)) }
            let s = String(decoding: bytes, as: UTF8.self)
            let new = String(decoding: ANSIStripper.squeezeNewlines(ArraySlice(bytes)), as: UTF8.self)
            #expect(new == Self.oldSqueeze(s), "input \(bytes)")
        }
    }

    @Test func stripperKeepsSplitUTF8AcrossChunks() {
        var st = ANSIStripper()
        let ga: [UInt8] = [0xEA, 0xB0, 0x80]
        let a = st.feed(ArraySlice([0x61] + ga.prefix(2)))
        let b = st.feed(ArraySlice(Array(ga.suffix(1)) + [0x0D, 0x0A, 0x0D, 0x0A, 0x62]))
        #expect(a == "a")
        // \r\n\r\n → 줄바꿈 4개 → 예전 규칙대로 3개.
        #expect(b == "가\n\n\nb")
    }

    @Test func mergingOutputJoinsOnlyAdjacentSameConsole() {
        let a = UUID(), b = UUID()
        let frames = [
            AgentdFrame(.output, id: a, payload: Data("1".utf8)),
            AgentdFrame(.output, id: a, payload: Data("2".utf8)),
            AgentdFrame(.output, id: b, payload: Data("x".utf8)),
            AgentdFrame(.output, id: a, payload: Data("3".utf8)),
            AgentdFrame(.exit, id: a),
            AgentdFrame(.output, id: a, payload: Data("4".utf8)),
        ]
        let out = AgentdFrame.mergingOutput(frames)
        #expect(out.map(\.rawKind) == [67, 67, 67, 68, 67])
        #expect(out.map { String(decoding: $0.payload, as: UTF8.self) } == ["12", "x", "3", "", "4"])
        #expect(out.map(\.id) == [a, b, a, a, a])
    }

    @Test func chatTailFirstReadLimitSkipsOldLinesAndPartialLine() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("chattail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let path = dir.appendingPathComponent("s.jsonl").path
        func line(_ t: String) -> String {
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"\#(t)"}]}}"# + "\n"
        }
        let old = String(repeating: line("old https://old.example"), count: 200)
        try (old + line("new https://new.example")).write(toFile: path, atomically: true, encoding: .utf8)
        var tail = ChatTail(path: path, firstReadLimit: 300)
        let first = tail.readNew()
        #expect(first.last?.text == "new https://new.example")
        #expect(first.count <= 4)
        // 그 뒤로는 새로 붙은 줄만.
        let h = try FileHandle(forWritingTo: URL(fileURLWithPath: path))
        h.seekToEndOfFile(); h.write(Data(line("later").utf8)); try h.close()
        #expect(tail.readNew().map(\.text) == ["later"])
        // 제한이 없으면 예전처럼 전부.
        var full = ChatTail(path: path)
        #expect(full.readNew().count == 202)
    }

    @Test func usageCacheSavesOncePerInterval() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let cache = UsageFileCache()
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        func touch(_ size: Int) {
            _ = cache.records(path: "/a", stamp: .init(modified: t0, size: size)) { _ in [UsageRecord(day: "d", agent: .claude, counts: TokenCounts(input: size))] }
        }
        touch(1)
        #expect(try cache.saveIfDue(to: url, every: 3600, now: t0))
        touch(2)
        #expect(try !cache.saveIfDue(to: url, every: 3600, now: t0.addingTimeInterval(300)))
        #expect(cache.dirty)
        #expect(try cache.saveIfDue(to: url, every: 3600, now: t0.addingTimeInterval(3600)))
        // 바뀐 것이 없으면 시간이 지나도 쓰지 않는다.
        #expect(try !cache.saveIfDue(to: url, every: 3600, now: t0.addingTimeInterval(9000)))
    }

    @Test func resolveSkipsScreenJudgmentWhenNotNeeded() {
        var t = StatusTracker(usesHooks: false)
        var asked = 0
        // 끝난 콘솔은 화면을 보지 않는다.
        t.noteExit()
        _ = t.resolve(now: Date()) { asked += 1; return true }
        #expect(asked == 0)
        var live = StatusTracker(usesHooks: false)
        let st = live.resolve(now: Date()) { asked += 1; return true }
        #expect(asked == 1)
        #expect(st == .waiting)
    }
}
