import AppKit
import SymboardCore

/// 노드 종류마다 다른 본문을 공급한다.
@MainActor
protocol NodeContent: AnyObject {
    var view: NSView { get }
    /// 모델이 바뀌었을 때 화면을 맞춘다.
    func sync(node: BoardNode)
    /// 헤더 메뉴에 넣을 항목.
    func menuItems() -> [NSMenuItem]
    /// 노드를 삭제할 때.
    func teardown()
}

extension NodeContent {
    func sync(node: BoardNode) {}
    func menuItems() -> [NSMenuItem] { [] }
    func teardown() {}
}

/// 캔버스 위 노드 하나: 헤더(끌어서 이동), 본문, 오른쪽 아래 크기 조절 손잡이.
final class NodeView: NSView {
    static let headerHeight: CGFloat = 28
    static let minSize = CGSize(width: 160, height: 90)

    let nodeID: UUID
    unowned let model: AppModel
    weak var canvas: CanvasView?
    let content: NodeContent
    let header = NodeHeaderView()
    private let resizeHandle = ResizeHandleView()
    /// 오케스트레이터 오른쪽 가장자리의 연결 손잡이. 끌어서 그룹·콘솔 위에 놓으면 연결하거나 끊는다.
    /// 이미지 노드에도 붙는다(고른 동안만 보임): 콘솔 위에 놓으면 선으로 잇고 그 콘솔 입력 칸에 그림 경로를 넣는다.
    private let wirePort = WirePortView()

    var isSelected = false {
        didSet {
            updateBorder()
            if !isSelected && editing { setEditing(false) }
            updateFold()
        }
    }

    /// 쉬는 하위 콘솔(다른 콘솔이 열었거나 선을 받는 콘솔)은 머리만 남기고 접는다(고르면 펼친다). 모델의 크기는 그대로 두고 뷰 높이만 줄인다.
    /// 몸통(터미널)은 원래 크기로 두고 잘라 보여서, 접고 펴도 콘솔 크기(PTY)가 바뀌지 않는다.
    private(set) var folded = false
    private var fullHeight: CGFloat = 0
    /// 하위 콘솔을 거느린 부모 콘솔인가. 부모는 쉬어도 접지 않는다(캔버스가 선을 보고 정한다).
    var isParent = false {
        didSet { if isParent != oldValue { updateFold() } }
    }
    /// 부모 콘솔에 선으로 이어진 하위 콘솔인가. 하위 콘솔은 5분 넘게 쉬어야 접는다.
    var isChild = false {
        didSet { if isChild != oldValue { updateFold() } }
    }
    static let childFoldDelay: TimeInterval = 5 * 60

    private func updateFold() {
        // 셸 터미널은 부모 콘솔처럼 쉬어도 접지 않는다(프롬프트에서 기다리는 게 평소 모습이다).
        let spec = model.node(nodeID)?.terminal
        let isShell = spec?.agent == .shell
        // 사람이 연 콘솔은 하위 콘솔이 없어도 접지 않는다. 접는 것은 다른 콘솔이 열었거나 선을 받는 콘솔뿐이다.
        let delegated = isChild || spec?.openedByAgent == true
        var want = isConsoleBody && lastStatus == .idle && !isSelected && !isParent && !isShell && delegated
        if want, isChild {
            let since = model.sessions.statusSince[nodeID] ?? Date()
            want = Date().timeIntervalSince(since) >= Self.childFoldDelay
        }
        guard want != folded else { return }
        folded = want
        resizeHandle.isHidden = folded
        if let node = model.node(nodeID) { frame = foldedRect(CanvasGeometry.viewRect(node.frame)) }
        canvas?.layoutGroups()
    }

    private func foldedRect(_ r: NSRect) -> NSRect {
        fullHeight = r.height
        guard folded else { return r }
        return NSRect(x: r.minX, y: r.minY, width: r.width, height: Self.headerHeight)
    }

    /// 헤더 없이 본문만 보이는 노드(글자·스티키·이미지). 몸통을 끌어 옮기고 두 번 눌러 편집한다.
    let headerless: Bool
    /// 보관한 콘솔 카드로 만든 뷰인가(17차). 모델과 달라지면 캔버스가 뷰를 새로 만든다.
    let isArchivedConsole: Bool
    private let shield = MoveShieldView()
    private(set) var editing = false

    static func isHeaderless(_ kind: NodeKind) -> Bool { [.text, .sticky, .image, .shape].contains(kind) }

    static func make(node: BoardNode, model: AppModel) -> NodeView {
        let content: NodeContent
        switch node.kind {
        case .terminal where node.terminal?.archived != nil: content = ArchivedConsoleContent(node: node, model: model)
        case .terminal: content = TerminalNodeContent(node: node, model: model)
        default: content = NodeContentFactory.make(node: node, model: model)
        }
        return NodeView(node: node, model: model, content: content)
    }

