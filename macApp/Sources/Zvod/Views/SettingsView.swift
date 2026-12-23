import SwiftUI
import ServiceManagement
import UserNotifications
import ZvodCore

final class SettingsState: ObservableObject {
    /// SET-05a (8): вибрана нова папка бази — «Працювати з …? Стару базу не чіпаю.».
    @Published var pendingBase: URL?
    /// SET-06d «Вийти з Claude Code?».
    @Published var confirmLogout = false
    @Published var showApiKey = false
    /// Збільшується — поле API-ключа отримує фокус (SET-06b «Відкрити налаштування» з помилки запуску, «Змінити»).
    @Published var apiKeyFocus = 0
    @Published var agentAdvanced = false
    /// SET-06c: «+ Новий профіль…» — для якої сфери (код; "" — без сфери); «Увійти…» — папка профілю.
    @Published var newProfileFor: String?
    /// Куди прокрутити розділ (id у вмісті) — `?more=1`.
    @Published var scrollTo: String?
    @Published var loginDir: String?
    @Published var section: SettingsSection = .general { didSet { if section != .zvodka { zvodkaStats = false } } }
    /// «Більше налаштувань ›» (скорочення 30.11): які розділи розгорнуто — памʼятається, поки відкриті Налаштування.
    @Published var more: Set<SettingsSection> = []
    /// Підсторінка «Вкладки і модулі» (`.modules`) — з якого розділу прийшли (Загальне / Лабораторія).
    @Published var parent: SettingsSection?
    /// «Сфери і джерела»: відкрита сторінка джерела — сфери над нею ховаються.
    @Published var sourceDetail = false
    /// SET-04a «Збір · статистика» — підсторінка розділу «Збір».
    @Published var zvodkaStats = false
    @Published var accessibility = Permissions.accessibilityGranted
    @Published var notifications: String?
    @Published var dock = DockPolicy.stored {
        didSet { let d = dock; DispatchQueue.main.async { MainActor.assumeIsolated { DockPolicy.current = d } } }
    }
    @Published var loginItem = SMAppService.mainApp.status == .enabled
    @Published var loginItemError: String?
    @Published var scheduleEnabled = false
    @Published var scheduleTimes = ""
    @Published var weekdaysOnly = true
    @Published var scheduleMessage: String?
    @Published var claudeCheck: String?
    @Published var remote: String?
    @Published var theme = AppTheme.current { didSet { AppTheme.current = theme } }
    @Published var addingTime = false
    @Published var newTime = ""
    @Published var quickMode = UserDefaults.standard.integer(forKey: "quickDefaultMode") {
        didSet { UserDefaults.standard.set(quickMode, forKey: "quickDefaultMode") }
    }
    @Published var crashReports = UserDefaults.standard.bool(forKey: "crashReports") { didSet { UserDefaults.standard.set(crashReports, forKey: "crashReports") } }
    @Published var analytics = UserDefaults.standard.bool(forKey: "analytics") { didSet { UserDefaults.standard.set(analytics, forKey: "analytics") } }
    @Published var menuInboxCount = UserDefaults.standard.bool(forKey: "menuInboxCount") { didSet { UserDefaults.standard.set(menuInboxCount, forKey: "menuInboxCount") } }
    @Published var showKeychain = false
    /// Загальне → «Використання» (SET-01b) — підсторінка розділу.
    @Published var usage = false
    @Published var confirmReset = false
    @Published var rules = ""
    @Published var rulesSaved = true
    // «Про тебе» — редагується тут, пишеться в .lebase/config.json по «Зберегти» / втраті фокусу.
    @Published var role = ""
    @Published var aboutText = ""
    /// «Заповнити з того, що знає агент» (як ONB-03a у майстрі): іде запит, підсумок «звідки».
    @Published var aboutFilling = false
    @Published var aboutFillNote: String?
    /// SET-01c: у полі — чернетка агента (рамка акцентом, «Скасувати» повертає написане до неї).
    @Published var aboutDraft = false
    var aboutBefore = (role: "", text: "")
}

/// Розділи налаштувань (макет «Налаштування = онбординг, який можна змінити»).
enum SettingsSection: String, CaseIterable, Identifiable {
    case general, spheres, sources, zvodka, base, agent, keys, look, modules, updates, lab, mobile, privateZone = "private"
    var id: String { rawValue }
    /// Пункти бічної панелі — 7 розділів (скорочення 30.11, settings.md «Скорочення: 7 розділів замість 11»; «Оновлення» лишили окремим).
    /// Клавіші, Вигляд — у «Загальне → Більше налаштувань», Джерела — на одній сторінці зі Сферами,
    /// Модулі — підсторінка «Вкладки і модулі», Мобільна аппка — ідея в «Лабораторії».
    static let sidebar: [SettingsSection] = [.general, .spheres, .zvodka, .agent, .base, .updates, .lab]
    /// Пункт бічної панелі, в якому живе розділ.
    var home: SettingsSection {
        switch self {
        case .keys, .look: return .general
        case .modules: return .lab
        case .sources: return .spheres
        case .mobile, .privateZone: return .lab
        default: return self
        }
    }
    /// Мітка в бічній панелі (SET-11 «Мобільна аппка» — «ідея»).
    var tag: String? { self == .mobile ? "ідея" : nil }
    var title: String {
        switch self {
        case .general: return "Загальне"
        case .spheres: return "Сфери і джерела"
        case .sources: return "Джерела"
        case .zvodka: return "Збір"
        case .base: return "База"
        case .agent: return "Агент"
        case .keys: return "Клавіші"
        case .look: return "Вигляд і menu bar"
        case .modules: return "Вкладки і модулі"
        case .updates: return "Оновлення"
        case .mobile: return "Мобільна аппка"
        case .lab: return "Лабораторія"
        case .privateZone: return "Приватна зона"
        }
    }
    var icon: String {
        switch self {
        case .general: return "gearshape"
        case .spheres: return "square.grid.2x2"
        case .sources: return "paperplane"
        case .zvodka: return "sparkles"
        case .base: return "folder"
        case .agent: return "sparkle"
        case .keys: return "key"
        case .look: return "eye"
        case .modules: return "slider.horizontal.3"
        case .updates: return "arrow.clockwise"
        case .mobile: return "iphone"
        case .lab: return "flask"
        case .privateZone: return "lock"
        }
    }
    var subtitle: String? {
        switch self {
        case .modules: return "Вбудовані розділи і твої модулі в одному списку. Перетягни, щоб змінити порядок вкладок."
        case .spheres: return "Сфера — секція задач, папка в базі, колір і фільтр на всю аппку. Джерела — що читає Збір і в яку сферу кладе."
        case .sources: return "Що читає Збір, звідки і куди кладе нове."
        case .zvodka: return "Серце Lebase: збирає нове з джерел, розкладає по сферах і пропонує хвости."
        case .base: return "Звичайна папка з Markdown-файлами. Твоя: працює й без Lebase."
        case .agent: return "На чому працює, яким акаунтом і що йому можна."
        case .keys: return "Усе, що працює з будь-якого місця на Mac, і дозволи, які для цього потрібні."
        case .privateZone: return "Папки бази, які агент не читає, пошук не індексує, а git не бачить. Відкриваються Touch ID."
        case .lab: return "Фічі, в яких ми ще не певні. Нічого не запускається само, і все може змінитись або зникнути."
        default: return nil
        }
    }
}

struct SettingsView: View {
    @ObservedObject private var privateZone = PrivateZone.shared
    @EnvironmentObject var model: AppModel
    @ObservedObject var agent: AgentRunner
    @StateObject private var s = SettingsState()

    var body: some View {
        settingsBody
            // Тост аппки, поки активні Налаштування (SET-03c «Після», «Скопійовано…»): головне вікно його тоді не показує.
            .overlay(alignment: .bottom) {
                if let t = model.toast, model.settingsKey {
                    Toast(text: t, action: model.toastAction, extra: model.toastExtra).padding(.bottom, 18).transition(Motion.slide(.bottom))
                        .onHover { model.pauseToast($0) }
                }
            }
            .animation(Motion.appear(0.2), value: model.toast)
    }

