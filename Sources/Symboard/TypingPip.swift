import AppKit
import SymboardCore

/// 화면 밖(또는 너무 작게 보여 못 읽는) 콘솔에 치고 있을 때 오른쪽 아래에 뜨는 작은 미리보기.
/// 커서 둘레 몇 줄과 조합 중인 글을 보여 준다. 누르면 그 콘솔로 가고, × 는 다음 입력까지 숨긴다.
final class TypingPip: NSView {
    var onOpen: (() -> Void)?
    var onClose: (() -> Void)?
    private let title = NSTextField(labelWithString: "")
    private let body = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    static let width: CGFloat = 460
    private lazy var widthConstraint = widthAnchor.constraint(equalToConstant: Self.width)

    /// 나눈 화면에서는 칸 폭에 맞춰 좁힌다.
    func setCompact(_ on: Bool) { widthConstraint.constant = on ? 380 : Self.width }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.borderWidth = 1
        layer?.masksToBounds = true

        title.font = .systemFont(ofSize: 11, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.translatesAutoresizingMaskIntoConstraints = false
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        body.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        body.maximumNumberOfLines = 0
        body.lineBreakMode = .byClipping
        body.cell?.wraps = false
        body.translatesAutoresizingMaskIntoConstraints = false
        body.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        closeButton.bezelStyle = .regularSquare
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: L("Hide preview"))?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        closeButton.toolTip = L("Hide preview")
        closeButton.target = self
        closeButton.action = #selector(closeTapped)
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        for v in [title, body, closeButton] as [NSView] { addSubview(v) }
        NSLayoutConstraint.activate([
            widthConstraint,
            title.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            title.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: title.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            closeButton.widthAnchor.constraint(equalToConstant: 18),
            closeButton.heightAnchor.constraint(equalToConstant: 18),
            body.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 6),
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            body.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10),
        ])
        toolTip = L("Click to go to this console")
        paint()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// 콘솔 바탕과 비슷하게 어둡게 칠한다(화면 모드와 상관없이 콘솔은 어둡다).
    private func paint() {
        layer?.backgroundColor = NSColor(hex: "#141312").withAlphaComponent(0.96).cgColor
        layer?.borderColor = Theme.accent.withAlphaComponent(0.7).cgColor
        title.textColor = NSColor(hex: "#ECE7E2")
        body.textColor = NSColor(hex: "#D8D2CC")
        closeButton.contentTintColor = NSColor(hex: "#8F8882")
    }

    private var lastText = ""

    func show(title t: String, lines: [String]) {
        if title.stringValue != t { title.stringValue = t }
        let text = lines.isEmpty ? " " : lines.joined(separator: "\n")
        if text != lastText { lastText = text; body.stringValue = text }
    }

    @objc private func closeTapped() { onClose?() }

    /// 글 칸을 눌러도 이 창이 받게 한다(× 단추만 따로).
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let v = super.hitTest(point) else { return nil }
        return v.isDescendant(of: closeButton) ? v : self
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onOpen?() }
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
