import SwiftUI
import ZvodCore

struct MainWindow: View {
    @EnvironmentObject var model: AppModel
    /// Підкладка вибраної вкладки одна на всі: при перемиканні вона переїжджає (matchedGeometryEffect).
    @Namespace private var tabNS
    /// Повний екран: «світлофора» немає — вкладки від лівого краю. MAIN-31: виїхав при наведенні вгорі поверх шапки —
    /// стає ліворуч від кнопки виходу, шапка зсувається на 70 pt тим самим рухом (`TitlebarRevealWatcher`). Якщо смуга
    /// title bar стоїть над вмістом (`fullScreenTopInset` > 0), «світлофор» шапку не перекриває — зсуву немає.
    @ObservedObject private var chrome = WindowChrome.shared
    private var trafficLightsInset: CGFloat {
        guard chrome.fullScreen else { return 96 }
        return chrome.titlebarRevealed && chrome.fullScreenTopInset == 0 ? 82 : 12
    }

    /// Висота title bar вікна зі стилем toolbar `.unified`: верхня панель займає саме її, щоб вкладки були на рівні «світлофора».
    static let titleBarHeight: CGFloat = 52

    @StateObject private var bands = WindowBands()

    var body: some View {
        GeometryReader { geo in
            // ST-20: пороги з гістерезисом і 300 мс тиші — під час ресайзу вигляд не скаче.
            let style = model.navStyle == .auto ? (bands.belowAuto(geo.size.width) ? .tabs : .sidebar) : model.navStyle
            // Макет «Розмір вікна»: < 1100 — компакт (вкладки іконками, одна колонка), незалежно від вибору навігації.
            let compact = bands.belowCompact(geo.size.width)
            VStack(spacing: 0) {
                Group {
                    if style == .tabs { topBar(compact: compact, width: geo.size.width) } else { toolBar(style) }
                }
                .zIndex(1)
                HStack(spacing: 0) {
                    if style != .tabs { SideNav(compact: style == .icons || compact) }
                    mainArea
                }
            }
            .environment(\.compactLayout, compact)
            .onChange(of: geo.size.width) { _, w in bands.update(w) }
        }
        // У повному екрані смуга title bar лишається поверх контенту — вкладки під нею (MainWindowController).
        .padding(.top, chrome.fullScreen ? chrome.fullScreenTopInset : 0)
        .ignoresSafeArea(.container, edges: .top)
        .frame(minWidth: 760, minHeight: 520)
        .background(Z.window)
        .foregroundStyle(Z.text)
        .tint(Z.accent)
        .buttonStyle(PillButtonStyle())   // кнопки без власного стилю — пігулки v2
        .background(shortcuts)
        // MOD-21a: задача агенту від модуля — лише після підтвердження; «Скасувати» типова (ST-22).
        .sheet(item: Binding(get: { model.moduleAgentAsk }, set: { if $0 == nil { model.answerModuleAgent(false) } })) { r in
            ModuleAgentAskDialog(request: r, cancel: { model.answerModuleAgent(false) }) { model.answerModuleAgent(true, trust: $0) }
        }
    }

