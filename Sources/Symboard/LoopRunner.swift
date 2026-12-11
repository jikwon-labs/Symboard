import AppKit
import SwiftUI
import SymboardCore

/// 루프 규칙을 1초마다 확인해서 정해진 문장을 대상 콘솔에 보낸다.
/// 목표 판정이 명령·에이전트면 보내기 직전에 먼저 확인하고, 달성됐으면 보내지 않고 끈다.
@MainActor
final class LoopRunner: ObservableObject {
    unowned let model: AppModel
    private struct Key: Hashable { var rule: UUID; var node: UUID }
    private var runtimes: [Key: LoopRuntime] = [:]
    private var ruleStarted: [UUID: Date] = [:]
    private var lastRound: [UUID: Date] = [:]
    private var checking: Set<UUID> = []
    private var observer: NSObjectProtocol?
    private var notes: [UUID: String] = [:]
    /// 모달 목록 줄. 1초마다 갱신.
    @Published private(set) var rows: [LoopRow] = []

    struct LoopRow: Identifiable, Equatable {
        var id: UUID
        var name: String
        var nodeTitle: String
        var message: String
        var trigger: String
        var summary: String
        var enabled: Bool
        var runs: String
        var runCount: Int
        var note: String
        /// 다음 실행까지 남은 초(간격 조건일 때).
        var nextIn: Int?
        var checking: Bool
    }