    @ViewBuilder private var settingsBody: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Z.hairline).frame(width: 1)
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        let usage = s.section == .general && s.usage
                        let stats = s.section == .zvodka && s.zvodkaStats
                        // «Вкладки і модулі» — підсторінка: назад у розділ, з якого прийшли.
                        if s.section == .modules || s.section == .privateZone {
                            LinkButton(title: "‹ " + (s.parent ?? s.section.home).title) { go(s.parent ?? s.section.home) }.fixedSize().padding(.bottom, 4)
                        }
                        // SET-09 (980 pt): дії розділу — в одному ряду із заголовком.
                        HStack(spacing: 8) {
                            Text(usage ? UsageSettings.title : stats ? "Збір · статистика" : s.section.title).font(.z(size: 20, weight: .bold))
                            Spacer()
                            if s.section == .modules { ModulesHeaderActions() }
                        }
                        if let sub = usage ? UsageSettings.subtitle : stats ? "Скільки коштує і наскільки корисний. Рахується з локальних логів прогонів і знахідок." : s.section.subtitle {
                            Text(sub).font(.z(size: 13)).foregroundStyle(Z.muted)
                        }
                    }
                    section
                }
                .padding(EdgeInsets(top: 22, leading: 24, bottom: 28, trailing: 24))
                .frame(maxWidth: s.section == .modules ? 1240 : 820, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // `?more=1` (SET-06c): розгорнути «Додатково» і прокрутити до нього.
            .onChange(of: s.scrollTo) { _, id in
                guard let id else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { withMotion { proxy.scrollTo(id, anchor: .top) }; s.scrollTo = nil }
            }
            }
        }
        .background(Z.window)
        .foregroundStyle(Z.text)
        .tint(Z.accent)
        .buttonStyle(PillButtonStyle())
        .frame(minWidth: SettingsOpener.width, idealWidth: SettingsOpener.width).frame(minHeight: 520, idealHeight: 760)
        .onAppear {
            loadSchedule(); loadAbout(); loadRules(); refresh()
            if let r = SettingsOpener.requested { go(r, anchor: SettingsOpener.takeAnchor()); SettingsOpener.requested = nil }
            if UsageSettings.requested { s.section = .general; s.usage = true; UsageSettings.requested = false }
            if SettingsOpener.requestedZvodkaStats { s.section = .zvodka; s.zvodkaStats = true; SettingsOpener.requestedZvodkaStats = false }
            if SettingsOpener.requestedAgentMore { go(.agent, anchor: "agentMore"); SettingsOpener.requestedAgentMore = false }
            takeApiKeyRequest()
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsUsage)) { _ in s.section = .general; s.usage = true; UsageSettings.requested = false }
        .onReceive(NotificationCenter.default.publisher(for: .settingsSection)) { n in
            if let sec = n.object as? SettingsSection { go(sec, anchor: SettingsOpener.takeAnchor()); SettingsOpener.requested = nil }
            if SettingsOpener.requestedZvodkaStats { s.section = .zvodka; s.zvodkaStats = true; SettingsOpener.requestedZvodkaStats = false }
            if SettingsOpener.requestedAgentMore { go(.agent, anchor: "agentMore"); SettingsOpener.requestedAgentMore = false }
            takeApiKeyRequest()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .sheet(isPresented: $s.showKeychain) { KeychainSheet() }
        // SET-06d: вихід — спільний з терміналом (або лише профіль Lebase з «Лабораторії»).
        // SET-06c: новий профіль (з меню сфери — одразу вибрати для неї) і вхід у профіль.
        .sheet(isPresented: Binding(get: { s.newProfileFor != nil }, set: { if !$0 { s.newProfileFor = nil } })) {
            let code = s.newProfileFor ?? ""
            NewProfileSheet(assign: code.isEmpty ? nil : { d in agent.configDirs[code] = d.replacingOccurrences(of: NSHomeDirectory(), with: "~") }) {
                s.newProfileFor = nil; refreshAccounts(force: true)
            }
            .environmentObject(model)
        }
        .sheet(isPresented: Binding(get: { s.loginDir != nil }, set: { if !$0 { s.loginDir = nil } })) {
            ProfileLoginSheet(dir: s.loginDir ?? "") { s.loginDir = nil; refreshAccounts(force: true) }.environmentObject(model)
        }
        // SET-05a (8): «Змінити…» папку — системний вибір, потім підтвердження.
        .sheet(isPresented: Binding(get: { s.pendingBase != nil }, set: { if !$0 { s.pendingBase = nil } })) {
            let path = (s.pendingBase?.path ?? "").replacingOccurrences(of: NSHomeDirectory(), with: "~")
            ConfirmDialog(title: "Працювати з \(path)?",
                          message: "Стару базу не чіпаю — вона лишиться, де була. Lebase перечитає нову папку; розклад Збору й налаштування цього Mac лишаються.",
                          confirm: "Працювати з нею", danger: false, cancel: { s.pendingBase = nil }) { _ in
                if let u = s.pendingBase { model.setLebase(u) }
                s.pendingBase = nil
            }
        }
        .sheet(isPresented: $s.confirmLogout) {
            let own = agent.activeAppProfile != nil
            ConfirmDialog(title: own ? "Вийти з профілю Lebase?" : "Вийти з Claude Code?",
                          message: own ? "Вийде лише з ~/.claude-lebase. Claude Code у терміналі не зачепить."
                                       : "Це той самий вхід, що й у терміналі — там теж доведеться увійти знову. Агент і Збір зупиняться, поки не увійдеш.",
                          confirm: "Вийти", cancel: { s.confirmLogout = false }) { _ in
                s.confirmLogout = false
                logout()
            }
        }
        // ST-22: «Скинути всі налаштування?» з «спершу експортувати налаштування».
        .sheet(isPresented: $s.confirmReset) {
            ConfirmDialog(
                title: "Скинути всі налаштування?",
                message: "Сфери, джерела, клавіші, вигляд і розклад повернуться до стандартних. Файли бази, модулі і підключені акаунти не зміняться.",
                option: "спершу експортувати налаштування",
                confirm: "Скинути",
                cancel: { s.confirmReset = false }
            ) { export in
                s.confirmReset = false
                // Експорт скасовано — не скидаємо: людина хотіла копію.
                DispatchQueue.main.async { if !export || exportSettings() { resetAll() } }
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsSection.sidebar) { sec in
                let sel = (s.section == .modules ? (s.parent ?? .lab) : s.section.home) == sec
                // Лабораторія — окремо від робочих розділів (варіант A: «База · — · Лабораторія»).
                if sec == .lab { Rectangle().fill(Z.hairline).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 6) }
                Button { go(sec) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: sec.icon).font(.z(size: 13)).foregroundStyle(sel ? Z.accentText : Z.muted).frame(width: 18)
                        Text(sec.title).font(.z(size: 13, weight: sel ? .semibold : .regular))
                        Spacer()
                        if sec == .general, !HotKeys.shared.conflicts.isEmpty || !s.accessibility {
                            Circle().fill(Z.yellow).frame(width: 6, height: 6)
                        }
                        if let tag = sec.tag { Badge(text: tag, tint: Z.muted) }
                        // SET-14a: крапка — лише коли в експерименті щось чекає (план перезбірки готовий, не прийнятий).
                        if sec == .lab, LabState.restructurePlanReady(model.lebase.root) { Circle().fill(Z.accent).frame(width: 7, height: 7) }
                    }
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(sel ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 9))
                    .overlay { if sel { RoundedRectangle(cornerRadius: 9).strokeBorder(Z.accent, lineWidth: 2) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(sel ? .isSelected : [])
            }
            Spacer()
            VStack(alignment: .leading, spacing: 2) {
                // SET-10a: стан оновлення одним рядком; клік — Налаштування → Оновлення.
                UpdateSidebarLine { go(.updates) }
                LinkButton(title: "Налаштувати з початку") { SettingsOpener.close(); OnboardingController.shared.show() }
                LinkButton(title: "Надіслати відгук…") { FeedbackWindow.show() }
            }
            .padding(.horizontal, 10).padding(.bottom, 6)
        }
        .padding(EdgeInsets(top: 16, leading: 12, bottom: 12, trailing: 12))
        .frame(width: 210)
        .background(Z.sidebar)
    }

    @ViewBuilder private var section: some View {
        switch s.section {
        case .general, .keys, .look: if s.usage { UsageSettings(agent: agent) } else { general }
        case .spheres, .sources: spheresAndSources
        case .zvodka:
            if s.zvodkaStats { ZvodkaStatsView { sec in go(sec) } } else { zvodka }
        case .base: base
        case .agent: agentSection
        case .updates: updates
        case .modules: ModulesSettings()
        case .privateZone: privateZoneSettings
        case .lab, .mobile: LabSettings(agent: agent, exportSettings: { exportSettings() }, open: { go($0) })
        }
    }

    /// Перехід у розділ. Колишні окремі пункти (Клавіші, Вигляд, Оновлення, Джерела) ведуть у свій розділ,
    /// розгортають «Більше налаштувань» і прокручують до блоку; `anchor` — id блоку всередині «Більше» розділу.
    private func go(_ sec: SettingsSection, anchor: String? = nil) {
        s.usage = false; s.zvodkaStats = false
        switch sec {
        case .keys, .look:
            s.section = .general; s.parent = nil; s.more.insert(.general); s.scrollTo = anchor ?? sec.rawValue
        case .sources:
            s.section = .spheres; s.parent = nil; s.scrollTo = anchor ?? "sources"
        case .modules:
            // «Вкладки і модулі» — підсторінка Лабораторії → «Свої модулі» (вкладки, варіант A, 30.11).
            if s.section != .modules { s.parent = .lab }
            s.section = .modules
        case .mobile:
            s.section = .lab; s.parent = nil; LabRoute.shared.idea = "mobile"
        case .privateZone:
            s.section = .privateZone; s.parent = .lab
        default:
            s.section = sec; s.parent = nil
            if let anchor {
                s.more.insert(sec); s.scrollTo = anchor
                if anchor == "agentMore" { s.agentAdvanced = true }
            }
        }
    }

    private func moreOpen(_ sec: SettingsSection) -> Binding<Bool> {
        Binding(get: { s.more.contains(sec) }, set: { if $0 { s.more.insert(sec) } else { s.more.remove(sec) } })
    }

    // MARK: Сфери і джерела

    /// Одна сторінка, дві секції (скорочення 30.11). Відкрита сторінка джерела — на весь розділ, без сфер.
    private var spheresAndSources: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !s.sourceDetail {
                SpheresSettings()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Джерела").font(.z(size: 17, weight: .bold))
                    Text(SettingsSection.sources.subtitle ?? "").font(.z(size: 13)).foregroundStyle(Z.muted)
                }
                .padding(.top, 14)
                .id("sources")
            }
            // Свій MCP і скрипти-джерела поки лишаються в «+ Додати джерело»; перенос у Лабораторію — settings.md, «Ще не зроблено».
            SourcesSettings(onDetail: { s.sourceDetail = $0 })
        }
    }

    // MARK: Загальне

    private var general: some View {
        VStack(spacing: 14) {
            if !model.healthProblems.isEmpty { HealthSettingsCard() }
            // SET-01c: «✦ Заповнити з того, що знає агент» — посилання в заголовку картки; поки агент читає — «агент читає…».
            SCard("Ти", link: model.agent.claudePath == nil ? nil
                  : (s.aboutFilling ? "агент читає…" : "✦ Заповнити з того, що знає агент", { fillAbout() })) {
                // Варіант A: «Ти» — акаунт Claude (той самий рядок, що в «Агент → На чому працює») і мова.
                SRow("Claude") { claudeAccountRow }
                SRow("Мова") {
                    VStack(alignment: .leading, spacing: 4) {
                        // SET-01: поки лише українська — меню неактивне, логіки вибору мови не робимо.
                        SDropdown(value: "Українська", items: LebaseConfig.About.languages) { _ in }
                            .disabled(true)
                        SHint("поки лише українська — агент, інтерфейс, нотатки й історія змін; інші мови з’являться тут")
                    }
                }
                SRow("Агент звертається") {
                    SSegmented(options: [(false, "на ти"), (true, "на ви")], selection: Binding(
                        get: { model.config.about?.formal ?? false },
                        set: { v in model.updateConfig { c in var a = c.about ?? .init(); a.formal = v; c.about = a } }))
                }
                SRow("Роль") {
                    VStack(alignment: .leading, spacing: 4) {
                        // SET-01: одне поле з чипами — підказки з типових ролей або свій текст.
                        RoleChipsField(role: $s.role) { saveAbout() }
                        SHint("одне поле: підказки з типових ролей або свій текст · від ролі залежать модулі, які пропонує агент")
                    }
                }
                SRow("Чим займаєшся", last: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        // Росте до 6 рядків, далі — прокрутка.
                        TextField("", text: $s.aboutText, axis: .vertical).lineLimit(3...6).font(.z(size: 13)).textFieldStyle(.plain)
                            .padding(10)
                            .background(Z.raised, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(s.aboutDraft ? Z.accent : Z.line, lineWidth: s.aboutDraft ? 2 : 1))
                        if let n = s.aboutFillNote { SHint(n) }
                        HStack(spacing: 8) {
                            SHint("агент читає це перед кожною задачею · .lebase/config.json")
                            Spacer()
                            if s.aboutFilling { ProgressView().controlSize(.small) }
                            if s.aboutDraft {
                                Button("Скасувати") { cancelAboutDraft() }
                                Button("Зберегти") { saveAbout() }.buttonStyle(PillButtonStyle(primary: true))
                            } else {
                                Button("Зберегти") { saveAbout() }.disabled(!aboutChanged)
                            }
                        }
                    }
                }
            }
            // Варіант A: «Вікно і клавіші» — головне з колишніх «Клавіш» і «Вигляду»; решта — у «Більше».
            SCard("Вікно і клавіші") {
                showHideRow
                HotkeyRow(target: .global(1), title: "Швидкий запис: задача, нотатка, агенту")
                SRow("Тема") {
                    SSegmented(options: [(AppTheme.system, "Системна"), (.dark, "Темна"), (.light, "Світла")], selection: $s.theme)
                }
                SRow("Іконка в menu bar", last: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle("", isOn: $model.showMenuBarIcon).toggleStyle(.switch).labelsHidden().controlSize(.small)
                        SHint("L. угорі праворуч: стан агента, «Додати», збір зараз")
                        if !model.showMenuBarIcon { SHint("без іконки Lebase відкривається правим ⌘, ⌥⇧L або з Dock").foregroundStyle(Z.yellow) }
                    }
                }
            }
            if model.healthProblems.isEmpty { HealthSettingsCard() }
            MoreSettings(open: moreOpen(.general), summary: "клавіші повністю, вигляд, приватність, запуск") {
                VStack(spacing: 14) {
                    keys.id("keys")
                    look.id("look")
                    SCard("Запуск") {
                        SRow("Відкривати при вході", last: true) {
                            VStack(alignment: .leading, spacing: 4) {
                                SSwitch("разом з Mac", isOn: $s.loginItem).onChange(of: s.loginItem) { _, on in setLoginItem(on) }
                                SHint("інакше збір за розкладом відкриватиме аппку сам")
                                if let e = s.loginItemError { SHint(e).foregroundStyle(Z.red) }
                            }
                        }
                    }
                    .id("launch")
                    SCard("Приватність") {
                        SRow("Паролі й токени") {
                            HStack(spacing: 10) {
                                Image(systemName: "lock").foregroundStyle(Z.accentText)
                                Text({ let n = Secrets.list().count; return "у Keychain цього Mac · \(n) \(Plural.uk(n, "запис", "записи", "записів")) · \(PrivacyCopy.secrets)" }()).font(.z(size: 13)).foregroundStyle(Z.text2)
                                Button("Показати…") { s.showKeychain = true }
                            }
                        }
                        SRow("Звіти про помилки") {
                            VStack(alignment: .leading, spacing: 4) {
                                SSwitch("надсилати при падінні", isOn: $s.crashReports)
                                SHint("технічний звіт macOS при наступному запуску — без вмісту бази, задач і листів; шляхи замінено" + (DevSender.shared.configured ? "" : "; у цій збірці нікуди не надсилається"))
                            }
                        }
                        SRow("Анонімна статистика") {
                            VStack(alignment: .leading, spacing: 4) {
                                // Той самий перемикач, що «Ділитися цифрами з розробниками» на SET-01b (UserDefaults `analytics`).
                                SSwitch("ділитися цифрами з розробниками", isOn: $s.analytics)
                                SHint("які екрани відкриваються і скільки часу йде запуск агента — щоб знати, що покращувати; " + (DevSender.shared.configured ? "раз на тиждень, за минулий тиждень" : "у цій збірці нікуди не надсилається"))
                                LinkButton(title: "Використання цього Mac…") { s.usage = true }
                            }
                        }
                        // ST-22b: схеми, які Lebase відкриває без питань; нова — лише після «Відкрити» з галочкою в аркуші.
                        SRow("Програми без питань") { TrustedLinksList() }
                        // SET-01: «Контакт для відповідей» — запамʼятовується з вікна відгуку.
                        SRow("Контакт для відповідей", last: true) { ReplyContactRow() }
                    }
                    SCard("Налаштування") {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 10) {
                                Button("Налаштувати з початку") { SettingsOpener.close(); OnboardingController.shared.show() }
                                Spacer()
                                Button("Скинути все") { s.confirmReset = true }.buttonStyle(.plain).foregroundStyle(Z.red).font(.z(size: 12))
                            }
                            SHint("Майстер не чіпає базу — лише пропонує змінити налаштування. «Скинути все» файлів не видаляє, але скидає сфери і джерела в .lebase/config.json — повернути можна в «Історії змін». Експорт — у «Лабораторія → Розширене».")
                        }
                        .padding(16)
                    }
                }
            }
            .id("more-general")
        }
    }

    /// «Ти → Claude»: акаунт типового профілю, «Вийти…» / «Увійти…»; деталі — «Агент».
    private var claudeAccountRow: some View {
        Observing(object: ClaudeAccountState.shared) { st in
            let p = st.profile(agent.activeAppProfile)
            let loggedIn = p?.loggedIn == true
            HStack(spacing: 10) {
                if agent.claudePath == nil {
                    Text("Claude Code не знайдено").font(.z(size: 13)).foregroundStyle(Z.yellow)
                } else {
                    Text(p?.account ?? (loggedIn ? "увійдено" : p == nil ? "перевіряю…" : "не увійдено")).font(.z(size: 13)).foregroundStyle(Z.text2).lineLimit(1)
                    LinkButton(title: loggedIn ? "Вийти…" : "Увійти…") { if loggedIn { s.confirmLogout = true } else { loginDefault() } }.fixedSize()
                }
                Spacer()
                LinkButton(title: "Агент ›") { go(.agent) }.fixedSize()
            }
            .onAppear { refreshAccounts() }
        }
    }

    private var aboutChanged: Bool {
        s.role != (model.config.about?.role ?? "") || s.aboutText != (model.config.about?.text ?? "")
    }

    private func loadAbout() {
        s.role = model.config.about?.role ?? ""
        s.aboutText = model.config.about?.text ?? ""
    }

    /// Те саме «Заповнити з агента», що на кроці «Про тебе» майстра: чернетка в поля, у конфіг — лише по «Зберегти».
    private func fillAbout() {
        guard let claude = model.agent.claudePath, !s.aboutFilling else { return }
        s.aboutFilling = true; s.aboutFillNote = nil
        let dirs = OnboardingModel.claudeProfiles()
        let readme = model.lebase.root.appendingPathComponent("README.md")
        let root = model.lebase.root.path
        let st = s
        let mine = s.aboutText
        let env = model.agent.cliEnv   // той самий профіль Claude, що в агента
        Task { @MainActor in
            let (ctx, sug, login) = await OnboardingModel.fetchAbout(claude: claude, dirs: dirs, readme: readme, privateRoot: root,
                                                                     roles: OnboardingView.roles, existing: mine, env: env)
            st.aboutFilling = false
            guard !ctx.isEmpty else { st.aboutFillNote = "Claude Code поки нічого про тебе не знає — напиши кілька слів сам"; return }
            if login { st.aboutFillNote = "Claude не увійшов — увійди в розділі «Агент» і спробуй ще раз"; return }
            guard let sug, let text = sug.text else { st.aboutFillNote = "Агент не відповів як треба — спробуй ще раз або напиши сам"; return }
            if !st.aboutDraft { st.aboutBefore = (st.role, st.aboutText) }
            // Написане людиною не затирається — агент доповнює (SET-01c); роль — лише якщо порожня.
            if let r = sug.roles, st.role.trimmed.isEmpty { st.role = r.joined(separator: ", ") }
            st.aboutText = AboutSuggestion.merge(human: st.aboutText, agent: text)
            st.aboutDraft = true
            st.aboutFillNote = "чернетка агента · звідки: \(sug.usedSources(in: ctx).map(\.title).joined(separator: ", "))"
        }
    }

    /// «Скасувати» чернетку агента — поле як було до «Заповнити».
    private func cancelAboutDraft() {
        s.role = s.aboutBefore.role; s.aboutText = s.aboutBefore.text
        s.aboutDraft = false; s.aboutFillNote = nil
    }

    private func saveAbout() {
        let role = s.role.trimmed, text = s.aboutText.trimmed
        model.updateConfig { c in
            var a = c.about ?? .init()
            a.role = role.isEmpty ? nil : role
            a.text = text.isEmpty ? nil : text
            c.about = a
        }
        s.aboutDraft = false; s.aboutFillNote = nil
        model.showToast("Про тебе — збережено")
    }

    /// Зберегти налаштування (UserDefaults + сфери і джерела з `.lebase/config.json`) у JSON; false — скасовано або не записалось.
    @discardableResult
    private func exportSettings() -> Bool {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "lebase-settings-\(DateFormats.isoDay.string(from: Date())).json"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url,
              let dict = UserDefaults.standard.persistentDomain(forName: Bundle.main.bundleIdentifier ?? "dev.letrams.lebase") else { return false }
        // Дати й Data в UserDefaults валили JSONSerialization винятком — перетворення в ядрі, `SettingsExport`.
        let cfg = (try? JSONEncoder().encode(model.config)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        guard let data = SettingsExport.data(defaults: dict, config: cfg), (try? data.write(to: url)) != nil else {
            model.showToast("Не вдалось зберегти налаштування")
            return false
        }
        model.showToast("Налаштування → \(url.lastPathComponent)")
        return true
    }

    private func resetAll() {
        let keep = ["lebasePath", "onboardingDone", "migratedFromZvod", "lastLaunchedVersion"]
        let d = UserDefaults.standard
        for k in d.dictionaryRepresentation().keys where !keep.contains(k) && !k.hasPrefix("NS") { d.removeObject(forKey: k) }
        // ST-22: сфери і джерела — теж до стандартних: сфери знову підхопляться з проєктів бази, джерела — з підключених MCP.
        model.updateConfig { c in c.spheres = []; c.sources = [] }
        model.showToast("Налаштування скинуто — перезапусти Lebase")
    }

    // MARK: Збір

    private var zvodka: some View {
        VStack(spacing: 14) {
            // ST-01c: вхід у SET-04a — «Статистика збору →» на SET-04.
            HStack {
                Spacer()
                LinkButton(title: "Статистика збору →") { s.zvodkaStats = true }
            }
            SCard("Коли") {
                scheduleRows
            }
            // SET-04e: «Збору нема що читати» — проблема, тож «Звідки» тоді на виду, а не в «Більше».
            if model.zvodkaSourcesEmpty == true { zvodkaSourcesCard }
            SCard("Що шукати і куди класти") {
                SRow("Шукати") {
                    let look = model.config.zvodka?.lookResolved ?? LebaseConfig.Zvodka.lookDefault
                    FlowRow {
                        ForEach(LebaseConfig.Zvodka.lookAll, id: \.id) { item in
                            let sel = look.contains(item.id)
                            Button {
                                model.updateConfig { c in
                                    var z = c.zvodka ?? .init()
                                    var l = z.lookResolved
                                    if sel { l.removeAll { $0 == item.id } } else { l.append(item.id) }
                                    z.look = l; c.zvodka = z
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    if sel { Image(systemName: "checkmark").font(.z(size: 10, weight: .bold)) }
                                    Text(item.title)
                                }
                                .font(.z(size: 12)).padding(.horizontal, 10).frame(height: 26)
                                .foregroundStyle(sel ? Z.accentText : Z.text2)
                                .background(sel ? Z.accent.opacity(0.14) : Z.raised, in: Capsule())
                                .overlay(Capsule().strokeBorder(sel ? Z.accent.opacity(0.45) : .clear))
                            }
                            .buttonStyle(.plain)
                        }
                        // SET-04 «+ своє»: описати словами — рядок у «Своя інструкція» Збору.
                        LookCustomChip { what in
                            let root = model.lebase.root
                            let parts = ZvodkaRule.split(ZvodkaRuns.rules(lebase: root))
                            let url = ZvodkaRuns.rulesURL(root)
                            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                            try? ZvodkaRule.file(instruction: ZvodkaRule.addingLook(what, to: parts.instruction.joined(separator: "\n")).components(separatedBy: "\n"), rules: parts.rules)
                                .write(to: url, atomically: true, encoding: .utf8)
                            model.zvodkaRulesSaved(quiet: true)
                            NotificationCenter.default.post(name: .zvodkaRulesChanged, object: nil)
                            model.showToast("Додав у «Своя інструкція»: шукати «\(what)»")
                        }
                    }
                }
                SRow("Знахідки") {
                    VStack(alignment: .leading, spacing: 6) {
                        SSegmented(options: [("propose", "пропонувати"), ("all", "додавати одразу"), ("auto", "одразу, якщо впевнений")], selection: $agent.zvodkaMode)
                        SHint("«одразу, якщо впевнений» — нові хвости додаються самі, сумнівне чекає в зборі")
                    }
                }
                SRow("Сповіщення", last: true) {
                    SSegmented(options: [("questions", "лише питання до мене"), ("each", "після кожного"), ("never", "ніколи")], selection: $model.zvodkaNotify)
                }
            }
            MoreSettings(open: moreOpen(.zvodka), summary: "модель Збору, звідки читає, скіл, пояснення, своя інструкція") {
                VStack(spacing: 14) {
                    // 21.11: «Модель Збору» — окремо від моделі агента; типово Opus (≈ удвічі дешевше за Fable на тих самих прогонах).
                    SCard("Модель") {
                        SRow("Модель Збору", last: true) {
                            VStack(alignment: .leading, spacing: 4) {
                                SSegmented(options: [(AgentModelRoute.zvodkaDefault, "Opus"), ("sonnet", "Sonnet"), ("fable", "Fable"), (AgentModelRoute.zvodkaAsAgent, "як в агента")],
                                           selection: Binding(get: { UserDefaults.standard.string(forKey: "zvodkaModel") ?? AgentModelRoute.zvodkaDefault },
                                                              set: { UserDefaults.standard.set($0, forKey: "zvodkaModel"); model.objectWillChange.send() }))
                                SHint("Збір — найдорожчий запуск: на Opus прогін ≈ $2, на Fable — $3–4. Скільки виходить у тебе — «Статистика збору →».")
                            }
                        }
                    }
                    if model.zvodkaSourcesEmpty != true { zvodkaSourcesCard }
                    ZvodkaSkillCard()
                    SCard("Як пояснювати і зберігати") {
                        // MAIN-10c (3): підпис «✦ чому» під знахідками.
                        SRow("Пояснювати знахідки") {
                            VStack(alignment: .leading, spacing: 4) {
                                SSegmented(options: [("auto", "перші \(FirstRun.whyLimit)"), ("always", "завжди"), ("never", "ніколи")], selection: $model.zvodkaWhyMode)
                                SHint("«✦ чому» — звідки знахідка і чому вона твоя; так видно логіку Збору і що правити")
                            }
                        }
                        // SET-04b
                        SRow("Збереження") {
                            VStack(alignment: .leading, spacing: 4) {
                                SSwitch("зберегти, що скіл лишив", isOn: $agent.zvodkaAutocommit)
                                SHint("що скіл Збору лишив незбереженим — однією версією після прогону")
                            }
                        }
                        SRow("Своя інструкція", last: true) {
                            VStack(alignment: .leading, spacing: 6) {
                                TextEditor(text: $s.rules).font(.z(size: 13)).scrollContentBackground(.hidden)
                                    .padding(6).frame(height: 110)
                                    .background(Z.raised, in: RoundedRectangle(cornerRadius: 10))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.line))
                                    .onChange(of: s.rules) { _, _ in s.rulesSaved = false }
                                // SET-04b: «Зберегти» активна, лише коли є зміни.
                                HStack(spacing: 10) {
                                    Button("Зберегти") { saveRules() }.buttonStyle(PillButtonStyle(primary: !s.rulesSaved)).disabled(s.rulesSaved)
                                    if !s.rulesSaved { Text("незбережені зміни").font(.z(size: 12)).foregroundStyle(Z.yellow) }
                                    Spacer()
                                }
                                SHint("що врахувати в кожному зборі — правило на рядок · .lebase/zvodka/rules.md")
                            }
                        }
                        // SET-04c: правила «куди класти» — списком під інструкцією (той самий rules.md).
                        ZvodkaRulesList(onSaved: { loadRules() })
                            .padding(.horizontal, 16).padding(.bottom, 14)
                            .onReceive(NotificationCenter.default.publisher(for: .zvodkaRulesChanged)) { _ in loadRules() }
                    }
                }
            }
            .id("more-zvodka")
        }
    }

    /// «Звідки» Збору: джерела в зборі з перемикачем, Jira, «Налаштувати джерела».
    private var zvodkaSourcesCard: some View {
        SCard("Звідки") {
                let srcs = McpServer.deduped((model.mcpServers ?? []).filter { $0.status != .notConfigured })
                let on = srcs.filter { srv in SourcesSettings.collects(srv, model.config.sources.first { $0.name == srv.name }) }
                VStack(alignment: .leading, spacing: 0) {
                    if model.mcpServers == nil { Text("питаю Claude Code про джерела…").font(.z(size: 13)).foregroundStyle(Z.muted).padding(.vertical, 6) }
                    // SET-04e (21.11): «Збору нема що читати» — жовта смужка; джерела є, але вимкнені — «Увімкнути в зборі».
                    if model.zvodkaSourcesEmpty == true {
                        HStack(spacing: 12) {
                            Text("!").font(.z(size: 13, weight: .bold)).foregroundStyle(Z.yellow)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Збору нема що читати").font(.z(size: 13, weight: .semibold))
                                Text("Жодне джерело не в зборі — розклад працює, але нічого не принесе.").font(.z(size: 12)).foregroundStyle(Z.muted)
                            }
                            Spacer(minLength: 8)
                            if srcs.isEmpty {
                                Button("Додати джерело") { SourcesSettings.openAdd = true; go(.sources) }.buttonStyle(PillButtonStyle(primary: true))
                            } else {
                                Button("Увімкнути в зборі") {
                                    model.updateConfig { c in
                                        for srv in srcs {
                                            var x = c.sources.first { $0.name == srv.name } ?? .init(name: srv.name, role: srv.guessedRole)
                                            x.enabled = true
                                            c.sources.removeAll { $0.name == srv.name }; c.sources.append(x)
                                        }
                                    }
                                }.buttonStyle(PillButtonStyle(primary: true))
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(Z.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.yellow.opacity(0.3)))
                        .padding(.vertical, 8)
                    }
                    ForEach(on) { srv in
                        let b = model.config.sources.first { $0.name == srv.name }
                        HStack(spacing: 10) {
                            Text(srv.title.capitalizedFirst).font(.z(size: 13, weight: .semibold)).frame(width: 150, alignment: .leading)
                            Text(sourceSummary(b)).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                            Spacer()
                            Toggle("", isOn: Binding(get: { true }, set: { v in
                                model.updateConfig { c in
                                    var x = c.sources.first { $0.name == srv.name } ?? .init(name: srv.name, role: srv.guessedRole)
                                    x.enabled = v
                                    c.sources.removeAll { $0.name == srv.name }; c.sources.append(x)
                                }
                            })).toggleStyle(.switch).labelsHidden().controlSize(.small)
                        }
                        .padding(.vertical, 6)
                        Rectangle().fill(Z.hairline).frame(height: 1)
                    }
                    if model.config.jira != nil { jiraZvodkaRows }
                    HStack {
                        Spacer()
                        LinkButton(title: "Налаштувати джерела") { go(.sources) }
                    }
                    .padding(.vertical, 8)
                }
                .padding(.horizontal, 16)
                .onAppear { if model.mcpServers == nil { model.refreshMcp() } }
            }
    }

    // SET-03o (6): Jira у «Звідки» — знімок аппки; під ним «ще коментарі й історія змін — через Jira MCP».
    @ViewBuilder private var jiraZvodkaRows: some View {
        let boards = model.config.jiraBoards
        let spheres = Array(Set(boards.map { model.sphereTitle($0.project) })).sorted().joined(separator: ", ")
        HStack(spacing: 10) {
            Text("Jira").font(.z(size: 13, weight: .semibold)).frame(width: 150, alignment: .leading)
            Text("\(boards.count) \(Plural.uk(boards.count, "дошка", "дошки", "дошок"))" + (spheres.isEmpty ? "" : " → \(spheres)") + " · нове і змінене")
                .font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
            Spacer()
            Toggle("", isOn: Binding(get: { model.config.jira?.collect ?? true }, set: { v in model.updateConfig { $0.jira?.collect = v } }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
        }
        .padding(.vertical, 6)
        HStack(spacing: 10) {
            Text("ще коментарі й історія змін — через Jira MCP").font(.z(size: 12)).foregroundStyle(Z.muted).padding(.leading, 24)
            Spacer()
            Toggle("", isOn: Binding(get: { model.config.jira?.mcpExtras ?? false }, set: { v in model.updateConfig { $0.jira?.mcpExtras = v } }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
                .disabled(!(model.config.jira?.collect ?? true))
        }
        .padding(.bottom, 6)
        .help("Знімок дає задачі і статуси; коментарі й історію Збір читає лише через Jira MCP і лише коли тут увімкнено")
        Rectangle().fill(Z.hairline).frame(height: 1)
    }

    /// «3 папки · лише згадки і відповіді», «усе джерело → Робота».
    private func sourceSummary(_ b: LebaseConfig.SourceBinding?) -> String {
        var parts: [String] = []
        if let r = b?.routes, !r.isEmpty { parts.append(r.map(\.match).filter { !$0.isEmpty }.joined(separator: ", ")) }
        else if let sp = b?.spheres, !sp.isEmpty { parts.append("усе → " + sp.map { model.sphereTitle(ProjectCode($0)) }.joined(separator: ", ")) }
        else { parts.append("усе, за змістом") }
        let take = b?.take ?? model.config.zvodka?.take ?? "mentions"
        parts.append(take == "all" ? "усе нове" : "лише згадки і відповіді")
        return parts.joined(separator: " · ")
    }

    private func loadRules() {
        // SET-04c: у полі — лише «Своя інструкція»; правила сфер — списком нижче.
        s.rules = ZvodkaRule.split(ZvodkaRuns.rules(lebase: model.lebase.root)).instruction.joined(separator: "\n")
        s.rulesSaved = true
    }

    private func saveRules() {
        let url = ZvodkaRuns.rulesURL(model.lebase.root)
        let lines = s.rules.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            .map { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0 }
        // Правила сфер (SET-04c) — з диска, як є; рядок у полі, що виглядає як правило сфери, теж стане рядком списку.
        let onDisk = ZvodkaRule.split(ZvodkaRuns.rules(lebase: model.lebase.root)).rules
        let typed = ZvodkaRule.split(lines)
        let text = ZvodkaRule.file(instruction: typed.instruction, rules: onDisk + typed.rules)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
            s.rulesSaved = true
            model.zvodkaRulesSaved()
        } catch { model.showToast("Не вдалося: \(error.localizedDescription)") }
    }

    @ViewBuilder private var scheduleRows: some View {
        SRow("Розклад") {
            VStack(alignment: .leading, spacing: 8) {
                SSwitch("за розкладом, навіть коли вікно закрите", isOn: $s.scheduleEnabled)
                    .onChange(of: s.scheduleEnabled) { _, _ in applySchedule() }
                if s.scheduleEnabled {
                    FlowRow {
                        ForEach(ZvodkaSchedule.parseTimes(s.scheduleTimes), id: \.self) { t in
                            let label = ZvodkaSchedule(enabled: true, times: [t], weekdaysOnly: true).timesLabel
                            HStack(spacing: 4) {
                                Text(label)
                                Button { removeTime(label) } label: { Image(systemName: "xmark").font(.z(size: 9, weight: .semibold)) }
                                    .buttonStyle(.plain).foregroundStyle(Z.faint).accessibilityLabel("Прибрати \(label)")
                            }
                            .font(.z(size: 12)).padding(.leading, 10).padding(.trailing, 8).frame(height: 26)
                            .background(Z.raised, in: Capsule())
                        }
                        if s.addingTime {
                            TextField("", text: $s.newTime, prompt: Text("16:00"))
                                .textFieldStyle(.plain).font(.z(size: 12)).frame(width: 52)
                                .padding(.horizontal, 10).frame(height: 26)
                                .background(Z.raised, in: Capsule())
                                .onSubmit(addTime)
                        } else {
                            Button { s.addingTime = true } label: {
                                Text("+ час").font(.z(size: 12)).foregroundStyle(Z.accentText)
                                    .padding(.horizontal, 10).frame(height: 26)
                                    .overlay(Capsule().strokeBorder(Z.accent.opacity(0.45), style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if let m = s.scheduleMessage { SHint(m).foregroundStyle(m.hasPrefix("ok") ? Z.green : Z.red) }
            }
        }
        // SET-04: «Пн–Пт / щодня»; «у вихідні» прибрано (рішення 08.11).
        SRow("Дні") {
            SSegmented(options: [(true, "Пн–Пт"), (false, "щодня")], selection: $s.weekdaysOnly)
                .onChange(of: s.weekdaysOnly) { _, _ in applySchedule() }
        }
        SRow("Ще") {
            SSwitch("при відкритті Mac, якщо пропущено", isOn: Binding(
                get: { UserDefaults.standard.object(forKey: "zvodkaCatchUp") as? Bool ?? true },
                set: { UserDefaults.standard.set($0, forKey: "zvodkaCatchUp"); model.objectWillChange.send() }))
        }
        // Варіант A: «Зібрати зараз» — у «Коли» (та сама дія, що в «Джерелах» і menu bar).
        SRow("Зараз", last: true) {
            Button("Зібрати зараз") { model.runZvodka() }.disabled(!model.agent.isAvailable)
        }
    }

    // MARK: База

    private var base: some View {
        VStack(spacing: 14) {
            SCard("Папка") {
                SRow("Де лежить") {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            SValue(model.lebase.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                            Button("Показати у Finder") { NSWorkspace.shared.activateFileViewerSelecting([model.lebase.root]) }
                            Button("Змінити…") { if let u = Self.pickFolder(model) { s.pendingBase = u } }
                        }
                        SHint("зміна папки нічого не видаляє — Lebase просто почне працювати з новою")
                    }
                }
                SRow("Структура", last: true) {
                    let fm = FileManager.default, root = model.lebase.root
                    let native = fm.fileExists(atPath: root.appendingPathComponent("tasks.md").path) && fm.fileExists(atPath: root.appendingPathComponent("index.md").path)
                    let kind = fm.fileExists(atPath: root.appendingPathComponent(".obsidian").path) ? "Obsidian" : "твоєї папки"
                    VStack(alignment: .leading, spacing: 6) {
                        SValue(native ? "формат lebase" : "адаптуюсь до \(kind)")
                        SHint(native ? "tasks.md, index.md, meetings/, people/, projects/ — аппка читає як є"
                                     : "перезібрати під формат lebase — експеримент у «Лабораторії»")
                    }
                }
            }
            BaseSyncCard()
            MoreSettings(open: moreOpen(.base), summary: "перечитати базу, імпорт") {
                VStack(spacing: 14) {
                    // SET-04b: «Перечитати базу» — з menu bar сюди (рішення 08.11).
                    SCard("Індекс") {
                        SRow("Перечитати базу", last: true) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 10) {
                                    Button("Перечитати базу") { model.reload(); model.base.rescanNow(root: model.lebase.root) }
                                        .disabled(model.base.scanProgress != nil)
                                    if model.base.scanProgress == nil, let idx = model.base.index {
                                        let n = idx.files.count
                                        Text("\(n) \(Plural.uk(n, "файл", "файли", "файлів"))" + (model.base.scannedAt.map { " · " + DateFormats.HHmm.string(from: $0) } ?? ""))
                                            .font(.z(size: 12)).foregroundStyle(Z.muted)
                                    }
                                }
                                // SET-05a (8): смужка і «індексую N з M · пошук працює по старому індексу».
                                if let p = model.base.scanProgress {
                                    GeometryReader { g in
                                        Capsule().fill(Z.raised).overlay(alignment: .leading) {
                                            Capsule().fill(Z.accent).frame(width: g.size.width * min(1, Double(p.done) / Double(max(p.total, 1))))
                                        }
                                    }
                                    .frame(height: 6).frame(maxWidth: 360)
                                    Text("індексую \(p.done) з \(p.total) · пошук працює по старому індексу").font(.z(size: 11)).foregroundStyle(Z.faint)
                                } else {
                                    SHint("Перебудувати індекс пошуку і дерево. Потрібно після правок поза аппкою і поза git.")
                                }
                            }
                        }
                    }
                    // ONB-06g (4): «Повернутись пізніше» — той самий набір, що на кроці «База» онбордингу.
                    SCard("Імпорт") {
                        SRow("Імпорт", last: true) { SettingsImportRow() }
                    }
                }
            }
            .id("more-base")
        }
    }

    // MARK: Приватна зона

    /// Скорочення 30.11: приватна зона — з «Бази» в «Лабораторія → Розширене», підсторінкою. Поведінка та сама.
    private var privateZoneSettings: some View {
        VStack(spacing: 14) {
            // 20.11: база в iCloud — приватної зони немає (iCloud синхронізує всю теку), замість налаштувань — пояснення.
            if BaseSync.isInICloud(model.lebase.root, root: BaseSync.iCloudRoot()) {
                SCard("Приватна зона") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("База в iCloud Drive — приватної зони тут немає: iCloud синхронізує всю теку.").font(.z(size: 13))
                        SHint("Найчутливіше тримай поза базою. Потрібна приватна зона — поверни базу на цей Mac або вибери приватний GitHub: туди приватне не йде.")
                    }
                    .padding(16)
                }
            } else {
            SCard("Приватна зона") {
                SRow("Що там") {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            let n = model.base.index?.files.filter(\.isPrivate).count
                            Text(n.map { "\($0) \(Plural.uk($0, "файл", "файли", "файлів"))" } ?? BaseIndex.privatePaths.joined(separator: ", ")).font(.z(size: 13))
                            Button("Відкрити") { SettingsOpener.goToApp { model.openBase(BaseIndex.privatePaths.first ?? PrivatePaths.defaultPaths[0]) } }
                        }
                        SHint(PrivacyCopy.agentShort(model.agent.access) + ", не індексується, не йде в git")
                    }
                }
                // SET-05 · Де: шляхи зони (.lebase/config.json → private_paths) і попередження git (`ZoneGitWarnings`).
                SRow("Де") {
                    VStack(alignment: .leading, spacing: 6) {
                        // SET-05a (8): папки зони чипами з «×»; «+ Ще папка…» — вибір папки всередині бази, додана стає чипом.
                        FlowRow {
                            ForEach(BaseIndex.privatePaths, id: \.self) { p in
                                HStack(spacing: 6) {
                                    Text(p + "/").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.text)
                                    if BaseIndex.privatePaths.count > 1 {
                                        Button { setPrivatePaths(BaseIndex.privatePaths.filter { $0 != p }) } label: {
                                            Image(systemName: "xmark").font(.z(size: 9, weight: .bold)).foregroundStyle(Z.faint)
                                        }
                                        .buttonStyle(.plain).help("Прибрати з приватної зони — файли лишаються, але стануть видимими агенту й пошуку")
                                        .accessibilityLabel("Прибрати \(p) з приватної зони")
                                    }
                                }
                                .padding(.horizontal, 8).frame(height: 24)
                                .background(Z.raised, in: RoundedRectangle(cornerRadius: 6))
                                .contextMenu { Button("Змінити…") { choosePrivatePath(replacing: p) } }
                            }
                            LinkButton(title: "+ Ще папка…") { choosePrivatePath(replacing: nil) }
                        }
                        ZoneGitWarningsList(base: model.base, zones: BaseIndex.privatePaths)
                    }
                }
                SRow("Захист") { Text("Touch ID або пароль Mac").font(.z(size: 13)).foregroundStyle(Z.text2) }
                SRow("Блокувати", last: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        SSegmented(options: [(1, "через 1 хв"), (5, "через 5 хв"), (15, "через 15 хв")], selection: $privateZone.minutes)
                        SHint(PrivacyCopy.agentLong(model.agent.access) + " Пошук і ⌘K не індексують; сон, блокування екрана або ⌘L — одразу закривається.")
                    }
                }
            }
            }
        }
    }

    // MARK: Агент

    private var agentSection: some View {
        agentSectionBody.onAppear { refreshAccounts() }
    }

    /// SET-06b «Відкрити налаштування» з помилки запуску: поле ключа відкрите і у фокусі.
    private func takeApiKeyRequest() {
        guard SettingsOpener.requestedApiKey else { return }
        SettingsOpener.requestedApiKey = false
        go(.agent)
        s.showApiKey = true
        s.apiKeyFocus += 1
    }

    private var agentSectionBody: some View {
        VStack(spacing: 14) {
            SCard("На чому працює") {
                VStack(spacing: 0) {
                    // SET-06 «Мій Claude · Claude Code 2.1, підписка Max · увійдено» — `claude --version` + `auth status` типового профілю.
                    Observing(object: ClaudeAccountState.shared) { st in
                        let info = ClaudeEngineInfo(found: agent.claudePath != nil, state: st)
                        // SET-06 / SET-06d: другий рядок — пошта і що це типовий акаунт; «Вийти…» / «Увійти…».
                        let p = st.profile(agent.activeAppProfile)
                        let email = p?.account
                        let loggedIn = p?.loggedIn == true
                        engineRow(selected: !agent.useApiKey, title: "Мій Claude", sub: info.subtitle, badge: info.badge,
                                  note: (email.map { "\($0) · " } ?? "") + "типовий акаунт — ним працюють Збір і сфери без свого акаунта",
                                  trailing: agent.claudePath == nil ? nil : AnyView(
                                    LinkButton(title: loggedIn ? "Вийти…" : "Увійти…") {
                                        if loggedIn { s.confirmLogout = true } else { loginDefault() }
                                    }.fixedSize())) { agent.useApiKey = false }
                    }
                    Rectangle().fill(Z.hairline).frame(height: 1)
                    let hasKey = Secrets.exists(source: "anthropic")
                    // Ключ не приймається (пауза ST-04 «ключ») — бейдж червоний, поле заміни відкрите.
                    let keyRejected = agent.limit == .apiKey
                    // SET-06: без ключа — «Вставити ключ» праворуч (відкриває поле, не перемикає агента).
                    engineRow(selected: agent.useApiKey, title: "API-ключ Anthropic", sub: "оплата за використання",
                              badge: !hasKey ? nil : keyRejected ? ("ключ не приймається", Z.red) : ("ключ у Keychain", Z.green),
                              trailing: hasKey || s.showApiKey ? nil : AnyView(
                                Button("Вставити ключ") { s.showApiKey = true; s.apiKeyFocus += 1 }.buttonStyle(PillButtonStyle()))) {
                        if hasKey { agent.useApiKey = true } else { s.showApiKey = true }
                    }
                    // SET-06b: поле — поки ключа немає, «Змінити» або збережений не приймається (з полем у фокусі);
                    // інакше — збережений: «••••7Kq2», «Змінити» / «Прибрати».
                    if s.showApiKey || !hasKey && agent.useApiKey || keyRejected {
                        ApiKeyEntry(cancel: hasKey && !keyRejected ? { s.showApiKey = false } : nil,
                                    initial: keyRejected ? .invalid : nil, focusToken: s.apiKeyFocus) {
                            s.showApiKey = false
                        }
                        .padding(.horizontal, 16).padding(.bottom, 10)
                    } else if hasKey {
                        ApiKeyStored { s.showApiKey = true; s.apiKeyFocus += 1 }
                            .padding(.horizontal, 16).padding(.bottom, 10)
                    }
                }
                SRow("Модель", last: true) {
                    SSegmented(options: AgentRunner.models.map { ($0.alias, $0.title) }, selection: $agent.model)
                }
            }
            SCard("Межі") {
                SRow("Агент може") {
                    VStack(alignment: .leading, spacing: 6) {
                        SSegmented(options: [(AgentAccess.all, "усе"), (.edit, "база"), (.readOnly, "лише читати")], selection: $agent.access)
                        SHint(agent.access.help)
                    }
                }
                SRow("Дії назовні", last: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        SSegmented(options: AgentExternal.visible.map { ($0, $0.title) }, selection: $agent.external)
                        SHint("Jira, Slack, Telegram, пошта — інструкцією агенту; на збір не діє")
                    }
                }
            }
            // MAIN-02i (5): Агент → «Хвости» — фонова підготовка; назовні — лише після «так», не змінюється.
            SCard("Хвости") {
                SRow("Готувати сам") {
                    VStack(alignment: .leading, spacing: 4) {
                        SSegmented(options: TailsPrep.Settings.limits.map { ($0, TailsPrep.Settings.limitTitle($0)) },
                                   selection: Binding(get: { model.prepSettings.limit }, set: { model.prepSettings.limit = $0 }))
                        SHint("чернетки, контекст, кроки, оцінка — лише всередині бази, у треді хвоста тією ж сесією")
                    }
                }
                SRow("Назовні", last: true) {
                    Text("лише після твого «так» — не змінюється").font(.z(size: 13)).foregroundStyle(Z.muted)
                }
            }
            MoreSettings(open: moreOpen(.agent), summary: "ліміти, збереження, підготовка й розбір тижня, сон Mac, профілі Claude") {
                VStack(spacing: 14) {
                    SCard("Ліміти і збереження") {
                        SRow("Ліміт") {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Text(agent.dailyLimit == 0 ? "без ліміту" : "\(agent.dailyLimit) запусків / день").font(.z(size: 13, weight: .semibold))
                                        .foregroundStyle(agent.useApiKey ? Z.muted : Z.text)
                                    stepper(minus: { agent.dailyLimit = max(0, agent.dailyLimit - 5) }, plus: { agent.dailyLimit = min(200, agent.dailyLimit + 5) })
                                    Text("·").foregroundStyle(Z.faint)
                                    Text("\(agent.maxParallel) треди").font(.z(size: 13, weight: .semibold))
                                    stepper(minus: { agent.maxParallel = max(1, agent.maxParallel - 1) }, plus: { agent.maxParallel = min(5, agent.maxParallel + 1) })
                                }
                                SHint("сьогодні — \(agent.runsToday) \(Plural.uk(agent.runsToday, "запуск", "запуски", "запусків"))"
                                      + "; понад ліміт задачі чекають у черзі. Паралельно — треди задач і синк модулів (синк іде й поруч зі Збором)")
                            }
                        }
                        // MAIN-04f «Ліміти»: «− $5 / день +» — сума costUSD ходів через API-ключ за сьогодні (`AgentBudget`).
                        SRow("Ліміт на день") {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 0) {
                                    stepButton("−") { agent.dailyLimitUSD = max(0, agent.dailyLimitUSD - 1) }
                                    Text(agent.dailyLimitUSD == 0 ? "без ліміту" : "\(AgentBudget.usd(agent.dailyLimitUSD).replacingOccurrences(of: ".00", with: "")) / день")
                                        .font(.z(size: 12, weight: .semibold)).foregroundStyle(agent.useApiKey ? Z.text : Z.muted)
                                        .frame(minWidth: 70).padding(.horizontal, 6)
                                    stepButton("+") { agent.dailyLimitUSD = min(500, agent.dailyLimitUSD + 1) }
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.line))
                                SHint("Лише для API-ключа. З підпискою ліміт рахує Claude."
                                      + (agent.spentToday > 0 ? " Сьогодні — \(AgentBudget.usd(agent.spentToday)) через ключ." : ""))
                            }
                        }
                        SRow("Після запуску", last: true) {
                            VStack(alignment: .leading, spacing: 4) {
                                SSwitch("зберігати одразу після ходу", isOn: $agent.agentAutocommit)
                                SHint("вимкнено — «чекає збереження» у вкладці «Агент»")
                            }
                        }
                    }
                    .id("agentLimits")
                    SCard("Підготовка хвостів і розбір тижня") {
                        SRow("Коли") {
                            SSegmented(options: TailsPrep.When.allCases.map { ($0, $0.title) },
                                       selection: Binding(get: { model.prepSettings.when }, set: { model.prepSettings.when = $0 }))
                                .disabled(model.prepSettings.limit == 0)
                        }
                        SRow("Бюджет") {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(String(format: "до $%.0f на день", model.prepSettings.budgetUSD)).font(.z(size: 13))
                                SHint("з API-ключем; з підпискою — частина ліміту, на паузі ліміту не готую")
                            }
                        }
                        SRow("Розбір тижня", last: true) {
                            VStack(alignment: .leading, spacing: 6) {
                                SSegmented(options: WeeklyReview.Settings.weekdays.map { ($0.0, $0.1) },
                                           selection: Binding(get: { model.reviewSettings.weekday }, set: { model.reviewSettings.weekday = $0 }))
                                SSegmented(options: WeeklyReview.Settings.hours.map { ($0, "\($0):00") },
                                           selection: Binding(get: { model.reviewSettings.hour }, set: { model.reviewSettings.hour = $0 }))
                                SHint("старші 2 тижнів і «схоже, вже зроблено» — закрити, передати, агенту чи відкласти; за 2 год до нього агент шукає докази")
                            }
                        }
                    }
                    SCard("Сон Mac") {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(PowerGuard.shared.statusLabel).font(.z(size: 12)).foregroundStyle(PowerGuard.shared.held ? Z.green : Z.muted)
                            VStack(alignment: .leading, spacing: 2) {
                                SSwitch("Не засинати, поки агент працює", isOn: Binding(get: { PowerGuard.shared.whileAgent }, set: { PowerGuard.shared.whileAgent = $0; model.objectWillChange.send() }))
                                SHint("і поки йде Збір; потім — звичайний сон")
                            }
                            VStack(alignment: .leading, spacing: 2) {
                                SSwitch("На зарядці не засинати від простою", isOn: Binding(get: { PowerGuard.shared.onCharger }, set: { PowerGuard.shared.onCharger = $0; model.objectWillChange.send() }))
                                SHint("щоб Збір за розкладом і задачі з телефона відпрацювали вночі; від батареї не діє")
                            }
                            SHint("Із закритою кришкою Mac засинає завжди (крім зовнішнього монітора і зарядки). Задачі почекають у черзі.")
                        }
                        .padding(16)
                    }
                    Color.clear.frame(height: 0).id("agentMore")
                    SCard("Додатково") {
                        Button { s.agentAdvanced.toggle() } label: {
                            HStack(spacing: 6) {
                                Image(systemName: s.agentAdvanced ? "chevron.down" : "chevron.right").font(.z(size: 10))
                                Text("окремий акаунт для сфери, шлях до Claude Code").font(.z(size: 13)).foregroundStyle(Z.text2)
                                Spacer()
                                let own = model.spheres.filter { agent.configDirs[$0.code] != nil }.map(\.title)
                                // SET-06c: профіль без входу — жовта крапка і «N профіль потребує входу» замість переліку.
                                Observing(object: ClaudeAccountState.shared) { st in
                                    let n = st.profiles.values.filter { $0.loggedIn == false && $0.dirMissing != true }.count
                                    if n > 0 {
                                        HStack(spacing: 6) {
                                            Circle().fill(Z.yellow).frame(width: 7, height: 7)
                                            Text("\(n) \(Plural.uk(n, "профіль потребує", "профілі потребують", "профілів потребують")) входу").font(.z(size: 12)).foregroundStyle(Z.yellow)
                                        }
                                    } else if !own.isEmpty {
                                        Text(own.joined(separator: ", ") + " — свій акаунт").font(.z(size: 12)).foregroundStyle(Z.muted)
                                    }
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 10)
                        if s.agentAdvanced {
                            SRow("Claude Code") {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 8) {
                                        if let p = agent.claudePath {
                                            SValue(p.path)
                                            Button("Перевірити") { checkClaude(p); refreshAccounts(force: true) }
                                        } else {
                                            Text("не знайдено — PATH, /opt/homebrew/bin, ~/.local/bin").font(.z(size: 12)).foregroundStyle(Z.red)
                                        }
                                        // SET-06a «Змінити…»: свій шлях до claude (той самий, що «Вказати шлях…» у банері).
                                        Button("Змінити…") { ClaudeMissingBanner.choose(); refreshAccounts(force: true) }
                                    }
                                    if let c = s.claudeCheck { Text(c).font(.z(size: 12)).foregroundStyle(c.hasPrefix("ok") ? Z.green : Z.yellow) }
                                }
                            }
                            SRow("Модель за задачею") {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        // Легкі — `AgentModelRoute.isLight`: треди, порада порядку, пропозиції Inbox, синк модулів.
                                        Text("Легкі (треди, порада, Inbox, синк модулів)").font(.z(size: 12))
                                        SSegmented(options: [(true, "Sonnet"), (false, "як основна")], selection: $agent.lightModels)
                                    }
                                    Text("Решта — як «Модель» вище").font(.z(size: 12))
                                }
                            }
                            // SET-06c: профілі Claude — рядок на профіль: акаунт, вхід, сфери; «+ Новий профіль…».
                            SRow("Профілі Claude") {
                                VStack(alignment: .leading, spacing: 4) {
                                    // SET-06c: «Перевірити всі» — у заголовку блоку; «Перевірити» в рядку — лише цей профіль.
                                    HStack {
                                        Spacer()
                                        LinkButton(title: "Перевірити всі") { refreshAccounts(force: true) }.fixedSize()
                                    }
                                    profilesList
                                }
                            }
                            SRow("Акаунт по сферах", last: true) {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(model.spheres.filter { !$0.isArchived }) { sp in
                                        VStack(alignment: .leading, spacing: 4) {
                                            HStack(spacing: 8) {
                                                Circle().fill(model.sphereColor(ProjectCode(sp.code))).frame(width: 8, height: 8)
                                                Text(sp.title).font(.z(size: 12)).foregroundStyle(Z.text2).frame(width: 110, alignment: .leading)
                                                // SET-06a: меню зі знайдених профілів з акаунтом (email · підписка), не поле шляху.
                                                sphereProfileMenu(sp.code)
                                            }
                                            sphereProfileWarning(sp)
                                        }
                                    }
                                    // 24.11: з окремим профілем Lebase (Лабораторія) Збір іде ним, а не типовим профілем Claude Code.
                                    SHint("вибір зі знайдених профілів з акаунтом; Збір іде " + (model.agent.activeAppProfile != nil ? "профілем Lebase (\(AppProfile.expand(model.agent.appProfileDir)))" : "типовим профілем"))
                                }
                            }
                        }
                    }
                }
            }
            .id("more-agent")
        }
    }

    /// SET-06c: рядки профілів — типовий (ним іде Збір) і знайдені/вписані; статус входу, акаунт, сфери, дії.
    private var profilesList: some View {
        Observing(object: ClaudeAccountState.shared) { st in
            let titles = Dictionary(uniqueKeysWithValues: model.spheres.filter { !$0.isArchived }.map { ($0.code, $0.title) })
            let hidden = Set(UserDefaults.standard.stringArray(forKey: "hiddenProfiles") ?? [])
            let rows = ProfileList.rows(found: knownProfileDirs, assigned: agent.configDirs, titles: titles, hidden: hidden)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    let p = st.profile(r.dir)
                    HStack(alignment: .top, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text((r.dir ?? "~/.claude").replacingOccurrences(of: NSHomeDirectory(), with: "~") + (r.dir == nil ? " · типовий" : ""))
                                    .font(.z(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                                profileState(p, checking: st.isChecking(r.dir))
                            }
                            let acc = [p?.account, p?.plan].compactMap { $0 }.joined(separator: " · ")
                            Text(p?.dirMissing == true ? "папки немає" : acc.isEmpty ? "акаунт невідомий" : acc)
                                .font(.z(size: 11)).foregroundStyle(Z.muted)
                            HStack(spacing: 8) {
                                if r.spheres.isEmpty && !r.zvodka { Text("жодна сфера").font(.z(size: 11)).foregroundStyle(Z.faint) }
                                ForEach(r.spheres, id: \.self) { t in
                                    HStack(spacing: 4) {
                                        Circle().fill(model.sphereColor(ProjectCode(model.spheres.first { $0.title == t }?.code ?? t))).frame(width: 6, height: 6)
                                        Text(t).font(.z(size: 11)).foregroundStyle(Z.text2)
                                    }
                                }
                                // 24.11: з профілем Lebase Збір іде ним, а не типовим — тоді позначку не ставимо (підказка нижче каже, яким).
                                if r.zvodka, model.agent.activeAppProfile == nil { Text("Збір").font(.z(size: 11)).foregroundStyle(Z.muted) }
                            }
                        }
                        Spacer(minLength: 8)
                        if p?.loggedIn == false, let d = r.dir {
                            Button("Увійти…") { s.loginDir = d }.buttonStyle(PillButtonStyle(height: 26))
                        } else {
                            Button("Перевірити") { ClaudeAccountState.shared.refresh(claude: agent.claudePath, dirs: [r.dir], force: true) }
                                .buttonStyle(PillButtonStyle(height: 26)).disabled(st.isChecking(r.dir))
                        }
                        if p?.dirMissing != true {
                            Button { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: r.dir ?? NSHomeDirectory() + "/.claude")]) } label: {
                                Image(systemName: "folder")
                            }
                            .buttonStyle(IconButtonStyle()).help("Показати у Finder").accessibilityLabel("Показати у Finder")
                        }
                        if let d = r.dir, r.spheres.isEmpty {
                            Button("Прибрати") {
                                UserDefaults.standard.set(Array(hidden.union([d])), forKey: "hiddenProfiles"); refreshAccounts()
                            }
                            .buttonStyle(PillButtonStyle(height: 26)).help("Сховати з цього списку — папку профілю не видаляю")
                        }
                    }
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) { if i < rows.count - 1 { Rectangle().fill(Z.hairline).frame(height: 1) } }
                }
                LinkButton(title: "+ Новий профіль…") { s.newProfileFor = "" }.padding(.top, 6)
            }
        }
    }

    @ViewBuilder private func profileState(_ p: ProfileAuth?, checking: Bool) -> some View {
        if checking { Text("перевіряю…").font(.z(size: 11)).foregroundStyle(Z.muted) }
        else if let ok = p?.loggedIn {
            HStack(spacing: 4) {
                Circle().fill(ok ? Z.green : Z.red).frame(width: 6, height: 6)
                Text(ok ? "увійдено" : "не увійдено").font(.z(size: 11, weight: .semibold)).foregroundStyle(ok ? Z.green : Z.red)
            }
        }
    }

    /// Під сферою: профіль не увійшов — червоний рядок і «Увійти…»; той самий акаунт, що й типовий, — жовтий.
    @ViewBuilder private func sphereProfileWarning(_ sp: LebaseConfig.Sphere) -> some View {
        Observing(object: ClaudeAccountState.shared) { st in
            if let raw = agent.configDirs[sp.code] {
                let d = (raw as NSString).expandingTildeInPath
                let p = st.profile(d)
                if p?.loggedIn == false {
                    HStack(spacing: 8) {
                        Text(agent.blockedProfiles.contains(AgentProfileRoute.normalize(d))
                             ? "Агент не запускається для «\(sp.title)» — профіль не увійшов. Інші сфери працюють."
                             : "Профіль не увійшов — агент не запуститься для «\(sp.title)».")
                            .font(.z(size: 12)).foregroundStyle(Z.red).fixedSize(horizontal: false, vertical: true)
                        Button("Увійти…") { s.loginDir = d }.buttonStyle(PillButtonStyle(height: 26))
                    }
                    .padding(.leading, 16)
                } else if ProfileList.sameAsDefault(p, default: st.profile(nil)) {
                    Text("Той самий акаунт, що й типовий — окремий профіль тут нічого не змінює.")
                        .font(.z(size: 12)).foregroundStyle(Z.yellow).padding(.leading, 16)
                }
            }
        }
    }

    /// Профілі Claude для вибору: знайдені (`~/.claude`, `~/.claude-*`) + уже вписані в сфери.
    private var knownProfileDirs: [String] {
        var out: [String] = []
        for u in OnboardingModel.claudeProfiles() where u.lastPathComponent != ".claude" && !out.contains(u.path) { out.append(u.path) }
        for d in agent.configDirs.values.map({ ($0 as NSString).expandingTildeInPath }) where !out.contains(d) { out.append(d) }
        return out.sorted()
    }

    private func profileLabel(_ dir: String?, _ st: ClaudeAccountState) -> String {
        let p = st.profile(dir)
        let acc = [p?.account, p?.plan].compactMap { $0 }.joined(separator: " · ")
        let name = dir.map { $0.replacingOccurrences(of: NSHomeDirectory(), with: "~") } ?? "типовий"
        return acc.isEmpty ? name : acc + (dir == nil ? " · типовий" : "")
    }

    private func sphereProfileMenu(_ code: String) -> some View {
        Observing(object: ClaudeAccountState.shared) { st in
            let cur = agent.configDirs[code].map { ($0 as NSString).expandingTildeInPath }
            let bad = st.profile(cur)?.loggedIn == false
            Menu {
                Button(profileLabel(nil, st)) { agent.configDirs[code] = nil; refreshAccounts() }
                ForEach(knownProfileDirs, id: \.self) { d in
                    Button(profileLabel(d, st) + (st.profile(d)?.loggedIn == false ? " · не увійдено" : "")) {
                        agent.configDirs[code] = d.replacingOccurrences(of: NSHomeDirectory(), with: "~"); refreshAccounts()
                    }
                }
                Divider()
                Button("+ Новий профіль…") { s.newProfileFor = code }
                Button("Інша папка…") {
                    let p = NSOpenPanel(); p.canChooseDirectories = true; p.canChooseFiles = false; p.showsHiddenFiles = true
                    p.directoryURL = URL(fileURLWithPath: NSHomeDirectory()); p.prompt = "Вибрати профіль"
                    NSApp.activate(ignoringOtherApps: true)
                    if p.runModal() == .OK, let u = p.url { agent.configDirs[code] = u.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"); refreshAccounts() }
                }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(bad ? Z.red : Z.green).frame(width: 6, height: 6)
                    Text(profileLabel(cur, st)).font(.z(size: 12)).lineLimit(1)
                }
                .padding(.horizontal, 10).frame(width: 260, height: 28, alignment: .leading)
                .background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
    }

    /// SET-06/SET-06a: версія Claude Code і `auth status` типового профілю та профілів сфер — у фоні, з кешем на хвилину.
    private func refreshAccounts(force: Bool = false) {
        var dirs: [String?] = agent.configDirs.values.map { ($0 as NSString).expandingTildeInPath }
        dirs += knownProfileDirs.map { Optional($0) }
        if agent.appProfile { dirs.append(AppProfile.expand(agent.appProfileDir)) }
        ClaudeAccountState.shared.refresh(claude: agent.claudePath, dirs: dirs, force: force)
    }

    private func engineRow(selected: Bool, title: String, sub: String, badge: (String, Color)?, note: String? = nil,
                           trailing: AnyView? = nil, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack(spacing: 12) {
                Circle().strokeBorder(selected ? Z.accent : Z.faint, lineWidth: selected ? 5 : 2).frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.z(size: 13, weight: .semibold))
                    Text(sub).font(.z(size: 12)).foregroundStyle(Z.muted)
                    if let note { Text(note).font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer()
                if let b = badge { Badge(text: b.0, tint: b.1) }
                if let trailing { trailing }
            }
            .padding(.horizontal, 16).padding(.vertical, 10).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// SET-06d: вийти з Claude Code — `claude auth logout` тим профілем, яким іде агент (профіль Lebase — лише його).
    private func logout() {
        guard let claude = agent.claudePath else { return }
        let env = agent.cliEnv
        Task.detached {
            _ = try? Shell.run([claude.path, "auth", "logout"], env: env)
            await MainActor.run {
                ProfileAuthCache.shared.clear()
                refreshAccounts(force: true)
                model.runHealthCheck(force: true)
                model.showToast("Вийшов з Claude Code — агент і Збір чекають входу")
            }
        }
    }

    private func loginDefault() {
        if let d = agent.activeAppProfile { PauseBanner.openLoginCommand("CLAUDE_CONFIG_DIR=\(ShellQuote.sh(d)) claude auth login") }
        else { PauseBanner.openLoginCommand("claude auth login") }
    }

    private func stepper(minus: @escaping () -> Void, plus: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            stepButton("−", action: minus)
            Rectangle().fill(Z.line).frame(width: 1, height: 26)
            stepButton("+", action: plus)
        }
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.line))
    }

    // MARK: Клавіші

    // SET-07
    private var showHideRow: some View {
        // ST-11: без «Універсального доступу» — жовта підказка під рядком клавіші вікна.
        HotkeyRow(target: .global(2), title: "показати і сховати Lebase", fixed: WindowKey.trigger.title,
                  note: Permissions.accessibilityGranted ? nil
                      : "\(WindowKey.trigger.title) не працює без «Універсального доступу» · запасна \(HotKeys.shared.combo(2).label)",
                  configure: { s.more.insert(.general); s.scrollTo = "showhide" }) { model.objectWillChange.send() }
    }

    private var keys: some View {
        VStack(spacing: 14) {
            SCard("Гарячі клавіші") {
                // ST-11 (21.11): зайнята іншою аппкою комбінація — першою (конфлікт буває лише в глобальних).
                let busy2 = HotKeys.shared.conflicts.contains(HotKeys.shared.combo(.global(2)).label)
                let busy1 = HotKeys.shared.conflicts.contains(HotKeys.shared.combo(.global(1)).label)
                if busy2 && !busy1 { showHideRow }
                HotkeyRow(target: .global(1), title: "Quick-панель: задача, нотатка, агенту")
                if !(busy2 && !busy1) { showHideRow }
                ForEach(HotKeys.AppShortcut.allCases) { sc in
                    HotkeyRow(target: .app(sc), title: sc.title, last: sc == .tabs) { model.objectWillChange.send() }
                }
            }
            // SET-07a: картка одиночної клавіші — ті самі контроли, що у фішці ONB-10b; рядок у списку веде сюди.
            SCard("Показати і сховати Lebase") {
                if !s.accessibility {
                    HStack(spacing: 8) {
                        Circle().fill(Z.yellow).frame(width: 7, height: 7)
                        Text("\(WindowKey.trigger.title.capitalizedFirst) не працює — немає дозволу «Універсальний доступ»").font(.z(size: 12))
                        Spacer()
                        Text("поки що діє запасна \(HotKeys.shared.combo(.global(2)).label)").font(.z(size: 11)).foregroundStyle(Z.faint)
                        Button("Дозволити") { Permissions.requestAccessibility(); Permissions.openAccessibilitySettings() }
                            .buttonStyle(PillButtonStyle(primary: true))
                    }
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
                }
                SRow("Клавіша") {
                    VStack(alignment: .leading, spacing: 4) {
                        SSegmented(options: RightCommandTap.Trigger.allCases.map { ($0, $0.title) },
                                   selection: Binding(get: { WindowKey.trigger }, set: { WindowKey.trigger = $0; model.objectWillChange.send() }))
                        SHint("звичайні комбінації з правим ⌘ (⌘C, ⌘V) працюють як раніше — спрацьовує лише одиночний натиск")
                    }
                }
                if WindowKey.trigger == .doubleCommand {
                    SRow("Інтервал") {
                        VStack(alignment: .leading, spacing: 4) {
                            SSegmented(options: RightCommandTap.Interval.allCases.map { ($0, $0.title) },
                                       selection: Binding(get: { WindowKey.interval }, set: { WindowKey.interval = $0; model.objectWillChange.send() }))
                            SHint("два натиски будь-якого ⌘ за \(String(format: "%.2g", WindowKey.interval.seconds).replacingOccurrences(of: ".", with: ",")) с")
                        }
                    }
                }
                SRow("Де відкривати") {
                    SSegmented(options: [(true, "екран з курсором"), (false, "головний екран")],
                               selection: Binding(get: { WindowKey.onCursorScreen }, set: { WindowKey.onCursorScreen = $0; model.objectWillChange.send() }))
                }
                SRow("Повторний натиск") {
                    VStack(alignment: .leading, spacing: 4) {
                        SSwitch("ховає вікно", isOn: Binding(get: { WindowKey.toggleHides }, set: { WindowKey.toggleHides = $0; model.objectWillChange.send() }))
                        SHint("вимкнено — повторний натиск лише переводить фокус у Lebase")
                    }
                }
                HotkeyRow(target: .global(2), title: "запасна — коли правий ⌘ не ловиться (віддалений стіл, деякі клавіатури)", last: true) {
                    model.objectWillChange.send()
                }
            }
            .id("showhide")
            SCard("Quick-панель") {
                SRow("Режим за замовчуванням") {
                    VStack(alignment: .leading, spacing: 4) {
                        SSegmented(options: [(0, "Задача"), (1, "Нотатка"), (2, "Агенту")], selection: $s.quickMode)
                        SHint("режими модулів сюди не потрапляють — панель завжди відкривається одним із трьох")
                    }
                }
                SRow("Після запису", last: true) {
                    SSwitch("ховати панель і повертати фокус", isOn: Binding(get: { UserDefaults.standard.object(forKey: "quickHideAfter") as? Bool ?? true }, set: { UserDefaults.standard.set($0, forKey: "quickHideAfter"); model.objectWillChange.send() }))
                }
            }
            SCard("Дозволи macOS", link: ("Системні параметри", {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security")!)
            })) {
                permissionRow("Універсальний доступ — для правого ⌘", ok: s.accessibility, status: s.accessibility ? "дозволено" : "не дозволено") {
                    if !s.accessibility {   // 24.11: з дозволом кнопки немає
                        Button("Дозволити") { Permissions.requestAccessibility(); Permissions.openAccessibilitySettings() }
                    }
                }
                permissionRow("Сповіщення", ok: s.notifications == "дозволено", status: s.notifications ?? "…") {
                    if s.notifications != "дозволено" && s.notifications != nil {
                        Button("Увімкнути") { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!) }
                    }
                }
                permissionRow("Автозапуск разом з Mac", ok: s.loginItem, status: s.loginItem ? "дозволено" : "вимкнено") {
                    if !s.loginItem { LinkButton(title: "Запуск ↓") { s.scrollTo = "launch" } }
                }
                // SET-07 / SET-03q (6): той самий дозвіл, що в джерела «Календар»; «›» — сторінка джерела.
                let cal = MacCalendarStore.shared.access
                permissionRow("Календар — для джерела", ok: cal == .granted,
                              status: cal == .granted ? "дозволено" : cal == .denied ? "заборонено" : "не запитано", last: true) {
                    if cal == .notAsked { Button("Дозволити") { MacCalendarStore.shared.request() }.buttonStyle(PillButtonStyle()) }
                    else if cal == .denied { Button("Відкрити Системні параметри") { MacCalendarStore.openPrivacySettings() }.buttonStyle(PillButtonStyle()) }
                    LinkButton(title: "›") { SourcesSettings.openDetail = CalendarSourceRoute.id; go(.sources) }.fixedSize()
                }
            }
        }
    }

    private func permissionRow<A: View>(_ title: String, ok: Bool, status: String, last: Bool = false, @ViewBuilder action: () -> A) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(title).font(.z(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                action()
                Badge(text: status, tint: ok ? Z.green : Z.yellow)
            }
            .padding(.horizontal, 16).padding(.vertical, 7).frame(minHeight: 36)
            if !last { Rectangle().fill(Z.hairline).frame(height: 1) }
        }
    }

    // MARK: Вигляд

    // SET-08 (світла — MAIN-30b)
    private var look: some View {
        VStack(spacing: 14) {
            SCard("Вікно") {
                SRow("Навігація") {
                    VStack(alignment: .leading, spacing: 6) {
                        NavStylePicker(compact: true)
                        SHint("⌘⌥S — по колу: вкладки → бічна панель → іконки")
                    }
                }
                SRow("«Сьогодні»", last: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        Button("Редагувати блоки…") { SettingsOpener.goToApp { model.tab = .today; model.todayEditing = true } }
                        SHint("порядок, розміри, які блоки показувати — те саме, що ⚙ на самому «Сьогодні»")
                    }
                }
            }
            SCard("Menu bar і Dock") {
                SRow("На іконці") {
                    HStack(spacing: 14) {
                        SSwitch("крапка стану", isOn: Binding(get: { UserDefaults.standard.object(forKey: "menuDot") as? Bool ?? true }, set: { UserDefaults.standard.set($0, forKey: "menuDot"); model.objectWillChange.send() }))
                        SSwitch("лічильник Inbox", isOn: $s.menuInboxCount)
                    }
                }
                SRow("Іконка в Dock") {
                    VStack(alignment: .leading, spacing: 4) {
                        SSegmented(options: [(DockPolicy.withWindow, "коли відкрите вікно"), (.always, "завжди"), (.never, "ніколи")], selection: $s.dock)
                        SHint("вікно закрите — Lebase живе лише в menu bar; бейдж у Dock — Inbox або «?» від агента")
                    }
                }
                SRow("Меню", last: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        SSegmented(options: [(true, "коротке"), (false, "з хвостами на сьогодні")], selection: Binding(
                            get: { UserDefaults.standard.bool(forKey: "menuShort") }, set: { UserDefaults.standard.set($0, forKey: "menuShort"); model.objectWillChange.send() }))
                        SHint("рядки модулів у меню вмикаються в самому модулі — «Де видно»")
                    }
                }
            }
            SCard("Знайомство") {
                HStack {
                    // SET-08 / ST-03b (3): одне місце — пояснення розділів і фішки.
                    Text("Показати знову пояснення розділів і фішки: ⌥Space, правий ⌘, menu bar, ⌘⇧S, ⌘K, ⌘⌥S").font(.z(size: 13)).foregroundStyle(Z.text2)
                    Spacer()
                    Button("Показати знову") {
                        model.updateFirstRun { $0 = FirstRun.resetIntro($0) }
                        SettingsOpener.close(); OnboardingController.shared.showTour()
                    }
                }
                .padding(16)
            }
        }
    }

    // MARK: Модулі й оновлення

    // SET-10: Налаштування → Оновлення (updates.md).
    private var updates: some View { UpdatesSettings() }

    private func stepButton(_ t: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.z(size: 14, weight: .medium)).frame(width: 26, height: 26).background(Z.raised).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func removeTime(_ label: String) {
        let left = ZvodkaSchedule.parseTimes(s.scheduleTimes).filter { ZvodkaSchedule(enabled: true, times: [$0], weekdaysOnly: true).timesLabel != label }
        s.scheduleTimes = ZvodkaSchedule(enabled: true, times: left, weekdaysOnly: true).timesLabel
        if left.isEmpty { s.scheduleEnabled = false }
        applySchedule()
    }

    private func addTime() {
        let t = s.newTime.trimmed
        s.addingTime = false; s.newTime = ""
        guard !t.isEmpty else { return }
        guard !ZvodkaSchedule.parseTimes(t).isEmpty else { s.scheduleMessage = "Не розібрав час: формат 16:00"; return }
        s.scheduleTimes = s.scheduleTimes.trimmed.isEmpty ? t : s.scheduleTimes + ", " + t
        applySchedule()
    }

    private func refresh() {
        s.accessibility = Permissions.accessibilityGranted
        s.loginItem = SMAppService.mainApp.status == .enabled
        let st = s
        if Bundle.main.bundleURL.pathExtension == "app" {
            UNUserNotificationCenter.current().getNotificationSettings { set in
                let label: String
                switch set.authorizationStatus {
                case .authorized, .provisional: label = "дозволено"
                case .denied: label = "вимкнено"
                default: label = "ще не питали"
                }
                DispatchQueue.main.async { st.notifications = label }
            }
        }
        let repo = model.lebase.root
        Task.detached {
            let r = try? Shell.run(["git", "remote", "get-url", "origin"], cwd: repo)
            let url = (r?.ok ?? false) ? r!.stdout.trimmed : nil
            await MainActor.run { st.remote = url.map { $0.replacingOccurrences(of: NSHomeDirectory(), with: "~") } }
        }
    }

    private func loadSchedule() {
        let sch = model.agent.schedule
        s.scheduleEnabled = sch.enabled
        s.scheduleTimes = sch.timesLabel
        s.weekdaysOnly = sch.weekdaysOnly
    }

    private func applySchedule() {
        let times = ZvodkaSchedule.parseTimes(s.scheduleTimes)
        if s.scheduleEnabled && times.isEmpty { s.scheduleMessage = "Додай хоча б один час"; return }
        let current = model.agent.schedule
        if current.enabled == s.scheduleEnabled, current.times == times, current.weekdaysOnly == s.weekdaysOnly { return }
        let sch = ZvodkaSchedule(enabled: s.scheduleEnabled, times: times, weekdaysOnly: s.weekdaysOnly)
        do {
            try model.agent.applySchedule(sch)
            s.scheduleTimes = sch.timesLabel
            s.scheduleMessage = sch.enabled ? "ok · \(LaunchAgent.plistURL.lastPathComponent)" : "ok · LaunchAgent прибрано"
        } catch {
            s.scheduleMessage = error.localizedDescription
        }
    }

    private func checkClaude(_ path: URL) {
        s.claudeCheck = "перевіряю…"
        Task.detached {
            let v = try? Shell.run([path.path, "--version"])
            let msg: String
            if let v, v.ok {
                msg = "ok · \(v.stdout.trimmed)"
            } else {
                msg = "не запускається: \(v?.stderr.trimmed ?? "")"
            }
            await MainActor.run { s.claudeCheck = msg }
        }
    }

    private func setLoginItem(_ on: Bool) {
        guard on != (SMAppService.mainApp.status == .enabled) else { return }
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            s.loginItemError = nil
        } catch {
            s.loginItemError = "Не вдалося: \(error.localizedDescription). Працює лише з бандла .build/Lebase.app."
            s.loginItem = SMAppService.mainApp.status == .enabled
        }
    }

    /// Папка приватної зони — лише всередині бази; запис у `.lebase/config.json` → `private_paths`.
    private func choosePrivatePath(replacing old: String?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = model.lebase.root.appendingPathComponent(old ?? "me")
        panel.prompt = "Вибрати"
        panel.message = "Папка в базі за Touch ID: агенту заборонено, у git не йде"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let rel = PrivatePaths.relative(url, root: model.lebase.root) else {
            model.showToast("Приватна зона — лише папка всередині бази"); return
        }
        var list = BaseIndex.privatePaths
        if let old, let i = list.firstIndex(of: old) { list[i] = rel } else if !list.contains(rel) { list.append(rel) }
        setPrivatePaths(list)
    }

    private func setPrivatePaths(_ list: [String]) {
        let resolved = PrivatePaths.resolve(list)
        model.updateConfig { $0.privatePaths = resolved == PrivatePaths.defaultPaths ? nil : resolved }
    }

    /// Системний вибір папки бази; nil — скасовано.
    @MainActor static func pickFolder(_ model: AppModel) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = model.lebase.root
        panel.prompt = "Вибрати"
        panel.message = "Папка бази — з tasks.md та index.md або будь-яка з Markdown"
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url, url.standardizedFileURL != model.lebase.root.standardizedFileURL else { return nil }
        return url
    }

    @MainActor static func chooseLebase(_ model: AppModel) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = model.lebase.root
        panel.prompt = "Вибрати"
        panel.message = "Папка з tasks.md та index.md"
        NSApp.activate(ignoringOtherApps: true)
        if panel.runModal() == .OK, let url = panel.url { model.setLebase(url) }
    }
}

