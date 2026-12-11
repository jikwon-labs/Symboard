import AppKit
import SwiftUI
import SymboardCore

// MARK: 위쪽 왼쪽: 홈·프로젝트·작업공간 탭

struct TopLeftBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var chrome: ChromeModel
    let c: MainWindowController

    var project: String? { model.selectedWorkspace.projectPath }

    var body: some View {
        HStack(spacing: 8) {
            Button { c.goHome() } label: {
                HStack(spacing: 6) { Image(systemName: "arrow.left"); Text(L("Home")) }
            }
            .buttonStyle(PillButtonStyle(active: chrome.showingHome))
            .tip(L("Back to projects"))

            if !chrome.showingHome {
                HStack(spacing: 4) {
                    Menu {
                        ForEach(Projects.paths(in: model.state.workspaces), id: \.self) { p in
                            Button((p as NSString).lastPathComponent) { c.openProject(p) }
                        }
                        Divider()
                        Button(L("Open Folder...")) { c.chooseProjectFolder() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "folder.fill").foregroundStyle(Color.symDim)
                            Text(project.map { ($0 as NSString).lastPathComponent } ?? L("No project"))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .font(.system(size: 12, weight: .medium))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.visible)
                    // 폴더 이름 길이와 상관없이 같은 폭(9차). 이름이 바뀔 때마다 옆 탭·단추가 밀려 불편했다. 긴 이름은 가운데를 줄이고 전체 경로는 툴팁.
                    .frame(width: 200, alignment: .leading)
                    .padding(.horizontal, 8)
                    .help(project ?? "")

                    Rectangle().fill(Color.symBorder).frame(width: 1, height: 18)

                    ForEach(model.state.workspaces.filter { $0.projectPath == project }) { ws in
                        WorkspaceTab(ws: ws, active: ws.id == model.selectedWorkspace.id, c: c)
                    }
                    Button { c.newWorkspace(nil) } label: { Image(systemName: "plus").frame(width: 22, height: 22) }
                        .buttonStyle(.plainHit)
                        .foregroundStyle(Color.symDim)
                        .tip(L("New workspace"))
                }
                .padding(4)
                .floatingCapsule(radius: 12)

                Button { c.goHome() } label: {
                    HStack(spacing: 6) { Image(systemName: "xmark"); Text(L("Close")) }
                }
                .buttonStyle(PillButtonStyle())
                .tip(L("Close this project and return home"))
            }
        }
        .foregroundStyle(Color.symText)
        .fixedSize()
    }
}

struct WorkspaceTab: View {
    var ws: Workspace
    var active: Bool
    let c: MainWindowController
    @State private var hover = false

    var body: some View {
        HStack(spacing: 6) {
            Text(ws.name).font(.system(size: 12, weight: active ? .semibold : .regular))
            if active {
                Text("\(ws.nodes.count)")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.symAccent)
            }
            if active || hover {
                Button { c.closeWorkspace(ws.id) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plainHit)
                    .foregroundStyle(Color.symDim)
                    .tip(L("Close workspace"))
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 8).fill(active ? Color.symAccent.opacity(0.10) : Color.clear))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(active ? Color.symAccent : Color.clear, lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .onTapGesture(count: 2) { c.renameWorkspace(ws.id) }
        .onTapGesture { c.model.selectWorkspace(ws.id) }
    }
}

// MARK: 위쪽 오른쪽: live·사용량·계정·설정·도구

struct TopRightBar: View {
    @ObservedObject var chrome: ChromeModel
    let c: MainWindowController

    var body: some View {
        HStack(spacing: 8) {
            // 누르면 오른쪽 세션 목록을 열고 닫는다.
            Button { c.togglePanel() } label: { HStack(spacing: 6) {
                // 일하는 콘솔이 있으면 점을 강조색으로 바꾸고 개수를 붙인다.
                Circle().fill(chrome.workingCount > 0 ? Color.symAccent : (chrome.liveCount > 0 ? Color.green : Color.symDim)).frame(width: 7, height: 7)
                Text("\(chrome.liveCount)").font(.system(size: 12, weight: .semibold))
                Text(L("live")).font(.system(size: 12)).foregroundStyle(Color.symDim)
                if chrome.workingCount > 0 {
                    Text("· " + L("%d working", chrome.workingCount)).font(.system(size: 12)).foregroundStyle(Color.symAccent)
                }
            }
            .padding(.horizontal, 11).padding(.vertical, 6)
            .floatingCapsule(radius: 10)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(chrome.panelOpen ? Color.symAccent : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
            }
            .buttonStyle(.plainHit)
            .tip(L("Running sessions"))
            .axName("Running consoles")

            if let u = chrome.update {
                Button { c.updates.pillClicked() } label: {
                    HStack(spacing: 6) {
                        if chrome.updateInstalling {
                            ProgressView().controlSize(.small).scaleEffect(0.7).frame(width: 14, height: 14)
                            Text(L("Updating…"))
                        } else {
                            Image(systemName: "arrow.down.circle.fill").foregroundStyle(Color.symAccent)
                            Text(L("New version %@", u.version))
                        }
                    }
                }
                .buttonStyle(PillButtonStyle(active: false))
                .disabled(chrome.updateInstalling)
                .tip(L("Install the new version"))
                .axName("Update available")
            }

            if chrome.shareActive {
                Button { chrome.shareOpen.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(Color.symAccent)
                        Text(chrome.shareViewers > 0 ? L("Sharing · %d watching", chrome.shareViewers) : L("Sharing"))
                    }
                }
                .buttonStyle(PillButtonStyle(active: chrome.shareOpen))
                .tip(L("View-only link"))
                .axName("Sharing")
                .popover(isPresented: $chrome.shareOpen, arrowEdge: .bottom) { SharePopover(chrome: chrome, c: c) }
            }

            Button { chrome.usageOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "gauge.with.dots.needle.33percent").foregroundStyle(Color.symDim)
                    if let p = chrome.sessionPercent {
                        SessionRing(percent: p, tintHex: chrome.sessionTint).hint(L("Session %d%% used", p))
                    }
                    Text(chrome.resetText)
                }
            }
            .buttonStyle(PillButtonStyle(active: chrome.usageOpen))
            .tip(L("Usage"))
            .popover(isPresented: $chrome.usageOpen, arrowEdge: .bottom) {
                UsagePopover(store: c.model.usage) { chrome.usageOpen = false }
            }