    init(node: BoardNode, model: AppModel, content: NodeContent) {
        self.nodeID = node.id
        self.model = model
        self.content = content
        self.headerless = Self.isHeaderless(node.kind)
        self.isArchivedConsole = node.terminal?.archived != nil
        super.init(frame: CanvasGeometry.viewRect(node.frame))
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        // 콘솔 몸통만 두 모드 모두 어두운 바탕, 다른 카드는 화면 모드 바탕(10차).
        isConsoleBody = node.kind == .terminal && !isArchivedConsole
        layer?.backgroundColor = bodyColor.cgColor

        addSubview(content.view)
        addSubview(header)
        if headerless {
            header.isHidden = true
            layer?.backgroundColor = NSColor.clear.cgColor
            layer?.cornerRadius = 4
            shield.nodeView = self
            addSubview(shield)
        }
        addSubview(resizeHandle)
        if node.kind == .orchestrator || node.kind == .image {
            wirePort.nodeView = self
            addSubview(wirePort)
        }
        header.nodeView = self
        resizeHandle.nodeView = self
        for (b, sel) in [(header.closeButton, #selector(closeClicked)), (header.menuButton, #selector(menuClicked(_:))),
                         (header.chevron, #selector(menuClicked(_:))), (header.restartButton, #selector(restartClicked)),
                         (header.duplicateButton, #selector(duplicateClicked)), (header.clearButton, #selector(clearClicked))] as [(IconButton, Selector)] {
            b.target = self
            b.action = sel
        }
        header.isTerminal = node.kind == .terminal
        header.kindIcon.symbol = LayersList.symbol(node.kind)
        updateBorder()
        layoutParts()
        syncFromModel()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutParts()
    }

    private func layoutParts() {
        let b = bounds
        let top = headerless ? 0 : Self.headerHeight
        header.frame = NSRect(x: 0, y: 0, width: b.width, height: Self.headerHeight)
        let h = folded ? max(fullHeight, b.height) : b.height
        content.view.frame = NSRect(x: 0, y: top, width: b.width, height: max(0, h - top))
        shield.frame = b
        resizeHandle.frame = NSRect(x: b.width - 16, y: b.height - 16, width: 16, height: 16)
        wirePort.frame = NSRect(x: b.width - 18, y: b.midY - 9, width: 18, height: 18)
        header.needsLayout = true
    }

    /// 사라지는 움직임 중에는 클릭을 받지 않는다.
    var isEnabledForHit = true

    override func hitTest(_ point: NSPoint) -> NSView? {
        isEnabledForHit ? super.hitTest(point) : nil
    }

    /// 자리로 미끄러지는 중이면 모델 맞추기가 frame 을 건드리지 않는다.
    var slidingUntil: Date?
    /// 사람이 끌거나 크기를 바꾸는 중. 그동안 다른 노드가 생기거나 지워져 모델 맞추기가 와도 frame 을 옛 자리로 되돌리지 않는다.
    /// 예전에는 끄는 중에 에이전트가 콘솔을 띄우면 끌던 노드가 원래 자리로 튀고, 그대로 놓으면 옮긴 것이 사라졌다.
    var userMoving = false

    func syncFromModel() {
        guard let node = model.node(nodeID) else { return }
        let target = foldedRect(CanvasGeometry.viewRect(node.frame))
        if frame != target, !userMoving, (slidingUntil.map { Date() > $0 } ?? true) { frame = target }
        if header.titleLabel.stringValue != node.displayTitle { header.titleLabel.stringValue = node.displayTitle; header.needsLayout = true }
        header.roleLabel.stringValue = node.role ?? ""
        if let spec = node.terminal {
            header.glyph.choice = AgentCatalog.choice(for: spec)
            // 다른 계정(설정 폴더)으로 띄운 콘솔은 원본처럼 머리에 계정 머리글자("5A")를 붙인다.
            if let pid = spec.profileID, let p = model.state.profiles.first(where: { $0.id == pid }) {
                header.accountBadge.set(text: AccountProfile.initials(p.name), color: Theme.accent, filled: false)
                header.accountBadge.isHidden = false
                header.accountBadge.toolTip = "Account: \(p.name)"
            } else { header.accountBadge.isHidden = true }
            if let perm = PermissionMode.label(for: spec) {
                header.permBadge.set(text: perm, color: Theme.accent, filled: true)
                header.permBadge.isHidden = false
            } else { header.permBadge.isHidden = true }
            header.toolTip = "\(AgentCatalog.choice(for: spec).name) · \((spec.cwd as NSString).abbreviatingWithTildeInPath)"
        }
        header.needsLayout = true
        content.sync(node: node)
    }

    /// 마지막으로 받은 상태. 사용자 답을 기다리면 테두리로 눈에 띄게 한다.
    private var lastStatus: NodeStatus?

    func setStatus(_ status: NodeStatus?) {
        if isArchivedConsole { header.setArchived(); return }
        header.setStatus(status)
        if status != lastStatus {
            lastStatus = status
            updateBorder()
            updateFold()
        } else if isChild, status == .idle, !folded {
            // 하위 콘솔은 쉰 지 5분이 지나야 접으므로, 상태가 그대로여도 매 틱 다시 본다.
            updateFold()
        }
    }

    private var isConsoleBody = false
    private var bodyColor: NSColor { isConsoleBody ? Theme.terminalBackground : Theme.surface }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if !headerless { layer?.backgroundColor = bodyColor.cgColor }
            updateBorder()
        }
    }

    private func updateBorder() {
        if headerless {
            layer?.borderColor = Theme.accent.cgColor
            layer?.borderWidth = isSelected ? 1.5 : 0
            resizeHandle.isHidden = !isSelected
            if wirePort.nodeView != nil { wirePort.isHidden = !isSelected }  // 이미지 노드: 고른 동안만 손잡이
            return
        }
        if lastStatus == .waiting {
            layer?.borderColor = NodeStatus.waiting.color.cgColor
            layer?.borderWidth = 2
            return
        }
        layer?.borderColor = (isSelected ? Theme.accent : Theme.nodeBorder).cgColor
        layer?.borderWidth = isSelected ? 1.5 : 1
    }

    // MARK: 동작

    @objc private func closeClicked() { requestClose() }

    /// 닫기 단추와 Cmd+W 가 같이 쓴다. 돌고 있는 터미널이면 먼저 묻는다.
    func requestClose() {
        if model.node(nodeID)?.kind == .terminal, model.sessions.session(for: nodeID)?.running == true {
            let alert = NSAlert()
            alert.messageText = "Close this terminal?"
            alert.informativeText = "The running process will be terminated."
            alert.addButton(withTitle: "Close")
            alert.addButton(withTitle: "Cancel")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        content.teardown()
        model.removeNode(nodeID)
    }

    @objc private func menuClicked(_ sender: NSView) {
        let menu = NSMenu()
        for item in content.menuItems() { menu.addItem(item) }
        if !menu.items.isEmpty { menu.addItem(.separator()) }
        menu.addItem(ClosureMenuItem(title: L("Rename...")) { [weak self] in self?.rename() })
        menu.addItem(ClosureMenuItem(title: L("Set Role...")) { [weak self] in self?.setRole() })
        if let ws = canvas?.workspace {
            let linkItem = NSMenuItem(title: L("Link To"), action: nil, keyEquivalent: "")
            let lsub = NSMenu()
            for t in ws.teams where ws.nodes.contains(where: { $0.teamID == t.id }) {
                lsub.addItem(ClosureMenuItem(title: L("Group: %@", t.name)) { [weak self] in self?.link(to: t.id) })
            }
            for n in ws.nodes where n.id != nodeID {
                lsub.addItem(ClosureMenuItem(title: n.displayTitle) { [weak self] in self?.link(to: n.id) })
            }
            if ws.links?.contains(where: { $0.from == nodeID || $0.to == nodeID }) == true {
                lsub.addItem(.separator())
                lsub.addItem(ClosureMenuItem(title: L("Remove Links")) { [weak self] in
                    guard let self else { return }
                    self.model.mutateWorkspace(ws.id) { $0.links?.removeAll { $0.from == self.nodeID || $0.to == self.nodeID } }
                    self.canvas?.layoutLinks()
                })
            }
            linkItem.submenu = lsub
            menu.addItem(linkItem)
            if model.node(nodeID)?.kind == .terminal { menu.addItem(backdropMenuItem(ws)) }
            let teamItem = NSMenuItem(title: L("Team"), action: nil, keyEquivalent: "")
            let sub = NSMenu()
            sub.addItem(ClosureMenuItem(title: L("None")) { [weak self] in self?.assignTeam(nil) })
            for t in ws.teams { sub.addItem(ClosureMenuItem(title: t.name) { [weak self] in self?.assignTeam(t.id) }) }
            sub.addItem(.separator())
            sub.addItem(ClosureMenuItem(title: L("New Team...")) { [weak self] in self?.newTeam() })
            teamItem.submenu = sub
            menu.addItem(teamItem)
        }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.height + 2), in: sender)
    }

