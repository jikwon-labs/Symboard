import Foundation

/// 아래 명령 바 입력을 대상과 본문으로 나눈다. `@이름` 은 노드 이름·팀 이름·`all` 중 하나.
public struct CommandTargets: Equatable, Sendable {
    public var nodeIDs: [UUID]
    public var body: String
    /// @ 로 적었는데 맞는 대상이 없는 이름.
    public var unknown: [String]
    /// @ 를 하나도 쓰지 않았는지.
    public var implicit: Bool

    public init(nodeIDs: [UUID], body: String, unknown: [String], implicit: Bool) {
        self.nodeIDs = nodeIDs; self.body = body; self.unknown = unknown; self.implicit = implicit
    }

    public struct Candidate: Sendable {
        public var id: UUID
        public var name: String
        public var team: String?
        public init(id: UUID, name: String, team: String?) { self.id = id; self.name = name; self.team = team }
    }

    /// 입력 맨 앞에 이어 붙은 @ 토큰만 대상으로 본다. 본문 중간의 @ 는 그대로 둔다.
    public static func parse(_ input: String, candidates: [Candidate]) -> CommandTargets {
        var words = input.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var ids: [UUID] = []
        var unknown: [String] = []
        var sawTarget = false
        // 빈칸이 든 이름(그룹 "Group 1")은 @ 뒤에서 가장 길게 맞는 알려진 이름으로 먼저 잡는다.
        let multi = (candidates.map(\.name) + candidates.compactMap(\.team)).filter { $0.contains(" ") }
        while let w = words.first, w.hasPrefix("@"), w.count > 1 {
            var name: String
            let rest = words.joined(separator: " ") as NSString
            if let len = Mention.matchedName(rest, nameStart: 1, names: multi) {
                name = rest.substring(with: NSRange(location: 1, length: len))
                words.removeFirst(name.split(separator: " ").count)
                // "@Group 1," 처럼 붙은 구두점은 이름 뒤 낱말에 남는다.
                if let next = words.first, !next.isEmpty, next.allSatisfy({ ",:".contains($0) }) { words.removeFirst() }
            } else {
                name = String(w.dropFirst())
                words.removeFirst()
            }
            sawTarget = true
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: ",:")).lowercased()
            let hits: [UUID]
            if name == "all" {
                hits = candidates.map(\.id)
            } else {
                let byName = candidates.filter { $0.name.lowercased() == name }.map(\.id)
                hits = byName.isEmpty ? candidates.filter { $0.team?.lowercased() == name }.map(\.id) : byName
            }
            if hits.isEmpty { unknown.append(name) }
            for h in hits where !ids.contains(h) { ids.append(h) }
        }
        let body = words.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return CommandTargets(nodeIDs: ids, body: body, unknown: unknown, implicit: !sawTarget)
    }

    /// @ 대상마다 다른 글(8차). `@Ada 로그인 버그 고쳐 @Pip 테스트 돌려` → Ada 에 "로그인 버그 고쳐", Pip 에 "테스트 돌려".
    /// 각 @이름 뒤부터 다음 알려진 @이름 앞까지가 그 대상의 글(앞뒤 빈칸·줄바꿈은 자름, 가운데 줄바꿈은 그대로).
    /// 글 없이 이어 붙은 이름은 다음 글을 함께 받고(`@Ada @Maya echo two`), 맨 끝에 글 없이 남은 이름은 `missingBody`.
    public struct Delivery: Equatable, Sendable {
        public var names: [String]
        public var nodeIDs: [UUID]
        public var body: String
        public init(names: [String], nodeIDs: [UUID], body: String) { self.names = names; self.nodeIDs = nodeIDs; self.body = body }
    }

    public struct Split: Equatable, Sendable {
        public var deliveries: [Delivery]
        public var missingBody: [String]
        public init(deliveries: [Delivery], missingBody: [String]) { self.deliveries = deliveries; self.missingBody = missingBody }
    }

    /// 글이 알려진 @이름으로 시작하지 않으면 nil(예전 `parse` 로: 고른 콘솔에 보내기·모르는 이름 알림).
    public static func split(_ input: String, candidates: [Candidate]) -> Split? {
        let names = ["all"] + candidates.map(\.name) + candidates.compactMap(\.team)
        let ns = input as NSString
        let ranges = Mention.targets(in: input, names: names)
        guard !ranges.isEmpty else { return nil }
        func resolve(_ raw: String) -> [UUID] {
            let name = raw.lowercased()
            if name == "all" { return candidates.map(\.id) }
            let byName = candidates.filter { $0.name.lowercased() == name }.map(\.id)
            return byName.isEmpty ? candidates.filter { $0.team?.lowercased() == name }.map(\.id) : byName
        }
        var deliveries: [Delivery] = []
        var pending: [String] = []
        for (k, r) in ranges.enumerated() {
            pending.append(ns.substring(with: NSRange(location: r.location + 1, length: r.length - 1)))
            var start = NSMaxRange(r)
            // "@Ada, 고쳐" 처럼 이름에 붙은 구두점은 글에 넣지 않는다.
            while start < ns.length, ",:".utf16.contains(ns.character(at: start)) { start += 1 }
            let end = k + 1 < ranges.count ? ranges[k + 1].location : ns.length
            let body = start < end ? ns.substring(with: NSRange(location: start, length: end - start)).trimmingCharacters(in: .whitespacesAndNewlines) : ""
            guard !body.isEmpty else { continue }
            var ids: [UUID] = []
            for n in pending { for id in resolve(n) where !ids.contains(id) { ids.append(id) } }
            deliveries.append(Delivery(names: pending, nodeIDs: ids, body: body))
            pending = []
        }
        return Split(deliveries: deliveries, missingBody: pending)
    }

    /// 입력 끝에서 쓰고 있는 @ 토큰(자동 완성용). 없으면 nil.
    public static func pendingMention(in input: String) -> String? {
        guard let last = input.split(separator: " ", omittingEmptySubsequences: false).last, last.hasPrefix("@") else { return nil }
        return String(last.dropFirst())
    }
}