            HStack(spacing: 2) {
                // 언어 바꾸기(10차): 지금 언어를 보이고, 누르면 다른 언어로.
                Button { c.toggleLanguage() } label: {
                    Text(L10n.current == .ko ? "한" : "EN")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .frame(width: 30, height: 28)
                }
                .buttonStyle(.plainHit)
                .foregroundStyle(Color.symText.opacity(0.85))
                .tip(L10n.current == .ko ? "Switch to English" : "한국어로 바꾸기")
                .axName("Language")
                // 보드를 좌우 두 칸으로 나눠 프로젝트 두 개를 함께 본다. 누른 칸이 지금 칸이다.
                // 나누기 전에는 오른쪽 칸에 띄울 프로젝트나 폴더를 고르고, 나눈 뒤에는 누르면 한 칸으로 돌아간다.
                // 두 상태 모두 같은 30×28 칸·같은 그림 크기라 눌러도 옆 단추가 밀리지 않는다.
                if chrome.split {
                    Button { c.closeSplit(keep: c.activePane) } label: {
                        Image(systemName: "rectangle.split.2x1").font(.system(size: 14)).frame(width: 30, height: 28)
                    }
                    .buttonStyle(.plainHit)
                    .foregroundStyle(Color.symAccent)
                    .tip(L("Show one board"))
                    .axName("Split board")
                } else {
                    Menu {
                        let current = c.model.selectedWorkspace.projectPath
                        if let current {
                            Button(L("Open Here")) { c.openSplit(project: current) }
                            Divider()
                        }
                        ForEach(Projects.paths(in: c.model.state.workspaces).filter { $0 != current }, id: \.self) { p in
                            Button((p as NSString).lastPathComponent) { c.openSplit(project: p) }
                        }
                        Divider()
                        Button(L("Open from Another Folder...")) { c.chooseSplitFolder() }
                    } label: {
                        Image(systemName: "rectangle.split.2x1").font(.system(size: 14))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .frame(width: 30, height: 28)
                    .hint(L("Split left and right"))
                    .axName("Split board")
                }
                iconButton("person.crop.circle", L("Accounts")) { chrome.accountsOpen.toggle() }
                    .popover(isPresented: $chrome.accountsOpen, arrowEdge: .bottom) { AccountsPopover(profiles: c.model.profiles, c: c) }
                iconButton("gearshape", L("Settings")) { c.openSettings() }
                Menu {
                    Button(L("Mission Map")) { c.openMission() }
                    Button(L("Loops")) { c.openLoops() }
                    Button(L("Memory")) { c.openMemory() }
                    Button(L("Usage")) { c.openUsage() }
                    Button(L("Accounts")) { c.openProfiles() }
                    Divider()
                    if chrome.shareActive {
                        Button(L("Stop Sharing")) { c.stopShare() }
                    } else {
                        Button(L("Share View-Only Link...")) { c.startShare() }
                    }
                    Divider()
                    Button(L("Studio")) { c.openStudio(nil) }
                    Button(L("Zoom to Fit")) { c.zoomToFit(nil) }
                } label: {
                    Image(systemName: "square.grid.2x2")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .frame(width: 30, height: 28)
                .hint(L("Tools"))
            }
            .padding(.horizontal, 4).padding(.vertical, 2)
            .floatingCapsule(radius: 10)
        }
        .foregroundStyle(Color.symText)
        .fixedSize()
    }

    func iconButton(_ symbol: String, _ tip: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 14)).frame(width: 30, height: 28) }
            .buttonStyle(.plainHit)
            .tip(tip)
    }
}

// MARK: 왼쪽 도구 막대

struct LeftRail: View {
    @ObservedObject var chrome: ChromeModel
    @ObservedObject var catalog = AgentCatalog.shared
    let c: MainWindowController

    var isPlacingAgent: Bool { if case .place(.agent) = chrome.tool { return true } else { return false } }

