import AppKit
import SymboardCore

/// 콘솔의 링크를 웹 타일로 연다(15차).
/// - Cmd+클릭: 그 콘솔과 선으로 이은 웹 타일(없으면 옆에 새로). Cmd+Shift+클릭: 기본 브라우저.
/// - claude 가 답에 링크를 쓰면 세션 기록(JSONL)에서 읽어 같은 웹 타일에 자동으로 연다(설정에서 끔).
/// - 부모·하위 콘솔 중 하나가 이미 띄운 주소는 다른 쪽이 다시 말해도 타일을 또 만들지 않는다.
@MainActor
final class WebLinkOpener {
    unowned let controller: MainWindowController
    private var model: AppModel { controller.model }
    /// 콘솔마다 세션 기록에 나온 주소(Cmd+클릭한 조각을 온전한 주소로 되돌릴 때 쓴다).
    private var known: [UUID: [String]] = [:]
    /// 콘솔마다 이미 자동으로 연 주소. 같은 주소를 다시 말해도 또 열지 않는다.
    private var autoOpened: [UUID: Set<String>] = [:]
    private var timer: Timer?

    init(controller: MainWindowController) { self.controller = controller }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
    }

    // MARK: 클릭

    /// 콘솔 줄에서 Cmd+클릭한 자리. 그림 경로 → 이미지 타일, 있는 파일·폴더 경로 → Finder, 주소 → 웹 타일 순으로 본다.
    func commandClick(text: String, index: Int, in consoleID: UUID, external: Bool) {
        if let path = ConsoleImageLinks.path(at: index, in: text) {
            openImage(path, from: consoleID, external: external)
            return
        }
        // 실제로 있는 경로만 Finder 로. 없으면 `/content` 같은 주소 조각일 수 있어 웹 주소로 넘긴다.
        let path = ConsoleImageLinks.filePath(at: index, in: text)
        if let path, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            return
        }
        if let url = ConsoleWebLinks.url(at: index, in: text, known: known[consoleID] ?? []) {
            open(url, from: consoleID, external: external)
            return
        }
        // 폴더가 둘 이상 든 경로인데 없으면(임시 폴더가 지워진 경우 등) 알린다. `/always` 같은 한 마디는 조용히 둔다.
        if let path, path.dropFirst().contains("/") {
            controller.chrome.flash(String(format: L("File not found: %@"), (path as NSString).lastPathComponent))
        }
    }

    /// external 이면 기본 브라우저, 아니면 콘솔과 이은 웹 타일.
    func open(_ url: String, from consoleID: UUID, external: Bool) {
        if external {
            if let u = URL(string: WebAddress.normalize(url)) { NSWorkspace.shared.open(u) }
            return
        }
        showInTile(url, from: consoleID, focus: true)
    }

    // MARK: 웹 타일

    /// 콘솔과 선으로 이은 웹 타일에 주소를 연다. 없으면 콘솔 옆에 새로 놓고 잇는다.
    /// focus 면 타일을 고르고 화면을 그리로 옮긴다(Cmd+클릭). 자동 열기는 보던 화면을 그대로 둔다.
    @discardableResult
    func showInTile(_ url: String, from consoleID: UUID, focus: Bool) -> Bool {
        guard let wsID = model.workspaceID(containing: consoleID),
              let ws = model.state.workspaces.first(where: { $0.id == wsID }) else { return false }
        let address = WebAddress.normalize(url)
        let canvas = controller.existingCanvas(for: wsID)
        let linked = (ws.links ?? []).filter { $0.from == consoleID && $0.style == ConsoleWebLinks.linkStyle }
            .compactMap { l in ws.nodes.first { $0.id == l.to && $0.kind == .web } }
        // 같은 무리(부모·하위 콘솔)의 다른 콘솔이 이미 띄운 페이지면 타일을 또 만들지 않는다.
        // 자동 열기는 그대로 두고, Cmd+클릭이면 그 타일의 그 탭으로 간다.
        let tabsOf: (UUID) -> [String]? = { id in
            if let web = canvas?.nodeViews[id]?.content as? WebContent { return web.state.tabs }
            return ws.nodes.first { $0.id == id && $0.kind == .web }.map { $0.tabs ?? [$0.text ?? ""] }
        }
        if let hit = ConsoleWebLinks.familyTile(showing: address, from: consoleID, links: ws.links ?? [], tabs: tabsOf) {
            guard focus else { return false }
            if let web = canvas?.nodeViews[hit.tile]?.content as? WebContent {
                web.select(hit.tab)
            } else {
                model.mutateNode(hit.tile) { n in
                    let tabs = n.tabs ?? [n.text ?? ""]
                    n.activeTab = hit.tab
                    if tabs.indices.contains(hit.tab) { n.text = tabs[hit.tab] }
                }
            }
            reveal(hit.tile, in: wsID)
            return true
        }
        if let tile = linked.last {
            if let web = canvas?.nodeViews[tile.id]?.content as? WebContent {
                web.open(address)
            } else {
                // 아직 화면이 없는 작업공간: 저장된 탭에만 더한다.
                model.mutateNode(tile.id) { n in
                    var tabs = n.tabs ?? [n.text ?? ""]
                    if let i = tabs.firstIndex(of: address) { n.activeTab = i }
                    else if tabs.count == 1, tabs[0].isEmpty { tabs[0] = address; n.activeTab = 0 }
                    else { tabs.append(address); n.activeTab = tabs.count - 1 }
                    n.tabs = tabs
                    n.text = address
                }
            }
            if focus { reveal(tile.id, in: wsID) }
            return true
        }
        // 새 타일은 지금 보는 작업공간에만 놓는다(자리 찾기가 보는 작업공간 기준).
        guard wsID == model.selectedWorkspace.id else { return false }
        let f = controller.besideFrame(w: 900, h: 620, near: consoleID)
        let node = BoardNode(kind: .web, frame: f, title: "Web", text: address)
        var withTabs = node
        withTabs.tabs = [address]
        model.addNode(withTabs, to: wsID)
        model.mutateWorkspace(wsID) { w in
            var links = w.links ?? []
            links.append(NodeLink(from: consoleID, to: node.id, style: ConsoleWebLinks.linkStyle))
            w.links = links
        }
        canvas?.reloadNodes()
        canvas?.layoutLinks()
        if focus { reveal(node.id, in: wsID) }
        return true
    }

    func reveal(_ id: UUID, in wsID: UUID) {
        guard wsID == model.selectedWorkspace.id, let n = model.node(id) else { return }
        controller.currentCanvas?.select(id)
        controller.glideReveal([n.frame])
    }

    // MARK: 자동 열기

    /// claude 콘솔의 세션 기록에서 새 답을 읽어 주소를 모은다. 처음 읽는 기록(앱을 켰을 때 등)은 모으기만 하고 열지 않는다.
    /// 파일 읽기와 JSON 풀기는 메인 밖 한 줄 큐(`reader`)에서 하고, 주소를 여는 것만 메인에서 한다.
    private func poll() {
        guard !polling else { return }
        var jobs: [(id: UUID, path: String)] = []
        for ws in model.state.workspaces {
            for n in ws.nodes where n.kind == .terminal {
                guard let spec = n.terminal, spec.agent == .claude, let path = Self.transcriptPath(spec, model: model) else { continue }
                jobs.append((n.id, path))
            }
        }
        polling = true
        let reader = self.reader
        DispatchQueue.global(qos: .utility).async {
            let found = reader.read(jobs)
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.polling = false
                    self.apply(found, live: Set(jobs.map(\.id)))
                }
            }
        }
    }

    private var polling = false
    private let reader = TranscriptReader()

    private func apply(_ found: [TranscriptReader.Found], live: Set<UUID>) {
        let auto = ConsoleWebLinks.autoOpen(Prefs.shared)
        for f in found {
            ConsoleWebLinks.remember(f.urls, in: &known[f.id, default: []])
            if f.firstRead {
                autoOpened[f.id, default: []].formUnion(f.urls)
                continue
            }
            guard auto, let wsID = model.workspaceID(containing: f.id) else { continue }
            for u in f.urls where !autoOpened[f.id, default: []].contains(u) {
                autoOpened[f.id, default: []].insert(u)
                if showInTile(u, from: f.id, focus: false), wsID == model.selectedWorkspace.id {
                    controller.chrome.flash(String(format: L("Opened %@ in a web tile"), u))
                }
            }
        }
        for id in known.keys where !live.contains(id) { known[id] = nil }
        for id in autoOpened.keys where !live.contains(id) { autoOpened[id] = nil }
    }

    /// claude 콘솔의 세션 기록 파일. 세션 id 를 아직 모르면 nil.
    static func transcriptPath(_ spec: TerminalSpec, model: AppModel) -> String? {
        guard spec.agent == .claude, let sid = spec.sessionID else { return nil }
        let profile = spec.profileID.flatMap { pid in model.state.profiles.first { $0.id == pid } }
        let base = (profile?.agent == .claude ? profile?.configDir : nil) ?? (NSHomeDirectory() + "/.claude")
        return "\(base)/projects/\(LaunchPlanner.claudeProjectDirName(for: LaunchPlanner.resolvedPath(spec.cwd)))/\(sid).jsonl"
    }
}

