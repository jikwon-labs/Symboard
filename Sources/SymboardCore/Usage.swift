import Foundation

/// 로컬 세션 로그에서 읽은 토큰 사용량.
public struct TokenCounts: Equatable, Sendable, Codable {
    public var input = 0
    public var output = 0
    public var cacheRead = 0
    public var cacheWrite = 0

    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0) {
        self.input = input; self.output = output; self.cacheRead = cacheRead; self.cacheWrite = cacheWrite
    }

    public var total: Int { input + output + cacheRead + cacheWrite }

    public static func + (a: TokenCounts, b: TokenCounts) -> TokenCounts {
        TokenCounts(input: a.input + b.input, output: a.output + b.output,
                    cacheRead: a.cacheRead + b.cacheRead, cacheWrite: a.cacheWrite + b.cacheWrite)
    }
}

public struct UsageRecord: Equatable, Sendable, Codable {
    /// 로컬 날짜 yyyy-MM-dd.
    public var day: String
    public var agent: AgentKind
    public var counts: TokenCounts
    /// 2차에서 더한 값(통계용). 없을 수 있다.
    public var time: Date? = nil
    public var model: String? = nil
    public var session: String? = nil
    /// claude 메시지 중복을 가리는 열쇠(메시지 id|요청 id). 파일을 따로 읽어 둔 뒤 합칠 때 쓴다.
    public var key: String? = nil

    public init(day: String, agent: AgentKind, counts: TokenCounts, time: Date? = nil, model: String? = nil, session: String? = nil, key: String? = nil) {
        self.day = day; self.agent = agent; self.counts = counts; self.time = time; self.model = model; self.session = session; self.key = key
    }

    /// 이 응답이 받은 문맥 크기(입력 + 캐시).
    public var context: Int { counts.input + counts.cacheRead + counts.cacheWrite }
}

/// 형식은 디스크에서 직접 확인했다.
/// - claude: ~/.claude/projects/<폴더>/<세션>.jsonl, type=assistant 줄의 message.usage. 한 응답이 여러 줄로 나뉘어
///   같은 usage 가 반복되므로 message.id + requestId 로 한 번만 센다.
/// - codex: ~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl, type=event_msg / payload.type=token_count 의
///   info.total_token_usage(누적). 누적값이 늘어난 만큼을 그 시각의 사용량으로 본다.
public enum UsageParser {
    static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()

    static func day(fromISO s: String?, fallback: String) -> String {
        date(fromISO: s).map { dayFormatter.string(from: $0) } ?? fallback
    }

    nonisolated(unsafe) static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()
    nonisolated(unsafe) static let isoPlain = ISO8601DateFormatter()

    static func date(fromISO s: String?) -> Date? {
        guard let s else { return nil }
        return isoFrac.date(from: s) ?? isoPlain.date(from: s)
    }

    public static func claude(jsonl: String, fallbackDay: String, seen: inout Set<String>) -> [UsageRecord] {
        claude(data: Data(jsonl.utf8), fallbackDay: fallbackDay, seen: &seen)
    }

