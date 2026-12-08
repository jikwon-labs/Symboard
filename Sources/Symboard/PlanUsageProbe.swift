import Foundation
import SwiftTerm
import SymboardCore

/// 화면 없는 터미널에 CLI 를 띄워 한 화면을 읽는 공통 틀. 0.5초마다 step 을 부르고, finish 로 끝낸다.
/// 모델에 질문하지 않으므로 사용량을 쓰지 않는다.
@MainActor
class CLIProbe {
    fileprivate var term: HeadlessTerminal?
    fileprivate var started = Date()
    fileprivate var phase = 0
    private var timer: Timer?
    private var done: (([PlanLimit], String?) -> Void)?
    private var runID: UUID?
    /// 마지막으로 읽은 화면(디버그 `usageProbe` 로 본다).
    private(set) var lastScreen = ""

    var running: Bool { term != nil }

    /// cwd 는 이미 신뢰한 폴더여야 한다. 이미 도는 중이면 false.
    fileprivate func launch(_ command: [String], name: String, env extra: [String: String], cols: Int, rows: Int, cwd: String,
                            completion: @escaping ([PlanLimit], String?) -> Void) -> Bool {
        guard term == nil else { return false }
        done = completion
        // 앞 회차의 늦은 종료 알림(끝낸 뒤 1.5초 지나 프로세스를 끈다)이 이번 회차를 끝내지 않게 회차 표를 본다.
        let run = UUID()
        runID = run
        let t = HeadlessTerminal(queue: .main, options: TerminalOptions(cols: cols, rows: rows)) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.runID == run else { return }
                self.finish([], "\(name) exited")
            }
        }
        term = t
        let env = ProcessEnvironment.base().merging(extra) { $1 }
        let wrapped = LaunchPlanner.shellWrapped(command, shell: ProcessEnvironment.userShell)
        t.process.startProcess(executable: wrapped.executable, args: wrapped.args,
                               environment: env.map { "\($0.key)=\($0.value)" }, execName: nil,
                               currentDirectory: FileManager.default.fileExists(atPath: cwd) ? cwd : NSHomeDirectory())
        started = Date()
        phase = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        return true
    }

    private func tick() {
        guard let t = term else { return }
        var lines: [String] = []
        if let terminal = t.terminal {
            for row in 0..<terminal.rows {
                if let line = terminal.getLine(row: row) { lines.append(line.translateToString(trimRight: true)) }
            }
        }
        let s = lines.joined(separator: "\n").replacingOccurrences(of: "\u{0}", with: " ")
        lastScreen = s
        step(t, screen: s, age: Date().timeIntervalSince(started))
    }

    fileprivate func step(_ t: HeadlessTerminal, screen s: String, age: TimeInterval) {}

    /// CLI 에 끄라고 보낼 키. 1.5초 뒤에는 프로세스를 끈다.
    fileprivate func quit(_ t: HeadlessTerminal) {}

    fileprivate func finish(_ limits: [PlanLimit], _ error: String?) {
        runID = nil
        timer?.invalidate(); timer = nil
        if let t = term {
            term = nil
            quit(t)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { ProbeProcess.stop(t.process) }
        }
        let cb = done; done = nil
        cb?(limits, error)
    }
}

/// claude 의 `/usage` 화면을 읽는다. 로컬 로그에는 요금제 한도 % 와 초기화 시각이 없어서, CLI 가 보여 주는 값을 그대로 가져온다.
/// 신뢰 확인 화면이 나오면 대신 답하지 않고 그만둔다.
final class PlanUsageProbe: CLIProbe {
    func run(cwd: String, configDir: String?, completion: @escaping ([PlanLimit], String?) -> Void) {
        _ = launch(["claude"], name: "claude", env: configDir.map { ["CLAUDE_CONFIG_DIR": $0] } ?? [:], cols: 110, rows: 60,
                   cwd: cwd, completion: completion)
    }

