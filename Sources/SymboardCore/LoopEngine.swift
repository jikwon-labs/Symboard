import Foundation

/// 루프 규칙 하나의 실행 중 상태. 디스크에는 저장하지 않는다.
public struct LoopRuntime: Sendable {
    public var startedAt: Date
    public var lastFired: Date?
    /// 아직 확인하지 않은 최근 출력(조각 경계에 걸친 문구도 찾도록 모아 둔다).
    public var pending: String = ""

    public init(startedAt: Date = Date()) { self.startedAt = startedAt }
}

public enum LoopDecision: Equatable, Sendable {
    case none
    case fire
    /// 목표 문구가 나왔거나 최대 횟수에 닿아 끈다.
    case stop(reason: String)
}

public enum LoopEngine {
    /// 같은 규칙이 연달아 터지지 않게 두는 최소 간격(초).
    public static let cooldown: TimeInterval = 3

    /// - Parameters:
    ///   - lastOutputAt: 노드의 마지막 출력 시각. 유휴 조건에서 "보낸 뒤 다시 일했는가"를 본다.
    ///   - idleSeconds: 마지막 출력 뒤 지난 초.
    public static func evaluate(rule: LoopRule, runtime: inout LoopRuntime, now: Date,
                                idleSeconds: TimeInterval, lastOutputAt: Date?) -> LoopDecision {
        guard rule.enabled else { runtime.pending = ""; return .none }
        // 우리가 보낸 문장이 화면에 다시 찍힌 것은 목표·출력 조건에서 뺀다.
        // 터미널은 긴 입력을 줄바꿈하고 입력 상자 테두리(│)를 끼워 다시 그려서, 빈칸·테두리 글자를 빼고 소문자로 맞춘 글끼리 본다.
        let message = normalized(rule.message)
        var text = normalized(runtime.pending)
        if !message.isEmpty { text = text.replacingOccurrences(of: message, with: "") }
        // 걸러 낸 글을 남긴다. 예전에는 거르기 전 글을 400자로 잘라, 잘린 반쪽 메아리가 다음 판정에서 걸러지지 않고 목표로 잡혔다.
        // 메아리가 여러 조각으로 올 수 있어 메시지 길이만큼은 더 남긴다.
        runtime.pending = String(text.suffix(400 + message.count))
        // 막 보낸 뒤라면 끝에 걸친 메아리 앞부분(아직 다 오지 않음)은 이번 판정에서 뺀다.
        if !message.isEmpty, let last = runtime.lastFired, now.timeIntervalSince(last) < 15 {
            var keys = [normalized(rule.goal)]
            if case .output(let p) = rule.trigger { keys.append(normalized(p)) }
            text = Self.droppingEchoPrefix(text, of: message, keys: keys.filter { !$0.isEmpty })
        }

        if (rule.goalMode ?? "text") == "text", !rule.goal.isEmpty, !normalized(rule.goal).isEmpty, text.contains(normalized(rule.goal)) {
            runtime.pending = ""
            return .stop(reason: "goal")
        }
        if rule.useMaxRuns != false && rule.runCount >= rule.maxRuns { return .stop(reason: "max runs") }
        if let limit = rule.timeLimit, now.timeIntervalSince(runtime.startedAt) >= limit { return .stop(reason: "time limit") }
        if let last = runtime.lastFired, now.timeIntervalSince(last) < cooldown { return .none }

        switch rule.trigger {
        case .interval(let seconds):
            let base = runtime.lastFired ?? runtime.startedAt
            guard now.timeIntervalSince(base) >= seconds else { return .none }
        case .idle(let seconds):
            guard idleSeconds >= seconds else { return .none }
            // 보낸 뒤 노드가 한 번도 출력하지 않았으면 다시 보내지 않는다.
            if let last = runtime.lastFired, (lastOutputAt ?? .distantPast) <= last { return .none }
        case .output(let pattern):
            let p = normalized(pattern)
            guard !p.isEmpty, text.contains(p) else { return .none }
            runtime.pending = ""
        }
        runtime.lastFired = now
        return .fire
    }