/// 세션 기록 따라 읽기를 메인 밖에서 한다. 한 번에 하나의 읽기만 돌므로(`polling`) 잠금은 겹침을 막는 안전장치다.
final class TranscriptReader: @unchecked Sendable {
    struct Found: Sendable {
        let id: UUID
        let urls: [String]
        let firstRead: Bool
    }

    /// 처음 읽을 때 끝에서 이만큼만 본다. 앱을 켤 때 이미 있던 주소는 열지 않으므로(15차) 오래된 부분은 필요 없다.
    static let firstReadLimit: UInt64 = 1 << 20
    private var tails: [UUID: ChatTail] = [:]
    private let lock = NSLock()

    func read(_ jobs: [(id: UUID, path: String)]) -> [Found] {
        lock.lock(); defer { lock.unlock() }
        var out: [Found] = []
        var live = Set<UUID>()
        for job in jobs {
            live.insert(job.id)
            let old = tails[job.id]
            let firstRead = old == nil || old?.path != job.path
            var tail = firstRead ? ChatTail(path: job.path, firstReadLimit: Self.firstReadLimit) : old!
            let fresh = tail.readNew()
            tails[job.id] = tail
            let urls = fresh.filter { $0.role == "assistant" }.flatMap { ConsoleWebLinks.urls(in: $0.text) }
            if !urls.isEmpty { out.append(Found(id: job.id, urls: urls, firstRead: firstRead)) }
        }
        for id in tails.keys where !live.contains(id) { tails[id] = nil }
        return out
    }
}