private struct Key: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.z(size: 12, design: .monospaced))
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Z.hairline))
    }
}


// MARK: - Компоненти налаштувань v2

/// Картка розділу: поверхня 14 pt, заголовок дрібними капітелями.
/// «Більше налаштувань ›» (скорочення 30.11): рідкісне розділу — під рядком, розгортається на місці, без нового вікна.
/// Згорнуте показує, що всередині, одним рядком.
struct MoreSettings<C: View>: View {
    @Binding var open: Bool
    let summary: String
    @ViewBuilder var content: () -> C
    init(open: Binding<Bool>, summary: String, @ViewBuilder content: @escaping () -> C) {
        _open = open; self.summary = summary; self.content = content
    }
    var body: some View {
        VStack(spacing: 14) {
            Button { withMotion { open.toggle() } } label: {
                HStack(spacing: 8) {
                    Text("Більше налаштувань").font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.text2)
                    Image(systemName: open ? "chevron.down" : "chevron.right").font(.z(size: 10, weight: .semibold)).foregroundStyle(Z.muted)
                    if !open { Text(summary).font(.z(size: 12)).foregroundStyle(Z.faint).lineLimit(1).truncationMode(.tail) }
                    Spacer()
                }
                .padding(.horizontal, 4).padding(.vertical, 6).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(open ? "Згорнути «Більше налаштувань»" : "Більше налаштувань: " + summary)
            if open { content().transition(Motion.rise()) }
        }
    }
}

