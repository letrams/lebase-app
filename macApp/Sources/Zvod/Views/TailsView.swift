import SwiftUI
import ZvodCore

/// Фільтри вкладки «Хвости» і форма нової задачі. ObservableObject, бо `@State` у CLT не компілюється.
/// Сортування всередині секції (MAIN-02e, меню «↓ Дедлайн ▾»). `file` — як у файлі, секції — по сферах.
enum TailsSort: String, CaseIterable, Identifiable {
    case deadline, date, dateOld, file, commented, agent
    var id: String { rawValue }
    var title: String {
        switch self {
        case .deadline: return "Дедлайн"
        case .date: return "Додано — нові зверху"
        case .dateOld: return "Додано — старі зверху"
        case .file: return "Сфера"
        case .commented: return "Спершу з коментарем"
        case .agent: return "Порада агента"
        }
    }
}

/// Щойно перенесена задача (MAIN-02c): тост «Перенесено в … · Скасувати ⌘Z», підсвітка рядка, пропозиція правила Збору.
/// `before`/`after` — tasks.md до і після: скасування повертає файл як був, якщо його ніхто не змінив.
struct TailsMove: Equatable {
    let text: String
    let from: ProjectCode?
    let to: ProjectCode
    let before: String
    let after: String
    let threadId: String?
    let oldThreadProject: String?
    /// Джерело задачі зі Збору — «Запамʼятати для Збору: нове з <джерело> класти в <сфера>?»; nil — не питати.
    var ruleSource: String?
}

/// Масовий перенос (MAIN-02c, «N вибрано · Перенести в…»): для «Скасувати» — файл до і після і звідки кожна.
struct TailsBulkMove: Equatable {
    struct Item: Equatable { let text: String; let from: ProjectCode?; let threadId: String?; let oldThreadProject: String? }
    let id = UUID()
    let items: [Item]
    let to: ProjectCode
    let before: String
    let after: String
}

/// Що перетягують на заголовок сфери: рядок задачі з цим префіксом (чужий текст не приймаємо).
enum TailsDrag {
    static let prefix = "lebase-task\n"
    static func payload(_ item: TaskItem) -> String { prefix + item.rawLine }
    static func rawLine(_ s: String) -> String? { s.hasPrefix(prefix) ? String(s.dropFirst(prefix.count)) : nil }
}

/// Група рядків у «Хвостах»: секція tasks.md або «Порада агента» (`ranked` — номери і пояснення «чому тут»).
struct TailsGroup {
    let title: String
    let items: [TaskItem]
    var why: [String: String] = [:]
    var ranked = false
    /// MAIN-02h «✦ Можу» для рядків «Зараз».
    var can: [String: [TailsAssist]] = [:]
    /// Секція «Зараз» — свій заголовок з «чому ці?».
    var now: [TailsNow.Pick] = []
    /// MAIN-40: сортування «порада агента» — нові, яких порада ще не бачила (мітка «нова»).
    var fresh: Set<String> = []
}

@MainActor
final class TailsState: ObservableObject {
    @Published var sort: TailsSort = TailsSort(rawValue: UserDefaults.standard.string(forKey: "tailsSort") ?? "") ?? .file {
        didSet { UserDefaults.standard.set(sort.rawValue, forKey: "tailsSort") }
    }
    @Published var deadline = false
    @Published var ai = false
    @Published var commented = false
    @Published var notMine = false
    /// Лише хвости, де агент у треді чекає відповіді.
    @Published var asks = false
    /// «чекаю» — у тексті є «чекає: хто» (`WaitingDetector`).
    @Published var waiting = false
    /// Хвости без руху понад 30 днів — зі смужки «Показати» (`TaskItem.isStale`).
    @Published var stale = false
    @Published var showClosed = false
    @Published var search = ""
    @Published var newText = ""
    @Published var newProject: ProjectCode = .preferred

    /// Тост переносу; без правила для Збору зникає сам за 6 с (MAIN-02f), з правилом — за 14.
    @Published var moved: TailsMove?
    /// Тост масового переносу «3 задачі → Блог» (MAIN-02f), 6 с.
    @Published var bulkMoved: TailsBulkMove?
    /// «перенесено з «<сфера>»» під рядком — до перезапуску аппки (текст задачі → звідки).
    @Published var movedFrom: [String: ProjectCode] = [:]
    /// Вибрані рядки (⌘-клік / Shift-клік, Esc — зняти) — смуга «N вибрано · Перенести в… · Закрити · Агенту».
    @Published var selection = TaskSelection()
    /// Поповер «Перенести в…» на смузі вибору (клавіша `M`).
    @Published var picking = false
    /// Рядок під курсором — `M` без вибору переносить його; «✦ Можу» поза «Зараз» (MAIN-02h) — на наведенні.
    @Published var hovered: String?
    /// Заголовок сфери, над яким тягнуть задачу.
    @Published var dropTarget: String?
    /// Порядок рядків на екрані — для Shift-діапазону.
    var order: [String] = []
    /// Джерела, про правило для яких уже питали в цій сесії.
    var ruleAsked: Set<String> = []
    private var movedWork: DispatchWorkItem?

