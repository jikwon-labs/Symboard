import Foundation
import Testing
@testable import SymboardCore

/// 세션 배경: 맨 위 콘솔에 붙인 색이 하위 콘솔·넘겨주기 카드까지 감싼다.
struct SessionBackdropTests {
    let lead = UUID(), child = UUID(), card = UUID(), grand = UUID(), other = UUID()

    var links: [NodeLink] {
        [NodeLink(from: lead, to: child, style: NodeLink.spawnedStyle),
         NodeLink(from: child, to: card, style: NodeLink.handoffStyle),
         NodeLink(from: card, to: grand, style: NodeLink.handoffStyle),
         NodeLink(from: lead, to: other)]  // 손으로 이은 선은 세션이 아니다
    }

    @Test func membersFollowSpawnedAndHandoffOnly() {
        let m = SessionBackdrop.members(of: lead, links: links)
        #expect(Set(m) == [lead, child, card, grand])
        #expect(m.first == lead)
    }

    @Test func areaWrapsVisibleMembersWithPad() {
        let rects: [UUID: Rect] = [
            lead: Rect(x: 0, y: 0, w: 100, h: 100),
            child: Rect(x: 200, y: 0, w: 100, h: 100),
            grand: Rect(x: 0, y: 300, w: 100, h: 100),
            other: Rect(x: 900, y: 900, w: 10, h: 10),
        ]
        // card 는 숨김(nil) 으로 빠진다.
        let a = SessionBackdrop.areas(roots: [(lead, "#0A84FF")], links: links) { rects[$0] }
        let p = SessionBackdrop.pad
        #expect(a == [SessionBackdrop.Area(root: lead, hex: "#0A84FF", rect: Rect(x: -p, y: -p, w: 300 + p * 2, h: 400 + p * 2))])
    }

    @Test func noVisibleMemberMeansNoArea() {
        #expect(SessionBackdrop.areas(roots: [(lead, "#0A84FF")], links: links) { _ in nil }.isEmpty)
    }

    @Test func colorNamesAreTranslated() {
        for c in SessionBackdrop.colors { #expect(Strings.ko[c.name] != nil, "\(c.name)") }
        #expect(Strings.ko["Background"] != nil)
    }

    @Test func oldBoardJSONDecodesWithoutBackdrop() throws {
        var n = BoardNode(kind: .terminal, frame: Rect(x: 0, y: 0, w: 1, h: 1), title: "t")
        let plain = try JSONDecoder().decode(BoardNode.self, from: JSONEncoder().encode(n))
        #expect(plain.backdropHex == nil)
        n.backdropHex = "#34C759"
        #expect(try JSONDecoder().decode(BoardNode.self, from: JSONEncoder().encode(n)).backdropHex == "#34C759")
    }

    /// 예전 세션 배경은 그때 감싸던 자리의 배경 노드로 바뀌고, 콘솔의 backdropHex 는 지워진다.
    @Test func migrateTurnsSessionColorIntoBackdropNode() {
        var ws = Workspace(name: "w")
        var a = BoardNode(id: lead, kind: .terminal, frame: Rect(x: 0, y: 0, w: 100, h: 100), title: "a")
        a.backdropHex = "#34C759"
        let b = BoardNode(id: child, kind: .terminal, frame: Rect(x: 200, y: 0, w: 100, h: 100), title: "b")
        ws.nodes = [a, b]
        ws.links = links
        let out = SessionBackdrop.migrate(ws)
        let p = SessionBackdrop.pad
        #expect(out.nodes.count == 3)
        #expect(out.nodes[0].kind == .backdrop)
        #expect(out.nodes[0].colorHex == "#34C759")
        #expect(out.nodes[0].frame == Rect(x: -p, y: -p, w: 300 + p * 2, h: 100 + p * 2))
        #expect(out.nodes.allSatisfy { $0.backdropHex == nil })
        // 바꿀 것이 없으면 그대로.
        #expect(SessionBackdrop.migrate(out) == out)
    }

    @Test func nextColorSkipsUsedOnes() {
        #expect(SessionBackdrop.nextColor(existing: []) == SessionBackdrop.colors[0].hex)
        #expect(SessionBackdrop.nextColor(existing: [SessionBackdrop.colors[0].hex.lowercased()]) == SessionBackdrop.colors[1].hex)
    }
}
