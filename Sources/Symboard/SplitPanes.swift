import AppKit

/// 보드 한 칸(좌우 분할). 보드 화면(스크롤)과, 나눴을 때만 보이는 이름표·지금 칸 테두리를 든다.
final class BoardPane: NSView {
    let scroll = BoardScrollView(frame: .zero)
    /// 이 칸이 보여 주는 작업공간. 분할을 끈 오른쪽 칸은 nil.
    var workspaceID: UUID?
    private let nameTag = NSView()
    private let label = NSTextField(labelWithString: "")
    private let ring = PassThroughView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        // 이름표: 위쪽 막대 바로 아래 가운데. 누르면 그 칸을 누른 것과 같게 칸을 바꾼다(아래로 지나가게 두지 않는다).
        nameTag.wantsLayer = true
        nameTag.layer?.cornerRadius = 9
        nameTag.layer?.borderWidth = 1
        nameTag.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 11, weight: .medium)
        label.lineBreakMode = .byTruncatingMiddle
        label.translatesAutoresizingMaskIntoConstraints = false
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        nameTag.addSubview(label)
        addSubview(nameTag)

        ring.wantsLayer = true
        ring.layer?.borderWidth = 1.5
        ring.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ring)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            ring.topAnchor.constraint(equalTo: topAnchor),
            ring.leadingAnchor.constraint(equalTo: leadingAnchor),
            ring.trailingAnchor.constraint(equalTo: trailingAnchor),
            ring.bottomAnchor.constraint(equalTo: bottomAnchor),
            nameTag.topAnchor.constraint(equalTo: topAnchor, constant: 58),
            nameTag.centerXAnchor.constraint(equalTo: centerXAnchor),
            nameTag.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -40),
            label.leadingAnchor.constraint(equalTo: nameTag.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: nameTag.trailingAnchor, constant: -10),
            label.topAnchor.constraint(equalTo: nameTag.topAnchor, constant: 3),
            label.bottomAnchor.constraint(equalTo: nameTag.bottomAnchor, constant: -3),
        ])
        setSplit(false, active: true, title: "")
    }

    required init?(coder: NSCoder) { fatalError() }

    private var isSplit = false
    private var isActive = true

    /// 나눴을 때만 이름표와 테두리를 보인다. 지금 칸은 강조색 테두리, 다른 칸은 흐린 이름표.
    func setSplit(_ split: Bool, active: Bool, title: String) {
        isSplit = split
        isActive = active
        label.stringValue = title
        nameTag.isHidden = !split
        ring.isHidden = !split || !active
        paint()
    }

    private func paint() {
        NSApp.effectiveAppearance.performAsCurrentDrawingAppearance {
            ring.layer?.borderColor = Theme.accent.withAlphaComponent(0.55).cgColor
            nameTag.layer?.backgroundColor = Theme.surface.withAlphaComponent(0.92).cgColor
            nameTag.layer?.borderColor = (isActive ? Theme.accent.withAlphaComponent(0.6) : Theme.border).cgColor
            label.textColor = isActive ? Theme.text : Theme.textDim
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint()
    }
}

/// 마우스를 받지 않는 덮개(테두리 그리기용).
final class PassThroughView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 좌우 두 칸을 나누는 막대. 얇게 그리고, 잡는 자리는 양옆으로 넓힌다.
final class PaneSplitView: NSSplitView, NSSplitViewDelegate {
    /// 사용자가 경계를 옮겨 왼쪽 칸 비율이 바뀌었을 때.
    var onRatioChange: ((CGFloat) -> Void)?
    static let minPane: CGFloat = 360

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isVertical = true
        dividerStyle = .thin
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError() }

    override var dividerColor: NSColor { Theme.border }

    /// 오른쪽 칸을 숨겼으면 경계도 없다. NSSplitView 는 숨긴 칸을 접힌 칸으로 보고 경계를 계속 그려서,
    /// 한 칸으로 돌아간 뒤에도 가운데 선이 남았다.
    private var single: Bool { subviews.count < 2 || subviews[1].isHidden }
    override var dividerThickness: CGFloat { single ? 0 : super.dividerThickness }
    override func drawDivider(in rect: NSRect) {
        if !single { super.drawDivider(in: rect) }
    }

    /// 칸을 보이거나 숨긴 뒤 부른다. 칸 크기를 다시 나누고 예전 경계 그림을 지운다.
    func refresh() {
        adjustSubviews()
        needsLayout = true
        needsDisplay = true
    }

    /// 왼쪽 칸 비율(0~1)로 경계를 놓는다.
    func place(ratio: CGFloat) {
        // 창이 처음 뜨는 중(앱 시작 때 되살리기)이면 크기가 아직 0이라 먼저 배치를 끝낸다.
        superview?.layoutSubtreeIfNeeded()
        refresh()
        let w = bounds.width
        guard w > 0 else { return }
        let x = min(max(w * ratio, Self.minPane), w - Self.minPane)
        setPosition(x, ofDividerAt: 0)
    }

    var ratio: CGFloat? {
        guard subviews.count == 2, !subviews[1].isHidden, bounds.width > 0 else { return nil }
        return subviews[0].frame.width / bounds.width
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat {
        Self.minPane
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate p: CGFloat, ofSubviewAt i: Int) -> CGFloat {
        bounds.width - Self.minPane
    }

    func splitView(_ splitView: NSSplitView, effectiveRect proposed: NSRect, forDrawnRect drawn: NSRect, ofDividerAt i: Int) -> NSRect {
        proposed.insetBy(dx: -4, dy: 0)
    }

    /// 창 크기가 바뀌면 비율을 지킨다(기본은 오른쪽 칸만 늘고 준다).
    private var lastRatio: CGFloat = 0.5
    func splitView(_ splitView: NSSplitView, resizeSubviewsWithOldSize oldSize: NSSize) {
        guard subviews.count == 2, !subviews[1].isHidden, oldSize.width > 0 else {
            // 한 칸이면 왼쪽 칸이 꽉 찬다(숨긴 칸 몫으로 자리를 남기지 않는다).
            subviews.first?.frame = bounds
            return
        }
        let r = subviews[0].frame.width / oldSize.width
        let w = bounds.width, d = dividerThickness, h = bounds.height
        let left = min(max((w * r).rounded(), Self.minPane), max(Self.minPane, w - Self.minPane - d))
        subviews[0].frame = NSRect(x: 0, y: 0, width: left, height: h)
        subviews[1].frame = NSRect(x: left + d, y: 0, width: max(0, w - left - d), height: h)
    }

    func splitViewDidResizeSubviews(_ notification: Notification) {
        // 경계를 손으로 끈 것만 적는다(창 크기 바꾸기는 비율을 지킨다).
        guard let r = ratio, NSApp.currentEvent?.type == .leftMouseDragged || NSApp.currentEvent?.type == .leftMouseUp else { return }
        if abs(r - lastRatio) > 0.001 { lastRatio = r; onRatioChange?(r) }
    }
}