    func show(_ m: TailsBulkMove) {
        moved = nil
        bulkMoved = m
        movedWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.bulkMoved == m else { return }
            self.bulkMoved = nil
        }
        movedWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }

    func show(_ m: TailsMove) {
        bulkMoved = nil
        moved = m
        if let f = m.from { movedFrom[m.text] = f }
        movedWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.moved == m || self.moved?.text == m.text else { return }
            if let src = self.moved?.ruleSource { self.ruleAsked.insert(src) }
            self.moved = nil
        }
        movedWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (m.ruleSource == nil ? 6 : 14), execute: w)
    }

    var hasFilter: Bool { deadline || ai || commented || asks || waiting || stale || !search.trimmed.isEmpty }

    func resetFilters() {
        deadline = false; ai = false; commented = false; asks = false; waiting = false; stale = false; notMine = false; search = ""
    }
}

/// Клавіші «Хвостів» поза полями вводу: `M` — перенести вибрані (або рядок під курсором), Esc — зняти вибір.
@MainActor
final class TailsKeys: ObservableObject {
    private var monitor: Any?

    func start(_ model: AppModel, _ tails: TailsState) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak model, weak tails] e in
            guard let model, let tails, model.tab == .tails, e.window?.frameAutosaveName == "ZvodMain" else { return e }
            let mods = e.modifierFlags.intersection([.command, .option, .control, .shift])
            guard mods.isEmpty else { return e }
            switch e.keyCode {
            case 46: // M (будь-яка розкладка)
                // У полі вводу — це літера; виняток — порожнє поле, коли вже щось вибрано (фокус міг лишитись у полі).
                if let tv = e.window?.firstResponder as? NSTextView, !(tv.string.isEmpty && !tails.selection.isEmpty) { return e }
                if tails.selection.isEmpty, let h = tails.hovered { tails.selection.click(h, .toggle, order: tails.order) }
                guard !tails.selection.isEmpty else { return e }
                DispatchQueue.main.async { tails.picking = true }
                return nil
            case 53: // Esc
                guard !tails.selection.isEmpty, !tails.picking else { return e }
                tails.selection.clear()
                return nil
            default:
                return e
            }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

private struct TailsListNarrowKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// MAIN-02g: список «Хвостів» поруч із тредом вужчий за 560 pt — бейджі рядка під текстом, щоб текст не ламався.
    var tailsListNarrow: Bool {
        get { self[TailsListNarrowKey.self] }
        set { self[TailsListNarrowKey.self] = newValue }
    }
}

