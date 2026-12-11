import AppKit
import SymboardCore

/// 이미지 노드의 연결 손잡이를 콘솔 위에 놓았을 때. 파일을 콘솔에 끌어다 놓는 것과 같은 일을 한 번에 한다.
/// - 콘솔 → 이미지 선(ConsoleImageLinks.linkStyle)을 한 줄만 잇는다. 이미 이어져 있으면 새로 긋지 않는다.
/// - 콘솔 입력 칸에 그림 경로를 넣는다(Enter 는 치지 않음). claude·codex 는 이렇게 들어온 경로를 첨부 그림으로 받는다.
/// - 그림 위에 펜으로 표시를 그렸으면 표시까지 구운 PNG 를 넘긴다. 콘솔이 원본만 받으면 무엇을 가리켰는지 모른다.
extension MainWindowController {
    func connectImage(_ imageID: UUID, to consoleID: UUID) {
        guard let image = model.node(imageID), image.kind == .image,
              let console = model.node(consoleID), console.kind == .terminal,
              let wsID = model.workspaceID(containing: imageID) else { return }
        guard let session = model.sessions.session(for: consoleID), session.running else {
            chrome.flash(L("The console is not running"))
            return
        }
        guard let src = image.text, FileManager.default.fileExists(atPath: src) else {
            chrome.flash(String(format: L("Image not found: %@"), image.title))
            return
        }
        let path = Self.markedImage(image, in: model.imagesDirectory)?.path ?? src
        model.mutateWorkspace(wsID) { ws in
            var links = ws.links ?? []
            let linked = links.contains { l in
                l.style == ConsoleImageLinks.linkStyle
                    && ((l.from == consoleID && l.to == imageID) || (l.from == imageID && l.to == consoleID))
            }
            if !linked { links.append(NodeLink(from: consoleID, to: imageID, style: ConsoleImageLinks.linkStyle)) }
            ws.links = links
        }
        existingCanvas(for: wsID)?.layoutLinks()
        session.sendText(DroppedPaths.terminalText([path]), submit: false)
        window?.makeFirstResponder(session.view)
        chrome.flash(String(format: L("Image sent to %@"), console.title))
    }

    /// 표시를 그린 그림이면 표시까지 그린 PNG 를 images/marked-<노드>.png 에 써서 돌려준다. 표시가 없거나 실패하면 nil.
    /// 획 굵기는 보드에서 보이던 크기(pt) 기준이라, 그림 크기에 맞게 늘려 같은 굵기로 보이게 한다.
    static func markedImage(_ node: BoardNode, in dir: URL) -> URL? {
        guard let strokes = node.strokes, !strokes.isEmpty, let path = node.text,
              let img = ImageContent.loadImage(path: path), let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return nil }
        let w = cg.width, h = cg.height
        guard w > 0, h > 0, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        // 노드 안에서 그림이 그려지던 너비(비율 유지). 이 너비 대비 화소 너비만큼 획을 굵게 한다.
        let shown = min(node.frame.w / Double(w), node.frame.h / Double(h)) * Double(w)
        let scale = CGFloat(Double(w) / max(shown, 1))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        let r = NSRect(x: 0, y: 0, width: w, height: h)
        NSImage(cgImage: cg, size: r.size).draw(in: r)
        // 획 좌표는 위가 0 인 0~1 값이다. 판은 아래가 0 이라 y 를 뒤집는다.
        func p(_ q: Point) -> NSPoint { NSPoint(x: q.x * Double(w), y: (1 - q.y) * Double(h)) }
        for s in strokes {
            guard let first = s.points.first else { continue }
            let bp = NSBezierPath()
            bp.lineWidth = s.width * scale
            bp.lineCapStyle = .round
            bp.lineJoinStyle = .round
            bp.move(to: p(first))
            for q in s.points.dropFirst() { bp.line(to: p(q)) }
            if s.points.count == 1 { bp.line(to: NSPoint(x: p(first).x + 0.1, y: p(first).y)) }
            NSColor(hex: s.colorHex).setStroke()
            bp.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let out = dir.appendingPathComponent("marked-\(node.id.uuidString.prefix(8)).png")
        return (try? png.write(to: out)) != nil ? out : nil
    }
}
