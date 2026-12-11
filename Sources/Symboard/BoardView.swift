import AppKit
import SymboardCore

/// 캔버스 크기와 원점. 캔버스 좌표 (0,0) 이 문서 뷰 한가운데에 온다.
enum CanvasGeometry {
    static let size: CGFloat = 60_000
    static let origin: CGFloat = size / 2
    static let minZoom: CGFloat = 0.1
    static let maxZoom: CGFloat = 3

    static func viewRect(_ r: Rect) -> NSRect {
        NSRect(x: r.x + origin, y: r.y + origin, width: r.w, height: r.h)
    }

    static func modelRect(_ r: NSRect) -> Rect {
        Rect(x: r.minX - origin, y: r.minY - origin, w: r.width, h: r.height)
    }

    static func modelPoint(_ p: NSPoint) -> Point { Point(x: p.x - origin, y: p.y - origin) }
    static func viewPoint(_ p: Point) -> NSPoint { NSPoint(x: p.x + origin, y: p.y + origin) }
}

/// 이동·확대/축소가 되는 보드. 확대/축소는 NSScrollView 의 magnification 을 쓴다.
final class BoardScrollView: NSScrollView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        allowsMagnification = true
        minMagnification = CanvasGeometry.minZoom
        maxMagnification = CanvasGeometry.maxZoom
        hasHorizontalScroller = false
        hasVerticalScroller = false
        autohidesScrollers = true
        scrollerStyle = .overlay
        drawsBackground = true
        backgroundColor = Theme.canvas
        horizontalScrollElasticity = .none
        verticalScrollElasticity = .none
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Cmd + 스크롤은 확대/축소.
    override func scrollWheel(with event: NSEvent) {
        // 손으로 움직이면 앱이 옮기던 화면 이동(glide)을 멈춘다. 둘이 매 프레임 서로 되돌려 화면이 떨렸다.
        stopGlide()
        if event.modifierFlags.contains(.command) {
            let factor = CanvasInput.zoomFactor(deltaY: event.scrollingDeltaY, precise: event.hasPreciseScrollingDeltas)
            liveZoom(to: liveMagnification * factor, at: convert(event.locationInWindow, from: nil))
            return
        }
        commitLiveZoom()
        super.scrollWheel(with: event)
    }

    /// 손가락 확대·축소. AppKit 기본 처리(매 단계 magnification 을 바꿈) 대신 그림만 키우고 줄였다가 손을 떼면 한 번 맞춘다.
    override func magnify(with event: NSEvent) {
        stopGlide()
        if event.phase == .began || live == nil { liveAnchor = convert(event.locationInWindow, from: nil) }
        if event.magnification != 0 {
            liveZoom(to: liveMagnification * (1 + event.magnification), at: liveAnchor ?? convert(event.locationInWindow, from: nil))
        }
        if event.phase == .ended || event.phase == .cancelled { commitLiveZoom() }
    }

    // MARK: 확대·축소하는 동안은 그림만 키우고 줄인다(성능 점검 7차)

    /// 손으로 확대·축소하는 동안의 목표. 진짜 배율(magnification)은 그대로 두고 스크롤 뷰 층의 sublayerTransform 으로
    /// 이미 그려진 그림만 키우고 줄인다. 배율을 바꾸면 AppKit 이 보드의 모든 노드 층을 새 배율로 다시 그려서,
    /// 노드 260개 보드에서 한 단계에 약 450ms 가 들었다. 멎거나 손을 떼면 commitLiveZoom 이 진짜 배율을 한 번만 바꾼다.
    private var live: (anchorDoc: NSPoint, anchor: NSPoint, zoom: CGFloat)?
    private var liveAnchor: NSPoint?
    /// 확대·축소 중이면 눈에 보이는 배율, 아니면 진짜 배율.
    var liveMagnification: CGFloat { live?.zoom ?? magnification }
    /// 눈에 보이는 배율이 바뀔 때(진짜 배율이 그대로인 동안에도) 부른다. 배율 표시용.
    var onLiveZoom: ((CGFloat) -> Void)?
    private var mouseMonitor: Any?
    /// 확대·축소 전 층 자르기 설정(끝나면 되돌린다).
    private var savedMasks: (Bool, Bool)?

    /// anchor(스크롤 뷰 좌표)에 있는 점이 제자리에 머물도록 보이는 배율을 zoom 으로 바꾼다.
    func liveZoom(to zoom: CGFloat, at anchor: NSPoint) {
        let z = max(minMagnification, min(maxMagnification, zoom))
        if live == nil || live!.anchor != anchor {
            // 기준점이 바뀌면(Cmd+스크롤 중 마우스 이동) 지금 보이는 대로 새 기준을 잡는다.
            let doc: NSPoint
            if let l = live {
                let s = l.zoom / magnification
                let real = NSPoint(x: l.anchor.x + (anchor.x - l.anchor.x) / s, y: l.anchor.y + (anchor.y - l.anchor.y) / s)
                doc = contentView.convert(real, from: self)
            } else {
                doc = contentView.convert(anchor, from: self)
            }
            live = (doc, anchor, z)
        } else {
            live!.zoom = z
        }
        applyLiveTransform()
        onLiveZoom?(z)
        noteZoom()
    }

    private func applyLiveTransform() {
        guard let l = live, let layer else { return }
        let s = l.zoom / magnification
        // 기준점의 진짜 위치(지금 배율에서)를 기준점 자리로 옮기고 s 배 한다. sublayerTransform 은 층의 anchorPoint 를 중심으로 걸린다.
        let real = convert(l.anchorDoc, from: contentView)
        let a = CGPoint(x: layer.bounds.minX + layer.anchorPoint.x * layer.bounds.width,
                        y: layer.bounds.minY + layer.anchorPoint.y * layer.bounds.height)
        var t = CATransform3DMakeTranslation(l.anchor.x - a.x, l.anchor.y - a.y, 0)
        t = CATransform3DScale(t, s, s, 1)
        t = CATransform3DTranslate(t, a.x - real.x, a.y - real.y, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.sublayerTransform = t
        // 키운 보드가 스크롤 뷰 밖으로 넘치지 않게 자른다. 끝나면 원래 설정으로 되돌린다.
        if savedMasks == nil { savedMasks = (layer.masksToBounds, contentView.layer?.masksToBounds ?? false) }
        layer.masksToBounds = true
        contentView.layer?.masksToBounds = true
        CATransaction.commit()
        if mouseMonitor == nil {
            // 확대·축소 중에 누르면 먼저 진짜 배율로 맞춘다. 그림만 바뀐 상태에서는 클릭 위치가 노드와 어긋난다.
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] e in
                MainActor.assumeIsolated { self?.commitLiveZoom() }
                return e
            }
        }
    }

    /// 그림만 바꾼 확대·축소를 진짜 배율로 맞춘다. 확대·축소 중이 아니면 아무 일도 하지 않는다.
    func commitLiveZoom() {
        guard let l = live else { return }
        live = nil
        liveAnchor = nil
        if let m = mouseMonitor { NSEvent.removeMonitor(m); mouseMonitor = nil }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.sublayerTransform = CATransform3DIdentity
        if let m = savedMasks {
            layer?.masksToBounds = m.0
            contentView.layer?.masksToBounds = m.1
            savedMasks = nil
        }
        super.setMagnification(l.zoom, centeredAt: l.anchorDoc)
        // 기준점 아래 보드 점이 손가락 아래에 오게 직접 맞춘다(보이던 그림과 같은 자리).
        let under = contentView.convert(l.anchor, from: self)
        let o = contentView.bounds.origin
        contentView.scroll(to: NSPoint(x: o.x + l.anchorDoc.x - under.x, y: o.y + l.anchorDoc.y - under.y))
        reflectScrolledClipView(contentView)
        CATransaction.commit()
    }

    // MARK: 확대·축소 중 터미널 그리기 멈추기(성능 점검 2차)

    /// 확대·축소가 시작되면 true, 멎으면 false. 컨트롤러가 보이는 터미널에 사진을 덮고 그리기를 멈춘다.
    /// 배율이 한 단계 바뀔 때마다 보이는 터미널을 전부 새 배율로 다시 그리던 것이 확대·축소 때 메인 스레드의 약 3분의 1 이었다.
    var onZoomActivity: ((Bool) -> Void)?
    private var zoomQuiet = QuietTimer(quiet: 0.18)
    private var zoomEndWork: DispatchWorkItem?
    private var zooming = false

    override var magnification: CGFloat {
        get { super.magnification }
        set {
            commitLiveZoom()
            let old = super.magnification
            super.magnification = newValue
            if abs(super.magnification - old) > 0.0001 { noteZoom() }
        }
    }

    override func setMagnification(_ magnification: CGFloat, centeredAt point: NSPoint) {
        commitLiveZoom()
        let old = super.magnification
        super.setMagnification(magnification, centeredAt: point)
        if abs(super.magnification - old) > 0.0001 { noteZoom() }
    }

    private func noteZoom() {
        let now = ProcessInfo.processInfo.systemUptime
        zoomQuiet.poke(now: now)
        if !zooming {
            zooming = true
            onZoomActivity?(true)
        }
        scheduleZoomEnd(after: zoomQuiet.remaining(now: now))
    }

    private func scheduleZoomEnd(after delay: TimeInterval) {
        zoomEndWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if !self.zoomQuiet.isQuiet(now: now) { self.scheduleZoomEnd(after: self.zoomQuiet.remaining(now: now)); return }
            self.commitLiveZoom()
            self.zoomEndWork = nil
            self.zooming = false
            self.onZoomActivity?(false)
        }
        zoomEndWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// 진행 중인 glide 를 그 자리에서 멈춘다.
    func stopGlide() {
        glide?.invalidate()
        glide = nil
        glideTarget = nil
    }

    /// 화면 중앙의 캔버스 좌표.
    var visibleCenter: Point {
        let r = contentView.bounds
        return CanvasGeometry.modelPoint(NSPoint(x: r.midX, y: r.midY))
    }

    func center(on p: Point, zoom: CGFloat? = nil) {
        commitLiveZoom()
        if let zoom { magnification = max(minMagnification, min(maxMagnification, zoom)) }
        let vp = CanvasGeometry.viewPoint(p)
        let size = contentView.bounds.size
        contentView.scroll(to: NSPoint(x: vp.x - size.width / 2, y: vp.y - size.height / 2))
        reflectScrolledClipView(contentView)
    }

    private var glide: Timer?

    /// center(on:zoom:) 를 짧게 미끄러지듯. 배율은 로그 눈금으로 옮겨 확대·축소 속도가 고르다.
    /// 미끄러지는 중이면 도착할 화면. 다 왔거나 멈췄으면 nil.
    private(set) var glideTarget: Viewport?

    /// done: 끝까지 미끄러졌을 때만 부른다(중간에 멈추거나 다른 glide 로 바뀌면 부르지 않는다).
    func glide(to p: Point, zoom: CGFloat, duration: TimeInterval = 0.35, done: (() -> Void)? = nil) {
        glide?.invalidate()
        let z1 = max(minMagnification, min(maxMagnification, zoom))
        glideTarget = Viewport(center: p, zoom: Double(z1))
        let z0 = magnification
        let c0 = visibleCenter
        let start = Date()
        glide = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self else { t.invalidate(); return }
                // 다른 쪽에서 glide 를 다시 걸었거나 멈췄으면 이 타이머는 그만둔다.
                guard self.glide === t else { t.invalidate(); return }
                let raw = min(1, Date().timeIntervalSince(start) / duration)
                let e = 1 - pow(1 - raw, 3)
                let z = exp(log(z0) + (log(z1) - log(z0)) * e)
                self.center(on: Point(x: c0.x + (p.x - c0.x) * e, y: c0.y + (p.y - c0.y) * e), zoom: z)
                if raw >= 1 { t.invalidate(); self.glide = nil; self.glideTarget = nil; done?() }
            }
        }
    }

    func zoom(by factor: CGFloat) {
        commitLiveZoom()
        let r = contentView.bounds
        setMagnification(max(minMagnification, min(maxMagnification, magnification * factor)),
                         centeredAt: NSPoint(x: r.midX, y: r.midY))
    }
}

