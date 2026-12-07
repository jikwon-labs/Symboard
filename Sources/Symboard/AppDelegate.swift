import AppKit
import SymboardCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    var model: AppModel!
    var windowController: MainWindowController!
    var debugBridge: DebugBridge?
    /// App Nap 을 막는다. 창이 가려져도 상태 판정·루프 타이머가 계속 돌아야 한다.
    private var activity: NSObjectProtocol?
    private var retargetMonitor: Any?

    @MainActor
    static func retargetScroll(_ e: NSEvent) -> Bool {
        let p = e.locationInWindow
        guard let w = NSApp.orderedWindows.first(where: { $0.isVisible && $0.frame.contains(p) }),
              let content = w.contentView else { return false }
        let wp = w.convertPoint(fromScreen: p)
        guard let v = content.hitTest(content.superview?.convert(wp, from: nil) ?? wp) else { return false }
        v.scrollWheel(with: e)
        return true
    }

    @MainActor
    static func retarget(_ e: NSEvent) -> NSEvent? {
        let p = e.locationInWindow // 창이 없으면 화면 좌표
        let wins = NSApp.orderedWindows.filter { $0.isVisible && $0.frame.contains(p) }
        guard let w = wins.first else { return nil }
        return NSEvent.mouseEvent(with: e.type, location: w.convertPoint(fromScreen: p), modifierFlags: e.modifierFlags,
                                  timestamp: e.timestamp, windowNumber: w.windowNumber, context: nil,
                                  eventNumber: e.eventNumber, clickCount: max(e.clickCount, 1), pressure: e.pressure)
    }

    /// 시험용 배경 실행(SYMBOARD_NO_ACTIVATE=1): 앞으로 가져오지 않고 창을 다른 앱 뒤에 둔다.
    static let background = ProcessInfo.processInfo.environment["SYMBOARD_NO_ACTIVATE"] == "1"

    func applicationDidFinishLaunching(_ notification: Notification) {
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep],
                                                          reason: "Monitoring agent terminals")
        model = AppModel(store: StateStore(directory: StateStore.defaultDirectory))
        // 화면 모드·언어(10차). 창을 만들기 전에 정해 둔다.
        Theme.apply(UIPrefs.appearance(Prefs.shared))
        Theme.watchSystemAppearance()
        L10n.apply(UIPrefs.language(Prefs.shared))
        MainMenu.install()
        windowController = MainWindowController(model: model)
        windowController.showWindow(nil)
        debugBridge = DebugBridge(controller: windowController, home: model.store.directory)
        // 언어를 바꾸면 메뉴 글도 다시 만든다(10차).
        NotificationCenter.default.addObserver(forName: L10n.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                MainMenu.install()
                // 기본 노드 이름(Checklist 등)은 화면에서 지금 언어로 보인다(12차).
                self?.windowController?.currentCanvas?.nodeViews.values.forEach { $0.syncFromModel() }
            }
        }
        // 처음 켤 때 화면 모드·언어를 고른다(10차).
        if UIPrefs.needsFirstRunChoice(Prefs.shared) {
            DispatchQueue.main.async { [weak self] in FirstRunWindow.show(over: self?.windowController.window) }
        }
        // 시험용: SYMBOARD_NO_ACTIVATE=1 이면 앞으로 가져오지 않는다(사용자가 다른 앱을 쓰는 중일 때 입력을 빼앗지 않게).
        if Self.background { windowController.window?.orderBack(nil) } else { NSApp.activate(ignoringOtherApps: true) }
        // 창이 없는 마우스 이벤트(일부 자동 입력 도구의 끌기)는 화면 좌표로 온다. 그 자리의 우리 창으로 다시 겨눈다.
        // 실제 마우스 이벤트는 늘 창을 달고 오므로 영향이 없다.
        retargetMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp,
                                                                      .rightMouseDown, .rightMouseUp, .scrollWheel]) { e in
            guard e.window == nil else { return e }
            if e.type == .scrollWheel {
                // 넘겨줄 창을 찾았으면 원래(창 없는) 이벤트는 버린다.
                return MainActor.assumeIsolated { Self.retargetScroll(e) } ? nil : e
            }
            return MainActor.assumeIsolated { Self.retarget(e) } ?? e
        }
    }

    /// 창을 닫아도 콘솔은 계속 돈다(Cmd+Q 로 끝낸다). Dock 아이콘을 누르면 창을 다시 연다.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// 시험 도구(DebugBridge "quit")처럼 묻지 않고 끝내야 할 때 켠다.
    static var skipQuitConfirm = false

    /// Cmd+Q 로 끌 때 한 번 묻는다. 로그아웃·재시동·시스템 종료가 보낸 종료는 막지 않는다.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !Self.skipQuitConfirm, UIPrefs.confirmQuit(Prefs.shared), !Self.isSystemQuit else { return .terminateNow }
        let a = NSAlert()
        a.messageText = L("Quit Symboard?")
        let live = model?.sessions.liveCount ?? 0
        if live > 0, model?.sessions.keepsRunningAfterQuit == true {
            // 13차: 콘솔은 agentd 에서 계속 돈다.
            a.informativeText = String(format: L(live == 1 ? "%d console keeps running in the background. Open Symboard again to see it." : "%d consoles keep running in the background. Open Symboard again to see them."), live)
        } else {
            a.informativeText = live > 0
                ? String(format: L(live == 1 ? "%d console is running and will be stopped. It comes back when you open Symboard again." : "%d consoles are running and will be stopped. They come back when you open Symboard again."), live)
                : L("Your boards are saved and come back when you open Symboard again.")
        }
        a.addButton(withTitle: L("Quit"))
        a.addButton(withTitle: L("Cancel"))
        a.showsSuppressionButton = true
        a.suppressionButton?.title = L("Don't ask again")
        NSApp.activate(ignoringOtherApps: true)
        let quit = a.runModal() == .alertFirstButtonReturn
        if quit, a.suppressionButton?.state == .on { UIPrefs.setConfirmQuit(false, Prefs.shared) }
        return quit ? .terminateNow : .terminateCancel
    }

    /// 지금 처리 중인 종료 요청이 로그아웃·재시동·시스템 종료에서 왔는지('why?' 속성이 붙어 온다).
    private static var isSystemQuit: Bool {
        guard let e = NSAppleEventManager.shared().currentAppleEvent, e.eventID == kAEQuitApplication else { return false }
        return e.attributeDescriptor(forKeyword: AEKeyword(0x7768793F /* 'why?' */)) != nil
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { windowController?.showWindow(nil); windowController?.window?.makeKeyAndOrderFront(nil) }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        windowController?.captureViewports()
        model?.saveNow()
        model?.usage.saveCacheIfDirty()
        // 설정이 켜져 있으면 콘솔은 agentd 에서 계속 돈다(13차). 다음에 켜면 다시 붙는다.
        model?.sessions.quit()
        model?.boardTools.stop()
    }
}