    var body: some View {
        VStack(spacing: 4) {
            toolButton("cursorarrow", L("Select (V)"), active: chrome.tool == .select) { c.setTool(.select) }
            Button { chrome.spawnMenuOpen.toggle() } label: {
                Image(systemName: "sparkle").font(.system(size: 16, weight: .semibold))
            }
            .buttonStyle(RailToolStyle(active: isPlacingAgent, tint: .symAccent))
            .tip(L("Spawn agent"))
            .popover(isPresented: $chrome.spawnMenuOpen, arrowEdge: .trailing) {
                SpawnAgentMenu(catalog: catalog) { choice in
                    chrome.spawnMenuOpen = false
                    catalog.lastChoiceID = choice.id
                    c.setTool(.place(.agent(choice.id)))
                }
            }
            toolButton("plus.square.on.square", L("Duplicate selection"), active: false) { c.duplicateSelection() }
            Button { c.setTool(.place(.text)) } label: { Text(L("Aa")).font(.system(size: 14, weight: .medium)) }
                .buttonStyle(RailToolStyle(active: chrome.tool == .place(.text)))
                .tip(L("Text"))
            toolButton("pencil.tip", L("Pen"), active: chrome.tool == .pen) { c.setTool(chrome.tool == .pen ? .select : .pen) }
            toolButton("eraser", L("Eraser"), active: chrome.tool == .eraser) { c.setTool(chrome.tool == .eraser ? .select : .eraser) }
            Divider().frame(width: 24).overlay(Color.symBorder)
            Button { chrome.shapeOpen.toggle() } label: { Image(systemName: "square.on.circle") }
                .buttonStyle(RailToolStyle(active: { if case .place(.shape) = chrome.tool { return true } else { return false } }()))
                .tip(L("Shapes"))
                .popover(isPresented: $chrome.shapeOpen, arrowEdge: .trailing) {
                    ShapePicker { k in chrome.shapeOpen = false; c.setTool(.place(k == "sticky" ? .sticky : .shape(k))) }
                }
            DiagramRailButton(maker: c.diagrams)
            toolButton("rectangle.dashed", L("Background"), active: chrome.tool == .place(.backdrop)) {
                c.setTool(chrome.tool == .place(.backdrop) ? .select : .place(.backdrop))
            }
            toolButton("globe", L("Web tile"), active: chrome.tool == .place(.web)) { c.setTool(.place(.web)) }
            toolButton("photo", L("Image"), active: false) { c.addImageFromPanel() }
            Divider().frame(width: 24).overlay(Color.symBorder)
            toolButton("arrow.up.left.and.arrow.down.right", L("Zoom to fit"), active: false) { c.zoomToFit(nil) }
        }
        .padding(.vertical, 8).padding(.horizontal, 5)
        .floatingCapsule(radius: 22)
        .fixedSize()
        .hiddenOnHome(chrome)
    }

    func toolButton(_ symbol: String, _ tip: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .buttonStyle(RailToolStyle(active: active))
            .tip(tip)
    }
}

/// 왼쪽 막대 버튼. 켠 도구는 강조색 원.
struct RailToolStyle: ButtonStyle {
    var active: Bool
    var tint: Color = .symText
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15))
            .foregroundStyle(active ? Color.white : tint.opacity(configuration.isPressed ? 0.6 : 0.88))
            .frame(width: 38, height: 38)
            .background(Circle().fill(active ? Color.symAccent : Color.clear))
            .contentShape(Circle())
    }
}

struct SpawnAgentMenu: View {
    @ObservedObject var catalog: AgentCatalog
    var pick: (AgentChoice) -> Void
    @State private var showAll = false

    var rows: [AgentChoice] { showAll ? AgentCatalog.known : catalog.available }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("SPAWN AGENT"))
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .tracking(1.5)
                .foregroundStyle(Color.symDim)
                .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 4)
            ForEach(rows) { choice in
                Button { pick(choice) } label: {
                    HStack(spacing: 12) {
                        AgentBadge(choice: choice, size: 30)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(choice.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.symText)
                            Text(choice.subtitle).font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.symDim)
                        }
                        Spacer()
                        if choice.id == catalog.lastChoiceID {
                            Image(systemName: "checkmark").foregroundStyle(Color.symAccent)
                        } else if !catalog.installed.contains(choice.id) {
                            Text(L("not found")).font(.system(size: 10)).foregroundStyle(Color.symDim)
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(HoverRowStyle()).axName("Spawn \(choice.name)")
            }
            Button { showAll.toggle() } label: {
                HStack {
                    Image(systemName: "square.grid.2x2").foregroundStyle(Color.symDim)
                    Text(L(showAll ? "Installed only" : "All agents")).foregroundStyle(Color.symText)
                    Spacer()
                    Text("\(AgentCatalog.known.count)").foregroundStyle(Color.symDim).font(.system(size: 11, design: .monospaced))
                    Image(systemName: "chevron.right").foregroundStyle(Color.symDim)
                }
                .font(.system(size: 13))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(HoverRowStyle()).axName(showAll ? "Fewer agents" : "All agents")
            Text(L("then click the canvas to drop it"))
                .font(.system(size: 11)).foregroundStyle(Color.symDim)
                .padding(.horizontal, 12).padding(.bottom, 10)
        }
        .frame(width: 280)
        .background(Color.symSurface)
    }
}

struct HoverRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        HoverRow(configuration: configuration)
    }
    struct HoverRow: View {
        let configuration: ButtonStyleConfiguration
        @State private var hover = false
        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.symText.opacity(hover || configuration.isPressed ? 0.06 : 0)))
                .onHover { hover = $0 }
        }
    }
}

// MARK: 오른쪽 세로 막대

struct RightRail: View {
    @ObservedObject var chrome: ChromeModel
    let c: MainWindowController
    @State private var layersOpen = false
    @State private var docMenuOpen = false