struct SCard<C: View>: View {
    let title: String
    /// Посилання праворуч у заголовку (SET-07: «Дозволи macOS · Системні параметри»).
    var link: (String, () -> Void)? = nil
    /// Приглушений підпис праворуч у заголовку (SET-14: «увімкнено: N»).
    var note: String? = nil
    @ViewBuilder var content: () -> C
    init(_ title: String, link: (String, () -> Void)? = nil, note: String? = nil, @ViewBuilder content: @escaping () -> C) {
        self.title = title; self.link = link; self.note = note; self.content = content
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.muted)
                Spacer()
                if let note { Text(note).font(.z(size: 11)).foregroundStyle(Z.faint) }
                if let link { LinkButton(title: link.0, action: link.1) }
            }
            .padding(EdgeInsets(top: 12, leading: 16, bottom: 2, trailing: 16))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.hairline))
    }
}

/// Рядок: підпис 160 pt ліворуч, контрол праворуч, тонка лінія знизу.
/// Ширина підпису `SRow`: 160 — типово; у двоколонкових сторінках (SET-03j) — вужче.
private struct SRowLabelWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 160 }
extension EnvironmentValues {
    var sRowLabelWidth: CGFloat {
        get { self[SRowLabelWidthKey.self] }
        set { self[SRowLabelWidthKey.self] = newValue }
    }
}

