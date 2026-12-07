import AppKit
import SymboardCore

/// 끌어다 놓은 이미지 노드. 보드의 펜 도구가 켜져 있으면 이미지 위에 표시를 그린다.
/// 획 좌표는 이미지 영역 기준 0~1 로 저장해서 노드 크기를 바꿔도 같은 자리에 남는다.
final class ImageContent: NodeContent {
    let nodeID: UUID
    unowned let model: AppModel
    let markup: ImageMarkupView
    var view: NSView { markup }

    init(node: BoardNode, model: AppModel) {
        nodeID = node.id
        self.model = model
        markup = ImageMarkupView()
        markup.image = node.text.flatMap { Self.loadImage(path: $0) }
        markup.strokes = node.strokes ?? []
        markup.onStroke = { [weak self] s in
            guard let self else { return }
            self.model.mutateNode(self.nodeID) { $0.strokes = ($0.strokes ?? []) + [s] }
        }
    }

    /// 긴 변이 이만큼(화소)을 넘는 그림은 줄여서 들고 있는다. 스크린샷·사진 원본(수천 화소)을 그대로 풀어 두면
    /// 노드 하나에 수십 MB 를 먹고, 다시 그릴 때마다 CPU 가 큰 그림을 줄였다. 노드를 크게 키워 봐도 2배 화면에서 충분한 크기다.
    static let maxPixel = 2400

    static func loadImage(path: String) -> NSImage? {
        let url = URL(fileURLWithPath: path) as CFURL
        guard let src = CGImageSourceCreateWithURL(url, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int else {
            return NSImage(contentsOfFile: path)
        }
        // 작은 그림, 움직이는 그림(GIF 등 여러 장)은 예전처럼 그대로 연다.
        guard max(w, h) > maxPixel, CGImageSourceGetCount(src) == 1 else { return NSImage(contentsOfFile: path) }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return NSImage(contentsOfFile: path) }
        // 크기(포인트)는 줄인 화소 그대로 둔다. 노드 안에서 비율만 쓰므로(imageRect) 보이는 모양은 같다.
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    func sync(node: BoardNode) {
        if markup.strokes != (node.strokes ?? []) {
            markup.strokes = node.strokes ?? []
            markup.needsDisplay = true
        }
    }

    func menuItems() -> [NSMenuItem] {
        [ClosureMenuItem(title: L("Clear Markup")) { [weak self] in
            guard let self else { return }
            self.model.mutateNode(self.nodeID) { $0.strokes = [] }
            self.markup.strokes = []
            self.markup.needsDisplay = true
        }]
    }
}

final class ImageMarkupView: NSView {
    var image: NSImage?
    var strokes: [Stroke] = []
    var onStroke: ((Stroke) -> Void)?
    private var current: [Point]?

    override var isFlipped: Bool { true }

    private var penOn: Bool {
        var v: NSView? = superview
        while let cur = v, !(cur is CanvasView) { v = cur.superview }
        return (v as? CanvasView)?.tool == .pen
    }

    /// 이미지가 실제로 그려지는 사각형(비율 유지).
    var imageRect: NSRect {
        guard let image, image.size.width > 0, image.size.height > 0 else { return bounds }
        let s = min(bounds.width / image.size.width, bounds.height / image.size.height)
        let w = image.size.width * s, h = image.size.height * s
        return NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(calibratedWhite: 0.08, alpha: 1).setFill()
        bounds.fill()
        let r = imageRect
        if let image {
            image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        } else {
            let s = NSAttributedString(string: "Image not found", attributes: [.foregroundColor: NSColor.secondaryLabelColor])
            s.draw(at: NSPoint(x: 10, y: 10))
        }
        for s in strokes { draw(s, in: r) }
        if let cur = current { draw(Stroke(points: cur), in: r) }
    }

    private func draw(_ s: Stroke, in r: NSRect) {
        guard let first = s.points.first else { return }
        let path = NSBezierPath()
        path.lineWidth = s.width
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        func p(_ q: Point) -> NSPoint { NSPoint(x: r.minX + q.x * r.width, y: r.minY + q.y * r.height) }
        path.move(to: p(first))
        for q in s.points.dropFirst() { path.line(to: p(q)) }
        if s.points.count == 1 { path.line(to: NSPoint(x: p(first).x + 0.1, y: p(first).y)) }
        NSColor(hex: s.colorHex).setStroke()
        path.stroke()
    }

    private func normalized(_ event: NSEvent) -> Point {
        let r = imageRect
        let q = convert(event.locationInWindow, from: nil)
        return Point(x: Double((q.x - r.minX) / max(r.width, 1)), y: Double((q.y - r.minY) / max(r.height, 1)))
    }

    override func mouseDown(with event: NSEvent) {
        (superview as? NodeView)?.beginInteraction()
        guard penOn else { return }
        current = [normalized(event)]
    }

    override func mouseDragged(with event: NSEvent) {
        guard current != nil else { return }
        current?.append(normalized(event))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let pts = current else { return }
        current = nil
        let s = Stroke(points: pts)
        strokes.append(s)
        onStroke?(s)
        needsDisplay = true
    }
}