/// 작업공간 하나의 문서 뷰. 노드 뷰와 펜 획을 담는다.
final class CanvasView: NSView {
    let workspaceID: UUID
    unowned let model: AppModel
    var tool: BoardTool = .select {
        didSet {
            window?.invalidateCursorRects(for: self)
            window?.invalidateCursorRects(for: inkView)
            if case .place = tool {} else { hoverPoint = nil }
            needsDisplay = true
        }
    }
    weak var controller: MainWindowController?
    /// 놓기 도구일 때 마우스 위치(뷰 좌표). 점선 자리표시를 그린다.
    private var hoverPoint: NSPoint?
    /// 웹 도구로 캔버스를 끄는 중이면 시작점과 지금 점(뷰 좌표). 원본처럼 끈 크기가 타일 크기가 된다.
    private var sizingDrag: (start: NSPoint, current: NSPoint)?
    private(set) var nodeViews: [UUID: NodeView] = [:]
    /// 노드 뒤에 치고 있는 주황 파동(NodeRipple.swift).
    var ripples: [UUID: NodeRippleView] = [:]
    private(set) var groupViews: [UUID: GroupFrameView] = [:]
    private(set) lazy var inkView: InkOverlayView = {
        let v = InkOverlayView(frame: bounds)
        v.canvas = self
        addSubview(v)
        return v
    }()
    /// 다이어그램 화살표는 도형 위에 보이도록 펜 층 바로 아래에 둔다.
    private lazy var arrowsView: LinksView = {
        let v = LinksView(frame: bounds)
        addSubview(v, positioned: .below, relativeTo: inkView)
        return v
    }()
    private lazy var linksView: LinksView = {
        let v = LinksView(frame: bounds)
        addSubview(v, positioned: .below, relativeTo: nil)
        return v
    }()
    /// 세션 배경은 연결선보다도 아래, 보드 맨 밑에 깐다.
    private lazy var backdropView: BackdropView = {
        let v = BackdropView(frame: bounds)
        addSubview(v, positioned: .below, relativeTo: linksView)
        return v
    }()
    private var hasBackdropView = false
    /// 빈 곳을 끌어 이동할 때 직전 마우스 위치(창 좌표). 누른 순간의 원점에 기대면, 끄는 중에
    /// 배율이 바뀔 때(에이전트가 띄운 콘솔로 glide) 옛 화면의 왼쪽 위 모서리로 튀었다. 그래서 직전과의 차이만큼만 옮긴다.
    private var panLast: NSPoint?
    /// 선택 도구로 빈 곳을 왼쪽 단추로 끄는 중이면 시작점과 지금 점(뷰 좌표). 놓으면 걸친 노드를 모두 고른다.
    private var marquee: (start: NSPoint, current: NSPoint)?
    /// 범위 선택 중 가장자리 밀기 타이머.
    private var edgeScroll: Timer?
    /// 가장자리 밀기로 화면이 움직일 때마다 부를 일(끄는 대상을 포인터에 다시 맞춘다).
    private var edgeScrollFollow: ((NSPoint) -> Void)?
    /// 끌어서 고른 노드들(둘 이상일 때). 하나만 걸리면 보통 선택(selectedNodeID)으로 돌린다.
    private(set) var markedNodeIDs: Set<UUID> = []
    private var currentStroke: [Point]?
    var penColor: String { controller?.chrome.penColor ?? "#F05A38" }
    var penWidth: Double { controller?.chrome.penWidth ?? 3 }
    var onSelect: ((UUID?) -> Void)?
    private(set) var selectedNodeID: UUID?