struct SRow<C: View>: View {
    @Environment(\.sRowLabelWidth) private var labelWidth
    let label: String
    var last = false
    @ViewBuilder var content: () -> C
    init(_ label: String, last: Bool = false, @ViewBuilder content: @escaping () -> C) { self.label = label; self.last = last; self.content = content }
    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 16) {
                Text(label).font(.z(size: 13)).foregroundStyle(Z.text2).frame(width: labelWidth, alignment: .leading).padding(.top, 5)
                content().frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            if !last { Rectangle().fill(Z.hairline).frame(height: 1) }
        }
    }
}

/// Значення в «полі» тільки для читання.
struct SValue: View {
    let text: String
    var width: CGFloat? = nil
    init(_ text: String, width: CGFloat? = nil) { self.text = text; self.width = width }
    var body: some View {
        Text(text).font(.z(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            .padding(.horizontal, 12).frame(height: 30)
            .frame(width: width, alignment: .leading)
            .frame(maxWidth: width == nil ? .infinity : width, alignment: .leading)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.hairline))
            .textSelection(.enabled)
    }
}

/// Випадний список у вигляді поля (макет: «Мова ▾»).
struct SDropdown: View {
    let value: String
    let items: [(id: String, title: String)]
    var width: CGFloat = 180
    let pick: (String) -> Void
    var body: some View {
        Menu {
            ForEach(items, id: \.id) { it in Button(it.title == value ? "✓ \(it.title)" : it.title) { pick(it.id) } }
        } label: {
            HStack(spacing: 8) {
                Text(value).font(.z(size: 13)).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.z(size: 10)).foregroundStyle(Z.faint)
            }
            .padding(.horizontal, 10).frame(width: width, height: 30, alignment: .leading)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.hairline))
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

