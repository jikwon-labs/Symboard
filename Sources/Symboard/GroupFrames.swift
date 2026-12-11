import AppKit
import QuartzCore
import SymboardCore

/// 팀(그룹)에 속한 노드들을 감싸는 둥근 프레임. 머리를 끌면 노드가 함께 움직이고, 꺾쇠로 접는다.
/// 머리 밖의 몸통은 클릭을 받지 않아 보드 이동이 그대로 된다.
final class GroupFrameView: NSView {
    static let headerHeight: CGFloat = 30
    static let pad: CGFloat = 14

    let teamID: UUID
    weak var canvas: CanvasView?
    var team: Team
    var memberCount = 0
    var summary = ""
    private var dragStart: (NSPoint, [UUID: NSPoint])?
    private var moved = false
    private var headerWidth: CGFloat = 200
    /// 오케스트레이터 Connect 중일 때 테두리 위 알약. 원본 board 장면의 "Click to wire group" / "Group wired".
    enum WireState { case none, offer, wired }
    var wireState: WireState = .none {
        didSet {
            guard wireState != oldValue else { return }
            pill.state = wireState
            pill.isHidden = wireState == .none
            needsLayout = true
            needsDisplay = true
        }
    }
    private let pill = WirePillView()

    init(team: Team) {
        self.teamID = team.id
        self.team = team
        super.init(frame: .zero)
        wantsLayer = true
        pill.isHidden = true
        pill.onClick = { [weak self] in
            guard let self, let c = self.canvas?.controller, let orch = c.chrome.connectingOrchestrator else { return }
            c.toggleWire(orch, to: self.teamID)
        }
        addSubview(pill)
    }

