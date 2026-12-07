import Foundation

/// 터미널 출력 바이트에서 이스케이프 시퀀스를 걷어 내고 사람이 읽는 텍스트만 남긴다.
/// 조각 경계에 걸친 UTF-8·이스케이프 시퀀스는 다음 조각까지 들고 있는다.
public struct ANSIStripper: Sendable {
    private enum Mode: Sendable { case text, esc, csi, osc, oscEsc, charset }
    private var mode: Mode = .text
    private var pending: [UInt8] = []

    public init() {}

    public mutating func feed<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 {
        feed(ArraySlice(bytes))
    }

    /// 터미널 출력 조각이 오는 경로. 제네릭은 다른 모듈(앱)에서 부르면 특수화되지 않아 바이트마다 느린 반복이 돌아서,
    /// 구체 타입 판을 따로 둔다.
    public mutating func feed(_ bytes: ArraySlice<UInt8>) -> String {
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        for b in bytes {
            switch mode {
            case .text:
                if b == 0x1B { mode = .esc }
                else if b == 0x0A || b == 0x09 { out.append(b) }
                else if b == 0x0D { out.append(0x0A) }
                else if b >= 0x20 && b != 0x7F { out.append(b) }
            case .esc:
                switch b {
                case UInt8(ascii: "["): mode = .csi
                case UInt8(ascii: "]"), UInt8(ascii: "P"), UInt8(ascii: "_"), UInt8(ascii: "^"): mode = .osc
                case UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "*"), UInt8(ascii: "+"): mode = .charset
                default: mode = .text
                }
            case .csi:
                if b >= 0x40 && b <= 0x7E { mode = .text }
            case .osc:
                if b == 0x07 { mode = .text } else if b == 0x1B { mode = .oscEsc }
            case .oscEsc:
                mode = (b == UInt8(ascii: "\\")) ? .text : .osc
            case .charset:
                mode = .text
            }
        }
        let all: [UInt8]
        if pending.isEmpty { all = out } else { all = pending + out }
        // 끝에 잘린 UTF-8 문자가 있으면 다음 조각으로 넘긴다.
        var cut = all.count
        var back = 0
        while back < 4, cut - back - 1 >= 0 {
            let c = all[cut - back - 1]
            if c & 0xC0 == 0x80 { back += 1; continue }
            if c & 0x80 != 0 {
                let need = c & 0xE0 == 0xC0 ? 2 : c & 0xF0 == 0xE0 ? 3 : 4
                if back + 1 < need { cut = cut - back - 1 }
            }
            break
        }
        pending = cut < all.count ? Array(all[cut...]) : []
        // 연속 빈 줄은 하나로. 예전 replacingOccurrences("\n\n\n", "\n\n") 와 같은 결과를 바이트 반복 한 번으로 낸다
        // (왼쪽부터 겹치지 않게 세 개를 두 개로: 줄바꿈 n 개 → 2*(n/3) + n%3). Foundation 판이 걷어내기 시간의 약 78% 였다.
        return String(decoding: Self.squeezeNewlines(all[..<cut]), as: UTF8.self)
    }

    static func squeezeNewlines(_ bytes: ArraySlice<UInt8>) -> ArraySlice<UInt8> {
        // 줄바꿈 세 개가 이어진 곳이 없으면 그대로 돌려준다(대부분의 조각).
        var run = 0
        var found = false
        for b in bytes {
            if b == 0x0A { run += 1; if run == 3 { found = true; break } } else { run = 0 }
        }
        guard found else { return bytes }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        run = 0
        func flush() {
            let keep = 2 * (run / 3) + run % 3
            for _ in 0..<keep { out.append(0x0A) }
            run = 0
        }
        for b in bytes {
            if b == 0x0A { run += 1 } else { if run > 0 { flush() }; out.append(b) }
        }
        if run > 0 { flush() }
        return out[...]
    }
}
