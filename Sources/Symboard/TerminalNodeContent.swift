import AppKit
import SwiftUI
import SymboardCore

/// 터미널 노드 본문. 세션의 SwiftTerm 뷰를 그대로 붙인다.
final class TerminalNodeContent: NSObject, NodeContent {
    let nodeID: UUID
    unowned let model: AppModel
    let container = TerminalContainerView()
    private let exitBanner = NSButton(title: "Process exited - click to restart", target: nil, action: nil)

    var view: NSView { container }

    init(node: BoardNode, model: AppModel) {
        self.nodeID = node.id
        self.model = model
        super.init()
        exitBanner.bezelStyle = .push
        exitBanner.target = self
        exitBanner.action = #selector(restart)
        exitBanner.isHidden = true
        if let s = model.sessions.ensureSession(for: node) {
            container.terminal = s.view
            s.view.onScrolled = { [weak self, weak v = s.view] in
                self?.container.bottomButton.isHidden = !(v?.isScrolledBack ?? false)
            }
            s.view.contextMenuItems = { [weak self] in self?.bodyMenuItems() ?? [] }
            s.onExit = { [weak self] _ in self?.exitBanner.isHidden = false }
            if s.endedWhileAway && !s.running { exitBanner.isHidden = false }
        }
        container.addSubview(exitBanner)
        container.banner = exitBanner
        let bubble = CanvasHostingView(rootView: ResumeBubble { [weak self] yes in
            guard let self else { return }
            self.model.sessions.answerResume([self.nodeID], resume: yes)
        }.localized())
        bubble.isHidden = !model.sessions.pendingResume.contains(node.id)
        container.addSubview(bubble)
        container.bubble = bubble
        resumeObserver = NotificationCenter.default.addObserver(forName: .resumeChanged, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, note.object as? UUID == self.nodeID else { return }
                self.container.bubble?.isHidden = true
            }
        }
    }

    private var resumeObserver: NSObjectProtocol?

    func menuItems() -> [NSMenuItem] {
        [ClosureMenuItem(title: L("Restart Process")) { [weak self] in self?.restart() }] + branchItems() + [
         ClosureMenuItem(title: L("Hand Off To...")) { [weak self] in
             guard let self else { return }
             self.model.handoff.begin(from: self.nodeID)
         },
         ClosureMenuItem(title: L("Add Loop...")) { [weak self] in
             guard let self else { return }
             (NSApp.delegate as? AppDelegate)?.windowController.newLoop(for: self.nodeID)
         }] + archiveItems() + permissionItems()
    }

    /// 본문 우클릭: 고른 글이 있으면 복사·갈래에서 묻기, 없으면 대화 갈래 열기.
    private func bodyMenuItems() -> [NSMenuItem] {
        let view = model.sessions.session(for: nodeID)?.view
        let hasSelection = view?.selectionActive == true && view?.getSelection()?.isEmpty == false
        var items: [NSMenuItem] = []
        if hasSelection {
            items.append(ClosureMenuItem(title: L("Copy")) { [weak view] in
                guard let view else { return }
                NSApp.sendAction(#selector(NSText.copy(_:)), to: view, from: nil)
            })
        }
        return items + branchItems()
    }

    /// 대화 갈래(ConsoleBranch). 고른 글이 있으면 그 부분을 묻는 질문을 바로 보낸다.
    private func branchItems() -> [NSMenuItem] {
        guard let wc = (NSApp.delegate as? AppDelegate)?.windowController, wc.canBranch(nodeID) else { return [] }
        let view = model.sessions.session(for: nodeID)?.view
        let quote = view?.selectionActive == true ? view?.getSelection().flatMap { ConsoleFork.cleanQuote($0) } : nil
        let title = quote == nil ? L("Branch Conversation") : L("Ask in a Branch")
        return [ClosureMenuItem(title: title) { [weak self, weak wc] in
            guard let self else { return }
            wc?.branchConsole(from: self.nodeID, quote: quote)
        }]
    }

    /// 보관(17차): 이 콘솔을 보관하고, 이 콘솔이 연 콘솔이 있으면 끝난 것을 한꺼번에 보관한다.
    private func archiveItems() -> [NSMenuItem] {
        var items: [NSMenuItem] = [ClosureMenuItem(title: L("Archive")) { [weak self] in
            guard let self else { return }
            self.model.sessions.archive(self.nodeID)
        }]
        if let wc = (NSApp.delegate as? AppDelegate)?.windowController, wc.childSummary(of: nodeID).total > 0 {
            items.append(ClosureMenuItem(title: L("Archive Finished Consoles It Opened")) { [weak self, weak wc] in
                guard let self else { return }
                wc?.archiveFinishedChildren(of: self.nodeID)
            })
            items.append(ClosureMenuItem(title: L("Remove Finished Consoles It Opened")) { [weak self, weak wc] in
                guard let self else { return }
                wc?.removeFinishedDescendants(of: self.nodeID)
            })
        }
        return items
    }

    /// claude·codex 노드의 권한 모드 고르기. 바꾸면 같은 대화로 다시 띄운다.
    private func permissionItems() -> [NSMenuItem] {
        guard let spec = model.node(nodeID)?.terminal, spec.agent == .claude || spec.agent == .codex else { return [] }
        let item = NSMenuItem(title: L("Permissions"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        let now = PermissionMode.current(for: spec)
        for mode in PermissionMode.allCases {
            let mi = ClosureMenuItem(title: mode.menuTitle) { [weak self] in
                guard let self, mode != now else { return }
                self.model.mutateNode(self.nodeID) { n in
                    if let t = n.terminal { n.terminal?.extraArgs = mode.apply(to: t) }
                }
                (NSApp.delegate as? AppDelegate)?.windowController.currentCanvas?.nodeViews[self.nodeID]?.syncFromModel()
                self.model.sessions.restart(self.nodeID)
            }
            mi.state = mode == now ? .on : .off
            sub.addItem(mi)
        }
        item.submenu = sub
        return [item]
    }

    @objc private func restart() {
        exitBanner.isHidden = true
        model.sessions.restart(nodeID)
    }
}

/// 다시 열었을 때 노드마다 뜨는 "지난 대화 이어 할까요?" 말풍선.
struct ResumeBubble: View {
    var answer: (Bool) -> Void
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.symAccent)
            Text(L("Resume last conversation?")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.symText)
            Button(L("Yes")) { answer(true) }.buttonStyle(PillButtonStyle(prominent: true)).axName("Yes")
            Button(L("No")) { answer(false) }.buttonStyle(PillButtonStyle()).axName("No")
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .floatingCapsule(radius: 12)
        .fixedSize()
    }
}