    init(workspaceID: UUID, model: AppModel) {
        self.workspaceID = workspaceID
        self.model = model
        super.init(frame: NSRect(x: 0, y: 0, width: CanvasGeometry.size, height: CanvasGeometry.size))
        wantsLayer = true
        registerForDraggedTypes([.fileURL])
        reloadNodes()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// 창이 뒤에 있을 때 첫 클릭으로 바로 놓기·선택이 되게.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var workspace: Workspace? { model.workspace(workspaceID) }

    /// 첫 reloadNodes 가 끝났는지. 그 뒤에 생기거나 사라지는 노드만 움직임을 준다.
    private var hasLoaded = false
    /// 나타나기 움직임을 따로 주는 노드(다이어그램의 미끄러지기).
    var quietAppear: Set<UUID> = []

    /// 노드를 from(모델 좌표)에서 지금 자리로 미끄러뜨린다.
    func slideNode(_ id: UUID, from: Rect, duration: TimeInterval = 0.45) {
        guard let v = nodeViews[id] else { return }
        let target = v.frame
        v.slidingUntil = Date().addingTimeInterval(duration + 0.1)
        v.frame = CanvasGeometry.viewRect(from)
        v.alphaValue = 0.35
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            v.animator().frame = target
            v.animator().alphaValue = 1
        } completionHandler: { [weak v] in
            MainActor.assumeIsolated {
                v?.slidingUntil = nil
                v?.syncFromModel()
            }
        }
    }

    /// 모델과 노드 뷰를 맞춘다. 새로 생긴 노드는 뷰를 만들고, 사라진 노드는 뷰를 뗀다.
    func reloadNodes() {
        guard let ws = workspace else { return }
        // 층 순서를 맞추기 전에 화살표 층이 있어야 한다.
        arrowsView.isArrowLayer = true
        let ids = Set(ws.nodes.map(\.id))
        for (id, v) in nodeViews where !ids.contains(id) {
            nodeViews[id] = nil
            stopRipple(id)
            if hasLoaded { NodeMotion.disappear(v) } else { v.removeFromSuperview() }
        }
        // 보관·펼치기(되돌리기 포함)로 콘솔 본문 종류가 바뀌면 뷰를 새로 만든다(17차).
        for node in ws.nodes where node.kind == .terminal {
            guard let v = nodeViews[node.id], v.isArchivedConsole != (node.terminal?.archived != nil) else { continue }
            nodeViews[node.id] = nil
            stopRipple(node.id)
            v.content.teardown()
            v.removeFromSuperview()
            if node.terminal?.archived != nil { model.sessions.terminate(node.id) }
        }
        for node in ws.nodes where nodeViews[node.id] == nil {
            let v = NodeView.make(node: node, model: model)
            v.canvas = self
            addSubview(v)
            nodeViews[node.id] = v
            // 처음 불러올 때(앱 시작·작업공간 전환)가 아니라 새로 생긴 노드만 원본처럼 작게 시작해 커진다.
            if hasLoaded, !quietAppear.contains(node.id) { NodeMotion.appear(v) }
        }
        hasLoaded = true
        syncWireRoles(ws)
        for node in ws.nodes { nodeViews[node.id]?.syncFromModel() }
        applyOrder(ws)
        layoutGroups()
        syncInk()
        needsDisplay = true
    }

    /// 확대·축소하는 동안 이 보드의 터미널에 사진을 덮고 그리기를 멈춘다(성능 점검 2차).
    func setTerminalsFrozen(_ on: Bool) {
        for v in nodeViews.values { (v.content as? TerminalNodeContent)?.container.setFrozen(on) }
    }

    /// 덮어 둔 터미널 사진을 모두 낡은 것으로 친다(화면 모드가 바뀌었을 때).
    func invalidateTerminalSnapshots() {
        for v in nodeViews.values { (v.content as? TerminalNodeContent)?.container.invalidateSnapshot() }
    }

    /// 축소 상태에 맞춰 터미널을 사진으로 묶거나 푼다(성능 점검 6차). 사진 찍기와 화면 안 터미널 풀기는 한 번에
    /// `TerminalFreeze.batch` 개까지만 하고, 화면 가운데에 가까운 것부터 한다. 남은 일이 있으면 true.
    @discardableResult
    func runFreezePass(moving: Bool) -> Bool {
        guard let sv = enclosingScrollView else { return false }
        let zoom = Double(sv.magnification)
        let visible = visibleRect
        // 곧 화면에 들어올 자리까지 미리 찍어 둔다(옮기는 동안 빈 칸이 덜 보이게).
        let near = visible.insetBy(dx: -visible.width / 2, dy: -visible.height / 2)
        let center = NSPoint(x: visible.midX, y: visible.midY)
        let focused = window?.firstResponder as? NSView
        var work: [(dist: CGFloat, run: () -> Void)] = []
        for v in nodeViews.values where !v.isHidden {
            guard let c = (v.content as? TerminalNodeContent)?.container else { continue }
            let isNear = v.frame.intersects(near)
            let action = TerminalFreeze.action(zoom: zoom, moving: moving, near: isNear,
                                               focused: focused != nil && focused === c.terminal,
                                               frozen: c.isFrozen, hasSnapshot: c.hasSnapshot, stale: c.isSnapshotStale)
            let dist = hypot(v.frame.midX - center.x, v.frame.midY - center.y)
            switch action {
            case .none: break
            case .suspend: c.suspend()
            case .unfreeze:
                // 화면 밖 터미널은 풀어도 AppKit 이 그리지 않아 한꺼번에 푼다.
                if v.frame.intersects(visible) { work.append((dist, c.unfreeze)) } else { c.unfreeze() }
            case .capture:
                work.append((dist, { c.freeze(captureScale: CGFloat(TerminalFreeze.snapshotScale)) }))
            }
        }
        work.sort { $0.dist < $1.dist }
        for w in work.prefix(TerminalFreeze.batch) { w.run() }
        return work.count > TerminalFreeze.batch
    }

    /// 펜 획 층을 맨 위에 두고 모델과 맞춘다.
    func syncInk() {
        if subviews.last !== inkView { addSubview(inkView, positioned: .above, relativeTo: nil) }
        arrowsView.isArrowLayer = true
        inkView.sync(workspace?.strokes ?? [])
    }

    // MARK: 줄 맞춤 안내선

