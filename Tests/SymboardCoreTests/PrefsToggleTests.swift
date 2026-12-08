import Foundation
import Testing
@testable import SymboardCore

/// 시험마다 새 빈 설정 폴더(처음 저장할 때 Prefs 가 만든다).
func tempPrefs() -> Prefs { Prefs(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) }

/// 켜고 끄는 설정: 기본값, 바꾸기, 기본값으로 돌리면 prefs.json 에 아무것도 남지 않는지.
struct PrefsToggleTests {
    @Test func togglesDefaultFlipAndClear() throws {
        let toggles: [(name: String, on: Bool, get: (Prefs) -> Bool, set: (Bool, Prefs) -> Void)] = [
            ("keepConsoles", true, KeepConsolesPrefs.enabled, KeepConsolesPrefs.setEnabled),
            ("boardTools", true, BoardTools.enabled, BoardTools.setEnabled),
            ("leadDelegates", true, BoardTools.leadDelegates, BoardTools.setLeadDelegates),
            ("reportToLead", true, WorkerReport.enabled, WorkerReport.setEnabled),
            ("confirmQuit", true, UIPrefs.confirmQuit, UIPrefs.setConfirmQuit),
            ("askResume", false, UIPrefs.askResume, UIPrefs.setAskResume),
        ]
        for t in toggles {
            let p = tempPrefs()
            #expect(t.get(p) == t.on, "\(t.name)")
            t.set(!t.on, p)
            #expect(t.get(p) == !t.on, "\(t.name)")
            t.set(t.on, p)
            #expect(t.get(p) == t.on, "\(t.name)")
            let saved = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: p.url))
            #expect(saved.isEmpty, "\(t.name)")
        }
    }
}