    override func layout() {
        super.layout()
        let sz = pill.intrinsicContentSize
        pill.frame = NSRect(x: round((bounds.width - sz.width) / 2), y: Self.headerHeight - sz.height / 2, width: sz.width, height: sz.height)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    var collapsed: Bool { team.collapsed ?? false }

    /// 프레임 몸통(머리 아래)의 사각형. 연결선이 여기에 붙는다.
    var bodyRect: NSRect { NSRect(x: frame.minX, y: frame.minY + Self.headerHeight, width: frame.width, height: frame.height - Self.headerHeight) }

    private var titleAttr: NSAttributedString {
        let s = NSMutableAttributedString(string: team.name.uppercased(), attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .bold), .kern: 1.0, .foregroundColor: Theme.text])
        s.append(NSAttributedString(string: "   \(memberCount)", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium), .foregroundColor: Theme.textDim]))
        s.append(NSAttributedString(string: "  ·  \(summary)", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: Theme.textDim]))
        return s
    }

    override func draw(_ dirtyRect: NSRect) {
        let color = NSColor(hex: team.colorHex)
        let body = NSRect(x: 0.5, y: Self.headerHeight, width: bounds.width - 1, height: bounds.height - Self.headerHeight - 0.5)
        let path = NSBezierPath(roundedRect: body, xRadius: 16, yRadius: 16)
        color.withAlphaComponent(0.035).setFill()
        path.fill()
        switch wireState {
        case .none:
            color.withAlphaComponent(0.45).setStroke()
            path.lineWidth = 1
        case .offer:
            Theme.accent.withAlphaComponent(0.85).setStroke()
            path.lineWidth = 1.5
            path.setLineDash([5, 4], count: 2, phase: 0)
        case .wired:
            Theme.accent.setStroke()
            path.lineWidth = 1.5
        }
        path.stroke()

        let dot = NSRect(x: 8, y: Self.headerHeight / 2 - 4, width: 8, height: 8)
        color.setFill()
        NSBezierPath(ovalIn: dot).fill()
        let t = titleAttr
        let sz = t.size()
        t.draw(at: NSPoint(x: 24, y: (Self.headerHeight - sz.height) / 2))
        let chevX = 24 + sz.width + 10
        headerWidth = chevX + 18
        if let img = NSImage(systemSymbolName: collapsed ? "chevron.right" : "chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold)) {
            let tinted = img.tinted(Theme.textDim)
            tinted.draw(in: NSRect(x: chevX, y: Self.headerHeight / 2 - 5, width: 10, height: 10))
        }
        if collapsed {
            let s = NSAttributedString(string: "\(memberCount) hidden · click the arrow to open", attributes: [
                .font: NSFont.systemFont(ofSize: 12), .foregroundColor: Theme.textDim])
            s.draw(at: NSPoint(x: 18, y: Self.headerHeight + 16))
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let sv = superview else { return nil }
        let p = convert(point, from: sv)
        guard bounds.contains(p) else { return nil }
        if !pill.isHidden, pill.frame.contains(p) { return pill }
        if p.y <= Self.headerHeight && p.x <= headerWidth + 8 { return self }
        // 접힌 프레임은 몸통 전체를 머리처럼 다룬다.
        if collapsed { return self }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        guard let canvas else { return }
        let p = convert(event.locationInWindow, from: nil)
        if p.x >= headerWidth - 20 && p.x <= headerWidth + 8 && p.y <= Self.headerHeight {
            canvas.setGroup(teamID, collapsed: !collapsed)
            return
        }
        if event.clickCount == 2 {
            canvas.controller?.renameTeam(teamID)
            return
        }
        var origins: [UUID: NSPoint] = [:]
        for (id, v) in canvas.nodeViews where canvas.model.node(id)?.teamID == teamID { origins[id] = v.frame.origin }
        origins[teamID] = frame.origin
        moved = false
        dragStart = (canvas.convert(event.locationInWindow, from: nil), origins)
        for id in origins.keys { canvas.nodeViews[id]?.userMoving = true }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let canvas, dragStart != nil else { return }
        moved = true
        follow(event.locationInWindow)
        // 포인터가 보드 가장자리에 닿으면 화면을 밀면서 그룹도 계속 따라온다.
        canvas.startEdgeScroll(margin: CGFloat(CanvasInput.moveEdgeMargin)) { [weak self] p in self?.follow(p) }
    }

    /// 포인터 자리(창 좌표)에 맞춰 그룹 틀과 안의 노드를 옮긴다.
    private func follow(_ inWindow: NSPoint) {
        guard let canvas, let (start, origins) = dragStart else { return }
        let p = canvas.convert(inWindow, from: nil)
        let dx = round(p.x - start.x), dy = round(p.y - start.y)
        for (id, o) in origins {
            if id == teamID { setFrameOrigin(NSPoint(x: o.x + dx, y: o.y + dy)) }
            else { canvas.nodeViews[id]?.setFrameOrigin(NSPoint(x: o.x + dx, y: o.y + dy)) }
        }
        canvas.layoutLinks()
    }

    override func mouseUp(with event: NSEvent) {
        canvas?.stopEdgeScroll()
        guard let canvas, let (_, origins) = dragStart else { return }
        dragStart = nil
        for id in origins.keys { canvas.nodeViews[id]?.userMoving = false }
        if moved {
            for id in origins.keys where id != teamID { canvas.nodeViews[id]?.commitFrame() }
            canvas.layoutGroups()
        }
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let canvas, let c = canvas.controller else { return }
        let m = NSMenu()
        m.addItem(ClosureMenuItem(title: L("Rename Group...")) { c.renameTeam(self.teamID) })
        m.addItem(ClosureMenuItem(title: collapsed ? "Expand" : "Collapse") { canvas.setGroup(self.teamID, collapsed: !self.collapsed) })
        m.addItem(ClosureMenuItem(title: L("Ungroup")) { c.ungroup(self.teamID) })
        m.addItem(.separator())
        m.addItem(ClosureMenuItem(title: Ln(memberCount, "Close %d Console...", "Close %d Consoles...")) { c.closeTeam(self.teamID) })
        NSMenu.popUpContextMenu(m, with: event, for: self)
    }

    override func resetCursorRects() {
        addCursorRect(NSRect(x: 0, y: 0, width: headerWidth, height: Self.headerHeight), cursor: .openHand)
    }
}

