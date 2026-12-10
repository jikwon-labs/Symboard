import AppKit
import SwiftUI
import SymboardCore

/// SwiftUI 본문이 보는 노드 사본. 편집은 save 로 모델에 되돌린다.
@MainActor
final class NodeBox: ObservableObject {
    @Published var node: BoardNode
    /// 노드를 고치는 중(두 번 누름). 이때만 글 칸이 TextEditor 가 된다(BoardText).
    @Published var editing = false
    let save: (BoardNode) -> Void

    init(node: BoardNode, save: @escaping (BoardNode) -> Void) {
        self.node = node
        self.save = save
    }

    func update(_ body: (inout BoardNode) -> Void) {
        var n = node
        body(&n)
        node = n
        save(n)
    }
}

/// SwiftUI 뷰를 노드 본문으로 붙인다.
final class HostedContent: NodeContent {
    let box: NodeBox
    let host: NSView
    var view: NSView { host }
    private let extraMenu: (NodeBox) -> [NSMenuItem]

    init<V: View>(node: BoardNode, model: AppModel, menu: @escaping (NodeBox) -> [NSMenuItem] = { _ in [] },
                  @ViewBuilder make: (NodeBox) -> V) {
        let id = node.id
        box = NodeBox(node: node) { [weak model] n in
            model?.mutateNode(id) { cur in
                // 위치·크기는 NodeView 가 관리하므로 본문 편집으로 덮어쓰지 않는다.
                let frame = cur.frame
                cur = n
                cur.frame = frame
            }
        }
        extraMenu = menu
        host = CanvasHostingView(rootView: make(box).localized().environment(\.locale, Locale(identifier: "en_US")))
    }

    func sync(node: BoardNode) {
        var n = node
        n.frame = box.node.frame
        if n != box.node { box.node = node }
    }

    func menuItems() -> [NSMenuItem] { extraMenu(box) }
}

// MARK: 스티키·텍스트

/// 스티키: 헤더 없는 종이. 줄무늬·접힌 모서리·그림자, 손글씨.
struct StickyView: View {
    @ObservedObject var box: NodeBox

    var paper: Color { Color(hex: box.node.colorHex ?? "#C9A227") }
    /// 메모 바탕 밝기에 따라 글자색(10차). 밝은 노랑·분홍 등에서 흰 글자가 읽히지 않았다.
    var ink: Color {
        let c = NSColor(hex: box.node.colorHex ?? "#C9A227").usingColorSpace(.sRGB) ?? .gray
        let lum = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
        return lum > 0.7 ? Color(hex: "#2A2117") : Color(hex: "#FFF8EC")
    }

    var body: some View {
        GeometryReader { geo in
            let fold: CGFloat = 22
            ZStack(alignment: .topLeading) {
                PaperShape(fold: fold)
                    .fill(LinearGradient(colors: [paper.opacity(0.92), paper], startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.45), radius: 6, x: 0, y: 4)
                // 줄무늬
                Path { p in
                    var y: CGFloat = 34
                    while y < geo.size.height - 8 {
                        p.move(to: CGPoint(x: 10, y: y)); p.addLine(to: CGPoint(x: geo.size.width - 14, y: y))
                        y += 24
                    }
                }
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
                .clipShape(PaperShape(fold: fold))
                // 접힌 모서리
                Path { p in
                    let w = geo.size.width - 6, h = geo.size.height - 8
                    p.move(to: CGPoint(x: w - fold, y: h)); p.addLine(to: CGPoint(x: w - fold, y: h - fold)); p.addLine(to: CGPoint(x: w, y: h - fold)); p.closeSubpath()
                }
                .fill(Color.black.opacity(0.28))
                BoardText(box: box, font: Font(Theme.handwriting(size: 17)), color: ink, lineSpacing: 4)
                    .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, fold)
                    .frame(width: geo.size.width - 6, height: geo.size.height - 8)
            }
            .padding(.leading, 0).padding(.top, 0)
        }
    }
}