    @objc private func restartClicked() {
        model.sessions.restart(nodeID)
    }

    @objc private func clearClicked() {
        canvas?.controller?.removeFinishedDescendants(of: nodeID)
    }

    @objc private func duplicateClicked() {
        canvas?.select(nodeID)
        canvas?.controller?.duplicateSelection()
    }

    func rename() {
        guard let node = model.node(nodeID) else { return }
        // 기본 이름을 그대로 두고 확인하면 저장값(영어)을 바꾸지 않는다. 그래야 언어를 바꿔도 따라간다(12차).
        if let name = Prompt.text(title: "Rename node", value: node.displayTitle), name != node.displayTitle {
            model.mutateNode(nodeID) { $0.title = name }
            syncFromModel()
        }
    }

    private func setRole() {
        let current = model.node(nodeID)?.role ?? ""
        if let role = Prompt.text(title: "Role name", message: L("Leave empty to clear."), value: current) {
            model.mutateNode(nodeID) { $0.role = role.isEmpty ? nil : role }
            syncFromModel()
        }
    }

    func link(to target: UUID) {
        guard let ws = canvas?.workspace else { return }
        model.mutateWorkspace(ws.id) { w in
            if w.links?.contains(where: { $0.from == nodeID && $0.to == target }) == true { return }
            w.links = (w.links ?? []) + [NodeLink(from: nodeID, to: target)]
        }
        canvas?.layoutLinks()
    }