/// 노드·그룹 사이 곡선 연결선. 선 위로 점이 흐른다. 클릭은 받지 않는다.
final class LinksView: NSView {
    var isArrowLayer = false
    private var layers: [UUID: (CAShapeLayer, CALayer, CGPath, Bool)] = [:]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 꺾이는 점을 둥근 모서리로 잇는 선(콘솔 선·화살표 공통).
    static func roundedPath(_ pts: [CGPoint]) -> CGMutablePath {
        let p = CGMutablePath()
        guard let first = pts.first, let e = pts.last, pts.count >= 2 else { return p }
        p.move(to: first)
        for i in 1..<(pts.count - 1) {
            let prev = pts[i - 1], cur = pts[i], next = pts[i + 1]
            let r = min(14, hypot(cur.x - prev.x, cur.y - prev.y) / 2, hypot(next.x - cur.x, next.y - cur.y) / 2)
            p.addArc(tangent1End: cur, tangent2End: next, radius: r)
        }
        p.addLine(to: e)
        return p
    }

    /// 다이어그램 화살표: 길(ArrowRouter)의 꺾이는 점을 둥근 모서리로 잇고 끝에 화살촉.
    static func arrowPath(_ pts: [CGPoint]) -> CGPath {
        let p = roundedPath(pts)
        guard let e = pts.last, pts.count >= 2 else { return p }
        let from = pts[pts.count - 2]
        let ang = atan2(e.y - from.y, e.x - from.x)
        for d in [CGFloat.pi * 0.8, -CGFloat.pi * 0.8] {
            p.move(to: e)
            p.addLine(to: CGPoint(x: e.x + 12 * cos(ang + d), y: e.y + 12 * sin(ang + d)))
        }
        return p
    }

    private var arrows: [UUID: (CAShapeLayer, CATextLayer?)] = [:]
    private struct RouteKey: Equatable { var ids: [UUID]; var rects: [Rect]; var obstacles: [Rect] }
    private var routeCache: (key: RouteKey, routes: [UUID: ArrowRouter.Route])?

    func updateArrows(_ segments: [(UUID, NSRect, NSRect, String?, String)], obstacles: [NSRect] = []) {
        guard let root = layer else { return }
        let ids = Set(segments.map(\.0))
        for (id, l) in arrows where !ids.contains(id) { l.0.removeFromSuperlayer(); l.1?.removeFromSuperlayer(); arrows[id] = nil }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        func rect(_ r: NSRect) -> Rect { Rect(x: r.minX, y: r.minY, w: r.width, h: r.height) }
        // 상자 자리가 그대로면 지난 길을 쓴다(보드는 다른 일로도 자주 다시 그려져서, 매번 길을 찾으면 끌기·입력이 버벅였다).
        let edges = segments.map { (id: $0.0, from: rect($0.1), to: rect($0.2)) }
        let key = RouteKey(ids: edges.map(\.id), rects: edges.flatMap { [$0.from, $0.to] }, obstacles: obstacles.map(rect))
        let routes: [UUID: ArrowRouter.Route]
        if let cached = routeCache, cached.key == key { routes = cached.routes } else {
            routes = ArrowRouter.route(edges, obstacles: key.obstacles)
            routeCache = (key, routes)
        }
        for (id, _, _, label, color) in segments {
            guard let route = routes[id] else { continue }
            let path = Self.arrowPath(route.points.map { CGPoint(x: $0.x, y: $0.y) })
            let mid = CGPoint(x: route.label.x, y: route.label.y)
            let shape = arrows[id]?.0 ?? CAShapeLayer()
            let stroke = Theme.resolved(Theme.ink(color) ?? Theme.text).cgColor
            // 상태 틱(1초)마다 불리므로 같은 값이면 다시 넣지 않는다. 넣으면 층이 매번 다시 그려졌다.
            if shape.path != path { shape.path = path }
            if shape.strokeColor != stroke { shape.strokeColor = stroke }
            shape.fillColor = nil
            shape.lineWidth = 2
            shape.lineCap = .round
            shape.lineJoin = .round
            if shape.superlayer == nil { root.addSublayer(shape) }
            var text = arrows[id]?.1
            if let label, !label.isEmpty {
                let t = text ?? CATextLayer()
                // 층 글자는 동적 색을 그릴 때 다시 풀지 않으므로 지금 모드의 색으로 고정해 넣는다(모드가 바뀌면 다시 불린다).
                let string = NSAttributedString(string: label, attributes: [.font: Theme.handwriting(size: 15), .foregroundColor: Theme.resolved(Theme.text)])
                if (t.string as? NSAttributedString) != string { t.string = string }
                t.contentsScale = 2
                t.alignmentMode = .center
                // 이름표는 선 가운데에 바탕을 깔고 얹는다(선과 글자가 겹쳐 안 읽히던 것).
                let bg = Theme.resolved(Theme.canvas).cgColor
                if t.backgroundColor != bg { t.backgroundColor = bg }
                t.cornerRadius = 5
                let size = (label as NSString).size(withAttributes: [.font: Theme.handwriting(size: 15)])
                let frame = CGRect(x: mid.x - size.width / 2 - 6, y: mid.y - size.height / 2 - 1, width: size.width + 12, height: size.height + 2)
                if t.frame != frame { t.frame = frame }
                if t.superlayer == nil { root.addSublayer(t) }
                text = t
            }
            arrows[id] = (shape, text)
        }
        CATransaction.commit()
    }

