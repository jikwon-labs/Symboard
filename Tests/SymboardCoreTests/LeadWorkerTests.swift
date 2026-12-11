import Foundation
import Testing
@testable import SymboardCore

@Suite struct LeadWorkerTests {
    @Test func roleFollowsOpenerAndSetting() {
        #expect(BoardTools.role(openedByAgent: false, leadDelegates: true) == .lead)
        #expect(BoardTools.role(openedByAgent: true, leadDelegates: true) == .worker)
        #expect(BoardTools.role(openedByAgent: true, leadDelegates: false) == .worker)
        #expect(BoardTools.role(openedByAgent: false, leadDelegates: false) == .plain)
    }

    @Test func promptsSayWhoDoesTheWork() {
        let lead = BoardTools.systemPrompt(for: .lead)
        #expect(lead.contains("lead console") && lead.contains("spawn_console") && lead.contains("built-in subagents"))
        let worker = BoardTools.systemPrompt(for: .worker)
        #expect(worker.contains("Do the work yourself") && worker.contains("Do not open more consoles"))
        #expect(BoardTools.systemPrompt(for: .plain) == BoardTools.systemPrompt)
        for p in [lead, worker, BoardTools.systemPrompt] { #expect(p.contains("add_note") && p.contains("limit") && !p.contains("\\\n")) }
    }

    /// 보드에 쓰는 글(메모·다이어그램)은 사용자 말로. 영어로 그리던 일이 있었다.
    @Test func boardWritingFollowsUserLanguage() {
        for p in [BoardTools.leadPrompt, BoardTools.workerPrompt, BoardTools.systemPrompt, Crew.ceo.systemPrompt] {
            #expect(p.contains("in the language the user writes to you in"))
        }
        let tools = BoardTools.toolDefinitions
        for name in ["add_note", "draw_diagram"] {
            let d = tools.first { $0["name"] as? String == name }?["description"] as? String ?? ""
            #expect(d.contains("user's language"))
        }
    }

    @Test func launchArgsCarryRolePrompt() {
        let c = BoardTools.claudeArgs(configPath: "/tmp/x.json", role: .worker)
        #expect(c.last == BoardTools.workerPrompt)
        let x = BoardTools.codexArgs(serverPath: "/a", socketPath: "/s", nodeID: UUID(), role: .lead)
        #expect(x[1] == "developer_instructions=\(BoardTools.tomlString(BoardTools.leadPrompt))")
    }

    @Test func openedByAgentDecodesFromOldState() throws {
        let old = #"{"agent":"claude","extraArgs":[],"cwd":"/tmp","hasLaunched":true}"#
        let spec = try JSONDecoder().decode(TerminalSpec.self, from: Data(old.utf8))
        #expect(spec.openedByAgent == nil)
        var s = spec; s.openedByAgent = true
        let back = try JSONDecoder().decode(TerminalSpec.self, from: JSONEncoder().encode(s))
        #expect(back.openedByAgent == true)
    }

    // MARK: worker 가 끝나면 lead 에 알리기

    @Test func finishedCountCountsEvenWhenSeenAtOnce() {
        let t0 = Date(timeIntervalSince1970: 1_000_000)
        var t = StatusTracker(usesHooks: true, startedAt: t0)
        t.noteHook(.working)
        _ = t.resolve(now: t0.addingTimeInterval(1))
        t.noteHook(.idle)
        // 사용자가 그 콘솔을 보고 있어 Done 이 바로 풀려도 끝난 횟수는 남는다.
        t.acknowledge()
        _ = t.resolve(now: t0.addingTimeInterval(3))
        #expect(t.finishedCount == 1)
        _ = t.resolve(now: t0.addingTimeInterval(4))
        #expect(t.finishedCount == 1)
        t.noteHook(.working)
        _ = t.resolve(now: t0.addingTimeInterval(6))
        t.noteHook(.waiting)
        _ = t.resolve(now: t0.addingTimeInterval(8))
        #expect(t.finishedCount == 1)
        t.noteHook(.idle)
        _ = t.resolve(now: t0.addingTimeInterval(10))
        #expect(t.finishedCount == 2)
    }

    @Test func parentConsoleSkipsCards() {
        let lead = UUID(), card = UUID(), a = UUID(), b = UUID(), orphan = UUID()
        let links = [
            NodeLink(from: lead, to: a, style: NodeLink.spawnedStyle),
            NodeLink(from: a, to: card, style: NodeLink.handoffStyle),
            NodeLink(from: card, to: b, style: NodeLink.handoffStyle),
            NodeLink(from: lead, to: orphan, style: "arrow"),
        ]
        let consoles: Set<UUID> = [lead, a, b, orphan]
        #expect(WorkerReport.parentConsole(of: a, links: links) { consoles.contains($0) } == lead)
        #expect(WorkerReport.parentConsole(of: b, links: links) { consoles.contains($0) } == a)
        #expect(WorkerReport.parentConsole(of: lead, links: links) { consoles.contains($0) } == nil)
        #expect(WorkerReport.parentConsole(of: orphan, links: links) { consoles.contains($0) } == nil)
        let loop = [NodeLink(from: a, to: b, style: NodeLink.spawnedStyle), NodeLink(from: b, to: a, style: NodeLink.spawnedStyle)]
        #expect(WorkerReport.parentConsole(of: a, links: loop) { _ in false } == nil)
    }

    @Test func noticeNamesWorkersAndTellsLeadToRead() {
        let one = WorkerReport.notice(workers: ["api-fix"])
        #expect(one.hasPrefix(WorkerReport.tag) && one.contains("read_console(\"api-fix\")") && !one.contains("\n"))
        let two = WorkerReport.notice(workers: ["a", "b"])
        #expect(two.contains("\"a\", \"b\"") && two.contains("Consoles"))
        // 보고를 그대로 옮기지 않고 검토한 뒤 알리라는 지시가 알림과 lead 안내 둘 다에 있다.
        for text in [one, two, BoardTools.leadPrompt] {
            #expect(text.contains("review") && text.contains("could not confirm") && text.contains("send_to_console"))
        }
        #expect(!two.contains("\n"))
        #expect(BoardTools.leadPrompt.contains(WorkerReport.tag) && BoardTools.workerPrompt.contains("tells the lead"))
    }

    @Test func deliverOnlyWhenLeadIsFreeAndHasNoDraft() {
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WorkerReport.canDeliver(leadStatus: .idle, leadIdleSince: t, lastUserKey: nil))
        #expect(WorkerReport.canDeliver(leadStatus: .done, leadIdleSince: t, lastUserKey: t.addingTimeInterval(-5)))
        // 쉬기 시작한 뒤에 쳤으면 쓰다 만 글이 있을 수 있다.
        #expect(!WorkerReport.canDeliver(leadStatus: .idle, leadIdleSince: t, lastUserKey: t.addingTimeInterval(5)))
        for st: NodeStatus? in [.working, .waiting, .starting, .exited, nil] {
            #expect(!WorkerReport.canDeliver(leadStatus: st, leadIdleSince: t, lastUserKey: nil))
        }
    }

