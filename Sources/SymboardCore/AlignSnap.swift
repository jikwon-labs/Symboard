import Foundation

/// 노드를 끌 때 옆 노드와 줄 맞추기. 끄는 노드의 왼쪽·가운데·오른쪽(세로는 위·가운데·아래)이
/// 다른 노드의 같은 줄에 가까워지면 그 줄에 붙이고, 어디에 맞았는지 안내선으로 돌려준다.
/// 가장자리는 가장자리끼리(왼쪽↔오른쪽 포함), 가운데는 가운데끼리만 맞춘다.
public enum AlignSnap {
    /// 안내선 하나. `vertical` 이면 x = `position` 인 세로선이고 `from`~`to` 는 y 범위다. `horizontal` 은 그 반대.
    public struct Guide: Equatable, Sendable {
        public enum Axis: Equatable, Sendable { case vertical, horizontal }
        /// align: 줄이 맞은 점선. measure: 크기가 같은 노드의 변 길이를 재는 치수선(`position` 은 그 변의 바깥 가장자리).
        public enum Kind: Equatable, Sendable { case align, measure }
        public var axis: Axis
        public var position: Double
        public var from: Double
        public var to: Double
        public var kind: Kind

        public init(axis: Axis, position: Double, from: Double, to: Double, kind: Kind = .align) {
            self.axis = axis; self.position = position; self.from = from; self.to = to; self.kind = kind
        }
    }

    public struct Result: Equatable, Sendable {
        /// 붙인 뒤의 자리(`snap`)나 크기(`resize`).
        public var rect: Rect
        public var guides: [Guide]
    }

    /// `moving` 을 `others` 에 맞춘다. `threshold` 는 붙는 거리(캔버스 좌표). 가로와 세로는 따로 본다.
    public static func snap(_ moving: Rect, to others: [Rect], threshold: Double) -> Result {
        guard threshold > 0, !others.isEmpty else { return Result(rect: moving, guides: []) }
        var r = moving
        let dx = bestDelta(lines(r.x, r.w), others.map { lines($0.x, $0.w) }, threshold)
        let dy = bestDelta(lines(r.y, r.h), others.map { lines($0.y, $0.h) }, threshold)
        if let dx { r.x += dx }
        if let dy { r.y += dy }
        var guides: [Guide] = []
        if dx != nil {
            guides += matched(lines(r.x, r.w), others.map { (lines($0.x, $0.w), $0.y, $0.y + $0.h) }, span: (r.y, r.y + r.h))
                .map { Guide(axis: .vertical, position: $0.0, from: $0.1, to: $0.2) }
        }
        if dy != nil {
            guides += matched(lines(r.y, r.h), others.map { (lines($0.y, $0.h), $0.x, $0.x + $0.w) }, span: (r.x, r.x + r.w))
                .map { Guide(axis: .horizontal, position: $0.0, from: $0.1, to: $0.2) }
        }
        return Result(rect: r, guides: guides)
    }