    /// faint: 에이전트가 띄운 콘솔과 부른 콘솔 사이 선(8차 3번). 모양은 같고 색만 옅다.
    private var linkCache: (key: RouteKey, routes: [UUID: [Point]])?

    /// resting: 양 끝 콘솔이 모두 쉬는 선. 회색 점선으로 그리고 흐르는 점은 뺀다.
    /// obstacles: 선이 돌아갈 노드(선 끝 상자는 알아서 뺀다).
    func update(_ segments: [(UUID, NSRect, NSRect)], faint: Set<UUID> = [], resting: Set<UUID> = [], obstacles: [NSRect] = []) {
        guard let root = layer else { return }
        let ids = Set(segments.map(\.0))
        for (id, l) in layers where !ids.contains(id) {
            l.0.removeFromSuperlayer(); l.1.removeFromSuperlayer()
            layers[id] = nil
        }
        func rect(_ r: NSRect) -> Rect { Rect(x: r.minX, y: r.minY, w: r.width, h: r.height) }
        // 선을 한꺼번에 찾아야 서로 겹치지 않게 비켜 간다. 상자 자리가 그대로면 지난 길을 쓴다.
        let edges = segments.map { (id: $0.0, from: rect($0.1), to: rect($0.2)) }
        let key = RouteKey(ids: edges.map(\.id), rects: edges.flatMap { [$0.from, $0.to] }, obstacles: obstacles.map(rect))
        let routes: [UUID: [Point]]
        if let cached = linkCache, cached.key == key { routes = cached.routes } else {
            routes = ArrowRouter.linkRoutes(edges, obstacles: key.obstacles)
            linkCache = (key, routes)
        }
        // 선 모양 바꾸기에 기본 움직임(0.25초)을 붙이지 않는다. 노드를 끌 때 선이 늦게 따라왔다(성능 점검 2차).
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for (id, _, _) in segments {
            guard let pts = routes[id] else { continue }
            let path: CGPath = Self.roundedPath(pts.map { CGPoint(x: $0.x, y: $0.y) })
            let rest = resting.contains(id)
            if let cur = layers[id], cur.2 == path, cur.3 == rest { continue }
            let shape = layers[id]?.0 ?? CAShapeLayer()
            let dot = layers[id]?.1 ?? CALayer()
            shape.path = path
            shape.fillColor = nil
            let light = faint.contains(id)
            shape.strokeColor = rest
                ? NSColor.systemGray.withAlphaComponent(light ? 0.35 : 0.6).cgColor
                : Theme.accent.withAlphaComponent(light ? 0.22 : 0.55).cgColor
            shape.lineWidth = 2.5
            shape.lineDashPattern = rest ? [6, 5] : nil
            dot.bounds = CGRect(x: 0, y: 0, width: 7, height: 7)
            dot.cornerRadius = 3.5
            dot.backgroundColor = Theme.accent.withAlphaComponent(light ? 0.45 : 1).cgColor
            dot.shadowColor = Theme.accent.cgColor
            dot.shadowOpacity = 0.9
            dot.shadowRadius = 4
            dot.shadowOffset = .zero
            // 그림자 모양을 알려 주면 매 프레임 층 모양으로 그림자를 다시 구하지 않는다(점은 끝없이 움직인다).
            dot.shadowPath = CGPath(ellipseIn: dot.bounds, transform: nil)
            if shape.superlayer == nil { root.addSublayer(shape); root.addSublayer(dot) }
            dot.removeAnimation(forKey: "flow")
            dot.isHidden = rest
            if rest { layers[id] = (shape, dot, path, rest); continue }
            let anim = CAKeyframeAnimation(keyPath: "position")
            anim.path = path
            anim.calculationMode = .paced
            let len = ArrowRouter.length(pts)
            anim.duration = max(1.6, Double(len) / 140)
            anim.repeatCount = .infinity
            // 끝없이 도는 장식이라 초당 30번이면 충분하다(화면 합성 횟수를 절반으로).
            anim.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            dot.add(anim, forKey: "flow")
            layers[id] = (shape, dot, path, rest)
        }
    }
}