    /// 큰 로그를 빨리 읽으려고 줄 전체를 JSON 으로 풀지 않고, 바이트로 거른 뒤 usage 객체만 푼다.
    /// from: 이 바이트부터 읽는다(덧붙은 로그의 새 부분만 읽을 때). 줄 중간이면 그 줄의 시작으로 물러난다.
    public static func claude(data: Data, fallbackDay: String, seen: inout Set<String>, from: Int = 0) -> [UsageRecord] {
        var out: [UsageRecord] = []
        let assistant = Data(#""type":"assistant""#.utf8)
        let usageKey = Data(#""usage":{"#.utf8)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            let n = bytes.count
            var lineStart = min(max(0, from), n)
            while lineStart > 0 && bytes[lineStart - 1] != 0x0A { lineStart -= 1 }
            while lineStart < n {
                var lineEnd = lineStart
                while lineEnd < n && bytes[lineEnd] != 0x0A { lineEnd += 1 }
                defer { lineStart = lineEnd + 1 }
                let line = Data(bytes: raw.baseAddress! + lineStart, count: lineEnd - lineStart)
                guard let u = line.range(of: usageKey), line.range(of: assistant) != nil else { continue }
                // usage 객체 끝(괄호 짝)을 찾는다.
                var depth = 0, i = u.upperBound - 1, end = -1
                var inString = false, escaped = false
                while i < line.endIndex {
                    let c = line[i]
                    if inString {
                        if escaped { escaped = false } else if c == 0x5C { escaped = true } else if c == 0x22 { inString = false }
                    } else if c == 0x22 { inString = true }
                    else if c == 0x7B { depth += 1 }
                    else if c == 0x7D { depth -= 1; if depth == 0 { end = i; break } }
                    i += 1
                }
                guard end > 0, let usage = try? JSONSerialization.jsonObject(with: line[(u.upperBound - 1)...end]) as? [String: Any] else { continue }
                let text = String(decoding: line, as: UTF8.self)
                let key = "\(messageID(text) ?? UUID().uuidString)|\(field(text, "\"requestId\":\"") ?? "")"
                guard seen.insert(key).inserted else { continue }
                let c = TokenCounts(input: usage["input_tokens"] as? Int ?? 0, output: usage["output_tokens"] as? Int ?? 0,
                                    cacheRead: usage["cache_read_input_tokens"] as? Int ?? 0,
                                    cacheWrite: usage["cache_creation_input_tokens"] as? Int ?? 0)
                let t = date(fromISO: field(text, "\"timestamp\":\""))
                out.append(UsageRecord(day: t.map { dayFormatter.string(from: $0) } ?? fallbackDay, agent: .claude, counts: c, time: t,
                                       model: field(text, "\"model\":\""), session: field(text, "\"sessionId\":\""), key: key))
            }
        }
        return out
    }

    /// prefix 바로 뒤부터 다음 따옴표까지.
    static func field(_ text: String, _ prefix: String, from: String.Index? = nil) -> String? {
        guard let r = text.range(of: prefix, range: (from ?? text.startIndex)..<text.endIndex),
              let q = text[r.upperBound...].firstIndex(of: "\"") else { return nil }
        return String(text[r.upperBound..<q])
    }

    /// "message": 뒤 처음 나오는 "id".
    static func messageID(_ text: String) -> String? {
        guard let m = text.range(of: "\"message\":") else { return nil }
        return field(text, "\"id\":\"", from: m.upperBound)
    }

    public static func codex(jsonl: String, fallbackDay: String, session: String? = nil) -> [UsageRecord] {
        var out: [UsageRecord] = []
        var prev = TokenCounts()
        var model: String?
        for line in jsonl.split(separator: "\n") {
            if model == nil, line.contains("\"turn_context\""), let r = line.range(of: "\"model\":\"") {
                model = line[r.upperBound...].split(separator: "\"").first.map(String.init)
            }
            guard line.contains("token_count") else { continue }
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let p = obj["payload"] as? [String: Any], p["type"] as? String == "token_count",
                  let info = p["info"] as? [String: Any], let t = info["total_token_usage"] as? [String: Any] else { continue }
            // codex 의 input_tokens 는 캐시 읽기를 포함하므로 뺀다.
            let cached = t["cached_input_tokens"] as? Int ?? 0
            let cur = TokenCounts(input: max(0, (t["input_tokens"] as? Int ?? 0) - cached), output: t["output_tokens"] as? Int ?? 0,
                                  cacheRead: cached, cacheWrite: t["cache_write_input_tokens"] as? Int ?? 0)
            let delta = TokenCounts(input: max(0, cur.input - prev.input), output: max(0, cur.output - prev.output),
                                    cacheRead: max(0, cur.cacheRead - prev.cacheRead), cacheWrite: max(0, cur.cacheWrite - prev.cacheWrite))
            if cur.total >= prev.total { prev = cur }
            if delta.total > 0 {
                let t = date(fromISO: obj["timestamp"] as? String)
                out.append(UsageRecord(day: t.map { dayFormatter.string(from: $0) } ?? fallbackDay, agent: .codex, counts: delta,
                                       time: t, model: model, session: session))
            }
        }
        return out
    }

    /// 날짜 → 에이전트 → 합계.
    public static func aggregate(_ records: [UsageRecord]) -> [String: [AgentKind: TokenCounts]] {
        var out: [String: [AgentKind: TokenCounts]] = [:]
        for r in records { out[r.day, default: [:]][r.agent, default: TokenCounts()] = out[r.day, default: [:]][r.agent, default: TokenCounts()] + r.counts }
        return out
    }
}

