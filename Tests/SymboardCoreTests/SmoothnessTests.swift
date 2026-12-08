import Foundation
import Testing
@testable import SymboardCore

/// 성능 점검 2차: 같은 커서 다시 걸기 거르기, 확대·축소가 멎었는지 보는 시계.
@Suite struct SmoothnessTests {
    @Test func cursorDedupeSkipsSameCursorWithinWindow() {
        var d = CursorDedupe<Int>()
        #expect(d.shouldSkip(1, isCurrent: false, now: 0) == false)   // 처음은 건다
        #expect(d.shouldSkip(1, isCurrent: true, now: 0.01) == true)  // 같은 커서, 바로 뒤
        #expect(d.shouldSkip(1, isCurrent: true, now: 0.2) == true)   // 건너뛴 것은 시각을 늦추지 않는다
        #expect(d.shouldSkip(1, isCurrent: true, now: 0.26) == false) // 마지막으로 실제로 건 지 0.25초가 지나면 다시 건다
        #expect(d.shouldSkip(1, isCurrent: true, now: 0.3) == true)
    }

    @Test func cursorDedupeAlwaysAppliesDifferentOrNotCurrent() {
        var d = CursorDedupe<Int>()
        _ = d.shouldSkip(1, isCurrent: false, now: 0)
        #expect(d.shouldSkip(2, isCurrent: true, now: 0.01) == false) // 다른 커서
        #expect(d.shouldSkip(1, isCurrent: true, now: 0.02) == false) // 다시 바뀜
        // 지금 걸린 커서가 아니라고 하면(바깥에서 바뀜) 같은 커서라도 건다.
        #expect(d.shouldSkip(1, isCurrent: false, now: 0.03) == false)
    }

    @Test func cursorDedupeResetForcesNextApply() {
        var d = CursorDedupe<Int>()
        _ = d.shouldSkip(1, isCurrent: false, now: 0)
        d.reset()
        #expect(d.shouldSkip(1, isCurrent: true, now: 0.01) == false)
    }

    @Test func quietTimerReportsStartAndQuiet() {
        var q = QuietTimer(quiet: 0.18)
        #expect(q.isQuiet(now: 0))
        #expect(q.poke(now: 1.0) == true)      // 조용하다가 처음 움직임
        #expect(q.poke(now: 1.05) == false)    // 이어지는 움직임
        #expect(!q.isQuiet(now: 1.1))
        #expect(abs(q.remaining(now: 1.1) - 0.13) < 1e-9)
        #expect(q.isQuiet(now: 1.24))
        #expect(q.remaining(now: 2) == 0)
        #expect(q.poke(now: 2.0) == true)      // 멎은 뒤 다시 시작
    }
}

/// 성능 점검 6차: 축소한 보드의 터미널을 사진으로 묶어 두기.
@Suite struct TerminalFreezeTests {
    private func act(zoom: Double = 0.1, moving: Bool = false, near: Bool = true, focused: Bool = false,
                     frozen: Bool = false, hasSnapshot: Bool = false, stale: Bool = false) -> TerminalFreeze.Action {
        TerminalFreeze.action(zoom: zoom, moving: moving, near: near, focused: focused,
                              frozen: frozen, hasSnapshot: hasSnapshot, stale: stale)
    }

    @Test func nothingHappensWhileMoving() {
        #expect(act(moving: true) == .none)
        #expect(act(zoom: 1, moving: true, frozen: true, hasSnapshot: true) == .none)
    }

    @Test func zoomedOutTerminalsGetSnapshots() {
        #expect(act() == .capture)                                         // 살아 있는 터미널
        #expect(act(frozen: true) == .capture)                             // 화면 밖에서 멈춰 사진이 없던 것
        #expect(act(frozen: true, hasSnapshot: true, stale: true) == .capture) // 출력이 와서 사진이 낡음
        #expect(act(frozen: true, hasSnapshot: true) == .none)
    }

    @Test func farTerminalsOnlySuspend() {
        #expect(act(near: false) == .suspend)
        #expect(act(near: false, frozen: true) == .none)
    }

    @Test func readableZoomOrFocusKeepsTerminalLive() {
        #expect(act(zoom: TerminalFreeze.liveZoom, frozen: true, hasSnapshot: true) == .unfreeze)
        #expect(act(zoom: 1) == .none)
        #expect(act(focused: true, frozen: true, hasSnapshot: true) == .unfreeze)
        #expect(act(focused: true) == .none)
    }
}