/// 오른쪽 아래가 접힌 종이 모양. 그림자 자리를 남기려고 오른쪽·아래를 조금 줄인다.
struct PaperShape: Shape {
    var fold: CGFloat
    func path(in r: CGRect) -> Path {
        let w = r.width - 6, h = r.height - 8
        var p = Path()
        p.move(to: CGPoint(x: 4, y: 0))
        p.addLine(to: CGPoint(x: w - 4, y: 0))
        p.addQuadCurve(to: CGPoint(x: w, y: 4), control: CGPoint(x: w, y: 0))
        p.addLine(to: CGPoint(x: w, y: h - fold))
        p.addLine(to: CGPoint(x: w - fold, y: h))
        p.addLine(to: CGPoint(x: 4, y: h))
        p.addQuadCurve(to: CGPoint(x: 0, y: h - 4), control: CGPoint(x: 0, y: h))
        p.addLine(to: CGPoint(x: 0, y: 4))
        p.addQuadCurve(to: CGPoint(x: 4, y: 0), control: CGPoint(x: 0, y: 0))
        return p
    }
}

/// 캔버스 위 큰 글자. 바탕 없이 글자만 보인다.
struct TitleTextView: View {
    @ObservedObject var box: NodeBox

    var style: NodeStyle { box.node.style ?? NodeStyle() }

    var body: some View {
        BoardText(box: box, font: Font(TextStyleFonts.font(style)),
                  color: Color(nsColor: Theme.ink(style.textColorHex) ?? Theme.text), alignment: TextStyleFonts.alignment(style))
            .opacity(style.opacity ?? 1)
            .overlay(alignment: .topLeading) {
                if (box.node.text ?? "").isEmpty {
                    Text(L("Type something")).font(Font(TextStyleFonts.font(style))).foregroundStyle(Color.symDim.opacity(0.5))
                        .padding(.leading, 5).allowsHitTesting(false)
                }
            }
            .background(Color.clear)
    }
}

/// 보드 위 스티키·글·도형의 글 칸.
///
/// 고치는 동안(box.editing)만 TextEditor 를 띄우고, 평소에는 같은 자리·글꼴의 Text 로 그린다.
/// TextEditor 는 안에 NSTextView 를 두는데, 캔버스 배율에서 이 글 상자가 자기 크기를 바꾸면 SwiftUI 가 다시 배치하고,
/// 그러면 글 상자가 또 크기를 바꾸는 일이 프레임마다 돌았다. 노드 23개를 한꺼번에 지울 때 이 반복이 창의 한도를 넘어
/// 앱이 멈췄다(_postWindowNeedsUpdateConstraints). 보드에 떠 있는 글 상자를 고치는 하나로 줄인다(성능 점검 6차).
struct BoardText: View {
    @ObservedObject var box: NodeBox
    var font: Font
    var color: Color
    var alignment: TextAlignment = .leading
    var lineSpacing: CGFloat = 0

    /// Text 를 TextEditor 와 같은 자리에 놓는다. NSTextView 는 줄 양옆에 5pt(lineFragmentPadding)를 둔다.
    private var frameAlignment: Alignment {
        switch alignment {
        case .center: return .top
        case .trailing: return .topTrailing
        default: return .topLeading
        }
    }

    private var label: some View {
        Text(verbatim: box.node.text ?? "")
            .font(font)
            .multilineTextAlignment(alignment)
            .lineSpacing(lineSpacing)
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        if box.editing {
            TextEditor(text: Binding(get: { box.node.text ?? "" }, set: { v in box.update { $0.text = v } }))
                .font(font)
                .multilineTextAlignment(alignment)
                .lineSpacing(lineSpacing)
                .scrollContentBackground(.hidden)
                .scrollIndicators(.never)
                .foregroundStyle(color)
        } else {
            // 칸에 들어가면 그대로, 넘치면 칸 안에서 스크롤한다(안쪽 스크롤은 넘칠 때만 생기므로 짧은 글 위 스크롤은 보드를 옮긴다).
            // 예전에는 frame(maxHeight: .infinity) 가 넘친 글 높이만큼 커져, 바깥 칸이 가운데 정렬로 위아래를 함께 잘랐다.
            ViewThatFits(in: .vertical) {
                label
                ScrollView(.vertical) {
                    label.frame(maxWidth: .infinity, alignment: frameAlignment)
                }
                .scrollIndicators(.automatic)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: frameAlignment)
            .clipped()
        }
    }
}