/// 사용량 팝오버 통계. 모두 로컬 로그에서 계산한다(한도 % 는 로그에 없다).
public struct UsageStats: Equatable, Sendable {
    public var totalTokens = 0
    public var sessions = 0
    public var activeDays = 0
    public var favoriteModel: String?
    public var mostActiveDay: String?
    public var longestSession: TimeInterval = 0
    public var longestStreak = 0
    public var currentStreak = 0
    /// 최근 30일 응답 중 문맥이 150k 를 넘은 비율(0~1).
    public var bigContextShare = 0.0
    /// 최근 30일 응답 중 4개 이상 세션이 함께 돌던 때의 비율(0~1).
    public var parallelShare = 0.0
    /// 날짜(yyyy-MM-dd) → 토큰 합.
    public var byDay: [String: Int] = [:]
    /// 지금 5시간 묶음의 시작과 끝(활동이 없으면 nil).
    public var blockStart: Date?
    public var blockEnd: Date?
    public var blockTokens = 0
    /// 최근 7일 토큰.
    public var weekTokens = 0

    public init() {}

    public static func compute(_ records: [UsageRecord], now: Date = Date(), calendar: Calendar = .current) -> UsageStats {
        var s = UsageStats()
        guard !records.isEmpty else { return s }
        // 기록의 day 는 그레고리력(en_US_POSIX)으로 적혀 있다. 같은 꼴로 맞춰야 불교력·일본력 사용자의 연속 일수가 0 이 되지 않는다.
        let fmt = DateFormatter(); fmt.dateFormat = "yyyy-MM-dd"; fmt.calendar = Calendar(identifier: .gregorian)
        fmt.locale = Locale(identifier: "en_US_POSIX"); fmt.timeZone = calendar.timeZone
        var modelOut: [String: Int] = [:]
        var sessionSpan: [String: (Date, Date)] = [:]
        for r in records {
            let t = r.counts.total
            s.totalTokens += t
            s.byDay[r.day, default: 0] += t
            if let m = r.model, !m.isEmpty, !m.hasPrefix("<") { modelOut[m, default: 0] += r.counts.output }
            if let sid = r.session, let time = r.time {
                let cur = sessionSpan[sid] ?? (time, time)
                sessionSpan[sid] = (min(cur.0, time), max(cur.1, time))
            }
            if let time = r.time, now.timeIntervalSince(time) <= 7 * 86400 { s.weekTokens += t }
        }
        s.sessions = sessionSpan.count
        s.longestSession = sessionSpan.values.map { $0.1.timeIntervalSince($0.0) }.max() ?? 0
        s.activeDays = s.byDay.filter { $0.value > 0 }.count
        s.mostActiveDay = s.byDay.max { $0.value < $1.value }?.key
        s.favoriteModel = modelOut.max { $0.value < $1.value }?.key
        // 연속 활동일
        let days = Set(s.byDay.keys)
        var longest = 0, run = 0
        var prev: Date?
        for d in days.sorted() {
            guard let date = fmt.date(from: d) else { continue }
            if let p = prev, calendar.dateComponents([.day], from: p, to: date).day == 1 { run += 1 } else { run = 1 }
            longest = max(longest, run); prev = date
        }
        s.longestStreak = longest
        var cur = 0
        var day = calendar.startOfDay(for: now)
        if !days.contains(fmt.string(from: day)) { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        while days.contains(fmt.string(from: day)) { cur += 1; day = calendar.date(byAdding: .day, value: -1, to: day)! }
        s.currentStreak = cur
        // 최근 30일 비율들
        let recent = records.filter { ($0.time.map { now.timeIntervalSince($0) <= 30 * 86400 }) ?? false }
        if !recent.isEmpty {
            s.bigContextShare = Double(recent.filter { $0.context > 150_000 }.count) / Double(recent.count)
            let spans = sessionSpan.values.filter { now.timeIntervalSince($0.1) <= 31 * 86400 }
            let parallel = recent.filter { r in spans.filter { $0.0 <= r.time! && r.time! <= $0.1 }.count >= 4 }.count
            s.parallelShare = Double(parallel) / Double(recent.count)
        }
        // 5시간 묶음: 활동 사이가 5시간 넘게 비면 새 묶음, 시작은 정시로 내림.
        let times = records.compactMap(\.time).filter { now.timeIntervalSince($0) <= 2 * 86400 && $0 <= now }.sorted()
        var start: Date?
        var last: Date?
        for t in times {
            if let st = start, let l = last, t.timeIntervalSince(l) < 5 * 3600, t.timeIntervalSince(st) < 5 * 3600 { last = t; continue }
            start = calendar.dateInterval(of: .hour, for: t)?.start ?? t
            last = t
        }
        if let st = start, now.timeIntervalSince(st) < 5 * 3600 {
            s.blockStart = st
            s.blockEnd = st.addingTimeInterval(5 * 3600)
            s.blockTokens = records.filter { ($0.time.map { $0 >= st && $0 <= now }) ?? false }.reduce(0) { $0 + $1.counts.total }
        }
        return s
    }

    /// 3.2K, 12.4M, 1.1B 처럼 줄인 수.
    public static func short(_ n: Int) -> String {
        let d = Double(n)
        if d >= 1e9 { return String(format: "%.1fB", d / 1e9) }
        if d >= 1e6 { return String(format: "%.1fM", d / 1e6) }
        if d >= 1e3 { return String(format: "%.0fK", d / 1e3) }
        return "\(n)"
    }
}

/// 위쪽 사용량 알약 문구. 늘 "resets …" 한 가지 꼴로 보인다.
public enum UsagePill {
    public static var placeholder: String { L("resets %@", "–:––") }