    /// 세션 배경 메뉴. 하위 콘솔에서 골라도 그 트리의 맨 위 콘솔에 붙인다.
    private func backdropMenuItem(_ ws: Workspace) -> NSMenuItem {
        let consoles = ws.nodes.filter { $0.kind == .terminal }.map { (id: $0.id, frame: $0.frame) }
        let root = ConsoleOrder.root(of: nodeID, items: consoles, links: ws.links ?? [])
        let current = ws.nodes.first { $0.id == root }?.backdropHex
        let item = NSMenuItem(title: L("Session Background"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let none = ClosureMenuItem(title: L("None")) { [weak self] in self?.setBackdrop(nil, root: root) }
        none.state = current == nil ? .on : .off
        sub.addItem(none)
        sub.addItem(.separator())
        for c in SessionBackdrop.colors {
            let mi = ClosureMenuItem(title: L(c.name)) { [weak self] in self?.setBackdrop(c.hex, root: root) }
            mi.image = Self.swatch(NSColor(hex: c.hex))
            mi.state = current?.caseInsensitiveCompare(c.hex) == .orderedSame ? .on : .off
            sub.addItem(mi)
        }
        item.submenu = sub
        return item
    }

    private static func swatch(_ color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 12, height: 12), flipped: false) { r in
            color.setFill()
            NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3).fill()
            return true
        }
    }

    private func setBackdrop(_ hex: String?, root: UUID) {
        model.mutateNode(root) { $0.backdropHex = hex }
        canvas?.layoutLinks()
    }

    private func newTeam() {
        guard let ws = canvas?.workspace,
              let name = Prompt.text(title: "New team", value: "Team \(ws.teams.count + 1)"), !name.isEmpty else { return }
        let team = Team(name: name, colorHex: Composer.teamColors[ws.teams.count % Composer.teamColors.count])
        model.mutateWorkspace(ws.id) { $0.teams.append(team) }
        assignTeam(team.id)
    }

    private func assignTeam(_ id: UUID?) {
        model.mutateNode(nodeID) { $0.teamID = id }
        syncFromModel()
        canvas?.layoutGroups()
    }

    /// 편집 중이면 가림막을 치우고 본문에 입력 초점을 준다.
    func setEditing(_ on: Bool) {
        guard headerless else { return }
        editing = on
        shield.isHidden = on
        let box = (content as? HostedContent)?.box
        if on {
            canvas?.select(nodeID)
            // 글 칸은 고칠 때만 TextEditor 가 된다(BoardText). 바로 그리게 해서 글 상자에 초점을 준다.
            box?.editing = true
            content.view.layoutSubtreeIfNeeded()
            if let tv = Self.firstTextView(in: content.view) {
                window?.makeFirstResponder(tv)
            } else if box != nil {
                focusTextViewWhenReady(tries: 10)
            }
        } else {
            if let w = window, let fr = w.firstResponder as? NSView, fr.isDescendant(of: self) { w.makeFirstResponder(canvas) }
            box?.editing = false
        }
    }

    /// SwiftUI 가 TextEditor 를 아직 만들지 않았으면 다음 프레임에 다시 찾아 초점을 준다(길어야 tries 프레임).
    private func focusTextViewWhenReady(tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { [weak self] in
            guard let self, self.editing else { return }
            if let tv = Self.firstTextView(in: self.content.view) { self.window?.makeFirstResponder(tv) }
            else if tries > 1 { self.focusTextViewWhenReady(tries: tries - 1) }
        }
    }

    private static func firstTextView(in v: NSView) -> NSView? {
        if v is NSTextView { return v }
        for s in v.subviews { if let t = firstTextView(in: s) { return t } }
        return nil
    }

    /// 본문 안 그 자리의 스크롤 칸(헤더 없는 노드의 넘친 글). 없으면 nil.
    func innerScrollView(at windowPoint: NSPoint) -> NSScrollView? {
        guard let sv = content.view.superview else { return nil }
        var v = content.view.hitTest(sv.convert(windowPoint, from: nil))
        while let cur = v, cur !== content.view {
            if let s = cur as? NSScrollView { return s }
            v = cur.superview
        }
        return nil
    }

    /// keepMarks: 끌어 고른 노드 묶음 안의 노드를 옮기는 손잡이(머리 줄·가림막)로 눌렀으면 묶음을 풀지 않는다.
    /// 그래야 이어서 끌 때 묶음이 같이 움직인다. 끌지 않고 떼면 손잡이 쪽에서 이 노드 하나만 고른다(finishMove).
    func beginInteraction(keepMarks: Bool = false) {
        // 같은 마우스 누름이 창 감시와 머리 줄·크기 손잡이 mouseDown 에서 두 번 들어온다. 한 번만 처리한다.
        // 두 번 처리하면 오케스트레이터 Connect 중에 연결이 켜졌다 바로 꺼졌다(toggleWire 두 번).
        if let e = NSApp.currentEvent, e.type == .leftMouseDown || e.type == .rightMouseDown {
            if e.timestamp == lastInteractionStamp { return }
            lastInteractionStamp = e.timestamp
        }
        canvas?.stopRipple(nodeID)
        if keepMarks, isMarked, NSApp.currentEvent.map({ $0.type == .leftMouseDown && $0.clickCount == 1 }) ?? false { return }
        canvas?.select(nodeID)
    }
    private var lastInteractionStamp: TimeInterval = -1

    /// 끌어 고른 노드 묶음(둘 이상)에 들어 있는지.
    var isMarked: Bool { canvas?.markedNodeIDs.contains(nodeID) ?? false }

    /// 끌기를 시작한다. 이 노드가 끌어 고른 묶음 안에 있으면 묶음의 다른 노드도 같이 옮길 준비를 한다.
    func beginMove() {
        moveAnchor = frame.origin
        userMoving = true
        companions = []
        guard let canvas, isMarked else { return }
        for id in canvas.markedNodeIDs where id != nodeID {
            guard let v = canvas.nodeViews[id], !v.isHidden else { continue }
            v.userMoving = true
            companions.append((v, v.frame.origin))
        }
    }
    private var moveAnchor: NSPoint = .zero
    /// 같이 끌리는 다른 노드와 끌기 시작 때 자리.
    private var companions: [(NodeView, NSPoint)] = []
    var movesCompanions: Bool { !companions.isEmpty }

    /// 끌기를 끝낸다. 옮겼으면 묶음 전체 자리를 저장하고, 묶음 안 노드를 끌지 않고 눌렀다 뗐으면 이 노드 하나만 고른다.
    func finishMove(moved: Bool) {
        userMoving = false
        for (v, _) in companions { v.userMoving = false }
        if moved {
            commitFrame()
            for (v, _) in companions { v.commitFrame() }
        } else if isMarked {
            canvas?.select(nodeID)
        }
        if !companions.isEmpty { canvas?.layoutGroups() }
        companions = []
    }

    /// 끌어서 옮긴다. 옆 노드와 줄이 맞으면 그 줄에 붙고 점선이 보인다. Cmd 를 누르고 있으면 붙지 않는다.
    /// 같이 끌리는 노드는 이 노드가 움직인 만큼 똑같이 옮긴다(붙기는 끄는 노드 하나만 본다).
    func moveSnapping(to origin: NSPoint, snap: Bool) {
        let moving = Set(companions.map { ObjectIdentifier($0.0) })
        let snapped = canvas?.snappedOrigin(origin, for: self, excluding: moving, enabled: snap) ?? origin
        setFrameOrigin(snapped)
        let dx = snapped.x - moveAnchor.x, dy = snapped.y - moveAnchor.y
        for (v, o) in companions { v.setFrameOrigin(NSPoint(x: o.x + dx, y: o.y + dy)) }
    }

    /// 머리 줄·가림막을 끄는 중에 부른다. start·origin 은 누를 때의 포인터(보드 좌표)와 노드 자리.
    /// 포인터를 따라 옮기고, 포인터가 보드 가장자리에 닿으면 화면을 그쪽으로 밀면서 노드도 계속 따라가게 한다.
    /// 예전에는 화면 끝에서 멈춰 놓고 화면을 옮긴 뒤 다시 끌어야 했다. 밀기는 손잡이의 mouseUp 에서 멈춘다.
    /// groups: 그룹 안 콘솔일 수 있으면 그룹 틀까지 맞춘다(그룹 틀이 선도 다시 긋는다).
    func followDrag(start: NSPoint, origin: NSPoint, event: NSEvent, groups: Bool) {
        let step = { [weak self] (inWindow: NSPoint, snap: Bool) in
            guard let self, let sv = self.superview else { return }
            let p = sv.convert(inWindow, from: nil)
            self.moveSnapping(to: NSPoint(x: round(origin.x + p.x - start.x), y: round(origin.y + p.y - start.y)), snap: snap)
            if groups || self.movesCompanions { self.canvas?.layoutGroups() } else { self.canvas?.layoutLinks() }
        }
        // Cmd 를 누르고 있으면 붙지 않는다. 화면이 밀릴 때는 이벤트가 없으므로 지금 눌린 키를 본다.
        step(event.locationInWindow, !event.modifierFlags.contains(.command))
        canvas?.startEdgeScroll(margin: CGFloat(CanvasInput.moveEdgeMargin)) { p in
            step(p, !NSEvent.modifierFlags.contains(.command))
        }
    }

    func commitFrame() {
        var r = CanvasGeometry.modelRect(frame)
        // 접힌 동안 옮기면 자리만 바꾸고 높이는 원래대로 둔다.
        if folded, let h = model.node(nodeID)?.frame.h { r.h = h }
        model.mutateNode(nodeID) { $0.frame = r }
    }

    override func mouseDown(with event: NSEvent) {
        beginInteraction()
        super.mouseDown(with: event)
    }
}