enum TextStyleFonts {
    static let sizes: [(String, Double)] = [("S", 20), ("M", 28), ("L", 44), ("XL", 64)]
    static let fonts: [(String, String)] = [("hand", "Hand"), ("sans", "Sans"), ("serif", "Serif"), ("mono", "Mono")]

    static func font(_ s: NodeStyle) -> NSFont {
        let size = CGFloat(s.fontSize ?? 28)
        switch s.font ?? "hand" {
        case "sans": return .systemFont(ofSize: size, weight: .medium)
        case "serif": return NSFont(name: "NewYork-Regular", size: size) ?? NSFont(name: "Georgia", size: size) ?? .systemFont(ofSize: size)
        case "mono": return .monospacedSystemFont(ofSize: size, weight: .regular)
        default: return Theme.handwriting(size: size)
        }
    }

    static func alignment(_ s: NodeStyle) -> TextAlignment {
        switch s.align { case "center": return .center; case "right": return .trailing; default: return .leading }
    }
}

enum StickyColors {
    static let all: [(String, String)] = [("Yellow", "#FFD60A"), ("Pink", "#FF9FC6"), ("Green", "#9BE59B"), ("Blue", "#9CCBFF"), ("Purple", "#C9B3FF")]

    @MainActor
    static func menu(_ box: NodeBox) -> [NSMenuItem] {
        let item = NSMenuItem(title: L("Color"), action: nil, keyEquivalent: "")
        let sub = NSMenu()
        for (name, hex) in all { sub.addItem(ClosureMenuItem(title: L(name)) { box.update { $0.colorHex = hex } }) }
        item.submenu = sub
        return [item]
    }
}

// MARK: 체크리스트

struct ChecklistView: View {
    @ObservedObject var box: NodeBox
    @State private var draft = ""
    @State private var adding = false
    @FocusState private var focused: Bool

    var items: [ChecklistItem] { box.node.checklist ?? [] }