    /// 끄는 노드가 옆 노드와 맞은 줄을 보여 주는 점선. 노드 위에 보이도록 층으로 얹는다.
    private lazy var guideLayer: CAShapeLayer = {
        let l = CAShapeLayer()
        l.fillColor = nil
        l.strokeColor = Theme.accent.cgColor
        l.zPosition = 10_000
        l.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull(),
                     "lineWidth": NSNull(), "lineDashPattern": NSNull()]
        l.isHidden = true
        layer?.addSublayer(l)
        return l
    }()

    /// `view` 를 `origin` 으로 옮기려 할 때, 화면에 보이는 다른 노드와 줄이 맞으면 붙인 자리를 돌려주고 점선을 그린다.
    /// 붙는 거리는 화면 점으로 6pt(배율과 무관). `enabled` 가 false 면(Cmd 를 누른 채 끌기) 붙이지 않는다.
    /// excluding: 같이 끌리는 노드. 함께 움직이는 노드에 붙으면 제자리에 걸려 버리므로 붙을 대상에서 뺀다.
    func snappedOrigin(_ origin: NSPoint, for view: NodeView, excluding: Set<ObjectIdentifier> = [], enabled: Bool) -> NSPoint {
        guard enabled else { clearGuides(); return origin }
        let mag = max(enclosingScrollView?.magnification ?? 1, 0.05)
        let near = visibleRect.insetBy(dx: -40 / mag, dy: -40 / mag)
        let others = nodeViews.values.filter { $0 !== view && !excluding.contains(ObjectIdentifier($0)) && !$0.isHidden && $0.frame.intersects(near) }
            .map { Rect(x: $0.frame.minX, y: $0.frame.minY, w: $0.frame.width, h: $0.frame.height) }
        let moving = Rect(x: origin.x, y: origin.y, w: view.frame.width, h: view.frame.height)
        let result = AlignSnap.snap(moving, to: others, threshold: 6 / mag)
        showGuides(result.guides, mag: mag)
        return NSPoint(x: result.rect.x, y: result.rect.y)
    }

    /// 크기가 같은 두 노드 옆에 긋는 치수선(실선, 양 끝 눈금). 점선과 굵기·무늬가 달라 층을 따로 둔다.
    private lazy var measureLayer: CAShapeLayer = {
        let l = CAShapeLayer()
        l.fillColor = nil
        l.strokeColor = Theme.accent.cgColor
        l.zPosition = 10_000
        l.actions = ["path": NSNull(), "position": NSNull(), "bounds": NSNull(), "hidden": NSNull(), "lineWidth": NSNull()]
        l.isHidden = true
        layer?.addSublayer(l)
        return l
    }()

    /// 오른쪽 아래 손잡이로 `view` 를 `size` 로 바꾸려 할 때, 화면에 보이는 다른 노드와 가장자리 줄이 맞거나
    /// 폭·높이가 같아지면 붙인 크기를 돌려주고 점선·치수선을 그린다. 붙는 거리와 Cmd 끄기는 `snappedOrigin` 과 같다.
    func snappedSize(_ size: NSSize, for view: NodeView, minSize: NSSize, enabled: Bool) -> NSSize {
        guard enabled else { clearGuides(); return size }
        let mag = max(enclosingScrollView?.magnification ?? 1, 0.05)
        let near = visibleRect.insetBy(dx: -40 / mag, dy: -40 / mag)
        let others = nodeViews.values.filter { $0 !== view && !$0.isHidden && $0.frame.intersects(near) }
            .map { Rect(x: $0.frame.minX, y: $0.frame.minY, w: $0.frame.width, h: $0.frame.height) }
        let moving = Rect(x: view.frame.minX, y: view.frame.minY, w: size.width, h: size.height)
        let result = AlignSnap.resize(moving, to: others, threshold: 6 / mag, minW: minSize.width, minH: minSize.height)
        showGuides(result.guides, mag: mag)
        return NSSize(width: result.rect.w, height: result.rect.h)
    }

    func clearGuides() {
        for l in [guideLayer, measureLayer] where l.path != nil || !l.isHidden {
            l.path = nil
            l.isHidden = true
        }
    }

    private func showGuides(_ guides: [AlignSnap.Guide], mag: CGFloat) {
        // 점선은 노드 밖으로 조금 더 뻗는다.
        let over = 12 / mag
        var dashed: [(NSPoint, NSPoint)] = []
        for g in guides where g.kind == .align {
            switch g.axis {
            case .vertical: dashed.append((NSPoint(x: g.position, y: g.from - over), NSPoint(x: g.position, y: g.to + over)))
            case .horizontal: dashed.append((NSPoint(x: g.from - over, y: g.position), NSPoint(x: g.to + over, y: g.position)))
            }
        }
        // 치수선은 변에서 바깥으로 조금 띄워 긋고, 양 끝에 짧은 눈금을 단다.
        let gap = 8 / mag, tick = 4 / mag
        var solid: [(NSPoint, NSPoint)] = []
        for g in guides where g.kind == .measure {
            switch g.axis {
            case .vertical:
                let x = g.position + gap
                solid.append((NSPoint(x: x, y: g.from), NSPoint(x: x, y: g.to)))
                solid.append((NSPoint(x: x - tick, y: g.from), NSPoint(x: x + tick, y: g.from)))
                solid.append((NSPoint(x: x - tick, y: g.to), NSPoint(x: x + tick, y: g.to)))
            case .horizontal:
                let y = g.position + gap
                solid.append((NSPoint(x: g.from, y: y), NSPoint(x: g.to, y: y)))
                solid.append((NSPoint(x: g.from, y: y - tick), NSPoint(x: g.from, y: y + tick)))
                solid.append((NSPoint(x: g.to, y: y - tick), NSPoint(x: g.to, y: y + tick)))
            }
        }
        draw(dashed, in: guideLayer, mag: mag)
        guideLayer.lineDashPattern = [NSNumber(value: Double(5 / mag)), NSNumber(value: Double(4 / mag))]
        draw(solid, in: measureLayer, mag: mag)
    }

    private func draw(_ segments: [(NSPoint, NSPoint)], in l: CAShapeLayer, mag: CGFloat) {
        guard let first = segments.first else {
            if l.path != nil || !l.isHidden { l.path = nil; l.isHidden = true }
            return
        }
        // 캔버스가 아주 커서, 층을 선이 있는 곳에만 두고 그 안 좌표로 그린다.
        var box = NSRect(origin: first.0, size: .zero)
        for (a, b) in segments { box = box.union(NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))) }
        let path = CGMutablePath()
        for (a, b) in segments {
            path.move(to: CGPoint(x: a.x - box.minX, y: a.y - box.minY))
            path.addLine(to: CGPoint(x: b.x - box.minX, y: b.y - box.minY))
        }
        l.frame = box
        l.lineWidth = 1 / mag
        l.path = path
        l.isHidden = false
    }

    // MARK: 그룹 프레임·연결선

    /// 팀마다 멤버 노드를 감싸는 프레임을 맞추고 연결선을 다시 그린다.
    func layoutGroups() {
        guard let ws = workspace else { return }
        var live: Set<UUID> = []
        for team in ws.teams {
            let members = ws.nodes.filter { $0.teamID == team.id }
            guard !members.isEmpty else { continue }
            live.insert(team.id)
            let v: GroupFrameView
            if let existing = groupViews[team.id] { v = existing } else {
                v = GroupFrameView(team: team)
                v.canvas = self
                addSubview(v, positioned: .above, relativeTo: linksView)
                groupViews[team.id] = v
            }
            let before = (v.team, v.memberCount, v.summary, v.frame)
            v.team = team
            v.memberCount = members.count
            if let orch = controller?.chrome.connectingOrchestrator {
                v.wireState = (ws.links ?? []).contains { $0.from == orch && $0.to == team.id } ? .wired : .offer
            } else {
                v.wireState = .none
            }
            let statuses = members.compactMap { model.sessions.status(of: $0.id) }
            let running = statuses.filter { $0 == .working }.count
            let waiting = statuses.filter { $0 == .waiting }.count
            let done = statuses.filter { $0 == .done }.count
            var parts: [String] = []
            if running > 0 { parts.append("\(running) running") }
            if waiting > 0 { parts.append("\(waiting) need\(waiting == 1 ? "s" : "") you") }
            if done > 0 { parts.append("\(done) done") }
            v.summary = parts.isEmpty ? "idle" : parts.joined(separator: " · ")
            var box = NSRect.null
            for m in members {
                let r = nodeViews[m.id]?.frame ?? CanvasGeometry.viewRect(m.frame)
                box = box.union(r)
                nodeViews[m.id]?.isHidden = v.collapsed
            }
            let pad = GroupFrameView.pad, head = GroupFrameView.headerHeight
            let target = v.collapsed
                ? NSRect(x: box.minX - pad, y: box.minY - pad - head, width: 320, height: head + 52)
                : NSRect(x: box.minX - pad, y: box.minY - pad - head, width: box.width + pad * 2, height: box.height + pad * 2 + head)
            if v.frame != target { v.frame = target }
            // 바뀐 것이 있을 때만 다시 그린다(예전에는 상태 틱마다 모든 그룹 테두리를 다시 그렸다).
            if before.0 != v.team || before.1 != v.memberCount || before.2 != v.summary || before.3 != v.frame { v.needsDisplay = true }
        }
        for (id, v) in groupViews where !live.contains(id) {
            v.removeFromSuperview()
            groupViews[id] = nil
        }
        // 팀이 없어진 노드는 다시 보이게.
        for n in ws.nodes where n.teamID == nil || !live.contains(n.teamID!) { nodeViews[n.id]?.isHidden = false }
        // 그룹을 접어 노드만 숨기면(자리는 그대로) 파동이 빈자리에서 계속 퍼졌다. 숨김을 맞춘다.
        for (id, r) in ripples { r.syncHidden(nodeViews[id]?.isHidden ?? true) }
        layoutLinks()
    }

    /// 화면 모드가 바뀌면 층에 그린 선·화살표 색을 이 뷰의 모드로 다시 넣는다(10차).
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        effectiveAppearance.performAsCurrentDrawingAppearance { layoutLinks() }
        needsDisplay = true
    }

    /// 화살표가 아닌 선을 내보내는 콘솔은 부모(쉬어도 접지 않음), 받는 콘솔은 하위(5분 쉬면 접음)다.
    /// 선은 노드를 더한 뒤에 붙는 일이 많아(하위 콘솔 띄우기·메뉴로 잇기) reloadNodes 만으로는 늦다. 선을 다시 그릴 때마다 맞춘다.
    private func syncWireRoles(_ ws: Workspace) {
        let wires = (ws.links ?? []).filter { $0.style != "arrow" }
        let parents = Set(wires.map(\.from))
        let children = Set(wires.map(\.to))
        for (id, v) in nodeViews {
            v.isParent = parents.contains(id)
            v.isChild = children.contains(id)
        }
    }

    /// 연결선 끝점: 노드면 노드 사각형, 팀이면 그룹 프레임 몸통.
    func layoutLinks() {
        guard let ws = workspace else { return }
        syncWireRoles(ws)
        layoutBackdrops(ws)
        func rect(_ id: UUID) -> NSRect? {
            if let g = groupViews[id] { return g.collapsed ? g.frame : g.bodyRect }
            guard let v = nodeViews[id], !v.isHidden else { return nil }
            return v.frame
        }
        let segs = (ws.links ?? []).filter { $0.style != "arrow" }.compactMap { l -> (UUID, NSRect, NSRect)? in
            guard let a = rect(l.from), let b = rect(l.to) else { return nil }
            return (l.id, a, b)
        }
        let arrows = (ws.links ?? []).filter { $0.style == "arrow" }.compactMap { l -> (UUID, NSRect, NSRect, String?, String)? in
            guard let a = rect(l.from), let b = rect(l.to) else { return nil }
            return (l.id, a, b, l.label, l.colorHex ?? Theme.text.hexString)
        }
        if segs.isEmpty && arrows.isEmpty && linksView.layer?.sublayers?.isEmpty ?? true { return }
        // 콘솔 선이 돌아갈 노드: 보이는 창형 노드·메모(도형·글자는 뺀다).
        let avoid: [NSRect] = segs.isEmpty ? [] : ws.nodes.filter { ArrowRouter.linkAvoids($0.kind) }.compactMap { n in
            guard let v = nodeViews[n.id], !v.isHidden else { return nil }
            return v.frame
        }
        // 하위 쪽(to) 콘솔이 일하고 있지 않은 선은 쉬는 선이다(회색 점선, 흐르는 점 없음). 팀 끝은 팀원 중 하나라도 일하면 일하는 것으로 본다.
        // to 가 콘솔·팀이 아니면(카드·웹 페이지) 양 끝 어느 쪽도 일하지 않을 때만 쉰다.
        func isSession(_ id: UUID) -> Bool {
            ws.teams.contains { $0.id == id } || ws.nodes.contains { $0.id == id && $0.kind == .terminal }
        }
        func working(_ id: UUID) -> Bool {
            if ws.teams.contains(where: { $0.id == id }) {
                return ws.nodes.contains { $0.teamID == id && model.sessions.status(of: $0.id) == .working }
            }
            return model.sessions.status(of: id) == .working
        }
        let resting = Set((ws.links ?? []).filter { $0.style != "arrow" && !working($0.to) && (isSession($0.to) || !working($0.from)) }.map(\.id))
        linksView.update(segs, faint: Set((ws.links ?? []).filter { $0.style == NodeLink.spawnedStyle }.map(\.id)), resting: resting, obstacles: avoid)
        // 화살표가 피할 상자: 보드의 도형. 다른 도형을 품은 도형(다이어그램 그룹 테두리)은 뺀다.
        var obstacles: [NSRect] = []
        if !arrows.isEmpty {
            let shapes = ws.nodes.filter { $0.kind == .shape }.compactMap { n -> NSRect? in
                guard let v = nodeViews[n.id], !v.isHidden else { return nil }
                return v.frame
            }
            obstacles = shapes.filter { r in !shapes.contains { $0 != r && r.contains($0) } }
        }
        arrowsView.updateArrows(arrows, obstacles: obstacles)
    }

    /// 배경 색이 붙은 세션마다 트리 노드(보이는 것만)를 감싼 배경을 맞춘다. 배경이 하나도 없으면 층을 만들지 않는다.
    private func layoutBackdrops(_ ws: Workspace) {
        let roots = ws.nodes.compactMap { n in n.backdropHex.map { (id: n.id, hex: $0) } }
        if roots.isEmpty && !hasBackdropView { return }
        hasBackdropView = true
        let links = ws.links ?? []
        let areas = SessionBackdrop.areas(roots: roots, links: links) { id in
            guard let v = nodeViews[id], !v.isHidden else { return nil }
            return Rect(x: v.frame.minX, y: v.frame.minY, w: v.frame.width, h: v.frame.height)
        }
        backdropView.update(areas)
    }

    func setGroup(_ teamID: UUID, collapsed: Bool) {
        model.mutateWorkspace(workspaceID) { ws in
            if let i = ws.teams.firstIndex(where: { $0.id == teamID }) { ws.teams[i].collapsed = collapsed }
        }
        layoutGroups()
    }

    /// 모델 배열 순서대로 겹침 순서를 맞춘다(뒤에 있을수록 위).
    private func applyOrder(_ ws: Workspace) {
        var rank: [ObjectIdentifier: Int] = [:]
        for (i, n) in ws.nodes.enumerated() { if let v = nodeViews[n.id] { rank[ObjectIdentifier(v)] = i * 2 } }
        // 눌러서 앞으로 가져온 노드는 맨 위를 지킨다. 예전에는 다음 노드 추가·삭제 때 모델 순서로 돌아가 다시 밑으로 깔렸다.
        // 모델 순서는 바꾸지 않는다(누를 때마다 되돌리기 기록이 생기지 않게).
        if let f = frontNodeID, let v = nodeViews[f] { rank[ObjectIdentifier(v)] = ws.nodes.count * 2 + 1 }
        // 다이어그램 화살표는 가장 위 도형·글자 바로 위, 콘솔 같은 창형 노드보다는 아래.
        let topFlat = ws.nodes.enumerated().filter { NodeView.isHeaderless($0.element.kind) }.map { $0.offset * 2 }.max() ?? -2
        let arrowRank = topFlat + 1
        let current = subviews.compactMap { v -> Int? in
            if v is BackdropView { return -2 }
            if let l = v as? LinksView, l.isArrowLayer { return arrowRank }
            return rank[ObjectIdentifier(v)]
        }
        guard current != current.sorted() || subviews.last !== inkView else { return }
        let box = Unmanaged.passRetained(RankBox(rank, arrow: arrowRank))
        sortSubviews({ a, b, ctx in
            let rb0 = Unmanaged<RankBox>.fromOpaque(ctx!).takeUnretainedValue()
            let r = rb0.rank, arrowRank = rb0.arrow
            func rk(_ v: NSView) -> Int {
                if v is InkOverlayView { return Int.max }
                if v is BackdropView { return -2 }
                if let l = v as? LinksView, l.isArrowLayer { return arrowRank }
                return r[ObjectIdentifier(v)] ?? -1
            }
            let ra = rk(a), rb = rk(b)
            return ra < rb ? .orderedAscending : (ra > rb ? .orderedDescending : .orderedSame)
        }, context: box.toOpaque())
        box.release()
    }

    /// 마지막으로 앞으로 가져온 노드(applyOrder 가 맨 위로 둔다).
    private var frontNodeID: UUID?

    func bringToFront(_ v: NodeView) {
        frontNodeID = v.nodeID
        guard subviews.last !== v, subviews.dropLast().last !== v || subviews.last !== inkView else { return }
        // 터미널 뷰가 창에서 떨어지지 않도록 removeFromSuperview 대신 순서만 바꾼다.
        sortSubviews({ a, b, ctx in
            let front = Unmanaged<NSView>.fromOpaque(ctx!).takeUnretainedValue()
            if a is InkOverlayView { return .orderedDescending }
            if b is InkOverlayView { return .orderedAscending }
            if a === front { return .orderedDescending }
            if b === front { return .orderedAscending }
            return .orderedSame
        }, context: Unmanaged.passUnretained(v).toOpaque())
    }

    func select(_ id: UUID?) {
        // 오케스트레이터 Connect 중에 콘솔을 누르면 선택 대신 연결/해제.
        if let id, let orch = controller?.chrome.connectingOrchestrator, id != orch, model.node(id)?.kind == .terminal {
            controller?.toggleWire(orch, to: id)
            return
        }
        selectedNodeID = id
        markedNodeIDs = []
        for (nid, v) in nodeViews { v.isSelected = nid == id }
        // 골라서 봤으면 Done 표시를 푼다.
        if let id { model.sessions.session(for: id)?.acknowledge() }
        // 글자·스티키·이미지는 레이어 순서를 지킨다. 콘솔 같은 창형 노드만 누르면 앞으로 온다.
        if let id, let v = nodeViews[id], !v.headerless { bringToFront(v) }
        onSelect?(id)
    }

    /// 고른 노드(끌어 고른 묶음이면 묶음 전체)를 화면 좌표로 dx, dy 만큼 옮기고 저장한다. 옮긴 노드가 없으면 false.
    /// 되돌리기 기록은 모델이 잠깐 모아 남기므로 길게 눌러도 한 번에 되돌아간다.
    func nudgeSelection(dx: CGFloat, dy: CGFloat) -> Bool {
        let ids = markedNodeIDs.isEmpty ? Set([selectedNodeID].compactMap { $0 }) : markedNodeIDs
        var moved = false
        for id in ids {
            guard let v = nodeViews[id], !v.isHidden else { continue }
            v.setFrameOrigin(NSPoint(x: v.frame.minX + dx, y: v.frame.minY + dy))
            v.commitFrame()
            moved = true
        }
        if moved { layoutGroups() }
        return moved
    }

    /// 끌어 고르기 결과를 적용한다. 하나면 보통 선택, 둘 이상이면 테두리만 켜고 selectedNodeID 는 비운다.
    func mark(_ ids: Set<UUID>) {
        if ids.count <= 1 { select(ids.first); return }
        select(nil)
        markedNodeIDs = ids
        for (nid, v) in nodeViews { v.isSelected = ids.contains(nid) }
    }

    // MARK: 그리기

    override func draw(_ dirtyRect: NSRect) {
        Theme.canvas.setFill()
        dirtyRect.fill()
        // 점 격자. 너무 작게 축소되면 그리지 않는다.
        let mag = enclosingScrollView?.magnification ?? 1
        if mag > 0.25 {
            let step: CGFloat = 36
            Theme.dot.setFill()
            // 점을 모아 한 번에 칠한다(축소하면 화면에 점이 만 개 넘게 들어와, 점마다 칠하기를 부르면 다시 그리기가 무거웠다).
            var dots: [CGRect] = []
            var x = floor(dirtyRect.minX / step) * step
            while x < dirtyRect.maxX {
                var y = floor(dirtyRect.minY / step) * step
                while y < dirtyRect.maxY {
                    dots.append(CGRect(x: x - 1, y: y - 1, width: 2, height: 2))
                    y += step
                }
                x += step
            }
            NSGraphicsContext.current?.cgContext.fill(dots)
        }

        if let m = marquee {
            let path = NSBezierPath(rect: Self.rect(m.start, m.current))
            path.lineWidth = 1 / max(mag, 0.2)
            // 테두리는 점선(배율과 상관없이 화면에서 같은 간격).
            let dash: [CGFloat] = [5 / max(mag, 0.2), 4 / max(mag, 0.2)]
            path.setLineDash(dash, count: 2, phase: 0)
            Theme.accent.withAlphaComponent(0.08).setFill()
            path.fill()
            Theme.accent.withAlphaComponent(0.9).setStroke()
            path.stroke()
        } else if let d = sizingDrag {
            let r = Self.rect(d.start, d.current)
            let path = NSBezierPath(rect: r)
            path.lineWidth = 1.5 / max(mag, 0.2)
            Theme.accent.withAlphaComponent(0.06).setFill()
            path.fill()
            Theme.accent.setStroke()
            path.stroke()
            // 네 모서리 손잡이.
            let k = 7 / max(mag, 0.2)
            for c in [NSPoint(x: r.minX, y: r.minY), NSPoint(x: r.maxX, y: r.minY), NSPoint(x: r.minX, y: r.maxY), NSPoint(x: r.maxX, y: r.maxY)] {
                let dot = NSBezierPath(ovalIn: NSRect(x: c.x - k / 2, y: c.y - k / 2, width: k, height: k))
                NSColor.white.setFill(); dot.fill()
                Theme.accent.setStroke(); dot.lineWidth = 1.5 / max(mag, 0.2); dot.stroke()
            }
        } else if case .place(let p) = tool, let h = hoverPoint {
            let s = p.size
            // 실제로 놓는 자리(MainWindowController.place)와 같게: 도형은 가운데, 나머지는 위쪽 20pt.
            let isShape: Bool = { if case .shape = p { return true }; return false }()
            let r = NSRect(x: h.x - s.width / 2, y: isShape ? h.y - s.height / 2 : h.y - 20, width: s.width, height: s.height)
            let path = NSBezierPath(roundedRect: r, xRadius: 12, yRadius: 12)
            path.lineWidth = 1.5 / max(mag, 0.2)
            path.setLineDash([6 / max(mag, 0.2), 5 / max(mag, 0.2)], count: 2, phase: 0)
            Theme.accent.withAlphaComponent(0.08).setFill()
            path.fill()
            Theme.accent.withAlphaComponent(0.8).setStroke()
            path.stroke()
            if case .agent(let id) = p, let choice = AgentCatalog.choice(id: id) {
                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 15, weight: .semibold),
                                                            .foregroundColor: NSColor(hex: choice.colorHex)]
                let str = NSAttributedString(string: choice.name, attributes: attrs)
                let sz = str.size()
                str.draw(at: NSPoint(x: r.midX - sz.width / 2, y: r.midY - sz.height / 2))
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for t in trackingAreas { removeTrackingArea(t) }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) {
        guard case .place(let p) = tool else { return }
        let old = hoverPoint
        hoverPoint = convert(event.locationInWindow, from: nil)
        // 점선 자리표시가 있던 곳과 새 곳만 다시 그린다(예전에는 마우스가 움직일 때마다 보이는 캔버스 전체).
        for h in [old, hoverPoint].compactMap({ $0 }) { setNeedsDisplay(Self.placeholderRect(at: h, size: p.size)) }
    }

    /// 놓기 도구 자리표시가 그려지는 자리(선 두께·글자 여유 포함).
    static func placeholderRect(at h: NSPoint, size s: CGSize) -> NSRect {
        NSRect(x: h.x - s.width / 2, y: h.y - 20, width: s.width, height: s.height).insetBy(dx: -24, dy: -24)
    }

    /// 지우개: 누른 자리 가까이 지나는 보드 획을 지운다.
    private func erase(at p: Point) {
        guard let ws = workspace else { return }
        let r = 8 / max(enclosingScrollView?.magnification ?? 1, 0.2)
        guard let i = ws.strokes.lastIndex(where: { Ink.hits($0, p, radius: r) }) else { return }
        model.mutateWorkspace(workspaceID) { $0.strokes.remove(at: i) }
        syncInk()
    }

    // MARK: 마우스: 빈 곳을 왼쪽 단추로 끌면 범위 선택, 가운데 단추(휠)로 끌면 이동, 펜 도구면 그리기

    /// 가운데 단추 이동 시작. 노드 위에서 눌러도 창의 이벤트 감시가 여기로 보낸다.
    func beginPan(_ event: NSEvent) {
        guard let sv = enclosingScrollView as? BoardScrollView else { return }
        sv.stopGlide()
        if panLast == nil { NSCursor.closedHand.push() }
        panLast = event.locationInWindow
    }

    var isPanning: Bool { panLast != nil }

    func continuePan(_ event: NSEvent) {
        guard let last = panLast, let sv = enclosingScrollView as? BoardScrollView else { return }
        sv.stopGlide()
        let now = event.locationInWindow
        panLast = now
        let mag = sv.magnification
        let dx = (now.x - last.x) / mag
        let dy = (now.y - last.y) / mag
        let origin = sv.contentView.bounds.origin
        sv.contentView.scroll(to: NSPoint(x: origin.x - dx, y: origin.y + dy))
        sv.reflectScrolledClipView(sv.contentView)
    }

    func endPan() {
        guard panLast != nil else { return }
        panLast = nil
        NSCursor.pop()
    }

    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber == 2 { beginPan(event) } else { super.otherMouseDown(with: event) }
    }
    override func otherMouseDragged(with event: NSEvent) {
        if isPanning { continuePan(event) } else { super.otherMouseDragged(with: event) }
    }
    override func otherMouseUp(with event: NSEvent) {
        if isPanning { endPan() } else { super.otherMouseUp(with: event) }
    }

    /// 끌기 사각형이 바뀐 자리만 다시 그린다(캔버스가 60000 이라 통째로 다시 그리지 않는다).
    private func invalidateMarquee(_ a: (start: NSPoint, current: NSPoint)?, _ b: (start: NSPoint, current: NSPoint)?) {
        for m in [a, b].compactMap({ $0 }) { setNeedsDisplay(Self.rect(m.start, m.current).insetBy(dx: -4, dy: -4)) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        select(nil)
        let p = convert(event.locationInWindow, from: nil)
        if case .place(.web) = tool {
            sizingDrag = (p, p)
            return
        }
        if case .place(let placement) = tool {
            controller?.place(placement, at: CanvasGeometry.modelPoint(p))
            return
        }
        if tool == .eraser {
            erase(at: CanvasGeometry.modelPoint(p))
            return
        }
        if tool == .pen {
            currentStroke = [CanvasGeometry.modelPoint(p)]
            return
        }
        if event.clickCount == 2 {
            NotificationCenter.default.post(name: .canvasDoubleClick, object: self, userInfo: ["point": CanvasGeometry.modelPoint(p)])
            return
        }
        (enclosingScrollView as? BoardScrollView)?.stopGlide()
        marquee = (p, p)
    }

    static func rect(_ a: NSPoint, _ b: NSPoint) -> NSRect {
        NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    override func mouseDragged(with event: NSEvent) {
        if let d = sizingDrag {
            sizingDrag = (d.start, convert(event.locationInWindow, from: nil))
            needsDisplay = true
            return
        }
        if tool == .eraser {
            erase(at: CanvasGeometry.modelPoint(convert(event.locationInWindow, from: nil)))
            return
        }
        if tool == .pen, currentStroke != nil {
            currentStroke?.append(CanvasGeometry.modelPoint(convert(event.locationInWindow, from: nil)))
            inkView.showLive(currentStroke, color: penColor, width: penWidth)
            return
        }
        if let m = marquee {
            let next = (start: m.start, current: convert(event.locationInWindow, from: nil))
            marquee = next
            invalidateMarquee(m, next)
            startEdgeScroll { [weak self] inWindow in
                guard let self, let m = self.marquee else { return }
                let next = (start: m.start, current: self.convert(inWindow, from: nil))
                self.marquee = next
                self.invalidateMarquee(m, next)
            }
        }
    }

    /// 끄는 중 포인터가 보드 가장자리에 닿거나 넘어가 있으면 그쪽으로 화면을 민다(속도는 CanvasInput.edgeScrollSpeed 로 묶는다).
    /// 포인터가 멈춰 있어도 밀리도록 타이머로 돈다. 화면을 민 뒤에는 follow 에 지금 포인터 자리(창 좌표)를 넘겨,
    /// 범위 선택 사각형이나 끌리는 노드가 포인터를 따라오게 한다. 끄는 쪽이 mouseUp 에서 stopEdgeScroll 로 멈춘다.
    /// margin: 가장자리 안쪽 몇 pt 부터 밀지. 창이 화면을 꽉 채우면 포인터가 창 밖으로 나갈 수 없어서, 노드 옮기기는 안쪽부터 민다.
    func startEdgeScroll(margin: CGFloat = 0, follow: @escaping (NSPoint) -> Void) {
        edgeScrollFollow = follow
        guard edgeScroll == nil else { return }
        var last = ProcessInfo.processInfo.systemUptime
        edgeScroll = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] t in
            MainActor.assumeIsolated {
                // mouseUp 을 못 받고 끝난 끌기(다른 창이 마우스를 가져감 등)에서도 계속 밀지 않게, 왼쪽 단추가 떼어졌으면 멈춘다.
                guard let self, self.edgeScroll === t, let follow = self.edgeScrollFollow, let window = self.window,
                      let sv = self.enclosingScrollView, NSEvent.pressedMouseButtons & 1 != 0
                else { t.invalidate(); self?.stopEdgeScroll(); return }
                let now = ProcessInfo.processInfo.systemUptime
                let dt = min(now - last, 0.05)
                last = now
                let inWindow = window.mouseLocationOutsideOfEventStream
                let p = sv.convert(inWindow, from: nil), b = sv.bounds.insetBy(dx: margin, dy: margin)
                func speed(_ low: CGFloat, _ high: CGFloat) -> CGFloat {
                    CGFloat(CanvasInput.edgeScrollSpeed(past: Double(high))) - CGFloat(CanvasInput.edgeScrollSpeed(past: Double(low)))
                }
                let vx = speed(b.minX - p.x, p.x - b.maxX)
                // 스크롤 뷰 좌표가 뒤집혀 있지 않으면 위쪽이 maxY 다. 문서(캔버스)는 아래로 갈수록 y 가 커진다.
                let vy = sv.isFlipped ? speed(b.minY - p.y, p.y - b.maxY) : speed(p.y - b.maxY, b.minY - p.y)
                guard vx != 0 || vy != 0 else { return }
                let mag = max(sv.magnification, 0.05)
                let clip = sv.contentView
                let origin = clip.bounds.origin
                let to = clip.constrainBoundsRect(NSRect(origin: NSPoint(x: origin.x + vx * CGFloat(dt) / mag, y: origin.y + vy * CGFloat(dt) / mag),
                                                         size: clip.bounds.size)).origin
                guard to != origin else { return }
                clip.scroll(to: to)
                sv.reflectScrolledClipView(clip)
                follow(inWindow)
            }
        }
        // 끄는 중의 런루프 모드에서도 돌게 한다.
        if let t = edgeScroll { RunLoop.main.add(t, forMode: .common) }
    }

    func stopEdgeScroll() {
        edgeScroll?.invalidate()
        edgeScroll = nil
        edgeScrollFollow = nil
    }

    override func mouseUp(with event: NSEvent) {
        if let d = sizingDrag {
            sizingDrag = nil
            needsDisplay = true
            let r = Self.rect(d.start, convert(event.locationInWindow, from: nil))
            // 거의 끌지 않았으면 클릭으로 보고 기본 크기로 놓는다.
            if r.width < 24 && r.height < 24 {
                controller?.place(.web, at: CanvasGeometry.modelPoint(d.start))
            } else {
                let o = CanvasGeometry.modelPoint(r.origin)
                controller?.placeWeb(in: Rect(x: o.x, y: o.y, w: max(r.width, 320), h: max(r.height, 220)))
            }
            return
        }
        if let pts = currentStroke {
            currentStroke = nil
            if pts.count > 0 {
                let s = Stroke(points: Ink.simplify(pts), colorHex: penColor, width: penWidth)
                model.mutateWorkspace(workspaceID) { $0.strokes.append(s) }
            }
            inkView.showLive(nil, color: penColor, width: penWidth)
            syncInk()
            return
        }
        if let m = marquee {
            marquee = nil
            stopEdgeScroll()
            invalidateMarquee(m, nil)
            let r = Self.rect(m.start, convert(event.locationInWindow, from: nil))
            // 거의 끌지 않았으면 빈 곳 클릭(선택 해제는 mouseDown 에서 이미 했다).
            guard r.width >= 4 || r.height >= 4 else { return }
            let ids = nodeViews.filter { !$0.value.isHidden && $0.value.frame.intersects(r) }.map(\.key)
            mark(Set(ids))
        }
    }

    override func resetCursorRects() {
        switch tool {
        case .pen, .place, .eraser: addCursorRect(visibleRect, cursor: .crosshair)
        case .select: break
        }
    }

    // MARK: 끌어다 놓기 — 콘솔 위면 그 콘솔에 경로 입력, 빈 보드면 이미지 노드

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { dropOperation(sender) }

    private func dropOperation(_ sender: NSDraggingInfo) -> NSDragOperation {
        if consoleSession(at: sender) != nil { return fileURLs(from: sender).isEmpty ? [] : .copy }
        return imageURLs(from: sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        // 돌고 있는 콘솔 위에 놓으면 보드에 이미지를 만들지 않고, 터미널처럼 그 콘솔에 파일 경로를 쳐 넣는다.
        if let session = consoleSession(at: sender) {
            let urls = fileURLs(from: sender)
            guard !urls.isEmpty else { return false }
            session.sendText(DroppedPaths.terminalText(urls.map(\.path)), submit: false)
            window?.makeFirstResponder(session.view)
            return true
        }
        let urls = imageURLs(from: sender)
        guard !urls.isEmpty else { return false }
        var p = CanvasGeometry.modelPoint(convert(sender.draggingLocation, from: nil))
        for url in urls {
            let size = AppModel.imageFrameSize(NSImage(contentsOf: url)?.size ?? CGSize(width: 400, height: 300))
            let stored = model.importImage(url)
            let node = BoardNode(kind: .image, frame: Rect(x: p.x, y: p.y, w: size.width, h: size.height),
                                 title: url.lastPathComponent, text: stored.path, strokes: [])
            model.addNode(node, to: workspaceID)
            p.x += 30; p.y += 30
        }
        return true
    }

    /// 놓는 자리에 보이는 노드 중 맨 위의 것이 돌고 있는 콘솔이면 그 세션. 헤더 위에 놓아도 콘솔로 친다.
    private func consoleSession(at info: NSDraggingInfo) -> TerminalSession? {
        let p = convert(info.draggingLocation, from: nil)
        guard let v = subviews.reversed().compactMap({ $0 as? NodeView }).first(where: { !$0.isHidden && $0.frame.contains(p) }),
              let session = model.sessions.session(for: v.nodeID), session.running else { return nil }
        return session
    }

    private func fileURLs(from info: NSDraggingInfo) -> [URL] {
        let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: opts) as? [URL] ?? []
    }

    /// 보드에 초점이 있을 때 Cmd+V: 클립보드의 그림(파일 또는 그림 자체)을 이미지 노드로 놓는다.
    @objc func paste(_ sender: Any?) {
        controller?.pasteImage()
    }

    private func imageURLs(from info: NSDraggingInfo) -> [URL] {
        let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingContentsConformToTypes: ["public.image"]]
        return info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: opts) as? [URL] ?? []
    }
}

