import AppKit
import SymboardCore

/// 보드 도구 처리(8차 3번): list_consoles, spawn_console, send_to_console, read_console, close_console.
/// 부른 콘솔(caller)이 든 작업공간에서 일한다.
extension MainWindowController {
    func startBoardTools() {
        let server = model.boardTools
        server.handler = { [weak self] caller, tool, args, reply in
            guard let self else { reply("Symboard window is gone", true); return }
            self.handleBoardTool(caller: UUID(uuidString: caller), tool: tool, args: args, reply: reply)
        }
        server.start()
    }

    private func consoles(in wsID: UUID) -> [BoardNode] {
        model.state.workspaces.first { $0.id == wsID }?.nodes.filter { $0.kind == .terminal } ?? []
    }

    private func console(named name: String, in wsID: UUID) -> BoardNode? {
        let n = name.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "@")).lowercased()
        return consoles(in: wsID).first { $0.title.lowercased() == n }
    }

    private func statusText(_ id: UUID) -> String {
        if model.node(id)?.terminal?.archived != nil { return "archived" }
        return model.sessions.status(of: id)?.pillText.lowercased() ?? "stopped"
    }

    func handleBoardTool(caller: UUID?, tool: String, args: [String: Any], reply: @escaping (String, Bool) -> Void) {
        let wsID = caller.flatMap { model.workspaceID(containing: $0) } ?? model.selectedWorkspace.id
        let ws = model.state.workspaces.first { $0.id == wsID } ?? model.selectedWorkspace
        func str(_ k: String) -> String { (args[k] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

        switch tool {
        case "list_consoles":
            let rows = consoles(in: wsID).map { n -> String in
                let agent = AgentCatalog.choice(for: n.terminal).id
                let group = n.teamID.flatMap { t in ws.teams.first { $0.id == t }?.name }.map { " · group \($0)" } ?? ""
                return "\(n.title) · \(agent) · \(statusText(n.id))\(group)\(n.id == caller ? " · (you)" : "")"
            }
            reply(rows.isEmpty ? "No consoles on this board." : rows.joined(separator: "\n"), false)

        case "spawn_console", "hand_off":
            let handoff = tool == "hand_off"
            // 18차: 역할 콘솔. 역할은 claude 로만 열고, 그 역할 콘솔이 이미 있으면 새로 열지 않고 이름을 알려 준다.
            var crew: Crew?
            if !handoff, !str("role").isEmpty {
                guard let c = Crew(rawValue: str("role").lowercased()), c != .ceo else {
                    reply("role must be one of \(Crew.staff.map(\.rawValue).joined(separator: ", "))", true); return
                }
                // 개발(FE·BE)은 CTO 만 연다. 부른 콘솔이 역할 콘솔이면 그 역할이 열 수 있는 것만.
                let callerCrew = caller.flatMap { model.node($0)?.terminal?.crew }.flatMap(Crew.init(rawValue:))
                if let why = Crew.refusal(open: c, caller: callerCrew) { reply(why, true); return }
                // 이미 있는지는 부른 콘솔의 팀 안에서만 본다(같은 보드의 다른 CEO 팀 콘솔에 일을 넘기지 않게).
                let team = caller.map { Crew.team(of: $0, links: ws.links ?? []) }
                // 쉬는 콘솔이 있으면 그것을 쓰고, 모두 바쁘면(CTO 빼고) 한 명 더 연다.
                let mine = consoles(in: wsID).filter { $0.terminal?.crew == c.rawValue && team?.contains($0.id) != false }
                let busy: (BoardNode) -> Bool = { [model] n in
                    ConsoleArchive.isBusy(archived: n.terminal?.archived != nil, status: model.sessions.status(of: n.id))
                }
                switch c.staffing(existing: mine.map { ($0.title, busy($0)) }) {
                case .open:
                    break
                case let .reuse(name, isBusy):
                    let n = mine.first { $0.title == name }
                    let more = isBusy ? " There is only one \(c.rawValue) per team; send_to_console queues the work for when it finishes." : ""
                    reply("The \(c.rawValue) console already exists: \(name) (status: \(n.map { statusText($0.id) } ?? "stopped")). "
                          + "Give it more work with send_to_console(\"\(name)\", ...) instead of opening another.\(more)", true)
                    return
                case let .full(names):
                    reply("All \(names.count) \(c.rawValue) consoles in your team are busy (\(names.joined(separator: ", "))), "
                          + "which is the limit of \(Crew.maxPerRole). Give the work to one of them with send_to_console; it waits until that console finishes.", true)
                    return
                }
                crew = c
            }
            let agent = crew != nil ? "claude" : str("agent").isEmpty && handoff ? "claude" : str("agent").lowercased()
            guard ["claude", "codex", "shell"].contains(agent), let choice = AgentCatalog.choice(id: agent) else {
                reply("agent must be claude, codex or shell", true); return
            }
            guard agent == "shell" || AgentCatalog.shared.installed.contains(agent) else {
                reply("\(agent) is not installed on this Mac", true); return
            }
            let prompt = args["prompt"] as? String ?? ""
            if handoff, prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { reply("hand_off needs a prompt", true); return }
            let callerNode = caller.flatMap { model.node($0) }
            let cwd = callerNode?.terminal?.cwd ?? projectPath
            guard SessionManager.folderExists(cwd) else {
                reply("The folder \(cwd) does not exist, so no console was opened. Ask the user to open a folder in Symboard.", true); return
            }
            let open = { [weak self] in
                guard let self else { return }
                self.openAgentConsole(caller: caller, wsID: wsID, choice: choice, agent: agent, cwd: cwd,
                                      name: str("name").isEmpty ? (crew?.consoleName ?? "") : str("name"), group: str("group"),
                                      prompt: prompt, card: handoff ? (str("title"), prompt) : nil, crew: crew, reply: reply)
            }
            // 9차 5번: 이어 띄우기 단계·개수 제한. 넘으면 사용자에게 묻는다.
            let links = ws.links ?? []
            let consoleIDs = Set(consoles(in: wsID).map(\.id))
            let depth = caller.map { AgentLimits.depth(of: $0, links: links, isConsole: { consoleIDs.contains($0) }) } ?? 0
            let opened = AgentLimits.openedCount(consoles: Array(consoleIDs), links: links)
            guard let why = AgentLimits.exceeded(callerDepth: depth, opened: opened,
                                                 maxDepth: AgentLimits.maxDepth(Prefs.shared), maxOpened: AgentLimits.maxOpened(Prefs.shared)) else {
                open(); return
            }
            let shown = AgentLimits.exceeded(callerDepth: depth, opened: opened, maxDepth: AgentLimits.maxDepth(Prefs.shared),
                                             maxOpened: AgentLimits.maxOpened(Prefs.shared), localized: true) ?? why
            askToExceed(L("%@ wants to open another console: %@.", callerNode?.displayTitle ?? L("An agent"), shown), allow: open) {
                reply("The user did not allow another console (\(why)). Do not retry; tell the user.", true)
            }

        case "show_references":
            guard let items = ReferenceBoard.parse(args["items"]) else {
                reply("show_references needs 2-\(ReferenceBoard.maxItems) items, each with an http(s) url and a label", true); return
            }
            if model.selectedWorkspace.id != wsID { model.selectWorkspace(wsID) }
            let size = ReferenceBoard.footprint(count: items.count)
            let area = besideFrame(w: size.w, h: size.h, near: caller)
            let title = str("title")
            var ids: [UUID] = []
            for (i, item) in items.enumerated() {
                let f = ReferenceBoard.frame(index: i, origin: Point(x: area.x, y: area.y))
                let node = BoardNode(kind: .web, frame: f, title: title.isEmpty ? item.label : "\(title) · \(item.label)", text: item.url)
                var withTabs = node
                withTabs.tabs = [item.url]
                withTabs.role = item.note.isEmpty ? nil : item.note
                model.addNode(withTabs, to: wsID)
                ids.append(node.id)
            }
            // 부른 콘솔에서 웹 선으로 잇는다. 같은 주소를 콘솔이 다시 말해도 새 타일 대신 이 타일을 보여 준다.
            if let caller {
                model.mutateWorkspace(wsID) { w in
                    w.links = (w.links ?? []) + ids.map { NodeLink(from: caller, to: $0, style: ConsoleWebLinks.linkStyle) }
                }
            }
            currentCanvas?.reloadNodes()
            currentCanvas?.layoutLinks()
            if let caller { currentCanvas?.select(caller) }
            glideReveal([area])
            reply("Opened \(items.count) references side by side: " + items.map(\.label).joined(separator: ", ") + ".", false)

        case "add_note":
            let text = args["text"] as? String ?? ""
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { reply("add_note needs text", true); return }
            if model.selectedWorkspace.id != wsID { model.selectWorkspace(wsID) }
            let id = placeCard(text: text, title: str("title").isEmpty ? "Note" : str("title"),
                               colorHex: Self.noteColors[str("color").lowercased()] ?? Self.noteColors["yellow"]!, near: caller)
            if let caller { currentCanvas?.select(caller) }
            reply("Added a note\(caller.flatMap { model.node($0) }.map { " next to \($0.title)" } ?? "") (\(id.uuidString.prefix(8))).", false)

        case "draw_diagram":
            guard let data = try? JSONSerialization.data(withJSONObject: args),
                  let spec = DiagramSpec.parse(String(decoding: data, as: UTF8.self)) else {
                reply("draw_diagram needs title, nodes [{id, label}] and edges [{from, to}]", true); return
            }
            if model.selectedWorkspace.id != wsID { model.selectWorkspace(wsID) }
            // 부른 콘솔 옆 빈 칸에 그리고, 다 그린 뒤 답한다(곧이어 hand_off 가 와도 상자와 겹치지 않게).
            let size = DiagramMaker.footprint(spec)
            let area = besideFrame(w: size.width, h: size.height, near: caller)
            // 그리는 데 시간이 걸린다. 그동안 함께 온 add_note 가 이 칸에 들어오지 않게 다 그릴 때까지 잡아 둔다.
            let hold = UUID()
            reservedAreas[hold] = area
            diagrams.draw(spec, center: scrollView.visibleCenter, area: area) { [weak self] in
                self?.reservedAreas[hold] = nil
                if let caller { self?.currentCanvas?.select(caller) }
                reply("Drew \"\(spec.title)\": \(spec.nodes.count) boxes, \(spec.edges.count) arrows.", false)
            }

        case "send_to_console":
            guard let n = console(named: str("name"), in: wsID) else { reply("No console named \(str("name"))", true); return }
            guard n.id != caller else { reply("That is your own console", true); return }
            if let why = crossTeam(caller: caller, target: n, ws: ws) { reply(why, true); return }
            let text = args["text"] as? String ?? ""
            // 보관한 콘솔이면 같은 대화로 펼친 뒤, 입력을 받을 수 있게 되면 보낸다(17차).
            if !text.isEmpty, n.terminal?.archived != nil {
                model.sessions.unarchive(n.id)
                whenReady(n.id, timeout: 45) { [weak self] status in
                    guard let self, let s = self.model.sessions.session(for: n.id), status != .exited else {
                        reply("Unarchived \(n.title), but it did not start, so nothing was sent.", true); return
                    }
                    if status == .waiting {
                        reply("Unarchived \(n.title), but it is waiting for the user, so nothing was sent. Try again later.", false); return
                    }
                    self.workerReports.noteSent(worker: n.id, by: caller)
                    s.sendText(text, submit: true)
                    reply("Unarchived \(n.title) (same conversation) and sent.", false)
                }
                return
            }
            guard !text.isEmpty, let s = model.sessions.session(for: n.id) else { reply("Nothing to send or console not running", true); return }
            // 권한 질문 등 사용자를 기다리는 콘솔에 글과 Enter 를 넣으면 기본 선택(Yes)이 골라질 수 있다. 보관·새 콘솔 경로와 같이 막는다.
            if model.sessions.status(of: n.id) == .waiting {
                reply("\(n.title) is waiting for the user, so nothing was sent. Try again later.", false); return
            }
            // 이 일이 끝나면 처음 연 콘솔이 아니라 보낸 콘솔(caller)에 알린다.
            workerReports.noteSent(worker: n.id, by: caller)
            s.sendText(text, submit: true)
            reply("Sent to \(n.title).", false)

        case "read_console":
            guard let n = console(named: str("name"), in: wsID) else { reply("No console named \(str("name"))", true); return }
            let lines = min(400, max(1, (args["lines"] as? Int) ?? Int(str("lines")) ?? 40))
            // 보관한 콘솔은 보관할 때 남긴 화면 끝(보고)을 돌려준다.
            let body = n.terminal?.archived.map { $0.report.components(separatedBy: "\n").suffix(lines).joined(separator: "\n") }
                ?? model.sessions.session(for: n.id)?.transcript(lastLines: lines) ?? ""
            let head = "\(n.title) · status: \(statusText(n.id))\n---\n"
            // claude·codex 는 대체 화면이라 화면 끝은 보이는 30여 줄뿐이다. 멈춰 있으면 대화 기록의 마지막 답 전체를 준다
            // (긴 보고가 잘려 CEO 가 다시 보내 달라고 하던 일). 일하는 중이거나 기록이 없으면 화면 끝 그대로.
            let busy = model.sessions.status(of: n.id).map { $0 == .working || $0 == .starting } ?? true
            guard n.terminal?.archived == nil, !busy, let t = model.handoff.transcript(of: n.id) else { reply(head + body, false); return }
            Task.detached(priority: .userInitiated) {
                let last = HandoffCoordinator.readReply(t).map(BoardTools.lastReplyForRead)
                await MainActor.run { reply(head + (last ?? body), false) }
            }

        case "close_console":
            guard let n = console(named: str("name"), in: wsID) else { reply("No console named \(str("name"))", true); return }
            guard n.id != caller else { reply("You cannot close your own console", true); return }
            if let why = crossTeam(caller: caller, target: n, ws: ws) { reply(why, true); return }
            if model.selectedWorkspace.id == wsID { removeNodes([n.id]) } else { model.removeNode(n.id) }
            reply("Closed \(n.title).", false)

        default:
            reply("Unknown tool \(tool)", true)
        }
    }

    /// 역할 콘솔이 다른 CEO 팀의 역할 콘솔에 보내거나 닫으려 하면 그 이유. 같은 팀이거나 역할 콘솔이 아니면 nil.
    private func crossTeam(caller: UUID?, target n: BoardNode, ws: Workspace) -> String? {
        guard let caller, let callerCrew = model.node(caller)?.terminal?.crew.flatMap(Crew.init(rawValue:)) else { return nil }
        let targetCrew = n.terminal?.crew.flatMap(Crew.init(rawValue:))
        let team = Crew.team(of: caller, links: ws.links ?? [])
        let own = targetCrew.flatMap { t -> String? in
            let names = consoles(in: ws.id).filter { $0.terminal?.crew == t.rawValue && team.contains($0.id) }.map(\.title)
            return names.isEmpty ? nil : names.joined(separator: ", ")
        }
        return Crew.crossTeamRefusal(callerCrew: callerCrew, target: n.title, targetCrew: targetCrew, sameTeam: team.contains(n.id), ownRoleConsole: own)
    }

    static let noteColors = ["yellow": "#C9A227", "blue": "#3D7DCA", "green": "#3E9B63", "pink": "#C2577F", "purple": "#7F5BC2", "gray": "#6B6560"]

    /// 부른 콘솔 옆에 콘솔을 연다(spawn_console·hand_off). card 가 있으면 먼저 프롬프트 카드를 놓고 부른 콘솔 → 카드 → 새 콘솔로 잇는다.
    private func openAgentConsole(caller: UUID?, wsID: UUID, choice: AgentChoice, agent: String, cwd: String, name wanted: String, group g: String,
                                  prompt: String, card: (title: String, prompt: String)?, crew: Crew? = nil,
                                  reply: @escaping (String, Bool) -> Void) {
        guard let ws = model.state.workspaces.first(where: { $0.id == wsID }) else { reply("That board is gone", true); return }
        if model.selectedWorkspace.id != wsID { model.selectWorkspace(wsID) }
        let callerNode = caller.flatMap { model.node($0) }
        let used = Set(consoles(in: wsID).map { $0.title.lowercased() })
        let name = !wanted.isEmpty && !used.contains(wanted.lowercased()) ? wanted : crew?.uniqueName(used: used) ?? nextName()
        var teamID: UUID?
        if !g.isEmpty {
            if let t = ws.teams.first(where: { $0.name.lowercased() == g.lowercased() }) { teamID = t.id }
            else {
                let t = Team(name: g, colorHex: Composer.teamColors[ws.teams.count % Composer.teamColors.count])
                model.mutateWorkspace(wsID) { $0.teams.append(t) }
                teamID = t.id
            }
        }
        // 카드와 새 콘솔은 한 덩어리로 같은 줄에 놓는다(카드 왼쪽, 콘솔 오른쪽). 따로 자리를 찾으면 줄이 바뀌어 멀리 떨어졌다.
        var cardID: UUID?
        let node: BoardNode
        var spec = choice.spec(cwd: cwd)
        spec.openedByAgent = true
        spec.crew = crew?.rawValue
        // 하위 콘솔은 부른 콘솔과 같은 크기로 연다. 부른 콘솔이 없으면 새 콘솔 기본 크기.
        let size = callerNode.map { CGSize(width: $0.frame.w, height: $0.frame.h) } ?? Placement.consoleSize
        if let card {
            let title = card.title.isEmpty ? "Handoff" : card.title
            let text = "\(title) → \(name)\n\n\(card.prompt)"
            let cs = Self.cardSize(for: text)
            let pair = besideFrame(w: cs.width + 40 + size.width, h: max(cs.height, size.height), near: caller)
            cardID = placeCard(text: text, title: title, colorHex: Self.noteColors["yellow"]!, at: Point(x: pair.x, y: pair.y))
            node = addTerminal(spec: spec, at: Point(x: pair.x + cs.width + 40, y: pair.y), size: size, title: name, teamID: teamID, role: crew?.label)
            glideReveal([pair], zoomIn: true)
        } else if caller != nil {
            // 부른 콘솔(lead) 좌우 같은 줄에 놓는다. 다른 콘솔이 막으면 그것을 피해 가장 가까운 빈 칸으로.
            let f = sideFrame(w: size.width, h: size.height, near: caller)
            node = addTerminal(spec: spec, at: Point(x: f.x, y: f.y), size: size, title: name, teamID: teamID, role: crew?.label)
            glideReveal([f], zoomIn: true)
        } else {
            node = addTerminal(spec: spec, at: nil, size: size, title: name, teamID: teamID, role: crew?.label, near: caller)
        }
        model.mutateWorkspace(wsID) { w in
            var links = w.links ?? []
            if let cardID {
                if let caller { links.append(NodeLink(from: caller, to: cardID, style: NodeLink.handoffStyle)) }
                links.append(NodeLink(from: cardID, to: node.id, style: NodeLink.handoffStyle))
            } else if let caller {
                links.append(NodeLink(from: caller, to: node.id, style: NodeLink.spawnedStyle))
            }
            w.links = links
        }
        // 고른 것은 부른 콘솔에 그대로 둔다(명령 바 대상이 바뀌지 않게).
        if let caller { currentCanvas?.select(caller) }
        currentCanvas?.layoutGroups()
        currentCanvas?.layoutLinks()
        let opened = "Opened console \(node.title) (\(agent)\(crew.map { ", role \($0.rawValue)" } ?? ""))\(callerNode.map { " next to \($0.title)" } ?? "")\(cardID == nil ? "" : " with a handoff card")."
        guard !prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { reply(opened, false); return }
        whenReady(node.id, timeout: 45) { [weak self] status in
            guard let self, let s = self.model.sessions.session(for: node.id) else { reply(opened + " It closed before the prompt was sent.", true); return }
            if status == .waiting {
                reply(opened + " It is waiting for the user (for example a folder trust question), so the prompt was not sent. Try send_to_console later.", false)
                return
            }
            if status == .exited {
                reply(opened + " It did not start, so the prompt was not sent.", true)
                return
            }
            s.sendText(prompt, submit: true)
            reply(opened + " Sent the prompt. Use read_console(\"\(node.title)\") to see progress.", false)
        }
    }

    static let cardSize = CGSize(width: 300, height: 240)

    /// 글이 다 보이는 메모 크기. 기본 300x240 에 안 들어가면 높이를 늘리고, 너무 길어지면 폭도 넓힌다.
    /// 칸이 작으면 위아래가 잘려 첫 줄과 끝 줄이 보이지 않았다. 스티키 글 칸 여백(StickyView)과 같은 값으로 잰다.
    static func cardSize(for text: String) -> CGSize {
        let font = Theme.handwriting(size: 17)
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 4
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .paragraphStyle: para]
        // 스티키는 오른쪽 6, 아래 8 을 그림자 자리로 비우고, 글 칸은 좌우 10+5, 위 12, 아래 접힌 모서리 22.
        func height(_ w: CGFloat) -> CGFloat {
            let r = (text as NSString).boundingRect(with: NSSize(width: w - 6 - 30, height: 100_000),
                                                    options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
            return ceil(r.height) + 12 + 22 + 8 + 12
        }
        for w in [cardSize.width, 380, 460] where height(w) <= 560 {
            return CGSize(width: w, height: max(cardSize.height, height(w)))
        }
        return CGSize(width: 460, height: min(1600, height(460)))
    }

    /// 메모 카드(스티커)를 놓는다. 자리를 주지 않으면 기준 노드 옆 빈 칸.
    @discardableResult
    private func placeCard(text: String, title: String, colorHex: String, near: UUID? = nil, at point: Point? = nil) -> UUID {
        let size = Self.cardSize(for: text)
        let f = point.map { Rect(x: $0.x, y: $0.y, w: size.width, h: size.height) }
            ?? besideFrame(w: size.width, h: size.height, near: near)
        var id = UUID()
        addNode(kind: .sticky, size: CGSize(width: f.w, height: f.h), title: title, at: Point(x: f.x, y: f.y)) {
            $0.text = text
            $0.colorHex = colorHex
            id = $0.id
        }
        if point == nil { glideReveal([f]) }
        return id
    }

    /// 제한을 넘는 요청을 사용자에게 묻는다. 2분 안에 답이 없으면 거절로 본다. 다른 확인이 떠 있으면 바로 거절.
    private func askToExceed(_ message: String, allow: @escaping () -> Void, deny: @escaping () -> Void) {
        guard chrome.confirm == nil else { deny(); return }
        var answered = false
        let cf = PendingConfirm(message: message, button: L("Allow once"), action: {
            guard !answered else { return }
            answered = true; allow()
        }, onCancel: {
            guard !answered else { return }
            answered = true; deny()
        })
        chrome.confirm = cf
        DispatchQueue.main.asyncAfter(deadline: .now() + BoardBridge.replyTimeout) { [weak self] in
            guard !answered else { return }
            answered = true
            if self?.chrome.confirm?.id == cf.id { self?.chrome.confirm = nil }
            deny()
        }
    }

    /// 콘솔이 입력을 받을 수 있게 되면(시작 중이 아니면) 부른다. 셸은 프롬프트, claude·codex 는 첫 화면이 뜬 뒤.
    func whenReady(_ id: UUID, timeout: TimeInterval, started: Date = Date(), _ then: @escaping (NodeStatus?) -> Void) {
        let st = model.sessions.status(of: id)
        let waited = Date().timeIntervalSince(started)
        if model.node(id) == nil { then(nil); return }
        if waited > 1.2, let st, st != .starting { then(st); return }
        if waited > timeout { then(st); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            self?.whenReady(id, timeout: timeout, started: started, then)
        }
    }
}
