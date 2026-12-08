import AppKit
import UserNotifications

/// 앱이 앞에 없을 때 macOS 알림 센터에 띄우는 알림. 맡긴 콘솔이 끝났을 때 쓴다(WorkerReporter).
/// 앱이 앞에 있으면 오른쪽 위 알림만 쓰고 여기로는 보내지 않는다.
/// .app 번들로 돌 때만 쓴다(번들 없이 띄운 실행 파일에서 UNUserNotificationCenter 를 부르면 죽는다).
/// 알림을 띄우면 Dock 아이콘(⌘Tab 전환기에도 같이 보인다)에 못 본 알림 수를 배지로 붙이고, 앱이 앞으로 오면 지운다.
@MainActor
final class SystemNotices: NSObject, UNUserNotificationCenterDelegate {
    static let shared = SystemNotices()
    private var asked = false
    /// 앱이 뒤에 있는 동안 띄운 알림 수(Dock 배지).
    private var unseen = 0
    private var watchingActive = false

    private var available: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    /// 누르면 그 콘솔로 간다.
    func post(title: String, body: String, nodeID: UUID) {
        guard available else { return }
        bumpBadge()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let send = {
            let c = UNMutableNotificationContent()
            c.title = title
            c.body = body
            c.sound = .default
            c.userInfo = ["node": nodeID.uuidString]
            center.add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        }
        if asked { send(); return }
        asked = true
        center.requestAuthorization(options: [.alert, .sound, .badge]) { ok, _ in
            if ok { send() }
        }
    }

    private func bumpBadge() {
        // 읽는 사이 사용자가 앱으로 돌아왔으면 붙이지 않는다.
        guard !NSApp.isActive else { return }
        if !watchingActive {
            watchingActive = true
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { SystemNotices.shared.clearBadge() }
            }
        }
        unseen += 1
        NSApp.dockTile.badgeLabel = "\(unseen)"
    }

    private func clearBadge() {
        unseen = 0
        NSApp.dockTile.badgeLabel = nil
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let raw = response.notification.request.content.userInfo["node"] as? String
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            if let raw, let id = UUID(uuidString: raw) { MainWindowController.current?.focus(nodeID: id) }
            completionHandler()
        }
    }

    /// 앱이 앞에 있을 때 온 알림은 띄우지 않는다(오른쪽 위 알림이 있다).
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([])
    }
}