struct TailsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var panel = ThreadPanelWidth.shared
    @ObservedObject var tails: TailsState
    @StateObject private var keys = TailsKeys()

    var body: some View {
        GeometryReader { geo in
        HStack(spacing: 0) {
            ScrollViewReader { proxy in
            ScrollView {
                // Продуктивність (20.11): у справжній базі 150+ рядків — будуємо лише видимі (LazyVStack тут і в `sections`).
                LazyVStack(alignment: .leading, spacing: 14) {
                    header
                    filterChips
                    newTaskForm
                    if !tails.selection.isEmpty { selectionBar }
                    sections
                    closed
                }
                // MAIN-02g: поруч із тредом список щільніший — 18 / 14, як на макеті.
                .padding(model.openThreadItem == nil ? EdgeInsets(top: 22, leading: 22, bottom: 28, trailing: 22)
                                                     : EdgeInsets(top: 18, leading: 14, bottom: 28, trailing: 14))
            }
            // ST-21: рядок під курсором ↑↓ — у видиму частину, без анімації прокрутки.
            .onReceive(RowKeyboard.shared.$cursor) { c in
                guard let c, RowKeyboard.shared.cursorTab == .tails,
                      let id = model.tailsSections(tails).flatMap(\.items).first(where: { $0.rawLine == c })?.id else { return }
                proxy.scrollTo(id)
            }
            }
            .overlay(alignment: .bottom) {
                if let m = tails.moved {
                    TailsMoveToast(move: m).padding(.horizontal, 22).padding(.bottom, 18)
                        .transition(Motion.slide(.bottom))
                } else if let m = tails.bulkMoved {
                    TailsBulkToast(move: m).padding(.horizontal, 22).padding(.bottom, 18)
                        .transition(Motion.slide(.bottom))
                }
            }
            .animation(Motion.appear(0.2), value: tails.moved)
            .animation(Motion.appear(0.2), value: tails.bulkMoved)
            .environment(\.tailsListNarrow, model.openThreadItem != nil
                         && geo.size.width - panel.resolved(available: geo.size.width, reserve: 560, listWidth: ThreadPanelWidth.tailsList) < 560)
            if let it = model.openThreadItem {
                ThreadPanel(item: it)
                    .id(model.openThread?.threadId ?? it.text)
                    .resizableThreadPanel(available: geo.size.width, reserve: 560, listWidth: ThreadPanelWidth.tailsList)
            }
        }
        }
        .onAppear {
            if model.onlyFocus { tails.newProject = model.focusProject }
            else if !model.selectableProjects.contains(tails.newProject) { tails.newProject = model.defaultProject }
            keys.start(model, tails)
        }
        .onDisappear { keys.stop() }
    }

    /// Вибрані задачі в порядку показу.
    private var selectedItems: [TaskItem] {
        let all = model.tailsSections(tails).flatMap(\.items)
        return tails.selection.ordered(tails.order).compactMap { k in all.first { $0.rawLine == k } }
    }

    // MAIN-02c: «2 вибрано · Перенести в… · Закрити · Агенту … Esc — зняти».
    private var selectionBar: some View {
        let picked = selectedItems
        let current = Set(picked.compactMap { $0.project?.normalized.code })
        return HStack(spacing: 10) {
            Text("\(tails.selection.count) вибрано").font(.z(size: 13, weight: .bold)).foregroundStyle(Z.text)
            Text("·").foregroundStyle(Z.faint)
            Button("Перенести в…") { tails.picking = true }
                .buttonStyle(PillButtonStyle())
                .help("Перенести вибрані в іншу сферу (M)")
                .popover(isPresented: $tails.picking, arrowEdge: .bottom) {
                    SphereList(selected: current.count == 1 ? picked.first?.project : nil, title: "Перенести в сферу…",
                               hint: "↑↓ ↵ · M — перенести виділені · Esc", skipCurrent: true) { p in
                        tails.picking = false
                        model.moveTasks(picked, to: p)
                    }
                    .environmentObject(model)
                }
            Button("Закрити") { model.completeTasks(picked) }
                .buttonStyle(PillButtonStyle())
                .help("Усі вибрані — у «Закрито» з датою")
            Button("Агенту") { model.giveToAgent(picked) }
                .buttonStyle(PillButtonStyle())
                .disabled(!model.agent.isAvailable)
                .help("Кожну вибрану — агенту окремим запуском у черзі")
            Spacer(minLength: 8)
            Text("Esc — зняти").font(.z(size: 12)).foregroundStyle(Z.faint)
        }
        .padding(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 8)).frame(height: 40)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.accent.opacity(0.45), lineWidth: 1.5))
    }

    private var header: some View {
        let c = model.tailsCounts()
        return HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Хвости").font(.z(size: 22, weight: .bold)).fixedSize()
                let prepared = TailsPrep.unseen(model.prepState).count
                Text(([String(model.openCount)] + (c.asks > 0 ? ["\(c.asks) питає"] : []) + (prepared > 0 ? ["\(prepared) підготовано"] : [])).joined(separator: " · "))
                    .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize()
                    .contentTransition(.numericText()).animation(Motion.appear(), value: model.openCount)
            }
            Spacer(minLength: 8)
            searchField
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.z(size: 12)).foregroundStyle(Z.muted)
            TextField("пошук", text: $tails.search).textFieldStyle(.plain).font(.z(size: 12))
            if !tails.search.isEmpty {
                Button { tails.search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Z.faint) }
                    .buttonStyle(.plain).help("Очистити пошук")
            }
        }
        .padding(.horizontal, 12).frame(minWidth: 110, idealWidth: 190, maxWidth: 190).frame(height: 30)
        .background(Z.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Z.line))
    }

    // MAIN-41
    private var newTaskForm: some View {
        NewTaskField(text: $tails.newText, project: $tails.newProject)
    }

    // MAIN-02 + MAIN-02e: «Усі · з дедлайном · AI · питає» (MAIN-02), «чекаю · з коментарем», «Усі проєкти ▾»,
    // перемикач «в циклі, не моє», сортування «↓ Дедлайн ▾»; під ними — одна смужка поради.
    @ViewBuilder private var filterChips: some View {
        let c = model.tailsCounts()
        let visible = model.visibleSections(todayOnly: false).flatMap(\.items)
        FlowRow {
            Chip(title: "Усі", count: model.openCount, selected: !tails.hasFilter && !tails.notMine) { tails.resetFilters() }
            Chip(title: "з дедлайном", count: c.deadline, selected: tails.deadline) { tails.deadline.toggle() }
            Chip(title: "AI", count: c.ai, selected: tails.ai) { tails.ai.toggle() }
            Chip(title: "питає", count: c.asks, selected: tails.asks) { tails.asks.toggle() }
            Chip(title: "чекаю", count: visible.filter { $0.waitingFor != nil }.count, selected: tails.waiting) { tails.waiting.toggle() }
            Chip(title: "з коментарем", count: visible.filter { !$0.parts.comments.isEmpty || !$0.parts.aiNotes.isEmpty }.count,
                 selected: tails.commented) { tails.commented.toggle() }
            if !model.onlyFocus {
                Menu {
                    Button(model.projectFilter == nil ? "✓ Усі проєкти" : "Усі проєкти") { model.projectFilter = nil }
                    Divider()
                    ForEach(model.projectsPresent) { p in
                        Button("\(model.projectFilter == p ? "✓ " : "")\(model.sphereTitle(p)) · \(model.openCount(for: p))") { model.projectFilter = model.projectFilter == p ? nil : p }
                    }
                    // MAIN-02e: задачі без сфери — «AI агенту» та секції, що не є сферою.
                    let none = model.openCount(for: AppModel.noProject)
                    if none > 0 {
                        Divider()
                        let p = AppModel.noProject
                        Button("\(model.projectFilter == p ? "✓ " : "")Без проєкту · \(none)") { model.projectFilter = model.projectFilter == p ? nil : p }
                    }
                } label: {
                    // Вибрана сфера — як чип сфери: крапка її кольору і назва з конфіга (після «Змінити…» — нова).
                    ComposerChip(icon: "folder", title: model.projectFilter.map(model.sphereTitle) ?? "Усі проєкти",
                                 selected: model.projectFilter != nil, menu: true,
                                 dot: model.taskProjectFilter.map { model.sphereColor($0) })
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
            Toggle(isOn: $tails.notMine) { Text("в циклі, не моє").font(.z(size: 12)).foregroundStyle(Z.text2) }
                .toggleStyle(.switch).controlSize(.mini).tint(Z.accent).fixedSize()
                .help("Задачі, де я лише в копії (секції «<сфера> — в циклі, не моє»); типово сховані")
            Menu {
                ForEach(TailsSort.allCases) { o in
                    if o == .commented || o == .agent { Divider() }
                    Button(tails.sort == o ? "✓ \(o.title)" : o.title) { tails.sort = o }
                }
            } label: {
                ComposerChip(icon: tails.sort == .agent ? "sparkles" : "arrow.down", title: tails.sort.title, selected: tails.sort == .agent, menu: true)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Сортування всередині секції; «Дедлайн» — найближчі зверху, без дедлайну внизу; «Порада агента» — у якому порядку робити, з .lebase/priority.json (пише збір або «Перерахувати»)")
        }
        if tails.sort == .agent { priorityBar }
        // MAIN-02i (4): розбір тижня замість смужки «N хвостів старші за 30 днів» — у день розбору або відкритий вручну.
        if model.reviewDue || model.reviewOpen { WeeklyReviewCard() }
        if tails.hasFilter || tails.notMine {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal.decrease.circle.fill").foregroundStyle(Z.accent)
                Text(activeFilters).lineLimit(1).truncationMode(.tail)
                Spacer()
                Button("Скинути фільтри") { tails.resetFilters() }
                    .buttonStyle(PillButtonStyle())
                    .keyboardShortcut(model.openThread == nil ? KeyboardShortcut(.escape, modifiers: []) : nil)
                    .help("Esc")
            }
            .font(.z(size: 12))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Z.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
        }
    }

    /// Звідки порада і коли: «склав агент 07.11 09:05» + «Перерахувати».
    private var priorityBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkles").foregroundStyle(Z.accent)
            if model.priorityActive {
                ProgressView().controlSize(.small)
                Text("Агент складає порядок…")
            } else if let p = model.priority {
                Text("Порядок від агента · \(p.generatedAt.map { DateFormats.ddMMHHmm.string(from: $0) } ?? "без дати") · \(p.items.count) задач")
                if let d = p.generatedAt, Date().timeIntervalSince(d) > 24 * 3600 {
                    Text("застаріло").foregroundStyle(Z.yellow)
                }
            } else {
                Text("Агент ще не складав порядок. Збір складає його сам, або попроси зараз.")
            }
            Spacer()
            Button(model.priority == nil ? "Попросити агента" : "Перерахувати") { model.runPriority() }
                .buttonStyle(PillButtonStyle(primary: model.priority == nil))
                .disabled(model.priorityActive || !model.agent.isAvailable)
                .help("Агент перечитає tasks.md, дедлайни, календар, фокус і запише .lebase/priority.json")
        }
        .font(.z(size: 12))
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Z.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var activeFilters: String {
        var parts: [String] = []
        if tails.deadline { parts.append("з дедлайном") }
        if tails.ai { parts.append("AI") }
        if tails.commented { parts.append("з коментарем") }
        if tails.asks { parts.append("питає") }
        if tails.waiting { parts.append("чекаю") }
        if tails.stale { parts.append("без руху 30+ днів") }
        if tails.notMine { parts.append("в циклі, не моє") }
        if !tails.search.trimmed.isEmpty { parts.append("пошук «\(tails.search.trimmed)»") }
        return "Фільтр: " + parts.joined(separator: " · ")
    }

    private var sections: some View {
        let groups = model.tailsSections(tails)
        let order = groups.flatMap(\.items).filter(\.isOpen).map(\.rawLine)
        let openN = groups.flatMap(\.items).filter(\.isOpen).count
        return LazyVStack(alignment: .leading, spacing: 0) {
            // ST-03b (1): перші задачі після пояснення — один рядок, один раз.
            if FirstRun.showsFirstDataHint(model.firstRun, section: "tails", hasData: openN > 0) {
                FirstDataHintLine(section: "tails", text: "У Хвостах \(openN) \(Plural.uk(openN, "задача", "задачі", "задач")). Клік по задачі — тред з агентом; «Чекаю» — м’яч не в тебе.")
                    .padding(.bottom, 8)
            }
            if groups.isEmpty {
                if tails.hasFilter {
                    TailsEmpty(text: emptyText) { tails.resetFilters() }.padding(.top, 8)
                } else if model.tasks?.items.contains(where: { $0.kind != .note }) != true {
                    // ST-03a: задач ще не було зовсім — пояснення розділу замість порожнього списку.
                    TailsIntroEmpty().padding(.top, 8)
                } else {
                    Text("Відкритих задач немає.").font(.z(size: 13)).foregroundStyle(Z.muted).padding(.top, 8)
                }
            }
            ForEach(groups, id: \.title) { group in
                groupHeader(group).padding(.horizontal, 12)
                ForEach(Array(group.items.enumerated()), id: \.element.id) { n, item in
                    if item.kind == .note {
                        HStack(alignment: .top, spacing: 12) {
                            Text("·").foregroundStyle(Z.muted)
                            RichText(text: item.displayBody)
                        }
                        .padding(.vertical, 6)
                    } else {
                        TaskRow(item: item, rank: group.ranked ? n + 1 : nil, why: group.ranked ? group.why[item.id] : nil, isFresh: group.fresh.contains(item.id),
                                onMove: move(item), movedFrom: movedFrom(item), selection: rowSelection(item))
                            .background(justMoved(item) ? model.sphereColor(item.project).opacity(0.08) : .clear,
                                        in: RoundedRectangle(cornerRadius: Z.r, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: Z.r, style: .continuous)
                                .strokeBorder(justMoved(item) ? model.sphereColor(item.project).opacity(0.5) : .clear, lineWidth: 1.5))
                            .contextMenu { moveMenu(item) }
                            .onHover { inside in
                                if inside { tails.hovered = item.rawLine } else if tails.hovered == item.rawLine { tails.hovered = nil }
                            }
                            .modifier(TailsDraggable(item: item, enabled: move(item) != nil))
                            .id(item.id)
                        // MAIN-02h «✦ Можу» — у «Зараз» завжди.
                        if let can = group.can[item.id], !can.isEmpty {
                            AssistChips(item: item, can: can, showPrepNote: true).padding(.leading, 40).padding(.bottom, 8)
                        } else if group.now.isEmpty, item.isOpen, tails.hovered == item.rawLine || tails.selection.contains(item.rawLine),
                                  let can = model.priority?.assists(for: item), !can.isEmpty {
                            // MAIN-02h: «✦ Можу» поза «Зараз» — на наведенні й у вибраному рядку.
                            AssistChips(item: item, can: can).padding(.leading, 40).padding(.bottom, 8)
                        }
                    }
                    if item.id != group.items.last?.id { Divider().overlay(Z.hairline).padding(.horizontal, 12) }
                }
            }
        }
        .onAppear { tails.order = order; tails.selection.prune(to: order); RowKeyboard.shared.setOrder(.tails, order) }
        .onChange(of: order) { _, o in tails.order = o; tails.selection.prune(to: o); RowKeyboard.shared.setOrder(.tails, o) }
    }

    /// ⌘-клік / Shift-клік по рядку; поки щось вибрано, чекбокс теж вибирає, а не закриває.
    private func rowSelection(_ item: TaskItem) -> TaskRow.Selection? {
        guard item.isOpen else { return nil }
        let key = item.rawLine
        let tails = tails
        return TaskRow.Selection(selected: tails.selection.contains(key), active: !tails.selection.isEmpty) { mode in
            tails.selection.click(key, mode, order: tails.order)
        }
    }

    /// Перетягнули задачу (або вибрані разом з нею) на заголовок сфери → перенос.
    private func drop(_ strings: [String], on p: ProjectCode) -> Bool {
        let lines = strings.compactMap(TailsDrag.rawLine)
        guard let doc = model.tasks, !lines.isEmpty else { return false }
        var keys = lines
        if lines.contains(where: tails.selection.contains) { keys = tails.selection.ordered(tails.order) }
        let items = keys.compactMap { k in doc.openItems.first { $0.rawLine == k } }
        guard !items.isEmpty else { return false }
        model.moveTasks(items, to: p)
        return true
    }

    // MAIN-02: заголовок секції — назва сфери з кольоровою крапкою, не сирий заголовок секції tasks.md.
    // MAIN-02f: під курсором з задачею — фон і рамка кольору сфери, праворуч «перенести сюди».
    @ViewBuilder private func groupHeader(_ group: TailsGroup) -> some View {
        let kind: TasksSectionKind? = group.ranked ? nil : TasksSectionKind(sectionTitle: group.title)
        if !group.now.isEmpty {
            // MAIN-02h: «ЗАРАЗ · N · порада агента» і «чому ці?».
            HStack(spacing: 8) {
                Text("ЗАРАЗ").font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.muted)
                Text("\(group.items.count) · порада агента").font(.z(size: 11)).foregroundStyle(Z.faint)
                Spacer(minLength: 8)
                WhyNowButton(picks: group.now)
            }
            .padding(.vertical, 4).padding(.top, 6)
        } else if let kind, let p = kind.project {
            let target = tails.dropTarget == group.title
            HStack(spacing: 8) {
                Circle().fill(model.sphereColor(p)).frame(width: 8, height: 8)
                Text((kind.isNotMine ? "\(model.sphereTitle(p)) — в циклі, не моє" : model.sphereTitle(p)).uppercased())
                    .font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(target ? Z.text : Z.muted)
                Text("\(group.items.count)").font(Z.mono).foregroundStyle(Z.faint)
                    .contentTransition(.numericText()).animation(Motion.appear(), value: group.items.count)
                if target {
                    Spacer(minLength: 8)
                    Text("перенести сюди").font(.z(size: 12, weight: .semibold)).foregroundStyle(model.sphereColor(p))
                }
            }
            .padding(.vertical, target ? 8 : 4).padding(.horizontal, target ? 10 : 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(target ? model.sphereColor(p).opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(target ? model.sphereColor(p) : .clear, lineWidth: 2))
            .padding(.horizontal, target ? -10 : -6)
            .animation(Motion.appear(0.12), value: target)
            .padding(.top, 6)
            .dropDestination(for: String.self) { strings, _ in
                kind.isNotMine ? false : drop(strings, on: p)
            } isTargeted: { on in
                if on, !kind.isNotMine { tails.dropTarget = group.title } else if tails.dropTarget == group.title { tails.dropTarget = nil }
            }
        } else {
            SectionLabel(text: group.title, count: group.items.count)
        }
    }

    /// Чип сфери під задачею (MAIN-02b) — лише для відкритих задач сфер, не для «AI агенту» і «в циклі, не моє».
    private func move(_ item: TaskItem) -> ((ProjectCode) -> Void)? {
        guard item.isOpen, item.project != nil, !item.isNotMine else { return nil }
        let model = model
        return { p in model.moveTask(item, to: p) }
    }

    private func movedFrom(_ item: TaskItem) -> String? {
        tails.movedFrom[item.text].map(model.sphereTitle)
    }

    private func justMoved(_ item: TaskItem) -> Bool { tails.moved?.text == item.text }

    /// Правий клік → «Перенести в сферу» (task-sphere-move.md, вхід 2).
    @ViewBuilder private func moveMenu(_ item: TaskItem) -> some View {
        if move(item) != nil {
            Menu("Перенести в сферу") {
                ForEach(model.selectableProjects) { p in
                    let current = p.normalized == item.project?.normalized
                    Button(current ? "✓ \(model.sphereTitle(p))" : model.sphereTitle(p)) { model.moveTask(item, to: p) }
                        .disabled(current)
                }
            }
        }
    }

    /// ST-03: що саме відфільтровано і де — «Немає хвостів з дедлайном у Робота.»
    private var emptyText: String {
        var parts: [String] = []
        if tails.deadline { parts.append("з дедлайном") }
        if tails.ai { parts.append("для агента") }
        if tails.asks { parts.append("де агент питає") }
        if tails.commented { parts.append("з коментарем") }
        if tails.waiting { parts.append("де чекаю на когось") }
        if tails.stale { parts.append("без руху 30+ днів") }
        if !tails.search.trimmed.isEmpty { parts.append("за пошуком «\(tails.search.trimmed)»") }
        var t = "Немає хвостів"
        if !parts.isEmpty { t += " " + parts.joined(separator: " і ") }
        if let p = model.projectFilter ?? (model.onlyFocus ? model.focusProject : nil) { t += p == AppModel.noProject ? " без проєкту" : " у \(model.sphereTitle(p))" }
        return t + "."
    }

    private var closed: some View {
        let items = model.closedItems
        return VStack(alignment: .leading, spacing: 4) {
            if !items.isEmpty {
                Button(tails.showClosed ? "Сховати закриті" : "Показати закриті (\(items.count))") { tails.showClosed.toggle() }
                    .buttonStyle(.link).font(.z(size: 12)).padding(.top, 16)
                if tails.showClosed {
                    ForEach(items.prefix(40)) { item in
                        HStack(alignment: .top, spacing: 10) {
                            Text(item.closedDate ?? "").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).frame(width: 78, alignment: .leading).padding(.top, 2)
                            RichText(text: item.displayBody, size: 13, color: Z.muted)
                        }
                        .padding(.vertical, 3)
                    }
                    if items.count > 40 { Text("ще \(items.count - 40) у файлі").font(.z(size: 12)).foregroundStyle(Z.muted) }
                }
            }
        }
    }
}

