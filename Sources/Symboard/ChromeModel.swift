import AppKit
import SwiftUI
import SymboardCore

/// 캔버스를 클릭해 놓을 것.
enum Placement: Equatable {
    case agent(String)
    case text
    case sticky
    case checklist
    case kanban
    case web
    case orchestrator
    case calendar
    case shape(String)
    /// 색 배경. 끌어서 크기를 정한다(웹 타일처럼), 그냥 누르면 기본 크기.
    case backdrop

    /// 새 콘솔(claude·codex·셸)의 처음 크기. 클릭 배치와 addTerminal 기본값이 함께 쓴다.
    static let consoleSize = CGSize(width: 900, height: 580)

    var size: CGSize {
        switch self {
        case .agent: return Self.consoleSize
        case .text: return CGSize(width: 520, height: 90)
        case .sticky: return CGSize(width: 240, height: 220)
        case .checklist: return CGSize(width: 300, height: 320)
        case .kanban: return CGSize(width: 990, height: 440)
        case .web: return CGSize(width: 820, height: 600)
        case .orchestrator: return CGSize(width: 380, height: 500)
        case .calendar: return CGSize(width: 560, height: 470)
        case .backdrop: return CGSize(width: 1200, height: 800)
        case .shape(let k): return k == "arrow" ? CGSize(width: 240, height: 60) : (k == "rect" ? CGSize(width: 220, height: 130) : CGSize(width: 180, height: 160))
        }
    }

    var hint: String {
        switch self {
        case .agent: return "Click the canvas to drop the agent · Esc to cancel"
        case .text: return "Click the canvas to place text · Esc to cancel"
        default: return "Click the canvas to place it · Esc to cancel"
        }
    }
}

enum BoardTool: Equatable {
    case select
    case pen
    case eraser
    case place(Placement)
}

/// 떠 있는 막대들이 함께 보는 화면 상태. 저장하지 않는다.
@MainActor
final class ChromeModel: ObservableObject {
    @Published var tool: BoardTool = .select
    /// 배율 표시는 따로 둔다. 확대·축소하는 동안 매 단계 바뀌어서, 여기 @Published 로 두면 이 모델을 보는 막대가 전부 다시 계산됐다(성능 점검 2차).
    let zoom = ZoomReadout()
    var zoomPercent: Int {
        get { zoom.percent }
        set { if zoom.percent != newValue { zoom.percent = newValue } }
    }
    /// 보드를 좌우 두 칸으로 나눴는지(위쪽 막대 단추 표시).
    @Published var split = false
    @Published var liveCount = 0
    @Published var workingCount = 0
    @Published var branch: String?
    @Published var changeCount = 0
    @Published var command = ""
    /// 값이 바뀌면 명령 바 입력칸에 초점을 준다.
    @Published var focusCommand = 0
    /// 단축키 표(? 단추·? 키).
    @Published var shortcutsOpen = false
    @Published var selectedNodeID: UUID?
    @Published var showingHome = false
    @Published var spawnMenuOpen = false
    @Published var panelOpen = false
    @Published var suggestion: String? = "Try \"@all git status\""
    /// 모달·팝오버가 하나라도 열려 있으면 true. 안내 알약을 숨긴다.
    @Published var overlayOpen = false
    @Published var toast: String?
    @Published var loopBadge = 0
    @Published var resetText = UsagePill.placeholder
    /// CLI `/usage` 의 세션 % (없으면 nil, 로그 짐작값만 보일 때).
    @Published var sessionPercent: Int?
    @Published var sessionTint = "#E8704A"
    /// 이어하기 답을 기다리는 콘솔 수와 토스트를 닫았는지.
    @Published var missionOpen = false
    @Published var insertOpen = false
    @Published var shapeOpen = false
    /// 아래 왼쪽 브랜치 칩에서 여는 git 카드.
    @Published var gitCard: GitCardModel?
    @Published var gitOpen = false { didSet { if oldValue && !gitOpen { gitClosedAt = Date() } } }
    /// git 팝오버가 마지막으로 닫힌 때. 열린 팝오버 밖(칩)을 누르면 팝오버가 먼저 닫히고 곧바로 칩 단추가 다시 열어,
    /// 칩으로는 닫을 수 없었다. 방금 닫혔으면 칩 누르기를 닫기로 본다.
    var gitClosedAt = Date.distantPast
    @Published var usageOpen = false
    @Published var accountsOpen = false
    /// 보기 전용 공유(14차): 켜져 있는지, 링크(쓸 만한 주소부터), 보는 사람 수, 공유한 작업공간 이름, 팝오버.
    @Published var shareActive = false
    @Published var shareLinks: [String] = []
    @Published var shareViewers = 0
    @Published var shareWorkspace = ""
    @Published var shareOpen = false
    /// 조작 링크와 콘솔별 입력 허용(공유 팝오버).
    @Published var shareControlLink: String?
    @Published var shareConsoles: [ShareConsoleRow] = []
    /// 지금보다 높은 GitHub 릴리스(UpdateChecker). 있으면 위쪽 오른쪽에 알약을 띄운다.
    @Published var update: UpdateCheck.Release?
    /// 새 버전을 받아 바꿔 끼우는 중. 알약이 "업데이트 중…" 으로 바뀐다.
    @Published var updateInstalling = false
    @Published var penColor = "#F05A38"
    @Published var penWidth = 3.0
    /// 루프 모달: nil 이면 닫힘, "list"·"gallery"·"form".
    @Published var loopsPage: String?
    @Published var missionSelected: UUID?
    @Published var resumeCount = 0
    /// Connect 를 누른 오케스트레이터. 이때 보드의 콘솔을 누르면 연결/해제된다.
    @Published var connectingOrchestrator: UUID?
    @Published var resumeDismissed = false
    /// 에이전트가 연 콘솔이 일을 끝냈다는 오른쪽 위 알림(WorkerReporter).
    @Published var workerNotices: [WorkerDoneNotice] = []
    /// 확인을 기다리는 동작(여러 콘솔 닫기 등).
    @Published var confirm: PendingConfirm?
    /// 명령 바 THREAD 패널: 보드 명령과 그 결과(원본 voice 장면의 기록 자리).
    @Published var thread = CommandThread()
    @Published var threadOpen = false
    private var toastWork: DispatchWorkItem?

    func flash(_ text: String) {
        toast = text
        toastWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.toast = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4, execute: w)
    }
}

/// 공유 팝오버의 콘솔·웹 타일 한 줄(입력 허용 스위치).
struct ShareConsoleRow: Identifiable, Equatable {
    let id: UUID
    var name: String
    var workspace: String
    var allowed: Bool
    /// 웹 타일이면 조작 링크에서 클릭·스크롤·입력을 받는다.
    var isWeb = false
}

struct PendingConfirm: Identifiable {
    let id = UUID()
    var message: String
    var button: String
    var action: () -> Void
    /// true 면 아래 확인 띠 대신 THREAD 안에 Confirm · Cancel 로 보인다.
    var inThread = false
    var onCancel: (() -> Void)? = nil
}

/// 아래 오른쪽 배율 표시만 보는 작은 모델.
@MainActor
final class ZoomReadout: ObservableObject {
    @Published var percent = 100
}