struct SHint: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(text).font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
    }
}

/// Перемикач-тумблер з підписом праворуч.
struct SSwitch: View {
    let title: String
    @Binding var isOn: Bool
    init(_ title: String, isOn: Binding<Bool>) { self.title = title; self._isOn = isOn }
    var body: some View {
        HStack(spacing: 8) {
            Toggle("", isOn: $isOn).toggleStyle(.switch).labelsHidden().controlSize(.small)
            Text(title).font(.z(size: 13))
        }
    }
}

/// Сегментований перемикач v2: доріжка #1B1C21, вибране — піднята поверхня з акцентною рамкою.
struct SSegmented<T: Hashable>: View {
    let options: [(T, String)]
    @Binding var selection: T
    /// ONB-06f: мітка «РАДИМО» в цьому варіанті; nil — без мітки.
    var recommended: T? = nil
    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, o in
                let sel = o.0 == selection
                Button { selection = o.0 } label: {
                    HStack(spacing: 4) {
                        Text(o.1).font(.z(size: 12, weight: sel ? .semibold : .regular))
                        if recommended == o.0 { Text("РАДИМО").font(.z(size: 9, weight: .bold)).foregroundStyle(Z.accentText) }
                    }
                        .foregroundStyle(sel ? Z.text : Z.muted)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(sel ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(sel ? Z.accent : .clear, lineWidth: 2))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Z.sidebar, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.hairline))
        .fixedSize()
    }
}