/// Картка, що їде за курсором. Без `EnvironmentObject`: превʼю перетягування рендериться окремо від дерева вікна.
private struct TailsDragPreview: View {
    let item: TaskItem
    var body: some View {
        let model = AppModel.shared
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 5).strokeBorder(Z.faint, lineWidth: 1.5).frame(width: 15, height: 15)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.text).font(.z(size: 13)).foregroundStyle(Z.text).lineLimit(1)
                Text(([item.project.map { model.sphereTitle($0).lowercased() }, item.sourceLabel].compactMap { $0 }).joined(separator: " · "))
                    .font(.z(size: 11)).foregroundStyle(Z.muted).lineLimit(1)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(width: 360, alignment: .leading)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.line))
        .shadow(color: .black.opacity(0.5), radius: 15, y: 14)
        .rotationEffect(.degrees(-1.5))
    }
}

/// Рядок задачі можна тягнути на заголовок іншої сфери (task-sphere-move.md, вхід 4).
private struct TailsDraggable: ViewModifier {
    let item: TaskItem
    let enabled: Bool
    func body(content: Content) -> some View {
        if enabled {
            // MAIN-02f: під курсором — картка рядка (текст і «сфера · джерело»), трохи повернута.
            content.draggable(TailsDrag.payload(item)) { TailsDragPreview(item: item) }
        } else {
            content
        }
    }
}

