import Foundation

/// 같은 마우스 커서를 짧은 사이에 다시 거는 것을 거른다(성능 점검 2차).
///
/// 보드나 노드가 움직이는 프레임마다 AppKit 과 SwiftTerm 이 마우스 아래 커서를 다시 건다. 손쉬운 사용에서 포인터 색·크기를
/// 바꿔 둔 맥에서는 커서를 걸 때마다 시스템이 커서 그림을 새로 만들어서, 보드를 옮길 때 메인 스레드의 4분의 1 이상을 썼다.
/// 지금 걸린 커서와 같고 마지막으로 실제로 건 지 `window` 초가 안 됐으면 건너뛴다. 시간 제한을 둔 것은 다른 앱·창 가장자리가
/// 커서를 바꿔 두었는데 우리 쪽 기록만 같다고 믿고 계속 건너뛰는 일이 없게 하기 위해서다(길어야 `window` 초 뒤에 바로잡힌다).
public struct CursorDedupe<ID: Hashable>: Sendable where ID: Sendable {
    public static var window: TimeInterval { 0.25 }
    private var lastID: ID?
    private var lastAt: TimeInterval = -.infinity

    public init() {}

    /// true 면 건너뛴다. false 면 실제로 걸 차례이고, 그 시각을 적어 둔다.
    public mutating func shouldSkip(_ id: ID, isCurrent: Bool, now: TimeInterval) -> Bool {
        if isCurrent, id == lastID, now - lastAt < Self.window { return true }
        lastID = id
        lastAt = now
        return false
    }

    /// 앱이 앞으로 오거나 뒤로 갈 때처럼 커서가 바깥에서 바뀌었을 수 있으면 기록을 지운다.
    public mutating func reset() {
        lastID = nil
        lastAt = -.infinity
    }
}

/// 마지막 요청만 조금 뒤에 실행할지 정하는 시계(확대·축소가 멎었는지, 콘솔 크기 바꾸기를 모을지).
/// 실제 예약(DispatchWorkItem)은 앱이 하고, 여기서는 "언제 끝났다고 볼지" 만 계산한다.
public struct QuietTimer: Sendable {
    public let quiet: TimeInterval
    public private(set) var lastPoke: TimeInterval = -.infinity

    public init(quiet: TimeInterval) { self.quiet = quiet }

    /// 새 움직임. 이번이 시작(그전에는 조용했음)이면 true.
    @discardableResult
    public mutating func poke(now: TimeInterval) -> Bool {
        let started = now - lastPoke >= quiet
        lastPoke = now
        return started
    }

    /// 마지막 움직임 뒤로 충분히 조용했는지.
    public func isQuiet(now: TimeInterval) -> Bool { now - lastPoke >= quiet }

    /// 조용해지기까지 남은 시간.
    public func remaining(now: TimeInterval) -> TimeInterval { max(0, quiet - (now - lastPoke)) }
}

/// 축소한 보드에서 터미널을 사진으로 묶어 둘지 정한다(성능 점검 6차).
///
/// 10% 배율로 화면을 옮기면 콘솔이 많을 때 한 번에 약 67ms가 더 들었고, 메인 스레드의 대부분이 읽을 수도 없는 크기의
/// 터미널 글자를 다시 그리는 데 쓰였다. 그래서 `liveZoom` 아래에서는 터미널 위에 사진을 덮고 그리기를 멈춘 채로 둔다.
/// 사진은 화면이 멎어 있을 때만 몇 개씩 찍는다(움직이는 동안 찍으면 그것이 다시 렉이 된다).
/// 실제 사진 찍기·덮기는 앱이 하고, 여기서는 터미널 하나를 두고 무엇을 할지만 고른다.
public enum TerminalFreeze {
    /// 이 배율 아래면 터미널을 사진으로 둔다. 13pt 글자가 4pt 아래로 작아져 읽기 어려운 곳이다.
    public static let liveZoom: Double = 0.3
    /// 축소 상태에서 찍는 사진의 한 점(pt)당 픽셀. 레티나에서 50% 배율까지 또렷하고, 콘솔 80개를 찍어도 100MB 아래다.
    public static let snapshotScale: Double = 1.0
    /// 한 번(한 프레임 간격)에 찍거나 풀어 다시 그리는 터미널 수. 한꺼번에 하면 그 프레임이 멈춘다.
    public static let batch = 4
    /// 출력이 온 터미널의 사진을 다시 찍는 최소 간격(초).
    public static let recaptureInterval: Double = 1.0

    public enum Action: Equatable, Sendable {
        /// 그대로 둔다.
        case none
        /// 사진을 (새로) 찍어 덮고 그리기를 멈춘다.
        case capture
        /// 사진 없이 그리기만 멈춘다(화면 밖이라 보이지 않는다).
        case suspend
        /// 사진을 걷고 다시 그린다.
        case unfreeze
    }

    /// - zoom: 지금 배율. moving: 화면이 움직이는 중(옮기기·확대·축소). near: 화면 안이거나 곧 들어올 자리.
    /// - focused: 키 입력을 받는 터미널(타이핑이 바로 보여야 해서 축소 상태에서도 살려 둔다).
    /// - frozen: 그리기를 멈춘 상태. hasSnapshot: 사진이 덮여 있다. stale: 사진을 찍은 뒤 출력이 오거나 크기가 바뀌었다.
    public static func action(zoom: Double, moving: Bool, near: Bool, focused: Bool,
                              frozen: Bool, hasSnapshot: Bool, stale: Bool) -> Action {
        if moving { return .none }
        if zoom >= liveZoom || focused { return frozen ? .unfreeze : .none }
        if !near { return frozen ? .none : .suspend }
        return (!frozen || !hasSnapshot || stale) ? .capture : .none
    }
}
