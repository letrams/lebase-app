import SwiftUI
import ZvodCore

@MainActor
final class ModulesUIState: ObservableObject {
    @Published var selected: String?
    @Published var confirmDelete: String?
    /// ST-22: що видалить «і дані модуля» — рахується при натисканні «Видалити», не в body.
    @Published var deleteData: ModuleData.Removal?
    @Published var showTemplates = false
    /// Версії модуля (git log папки) — читаються поза body: синхронний git під час розкладки валив аппку.
    @Published var versions: [String: [GitCommit]] = [:]

    // SET-09b: сортування вкладок.
    /// Рядок, який тягнуть (ключ `MenuTabs`) — на старому місці лишається тінь.
    @Published var dragKey: String?
    /// Лінія вставки: над межею чи під нею і позиція серед рядків зони.
    @Published var dropPinned = true
    @Published var dropSlot: Int?
    /// Рядок під курсором — на ньому кнопки ↑↓.
    @Published var hoverKey: String?
    /// «Закріпити можна до 3 вкладок…» і рядок, що «відскакує».
    @Published var refused = false
    @Published var bounceKey: String?
    /// «Агент → Модулі ▾ · Скасувати»: текст і як повернути.
    @Published var notice: String?
    var undo: (() -> Void)?
    var noticeWork: DispatchWorkItem?
    /// Висоти рядків — щоб ділити ціль скидання на верхню й нижню половини (не @Published: лише для розрахунку).
    var rowHeights: [String: CGFloat] = [:]

    func clearDrop() { dragKey = nil; dropSlot = nil; dragPoll?.invalidate(); dragPoll = nil }
    private var dragPoll: Timer?

    /// Почали тягнути. Кінця перетягування без скидання SwiftUI не повідомляє — відпущена мишка знімає тінь і лінію.
    func startDrag(_ key: String) {
        dragKey = key; refused = false
        dragPoll?.invalidate()
        dragPoll = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, NSEvent.pressedMouseButtons & 1 == 0 else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { self.clearDrop() }
                self.dragPoll?.invalidate(); self.dragPoll = nil
            }
        }
    }
}

/// Макет «Налаштування → Модулі» (SetModules): ліворуч список (порядок = порядок вкладок і віджетів, перетягуванням),
/// у рядку — іконка, назва, версія, «шаблон/агент», опис · сфера, місця, попередження; праворуч — вибраний модуль:
/// права, «Налаштувати» / «Змінити словами», версії з відкатом, «Тред модуля», «Експорт», «Видалити».
/// Сама форма налаштувань модуля — у вкладці модуля (MOD-06, `ModuleSettingsPage`); колонка тут — лише опис, не ширша за 320.
/// SET-09: «Імпортувати… / + Попросити модуль» — у ряду заголовка «Модулі».
struct ModulesHeaderActions: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var importFlow = ModuleImportFlow.shared
    var body: some View {
        HStack(spacing: 8) {
            Button("Імпортувати…") { importFlow.open() }.buttonStyle(PillButtonStyle(height: 28))
                .help("Модуль від інших: файл .lebasemodule, посилання на репо або папка (MOD-11). Файл можна перетягнути у вікно")
            Button { SettingsOpener.goToApp { model.createModule() } } label: { Label("Попросити модуль", systemImage: "plus") }
                .buttonStyle(PillButtonStyle(height: 28))
        }
    }
}

/// Іконка рядка SET-09 — однакова для вбудованих і модулів: 28 pt у плитці (36 — лише в шапці деталей).
private struct ModuleRowIcon: View {
    let symbol: String
    let on: Bool
    var size: CGFloat = 28
    var body: some View {
        Image(systemName: symbol).font(.z(size: size * 0.46)).foregroundStyle(on ? Z.accentText : Z.faint)
            .frame(width: size, height: size)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: size * 0.28, style: .continuous))
    }
}

/// Ручка перетягування «⋮⋮».
private struct DragHandle: View {
    var body: some View {
        Text("⋮⋮").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.faint).tracking(-1.5).frame(width: 12)
            .accessibilityHidden(true)
    }
}