/// 작업공간을 프로젝트 폴더로 묶는다.
public enum Projects {
    /// 프로젝트가 없는(1차) 작업공간에 붙일 폴더: 터미널 노드 폴더 중 가장 많은 것, 없으면 대체값.
    public static func inferPath(for ws: Workspace, fallback: String) -> String {
        var counts: [String: Int] = [:]
        for n in ws.nodes { if let c = n.terminal?.cwd { counts[c, default: 0] += 1 } }
        return counts.max { a, b in a.value == b.value ? a.key > b.key : a.value < b.value }?.key ?? fallback
    }

    /// 최근에 쓴 순서(작업공간 배열 순서)로 프로젝트 폴더 목록.
    public static func paths(in workspaces: [Workspace]) -> [String] {
        var seen: [String] = []
        for ws in workspaces { if let p = ws.projectPath, !seen.contains(p) { seen.append(p) } }
        return seen
    }

    /// 프로젝트에서 마지막으로 일한 때(작업공간 중 가장 늦은 것). 기록이 없으면 nil.
    public static func lastActive(_ path: String, in workspaces: [Workspace]) -> Date? {
        workspaces.filter { $0.projectPath == path }.compactMap(\.lastActiveAt).max()
    }

    /// 홈 카드에 쓰는 짧은 "얼마 전" 글. 1분 안이면 "방금".
    public static func ago(_ date: Date, now: Date = Date()) -> String {
        let s = max(0, Int(now.timeIntervalSince(date)))
        if s < 60 { return L("just now") }
        if s < 3600 { return Ln(s / 60, "%d minute ago", "%d minutes ago") }
        if s < 86400 { return Ln(s / 3600, "%d hour ago", "%d hours ago") }
        if s < 86400 * 30 { return Ln(s / 86400, "%d day ago", "%d days ago") }
        return Ln(s / (86400 * 30), "%d month ago", "%d months ago")
    }

    /// 프로젝트를 목록에서 뺀다: 그 폴더의 작업공간을 모두 지운다(폴더는 건드리지 않는다).
    /// 작업공간이 하나도 안 남으면 프로젝트 없는 빈 작업공간을 둔다. 지운 노드 id 를 돌려준다(콘솔 끄기용).
    @discardableResult
    public static func remove(_ path: String, from state: inout AppState) -> [UUID] {
        let removed = state.workspaces.filter { $0.projectPath == path }
        guard !removed.isEmpty else { return [] }
        state.workspaces.removeAll { $0.projectPath == path }
        if state.workspaces.isEmpty { state.workspaces = [Workspace(name: "Main")] }
        if let id = state.selectedWorkspaceID, !state.workspaces.contains(where: { $0.id == id }) {
            state.selectedWorkspaceID = state.workspaces.first?.id
        }
        return removed.flatMap { $0.nodes.map(\.id) }
    }
}

