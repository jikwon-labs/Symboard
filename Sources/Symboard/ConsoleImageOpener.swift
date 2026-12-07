import AppKit
import SymboardCore

/// 콘솔의 그림 파일 경로 Cmd+클릭.
/// - Cmd+클릭: 그림을 상태 폴더 images/ 에 복사해 콘솔 옆 이미지 타일로 띄우고 콘솔과 선으로 잇는다.
///   claude 의 캡처는 대개 임시 폴더(/private/tmp)에 있어 재시동하면 사라지므로 원본 경로를 그대로 쓰지 않는다.
///   이 콘솔에 이어진 이미지 타일 중 내용이 같은 그림이 있으면 새로 만들지 않고 그 타일로 간다.
/// - Cmd+Shift+클릭: 기본 앱(미리보기 등)으로 연다.
extension WebLinkOpener {
    func openImage(_ path: String, from consoleID: UUID, external: Bool) {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue else {
            controller.chrome.flash(String(format: L("Image not found: %@"), (path as NSString).lastPathComponent))
            return
        }
        let source = URL(fileURLWithPath: path)
        if external {
            NSWorkspace.shared.open(source)
            return
        }
        let model = controller.model
        guard let wsID = model.workspaceID(containing: consoleID), wsID == model.selectedWorkspace.id,
              let ws = model.state.workspaces.first(where: { $0.id == wsID }) else { return }
        let data = try? Data(contentsOf: source)
        let linked = (ws.links ?? []).filter { $0.from == consoleID && $0.style == ConsoleImageLinks.linkStyle }
            .compactMap { l in ws.nodes.first { $0.id == l.to && $0.kind == .image } }
        if let data, let same = linked.last(where: { n in n.text.flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) } == data }) {
            reveal(same.id, in: wsID)
            return
        }
        let dir = model.store.directory.appendingPathComponent("images", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let copy = dir.appendingPathComponent("console-\(UUID().uuidString.prefix(8))-\(source.lastPathComponent)")
        guard (try? fm.copyItem(at: source, to: copy)) != nil else {
            controller.chrome.flash(L("Could not copy the image"))
            return
        }
        let size = ImageContent.loadImage(path: copy.path)?.size ?? CGSize(width: 400, height: 300)
        let scale = min(1, 520 / max(size.width, 1))
        let f = controller.besideFrame(w: size.width * scale, h: size.height * scale, near: consoleID)
        let node = BoardNode(kind: .image, frame: f, title: source.lastPathComponent, text: copy.path, strokes: [])
        model.addNode(node, to: wsID)
        model.mutateWorkspace(wsID) { w in
            var links = w.links ?? []
            links.append(NodeLink(from: consoleID, to: node.id, style: ConsoleImageLinks.linkStyle))
            w.links = links
        }
        let canvas = controller.existingCanvas(for: wsID)
        canvas?.reloadNodes()
        canvas?.layoutLinks()
        reveal(node.id, in: wsID)
    }
}
