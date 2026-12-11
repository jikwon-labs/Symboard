import Foundation
import Testing
@testable import SymboardCore

/// 대화 갈래: A 의 대화를 복사해 A-1 을 띄우는 명령, 이름, 첫 질문.
struct ConsoleForkTests {
    let node = UUID()
    let parentSID = "11111111-1111-4111-8111-111111111111"
    let childSID = "22222222-2222-4222-8222-222222222222"

    func plan(_ spec: TerminalSpec, exists: Bool, source: Bool) -> LaunchPlan {
        LaunchPlanner.plan(for: spec, nodeID: node, statusFile: "/s", profile: nil, claudeSessionExists: exists,
                           forkSourceExists: source, defaultShell: "/bin/zsh")
    }

    func forkSpec(launched: Bool) -> TerminalSpec {
        var s = TerminalSpec(agent: .claude, extraArgs: ["--permission-mode", "plan"], cwd: "/tmp", sessionID: childSID, hasLaunched: launched)
        s.forkFrom = parentSID
        return s
    }

    @Test func firstLaunchCopiesParentConversationUnderOwnID() {
        let p = plan(forkSpec(launched: false), exists: false, source: true)
        let c = p.command
        #expect(Array(c.prefix(6)) == ["claude", "--resume", parentSID, "--fork-session", "--session-id", childSID])
        #expect(c.suffix(2) == ["--permission-mode", "plan"])
        #expect(p.sessionID == childSID && !p.isResume)
    }

    @Test func relaunchBeforeFirstMessageForksAgain() {
        // 띄웠지만 아직 아무 말도 안 해 자기 기록이 없으면 다시 복사한다(빈 새 대화로 시작하지 않게).
        let c = plan(forkSpec(launched: true), exists: false, source: true).command
        #expect(c.contains("--fork-session") && c.contains(parentSID))
    }

    @Test func onceItHasItsOwnRecordItResumesItself() {
        let p = plan(forkSpec(launched: true), exists: true, source: true)
        #expect(Array(p.command.prefix(3)) == ["claude", "--resume", childSID])
        #expect(!p.command.contains("--fork-session") && !p.command.contains(parentSID))
    }

    @Test func missingParentRecordStartsFresh() {
        let c = plan(forkSpec(launched: false), exists: false, source: false).command
        #expect(Array(c.prefix(3)) == ["claude", "--session-id", childSID])
        #expect(!c.contains(parentSID))
    }

    @Test func forkFromSurvivesSaveAndLoad() throws {
        let data = try JSONEncoder().encode(forkSpec(launched: false))
        #expect(try JSONDecoder().decode(TerminalSpec.self, from: data).forkFrom == parentSID)
        // 예전 저장분(필드 없음)도 읽힌다.
        let old = #"{"agent":"claude","extraArgs":[],"cwd":"/tmp","hasLaunched":false}"#
        #expect(try JSONDecoder().decode(TerminalSpec.self, from: Data(old.utf8)).forkFrom == nil)
    }

    @Test func forkLinkIsNotAnAgentChain() {
        // 갈래는 사람이 쓰는 콘솔이라 worker 안내·이어 띄우기 제한에 걸리면 안 된다.
        #expect(!AgentLimits.chainStyles.contains(NodeLink.forkStyle))
    }

    @Test func childNamesCountUp() {
        #expect(ConsoleFork.childName(parent: "A", used: ["A"]) == "A-1")
        #expect(ConsoleFork.childName(parent: "A", used: ["A", "a-1"]) == "A-2")
        #expect(ConsoleFork.childName(parent: "A-1", used: ["A", "A-1"]) == "A-1-1")
    }

    @Test func quoteDropsPaddingBulletAndIndent() {
        let raw = "\n⏺ 첫째 줄입니다.      \n  둘째 줄은 이어집니다.   \n\n  - 목록\n   \n"
        #expect(ConsoleFork.cleanQuote(raw) == "첫째 줄입니다.\n둘째 줄은 이어집니다.\n\n- 목록")
        #expect(ConsoleFork.cleanQuote("   \n \t\n") == nil)
        #expect(ConsoleFork.cleanQuote(String(repeating: "가", count: 50), limit: 10) == String(repeating: "가", count: 10) + "…")
    }

    @Test func promptQuotesEveryLine() {
        let p = ConsoleFork.prompt(quote: "하나\n\n둘")
        #expect(p.contains("> 하나\n>\n> 둘"))
        #expect(p.hasPrefix("About this part of your earlier reply:"))
    }
}
