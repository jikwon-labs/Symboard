import Foundation
import Testing
@testable import SymboardCore

/// 전수 조사(2026-12)에서 찾은 버그의 회귀 시험. 고치기 전에는 죽거나 틀린 값을 냈다.
@Suite struct AuditFixTests {
    // MARK: 1순위: 앱이 죽던 것

    @Test func arrowBetweenBoxes16ptApartDoesNotCrash() {
        let r = ArrowRouter.route([(id: UUID(), from: Rect(x: 0, y: 0, w: 100, h: 50), to: Rect(x: 0, y: 66, w: 100, h: 50))])
        #expect(r.count == 1)
    }

    @Test func diagramWithDuplicateIDsKeepsFirstAndDoesNotCrash() throws {
        let spec = try #require(DiagramSpec.parse(#"{"title":"t","nodes":[{"id":"a","label":"A"},{"id":"a","label":"B"},{"id":"b","label":"C"}],"edges":[{"from":"a","to":"b"}],"groups":[{"id":"g","label":"G","nodes":["a"]},{"id":"g","label":"H","nodes":["b"]},{"id":"","label":"X","nodes":[]}]}"#))
        #expect(spec.nodes.map(\.label) == ["A", "C"])
        #expect(spec.groups?.count == 1)
        _ = spec.layout(origin: Point(x: 0, y: 0))
    }

    // MARK: 칸반

    @Test func toggleDoneKeepsOrder() {
        let a = KanbanCard(title: "A"), b = KanbanCard(title: "B"), c = KanbanCard(title: "C")
        var cols = [KanbanColumn(title: "Todo", items: [a, b, c])]
        Board.toggleDone(card: a.id, in: &cols)
        #expect(cols[0].items?.map(\.title) == ["A", "B", "C"])
        #expect(cols[0].items?.first?.done == true)
    }

    @Test func legacyCardIDsAreStable() {
        let col = KanbanColumn(title: "Old", cards: ["one", "two"])
        let first = col.allCards.map(\.id), second = col.allCards.map(\.id)
        #expect(first == second)
        #expect(Set(first).count == 2)
    }

    @Test func moveWithinColumnLandsAtGivenIndex() {
        let a = KanbanCard(title: "A"), b = KanbanCard(title: "B"), c = KanbanCard(title: "C")
        var cols = [KanbanColumn(title: "Todo", items: [a, b, c])]
        // 끝(=놓인 위치 2, 옮기는 카드는 빼고 센다)으로.
        Board.move(card: a.id, to: cols[0].id, at: 2, in: &cols)
        #expect(cols[0].items?.map(\.title) == ["B", "C", "A"])
        Board.move(card: a.id, to: cols[0].id, at: 0, in: &cols)
        #expect(cols[0].items?.map(\.title) == ["A", "B", "C"])
    }

    // MARK: 루프

    func goalRule() -> LoopRule {
        var rule = LoopRule(nodeID: UUID(), message: "say ALL DONE when finished", trigger: .interval(seconds: 9999), goal: "ALL DONE")
        rule.useMaxRuns = false
        return rule
    }

    @Test func truncatedEchoDoesNotHitGoal() {
        let rule = goalRule()
        var rt = LoopRuntime(startedAt: Date())
        rt.pending = String(repeating: "x", count: 10) + rule.message + String(repeating: "y", count: 375)
        #expect(LoopEngine.evaluate(rule: rule, runtime: &rt, now: Date(), idleSeconds: 0, lastOutputAt: nil) == .none)
        #expect(LoopEngine.evaluate(rule: rule, runtime: &rt, now: Date(), idleSeconds: 0, lastOutputAt: nil) == .none)
    }

    @Test func wrappedEchoInInputBoxDoesNotHitGoal() {
        let rule = goalRule()
        var rt = LoopRuntime(startedAt: Date())
        rt.pending = "│ > say ALL      │\n│   DONE when finished │\n"
        #expect(LoopEngine.evaluate(rule: rule, runtime: &rt, now: Date(), idleSeconds: 0, lastOutputAt: nil) == .none)
    }

    @Test func realGoalStillStops() {
        let rule = goalRule()
        var rt = LoopRuntime(startedAt: Date())
        rt.pending = rule.message + "\n...working...\nALL DONE\n"
        #expect(LoopEngine.evaluate(rule: rule, runtime: &rt, now: Date(), idleSeconds: 0, lastOutputAt: nil) == .stop(reason: "goal"))
    }

    // MARK: git