extension NSImage {
    func tinted(_ color: NSColor) -> NSImage {
        let img = NSImage(size: size)
        img.lockFocus()
        draw(in: NSRect(origin: .zero, size: size))
        color.set()
        NSRect(origin: .zero, size: size).fill(using: .sourceAtop)
        img.unlockFocus()
        return img
    }
}

/// 그룹 테두리 위에 뜨는 작은 알약. offer 는 테두리색 글자의 어두운 알약, wired 는 강조색으로 채운 알약.
final class WirePillView: NSView {
    var state: GroupFrameView.WireState = .offer { didSet { invalidateIntrinsicContentSize(); needsDisplay = true; setAccessibilityLabel(title) } }
    var onClick: (() -> Void)?

    override var isFlipped: Bool { true }

    var title: String { state == .wired ? "Group wired" : "Click to wire group" }

    private var attr: NSAttributedString {
        NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: state == .wired ? NSColor.white : Theme.accent])
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: ceil(attr.size().width) + 40, height: 22)
    }

    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: r, xRadius: r.height / 2, yRadius: r.height / 2)
        if state == .wired {
            Theme.accent.setFill(); path.fill()
        } else {
            Theme.canvas.setFill(); path.fill()
            Theme.accent.withAlphaComponent(0.6).setStroke(); path.lineWidth = 1; path.stroke()
        }
        let icon = NSImage(systemSymbolName: state == .wired ? "link" : "plus.circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))?.tinted(state == .wired ? .white : Theme.accent)
        icon?.draw(in: NSRect(x: 9, y: 5, width: 12, height: 12))
        let a = attr
        a.draw(at: NSPoint(x: 27, y: (bounds.height - a.size().height) / 2))
    }

    override func mouseDown(with event: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { title }
    override func accessibilityPerformPress() -> Bool { onClick?(); return true }
}

/// 세션 배경(SessionBackdrop) 층. 보드 맨 아래에 깔리고 클릭은 받지 않는다.
/// 바뀐 영역만 경로를 다시 넣는다(노드를 끄는 동안 선 다시 긋기마다 불린다).
final class BackdropView: NSView {
    private var layers: [UUID: (layer: CAShapeLayer, area: SessionBackdrop.Area)] = [:]

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var isEmpty: Bool { layers.isEmpty }

    func update(_ areas: [SessionBackdrop.Area]) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let live = Set(areas.map(\.root))
        for (id, l) in layers where !live.contains(id) {
            l.layer.removeFromSuperlayer()
            layers[id] = nil
        }
        for a in areas {
            if let old = layers[a.root], old.area == a { continue }
            let shape = layers[a.root]?.layer ?? {
                let s = CAShapeLayer()
                s.lineWidth = 1
                layer?.addSublayer(s)
                return s
            }()
            let r = CGRect(x: a.rect.x, y: a.rect.y, width: a.rect.w, height: a.rect.h)
            shape.path = CGPath(roundedRect: r, cornerWidth: 28, cornerHeight: 28, transform: nil)
            let color = NSColor(hex: a.hex)
            shape.fillColor = color.withAlphaComponent(0.09).cgColor
            shape.strokeColor = color.withAlphaComponent(0.35).cgColor
            layers[a.root] = (shape, a)
        }
    }
}