    private var mainArea: some View {
            ZStack(alignment: .bottom) {
                // ST-02a: помилки — неблокуюча картка під шапкою, над вмістом будь-якої вкладки.
                VStack(spacing: 0) { ErrorCardStrip(); content }
                if model.base.searchShown {
                    BaseSearchOverlay(base: model.base).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                PaletteHost(state: model.palette)
                if let t = model.toast, !model.settingsKey {
                    Toast(text: t, action: model.toastAction, extra: model.toastExtra).padding(.bottom, 18).transition(Motion.slide(.bottom))
                        .onHover { model.pauseToast($0) }   // MAIN-41b
                }
            }
            .animation(Motion.appear(0.2), value: model.toast)
            .modifier(ContentWidthCap())
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
    }

    /// Тулбар варіанта з бічною панеллю: сайдбар, назад/вперед, назва по центру, синхр., ↻, «Додати», ⚙.
    private func toolBar(_ style: NavStyle) -> some View {
        HStack(spacing: 4) {
            exitFullScreenButton
            Button { model.navStyle = style == .icons ? .sidebar : .icons } label: { Image(systemName: "sidebar.left") }
                .buttonStyle(IconButtonStyle()).help(style == .icons ? "Розгорнути панель" : "Згорнути до іконок")
            Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                .buttonStyle(IconButtonStyle()).disabled(model.tabBack.isEmpty).help("Назад")
            Button { model.goForward() } label: { Image(systemName: "chevron.right") }
                .buttonStyle(IconButtonStyle()).disabled(model.tabForward.isEmpty).help("Вперед")
            Spacer(minLength: 8)
            SandboxChip()
            sectionHelp
            HealthChip()
            syncButton
            ZvodkaButton()
            Button { QuickPanelController.shared.show() } label: {
                Label("Додати", systemImage: "plus").labelStyle(.titleAndIcon)
            }
            .buttonStyle(PillButtonStyle(primary: true, height: 30))
            .help("⌥Space")
            Button { SettingsOpener.open() } label: { Image(systemName: "gearshape") }
                .buttonStyle(IconButtonStyle()).help("Налаштування (⌘,)").accessibilityLabel("Налаштування")
        }
        .overlay { Text(model.tab.title).font(.z(size: 13, weight: .semibold)).allowsHitTesting(false) }
        .padding(.leading, trafficLightsInset - 4).padding(.trailing, 12)
        .frame(height: MainWindow.titleBarHeight)
        .background(Z.window)
        .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    private var syncButton: some View { SyncIndicator() }

    /// ST-03b (2): «?» — поповер з текстом розділу (ST-03c), той самий, що в порожньому стані.
    @ViewBuilder private var sectionHelp: some View {
        if let intro = SectionIntro.of(model.tab.key) ?? moduleIntro { SectionHelpButton(intro: intro).id(intro.id) }
    }

    /// ST-03b: «?» і в модуля з шаблону / імпорту — текст з маніфесту (`SectionIntro.module`).
    private var moduleIntro: SectionIntro? {
        guard let id = model.moduleShown, let m = model.modules.first(where: { $0.folder == id })?.manifest else { return nil }
        return SectionIntro.module(m)
    }

    // MAIN-31
    /// Повний екран: «світлофора» не видно, поки курсор не біля самого верху (а з menu bar, що не ховається, — майже
    /// ніколи, 10.11) — тож вихід з повного екрана кнопкою першою в шапці. Згорнути в повному екрані macOS не дає.
    /// Поза повним екраном кнопки немає.
    @ViewBuilder private var exitFullScreenButton: some View {
        if chrome.fullScreen {
            Button { MainWindowController.shared.toggleFullScreen() } label: { Image(systemName: "arrow.down.right.and.arrow.up.left") }
                .buttonStyle(IconButtonStyle(size: 28))
                .help("Вийти з повного екрана · ⌃⌘F")
                .accessibilityLabel("Вийти з повного екрана")
        }
    }

    private func topBar(compact: Bool, width: CGFloat = 1280) -> some View {
        HStack(spacing: 8) {
            exitFullScreenButton
            HStack(spacing: 2) {
                // SET-09: вбудовані й модулі — у спільному порядку. Макет «Багато модулів»: модулі вкладками, поки влазять
                // (по ~130 pt, до 3), решта — у «Модулі ▾».
                let budget = compact ? 0 : max(0, min(3, Int((width - (model.agent.isRunning ? 1290 : 1220)) / 150)))
                ForEach(model.menuTabs, id: \.self) { key in
                    if let tab = MainTab(key: key) { tabButton(tab, compact: compact) }
                    else if let id = MenuTabs.moduleId(key) { ModuleTabs(compact: compact, maxPinned: budget, only: id) }
                }
                ModuleTabs(compact: compact, maxPinned: budget, overflowOnly: true)
                TabsMoreMenu()
            }
            .padding(3)
            .background(Z.sidebar, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            // Лише смуга вкладок: вміст вікна перемикається без анімації, і ⌘1–6 теж пливуть.
            .animation(Motion.tab, value: model.tab)

            Spacer(minLength: 8)

            Button { model.onlyFocus.toggle() } label: {
                Text(compact ? (model.onlyFocus ? "✓" : "◎") : model.onlyFocus ? "✓ \(model.sphereTitle(model.focusProject))" : model.sphereTitle(model.focusProject))
                    .font(.z(size: 12, weight: model.onlyFocus ? .semibold : .medium))
                    .padding(.horizontal, 12).frame(height: 30)
                    .foregroundStyle(model.onlyFocus ? Z.accentText : Z.text2)
                    .background(model.onlyFocus ? Z.accent.opacity(0.14) : .clear, in: Capsule())
                    .overlay(Capsule().strokeBorder(model.onlyFocus ? Z.accent.opacity(0.45) : Z.line))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("\(model.focusLabel) · ⌘⇧S")

            SandboxChip()
            sectionHelp
            HealthChip()

            SyncIndicator()

            ZvodkaButton()

            Button { QuickPanelController.shared.show() } label: {
                if compact { Image(systemName: "plus") } else { Label("Додати", systemImage: "plus").labelStyle(.titleAndIcon) }
            }
            .buttonStyle(PillButtonStyle(primary: true, height: 30))
            .help("Додати · ⌥Space")
            .accessibilityLabel("Додати")

            Button { SettingsOpener.open() } label: { Image(systemName: "gearshape") }
                .buttonStyle(IconButtonStyle())
                .help("Налаштування (⌘,)")
                .accessibilityLabel("Налаштування")
        }
        .padding(.leading, trafficLightsInset).padding(.trailing, 12)   // «світлофор» закінчується на 79 pt
        .frame(height: MainWindow.titleBarHeight)
        .background(Z.window)
    }

    private func tabButton(_ tab: MainTab, compact: Bool) -> some View {
        let sel = model.tab == tab && model.moduleShown == nil && !model.moduleCreateShown && !model.inboxShown && model.zvodkaShown == nil
        return Button { model.moduleShown = nil; model.tab = tab } label: {
            HStack(spacing: 6) {
                Image(systemName: tab.icon).font(.z(size: 12, weight: .medium))
                    .foregroundStyle(sel ? Z.accentText : Z.muted)
                if !compact { Text(tab.title).fixedSize() }
                if !compact, let c = tabCount(tab) {
                    Text("\(c)").font(Z.mono).foregroundStyle(sel ? Z.accentText : Z.faint).fixedSize()
                        .contentTransition(.numericText()).animation(Motion.appear(), value: c)   // ST-30: лічильник перегортається
                }
                if tab == .agent, let dot = agentDot {
                    Circle().fill(dot).frame(width: 6, height: 6)
                }
                if tab == .agent, model.agent.isRunning, let c = model.agent.current {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(model.agent.elapsedLabel(c, now: ctx.date)).font(Z.mono).foregroundStyle(Z.faint).fixedSize()
                    }
                }
            }
            .font(.z(size: 13, weight: sel ? .semibold : .medium))
            .foregroundStyle(sel ? Z.text : Z.text2)
            .padding(.horizontal, 12).frame(height: 30)
            .background {
                if sel {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Z.raised)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Z.accent, lineWidth: 2))
                        .matchedGeometryEffect(id: "selectedTab", in: tabNS)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Скорочення 30.11 (вкладки, A): свої вкладки — лише «Перемістити»; «Сьогодні» завжди перша.
        .contextMenu {
            if tab != .today {
                Button("Перемістити ліворуч") { model.shiftTab(tab.key, by: -1) }
                Button("Перемістити праворуч") { model.shiftTab(tab.key, by: 1) }
            }
        }
        .modifier(TabReorder(key: tab.key))
        .help("\(tab.title)\(model.shortcutNumber(tab).map { " · ⌘\($0)" } ?? "")\(tab == .agent ? " · \(model.agent.statusLine)" : "")")
        .accessibilityLabel(tabCount(tab).map { "\(tab.title), \($0)" } ?? tab.title)
        .accessibilityAddTraits(sel ? .isSelected : [])
    }

    private func tabCount(_ tab: MainTab) -> Int? { model.tabCount(tab) }

    private var agentDot: Color? { model.agentDot }

    @ViewBuilder private var content: some View {
        if let z = model.zvodkaShown {
            ZvodkaPage(entryId: z)
        } else if model.moduleCreateShown {
            ModuleCreatePage(agent: model.agent)
        } else if model.inboxShown {
            InboxPage()
        } else if let id = model.moduleShown, let m = model.tabModules.first(where: { $0.id == id }) ?? model.enabledModules.first(where: { $0.id == id })
                    ?? model.newModules.first(where: { $0.id == id })   // MOD-02 «Спершу подивитись»: новий, ще не ввімкнений
                    ?? (ModuleSettingsRoute.shared.settingsFor == id ? model.modules.first(where: { $0.folder == id })?.manifest : nil) {   // MOD-06: налаштування вимкненого
            ModulePage(manifest: m)
        } else {
            tabContent
        }
    }

    @ViewBuilder private var tabContent: some View {
        switch model.tab {
        case .today: TodayView()
        case .tails: TailsView(tails: model.tails)
        case .board: BoardView(board: model.board)
        case .agent: AgentView(agent: model.agent)
        case .meetings: MeetingsView(state: model.meetingsState)
        case .base: BaseView(base: model.base)
        }
    }

    /// Невидимі кнопки з шорткатами: вікно без власного меню (LSUIElement), тож ⌘1–6, ⌘⇧S, ⌘⇧F, ⌘P, ⌘, живуть тут.
    /// ⌘⇧S, ⌘K, ⌘⇧F, ⌘⌥S і модифікатори ⌘1…⌘9 змінюються в Налаштування → Клавіші (`HotKeys.AppShortcut`).
    private var shortcuts: some View {
        Group {
            // ⌘1…⌘9 — за спільним порядком вкладок (вбудовані й модулі, SET-09), без пропусків.
            ForEach(Array(model.menuTabs.prefix(9).enumerated()), id: \.element) { i, key in
                Button("") {
                    if let id = MenuTabs.moduleId(key) { model.openModule(id) }
                    else if let t = MainTab(key: key) { model.moduleShown = nil; model.tab = t }
                }.keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: HotKeys.shared.tabModifiers)
            }
            Button("") { if model.moduleShown != nil { model.moduleEditing.toggle() } }.keyboardShortcut("e", modifiers: .command)
            Button("") { FeedbackWindow.show() }.keyboardShortcut("/", modifiers: [.command, .shift])
            Button("") { model.onlyFocus.toggle() }.keyboardShortcut(HotKeys.shared.keyboardShortcut(.focus))
            Button("") { model.base.loadIfNeeded(root: model.lebase.root); model.palette.shown.toggle() }.keyboardShortcut(HotKeys.shared.keyboardShortcut(.palette))
            Button("") { model.navStyle = model.navStyle.next; model.showToast("Навігація: \(model.navStyle.title.lowercased())") }
                .keyboardShortcut(HotKeys.shared.keyboardShortcut(.nav))
            Button("") { model.base.loadIfNeeded(root: model.lebase.root); model.base.showSearch() }.keyboardShortcut(HotKeys.shared.keyboardShortcut(.search))
            Button("") { model.tab = .base; model.base.focusNameTick += 1 }.keyboardShortcut("p", modifiers: .command)
            Button("") { PrivateZone.shared.lock() }.keyboardShortcut("l", modifiers: .command)   // MAIN-06a: ⌘L закриває зону звідусіль
            Button("") { SettingsOpener.open() }.keyboardShortcut(",", modifiers: .command)
            Button("") { QuickPanelController.shared.show() }.keyboardShortcut("n", modifiers: .command)
            Button("") { model.reload() }.keyboardShortcut("r", modifiers: .command)
            Button("") { NSApp.keyWindow?.orderOut(nil) }.keyboardShortcut("w", modifiers: .command)
            Button("") { NSApp.terminate(nil) }.keyboardShortcut("q", modifiers: .command)
        }
        .frame(width: 0, height: 0).opacity(0)
    }
}

/// Біля ⚙︎: запустити /zvodka; крутиться, поки зводка працює або стоїть у черзі.
/// Жовтий чип «пісочниця», коли база — тестова (`AppModel.isSandbox`): щоб не сплутати зі справжньою.
// ModuleTabs і ModuleNavItems (MOD-10, MOD-10a) — у ModuleMenuView.swift.

// MARK: - Вкладки, варіант A (скорочення 30.11, дошка SlimTabsA)

/// Куди зараз тягнуть вкладку — для акцентної риски місця вставки.
@MainActor
final class TabDragState: ObservableObject {
    static let shared = TabDragState()
    @Published var over: String?
}

/// Перетягування вкладки: тягнеш будь-яку, крім «Сьогодні»; кинув на вкладку — стає перед нею (`MenuTabs.moving`),
/// на «⋯» — у кінець. Місце вставки — акцентна риска зліва від вкладки, над якою тримаєш.
struct TabReorder: ViewModifier {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var drag = TabDragState.shared
    let key: String
    func body(content: Content) -> some View {
        content
            .overlay(alignment: .leading) {
                if drag.over == key {
                    RoundedRectangle(cornerRadius: 1).fill(Z.accent).frame(width: 2, height: 22).offset(x: -2).allowsHitTesting(false)
                }
            }
            .modifier(TabDragSource(key: key))
            .onDrop(of: [.text], isTargeted: Binding(get: { drag.over == key }, set: { on in
                if on { drag.over = key } else if drag.over == key { drag.over = nil }
            })) { providers in
                drag.over = nil
                return TabReorder.take(providers) { dragged in
                    withMotion(Motion.move) { model.moveTab(dragged, before: key) }
                }
            }
    }

    /// Ключ вкладки з перетягнутого тексту `tab:<ключ>`.
    static func take(_ providers: [NSItemProvider], _ apply: @escaping @MainActor (String) -> Void) -> Bool {
        guard let p = providers.first else { return false }
        _ = p.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, s.hasPrefix("tab:") else { return }
            let k = String(s.dropFirst(4))
            DispatchQueue.main.async { MainActor.assumeIsolated { apply(k) } }
        }
        return true
    }
}

/// «Сьогодні» не тягнеться.
private struct TabDragSource: ViewModifier {
    let key: String
    func body(content: Content) -> some View {
        if key == MenuTabs.today { content } else { content.onDrag { NSItemProvider(object: "tab:\(key)" as NSString) } }
    }
}

/// «⋯» праворуч від вкладок: модулі з коробки галочками (зняти — сховати вкладку, «додати» — поставити без агента),
/// «СВОЇ» — лише якщо є, внизу — «Свої модулі — у Лабораторії ›». Сюди ж можна кинути вкладку — стане останньою.
struct TabsMoreMenu: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var drag = TabDragState.shared
    private static let endKey = "⋯end"

