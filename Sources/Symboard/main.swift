import AppKit

// 끊긴 소켓에 쓰면 SIGPIPE 로 앱 전체가 꺼진다(보드 도구 답이 MCP 쪽 시간 제한보다 늦게 갈 때 등). 쓰기 실패(EPIPE)로만 받는다.
signal(SIGPIPE, SIG_IGN)

// Finder·Dock 으로 띄워도 claude·codex 를 찾도록, 무엇보다 먼저 사용자 셸의 PATH 를 얻는다.
LoginEnvironment.bootstrap()
LagMonitor.shared.startIfRequested()
// 같은 커서를 프레임마다 다시 거는 비용을 막는다(성능 점검 2차).
MainActor.assumeIsolated { CursorThrottle.install() }

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
