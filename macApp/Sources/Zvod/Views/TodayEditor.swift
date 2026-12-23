import SwiftUI
import ZvodCore

@MainActor
final class TodayEditorState: ObservableObject {
    @Published var settings: String?
    @Published var dragging: String?
    @Published var ask = ComposerState()
}

/// Макет V2TodayEdit — «Сьогодні» в режимі редагування: блоки в справжньому розкладі (L — широка колонка, S/M — права),
/// ⠿ — перетягнути, S/M/L, ⚙ — налаштування блоку, око — сховати (блок іде в каталог праворуч, звідти «+ Додати»).
/// Зберігається в .lebase/today.json.
struct TodayEditor: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var ui = TodayEditorState()
    @Environment(\.compactLayout) private var compact

    static let titles = ["focus": "Фокус", "tails": "Зараз", "agent": "Агент", "calendar": "Календар", "inbox": "Inbox", "meetings": "Останні міти",
                         "board": "Борда коротко"]
    static let about = ["focus": "з index.md", "tails": "3–5 хвостів за порадою агента", "agent": "треди, черга, збір",
                        "calendar": "Календар macOS або Збір", "inbox": "нерозібране з inbox/", "meetings": "до 6 найновіших",
                        "board": "мої задачі в роботі з Jira"]
    static let icons = ["focus": "scope", "tails": "flame", "agent": "sparkles", "calendar": "calendar", "inbox": "tray", "meetings": "person.2",
                        "board": "rectangle.split.3x1"]

    private var kind: TodayLayout.Kind { model.todayEditKind }
    private var blocks: [TodayLayout.Block] { model.todayLayout.resolved(widgets: model.widgetModules.map(\.id), kind: kind) }

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    banner
                    headerToggles
                    grid
                }
                .padding(EdgeInsets(top: 20, leading: 24, bottom: 28, trailing: 20))
            }
            if !compact {
                Rectangle().fill(Z.hairline).frame(width: 1)
                catalog.frame(width: 300)
            }
        }
    }

    // MARK: Шапка

    private var banner: some View {
        let active = model.todayLayout.active(focusOn: model.onlyFocus)
        return HStack(spacing: 14) {
            Text("Редагування\n«Сьогодні»").font(.z(size: 15, weight: .bold)).fixedSize()
            Text("тягни ⠿, розмір S/M/L, ⚙ — налаштування блоку, око — сховати").font(.z(size: 12)).foregroundStyle(Z.text2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text("Макет").font(.z(size: 12)).foregroundStyle(Z.muted)
            SSegmented(options: TodayLayout.Kind.allCases.map { k in
                (k, (k == .focus ? "Фокус: \(model.sphereTitle(model.focusProject))" : k.title) + (k == active ? " ●" : ""))
            }, selection: $model.todayEditKind)
            .help(hint)
            Button("Скинути") { reset() }.buttonStyle(PillButtonStyle()).help("Повернути макет «\(kind.title)» до типового")
            Button("Готово") { withMotion { model.todayEditing = false } }
                .buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
        .background(Z.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.accent.opacity(0.5)))
    }

    private var hint: String {
        switch kind {
        case .weekdays: return "Будні — основний макет; інші, поки їх не змінено, повторюють його. ● — макет, що зараз на екрані."
        case .weekend: return model.todayLayout.weekend == nil ? "Свого макета ще нема — перша зміна створить його з «Будні». Вмикається сам у сб і нд." : "Вмикається сам у суботу й неділю."
        case .focus: return model.todayLayout.focus == nil ? "Свого макета ще нема — перша зміна створить його з «Будні». Вмикається сам з фокусом ⌘⇧S." : "Вмикається сам, коли увімкнено фокус ⌘⇧S."
        }
    }

    private var headerToggles: some View {
        HStack(spacing: 22) {
            Text("Шапка:").font(.z(size: 13)).foregroundStyle(Z.muted)
            SSwitch("привітання і дата", isOn: layoutBinding(\.greeting))
            SSwitch("поле агента", isOn: layoutBinding(\.composer))
            SSwitch("компактний режим", isOn: layoutBinding(\.compact))
            Spacer()
        }
        .padding(.horizontal, 16).frame(height: 46)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.hairline))
    }

    private func layoutBinding(_ kp: WritableKeyPath<TodayLayout, Bool>) -> Binding<Bool> {
        Binding(get: { model.todayLayout[keyPath: kp] }, set: { v in var l = model.todayLayout; l[keyPath: kp] = v; model.saveTodayLayout(l) })
    }

    // MARK: Блоки

    @ViewBuilder private var grid: some View {
        let visible = blocks.filter { !$0.hidden }
        if compact {
            VStack(spacing: 14) { ForEach(visible) { card($0) }; addCard }
        } else {
            // today_rules (21.11): та сама сітка, що на «Сьогодні» — S/M/L = 1/2/3 клітинки; перетягування — порядок.
            TodayGrid(spacing: 14) {
                ForEach(visible) { card($0).todaySpan($0.size) }
                addCard.todaySpan("S")
            }
        }
    }

    private func card(_ b: TodayLayout.Block) -> some View {
        let h: CGFloat = b.size == "S" ? 110 : b.size == "M" ? 160 : 300
        let selected = ui.settings == b.id
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "line.3.horizontal").font(.z(size: 11)).foregroundStyle(Z.faint).help("Перетягни, щоб змінити порядок")
                Text(title(b).uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.text2).lineLimit(2)
                if b.moduleId != nil { Text("МОДУЛЬ").font(.z(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint) }
                Spacer(minLength: 4)
                sizePicker(b)
                Button { ui.settings = b.id } label: { Image(systemName: "gearshape") }
                    .buttonStyle(IconButtonStyle(active: selected)).help("Налаштування блоку")
                    .popover(isPresented: Binding(get: { ui.settings == b.id }, set: { if !$0 { ui.settings = nil } }), arrowEdge: .bottom) {
                        settings(b)
                    }
                Button { update(b.id) { $0.hidden = true } } label: { Image(systemName: "eye") }
                    .buttonStyle(IconButtonStyle()).help("Сховати — блок піде в каталог праворуч")
            }
            Text(summary(b)).font(.z(size: 13)).foregroundStyle(Z.text2).lineLimit(b.size == "L" ? 6 : 2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, minHeight: h, maxHeight: h, alignment: .topLeading)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(selected ? Z.accent : Z.hairline, lineWidth: selected ? 2 : 1))
        .opacity(ui.dragging == b.id ? 0.4 : 1)
        .contentShape(Rectangle())
        .onDrag { ui.dragging = b.id; return NSItemProvider(object: "today:\(b.id)" as NSString) }
        .onDrop(of: [.text], isTargeted: nil) { providers in drop(providers, before: b.id, size: nil) }
    }

    private func sizePicker(_ b: TodayLayout.Block) -> some View {
        HStack(spacing: 4) {
            ForEach(["S", "M", "L"], id: \.self) { s in
                Button { withMotion(Motion.move) { update(b.id) { $0.size = s } } } label: {
                    Text(s).font(.z(size: 11, weight: .bold)).foregroundStyle(b.size == s ? Color.black : Z.text2)
                        .frame(width: 24, height: 22)
                        .background(b.size == s ? Z.accent : Z.raised, in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .help(s == "L" ? "L — уся ширина (3 клітинки)" : s == "M" ? "M — дві третини (2 клітинки)" : "S — третина (1 клітинка)")
            }
        }
    }

    private var addCard: some View {
        Menu {
            let hidden = blocks.filter(\.hidden)
            if hidden.isEmpty { Text("Усі блоки вже на екрані") }
            ForEach(hidden) { b in Button(title(b)) { show(b.id) } }
            Divider()
            Button("Новий блок — попросити агента…") { newBlock("") }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                Text("Додати блок")
            }
            .font(.z(size: 14, weight: .semibold)).foregroundStyle(Z.accentText)
            .frame(maxWidth: .infinity).frame(height: 110)
            .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        .onDrop(of: [.text], isTargeted: nil) { providers in drop(providers, before: nil, size: nil) }
    }

    @ViewBuilder private func settings(_ b: TodayLayout.Block) -> some View {
        if b.id == "tails" {
            BurnSettings(kind: kind).environmentObject(model)
        } else if let id = b.moduleId {
            VStack(alignment: .leading, spacing: 12) {
                Text("Блок «\(title(b))»").font(.z(size: 14, weight: .bold))
                Text("Блоки модулів налаштовуються з маніфесту модуля.").font(.z(size: 13)).foregroundStyle(Z.muted)
                Button("Налаштування модуля…") { ui.settings = nil; ModuleSettingsRoute.shared.open(id, model: model) }   // MOD-06: форма у вкладці модуля
                    .buttonStyle(PillButtonStyle())
                Rectangle().fill(Z.hairline).frame(height: 1)
                BlockOtherwise(title: title(b), moduleId: id)
            }
            .padding(16).frame(width: 340)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("Блок «\(title(b))»").font(.z(size: 14, weight: .bold))
                Text("Своїх налаштувань у блоку поки нема — опиши, що змінити, агент підкаже або зробить блок-модуль.")
                    .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                Rectangle().fill(Z.hairline).frame(height: 1)
                BlockOtherwise(title: title(b))
            }
            .padding(16).frame(width: 340)
        }
    }

    // MARK: Каталог праворуч

    private var catalog: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    SectionLabel(text: "Вбудовані")
                    ForEach(TodayLayout.builtIn, id: \.self) { id in
                        let b = blocks.first { $0.id == id }
                        catalogRow(icon: Self.icons[id] ?? "square", title: Self.titles[id] ?? id, sub: Self.about[id] ?? "", module: false,
                                   onScreen: b.map { !$0.hidden } ?? false) { show(id) }
                    }
                    SectionLabel(text: "З модулів").padding(.top, 10)
                    if model.widgetModules.isEmpty {
                        Text("Блоки модулів з'являються тут, коли модуль з віджетом увімкнено.").font(.z(size: 12)).foregroundStyle(Z.faint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(model.widgetModules, id: \.id) { m in
                        let b = blocks.first { $0.id == "module:\(m.id)" }
                        catalogRow(icon: m.icon ?? "square.grid.2x2", title: m.name, sub: m.description ?? "", module: true,
                                   onScreen: b.map { !$0.hidden } ?? false) { show("module:\(m.id)") }
                    }
                }
                .padding(EdgeInsets(top: 20, leading: 18, bottom: 16, trailing: 18))
            }
            VStack(alignment: .leading, spacing: 10) {
                Button { newBlock("") } label: { Label("Новий блок", systemImage: "square.grid.2x2") }
                    .buttonStyle(PillButtonStyle())
                AgentComposer(state: ui.ask, placeholder: "Немає потрібного — опиши…", showProject: false, showChips: false) { text, _ in
                    newBlock(text)
                }
            }
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 16, trailing: 16))
        }
        .background(Z.sidebar)
    }

    private func catalogRow(icon: String, title: String, sub: String, module: Bool, onScreen: Bool, add: @escaping () -> Void) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon).font(.z(size: 13)).foregroundStyle(Z.text2)
                .frame(width: 32, height: 32).background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.z(size: 13, weight: .semibold)).lineLimit(1)
                    if module { Text("МОДУЛЬ").font(.z(size: 9, weight: .semibold)).tracking(0.5).foregroundStyle(Z.faint) }
                }
                if !sub.isEmpty { Text(sub).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(2) }
            }
            Spacer(minLength: 6)
            if onScreen {
                Text("на екрані").font(.z(size: 12)).foregroundStyle(Z.green)
            } else {
                Button("+ Додати", action: add).buttonStyle(PillButtonStyle())
            }
        }
        .padding(10)
        .background(onScreen ? Color.clear : Z.surface, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: Вміст-підказка в картці

    private func title(_ b: TodayLayout.Block) -> String {
        if let id = b.moduleId { return model.modules.first { $0.folder == id }?.manifest?.name ?? id }
        return Self.titles[b.id] ?? b.id
    }

    private func summary(_ b: TodayLayout.Block) -> String {
        switch b.id {
        case "focus":
            let f = model.focus.map { IndexFocus.item($0).text }
            return f.isEmpty ? "у index.md немає «Зараз у фокусі»" : f.joined(separator: " · ")
        case "tails":
            let max = BurnRule(options: model.todayBlock("tails", kind: kind)?.options).max
            // 24.11: «Зараз» — порада агента (`nowPicks`), як у самому блоці; без поради — правила «Горить».
            let picks = model.nowPicks
            if !picks.isEmpty { return "порада агента · " + picks.prefix(3).map { String($0.item.text.prefix(40)) }.joined(separator: " · ") }
            let items = model.visibleSections(todayOnly: false).flatMap(\.items).filter(\.isOpen).prefix(3).map { String($0.text.prefix(40)) }
            return (items.isEmpty ? "поради агента ще немає" : items.joined(separator: " · ") + " · …") + " · максимум \(max)"
        case "agent":
            let a = model.agent
            if let c = a.current { return "працює · \(c.label)" + (a.queue.isEmpty ? "" : " · у черзі \(a.queue.count)") }
            return model.lastZvodkaLabel ?? "не запущено"
        case "calendar":
            // Той самий день, що й у блоці (`CalendarFile.pick`), а не перший у файлі.
            guard let d = model.calendar?.pick().day else { return model.calendar == nil ? "з Календаря macOS або зі Збору — ще порожньо" : "розкладу на цей день ще немає" }
            let ev = d.events.prefix(3).map { "\($0.time ?? "") \($0.title)" }
            return ev.isEmpty ? (d.note ?? "подій немає") : ev.joined(separator: " · ")
        case "inbox":
            return model.inbox.isEmpty ? "порожньо" : "\(model.inbox.count) нерозібраних · " + model.inbox.prefix(2).map(\.title).joined(separator: " · ")
        case "meetings":
            return model.meetings.prefix(3).map(\.title).joined(separator: " · ").nilIfEmpty ?? "немає мітів"
        case "board":
            let mine = model.board.myInProgress
            return !model.board.isConnected ? "Jira не підключена" : mine.isEmpty ? "твоїх задач у роботі немає" : mine.prefix(3).map(\.key).joined(separator: " · ")
        default:
            if let id = b.moduleId, let m = model.widgetModules.first(where: { $0.id == id }) { return m.description ?? "блок модуля" }
            return ""
        }
    }

    // MARK: Зміни

    private func save(_ arr: [TodayLayout.Block]) {
        var l = model.todayLayout
        l.set(kind, arr)
        withMotion(Motion.move) { model.saveTodayLayout(l) }
    }

    private func update(_ id: String, _ change: (inout TodayLayout.Block) -> Void) {
        var arr = blocks
        guard let i = arr.firstIndex(where: { $0.id == id }) else { return }
        change(&arr[i])
        save(arr)
    }

    private func show(_ id: String) { update(id) { $0.hidden = false } }

    private func reset() {
        var l = model.todayLayout
        switch kind {
        case .weekdays: l.blocks = TodayLayout().blocks
        case .weekend: l.weekend = nil
        case .focus: l.focus = nil
        }
        model.saveTodayLayout(l)
    }

    /// Перетягнутий блок стає перед `before` (nil — у кінець); `size` — кинули в порожню колонку.
    private func drop(_ providers: [NSItemProvider], before: String?, size: String?) -> Bool {
        _ = providers.first?.loadObject(ofClass: NSString.self) { obj, _ in
            guard let str = obj as? String, str.hasPrefix("today:") else { return }
            let id = String(str.dropFirst(6))
            DispatchQueue.main.async {
                ui.dragging = nil
                guard id != before else { return }
                var arr = blocks
                guard let from = arr.firstIndex(where: { $0.id == id }) else { return }
                var b = arr.remove(at: from)
                if let s = size { b.size = s }
                arr.insert(b, at: before.flatMap { t in arr.firstIndex { $0.id == t } } ?? arr.count)
                save(arr)
            }
        }
        return true
    }

    private func newBlock(_ text: String) {
        model.todayEditing = false
        let t = text.trimmed
        if t.isEmpty {
            model.moduleCreatePrefill = "Блок на «Сьогодні»: "
            model.createModule()
        } else {
            model.createModule("Блок на «Сьогодні»: \(t)")
        }
    }
}

/// «Інакше?» у налаштуваннях блоку: чого немає — агенту; він або змінює налаштування блоку, або пропонує блок-модуль.
struct BlockOtherwise: View {
    @EnvironmentObject var model: AppModel
    let title: String
    var moduleId: String? = nil
    @StateObject private var c = ComposerState()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Інакше?").font(.z(size: 12)).foregroundStyle(Z.muted)
            AgentComposer(state: c, placeholder: "«показуй ще PR, що висять понад 2 дні»", showProject: false, showChips: false) { text, _ in
                if let id = moduleId {
                    model.todayEditing = false
                    model.openModule(id)
                    if let m = model.modules.first(where: { $0.folder == id })?.manifest { model.changeModule(m, request: text) }
                } else {
                    model.runCustom(AppPrompts.todayBlockWish(title: title, text: text), from: .today)
                    model.showToast("Передав агенту — відповідь у вкладці «Агент»")
                }
                c.text = ""
            }
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