    var body: some View {
        let installed = model.modules.compactMap(\.manifest)
        let builtinIds = Set(BuiltinModules.all.map(\.id))
        let own = installed.filter { !builtinIds.contains($0.id) && $0.placement.tab == true && $0.panel != nil && model.moduleState($0.id)?.enabled == true }
        Menu {
            Section("Модулі з коробки") {
                ForEach(BuiltinModules.all, id: \.id) { b in
                    let has = installed.contains { $0.id == b.id } && model.moduleState(b.id)?.enabled == true
                    if has {
                        Toggle(b.name, isOn: Binding(get: { model.moduleHasTab(b.id) }, set: { model.setModuleTabShown(b.id, $0) }))
                    } else {
                        Button(b.name + " — додати") { model.setModuleTabShown(b.id, true) }
                    }
                }
            }
            if !own.isEmpty {
                Section("Свої") {
                    ForEach(own, id: \.id) { m in
                        Toggle(m.name, isOn: Binding(get: { model.moduleHasTab(m.id) }, set: { model.setModuleTabShown(m.id, $0) }))
                    }
                }
            }
            Divider()
            Button("Свої модулі — у Лабораторії ›") { SettingsOpener.open(section: .modules) }
        } label: {
            Image(systemName: "ellipsis").font(.z(size: 13, weight: .medium)).foregroundStyle(Z.muted)
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help("Які модулі показувати вкладками")
        .accessibilityLabel("Вкладки модулів")
        .overlay(alignment: .leading) {
            if drag.over == Self.endKey {
                RoundedRectangle(cornerRadius: 1).fill(Z.accent).frame(width: 2, height: 22).offset(x: -2).allowsHitTesting(false)
            }
        }
        .onDrop(of: [.text], isTargeted: Binding(get: { drag.over == Self.endKey }, set: { on in
            if on { drag.over = Self.endKey } else if drag.over == Self.endKey { drag.over = nil }
        })) { providers in
            drag.over = nil
            return TabReorder.take(providers) { k in withMotion(Motion.move) { model.moveTabToEnd(k) } }
        }
    }
}

/// Палітра ⌘K поверх розділу; окремий ObservableObject, щоб набір у полі не перемальовував усе вікно.
struct PaletteHost: View {
    @ObservedObject var state: PaletteState
    var body: some View {
        if state.shown { CommandPalette(state: state).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top) }
    }
}