    /// 입력칸이 비어 보이면 쳤다 지웠어도 넣는다. 글이 보이면 예전처럼 친 시각으로 본다(회색 제안일 수 있다).
    @Test func emptyInputBoxUnblocksDelivery() {
        let t = Date(timeIntervalSince1970: 1_000_000)
        #expect(WorkerReport.canDeliver(leadStatus: .idle, leadIdleSince: t, lastUserKey: t.addingTimeInterval(5), draft: ""))
        #expect(!WorkerReport.canDeliver(leadStatus: .idle, leadIdleSince: t, lastUserKey: t.addingTimeInterval(5), draft: "띠 만 먼저"))
        #expect(WorkerReport.canDeliver(leadStatus: .idle, leadIdleSince: t, lastUserKey: t.addingTimeInterval(-5), draft: "띠 만 먼저"))
        #expect(!WorkerReport.canDeliver(leadStatus: .idle, leadIdleSince: t, lastUserKey: t.addingTimeInterval(5), draft: nil))
        #expect(!WorkerReport.canDeliver(leadStatus: .working, leadIdleSince: t, lastUserKey: nil, draft: ""))
    }

    /// 떠 있는 claude lead 두 개의 실제 화면(2026-12-11)에서 입력칸을 읽는다.
    @Test func readsClaudeInputBox() {
        let border = String(repeating: "─", count: 60)
        let empty = ["⏺ 결 론 : 넘 겼 습 니 다 .", "  - 확 인  방 법 : 콘 솔 이  끝 나 면", "✻ Crunched for 7s · done 11:52 AM", "   ",
                     "※ recap: 넣 는  중 이 고 ,", border, "❯ ", border,
                     "  Opus 5.5  46% (93k)  test/always-sale-mock*", "  ⏵⏵ bypass permissions on (shift+tab to cycle) · ← 3 agents"]
        #expect(WorkerReport.inputDraft(screenLines: empty) == "")
        let typed = ["⏺ 띠 에 만  할 까 요 ?", "✻ Crunched for 4s · done 12:14 PM", "        new task? /clear to save 186k tokens",
                     border, "❯ 띠 만  먼 저  진 행 해 봐 ", border, "  Opus 5.5  92% (185k)  preview*"]
        #expect(WorkerReport.inputDraft(screenLines: typed) == "띠 만  먼 저  진 행 해 봐")
        // 여러 줄 글: 둘째 줄부터는 들여쓰기만 있다.
        #expect(WorkerReport.inputDraft(screenLines: [border, "❯ 첫 줄", "  둘째 줄", border, "status"]) == "첫 줄\n둘째 줄")
        // 입력칸이 없는 화면(선택 화면, codex, 셸)은 모른다.
        #expect(WorkerReport.inputDraft(screenLines: ["Do you want to proceed?", "❯ 1. Yes", "  2. No"]) == nil)
        #expect(WorkerReport.inputDraft(screenLines: [border, "› Ask Codex", border]) == nil)
        #expect(WorkerReport.inputDraft(screenLines: []) == nil)
    }