    var body: some View {
        VStack(spacing: 4) {
            Button { c.togglePanel() } label: { Image(systemName: "list.bullet.rectangle") }
                .buttonStyle(RailButtonStyle(active: chrome.panelOpen)).tip(L("Running sessions"))
                .axName("Sessions")
            Divider().frame(width: 22).overlay(Color.symBorder)
            Button { layersOpen.toggle() } label: { Image(systemName: "square.3.layers.3d") }
                .buttonStyle(RailButtonStyle()).tip(L("Layers"))
                .popover(isPresented: $layersOpen, arrowEdge: .leading) { LayersList(model: c.model, c: c) }
            Button { chrome.insertOpen.toggle() } label: { Image(systemName: "checklist") }
                .buttonStyle(RailButtonStyle()).tip(L("Insert checklist, board, note"))
                .popover(isPresented: $chrome.insertOpen, arrowEdge: .leading) {
                    InsertMenu { p in chrome.insertOpen = false; c.setTool(.place(p)) }
                }
            // 원본 오른쪽 막대 셋째: 오케스트레이터를 바로 놓는다(설정은 위쪽 톱니).
            Button { c.addOrchestratorNearSelection() } label: { Image(systemName: "circle.hexagongrid") }
                .buttonStyle(RailButtonStyle()).tip(L("Orchestrator"))
            Divider().frame(width: 22).overlay(Color.symBorder)
            Button { c.openStudio(tab: "Code") } label: { Image(systemName: "folder") }
                .buttonStyle(RailButtonStyle()).tip(L("Code studio"))
            Button { c.openStudio(tab: "Markdown") } label: { Image(systemName: "doc.text") }
                .buttonStyle(RailButtonStyle()).tip(L("Markdown studio"))
            // 원본처럼 먼저 작은 GENERATE PDF 메뉴. 이미 열려 있으면 바로 닫는다.
            Button {
                if c.studioState.kind == "Documents" { c.closeStudio() } else { docMenuOpen.toggle() }
            } label: { Image(systemName: "doc.richtext") }
                .buttonStyle(RailButtonStyle()).tip(L("Document studio"))
                .popover(isPresented: $docMenuOpen, arrowEdge: .leading) {
                    DocGenerateMenu { kind in docMenuOpen = false; c.openDocuments(kind: kind) }
                }
            Divider().frame(width: 22).overlay(Color.symBorder)
            Button { c.openLoops() } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .overlay(alignment: .topTrailing) {
                        if chrome.loopBadge > 0 {
                            Text("\(chrome.loopBadge)")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4).padding(.vertical, 1)
                                .background(Capsule().fill(Color.symAccent))
                                .offset(x: 9, y: -8)
                        }
                    }
            }
            .buttonStyle(RailButtonStyle()).tip(L("Loops"))
        }
        .padding(.vertical, 8).padding(.horizontal, 4)
        .floatingCapsule(radius: 20)
        .fixedSize()
        .hiddenOnHome(chrome)
    }
}

/// 오른쪽 막대 문서 단추의 작은 메뉴. 고르면 그 종류를 고른 채 문서 스튜디오를 연다(바로 쓰지는 않는다).
/// kind 가 nil 이면 "Ask for anything" — 요청 칸에 초점.
struct DocGenerateMenu: View {
    var pick: (String?) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(L("GENERATE PDF")).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(1.4).foregroundStyle(Color.symDim)
                .padding(.horizontal, 8).padding(.top, 4).padding(.bottom, 4)
            ForEach(DocKind.all.prefix(3)) { k in row(k.icon, k.title) { pick(k.id) } }
            Divider().overlay(Color.symBorder).padding(.vertical, 4)
            row("sparkles", L("Ask for anything...")) { pick(nil) }
            Text(L("Written by your CLI, exported as PDF.")).font(.system(size: 11)).foregroundStyle(Color.symDim)
                .padding(.horizontal, 8).padding(.top, 2).padding(.bottom, 4)
        }
        .padding(8)
        .frame(width: 250)
        .background(Color.symSurface)
    }

    func row(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 18)
                Text(title).font(.system(size: 13))
                Spacer()
            }
            .foregroundStyle(Color.symText)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle()).axName(title)
    }
}

struct InsertMenu: View {
    var pick: (Placement) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            row("checklist", L("Checklist"), L("Objectives with a progress counter")) { pick(.checklist) }
            row("rectangle.split.3x1", L("Board"), L("Kanban columns with cards")) { pick(.kanban) }
            row("calendar", L("Calendar"), L("A month with events")) { pick(.calendar) }
            row("note.text", L("Sticky note"), L("A paper note")) { pick(.sticky) }
            row("point.3.connected.trianglepath.dotted", L("Orchestrator"), L("Watch and command many consoles")) { pick(.orchestrator) }
        }
        .padding(6)
        .frame(width: 250)
        .background(Color.symSurface)
    }

    func row(_ symbol: String, _ title: String, _ sub: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: symbol).frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.symRaised))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.symText)
                    Text(sub).font(.system(size: 11)).foregroundStyle(Color.symDim)
                }
                Spacer()
            }
            .padding(6)
            .contentShape(Rectangle())
        }
        .buttonStyle(HoverRowStyle()).axName(title)
    }
}

struct LayersList: View {
    @ObservedObject var model: AppModel
    let c: MainWindowController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("LAYERS")).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(1.5)
                .foregroundStyle(Color.symDim).padding(10)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(model.selectedWorkspace.nodes.reversed()) { n in
                        Button { c.focus(nodeID: n.id) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: Self.symbol(n.kind)).frame(width: 18).foregroundStyle(Color.symDim)
                                Text(n.title.isEmpty ? n.kind.rawValue : n.displayTitle).lineLimit(1).foregroundStyle(Color.symText)
                                Spacer()
                            }
                            .font(.system(size: 12))
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(HoverRowStyle())
                    }
                }
            }
            .frame(maxHeight: 360)
        }
        .frame(width: 240)
        .background(Color.symSurface)
    }

    static func symbol(_ k: NodeKind) -> String {
        switch k {
        case .terminal: return "terminal"
        case .sticky: return "note.text"
        case .text: return "textformat"
        case .checklist: return "checklist"
        case .kanban: return "rectangle.split.3x1"
        case .image: return "photo"
        case .web: return "globe"
        case .git: return "arrow.triangle.branch"
        case .file: return "doc"
        case .orchestrator: return "point.3.connected.trianglepath.dotted"
        case .calendar: return "calendar"
        case .shape: return "square.on.circle"
        case .inspector: return "ladybug"
        case .memory: return "brain"
        case .document: return "doc.richtext"
        case .backdrop: return "rectangle.dashed"
        }
    }
}