final class TerminalContainerView: NSView {
    var terminal: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let t = terminal { addSubview(t, positioned: .below, relativeTo: nil) }
            bottomButton.isHidden = true
            needsLayout = true
        }
    }
    weak var banner: NSView?
    weak var bubble: NSView?
    /// 지난 줄을 보려고 위로 올렸을 때만 보이는 "맨 아래로" 단추.
    let bottomButton: NSButton = {
        let b = NSButton(title: "↓ Bottom", target: nil, action: nil)
        b.bezelStyle = .push
        b.controlSize = .small
        b.font = .systemFont(ofSize: 11, weight: .semibold)
        b.setAccessibilityLabel(L("Scroll to bottom"))
        b.isHidden = true
        return b
    }()

    override init(frame: NSRect) {
        super.init(frame: frame)
        bottomButton.target = self
        bottomButton.action = #selector(scrollToBottom)
        addSubview(bottomButton)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: 확대·축소 중 사진 덮기(성능 점검 2차)

    /// 확대·축소하는 동안 터미널 위에 덮는 직전 화면 사진.
    private var freezeView: SnapshotView?

    /// 사진을 찍을 때의 출력 묶음 수. 지금 값과 다르면 사진이 낡았다(성능 점검 6차).
    private var snapshotOutput = -1

    /// on: 지금 화면을 사진으로 떠서 덮고 터미널 그리기를 멈춘다. off: 사진을 걷고 한 번 다시 그린다.
    /// 화면 밖 터미널은 사진 없이 멈추기만 한다(어차피 보이지 않는다).
    func setFrozen(_ on: Bool) {
        guard let t = terminal as? SymTerminalView else { return }
        if on {
            guard !t.drawingSuspended else { return }
            if !t.visibleRect.isEmpty { capture(scale: nil) }
            t.drawingSuspended = true
        } else {
            unfreeze()
        }
    }

    // MARK: 축소한 보드에서 사진으로 묶어 두기(성능 점검 6차)

    var isFrozen: Bool { (terminal as? SymTerminalView)?.drawingSuspended ?? false }
    var hasSnapshot: Bool { freezeView != nil }
    /// 사진을 찍은 뒤 출력이 왔거나 터미널 크기가 바뀌었다.
    /// 출력 때문에 다시 찍는 것은 한 터미널에 1초에 한 번까지다. 쉬지 않고 출력하는 콘솔이 20개면 매 프레임 낡은 사진이 생겨
    /// 10% 에 가만히 두어도 메인 스레드가 93% 바빴다(성능 점검 7차, 노드 260개 과부하).
    var isSnapshotStale: Bool {
        guard let t = terminal as? SymTerminalView, let snap = freezeView else { return false }
        if snap.frame != t.frame || snapshotOutput < 0 { return true }
        return t.outputCount != snapshotOutput
            && ProcessInfo.processInfo.systemUptime - capturedAt >= TerminalFreeze.recaptureInterval
    }

    /// 사진을 (새로) 찍어 덮고 그리기를 멈춘다. scale: 한 점(pt)당 픽셀, nil 이면 화면 배율(레티나 2).
    func freeze(captureScale scale: CGFloat?) {
        guard let t = terminal as? SymTerminalView else { return }
        capture(scale: scale)
        t.drawingSuspended = true
    }

    /// 다음 확인 때 사진을 새로 찍게 한다(화면 모드가 바뀌어 색이 달라졌을 때).
    func invalidateSnapshot() { snapshotOutput = -1 }
    private var capturedAt: TimeInterval = 0

    /// 사진 없이 그리기만 멈춘다(화면 밖).
    func suspend() {
        (terminal as? SymTerminalView)?.drawingSuspended = true
    }

    func unfreeze() {
        guard let t = terminal as? SymTerminalView, t.drawingSuspended else { return }
        t.drawingSuspended = false
        freezeView?.removeFromSuperview()
        freezeView = nil
    }


    private func capture(scale: CGFloat?) {
        guard let t = terminal as? SymTerminalView, t.bounds.width >= 1, t.bounds.height >= 1 else { return }
        // 그리기를 멈춘 터미널은 draw 가 바로 돌아가 빈 사진이 나온다. 찍는 동안만 잠깐 풀었다가 다시 멈춘다.
        // 풀 때 걸린 다시 그리기 요청은 다음 프레임에 멈춘 draw 가 받아 바로 끝난다.
        let wasSuspended = t.drawingSuspended
        if wasSuspended { t.drawingSuspended = false }
        defer { if wasSuspended { t.drawingSuspended = true } }
        let rep: NSBitmapImageRep?
        if let scale {
            rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(ceil(t.bounds.width * scale)),
                                   pixelsHigh: Int(ceil(t.bounds.height * scale)), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
            rep?.size = t.bounds.size
        } else {
            rep = t.bitmapImageRepForCachingDisplay(in: t.bounds)
        }
        guard let rep, let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return }
        // cacheDisplay 는 찍을 때마다 층 나무를 새로 만들어 한 장에 약 85ms 가 들었다. 터미널 그리기만 바로 부른다(성능 점검 7차).
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        t.nativeBackgroundColor.setFill()
        t.bounds.fill()
        t.draw(t.bounds)
        NSGraphicsContext.restoreGraphicsState()
        let snap = freezeView ?? SnapshotView(frame: t.frame)
        snap.frame = t.frame
        snap.image = rep.cgImage
        if snap.superview == nil { addSubview(snap, positioned: .above, relativeTo: t) }
        freezeView = snap
        snapshotOutput = t.outputCount
        capturedAt = ProcessInfo.processInfo.systemUptime
    }

    @objc private func scrollToBottom() {
        guard let t = terminal as? SymTerminalView else { return }
        t.scrollToBottom()
        window?.makeFirstResponder(t)
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        terminal?.frame = bounds.insetBy(dx: 4, dy: 2)
        if let b = banner {
            b.frame = NSRect(x: (bounds.width - 260) / 2, y: bounds.height - 40, width: 260, height: 28)
        }
        let bs = bottomButton.fittingSize
        bottomButton.frame = NSRect(x: bounds.width - bs.width - 26, y: bounds.height - bs.height - 10, width: bs.width, height: bs.height)
        if let b = bubble {
            let s = b.fittingSize
            b.frame = NSRect(x: bounds.width - s.width - 10, y: 8, width: s.width, height: s.height)
        }
    }

    override func mouseDown(with event: NSEvent) {
        (superview as? NodeView)?.beginInteraction()
        if let t = terminal { window?.makeFirstResponder(t) }
    }
}

/// 비트맵 한 장을 층 내용으로만 보이는 뷰. 확대·축소해도 다시 그리지 않고 GPU 가 늘려 보인다.
final class SnapshotView: NSView {
    var image: CGImage? { didSet { needsDisplay = true } }
    override var wantsUpdateLayer: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError() }
    override func updateLayer() {
        layer?.contents = image
        layer?.contentsGravity = .resize
        // 축소하면 사진을 10분의 1 까지 줄여 보인다. 기본(linear)은 줄일 때 픽셀을 건너뛰어 움직이는 동안 글자가 지글거렸다.
        // trilinear 는 미리 줄여 둔 사진(mipmap)에서 골라 부드럽게 줄인다(성능 점검 6차).
        layer?.minificationFilter = .trilinear
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}