private struct CompactLayoutKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// Вікно вужче за 1100 pt: одна колонка, вкладки іконками.
    var compactLayout: Bool {
        get { self[CompactLayoutKey.self] }
        set { self[CompactLayoutKey.self] = newValue }
    }
}

struct SandboxChip: View {
    @EnvironmentObject var model: AppModel
    var body: some View {
        if model.isSandbox {
            Text("тестова база").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.yellow)
                .padding(.horizontal, 8).frame(height: 22)
                .overlay(Capsule().strokeBorder(Z.yellow.opacity(0.5)))
                .help(model.lebase.root.path)
        }
    }
}

/// Індикатор у шапці (макет «Офлайн»): «● 1 хв» — автосинк (клік — історія змін); без мережі — жовта плашка «офлайн»;
/// мережа повернулась — кілька секунд «відправляю N…».
struct SyncIndicator: View {
    @EnvironmentObject var model: AppModel

    /// «Остання синхронізація хвилину тому» або стан синку словами («не запушено 2» тощо).
    private var syncSpoken: String {
        let l = model.syncLabel(now: Date())
        guard l.hasPrefix("синхр."), let d = model.sync?.lastPush ?? model.sync?.lastCommit else { return "Синхронізація: \(l)" }
        return "Остання синхронізація \(SpokenAgo.phrase(d))"
    }