// MARK: 아래 명령 바

struct BottomBar: View {
    @ObservedObject var chrome: ChromeModel
    @ObservedObject var composer: ComposerState
    let c: MainWindowController
    @StateObject private var mention = MentionState()
    @State private var focusRequest = 0

    var body: some View {
        VStack(spacing: 8) {
            if chrome.threadOpen, !chrome.thread.entries.isEmpty {
                CommandThreadView(chrome: chrome, folder: (c.projectPath as NSString).lastPathComponent)
            }
            if let cf = chrome.confirm, !cf.inThread {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.symAccent)
                    Text(cf.message).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.symText)
                    Button(cf.button) { chrome.confirm = nil; cf.action() }
                        .buttonStyle(PillButtonStyle(prominent: true)).axName(cf.button)
                    Button(L("Cancel")) { chrome.confirm = nil; cf.onCancel?() }.axName("Cancel")
                        .buttonStyle(PillButtonStyle())
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .floatingCapsule(radius: 14)
            } else if let s = chrome.suggestion, !chrome.overlayOpen {
                HStack(spacing: 6) {
                    Button(L(s)) { chrome.command = "@all git status"; focusRequest += 1 }
                        .buttonStyle(.plainHit).axName(s)
                    Button { chrome.suggestion = nil } label: { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }.tip(L("Dismiss hint"))
                        .buttonStyle(.plainHit)
                }
                .font(.system(size: 11))
                .foregroundStyle(Color.symDim)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .floatingCapsule(radius: 10)
            }
            HStack(spacing: 6) {
                Button(L("New console")) { c.spawnQuick(count: 1) }.axName("New console")
                Button(L("Spawn 4")) { c.spawnQuick(count: 4) }.axName("Spawn 4")
                Button(L("Group")) { c.openComposer(nil) }.axName("Group")
                    .background(PopoverAnchor { c.composerAnchor = $0 })
                Menu(L("Presets")) {
                    ForEach(ComposerPreset.all) { p in Button(p.name) { c.spawnPreset(p) } }
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .modifier(PillLook())
                Button(L("Pause all")) { c.pauseAll(true) }.axName("Pause all")
                Button(L("Resume all")) { c.pauseAll(false) }.axName("Resume all")
                Button(L("Memory")) { c.openMemory() }.axName("Memory")
            }
            .buttonStyle(PillButtonStyle())
            if mention.isOpen {
                MentionList(state: mention).frame(width: 520)
            }
            HStack(spacing: 10) {
                Image(systemName: "chevron.right.2").foregroundStyle(Color.symAccent)
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(Color.symAccent.opacity(0.15)))
                MentionField(text: $chrome.command, placeholder: placeholder, fontSize: 13, state: mention,
                             options: { [c] in c.mentionOptions() }, onSubmit: { [c] in c.runCommand() },
                             focusRequest: focusRequest + chrome.focusCommand, axLabel: "Command",
                             onExpand: { [c] in c.promptEditor.show(c.commandBarPromptTarget) })
                if !chrome.thread.entries.isEmpty {
                    Button { chrome.threadOpen.toggle() } label: {
                        Image(systemName: chrome.threadOpen ? "chevron.down" : "chevron.up").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.symText)
                            .frame(width: 26, height: 26)
                            .background(Circle().stroke(Color.symBorder))
                    }
                    .buttonStyle(.plainHit)
                    .tip(L(chrome.threadOpen ? "Hide thread" : "Show thread"))
                }
                Button { c.runCommand() } label: {
                    Image(systemName: "arrow.up").font(.system(size: 12, weight: .bold))
                        .foregroundStyle(chrome.command.isEmpty ? Color.symDim : .white)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(chrome.command.isEmpty ? Color.symRaised : Color.symAccent))
                }
                .buttonStyle(.plainHit)
                .tip(L("Send"))
            }
            .padding(.leading, 8).padding(.trailing, 8).padding(.vertical, 7)
            .frame(width: 520)
            .floatingCapsule(radius: 18)
        }
        .foregroundStyle(Color.symText)
        .fixedSize()
        .hiddenOnHome(chrome)
    }

    var placeholder: String {
        if let id = chrome.selectedNodeID, let n = c.model.node(id), n.kind == .terminal {
            return L("Message %@ · @ to direct", n.displayTitle)
        }
        return L("Type a command · @ to direct")
    }
}

