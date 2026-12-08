import AppKit

/// 노드 머리 줄의 그림 단추(성능 점검 7차). NSButton·NSImageView 는 보드 배율이 한 단계 바뀔 때마다 템플릿 그림의 색을
/// 다시 정하고 그림을 다시 골라(`_NSSimpleImageView updateLayer`), 노드 260개 보드에서 확대·축소 한 단계의 약 35% 를 썼다.
/// 여기서는 색을 입힌 그림을 한 번 구워 층 내용으로 두고, 배율이 바뀌어도 같은 그림을 그대로 쓴다.
final class IconButton: NSView {
    weak var target: AnyObject?
    var action: Selector?
    /// SF Symbol 이름. nil 이면 그림이 없다.
    var symbol: String? { didSet { if symbol != oldValue { needsDisplay = true } } }
    var pointSize: CGFloat = 11 { didSet { if pointSize != oldValue { shownFor = nil; needsDisplay = true } } }
    var weight: NSFont.Weight = .semibold
    var contentTintColor: NSColor = Theme.textDim { didSet { shownFor = nil; needsDisplay = true } }
    private var pressed = false { didSet { layer?.opacity = pressed ? 0.5 : 1 } }
    private var shownKey: String?
    /// 마지막으로 그림을 정한 조건. 같으면 문자열 열쇠도 만들지 않고 바로 끝낸다(배율이 바뀔 때마다 불린다).
    private var shownFor: (symbol: String, size: CGSize, tint: NSColor, appearance: NSAppearance.Name)?

    init(symbol: String? = nil, pointSize: CGFloat = 11) {
        self.symbol = symbol
        self.pointSize = pointSize
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        guard let symbol, bounds.width >= 1, bounds.height >= 1 else {
            layer.contents = nil
            shownKey = nil
            shownFor = nil
            return
        }
        let appearance = effectiveAppearance.name
        if let f = shownFor, f.symbol == symbol, f.size == bounds.size, f.tint === contentTintColor, f.appearance == appearance { return }
        shownFor = (symbol, bounds.size, contentTintColor, appearance)
        var rgba = [CGFloat](repeating: 0, count: 4)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            (contentTintColor.usingColorSpace(.deviceRGB) ?? .gray).getComponents(&rgba)
        }
        let key = "\(symbol)|\(pointSize)|\(weight.rawValue)|\(Int(bounds.width))x\(Int(bounds.height))|\(rgba.map { Int($0 * 255) })"
        // 배율이 바뀌어 AppKit 이 다시 부르면 여기서 바로 끝난다.
        if key == shownKey { return }
        shownKey = key
        layer.contents = Self.image(key: key, symbol: symbol, pointSize: pointSize, weight: weight, size: bounds.size,
                                    color: NSColor(deviceRed: rgba[0], green: rgba[1], blue: rgba[2], alpha: rgba[3]))
        layer.contentsGravity = .resize
    }

    override func layout() {
        super.layout()
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        shownFor = nil
        needsDisplay = true
    }

    private static var cache: [String: CGImage] = [:]

    /// 4배 해상도로 구운 그림. 같은 기호·크기·색이면 모든 노드가 한 장을 같이 쓴다.
    private static func image(key: String, symbol: String, pointSize: CGFloat, weight: NSFont.Weight,
                              size: CGSize, color: NSColor) -> CGImage? {
        if let c = cache[key] { return c }
        let scale: CGFloat = 4
        guard let base = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: pointSize, weight: weight)),
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)
        else { return nil }
        rep.size = size
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let s = base.size
        let r = NSRect(x: ((size.width - s.width) / 2).rounded(), y: ((size.height - s.height) / 2).rounded(), width: s.width, height: s.height)
        base.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1)
        color.set()
        r.fill(using: .sourceAtop)
        NSGraphicsContext.restoreGraphicsState()
        let img = rep.cgImage
        cache[key] = img
        return img
    }

    // MARK: 누르기

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        action == nil ? nil : super.hitTest(point)
    }

    override func mouseDown(with event: NSEvent) { pressed = true }

    override func mouseDragged(with event: NSEvent) {
        pressed = bounds.contains(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        let inside = bounds.contains(convert(event.locationInWindow, from: nil))
        pressed = false
        if inside, let action { NSApp.sendAction(action, to: target, from: self) }
    }

    // MARK: 손쉬운 사용

    override func isAccessibilityElement() -> Bool { action != nil }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityLabel() -> String? { toolTip }
    override func accessibilityPerformPress() -> Bool {
        guard let action else { return false }
        return NSApp.sendAction(action, to: target, from: self)
    }
}