// ST-03 «Нічого за фільтром»: заголовок, одне речення, «Скинути фільтри» — спільний EmptyStateView
// (Esc — смужка фільтра над списком).
private struct TailsEmpty: View {
    let text: String
    let reset: () -> Void
    var body: some View {
        EmptyStateView(title: "Нічого за фільтром", text: text, button: "Скинути фільтри", action: reset)
    }
}

// MAIN-02c: «Перенесено в <сфера> · тред і агент тепер з цією сферою · Скасувати ⌘Z»; для задач зі Збору —
// «Запамʼятати для Збору: нове з <джерело> класти у <сфера>?». Задача зникла з фільтра — «Показати» знімає фільтр.
private struct TailsMoveToast: View {
    @EnvironmentObject var model: AppModel
    let move: TailsMove
    private var hidden: Bool {
        (model.onlyFocus && model.focusProject.normalized != move.to.normalized)
            || (model.projectFilter.map { $0.normalized != move.to.normalized } ?? false)
    }
    var body: some View {
        if move.ruleSource == nil {
            // MAIN-02f: одна задача без підказки для Збору — короткий тост з назвою.
            TailsPillToast(dot: model.sphereColor(move.to), text: "«\(TailsPillToast.short(move.text))» → \(model.sphereTitle(move.to))",
                           show: hidden ? { model.onlyFocus = false; model.projectFilter = nil } : nil) { model.undoMove(move) }
        } else {
            card
        }
    }