/// 명령 바 위 THREAD 카드: 보드 명령(오른쪽 말풍선)과 계획·결과(왼쪽 줄), 확인이 필요하면 Confirm · Cancel.
struct CommandThreadView: View {
    @ObservedObject var chrome: ChromeModel
    let folder: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(L("THREAD")).font(.system(size: 12, weight: .semibold, design: .monospaced)).tracking(1.6).foregroundStyle(Color.symDim)
                Spacer()
                Label(folder, systemImage: "folder").font(.system(size: 12)).foregroundStyle(Color.symText.opacity(0.8))
                Button(L("Clear")) { chrome.thread.clear(); chrome.threadOpen = false }
                    .buttonStyle(.plainHit).font(.system(size: 12)).foregroundStyle(Color.symDim).axName("Clear thread")
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(chrome.thread.entries) { e in row(e).id(e.id) }
                        if let cf = chrome.confirm, cf.inThread {
                            HStack(spacing: 8) {
                                mark
                                Button(cf.button) { chrome.confirm = nil; cf.action() }
                                    .buttonStyle(PillButtonStyle(prominent: true)).axName(cf.button)
                                Button(L("Cancel")) { chrome.confirm = nil; cf.onCancel?() }
                                    .buttonStyle(PillButtonStyle()).axName("Cancel")
                            }
                            .id("confirm")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 240)
                .onAppear { scrollToEnd(proxy) }
                .onChange(of: chrome.thread.entries.count) { _, _ in scrollToEnd(proxy) }
                .onChange(of: chrome.confirm?.id) { _, _ in scrollToEnd(proxy) }
            }
        }
        .padding(14)
        .frame(width: 560)
        .floatingCapsule(radius: 18)
    }

    func scrollToEnd(_ proxy: ScrollViewProxy) {
        if chrome.confirm?.inThread == true { proxy.scrollTo("confirm", anchor: .bottom) }
        else if let last = chrome.thread.entries.last { proxy.scrollTo(last.id, anchor: .bottom) }
    }

    /// 앱 쪽 줄 앞의 작은 표시(마스코트 대신 강조색 점).
    var mark: some View {
        Circle().fill(Color.symAccent.opacity(0.9)).frame(width: 8, height: 8).frame(width: 18)
    }

    @ViewBuilder func row(_ e: ThreadEntry) -> some View {
        switch e.kind {
        case .user:
            HStack {
                Spacer(minLength: 60)
                Text(e.text).font(.system(size: 13)).foregroundStyle(Color.symText)
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 14).fill(Color.symRaised))
            }
        case .plan, .result:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                mark
                Text(e.text).font(.system(size: 13)).foregroundStyle(e.kind == .plan ? Color.symDim : Color.symText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct PillLook: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.symRaised.opacity(0.85)))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.symBorder, lineWidth: 1))
    }
}

// MARK: 아래 왼쪽·오른쪽

struct BranchChip: View {
    @ObservedObject var chrome: ChromeModel
    var body: some View {
        HStack(spacing: 8) {
            branchButton
            // 단축키 표(8차 6번).
            Button { chrome.shortcutsOpen.toggle() } label: {
                Text("?").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.symText)
                    .frame(width: 28, height: 28)
                    .floatingCapsule(radius: 14)
            }
            .buttonStyle(.plainHit).tip(L("Keyboard shortcuts (?)")).axName("Keyboard shortcuts")
            .hiddenOnHome(chrome)
        }
    }

    @ViewBuilder var branchButton: some View {
        if let b = chrome.branch {
            Button {
                if chrome.gitOpen { chrome.gitOpen = false }
                else if Date().timeIntervalSince(chrome.gitClosedAt) > 0.3 { chrome.gitOpen = true }
            } label: { chip(b) }
                .buttonStyle(.plainHit)
                .tip(L("Branch and changes: click to commit"))
                .popover(isPresented: $chrome.gitOpen, arrowEdge: .top) {
                    if let card = chrome.gitCard {
                        GitCardView(card: card) { chrome.gitOpen = false }
                            .frame(width: 360, height: 470)
                            .onAppear {
                                // 커밋 뒤에도 원본처럼 팝오버를 연 채 결과(Working tree clean·결과 줄)를 보인다.
                                // 입력칸이 사라진 뒤에는 결과 줄이 초점을 받는다(GitCardView.resultFocused).
                                Task { await card.refresh() }
                            }
                    }
                }
                .hiddenOnHome(chrome)
        }
    }

    func chip(_ b: String) -> some View {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.branch")
                Text(b).font(.system(size: 12, weight: .medium, design: .monospaced))
                if chrome.changeCount > 0 {
                    Text("\(chrome.changeCount)")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Color.symAccent)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Capsule().fill(Color.symAccent.opacity(0.15)))
                }
            }
            .foregroundStyle(Color.symText)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .floatingCapsule(radius: 10)
            .fixedSize()
    }
}

/// 홈에서 숨기기는 화면 모델을 보고, 배율 글자는 작은 배율 모델만 본다(확대·축소 중 다른 막대가 다시 계산되지 않게).
struct ZoomControl: View {
    @ObservedObject var chrome: ChromeModel
    let c: MainWindowController
    var body: some View {
        ZoomButtons(zoom: chrome.zoom, c: c).hiddenOnHome(chrome)
    }
}

struct ZoomButtons: View {
    @ObservedObject var zoom: ZoomReadout
    let c: MainWindowController
    var body: some View {
        HStack(spacing: 2) {
            Button { c.zoomOut(nil) } label: { Image(systemName: "minus").frame(width: 24, height: 24) }.tip(L("Zoom out"))
            Button { c.zoomReset(nil) } label: {
                Text("\(zoom.percent)%").font(.system(size: 12, weight: .medium, design: .monospaced)).frame(minWidth: 44)
            }
            .tip(L("Reset to 100%"))
            Button { c.zoomIn(nil) } label: { Image(systemName: "plus").frame(width: 24, height: 24) }.tip(L("Zoom in"))
        }
        .buttonStyle(.plainHit)
        .foregroundStyle(Color.symText)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .floatingCapsule(radius: 10)
        .fixedSize()
    }
}