/// 콘솔에 붙이는 짧은 사람 이름.
public enum NamePool {
    public static let names = ["Ada", "Pip", "Maya", "Iris", "Dax", "Rafa", "Kai", "Zoe", "Leo", "Nova", "Otto", "Juno",
                               "Remy", "Tess", "Ivo", "Lena", "Bo", "Cleo", "Hugo", "Mira", "Nico", "Suki", "Theo", "Wren"]

    /// 쓰지 않은 첫 이름. 다 쓰면 숫자를 붙인다.
    public static func next(used: Set<String>) -> String {
        if let n = names.first(where: { !used.contains($0) }) { return n }
        var i = 2
        while true {
            for n in names where !used.contains("\(n)\(i)") { return "\(n)\(i)" }
            i += 1
        }
    }
}

/// 노드별 권한 모드. 실행 옵션으로 넣고, 헤더 배지로 보인다.
public enum PermissionMode: String, CaseIterable, Sendable {
    /// 실행 옵션을 넣지 않는다(CLI 설정을 따름).
    case cliDefault
    /// 도구를 쓰기 전에 묻는다.
    case ask
    /// 묻지 않고 승인한다.
    case auto

    public static let autoFlags = ["--dangerously-skip-permissions", "--yolo", "--dangerously-bypass-approvals-and-sandbox", "--full-auto"]

    public var menuTitle: String {
        switch self {
        case .cliDefault: return "Use CLI Setting"
        case .ask: return "Ask Before Tools"
        case .auto: return "Auto-Approve"
        }
    }

    public static func current(for spec: TerminalSpec) -> PermissionMode {
        let a = spec.extraArgs
        if a.contains(where: { autoFlags.contains($0) }) { return .auto }
        if let v = value(after: ["--permission-mode"], in: a) {
            return ["bypassPermissions", "auto"].contains(v) ? .auto : (["default", "manual"].contains(v) ? .ask : .cliDefault)
        }
        if let v = value(after: ["--ask-for-approval", "-a"], in: a) { return v == "never" ? .auto : .ask }
        return .cliDefault
    }

    public static func label(for spec: TerminalSpec) -> String? {
        if spec.extraArgs.contains(where: { autoFlags.contains($0) }) { return "AUTO" }
        if let v = value(after: ["--permission-mode"], in: spec.extraArgs) {
            switch v {
            case "bypassPermissions", "auto": return "AUTO"
            case "acceptEdits": return "EDITS"
            case "plan": return "PLAN"
            case "default", "manual": return "ASK"
            default: return nil
            }
        }
        if current(for: spec) == .ask { return "ASK" }
        return nil
    }

    /// 권한 관련 옵션을 모두 빼고 이 모드의 옵션을 넣은 인자 목록.
    public func apply(to spec: TerminalSpec) -> [String] {
        var a: [String] = []
        var i = 0
        let valued: Set<String> = ["--permission-mode", "--ask-for-approval", "-a", "--sandbox", "-s"]
        while i < spec.extraArgs.count {
            let x = spec.extraArgs[i]
            if valued.contains(x) { i += 2; continue }
            // --permission-mode=plan 처럼 = 로 붙인 꼴도 뺀다(남기면 새로 넣는 옵션과 부딪혔다).
            if valued.contains(where: { $0.hasPrefix("--") && x.hasPrefix($0 + "=") }) { i += 1; continue }
            if Self.autoFlags.contains(x) { i += 1; continue }
            a.append(x); i += 1
        }
        switch (self, spec.agent) {
        case (.cliDefault, _): break
        case (.ask, .claude): a += ["--permission-mode", "manual"]
        case (.auto, .claude): a += ["--permission-mode", "bypassPermissions"]
        case (.ask, .codex): a += ["--ask-for-approval", "on-request", "--sandbox", "workspace-write"]
        case (.auto, .codex): a += ["--dangerously-bypass-approvals-and-sandbox"]
        default: break
        }
        return a
    }

    /// `--키 값` 과 `--키=값` 둘 다 읽는다.
    static func value(after keys: [String], in a: [String]) -> String? {
        for (i, x) in a.enumerated() {
            if keys.contains(x) { return i + 1 < a.count ? a[i + 1] : nil }
            for k in keys where k.hasPrefix("--") && x.hasPrefix(k + "=") { return String(x.dropFirst(k.count + 1)) }
        }
        return nil
    }
}