    /// 지금보다 뒤의 가장 가까운 5시간 묶음 끝. 없으면 자리표시.
    public static func text(blockEnds: [Date], now: Date = Date(), timeZone: TimeZone = .current) -> String {
        guard let e = blockEnds.filter({ $0 > now }).min() else { return placeholder }
        return L("resets %@", formatter(timeZone).string(from: e))
    }

    // 알약은 상태 틱(1초)마다 다시 계산된다. 그때마다 DateFormatter 를 새로 만들지 않고 시간대별로 하나를 둔다.
    nonisolated(unsafe) private static var formatters: [String: DateFormatter] = [:]
    private static let formattersLock = NSLock()

    static func formatter(_ timeZone: TimeZone) -> DateFormatter {
        formattersLock.lock(); defer { formattersLock.unlock() }
        if let f = formatters[timeZone.identifier] { return f }
        let f = DateFormatter()
        f.dateFormat = "h:mma"; f.amSymbol = "am"; f.pmSymbol = "pm"
        f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone
        formatters[timeZone.identifier] = f
        return f
    }

    /// 알약에 보일 것. percent 가 있으면 CLI 가 보여 준 세션 한도(링으로 그린다).
    public struct Display: Equatable, Sendable {
        public var text: String
        public var percent: Int?
        public var fromCLI: Bool
        public init(text: String, percent: Int?, fromCLI: Bool) { self.text = text; self.percent = percent; self.fromCLI = fromCLI }
    }

    /// CLI 한도(`/usage`·`/status`)의 세션 줄이 있고 그 초기화 시각이 아직 안 지났으면 그것을, 아니면 로그로 짐작한 5시간 묶음 끝을 쓴다.
    public static func display(limits: [PlanLimit], readAt: Date?, blockEnds: [Date], now: Date = Date(),
                               timeZone: TimeZone = .current) -> Display {
        if let readAt, let s = limits.first(where: { PlanUsageParser.isSession($0.name) }), let r = s.resets {
            let due = PlanUsageParser.resetDate(r, after: readAt, timeZone: timeZone)
            if due.map({ $0 > now }) ?? (now.timeIntervalSince(readAt) < 5 * 3600) {
                return Display(text: L("resets %@", PlanUsageParser.shortReset(r)), percent: s.percent, fromCLI: true)
            }
        }
        return Display(text: text(blockEnds: blockEnds, now: now, timeZone: timeZone), percent: nil, fromCLI: false)
    }
}

/// claude `/usage` 화면에서 읽은 요금제 한도 한 줄.
public struct PlanLimit: Equatable, Sendable {
    public var name: String
    public var percent: Int
    public var resets: String?
    public init(name: String, percent: Int, resets: String?) { self.name = name; self.percent = percent; self.resets = resets }
}

/// claude `/usage` 화면 글자를 읽는다. 로컬 로그에는 한도 % 가 없어서, CLI 가 보여 주는 화면을 그대로 읽는다.
/// 화면 모양(2.1.302):
///   Current session
///   ██████████████▍            29% used
///   Resets 5pm (Asia/Seoul)
///   Current week (all models)
///   █████████                  18% used
///   Resets Oct 22 at 8am (Asia/Seoul)
public enum PlanUsageParser {
    /// 5시간 세션 줄인지("Current session", codex 의 "5h limit" 등).
    public static func isSession(_ name: String) -> Bool {
        let n = name.lowercased()
        return n.hasPrefix("current session") || n.hasPrefix("5h") || n.hasPrefix("session")
    }

