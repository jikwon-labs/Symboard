import Foundation
import Testing
@testable import SymboardCore

@Suite struct ConsoleArchiveTests {
    @Test func reportDropsClaudeInputBox() {
        let screen = """
            ⏺ Done. Tests pass (42).

              Report: fixed the parser, verified with swift test.

            ────────────────────────────────────────
            ❯
            ────────────────────────────────────────
              ? for shortcuts
            """
        let r = ConsoleArchive.report(fromTranscript: screen)
        #expect(r.hasPrefix("⏺ Done."))
        #expect(r.hasSuffix("verified with swift test."))
        #expect(!r.contains("❯") && !r.contains("shortcuts"))
    }

    @Test func reportKeepsBordersFarFromTheBottom() {
        // 보고 안의 표 경계선(아래 12줄 밖)은 자르지 않는다.
        let body = ["────────────────────"] + (1...20).map { "line \($0)" }
        let r = ConsoleArchive.report(fromTranscript: body.joined(separator: "\n"))
        #expect(r.hasPrefix("────") && r.hasSuffix("line 20"))
    }

    @Test func reportKeepsOnlyTheLastLines() {
        let text = (1...500).map { "l\($0)" }.joined(separator: "\n")
        let r = ConsoleArchive.report(fromTranscript: text)
        #expect(r.components(separatedBy: "\n").count == ConsoleArchive.reportLines)
        #expect(r.hasSuffix("l500"))
    }

    @Test func autoArchiveNeedsAFinishedQuietWorker() {
        let since = Date(timeIntervalSince1970: 1000)
        let later = since.addingTimeInterval(11 * 60)
        func ok(agent: Bool = true, status: NodeStatus? = .done, finished: Int = 1, rest: Date? = since,
                key: Date? = nil, pending: Bool = false, now: Date = later) -> Bool {
            ConsoleArchive.shouldAutoArchive(openedByAgent: agent, status: status, finishedCount: finished,
                                             restSince: rest, lastUserKey: key, leadPending: pending, now: now, minutes: 10)
        }
        #expect(ok())
        #expect(ok(status: .idle))
        #expect(!ok(agent: false))                                  // 사람이 연 콘솔
        #expect(!ok(status: .working))
        #expect(!ok(status: .waiting))
        #expect(!ok(finished: 0))                                   // 일을 받은 적 없음
        #expect(!ok(rest: nil))
        #expect(!ok(now: since.addingTimeInterval(9 * 60)))        // 아직 시간이 안 됨
        #expect(!ok(key: since.addingTimeInterval(60)))             // 쉬는 동안 사용자가 쳤다
        #expect(ok(key: since.addingTimeInterval(-60)))             // 쉬기 전에 친 것은 상관없다
        #expect(!ok(pending: true))                                 // lead 에 아직 못 알렸다
    }

    @Test func childrenFollowSpawnAndHandoffThroughCards() {
        let lead = UUID(), a = UUID(), card = UUID(), b = UUID(), grand = UUID(), other = UUID()
        let consoles: Set<UUID> = [lead, a, b, grand, other]
        let links = [
            NodeLink(from: lead, to: a, style: NodeLink.spawnedStyle),
            NodeLink(from: lead, to: card, style: NodeLink.handoffStyle),
            NodeLink(from: card, to: b, style: NodeLink.handoffStyle),
            NodeLink(from: a, to: grand, style: NodeLink.spawnedStyle),   // 손주는 a 의 하위
            NodeLink(from: lead, to: other),                              // 보통 선은 세지 않는다
        ]
        let kids = ConsoleArchive.children(of: lead, links: links) { consoles.contains($0) }
        #expect(Set(kids) == [a, b])
        #expect(ConsoleArchive.children(of: a, links: links) { consoles.contains($0) } == [grand])
    }

