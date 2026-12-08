import AppKit
import SymboardCore

/// 톱니 단추로 여는 설정 창(7차). 지금은 Terminal 칸 하나: 영문 글꼴, 한글 글꼴, 크기, 미리보기.
/// 고르는 즉시 떠 있는 모든 콘솔에 적용하고 prefs.json 에 남긴다(따로 저장 단추 없음).
@MainActor
final class SettingsWindowController: NSWindowController {
    static let shared = SettingsWindowController()

    private let latin = NSPopUpButton()
    private let hangul = NSPopUpButton()
    private let size = NSPopUpButton()
    /// 줄 간격(글꼴 높이의 배수).
    private let lineHeight = NSPopUpButton()
    private let preview = NSTextField(labelWithString: TerminalFontSetting.previewText)
    /// 8차 3번: claude 가 보드에 콘솔을 띄우는 도구를 붙일지.
    private let boardTools = NSButton(checkboxWithTitle: L("Let agents open consoles on the board"), target: nil, action: nil)
    /// 9차 5번: 에이전트가 이어 띄울 수 있는 단계와 연 콘솔 수. 넘으면 아래 확인 띠로 묻는다.
    /// 10차: 화면 모드·언어.
    private let appearance = NSPopUpButton()
    /// 새 버전 알림(하루 한 번 GitHub 최신 릴리스 확인).
    private let updates = NSButton(checkboxWithTitle: L("Check for updates"), target: nil, action: nil)
    /// 자동 확인과 따로 바로 묻는 단추와 그 결과 한 줄.
    private let checkNow = NSButton(title: L("Check Now"), target: nil, action: nil)
    private let checkStatus = NSTextField(labelWithString: "")
    /// Cmd+Q 로 끌 때 묻기.
    private let confirmQuit = NSButton(checkboxWithTitle: L("Ask before quitting"), target: nil, action: nil)
    /// 다시 열었을 때 지난 대화를 이어 갈지 묻기(기본 끔: 바로 이어 간다).
    private let askResume = NSButton(checkboxWithTitle: L("Ask before resuming last conversations"), target: nil, action: nil)
    /// claude 가 보여 준 링크를 이은 웹 타일에 자동으로 열기(15차, 기본 켬).
    private let autoOpenLinks = NSButton(checkboxWithTitle: L("Open links claude shows in a linked web tile"), target: nil, action: nil)
    /// 사람이 연 콘솔은 일을 아래 새 콘솔에 나눠 맡긴다.
    private let leadDelegates = NSButton(checkboxWithTitle: L("The console you talk to hands work to new consoles"), target: nil, action: nil)
    /// 에이전트가 연 콘솔이 끝나면 연 콘솔에 알리고 오른쪽 위에 띄운다.
    private let reportToLead = NSButton(checkboxWithTitle: L("Tell the lead when a console it opened finishes"), target: nil, action: nil)
    /// 일을 끝낸 worker 를 정해 둔 시간 뒤 보관하기(17차, 기본 켬).
    private let autoArchive = NSButton(checkboxWithTitle: L("Archive finished consoles automatically"), target: nil, action: nil)
    private let archiveMinutes = NSPopUpButton()
    private let keepConsoles = NSButton(checkboxWithTitle: L("Keep consoles running after quitting"), target: nil, action: nil)
    private let language = NSPopUpButton()
    private let maxDepth = NSPopUpButton()
    private let maxOpened = NSPopUpButton()
    private static let systemLatin = "System Mono (SF Mono)"
    private static let systemHangul = "System default (Apple SD Gothic Neo)"