    var body: some View {
        let done = items.filter(\.done).count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Color.symBorder, lineWidth: 3)
                    Circle().trim(from: 0, to: items.isEmpty ? 0 : CGFloat(done) / CGFloat(items.count))
                        .stroke(Color.symAccent, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text("\(items.count - done)").font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(Color.symText)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(items.isEmpty ? L("No objectives") : L("%d of %d done", done, items.count)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.symText)
                    Text(items.isEmpty ? L("Add one to begin") : (done == items.count ? L("All clear") : L("%d left", items.count - done))).font(.system(size: 11)).foregroundStyle(Color.symDim)
                }
            }
            .padding(12)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if items.isEmpty {
                        ForEach([0.55, 0.4, 0.3], id: \.self) { w in
                            HStack(spacing: 10) {
                                Circle().stroke(Color.symBorder).frame(width: 14, height: 14)
                                RoundedRectangle(cornerRadius: 3).fill(Color.symBorder.opacity(0.7)).frame(width: 200 * w, height: 6)
                            }
                            .padding(.vertical, 8).padding(.horizontal, 12)
                        }
                        .opacity(0.6)
                    }
                    ForEach(items) { item in
                        HStack(spacing: 10) {
                            Button {
                                box.update { n in
                                    if let i = n.checklist?.firstIndex(where: { $0.id == item.id }) { n.checklist?[i].done.toggle() }
                                }
                            } label: {
                                Image(systemName: item.done ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(item.done ? Color.symAccent : Color.symDim)
                            }
                            .buttonStyle(.plainHit).tip(L(item.done ? "Mark not done" : "Mark done"))
                            Text(item.text).strikethrough(item.done).foregroundStyle(item.done ? Color.symDim : Color.symText)
                            Spacer()
                            Button {
                                box.update { $0.checklist?.removeAll { $0.id == item.id } }
                            } label: { Image(systemName: "xmark").font(.system(size: 9)) }.tip(L("Delete objective"))
                                .buttonStyle(.plainHit).foregroundStyle(Color.symDim)
                        }
                        .font(.system(size: 13))
                        .padding(.vertical, 6).padding(.horizontal, 12)
                    }
                }
            }
            if adding {
                TextField("", text: $draft, prompt: Text(L("New objective")).foregroundColor(Color.symDim))
                    .textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Color.symText)
                    .focused($focused)
                    .padding(10).background(RoundedRectangle(cornerRadius: 9).fill(Color.symRaised))
                    .padding(8)
                    .onSubmit {
                        let t = draft.trimmingCharacters(in: .whitespaces)
                        if !t.isEmpty { box.update { $0.checklist = ($0.checklist ?? []) + [ChecklistItem(text: t)] } }
                        draft = ""
                        if t.isEmpty { adding = false }
                    }
            } else {
                // 입력칸은 adding 이 켜진 다음 그림에 생긴다. 같은 순간에 초점을 주면 받을 칸이 없어 초점이 가지 않았다.
                Button { adding = true; DispatchQueue.main.async { focused = true } } label: {
                    Label(L("Add an objective"), systemImage: "plus").font(.system(size: 12)).foregroundStyle(Color.symText.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10).background(RoundedRectangle(cornerRadius: 9).fill(Color.symRaised))
                }
                .buttonStyle(.plainHit).axName("Add an objective").padding(8)
            }
        }
        .background(Color.symSurface)
        .keepsInput($draft, "checklist.draft.\(box.node.id)")
        .keepsInput($adding, "checklist.adding.\(box.node.id)")
    }
}

// MARK: 칸반

struct KanbanView: View {
    @ObservedObject var box: NodeBox
    /// 카드 모달: (열 id, 고치는 카드 id 또는 nil)
    /// 열린 카드 창(열, 카드. 새 카드면 카드 nil). 보드가 칸반을 다시 그려도 창과 쓰던 글이 남게 keepsInput 으로 둔다.
    struct EditorTarget: Equatable { var column: UUID; var card: UUID? }
    @State private var editor: EditorTarget?
    @State private var dropTarget: UUID?
    /// 끄는 중인 카드와 커서 자리(칸반 좌표). 시스템 끌어 놓기 대신 보통 마우스 끌기로 옮긴다
    /// (시스템 끌어 놓기는 실제 커서만 따라가서 확대된 캔버스·자동 입력에서 놓이지 않았다).
    @State private var drag: (id: UUID, location: CGPoint)?
    @State private var colFrames: [UUID: CGRect] = [:]
    @State private var cardFrames: [UUID: CGRect] = [:]

    var columns: [KanbanColumn] { box.node.kanban ?? [] }

    static func columnColor(_ i: Int, _ title: String) -> Color {
        switch title.lowercased() {
        case "backlog": return .symDim
        case "to do", "todo": return Color(hex: "#56A8F5")
        case "in progress", "doing": return Color(hex: "#E9C46A")
        case "done": return Color(hex: "#6FCF97")
        default: return [Color(hex: "#B48CF2"), Color(hex: "#F28AB2"), Color(hex: "#56C2C9")][i % 3]
        }
    }