    @Test func clearableTakesOnlyQuietBranchesUnderThisLead() {
        // A(CEO) → Planner(쉼), CTO(쉼) → FE(쉼), BE(일하는 중); A → 카드 → Designer(끝남); B(다른 CEO) → CTO 2(쉼)
        let a = UUID(), planner = UUID(), cto = UUID(), fe = UUID(), be = UUID(), card = UUID(), designer = UUID()
        let b = UUID(), cto2 = UUID()
        let consoles: Set<UUID> = [a, planner, cto, fe, be, designer, b, cto2]
        let s = NodeLink.spawnedStyle, h = NodeLink.handoffStyle
        let links = [
            NodeLink(from: a, to: planner, style: s), NodeLink(from: a, to: cto, style: s),
            NodeLink(from: cto, to: fe, style: s), NodeLink(from: cto, to: be, style: s),
            NodeLink(from: a, to: card, style: h), NodeLink(from: card, to: designer, style: h),
            NodeLink(from: b, to: cto2, style: s),
        ]
        var busy: Set<UUID> = [be]
        var r = ConsoleArchive.clearable(under: a, links: links, isConsole: consoles.contains, isBusy: busy.contains)
        // CTO 는 아래 BE 가 일하는 중이라 남고, CTO 아래 쉬는 FE 는 지운다. 다른 CEO 의 CTO 2 는 건드리지 않는다.
        #expect(Set(r.consoles) == [planner, fe, designer])
        #expect(r.cards == [card])

        // BE 도 끝나면 CTO 아래까지 통째로.
        busy = []
        r = ConsoleArchive.clearable(under: a, links: links, isConsole: consoles.contains, isBusy: busy.contains)
        #expect(Set(r.consoles) == [planner, cto, fe, be, designer])

        // 일하는 CTO 아래는 쉬어도 그대로 둔다(CTO 가 또 시킬 수 있다).
        busy = [cto]
        r = ConsoleArchive.clearable(under: a, links: links, isConsole: consoles.contains, isBusy: busy.contains)
        #expect(Set(r.consoles) == [planner, designer])
    }

    @Test func clearableKeepsCardsThatStillLeadToAKeptConsole() {
        let lead = UUID(), card = UUID(), x = UUID(), y = UUID()
        let consoles: Set<UUID> = [lead, x, y]
        let h = NodeLink.handoffStyle
        let links = [NodeLink(from: lead, to: card, style: h), NodeLink(from: card, to: x, style: h), NodeLink(from: card, to: y, style: h)]
        let r = ConsoleArchive.clearable(under: lead, links: links, isConsole: consoles.contains, isBusy: { $0 == y })
        #expect(r.consoles == [x] && r.cards.isEmpty)
    }

    @Test func busyMeansWorkingStartingOrNeedsYou() {
        #expect(ConsoleArchive.isBusy(archived: false, status: .working))
        #expect(ConsoleArchive.isBusy(archived: false, status: .starting))
        #expect(ConsoleArchive.isBusy(archived: false, status: .waiting))
        for st: NodeStatus? in [.idle, .done, .exited, nil] { #expect(!ConsoleArchive.isBusy(archived: false, status: st)) }
        #expect(!ConsoleArchive.isBusy(archived: true, status: nil))
    }

    @Test func summaryCountsEachKind() {
        let s = ConsoleArchive.summarize([(false, .working), (false, .starting), (false, .done), (false, .idle),
                                          (false, .waiting), (true, nil), (false, nil)])
        #expect(s == ConsoleArchive.ChildSummary(working: 2, finished: 3, archived: 1, needsYou: 1))
        #expect(s.total == 7)
    }

    @Test func archivedConsoleIsNotResumedAtLaunchAndDecodesOldState() throws {
        var spec = TerminalSpec(agent: .claude, cwd: "/tmp", sessionID: "abc", hasLaunched: true)
        #expect(ResumePolicy.canResume(spec))
        spec.archived = ArchivedConsole(at: Date(), report: "done", width: 640, height: 400)
        #expect(!ResumePolicy.canResume(spec))
        let back = try JSONDecoder().decode(TerminalSpec.self, from: JSONEncoder().encode(spec))
        #expect(back.archived?.report == "done" && back.archived?.width == 640)
        // 예전 상태 파일(archived 없음)도 읽힌다.
        let old = #"{"agent":"claude","extraArgs":[],"cwd":"/tmp","hasLaunched":true}"#
        #expect(try JSONDecoder().decode(TerminalSpec.self, from: Data(old.utf8)).archived == nil)
    }

    @Test func autoArchivePrefs() {
        let prefs = Prefs(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        #expect(ConsoleArchive.autoEnabled(prefs))
        #expect(ConsoleArchive.minutes(prefs) == ConsoleArchive.defaultMinutes)
        ConsoleArchive.setAutoEnabled(false, prefs)
        ConsoleArchive.setMinutes(30, prefs)
        #expect(!ConsoleArchive.autoEnabled(prefs) && ConsoleArchive.minutes(prefs) == 30)
        ConsoleArchive.setMinutes(ConsoleArchive.defaultMinutes, prefs)
        #expect(prefs.string(ConsoleArchive.minutesKey) == nil)
    }
}