    var body: some View {
        Button { HistoryController.show() } label: {
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                Group {
                    if !model.network.isOnline {
                        HStack(spacing: 6) {
                            Image(systemName: "wifi.slash").font(.z(size: 11))
                            Text("офлайн").font(.z(size: 12, weight: .semibold))
                        }
                        .foregroundStyle(Z.yellow)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Z.yellow.opacity(0.12), in: Capsule())
                        .overlay(Capsule().strokeBorder(Z.yellow.opacity(0.4)))
                    } else if model.network.justReconnected {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.mini)
                            Text(model.agent.queue.isEmpty ? "синхронізую…" : "відправляю \(model.agent.queue.count)…").font(.z(size: 12))
                        }
                        .foregroundStyle(Z.muted)
                    } else if model.noBackup {
                        // ST-01d: «Лише цей Mac» без свіжої копії Time Machine — «без копії» жовтим замість «збережено».
                        HStack(spacing: 6) {
                            Circle().fill(Z.yellow).frame(width: 7, height: 7)
                            Text("без копії").font(.z(size: 11)).foregroundStyle(Z.yellow)
                        }
                        .padding(.horizontal, 9).frame(height: 24)
                        .overlay(Capsule().strokeBorder(Z.yellow.opacity(0.4)))
                    } else {
                        // ST-01a: «● 1 хв» · «↓ 3 нових» (помаранчевий) · «↑ 2 не відправлено» (жовтий) · «не відправляється» (червоний).
                        let tone = model.syncTone
                        HStack(spacing: 6) {
                            Circle().fill(tone == .ok ? Z.green : tint(tone)).frame(width: 7, height: 7)
                            Text(model.syncShortLabel(now: ctx.date)).font(.z(size: 11)).foregroundStyle(tone == .ok ? Z.muted : tint(tone))
                        }
                        .padding(.horizontal, 9).frame(height: 24)
                        .overlay(Capsule().strokeBorder(Z.line))
                    }
                }
                .padding(.horizontal, 6).frame(height: 30).contentShape(Rectangle())
            }
        }
        .buttonStyle(.plain)
        .help(model.network.isOnline ? "\(model.syncLabel(now: Date())) · історія змін, відкат"
                                     : "Немає мережі. Зміни зберігаються на цьому Mac, на GitHub — коли повернеться мережа")
        // ST-21: стан синку текстом; клік — історія змін.
        .accessibilityLabel(model.network.isOnline ? syncSpoken : "Офлайн. Зміни зберігаються на цьому Mac")
        .accessibilityHint("Відкрити історію змін")
    }

    private func tint(_ t: SyncBanner.Tone) -> Color {
        switch t {
        case .accent: return Z.accentText
        case .warning: return Z.yellow
        case .error: return Z.red
        case .ok, .neutral: return Z.muted
        }
    }
}