    private var card: some View {
        let to = model.sphereTitle(move.to)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.z(size: 12, weight: .heavy)).foregroundStyle(Z.green)
                (Text("Перенесено в ") + Text(to).bold() + Text(move.threadId == nil ? "" : " · тред і агент тепер з цією сферою"))
                    .font(.z(size: 13)).foregroundStyle(Z.text).lineLimit(2)
                Spacer(minLength: 8)
                if hidden {
                    Button("Показати") { model.onlyFocus = false; model.projectFilter = nil }
                        .buttonStyle(.plain).font(.z(size: 12, weight: .medium)).foregroundStyle(Z.accentText)
                }
                Button("Скасувати ⌘Z") { model.undoMove(move) }
                    .buttonStyle(.plain).font(.z(size: 12, weight: .medium)).foregroundStyle(Z.accentText)
                    .keyboardShortcut("z", modifiers: .command)
            }
            if let src = move.ruleSource {
                Divider().overlay(Z.hairline)
                HStack(spacing: 10) {
                    Image(systemName: "sparkle").font(.z(size: 12)).foregroundStyle(Z.accentText)
                    (Text("Запамʼятати для Збору: нове з ") + Text(src).bold().foregroundColor(Z.text) + Text(" класти у \(to)?"))
                        .font(.z(size: 13)).foregroundStyle(Z.muted).lineLimit(2)
                    Spacer(minLength: 8)
                    Button("Запамʼятати") { model.rememberMoveRule(move) }.buttonStyle(PillButtonStyle(primary: true))
                    Button("Ні") { model.tails.ruleAsked.insert(src); model.tails.moved?.ruleSource = nil }.buttonStyle(PillButtonStyle())
                }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 12))
        .frame(maxWidth: 720)
        .background(Z.popover, in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.line))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
    }
}