    var body: some View {
        ZStack {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(Array(columns.enumerated()), id: \.element.id) { ci, col in
                        column(ci, col)
                    }
                    Button { addColumn() } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "plus").font(.system(size: 14))
                            Text(L("Column")).font(.system(size: 11))
                        }
                        .foregroundStyle(Color.symDim)
                        .frame(width: 90, height: 90)
                    }
                    .buttonStyle(.plainHit).tip(L("Add column"))
                }
                .padding(10)
            }
            if let target = editor {
                let colID = target.column, cardID = target.card
                Color.black.opacity(0.35).onTapGesture { editor = nil }
                CardEditor(card: cardID.flatMap { id in columns.flatMap(\.allCards).first { $0.id == id } }, draftKey: "kanban.card.\(box.node.id)") { card in
                    save(card, in: colID)
                    editor = nil
                } cancel: { editor = nil } delete: {
                    // 옛 꼴(cards 만 있는) 열도 items 로 옮긴 뒤 지운다. 예전에는 items 가 없으면 지우기가 아무 일도 안 했다.
                    if let id = cardID { box.update { n in
                        guard var cols = n.kanban else { return }
                        for i in cols.indices {
                            if cols[i].items == nil { cols[i].items = cols[i].allCards; cols[i].cards = [] }
                            cols[i].items?.removeAll { $0.id == id }
                        }
                        n.kanban = cols
                    } }
                    editor = nil
                }
            }
        }
        .overlay {
            if let d = drag, let card = columns.flatMap(\.allCards).first(where: { $0.id == d.id }) {
                CardView(card: card) {}
                    .frame(width: 176)
                    .shadow(color: .black.opacity(0.5), radius: 10, y: 4)
                    .position(d.location)
                    .allowsHitTesting(false)
            }
        }
        .coordinateSpace(name: "kanban")
        .onPreferenceChange(KanbanFrames.Columns.self) { colFrames = $0 }
        .onPreferenceChange(KanbanFrames.Cards.self) { cardFrames = $0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.symSurface)
        .onReceive(NotificationCenter.default.publisher(for: .openCardEditor)) { note in
            guard note.object as? UUID == box.node.id, let i = note.userInfo?["column"] as? Int, i < columns.count else { return }
            editor = EditorTarget(column: columns[i].id, card: nil)
        }
        .keepsInput($editor, "kanban.editor.\(box.node.id)")
    }

    func column(_ ci: Int, _ col: KanbanColumn) -> some View {
        let cards = col.allCards
        let color = Self.columnColor(ci, col.title)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(col.displayTitle.uppercased()).font(.system(size: 11, weight: .bold)).tracking(0.6).foregroundStyle(Color.symText)
                Text("\(cards.count)").font(.system(size: 11, design: .monospaced)).foregroundStyle(Color.symDim)
                Spacer()
                Menu {
                    Button(L("Rename...")) {
                        if let t = Prompt.text(title: "Rename column", value: col.displayTitle), !t.isEmpty, t != col.displayTitle { box.update { n in if let i = n.kanban?.firstIndex(where: { $0.id == col.id }) { n.kanban?[i].title = t } } }
                    }
                    Button(L("Delete column"), role: .destructive) { box.update { n in n.kanban?.removeAll { $0.id == col.id } } }
                } label: { Image(systemName: "ellipsis") }.tip(L("Column actions"))
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 20).foregroundStyle(Color.symDim)
            }
            ScrollView {
                VStack(spacing: 6) {
                    if cards.isEmpty {
                        VStack(spacing: 4) {
                            Image(systemName: "tray").font(.system(size: 16))
                            Text(L("No cards")).font(.system(size: 11))
                        }
                        .foregroundStyle(Color.symDim.opacity(0.7))
                        .frame(maxWidth: .infinity).padding(.vertical, 18)
                    }
                    ForEach(cards) { card in
                        CardView(card: card) {
                            box.update { n in
                                guard var cols = n.kanban else { return }
                                // 예전에는 옮기기(at: nil)로 1차 카드를 바꾼 뒤 토글해, 카드가 열 맨 아래로 내려갔다.
                                Board.toggleDone(card: card.id, in: &cols)
                                n.kanban = cols
                            }
                        }
                        .background(GeometryReader { g in
                            Color.clear.preference(key: KanbanFrames.Cards.self, value: [card.id: g.frame(in: .named("kanban"))])
                        })
                        .opacity(drag?.id == card.id ? 0.3 : 1)
                        .onTapGesture { editor = EditorTarget(column: col.id, card: card.id) }
                        .gesture(DragGesture(minimumDistance: 4, coordinateSpace: .named("kanban"))
                            .onChanged { v in
                                drag = (card.id, v.location)
                                dropTarget = target(card.id, at: v.location)?.column
                            }
                            .onEnded { v in finishDrag(card.id, at: v.location) })
                    }
                }
            }
            Button { editor = EditorTarget(column: col.id, card: nil) } label: {
                Label(L("Add card"), systemImage: "plus").font(.system(size: 12)).foregroundStyle(Color.symDim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.symText.opacity(0.03)))
            }
            .buttonStyle(.plainHit).axName("Add card to \(col.title)")
        }
        .padding(10)
        .frame(width: 200)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.symRaised.opacity(dropTarget == col.id ? 1 : 0.6)))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(dropTarget == col.id ? Color.symAccent.opacity(0.6) : Color.symBorder))
        .background(GeometryReader { g in
            Color.clear.preference(key: KanbanFrames.Columns.self, value: [col.id: g.frame(in: .named("kanban"))])
        })
    }

    /// 커서 자리에 놓으면 들어갈 열과 위치. 끄는 카드 자신은 순서 계산에서 뺀다.
    func target(_ id: UUID, at p: CGPoint) -> (column: UUID, index: Int?)? {
        let cols = columns.compactMap { c in colFrames[c.id].map { f in (id: c.id, frame: Rect(x: f.minX, y: f.minY, w: f.width, h: f.height)) } }
        var cards: [UUID: [(id: UUID, minY: Double, maxY: Double)]] = [:]
        for c in columns {
            cards[c.id] = c.allCards.filter { $0.id != id }.compactMap { k in cardFrames[k.id].map { (k.id, Double($0.minY), Double($0.maxY)) } }
        }
        return Board.dropTarget(x: p.x, y: p.y, columns: cols, cards: cards)
    }

    func finishDrag(_ id: UUID, at p: CGPoint) {
        defer { drag = nil; dropTarget = nil }
        guard let t = target(id, at: p) else { return }
        box.update { n in
            guard var cols = n.kanban else { return }
            // index 는 "자신을 뺀 목록" 기준이고 Board.move 도 같은 기준이다.
            Board.move(card: id, to: t.column, at: t.index, in: &cols)
            n.kanban = cols
        }
    }

    func addColumn() {
        if let t = Prompt.text(title: "New column", value: L("Review")), !t.isEmpty {
            let title = t == L("Review") ? "Review" : t   // 기본값 그대로면 영어로 저장(12차)
            box.update { $0.kanban = ($0.kanban ?? []) + [KanbanColumn(title: title, items: [])] }
        }
    }

    func save(_ card: KanbanCard, in col: UUID) {
        box.update { n in
            guard var cols = n.kanban else { return }
            for i in cols.indices where cols[i].items == nil { cols[i].items = cols[i].allCards; cols[i].cards = [] }
            if let ci = cols.firstIndex(where: { $0.items!.contains { $0.id == card.id } }),
               let j = cols[ci].items!.firstIndex(where: { $0.id == card.id }) {
                cols[ci].items![j] = card
            } else if let ci = cols.firstIndex(where: { $0.id == col }) {
                cols[ci].items!.append(card)
            }
            n.kanban = cols
        }
    }
}

