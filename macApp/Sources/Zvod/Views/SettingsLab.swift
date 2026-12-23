import SwiftUI
import AppKit
import ZvodCore

/// Стан експериментів «Лабораторії» (SET-14a): крапка в бічній панелі, план перезбірки.
enum LabState {
    static let planPath = ".lebase/restructure-plan.md"
    /// План «було → стане» готовий і ще не прийнятий — у бічній панелі біля «Лабораторія» крапка.
    static func restructurePlanReady(_ root: URL) -> Bool {
        FileManager.default.fileExists(atPath: root.appendingPathComponent(planPath).path)
    }
}

@MainActor
final class LabUI: ObservableObject {
    @Published var shareOpen = false
    /// SET-14e: «по видах ▾» — таблиця під рядком «Локальна модель».
    @Published var lmKinds = false
    @Published var share = UserDefaults.standard.bool(forKey: "analytics") {
        didSet { UserDefaults.standard.set(share, forKey: "analytics") }
    }
    /// SET-14 (20.11): «і які модулі використовую» — модулі з коробки за id, свої — однією сумою (`UsageShare.make(modules:)`).
    @Published var shareModules = UserDefaults.standard.bool(forKey: "analyticsModules") {
        didSet { UserDefaults.standard.set(shareModules, forKey: "analyticsModules") }
    }
    /// SET-14 (24.11): «Локальна модель» — перемикач `LocalModel.enabledKey`; поки лише стан моделі, функцій під ним ще немає (`local-model.md`).
    @Published var localModel = UserDefaults.standard.bool(forKey: LocalModel.enabledKey) {
        didSet { UserDefaults.standard.set(localModel, forKey: LocalModel.enabledKey); if localModel { LocalModel.prewarm() } }
    }
    /// Стан моделі для рядка; оновлюється при показі й раз на 5 с, доки не готова: Apple Intelligence вмикають
    /// при відкритих Налаштуваннях, модель вантажиться хвилинами.
    @Published var lmStatus = LocalModel.status
    func refreshLM() { let s = LocalModel.status; if s != lmStatus { lmStatus = s } }
    let lmTick = Timer.publish(every: 5, on: .main, in: .common).autoconnect()
    @Published var askFor: String?
    /// SET-14a: `lebase://debug/lab?state=retiring|moved` — підміна станів для перевірки вигляду (лише dev).
    static var debugState: String?
    @Published var answer: String?
    @Published var note = ""
    @Published var confirmImport: (defaults: [String: Any], config: Data?, name: String)?
    @Published var confirmCancelPlan = false
    @Published var idea: String?
}