struct ZvodkaButton: View {
    @EnvironmentObject var model: AppModel

    private var active: Bool {
        model.agent.runs.contains { $0.record.kind.isZvodka } || model.agent.queue.contains(where: \.isZvodka)
    }

    var body: some View {
        Button { model.runZvodka() } label: {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !active || Motion.reduce)) { ctx in
                Image(systemName: "arrow.clockwise")
                    .rotationEffect(.degrees(active && !Motion.reduce ? ctx.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2 * 360 : 0))
            }
        }
        .buttonStyle(IconButtonStyle(active: active))
        .disabled(active || !model.agent.isAvailable || !model.network.isOnline)
        .help(!model.network.isOnline ? "Немає мережі — збір запуститься, щойно вона повернеться" : active ? "Збір працює…" : "Зібрати зараз\(model.lastZvodkaLabel.map { " · \($0.lowercased())" } ?? "")")
        // ST-21: «Зібрати зараз. Останній збір хвилину тому».
        .accessibilityLabel("Зібрати зараз" + (model.zvodka?.ranAt.map { ". Останній збір \(SpokenAgo.phrase($0))" } ?? ""))
    }
}


/// Бічна навігація v2: номер ⌘N, іконка, назва, лічильник; вибране — товста акцентна рамка. Унизу фокус і стан агента.
/// `compact` — вузька колонка іконок, назви підказкою.
struct SideNav: View {
    @EnvironmentObject var model: AppModel
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(model.visibleTabs) { item($0) }
            ModuleNavItems(compact: compact)
            Spacer(minLength: 12)
            if compact {
                Button { model.onlyFocus.toggle() } label: { Image(systemName: model.onlyFocus ? "scope" : "circle.dashed") }
                    .buttonStyle(IconButtonStyle(active: model.onlyFocus))
                    .help("\(model.focusLabel) · ⌘⇧S")
                    .frame(maxWidth: .infinity)
            } else {
                Text("ФОКУС").font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.faint).padding(.leading, 10)
                Button { model.onlyFocus.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(model.onlyFocus ? "✓ \(model.focusLabel)" : model.focusLabel)
                        Spacer()
                        Text("⌘⇧S").font(.z(size: 10, design: .monospaced)).foregroundStyle(Z.faint)
                    }
                    .font(.z(size: 12, weight: model.onlyFocus ? .semibold : .regular))
                    .foregroundStyle(model.onlyFocus ? Z.accentText : Z.muted)
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(model.onlyFocus ? Z.accent.opacity(0.14) : .clear, in: Capsule())
                    .overlay(Capsule().strokeBorder(model.onlyFocus ? Z.accent.opacity(0.45) : Z.line))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                agentCard.padding(.top, 8)
            }
        }
        .padding(.horizontal, compact ? 8 : 10).padding(.vertical, 12)
        .frame(width: compact ? 56 : 216)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Z.sidebar)
    }

    private func item(_ tab: MainTab) -> some View {
        let sel = model.tab == tab && model.moduleShown == nil && !model.moduleCreateShown && !model.inboxShown && model.zvodkaShown == nil
        return Button { model.moduleShown = nil; model.tab = tab } label: {
            HStack(spacing: 10) {
                if !compact {
                    Text(model.shortcutNumber(tab).map(String.init) ?? "").font(Z.mono).foregroundStyle(sel ? Z.accentText : Z.faint).frame(width: 14, alignment: .trailing)
                }
                Image(systemName: tab.icon).font(.z(size: 14)).foregroundStyle(sel ? Z.accentText : Z.muted)
                    .frame(width: 18)
                if !compact {
                    Text(tab.title).font(.z(size: 13, weight: sel ? .semibold : .regular)).foregroundStyle(sel ? Z.text : Z.text2)
                    Spacer(minLength: 4)
                    if tab == .agent, let d = model.agentDot { Circle().fill(d).frame(width: 6, height: 6) }
                    if let c = model.tabCount(tab) { Text("\(c)").font(Z.mono).foregroundStyle(sel ? Z.accentText : Z.faint) }
                }
            }
            .padding(.leading, compact ? 0 : 8).padding(.trailing, compact ? 0 : 10)
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
            .frame(height: 38)
            .background(sel ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: Z.r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Z.r, style: .continuous).strokeBorder(sel ? Z.accent : .clear, lineWidth: 2))
            .overlay(alignment: .topTrailing) {
                if compact, tab == .agent, let d = model.agentDot { Circle().fill(d).frame(width: 6, height: 6).padding(6) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(tab.title)\(model.shortcutNumber(tab).map { " · ⌘\($0)" } ?? "")")
    }

    private var agentCard: some View {
        let a = model.agent
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Circle().fill(a.isRunning ? Z.green : (a.pending != nil ? Z.accent : Z.faint)).frame(width: 6, height: 6)
                Text(a.isRunning ? (a.runs.count > 1 ? "\(a.runs.count) запуски працюють" : "агент працює") : (a.pending != nil ? "чекає збереження" : "агент вільний"))
                    .foregroundStyle(Z.text)
            }
            if !a.queue.isEmpty { Text("у черзі: \(a.queue.count)") }
            if a.schedule.enabled { Text("Збір · \(a.schedule.timesLabel)").lineLimit(1) }
        }
        .font(.z(size: 12)).foregroundStyle(Z.muted)
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(Z.r)
        .onTapGesture { model.tab = .agent }
    }
}