/// 노드 헤더. 왼쪽: CLI 글자 배지·꺾쇠(메뉴)·상태 점·이름, 오른쪽: 권한 배지·상태 알약·다시 시작·복제·닫기.
/// 끌면 노드가 움직이고, 이름을 두 번 누르면 이름을 바꾼다.
final class NodeHeaderView: NSView {
    weak var nodeView: NodeView?
    let glyph = GlyphView()
    let chevron = IconButton(symbol: "chevron.down", pointSize: 8)
    let titleLabel = HeaderLabel(labelWithString: "")
    let roleLabel = HeaderLabel(labelWithString: "")
    let statusDot = NSView()
    let statusPill = PillLabel()
    let permBadge = PillLabel()
    /// Cmd 를 누르고 있는 동안 보이는 콘솔 번호(Cmd+1~9).
    let numberBadge = PillLabel()
    let accountBadge = PillLabel()
    /// lead 콘솔이 연 하위 콘솔 요약(17차): "1 WORKING · 2 DONE · 3 ARCHIVED".
    let childrenPill = PillLabel()
    /// 이 콘솔 아래에서 끝나고 쉬는 콘솔을 한꺼번에 지우는 단추. 지울 콘솔이 있을 때만 보인다.
    let clearButton = IconButton(symbol: "xmark.bin")
    let restartButton = IconButton(symbol: "arrow.clockwise")
    let duplicateButton = IconButton(symbol: "plus.square.on.square")
    let closeButton = IconButton(symbol: "xmark")
    let menuButton = IconButton(symbol: "ellipsis")
    let kindIcon: IconButton = { let b = IconButton(pointSize: 12); b.weight = .regular; return b }()
    var isTerminal = false { didSet { applyKind() } }
    private var dragStart: (NSPoint, NSPoint)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = Theme.surface.cgColor }
    }

    /// 만들 때 칠한 바탕색은 그때의 현재 모양(NSAppearance.current)을 따른다. 창에 붙을 때 자기 모양으로 다시 칠한다.
    /// 다른 뷰가 그리는 도중에 노드가 만들어지면 어두운 모드에서도 머리 줄이 흰색으로 남았다.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = Theme.surface.cgColor }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = Theme.surface.cgColor
        titleLabel.font = .systemFont(ofSize: 12, weight: .semibold)
        titleLabel.textColor = Theme.text
        titleLabel.lineBreakMode = .byTruncatingTail
        roleLabel.font = .systemFont(ofSize: 11)
        roleLabel.textColor = Theme.textDim
        roleLabel.lineBreakMode = .byTruncatingTail
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 3.5
        statusDot.isHidden = true
        statusPill.isHidden = true
        permBadge.isHidden = true
        accountBadge.isHidden = true
        numberBadge.isHidden = true
        childrenPill.isHidden = true
        clearButton.isHidden = true
        permBadge.set(text: "AUTO", color: Theme.accent, filled: true)
        kindIcon.contentTintColor = Theme.textDim
        for (b, tip) in [(closeButton, "Close"), (menuButton, "More"), (restartButton, "Restart"), (duplicateButton, "Duplicate"),
                         (chevron, "Menu"), (clearButton, "Remove Finished Consoles")] {
            b.contentTintColor = Theme.textDim
            b.toolTip = tip
        }
        [glyph, chevron, accountBadge, statusDot, titleLabel, numberBadge, roleLabel, permBadge, statusPill, childrenPill, clearButton, restartButton, duplicateButton,
         closeButton, menuButton, kindIcon].forEach(addSubview)
        applyKind()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func applyKind() {
        glyph.isHidden = !isTerminal
        chevron.isHidden = !isTerminal
        restartButton.isHidden = !isTerminal
        duplicateButton.isHidden = !isTerminal
        menuButton.isHidden = isTerminal
        kindIcon.isHidden = isTerminal
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let h = bounds.height
        let mid = { (v: CGFloat) in (h - v) / 2 }
        var x: CGFloat = 8
        if isTerminal {
            glyph.frame = NSRect(x: x, y: mid(18), width: 18, height: 18)
            x += 19
            chevron.frame = NSRect(x: x, y: mid(16), width: 12, height: 16)
            x += 16
            if !accountBadge.isHidden {
                let w = accountBadge.fittingWidth
                accountBadge.frame = NSRect(x: x, y: mid(16), width: w, height: 16)
                x += w + 6
            }
        } else {
            kindIcon.frame = NSRect(x: x + 2, y: mid(14), width: 14, height: 14)
            x += 22
        }
        if !statusDot.isHidden {
            statusDot.frame = NSRect(x: x, y: mid(7), width: 7, height: 7)
            x += 13
        }
        var right = bounds.width - 6
        for b in [closeButton, duplicateButton, restartButton, clearButton, menuButton] where !b.isHidden {
            b.frame = NSRect(x: right - 22, y: mid(20), width: 22, height: 20)
            right -= 23
        }
        right -= 4
        for pill in [statusPill, childrenPill, permBadge] where !pill.isHidden {
            let w = pill.fittingWidth
            pill.frame = NSRect(x: right - w, y: mid(16), width: w, height: 16)
            right -= w + 6
        }
        titleLabel.sizeToFit()
        let tw = min(titleLabel.frame.width, max(10, right - x))
        titleLabel.frame = NSRect(x: x, y: mid(16), width: tw, height: 16)
        var rx = x + tw + 6
        if !numberBadge.isHidden {
            let w = max(16, numberBadge.fittingWidth)
            numberBadge.frame = NSRect(x: rx, y: mid(16), width: w, height: 16)
            rx += w + 6
        }
        roleLabel.frame = NSRect(x: rx, y: mid(15), width: max(0, right - rx), height: 15)
    }

    /// 보관한 콘솔: 상태 알약을 "ARCHIVED" 로, 다시 시작 단추는 숨긴다.
    func setArchived() {
        let text = L("ARCHIVED")
        if statusPill.text != text || statusPill.isHidden {
            statusPill.set(text: text, color: Theme.textDim, filled: false)
            statusPill.isHidden = false
            statusDot.isHidden = true
            restartButton.isHidden = true
            needsLayout = true
        }
    }

    /// 하위 콘솔 요약. 하위가 없으면 숨긴다.
    func setChildren(_ s: ConsoleArchive.ChildSummary) {
        guard s.total > 0 else {
            if !childrenPill.isHidden { childrenPill.isHidden = true; needsLayout = true }
            return
        }
        var parts: [String] = []
        if s.working > 0 { parts.append(L("%d WORKING", s.working)) }
        if s.needsYou > 0 { parts.append(L("%d NEEDS YOU", s.needsYou)) }
        if s.finished > 0 { parts.append(L("%d DONE", s.finished)) }
        if s.archived > 0 { parts.append(L("%d ARCHIVED", s.archived)) }
        let text = parts.joined(separator: " · ")
        let color = s.needsYou > 0 ? NodeStatus.waiting.color : (s.working > 0 ? NodeStatus.working.color : Theme.textDim)
        if childrenPill.text != text || childrenPill.isHidden {
            childrenPill.set(text: text, color: color, filled: false)
            childrenPill.toolTip = L("Consoles this console opened")
            childrenPill.isHidden = false
            needsLayout = true
        }
    }

    /// 끝난 하위 콘솔 지우기 단추. count 가 0 이면 숨긴다.
    func setClearable(_ count: Int) {
        if count > 0 { clearButton.toolTip = L("Remove %d finished consoles it opened (⇧⌘⌫)", count) }
        guard clearButton.isHidden != (count == 0) else { return }
        clearButton.isHidden = count == 0
        needsLayout = true
    }

    /// 콘솔 번호 배지. nil 이면 숨긴다.
    func setNumber(_ n: Int?) {
        if let n { numberBadge.set(text: "\(n)", color: Theme.accent, filled: true) }
        guard numberBadge.isHidden != (n == nil) else { return }
        numberBadge.isHidden = n == nil
        needsLayout = true
    }

    func setStatus(_ status: NodeStatus?) {
        guard let status else {
            statusDot.isHidden = true
            statusPill.isHidden = true
            needsLayout = true
            return
        }
        let paused = nodeView.flatMap { nv in nv.model.sessions.session(for: nv.nodeID)?.paused } ?? false
        let onHold = nodeView.map { $0.model.sessions.pendingResume.contains($0.nodeID) } ?? false
        let wasHidden = statusPill.isHidden
        statusDot.isHidden = false
        statusPill.isHidden = false
        statusDot.layer?.backgroundColor = ((paused || onHold) ? Theme.textDim : status.color).cgColor
        let text = L(onHold ? "ON HOLD" : (paused ? "PAUSED" : status.pillText))
        if statusPill.text != text || wasHidden {
            statusPill.set(text: text, color: (paused || onHold) ? Theme.textDim : status.color, filled: false)
            needsLayout = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let nv = nodeView else { return }
        nv.beginInteraction(keepMarks: true)
        if event.clickCount == 2 {
            dragStart = nil
            if titleLabel.frame.insetBy(dx: -4, dy: -4).contains(convert(event.locationInWindow, from: nil)) { nv.rename() }
            return
        }
        dragStart = (nv.superview!.convert(event.locationInWindow, from: nil), nv.frame.origin)
        moved = false
        nv.beginMove()
    }
    private var moved = false

    override func mouseDragged(with event: NSEvent) {
        guard let nv = nodeView, let (start, origin) = dragStart else { return }
        moved = true
        nv.followDrag(start: start, origin: origin, event: event, groups: true)
    }

    override func mouseUp(with event: NSEvent) {
        nodeView?.canvas?.stopEdgeScroll()
        if dragStart != nil { nodeView?.finishMove(moved: moved) } else { nodeView?.userMoving = false }
        nodeView?.canvas?.clearGuides()
        dragStart = nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }
}