extension View {
    /// 홈(프로젝트 목록)에서는 보드 전용 막대를 숨긴다.
    func hiddenOnHome(_ chrome: ChromeModel) -> some View {
        opacity(chrome.showingHome ? 0 : 1).allowsHitTesting(!chrome.showingHome)
    }
}

/// 다시 열었을 때 오른쪽 위 토스트.
struct ResumeToast: View {
    @ObservedObject var chrome: ChromeModel
    let c: MainWindowController
    var body: some View {
        if chrome.resumeCount > 0 && !chrome.resumeDismissed && !chrome.showingHome {
            HStack(spacing: 12) {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 16)).foregroundStyle(Color.symAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Resume all conversations?")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.symText)
                    Text(Ln(chrome.resumeCount, "%d console can pick up its last chat", "%d consoles can pick up their last chat"))
                        .font(.system(size: 11)).foregroundStyle(Color.symDim)
                }
                Button(L("Yes")) { c.answerResumeAll(true) }.buttonStyle(PillButtonStyle(prominent: true)).axName("Yes")
                Button(L("No")) { c.answerResumeAll(false) }.buttonStyle(PillButtonStyle()).axName("No")
                Button { chrome.resumeDismissed = true } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .buttonStyle(.plainHit).foregroundStyle(Color.symDim)
                    .tip(L("Decide per console"))
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .floatingCapsule(radius: 14)
            .fixedSize()
        }
    }
}

/// 에이전트가 연 콘솔이 일을 끝냈을 때 오른쪽 위 알림. 누르면 그 콘솔로 간다.
struct WorkerDoneToasts: View {
    @ObservedObject var chrome: ChromeModel
    let c: MainWindowController
    var body: some View {
        if !chrome.workerNotices.isEmpty && !chrome.showingHome {
            VStack(alignment: .trailing, spacing: 8) {
                ForEach(chrome.workerNotices) { n in
                    HStack(spacing: 12) {
                        Button { open(n) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.circle.fill").font(.system(size: 16)).foregroundStyle(Color.symAccent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(L("%@ finished", n.workerName)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.symText)
                                    Text(subtitle(n)).font(.system(size: 11)).foregroundStyle(Color.symDim).lineLimit(1)
                                    if let warn = WorkerReporter.draftWarning(n) {
                                        Text(warn).font(.system(size: 10)).foregroundStyle(Color.symDim.opacity(0.8)).lineLimit(1)
                                    }
                                }
                            }
                        }
                        .buttonStyle(.plainHit)
                        .axName(L("%@ finished", n.workerName))
                        Button { chrome.workerNotices.removeAll { $0.id == n.id } } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                        }
                        .buttonStyle(.plainHit).foregroundStyle(Color.symDim)
                        .axName(L("Dismiss"))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .floatingCapsule(radius: 14)
                    .fixedSize()
                }
            }
            .fixedSize()
        }
    }

    private func subtitle(_ n: WorkerDoneNotice) -> String { WorkerReporter.subtitle(n) }

    private func open(_ n: WorkerDoneNotice) {
        chrome.workerNotices.removeAll { $0.id == n.id }
        c.focus(nodeID: n.workerID)
    }
}

/// 도구 안내와 짧은 알림.
struct HintBanner: View {
    @ObservedObject var chrome: ChromeModel
    var body: some View {
        let text: String? = {
            if let t = chrome.toast { return t }
            if case .place(let p) = chrome.tool { return L(p.hint) }
            if chrome.tool == .eraser { return L("Click a pen stroke to erase it · Esc to stop") }
            return nil
        }()
        if let text {
            Text(text)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.symText)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .floatingCapsule(radius: 10)
                .fixedSize()
        }
    }
}

// MARK: 홈(프로젝트 목록)

struct HomeView: View {
    @ObservedObject var model: AppModel
    let c: MainWindowController

    var body: some View {
        let paths = Projects.paths(in: model.state.workspaces)
        TimelineView(.periodic(from: .now, by: 60)) { tl in
            grid(paths, now: tl.date)
        }
    }

    private func grid(_ paths: [String], now: Date) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(L("Projects")).font(Font(Theme.handwriting(size: 40))).foregroundStyle(Color.symText)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 240, maximum: 300), spacing: 14)], alignment: .leading, spacing: 14) {
                ForEach(paths, id: \.self) { p in
                    let wss = model.state.workspaces.filter { $0.projectPath == p }
                    Button { c.openProject(p) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Image(systemName: "folder.fill").foregroundStyle(Color.symAccent)
                                Text((p as NSString).lastPathComponent).font(.system(size: 15, weight: .semibold))
                                Spacer()
                            }
                            Text((p as NSString).abbreviatingWithTildeInPath).font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(Color.symDim).lineLimit(1).truncationMode(.middle)
                            HStack(spacing: 0) {
                                Text(Ln(wss.count, "%d workspace", "%d workspaces") + " · " + Ln(wss.reduce(0) { $0 + $1.nodes.count }, "%d item", "%d items"))
                                Spacer(minLength: 8)
                                if let last = Projects.lastActive(p, in: wss) {
                                    Text(Projects.ago(last, now: now)).help(last.formatted(date: .abbreviated, time: .shortened))
                                }
                            }
                            .font(.system(size: 11)).foregroundStyle(Color.symDim)
                        }
                        .foregroundStyle(Color.symText)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.symSurface))
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.symBorder))
                    }
                    .buttonStyle(.plainHit)
                    .contextMenu {
                        Button(L("Open")) { c.openProject(p) }
                        Button(L("Reveal in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p)]) }
                        Divider()
                        Button(L("Remove from list")) { c.removeProject(p) }
                    }
                }
                Button { c.chooseProjectFolder() } label: {
                    VStack(spacing: 8) {
                        Image(systemName: "plus").font(.system(size: 20))
                        Text(L("Open folder")).font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(Color.symDim)
                    .frame(maxWidth: .infinity, minHeight: 92)
                    .background(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.symBorder, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                }
                .buttonStyle(.plainHit)
            }
            Spacer()
        }
        .padding(.horizontal, 90).padding(.top, 90)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.symCanvas)
    }
}

