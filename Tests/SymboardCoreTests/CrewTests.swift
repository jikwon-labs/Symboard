import Foundation
import Testing
@testable import SymboardCore

@Suite struct CrewTests {
    @Test func crewOverridesOpenerAndSetting() {
        for open in [true, false] {
            for lead in [true, false] {
                #expect(BoardTools.role(openedByAgent: open, leadDelegates: lead, crew: .ceo) == .ceo)
                #expect(BoardTools.role(openedByAgent: open, leadDelegates: lead, crew: .cto) == .crew(.cto))
            }
        }
        // 역할이 없으면 예전 그대로.
        #expect(BoardTools.role(openedByAgent: false, leadDelegates: true, crew: nil) == .lead)
        #expect(BoardTools.role(openedByAgent: true, leadDelegates: true, crew: nil) == .worker)
    }

    @Test func staffExcludesCEO() {
        #expect(Crew.staff == [.planner, .designer, .frontend, .backend, .cto])
        #expect(Set(Crew.allCases.map(\.consoleName)).count == Crew.allCases.count)
    }

    @Test func ceoCallsOnlyWhenNeeded() {
        let p = BoardTools.systemPrompt(for: .ceo)
        #expect(p == Crew.ceo.systemPrompt)
        #expect(p.contains("Open a role only when") && p.contains("Never open every role"))
        // CEO 는 일하지 않고 맡기고 보고받는다. 개발은 전부 CTO 로.
        #expect(p.contains("You do not do the work yourself") && p.contains("do not change code, run tests or builds, or review diffs"))
        #expect(p.contains("Every development request goes to cto") && p.contains("You cannot open frontend or backend yourself"))
        #expect(p.contains("still in progress") && p.contains("do not pass on partial results") && p.contains("do not check it yourself"))
        #expect(p.contains("why it is needed") && p.contains("Reuse role consoles") && p.contains("after two attempts"))
        #expect(p.contains(WorkerReport.tag) && p.contains("nobody confirmed") && p.contains("send_to_console"))
        for c in Crew.staff where Crew.opener(of: c) == .ceo { #expect(p.contains("\"\(c.rawValue)\"")) }
    }

    @Test func staffPromptsCarryTheirSpecialty() {
        let planner = BoardTools.systemPrompt(for: .crew(.planner))
        #expect(planner.contains("search the web") && planner.contains("source URL") && planner.contains("Never invent numbers"))
        let designer = BoardTools.systemPrompt(for: .crew(.designer))
        #expect(designer.contains("at least three") && designer.contains("show_references") && designer.contains("recommend one"))
        let cto = BoardTools.systemPrompt(for: .crew(.cto))
        #expect(cto.contains("git diff") && cto.contains("APPROVED") && cto.contains("CHANGES REQUESTED") && cto.contains("Do not write the feature code"))
        // CTO 는 FE·BE 를 열어 맡기고, 직접 돌려 검수한 뒤 통과한 것만 CEO 에 보고한다.
        #expect(cto.contains("role \"frontend\" or \"backend\"") && cto.contains("rerun the build and tests") && cto.contains("IN PROGRESS"))
        #expect(cto.contains("The CEO console opened you") && !cto.contains("Do not open more consoles"))
        for c in [Crew.frontend, .backend] {
            let p = BoardTools.systemPrompt(for: .crew(c))
            #expect(p.contains("files or folders the CTO gave you") && p.contains("API contract") && p.contains("The CTO console opened you"))
        }
        for c in Crew.staff {
            let p = c.systemPrompt
            #expect(p.contains("as its \(c.rawValue)") && p.contains("tells the console that opened you"))
            #expect(p.contains("Do not open more consoles") == (c != .cto))
            #expect(p.contains("add_note") && p.contains("limit") && !p.contains("\\\n"))
        }
        #expect(BoardTools.claudeArgs(configPath: "/x", role: .crew(.cto)).last == Crew.cto.systemPrompt)
    }

    /// AI 티(근거 없는 수치, 기억으로 쓴 레퍼런스, 뭉뚱그린 값, 요청 밖 작업, 돌리지 않은 검사)를 막는 문장이 남아 있는지.
    @Test func promptsGuardAgainstGenericOutput() {
        for c in Crew.staff {
            let p = c.systemPrompt
            #expect(p.contains("Claim a check only if a tool result") && p.contains("result in the first sentence"))
            #expect(p.contains("no filler adjectives") && p.contains("at the scope asked"))
        }
        let planner = Crew.planner.systemPrompt
        #expect(planner.contains("not by itself a reason") && planner.contains("non-goals") && planner.contains("including doing nothing"))
        #expect(planner.contains("still be true of a different product"))
        let designer = Crew.designer.systemPrompt
        #expect(designer.contains("from memory is not a reference") && designer.contains("exact values") && designer.contains("who uses this screen"))
        let fe = Crew.frontend.systemPrompt
        #expect(fe.contains("nothing more") && fe.contains("never as raw HTML") && fe.contains("Add no new library"))
        let be = Crew.backend.systemPrompt
        #expect(be.contains("never edit, delete or skip an existing test") && be.contains("smallest change"))
        let cto = Crew.cto.systemPrompt
        #expect(cto.contains("concrete failure") && cto.contains("unchecked until you confirm") && cto.contains("which findings you reproduced"))
        let ceo = Crew.ceo.systemPrompt
        #expect(ceo.contains("before anything reaches the user") && ceo.contains("do not pass a flawed result"))
        #expect(ceo.contains("one or two lines") && ceo.contains("really theirs"))
        #expect(ceo.contains("leave the answer to the role") && ceo.contains("send it back with send_to_console") && ceo.contains("what done looks like"))
    }

    /// 누가 어떤 역할을 여는가: 기획·디자인·CTO 는 CEO, FE·BE 는 CTO. 역할 없는 콘솔은 예전처럼 막지 않는다.
    @Test func whoOpensWhichRole() {
        #expect(Crew.opener(of: .frontend) == .cto && Crew.opener(of: .backend) == .cto)
        #expect(Crew.opener(of: .planner) == .ceo && Crew.opener(of: .designer) == .ceo && Crew.opener(of: .cto) == .ceo)
        for r in [Crew.planner, .designer, .cto] { #expect(Crew.refusal(open: r, caller: .ceo) == nil) }
        for r in [Crew.frontend, .backend] {
            #expect(Crew.refusal(open: r, caller: .cto) == nil)
            #expect(Crew.refusal(open: r, caller: .ceo)?.contains("through the CTO") == true)
        }
        #expect(Crew.refusal(open: .designer, caller: .cto)?.contains("frontend, backend") == true)
        #expect(Crew.refusal(open: .backend, caller: .frontend) != nil)
        for r in Crew.staff { #expect(Crew.refusal(open: r, caller: nil) == nil) }
    }

    @Test func spawnToolOffersRolesAndReferencesTool() throws {
        let tools = BoardTools.toolDefinitions
        let spawn = try #require(tools.first { $0["name"] as? String == "spawn_console" })
        let schema = try #require(spawn["inputSchema"] as? [String: Any])
        let props = try #require(schema["properties"] as? [String: [String: Any]])
        #expect(props["role"]?["enum"] as? [String] == Crew.staff.map(\.rawValue))
        // 덧붙이기만: 필수 인자는 그대로.
        #expect(schema["required"] as? [String] == ["agent"])
        #expect(tools.contains { $0["name"] as? String == "show_references" })
        #expect(try JSONSerialization.data(withJSONObject: tools).count > 0)
    }

    @Test func crewDecodesFromOldState() throws {
        let old = #"{"agent":"claude","extraArgs":[],"cwd":"/tmp","hasLaunched":true}"#
        let spec = try JSONDecoder().decode(TerminalSpec.self, from: Data(old.utf8))
        #expect(spec.crew == nil)
        var s = spec; s.crew = Crew.designer.rawValue
        let back = try JSONDecoder().decode(TerminalSpec.self, from: JSONEncoder().encode(s))
        #expect(back.crew.flatMap(Crew.init(rawValue:)) == .designer)
    }

    @Test func referencesParseOnlyWebAddresses() {
        let ok = ReferenceBoard.parse([
            ["url": "https://a.example/x", "label": "A", "note": "header"],
            ["url": "ftp://b.example", "label": "B"],
            ["url": "https://a.example/x", "label": "dup"],
            ["url": "http://c.example", "label": " "],
        ])
        #expect(ok?.map(\.url) == ["https://a.example/x", "http://c.example"])
        #expect(ok?.last?.label == "c.example" && ok?.first?.note == "header")
        #expect(ReferenceBoard.parse([["url": "https://a.example", "label": "A"]]) == nil)
        let many = (0..<7).map { ["url": "https://e\($0).example", "label": "\($0)"] }
        #expect(ReferenceBoard.parse(many) == nil)
        #expect(ReferenceBoard.parse("nope") == nil)
    }

    @Test func referencesLayInRowsOfThree() {
        let t = ReferenceBoard.tileSize, g = ReferenceBoard.gap
        let two = ReferenceBoard.footprint(count: 2)
        #expect(two.w == t.w * 2 + g && two.h == t.h)
        let five = ReferenceBoard.footprint(count: 5)
        #expect(five.w == t.w * 3 + g * 2 && five.h == t.h * 2 + g)
        let o = Point(x: 100, y: 50)
        #expect(ReferenceBoard.frame(index: 1, origin: o).x == 100 + t.w + g)
        let fourth = ReferenceBoard.frame(index: 3, origin: o)
        #expect(fourth.x == 100 && fourth.y == 50 + t.h + g)
    }

    /// read_console 은 멈춘 콘솔의 마지막 답을 화면 대신 통째로 준다. 너무 길면 앞만 남긴다.
    @Test func readConsoleGivesWholeLastReply() {
        let report = (1...120).map { "line \($0)" }.joined(separator: "\n")
        let out = BoardTools.lastReplyForRead("\n" + report + "\n")
        #expect(out.hasPrefix("(its last reply, in full)") && out.contains("line 1\n") && out.hasSuffix("line 120"))
        let long = BoardTools.lastReplyForRead(String(repeating: "a", count: BoardTools.lastReplyLimit + 50))
        #expect(long.hasPrefix("(its last reply, first") && long.count < BoardTools.lastReplyLimit + 60)
        for c in Crew.staff { #expect(c.systemPrompt.contains("put the whole report in that final message")) }
    }
    // 일이 밀려 역할 콘솔이 모두 바쁘면 한 명 더 둔다. 쉬는 콘솔이 있으면 그것을 쓰고, CEO·CTO 는 늘리지 않는다.
    @Test func staffingAddsHandsOnlyWhenAllBusy() {
        #expect(Crew.designer.staffing(existing: []) == .open)
        #expect(Crew.designer.staffing(existing: [("Designer", false)]) == .reuse("Designer", busy: false))
        #expect(Crew.designer.staffing(existing: [("Designer", true), ("Designer 2", false)]) == .reuse("Designer 2", busy: false))
        #expect(Crew.designer.staffing(existing: [("Designer", true)]) == .open)
        #expect(Crew.designer.staffing(existing: [("Designer", true), ("Designer 2", true)]) == .open)
        let three = [("Designer", true), ("Designer 2", true), ("Designer 3", true)]
        #expect(Crew.designer.staffing(existing: three) == .full(["Designer", "Designer 2", "Designer 3"]))
        #expect(Crew.cto.staffing(existing: [("CTO", true)]) == .reuse("CTO", busy: true))
        for c in Crew.allCases { #expect(c.canAddMore == (c != .ceo && c != .cto)) }
        // 같은 팀의 두 번째는 번호가 붙는다.
        #expect(Crew.designer.uniqueName(used: ["designer"]) == "Designer 2")
        #expect(Crew.ceo.systemPrompt.contains("There is only one cto"))
        #expect(Crew.cto.systemPrompt.contains("opens one more"))
    }

    // 한 보드에 CEO 가 둘이면 역할 콘솔은 팀마다 따로다. A 의 CEO 가 B 팀 CTO 를 "이미 있다"고 받아 일을 넘기던 문제.
    @Test func teamsSplitPerCEO() {
        let ceoA = UUID(), ceoB = UUID(), ctoB = UUID(), feB = UUID(), card = UUID(), ctoA = UUID()
        let links = [
            NodeLink(from: ceoB, to: ctoB, style: NodeLink.spawnedStyle),
            NodeLink(from: ctoB, to: card, style: NodeLink.handoffStyle),
            NodeLink(from: card, to: feB, style: NodeLink.handoffStyle),
            NodeLink(from: ceoA, to: ctoA, style: NodeLink.spawnedStyle),
            NodeLink(from: ceoB, to: UUID(), style: "web"),
        ]
        #expect(Crew.team(of: ceoA, links: links) == [ceoA, ctoA])
        #expect(Crew.team(of: ctoA, links: links) == [ceoA, ctoA])
        let teamB: Set<UUID> = [ceoB, ctoB, card, feB]
        #expect(Crew.team(of: ceoB, links: links) == teamB)
        #expect(Crew.team(of: feB, links: links) == teamB)
        // 선이 없는 콘솔은 혼자 팀. 순환이 있어도 멈춘다.
        let lone = UUID()
        #expect(Crew.team(of: lone, links: links) == [lone])
        let x = UUID(), y = UUID()
        #expect(Crew.team(of: x, links: [NodeLink(from: x, to: y, style: NodeLink.spawnedStyle), NodeLink(from: y, to: x, style: NodeLink.spawnedStyle)]) == [x, y])
    }

    @Test func secondTeamGetsNumberedName() {
        #expect(Crew.cto.uniqueName(used: []) == "CTO")
        #expect(Crew.cto.uniqueName(used: ["cto"]) == "CTO 2")
        #expect(Crew.cto.uniqueName(used: ["cto", "cto 2"]) == "CTO 3")
    }

    @Test func crossTeamSendIsRefused() {
        let why = Crew.crossTeamRefusal(callerCrew: .ceo, target: "CTO", targetCrew: .cto, sameTeam: false, ownRoleConsole: "CTO 2")
        #expect(why?.contains("another team") == true && why?.contains("CTO 2") == true)
        let none = Crew.crossTeamRefusal(callerCrew: .ceo, target: "CTO", targetCrew: .cto, sameTeam: false, ownRoleConsole: nil)
        #expect(none?.contains("spawn_console(role: \"cto\")") == true)
        // 같은 팀, 역할 없는 콘솔끼리는 예전처럼 둔다.
        #expect(Crew.crossTeamRefusal(callerCrew: .ceo, target: "CTO", targetCrew: .cto, sameTeam: true, ownRoleConsole: "CTO") == nil)
        #expect(Crew.crossTeamRefusal(callerCrew: nil, target: "CTO", targetCrew: .cto, sameTeam: false, ownRoleConsole: nil) == nil)
        #expect(Crew.crossTeamRefusal(callerCrew: .ceo, target: "Ada", targetCrew: nil, sameTeam: false, ownRoleConsole: nil) == nil)
    }
}
