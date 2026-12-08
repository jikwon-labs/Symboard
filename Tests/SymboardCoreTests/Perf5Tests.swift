import Foundation
import Testing
@testable import SymboardCore

/// 성능 점검 5차: 사용량 기록의 같은 세션·모델 문자열을 같이 쓴다.
@Suite struct UsageCompactTests {
    func rec(_ session: String?, _ model: String?, _ key: String) -> UsageRecord {
        UsageRecord(day: "2026-12-07", agent: .claude, counts: TokenCounts(input: 1, output: 2, cacheRead: 3, cacheWrite: 4),
                    time: Date(timeIntervalSince1970: 5), model: model, session: session, key: key)
    }

    @Test func compactKeepsContentAndOrder() {
        // 끼워 넣기로 만든 문자열이라 같은 값도 기록마다 저장소가 따로다.
        let recs = (0..<50).map { i in rec("99c9d2a1-632b-4ba1-b8c6-2fa2f726\(i % 2)", i % 3 == 0 ? nil : "claude-opus-\(5)-5-long-model", "k\(i)") }
        let out = UsageFileCache.compact(recs)
        #expect(out == recs)
        #expect(UsageFileCache.compact([]).isEmpty)
    }

    @Test func cacheStoresCompactedRecordsAndSurvivesSaveLoad() throws {
        let cache = UsageFileCache()
        let st = UsageFileCache.Stamp(modified: Date(timeIntervalSince1970: 1000), size: 10)
        let recs = (0..<20).map { rec("session-0123456789-abcdefghij-\(0)", "model-name-longer-than-15", "key\($0)") }
        let r = cache.records(path: "/a", stamp: st) { _ in recs }
        #expect(r == recs)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("perf5-usage-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try cache.save(to: url)
        let loaded = UsageFileCache()
        loaded.load(from: url)
        var reads = 0
        let again = loaded.records(path: "/a", stamp: st) { _ in reads += 1; return [] }
        #expect(reads == 0)
        #expect(again == recs)
    }
}
