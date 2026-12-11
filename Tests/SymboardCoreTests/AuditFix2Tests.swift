import Foundation
import Testing
@testable import SymboardCore

/// 버그 전수조사 2차(2026-12-11)에서 고친 것들.
@Suite struct LoopRemovingNodeTests {
    let a = UUID(), b = UUID(), c = UUID()

    @Test func allConsolesRuleSurvivesDeletingItsRepresentative() {
        var r = LoopRule(nodeID: a, message: "m", trigger: .idle(seconds: 5))
        r.targetAll = true
        #expect(r.removing(node: a) == r)
    }

    @Test func pickedRuleDropsOnlyTheDeletedConsole() {
        var r = LoopRule(nodeID: b, message: "m", trigger: .idle(seconds: 5))
        r.targetIDs = [b, c]
        let after = r.removing(node: b)
        #expect(after?.targetIDs == [c])
        #expect(after?.nodeID == c)
    }

    @Test func pickedRuleGoesAwayWhenLastConsoleIsDeleted() {
        var r = LoopRule(nodeID: b, message: "m", trigger: .idle(seconds: 5))
        r.targetIDs = [b]
        #expect(r.removing(node: b) == nil)
    }

    @Test func unrelatedDeleteLeavesRuleAlone() {
        var r = LoopRule(nodeID: b, message: "m", trigger: .idle(seconds: 5))
        r.targetIDs = [b, c]
        #expect(r.removing(node: a) == r)
    }

    @Test func legacySingleConsoleRuleStillFollowsItsNode() {
        let r = LoopRule(nodeID: a, message: "m", trigger: .idle(seconds: 5))
        #expect(r.removing(node: a) == nil)
        #expect(r.removing(node: b) == r)
    }
}

@Suite struct LoopEditKeepsStateTests {
    @Test func editingAStoppedLoopKeepsItStopped() {
        var old = LoopRule(nodeID: UUID(), message: "old", trigger: .interval(seconds: 60))
        old.enabled = false
        old.runCount = 7
        // 양식은 새 LoopRule 을 만든다(켜짐, 0회).
        let edited = LoopRule(id: old.id, nodeID: old.nodeID, message: "new", trigger: .interval(seconds: 120))
        let saved = edited.keepingState(of: old)
        #expect(saved.enabled == false)
        #expect(saved.runCount == 7)
        #expect(saved.message == "new")
        #expect(saved.trigger == .interval(seconds: 120))
    }
}

@Suite struct AgentdInputChunkTests {
    @Test func bigInputIsSplitUnderTheFrameLimit() {
        let id = UUID()
        let bytes = Data(repeating: 0x61, count: Agentd.maxFrame + 5)
        let frames = AgentdFrame.inputFrames(id: id, bytes: bytes)
        #expect(frames.count > 1)
        #expect(frames.allSatisfy { $0.encoded().count - 4 <= Agentd.maxFrame })
        #expect(frames.allSatisfy { $0.kind == .input && $0.id == id })
        #expect(frames.reduce(Data()) { $0 + $1.payload } == bytes)
    }

    @Test func bigInputPassesThroughTheReader() throws {
        let bytes = Data(repeating: 0x62, count: Agentd.maxFrame + 5)
        var reader = AgentdFrameReader()
        var got = Data()
        for f in AgentdFrame.inputFrames(id: UUID(), bytes: bytes) {
            for r in try reader.feed(f.encoded()) { got.append(r.payload) }
        }
        #expect(got == bytes)
    }

    @Test func smallAndEmptyInput() {
        #expect(AgentdFrame.inputFrames(id: UUID(), bytes: Data()).isEmpty)
        #expect(AgentdFrame.inputFrames(id: UUID(), bytes: Data("ls\r".utf8)).count == 1)
    }
}

@Suite struct AgentdReconnectTests {
    func info(_ id: UUID, running: Bool) -> AgentdSessionInfo {
        AgentdSessionInfo(id: id, pid: 1, running: running, exitCode: nil, startedAt: 0)
    }

    @Test func consolesStillHeldByAgentdAreReattached() {
        let a = UUID(), b = UUID(), gone = UUID()
        let plan = AgentdReconnect.plan(orphans: [a, b, gone], sessions: [info(a, running: true), info(b, running: false)])
        // 끝난 것(b)도 다시 붙는다: agentd 가 replay 와 실제 exit 코드를 보낸다.
        #expect(plan.reattach == [a, b])
        #expect(plan.lost == [gone])
    }

    @Test func deadAgentdMeansAllLost() {
        let a = UUID()
        let plan = AgentdReconnect.plan(orphans: [a], sessions: [])
        #expect(plan.reattach.isEmpty)
        #expect(plan.lost == [a])
    }

    @Test func stopsTryingAfterRepeatedDrops() {
        let now = Date()
        #expect(AgentdReconnect.shouldTry(previous: [], now: now))
        let recent = (1...AgentdReconnect.maxTries).map { now.addingTimeInterval(-Double($0)) }
        #expect(!AgentdReconnect.shouldTry(previous: recent, now: now))
        let old = recent.map { $0.addingTimeInterval(-AgentdReconnect.window) }
        #expect(AgentdReconnect.shouldTry(previous: old, now: now))
    }
}