    /// 빈칸·줄바꿈·상자 테두리 글자를 빼고 소문자로. 이미 맞춘 글에 다시 써도 같다.
    static func normalized(_ s: String) -> String {
        String(String.UnicodeScalarView(s.unicodeScalars.filter { u in
            !CharacterSet.whitespacesAndNewlines.contains(u) && !(0x2500...0x259F).contains(u.value)
        })).lowercased()
    }

    /// 글 끝이 메시지의 앞부분과 같으면(메아리가 오는 중) 그만큼 뺀다. 단 그 앞부분에 목표·출력 문구(keys)가 들어 있을 때만.
    /// 그렇지 않으면 반쪽 메아리가 판정을 속일 수 없고, 우연히 끝 몇 글자가 같은 진짜 출력("all do|ne" 와 "ne|xt")을 자르게 된다.
    static func droppingEchoPrefix(_ text: String, of message: String, keys: [String]) -> String {
        var n = min(text.count, message.count - 1)
        while n > 0 {
            let head = message.prefix(n)
            if text.hasSuffix(head) {
                // 가장 긴 일치에 열쇠가 없으면 더 짧은 일치에도 없다.
                return keys.contains(where: { head.contains($0) }) ? String(text.dropLast(n)) : text
            }
            n -= 1
        }
        return text
    }
}

/// 루프 설정을 한 문장으로. 생성 창 아래와 목록 줄에 쓴다.
public enum LoopSummary {
    public static func interval(_ s: Double) -> String {
        if s >= 3600, s.truncatingRemainder(dividingBy: 3600) == 0 { return "\(Int(s / 3600)) h" }
        if s >= 60, s.truncatingRemainder(dividingBy: 60) == 0 { return "\(Int(s / 60)) min" }
        return "\(Int(s)) s"
    }

    public static func when(_ t: LoopTrigger) -> String {
        switch t {
        case .interval(let s): return "Every \(interval(s))"
        case .idle: return "Whenever a console goes idle"
        case .output(let p): return "Whenever output contains \"\(p)\""
        }
    }

    public static func agentName(_ id: String?) -> String {
        switch id { case "codex": return "Codex"; default: return "Claude" }
    }

    /// 예: "Every 15 min, the instruction is sent to every console on the board, until Claude judges the goal met."
    public static func sentence(_ r: LoopRule, consoleCount: Int) -> String {
        var s = when(r.trigger) + ", the instruction is sent to "
        if r.targetAll == true { s += "every console on the board" }
        else { s += consoleCount == 1 ? "1 console" : "\(consoleCount) consoles" }
        var stops: [String] = []
        if r.useMaxRuns != false { stops.append("\(r.maxRuns) runs") }
        if let t = r.timeLimit { stops.append(interval(t)) }
        switch r.goalMode ?? "text" {
        case "command": if let c = r.goalCommand, !c.isEmpty { stops.append("`\(c)` passes") }
        case "agent": if !r.goal.isEmpty { stops.append("\(agentName(r.goalAgent)) judges the goal met") }
        default: if !r.goal.isEmpty { stops.append("output shows \"\(r.goal)\"") }
        }
        if !stops.isEmpty { s += ", until " + stops.joined(separator: " or ") }
        return s + "."
    }

    /// 시간당 대략 보내는 수(간격 조건만). 아니면 nil.
    public static func perHour(_ r: LoopRule, consoleCount: Int) -> Double? {
        guard case .interval(let s) = r.trigger, s > 0 else { return nil }
        return 3600 / s * Double(max(consoleCount, 1))
    }

    /// 다음 실행까지 남은 초(간격 조건만).
    public static func secondsUntilNext(_ r: LoopRule, startedAt: Date, lastFired: Date?, now: Date) -> Double? {
        guard r.enabled, case .interval(let s) = r.trigger else { return nil }
        return max(0, (lastFired ?? startedAt).addingTimeInterval(s).timeIntervalSince(now))
    }
}