    /// "9:59pm (Asia/Seoul)" → "9:59pm". 시간대 괄호를 떼고 Am/PM 을 소문자로.
    public static func shortReset(_ resets: String) -> String {
        var t = resets
        if let r = t.range(of: " (") { t = String(t[..<r.lowerBound]) }
        return t.replacingOccurrences(of: "AM", with: "am").replacingOccurrences(of: "PM", with: "pm")
            .trimmingCharacters(in: .whitespaces)
    }

    /// "10pm", "9:59pm (Asia/Seoul)" 처럼 시각만 있는 값을 readAt 뒤 처음 오는 그 시각으로 바꾼다. 날짜가 붙은 값은 nil.
    public static func resetDate(_ resets: String, after readAt: Date, timeZone: TimeZone = .current) -> Date? {
        var tz = timeZone
        if let open = resets.range(of: "("), let close = resets.range(of: ")", range: open.upperBound..<resets.endIndex),
           let named = TimeZone(identifier: String(resets[open.upperBound..<close.lowerBound])) { tz = named }
        let t = shortReset(resets).lowercased()
        guard let m = t.range(of: #"^(\d{1,2})(?::(\d{2}))?(am|pm)$"#, options: .regularExpression), m == t.startIndex..<t.endIndex else { return nil }
        let pm = t.hasSuffix("pm")
        let body = t.dropLast(2)
        let parts = body.split(separator: ":")
        guard var h = Int(parts[0]), h >= 1, h <= 12 else { return nil }
        let min = parts.count > 1 ? Int(parts[1]) ?? 0 : 0
        if h == 12 { h = 0 }
        if pm { h += 12 }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = tz
        var day = cal.startOfDay(for: readAt)
        for _ in 0..<2 {
            if let d = cal.date(bySettingHour: h, minute: min, second: 0, of: day), d > readAt { return d }
            day = cal.date(byAdding: .day, value: 1, to: day)!
        }
        return nil
    }

    public static func parse(_ screen: String) -> [PlanLimit] {
        let lines = screen.replacingOccurrences(of: "\u{0}", with: " ").split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var out: [PlanLimit] = []
        for (i, l) in lines.enumerated() where l.hasPrefix("Current session") || l.hasPrefix("Current week") {
            let name = l.components(separatedBy: "  ").first ?? l
            var percent: Int?
            var resets: String?
            // 같은 줄 또는 아래 세 줄 안에서 "NN% used" 와 "Resets …" 를 찾는다.
            for j in i..<min(lines.count, i + 4) {
                let t = lines[j]
                if j > i, t.hasPrefix("Current ") { break }
                if percent == nil, let r = t.range(of: #"(\d{1,3})% used"#, options: .regularExpression) {
                    percent = Int(t[r].prefix { $0.isNumber })
                }
                if resets == nil, let r = t.range(of: "Resets ") {
                    resets = String(t[r.upperBound...]).trimmingCharacters(in: .whitespaces)
                }
            }
            if let p = percent { out.append(PlanLimit(name: name.trimmingCharacters(in: .whitespaces), percent: p, resets: resets)) }
        }
        return out
    }
}

/// codex 한도. `/status` 화면 또는 세션 로그의 `rate_limits` 에서 읽는다.
/// 화면 모양(0.157.1):
///   │  5h limit:     [████████░░░░]  72% left (resets 9:01 PM)          │
///   │  Weekly limit: [████████████] 100% left (resets 5:34 PM on 25 Oct) │
public enum CodexLimitParser {
    public static func parseStatus(_ screen: String) -> [PlanLimit] {
        var out: [PlanLimit] = []
        for raw in screen.replacingOccurrences(of: "\u{0}", with: " ").split(separator: "\n") {
            let line = raw.trimmingCharacters(in: CharacterSet(charactersIn: "│| ").union(.whitespaces))
            guard let colon = line.range(of: "limit:", options: .caseInsensitive) else { continue }
            let name = String(line[..<colon.lowerBound]).trimmingCharacters(in: .whitespaces) + " limit"
            let rest = line[colon.upperBound...]
            guard let pr = rest.range(of: #"(\d{1,3})% (left|used)"#, options: .regularExpression) else { continue }
            let token = rest[pr]
            guard let n = Int(token.prefix { $0.isNumber }) else { continue }
            let used = token.hasSuffix("left") ? 100 - n : n
            var resets: String?
            if let r = rest.range(of: #"\(resets [^)]*\)"#, options: .regularExpression) {
                resets = String(rest[r].dropFirst("(resets ".count).dropLast())
            }
            let pretty = name.prefix(1).uppercased() + name.dropFirst()
            out.append(PlanLimit(name: pretty, percent: max(0, min(100, used)), resets: resets))
        }
        return out
    }

    /// 창 길이(분)로 이름을 붙인다.
    public static func windowName(minutes: Int) -> String {
        switch minutes {
        case ..<(6 * 60): return "\(max(1, minutes / 60))h limit"
        case ..<(2 * 24 * 60): return "Daily limit"
        case ..<(10 * 24 * 60): return "Weekly limit"
        default: return "Monthly limit"
        }
    }

    /// 세션 로그(jsonl) 에서 마지막 `rate_limits` 를 읽는다. 마지막 codex 응답 때의 값이라 /status 보다 오래됐을 수 있다.
    public static func parseLog(_ jsonl: String, timeZone: TimeZone = .current) -> (limits: [PlanLimit], at: Date?) {
        for line in jsonl.split(separator: "\n").reversed() where line.contains("\"rate_limits\"") {
            guard let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let payload = d["payload"] as? [String: Any], let rl = payload["rate_limits"] as? [String: Any] else { continue }
            var out: [PlanLimit] = []
            for key in ["primary", "secondary"] {
                guard let w = rl[key] as? [String: Any], let used = (w["used_percent"] as? NSNumber)?.doubleValue else { continue }
                let minutes = (w["window_minutes"] as? NSNumber)?.intValue ?? 0
                var resets: String?
                if let at = (w["resets_at"] as? NSNumber)?.doubleValue {
                    let f = DateFormatter()
                    f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = timeZone
                    f.dateFormat = minutes < 24 * 60 ? "h:mm a" : "h:mm a 'on' d MMM"
                    resets = f.string(from: Date(timeIntervalSince1970: at))
                }
                out.append(PlanLimit(name: windowName(minutes: minutes), percent: Int(used.rounded()), resets: resets))
            }
            var when: Date?
            if let ts = d["timestamp"] as? String {
                let iso = ISO8601DateFormatter(); iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                when = iso.date(from: ts)
            }
            // 짧은 창(세션)을 앞에.
            out.sort { ($0.name.hasSuffix("h limit") ? 0 : 1) < ($1.name.hasSuffix("h limit") ? 0 : 1) }
            return (out, when)
        }
        return ([], nil)
    }
}

/// 파일마다 읽은 결과를 (수정 시각, 크기)로 기억해 두고, 바뀌지 않은 로그는 다시 읽지 않는다.
/// 5분마다 다시 훑을 때 수백 개 로그를 매번 다시 읽느라 CPU·메모리가 튀던 것을 줄인다(5차 시험).
public final class UsageFileCache: @unchecked Sendable {
    public struct Stamp: Equatable, Sendable, Codable {
        public var modified: Date
        public var size: Int
        public init(modified: Date, size: Int) { self.modified = modified; self.size = size }
    }
    public struct Entry: Codable, Sendable {
        public var stamp: Stamp
        public var records: [UsageRecord]

