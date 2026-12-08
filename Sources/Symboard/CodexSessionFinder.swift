import Foundation
import SymboardCore

/// codex 는 세션 id 를 미리 정할 수 없어서, 실행 뒤 생긴 세션 파일을 찾아 노드에 기록한다.
@MainActor
enum CodexSessionFinder {
    private static var claimed: Set<String> = []
    private static var timers: [UUID: Timer] = [:]

    /// taken: 다른 콘솔이 이미 쓰는 세션 id(저장된 값). 앱을 다시 켜면 claimed 가 비어, 같은 폴더의 새 codex 콘솔이
    /// 이어 하던 다른 콘솔의 세션을 가져가던 것을 막는다.
    static func watch(for nodeID: UUID, cwd: String, startedAfter: Date, configDir: String?,
                      taken: @escaping () -> Set<String> = { [] }, found: @escaping (String) -> Void) {
        timers[nodeID]?.invalidate()
        let root = CodexSessions.sessionsRoot(configDir: configDir)
        let deadline = Date().addingTimeInterval(30 * 60)
        let timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { t in
            MainActor.assumeIsolated {
                if Date() > deadline { t.invalidate(); timers[nodeID] = nil; return }
                if let meta = CodexSessions.findSession(root: root, cwd: cwd, startedAfter: startedAfter, excluded: claimed.union(taken())) {
                    claimed.insert(meta.id)
                    t.invalidate(); timers[nodeID] = nil
                    found(meta.id)
                }
            }
        }
        timers[nodeID] = timer
    }
}