/// 모노 대문자 작은 알약(상태·권한 배지).
final class PillLabel: NSView {
    private(set) var text = ""
    private var color = Theme.textDim
    private var filled = false
    private static let font = NSFont.monospacedSystemFont(ofSize: 9, weight: .bold)

    var fittingWidth: CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: Self.font, .kern: 0.8]).width) + (filled ? 12 : 22)
    }

    func set(text: String, color: NSColor, filled: Bool) {
        self.text = text; self.color = color; self.filled = filled
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        if filled {
            color.withAlphaComponent(0.9).setFill(); path.fill()
        } else {
            color.withAlphaComponent(0.10).setFill(); path.fill()
            color.withAlphaComponent(0.35).setStroke(); path.lineWidth = 1; path.stroke()
            let dot = NSRect(x: 7, y: bounds.midY - 2.5, width: 5, height: 5)
            color.setFill(); NSBezierPath(ovalIn: dot).fill()
        }
        let attrs: [NSAttributedString.Key: Any] = [.font: Self.font, .kern: 0.8, .foregroundColor: filled ? NSColor.white : color]
        let str = NSAttributedString(string: text, attributes: attrs)
        let sz = str.size()
        str.draw(at: NSPoint(x: filled ? (bounds.width - sz.width) / 2 : 15, y: (bounds.height - sz.height) / 2))
    }
}

/// CLI 글자 배지(로고 대신).
final class GlyphView: NSView {
    var choice: AgentChoice? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = choice else { return }
        let col = NSColor(hex: c.colorHex)
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: 5, yRadius: 5)
        col.withAlphaComponent(0.18).setFill(); path.fill()
        col.withAlphaComponent(0.55).setStroke(); path.lineWidth = 1; path.stroke()
        let font = NSFont.monospacedSystemFont(ofSize: c.glyph.count > 1 ? 7.5 : 10, weight: .bold)
        let str = NSAttributedString(string: c.glyph, attributes: [.font: font, .foregroundColor: col])
        let sz = str.size()
        str.draw(at: NSPoint(x: (bounds.width - sz.width) / 2, y: (bounds.height - sz.height) / 2))
    }
}