@MainActor
final class KeyRecorderState: ObservableObject {
    /// ST-11 (рішення 24.11 — за канвасом): запис — в окремому діалозі «Нова клавіша для …».
    @Published var dialog = false
    /// Записана комбінація в діалозі (ще не застосована) і хто її займає.
    @Published var picked: HotKeys.Combo?
    @Published var takenBy: String?
    @Published var recording = false
    @Published var tick = 0
    @Published var error: String?
    /// ST-11 «Вільні поруч» — після конфлікту.
    @Published var nearby: [HotKeys.Combo] = []
    var monitor: Any?
}

/// Рядок «Гарячі клавіші» (SET-07): клавіша, що робить, «змінити». Запис — нова комбінація з ⌘ / ⌥ / ⌃, Esc — скасувати;
/// зайнята своєю, системною клавішею macOS або іншою аппкою — не приймається, жовтий рядок з причиною.
struct HotkeyRow: View {
    let target: HotKeys.Target
    let title: String
    /// Незмінна основна клавіша (правий ⌘): тоді комбінація з запису — «запасна».
    var fixed: String? = nil
    var note: String? = nil
    /// SET-07a: замість «змінити» — «налаштувати ↓» (рядок клавіші вікна веде до своєї картки).
    var configure: (() -> Void)? = nil
    var last = false
    var changed: () -> Void = {}
    @StateObject private var st = KeyRecorderState()

