import Foundation

/// 세션(맨 위 콘솔과 그 콘솔이 띄운 하위 콘솔·넘겨주기 카드) 뒤에 까는 색 배경.
/// 색은 맨 위 콘솔의 `backdropHex` 에 두고, 영역은 그릴 때마다 트리 노드를 감싸 새로 잡는다.
public enum SessionBackdrop {
    /// 메뉴에 보이는 색. 이름은 화면 글 열쇠(Strings.swift ko 표).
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
}