extension NodeStatus {
    /// 헤더 상태 알약 문구.
    var pillText: String {
        switch self {
        case .starting: return "STARTING"
        case .working: return "RUNNING"
        case .idle: return "READY"
        case .waiting: return "NEEDS YOU"
        case .done: return "DONE"
        case .exited: return "EXITED"
        }
    }
}

/// 헤더 없는 노드 위의 투명 가림막. 누르면 선택, 끌면 이동, 두 번 누르면 편집.
final class MoveShieldView: NSView {
    weak var nodeView: NodeView?
    private var dragStart: (NSPoint, NSPoint)?
    private var moved = false

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // 펜으로 이미지 위에 그릴 때는 본문이 받는다.
        if nodeView?.canvas?.tool == .pen { return nil }
        return super.hitTest(point)
    }

    /// 가림막이 본문을 덮어 스크롤이 보드로만 갔다. 글이 넘쳐 본문에 스크롤 칸이 생겼으면(BoardText) 그쪽으로 넘긴다.
    /// 칸에 들어가는 글이면 스크롤 칸이 없으므로 그대로 보드를 옮긴다.
    override func scrollWheel(with event: NSEvent) {
        if let inner = nodeView?.innerScrollView(at: event.locationInWindow) { inner.scrollWheel(with: event); return }
        super.scrollWheel(with: event)
    }

    override func mouseDown(with event: NSEvent) {
        guard let nv = nodeView, let sv = nv.superview else { return }
        nv.beginInteraction(keepMarks: true)
        if event.clickCount == 2 {
            dragStart = nil
            nv.setEditing(true)
            return
        }
        moved = false
        dragStart = (sv.convert(event.locationInWindow, from: nil), nv.frame.origin)
        nv.beginMove()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let nv = nodeView, let (start, origin) = dragStart else { return }
        moved = true
        // 같이 끌리는 노드가 그룹 안 콘솔일 수 있어 그때는 그룹 틀까지 맞춘다(followDrag 가 본다).
        nv.followDrag(start: start, origin: origin, event: event, groups: false)
    }

    override func mouseUp(with event: NSEvent) {
        nodeView?.canvas?.stopEdgeScroll()
        if dragStart != nil { nodeView?.finishMove(moved: moved) } else { nodeView?.userMoving = false }
        nodeView?.canvas?.clearGuides()
        dragStart = nil
    }
}

final class ResizeHandleView: NSView {
    weak var nodeView: NodeView?
    private var start: (NSPoint, NSSize)?

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.55, alpha: 1).setStroke()
        let p = NSBezierPath()
        p.lineWidth = 1
        for i in 0..<3 {
            let o = CGFloat(i) * 4 + 4
            p.move(to: NSPoint(x: bounds.maxX - 2, y: bounds.maxY - o))
            p.line(to: NSPoint(x: bounds.maxX - o, y: bounds.maxY - 2))
        }
        p.stroke()
    }

    override var isFlipped: Bool { true }

    override func mouseDown(with event: NSEvent) {
        guard let nv = nodeView, let sv = nv.superview else { return }
        nv.beginInteraction()
        start = (sv.convert(event.locationInWindow, from: nil), nv.frame.size)
        nv.userMoving = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let nv = nodeView, let (p0, s0) = start, let sv = nv.superview else { return }
        let p = sv.convert(event.locationInWindow, from: nil)
        // 머리 줄이 없는 노드(글·스티커·이미지·도형)는 작게 둘 수 있다. 160×90 을 걸면 240×60 화살표를 늘리자마자 높이가 튀었다.
        let minSize = nv.headerless ? CGSize(width: 24, height: 16) : NodeView.minSize
        let raw = NSSize(width: max(minSize.width, round(s0.width + p.x - p0.x)),
                         height: max(minSize.height, round(s0.height + p.y - p0.y)))
        // 옆 노드와 가장자리가 맞거나 크기가 같아지면 붙고 안내선이 보인다. Cmd 를 누르고 있으면 붙지 않는다.
        let size = nv.canvas?.snappedSize(raw, for: nv, minSize: minSize, enabled: !event.modifierFlags.contains(.command)) ?? raw
        nv.setFrameSize(size)
        nv.canvas?.layoutGroups()
    }

    override func mouseUp(with event: NSEvent) {
        nodeView?.userMoving = false
        if start != nil { nodeView?.commitFrame() }
        nodeView?.canvas?.clearGuides()
        start = nil
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }
}

extension NodeStatus {
    var color: NSColor {
        switch self {
        case .starting: return Theme.textDim
        case .working: return Theme.accent
        case .idle: return NSColor(hex: "#6FCF97")
        case .waiting: return NSColor(hex: "#E9C46A")
        case .done: return NSColor(hex: "#7AA7E8")
        case .exited: return NSColor(hex: "#B5524A")
        }
    }
}

/// 클로저를 실행하는 메뉴 항목.
final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, keyEquivalent: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: keyEquivalent)
        target = self
    }

    required init(coder: NSCoder) { fatalError() }

    @objc private func fire() { handler() }
}

/// 간단한 입력 창.
enum Prompt {
    static func text(title: String, message: String = "", value: String = "", placeholder: String = "") -> String? {
        let alert = NSAlert()
        // 부르는 쪽이 이미 옮긴 글이어도 L() 은 표에 없는 글을 그대로 돌려준다.
        alert.messageText = L(title)
        alert.informativeText = message.isEmpty ? "" : L(message)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 320, height: 24))
        field.stringValue = value
        field.placeholderString = placeholder
        alert.accessoryView = field
        alert.addButton(withTitle: L("OK"))
        alert.addButton(withTitle: L("Cancel"))
        guard run(alert, focus: field) == .alertFirstButtonReturn else { return nil }
        return field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 창을 띄우고 열리자마자 field 에 초점을 준다(글자는 모두 골라 둔다).
    /// initialFirstResponder 만으로는 NSAlert 가 첫 단추에 초점을 두는 때가 있어, 창이 뜬 뒤 한 번 더 잡는다.
    /// Enter 는 첫 단추(저장), Esc 는 Cancel 단추.
    static func run(_ alert: NSAlert, focus field: NSView) -> NSApplication.ModalResponse {
        alert.layout()
        alert.window.initialFirstResponder = field
        DispatchQueue.main.async {
            alert.window.makeFirstResponder(field)
            (field as? NSTextField)?.selectText(nil)
        }
        return alert.runModal()
    }

    static func multiline(title: String, message: String = "", value: String = "") -> String? {
        let alert = NSAlert()
        // 부르는 쪽이 이미 옮긴 글이어도 L() 은 표에 없는 글을 그대로 돌려준다.
        alert.messageText = L(title)
        alert.informativeText = message.isEmpty ? "" : L(message)
        let scroll = NSTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 420, height: 180)
        let tv = scroll.documentView as! NSTextView
        tv.string = value
        tv.font = .systemFont(ofSize: 13)
        tv.isRichText = false
        alert.accessoryView = scroll
        alert.addButton(withTitle: L("OK"))
        alert.addButton(withTitle: L("Cancel"))
        // 여러 줄 칸은 Enter 가 줄바꿈이라 Cmd+Enter 로 저장한다.
        alert.buttons[0].keyEquivalentModifierMask = .command
        guard run(alert, focus: tv) == .alertFirstButtonReturn else { return nil }
        return tv.string
    }
}