/// 노드 머리 줄의 글자(성능 점검 7차). NSTextField 는 보드 배율이 한 단계 바뀔 때마다 모양에 맞춰 층을 다시 꾸며
/// (`NSTextField updateLayer`), 노드 260개 보드에서 확대·축소 한 단계의 약 10% 를 썼다. 글자를 그림으로 구워 층 내용으로 두고,
/// 보드의 진짜 배율이 올라 더 선명해야 할 때만 다시 굽는다. 그림만 키우고 줄이는 동안(진짜 배율이 그대로)에는 다시 굽지 않는다.
final class HeaderLabel: NSView {
    var stringValue = "" { didSet { if stringValue != oldValue { invalidate() } } }
    var font: NSFont = .systemFont(ofSize: 12) { didSet { invalidate() } }
    var textColor: NSColor = Theme.text { didSet { invalidate() } }
    /// NSTextField 와 같은 이름만 받는다. 늘 끝을 줄임표로 자른다.
    var lineBreakMode: NSLineBreakMode = .byTruncatingTail
    private var shown: (size: CGSize, scale: CGFloat, appearance: NSAppearance.Name)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    convenience init(labelWithString s: String) {
        self.init(frame: .zero)
        stringValue = s
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    private var attributes: [NSAttributedString.Key: Any] {
        let p = NSMutableParagraphStyle()
        p.lineBreakMode = .byTruncatingTail
        return [.font: font, .foregroundColor: textColor, .paragraphStyle: p]
    }

    /// NSTextField.sizeToFit 처럼 글자 너비(좌우 2pt 여백 포함)로 맞춘다.
    func sizeToFit() {
        let w = ceil((stringValue as NSString).size(withAttributes: [.font: font]).width) + 4
        setFrameSize(NSSize(width: w, height: frame.height > 0 ? frame.height : ceil(font.ascender - font.descender + font.leading) + 1))
    }

    private func invalidate() {
        shown = nil
        needsDisplay = true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        invalidate()
    }

    override func layout() {
        super.layout()
        if shown?.size != bounds.size { needsDisplay = true }
    }

    override func updateLayer() {
        guard let layer else { return }
        guard !stringValue.isEmpty, bounds.width >= 1, bounds.height >= 1 else {
            layer.contents = nil
            shown = nil
            return
        }
        let mag = (enclosingScrollView?.magnification ?? 1)
        let scale = min(8, max(1, (window?.backingScaleFactor ?? 2) * max(1, mag)))
        let appearance = effectiveAppearance.name
        if let s = shown, s.size == bounds.size, s.scale >= scale, s.appearance == appearance { return }
        shown = (bounds.size, scale, appearance)
        let w = Int(ceil(bounds.width * scale)), h = Int(ceil(bounds.height * scale))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let base = NSGraphicsContext(bitmapImageRep: rep) else { return }
        rep.size = bounds.size
        let cg = base.cgContext
        cg.scaleBy(x: scale, y: scale)
        cg.translateBy(x: 0, y: bounds.height)
        cg.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            (stringValue as NSString).draw(with: bounds.insetBy(dx: 2, dy: 0),
                                           options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attributes)
        }
        NSGraphicsContext.restoreGraphicsState()
        layer.contents = rep.cgImage
        layer.contentsGravity = .resize
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func isAccessibilityElement() -> Bool { !stringValue.isEmpty }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func accessibilityValue() -> Any? { stringValue }
}