    init(model: AppModel) {
        self.model = model
        observer = NotificationCenter.default.addObserver(forName: .statusTick, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    // MARK: 규칙 편집

    func add(_ rule: LoopRule, to wsID: UUID? = nil) {
        guard let wsID = wsID ?? model.workspaceID(containing: rule.nodeID) ?? Optional(model.selectedWorkspace.id) else { return }
        model.mutateWorkspace(wsID) { $0.loops.append(rule) }
        ruleStarted[rule.id] = Date()
        refreshRows()
    }

    func replace(_ rule: LoopRule) {
        mutate(rule.id) { $0 = rule.keepingState(of: $0) }
        reset(rule.id)
        refreshRows()
    }

    func rule(_ id: UUID) -> LoopRule? {
        for ws in model.state.workspaces { if let r = ws.loops.first(where: { $0.id == id }) { return r } }
        return nil
    }

    func setEnabled(_ id: UUID, _ on: Bool) {
        // 끄면 돌고 있는 목표 판정을 버린다. 예전에는 판정이 끝난 뒤 꺼진 루프가 한 번 더 보냈고,
        // 끝나지 않는 명령이면 "checking goal..." 에 계속 걸려 다시 켜도 돌지 않았다.
        if !on { cancelCheck(id) }
        mutate(id) { r in
            r.enabled = on
            if on { r.runCount = 0 }
        }
        if on { reset(id); notes[id] = nil }
        refreshRows()
    }

    func remove(_ id: UUID) {
        for ws in model.state.workspaces where ws.loops.contains(where: { $0.id == id }) {
            model.mutateWorkspace(ws.id) { $0.loops.removeAll { $0.id == id } }
        }
        reset(id)
        refreshRows()
    }

    private func reset(_ id: UUID) {
        cancelCheck(id)
        for k in runtimes.keys where k.rule == id { runtimes[k] = nil }
        ruleStarted[id] = Date()
        lastRound[id] = nil
    }

    private func mutate(_ id: UUID, _ body: (inout LoopRule) -> Void) {
        for ws in model.state.workspaces {
            if let i = ws.loops.firstIndex(where: { $0.id == id }) {
                model.mutateWorkspace(ws.id) { body(&$0.loops[i]) }
                return
            }
        }
    }

    private func workspace(of id: UUID) -> Workspace? { model.state.workspaces.first { $0.loops.contains { $0.id == id } } }

    /// 지금 바로 한 번 보낸다(목록의 ▶). 명령·에이전트 목표가 있으면 타이머 때와 같이 먼저 판정한다.
    func runNow(_ id: UUID) {
        guard let r = rule(id), let ws = workspace(of: id), !checking.contains(id) else { return }
        let targets = r.targets(in: ws)
        switch r.goalMode ?? "text" {
        case "command", "agent":
            check(r, ws: ws) { [weak self] met in
                guard let self else { return }
                // 판정하는 동안 지웠거나 고쳤을 수 있다. 지금 규칙으로 보낸다.
                guard let now = self.rule(id) else { return }
                if met {
                    self.mutate(id) { $0.enabled = false }
                    self.notes[id] = "goal met at \(Self.time(Date()))"
                } else {
                    self.deliver(now, to: targets, at: Date())
                }
                self.refreshRows()
            }
        default:
            deliver(r, to: targets, at: Date())
        }
    }

    // MARK: 실행

    private func tick() {
        let now = Date()
        for ws in model.state.workspaces {
            for rule in ws.loops {
                let targets = rule.targets(in: ws)
                for nid in targets { attachListener(rule.id, nid) }
                guard rule.enabled else { continue }
                if rule.background == false && ws.id != model.selectedWorkspace.id { continue }
                if checking.contains(rule.id) { continue }
                let started = ruleStarted[rule.id] ?? now
                ruleStarted[rule.id] = started
                var fired: [UUID] = []
                var stop: String?
                for nid in targets {
                    guard let session = model.sessions.session(for: nid) else { continue }
                    let key = Key(rule: rule.id, node: nid)
                    var rt = runtimes[key] ?? LoopRuntime(startedAt: started)
                    let d = LoopEngine.evaluate(rule: rule, runtime: &rt, now: now, idleSeconds: session.idleSeconds(now: now),
                                                lastOutputAt: session.tracker.lastOutput)
                    runtimes[key] = rt
                    switch d {
                    case .fire: if session.running { fired.append(nid) }
                    case .stop(let reason): stop = reason
                    case .none: break
                    }
                }
                if let reason = stop {
                    mutate(rule.id) { $0.enabled = false }
                    notes[rule.id] = reason == "goal" ? "goal reached at \(Self.time(now))" : "stopped: \(reason)"
                    continue
                }
                guard !fired.isEmpty else { continue }
                switch rule.goalMode ?? "text" {
                case "command", "agent":
                    check(rule, ws: ws) { [weak self] met in
                        guard let self else { return }
                        // 판정하는 동안 끄거나 지운 루프는 보내지 않는다. 고친 메시지는 지금 것으로 보낸다.
                        guard let current = self.rule(rule.id), current.enabled else { return }
                        if met {
                            self.mutate(rule.id) { $0.enabled = false }
                            self.notes[rule.id] = "goal met at \(Self.time(Date()))"
                        } else {
                            self.deliver(current, to: fired, at: Date())
                        }
                        self.refreshRows()
                    }
                default:
                    deliver(rule, to: fired, at: now)
                }
            }
        }
        refreshRows()
    }

    private func attachListener(_ ruleID: UUID, _ nid: UUID) {
        guard let session = model.sessions.session(for: nid), session.outputListeners[ruleID] == nil else { return }
        session.outputListeners[ruleID] = { [weak self] text in
            guard let self else { return }
            let key = Key(rule: ruleID, node: nid)
            guard self.runtimes[key] != nil else { return }
            // 사전 안에서 바로 덧붙인다. 꺼내서 고친 뒤 다시 넣으면 조각마다 대기 글 전체(최대 24KB)를 복사했다.
            self.runtimes[key]!.pending += text
            if self.runtimes[key]!.pending.utf8.count > 24_000 {
                self.runtimes[key]!.pending = String(self.runtimes[key]!.pending.suffix(4000))
            }
        }
    }

    private func deliver(_ rule: LoopRule, to ids: [UUID], at now: Date) {
        var sent = 0
        for id in ids {
            guard let s = model.sessions.session(for: id), s.running else { continue }
            s.sendText(rule.message, submit: true)
            sent += 1
        }
        guard sent > 0 else { return }
        mutate(rule.id) { $0.runCount += 1 }
        lastRound[rule.id] = now
        notes[rule.id] = "sent to \(sent) at \(Self.time(now))"
    }

    /// 목표 판정. 명령은 프로젝트 폴더에서 돌려 종료 코드 0 이면 달성, 에이전트는 CLI 에 YES/NO 를 묻는다.
    private func check(_ rule: LoopRule, ws: Workspace, done: @escaping (Bool) -> Void) {
        checking.insert(rule.id)
        notes[rule.id] = "checking goal..."
        let cwd = ws.projectPath ?? NSHomeDirectory()
        checkGeneration[rule.id, default: 0] += 1
        let generation = checkGeneration[rule.id]!
        let finish: (Bool) -> Void = { [weak self] met in
            // 그 사이 취소(끄기·지우기)됐으면 늦은 결과는 버린다.
            guard let self, self.checkGeneration[rule.id] == generation else { return }
            self.checking.remove(rule.id)
            self.jobs[rule.id] = nil
            self.commands[rule.id] = nil
            done(met)
        }
        if rule.goalMode == "command" {
            let cmd = rule.goalCommand ?? ""
            guard !cmd.isEmpty else { finish(false); return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: ProcessEnvironment.userShell)
            p.arguments = ["-lc", cmd]
            p.currentDirectoryURL = URL(fileURLWithPath: cwd)
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            p.standardInput = FileHandle.nullDevice
            // 끝을 기다리며 스레드를 막지 않는다(watch 모드처럼 끝나지 않는 명령이 판정을 영영 붙잡았다).
            p.terminationHandler = { proc in
                let passed = proc.terminationReason == .exit && proc.terminationStatus == 0
                DispatchQueue.main.async { MainActor.assumeIsolated { finish(passed) } }
            }
            do { try p.run() } catch { finish(false); return }
            commands[rule.id] = p
            // 정한 시간 안에 끝나지 않으면 끄고 "달성 못 함" 으로 본다.
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.commandTimeout) { [weak self, weak p] in
                guard let self, let p, p.isRunning, self.commands[rule.id] === p else { return }
                self.notes[rule.id] = "goal command timed out"
                Self.kill(p)
            }
            return
        }
        let screens = rule.targets(in: ws).compactMap { id -> String? in
            guard let s = model.sessions.session(for: id), let n = model.node(id) else { return nil }
            return "### \(n.title)\n" + String(s.recentText.suffix(3000))
        }.joined(separator: "\n\n")
        let prompt = """
        Decide whether this goal has been met, judging only from the recent terminal output below.
        Goal: \(rule.goal)

        \(screens)

        Answer with YES or NO as the first word, then one short reason.
        """
        let job = AgentJob(.init(agent: rule.goalAgent ?? "claude", prompt: prompt, cwd: cwd, tools: ""))
        job.onDone = { text, ok in finish(ok && AgentStreamParser.verdict(text) == true) }
        jobs[rule.id] = job
        job.start()
    }

    private var jobs: [UUID: AgentJob] = [:]
    private var commands: [UUID: Process] = [:]
    private var checkGeneration: [UUID: Int] = [:]
    /// 목표 명령을 기다리는 가장 긴 시간.
    static let commandTimeout: TimeInterval = 600

    /// 돌고 있는 목표 판정을 버린다.
    private func cancelCheck(_ id: UUID) {
        guard checking.contains(id) else { return }
        checkGeneration[id, default: 0] += 1
        checking.remove(id)
        jobs.removeValue(forKey: id)?.cancel()
        if let p = commands.removeValue(forKey: id) { Self.kill(p) }
        if notes[id] == "checking goal..." { notes[id] = nil }
    }

    private static func kill(_ p: Process) {
        guard p.isRunning else { return }
        let pid = p.processIdentifier
        p.terminate()
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) { if Darwin.kill(pid, 0) == 0 { Darwin.kill(pid, SIGKILL) } }
    }

    func refreshRows() {
        let now = Date()
        var out: [LoopRow] = []
        for ws in model.state.workspaces {
            for r in ws.loops {
                let targets = r.targets(in: ws)
                let title = r.targetAll == true ? "All consoles" : targets.compactMap { id in ws.nodes.first { $0.id == id }?.title }.joined(separator: ", ")
                let next = LoopSummary.secondsUntilNext(r, startedAt: ruleStarted[r.id] ?? now, lastFired: lastRound[r.id], now: now)
                out.append(LoopRow(id: r.id, name: r.name ?? "Loop", nodeTitle: title, message: r.message, trigger: LoopSummary.when(r.trigger),
                                   summary: LoopSummary.sentence(r, consoleCount: targets.count), enabled: r.enabled,
                                   runs: "\(r.runCount)/\(r.maxRuns)", runCount: r.runCount, note: notes[r.id] ?? "",
                                   nextIn: next.map { Int($0.rounded(.up)) }, checking: checking.contains(r.id)))
            }
        }
        if out != rows { rows = out }
    }

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    static func time(_ d: Date) -> String { timeFormatter.string(from: d) }
}