        enum CodingKeys: String, CodingKey { case stamp, records }

        public init(stamp: Stamp, records: [UsageRecord]) {
            self.stamp = stamp
            self.records = records
        }

        /// 저장해 둔 결과를 풀 때 파일 하나씩 바로 compact 한다. 다 푼 뒤 한꺼번에 하면 풀면서 생긴 문자열과 새 배열이
        /// 섞여 놓여, 쓰는 메모리는 줄어도 프로세스 footprint 는 오히려 몇 MB 늘었다(성능 점검 5차).
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            stamp = try c.decode(Stamp.self, forKey: .stamp)
            let decoded = try c.decode([UsageRecord].self, forKey: .records)
            records = UsageFileCache.compact(decoded)
        }
    }
    private var entries: [String: Entry] = [:]
    private let lock = NSLock()
    public private(set) var hits = 0
    public private(set) var misses = 0
    /// 마지막 저장 뒤로 바뀐 것이 있는가.
    public private(set) var dirty = false

    public init() {}

    /// 같은 표식이면 기억한 결과, 아니면 parse 로 읽어 기억한다. seen 에 없던 경로는 지운다.
    public func records(path: String, stamp: Stamp, parse: () -> [UsageRecord]) -> [UsageRecord] {
        records(path: path, stamp: stamp) { _ in parse() }
    }