private final class RankBox {
    let rank: [ObjectIdentifier: Int]
    let arrow: Int
    init(_ r: [ObjectIdentifier: Int], arrow: Int) { rank = r; self.arrow = arrow }
}

extension Notification.Name {
    static let canvasDoubleClick = Notification.Name("symboard.canvasDoubleClick")
}

extension NSColor {
    convenience init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        if s.count == 8 {
            self.init(srgbRed: CGFloat((v >> 24) & 0xFF) / 255, green: CGFloat((v >> 16) & 0xFF) / 255,
                      blue: CGFloat((v >> 8) & 0xFF) / 255, alpha: CGFloat(v & 0xFF) / 255)
        } else {
            self.init(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
                      blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
    }
}

/// 노드가 생기고 사라질 때의 짧은 움직임. 크기(frame)는 그대로 두고 층 변환만 쓴다(터미널 크기가 흔들리지 않게).
@MainActor
enum NodeMotion {
    static let appearDuration: CFTimeInterval = 0.2
    static let disappearDuration: CFTimeInterval = 0.15

    /// 가운데를 기준으로 s 배 줄인 변환. 층 기준점이 어느 모서리든 같은 결과가 된다.
    static func centeredScale(_ s: CGFloat, size: CGSize) -> CATransform3D {
        CATransform3DConcat(CATransform3DMakeScale(s, s, 1),
                            CATransform3DMakeTranslation(size.width * (1 - s) / 2, size.height * (1 - s) / 2, 0))
    }

    static func appear(_ v: NSView) {
        guard let layer = v.layer else { return }
        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = centeredScale(0.6, size: v.bounds.size)
        scale.toValue = CATransform3DIdentity
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        let g = CAAnimationGroup()
        g.animations = [scale, fade]
        g.duration = appearDuration
        g.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        layer.add(g, forKey: "symAppear")
    }

    static func disappear(_ v: NSView) {
        guard let layer = v.layer else { v.removeFromSuperview(); return }
        let scale = CABasicAnimation(keyPath: "transform")
        scale.fromValue = CATransform3DIdentity
        scale.toValue = centeredScale(0.92, size: v.bounds.size)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        let g = CAAnimationGroup()
        g.animations = [scale, fade]
        g.duration = disappearDuration
        g.timingFunction = CAMediaTimingFunction(name: .easeIn)
        g.fillMode = .forwards
        g.isRemovedOnCompletion = false
        CATransaction.begin()
        CATransaction.setCompletionBlock { v.removeFromSuperview() }
        layer.add(g, forKey: "symDisappear")
        CATransaction.commit()
        // 지워지는 동안 클릭을 받지 않게.
        v.isHidden = false
        (v as? NodeView)?.isEnabledForHit = false
    }
}