    /// 마우스·초점 보고와 자동 응답은 친 글이 아니다(마우스만 지나가도 lead 알림이 막히던 문제).
    @Test func terminalReportsAreNotUserTyping() {
        func report(_ s: String) -> Bool { TerminalReport.isReportOnly(Array(s.utf8)) }
        let esc = "\u{1b}"
        // 마우스: SGR 움직임·누름·뗌, urxvt, X10.
        #expect(report("\(esc)[<35;12;7M"))
        #expect(report("\(esc)[<0;12;7M\(esc)[<0;12;7m"))
        #expect(report("\(esc)[64;12;7M"))
        #expect(TerminalReport.isReportOnly([0x1b, 0x5b, 0x4d, 0x20, 0x2c, 0x27]))
        // 초점 들어옴·나감.
        #expect(report("\(esc)[I") && report("\(esc)[O"))
        // 질의 응답: 커서 위치, 상태, 장치 속성, 창 크기, 모드, kitty 키보드, 색(OSC), DCS.
        #expect(report("\(esc)[24;80R") && report("\(esc)[0n") && report("\(esc)[?1;2c") && report("\(esc)[>0;276;0c"))
        #expect(report("\(esc)[8;24;80t") && report("\(esc)[?2026;2$y") && report("\(esc)[?0u"))
        #expect(report("\(esc)]11;rgb:1e1e/1e1e/1e1e\(esc)\\") && report("\(esc)]4;1;rgb:ff/00/00\u{07}"))
        #expect(report("\(esc)P1$r0m\(esc)\\"))
        // 친 글: 글자, 한글, Enter, 지우기, Esc, 화살표, 이동 키, 기능 키, kitty 키, 붙여넣기.
        for typed in ["a", "안녕", "\r", "\u{7f}", esc, "\(esc)[A", "\(esc)OA", "\(esc)[1;5C", "\(esc)[3~", "\(esc)[Z",
                      "\(esc)[1;2R", "\(esc)[97;5u", "\(esc)[200~hello\(esc)[201~", "\(esc)b"] {
            #expect(!report(typed), "\(typed.debugDescription)")
        }
        // 보고에 글자가 섞이면 친 것으로 본다.
        #expect(!report("\(esc)[Ix") && !report("y\(esc)[<35;1;1M"))
    }

    @Test func queueGroupsPerLeadOnce() {
        let lead = UUID(), other = UUID(), a = UUID(), b = UUID()
        var q = WorkerReport.Queue()
        q.add(worker: a, lead: lead)
        q.add(worker: b, lead: lead)
        q.add(worker: a, lead: lead)
        q.add(worker: b, lead: other)
        #expect(q.pending[lead] == [a, b])
        q.prune { $0 != other }
        #expect(q.pending[other] == nil)
        #expect(q.take(lead: lead) == [a, b])
        #expect(q.take(lead: lead).isEmpty && q.pending.isEmpty)
    }
}