    /// 오른쪽 아래 손잡이로 크기를 바꿀 때 맞춘다. 왼쪽 위는 그대로 두고 폭·높이만 바꾼다.
    /// 오른쪽(아래) 가장자리가 옆 노드의 가장자리 줄에 가까워지거나, 폭(높이)이 옆 노드와 거의 같아지면 붙인다.
    /// 줄이 맞으면 점선, 크기가 같으면 두 노드 옆에 치수선을 돌려준다. 치수선은 가장 가까운 노드 하나와만 긋는다.
    /// `minW`·`minH` 보다 작아지는 붙기는 하지 않는다.
    public static func resize(_ moving: Rect, to others: [Rect], threshold: Double,
                              minW: Double = 0, minH: Double = 0) -> Result {
        guard threshold > 0, !others.isEmpty else { return Result(rect: moving, guides: []) }
        var r = moving
        // 폭: 오른쪽 가장자리를 상대 왼쪽·오른쪽 줄에, 또는 폭을 상대 폭에.
        let wTargets = others.flatMap { [$0.x - r.x, $0.x + $0.w - r.x, $0.w] }.filter { $0 >= minW }
        let hTargets = others.flatMap { [$0.y - r.y, $0.y + $0.h - r.y, $0.h] }.filter { $0 >= minH }
        if let w = nearest(r.w, wTargets, threshold) { r.w = w }
        if let h = nearest(r.h, hTargets, threshold) { r.h = h }

        var guides: [Guide] = []
        // 줄 맞춤 점선: 움직인 가장자리(오른쪽·아래)만 본다.
        var vLines: [(Double, Double, Double)] = []
        var hLines: [(Double, Double, Double)] = []
        for o in others {
            for e in [o.x, o.x + o.w] where abs(e - (r.x + r.w)) < 0.01 {
                merge(&vLines, e, min(r.y, o.y), max(r.y + r.h, o.y + o.h))
            }
            for e in [o.y, o.y + o.h] where abs(e - (r.y + r.h)) < 0.01 {
                merge(&hLines, e, min(r.x, o.x), max(r.x + r.w, o.x + o.w))
            }
        }
        guides += vLines.sorted { $0.0 < $1.0 }.map { Guide(axis: .vertical, position: $0.0, from: $0.1, to: $0.2) }
        guides += hLines.sorted { $0.0 < $1.0 }.map { Guide(axis: .horizontal, position: $0.0, from: $0.1, to: $0.2) }

        // 크기가 같은 노드 중 가장 가까운 하나와 치수선. 높이는 오른쪽 가장자리 옆 세로선, 폭은 아래 가장자리 옆 가로선.
        func distance(_ o: Rect) -> Double {
            let dx = (o.x + o.w / 2) - (r.x + r.w / 2), dy = (o.y + o.h / 2) - (r.y + r.h / 2)
            return dx * dx + dy * dy
        }
        if let o = others.filter({ abs($0.h - r.h) < 0.01 }).min(by: { distance($0) < distance($1) }) {
            guides.append(Guide(axis: .vertical, position: r.x + r.w, from: r.y, to: r.y + r.h, kind: .measure))
            guides.append(Guide(axis: .vertical, position: o.x + o.w, from: o.y, to: o.y + o.h, kind: .measure))
        }
        if let o = others.filter({ abs($0.w - r.w) < 0.01 }).min(by: { distance($0) < distance($1) }) {
            guides.append(Guide(axis: .horizontal, position: r.y + r.h, from: r.x, to: r.x + r.w, kind: .measure))
            guides.append(Guide(axis: .horizontal, position: o.y + o.h, from: o.x, to: o.x + o.w, kind: .measure))
        }
        return Result(rect: r, guides: guides)
    }

    /// `value` 에서 붙는 거리 안의 가장 가까운 후보. 없으면 nil.
    private static func nearest(_ value: Double, _ candidates: [Double], _ threshold: Double) -> Double? {
        var best: Double?
        for c in candidates where abs(c - value) <= threshold {
            if best == nil || abs(c - value) < abs(best! - value) { best = c }
        }
        return best
    }

    /// 같은 위치 선이 있으면 범위를 넓히고, 없으면 새로 넣는다.
    private static func merge(_ lines: inout [(Double, Double, Double)], _ pos: Double, _ lo: Double, _ hi: Double) {
        if let i = lines.firstIndex(where: { abs($0.0 - pos) < 0.01 }) {
            lines[i].1 = min(lines[i].1, lo); lines[i].2 = max(lines[i].2, hi)
        } else {
            lines.append((pos, lo, hi))
        }
    }

    /// 한 축의 세 줄: 시작 가장자리, 가운데, 끝 가장자리.
    private struct Lines { var lo: Double; var mid: Double; var hi: Double }

    private static func lines(_ origin: Double, _ length: Double) -> Lines {
        Lines(lo: origin, mid: origin + length / 2, hi: origin + length)
    }

    /// 끄는 쪽 줄과 상대 줄의 짝(끄는 쪽 값, 상대 값).
    private static func pairs(_ a: Lines, _ b: Lines) -> [(Double, Double)] {
        [(a.lo, b.lo), (a.lo, b.hi), (a.hi, b.lo), (a.hi, b.hi), (a.mid, b.mid)]
    }

    /// 붙는 거리 안에서 가장 조금 움직이면 되는 만큼. 없으면 nil.
    private static func bestDelta(_ a: Lines, _ others: [Lines], _ threshold: Double) -> Double? {
        var best: Double?
        for b in others {
            for (m, o) in pairs(a, b) {
                let d = o - m
                if abs(d) <= threshold, best == nil || abs(d) < abs(best!) { best = d }
            }
        }
        return best
    }

    /// 붙인 뒤 실제로 겹친 줄마다 (위치, 시작, 끝). 같은 줄에 맞은 노드가 여럿이면 선 하나로 잇는다.
    private static func matched(_ a: Lines, _ others: [(Lines, Double, Double)], span: (Double, Double)) -> [(Double, Double, Double)] {
        var out: [(Double, Double, Double)] = []
        for (b, lo, hi) in others {
            for (m, o) in pairs(a, b) where abs(o - m) < 0.01 {
                if let i = out.firstIndex(where: { abs($0.0 - o) < 0.01 }) {
                    out[i].1 = min(out[i].1, lo); out[i].2 = max(out[i].2, hi)
                } else {
                    out.append((o, min(span.0, lo), max(span.1, hi)))
                }
            }
        }
        return out.sorted { $0.0 < $1.0 }
    }
}