/// 다시 열었을 때 "이어 할까요?" 를 물을 콘솔.
public enum ResumePolicy {
    public static func canResume(_ spec: TerminalSpec?) -> Bool {
        guard let spec, spec.hasLaunched, spec.sessionID != nil, spec.archived == nil else { return false }
        return spec.agent == .claude || spec.agent == .codex
    }

    public static func candidates(in state: AppState) -> [UUID] {
        state.workspaces.flatMap { $0.nodes.filter { $0.kind == .terminal && canResume($0.terminal) }.map(\.id) }
    }
}

/// 칸반 카드 옮기기·달력 계산.
public enum Board {
    /// 카드를 다른(또는 같은) 열의 index 자리로 옮긴다. 1차 글자 카드는 이때 items 로 바뀐다.
    public static func move(card id: UUID, to column: UUID, at index: Int?, in columns: inout [KanbanColumn]) {
        for i in columns.indices where columns[i].items == nil { columns[i].items = columns[i].allCards; columns[i].cards = [] }
        guard let from = columns.firstIndex(where: { $0.items!.contains { $0.id == id } }),
              let to = columns.firstIndex(where: { $0.id == column }) else { return }
        let fi = columns[from].items!.firstIndex { $0.id == id }!
        let card = columns[from].items!.remove(at: fi)
        // index 는 옮기는 카드를 뺀 목록에서의 자리다(dropTarget 이 그렇게 준다). 예전에는 같은 열이면 한 번 더 빼서 한 칸씩 어긋났다.
        let at = max(0, min(index ?? columns[to].items!.count, columns[to].items!.count))
        columns[to].items!.insert(card, at: at)
    }

    /// 카드의 완료 동그라미를 켜고 끈다. 자리는 그대로 둔다(1차 글자 카드는 이때 items 로 바뀐다).
    public static func toggleDone(card id: UUID, in columns: inout [KanbanColumn]) {
        for i in columns.indices where columns[i].items == nil { columns[i].items = columns[i].allCards; columns[i].cards = [] }
        for c in columns.indices {
            if let k = columns[c].items!.firstIndex(where: { $0.id == id }) { columns[c].items![k].done.toggle(); return }
        }
    }

    /// 끌어 놓은 자리(x, y)가 어느 열의 몇 번째인지. 열 밖이면 nil.
    /// cards 는 열마다 위에서 아래 순서의 (카드 id, 위쪽 y, 아래쪽 y). 끄는 카드 자신은 빼고 준다.
    /// 카드의 가운데보다 위에 놓으면 그 카드 앞, 아니면 맨 뒤(index nil).
    public static func dropTarget(x: Double, y: Double, columns: [(id: UUID, frame: Rect)],
                                  cards: [UUID: [(id: UUID, minY: Double, maxY: Double)]]) -> (column: UUID, index: Int?)? {
        guard let col = columns.first(where: { x >= $0.frame.x && x <= $0.frame.x + $0.frame.w && y >= $0.frame.y && y <= $0.frame.y + $0.frame.h }) else { return nil }
        let list = cards[col.id] ?? []
        if let i = list.firstIndex(where: { y < ($0.minY + $0.maxY) / 2 }) { return (col.id, i) }
        return (col.id, nil)
    }

    /// 월 격자(월요일 시작, 6주 42칸). 그달이 아닌 날도 채운다.
    public static func monthGrid(for date: Date, calendar: Calendar) -> [Date] {
        var cal = calendar
        cal.firstWeekday = 2
        let first = cal.date(from: cal.dateComponents([.year, .month], from: date))!
        let weekday = cal.component(.weekday, from: first)
        let lead = (weekday - cal.firstWeekday + 7) % 7
        let start = cal.date(byAdding: .day, value: -lead, to: first)!
        return (0..<42).map { cal.date(byAdding: .day, value: $0, to: start)! }
    }
}

/// 펜 획 다듬기.
public enum Ink {
    /// 너무 가까운 점을 뺀다.
    public static func simplify(_ pts: [Point], minDistance: Double = 1.5) -> [Point] {
        guard var last = pts.first else { return [] }
        var out = [last]
        for p in pts.dropFirst() where hypot(p.x - last.x, p.y - last.y) >= minDistance {
            out.append(p); last = p
        }
        if let l = pts.last, out.count > 1, out.last != l { out.append(l) }
        return out
    }