/// Повний екран: рядки не розтягуються — контент не ширший 1440. Відкрита панель треда (Хвости, База) — до правого краю
/// вікна, без смуги порожнечі праворуч (10.11).
private struct ContentWidthCap: ViewModifier {
    @EnvironmentObject var model: AppModel
    @ObservedObject var base = AppModel.shared.base
    func body(content: Content) -> some View {
        let open = (model.tab == .tails && model.openThreadItem != nil) || (model.tab == .base && base.threadOpen)
        content.frame(maxWidth: open ? .infinity : 1440)
    }
}


/// ST-20: стабільні «смуги» ширини — оновлюються через 300 мс після останньої зміни, з гістерезисом ±20 pt.
@MainActor
final class WindowBands: ObservableObject {
    @Published private var compact: Bool?
    @Published private var auto: Bool?
    private var work: DispatchWorkItem?

    func belowCompact(_ w: CGFloat) -> Bool { compact ?? (w < NavStyle.compactBelow) }
    func belowAuto(_ w: CGFloat) -> Bool { auto ?? (w < NavStyle.autoThreshold) }

    func update(_ w: CGFloat) {
        work?.cancel()
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let c = WidthHysteresis.below(Double(w), threshold: Double(NavStyle.compactBelow), current: self.compact)
                let a = WidthHysteresis.below(Double(w), threshold: Double(NavStyle.autoThreshold), current: self.auto)
                if c != self.compact { self.compact = c }
                if a != self.auto { self.auto = a }
            }
        }
        work = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: item)
    }
}