extension Notification.Name {
    /// 디버그 통로가 칸반 카드 모달을 열 때. object 는 노드 id.
    static let openCardEditor = Notification.Name("symboard.openCardEditor")
}

enum Priority {
    static func color(_ p: String?) -> Color {
        switch p { case "high": return Color(hex: "#E8564A"); case "med": return Color(hex: "#E9C46A"); case "low": return Color(hex: "#6FCF97"); default: return .symDim }
    }
    static func label(_ p: String?) -> String {
        switch p { case "high": return "High"; case "med": return "Med"; case "low": return "Low"; default: return "None" }
    }
}

struct CardView: View {
    var card: KanbanCard
    var toggle: () -> Void

    var dueText: String? {
        guard let d = card.due else { return nil }
        let cal = Calendar.current
        if cal.isDateInToday(d) { return L("Today") }
        if cal.isDateInTomorrow(d) { return L("Tomorrow") }
        let f = DateFormatter(); f.locale = Locale(identifier: L10n.current == .ko ? "ko_KR" : "en_US"); f.setLocalizedDateFormatFromTemplate("MMM d")
        return f.string(from: d)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Button(action: toggle) {
                Image(systemName: card.done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(card.done ? Color(hex: "#6FCF97") : Color.symDim)
            }
            .buttonStyle(.plainHit).tip(L(card.done ? "Mark not done" : "Mark done"))
            VStack(alignment: .leading, spacing: 6) {
                Text(card.title).font(.system(size: 12, weight: .medium)).foregroundStyle(card.done ? Color.symDim : Color.symText)
                    .strikethrough(card.done).fixedSize(horizontal: false, vertical: true)
                if dueText != nil || card.priority != nil {
                    HStack(spacing: 4) {
                        if let d = dueText {
                            Label(d, systemImage: "calendar").font(.system(size: 10))
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Capsule().fill(Color.symAccent.opacity(0.12))).foregroundStyle(Color.symAccent)
                        }
                        if card.priority != nil {
                            HStack(spacing: 3) { Circle().fill(Priority.color(card.priority)).frame(width: 5, height: 5); Text(L(Priority.label(card.priority))) }
                                .font(.system(size: 10))
                                .padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Capsule().fill(Priority.color(card.priority).opacity(0.12))).foregroundStyle(Priority.color(card.priority))
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(8)
        .padding(.leading, 3)
        .background(RoundedRectangle(cornerRadius: 9).fill(Color.symSurface))
        .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 2).fill(Priority.color(card.priority).opacity(card.priority == nil ? 0.3 : 0.9)).frame(width: 3).padding(.vertical, 6) }
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Color.symBorder))
        .contentShape(Rectangle())
    }
}