    /// Catmull-Rom 을 3차 베지어 조각으로. 각 조각은 (끝점, 제어점1, 제어점2).
    public static func bezier(_ pts: [Point]) -> [(Point, Point, Point)] {
        guard pts.count > 2 else { return pts.dropFirst().map { ($0, $0, $0) } }
        var out: [(Point, Point, Point)] = []
        for i in 0..<(pts.count - 1) {
            let p0 = pts[max(i - 1, 0)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(i + 2, pts.count - 1)]
            let c1 = Point(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = Point(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            out.append((p2, c1, c2))
        }
        return out
    }

    /// 점 p 가 획 가까이(반경 r)에 있는지. 선분 거리로 본다.
    public static func hits(_ s: Stroke, _ p: Point, radius r: Double) -> Bool {
        let rr = r + s.width / 2
        if s.points.count == 1 { return hypot(s.points[0].x - p.x, s.points[0].y - p.y) <= rr }
        for i in 0..<(s.points.count - 1) {
            let a = s.points[i], b = s.points[i + 1]
            let dx = b.x - a.x, dy = b.y - a.y
            let len2 = dx * dx + dy * dy
            let t = len2 == 0 ? 0 : max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / len2))
            if hypot(a.x + t * dx - p.x, a.y + t * dy - p.y) <= rr { return true }
        }
        return false
    }
}

/// 웹 타일 표시 크기 프리셋.
public struct DevicePreset: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var width: Double
    public var height: Double
    public var group: String

    public static let all: [DevicePreset] = [
        DevicePreset(id: "24in", name: "24\" 4K", width: 1920, height: 1080, group: "Monitor"),
        DevicePreset(id: "27in", name: "27\" 4K", width: 2560, height: 1440, group: "Monitor"),
        DevicePreset(id: "32in", name: "32\" 4K", width: 3008, height: 1692, group: "Monitor"),
        DevicePreset(id: "laptop", name: "Laptop", width: 1512, height: 982, group: "Monitor"),
        DevicePreset(id: "phone", name: "Phone", width: 393, height: 852, group: "Phone"),
        DevicePreset(id: "phone-max", name: "Phone Max", width: 430, height: 932, group: "Phone"),
        DevicePreset(id: "tablet", name: "Tablet", width: 820, height: 1180, group: "Tablet"),
    ]

    public static func find(_ id: String?) -> DevicePreset? { all.first { $0.id == id } }

    /// 타일 영역 안에 프리셋 비율로 맞춘 사각형과 축소 배율(pageZoom).
    public func fit(in w: Double, _ h: Double) -> (x: Double, y: Double, w: Double, h: Double, zoom: Double) {
        let z = min(w / width, h / height)
        let fw = width * z, fh = height * z
        return ((w - fw) / 2, (h - fh) / 2, fw, fh, z)
    }
}

/// 주소창 입력을 URL 로. 포트만 쓰면 localhost.
public enum WebAddress {
    public static func normalize(_ input: String) -> String {
        var s = input.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return "" }
        if s.hasPrefix(":"), Int(s.dropFirst()) != nil { s = "localhost" + s }
        if Int(s) != nil { s = "localhost:" + s }
        if !s.contains("://") {
            let host = s.split(separator: "/").first.map(String.init) ?? s
            let local = host.hasPrefix("localhost") || host.hasPrefix("127.") || host.hasPrefix("0.0.0.0") || Self.isPrivateIPv4(host)
            s = (local ? "http://" : "https://") + s
        }
        return s
    }

    /// 사설망 IPv4(10.x, 172.16–31.x, 192.168.x, 169.254.x). 같은 망의 개발 서버는 보통 http 라 https 로 열면 안 뜬다.
    static func isPrivateIPv4(_ host: String) -> Bool {
        let h = host.split(separator: ":").first.map(String.init) ?? host
        let p = h.split(separator: ".").compactMap { Int($0) }
        guard p.count == 4, p.allSatisfy({ (0...255).contains($0) }) else { return false }
        return p[0] == 10 || (p[0] == 172 && (16...31).contains(p[1])) || (p[0] == 192 && p[1] == 168) || (p[0] == 169 && p[1] == 254)
    }
}