// SET-14, SET-14a
/// «Лабораторія»: експерименти (перезібрати базу, експорт налаштувань, ділитися цифрами, окремий профіль Claude, бета) та ідеї.
/// Нічого не запускається само. «Як вам?» — відгук FB-01 з темою «Лабораторія · <назва>».
struct LabSettings: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var agent: AgentRunner
    let exportSettings: () -> Void
    /// Перейти в інший розділ Налаштувань (Розширене: свої модулі → «Вкладки і модулі», свої джерела → «Сфери і джерела»).
    var open: (SettingsSection) -> Void = { _ in }
    @StateObject private var ui = LabUI()
    @ObservedObject private var route = LabRoute.shared

    var body: some View {
        content
            .onAppear { takeRoute() }
            .onChange(of: route.idea) { _, _ in takeRoute() }
    }

    /// menu bar → «Що робила локальна модель» (SET-14d): підсторінка відкривається сама.
    private func takeRoute() {
        guard let i = route.idea else { return }
        ui.idea = i
        route.idea = nil
    }

    @ViewBuilder private var content: some View {
        if let idea = ui.idea {
            if idea == "rec" {
                RecMeetingsIdea { ui.idea = nil }   // SET-13
            } else if idea == LocalModelHistoryView.page {
                LocalModelHistoryView { ui.idea = nil }   // SET-14d
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    LinkButton(title: "‹ Лабораторія") { ui.idea = nil }
                    if idea == "mobile" { MobileSettings() }
                }
            }
        } else {
            VStack(spacing: 14) {
                SCard("Експерименти", note: "увімкнено: \(enabledCount)") {
                    VStack(spacing: 0) {
                        restructure
                        divider
                        shareRow
                        divider
                        appProfileRow
                        divider
                        feature("Без моїх плагінів у Зборі й фонових", icon: "puzzlepiece.extension", tag: ("експеримент", Z.muted),
                                about: "Збір, порада, пропозиції Inbox і синк модулів ідуть без плагінів твого акаунта Claude (codex, postman, superpowers…) — менше контексту й грошей. Плагіни з джерелами (MCP) лишаються. Треди й доручення агенту — як було.") {
                            Toggle("", isOn: $agent.leanPlugins).toggleStyle(.switch).labelsHidden().controlSize(.small)
                        }
                        divider
                        localModelRow
                            .onAppear { ui.refreshLM() }
                            .onReceive(ui.lmTick) { _ in if !ui.lmStatus.isAvailable && !ui.lmStatus.isPermanent { ui.refreshLM() } }
                        if ui.lmKinds, ui.localModel { localModelKinds }
                        divider
                        feature("Бета-версії", icon: "testtube.2", tag: ("ще немає", Z.muted),
                                about: "Окремого бета-каналу поки немає — усі отримують одну версію. Якщо зʼявиться, вмикатиметься тут.", muted: true, ask: false) {
                            Button("Хочу бету") { FeedbackWindow.show(prefill: "Лабораторія · Бета-версії: хочу бету. ", kind: .idea, screenshot: false) }
                        }
                    }
                }
                // Скорочення 30.11 (варіант A): рідкісне й вузьке переїхало сюди з інших розділів. Працює як раніше, нічого не вимкнено.
                SCard("Розширене", note: "переїхало сюди") {
                    VStack(spacing: 0) {
                        advanced("Свої модулі", icon: "puzzlepiece",
                                 about: "Створити модуль з агентом, імпорт і поділитися, зміни від агента, повний список вкладок і модулів. Щоденне — «⋯» праворуч від вкладок.") {
                            Button("Відкрити…") { open(.modules) }
                        }
                        divider
                        advanced("Свої джерела", icon: "terminal",
                                 about: "Свій MCP-сервер, скрипти-джерела, «Немає в списку?» — коли сервісу немає в каталозі.") {
                            Button("Свій MCP…") { SourcesSettings.openCustom = true; open(.sources) }
                        }
                        divider
                        // Вкладки, варіант A (30.11): Борда — вкладкою лише якщо ввімкнена тут.
                        advanced("Борда", icon: "rectangle.split.3x1",
                                 about: "Дошка Jira як вкладка: сайти, дошки, JQL, розклад знімка.") {
                            VStack(alignment: .trailing, spacing: 6) {
                                Toggle("вкладка", isOn: Binding(get: { !model.hiddenTabs.contains(.board) }, set: { model.setTabHidden(.board, !$0) }))
                                    .toggleStyle(.switch).controlSize(.small)
                                Button("Дошки Jira…") { SourcesSettings.openDetail = JiraSourceRoute.id; open(.sources) }
                            }
                        }
                        divider
                        advanced("Приватна зона", icon: "lock",
                                 about: "Папки, які агент не читає, пошук не індексує, а git не бачить; відкриваються Touch ID. Працює як раніше — тут лише налаштування.") {
                            Button("Налаштувати…") { open(.privateZone) }
                        }
                        divider
                        advanced("Налаштувати розмовою", icon: "bubble.left",
                                 about: "Розкажи про себе своїми словами — агент заповнить кроки майстра сам, перевіриш у кінці. Раніше — на «Старті» майстра.") {
                            Button("Почати…") {
                                SettingsOpener.close()
                                let c = OnboardingController.shared
                                c.show(); c.model.choosePath(.chat); c.model.screen = .chat
                            }
                        }
                        divider
                        advanced("Біля камери", icon: "camera.metering.center.weighted",
                                 about: "Активність агента біля вирізу екрана; на Mac без вирізу і на зовнішньому моніторі — «пігулка» вгорі по центру; у повноекранних аппках — лише питання агента.") {
                            SSegmented(options: [("off", "вимкнено"), ("asks", "лише питання"), ("all", "уся активність")], selection: Binding(
                                get: { UserDefaults.standard.string(forKey: "notchMode") ?? "asks" },
                                set: { UserDefaults.standard.set($0, forKey: "notchMode"); model.objectWillChange.send(); NotchIndicator.shared.update() }))
                        }
                        divider
                        feature("Експорт налаштувань", icon: "square.and.arrow.up", tag: ("може зникнути", Z.yellow),
                                about: "Один файл, щоб перенести налаштування на інший Mac без git. Зазвичай не треба: налаштування й так лежать у базі (.lebase/config.json) і їдуть разом з нею.") {
                            HStack(spacing: 6) {
                                Button("Експортувати…") { exportSettings() }
                                Button("Імпортувати…") { pickImport() }
                            }
                        }
                    }
                }
                SCard("Ідеї") {
                    VStack(spacing: 0) {
                        SHint("не працює — лише показуємо напрям").frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 2)
                        idea("Мобільна аппка", icon: "iphone", about: "Огляд дня, хвости і швидкий запис на iPhone. Агент і Збір лишаються на Mac.", page: "mobile")
                        divider
                        idea("Запис мітів", icon: "waveform", about: "Запис і транскрипт дзвінків на цьому Mac, без Granola чи Otter. Міт приходить у Збір як з сервісу.", page: "rec")
                    }
                }
                SHint("Фіча, якою користуються, переїжджає у свій розділ. Якою ні — зникає, і про це скаже «Що нового». «Як вам?» відкриває відгук із назвою фічі — саме так ми вирішуємо, що лишити.")
            }
            .sheet(isPresented: $ui.shareOpen) { UsageShareSheet(agent: agent) { ui.shareOpen = false } }
            .sheet(isPresented: Binding(get: { ui.confirmImport != nil }, set: { if !$0 { ui.confirmImport = nil } })) {
                ConfirmDialog(title: "Імпортувати налаштування з «\(ui.confirmImport?.name ?? "")»?",
                              message: "Клавіші, вигляд, розклад і налаштування агента цього Mac заміняться тими, що у файлі"
                                + (ui.confirmImport?.config != nil ? "; сфери, джерела й модулі бази — теж (у «Історії змін» можна повернути)." : ".")
                                + " Файли бази не зміняться.",
                              confirm: "Імпортувати", danger: false, cancel: { ui.confirmImport = nil }) { _ in
                    if let i = ui.confirmImport { apply(i.defaults, i.config) }
                    ui.confirmImport = nil
                }
            }
            .sheet(isPresented: $ui.confirmCancelPlan) {
                ConfirmDialog(title: "Скасувати план перезбірки?",
                              message: "План «було → стане» зникне. База не змінювалась — переносу не було.",
                              confirm: "Скасувати план", cancel: { ui.confirmCancelPlan = false }) { _ in
                    ui.confirmCancelPlan = false
                    let root = model.lebase.root
                    try? FileManager.default.removeItem(at: root.appendingPathComponent(LabState.planPath))
                    _ = try? Git.commit(paths: [LabState.planPath], message: "база: план перезбірки скасовано", repo: root)
                    model.objectWillChange.send()
                }
            }
        }
    }

    private var divider: some View { Rectangle().fill(Z.hairline).frame(height: 1) }

    // «Перезібрати базу під формат» — план «було → стане», перенос лише після «так».
    @ViewBuilder private var restructure: some View {
        let ready = LabState.restructurePlanReady(model.lebase.root)
        feature("Перезібрати базу під формат", icon: "folder", tag: ready ? ("план готовий", Z.accentText) : ("експеримент", Z.muted),
                about: "Адаптую структуру бази під формат lebase (задачі по сферах, міти, люди, проєкти). План «було → стане» в окремій гілці, оригінал не чіпаю до підтвердження.") {
            if ready {
                VStack(alignment: .trailing, spacing: 6) {
                    Button("Переглянути план") {
                        DocViewerController.shared.open(model.lebase.root.appendingPathComponent(LabState.planPath))
                    }.buttonStyle(PillButtonStyle(primary: true))
                    LinkButton(title: "Скасувати") { ui.confirmCancelPlan = true }.fixedSize()
                }
            } else {
                Button("Перезібрати…") {
                    SettingsOpener.goToApp {
                        model.tab = .agent
                        model.runCustom(AppPrompts.restructure(kind: nil), from: .settings)
                    }
                }
                .disabled(!agent.isAvailable)
            }
        }
    }

    // «Ділитися цифрами з розробниками» — перемикач і «Показати, що саме піде» (було SET-01b «Розробникам»).
    private var shareRow: some View {
        feature("Ділитися цифрами з розробниками", icon: "chart.bar", tag: ("експеримент", Z.muted),
                about: "Раз на тиждень: активні дні, час по розділах, прогони Збору, витрати, частка прийнятих, коди помилок, версія. Ніколи: тексти, назви задач, файли, імена, назви чатів.") {
            VStack(alignment: .trailing, spacing: 6) {
                Toggle("", isOn: $ui.share).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .disabled(!DevSender.shared.configured && !ui.share)
                    .help(DevSender.shared.configured ? "" : "у цій збірці нікуди не надсилається — немає адреси бекенду")
                if ui.share {
                    HStack(spacing: 6) {
                        Text("і які модулі використовую").font(.z(size: 12)).foregroundStyle(Z.text2)
                        Toggle("", isOn: $ui.shareModules).toggleStyle(.switch).labelsHidden().controlSize(.mini)
                    }
                    .help("Модулі з коробки — за назвою (Дейлік, Тиждень, Зустрічі), свої — лише сумою хвилин, без назв")
                }
                LinkButton(title: "Показати, що саме піде") { ui.shareOpen = true }.fixedSize()
                // MOD-11d: свій модуль цілком — окремо від цифр, з переглядом.
                LinkButton(title: "Поділитися модулем…") { ModuleShareWindow.show() }.fixedSize()
                    .disabled(!DevSender.shared.configured)
            }
        }
    }

    // «Окремий профіль Claude для Lebase» — переїхав з «Агент → Додатково» (SET-06a). Вимкнено — той самий Claude Code, що й термінал.
    private var appProfileRow: some View {
        feature("Окремий профіль Claude для Lebase", icon: "person.crop.square", tag: ("експеримент", Z.muted),
                about: "Lebase працює своїм профілем Claude Code (~/.claude-lebase): свої налаштування й памʼять, вхід окремо від термінала. Вимкнено — Lebase користується тим самим Claude Code, що й термінал.") {
            VStack(alignment: .trailing, spacing: 6) {
                Toggle("", isOn: $agent.appProfile).toggleStyle(.switch).labelsHidden().controlSize(.small)
                if agent.appProfile {
                    let loggedIn = agent.activeAppProfile != nil
                    Text(loggedIn ? "● увійдено" : "● не увійдено").font(.z(size: 11)).foregroundStyle(loggedIn ? Z.green : Z.yellow)
                    if !loggedIn {
                        Button("Увійти…") {
                            PauseBanner.openLoginCommand("CLAUDE_CONFIG_DIR=\(ShellQuote.sh(AppProfile.expand(agent.appProfileDir))) claude auth login")
                        }
                    }
                }
            }
        }
    }

    // SET-14b — «Локальна модель» (24.11, намальовано: LocalModelStates; local-model.md).
    /// SET-14: «увімкнено: N» у заголовку «Експериментів» — скільки перемикачів увімкнено.
    private var enabledCount: Int {
        [ui.share, agent.appProfile, agent.leanPlugins, ui.localModel && !ui.lmStatus.isPermanent].filter { $0 }.count
    }

    // SET-14, стани — SET-14b. Назавжди недоступна (стара macOS, Mac без Apple Intelligence) — рядок приглушений,
    // перемикач вимкнений і неактивний, причина видна завжди, без «Як вам?».
    // SET-14e
    /// «по видах ▾»: вид · рішень · корисні · без правки · час; менше 5 рішень — «мало рішень», рядок приглушений.
    @ViewBuilder private var localModelKinds: some View {
        let stats = LocalModelStats.load(lebase: model.lebase.root)
        let rows = stats.rows { id in model.modules.first(where: { $0.manifest?.id == id })?.manifest?.name }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                VStack(spacing: 0) {
                    kindsLine("ВИД", "РІШЕНЬ", "КОРИСНІ", "БЕЗ ПРАВКИ", "ЧАС", header: true)
                    ForEach(Array(rows.enumerated()), id: \.element.kind) { i, r in
                        kindsLine(r.title, "\(r.decided)", r.useful, r.exact, r.time,
                                  tint: r.tone == .good ? Z.green : r.tone == .low ? Z.yellow : Z.text)
                            .opacity(r.few ? 0.55 : 1)
                            .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
                    }
                }
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Z.window, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.hairline))
                let f = stats.footer()
                if !f.isEmpty { Text(f).font(.z(size: 12)).foregroundStyle(Z.muted) }
            }
            .padding(.leading, 42).padding(.top, 2).padding(.bottom, 8)
            .transition(.opacity)
        }
    }

    private func kindsLine(_ a: String, _ b: String, _ c: String, _ d: String, _ e: String, header: Bool = false, tint: Color = Z.text) -> some View {
        let font: Font = header ? .z(size: 10.5, weight: .bold) : .z(size: 12.5)
        return HStack(spacing: 8) {
            Text(a).font(font).tracking(header ? 0.5 : 0).foregroundStyle(header ? Z.faint : Z.text).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(b).font(font).tracking(header ? 0.5 : 0).foregroundStyle(header ? Z.faint : Z.text).frame(width: 60, alignment: .trailing)
            Text(c).font(font).tracking(header ? 0.5 : 0).foregroundStyle(header ? Z.faint : tint).lineLimit(1).frame(width: 90, alignment: .trailing)
            Text(d).font(font).tracking(header ? 0.5 : 0).foregroundStyle(header ? Z.faint : Z.text).frame(width: 90, alignment: .trailing)
            Text(e).font(font).tracking(header ? 0.5 : 0).foregroundStyle(header ? Z.faint : Z.text).frame(width: 56, alignment: .trailing)
        }
        .monospacedDigit()
        .padding(.vertical, 7).padding(.horizontal, 4)
    }

    private var localModelRow: some View {
        let status = ui.lmStatus
        let locked = status.isPermanent
        return feature("Локальна модель", icon: "cpu", tag: ("експеримент", Z.muted),
                about: "Маленька модель Apple працює на самому Mac: без мережі й без витрат. Підказуватиме й наводитиме лад у хвостах, базі, мітах та Inbox — лише пропозиціями, сама нічого не змінює. Приватне їй не віддається.",
                muted: locked, ask: !locked) {
            VStack(alignment: .trailing, spacing: 4) {
                Toggle("", isOn: locked ? .constant(false) : $ui.localModel).toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .disabled(locked)
                if locked || ui.localModel {
                    HStack(spacing: 6) {
                        if status == .notReady { ProgressView().controlSize(.mini) }
                        Text("● \(status.label)").font(.z(size: 11)).foregroundStyle(locked ? Z.muted : status.isAvailable ? Z.green : Z.yellow)
                    }
                    .multilineTextAlignment(.trailing).frame(maxWidth: 220, alignment: .trailing)
                }
                if ui.localModel, !locked {
                    switch status {
                    case .available:
                        // SET-14c (2): що вона реально зробила — «остання робота 16:40 · переглянула …»; ще не працювала — «чекаю змін у базі».
                        Text(TidyRunner.shared.state.lastWorkLine()).font(.z(size: 11)).foregroundStyle(Z.muted)
                            .multilineTextAlignment(.trailing).frame(maxWidth: 260, alignment: .trailing)
                        let parts = [LocalModel.ukrainianOfficial ? nil : "українська — неофіційно",
                                     LocalModelStats.load(lebase: model.lebase.root).summary].compactMap { $0 }
                        if !parts.isEmpty {
                            Text(parts.joined(separator: " · ")).font(.z(size: 11)).foregroundStyle(Z.muted)
                                .multilineTextAlignment(.trailing).frame(maxWidth: 220, alignment: .trailing)
                        }
                        // SET-14d: «Що робила ›» під статою; історія порожня — посилання немає.
                        // SET-14e: «по видах ▾» — лише коли є хоч одне рішення.
                        let hasLog = !LocalModelLog.load(lebase: model.lebase.root).entries.isEmpty
                        let hasStats = LocalModelStats.load(lebase: model.lebase.root).summary != nil
                        if hasLog || hasStats {
                            HStack(spacing: 4) {
                                if hasStats {
                                    LinkButton(title: ui.lmKinds ? "по видах ▴" : "по видах ▾") { withMotion { ui.lmKinds.toggle() } }.fixedSize()
                                }
                                if hasStats && hasLog { Text("·").font(.z(size: 11)).foregroundStyle(Z.faint) }
                                if hasLog { LinkButton(title: "Що робила ›") { ui.idea = LocalModelHistoryView.page }.fixedSize() }
                            }
                        }
                    case .notEnabled:
                        LinkButton(title: "Відкрити Системні параметри") {
                            if let u = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension") { NSWorkspace.shared.open(u) }
                        }
                        .fixedSize()
                    case .notReady:
                        Text("перевіряю раз на 5 с — перейде в «готова» сама").font(.z(size: 11)).foregroundStyle(Z.muted)
                            .multilineTextAlignment(.trailing).frame(maxWidth: 220, alignment: .trailing)
                    default: EmptyView()
                    }
                }
            }
        }
    }

    @ViewBuilder private func feature<A: View>(_ title: String, icon: String, tag: (String, Color), about: String, muted: Bool = false, ask: Bool = true,
                                  @ViewBuilder action: () -> A) -> some View {
        let life = LabLifecycle.state(title, version: SplashController.currentVersion, debug: LabUI.debugState)
        if case .moved(let to, let section, _)? = life {
            movedRow(title, to: to, section: section)
        } else if life != nil {
            featureRow(title, icon: icon, tag: tag, about: about, muted: muted, ask: ask, life: life ?? .experimental, action: action)
        }
    }

    // SET-14a (4): рядок-вказівник одну версію на місці переїхалої фічі.
    private func movedRow(_ title: String, to: String, section: String?) -> some View {
        HStack(spacing: 12) {
            Text("✓").font(.z(size: 14, weight: .semibold)).foregroundStyle(Z.green)
                .frame(width: 30, height: 30).background(Z.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 2) {
                (Text(title).font(.z(size: 13, weight: .semibold)) + Text(" " + LabLifecycle.movedLine(to)).font(.z(size: 13)))
                Text(LabLifecycle.movedNote).font(.z(size: 12)).foregroundStyle(Z.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let section, let sec = SettingsSection(rawValue: section) {
                LinkButton(title: "Відкрити ›") { SettingsOpener.open(section: sec) }.fixedSize()
            }
        }
        .opacity(0.8)
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func featureRow<A: View>(_ title: String, icon: String, tag: (String, Color), about: String, muted: Bool, ask: Bool,
                                     life: LabLifecycle.State, @ViewBuilder action: () -> A) -> some View {
        let retiring: String? = { if case .retiring(let v) = life { return v } else { return nil } }()
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.z(size: 14)).foregroundStyle(muted ? Z.muted : Z.accentText)
                .frame(width: 30, height: 30).background((muted ? Z.raised : Z.accent.opacity(0.14)), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title).font(.z(size: 13, weight: .semibold)).foregroundStyle(muted ? Z.text2 : Z.text)
                    // SET-14a (3): за версію до зникнення — «зникне в 0.N» жовтим замість звичайної мітки.
                    if let t = LabLifecycle.tag(life) { Badge(text: t, tint: Z.yellow) } else { Badge(text: tag.0, tint: tag.1) }
                }
                Text(about).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                if let v = retiring {
                    HStack(spacing: 10) {
                        Text(LabLifecycle.retiringNote(v)).font(.z(size: 12)).foregroundStyle(Z.yellow).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        LinkButton(title: "Мені треба") {
                            FeedbackWindow.show(prefill: LabLifecycle.needIt(title, version: v), kind: .idea, screenshot: false)
                        }.fixedSize()
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Z.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                    .padding(.top, 6)
                }
                if ui.askFor == title { askCard(title) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                action()
                if ask { LinkButton(title: "Як вам?") { ui.askFor = ui.askFor == title ? nil : title; ui.answer = nil; ui.note = "" }.fixedSize() }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    // SET-14a (2): «Як вам?» — три швидкі відповіді, необовʼязковий текст → відгук FB-01 з темою фічі.
    private func askCard(_ title: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            // SET-14a (2): заголовок з назвою фічі і × — закрити без відгуку.
            HStack(spacing: 8) {
                Text(LabLifecycle.askTitle(title)).font(.z(size: 14, weight: .bold))
                Spacer()
                Button { ui.askFor = nil } label: { Image(systemName: "xmark") }.buttonStyle(IconButtonStyle()).help("Закрити")
            }
            HStack(spacing: 6) {
                ForEach(["Користуюсь", "Не потрібне", "Бракує чогось"], id: \.self) { a in
                    Chip(title: a, selected: ui.answer == a) { ui.answer = a }
                }
            }
            TextField("Що саме? (необовʼязково)", text: $ui.note, axis: .vertical).textFieldStyle(ZFieldStyle()).lineLimit(1...3)
            HStack {
                Text("тема і версія підставляться самі").font(.z(size: 11)).foregroundStyle(Z.faint)
                Spacer()
                Button("Надіслати") {
                    let text = "Лабораторія · \(title): \(ui.answer ?? "")" + (ui.note.trimmed.isEmpty ? "" : " — \(ui.note.trimmed)")
                    ui.askFor = nil
                    FeedbackWindow.show(prefill: text, kind: .idea, screenshot: false)
                }
                .buttonStyle(PillButtonStyle(primary: true)).disabled(ui.answer == nil)
            }
        }
        .padding(10)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 10))
        .padding(.top, 6)
    }

    /// Рядок «Розширене»: те саме, що рядок експерименту, без мітки й «Як вам?».
    private func advanced<A: View>(_ title: String, icon: String, about: String, @ViewBuilder action: () -> A) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.z(size: 14)).foregroundStyle(Z.text2)
                .frame(width: 30, height: 30).background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.z(size: 13, weight: .semibold))
                Text(about).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func idea(_ title: String, icon: String, about: String, page: String?) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.z(size: 14)).foregroundStyle(Z.muted)
                .frame(width: 30, height: 30).background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) { Text(title).font(.z(size: 13, weight: .semibold)); Badge(text: "ідея", tint: Z.muted) }
                Text(about).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                Button("Хочу таке") { FeedbackWindow.show(prefill: "\(title): хочу таке. ", kind: .idea, screenshot: false) }
                if let page { LinkButton(title: "Як це могло б виглядати ›") { ui.idea = page }.fixedSize() }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func pickImport() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json]; p.allowsMultipleSelection = false; p.prompt = "Імпортувати"
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url, let d = try? Data(contentsOf: u) else { return }
        guard let i = SettingsExport.importable(d) else { model.showToast("Це не файл налаштувань Lebase"); return }
        ui.confirmImport = (i.defaults, i.config, u.lastPathComponent)
    }

    private func apply(_ defaults: [String: Any], _ config: Data?) {
        for (k, v) in defaults { UserDefaults.standard.set(v, forKey: k) }
        if let config, let c = try? JSONDecoder().decode(LebaseConfig.self, from: config) {
            model.updateConfig { $0 = c }
        }
        model.showToast("Налаштування імпортовано — перезапусти Lebase, щоб усе підхопилось")
    }
}