/// 카드 추가·고치기 모달.
struct CardEditor: View {
    @State private var title: String
    @State private var notes: String
    @State private var due: Date?
    @State private var priority: String?
    let editing: KanbanCard?
    var save: (KanbanCard) -> Void
    var cancel: () -> Void
    var delete: () -> Void

    /// 쓰던 제목·메모를 보드 다시 그리기 너머로 남기는 열쇠(카드 창이 다시 만들어져도 이어 쓴다). 저장·닫기 때 지운다.
    let draftKey: String?

    init(card: KanbanCard?, draftKey: String? = nil, save: @escaping (KanbanCard) -> Void, cancel: @escaping () -> Void, delete: @escaping () -> Void) {
        editing = card
        self.draftKey = draftKey.map { "\($0).\(card?.id.uuidString ?? "new")" }
        let kept = self.draftKey.flatMap { KeptInput.values[$0] as? [String] }
        _title = State(initialValue: kept?.first ?? card?.title ?? "")
        _notes = State(initialValue: kept?.last ?? card?.notes ?? "")
        _due = State(initialValue: card?.due)
        _priority = State(initialValue: card?.priority)
        let key = self.draftKey
        let forget = { if let key { KeptInput.values[key] = nil } }
        self.save = { forget(); save($0) }
        self.cancel = { forget(); cancel() }
        self.delete = { forget(); delete() }
    }

    private func keepDraft() {
        guard let draftKey else { return }
        KeptInput.values[draftKey] = [title, notes]
    }