    init(target: HotKeys.Target, title: String, fixed: String? = nil, note: String? = nil, last: Bool = false,
         configure: (() -> Void)? = nil, changed: @escaping () -> Void = {}) {
        self.target = target; self.title = title; self.fixed = fixed; self.note = note; self.last = last; self.changed = changed
        self.configure = configure
    }

    var body: some View {
        let c = HotKeys.shared.combo(target)
        let busy: String? = {
            if case .global = target, HotKeys.shared.conflicts.contains(c.label) { return "зайнята іншою аппкою — Lebase її не отримує" }
            return nil
        }()
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                HStack { Key(fixed ?? c.label) }.frame(width: 96, alignment: .leading)
                Text(title).font(.z(size: 13)).foregroundStyle(Z.text2).frame(maxWidth: .infinity, alignment: .leading)
                do {
                    if fixed != nil { Text("запасна \(c.label)").font(.z(size: 12)).foregroundStyle(Z.faint) }
                    if let configure {
                        LinkButton(title: "налаштувати ↓", action: configure)
                    } else {
                        if !HotKeys.shared.isDefault(target) { LinkButton(title: "типова") { apply(nil) } }
                        LinkButton(title: "змінити") { start() }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 7).frame(minHeight: 36)
            if let e = st.error ?? busy ?? note {
                Text(e).font(.z(size: 12)).foregroundStyle(Z.yellow).padding(.leading, 126).padding(.trailing, 16).padding(.bottom, 7)
            }
            if !last { Rectangle().fill(Z.hairline).frame(height: 1) }
        }
        .id(st.tick)
        .onDisappear { stop() }
        .sheet(isPresented: $st.dialog, onDismiss: stop) { recordDialog }
    }

    // ST-11 «Запис нової клавіші»: «Нова клавіша для …», записана комбінація великими клавішами; зайнята — жовта картка
    // з причиною, «Вільні поруч», «Скасувати» / «Все одно взяти» (лише системна клавіша macOS) / «Взяти <вільна>».
    private var recordDialog: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Нова клавіша для: \(title)").font(.z(size: 15, weight: .bold))
            HStack(spacing: 6) {
                if let p = st.picked {
                    ForEach(Array(keyParts(p).enumerated()), id: \.offset) { _, k in Key(k) }
                } else {
                    Text("натисни комбінацію з ⌘, ⌥ або ⌃ · Esc — скасувати").font(.z(size: 13)).foregroundStyle(Z.muted)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 56)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(st.takenBy != nil ? Z.yellow.opacity(0.5) : Z.accent.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: st.picked == nil ? [4, 3] : [])))
            if let e = st.error, st.takenBy == nil {
                Text(e).font(.z(size: 12)).foregroundStyle(Z.yellow)
            }
            if let who = st.takenBy, let p = st.picked {
                HStack(alignment: .top, spacing: 8) {
                    Text("!").font(.z(size: 13, weight: .bold)).foregroundStyle(Z.yellow)
                    Text(who == "системна клавіша macOS"
                         ? "\(p.label) — системна клавіша macOS. Можна забрати її собі — тоді в macOS вона перестане працювати."
                         : "\(p.label) уже зайнята: \(who).")
                        .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                }
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Z.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                if !st.nearby.isEmpty {
                    HStack(spacing: 6) {
                        Text("Вільні поруч:").font(.z(size: 12)).foregroundStyle(Z.muted)
                        ForEach(st.nearby, id: \.label) { c in Key(c.label) }
                    }
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Скасувати") { st.dialog = false }.buttonStyle(PillButtonStyle()).keyboardShortcut(.cancelAction)
                if let p = st.picked, st.takenBy == "системна клавіша macOS" {
                    Button("Все одно взяти") { st.dialog = false; apply(p) }.buttonStyle(PillButtonStyle())
                }
                if st.takenBy != nil, let n = st.nearby.first {
                    Button("Взяти \(n.label)") { st.dialog = false; apply(n) }.buttonStyle(PillButtonStyle(primary: true))
                } else if let p = st.picked, st.takenBy == nil {
                    Button("Взяти \(p.label)") { st.dialog = false; apply(p) }.buttonStyle(PillButtonStyle(primary: true))
                }
            }
            Text("перевірка одразу: системні, інші аппки, власні клавіші Lebase; пропонує вільні поруч").font(.z(size: 11)).foregroundStyle(Z.faint)
        }
        .padding(20)
        .frame(width: 440)
        .onAppear { listen() }
    }

    private func keyParts(_ c: HotKeys.Combo) -> [String] {
        let mods = HotKeys.modsLabel(c.mods)
        let rest = c.label.trimmingCharacters(in: CharacterSet(charactersIn: "⌘⌥⌃⇧ "))
        return mods.map { String($0) } + (rest.isEmpty ? [] : [rest])
    }

    private func start() {
        st.error = nil; st.nearby = []; st.picked = nil; st.takenBy = nil
        st.dialog = true
    }

    private func listen() {
        stopMonitor()
        st.recording = true
        st.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            if e.keyCode == 53 { st.dialog = false; return nil }   // Esc
            guard let combo = HotKeys.combo(from: e) else { st.error = "потрібен ⌘, ⌥ або ⌃"; NSSound.beep(); return nil }
            if case .app(let sc) = target, sc != .tabs, combo.key == nil {
                st.error = "цю клавішу не можна зробити шорткатом вікна"; NSSound.beep(); return nil
            }
            st.error = nil
            st.picked = combo
            if let who = HotKeys.shared.conflict(for: target, combo) {
                st.takenBy = who
                // ST-11: вільні поруч — та сама клавіша з іншими модифікаторами.
                let keyPart = combo.label.trimmingCharacters(in: CharacterSet(charactersIn: "⌘⌥⌃⇧ "))
                st.nearby = target == .app(.tabs) ? [] : KeyConflicts.nearby(combo.chord) { k in
                    var c = combo; c.mods = k.mods
                    return HotKeys.shared.conflict(for: target, c) == nil
                }.map { k in
                    var c = combo; c.mods = k.mods
                    c.label = HotKeys.modsLabel(k.mods) + (keyPart.count > 1 ? " " : "") + keyPart
                    return c
                }
                NSSound.beep()
            } else {
                st.takenBy = nil; st.nearby = []
            }
            return nil
        }
    }

    private func apply(_ combo: HotKeys.Combo?) {
        let old = HotKeys.shared.combo(target)
        HotKeys.shared.set(target, to: combo)
        stop()
        // Глобальну клавішу іншої аппки видно лише після спроби зареєструвати — тоді повертаємо стару.
        if case .global(let id) = target, let combo, HotKeys.shared.conflicts.contains(combo.label) {
            HotKeys.shared.rebind(id, to: old == HotKeys.defaults[id] ? nil : old)
            st.error = "\(combo.label) — зайнято іншою аппкою"
        }
        st.tick += 1
        changed()
    }

    private func stop() { stopMonitor() }

    private func stopMonitor() {
        if let m = st.monitor { NSEvent.removeMonitor(m) }
        st.monitor = nil; st.recording = false
    }
}


// SET-04 / ONB-08a «+ своє» — чип у «Що шукати»: поповер з полем «що ще шукати», ↵ — додати в «Своя інструкція».
struct LookCustomChip: View {
    let add: (String) -> Void
    @StateObject private var open = Flag()
    @StateObject private var text = LookCustomText()

    var body: some View {
        Button { open.on = true } label: {
            Text("+ своє").font(.z(size: 12)).foregroundStyle(Z.text2)
                .padding(.horizontal, 10).frame(height: 26)
                .overlay(Capsule().strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $open.on, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Що ще шукати?").font(.z(size: 12, weight: .semibold))
                TextField("напр. «запити на доступи», «відгуки клієнтів»", text: $text.value).textFieldStyle(ZFieldStyle())
                    .onSubmit(submit)
                Text("допишу в «Своя інструкція» збору").font(.z(size: 11)).foregroundStyle(Z.faint)
                HStack { Spacer(); Button("Додати", action: submit).buttonStyle(PillButtonStyle(primary: true)).disabled(text.value.trimmed.isEmpty) }
            }
            .padding(14).frame(width: 300)
        }
    }

    private func submit() {
        let v = text.value.trimmed
        guard !v.isEmpty else { return }
        add(v); text.value = ""; open.on = false
    }
}

@MainActor
final class LookCustomText: ObservableObject { @Published var value = "" }
