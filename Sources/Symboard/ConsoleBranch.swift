import AppKit
import SymboardCore

/// 대화 갈래: claude 콘솔 A 의 대화를 복사해 옆에 A-1 을 연다(ConsoleFork). A 의 대화는 그대로 둔다.
/// A 와 같은 폴더에서 돈다(사용자 결정: 갈래도 A 와 같은 곳에서 작업한다).
extension MainWindowController {
    /// 갈래를 열 수 있는 콘솔인지: 보관하지 않은 claude 콘솔.
    func canBranch(_ nodeID: UUID) -> Bool {
        guard let spec = model.node(nodeID)?.terminal else { return false }
        return spec.agent == .claude && spec.archived == nil
    }

    /// quote 가 있으면 그 부분을 묻는 첫 질문을 바로 보낸다. 없으면 빈 입력 칸으로 둔다.
    func branchConsole(from nodeID: UUID, quote: String?) {
        guard canBranch(nodeID), let parent = model.node(nodeID), let spec = parent.terminal,
              let wsID = model.workspaceID(containing: nodeID) else { return }
        let profile = spec.profileID.flatMap { id in model.state.profiles.first { $0.id == id } }
        let configDir = profile?.agent == .claude ? profile?.configDir : nil
        // 아직 한 마디도 안 한 콘솔은 기록 파일이 없어 복사할 대화가 없다.
        guard let sid = spec.sessionID, LaunchPlanner.claudeSessionExists(sessionID: sid, cwd: spec.cwd, configDir: configDir) else {
            chrome.flash(L("Nothing to branch yet. Talk to this console first."))
            return
        }
        if model.selectedWorkspace.id != wsID { model.selectWorkspace(wsID) }
        // 권한 모드 같은 인자와 계정은 원본을 따른다. 계정이 다르면 원본 기록을 찾지 못한다.
        var child = TerminalSpec(agent: .claude, extraArgs: spec.extraArgs, cwd: spec.cwd, profileID: spec.profileID)
        child.forkFrom = sid
        let used = Set(model.selectedWorkspace.nodes.filter { $0.kind == .terminal }.map(\.title))
        let name = ConsoleFork.childName(parent: parent.displayTitle, used: used)
        let size = CGSize(width: parent.frame.w, height: parent.frame.h)
        let f = sideFrame(w: size.width, h: size.height, near: nodeID)
        let node = addTerminal(spec: child, at: Point(x: f.x, y: f.y), size: size, title: name,
                               applyActiveProfile: false, focus: true)
        glideReveal([f], zoomIn: true)
        model.mutateWorkspace(wsID) { $0.links = ($0.links ?? []) + [NodeLink(from: nodeID, to: node.id, style: NodeLink.forkStyle)] }
        currentCanvas?.layoutLinks()
        guard let quote = quote.flatMap({ ConsoleFork.cleanQuote($0) }) else { return }
        let prompt = ConsoleFork.prompt(quote: quote)
        whenReady(node.id, timeout: 45) { [weak self] status in
            guard let self, let s = self.model.sessions.session(for: node.id), status != .exited else { return }
            // 폴더 신뢰 같은 질문을 기다리면 Enter 가 그 답이 되니 보내지 않는다.
            guard status != .waiting else {
                self.chrome.flash(L("%@ is waiting for an answer, so the question was not sent.", name))
                return
            }
            s.sendText(prompt, submit: true)
        }
    }
}