    @Test func gitStatusNulRecordsKeepKoreanRenameAndUnmerged() {
        let text = "# branch.head main\0? 메모.md\0u UU N... 100644 100644 100644 100644 h1 h2 h3 conflict file.txt\0"
            + "2 R. N... 100644 100644 100644 h1 h2 R100 새 이름.txt\0old name.txt\0"
        let s = GitStatus.parse(text)
        #expect(s.changes.map(\.path) == ["메모.md", "conflict file.txt", "새 이름.txt"])
        #expect(s.changes.last?.origPath == "old name.txt")
    }

    @Test func gitStatusNewlineFormStillParses() {
        let s = GitStatus.parse("# branch.head main\n1 .M N... 100644 100644 100644 h1 h2 a b.txt\n")
        #expect(s.changes.map(\.path) == ["a b.txt"])
    }

    // MARK: 마크다운

    @Test func markdownEscapesQuotesAndBlocksScriptLinks() {
        let html = Markdown.html("[x](javascript:alert(1)) [y](https://a.example/\" onmouseover=\"b)")
        #expect(!html.contains("href=\"javascript:"))
        #expect(!html.contains("\" onmouseover=\""))
        #expect(Markdown.safeHref("JavaScript:alert(1)") != "JavaScript:alert(1)")
        #expect(Markdown.safeHref("https://example.com") == "https://example.com")
    }

    // MARK: 셸·인자

    @Test func fishGetsArgvExec() {
        #expect(LaunchPlanner.execLine(shell: "/opt/homebrew/bin/fish") == "exec $argv")
        #expect(LaunchPlanner.execLine(shell: "/bin/zsh") == "exec \"$0\" \"$@\"")
    }

    @Test func permissionFlagsWithEqualsAreRead() {
        var spec = TerminalSpec(agent: .claude, cwd: "/tmp/x")
        spec.extraArgs = ["--permission-mode=plan", "--verbose"]
        #expect(PermissionMode.label(for: spec) == "PLAN")
        #expect(PermissionMode.auto.apply(to: spec) == ["--verbose", "--permission-mode", "bypassPermissions"])
    }

    @Test func lanAddressesOpenOverHTTP() {
        #expect(WebAddress.normalize("192.168.0.5:3000") == "http://192.168.0.5:3000")
        #expect(WebAddress.normalize("10.0.0.2/app") == "http://10.0.0.2/app")
        #expect(WebAddress.normalize("172.32.0.1") == "https://172.32.0.1")
        #expect(WebAddress.normalize("example.com") == "https://example.com")
    }

    @Test func droppedPathWithNewlineIsQuoted() {
        #expect(DroppedPaths.escape("/tmp/a\nb.png") == "$'/tmp/a\\nb.png'")
        #expect(DroppedPaths.escape("/tmp/it's.png") == "/tmp/it\\'s.png")
    }

    @Test func handoffIgnoresEchoedRequest() {
        let echo = Handoff.request(note: "")
        #expect(Handoff.extractMarked(echo + "\nI could not summarize.") == nil)
        let reply = echo + "\n\(Handoff.begin)\nGoal: ship\n\(Handoff.end)\n"
        #expect(Handoff.extractMarked(reply) == "Goal: ship")
    }

    @Test func agentLimitsClampToChoices() {
        let prefs = Prefs(directory: FileManager.default.temporaryDirectory.appendingPathComponent("limits-\(UUID().uuidString)"))
        prefs.set("50", for: AgentLimits.depthKey)
        #expect(AgentLimits.maxDepth(prefs) == 20)
    }

    // MARK: 상태 파일

    @Test func unreadableStateFileIsMovedAsideNotOverwritten() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("state-\(UUID().uuidString)")
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let store = StateStore(directory: dir)
        // 읽을 수 없는 파일(디렉터리)로 둔다: 예전에는 "없는 파일" 처럼 다뤄 다음 저장이 덮어썼다.
        try fm.createDirectory(at: dir.appendingPathComponent("state.json"), withIntermediateDirectories: true)
        _ = store.load()
        let names = try fm.contentsOfDirectory(atPath: dir.path)
        #expect(names.contains { $0.hasPrefix("state.broken-") })
    }
}

extension AuditFixTests {
    @Test func halfArrivedEchoIsDroppedOnlyWhenItHoldsTheGoal() {
        // 메아리 반쪽("sayalldone")은 목표를 품고 있어 뺀다.
        #expect(LoopEngine.droppingEchoPrefix("ok>sayalldone", of: "sayalldonewhenfinished", keys: ["alldone"]) == "ok>")
        // 끝 두 글자만 메시지 앞과 같은 진짜 출력은 그대로 둔다.
        #expect(LoopEngine.droppingEchoPrefix("working...alldone", of: "nextplease", keys: ["alldone"]) == "working...alldone")
    }
}