    fileprivate override func step(_ t: HeadlessTerminal, screen s: String, age: TimeInterval) {
        switch phase {
        case 0:
            // 입력창이 뜨기를 기다린다. 선택 화면(폴더 신뢰·첫 실행)이면 대신 고르지 않고 그만둔다.
            if PromptDetector.isWaitingForChoice(s) { finish([], "claude is asking a question in this folder; open it once in a console first"); return }
            if s.contains("for shortcuts") || s.contains("/effort") {
                t.send("/usage")
                phase = 1
                started = Date()
            } else if age > 20 { finish([], "claude did not start") }
        case 1:
            if age > 0.8 { t.send("\r"); phase = 2; started = Date() }
        case 2:
            let limits = PlanUsageParser.parse(s)
            // 화면이 다 그려질 시간을 조금 둔다(주간 모델별 줄이 늦게 나온다).
            if limits.contains(where: { $0.resets != nil }) && age > 3 { finish(limits, nil) }
            else if age > 15 { finish(limits, limits.isEmpty ? "could not read /usage" : nil) }
        default: break
        }
    }

    fileprivate override func quit(_ t: HeadlessTerminal) {
        t.send("\u{1b}")
        t.send("/exit\r")
    }
}

/// codex 의 `/status` 한도 줄을 읽는다.
/// 업데이트 안내는 Esc(건너뛰기)로 닫는다. Enter 는 입력칸에 `/status` 가 보일 때만 보낸다(업데이트 메뉴의 기본값이 "지금 업데이트" 라서).
/// 폴더 신뢰 같은 다른 선택 화면이면 대신 답하지 않고 그만둔다.
final class CodexStatusProbe: CLIProbe {
    private var escapedUpdate = false

    func run(cwd: String, configDir: String?, completion: @escaping ([PlanLimit], String?) -> Void) {
        guard launch(["codex", "--no-daemon"], name: "codex", env: configDir.map { ["CODEX_HOME": $0] } ?? [:], cols: 120, rows: 50,
                     cwd: cwd, completion: completion) else { return }
        escapedUpdate = false
    }

    fileprivate override func step(_ t: HeadlessTerminal, screen s: String, age: TimeInterval) {
        let updateMenu = s.contains("Update now")
        switch phase {
        case 0:
            if updateMenu {
                if !escapedUpdate { t.send("\u{1b}"); escapedUpdate = true; started = Date() }
                else if age > 5 { finish([], "codex update screen did not close") }
                return
            }
            if PromptDetector.isWaitingForChoice(s) { finish([], "codex is asking a question in this folder; open it once in a console first"); return }
            if s.contains("for shortcuts") || s.contains("Ask Codex") {
                t.send("/status")
                phase = 1
                started = Date()
            } else if age > 20 { finish([], "codex did not start") }
        case 1:
            guard age > 0.8 else { return }
            if updateMenu || !s.contains("/status") { finish([], "codex input not ready"); return }
            t.send("\r"); phase = 2; started = Date()
        case 2:
            let limits = CodexLimitParser.parseStatus(s)
            if !limits.isEmpty && age > 1.5 { finish(limits, nil) }
            else if age > 10 { finish(limits, limits.isEmpty ? "no limits in codex /status" : nil) }
        default: break
        }
    }

    fileprivate override func quit(_ t: HeadlessTerminal) {
        t.send("\u{3}")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { t.send("\u{3}") }
    }
}

/// 확인용으로 띄운 CLI 를 끈다. LocalProcess.terminate 는 셸에만 SIGTERM 을 보내고 종료 감시를 끊어 waitpid 를 하지 않아
/// 15분마다 좀비가 하나씩 남았다. 프로세스 그룹에 보내고, 남으면 SIGKILL 한 뒤 거둔다.
enum ProbeProcess {
    @MainActor static func stop(_ process: LocalProcess) {
        let pid = process.shellPid
        process.terminate()
        guard pid > 0 else { return }
        killpg(pid, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if killpg(pid, 0) == 0 { killpg(pid, SIGKILL) }
            for _ in 0..<20 {
                var st: Int32 = 0
                if waitpid(pid, &st, WNOHANG) != 0 { return }
                usleep(100_000)
            }
        }
    }
}