    init() {
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 520, height: 840), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.title = L("Settings")
        w.backgroundColor = Theme.surface
        w.isReleasedWhenClosed = false
        w.hidesOnDeactivate = false
        super.init(window: w)
        build()
        load()
        // 언어를 바꾸면 창 글을 다시 만든다.
        NotificationCenter.default.addObserver(forName: L10n.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuild() }
        }
    }

    private func rebuild() {
        window?.title = L("Settings")
        window?.contentView?.subviews.forEach { $0.removeFromSuperview() }
        for p in [latin, hangul, size, lineHeight, appearance, language, maxDepth, maxOpened, archiveMinutes] { p.removeAllItems() }
        build()
        load()
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(over parent: NSWindow?) {
        load()
        if let p = parent, let w = window, !w.isVisible {
            w.setFrameOrigin(NSPoint(x: p.frame.midX - w.frame.width / 2, y: p.frame.midY - w.frame.height / 2 + 120))
        }
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    private func build() {
        guard let content = window?.contentView else { return }
        let generalHeader = NSTextField(labelWithString: L("GENERAL"))
        generalHeader.font = .systemFont(ofSize: 11, weight: .semibold)
        generalHeader.textColor = Theme.textDim
        for m in AppearanceMode.allCases {
            appearance.addItem(withTitle: L(Self.appearanceTitles[m]!))
            appearance.lastItem?.representedObject = m.rawValue
        }
        for m in LanguageMode.allCases {
            // 언어 이름은 그 언어로 쓴다(어느 언어로 보고 있어도 찾을 수 있게).
            language.addItem(withTitle: m == .system ? L("Follow system") : (m == .ko ? "한국어" : "English"))
            language.lastItem?.representedObject = m.rawValue
        }
        appearance.target = self; appearance.action = #selector(appearanceChanged); appearance.setAccessibilityLabel("Appearance")
        language.target = self; language.action = #selector(languageChanged); language.setAccessibilityLabel("Language")
        let general = NSGridView(views: [[label(L("Appearance")), appearance], [label(L("Language")), language]])
        general.rowSpacing = 10
        general.columnSpacing = 12
        general.column(at: 0).xPlacement = .trailing
        general.rowAlignment = .firstBaseline
        appearance.widthAnchor.constraint(equalToConstant: 200).isActive = true
        updates.title = L("Check for updates")
        updates.target = self
        updates.action = #selector(updatesChanged)
        updates.setAccessibilityLabel(L("Check for updates"))
        (updates.cell as? NSButtonCell)?.attributedTitle = NSAttributedString(string: updates.title, attributes: [.foregroundColor: Theme.text, .font: NSFont.systemFont(ofSize: 13)])
        for (b, title, sel) in [(confirmQuit, "Ask before quitting", #selector(confirmQuitChanged)),
                                (askResume, "Ask before resuming last conversations", #selector(askResumeChanged)),
                                (autoOpenLinks, "Open links claude shows in a linked web tile", #selector(autoOpenLinksChanged)),
                                (leadDelegates, "The console you talk to hands work to new consoles", #selector(leadDelegatesChanged)),
                                (reportToLead, "Tell the lead when a console it opened finishes", #selector(reportToLeadChanged)),
                                (autoArchive, "Archive finished consoles automatically", #selector(autoArchiveChanged))] {
            b.title = L(title)
            b.target = self
            b.action = sel
            b.setAccessibilityLabel(L(title))
            (b.cell as? NSButtonCell)?.attributedTitle = NSAttributedString(string: b.title, attributes: [.foregroundColor: Theme.text, .font: NSFont.systemFont(ofSize: 13)])
        }
        let leadNote = NSTextField(wrappingLabelWithString: L("A console you open keeps the conversation and splits work into goals, opening one console per goal below it. Consoles opened by agents do their goal themselves. Applies to consoles started after the change."))
        leadNote.font = .systemFont(ofSize: 11)
        leadNote.textColor = Theme.textDim
        let reportNote = NSTextField(wrappingLabelWithString: L("When a console opened by an agent finishes, Symboard types a one-line notice into the console that opened it once that console is free, and shows a notice at the top right."))
        reportNote.font = .systemFont(ofSize: 11)
        reportNote.textColor = Theme.textDim
        let updatesNote = NSTextField(wrappingLabelWithString: L("Once a day, asks GitHub for the latest release and shows a pill when a newer version is out. Nothing is downloaded until you choose to install it."))
        updatesNote.font = .systemFont(ofSize: 11)
        updatesNote.textColor = Theme.textDim
        checkNow.title = L("Check Now")
        checkNow.bezelStyle = .rounded
        checkNow.controlSize = .small
        checkNow.target = self
        checkNow.action = #selector(checkNowClicked)
        checkNow.setAccessibilityLabel(L("Check Now"))
        checkStatus.font = .systemFont(ofSize: 11)
        checkStatus.textColor = Theme.textDim
        checkStatus.stringValue = L("You have Symboard %@.", Symboard.version)
        // 창 높이가 정해져 있어서 줄을 늘리지 않고 체크 상자 옆에 붙인다.
        let checkRow = NSStackView(views: [updates, checkNow, checkStatus])
        checkRow.orientation = .horizontal
        checkRow.alignment = .centerY
        checkRow.spacing = 10
        language.widthAnchor.constraint(equalToConstant: 200).isActive = true
        keepConsoles.title = L("Keep consoles running after quitting")
        keepConsoles.target = self
        keepConsoles.action = #selector(keepConsolesChanged)
        keepConsoles.setAccessibilityLabel(L("Keep consoles running after quitting"))
        (keepConsoles.cell as? NSButtonCell)?.attributedTitle = NSAttributedString(string: keepConsoles.title, attributes: [.foregroundColor: Theme.text, .font: NSFont.systemFont(ofSize: 13)])
        let keepNote = NSTextField(wrappingLabelWithString: L("Consoles keep working in the background when Symboard quits or updates, and come back when you open it again. Takes effect on next launch."))
        keepNote.font = .systemFont(ofSize: 11)
        keepNote.textColor = Theme.textDim

        let header = NSTextField(labelWithString: L("TERMINAL"))
        header.font = .systemFont(ofSize: 11, weight: .semibold)
        header.textColor = Theme.textDim

        latin.addItem(withTitle: Self.systemLatin)
        latin.menu?.addItem(.separator())
        latin.addItems(withTitles: TerminalFont.monospacedFamilies)
        latin.setAccessibilityLabel(L("Terminal font"))

        hangul.addItem(withTitle: Self.systemHangul)
        hangul.menu?.addItem(.separator())
        hangul.addItems(withTitles: TerminalFont.allFamilies.hangul)
        hangul.menu?.addItem(.separator())
        hangul.addItems(withTitles: TerminalFont.allFamilies.other)
        hangul.setAccessibilityLabel(L("Korean font"))

        for s in Int(TerminalFontSetting.sizeRange.lowerBound)...Int(TerminalFontSetting.sizeRange.upperBound) {
            size.addItem(withTitle: "\(s) pt")
            size.lastItem?.tag = s
        }
        size.setAccessibilityLabel(L("Terminal font size"))

        for v in TerminalFontSetting.lineHeightChoices {
            lineHeight.addItem(withTitle: String(format: "%.1f×", v))
            lineHeight.lastItem?.representedObject = v
        }
        lineHeight.setAccessibilityLabel(L("Terminal line spacing"))

        for p in [latin, hangul, size, lineHeight] {
            p.target = self
            p.action = #selector(changed)
        }

        preview.textColor = Theme.terminalText
        preview.drawsBackground = true
        preview.backgroundColor = Theme.terminalBackground
        preview.lineBreakMode = .byClipping
        preview.setAccessibilityLabel(L("Terminal font preview"))
        let previewBox = NSView()
        previewBox.wantsLayer = true
        previewBox.layer?.backgroundColor = Theme.terminalBackground.cgColor
        previewBox.layer?.cornerRadius = 8
        Theme.paint(owner: previewBox) { [weak previewBox] in previewBox?.layer?.borderColor = Theme.border.cgColor }
        previewBox.layer?.borderWidth = 1
        preview.translatesAutoresizingMaskIntoConstraints = false
        previewBox.addSubview(preview)

        let grid = NSGridView(views: [
            [label(L("Font")), latin],
            [label(L("Korean font")), hangul],
            [label(L("Size")), size],
            [label(L("Line spacing")), lineHeight],
        ])
        grid.rowSpacing = 10
        grid.columnSpacing = 12
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        latin.widthAnchor.constraint(equalToConstant: 300).isActive = true
        hangul.widthAnchor.constraint(equalToConstant: 300).isActive = true

        let note = NSTextField(labelWithString: L("Korean font is used for Hangul only. Changes apply to all open consoles."))
        note.font = .systemFont(ofSize: 11)
        note.textColor = Theme.textDim

        let agentsHeader = NSTextField(labelWithString: L("AGENTS"))
        agentsHeader.font = .systemFont(ofSize: 11, weight: .semibold)
        agentsHeader.textColor = Theme.textDim
        boardTools.title = L("Let agents open consoles on the board")
        boardTools.target = self
        boardTools.action = #selector(boardToolsChanged)
        boardTools.setAccessibilityLabel(L("Let agents open consoles on the board"))
        (boardTools.cell as? NSButtonCell)?.attributedTitle = NSAttributedString(string: boardTools.title, attributes: [.foregroundColor: Theme.text, .font: NSFont.systemFont(ofSize: 13)])
        let agentsNote = NSTextField(wrappingLabelWithString: L("Claude and Codex consoles get Symboard tools to open, hand off to, message, read and close consoles, and to add notes and diagrams. Applies to consoles started after the change."))
        agentsNote.font = .systemFont(ofSize: 11)
        agentsNote.textColor = Theme.textDim

        for (p, name) in [(maxDepth, "Max chain steps"), (maxOpened, "Max consoles opened by agents")] {
            for n in AgentLimits.choices { p.addItem(withTitle: "\(n)"); p.lastItem?.tag = n }
            p.target = self
            p.action = #selector(limitsChanged(_:))
            p.setAccessibilityLabel(name)
        }
        for n in ConsoleArchive.minuteChoices { archiveMinutes.addItem(withTitle: L("%d min", n)); archiveMinutes.lastItem?.tag = n }
        archiveMinutes.target = self
        archiveMinutes.action = #selector(archiveMinutesChanged)
        archiveMinutes.setAccessibilityLabel(L("Archive after"))
        let archiveRow = NSStackView(views: [autoArchive, archiveMinutes])
        archiveRow.orientation = .horizontal
        archiveRow.spacing = 8
        archiveRow.alignment = .firstBaseline
        let archiveNote = NSTextField(wrappingLabelWithString: L("A console opened by an agent that finished its goal and was left alone this long is stopped and shrunk to a card with its last report. Unarchive reopens the same conversation. Consoles you opened are never archived automatically."))
        archiveNote.font = .systemFont(ofSize: 11)
        archiveNote.textColor = Theme.textDim
        let limits = NSGridView(views: [
            [label(L("Max chain steps")), maxDepth],
            [label(L("Max consoles opened by agents")), maxOpened],
        ])
        limits.rowSpacing = 8
        limits.columnSpacing = 12
        limits.rowAlignment = .firstBaseline
        let limitsNote = NSTextField(wrappingLabelWithString: L("Past a limit, Symboard asks you before an agent opens another console."))
        limitsNote.font = .systemFont(ofSize: 11)
        limitsNote.textColor = Theme.textDim

        let stack = NSStackView(views: [generalHeader, general, checkRow, updatesNote, confirmQuit, askResume, autoOpenLinks, keepConsoles, keepNote, header, grid, previewBox, note, agentsHeader, boardTools, agentsNote, leadDelegates, leadNote, reportToLead, reportNote, archiveRow, archiveNote, limits, limitsNote])
        stack.setCustomSpacing(4, after: confirmQuit)
        stack.setCustomSpacing(4, after: checkRow)
        stack.setCustomSpacing(4, after: keepConsoles)
        stack.setCustomSpacing(22, after: keepNote)
        stack.setCustomSpacing(22, after: note)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            previewBox.widthAnchor.constraint(equalTo: stack.widthAnchor),
            agentsNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            updatesNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            keepNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            limitsNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            leadNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            reportNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            archiveNote.widthAnchor.constraint(equalTo: stack.widthAnchor),
            previewBox.heightAnchor.constraint(equalToConstant: 44),
            preview.leadingAnchor.constraint(equalTo: previewBox.leadingAnchor, constant: 12),
            preview.trailingAnchor.constraint(lessThanOrEqualTo: previewBox.trailingAnchor, constant: -12),
            preview.centerYAnchor.constraint(equalTo: previewBox.centerYAnchor),
        ])
    }

    private func label(_ s: String) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.textColor = Theme.text
        return l
    }

    /// 저장된 줄 간격과 가장 가까운 항목을 고른다(목록에 없는 값이 prefs 에 있을 때).
    private func selectLineHeight(_ v: Double) {
        let items = lineHeight.itemArray
        let best = items.enumerated().min { a, b in
            abs((a.element.representedObject as? Double ?? 0) - v) < abs((b.element.representedObject as? Double ?? 0) - v)
        }
        if let best { lineHeight.selectItem(at: best.offset) }
    }

    private func load() {
        let s = TerminalFont.setting
        if s.latinFamily.isEmpty || latin.item(withTitle: s.latinFamily) == nil { latin.selectItem(at: 0) } else { latin.selectItem(withTitle: s.latinFamily) }
        if s.hangulFamily.isEmpty || hangul.item(withTitle: s.hangulFamily) == nil { hangul.selectItem(at: 0) } else { hangul.selectItem(withTitle: s.hangulFamily) }
        size.selectItem(withTag: Int(s.size))
        selectLineHeight(s.lineHeight)
        preview.font = TerminalFont.make(s)
        boardTools.state = BoardTools.enabled(Prefs.shared) ? .on : .off
        updates.state = UpdateCheck.enabled(Prefs.shared) ? .on : .off
        confirmQuit.state = UIPrefs.confirmQuit(Prefs.shared) ? .on : .off
        askResume.state = UIPrefs.askResume(Prefs.shared) ? .on : .off
        autoOpenLinks.state = ConsoleWebLinks.autoOpen(Prefs.shared) ? .on : .off
        leadDelegates.state = BoardTools.leadDelegates(Prefs.shared) ? .on : .off
        reportToLead.state = WorkerReport.enabled(Prefs.shared) ? .on : .off
        autoArchive.state = ConsoleArchive.autoEnabled(Prefs.shared) ? .on : .off
        archiveMinutes.selectItem(withTag: ConsoleArchive.minutes(Prefs.shared))
        archiveMinutes.isEnabled = autoArchive.state == .on
        keepConsoles.state = KeepConsolesPrefs.enabled(Prefs.shared) ? .on : .off
        appearance.selectItem(at: AppearanceMode.allCases.firstIndex(of: UIPrefs.appearance(Prefs.shared)) ?? 0)
        language.selectItem(at: LanguageMode.allCases.firstIndex(of: UIPrefs.language(Prefs.shared)) ?? 0)
        maxDepth.selectItem(withTag: AgentLimits.maxDepth(Prefs.shared))
        maxOpened.selectItem(withTag: AgentLimits.maxOpened(Prefs.shared))
    }

    static let appearanceTitles: [AppearanceMode: String] = [.system: "Follow system", .dark: "Dark", .light: "Light"]

    @objc private func appearanceChanged() {
        guard let raw = appearance.selectedItem?.representedObject as? String, let m = AppearanceMode(rawValue: raw) else { return }
        UIPrefs.setAppearance(m, Prefs.shared)
        Theme.apply(m)
    }

    @objc private func languageChanged() {
        guard let raw = language.selectedItem?.representedObject as? String, let m = LanguageMode(rawValue: raw) else { return }
        UIPrefs.setLanguage(m, Prefs.shared)
        L10n.apply(m)
    }

    @objc private func limitsChanged(_ sender: NSPopUpButton) {
        // 바꾼 칸만 저장한다(고른 것이 없는 칸의 -1 을 함께 쓰지 않게).
        let n = sender.selectedTag()
        guard AgentLimits.choices.contains(n) else { return }
        if sender === maxDepth { AgentLimits.setMaxDepth(n, Prefs.shared) } else { AgentLimits.setMaxOpened(n, Prefs.shared) }
    }

    @objc private func updatesChanged() {
        UpdateCheck.setEnabled(updates.state == .on, Prefs.shared)
        (NSApp.delegate as? AppDelegate)?.windowController?.updates.settingChanged()
    }

    @objc private func checkNowClicked() {
        guard let updates = (NSApp.delegate as? AppDelegate)?.windowController?.updates else { return }
        checkNow.isEnabled = false
        checkStatus.stringValue = L("Checking…")
        updates.checkNow(sheetOn: window) { [weak self] outcome in
            guard let self else { return }
            self.checkNow.isEnabled = true
            switch outcome {
            case .newer(let r): self.checkStatus.stringValue = L("Symboard %@ is available", r.version)
            case .upToDate: self.checkStatus.stringValue = L("Symboard %@ is the latest version.", Symboard.version)
            case .failed: self.checkStatus.stringValue = L("Couldn't reach GitHub. Try again later.")
            }
        }
    }

    @objc private func confirmQuitChanged() { UIPrefs.setConfirmQuit(confirmQuit.state == .on, Prefs.shared) }

    @objc private func askResumeChanged() { UIPrefs.setAskResume(askResume.state == .on, Prefs.shared) }
    @objc private func autoOpenLinksChanged() { ConsoleWebLinks.setAutoOpen(autoOpenLinks.state == .on, Prefs.shared) }

    @objc private func leadDelegatesChanged() { BoardTools.setLeadDelegates(leadDelegates.state == .on, Prefs.shared) }

    @objc private func autoArchiveChanged() {
        ConsoleArchive.setAutoEnabled(autoArchive.state == .on, Prefs.shared)
        archiveMinutes.isEnabled = autoArchive.state == .on
    }
    @objc private func archiveMinutesChanged() { ConsoleArchive.setMinutes(archiveMinutes.selectedTag(), Prefs.shared) }
    @objc private func reportToLeadChanged() { WorkerReport.setEnabled(reportToLead.state == .on, Prefs.shared) }

    @objc private func keepConsolesChanged() {
        KeepConsolesPrefs.setEnabled(keepConsoles.state == .on, Prefs.shared)
    }

    @objc private func boardToolsChanged() {
        BoardTools.setEnabled(boardTools.state == .on, Prefs.shared)
    }

    @objc private func changed() {
        let l = latin.indexOfSelectedItem <= 0 ? "" : latin.titleOfSelectedItem ?? ""
        let h = hangul.indexOfSelectedItem <= 0 ? "" : hangul.titleOfSelectedItem ?? ""
        let lh = lineHeight.selectedItem?.representedObject as? Double ?? TerminalFontSetting.standard.lineHeight
        let s = TerminalFontSetting(latinFamily: l, hangulFamily: h, size: Double(size.selectedTag()), lineHeight: lh)
        TerminalFont.update(s)
        preview.font = TerminalFont.make(s)
    }
}
