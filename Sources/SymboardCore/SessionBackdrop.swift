import Foundation

/// 보드에 까는 색 배경.
/// 지금은 사용자가 드래그로 그린 배경 노드(`NodeKind.backdrop`)다. 예전에는 콘솔 메뉴에서 색만 고르면 맨 위 콘솔의
/// `backdropHex` 에 두고 그 세션 트리를 감싸 그렸는데, 그 값은 불러올 때 `migrate` 가 같은 자리의 배경 노드로 바꾼다.
public enum SessionBackdrop {
    /// 고를 수 있는 색. 이름은 화면 글 열쇠(Strings.swift ko 표).
    public static let colors: [(name: String, hex: String)] = [
        ("Blue", "#0A84FF"), ("Teal", "#30B0C7"), ("Green", "#34C759"),
        ("Orange", "#FF9F0A"), ("Pink", "#FF375F"), ("Purple", "#BF5AF2"),
    ]

    /// 노드를 감싼 상자에서 배경이 더 나가는 폭.
    public static let pad: Double = 28

    /// 맨 위 노드와, 거기서 spawned·handoff 선을 따라 닿는 모든 노드(콘솔과 사이 카드).
    public static func members(of root: UUID, links: [NodeLink]) -> [UUID] {
        var out: [UUID] = [root]
        var seen: Set<UUID> = [root]
        var frontier = [root]
        while let cur = frontier.popLast() {
            for l in links where l.from == cur && AgentLimits.chainStyles.contains(l.style ?? "") && !seen.contains(l.to) {
                seen.insert(l.to)
                out.append(l.to)
                frontier.append(l.to)
            }
        }
        return out
    }

    public struct Area: Equatable, Sendable {
        public var root: UUID
        public var hex: String
        public var rect: Rect
    }

    /// 배경 색이 붙은 노드마다 트리를 감싼 영역. rect 가 nil 인 노드(숨김·없음)는 빼고,
    /// 보이는 노드가 하나도 없으면 그 영역은 만들지 않는다.
    public static func areas(roots: [(id: UUID, hex: String)], links: [NodeLink], rect: (UUID) -> Rect?) -> [Area] {
        roots.compactMap { r in
            guard let b = Rect.bounds(members(of: r.id, links: links).compactMap(rect)) else { return nil }
            return Area(root: r.id, hex: r.hex, rect: Rect(x: b.x - pad, y: b.y - pad, w: b.w + pad * 2, h: b.h + pad * 2))
        }
    }

    /// 새 배경의 기본 색. 이미 있는 배경과 겹치지 않게 다음 색을 고른다.
    public static func nextColor(existing: [String]) -> String {
        let used = Set(existing.map { $0.uppercased() })
        return colors.first { !used.contains($0.hex.uppercased()) }?.hex ?? colors[existing.count % colors.count].hex
    }

    /// 예전 세션 배경(맨 위 콘솔의 backdropHex)을 그때 감싸던 자리의 배경 노드로 바꾼다. 바꿀 것이 없으면 그대로 돌려준다.
    /// 배경 노드는 맨 앞에 넣는다(보드는 어차피 배경을 맨 밑에 그린다).
    public static func migrate(_ ws: Workspace) -> Workspace {
        let roots = ws.nodes.compactMap { n in n.backdropHex.map { (id: n.id, hex: $0) } }
        guard !roots.isEmpty else { return ws }
        var out = ws
        let frames = Dictionary(ws.nodes.map { ($0.id, $0.frame) }, uniquingKeysWith: { a, _ in a })
        let made = areas(roots: roots, links: ws.links ?? []) { frames[$0] }.map { a in
            BoardNode(kind: .backdrop, frame: a.rect, title: "Background", colorHex: a.hex)
        }
        for i in out.nodes.indices { out.nodes[i].backdropHex = nil }
        out.nodes.insert(contentsOf: made, at: 0)
        return out
    }
}