struct DiagramRailButton: View {
    @ObservedObject var maker: DiagramMaker
    var body: some View {
        Button { maker.open.toggle() } label: { Image(systemName: "point.3.connected.trianglepath.dotted") }
            .buttonStyle(RailToolStyle(active: maker.open || maker.drawing != nil))
            .tip(L("Diagram"))
            .popover(isPresented: $maker.open, arrowEdge: .trailing) { DiagramPopover(maker: maker) }
    }
}


/// SwiftUI 단추 자리에 AppKit 팝오버를 붙이기 위한 빈 뷰.
struct PopoverAnchor: NSViewRepresentable {
    var onMake: (NSView) -> Void
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { onMake(v) }
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// 글을 쓰는 창이 열리자마자 첫 칸에 초점을 준다. 바로 친 글자가 사라지지 않게 한다.
/// 창이 키 창이 되고 SwiftUI 가 필드를 붙인 뒤에 잡아야 해서 조금 미뤄 두 번 시도한다.
struct AutoFocus: ViewModifier {
    var enabled: Bool
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onAppear {
                guard enabled else { return }
                for delay in [0.05, 0.25] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { focused = true }
                }
            }
    }
}

extension View {
    func autoFocus(_ enabled: Bool = true) -> some View { modifier(AutoFocus(enabled: enabled)) }
}

/// 사용량 알약 안의 작은 세션 % 링(가운데 claude 글자).
struct SessionRing: View {
    var percent: Int
    var tintHex = "#E8704A"
    var body: some View {
        ZStack {
            Circle().stroke(Color.symBorder, lineWidth: 2)
            Circle().trim(from: 0, to: CGFloat(min(max(percent, 0), 100)) / 100)
                .stroke(Color(hex: tintHex), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Text("\(percent)").font(.system(size: 7, weight: .bold, design: .rounded)).foregroundStyle(Color.symText)
        }
        .frame(width: 16, height: 16)
    }
}

// MARK: 보기 전용 공유 팝오버(14차)

struct SharePopover: View {
    @ObservedObject var chrome: ChromeModel
    let c: MainWindowController

    var anyAllowed: Bool { chrome.shareConsoles.contains(where: \.allowed) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(Color.symAccent)
                Text(L("Share links")).font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(Ln(chrome.shareViewers, "%d watching", "%d watching"))
                    .font(.system(size: 11)).foregroundStyle(Color.symDim)
            }

            section(L("View-only link"), L("Anyone with this link can watch the \"%@\" board from a browser, including workspaces you add later. They cannot type or change anything.", chrome.shareWorkspace))
            if chrome.shareLinks.isEmpty {
                Text(L("Starting... If this stays empty, check that this Mac is connected to a network."))
                    .font(.system(size: 12)).foregroundStyle(Color.symDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(chrome.shareLinks, id: \.self) { linkRow($0) }

            Divider().overlay(Color.symBorder)

            section(L("Control link"), L("Lets the person type into the consoles you turn on below, as if you typed it. Anything they run, runs on this Mac. Send it only to people you trust."))
            if let link = chrome.shareControlLink { linkRow(link) }
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Allow typing")).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color.symDim)
                if chrome.shareConsoles.isEmpty {
                    Text(L("No consoles yet.")).font(.system(size: 12)).foregroundStyle(Color.symDim)
                }
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(chrome.shareConsoles) { row in
                            Toggle(isOn: Binding(get: { row.allowed }, set: { c.setShareInput(row.id, allowed: $0) })) {
                                HStack(spacing: 6) {
                                    if row.isWeb { Image(systemName: "globe").font(.system(size: 10)).foregroundStyle(Color.symDim) }
                                    Text(row.name).font(.system(size: 12, weight: .medium)).lineLimit(1)
                                    Text(row.workspace).font(.system(size: 11)).foregroundStyle(Color.symDim)
                                }
                            }
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .padding(.vertical, 4)
                        }
                    }
                }
                .frame(maxHeight: 180)
            }
            if chrome.shareConsoles.contains(where: \.isWeb) {
                Text(L("Web tiles you turn on can be clicked, scrolled and typed into from the control link, on the sites you are signed in to on this Mac."))
                    .font(.system(size: 11)).foregroundStyle(Color.symDim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if anyAllowed {
                Label(L("Typing is on for some consoles."), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11)).foregroundStyle(Color(hex: "#E9C46A"))
            }

            Text(L("Works on the same Wi-Fi or over Tailscale. macOS may ask once to allow incoming connections."))
                .font(.system(size: 11)).foregroundStyle(Color.symDim)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(L("Stop Sharing"), role: .destructive) { c.stopShare() }
            }
        }
        .padding(16)
        .frame(width: 420)
        .foregroundStyle(Color.symText)
    }

    func section(_ title: String, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .semibold))
            Text(note).font(.system(size: 11)).foregroundStyle(Color.symDim).fixedSize(horizontal: false, vertical: true)
        }
    }

    func linkRow(_ link: String) -> some View {
        HStack(spacing: 8) {
            Text(link)
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1).truncationMode(.middle)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L("Copy")) { c.copyShareLink(link) }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.symText.opacity(0.05)))
    }
}