/// 오케스트레이터의 연결 손잡이. 눌러 끌면 보드에 임시 선을 그리고, 놓은 자리의 그룹 틀이나 콘솔에 연결을 켜거나 끈다.
final class WirePortView: NSView {
    weak var nodeView: NodeView?
    private var line: CAShapeLayer?
    private var start: NSPoint = .zero

    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 4, dy: 4)
        Theme.accent.setFill()
        NSBezierPath(ovalIn: r).fill()
        NSColor.white.withAlphaComponent(0.9).setStroke()
        let ring = NSBezierPath(ovalIn: r.insetBy(dx: -1.5, dy: -1.5))
        ring.lineWidth = 1
        ring.stroke()
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with event: NSEvent) {
        guard let canvas = nodeView?.canvas else { return }
        start = canvas.convert(NSPoint(x: bounds.midX, y: bounds.midY), from: self)
        let l = CAShapeLayer()
        l.strokeColor = Theme.accent.cgColor
        l.fillColor = nil
        l.lineWidth = 2
        l.lineDashPattern = [6, 4]
        canvas.wantsLayer = true
        canvas.layer?.addSublayer(l)
        line = l
    }

    override func mouseDragged(with event: NSEvent) {
        guard let canvas = nodeView?.canvas, let l = line else { return }
        let p = canvas.convert(event.locationInWindow, from: nil)
        let path = CGMutablePath()
        path.move(to: start)
        let dx = max(60, abs(p.x - start.x) / 2)
        path.addCurve(to: p, control1: NSPoint(x: start.x + dx, y: start.y), control2: NSPoint(x: p.x - dx, y: p.y))
        CATransaction.begin(); CATransaction.setDisableActions(true)
        l.path = path
        CATransaction.commit()
    }

    override func mouseUp(with event: NSEvent) {
        line?.removeFromSuperlayer()
        line = nil
        guard let nv = nodeView, let canvas = nv.canvas, let c = canvas.controller else { return }
        let p = canvas.convert(event.locationInWindow, from: nil)
        // 콘솔 노드가 그룹 틀 안에 있으므로 콘솔을 먼저 본다. 그룹 머리·여백에 놓으면 그룹 전체.
        // 보이는 콘솔 중 맨 위(subviews 순서)를 고른다. 예전에는 사전 순서로 아무거나 하나 집은 뒤에 종류를 봐서,
        // 콘솔이 스티커·숨은 콘솔과 겹치면 놓친 것으로 나오거나 그룹이 대신 연결됐다.
        let hit = canvas.subviews.reversed().compactMap { $0 as? NodeView }.first {
            $0.nodeID != nv.nodeID && !$0.isHidden && $0.frame.contains(p) && nv.model.node($0.nodeID)?.kind == .terminal
        }
        if nv.model.node(nv.nodeID)?.kind == .image {
            if let v = hit { c.connectImage(nv.nodeID, to: v.nodeID) }
            else { c.chrome.flash(L("Drop on a console to show it the image")) }
            return
        }
        if let v = hit {
            let id = v.nodeID
            c.toggleWire(nv.nodeID, to: id)
            c.chrome.flash(Self.message(c, orch: nv.nodeID, target: id, name: nv.model.node(id)?.title ?? "console"))
        } else if let (id, _) = canvas.groupViews.first(where: { $0.value.frame.contains(p) }) {
            c.toggleWire(nv.nodeID, to: id)
            let name = nv.model.selectedWorkspace.teams.first { $0.id == id }?.name ?? "group"
            c.chrome.flash(Self.message(c, orch: nv.nodeID, target: id, name: name))
        } else {
            c.chrome.flash(L("Drop on a group or a console to wire it"))
        }
    }

    private static func message(_ c: MainWindowController, orch: UUID, target: UUID, name: String) -> String {
        let wired = c.model.selectedWorkspace.links?.contains { $0.from == orch && $0.to == target } ?? false
        return wired ? "Wired \(name)" : "Unwired \(name)"
    }
}

extension NSImage {
    /// 기호 그림을 한 번 비트맵으로 굽는다(성능 점검 2차). 기호 그림은 보드 배율이 바뀔 때마다 새 해상도로 다시 그려져서,
    /// 노드 머리의 단추 그림들이 확대·축소 때 메인 스레드의 약 10% 를 썼다. 4배 해상도로 구워 두면 늘려 보여도 선명하다.
    /// 템플릿 여부를 그대로 두어 단추의 contentTintColor 는 그대로 먹는다.
    func baked(scale: CGFloat = 4) -> NSImage {
        let w = Int((size.width * scale).rounded(.up)), h = Int((size.height * scale).rounded(.up))
        guard w > 0, h > 0, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return self }
        // 판을 열기 전에 pt 크기를 정해야 판이 4배로 늘려 그린다. 뒤에 정하면 기호가 1배로 1/4 칸에만 그려져 단추 그림이 1/4 크기로 보였다.
        rep.size = size
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return self }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        draw(in: NSRect(origin: .zero, size: size), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        let out = NSImage(size: size)
        out.addRepresentation(rep)
        out.isTemplate = isTemplate
        out.accessibilityDescription = accessibilityDescription
        return out
    }
}