// SET-09, SET-09a, SET-09b
struct ModulesSettings: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var ui = ModulesUIState()
    @ObservedObject private var importFlow = ModuleImportFlow.shared
    /// Відкрити налаштування одразу на модулі (з вкладки чи віджета).
    nonisolated(unsafe) static var select: String?

    var body: some View {
        let tabbed = tabEntries, untabbed = untabbedEntries
        let selKey = ui.selected ?? "tab:tails"
        let builtin = selKey.hasPrefix("tab:") ? MainTab(key: String(selKey.dropFirst(4))) : nil
        let current = builtin == nil ? model.modules.first { $0.folder == selKey } : nil
        HStack(alignment: .top, spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                menuPreview
                StaleModuleRow()
                // SET-09b: вкладки — над межею (вбудовані й закріплені, до 3 модулів), під нею — «Модулі ▾».
                tabsList(tabbed: tabbed, builtin: builtin, current: current)
                // Без вкладки: лише блок на «Сьогодні» і/або ⌘K (і модулі з помилкою маніфесту).
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        Text("Без вкладки").font(.z(size: 13, weight: .semibold))
                        Text("блоки на «Сьогодні», ⌘K").font(.z(size: 12)).foregroundStyle(Z.muted)
                        Spacer()
                    }
                    .padding(EdgeInsets(top: 12, leading: 14, bottom: 6, trailing: 14))
                    if untabbed.isEmpty {
                        Text(model.modules.isEmpty
                             ? "Модулів поки немає. Попроси агента («хочу трекер звичок», «блок: дні до відпустки») або візьми шаблон під свою роль."
                             : "Усі модулі — вкладками.")
                            .font(.z(size: 12)).foregroundStyle(Z.muted).padding(EdgeInsets(top: 0, leading: 14, bottom: 12, trailing: 14))
                    }
                    ForEach(Array(untabbed.enumerated()), id: \.element.id) { i, e in
                        if i > 0 { Rectangle().fill(Z.hairline).frame(height: 1).padding(.horizontal, 8) }
                        row(e, selected: current?.folder == e.folder, key: nil)
                    }
                }
                .padding(.bottom, 4)
                .background(Z.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Z.hairline))
                SHint("⌘1…⌘9 ідуть за порядком вкладок; «Сьогодні» завжди ⌘1.")
                HStack(spacing: 10) {
                    Text("Зміни від агента").font(.z(size: 13)).foregroundStyle(Z.text2)
                    SSegmented(options: [("review", "«було → стане»"), ("auto", "одразу")], selection: Binding(
                        get: { UserDefaults.standard.string(forKey: "moduleChangeMode") ?? "review" },
                        set: { UserDefaults.standard.set($0, forKey: "moduleChangeMode"); model.objectWillChange.send() }))
                        .help("«Одразу» — нова версія без порівняння, якщо права не змінились; з новими правами — завжди «було → стане»")
                    Spacer()
                    Button("Шаблони під мою роль") { ui.showTemplates.toggle() }.buttonStyle(.plain).font(.z(size: 13, weight: .medium)).foregroundStyle(Z.accentText)
                        .popover(isPresented: $ui.showTemplates, arrowEdge: .bottom) { templates }
                }
            }
            .frame(maxWidth: .infinity)
            if let t = builtin, t != .today {
                builtinDetails(t).frame(width: 280)
            } else if let m = current?.manifest {
                details(m).frame(width: 280)
            }
        }
        .background { reorderShortcuts }
        .onAppear {
            if let s = Self.select { ui.selected = s; Self.select = nil }
            loadVersions()
            ModuleUsage.shared.seed(model.tabModules.map(\.id))
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { ModuleImportDrop.handle($0) }   // MOD-11: перетягнути .lebasemodule у вікно
        .sheet(isPresented: $importFlow.shown) { ModuleImportSheet().environmentObject(model) }
        .onChange(of: model.modules) { _, _ in loadVersions() }
        // ST-22: «Видалити модуль «…»?» з опцією «видалити і дані модуля (english/, 184 записи)».
        .sheet(isPresented: Binding(get: { ui.confirmDelete != nil }, set: { if !$0 { ui.confirmDelete = nil } })) {
            let id = ui.confirmDelete ?? ""
            let name = model.modules.first { $0.folder == id }?.manifest?.name ?? id
            let data = ui.deleteData
            let folders = data.map { $0.folders.map { "\($0)/" }.joined(separator: ", ") }
            ConfirmDialog(
                title: "Видалити модуль «\(name)»?",
                message: "Папка модуля і його скіл зникнуть з бази."
                    + (folders.map { " Дані в \($0) лишаться — їх можна видалити окремо." } ?? " Дані модуля (його файли в базі) лишаться.")
                    + " Відновити — з історії змін.",
                option: data.map { "видалити і дані модуля (\($0.summary))" },
                confirm: "Видалити",
                cancel: { ui.confirmDelete = nil }
            ) { withData in
                model.deleteModule(id, dataFiles: withData ? (data?.files ?? []) : [])
                ui.confirmDelete = nil; ui.selected = nil
            }
        }
    }

    // MARK: SET-09b — сортування з місцем вставки, межа закріплених, клавіатура

    /// Рядки списку вкладок за спільним порядком: вбудовані і модулі з вкладкою; розкладка на «над / під межею».
    private func tabLayout(_ tabbed: [AppModel.ModuleEntry]) -> ModuleMenu.Layout {
        let ids = Set(tabbed.map(\.folder))
        let rows = model.tabOrder.filter { k in MainTab(key: k) != nil || MenuTabs.moduleId(k).map(ids.contains) == true }
        let pinned = Set(tabbed.map(\.folder).filter { model.moduleState($0)?.pinned != false })
        return ModuleMenu.layout(rows: rows, pinned: pinned)
    }

    private func tabsList(tabbed: [AppModel.ModuleEntry], builtin: MainTab?, current: AppModel.ModuleEntry?) -> some View {
        let l = tabLayout(tabbed)
        let dragBelow = ui.dragKey.map(l.below.contains) == true
        // Межа підсвічується, коли рядок з «Модулі ▾» над нею (відпустиш — закріпиться).
        let overBoundary = dragBelow && ui.dropSlot != nil && ui.dropPinned
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("ВКЛАДКИ · ЗАКРІПЛЕНІ \(l.pinnedCount) / \(ModuleMenu.headerMax)").font(.z(size: 11, weight: .bold)).tracking(0.6).foregroundStyle(Z.muted)
                Spacer()
                Text("\(model.menuTabs.count) увімкнено").font(.z(size: 12)).foregroundStyle(Z.muted)
            }
            .padding(EdgeInsets(top: 12, leading: 14, bottom: 6, trailing: 14))
            if ui.refused {
                // SET-09b «Більше 3 закріплених».
                HStack(spacing: 10) {
                    Text("!").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.yellow)
                    Text(ModuleMenu.pinRefusal).font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.yellow.opacity(0.35)))
                .padding(.horizontal, 8).padding(.bottom, 6)
                .transition(Motion.rise())
            }
            builtinRow(.today, selected: false, key: nil, layout: l)
            ForEach(Array(l.above.enumerated()), id: \.element) { i, key in
                insertionLine(pinned: true, slot: i)
                Rectangle().fill(Z.hairline).frame(height: 1).padding(.horizontal, 8)
                tabRow(key, index: i, pinned: true, tabbed: tabbed, builtin: builtin, current: current, layout: l)
            }
            insertionLine(pinned: true, slot: l.above.count)
            boundary(highlight: overBoundary, layout: l)
            ForEach(Array(l.below.enumerated()), id: \.element) { i, key in
                if i > 0 { Rectangle().fill(Z.hairline).frame(height: 1).padding(.horizontal, 8) }
                insertionLine(pinned: false, slot: i)
                tabRow(key, index: i, pinned: false, tabbed: tabbed, builtin: builtin, current: current, layout: l)
            }
            if l.below.isEmpty {
                Text(tabbed.isEmpty ? "Модулі з вкладкою стануть тут, коли зʼявляться." : "Перетягни модуль сюди — він буде в «Модулі ▾», без ⌘N.")
                    .font(.z(size: 12)).foregroundStyle(Z.faint).padding(EdgeInsets(top: 2, leading: 14, bottom: 8, trailing: 14))
                    .onDrop(of: [.text], delegate: ReorderDrop(ui: ui, pinned: false, slot: 0, half: false, layout: l, apply: applyDrop))
            }
            if !l.below.isEmpty { insertionLine(pinned: false, slot: l.below.count) }
            if let n = ui.notice {
                HStack(spacing: 8) {
                    Circle().fill(Z.accent).frame(width: 6, height: 6)
                    Text(n).font(.z(size: 12))
                    if ui.undo != nil {
                        Text("·").foregroundStyle(Z.faint)
                        LinkButton(title: "Скасувати") { ui.undo?(); ui.undo = nil; ui.notice = nil }
                    }
                    Spacer()
                }
                .padding(EdgeInsets(top: 6, leading: 14, bottom: 8, trailing: 14))
                .transition(Motion.rise())
            }
        }
        .padding(.bottom, 4)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Z.hairline))
        .animation(Motion.move, value: l.rows)
        .animation(Motion.appear(), value: ui.dropSlot)
        .animation(Motion.appear(), value: ui.refused)
    }

    @ViewBuilder private func tabRow(_ key: String, index: Int, pinned: Bool, tabbed: [AppModel.ModuleEntry], builtin: MainTab?,
                                     current: AppModel.ModuleEntry?, layout l: ModuleMenu.Layout) -> some View {
        Group {
            if let t = MainTab(key: key) {
                builtinRow(t, selected: builtin == t, key: key, layout: l)
            } else if let id = MenuTabs.moduleId(key), let e = tabbed.first(where: { $0.folder == id }) {
                row(e, selected: current?.folder == id, key: key, layout: l)
            }
        }
        .background(GeometryReader { g in
            Color.clear.onAppear { ui.rowHeights[key] = g.size.height }.onChange(of: g.size.height) { _, h in ui.rowHeights[key] = h }
        })
        .opacity(ui.dragKey == key ? 0.35 : 1)   // тінь на старому місці
        .offset(y: ui.bounceKey == key ? -5 : 0)
        .onDrag {
            ui.startDrag(key)
            return NSItemProvider(object: "tab:\(key)" as NSString)
        } preview: {
            dragPreview(key, tabbed: tabbed)
        }
        .onDrop(of: [.text], delegate: ReorderDrop(ui: ui, pinned: pinned, slot: index, half: true, rowKey: key, layout: l, apply: applyDrop))
    }

    /// Піднятий рядок під курсором: помаранчева рамка, тінь, трохи нахилений.
    private func dragPreview(_ key: String, tabbed: [AppModel.ModuleEntry]) -> some View {
        let name = MainTab(key: key)?.title ?? MenuTabs.moduleId(key).flatMap { id in tabbed.first { $0.folder == id }?.manifest?.name } ?? key
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal").font(.z(size: 11)).foregroundStyle(Z.faint)
            Text(name).font(.z(size: 13, weight: .bold))
            if MenuTabs.moduleId(key) != nil { Text("модуль").font(.z(size: 11)).foregroundStyle(Z.muted) }
        }
        .padding(.horizontal, 12).frame(width: 260, height: 36, alignment: .leading)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Z.accent, lineWidth: 2))
        .shadow(color: .black.opacity(0.5), radius: 15, y: 14)
        .rotationEffect(.degrees(Motion.reduce ? 0 : -1))
    }

    /// Помаранчева лінія — місце вставки.
    @ViewBuilder private func insertionLine(pinned: Bool, slot: Int) -> some View {
        let on = ui.dragKey != nil && ui.dropSlot == slot && ui.dropPinned == pinned
        if on {
            HStack(spacing: 0) {
                Circle().fill(Z.accent).frame(width: 8, height: 8)
                Rectangle().fill(Z.accent).frame(height: 2)
            }
            .padding(.horizontal, 6).frame(height: 8)
            .transition(.opacity)
            .accessibilityHidden(true)
        }
    }

    /// Межа «закріплені / Модулі ▾»; підсвічена — «ВІДПУСТИ — ЗАКРІПИТИ».
    private func boundary(highlight: Bool, layout l: ModuleMenu.Layout) -> some View {
        let full = highlight && l.pinnedCount >= ModuleMenu.headerMax
        let tint = full ? Z.yellow : highlight ? Z.accentText : Z.faint
        return HStack(spacing: 8) {
            line(highlight, tint)
            Text(full ? "ЗАКРІПЛЕНО ВЖЕ \(ModuleMenu.headerMax)" : highlight ? "ВІДПУСТИ — ЗАКРІПИТИ" : "У «МОДУЛІ ▾»")
                .font(.z(size: 10, weight: .bold)).tracking(0.8).foregroundStyle(tint).fixedSize()
            line(highlight, tint)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .contentShape(Rectangle())
        .onDrop(of: [.text], delegate: ReorderDrop(ui: ui, pinned: true, slot: l.above.count, half: false, boundary: l.below.count, layout: l, apply: applyDrop))
        .accessibilityLabel("Межа: вище — вкладки, нижче — «Модулі ▾»")
    }

    @ViewBuilder private func line(_ solid: Bool, _ tint: Color) -> some View {
        if solid { Rectangle().fill(tint).frame(height: 1) }
        else { Rectangle().stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 3])).foregroundStyle(Z.line).frame(height: 1) }
    }

    /// Кнопки ↑↓ — на рядку у фокусі або під курсором.
    @ViewBuilder private func moveButtons(_ key: String, layout l: ModuleMenu.Layout) -> some View {
        if ui.hoverKey == key || selectionKey == key {
            HStack(spacing: 4) {
                Button("↑") { step(key, -1) }.buttonStyle(PillButtonStyle(height: 24)).help("Вгору (⌥⌘↑)").accessibilityLabel("Вгору")
                Button("↓") { step(key, 1) }.buttonStyle(PillButtonStyle(height: 24)).help("Вниз (⌥⌘↓)").accessibilityLabel("Вниз")
            }
            .padding(3)
            .background(Z.surface, in: Capsule())   // кнопки накривають текст рядка під собою
            .transition(.opacity)
        }
    }

    /// Ключ `MenuTabs` вибраного рядка (для ⌥⌘↑↓ і ⌥⌘P).
    private var selectionKey: String? {
        guard let s = ui.selected else { return nil }
        if s.hasPrefix("tab:") { return String(s.dropFirst(4)) }
        return tabEntries.contains { $0.folder == s } ? MenuTabs.moduleKey(s) : nil
    }

    /// ⌥⌘↑ / ⌥⌘↓ — на одну позицію, ⌥⌘P — закріпити / відкріпити (вибраний рядок).
    private var reorderShortcuts: some View {
        ZStack {
            Button("") { if let k = selectionKey { step(k, -1) } }.keyboardShortcut(.upArrow, modifiers: [.option, .command])
            Button("") { if let k = selectionKey { step(k, 1) } }.keyboardShortcut(.downArrow, modifiers: [.option, .command])
            Button("") { if let k = selectionKey { togglePin(k) } }.keyboardShortcut("p", modifiers: [.option, .command])
        }
        .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }

    private func step(_ key: String, _ d: Int) {
        let l = tabLayout(tabEntries)
        apply(ModuleMenu.step(key, by: d, layout: l, order: model.tabOrder), key: key)
    }

    private func togglePin(_ key: String) {
        let l = tabLayout(tabEntries)
        apply(ModuleMenu.togglePin(key, layout: l, order: model.tabOrder), key: key)
    }

    private func applyDrop(_ key: String, _ pinned: Bool, _ slot: Int) {
        let l = tabLayout(tabEntries)
        apply(ModuleMenu.drop(key, slot: slot, pinned: pinned, layout: l, order: model.tabOrder), key: key)
    }

    /// Результат перетягування / клавіш: новий порядок і закріплення; відмова — жовта плашка і «відскок».
    private func apply(_ r: ModuleMenu.Outcome, key: String) {
        ui.clearDrop()
        switch r {
        case .none: return
        case .refused:
            withMotion(Motion.appear()) { ui.refused = true }
            ui.bounceKey = key
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { withMotion(Motion.move) { ui.bounceKey = nil } }
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { withMotion(Motion.disappear()) { ui.refused = false } }
        case .moved(let order, let pin):
            ui.refused = false
            let before = model.config.tabs
            let id = MenuTabs.moduleId(key)
            let wasPinned = id.flatMap { model.moduleState($0)?.pinned } ?? true
            model.applyTabOrder(order, pin: pin.flatMap { p in id.map { ($0, p) } })
            guard let pin, let id else { return }
            let name = tabEntries.first { $0.folder == id }?.manifest?.name ?? id
            let m = model
            ui.undo = { m.restoreTabOrder(before, pin: (id, wasPinned)) }
            let n = model.shortcutNumber(module: id)
            show(pin ? "«\(name)» закріплено" + (n.map { " · ⌘\($0)" } ?? "") : "«\(name)» → Модулі ▾")
        }
    }

    private func show(_ text: String) {
        withMotion(Motion.appear()) { ui.notice = text }
        ui.noticeWork?.cancel()
        let u = ui
        let w = DispatchWorkItem { withMotion(Motion.disappear()) { u.notice = nil }; u.undo = nil }
        ui.noticeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: w)
    }

    /// Вбудований розділ у SET-09: що це, що зміниться, якщо вимкнути, де показується.
    struct Builtin {
        let about: String
        let summary: String
        let ifOff: [(String, String)]
        let places: [String]
    }

    static let builtinInfo: [MainTab: Builtin] = [
        .today: Builtin(about: "", summary: "завжди перша · вимкнути не можна", ifOff: [], places: []),
        .tails: Builtin(about: "Усі задачі з tasks.md за сферами: дедлайни, «чекаю», агенту.",
                        summary: "список задач · живить «Зараз» і Збір",
                        ifOff: [("«Сьогодні» → «Зараз»", "блок сховається; зустрічі й дедлайни — у «Календарі»"),
                                ("Збір", "знахідки-задачі підуть в Inbox замість хвостів"),
                                ("Агент", "не зможе ставити й закривати задачі; ⌥Space — без «Задачі»")],
                        places: ["вкладка", "блок «Зараз»", "⌘K", "⌥Space"]),
        // SET-09a: «Якщо вимкнути» для Агента, Мітів, Бази, Борди — булетами (заголовок порожній).
        .agent: Builtin(about: "Розмови з агентом, черга і історія запусків.",
                        summary: "вкладка розмов · сам агент працює завжди",
                        ifOff: [("", "вкладки «Агент» не буде; ⌥Space «Агенту» зникне"),
                                ("", "Збір працює далі — він не залежить від вкладки"),
                                ("", "треди і черга лишаються в базі")],
                        places: ["вкладка", "блок «Агент»", "⌘K", "біля камери"]),
        .meetings: Builtin(about: "Транскрипції і висновки зустрічей: суть, рішення, action items.",
                           summary: "транскрипції і висновки зустрічей",
                           ifOff: [("", "вкладки «Міти» не буде"),
                                   ("", "action items з мітів Збір кладе в Inbox")],
                           places: ["вкладка", "календар на «Сьогодні»", "⌘K"]),
        .base: Builtin(about: "Файли бази: дерево, пошук, нотатки, приватна зона.",
                       summary: "файли, пошук, нотатки",
                       ifOff: [("", "вкладки «База» не буде; ⌘⇧F відкриє Finder"),
                               ("", "файли нікуди не діваються")],
                       places: ["вкладка", "⌘⇧F", "⌘K"]),
        .board: Builtin(about: "Дошка задач команди з трекера (дамп Jira), за статусами і людьми.",
                        summary: "дошка задач з трекера",
                        ifOff: [("", "вкладки «Борда» не буде"),
                                ("", "статуси з трекера в Хвостах лишаються")],
                        places: ["вкладка", "⌘K"]),
    ]

    /// «Меню вийде так»: видимі вкладки в спільному порядку.
    /// «Меню:» (SET-09, 980 pt) — один ряд як у шапці: закріплені вкладки і «Модулі ▾ +N»; не влазить — останні йдуть у «+N».
    private var menuPreview: some View {
        let header = ModuleMenu.header(pinned: model.pinnedModuleTabs.map(\.id), all: model.tabModules.map(\.id), budget: ModuleMenu.headerMax, compact: false)
        let keys = model.menuTabs.filter { MenuTabs.moduleId($0).map(header.tabs.contains) ?? true }
        let shown = ["today"] + keys.filter { $0 != "today" }
        return HStack(spacing: 10) {
            Text("Меню:").font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize()
            ViewThatFits(in: .horizontal) {
                ForEach((1...max(1, shown.count)).reversed(), id: \.self) { n in
                    menuChips(Array(shown.prefix(n)), more: header.overflow.count + shown.count - n)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func menuChips(_ keys: [String], more: Int) -> some View {
        HStack(spacing: 2) {
            ForEach(keys, id: \.self) { key in
                if key == "today" {
                    Label("Сьогодні", systemImage: "lock").labelStyle(.titleAndIcon).font(.z(size: 12, weight: .semibold))
                        .padding(.horizontal, 8).frame(height: 24).fixedSize()
                        .background(Z.raised, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Z.accent, lineWidth: 1.5))
                } else if let t = MainTab(key: key) {
                    Text(t.title).font(.z(size: 12)).foregroundStyle(Z.text2).padding(.horizontal, 8).frame(height: 24).fixedSize()
                } else if let id = MenuTabs.moduleId(key), let m = model.tabModules.first(where: { $0.id == id }) {
                    Text(m.name).font(.z(size: 12)).foregroundStyle(Z.accentText).padding(.horizontal, 8).frame(height: 24).fixedSize()
                }
            }
            if more > 0 {
                HStack(spacing: 4) {
                    Text("Модулі ▾").font(.z(size: 12)).foregroundStyle(Z.text2)
                    Text("+\(more)").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.muted)
                        .padding(.horizontal, 5).frame(height: 16).background(Z.raised, in: Capsule())
                }
                .padding(.horizontal, 8).frame(height: 24).fixedSize()
            }
        }
        .padding(2)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Z.hairline))
    }

    /// Підказка: Борда вимкнена за замовчуванням без трекера; Міти — жовтим, поки немає джерела зустрічей (SET-12 «SET-09 · Міти»).
    private func connectHint(_ t: MainTab) -> String? {
        if t == .meetings { return model.hasMeetingsSource ? nil : "Зʼявиться сама, щойно підключиш джерело мітів (Granola, Google Meet)" }
        guard model.hiddenTabs.contains(t), model.config.tabs?.hidden == nil else { return nil }
        if t == .board, !model.hasTracker { return "Немає трекера — підключи Jira чи Linear у «Джерелах», і Борда увімкнеться" }
        return nil
    }

    // SET-09: рядок вбудованого розділу. `key` — ключ у списку SET-09b (nil — «Сьогодні», не рухається).
    private func builtinRow(_ t: MainTab, selected sel: Bool, key: String?, layout l: ModuleMenu.Layout) -> some View {
        let on = t == .today || !model.hiddenTabs.contains(t)
        let info = Self.builtinInfo[t]
        return HStack(alignment: .center, spacing: 10) {
            if t == .today { Image(systemName: "lock").font(.z(size: 10)).foregroundStyle(Z.faint).frame(width: 12) } else { DragHandle() }
            Text(model.shortcutNumber(t).map { "⌘\($0)" } ?? "").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.faint)
                .frame(width: 22, alignment: .leading)
            ModuleRowIcon(symbol: t.icon, on: on)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(t.title).font(.z(size: 13, weight: .semibold)).foregroundStyle(on ? Z.text : Z.muted).lineLimit(1)
                    Badge(text: "вбудований", tint: Z.faint)
                }
                if let s = info?.summary { Text(s).font(.z(size: 11)).foregroundStyle(Z.muted).lineLimit(1).truncationMode(.tail) }
                if let h = connectHint(t) {
                    Button { SettingsOpener.open(section: .sources) } label: {
                        Text(h).font(.z(size: 12)).foregroundStyle(Z.yellow).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
            // Вкладки, варіант A (30.11): Міти — лише за джерелом мітів, перемикача немає.
            if t != .today && t != .meetings {
                Toggle("", isOn: Binding(get: { on }, set: { v in model.setTabHidden(t, !v) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .help(t == .agent ? "Сховати вкладку «Агент». Сам агент працює далі — вимкнути його не можна" : "Вимкнути = сховати вкладку і команди; дані лишаються в базі")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        // ↑↓ поверх рядка, а не в ньому: інакше при наведенні текст стискається і ламається по літері.
        .overlay(alignment: .topTrailing) { if let key { moveButtons(key, layout: l).padding(.trailing, 64).padding(.top, 5) } }
        .background(sel ? Z.raised.opacity(0.7) : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(sel ? Z.accent : .clear, lineWidth: 1.5))
        .padding(.horizontal, 4)
        .contentShape(Rectangle())
        .onTapGesture { if t != .today { ui.selected = "tab:\(t.key)" } }
        .onHover { h in if let key { ui.hoverKey = h ? key : (ui.hoverKey == key ? nil : ui.hoverKey) } }
        .modifier(ReorderA11y(label: key.map { ModuleMenu.positionLabel(t.title, key: $0, layout: l) } ?? "\(t.title), позиція 1, завжди перша",
                              key: key, pinned: true, up: { if let key { step(key, -1) } }, down: { if let key { step(key, 1) } }, pin: nil))
    }

    // SET-09: деталі вбудованого розділу.
    private func builtinDetails(_ t: MainTab) -> some View {
        let info = Self.builtinInfo[t]
        let on = !model.hiddenTabs.contains(t)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ModuleRowIcon(symbol: t.icon, on: on, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title).font(.z(size: 15, weight: .bold))
                    Text("вбудований · " + (model.shortcutNumber(t).map { "вкладка ⌘\($0)" } ?? (on ? "вкладка" : "вимкнено")))
                        .font(.z(size: 11)).foregroundStyle(Z.muted)
                }
                Spacer(minLength: 0)
                if t != .meetings {
                    Toggle("", isOn: Binding(get: { on }, set: { v in model.setTabHidden(t, !v) })).toggleStyle(.switch).labelsHidden().controlSize(.small)
                }
            }
            if let a = info?.about { Text(a).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true) }
            Text("ЯКЩО ВИМКНУТИ").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint).padding(.top, 4)
            ForEach(Array((info?.ifOff ?? []).enumerated()), id: \.offset) { _, p in
                if p.0.isEmpty {
                    Text("· " + p.1).font(.z(size: 12)).foregroundStyle(Z.text2).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(p.0).font(.z(size: 13, weight: .medium))
                        Text(p.1).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text(t == .agent ? "Вимкнути агента не можна — лише сховати вкладку." : "Дані лишаються в базі — вимкнути не означає видалити. Увімкнути назад можна будь-коли.")
                .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Z.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            Text("ДЕ ПОКАЗУВАТИ").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint).padding(.top, 4)
            let places = info?.places ?? []
            HStack(spacing: 4) {
                ForEach(places.prefix(3), id: \.self) { p in
                    Text(p).font(.z(size: 11)).foregroundStyle(on ? Z.accentText : Z.faint).fixedSize().padding(.horizontal, 7).frame(height: 20)
                        .background(on ? Z.accent.opacity(0.14) : Z.raised, in: RoundedRectangle(cornerRadius: 6))
                }
                if places.count > 3 {
                    Text("+\(places.count - 3)").font(.z(size: 11)).foregroundStyle(Z.muted).padding(.horizontal, 6).frame(height: 20)
                        .background(Z.raised, in: RoundedRectangle(cornerRadius: 6)).help(places.dropFirst(3).joined(separator: ", "))
                }
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Z.hairline))
    }

    /// Модуль з вкладкою — у спільному списку; решта (лише блок / ⌘K, помилка маніфесту) — «Без вкладки».
    private func hasTab(_ e: AppModel.ModuleEntry) -> Bool {
        guard let m = e.manifest, m.placement.tab == true, m.panel != nil else { return false }
        return model.moduleState(e.folder)?.tab != false
    }
    private var tabEntries: [AppModel.ModuleEntry] { model.modules.filter(hasTab) }
    /// Без вкладки — у порядку з конфіга, далі решта.
    private var untabbedEntries: [AppModel.ModuleEntry] {
        let order = model.config.modules.map(\.id)
        return model.modules.filter { !hasTab($0) }
            .sorted { (order.firstIndex(of: $0.folder) ?? 999) < (order.firstIndex(of: $1.folder) ?? 999) }
    }

    /// `key` — «module:<id>» для рядка у «Вкладках в меню» (номер ⌘, перетягування в спільному порядку); nil — «Без вкладки».
    private func row(_ e: AppModel.ModuleEntry, selected sel: Bool, key: String?, layout l: ModuleMenu.Layout? = nil) -> some View {
        let st = model.moduleState(e.folder)
        let on = st?.enabled == true
        let m = e.manifest
        return HStack(alignment: .center, spacing: 10) {
            DragHandle().help("Перетягни, щоб змінити порядок")
            Text(key.flatMap { _ in model.shortcutNumber(module: e.folder).map { "⌘\($0)" } } ?? "").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.faint)
                .frame(width: 22, alignment: .leading)
            ModuleRowIcon(symbol: m?.icon ?? "puzzlepiece", on: on)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(m?.name ?? e.folder).font(.z(size: 13, weight: .semibold)).foregroundStyle(on ? Z.text : Z.text2).lineLimit(1)
                    if let m { versionLabel(m) }
                    if st == nil, m != nil { Badge(text: "новий", tint: Z.green) }
                    if m?.sync != nil { ModuleSyncDot(id: e.folder) }   // MOD-09
                }
                // SET-09 (980 pt): опис і сфера — один рядок з «…»; місця — лише в деталях.
                let sphere = m?.sphere.flatMap { code in model.spheres.first { $0.code == ProjectCode(code).normalized.code }?.title }
                Text([m?.description.flatMap { $0.isEmpty ? nil : $0 }, m == nil ? nil : (sphere ?? "усі сфери")].compactMap { $0 }.joined(separator: " · "))
                    .font(.z(size: 11)).foregroundStyle(Z.muted).lineLimit(1).truncationMode(.tail)
                if let w = warning(e, st) {
                    Button { w.action() } label: { Text(w.text).font(.z(size: 12)).foregroundStyle(w.red ? Z.red : Z.yellow).multilineTextAlignment(.leading) }
                        .buttonStyle(.plain).disabled(w.red)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(get: { on }, set: { v in model.setModule(e.folder) { $0.enabled = v } }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small).disabled(m == nil)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .overlay(alignment: .topTrailing) { if let key, let l { moveButtons(key, layout: l).padding(.trailing, 62).padding(.top, 5) } }
        .background(sel ? Z.raised.opacity(0.7) : .clear, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(sel ? Z.accent : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture { ui.selected = e.folder }
        .opacity(on || st == nil ? 1 : 0.75)
        .padding(.horizontal, 4)
        .onHover { h in if let key { ui.hoverKey = h ? key : (ui.hoverKey == key ? nil : ui.hoverKey) } }
        .modifier(OptionalTabDrag(module: key == nil ? e.folder : nil, model: model))
        .modifier(ReorderA11y(label: key.flatMap { k in l.map { ModuleMenu.positionLabel(m?.name ?? e.folder, key: k, layout: $0) } } ?? (m?.name ?? e.folder),
                              key: key, pinned: key.flatMap { k in l?.above.contains(k) } ?? false,
                              up: { if let key { step(key, -1) } }, down: { if let key { step(key, 1) } },
                              pin: key.map { k in { togglePin(k) } }))
    }

    /// Чипи місць: «вкладка ⌘7» (закріплена), «Сьогодні», «⌘K».
    private func placeChips(_ m: ModuleManifest, _ st: ModuleState?) -> [String] {
        var out: [String] = []
        let on = st?.enabled == true
        if m.placement.tab == true, st?.tab != false {
            // MOD-10: закріплений — вкладка з ⌘N, інакше — лише в «Модулі ▾».
            out.append(st?.pinned == false ? "Модулі ▾" : on ? model.shortcutNumber(module: m.id).map { "вкладка ⌘\($0)" } ?? "вкладка" : "вкладка")
        }
        if m.placement.today == true, st?.today != false { out.append("Сьогодні") }
        if !(m.commands ?? []).isEmpty, st?.commands != false { out.append("⌘K") }
        if ModuleZones.visible(m).contains(.menubar), st?.showsMenubar != false { out.append("menu bar") }
        return out
    }

    private struct Warning { let text: String; var red = false; let action: () -> Void }

    private func warning(_ e: AppModel.ModuleEntry, _ st: ModuleState?) -> Warning? {
        if let err = e.error { return Warning(text: err, red: true) {} }
        guard let m = e.manifest else { return nil }
        if let src = m.sync?.source, src.hasPrefix("mcp:"), let servers = model.mcpServers {
            let name = String(src.dropFirst(4)).lowercased()
            let found = servers.first { $0.name.lowercased().contains(name) || $0.title.lowercased().contains(name) }
            if found?.status != .connected {
                return Warning(text: "потрібен \((name.prefix(1).uppercased() + name.dropFirst())) — підключити в «Джерелах»") { SettingsOpener.open(section: .sources) }
            }
        }
        if m.net.isOn, st?.enabled != true {
            return Warning(text: "вимкнено: просить мережу — підтвердити") { model.setModule(m.id) { $0.enabled = true } }
        }
        let problems = m.problems(folder: e.folder)
        if !problems.isEmpty { return Warning(text: problems.joined(separator: "; "), red: true) {} }
        return nil
    }

    private var templates: some View {
        let role = model.config.about?.role
        let installed = Set(model.modules.compactMap { $0.manifest?.id })
        return VStack(alignment: .leading, spacing: 10) {
            // MOD-30–32: з коробки — готові, ставляться одразу, без агента.
            Text("З коробки").font(.z(size: 14, weight: .bold))
            Text("Готові — ставляться одразу, без агента; тексти пише агент синком.").font(.z(size: 12)).foregroundStyle(Z.muted)
            ForEach(BuiltinModules.all) { b in
                HStack(spacing: 10) {
                    Image(systemName: b.icon).foregroundStyle(Z.accentText).frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(b.name).font(.z(size: 13, weight: .semibold))
                        Text(b.about).font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                    Spacer()
                    if installed.contains(b.id) { Text("є").font(.z(size: 12)).foregroundStyle(Z.green) }
                    else { Button("Встановити") { ui.showTemplates = false; model.installBuiltinModule(b.id) } }
                }
            }
            Rectangle().fill(Z.hairline).frame(height: 1).padding(.vertical, 4)
            Text("Шаблони\(role.map { " · \($0)" } ?? "")").font(.z(size: 14, weight: .bold))
            Text("Модуль усе одно пише агент — під твою базу; спершу спитає, якщо треба.").font(.z(size: 12)).foregroundStyle(Z.muted)
            ForEach(ModuleTemplates.forRole(role)) { t in
                HStack(spacing: 10) {
                    Image(systemName: t.icon).foregroundStyle(Z.accentText).frame(width: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(t.name).font(.z(size: 13, weight: .semibold))
                        Text(t.about).font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                    Spacer()
                    if installed.contains(t.id) { Text("є").font(.z(size: 12)).foregroundStyle(Z.green) }
                    else {
                        Button("Створити") { ui.showTemplates = false; SettingsOpener.goToApp { model.createModule(t.prompt) } }
                    }
                }
            }
        }
        .padding(16).frame(width: 400)
    }


    /// MOD-11b: «модуль · v3»; імпортований, поки його не змінювали через агента, — бейдж «імпорт» · v4.
    @ViewBuilder private func versionLabel(_ m: ModuleManifest) -> some View {
        if m.origin == "import" {
            HStack(spacing: 5) {
                Badge(text: "імпорт", tint: Z.yellow)
                Text("· v\(m.version)").font(.z(size: 12)).foregroundStyle(Z.faint)
            }
        } else {
            Text("v\(m.version)").font(.z(size: 12)).foregroundStyle(Z.faint).fixedSize().help("модуль, версія \(m.version)")
        }
    }

    private func capabilities(_ m: ModuleManifest) -> AttributedString {
        func mono(_ t: String) -> AttributedString { var a = AttributedString(t); a.font = .z(size: 12, design: .monospaced); return a }
        var out = AttributedString(m.reads == m.writes ? "Читає і пише " : "Читає ")
        out += mono(m.reads.joined(separator: ", "))
        if m.reads != m.writes { out += AttributedString(" · пише "); out += mono(m.writes.isEmpty ? "нічого" : m.writes.joined(separator: ", ")) }
        if let c = m.commands, !c.isEmpty { out += AttributedString(" · команди "); out += mono(c.map(\.id).joined(separator: ", ")) }
        if let s = m.sync { out += AttributedString(" · синк \(s.every ?? "вручну") через \(s.source ?? "агента")") }
        out += AttributedString(" · мережа — \(m.net.label) · приватне — ніколи")
        return out
    }

    @ViewBuilder private func details(_ m: ModuleManifest) -> some View {
        let st = model.moduleState(m.id) ?? ModuleState(id: m.id)
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ModuleRowIcon(symbol: m.icon ?? "puzzlepiece", on: st.enabled, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(m.name).font(.z(size: 15, weight: .bold)).lineLimit(1)
                    versionLabel(m)
                }
                Spacer(minLength: 0)
                Toggle("", isOn: Binding(get: { st.enabled }, set: { v in model.setModule(m.id) { $0.enabled = v } }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
            }
            // Місця — один рядок, максимум 3, далі «+N».
            let places = placeChips(m, model.moduleState(m.id))
            if !places.isEmpty {
                HStack(spacing: 4) {
                    ForEach(places.prefix(3), id: \.self) { p in
                        Text(p).font(.z(size: 11)).foregroundStyle(st.enabled ? Z.accentText : Z.faint).fixedSize().padding(.horizontal, 7).frame(height: 20)
                            .background(st.enabled ? Z.accent.opacity(0.14) : Z.raised, in: RoundedRectangle(cornerRadius: 6))
                    }
                    if places.count > 3 {
                        Text("+\(places.count - 3)").font(.z(size: 11)).foregroundStyle(Z.muted).padding(.horizontal, 6).frame(height: 20)
                            .background(Z.raised, in: RoundedRectangle(cornerRadius: 6)).help(places.dropFirst(3).joined(separator: ", "))
                    }
                }
            }
            // ST-03c: той самий текст, що в порожньому стані й «?» (модулі з шаблону, з коробки, імпортовані).
            if let intro = SectionIntro.module(m) {
                VStack(alignment: .leading, spacing: 5) {
                    if !intro.what.isEmpty { Text(intro.what).font(.z(size: 13)).fixedSize(horizontal: false, vertical: true) }
                    Text(intro.from).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    ForEach(intro.hints, id: \.self) { h in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("→").foregroundStyle(Z.accentText)
                            Text(h).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                        }.font(.z(size: 12))
                    }
                }
            }
            Text(capabilities(m)).font(.z(size: 13)).foregroundStyle(Z.text2).lineSpacing(3)
            HStack(spacing: 8) {
                // MOD-06: форма — у вкладці модуля, відкрито ⚙ (головне вікно).
                Button("Налаштувати") { ModuleSettingsRoute.shared.openFromSettings(m.id, model: model) }
                    .buttonStyle(PillButtonStyle())
                    .help("Відкрити налаштування у вкладці модуля: що показувати, дані, синк")
                Button("Змінити словами") { openThread(m) }.buttonStyle(PillButtonStyle(primary: true))
            }
            if let g = moduleGroup(m, st) {
                Text("група «\(g)» · де показувати, дані й синк — у «Налаштувати»").font(.z(size: 12)).foregroundStyle(Z.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text("ВЕРСІЇ").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint).padding(.top, 4)
            let versions = ui.versions[m.id] ?? []
            VStack(spacing: 0) {
                if versions.isEmpty { Text("ще не збережено").font(.z(size: 12)).foregroundStyle(Z.muted).frame(maxWidth: .infinity, alignment: .leading) }
                let entries = ModuleVersions.group(versions.map { ($0.sha, $0.subject) }, current: m.version)
                ForEach(Array(entries.prefix(6).enumerated()), id: \.element.sha) { i, e in
                    let v = "v\(e.version)", subject = e.title
                    HStack(spacing: 10) {
                        Text(v).font(.z(size: 12)).foregroundStyle(Z.faint).frame(width: 26, alignment: .leading)
                        Text(subject).font(.z(size: 13)).lineLimit(1).help(subject)
                        Spacer()
                        if i == 0 { Text("поточна").font(.z(size: 12)).foregroundStyle(Z.green) }
                        else { LinkButton(title: "відкотити") { model.revertModule(m.id, to: e.sha) } }
                    }
                    .padding(.vertical, 7)
                    .overlay(alignment: .bottom) { if i < min(entries.count, 6) - 1 { Rectangle().fill(Z.hairline).frame(height: 1) } }
                }
            }
            Color.clear.frame(height: 4)
            HStack(spacing: 8) {
                Button("Тред модуля") { openThread(m) }.help("Запити на зміни, кроки агента, «було → стане»")
                Button("Експортувати…") { model.exportModule(m.id) }.help(".lebasemodule: маніфест, код і README — без даних, твоїх налаштувань і секретів")
                Spacer()
                Button("Видалити…") {
                    ui.deleteData = ModuleData.removal(m, lebase: model.lebase.root)
                    ui.confirmDelete = m.id
                }.buttonStyle(.plain).foregroundStyle(Z.red).font(.z(size: 13))
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Z.hairline))
    }

    /// Група в «Модулі ▾» (MOD-10b) — задається у формі модуля.
    private func moduleGroup(_ m: ModuleManifest, _ st: ModuleState) -> String? {
        guard m.placement.tab == true, m.panel != nil else { return nil }
        let kind = m.sphere.flatMap { c in model.spheres.first { $0.code == ProjectCode(c).normalized.code }?.kind }
        return ModuleMenu.group(override: st.group, manifest: m.group, sphereKind: kind)
    }

    /// «Змінити словами» / «Тред модуля»: вкладка модуля з тредом праворуч (там же поле, «було → стане», версії).
    private func openThread(_ m: ModuleManifest) {
        SettingsOpener.goToApp {
            if model.moduleState(m.id)?.enabled != true { model.setModule(m.id) { $0.enabled = true } }
            model.openModule(m.id)
            model.moduleEditing = true
        }
    }

    private func loadVersions() {
        let ids = model.modules.compactMap { $0.manifest?.id }
        let root = model.lebase.root
        Task.detached {
            var out: [String: [GitCommit]] = [:]
            for id in ids { out[id] = (try? Git.fileHistory(".lebase/modules/\(id)", repo: root, limit: 20)) ?? [] }
            await MainActor.run { ui.versions = out }
        }
    }
}

/// Перетягування в «Без вкладки» — порядок модулів у конфігу («mod:<id>», `moveModule`). Вкладки — `ReorderDrop` (SET-09b).
private struct OptionalTabDrag: ViewModifier {
    let module: String?
    let model: AppModel

    func body(content: Content) -> some View {
        if let module {
            content
                .onDrag { NSItemProvider(object: "mod:\(module)" as NSString) }
                .onDrop(of: [.text], isTargeted: nil) { providers in
                    _ = providers.first?.loadObject(ofClass: NSString.self) { obj, _ in
                        guard let str = obj as? String, str.hasPrefix("mod:") else { return }
                        DispatchQueue.main.async { model.moveModule(String(str.dropFirst(4)), before: module) }
                    }
                    return true
                }
        } else {
            content
        }
    }
}

/// SET-09b: ціль перетягування — рядок зони (верхня половина — лінія над ним, нижня — під ним) або межа
/// (верхня половина — останнім над межею, нижня — першим під нею). Сам перенос — `ModuleMenu.drop`.
private struct ReorderDrop: DropDelegate {
    let ui: ModulesUIState
    let pinned: Bool
    let slot: Int
    /// Рядок: ділити на половини; межа / порожня зона — ні.
    let half: Bool
    /// Для межі: скільки рядків під нею (нижня половина межі — `slot: 0` під межею).
    var boundary: Int? = nil
    /// Рядок-ціль — його висота з `ui.rowHeights`.
    var rowKey: String? = nil
    let layout: ModuleMenu.Layout
    let apply: (String, Bool, Int) -> Void

    @MainActor private func target(_ info: DropInfo) -> (Bool, Int) {
        if boundary != nil { return info.location.y < 14 ? (true, slot) : (false, 0) }
        guard half else { return (pinned, slot) }
        let h = rowKey.flatMap { ui.rowHeights[$0] } ?? 56
        return (pinned, info.location.y < h / 2 ? slot : slot + 1)
    }

    func dropEntered(info: DropInfo) { update(info) }
    func dropUpdated(info: DropInfo) -> DropProposal? { update(info); return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) {}

    @MainActor private func update(_ info: DropInfo) {
        let (p, s) = target(info)
        if ui.dropPinned != p { ui.dropPinned = p }
        if ui.dropSlot != s { ui.dropSlot = s }
    }

    func performDrop(info: DropInfo) -> Bool {
        let (p, s) = target(info)
        guard let key = ui.dragKey else { return false }
        apply(key, p, s)
        return true
    }
}

/// SET-09b VoiceOver: «Англійська, позиція 4 з 7, у Модулі ▾» і дії «Вгору / Вниз / Закріпити».
private struct ReorderA11y: ViewModifier {
    let label: String
    let key: String?
    let pinned: Bool
    let up: () -> Void
    let down: () -> Void
    let pin: (() -> Void)?

    func body(content: Content) -> some View {
        if key != nil {
            content
                .accessibilityElement(children: .contain)
                .accessibilityLabel(label)
                .accessibilityAction(named: "Вгору", up)
                .accessibilityAction(named: "Вниз", down)
                .accessibilityAction(named: pinned ? "Відкріпити" : "Закріпити") { pin?() }
        } else {
            content
        }
    }
}

extension AppModel {
    /// SET-09b: новий порядок вкладок і, якщо модуль перейшов межу, його закріплення — одним записом конфіга.
    func applyTabOrder(_ order: [String], pin: (id: String, on: Bool)?) {
        updateConfig { c in
            var t = c.tabs ?? LebaseConfig.Tabs()
            t.order = order
            c.tabs = t
            if let pin {
                if let i = c.modules.firstIndex(where: { $0.id == pin.id }) {
                    c.modules[i].pinned = pin.on
                    if pin.on { c.modules[i].tab = true }
                } else {
                    c.modules.append(ModuleState(id: pin.id, pinned: pin.on))
                }
            }
        }
    }

    /// «Скасувати» в SET-09b: повернути порядок і закріплення як було.
    func restoreTabOrder(_ tabs: LebaseConfig.Tabs?, pin: (id: String, on: Bool)) {
        updateConfig { c in
            c.tabs = tabs
            if let i = c.modules.firstIndex(where: { $0.id == pin.id }) { c.modules[i].pinned = pin.on }
        }
    }
}