    /// 표식이 다르면 update 에 지난 결과(있으면)를 넘겨 새 결과를 받는다. 덧붙기만 한 로그는 지난 결과에 새 줄만 더할 수 있다.
    public func records(path: String, stamp: Stamp, update: (Entry?) -> [UsageRecord]) -> [UsageRecord] {
        lock.lock()
        let prev = entries[path]
        if let e = prev, e.stamp == stamp { hits += 1; lock.unlock(); return e.records }
        lock.unlock()
        let r = Self.compact(update(prev))
        lock.lock(); entries[path] = Entry(stamp: stamp, records: r); misses += 1; dirty = true; lock.unlock()
        return r
    }

    /// 성능 점검 5차: 한 파일의 기록은 세션 id(36자)가 거의 하나고 모델 이름도 몇 개뿐인데, 기록마다 따로 만든
    /// 문자열을 들고 있었다(7만 건이면 세션 문자열만 약 4.5MB). 같은 값은 한 문자열을 같이 쓰게 하고,
    /// 덧붙이며 늘어난 배열의 남는 칸도 버린다. 내용은 그대로다.
    public static func compact(_ records: [UsageRecord]) -> [UsageRecord] {
        var pool: [String: String] = [:]
        func shared(_ s: String?) -> String? {
            guard let s else { return nil }
            if let p = pool[s] { return p }
            pool[s] = s
            return s
        }
        var out: [UsageRecord] = []
        out.reserveCapacity(records.count)
        for var r in records {
            r.session = shared(r.session)
            r.model = shared(r.model)
            out.append(r)
        }
        return out
    }

    public func prune(keeping paths: Set<String>) {
        lock.lock()
        let before = entries.count
        entries = entries.filter { paths.contains($0.key) }
        if entries.count != before { dirty = true }
        lock.unlock()
    }

    /// 마지막으로 디스크에 쓴 때(이번 실행에서).
    public private(set) var lastSaved: Date?

    /// 바뀐 것이 있고, 이번 실행에서 아직 안 썼거나 마지막으로 쓴 지 every 초가 지났을 때만 쓴다. 썼으면 참.
    /// 일하는 claude 세션 로그는 늘 자라서 5분마다 훑을 때마다 dirty 가 켜지고, 수십 MB 를 매번 다시 썼다.
    @discardableResult
    public func saveIfDue(to url: URL, every: TimeInterval, now: Date = Date()) throws -> Bool {
        lock.lock(); let due = dirty && (lastSaved.map { now.timeIntervalSince($0) >= every } ?? true); lock.unlock()
        guard due else { return false }
        try save(to: url, now: now)
        return true
    }

    /// 디스크에 남겨 다음 실행에서 수 GB 로그를 다시 읽지 않게 한다.
    public func save(to url: URL, now: Date = Date()) throws {
        lock.lock(); let snapshot = entries; dirty = false; lastSaved = now; lock.unlock()
        let data = try JSONEncoder().encode(snapshot)
        try data.write(to: url, options: .atomic)
    }

    /// 저장해 둔 결과를 읽는다. 못 읽으면 비운 채로 둔다(다시 훑으면 된다).
    public func load(from url: URL) {
        guard let data = try? Data(contentsOf: url),
              let e = try? JSONDecoder().decode([String: Entry].self, from: data) else { return }
        lock.lock(); entries = e; dirty = false; lock.unlock()
    }

    /// 파일들의 결과를 차례로 합치며, 같은 열쇠의 claude 기록은 처음 것만 남긴다.
    public static func merge(_ perFile: [[UsageRecord]]) -> [UsageRecord] {
        var seen = Set<String>()
        var out: [UsageRecord] = []
        for recs in perFile {
            for r in recs {
                if let k = r.key, !seen.insert(k).inserted { continue }
                out.append(r)
            }
        }
        return out
    }
}