// MAIN-02f: тост переносу пігулкою — крапка кольору сфери, «3 задачі → Блог» / ««Ревʼю PR…» → Блог», «Скасувати ⌘Z».
// ⌘Z працює, поки тост видно (6 с).
private struct TailsPillToast: View {
    let dot: Color
    let text: String
    var show: (() -> Void)? = nil
    let undo: () -> Void

    static func short(_ s: String) -> String { s.count > 14 ? String(s.prefix(13)).trimmingCharacters(in: .whitespaces) + "…" : s }

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(dot).frame(width: 8, height: 8)
            Text(text).font(.z(size: 13)).foregroundStyle(Z.text).lineLimit(1)
            if let show {
                Button("Показати", action: show)
                    .buttonStyle(.plain).font(.z(size: 12, weight: .medium)).foregroundStyle(Z.accentText)
            }
            Button("Скасувати ⌘Z", action: undo)
                .buttonStyle(.plain).font(.z(size: 12, weight: .medium)).foregroundStyle(Z.accentText)
                .keyboardShortcut("z", modifiers: .command)
        }
        .padding(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 12))
        .background(Z.popover, in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.line))
        .shadow(color: .black.opacity(0.55), radius: 25, y: 20)
    }
}

private struct TailsBulkToast: View {
    @EnvironmentObject var model: AppModel
    let move: TailsBulkMove
    var body: some View {
        let n = move.items.count
        TailsPillToast(dot: model.sphereColor(move.to),
                       text: "\(n) \(Plural.uk(n, "задача", "задачі", "задач")) → \(model.sphereTitle(move.to))") {
            model.tails.bulkMoved = nil
            model.undoMoves(move)
        }
    }
}
