import AppKit
import SymboardCore

/// 드래그로 그린 색 배경(NodeKind.backdrop)의 본문. 옅은 색 둥근 상자와 왼쪽 위 이름표를 그린다.
/// 클릭은 이름표만 받는다(NodeView.hitTest). 안쪽 빈 곳은 보드가 받아 범위 선택·더블클릭 새 콘솔이 그대로 된다.
final class BackdropNodeContent: NodeContent {
    let view: NSView
    private let body: BackdropBodyView

    init(node: BoardNode) {
        body = BackdropBodyView()
        view = body
        sync(node: node)
    }

    func sync(node: BoardNode) {
        body.hex = node.colorHex ?? SessionBackdrop.colors[0].hex
        body.title = node.title.isEmpty ? L("Background") : node.displayTitle
    }

    /// 잡을 수 있는 이름표 자리(본문 좌표, 위가 0).
    var tabRect: NSRect { body.tabRect }

    func menuItems() -> [NSMenuItem] { [] }
}

final class BackdropBodyView: NSView {
    var hex = SessionBackdrop.colors[0].hex { didSet { if hex != oldValue { needsDisplay = true } } }
    var title = "" { didSet { if title != oldValue { needsDisplay = true } } }
    static let tabHeight: CGFloat = 34
    private static let font = NSFont.systemFont(ofSize: 16, weight: .semibold)

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    var tabRect: NSRect {
        let w = (title as NSString).size(withAttributes: [.font: Self.font]).width
        return NSRect(x: 0, y: 0, width: min(bounds.width, ceil(w) + 28), height: min(bounds.height, Self.tabHeight))
    }

    override func draw(_ dirtyRect: NSRect) {
        let color = NSColor(hex: hex)
        let box = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 22, yRadius: 22)
        color.withAlphaComponent(0.10).setFill()
        box.fill()
        box.lineWidth = 1
        color.withAlphaComponent(0.4).setStroke()
        box.stroke()
        // 이름표: 상자 안에서만 칠해 위 왼쪽 모서리 곡선을 따르고, 오른쪽 아래만 둥글게. 잡아서 옮기는 손잡이다.
        let t = tabRect
        NSGraphicsContext.saveGraphicsState()
        box.addClip()
        color.withAlphaComponent(0.22).setFill()
        NSBezierPath(roundedRect: NSRect(x: t.minX - 20, y: t.minY - 20, width: t.width + 20, height: t.height + 20), xRadius: 10, yRadius: 10).fill()
        NSGraphicsContext.restoreGraphicsState()
        let attrs: [NSAttributedString.Key: Any] = [.font: Self.font, .foregroundColor: color.blended(withFraction: 0.25, of: .black) ?? color]
        let s = NSAttributedString(string: title, attributes: attrs)
        s.draw(at: NSPoint(x: t.minX + 14, y: t.midY - s.size().height / 2))
    }
}