    /// Enter·저장 단추. 제목이 비면 저장하지 않는다.
    func submit() {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        var c = editing ?? KanbanCard(title: "")
        c.title = t
        c.notes = notes; c.due = due; c.priority = priority
        save(c)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L(editing == nil ? "NEW CARD" : "EDIT CARD")).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(1.4).foregroundStyle(Color.symDim)
                Spacer()
                Button(action: cancel) { Image(systemName: "xmark").font(.system(size: 10, weight: .bold)) }.buttonStyle(.plainHit).foregroundStyle(Color.symDim).tip(L("Close"))
            }
            HStack(spacing: 8) {
                Circle().fill(Priority.color(priority)).frame(width: 7, height: 7)
                TextField("", text: $title, prompt: Text(L("Card title")).foregroundColor(Color.symDim))
                    .textFieldStyle(.plain).font(.system(size: 14, weight: .medium)).foregroundStyle(Color.symText)
                    .autoFocus()
                    .onSubmit(submit)
                    .onChange(of: title) { _, _ in keepDraft() }
            }
            .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.symRaised))
            TextField("", text: $notes, prompt: Text(L("Notes (optional)")).foregroundColor(Color.symDim), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(Color.symText).lineLimit(2...4)
                .onChange(of: notes) { _, _ in keepDraft() }
                .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Color.symRaised))
            // 원본처럼 날짜를 고르기 전에는 빠른 칩, 고른 뒤에는 그 자리가 고칠 수 있는 날짜 칸과 지우기 단추가 된다.
            HStack(spacing: 6) {
                Image(systemName: "calendar").foregroundStyle(Color.symDim)
                if let d = due {
                    DatePicker("", selection: Binding(get: { d }, set: { due = Calendar.current.startOfDay(for: $0) }), displayedComponents: .date)
                        .labelsHidden().datePickerStyle(.field).font(.system(size: 13)).axName("Due date")
                    Spacer()
                    Button { due = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plainHit).foregroundStyle(Color.symDim).tip(L("Clear due date"))
                } else {
                    ForEach([("Today", 0), ("Tomorrow", 1), ("Next week", 7)], id: \.1) { item in
                        // 날짜로 더한다. 초(86400)로 더하면 서머타임이 바뀌는 날 자정 근처에서 하루 밀렸다.
                        let today = Calendar.current.startOfDay(for: Date())
                        let d = Calendar.current.date(byAdding: .day, value: item.1, to: today) ?? today
                        Button(L(item.0)) { due = d }.buttonStyle(ChipStyle(on: false)).axName("Due \(item.0)")
                    }
                    Spacer()
                }
            }
            .padding(8).background(RoundedRectangle(cornerRadius: 10).stroke(Color.symBorder))
            HStack(spacing: 6) {
                ForEach([nil, "low", "med", "high"] as [String?], id: \.self) { p in
                    Button { priority = p } label: {
                        HStack(spacing: 4) {
                            if p != nil { Circle().fill(Priority.color(p)).frame(width: 6, height: 6) }
                            Text(L(Priority.label(p)))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ChipStyle(on: priority == p)).axName("Priority \(Priority.label(p))")
                }
            }
            HStack {
                if editing != nil {
                    Button(action: delete) { Image(systemName: "trash") }.buttonStyle(.plainHit).foregroundStyle(Color.symAccent).tip(L("Delete card"))
                }
                Spacer()
                Button(L("Cancel"), action: cancel).buttonStyle(.plainHit).foregroundStyle(Color.symDim).axName("Cancel")
                Button(L(editing == nil ? "Add card" : "Save"), action: submit)
                .buttonStyle(PillButtonStyle(prominent: true)).axName(editing == nil ? "Add card" : "Save")
                .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
        .onExitCommand(perform: cancel)
        .frame(width: 340)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.symSurface))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.symBorder))
        .shadow(color: .black.opacity(0.5), radius: 20, y: 6)
    }
}


/// 칸반 끌기에 쓰는 열·카드 자리(칸반 좌표).
enum KanbanFrames {
    struct Columns: PreferenceKey {
        static let defaultValue: [UUID: CGRect] = [:]
        static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue()) { $1 } }
    }
    struct Cards: PreferenceKey {
        static let defaultValue: [UUID: CGRect] = [:]
        static func reduce(value: inout [UUID: CGRect], nextValue: () -> [UUID: CGRect]) { value.merge(nextValue()) { $1 } }
    }
}
