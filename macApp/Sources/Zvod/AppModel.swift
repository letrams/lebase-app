import SwiftUI
import UniformTypeIdentifiers
import ZvodCore

enum MainTab: Int, CaseIterable, Identifiable {
    case today = 1, tails, board, agent, meetings, base
    var id: Int { rawValue }
    /// Ключ у `config.tabs` (`MenuTabs`).
    var key: String {
        switch self {
        case .today: return "today"
        case .tails: return "tails"
        case .board: return "board"
        case .agent: return "agent"
        case .meetings: return "meetings"
        case .base: return "base"
        }
    }
    init?(key: String) { guard let t = MainTab.allCases.first(where: { $0.key == key }) else { return nil }; self = t }
    var title: String {
        switch self {
        case .today: return "Сьогодні"
        case .tails: return "Хвости"
        case .board: return "Борда"
        case .agent: return "Агент"
        case .meetings: return "Міти"
        case .base: return "База"
        }
    }
    /// Іконка вкладки (SF Symbols, близько до лінійних іконок макета v2).
    var icon: String {
        switch self {
        case .today: return "sun.max"
        case .tails: return "checklist"
        case .board: return "rectangle.split.3x1"
        case .agent: return "sparkles"
        case .meetings: return "person.2"
        case .base: return "folder"
        }
    }
}

/// Як показувати розділи: бічна панель, вузька колонка іконок, вкладки в шапці, або «авто» за шириною вікна.
enum NavStyle: String, CaseIterable, Identifiable {
    case sidebar, icons, tabs, auto
    var id: String { rawValue }
    var title: String {
        switch self { case .sidebar: return "Бічна панель"; case .icons: return "Іконки"; case .tabs: return "Вкладки"; case .auto: return "Авто" }
    }
    var subtitle: String {
        switch self {
        case .sidebar: return "Номери ⌘1–⌘6, лічильники, фокус і стан агента в панелі"
        case .icons: return "Вузька колонка, назви — підказкою"
        case .tabs: return "У шапці, вся ширина під контент — краще для тредів"
        case .auto: return "Вкладки, коли вікно вужче за \(Int(NavStyle.autoThreshold)) pt; інакше бічна панель"
        }
    }
    /// «Авто»: від 1280 — бічна панель, вужче — вкладки; нижче `compactBelow` — компакт за будь-якого вибору.
    static let autoThreshold: CGFloat = 1280
    static let compactBelow: CGFloat = 1100
    /// Що малювати при такій ширині вікна.
    func resolved(width: CGFloat) -> NavStyle {
        self == .auto ? (width < NavStyle.autoThreshold ? .tabs : .sidebar) : self
    }
    /// ⌘⌥S — по колу: вкладки → бічна панель → іконки (SET-08); з «Авто» — на вкладки.
    var next: NavStyle {
        switch self { case .tabs: return .sidebar; case .sidebar: return .icons; case .icons, .auto: return .tabs }
    }
}

/// Помилка дії — неблокуюча картка під шапкою головного вікна (ST-02a, `ErrorCardStrip`), не модальне вікно.
enum AppError: Identifiable {
    case fileChanged(String)
    case io(String)
    case git(String)
    /// Push відхилено: коміти лежать локально. `conflict` — remote має нові коміти, а pull --rebase дав конфлікт.
    case push(ahead: Int, conflict: Bool, log: String)
    /// Копії зміни модуля (worktree) вже немає — «Змінити ще раз» з тим самим проханням (19.11 / 21.11).
    case proposalGone(module: String, request: String, version: Int)

    var id: String { title + message }
    var title: String {
        switch self {
        case .fileChanged(let f): return "\(f) змінено поза аппкою"
        case .io: return "Не вдалося записати"
        case .git: return "Git"
        case .push(_, let conflict, _): return conflict ? "Не вдалося відправити на GitHub — там новіші зміни" : "Не вдалося відправити на GitHub"
        case .proposalGone: return "Зміну модуля не застосовано"
        }
    }
    var message: String {
        switch self {
        case .fileChanged: return "Поки ти редагував, файл змінила інша програма (агент, редактор). Твою правку не застосовано."
        case .io(let m), .git(let m): return m
        case .proposalGone(_, _, let v): return "Копія зміни модуля зникла — попроси зміну ще раз. Модуль лишився v\(v)."
        case .push(let n, let conflict, let log):
            let mine = n > 0 ? "Твої \(n) \(Plural.uk(n, "збереження лежить", "збереження лежать", "збережень лежать")) на цьому Mac, нічого не втрачено."
                             : "Збереження лежать на цьому Mac, нічого не втрачено."
            return conflict ? mine + " Аппка підтягне зміни і спробує ще раз."
                            : mine + (log.isEmpty ? "" : " " + String(log.split(separator: "\n").first ?? ""))
        }
    }
    /// Червона — дані не дійшли (push, коміт, запис); жовта — дію не виконано, але все ціле (файл змінено).
    var severe: Bool {
        switch self { case .fileChanged, .proposalGone: return false; default: return true }
    }
    /// Підпис праворуч від кнопок: «10:46 · git», «10:51 · tasks.md».
    var context: String? {
        switch self {
        case .fileChanged(let f): return f
        case .git, .push: return "історія змін"   // 24.11: без git-слова (ST-01d)
        case .io: return nil
        // 24.11: назва модуля, а не id папки.
        case .proposalGone(let id, _, _):
            return MainActor.assumeIsolated { AppModel.shared.modules.first { $0.folder == id }?.manifest?.name } ?? id
        }
    }
    /// Повний текст для «Надіслати розробнику» і логу.
    var report: String {
        if case .push(_, _, let log) = self { return "\(title)\n\(message)\n\n\(log)" }
        return "\(title)\n\(message)"
    }
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    private let defaults = UserDefaults.standard

    @Published private(set) var lebase: Lebase
    @Published private(set) var tasks: TasksDocument?
    @Published private(set) var focus: [String] = []
    @Published private(set) var meetings: [MeetingSummary] = []
    /// Усі міти для вкладки «Міти».
    @Published private(set) var allMeetings: [MeetingFile] = []
    /// Коли дані артефакту зібрано і коли востаннє опубліковано (.lebase/artifact-published.json).
    @Published private(set) var artifactStale: Date?
    @Published private(set) var inbox: [InboxItem] = []
    @Published private(set) var calendar: CalendarFile?
    /// `.lebase/priority.json` — порада агента, в якому порядку робити хвости.
    @Published private(set) var priority: PriorityFile?
    @Published private(set) var zvodka: ZvodkaState?
    @Published private(set) var git: GitSummary?
    @Published private(set) var sync: GitSyncState?
    /// Треди задач (id → тред) з `.lebase/threads/`.
    @Published private(set) var threads: [String: TaskThread] = [:]
    /// Відкритий тред у «Хвостах»: id (якщо вже є) і текст задачі (щоб знайти рядок, поки позначки ще нема).
    @Published var openThread: ThreadTarget? {
        didSet { if let id = openThread?.threadId { markPrepSeen(id) } }   // MAIN-02h: відкрив тред — підготовку переглянуто
    }
    @Published private(set) var loadError: String?
    @Published var onlyFocus: Bool {
        didSet {
            defaults.set(onlyFocus, forKey: "onlyFocus")
            if onlyFocus { projectFilter = nil }
            Tour.did("focus")
        }
    }
    /// Проєкт перемикача «тільки …» (⌘⇧S); вибирається в налаштуваннях, типово Work.
    @Published var focusProject: ProjectCode {
        didSet { defaults.set(focusProject.code, forKey: "focusProject") }
    }
    @Published var projectFilter: ProjectCode?
    /// SET-09 (21.11): Хвости вимкнено — Збір кладе задачі в Inbox, агент задач не ставить, ⌥Space без «Задачі».
    var tailsOff: Bool { hiddenTabs.contains(.tails) }
    /// MAIN-02e «Без проєкту» (21.11): значення фільтра для секцій без сфери («AI агенту» та інші). Не сфера — нових задач
    /// туди не кладемо (`taskProjectFilter`), назва — «Без проєкту».
    static let noProject = ProjectCode("__none__")
    /// Фільтр як сфера для нової задачі: «Без проєкту» — nil.
    var taskProjectFilter: ProjectCode? { projectFilter == Self.noProject ? nil : projectFilter }
    /// Папки `projects/<code>/` у lebase — проєкти, яких може ще не бути в tasks.md.
    @Published private(set) var projectDirs: [ProjectCode] = []
    @Published var tab: MainTab = .today {
        didSet {
            zvodkaShown = nil; inboxShown = false; moduleShown = nil; moduleCreateShown = false   // екрани поверх розділу
            guard tab != oldValue, !navigatingHistory else { return }
            tabBack.append(oldValue); if tabBack.count > 30 { tabBack.removeFirst() }
            tabForward = []
        }
    }
    /// Назад / вперед по вкладках (тулбар у варіанті з бічною панеллю).
    @Published private(set) var tabBack: [MainTab] = []
    @Published private(set) var tabForward: [MainTab] = []
    private var navigatingHistory = false
    func goBack() {
        guard let t = tabBack.popLast() else { return }
        navigatingHistory = true; tabForward.append(tab); tab = t; navigatingHistory = false
    }
    func goForward() {
        guard let t = tabForward.popLast() else { return }
        navigatingHistory = true; tabBack.append(tab); tab = t; navigatingHistory = false
    }
    /// Навігація головного вікна (дизайн v2, «Перемикач навігації»): типово вкладки, як було.
    /// Вкладки в меню (Налаштування → Модулі, SET-09): вбудовані й модулі — один порядок у `.lebase/config.json` (`config.tabs`),
    /// «Сьогодні» завжди перша й не вимикається. Логіка — `MenuTabs` у ядрі.
    /// Модулі, що можуть мати вкладку (увімкнені чи ні) — щоб вимкнений не губив місця в порядку.
    private var tabCapableModules: [String] {
        modules.filter { $0.manifest?.placement.tab == true && $0.manifest?.panel != nil }.map(\.folder)
    }
    /// Повний порядок без «Сьогодні»: ключі `MenuTabs` («tails», «module:<id>»…).
    var tabOrder: [String] { MenuTabs.ordered(config.tabs, modules: tabCapableModules) }
    /// Є трекер / джерело зустрічей — інакше Борда / Міти типово вимкнені (SET-09).
    var hasTracker: Bool {
        hasJiraDump || config.sources.contains { $0.enabled && $0.role == "tasks" }
            || (mcpServers ?? []).contains { $0.status == .connected && $0.guessedRole == "tasks" }
    }
    var hasMeetingsSource: Bool {
        !allMeetings.isEmpty || config.sources.contains { $0.enabled && $0.role == "meetings" }
            || (mcpServers ?? []).contains { $0.status == .connected && $0.guessedRole == "meetings" }
    }
    @Published private(set) var hasJiraDump = false
    var hiddenTabs: Set<MainTab> {
        Set(MenuTabs.hidden(config.tabs, hasTracker: hasTracker, hasMeetings: hasMeetingsSource).compactMap(MainTab.init(key:)))
    }
    /// Вимкнути вбудовану = сховати вкладку і її команди в ⌘K; дані лишаються.
    func setTabHidden(_ t: MainTab, _ off: Bool) {
        let current = Set(hiddenTabs.map(\.key)), order = tabOrder
        updateConfig { $0.tabs = MenuTabs.settingHidden(t.key, off, tabs: $0.tabs, current: current, order: order) }
        if off, tab == t { tab = .today }
    }
    /// Перетягування в «Вкладки в меню»: `key` на місце `target`.
    func moveTab(_ key: String, before target: String) {
        let order = MenuTabs.moving(key, before: target, in: tabOrder)
        guard order != tabOrder else { return }
        updateConfig { c in
            var t = c.tabs ?? LebaseConfig.Tabs()
            t.order = order
            c.tabs = t
        }
    }
    /// Видимі вкладки за порядком (ключі): «Сьогодні», увімкнені вбудовані, модулі з вкладкою.
    var menuTabs: [String] {
        MenuTabs.visible(order: tabOrder, hidden: Set(hiddenTabs.map(\.key)), shownModules: Set(tabModulesUnordered.filter { moduleState($0.id)?.pinned != false }.map(\.id)))
    }
    /// Видимі вбудовані вкладки за порядком.
    var visibleTabs: [MainTab] { menuTabs.compactMap(MainTab.init(key:)) }
    /// ⌘N вкладки (за спільним видимим порядком, без пропусків).
    func shortcutNumber(_ t: MainTab) -> Int? { MenuTabs.shortcut(t.key, visible: menuTabs) }
    func shortcutNumber(module id: String) -> Int? { MenuTabs.shortcut(MenuTabs.moduleKey(id), visible: menuTabs) }
    /// Одноразово: старі UserDefaults `tabOrder` / `hiddenTabs` (номери `MainTab`) → `config.tabs`, якщо в конфігу ще порожньо.
    private func migrateTabsFromDefaults() {
        let d = UserDefaults.standard
        guard config.tabs == nil else { return }
        let keys: (String) -> [String]? = { (d.array(forKey: $0) as? [Int])?.compactMap(MainTab.init(rawValue:)).map(\.key) }
        guard let tabs = MenuTabs.migrated(legacyOrder: keys("tabOrder"), legacyHidden: keys("hiddenTabs")) else { return }
        updateConfig { $0.tabs = tabs }
        if config.tabs != nil { d.removeObject(forKey: "tabOrder"); d.removeObject(forKey: "hiddenTabs") }
    }

    /// Налаштування → Вигляд: іконка в menu bar (сховати — Lebase лише з клавіш і Dock).
    @Published private var menuBarIconStorage: Bool = UserDefaults.standard.object(forKey: "menuBarIcon") as? Bool ?? true
    /// MenuBarExtra(isInserted:) пише значення назад на кожному оновленні; @Published сповіщав би й про те саме значення —
    /// нескінченне перемальовування. Тому сховище окремо, а пишемо лише справжню зміну (прив'язка `$model.showMenuBarIcon` стабільна).
    var showMenuBarIcon: Bool {
        get { menuBarIconStorage }
        set {
            guard newValue != menuBarIconStorage else { return }
            menuBarIconStorage = newValue
            UserDefaults.standard.set(newValue, forKey: "menuBarIcon")
        }
    }

    @Published var navStyle: NavStyle = NavStyle(rawValue: UserDefaults.standard.string(forKey: "navStyle") ?? "") ?? .tabs {
        didSet { UserDefaults.standard.set(navStyle.rawValue, forKey: "navStyle"); Tour.did("nav") }
    }
    /// Картки помилок під шапкою (ST-02a): одна видна, решта — «ще N помилок».
    @Published var errorCards = NoticeStack<AppError>()
    /// Остання помилка; присвоєння додає картку (та сама помилка замінює стару), nil — прибрати всі.
    var error: AppError? {
        get { errorCards.newest(after: 0)?.value }
        set {
            if let e = newValue { errorCards.push(e, key: e.id, severe: e.severe) } else { errorCards = NoticeStack() }
        }
    }
    @Published var toast: String?
    /// MOD-21: модуль просить агента (`lebase.agent`) — чекає «Поставити в чергу» / «Скасувати» в головному вікні.
    @Published var moduleAgentAsk: ModuleAgentRequest?
    /// Кнопка в тості («Скасувати ⌘Z» після нової задачі).
    @Published var toastAction: ToastAction?
    /// MAIN-10b: розширений тост — жирна назва, друга дія посиланням, «✓».
    @Published var toastExtra: ToastExtra?
    /// Перевірка при запуску (`runHealthCheck`): пункти, іде зараз, коли перевірено, «Пізніше» для попереджень (до завтра).
    @Published var health: [HealthItem] = []
    @Published var healthChecking = false
    @Published var healthCheckedAt: Date?
    @Published var healthSnooze: HealthSnooze? = UserDefaults.standard.data(forKey: "healthSnooze").flatMap { try? JSONDecoder().decode(HealthSnooze.self, from: $0) } {
        didSet { UserDefaults.standard.set(healthSnooze.flatMap { try? JSONEncoder().encode($0) }, forKey: "healthSnooze") }
    }
    /// ST-40a: щойно виправлено з «Сьогодні» — картка 3 с зелена «Виправлено» (текст — що саме).
    @Published var healthJustFixed: String?
    /// Іде оновлення Claude Code (`ClaudeUpdater`, «Оновити» в ST-41).
    @Published var claudeUpdating = false
    @Published private(set) var pendingCommitLabel: String?
    /// Правки, що прийшли, поки агент працював; застосовуються після запуску.
    @Published private(set) var deferredCount = 0
    /// Знахідки Збору, прийняті, поки працював агент (MAIN-10a): правка tasks.md чекає в черзі — картка показує
    /// «застосую, коли агент закінчить» замість кнопок (17.11: інакше здавалось, що кнопка не реагує).
    @Published private(set) var queuedFindings: Set<String> = []

    let claudePath: URL? = ClaudeCLI.locate()
    let agent: AgentRunner
    let board: BoardModel
    let tails = TailsState()
    /// Поле агента на «Сьогодні».
    let todayComposer = ComposerState()
    /// Поле агента в меню menu bar.
    let menuComposer = ComposerState()
    let meetingsState = MeetingsState()
    let base = BaseModel()
    /// Галочки й нотатки за хвилину — одним комітом.
    var commitDelay: TimeInterval = 60

    private var watcher: LebaseWatcher?
    private var commitWork: DispatchWorkItem?
    private var toastWork: DispatchWorkItem?
    private var pending = Pending()
    private var deferred: [() -> Void] = []
    /// MAIN-04c «показати» (21.11): що саме чекає — по рядку на правку, у тому ж порядку, що `deferred`.
    @Published private(set) var deferredLabels: [String] = []

    /// Поставити правку в чергу «після агента» з описом для «показати».
    private func enqueueDeferred(_ label: String, _ f: @escaping () -> Void) {
        deferred.append(f)
        deferredLabels.append(label)
        deferredCount = deferred.count
    }

    /// Опис правки tasks.md для «показати»: що вона змінює в поточному файлі (чиста функція — проганяємо на копії).
    private func deferredLabel(_ edit: (TasksDocument) throws -> [String]) -> String {
        guard let doc = tasks, let new = try? edit(doc) else { return "Хвости: правка tasks.md" }
        let old = Set(doc.lines)
        let line = new.first { !old.contains($0) && $0.hasPrefix("- ") } ?? doc.lines.first { !Set(new).contains($0) && $0.hasPrefix("- ") }
        guard let l = line else { return "Хвости: правка tasks.md" }
        let body = l.replacingOccurrences(of: #"^- \[[ xX]\] (\d{4}-\d{2}-\d{2} — )?"#, with: "", options: .regularExpression)
        let text = TaskLineParts.parse(body).text
        let done = l.hasPrefix("- [x]") || l.hasPrefix("- [X]")
        return (done ? "Закрити: " : "Хвости: ") + "«" + (text.count > 60 ? String(text.prefix(60)) + "…" : text) + "»"
    }

    private struct Pending {
        var closed = 0, added = 0, ai = 0, notes = 0, threadMsgs = 0, meetings = 0, zvodka = 0, triaged = 0, config = 0, modules = 0
        var threadTitle: String?
        var modulePaths: Set<String> = []
        var moduleName: String?
        /// Перенесені в іншу сферу (`moveTask`): «хвости: «<початок>» → <сфера>» / «хвости: N задач → <сфера>».
        var moved = 0
        var movedTitle: String?, movedTo: String?
        /// MAIN-41a: вкладення (`attachments/…`), що прийшли з правкою, — тим самим комітом.
        var attachments: Set<String> = []
        /// MAIN-02b: сфера треду закритої задачі — «тред «…»: сфера <назва>».
        var threadSphere: String?
        var isEmpty: Bool { closed + added + ai + notes + threadMsgs + meetings + zvodka + triaged + config + modules + moved == 0 && attachments.isEmpty && threadSphere == nil }
        var message: String {
            if let s = threadSphere, closed + added + ai + notes + threadMsgs + meetings + zvodka + triaged + config + modules + moved == 0 && attachments.isEmpty {
                return "тред «\((threadTitle ?? "").prefix(40))»: сфера \(s)"
            }
            if closed + added + ai + notes + threadMsgs + meetings + zvodka + triaged + config + modules + moved == 0 {
                return "вкладення: +\(attachments.count)"
            }
            if moved > 0, closed + added + ai + notes + threadMsgs + meetings + zvodka + triaged + config + modules == 0 {
                return moved == 1 ? "хвости: «\((movedTitle ?? "").prefix(40))» → \(movedTo ?? "")" : "хвости: \(moved) задач → \(movedTo ?? "")"
            }
            if modules > 0, closed + added + ai + notes + threadMsgs + meetings + zvodka + triaged + config == 0 {
                return "модуль «\(moduleName ?? "?")»: дані"
            }
            if config > 0, closed + added + ai + notes + threadMsgs + meetings + zvodka + triaged == 0 { return "налаштування: сфери і джерела" }
            if triaged > 0, closed + ai + notes + threadMsgs + meetings + zvodka == 0 { return "inbox: розібрано \(triaged)" }
            if zvodka > 0, closed + added + ai + notes + threadMsgs + meetings == 0 { return "збір: розібрано \(zvodka)" }
            if meetings > 0, closed + added + ai + notes + threadMsgs == 0 { return "міти: action items \(meetings)" }
            if threadMsgs > 0, closed + added + ai + notes + meetings == 0, let t = threadTitle {
                return "тред «\(t.prefix(40))»: \(threadMsgs) повідомл."
            }
            var parts: [String] = []
            if threadMsgs > 0 { parts.append("треди +\(threadMsgs)") }
            if closed > 0 { parts.append("закрито \(closed)") }
            if moved > 0 { parts.append("перенесено \(moved)") }
            if added > 0 { parts.append("+\(added)") }
            if ai > 0 { parts.append("AI агенту +\(ai)") }
            if notes > 0 { parts.append("inbox +\(notes)") }
            if meetings > 0 { parts.append("action items \(meetings)") }
            if zvodka > 0 { parts.append("збір \(zvodka)") }
            return "хвости: " + parts.joined(separator: ", ")
        }
        var paths: [String] {
            var p = ["tasks.md"]
            if notes > 0 { p.append("inbox") }
            if threadMsgs > 0 || moved > 0 || threadSphere != nil { p.append(".lebase/threads") }
            if meetings > 0 { p.append("meetings") }
            if zvodka > 0 { p.append(".lebase/zvodka") }
            if triaged > 0 { p += ["inbox", "projects"] }
            if config > 0 { p += [".lebase/config.json", ".lebase/today.json"] }
            p += modulePaths.sorted()
            p += attachments.sorted()
            return p
        }
    }

    private init() {
        let stored = defaults.string(forKey: "lebasePath")
        var root = stored.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath) } ?? Lebase.defaultRoot
        // `--lebase <шлях>` (make run-sandbox) — база лише на цей запуск, у налаштування не пишеться.
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--lebase"), i + 1 < args.count {
            root = URL(fileURLWithPath: (args[i + 1] as NSString).expandingTildeInPath)
        }
        lebase = Lebase(root: root)
        onlyFocus = defaults.bool(forKey: "onlyFocus")
        focusProject = defaults.string(forKey: "focusProject").map(ProjectCode.init) ?? .preferred
        // SET-05 «Як часто»: push після кожної зміни / раз на годину / вручну.
        Git.pushEvery = BaseSyncEvery(rawValue: defaults.string(forKey: "syncEvery") ?? "") ?? .each
        agent = AgentRunner(lebase: root, claudePath: ClaudeCLI.locate())
        board = BoardModel(lebase: root)
        agent.willStart = { [weak self] in
            self?.flushCommit(); DispatchQueue.main.async { PowerGuard.shared.update() }
            Announce.say("Агент почав працювати")   // ST-21
        }
        agent.onFinished = { [weak self] rec in
            guard let self else { return }
            DispatchQueue.main.async { Updater.shared.agentFinished() }   // MAIN-11c: чекали кінця ходу — ставимо критичне
            // ST-21: кінець ходу — вголос, помилка чи питання — з вищим пріоритетом.
            Announce.say(rec.status == .error ? "Агент: помилка — \(rec.label)" : rec.status == .question ? "Агент питає: \(rec.label)" : "Агент закінчив: \(rec.label)",
                         high: rec.status == .error || rec.status == .question)
            defer { if rec.kind.isZvodka, rec.status != .error, rec.status != .stopped { self.notifyZvodka(commit: rec.committed) } }
            PowerGuard.shared.update()
            self.recordModuleSync(rec)
            self.recordModuleChange(rec)
            if !self.agent.isRunning { self.applyDeferred() }   // паралельні треди: правки — коли закінчать усі
            self.reload()
            self.recordModuleCreate(rec)
            if !self.agent.isRunning, self.agent.queue.isEmpty, (NSApp.delegate as? AppDelegate)?.quitWhenIdle == true {
                self.flushCommit()
                NSApp.terminate(nil)
            }
        }
        // Проєкт запуску → профіль Claude сфери: тред — свій проєкт; робота з модулем — сфера модуля (`manifest.sphere`).
        agent.projectOf = { [weak self] job in
            if let id = job.threadId { return self?.threads[id]?.project }
            if let id = job.workModuleId { return self?.modules.first { $0.folder == id }?.manifest?.sphere }
            // Створення модуля — сфера розмови (`ModuleCreation.project`).
            if case .moduleCreate = job, let c = self?.moduleCreation, c.turns.contains(job) { return c.project }
            return nil
        }
        // MOD-06d: модуль зі своїм акаунтом агента — його профіль для синку, зміни, скидання.
        agent.moduleProfileFor = { [weak self] job in
            guard let id = job.workModuleId else { return nil }
            return self?.moduleState(id)?.agentProfile
        }
        agent.beforeComplete = { [weak self] rec, tools in self?.recordAgentReply(rec, tools: tools); self?.adoptModuleRefs(rec) }
        ModuleRefs.sweep(root: root)
        agent.onEngineChanged = { [weak self] in self?.applyMcpAccess() }
        agent.onProfileChanged = { [weak self] in self?.prepareAppProfile(); self?.refreshMcp() }
        agent.onSync = { [weak self] r, sha in self?.handleSync(r, sha: sha, quiet: true) }
        agent.zvodkaNothingNew = { [weak self] in self?.zvodkaNothingNew() ?? false }
        agent.connectorsFor = { [weak self] job in self?.connectors(for: job) }
        agent.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        board.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        tails.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        meetingsState.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        base.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
    }
    private var bag = Set<AnyCancellable>()

    // MARK: - Життєвий цикл

    let network = NetworkMonitor()
    /// Коли пропала мережа (nil — онлайн): «Офлайн з 10:42» у menu bar і смузі «Сьогодні» (`offline.md`).
    var offlineSince: Date? { network.offlineSince }

    /// Конфлікт запису (файл змінено поза аппкою): що повторити і який файл.
    var retryAfterConflict: (() -> Void)?
    var conflictFile: String?

    /// «Показати різницю»: що змінилось у файлі відносно останнього коміту (`git diff`).
    func showConflictDiff() {
        guard let f = conflictFile else { return }
        let repo = lebase.root
        Task.detached {
            let r = try? Shell.run(["git", "diff", "--", f], cwd: repo)
            let text = (r?.stdout.isEmpty ?? true) ? "Різниці з останньою версією немає — файл уже збережено." : r!.stdout
            await MainActor.run { DiffWindow.show(title: "Різниця · \(f)", text: text) }
        }
    }

    // MARK: - Модулі

    struct ModuleEntry: Equatable, Identifiable {
        let folder: String
        let manifest: ModuleManifest?
        let error: String?
        var id: String { folder }
    }
    @Published private(set) var modules: [ModuleEntry] = []
    /// Вкладка модуля, відкрита поверх розділів (⌘7…); nil — розділ `tab`.
    @Published var moduleShown: String?
    /// Остання команда з ⌘K для панелі модуля («<commandId>#<лічильник>», щоб повтор теж дійшов).
    @Published var moduleCommand: String?
    @Published private(set) var todayLayout = TodayLayout()
    @Published var todayEditing = false
    /// MOD-30 (20.11): віджети, що попросили сховати свій блок на «Сьогодні» (`lebase.hide(true)`); сторінка лишається живою.
    @Published var widgetHidden: Set<String> = []
    /// Висота вмісту сторінки модуля (останнє повідомлення `height` з мосту) — блок на «Сьогодні» росте під вміст.
    @Published var widgetContentHeight: [String: CGFloat] = [:]
    /// Який макет «Сьогодні» зараз редагуємо.
    @Published var todayEditKind: TodayLayout.Kind = .weekdays
    private var commandCounter = 0

    func moduleState(_ id: String) -> ModuleState? { config.modules.first { $0.id == id } }

    /// Увімкнені модулі в порядку з налаштувань.
    var enabledModules: [ModuleManifest] {
        config.modules.filter(\.enabled).compactMap { st in modules.first { $0.folder == st.id }?.manifest }
    }
    private var tabModulesUnordered: [ModuleManifest] {
        enabledModules.filter { m in m.placement.tab == true && moduleState(m.id)?.tab != false && m.panel != nil }
    }
    /// Модулі з вкладкою — у спільному порядку вкладок (SET-09).
    var tabModules: [ModuleManifest] {
        let order = tabOrder
        return tabModulesUnordered.sorted { (order.firstIndex(of: MenuTabs.moduleKey($0.id)) ?? .max) < (order.firstIndex(of: MenuTabs.moduleKey($1.id)) ?? .max) }
    }
    var widgetModules: [ModuleManifest] {
        enabledModules.filter { m in m.placement.today == true && moduleState(m.id)?.today != false && m.widget != nil }
    }
    /// Закріплені у вкладках (MOD-10): вкладка і ⌘N за спільним порядком; решта модулів з вкладкою — у «Модулі ▾» (`ModuleMenu`).
    var pinnedModuleTabs: [ModuleManifest] { tabModules.filter { moduleState($0.id)?.pinned != false } }
    /// Нові модулі (агент написав, людина ще не вирішила) — картка «Увімкнути».
    var newModules: [ModuleManifest] {
        modules.compactMap(\.manifest).filter { moduleState($0.id) == nil }
    }

    func openModule(_ id: String) {
        zvodkaShown = nil; inboxShown = false; moduleCreateShown = false
        moduleShown = id
        ModuleUsage.shared.opened(id)
        MainWindowController.shared.show()
    }

    func runModuleCommand(_ module: String, _ command: String) {
        // MOD-12b: тиха команда — сторінка модуля у фоні, відповідь тостом; вкладку не відкриваємо.
        if let m = modules.first(where: { $0.id == module })?.manifest, let c = m.commands?.first(where: { $0.id == command }), c.isQuiet {
            let slow = DispatchWorkItem { [weak self] in self?.showToast("\(m.name) · виконую…") }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: slow)
            Task { @MainActor in
                let r = await ModuleBackground.shared.call(m, function: "onLebaseCommand", argument: command, timeout: 10)
                slow.cancel()
                let open = ToastAction(title: "Відкрити", shortcut: nil) { [weak self] in self?.openModule(module) }
                switch r {
                case .ok(let t): self.showToast("✓ \(m.name) · \(t.isEmpty ? "«\(c.title)» — готово" : t)", action: open)
                case .failed(let why): self.showToast("! \(m.name) · не вдалося: \(why)", action: open)
                }
            }
            return
        }
        commandCounter += 1
        openModule(module)
        moduleCommand = "\(command)#\(commandCounter)"
    }

    func setModule(_ id: String, _ change: (inout ModuleState) -> Void) {
        updateConfig { c in
            var st = c.modules.first { $0.id == id } ?? ModuleState(id: id)
            change(&st)
            if let i = c.modules.firstIndex(where: { $0.id == id }) { c.modules[i] = st } else { c.modules.append(st) }
        }
    }

    /// Скіл `lebase-module` тепер у вбудованому плагіні (`AgentPlugin`, 19.11): аппка пише плагін у Application Support,
    /// а копію, яку колись сама поклала в базу (з позначкою «Згенеровано аппкою»), один раз прибирає окремим комітом.
    /// Скіл, який людина правила сама (без позначки), не чіпає.
    private var moduleSkillChecked: String?
    private func installModuleSkill() {
        let repo = lebase.root, online = network.isOnline
        guard moduleSkillChecked != repo.path else { return }
        moduleSkillChecked = repo.path
        Task.detached(priority: .utility) {
            AgentRunner.installPlugin()
            guard (try? ModuleSkill.removeFromBase(lebase: repo)) == true else { return }
            guard let sha = try? Git.commit(paths: [ModuleSkill.relativePath], message: "скіл lebase-module: тепер вбудовано в аппку", repo: repo) else { return }
            let r = Git.sync(repo: repo, online: online)
            await MainActor.run { self.handleSync(r, sha: sha, quiet: true) }
        }
    }

    // Експорт і імпорт модуля (MOD-11) — `exportModule` / `installModule` у ModuleImportView.swift.

    /// Перетягування в списку модулів: поставити `id` на місце `target`.
    func moveModule(_ id: String, before target: String) {
        updateConfig { c in
            guard let i = c.modules.firstIndex(where: { $0.id == id }), let j = c.modules.firstIndex(where: { $0.id == target }), i != j else { return }
            let m = c.modules.remove(at: i)
            c.modules.insert(m, at: j)
        }
    }

    func moveModule(_ id: String, by d: Int) {
        updateConfig { c in
            guard let i = c.modules.firstIndex(where: { $0.id == id }) else { return }
            let j = max(0, min(c.modules.count - 1, i + d))
            c.modules.swapAt(i, j)
        }
    }

    /// Панель модуля записала файл — у пакетний коміт (лише папки з `writes`).
    /// `paths` — що саме записано (міст, скрипт); без них — папки з `writes` (`ModuleAPI.commitPaths`: без «.» і `**`,
    /// інакше `./**` комітив би всі брудні файли бази —).
    func moduleWrote(_ m: ModuleManifest, paths: [String]? = nil) {
        for p in ModuleAPI.commitPaths(written: paths, writes: m.writes) { pending.modulePaths.insert(p) }
        pending.modules += 1
        pending.moduleName = m.name
        scheduleCommit()
    }

    /// Розмова «Новий модуль» (екран `ModuleCreatePage`): ходи — запуски `.moduleCreate` в одній сесії.
    struct ModuleCreation: Equatable {
        var turns: [AgentJobKind] = []
        var startedAt = Date()
        /// Модулі, що вже були до розмови, — щоб показати картку саме нового.
        var existing: Set<String> = []
        /// MOD-01c: місця, які людина вибрала плитками плану (nil — як порадив агент); «Змінити план» їх не скидає.
        var zones: Set<ModuleZone>?
        /// «Створити модуль»: коли і з якими місцями (MOD-01c «План прийнято HH:MM», MOD-02c «як у плані · HH:MM»).
        var acceptedAt: Date?
        var acceptedZones: Set<ModuleZone>?
        /// Чернетка референсів цієї розмови: `.lebase/runs/drafts/<draftId>/refs/` (`ModuleRefs`).
        var draftId = String(UUID().uuidString.prefix(8)).lowercased()
        /// Сфера, якою йде розмова (профіль Claude сфери, `agent-profiles.md`): `#сфера` у першому повідомленні або фокус
        /// «тільки <сфера>»; nil — типовий профіль. Фіксується на першому ході: `--resume` живе в одному профілі.
        var project: String?

        /// Тексти моїх повідомлень по порядку.
        var texts: [String] {
            turns.compactMap { if case .moduleCreate(let t, _, _, _) = $0 { return t } else { return nil } }
        }
    }

    /// «Почати заново»: нова розмова, чернетку референсів старої — прибрати.
    func restartModuleCreation() {
        if let old = moduleCreation {
            ModuleRefs.discard(draftId: old.draftId, root: lebase.root)
            // Ключі, введені в плані модуля, який так і не створили, — прибрати з Keychain.
            if createdModule == nil, let id = moduleCreateReplies.last(where: { $0.plan != nil })?.plan?.moduleId,
               !modules.contains(where: { $0.folder == id }) { ModuleSecrets.deleteAll(module: id) }
        }
        moduleCreation = ModuleCreation(existing: Set(modules.map(\.folder)))
    }

    /// Референси розмови перенести в папку щойно написаного модуля — до підрахунку змін запуску, щоб пішли його комітом.
    fileprivate func adoptModuleRefs(_ rec: AgentRunRecord) {
        guard case .moduleCreate(_, _, _, true) = rec.kind, rec.status == .success || rec.status == .question,
              let c = moduleCreation, c.turns.contains(rec.kind) else { return }
        let paths = ModuleRefs.draftPaths(in: c.texts)
        guard !paths.isEmpty,
              let id = ModuleAPI.list(lebase: lebase.root).first(where: { $0.manifest != nil && !c.existing.contains($0.folder) })?.folder else { return }
        ModuleRefs.adopt(paths, moduleId: id, root: lebase.root)
    }
    @Published var moduleCreation: ModuleCreation?
    @Published var moduleCreateShown = false
    /// Початок тексту в полі розмови (напр. «Блок на «Сьогодні»: »).
    @Published var moduleCreatePrefill = ""

    /// «Новий модуль»: окремий екран-розмова; з ідеєю — одразу перший хід.
    func createModule(_ idea: String = "") {
        if moduleCreation == nil || moduleCreation?.turns.isEmpty == false && !idea.trimmed.isEmpty {
            moduleCreation = ModuleCreation(existing: Set(modules.map(\.folder)))
        }
        zvodkaShown = nil; inboxShown = false; moduleShown = nil
        moduleCreateShown = true
        MainWindowController.shared.show()
        if !idea.trimmed.isEmpty { sendModuleCreate(idea) }
    }

    func runRecord(for job: AgentJobKind) -> AgentRunRecord? {
        agent.runs.first { $0.record.kind == job }?.record ?? agent.history.first { $0.kind == job }
            ?? debugRuns.first { $0.kind == job }
    }
    /// Вигадані ходи для знімків без агента (`lebase://debug/module-grill`) — лише в памʼяті.
    var debugRuns: [AgentRunRecord] = []

    /// Хід розмови. `build` — «Створити модуль»: агенту вже можна писати.
    func sendModuleCreate(_ text: String, build: Bool = false) {
        let t = text.trimmed
        guard !t.isEmpty, var c = moduleCreation else { return }
        let session = c.turns.reversed().compactMap { runRecord(for: $0)?.sessionId }.first
        let refs = build ? ModuleRefs.buildNote(ModuleRefs.draftPaths(in: c.texts)) : nil
        let prompt = c.turns.isEmpty ? ModuleChat.askPrompt(t)
            : (build ? ModuleChat.buildPrompt + "\n\n" + t + (refs.map { "\n" + $0 } ?? "") : t)
        if c.turns.isEmpty {
            c.project = ModuleChat.sphereTag(t, spheres: spheres.filter { !$0.isArchived }.map(\.code)) ?? (onlyFocus ? focusProject.code : nil)
        }
        let prompt2 = c.turns.isEmpty ? prompt + (c.project.map { "\n\nСфера модуля: \($0) — `sphere` у маніфесті." } ?? "") : prompt
        let job = AgentJobKind.moduleCreate(text: t, prompt: prompt2, sessionId: session, build: build)
        c.turns.append(job)
        moduleCreation = c
        agent.enqueue(job, from: .module(nil))
    }

    /// Агент виправляє новий модуль після автоперевірки (картка показує «агент виправляє…»).
    @Published private(set) var moduleCreateFixing = false
    /// MOD-02a: скільки автоматичних ходів «виправ» уже було для нового модуля (до `ModuleCreate.maxFixAttempts`).
    @Published private(set) var moduleCreateAttempts: [String: Int] = [:]
    /// SET-04e: жодне підключене джерело не в зборі (і немає Jira); nil — Claude Code ще не відповів про джерела.
    /// `sources` — що є, але вимкнено для збору.
    var zvodkaSourcesEmpty: Bool? {
        guard let all = mcpServers else { return nil }
        let srcs = McpServer.deduped(all.filter { $0.status != .notConfigured })
        return config.jira == nil && !srcs.contains { srv in SourcesBoard.collects(srv, config.sources.first { $0.name == srv.name }) }
    }

    /// `lebase://debug/readonly` (dev): увімкнути / зняти «лише читаю» без зміни формату бази.
    private var debugReadOnlyOn = false
    func debugReadOnly(_ on: Bool) {
        debugReadOnlyOn = on
        LebaseFormat.readOnly = on
        if !on, baseReadOnly { showToast("Lebase \(SplashController.currentVersion) — базу знову можна правити") }
        baseReadOnly = on
        if !on { agent.pumpQueue() }
        runHealthCheck(force: true)
    }

    /// Синк бази не налаштувався на збірці онбордингу (GitHub / iCloud): рядок у menu bar і в Налаштування → База,
    /// поки синк не підключено або людина не сховала (`onboarding-base.md`).
    @Published var baseSyncIssue: String? = UserDefaults.standard.string(forKey: "baseSyncIssue") {
        didSet { UserDefaults.standard.set(baseSyncIssue, forKey: "baseSyncIssue") }
    }

    /// Вікно Налаштувань активне — тости показує воно, а не головне.
    @Published var settingsKey = false

    /// ST-41b: база від новішої Lebase — лише читання (дзеркало `LebaseFormat.readOnly` для UI).
    @Published private(set) var baseReadOnly = false
    /// Чи панель нового модуля показує дані (порівняння знімків з даними і без) — nil, ще не порівнювали.
    @Published private(set) var moduleCreateReadsData: [String: Bool] = [:]
    /// Скільки станів відрендерила автоперевірка нового модуля (пункт «рендериться» на картці MOD-02).
    @Published private(set) var moduleCreateShots: [String: Int] = [:]
    /// Аппка рендерить знімки і перевіряє новий модуль (кілька секунд) — картка ще без кнопок.
    @Published private(set) var moduleCreateChecking = false
    /// Підсумок запуску скрипта синку нового модуля аппкою (пункт «скрипт оновив дані» на картці MOD-02).
    @Published private(set) var moduleCreateScript: [String: ModuleSyncEntry] = [:]

    /// Новий модуль написано — автоперевірка, знімки і дані; не пройшов — один хід «виправ» у тій самій розмові.
    fileprivate func recordModuleCreate(_ rec: AgentRunRecord) {
        guard case .moduleCreate(_, _, _, let build) = rec.kind, build || moduleCreateFixing else { return }
        moduleCreateFixing = false
        guard rec.status != .error, let m = createdModule else { return }
        let folder = ModuleAPI.dir(lebase.root).appendingPathComponent(m.id)
        let out = lebase.root.appendingPathComponent(".lebase/runs/checks/\(m.id)")
        moduleCreateChecking = true
        Task { @MainActor in
            // Скрипт синку аппка запускає сама: «готово» агента — не доказ, що дані справді приходять.
            if m.isScriptSync {
                let e: ModuleSyncEntry? = await withCheckedContinuation { c in
                    guard !self.scriptRunning.contains(m.id) else { c.resume(returning: nil); return }
                    self.runModuleScript(m, force: true) { c.resume(returning: $0) }
                }
                if let e { self.moduleCreateScript[m.id] = e }
            }
            let shots = await ModuleSnapshot.renderAll(manifest: m, folder: folder, lebase: self.lebase.root, out: out)
            self.moduleCreateShots[m.id] = shots.count
            // «Порожня панель» за рендером (21.11): з даними і «даних ще немає» — однаково → панель їх не читає.
            if let a = shots.first(where: { $0.name == "panel-dark" }), let b = shots.first(where: { $0.name == "panel-first-run" }) {
                self.moduleCreateReadsData[m.id] = !ModuleSnapshot.looksSame(a.url, b.url)
            }
            self.moduleCreateChecking = false
            let issues = ModuleLint.check(folder: folder, manifest: m)
            let report = self.moduleInstallReport(m, issues: issues)
            let attempts = self.moduleCreateAttempts[m.id] ?? 0
            // MOD-02a «Прийде сповіщення» (21.11): після ходу «виправ» — окремо, чим скінчилось (не лише загальне про запуск).
            let lastTry = !ModuleCreate.shouldAutoFix(attempts: attempts, canEnable: report.canEnable)
            if attempts > 0, report.canEnable || lastTry {
                Notifier.shared.notify(title: report.canEnable ? "«\(m.name)» виправлено" : "«\(m.name)» досі не проходить перевірку",
                                       body: report.canEnable ? "Перевірка пройшла — подивись і увімкни модуль" : "Агент пробував \(attempts) раз — що не так, видно на картці модуля; «Доробити» — ще спроба")
            }
            guard ModuleCreate.shouldAutoFix(attempts: attempts, canEnable: report.canEnable) else { return }
            self.moduleCreateAttempts[m.id] = attempts + 1
            self.fixCreatedModule(m, failures: Array(Set(report.failures + issues)).sorted(), shots: shots.map(\.url.path))
        }
    }

    /// Хід «виправ» для нового модуля: що не пройшло перевірку і де знімки (автоматично раз, далі — «Доробити» на картці).
    func fixCreatedModule(_ m: ModuleManifest, failures: [String], shots: [String] = []) {
        moduleCreateFixing = true
        sendModuleCreate("""
        The app checked the new module «\(m.name)» in .lebase/modules/\(m.id)/ and found:
        \(failures.map { "- " + $0 }.joined(separator: "\n"))
        Rendered states (open with Read): \(shots.isEmpty ? "none" : shots.joined(separator: ", ")).
        Fix it in place (keep "version" \(m.version)). If the data source is configured, the data files must contain the real records
        and the panel must show them — an empty state here is a failure. Keep both themes readable and a first-run state.
        Reply in Ukrainian, 1–2 simple sentences; if something blocks you, end with: ?? <what blocks> || <one action>
        """, build: true)
    }

    /// Завершені відповіді розмови «Новий модуль» по порядку.
    var moduleCreateReplies: [ModuleChat.Reply] {
        (moduleCreation?.turns ?? []).compactMap { job in
            guard let r = runRecord(for: job), r.status == .success || r.status == .question else { return nil }
            return ModuleChat.parse(r.resultText ?? "")
        }
    }

    /// Зразок даних, який агент показав у розмові (крок «дані», `ModuleChat.DataCheck`).
    var moduleCreateData: ModuleChat.DataCheck? {
        moduleCreateReplies.last { $0.data != nil }?.data
    }

    /// Стадія розмови: картка підключення — лише коли агент закінчив (`ModuleCreate.stage`).
    var moduleCreateStage: ModuleCreate.Stage {
        let turns = moduleCreation?.turns ?? []
        let buildStarted = turns.contains { if case .moduleCreate(_, _, _, true) = $0 { return true }; return false }
        let running = moduleCreateChecking || turns.contains { runRecord(for: $0).map { $0.status == .running } ?? true }
        return ModuleCreate.stage(buildStarted: buildStarted, running: running, fixing: moduleCreateFixing || moduleCreateChecking,
                                  moduleExists: createdModule != nil)
    }

    /// ✓-список «Агент перевірив» і чи можна вмикати (MOD-02).
    /// Перевірка файлів модуля читає диск, а картка «Модуль готовий» питає її в кожному `body` — 10 с кешу (продуктивність, 20.11).
    private var lintCache: [String: (at: Date, issues: [String])] = [:]

    private func cachedLint(_ m: ModuleManifest, folder: URL) -> [String] {
        let key = "\(m.id)#\(m.version)", now = Date()
        if let c = lintCache[key], now.timeIntervalSince(c.at) < 10 { return c.issues }
        let v = ModuleLint.check(folder: folder, manifest: m)
        lintCache[key] = (now, v)
        return v
    }

    func moduleInstallReport(_ m: ModuleManifest, issues: [String]? = nil) -> ModuleInstallCheck.Report {
        let folder = ModuleAPI.dir(lebase.root).appendingPathComponent(m.id)
        let fromChat = createdModule?.id == m.id ? moduleCreateData : nil
        return ModuleInstallCheck.report(manifest: m, issues: issues ?? cachedLint(m, folder: folder),
                                         shots: moduleCreateShots[m.id], data: ModuleInstallCheck.dataFiles(m, lebase: lebase.root),
                                         expectsData: ModuleInstallCheck.expectsData(m, data: fromChat),
                                         source: m.sync?.source ?? fromChat.flatMap { $0.isNew ? nil : $0.source },
                                         brief: createdModule?.id == m.id ? ModuleBrief.read(moduleId: m.id, root: lebase.root) != nil : nil,
                                         script: m.isScriptSync ? moduleCreateScript[m.id] : nil,
                                         readsData: moduleCreateReadsData[m.id])
    }

    /// «Увімкнути» новий модуль (MOD-02 і рядок після неї): місця — лише зони, що працюють; вкладка — одразу закріплена
    /// (у шапці, за спільним порядком), а якщо вона є — відкриваємо модуль.
    func enableCreatedModule(_ m: ModuleManifest, tab: Bool = true, today: Bool = true, commands: Bool = true) {
        let zones = Set(ModuleZones.visible(m))
        let withTab = tab && zones.contains(.tab) && m.panel != nil
        setModule(m.id) { $0.enabled = true; $0.tab = withTab; $0.today = today && zones.contains(.today); $0.commands = commands && zones.contains(.commands) }
        setModulePinned(m.id, withTab)
        if withTab { openModule(m.id) } else { showToast("«\(m.name)» увімкнено") }
    }

    /// Розмова з вкладки «Агент», яку продовжують не в загальному чаті: «Новий модуль» — її екран (з тими самими ходами),
    /// зміна модуля — тред у вкладці модуля. false — звичайна розмова, показує сама вкладка «Агент».
    @discardableResult
    func openConversation(_ c: AgentConversation) -> Bool {
        switch c.route {
        case .chat:
            return false
        case .moduleChange(let id):
            guard modules.contains(where: { $0.folder == id && $0.manifest != nil }) else { return false }
            openModule(id)
            moduleEditing = true
            return true
        case .moduleCreate:
            guard restoreModuleCreation(c) else { return false }
            zvodkaShown = nil; inboxShown = false; moduleShown = nil
            moduleCreateShown = true
            return true
        }
    }

    /// Зробити розмову «Новий модуль» поточною (`moduleCreation`), не відкриваючи її екран: з вкладки «Агент» (MAIN-04d)
    /// наступний хід іде в ту саму розмову через `sendModuleCreate`.
    @discardableResult
    func restoreModuleCreation(_ c: AgentConversation) -> Bool {
        let turns = c.runs.map(\.kind).filter { if case .moduleCreate = $0 { return true }; return false }
        guard let first = turns.first else { return false }
        if moduleCreation?.turns.first != first {
            // Розмова не та, що в памʼяті (інша чи після перезапуску): відновлюємо з записів запусків.
            // «Новий» модуль — той, що писали ходи цієї розмови, або чия папка з'явилась після її початку.
            let start = c.runs.first?.startedAt ?? Date()
            var created = Set(ModuleCreate.createdModules(c.runs))
            for m in modules where !created.contains(m.folder) {
                let mf = ModuleAPI.dir(lebase.root).appendingPathComponent(m.folder).appendingPathComponent("manifest.json")
                if let d = (try? FileManager.default.attributesOfItem(atPath: mf.path))?[.creationDate] as? Date, d > start { created.insert(m.folder) }
            }
            moduleCreation = ModuleCreation(turns: turns, startedAt: start, existing: Set(modules.map(\.folder)).subtracting(created))
        }
        return true
    }

    /// Новий модуль, що з'явився після цієї розмови (агент написав) — картка «Увімкнути» прямо в розмові.
    var createdModule: ModuleManifest? {
        guard let c = moduleCreation else { return nil }
        return modules.compactMap(\.manifest).first { !c.existing.contains($0.id) }
    }

    // MARK: Зміна модуля: «було → стане», «Спробувати день»

    /// Пропозиції змін від агента (по одній на модуль) — локально, поки людина не вирішила.
    @Published private(set) var moduleProposals: [String: ModuleProposal] =
        (UserDefaults.standard.data(forKey: "moduleProposals").flatMap { try? JSONDecoder().decode([String: ModuleProposal].self, from: $0) }) ?? [:]
    @Published private(set) var moduleChanging: Set<String> = []
    /// Тред модуля праворуч у вкладці модуля («✎ Змінити», ⌘E).
    @Published var moduleEditing = false
    /// Превʼю зміни на місці: показати «було» замість «стане» (перемикач або затиснутий Space).
    @Published var modulePreviewOld: Set<String> = []
    /// Зміна лише блоку — превʼю на «Сьогодні» з цим блоком в оранжевій рамці.
    @Published var widgetPreview: String?
    /// MOD-07a: тред модуля праворуч на «Сьогодні» — id модуля, блок якого змінюють звідти (превʼю блоку чи «Змінити»).
    @Published var todayModuleThread: String?

    /// Звідки вантажити модуль зараз: пробна версія, превʼю «стане» (непробувана зміна) або база.
    func modulePreviewSource(_ m: ModuleManifest) -> (manifest: ModuleManifest, folder: URL, preview: ModuleProposal?) {
        if let p = moduleProposals[m.id], !p.isTrialActive(), !p.trialEnded(), !modulePreviewOld.contains(m.id),
           let d = try? Data(contentsOf: p.moduleFolder.appendingPathComponent("manifest.json")),
           let tm = try? JSONDecoder().decode(ModuleManifest.self, from: d) {
            return (tm, p.moduleFolder, p)
        }
        let s = moduleSource(m)
        return (s.manifest, s.folder, nil)
    }

    /// Запуски «змінити модуль» для цього модуля — старі першими (тред модуля).
    func moduleChangeRuns(_ id: String) -> [AgentRunRecord] {
        let all = agent.runs.map(\.record) + agent.history
        var seen = Set<String>()
        return all.filter { r in
            if case .moduleChange(let mid, _, _) = r.kind, mid == id { return seen.insert(r.id).inserted }
            return false
        }
        .sorted { $0.startedAt < $1.startedAt }
    }

    private func saveProposals() {
        if let d = try? JSONEncoder().encode(moduleProposals) { defaults.set(d, forKey: "moduleProposals") }
    }

    static var trialsDir: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Lebase/trials")
    }

    /// «Змінити словами»: окремий git worktree (гілка lebase/module-<id>) → агент пише туди → «було → стане».
    func changeModule(_ m: ModuleManifest, request: String) {
        let req = request.trimmed
        guard !req.isEmpty, !moduleChanging.contains(m.id) else { return }
        // Є непробувана зміна — допрацьовуємо її в тій самій копії («Ще щось змінити…», «Виправити»).
        if let p = moduleProposals[m.id], !p.isTrialActive(), !p.trialEnded(), FileManager.default.fileExists(atPath: p.worktree) {
            moduleChanging.insert(m.id)
            pendingChange[m.id] = (req, p.fromVersion)
            agent.enqueue(.moduleChange(moduleId: m.id, worktree: p.worktree,
                                        prompt: ModuleProposal.followUp(m, request: req, worktree: p.worktree, toVersion: p.toVersion)), from: .module(m.name))
            showToast(agent.isRunning ? "Зміна модуля — у черзі" : "Агент допрацьовує v\(p.toVersion)")
            return
        }
        if moduleProposals[m.id] != nil { discardProposal(m.id) }
        flushCommit()   // worktree бачить лише закомічене
        moduleChanging.insert(m.id)
        let repo = lebase.root, wt = Self.trialsDir.appendingPathComponent(m.id), branch = "lebase/module-\(m.id)"
        Self.worktreeQueue.async {
            try? FileManager.default.createDirectory(at: wt.deletingLastPathComponent(), withIntermediateDirectories: true)
            _ = try? Shell.run(["git", "worktree", "remove", "--force", wt.path], cwd: repo)
            _ = try? Shell.run(["git", "worktree", "prune"], cwd: repo)
            _ = try? Shell.run(["git", "branch", "-D", branch], cwd: repo)
            let r = try? Shell.run(["git", "worktree", "add", "-b", branch, wt.path, "HEAD"], cwd: repo)
            Task { @MainActor in
                guard r?.ok == true else {
                    self.moduleChanging.remove(m.id)
                    self.error = .git("Не вдалося створити копію для зміни модуля: \(r?.stderr.trimmed ?? "")")
                    return
                }
                self.pendingChange[m.id] = (req, m.version)
                self.agent.enqueue(.moduleChange(moduleId: m.id, worktree: wt.path, prompt: ModuleProposal.prompt(m, request: req, worktree: wt.path)), from: .module(m.name))
                self.showToast(self.agent.isRunning ? "Зміна модуля — у черзі" : "Агент змінює «\(m.name)» — покажу «було → стане»")
            }
        }
    }
    private var pendingChange: [String: (request: String, from: Int)] = [:]
    /// MOD-07b: модуль, де зараз іде «Виправити все», і скільки зауважень (картка: «Виправляю N зауважень одним ходом…»).
    @Published var moduleFixAll: [String: Int] = [:]

    /// «Виправити все»: усі зауваження картки одним ходом допрацювання.
    func fixAllNotes(_ m: ModuleManifest, notes: [String]) {
        guard notes.count > 1, !moduleChanging.contains(m.id) else { return }
        changeModule(m, request: ModuleProposal.fixAllRequest(notes))
        if moduleChanging.contains(m.id) { moduleFixAll[m.id] = notes.count }
    }

    /// Агент закінчив зміну: нова версія в worktree → пропозиція; нічого не змінив — прибираємо копію.
    /// Самоперевірка: раунд виправлення вже був (другий раз не ганяємо) і підсумок першого запуску (картка «було → стане»).
    private var selfCheckRound: [String: String] = [:]

    fileprivate func recordModuleChange(_ rec: AgentRunRecord) {
        guard case .moduleChange(let id, let wt, _) = rec.kind else { return }
        // Ліміт / кошти / вхід / мережа: AgentRunner повернув хід на голову черги — він ще піде; пропозицію не чіпаємо.
        if rec.status == .error || rec.status == .stopped, agent.queue.contains(rec.kind) { return }
        let info = pendingChange.removeValue(forKey: id)
        let url = URL(fileURLWithPath: wt).appendingPathComponent(".lebase/modules/\(id)/manifest.json")
        let status = (try? Shell.run(["git", "status", "--porcelain", "--untracked-files=all", "--", ".lebase/modules/\(id)"], cwd: URL(fileURLWithPath: wt)))?.stdout ?? ""
        let files = status.split(separator: "\n").map { String($0.dropFirst(3)).replacingOccurrences(of: ".lebase/modules/\(id)/", with: "") }
        let changed = !files.isEmpty
        guard changed, let data = try? Data(contentsOf: url), let new = try? JSONDecoder().decode(ModuleManifest.self, from: data),
              let cur = modules.first(where: { $0.folder == id })?.manifest else {
            moduleChanging.remove(id); selfCheckRound[id] = nil; moduleFixAll[id] = nil
            cleanupWorktree(id, wt)
            showToast(rec.status == .error ? "Зміна модуля не вдалася"
                      : ModuleProposal.questions(in: rec.resultText).isEmpty ? "Агент нічого не змінив у модулі" : "Агент уточнює — відповідь у треді модуля")
            return
        }
        // Перед показом — автоперевірка і знімки станів; знайшлось — агент один раз виправляє сам, людина бачить уже виправлене.
        let folder = URL(fileURLWithPath: wt).appendingPathComponent(".lebase/modules/\(id)")
        let shotsDir = URL(fileURLWithPath: wt).appendingPathComponent(".lebase/checks/\(id)")
        let firstSummary = selfCheckRound[id]
        Task { @MainActor in
            let issues = ModuleLint.check(folder: folder, manifest: new)
            let shots = await ModuleSnapshot.renderAll(manifest: ModuleScriptGate.preview(new, approved: cur), folder: folder, lebase: self.lebase.root, out: shotsDir)
            if !issues.isEmpty, firstSummary == nil, rec.status != .error {
                self.selfCheckRound[id] = rec.resultText ?? ""
                self.pendingChange[id] = info
                self.agent.enqueue(.moduleChange(moduleId: id, worktree: wt, prompt: ModuleProposal.selfCheck(
                    new, issues: issues, shots: shots.map(\.url.path), worktree: wt, toVersion: new.version)), from: .module(new.name))
                return
            }
            self.selfCheckRound[id] = nil
            self.moduleChanging.remove(id)
            // Впалий хід — не підсумок версії (інакше текст помилки стає її назвою).
            let round = firstSummary.flatMap { $0.isEmpty ? nil : $0 } ?? ModuleProposal.roundSummary(rec.resultText, failed: rec.status == .error)
            if rec.status == .error { self.showToast("Зміна модуля не вдалася: \(AgentFailure.classify(rec.resultText ?? "").reason)") }
            self.finishModuleChange(id: id, wt: wt, info: info, cur: cur, new: new, files: files, summary: round,
                                    check: .init(states: shots.count, issues: issues, shots: shots.map(\.url.path)))
        }
    }

    private func finishModuleChange(id: String, wt: String, info: (request: String, from: Int)?, cur: ModuleManifest, new: ModuleManifest,
                                    files: [String], summary: String?, check: ModuleProposal.Check) {
        // Та сама копія (допрацювання) — підсумки попередніх ходів лишаються: картка показує всю версію, не останню правку.
        let prev = moduleProposals[id].flatMap { $0.worktree == wt ? $0 : nil }
        let rounds = ModuleProposal.accumulate(prev?.rounds ?? [], round: summary)
        let request = prev.map(\.request).flatMap { $0.isEmpty ? nil : $0 } ?? info?.request ?? ""
        moduleProposals[id] = ModuleProposal(moduleId: id, request: request, worktree: wt, branch: "lebase/module-\(id)",
                                             fromVersion: prev?.fromVersion ?? info?.from ?? cur.version, toVersion: new.version,
                                             summary: rounds.last)
        moduleProposals[id]?.summaries = rounds
        moduleProposals[id]?.files = files
        moduleProposals[id]?.check = check
        // Впалий хід (без підсумку) — не «виправлено».
        let fixed = moduleFixAll.removeValue(forKey: id)
        moduleProposals[id]?.fixedAll = summary == nil ? nil : fixed
        modulePreviewOld.remove(id)
        if moduleProposals[id]?.isWidgetOnly == true {
            widgetPreview = id
            if tab == .today { todayModuleThread = id }   // MOD-07a: зміна блоку — тред поруч, на «Сьогодні»
        }
        saveProposals()
        // Налаштування → Модулі → «Зміни від агента: одразу» — без нових прав застосовуємо без «було → стане».
        if defaults.string(forKey: "moduleChangeMode") == "auto", ModuleProposal.rightsChanges(from: cur, to: new).isEmpty {
            applyProposal(id)
            showToast("«\(cur.name)» оновлено до v\(new.version)")
            return
        }
        Notifier.shared.notify(title: "Зміна модуля «\(cur.name)» готова", body: "Подивись «було → стане» і виріши: застосувати, спробувати день чи відхилити.")
    }

    /// Перевірка без агента (lebase://debug/proposal?id=…): worktree, «зміна» як від агента, далі — та сама обробка.
    func debugProposal(_ id: String, widget: Bool = false) {
        guard let m = modules.first(where: { $0.folder == id })?.manifest else { return }
        let repo = lebase.root, wt = Self.trialsDir.appendingPathComponent(id), branch = "lebase/module-\(id)"
        Self.worktreeQueue.sync {}   // дочекатись прибирань, що вже в черзі
        try? FileManager.default.createDirectory(at: wt.deletingLastPathComponent(), withIntermediateDirectories: true)
        _ = try? Shell.run(["git", "worktree", "remove", "--force", wt.path], cwd: repo)
        _ = try? Shell.run(["git", "worktree", "prune"], cwd: repo)
        _ = try? Shell.run(["git", "branch", "-D", branch], cwd: repo)
        guard (try? Shell.run(["git", "worktree", "add", "-b", branch, wt.path, "HEAD"], cwd: repo))?.ok == true else { return }
        let mf = wt.appendingPathComponent(".lebase/modules/\(id)/manifest.json")
        if var text = try? String(contentsOf: mf, encoding: .utf8) {
            text = text.replacingOccurrences(of: "\"version\": \(m.version)", with: "\"version\": \(m.version + 1)")
            try? text.write(to: mf, atomically: true, encoding: .utf8)
        }
        if widget, let w = m.widget {
            // MOD-07a (перевірка): зміна лише блоку — превʼю на «Сьогодні» і тред поруч.
            let wf = wt.appendingPathComponent(".lebase/modules/\(id)/\(w)")
            if var html = try? String(contentsOf: wf, encoding: .utf8) {
                html = html.replacingOccurrences(of: "<body>", with: "<body><div class=\"lb-faint\" style=\"padding:4px 16px 0\">v\(m.version + 1): компактніше</div>")
                try? html.write(to: wf, atomically: true, encoding: .utf8)
            }
        } else if let panel = m.panel {
            let pf = wt.appendingPathComponent(".lebase/modules/\(id)/\(panel)")
            if var html = try? String(contentsOf: pf, encoding: .utf8) {
                html = html.replacingOccurrences(of: "<body>", with: "<body><div style=\"position:fixed;top:12px;left:16px;color:var(--accent-text);font-weight:600\">v\(m.version + 1): нова версія</div>")
                try? html.write(to: pf, atomically: true, encoding: .utf8)
            }
        }
        pendingChange[id] = ("показуй версію в куті (перевірка)", m.version)
        var rec = AgentRunRecord(id: "debug", kind: .moduleChange(moduleId: id, worktree: wt.path, prompt: ""), startedAt: Date(), endedAt: Date(), status: .success)
        rec.resultText = "Було: картки без позначки версії.\nСтане: у куті панелі видно «v\(m.version + 1): нова версія»."
        recordModuleChange(rec)
    }

    /// Маніфест і папка, з якої зараз вантажити модуль: на «Спробувати день» — з worktree, і після кінця дня теж,
    /// поки людина не вирішила «Лишити / Повернути» (інакше під банером «Лишити?» видно стару версію).
    func moduleSource(_ m: ModuleManifest) -> (manifest: ModuleManifest, folder: URL) {
        if let p = moduleProposals[m.id], p.isTrialActive() || p.trialEnded(),
           let d = try? Data(contentsOf: p.moduleFolder.appendingPathComponent("manifest.json")),
           let tm = try? JSONDecoder().decode(ModuleManifest.self, from: d) {
            return (tm, p.moduleFolder)
        }
        return (m, ModuleAPI.dir(lebase.root).appendingPathComponent(m.id))
    }

    func proposedManifest(_ id: String) -> ModuleManifest? {
        guard let p = moduleProposals[id], let d = try? Data(contentsOf: p.moduleFolder.appendingPathComponent("manifest.json")) else { return nil }
        return try? JSONDecoder().decode(ModuleManifest.self, from: d)
    }

    /// «Застосувати»: папку модуля з worktree — у базу, один коміт, копію прибрати.
    func applyProposal(_ id: String) {
        guard let p = moduleProposals[id] else { return }
        modulePreviewOld.remove(id); if widgetPreview == id { widgetPreview = nil }
        let dst = ModuleAPI.dir(lebase.root).appendingPathComponent(id)
        let fm = FileManager.default
        // Копії зміни вже немає (прибрали чи стерли ззовні) — не сира помилка файлової системи, а що робити далі.
        guard fm.fileExists(atPath: p.moduleFolder.path) else {
            moduleProposals[id] = nil; saveProposals()
            cleanupWorktree(id, p.worktree)
            self.error = .proposalGone(module: id, request: p.request, version: p.fromVersion)
            return
        }
        do {
            let tmp = dst.deletingLastPathComponent().appendingPathComponent(".\(id)-new")
            try? fm.removeItem(at: tmp)
            try fm.copyItem(at: p.moduleFolder, to: tmp)
            try? fm.removeItem(at: dst)
            try fm.moveItem(at: tmp, to: dst)
            try? ModulePackage.clearImportOrigin(folder: dst)   // MOD-11b: після першої зміни агентом — не «імпорт»
        } catch { self.error = .io(error.localizedDescription); return }
        let repo = lebase.root, name = modules.first { $0.folder == id }?.manifest?.name ?? id
        let msg = "модуль «\(name)»: v\(p.fromVersion) → v\(p.toVersion)\(p.request.isEmpty ? "" : " — \(p.request.prefix(50))")"
        moduleProposals[id] = nil; saveProposals()
        cleanupWorktree(id, p.worktree)
        reload()
        // SET-10: модуль, вимкнений до адаптації, — після сумісної зміни назад у роботу.
        if let m = modules.first(where: { $0.folder == id })?.manifest, Updater.shared.adaptedIfCompatible(m) {
            showToast("«\(m.name)» адаптовано до нової версії — модуль знову працює")
        }
        retryScriptAfterChange(id)
        let online = network.isOnline
        Task.detached {
            let sha = try? Git.commit(paths: [".lebase/modules/\(id)"], message: msg, repo: repo)
            let r = sha == nil ? nil : Git.sync(repo: repo, online: online)
            await MainActor.run {
                self.showToast("Застосовано: \(name) v\(p.toVersion)")
                if let r { self.handleSync(r, sha: sha, quiet: true) } else { self.refreshGit() }
            }
        }
    }

    /// «Спробувати день»: до кінця дня модуль вантажиться з worktree; завтра — «лишити?».
    func trialProposal(_ id: String) {
        guard var p = moduleProposals[id] else { return }
        modulePreviewOld.remove(id); if widgetPreview == id { widgetPreview = nil }
        p.trialUntil = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400))
        moduleProposals[id] = p; saveProposals()
        showToast("Пробна v\(p.toVersion) — до завтра; потім спитаю, чи лишити")
    }

    func discardProposal(_ id: String) {
        guard let p = moduleProposals[id] else { return }
        modulePreviewOld.remove(id); if widgetPreview == id { widgetPreview = nil }
        moduleProposals[id] = nil; saveProposals()
        cleanupWorktree(id, p.worktree)
    }

    /// Усі git-дії з копіями модулів — по черзі, у порядку викликів з головного потоку. Копія завжди за тим самим шляхом
    /// (`trials/<id>`), і прибирання старої, пущене паралельно (`Task.detached`), бувало, стирало щойно створену нову —
    /// «Застосувати» потім падало з «Не вдалося відкрити файл «<id>»».
    nonisolated static let worktreeQueue = DispatchQueue(label: "dev.letrams.lebase.module-worktree")

    private func cleanupWorktree(_ id: String, _ wt: String) {
        let repo = lebase.root
        Self.worktreeQueue.async {
            _ = try? Shell.run(["git", "worktree", "remove", "--force", wt], cwd: repo)
            _ = try? Shell.run(["git", "worktree", "prune"], cwd: repo)
            _ = try? Shell.run(["git", "branch", "-D", "lebase/module-\(id)"], cwd: repo)
        }
    }

    /// Версії модуля — коміти папки модуля. Лише поза body: синхронний git під час розкладки SwiftUI валить аппку.
    nonisolated static func moduleVersions(_ id: String, repo: URL) -> [GitCommit] {
        (try? Git.fileHistory(".lebase/modules/\(id)", repo: repo, limit: 20)) ?? []
    }

    /// Повернути папку модуля до коміту (новий коміт, нічого не стирається).
    func revertModule(_ id: String, to sha: String) {
        let repo = lebase.root, online = network.isOnline
        Task.detached {
            let path = ".lebase/modules/\(id)"
            let r = try? Shell.run(["git", "checkout", sha, "--", path], cwd: repo)
            guard r?.ok == true else { await MainActor.run { self.error = .git(r?.stderr ?? "git checkout не вдався") }; return }
            let new = try? Git.commit(paths: [path], message: "модуль \(id): відкат до \(sha.prefix(7))", repo: repo)
            let sync = new == nil ? nil : Git.sync(repo: repo, online: online)
            await MainActor.run {
                self.reload(); self.showToast("Модуль повернуто до \(sha.prefix(7))")
                if let sync { self.handleSync(sync, sha: new, quiet: true) }
            }
        }
    }

    /// Видалити модуль: папка геть, стан геть; дані модуля (його writes) лишаються, якщо не передано `dataFiles`
    /// (ST-22 «і дані модуля» — лише `ModuleData.removal`: власні папки модуля, без приватного). Відновлення — з історії змін.
    func deleteModule(_ id: String, dataFiles: [String] = []) {
        try? FileManager.default.removeItem(at: ModuleAPI.dir(lebase.root).appendingPathComponent(id))
        ModuleSecrets.deleteAll(module: id)   // ключі скрипта — разом з модулем
        ModuleLogins.shared.logout(id)        // MOD-23: і вхід (Keychain стерто вище, тут — що про нього знала аппка)
        for f in dataFiles where !BaseIndex.isPrivate(f) {
            try? FileManager.default.removeItem(at: lebase.root.appendingPathComponent(f))
            pending.modulePaths.insert(f)
        }
        if moduleShown == id { moduleShown = nil }
        updateConfig { c in c.modules.removeAll { $0.id == id } }
        pending.modulePaths.insert(".lebase/modules/\(id)")
        pending.modules += 1
        pending.moduleName = id
        reload()
        scheduleCommit()
    }

    // MARK: Синк даних модулів (агентом, за розкладом)

    /// Журнал синку по модулях (новіші першими, 7 днів) — з файлів `.lebase/runs/module-sync/<id>.jsonl` (`ModuleSyncLog`, gitignored).
    @Published private(set) var moduleSyncLog: [String: [ModuleSyncEntry]] = [:]
    private var syncLogRoot: String?
    private var syncTimer: Timer?

    private func loadModuleSyncLogs() {
        guard syncLogRoot != lebase.root.path else { return }
        syncLogRoot = lebase.root.path
        defaults.removeObject(forKey: "moduleSyncLog")   // до 08.11 журнал лежав у UserDefaults
        var out: [String: [ModuleSyncEntry]] = [:]
        for m in modules.compactMap(\.manifest) where m.sync != nil { out[m.id] = ModuleSyncLog.load(m.id, lebase: lebase.root) }
        moduleSyncLog = out
    }

    /// Стан синку модуля: останній час, ok, працює, пауза, «дані застаріли» — шапка, крапка на вкладці, Налаштування → Модулі, `lebase.syncState()`.
    func syncStatus(for id: String) -> ModuleSyncState {
        let m = modules.first { $0.folder == id }?.manifest
        return ModuleSyncState.make(log: moduleSyncLog[id] ?? [], every: m.flatMap(syncEvery), paused: moduleState(id)?.syncPaused == true,
                                    running: syncQueued(id) || scriptRunning.contains(id), hasSync: m?.sync != nil)
    }
    func syncStatus(for m: ModuleManifest) -> ModuleSyncState { syncStatus(for: m.id) }

    /// `lebase://debug/sync` — журнал як на макеті MOD-09 (stale: остання — ✗ після повторів; ok; off — справжній з файлу).
    func debugModuleSync(_ id: String, state: String) {
        let now = Date()
        func at(_ m: Double) -> Date { now.addingTimeInterval(-m * 60) }
        switch state {
        case "off": moduleSyncLog[id] = ModuleSyncLog.load(id, lebase: lebase.root)
        case "ok":
            moduleSyncLog[id] = [ModuleSyncEntry(at: at(4), status: .ok, duration: 1.2, files: 1, bytes: 18_000, note: "оновлено 4 метрики", runId: "debug"),
                                 ModuleSyncEntry(at: at(19), status: .ok, duration: 1.1, note: "без змін")]
        default:
            moduleSyncLog[id] = [ModuleSyncEntry(at: at(3), status: .error, duration: 30, note: "Grafana не відповідає (502)"),
                                 ModuleSyncEntry(at: at(4), status: .retry, duration: 30, note: "timeout"),
                                 ModuleSyncEntry(at: at(120), status: .ok, duration: 1.3, files: 1, bytes: 18_000, note: "оновлено 4 метрики")]
        }
        openModule(id)
    }

    func syncKeep(_ m: ModuleManifest) -> String? { moduleState(m.id)?.syncKeep ?? m.sync?.keep }
    func syncOnError(_ m: ModuleManifest) -> ModuleSync.ErrorPolicy { .parse(moduleState(m.id)?.syncOnError ?? m.sync?.onError) }

    func syncEvery(_ m: ModuleManifest) -> String? { moduleState(m.id)?.syncEvery ?? m.sync?.every }

    func syncQueued(_ id: String) -> Bool {
        let marker = ModuleSync.marker(id)
        let inRun = agent.runs.contains { if case .custom(let p) = $0.record.kind { return p.hasPrefix(marker) }; return false }
        let inQueue = agent.queue.contains { if case .custom(let p) = $0 { return p.hasPrefix(marker) }; return false }
        return inRun || inQueue
    }

    /// «Оновити зараз». Скриптом — одразу, повз чергу агента і денний ліміт (змішаний режим — потім і хід агента);
    /// агентом — у чергу (не дублюємо), рахується в денний ліміт; без мережі чи на паузі черги — чекає.
    func syncModule(_ m: ModuleManifest) {
        if m.isScriptSync {
            runModuleScript(m, manual: true) { [weak self] e in
                guard let self, e.ok, m.sync?.then != nil else { return }
                self.processModuleData(m)
            }
            return
        }
        guard !syncQueued(m.id) else { return }
        agent.enqueue(.custom(prompt: ModuleSync.prompt(m, keep: syncKeep(m))), from: .module(m.name))
    }

    // MARK: Синк скриптом (docs/specs/module-scripts.md)

    /// Коли модуль востаннє слав сповіщення (`lebase.notify`) — ліміт `ModuleNotice.perHour`, лише в пам'яті.
    var moduleNotices: [String: [Date]] = [:]

    /// Модулі, чий скрипт зараз працює.
    @Published private(set) var scriptRunning: Set<String> = []
    /// Запуски скриптів модулів — щоб зупинити помічник, коли модуль вимкнули чи видалили посеред запуску.
    private var scriptTasks: [String: Task<Void, Never>] = [:]

    /// Модуль вимкнено, на паузі скрипту чи видалено — його запуск скасувати (помічник зупиняється одразу, `ModuleScriptRunner`).
    func stopScriptsOfDisabledModules() {
        for (id, t) in scriptTasks {
            let m = modules.first { $0.manifest?.id == id }?.manifest
            guard let m, ModuleScriptGate.canRun(m, state: moduleState(id)), moduleState(id)?.enabled != false else { t.cancel(); continue }
        }
    }
    /// Записи скрипта у файли бази, що чекають, поки закінчить агент (інакше потрапили б у його коміт).
    private var deferredScriptWrites: [String: (manifest: ModuleManifest, writes: [(path: String, text: String)])] = [:]

    static var scriptHelper: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/lebase-script") }

    /// Змішаний режим: агент опрацьовує вже забрані скриптом дані (у джерело не ходить).
    func processModuleData(_ m: ModuleManifest) {
        guard m.sync?.then != nil, !syncQueued(m.id) else { return }
        agent.enqueue(.custom(prompt: ModuleSync.thenPrompt(m)), from: .module(m.name))
    }

    /// Запустити `sync.js` модуля в помічнику. `manual` — «Оновити зараз» (без повторів, не частіше разу на 10 с);
    /// `force` — перевірка нового модуля і інструмент агента (без обмеження частоти). Модуль може бути ще не ввімкнений.
    func runModuleScript(_ m: ModuleManifest, manual: Bool = false, force: Bool = false, completion: ((ModuleSyncEntry) -> Void)? = nil) {
        guard m.isScriptSync, !scriptRunning.contains(m.id) else { return }
        guard ModuleScriptGate.canRun(m, state: moduleState(m.id)) else {
            // Скрипт імпортованого модуля, який людина ще не ввімкнула: нічого не запускаємо, у журнал не пишемо.
            if manual { showToast(ModuleScriptGate.offNote) }
            var e = ModuleSyncEntry(at: Date(), status: .error, note: ModuleScriptGate.offNote, by: "script")
            e.reason = ModuleScriptGate.offReason
            completion?(e)
            return
        }
        // MOD-23 OAuth: токен скінчився чи скінчиться за 2 хв, а refresh є — спершу оновити, потім синк.
        if let o = m.login?.oauth, ModuleOAuth.canRefresh(m), !ModuleOAuth.refreshing.contains(m.id) {
            Task { @MainActor in
                _ = await ModuleOAuth.refresh(m, o)
                self.runModuleScript(m, manual: manual, force: force, completion: completion)
            }
            return
        }
        // MOD-23: модуль із входом без живої сесії — синк чекає входу (без журналу, паузи й сповіщення).
        if !force, ModuleLogins.shared.needsLogin(m) {
            if manual { ModuleLoginController.show(m) }
            var e = ModuleSyncEntry(at: Date(), status: .error, note: "чекає входу в \(m.login?.service ?? "сервіс")", by: "script")
            e.reason = ModuleScriptOutcome.Reason.login.rawValue
            completion?(e)
            return
        }
        if manual, !force, let last = ModuleSync.entries(moduleSyncLog[m.id] ?? [], by: "script").first,
           Date().timeIntervalSince(last.at) < ModuleScriptPolicy.manualGap { return }
        scriptRunning.insert(m.id)
        let root = lebase.root, id = m.id
        let folder = moduleSource(m).folder
        let settings = ModuleAPI.settings(m, lebase: root)
        let scheduled = !manual && !force && ModuleSync.interval(syncEvery(m)) != nil
        let stateBefore = moduleState(id)
        let task = Task { @MainActor in
            let o = await ModuleScriptRunner.run(manifest: m, folder: folder, lebase: root, helper: Self.scriptHelper, settings: settings,
                                                 secret: { ModuleSecrets.get(module: id, id: $0) }, fetch: ModuleScriptFetch.fetch)
            self.scriptRunning.remove(id)
            self.scriptTasks[id] = nil
            guard self.lebase.root == root else { return }   // базу змінили посеред запуску — чужих записів не робимо
            // Модуль видалили або вимкнули посеред запуску — записи не застосовуємо (modules.md).
            // Перевірка нового модуля і пробний запуск з копії зміни (`force`) — модуля в списку може ще не бути.
            guard force || ModuleScriptGate.keepsResult(m, before: stateBefore, after: self.moduleState(id),
                                               exists: self.modules.contains { $0.manifest?.id == id }) else {
                var e = ModuleSyncEntry(at: Date(), status: .error, note: "модуль вимкнено посеред запуску — дані не записано", by: "script")
                e.reason = ModuleScriptGate.offReason
                completion?(e)
                return
            }
            let e = self.finishModuleScript(m, o, scheduled: scheduled)
            completion?(e)
        }
        // Перевірка нового модуля і пробний запуск з копії зміни (`force`) — модуля в списку ще може не бути: не зупиняємо.
        if !force { scriptTasks[id] = task }
    }

    /// Застосувати записи, дописати журнал, поставити коміт; збій — пауза після повторів і сповіщення.
    private func finishModuleScript(_ m: ModuleManifest, _ o: ModuleScriptOutcome, scheduled: Bool) -> ModuleSyncEntry {
        var changed = 0, bytes = 0
        if o.ok {
            let local = o.writes.filter { ModuleScriptPolicy.isLocalData($0.path, manifest: m) }
            let tracked = o.writes.filter { !ModuleScriptPolicy.isLocalData($0.path, manifest: m) }
            if !local.isEmpty { ensureModuleDataIgnored() }
            let l = ModuleScriptRunner.apply(local, lebase: lebase.root)
            changed += l.changed.count; bytes += l.bytes
            let differs = tracked.filter { (try? String(contentsOf: lebase.root.appendingPathComponent($0.path), encoding: .utf8)) != $0.text }
            changed += differs.count; bytes += differs.reduce(0) { $0 + $1.text.utf8.count }
            if !differs.isEmpty {
                if agent.isRunning {
                    // Агент працює: запис у файли бази — після нього, як правки людини.
                    if deferredScriptWrites[m.id] == nil {
                        enqueueDeferred("Модуль «\(m.name)»: нові дані") { [weak self] in self?.applyDeferredScriptWrites(m.id) }
                    }
                    deferredScriptWrites[m.id] = (m, differs)
                } else {
                    ModuleScriptRunner.apply(differs, lebase: lebase.root)
                    moduleWrote(m, paths: differs.map(\.path))
                }
            }
            if changed > 0 { ModuleViewCache.shared.dataMaybeChanged() }
        }
        let policy = syncOnError(m)
        let scriptLog = ModuleSync.entries(moduleSyncLog[m.id] ?? [], by: "script")
        let e = ModuleSyncLog.entry(script: o, changed: changed, bytes: bytes, log: moduleSyncLog[m.id] ?? [], policy: policy, scheduled: scheduled)
        moduleSyncLog[m.id] = (try? ModuleSyncLog.append(e, module: m.id, lebase: lebase.root)) ?? [e] + (moduleSyncLog[m.id] ?? [])
        // MOD-23: сервіс не прийняв сесію — «Увійти знову» в панелі й налаштуваннях, без паузи і сповіщення.
        if o.reason == .login { ModuleLogins.shared.markRejected(m.id) }
        // Немає мережі — не збій скрипта: ні паузи, ні сповіщення. Потрібен вхід — теж.
        if e.reason != ModuleScriptOutcome.Reason.offline.rawValue, o.reason != .login {
            if ModuleSync.shouldPause(after: e, log: [e] + scriptLog, policy: policy, scheduled: scheduled) { setModule(m.id) { $0.syncPaused = true } }
            let autoFix = ModuleScriptFix.autoFixDue(e, scheduled: scheduled, enabled: moduleState(m.id)?.fixByAgent, lastFixAt: scriptFixAt[m.id],
                                                     changePending: moduleProposals[m.id] != nil || moduleChanging.contains(m.id))
            if e.status == .error, policy.notify, scheduled {
                Notifier.shared.notify(title: "Модуль «\(m.name)»: дані не оновились",
                                       body: autoFix ? "\(e.note). Агент готує виправлення — покажу «було → стане»." : e.note)
            }
            // Автолагодження: та сама зміна модуля, що й кнопка «Полагодити з агентом», — пропозицією, не мовчки; раз на добу.
            if autoFix, agent.isAvailable {
                scriptFixAt[m.id] = Date()
                changeModule(m, request: ModuleScriptFix.request(e))
            }
        }
        return e
    }

    /// «Полагодити з агентом»: звичайна зміна модуля з помилкою і журналом останнього запуску — у треді модуля.
    func fixModuleScript(_ m: ModuleManifest, request: String) {
        openModule(m.id)
        ModuleSettingsRoute.shared.settingsFor = nil
        moduleEditing = true
        changeModule(m, request: request)
    }

    /// Коли востаннє аппка сама ставила агенту «полагодь скрипт» (локально для цього Mac).
    private var scriptFixAt: [String: Date] = (UserDefaults.standard.dictionary(forKey: "moduleScriptFixAt") as? [String: Date]) ?? [:] {
        didSet { UserDefaults.standard.set(scriptFixAt, forKey: "moduleScriptFixAt") }
    }

    /// Зміну модуля застосовано: якщо його скрипт падав (і розклад став на паузу) — зняти паузу і запустити ще раз.
    private func retryScriptAfterChange(_ id: String) {
        guard let m = modules.first(where: { $0.folder == id })?.manifest, m.isScriptSync,
              let last = ModuleSync.entries(moduleSyncLog[id] ?? [], by: "script").first, !last.ok else { return }
        if moduleState(id)?.syncPaused == true { setModule(id) { $0.syncPaused = false } }
        runModuleScript(m, force: true)
    }

    private func applyDeferredScriptWrites(_ id: String) {
        guard let w = deferredScriptWrites.removeValue(forKey: id) else { return }
        let changed = ModuleScriptRunner.apply(w.writes, lebase: lebase.root).changed
        if !changed.isEmpty {
            ModuleViewCache.shared.dataMaybeChanged()
            moduleWrote(w.manifest, paths: w.writes.map(\.path))
        }
    }

    /// Сирі дані модулів (`.lebase/modules/*/data/`) — у `.gitignore` бази, як `.lebase/runs/`: без коміту, один раз.
    private func ensureModuleDataIgnored() {
        let u = lebase.root.appendingPathComponent(".gitignore")
        let text = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        guard let new = ModuleScriptPolicy.ignoringData(text) else { return }
        try? new.write(to: u, atomically: true, encoding: .utf8)
    }

    /// `lebase://module/sync?id=…&out=/abs/файл.json` — запустити скрипт і записати підсумок (інструмент агента
    /// `lebase_module_sync_run` і перевірка нового модуля). Ключів у підсумку немає.
    /// `worktree` — копія бази зі зміною модуля (`ModuleProposal`): скрипт береться з копії і запускається **пробно** —
    /// з тими самими ключами, мережею і читанням бази, але нічого не записує і в журнал не потрапляє. Так агент перевіряє
    /// полагоджений `sync.js` до того, як людина прийме зміну. Шлях — лише копія цього модуля в `trialsDir`.
    func runModuleScriptForAgent(_ id: String, out: URL?, worktree: String? = nil) {
        func write(_ d: [String: Any]) {
            guard let out, let data = try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]) else { return }
            try? data.write(to: out, options: .atomic)
        }
        // id приходить з URL (будь-хто може дати посилання) — з `../` «копія» вийшла б за межі trials/.
        guard ModulePackage.isValidID(id) else { write(["ok": false, "note": "недійсний id модуля"]); return }
        if let wt = worktree, !wt.isEmpty {
            let allowed = Self.trialsDir.appendingPathComponent(id).standardizedFileURL.path
            guard URL(fileURLWithPath: wt).standardizedFileURL.path == allowed else {
                write(["ok": false, "note": "worktree має бути копією цього модуля: \(allowed)"]); return
            }
            let folder = URL(fileURLWithPath: allowed).appendingPathComponent(".lebase/modules/\(id)")
            guard let d = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
                  let m = try? JSONDecoder().decode(ModuleManifest.self, from: d), m.id == id, m.isScriptSync else {
                write(["ok": false, "note": "у копії немає модуля «\(id)» зі скриптом синку (sync.by: \"script\")"]); return
            }
            guard ModuleScriptGate.canRun(m, state: moduleState(id)) else {
                write(["ok": false, "note": ModuleScriptGate.offNote, "reason": ModuleScriptGate.offReason]); return
            }
            guard ModuleScriptGate.canRunFromLink(m, state: moduleState(id), creating: createdModule?.id == id) else {
                write(["ok": false, "note": ModuleScriptGate.moduleOffNote, "reason": ModuleScriptGate.offReason]); return
            }
            let root = lebase.root, settings = ModuleAPI.settings(m, lebase: root)
            let installed = modules.first(where: { $0.folder == id })?.manifest
            let keys = ModuleScriptGate.trialMayUseSecrets(trial: m, installed: installed)
            Task { @MainActor in
                let o = await ModuleScriptRunner.run(manifest: m, folder: folder, lebase: root, helper: Self.scriptHelper, settings: settings,
                                                     secret: { keys ? ModuleSecrets.get(module: id, id: $0) : nil }, fetch: ModuleScriptFetch.fetch)
                var note = o.note
                if !keys, o.reason == .secret { note = "ключі не дано: у копії мережа ширша, ніж у встановленій версії — людина ще не погодила нові домени" }
                write(["ok": o.ok, "note": note, "reason": o.ok ? "" : (o.reason?.rawValue ?? ""), "log": o.log, "files": o.writes.count,
                       "seconds": o.duration, "dry": true, "wouldWrite": o.writes.map { "\($0.path) (\($0.text.utf8.count) Б)" }])
            }
            return
        }
        guard let m = modules.first(where: { $0.folder == id })?.manifest ?? ModuleAPI.list(lebase: lebase.root).first(where: { $0.folder == id })?.manifest else {
            write(["ok": false, "note": "модуля «\(id)» немає або manifest.json не читається"]); return
        }
        guard m.isScriptSync else { write(["ok": false, "note": "у модуля немає скрипта синку (sync.by: \"script\")"]); return }
        guard ModuleScriptGate.canRun(m, state: moduleState(id)) else {
            write(["ok": false, "note": ModuleScriptGate.offNote, "reason": ModuleScriptGate.offReason]); return
        }
        // Вимкнений / на паузі — посиланням не запускаємо: `force` нижче обійшов би і паузу, і перевірку «вимкнули посеред запуску».
        guard ModuleScriptGate.canRunFromLink(m, state: moduleState(id), creating: createdModule?.id == id) else {
            write(["ok": false, "note": ModuleScriptGate.moduleOffNote, "reason": ModuleScriptGate.offReason]); return
        }
        guard !scriptRunning.contains(id) else { write(["ok": false, "note": "скрипт цього модуля вже працює — спробуй за кілька секунд"]); return }
        runModuleScript(m, force: true) { e in
            write(["ok": e.ok, "note": e.note, "reason": e.reason ?? "", "log": e.log ?? [], "files": e.files, "bytes": e.bytes,
                   "seconds": e.duration ?? 0])
        }
    }

    /// «Скинути прогрес» (MOD-06): своя команда модуля `reset-progress` / `reset`, інакше — агенту, лише в межах writes.
    func resetModuleProgress(_ m: ModuleManifest) {
        if let c = m.commands?.first(where: { $0.id == "reset-progress" || $0.id == "reset" }) { runModuleCommand(m.id, c.id); return }
        agent.enqueue(.custom(prompt: AppPrompts.moduleReset(id: m.id, name: m.name, writes: m.writes)), from: .module(m.name))
        showToast(agent.isRunning ? "Скинути прогрес — у черзі агента" : "Агент скидає прогрес «\(m.name)»")
    }

    func startModuleSync() {
        loadModuleSyncLogs()
        syncTimer?.invalidate()
        syncTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            MainActor.assumeIsolated { AppModel.shared.tickModuleSync() }
        }
        tickModuleSync()
    }

    /// «Вмикати фокус автоматично у робочі години»: лише на переході межі (9:00 / 18:00), ручне ⌘⇧S не перебиваємо.
    /// Останній бачений стан — у UserDefaults (`focusAutoLastWork`): перезапуск посеред дня не вважається переходом.
    func tickFocusAuto(now: Date = Date()) {
        let key = "focusAutoLastWork"
        guard defaults.bool(forKey: "focusAuto") else { defaults.removeObject(forKey: key); return }
        let cal = Calendar.current
        let h = cal.component(.hour, from: now), wd = cal.component(.weekday, from: now)
        let work = (2...6).contains(wd) && (9..<18).contains(h)
        let last = defaults.object(forKey: key) as? Bool
        if last != work { onlyFocus = work }
        defaults.set(work, forKey: key)
    }

    /// Коли панель модуля востаннє сама просила синк (`[синк модуля <id>]`) — для `bridgeSyncAllowed`.
    var bridgeSyncAt: [String: Date] = [:]

    private func tickModuleSync() {
        tickFocusAuto()
        tickBuiltinReminders()
        loadModuleSyncLogs()   // база змінилась (setLebase) — журнали іншої бази
        let agentReady = network.isOnline && agent.isAvailable && agent.limit == nil
        for m in enabledModules where m.sync != nil && moduleState(m.id)?.syncPaused != true {
            let log = moduleSyncLog[m.id] ?? []
            if m.isScriptSync {
                // Скрипт: повз чергу агента і денний ліміт; без мережі — лише якщо вона йому не потрібна.
                // Скрипт імпортованого модуля — лише після «Скрипт увімкнено» в налаштуваннях модуля (`ModuleScriptGate`).
                guard ModuleScriptGate.canRun(m, state: moduleState(m.id)) else { continue }
                if !m.net.isOn || network.isOnline, ModuleSync.isScriptDue(every: syncEvery(m), log: log) { runModuleScript(m) }
                if agentReady, ModuleSync.isThenDue(m.sync, log: log) { processModuleData(m) }
            } else if agentReady, ModuleScriptGate.canAutoSync(m, state: moduleState(m.id)), ModuleSync.isDue(every: syncEvery(m), log: log) {
                syncModule(m)
            }
        }
    }

    /// Запуск синку закінчився → рядок журналу (статус за «Якщо помилка»), повтори вичерпано і «сказати» — сповіщення.
    fileprivate func recordModuleSync(_ rec: AgentRunRecord) {
        guard case .custom(let p) = rec.kind, let id = ModuleSync.moduleId(inPrompt: p),
              let m = modules.first(where: { $0.folder == id })?.manifest else { return }
        let policy = syncOnError(m)
        let scheduled = ModuleSync.interval(syncEvery(m)) != nil
        let e = ModuleSyncLog.entry(from: rec, manifest: m, log: moduleSyncLog[id] ?? [], policy: policy,
                                    scheduled: scheduled, lebase: lebase.root)
        moduleSyncLog[id] = (try? ModuleSyncLog.append(e, module: id, lebase: lebase.root)) ?? [e] + (moduleSyncLog[id] ?? [])
        // MOD-09a: «не повторювати» або 3 помилки поспіль — пауза до ручного «Продовжити».
        if rec.status != .stopped, ModuleSync.shouldPause(after: e, log: moduleSyncLog[id] ?? [], policy: policy, scheduled: scheduled) {
            setModule(id) { $0.syncPaused = true }
        }
        if e.status == .error, policy.notify, rec.status != .stopped {
            Notifier.shared.notify(title: "Модуль «\(m.name)»: дані не оновились", body: e.note)
        }
    }

    /// Налаштування блоку в активному макеті «Сьогодні».
    func todayBlock(_ id: String, kind: TodayLayout.Kind? = nil) -> TodayLayout.Block? {
        todayLayout.resolved(widgets: widgetModules.map(\.id), kind: kind ?? todayLayout.active(focusOn: onlyFocus)).first { $0.id == id }
    }

    func setTodayBlockOption(_ id: String, _ key: String, _ value: String, kind: TodayLayout.Kind? = nil) {
        var l = todayLayout
        let kind = kind ?? l.active(focusOn: onlyFocus)
        var blocks = l.resolved(widgets: widgetModules.map(\.id), kind: kind)
        guard let i = blocks.firstIndex(where: { $0.id == id }) else { return }
        var o = blocks[i].options ?? [:]
        o[key] = value
        blocks[i].options = o
        l.set(kind, blocks)
        saveTodayLayout(l)
    }

    func saveTodayLayout(_ l: TodayLayout) {
        do {
            try l.save(lebase: lebase.root)
            todayLayout = l
            pending.config += 1
            scheduleCommit()
        } catch { self.error = .io(error.localizedDescription) }
    }

    // MARK: - Збір: результати

    struct ZvodkaEntry: Equatable, Identifiable {
        let url: URL
        var run: ZvodkaRun
        var id: String { url.lastPathComponent }
    }
    /// `.lebase/zvodka/*.json`, новіші першими.
    @Published private(set) var zvodkaRuns: [ZvodkaEntry] = []
    /// Відкритий екран збору (поверх розділу); nil — закрито.
    @Published var zvodkaShown: String?
    /// Сповіщення після збору: лише питання до мене / після кожного / ніколи.
    @Published var zvodkaNotify: String = UserDefaults.standard.string(forKey: "zvodkaNotify") ?? "questions" {
        didSet { defaults.set(zvodkaNotify, forKey: "zvodkaNotify") }
    }

    var latestZvodka: ZvodkaEntry? { zvodkaRuns.first }

    // MARK: - Inbox: розбір

    /// Екран розбору Inbox поверх розділу.
    @Published var inboxShown = false
    /// Розібрано за цей захід (для «розібрано 2 з 8»): що зроблено з кожним записом.
    @Published private(set) var triagedLog: [(title: String, outcome: String)] = []
    /// «Відкласти до завтра»: ім'я файлу → коли знову показати (локально, у базу не пишемо).
    private var snoozed: [String: Date] {
        get { (defaults.dictionary(forKey: "inboxSnoozed") as? [String: Date]) ?? [:] }
        set { defaults.set(newValue, forKey: "inboxSnoozed") }
    }

    /// Inbox без відкладених до завтра.
    var inboxVisible: [InboxItem] {
        let now = Date(), s = snoozed
        return inbox.filter { (s[$0.url.lastPathComponent] ?? .distantPast) <= now }
    }

    func showInbox() {
        triagedLog = []
        inboxShown = true
        MainWindowController.shared.show()
    }

    /// Текст запису з лінками вкладень від кореня бази (MAIN-41a): у файлі вони від inbox/ (`../attachments/…`),
    /// а розбір кладе їх у tasks.md, агенту (cwd — корінь) чи в README проєкту (`appendNote` переписує ще раз).
    func inboxText(_ item: InboxItem) -> String {
        Attachments.rebase(Inbox.body((try? String(contentsOf: item.url, encoding: .utf8)) ?? item.title), from: "inbox", to: "")
    }

    enum TriageAction { case task(ProjectCode), note(ProjectCode), agent, snooze, delete }

    /// Один запис Inbox: хвіст у сферу / нотатка в проєкт / агенту / відкласти / видалити. Файл зникає з inbox/, коміт пакетом.
    func triage(_ item: InboxItem, _ action: TriageAction) {
        let text = inboxText(item)
        let short = text.split(separator: "\n").first.map(String.init) ?? item.title
        switch action {
        case .task(let p):
            // MAIN-40: схожа відкрита задача — додаємо, але в тості «Коментарем туди» (як у полі «Нова задача»).
            let similar = tasks.flatMap { SimilarTask.find(text, in: $0) }
            var ins: TasksEditor.Insertion?
            mutateTasks({ doc in
                let r = TasksEditor.insert(text, to: .project(p, notMine: false), source: "inbox", in: doc)
                ins = r.insertion
                return r.lines
            }) { [weak self] in
                self?.finishTriage(item, short, "хвіст · \(self?.sphereTitle(p) ?? p.displayName)")
                if let s = similar, let i = ins {
                    self?.offerSimilarMerge(i, text: text, similar: s, sphere: self?.sphereTitle(p) ?? p.displayName,
                                            origin: "з inbox \(DateFormats.ddMM.string(from: Date()))")
                }
            }
        case .note(let p):
            let readme = lebase.root.appendingPathComponent("projects/\(p.code)/README.md")
            do {
                let old = try? String(contentsOf: readme, encoding: .utf8)
                try FileManager.default.createDirectory(at: readme.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Inbox.appendNote(Attachments.rebase(text, from: "", to: "projects/\(p.code)"), project: p, readme: old)
                    .write(to: readme, atomically: true, encoding: .utf8)
                finishTriage(item, short, "нотатка · \(sphereTitle(p))")
            } catch { self.error = .io(error.localizedDescription) }
        case .agent:
            agent.enqueue(.task(text: text, project: item.project?.code), from: .inbox)
            finishTriage(item, short, "агенту")
        case .snooze:
            var s = snoozed
            s[item.url.lastPathComponent] = Calendar.current.startOfDay(for: Date().addingTimeInterval(86_400))
            snoozed = s
            triagedLog.append((short, "до завтра"))
            objectWillChange.send()
        case .delete:
            // MAIN-07b: без підтвердження, тост «Видалено «…» · Скасувати ⌘Z» повертає файл.
            let data = try? Data(contentsOf: item.url)
            let attrs = try? FileManager.default.attributesOfItem(atPath: item.url.path)
            finishTriage(item, short, "видалено")
            if let data {
                showToast("Видалено «\(short.count > 40 ? String(short.prefix(40)) + "…" : short)»",
                          action: ToastAction(title: "Скасувати") { [weak self] in
                    self?.undoInboxDelete(item, data: data, modified: attrs?[.modificationDate] as? Date)
                })
            }
        }
    }

    /// Повернути видалений запис Inbox: файл на місце (з тим самим mtime — порядок у списку), рядок «розібрано» прибрати.
    private func undoInboxDelete(_ item: InboxItem, data: Data, modified: Date?) {
        do {
            try data.write(to: item.url, options: .atomic)
            if let modified { try? FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: item.url.path) }
            if let i = triagedLog.lastIndex(where: { $0.outcome == "видалено" }) { triagedLog.remove(at: i) }
            pending.triaged = max(0, pending.triaged - 1)
            reload()
        } catch { self.error = .io(error.localizedDescription) }
    }

    private func finishTriage(_ item: InboxItem, _ title: String, _ outcome: String) {
        try? FileManager.default.removeItem(at: item.url)
        triagedLog.append((title, outcome))
        pending.triaged += 1
        reload()
        scheduleCommit()
    }

    func showZvodka(_ id: String? = nil) {
        zvodkaShown = id ?? latestZvodka?.id ?? ""
        MainWindowController.shared.show()
    }

    /// Прийняти знахідку: правка tasks.md (якщо про неї) або нотатка в inbox/, статус — у файл збору. `title` — змінений текст.
    func acceptFinding(_ f: ZvodkaFinding, in entryId: String, title: String? = nil) {
        // Змінений текст — у знахідку з `edited: true` (якість збору, SET-04a).
        let f = f.accepting(text: title)
        let changed = f.edited == true ? f : nil
        switch f.destination(tailsOff: tailsOff) {
        case .inbox where f.kind == .inbox || f.kind == .note:
            do {
                _ = try Inbox.write(note: [f.title, f.quote.map { "«\($0)»" }, f.source].compactMap { $0 }.joined(separator: "\n\n"),
                                    project: f.project.map(ProjectCode.init) ?? defaultProject, lebase: lebase.root, fromZvodka: true)
                pending.notes += 1
                setFindingStatus(f.id, in: entryId, .accepted, finding: changed)
            } catch { self.error = .io(error.localizedDescription) }
        case .question:
            setFindingStatus(f.id, in: entryId, .accepted)
        case .inbox:
            // SET-09: Хвости вимкнено — задача, коментар до хвоста чи «схоже, зроблено» — нотаткою в Inbox.
            do {
                _ = try Inbox.write(note: f.inboxNoteWhenTailsOff, project: f.project.map(ProjectCode.init) ?? defaultProject, lebase: lebase.root, fromZvodka: true)
                pending.notes += 1
                setFindingStatus(f.id, in: entryId, .accepted, finding: changed)
            } catch { self.error = .io(error.localizedDescription) }
        case .tasks:
            let finding = f
            if agent.isRunning { queuedFindings.insert(f.id) }
            mutateTasks({ doc in try finding.apply(to: doc) ?? doc.lines }, deferredToast: "Агент працює — застосую, коли закінчить") { [weak self] in
                guard let self else { return }
                self.queuedFindings.remove(finding.id)
                switch finding.kind {
                case .close: self.pending.closed += 1
                case .task: self.pending.added += 1
                default: break
                }
                self.setFindingStatus(finding.id, in: entryId, .accepted, finding: changed)
            }
        }
    }

    func rejectFinding(_ f: ZvodkaFinding, in entryId: String) {
        setFindingStatus(f.id, in: entryId, .rejected)
    }

    /// MAIN-10c «Не моє»: відхилити і запропонувати правило «таке не брати» (як перенос у сферу — MAIN-10b).
    func notMineFinding(_ f: ZvodkaFinding, in entryId: String) {
        setFindingStatus(f.id, in: entryId, .rejected)
        let text = "«\(f.title.prefix(40))» — не моє"
        guard config.zvodka?.learn ?? true else { showToast(text); return }
        let key = "notmine:" + (f.ruleSource ?? f.title)
        guard !tails.ruleAsked.contains(key) else { showToast(text); return }
        showToast(text, action: ToastAction(title: "Запамʼятати: таке не брати", shortcut: nil) { [weak self] in
            guard let self else { return }
            self.tails.ruleAsked.insert(key)
            do {
                try ZvodkaRuns.appendRule(ZvodkaRuns.notMineRule(title: f.title, source: f.ruleSource, origin: ZvodkaRule.fromToast), lebase: self.lebase.root)
                self.pending.zvodka += 1
                self.scheduleCommit()
                self.showToast("Запамʼятав: таке не брати", extra: ToastExtra(done: true))
            } catch { self.error = .io(error.localizedDescription) }
        }, extra: ToastExtra(pillAction: true))
    }

    /// «Прийняти все запропоноване» — крім питань: на них треба відповісти самому.
    func acceptAllFindings(in entryId: String) {
        guard let e = zvodkaRuns.first(where: { $0.id == entryId }) else { return }
        // Продовжена (MAIN-10e) закривається разом зі своїм продовженням — окремо не приймаємо.
        let superseded = zvodkaSuperseded
        for f in e.run.findings where f.status == .proposed && f.kind != .question && superseded[f.id] == nil { acceptFinding(f, in: entryId) }
    }

    // MARK: MAIN-10d / MAIN-10e

    /// Нерозібрані знахідки, вже продовжені новішим збором: id → id продовження (`ZvodkaContinuations`).
    var zvodkaSuperseded: [String: String] { ZvodkaContinuations.superseded(zvodkaRuns.map(\.run)) }

    /// Нерозібране в прогоні без продовжених (лічильники «нерозібрано», смуга на «Сьогодні»).
    /// Нерозібране з прогонів за кілька днів (`ZvodkaPending`) — смуга на «Сьогодні», щоб порожній новий збір не ховав старі знахідки.
    var zvodkaPending: [ZvodkaPending.Item] {
        ZvodkaPending.collect(zvodkaRuns.map { (id: $0.id, run: $0.run) }, superseded: zvodkaSuperseded)
    }

    func openFindings(_ e: ZvodkaEntry) -> [ZvodkaFinding] {
        let s = zvodkaSuperseded
        return e.run.open.filter { s[$0.id] == nil }
    }

    /// Знахідка за id у будь-якому прогоні — з прогоном (для «продовжує знахідку з 13:30»).
    func zvodkaLocate(_ id: String) -> (entry: ZvodkaEntry, finding: ZvodkaFinding)? {
        for e in zvodkaRuns { if let f = e.run.findings.first(where: { $0.id == id }) { return (e, f) } }
        return nil
    }

    /// MAIN-10d: відкритий хвіст, на який схожа нова задача зі Збору.
    func similarTail(_ f: ZvodkaFinding) -> TaskItem? { tasks.flatMap { f.similarTail(in: $0) } }

    /// MAIN-10d «Дописати туди»: коментар у схожий хвіст замість нового рядка; тост зі «Скасувати» (⌘Z).
    func mergeFinding(_ f: ZvodkaFinding, in entryId: String, into tail: TaskItem) {
        let merged = f.mergingInto(tail)
        if agent.isRunning { queuedFindings.insert(f.id) }
        mutateTasks({ doc in try merged.apply(to: doc) ?? doc.lines }, deferredToast: "Агент працює — застосую, коли закінчить") { [weak self] in
            guard let self else { return }
            self.queuedFindings.remove(f.id)
            self.setFindingStatus(f.id, in: entryId, .accepted, finding: merged)
            // MAIN-10d: «✓ дописано · Скасувати» у самому рядку — 10 с.
            self.recentlyMerged.insert(f.id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.recentlyMerged.remove(f.id) }
        }
    }

    /// MAIN-10d «Оновити дедлайн?»: хвіст, у який дописали знахідку, і дата з неї — якщо в хвості дедлайну ще немає.
    func deadlineProposal(_ f: ZvodkaFinding) -> (tail: TaskItem, date: Date)? {
        guard f.isMerged, let s = f.similar, let tail = tasks?.openItems.first(where: { $0.text == s }),
              let d = f.deadlineUpdate(for: tail) else { return nil }
        return (tail, d)
    }

    func applyDeadline(_ date: Date, to tail: TaskItem) {
        mutateTasks({ doc in try TasksEditor.setDeadline(date, on: tail, in: doc) ?? doc.lines }) { [weak self] in
            self?.showToast("Дедлайн хвоста — до \(DateFormats.ddMM.string(from: date))")
        }
    }

    /// Знахідки, щойно дописані в хвіст: поки тут — у рядку «Скасувати» (MAIN-10d).
    @Published var recentlyMerged: Set<String> = []

    func undoMerge(_ merged: ZvodkaFinding, in entryId: String) {
        guard let c = merged.comment else { return }
        recentlyMerged.remove(merged.id)
        mutateTasks({ doc in TasksEditor.uncomment(c, in: doc) ?? doc.lines }) { [weak self] in
            self?.setFindingStatus(merged.id, in: entryId, .proposed, finding: merged.unmerged())
        }
    }

    /// Питання зі збору → агенту як задача (з цитатою і джерелом).
    func giveFindingToAgent(_ f: ZvodkaFinding, in entryId: String) {
        let text = [f.title, f.quote.map { "Цитата: «\($0)»" }, f.source.map { "Джерело: \($0)" }].compactMap { $0 }.joined(separator: "\n")
        agent.enqueue(.task(text: text, project: f.project), from: .zvodka)
        setFindingStatus(f.id, in: entryId, .accepted)
        showToast(agent.isRunning ? "Агенту — у черзі" : "Віддано агенту")
    }

    /// «Відповісти…» на питання зі збору: моя відповідь — агенту, щоб відповів у джерелі (за «Дії назовні»: чернетка / з підтвердженням / сам).
    func answerFinding(_ f: ZvodkaFinding, in entryId: String, answer: String) {
        let a = answer.trimmed
        guard !a.isEmpty else { return }
        let text = ZvodkaAnswer.prompt(source: f.source, question: f.quote ?? f.title, answer: a, sends: agent.external.answerSends)
        agent.enqueue(.task(text: text, project: f.project), from: .zvodka)
        setFindingStatus(f.id, in: entryId, .accepted)
        showToast(ZvodkaAnswer.toast(sends: agent.external.answerSends, queued: agent.isRunning))
    }

    /// Правка словами з екрана збору: правило — у rules.md (його читає скіл), інакше — агенту в розмову «Збір».
    func zvodkaFeedback(_ text: String, remember: Bool) {
        let t = text.trimmed
        guard !t.isEmpty else { return }
        if remember {
            do {
                try ZvodkaRuns.appendRule(t, lebase: lebase.root)
                pending.zvodka += 1
                scheduleCommit()
                showToast("Правило збору збережено")
            } catch { self.error = .io(error.localizedDescription) }
        } else if let last = agent.history.first(where: { $0.kind.isZvodka && $0.sessionId != nil }) {
            agent.reply(t, to: last)
            showToast("Агенту — у розмову «Збір»")
        } else {
            runCustom(t, from: .zvodka)
        }
    }

    /// `finding` — знахідка зі зміненим текстом (`edited`): пишеться у файл збору замість старої.
    /// MAIN-10a: інша сфера для знахідки до прийняття — знахідка переходить у групу сфери, у файл збору пишеться `project`.
    /// «Вчитись з моїх правок» (`zvodka.learn`) — тост пропонує запамʼятати: нове з цього джерела класти в цю сферу.
    func setFindingSphere(_ f: ZvodkaFinding, in entryId: String, to p: ProjectCode) {
        guard f.canMoveSphere, f.project.map({ ProjectCode($0).normalized }) != p.normalized else { return }
        var g = f
        g.project = p.code
        setFindingStatus(f.id, in: entryId, f.status, finding: g)
        let to = sphereTitle(p)
        let rules = ZvodkaRuns.rules(lebase: lebase.root)
        // MAIN-10b: ««назва» → **Сфера**» + «Скасувати» (знахідка повертається в стару сферу), тост 6 с.
        let undo = ToastAction(title: "Скасувати", shortcut: nil) { [weak self] in self?.undoFindingSphere(f, in: entryId) }
        let text = "«\(f.title.prefix(40))» →"
        if config.zvodka?.learn ?? true, let src = f.ruleSource, !tails.ruleAsked.contains(src),
           !ZvodkaRuns.hasSphereRule(source: src, in: rules) {
            // У кнопці — саме те джерело, що піде в правило, а не лише назва знахідки.
            showToast(text, action: ToastAction(title: ZvodkaRuns.ruleRememberTitle(source: src), shortcut: nil) { [weak self] in
                guard let self else { return }
                self.tails.ruleAsked.insert(src)
                do {
                    try ZvodkaRuns.appendRule(ZvodkaRuns.sphereRule(source: src, sphereTitle: to, code: p.code, origin: ZvodkaRule.fromToast),
                                              lebase: self.lebase.root)
                    self.pending.zvodka += 1
                    self.scheduleCommit()
                    // «✓ Запамʼятав: з «…» → Сфера» + «Правила» → Налаштування → Збір, рядок правила підсвічено (SET-04c).
                    self.showToast(ZvodkaRuns.ruleRememberedText(source: src, sphereTitle: to),
                                   action: ToastAction(title: "Правила", shortcut: nil) { [weak self] in self?.openRule(source: src) },
                                   extra: ToastExtra(done: true))
                } catch { self.error = .io(error.localizedDescription) }
            }, extra: ToastExtra(bold: to, pillAction: true, secondary: undo))
        } else {
            showToast(text, extra: ToastExtra(bold: to, secondary: undo))
        }
    }

    /// MAIN-10b «Скасувати»: знахідка — у стару сферу, якщо її ще не прийняли.
    private func undoFindingSphere(_ original: ZvodkaFinding, in entryId: String) {
        guard let run = zvodkaRuns.first(where: { $0.id == entryId }),
              var cur = run.run.findings.first(where: { $0.id == original.id }), cur.canMoveSphere else { return }
        cur.project = original.project
        setFindingStatus(cur.id, in: entryId, cur.status, finding: cur)
    }

    private func setFindingStatus(_ id: String, in entryId: String, _ status: ZvodkaFinding.Status, finding: ZvodkaFinding? = nil) {
        guard let i = zvodkaRuns.firstIndex(where: { $0.id == entryId }),
              let j = zvodkaRuns[i].run.findings.firstIndex(where: { $0.id == id }) else { return }
        if let finding { zvodkaRuns[i].run.findings[j] = finding }
        zvodkaRuns[i].run.findings[j].status = status
        // Продовження (скіл v9, `continues`): рішення по ньому закриває старі знахідки ланцюжка тим самим статусом.
        let chain = ZvodkaContinuations.decide(zvodkaRuns[i].run.findings[j], in: zvodkaRuns.map(\.run))
        for ref in chain {
            guard let k = zvodkaRuns[ref.run].run.findings.firstIndex(where: { $0.id == ref.finding }) else { continue }
            zvodkaRuns[ref.run].run.findings[k] = ZvodkaContinuations.closing(zvodkaRuns[ref.run].run.findings[k], as: status, into: id)
            try? ZvodkaRuns.save(zvodkaRuns[ref.run].run, to: zvodkaRuns[ref.run].url)
        }
        do {
            try ZvodkaRuns.save(zvodkaRuns[i].run, to: zvodkaRuns[i].url)
            pending.zvodka += 1
            scheduleCommit()
        } catch { self.error = .io(error.localizedDescription) }
    }

    /// Джерела, які прочитав би Збір: MCP-сервери (як «Звідки» в SET-04; nil — список ще не питали в Claude Code)
    /// і увімкнені папки `folder:<шлях>`.
    var zvodkaSources: (mcp: [String]?, folders: [String]) {
        // Скрипт-джерела (`module:<id>`) для «чи є нове» — як папки: файли, які скрипт змінив після минулого прогону.
        let folders = config.sources.filter { $0.enabled && $0.name.hasPrefix("folder:") }.map(\.name)
            + SourcesBoard.scriptFolders(bindings: config.sources)
        let mcp = mcpServers.map { list in
            McpServer.deduped(list.filter { $0.status != .notConfigured && $0.status != .subscriptionOnly })
                .filter { srv in SourcesSettings.collects(srv, config.sources.first { $0.name == srv.name }) }.map(\.name)
        }
        return (mcp, folders)
    }

    /// Джерела одним списком (MAIN-10 «з N джерел», OUT-10 «Збір N/M»): MCP як «Звідки» в SET-04 — поки Claude Code
    /// не спитали, з `config.sources` — і папки.
    var zvodkaSourceNames: [String] {
        let s = zvodkaSources
        return (s.mcp ?? config.sources.filter { $0.enabled && !$0.name.hasPrefix("folder:") && !$0.name.hasPrefix("module:") }.map(\.name))
            + config.sources.filter { $0.enabled && ($0.name.hasPrefix("folder:") || $0.name.hasPrefix("module:")) }.map(\.name)
    }

    /// «Чи є нове» перед Збором (zvodka.md, крок 1): true лише коли без агента точно видно, що нового немає.
    func zvodkaNothingNew() -> Bool {
        let s = zvodkaSources
        return ZvodkaPrecheck.verdict(lebase: lebase.root, mcp: s.mcp, folders: s.folders,
                                      since: ZvodkaPrecheck.since(lebase: lebase.root)) == .nothingNew
    }

    /// Після збору: одне сповіщення за налаштуванням (лише питання / кожного разу / ніколи).
    fileprivate func notifyZvodka(commit: String? = nil) {
        // ONB-08a (3): перший збір після онбордингу — один тост на «Сьогодні».
        if defaults.bool(forKey: "onboardingZvodkaToast"), let e = latestZvodka {
            defaults.removeObject(forKey: "onboardingZvodkaToast")
            let n = e.run.findings.count
            showToast("Зібрав за твоїм планом: \(n) \(Plural.uk(n, "знахідка", "знахідки", "знахідок")) · щось не те — поправ прямо тут, я запамʼятаю",
                      action: ToastAction(title: "Відкрити Збір", shortcut: nil) { [weak self] in self?.showZvodka() })
        }
        guard let e = latestZvodka, zvodkaNotify != "never" else { return }
        let q = e.run.questions
        if zvodkaNotify == "questions", q == 0 { return }
        let title = q > 0 ? "Збір: \(q) \(Plural.uk(q, "питання", "питання", "питань")) до тебе" : "Збір готовий"
        // OUT-03: «Відкрити / Відкотити» — відкат лише коли збір закомітив.
        Notifier.shared.notify(title: title, body: "Знайшла \(e.run.summary)" + (commit != nil ? " Синхронізовано." : ""),
                               category: NoticeCategory.forZvodka(committed: commit), commit: commit)
    }
    /// ⌘K «Нова розмова»: вкладка «Агент» ловить і відкриває порожню розмову.
    @Published var newConversationTick = 0
    /// Відкрити у вкладці «Агент» розмову з цим ходом (рядок «готово» на «Сьогодні»); вкладка забирає і скидає.
    @Published var agentOpenRunId: String?
    /// MAIN-01c: клік по «готово» — розмова в «Агенті», і рядок зникає (переглянуто).
    func openAgentRun(_ id: String) { markDoneSeen(id); agentOpenRunId = id; tab = .agent }

    /// Переглянуті / прибрані «×» рядки «готово» на «Сьогодні» (MAIN-01c) — лише цей Mac.
    @Published private(set) var todayDoneSeen: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "todayDoneSeen") ?? [])
    func markDoneSeen(_ id: String) {
        var s = TodayAgent.pruneSeen(todayDoneSeen, records: agent.history)
        s.insert(id)
        todayDoneSeen = s
        UserDefaults.standard.set(Array(s), forKey: "todayDoneSeen")
    }
    let palette = PaletteState()

    func start() {
        prepareAppProfile()
        runHealthCheck()
        refreshMcp()   // конектори за задачею рахуються від цього списку
        network.onChange = { [weak self] online in
            if online { Updater.shared.networkBack() }   // MAIN-11c: критичне не завантажилось — ще раз
            guard let self else { return }
            let queued = self.agent.queue.count
            self.agent.isOnline = online
            guard online else { return }
            // Повернення: черга пішла (pump), локальні коміти — одним push, пропущений збір — раз.
            let hadZvodka = self.zvodkaActive
            self.catchUpZvodka()
            self.pushIfAhead()
            let r = Reconnect(offlineFor: self.network.lastOutage, queued: queued, zvodkaStarted: !hadZvodka && self.zvodkaActive)
            // Одне сповіщення про повернення — лише якщо офлайн тривав і щось чекало в черзі.
            if let n = r.notification { Notifier.shared.notify(title: "Мережа повернулась", body: n) }
        }
        network.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &bag)
        network.start()
        agent.restoreQueue(pumpAfter: 2)   // черга з .lebase/queue.json; запуск — коли NetworkMonitor скаже про мережу
        // Базу на старті читаємо у фоні (21.11): синк і оновлення модулів — уже з прочитаними модулями й конфігом.
        reloadInBackground { [weak self] in
            self?.startModuleSync()
            self?.upgradeBuiltinModules()
            // Вікно — заготовкою, коли база вже прочитана (розкладка з даними, а не з порожнім станом).
            DispatchQueue.main.async { MainActor.assumeIsolated { MainWindowController.shared.prewarm() } }
        }
        startWatcher()
        Notifier.shared.setup()
        Notifier.shared.onOpen = { [weak self] in
            self?.tab = .agent
            MainWindowController.shared.show()
        }
        Notifier.shared.onOpenThread = { [weak self] id in self?.openThread(id: id) }
    }

    /// База — пісочниця (`scripts/make-sandbox.py` кладе маркер `.sandbox`): у шапці чип «пісочниця».
    var isSandbox: Bool { FileManager.default.fileExists(atPath: lebase.root.appendingPathComponent(".sandbox").path) }

    /// `persist: false` — пісочниця (`--lebase`): шлях лише на цей запуск, у спільні налаштування не пишеться.
    // MARK: Перший день і тиждень (first-run.md)

    /// `.lebase/local.json` → `firstRun`; читається раз на базу, пишеться при кожній зміні.
    @Published private(set) var firstRun = FirstRunState()
    private var firstRunBase: URL?

    /// ONB-06g: імпорт з Налаштування → База або з пункту першого тижня — агент переносить у фоні; нагадування цього виду знімається.
    func startImport(_ kind: ImportKind, path: URL, from origin: AgentJobOrigin) {
        let prompt = AppPrompts.importExport(path: path.path)
        runCustom(prompt, from: origin)
        // MAIN-01g: стан імпорту для рядка на «Сьогодні» — «Переношу…», «перенесено», «не вдалося» (лише поки аппка працює).
        importJobs[kind.rawValue] = ImportJob(job: .custom(prompt: prompt.trimmed), startedAt: Date())
        updateFirstRun { $0.week.importReminders.removeAll { $0 == kind.rawValue } }
        showToast("Імпорт \(kind.chipTitle(path: path.path)) — переносить агент у фоні")
    }

    struct ImportJob: Equatable { var job: AgentJobKind; var startedAt: Date; var hidden = false }
    /// MAIN-01g: імпорти цього запуску аппки (вид → хід агента).
    @Published var importJobs: [String: ImportJob] = [:]

    enum ImportJobState: Equatable { case running, done(Date), failed }

    func importState(_ kind: String) -> ImportJobState? {
        guard let j = importJobs[kind], !j.hidden else { return nil }
        if agent.queue.contains(j.job) || agent.runs.contains(where: { $0.record.kind == j.job }) { return .running }
        guard let r = agent.history.first(where: { $0.kind == j.job && $0.startedAt >= j.startedAt.addingTimeInterval(-5) }) else { return .running }
        if r.status == .success || r.status == .question {
            let at = r.endedAt ?? Date()
            return Date().timeIntervalSince(at) < 86400 ? .done(at) : nil   // «зникне за день»
        }
        return .failed
    }

    /// MAIN-01g: сповіщення «Архів … уже мав прийти» — один раз на 3-й день (перевірка при перечитуванні бази).
    func checkImportNotify() {
        guard FirstRun.importNotifyDue(firstRun) else { return }
        let kinds = firstRun.week.importReminders.compactMap(ImportKind.init(rawValue:))
        guard !kinds.isEmpty else { return }
        let n = FirstRun.importNotice(kinds)
        Notifier.shared.notifyImport(title: n.title, body: n.body)
        updateFirstRun { $0.week.importNotifiedAt = Date() }
    }

    /// «Вибрати архів…» зі сповіщення: один сервіс — одразу вибір файла; кілька — «Сьогодні» з меню сервісів у рядку.
    func pickImportFromReminder() {
        tab = .today
        MainWindowController.shared.show()
        let kinds = firstRun.week.importReminders.compactMap(ImportKind.init(rawValue:))
        guard kinds.count == 1, let k = kinds.first else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, let u = ImportPicker.choose(k) else { return }
            self.startImport(k, path: u, from: .notification)
        }
    }

    func updateFirstRun(_ change: (inout FirstRunState) -> Void) {
        var s = firstRun
        change(&s)
        guard s != firstRun else { return }
        firstRun = s
        FirstRun.save(s, lebase: lebase.root)
    }

    /// Пункт чекліста першого тижня (MAIN-01e) — закривається сам за подією.
    func markFirstRun(_ step: FirstRun.Step) {
        guard !firstRun.week.done.contains(step.rawValue) else { return }
        updateFirstRun { $0.week.done.append(step.rawValue) }
    }

    /// MAIN-01f: «Зараз» на «Сьогодні» — ті самі 3–5, що секція «Зараз» у Хвостах (видимі сфери, без «AI агенту» і «не моє»).
    var nowPicks: [TailsNow.Pick] {
        guard let pr = priority, let doc = tasks else { return [] }
        let items = doc.sections.filter { $0.kind != .closed && $0.kind != .ai && !$0.kind.isNotMine && sectionVisible($0) }.flatMap(\.items)
        let now = Date()
        return pr.now(for: items.filter { i in (projectFilter.map { i.project == ($0 == Self.noProject ? nil : $0) } ?? true) && !WeeklyReview.isSnoozed(i, state: reviewState, now: now) })
    }

    /// MAIN-02h «✦ Можу»: дія агента в треді хвоста тією ж сесією.
    func assist(_ a: TailsAssist, item: TaskItem) {
        sendToThread(a.prompt, item: item)
        openThread(for: item)
    }

    /// MAIN-10c «✦ чому»: auto — під першими ~10 знахідками, always / never — Налаштування → Збір.
    @Published var zvodkaWhyMode: String = UserDefaults.standard.string(forKey: "zvodkaWhy") ?? "auto" {
        didSet { defaults.set(zvodkaWhyMode, forKey: "zvodkaWhy") }
    }
    private var whyCounted: Set<String> = []

    /// Показати «чому» для знахідки; у режимі auto рахує перші покази (раз на знахідку).
    func showsWhy(_ findingId: String) -> Bool {
        if whyCounted.contains(findingId) { return zvodkaWhyMode != "never" }
        guard FirstZbir.showsWhy(mode: zvodkaWhyMode, shown: firstRun.whyShown) else { return false }
        whyCounted.insert(findingId)
        if zvodkaWhyMode == "auto" {
            DispatchQueue.main.async { self.updateFirstRun { $0.whyShown += 1 } }
        }
        return true
    }

    /// MAIN-01d: «Сьогодні» в режимі першого дня.
    /// Незавершений прогін (скіл ще пише `partial`) — ще не «був збір» (MAIN-10c: перший день не зникає посеред прогону).
    var isFirstDay: Bool { FirstRun.isFirstDay(firstRun, zvodkaRuns: zvodkaRuns.filter { !$0.run.isPartial }.count) }

    private func loadFirstRun() {
        let root = lebase.root
        if firstRunBase != root {
            firstRunBase = root
            prepState = TailsPrep.load(lebase: root)
            reviewState = WeeklyReview.load(lebase: root)
            if let s = FirstRun.load(lebase: root) { firstRun = s }
            else {
                firstRun = FirstRun.initial(hasHistory: FirstRun.hasHistory(lebase: root))
                FirstRun.save(firstRun, lebase: root)
            }
        }
        if firstRun.firstZbirAt == nil, !zvodkaRuns.isEmpty {
            updateFirstRun { $0.firstZbirAt = Date() }
            markFirstRun(.zbir)
        }
    }

    // MARK: Модулі з коробки (MOD-30–32)

    /// Модулі з коробки, яких людина не змінювала, — до версії аппки (`BuiltinModule.upgradeIfPristine`), одним комітом.
    func upgradeBuiltinModules() {
        var done: [String] = []
        for b in BuiltinModules.all {
            if let old = try? b.upgradeIfPristine(lebase: lebase.root) { done.append("\(b.name) v\(old)→v\(b.version)") }
        }
        guard !done.isEmpty else { return }
        pending.modules += 1
        reload()
        scheduleCommit()
        NSLog("Lebase: модулі з коробки оновлено — %@", done.joined(separator: ", "))
    }

    /// MOD-31 / MOD-32 (20.11): нагадування без відкритого вікна — сповіщення і «біля камери». Раз на зустріч / тиждень
    /// (UserDefaults `builtinRemindTold`, `builtinWeekTold`); лише увімкнені модулі.
    func tickBuiltinReminders(now: Date = Date()) {
        let d = UserDefaults.standard
        if let m = enabledModules.first(where: { $0.id == "meetings-prep" }) {
            var told = Set(d.stringArray(forKey: "builtinRemindTold") ?? [])
            if let r = BuiltinReminders.meeting(now: now, calendar: calendar, settings: ModuleAPI.settings(m, lebase: lebase.root), told: told) {
                told.insert(r.key)
                d.set(Array(told.sorted().suffix(60)), forKey: "builtinRemindTold")
                Notifier.shared.notify(title: ModuleNotice.title(module: m.name, title: r.notifyTitle), body: BuiltinReminders.Meeting.body, module: m.id)
                NotchIndicator.shared.remind(module: m.id, text: "за \(r.minutes) хв · \(r.title)")
            }
        }
        if let m = enabledModules.first(where: { $0.id == "week" }) {
            let root = lebase.root
            if let key = BuiltinReminders.week(now: now, settings: ModuleAPI.settings(m, lebase: root), last: d.string(forKey: "builtinWeekTold"),
                                               draftExists: { FileManager.default.fileExists(atPath: root.appendingPathComponent("week/\($0).md").path) }) {
                d.set(key, forKey: "builtinWeekTold")
                Notifier.shared.notify(title: ModuleNotice.title(module: m.name, title: BuiltinReminders.weekTitle), body: BuiltinReminders.weekBody, module: m.id)
            }
        }
    }

    /// Поставити готовий модуль без агента: файли в `.lebase/modules/<id>/`, далі — звичайна картка «Увімкнути».
    func installBuiltinModule(_ id: String, quiet: Bool = false) {
        guard let b = BuiltinModules.of(id) else { return }
        do {
            try b.install(lebase: lebase.root)
            pending.modules += 1
            reload()
            scheduleCommit()
            if !quiet { showToast("Модуль «\(b.name)» встановлено — увімкни його на «Сьогодні»") }
        } catch { self.error = .io(error.localizedDescription) }
    }

    // MARK: Календар macOS (SET-03p / SET-03q)

    /// `calendar.json` від Збору — запасний, коли Календар macOS вимкнено чи не дозволено.
    private var calendarFromFile: CalendarFile?
    /// Подій з Календаря macOS (nil — джерело вимкнено або немає дозволу).
    @Published private(set) var macCalendarFile: CalendarFile?
    var macCalendarConfig: MacCalendar.Config { config.calendar ?? .init() }

    /// `lebase://debug/calendar?state=fake|off` — вигадані зустрічі сьогодні без доступу до Календаря (dev-збірка з
    /// новим ad-hoc підписом щоразу втрачає дозвіл TCC).
    private var calendarFake: CalendarFile?
    func debugCalendar(fake: Bool) {
        guard fake else { calendarFake = nil; refreshMacCalendar(); return }
        let today = DateFormats.isoDay.string(from: Date())
        let titles = allMeetings.first { $0.date == today }.map { [$0.title] } ?? []
        calendarFake = CalendarFile(generated_at: DateFormats.iso8601.string(from: Date()), days: [
            .init(date: today, note: nil, events: [
                .init(time: "10:30", title: titles.first ?? "Acme sync", project: nil),
                .init(time: "11:00", title: "Daily", project: nil),
                .init(time: "15:00", title: "Backlog Refinement", project: nil)])])
        refreshMacCalendar()
    }

    /// Перечитати Календар macOS і підставити на «Сьогодні» замість calendar.json.
    func refreshMacCalendar() {
        if let f = calendarFake { macCalendarFile = f; calendar = f; return }
        let store = MacCalendarStore.shared
        if store.onChange == nil { store.onChange = { [weak self] in self?.refreshMacCalendar() } }
        let cfg = macCalendarConfig
        macCalendarFile = cfg.enabled ? store.file(config: cfg) : nil
        calendar = macCalendarFile ?? calendarFromFile
    }

    /// Перед Збором: події з Календаря macOS — контекст для скіла (`.lebase/calendar-mac.json`, gitignored). Вимкнено
    /// «Брати в збір» чи немає дозволу — файл прибрати, щоб скіл ішов за своїми джерелами.
    func writeCalendarForZvodka() {
        let url = lebase.root.appendingPathComponent(MacCalendar.zvodkaPath)
        refreshMacCalendar()
        guard macCalendarConfig.enabled, macCalendarConfig.inZvodka, let f = macCalendarFile,
              let data = try? JSONEncoder().encode(f) else { try? FileManager.default.removeItem(at: url); return }
        try? data.write(to: url, options: .atomic)
    }

    /// SET-03q (4): Календар macOS у зборі, а ще й календар через Claude — запропонувати один раз не брати конектор.
    var calendarDualSource: LebaseConfig.SourceBinding? {
        guard macCalendarConfig.enabled, macCalendarConfig.inZvodka, MacCalendarStore.shared.access == .granted,
              !defaults.bool(forKey: "calendarDualAsked") else { return nil }
        return config.sources.first { $0.enabled && $0.role == "calendar" && !$0.name.hasPrefix("module:") && !$0.name.hasPrefix("folder:") }
    }

    func resolveCalendarDual(dropConnector: Bool) {
        if dropConnector, let b = calendarDualSource {
            updateConfig { c in if let i = c.sources.firstIndex(where: { $0.name == b.name }) { c.sources[i].enabled = false } }
        }
        defaults.set(true, forKey: "calendarDualAsked")
        objectWillChange.send()
    }

    func updateCalendarConfig(_ change: (inout MacCalendar.Config) -> Void) {
        var c = macCalendarConfig
        change(&c)
        updateConfig { $0.calendar = c }
        refreshMacCalendar()
    }

    // MARK: Розбір тижня (MAIN-02i (4))

    @Published var reviewSettings: WeeklyReview.Settings = {
        (UserDefaults.standard.data(forKey: "weeklyReview")).flatMap { try? JSONDecoder().decode(WeeklyReview.Settings.self, from: $0) } ?? .init()
    }() {
        didSet { if let d = try? JSONEncoder().encode(reviewSettings) { defaults.set(d, forKey: "weeklyReview") } }
    }
    @Published private(set) var reviewState = WeeklyReview.State()
    /// Задачі Jira в Done зі знімків Борди (ключ → задача) — доказ «схоже, вже зроблено»; рахується у фоні при reload.
    @Published private(set) var jiraDone: [String: JiraIssue] = [:]
    @Published private(set) var reviewEvidence: WeeklyReview.EvidenceFile?
    /// Розбір відкрито вручну («Розібрати» на «Сьогодні», ⌘K, debug) — картку видно і поза днем розбору.
    @Published var reviewOpen = false

    /// `lebase://debug/review?state=due|evidence|off`.
    func debugReview(_ state: String?) {
        switch state {
        case "off": updateReview { $0 = WeeklyReview.State() }; reviewOpen = false
        case "evidence": reviewEvidenceTick(force: true)
        default: updateReview { $0.lastDone = nil; $0.laterUntil = nil }; reviewOpen = true; tab = .tails
        }
    }

    private func updateReview(_ change: (inout WeeklyReview.State) -> Void) {
        var s = reviewState
        change(&s)
        guard s != reviewState else { return }
        reviewState = s
        WeeklyReview.save(s, lebase: lebase.root)
    }

    var reviewDue: Bool { WeeklyReview.due(reviewSettings, state: reviewState, now: Date(), calendar: .local) }

    func reviewCandidates() -> (done: [WeeklyReview.Candidate], stale: [WeeklyReview.Candidate]) {
        let items = (tasks?.sections ?? []).filter(sectionVisible).flatMap(\.items)
        return WeeklyReview.build(items: items, jira: jiraDone, evidence: reviewEvidence, state: reviewState, now: Date(), calendar: .local)
    }

    func reviewLater() { updateReview { $0.laterUntil = Date().addingTimeInterval(3 * 3600) } }

    /// Дія з розбору — одразу.
    /// Закрити / Передати / Агенту — запис tasks.md, «Скасувати ⌘Z» у тості; Відкласти — локально на 2 тижні, теж зі скасуванням.
    func reviewAct(_ item: TaskItem, _ action: WeeklyReview.Action) {
        let now = Date()
        let short = "«\(item.text.prefix(48))\(item.text.count > 48 ? "…" : "")»"
        if action == .snooze {
            let key = PriorityFile.normalize(item.text)
            updateReview { $0.snoozed[key] = now.addingTimeInterval(Double(WeeklyReview.snoozeDays) * 86400) }
            showToast("\(short) — відкладено на 2 тижні", action: ToastAction(title: "Скасувати") { [weak self] in
                self?.updateReview { $0.snoozed[key] = nil }
            })
            return
        }
        var before = "", after = ""
        let done: String = switch action {
        case .close: "закрито"
        case .handOff: "у «в циклі, не моє»"
        case .agent: "в «AI агенту»"
        case .snooze: ""
        }
        mutateTasks({ doc in
            before = doc.lines.joined(separator: "\n")
            let lines = try WeeklyReview.apply([(item, action)], to: doc, now: now)
            after = lines.joined(separator: "\n")
            return lines
        }) { [weak self] in
            if action == .close { self?.pending.closed += 1 } else { self?.pending.moved += 1 }
            self?.showToast("\(short) — \(done)", action: ToastAction(title: "Скасувати") { [weak self] in
                self?.restoreTasks(before: before, after: after, toast: "Повернуто \(short)")
            })
        }
    }

    /// «Готово» — розбір цього тижня завершено, картка зникає до наступного.
    func reviewFinish() {
        updateReview { $0.lastDone = Date(); $0.laterUntil = nil }
        reviewOpen = false
    }

    /// За 2 год до розбору — агент шукає докази «вже зроблено» (`.lebase/review.json`). Лише коли підготовка увімкнена.
    private func reviewEvidenceTick(force: Bool) {
        let now = Date()
        guard force || (prepSettings.limit > 0 && WeeklyReview.evidenceDue(reviewSettings, state: reviewState, now: now, calendar: .local)) else { return }
        let stale = reviewCandidates().stale.prefix(20).map(\.item.text)
        guard !stale.isEmpty else { return }
        updateReview { $0.evidenceAskedAt = now }
        runCustom(WeeklyReview.evidencePrompt(tasks: Array(stale)), from: .prep)
    }

    // MARK: Фонова підготовка хвостів (MAIN-02h / MAIN-02i)

    @Published var prepSettings: TailsPrep.Settings = {
        (UserDefaults.standard.data(forKey: "tailsPrep")).flatMap { try? JSONDecoder().decode(TailsPrep.Settings.self, from: $0) } ?? .init()
    }() {
        didSet { if let d = try? JSONEncoder().encode(prepSettings) { defaults.set(d, forKey: "tailsPrep") } }
    }
    @Published private(set) var prepState = TailsPrep.State()
    private var prepTimer: Timer?
    /// Треди, де зараз іде хід підготовки (до відповіді) — для «готую…» і позначки «✦ підготував».
    @Published private(set) var prepPending: Set<String> = []

    private func updatePrep(_ change: (inout TailsPrep.State) -> Void) {
        var s = prepState
        change(&s)
        guard s != prepState else { return }
        prepState = s
        TailsPrep.save(s, lebase: lebase.root)
    }

    /// Підготовлено і ще не переглянуто — мітка «✦ підготував».
    func prepUnseen(_ item: TaskItem) -> Bool {
        guard let id = thread(for: item)?.id else { return false }
        return prepState.entries.contains { $0.thread == id && !$0.seen }
    }

    /// Готується саме зараз — «готую…».
    func prepRunning(_ item: TaskItem) -> Bool {
        guard let t = thread(for: item), [.running, .queued].contains(threadState(t)) else { return false }
        return prepPending.contains(t.id)
    }

    /// MAIN-02i мітки: «не чіпаю» — людина писала в тред добу; «підготую завтра» — сьогоднішні N вичерпано. nil — нічого.
    func prepNote(_ item: TaskItem) -> String? {
        guard prepSettings.limit > 0, !prepUnseen(item), !prepRunning(item) else { return nil }
        if let t = thread(for: item), let last = t.messages.last, last.author == .me, last.at > Date().addingTimeInterval(-86400) { return "не чіпаю" }
        if TailsPrep.today(prepState, now: Date(), calendar: .local).count >= prepSettings.limit { return "підготую завтра" }
        return nil
    }

    func markPrepSeen(_ threadId: String) {
        guard prepState.entries.contains(where: { $0.thread == threadId && !$0.seen }) else { return }
        updatePrep { s in for i in s.entries.indices where s.entries[i].thread == threadId { s.entries[i].seen = true } }
    }

    /// «Відкинути» в картці: не готувати цей хвіст знову, поки його рядок не зміниться.
    func dismissPrep(threadId: String) {
        markPrepSeen(threadId)
        guard let item = tasks?.sections.flatMap(\.items).first(where: { $0.threadId == threadId }) else { return }
        updatePrep { $0.dismissed[PriorityFile.normalize(item.text)] = item.rawLine }
        showToast("Більше не готуватиму, поки хвіст не зміниться")
    }

    /// Хід підготовки в тред хвоста: без повідомлення від людини (вона його не писала), тією ж сесією.
    func prepare(_ item: TaskItem, assist a: TailsAssist) {
        var t = thread(for: item) ?? TaskThread(id: TaskThread.makeId(task: item.text), task: item.text, project: item.project?.code)
        guard threadState(t) != .running, threadState(t) != .queued else { return }
        let isNew = threads[t.id] == nil && !FileManager.default.fileExists(atPath: lebase.root.appendingPathComponent(Threads.relativePath(id: t.id)).path)
        if isNew { do { try Threads.save(t, lebase: lebase.root) } catch { return } }
        threads[t.id] = t
        if item.threadId == nil { let id = t.id; mutateTasks({ try TasksEditor.attachThread(id, to: item, in: $0) }) {} }
        let msg = TailsPrep.prompt(a)
        let prompt = t.session != nil ? msg
            : AgentJobKind.threadPrompt(task: threadTaskLine(item), project: item.project?.code, threadPath: Threads.relativePath(id: t.id), message: msg)
        updatePrep { $0.entries.append(.init(thread: t.id, task: item.text, at: Date())) }
        prepPending.insert(t.id)
        agent.enqueue(.thread(threadId: t.id, title: item.text, text: "✦ підготовка: \(a.title)", prompt: prompt, sessionId: t.session), from: .prep)
        _ = t   // тред збережено вище; відповідь допише recordAgentReply з позначкою «✦ підготував»
    }

    /// Раз на 5 хвилин: чи пора підготувати наступний хвіст. У пісочниці, з --lebase і в dev-збірці — лише `force`
    /// (`lebase://debug/prep`), щоб розробка не витрачала ліміт.
    /// MAIN-40: у день дедлайну — сповіщення (раз на день на задачу; не в пісочниці й не в dev-збірці — там лише вручну).
    func deadlineTick(force: Bool = false) {
        guard let items = tasks?.items else { return }
        let key = "deadlineNotified"
        let sent = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        let due = DeadlineNotice.due(items, sent: force ? [:] : sent)
        guard !due.isEmpty else { return }
        if !force, CommandLine.arguments.contains("--lebase") || Bundle.main.bundlePath.contains("/.build/") { return }
        let t = DeadlineNotice.text(due)
        Notifier.shared.notify(title: t.title, body: t.body, threadId: due.count == 1 ? thread(for: due[0])?.id : nil)
        UserDefaults.standard.set(DeadlineNotice.mark(due, in: sent), forKey: key)
    }

    /// Перевірка при запуску — ще й раз на добу (health-check.md): аппку місяцями не перезапускають, а вхід протухає,
    /// виходить нова версія Claude Code. Таймер — той самий 5-хвилинний, що й фонова підготовка.
    func healthDailyTick(now: Date = Date()) {
        guard !healthChecking, let d = healthCheckedAt, now.timeIntervalSince(d) > 86_400 else { return }
        runHealthCheck()
    }

    func prepTick(force: Bool = false) {
        let bundle = Bundle.main.bundlePath
        if !force, isSandbox || CommandLine.arguments.contains("--lebase") || bundle.contains("/.build/") { return }
        guard agent.isAvailable, network.isOnline, agent.limit == nil, agent.runs.isEmpty, agent.queue.isEmpty else { return }
        reviewEvidenceTick(force: false)
        guard agent.queue.isEmpty else { return }
        let now = Date()
        let apiKey = agent.useApiKey && Secrets.exists(source: "anthropic")
        if !force {
            guard TailsPrep.allowed(prepSettings, state: prepState, apiKey: apiKey, now: now,
                                    meetingStarts: TailsPrep.meetingStarts(calendar, now: now, calendar: .local), calendar: .local) else { return }
        }
        let dayAgo = now.addingTimeInterval(-86400)
        guard let next = TailsPrep.next(picks: nowPicks, state: prepState, info: { [self] item in
            let t = thread(for: item)
            let busy = t.map { [.running, .queued].contains(threadState($0)) } ?? false
            let mine = t?.messages.last.map { $0.author == .me && $0.at > dayAgo } ?? false
            return .init(busy: busy, mineRecently: mine)
        }, now: now) else { return }
        prepare(next.item, assist: next.assist)
    }

    /// `lebase://debug/prep?state=fake` — вигадана підготовка в першому хвості «Зараз» без агента (перевірка вигляду).
    func debugPrep(fake: Bool) {
        if !fake { updatePrep { $0 = TailsPrep.State() }; return }
        guard let item = nowPicks.first?.item else { showToast("Немає «Зараз» — потрібна порада агента"); return }
        var t = thread(for: item) ?? TaskThread(id: TaskThread.makeId(task: item.text), task: item.text, project: item.project?.code)
        t.messages.append(.init(author: .agent, at: Date(), meta: TailsPrep.mark + " · 1 хв 20 с",
                                text: "Що зробив і на що спирався: склав чернетку з міту 18.11 і треду в #releases.\n\n> Олено, план релізу 4.2 — у пʼятницю; блокер один — міграція звітів (WEB-2041).\n\n▸ 3 кроки · читав: міт 18.11, WEB-2041, тред у #releases"))
        try? Threads.save(t, lebase: lebase.root)
        threads[t.id] = t
        if item.threadId == nil { let id = t.id; mutateTasks({ try TasksEditor.attachThread(id, to: item, in: $0) }) {} }
        updatePrep { $0.entries.append(.init(thread: t.id, task: item.text, at: Date())) }
    }

    private func startPrepTimer() {
        guard prepTimer == nil else { return }
        prepTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.prepTick(); self?.deadlineTick(); self?.agent.recheckBlockedProfiles()
                self?.healthDailyTick()
                OnboardingController.remindIfDue()   // ONB-13
            }
        }
    }

    /// ST-01d: база в iCloud — історія змін не має лежати в ній (iCloud ламає `.git` між Mac). `.git` усередині —
    /// винести на цей Mac; вказівник з іншого Mac у нікуди — завести тут свою історію.
    private func placeHistory(_ url: URL) {
        guard BaseSync.isInICloud(url, root: BaseSync.iCloudRoot()) else { return }
        switch BaseHistory.placement(url) {
        case .inside:
            if (try? BaseHistory.externalize(url)) != nil { showToast("Історію змін винесено з iCloud на цей Mac — iCloud ламає її між Mac") }
        case .missing:
            if BaseHistory.ensureLocal(url, git: Shell.find("git") ?? "/usr/bin/git") {
                showToast("Історія змін на цьому Mac почалась заново — у кожного Mac своя")
            }
        default: break
        }
    }

    func setLebase(_ url: URL, persist: Bool = true) {
        placeHistory(url)
        refreshTimeMachine()
        lebase = Lebase(root: url)
        agent.lebase = url
        board.lebase = url
        if persist { defaults.set(url.path, forKey: "lebasePath") }
        reload()
        startWatcher()
        runHealthCheck()
    }

    private func startWatcher() {
        watcher?.stop()
        watcher = nil
        guard lebase.looksValid else { return }
        let w = LebaseWatcher(root: lebase.root)
        w.onChange = { [weak self] paths in
            // `git status` у refreshGit сам переписує .git/index — без фільтра reload → git → FSEvents → reload по колу
            // (постійні 15–20% CPU). Зміни git-стану після комітів аппка підхоплює сама (refreshGit після коміту).
            guard !LebaseWatcher.onlyNoise(paths) else { return }
            Task { @MainActor in
                guard let self else { return }
                self.reloadInBackground()
                // ST-41a: нові чи змінені налаштування Claude Code у базі — попередження одразу, без перезапуску.
                if LebaseWatcher.touchesAgentConfig(paths, root: self.lebase.root) { self.runHealthCheck() }
            }
        }
        w.start()
        watcher = w
    }

    /// Назви й аліаси сфер (`SphereAliases`) з конфігу і заголовків секцій tasks.md — до розбору tasks.md.
    /// Покоління читання: синхронний `reload()` і кожен фоновий його збільшують — запізнілий фоновий знімок
    /// (прочитаний до своєї правки аппки) не перезаписує свіжий.
    private var readGen = 0

    /// Перечитати базу зараз — після своїх правок, коли код одразу читає стан.
    func reload() {
        defer { checkImportNotify() }
        readGen += 1
        guard lebase.looksValid else { applyInvalid(); return }
        apply(BaseSnapshot.read(lebase))
    }

    /// Перечитати базу поза головним потоком (21.11): зміни ззовні (FSEvents) і старт. Файли читає `BaseSnapshot.read`
    /// у фоні, головний потік лише застосовує готове — вікно не завмирає, поки агент чи Збір пишуть у базу.
    /// `then` — після застосування (або одразу, якщо знімок застарів чи бази немає): що потребує прочитаної бази.
    func reloadInBackground(then: (() -> Void)? = nil) {
        readGen += 1
        guard lebase.looksValid else { applyInvalid(); then?(); return }
        let gen = readGen, base = lebase
        Task.detached(priority: .userInitiated) {
            let snap = BaseSnapshot.read(base)
            await MainActor.run {
                if gen == self.readGen, self.lebase == base { self.apply(snap) }
                then?()
            }
        }
    }

    private func applyInvalid() {
            loadError = "У \(lebase.root.path) немає tasks.md та index.md. Вкажи папку lebase у налаштуваннях (⌘,)."
        loadError = "У \(lebase.root.path) немає tasks.md та index.md. Вкажи папку lebase у налаштуваннях (⌘,)."
        tasks = nil; focus = []; meetings = []; inbox = []; calendar = nil; priority = nil; zvodka = nil; git = nil
    }

    /// Застосувати прочитаний знімок — лише головний потік, без читання файлів бази (крім дрібних службових).
    private func apply(_ s: BaseSnapshot) {
        loadError = s.tasksError
        if hourlyTimer == nil { startHourlyPush() }
        startPrepTimer()
        installModuleSkill()
        // Присвоювати лише змінене: кожне присвоєння @Published перемальовує вікно, а знімок здебільшого той самий.
        if inboxSuggestions != s.inboxSuggestions { inboxSuggestions = s.inboxSuggestions }
        if inboxSuggesting, !agent.isRunning, agent.queue.isEmpty { inboxSuggesting = false }
        if config != s.config { config = s.config }
        agent.tailsOff = tailsOff
        // `versioning.md` §4: база від новішої Lebase — лише читання (запис відмовляє, агент чекає); повернулась — черга далі.
        let ro = debugReadOnlyOn || LebaseFormat.isNewer(s.config.formatVersion)
        if LebaseFormat.readOnly != ro {
            LebaseFormat.readOnly = ro
            // ST-41b: після оновлення — тост; черга агента йде сама.
            if !ro { agent.pumpQueue(); if baseReadOnly { showToast("Lebase \(SplashController.currentVersion) — базу знову можна правити") } }
            runHealthCheck()
        }
        if baseReadOnly != ro { baseReadOnly = ro }
        PrivatePaths.current = config.privatePathsResolved   // до base.reload: скан бере вже нові шляхи
        BaseSnapshot.applyAliases(config: s.config, tasksText: s.tasks?.text ?? "")   // свіжий знімок — його псевдоніми
        if let t = s.tasks { tasks = t }   // завжди: дедлайни («завтра») рахуються від дати розбору
        defer { TidyRunner.shared.kick(model: self) }   // MAIN-01h: «Порядок» — після змін бази
        if focus != s.focus { focus = s.focus }
        if meetings != s.meetings { meetings = s.meetings }
        if allMeetings != s.allMeetings { allMeetings = s.allMeetings }
        artifactStale = Self.artifactStaleSince(lebase.root)
        if inbox != s.inbox { inbox = s.inbox }
        calendarFromFile = s.calendarFile
        refreshMacCalendar()
        if priority != s.priority { priority = s.priority }
        zvodka = s.zvodka
        let runs = s.zvodkaRuns.map { ZvodkaEntry(url: $0.url, run: $0.run) }
        if zvodkaRuns != runs { zvodkaRuns = runs }
        loadFirstRun()
        let root = lebase.root
        if reviewEvidence != s.reviewEvidence { reviewEvidence = s.reviewEvidence }
        Task.detached(priority: .utility) {
            let done = WeeklyReview.jiraIndex(lebase: root).filter { $0.value.isDone }
            await MainActor.run { if self.jiraDone != done { self.jiraDone = done } }
        }
        Task.detached(priority: .utility) {
            let sites = JiraSites.scan(lebase: root)
            await MainActor.run { if InlineMarks.jiraSites != sites { InlineMarks.jiraSites = sites; self.objectWillChange.send() } }
        }
        // Фокус на сфері, якої в цій базі немає (стара типова «work», інша база) — перша активна.
        if !selectableProjects.contains(focusProject.normalized), let first = selectableProjects.first { focusProject = first }
        let mods = s.modules.map { ModuleEntry(folder: $0.folder, manifest: $0.manifest, error: $0.error) }
        if modules != mods { modules = mods }
        if !scriptTasks.isEmpty { stopScriptsOfDisabledModules() }
        // SET-03h «Скрипти»: модуль з позначкою `source` — запис `module:<id>` у sources[], щоб скіл Збору його читав.
        // Бракуючі рахуються ще раз уже під час запису: кілька reload поспіль до запису дописували те саме джерело
        // (20.11: «module:rates» шість разів у config.json — Збір читав модуль шість разів). Повтори, що вже є, — прибрати.
        let scripts = modules.compactMap { $0.manifest.flatMap { ScriptSource($0) } }
        let dupes = SourcesBoard.dedupedBindings(config.sources).count != config.sources.count
        if dupes || !SourcesBoard.missingScriptBindings(bindings: config.sources, scripts: scripts).isEmpty {
            DispatchQueue.main.async {
                self.updateConfig { c in
                    c.sources = SourcesBoard.dedupedBindings(c.sources)
                    c.sources += SourcesBoard.missingScriptBindings(bindings: c.sources, scripts: scripts)
                }
            }
        }
        // Сторінки модулів у кеші: вимкнені / з іншої бази — геть, решті — «дані змінились» (`docs/specs/modules.md`).
        ModuleViewCache.shared.baseReloaded(root: lebase.root, enabled: Set(enabledModules.map(\.id)))
        if todayLayout != s.todayLayout { todayLayout = s.todayLayout }
        agent.aboutPrompt = config.about?.systemPrompt
        if threads != s.threads { threads = s.threads }
        if projectDirs != s.projectDirs { projectDirs = s.projectDirs }
        if hasJiraDump != s.hasJiraDump { hasJiraDump = s.hasJiraDump }
        migrateTabsFromDefaults()
        refreshGit()
        board.loadAll()
        base.reload(root: lebase.root)
        DockPolicy.updateBadge()
    }

    func refreshGit() {
        let repo = lebase.root
        let inCloud = BaseSync.isInICloud(repo, root: BaseSync.iCloudRoot())
        Task.detached(priority: .utility) {
            let s = try? Git.summary(repo: repo)
            let st = Git.syncState(repo: repo)
            let cloud = inCloud ? Self.scanICloud(repo) : nil
            await MainActor.run {
                self.git = s; self.sync = st; self.iCloudSync = cloud
                if inCloud { self.saveOtherMacChanges(st) }
            }
        }
    }

    // MARK: iCloud і Time Machine (ST-01d)

    @Published private(set) var iCloudSync: ICloudSync?
    @Published private(set) var timeMachine: TimeMachineStatus?
    private var otherMacWork: DispatchWorkItem?

    /// Що з iCloud: файли, що ще вивантажуються; копії «… 2.md» від конфлікту; вимкнено / мало місця.
    nonisolated static func scanICloud(_ root: URL) -> ICloudSync {
        let fm = FileManager.default
        var c = ICloudSync()
        var paths: [String] = []
        let keys: [URLResourceKey] = [.isRegularFileKey, .ubiquitousItemIsUploadingKey, .ubiquitousItemHasUnresolvedConflictsKey]
        if let e = fm.enumerator(at: root, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) {
            for case let u as URL in e {
                guard let v = try? u.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
                let rel = String(u.path.dropFirst(root.path.count + 1))
                paths.append(rel)
                if v.ubiquitousItemIsUploading == true { c.uploading += 1 }
                if v.ubiquitousItemHasUnresolvedConflicts == true { c.conflictCopies.append(rel) }
            }
        }
        c.conflictCopies = Array(Set(c.conflictCopies + ICloudSync.conflictCopies(in: paths))).sorted()
        let free = (try? BaseSync.iCloudRoot().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage
        c.freeBytes = free
        c.off = fm.ubiquityIdentityToken == nil && ProcessInfo.processInfo.environment["LEBASE_ICLOUD_ROOT"] == nil || (free ?? .max) < 100_000_000
        return c
    }

    /// iCloud приніс файли, яких немає в історії цього Mac, — зберегти їх окремою версією «зміни з іншого Mac», коли
    /// аппка й агент нічого свого не зберігають (30 с тиші). Конфліктні копії «… 2.md» теж зберігаються — щоб не загубились.
    private func saveOtherMacChanges(_ st: GitSyncState) {
        otherMacWork?.cancel()
        guard st.dirty > 0, !agent.isRunning, pendingCommitLabel == nil else { return }
        let repo = lebase.root
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.agent.isRunning, self.pendingCommitLabel == nil else { return }
            Task.detached(priority: .utility) {
                let files = ICloudSync.otherMacFiles(Git.dirtyFiles(repo: repo))
                guard !files.isEmpty, (try? Git.commit(paths: files, message: ICloudSync.otherMacMessage(files), repo: repo)) != nil else { return }
                await MainActor.run { self.refreshGit() }
            }
        }
        otherMacWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 30, execute: w)
    }

    /// «Об’єднати з агентом»: копію від iCloud злити з оригіналом, копію прибрати.
    func mergeICloudCopy(_ copy: String) {
        let original = copy.replacingOccurrences(of: #" \d+(\.[A-Za-z0-9]+)$"#, with: "$1", options: .regularExpression)
        runCustom("""
        [синк бази] iCloud створив копію «\(copy)» поруч з «\(original)» — файл змінили на двох Mac одночасно. \
        Порівняй обидва, перенеси в «\(original)» усе, що є лише в копії (нічого не губи; дублікати рядків — один раз), і видали «\(copy)». \
        У відповіді — що перенесено.
        """, from: .settings)
        showToast("Агент об’єднує «\((copy as NSString).lastPathComponent)» — відповідь у вкладці «Агент»")
    }

    func refreshTimeMachine() {
        Task.detached(priority: .utility) {
            let dest = (try? Shell.run(["/usr/bin/tmutil", "destinationinfo"])).map { $0.stdout + $0.stderr } ?? ""
            let last = (try? Shell.run(["/usr/bin/tmutil", "latestbackup"])).map { $0.stdout } ?? ""
            let tm = TimeMachineStatus.parse(destinations: dest, latestbackup: last)
            await MainActor.run { self.timeMachine = tm }
        }
    }

    /// ST-01d: чип «без копії» в шапці — «Лише цей Mac» і Time Machine вимкнено або копія старша 7 днів (без «Пізніше»).
    var noBackup: Bool {
        guard sync?.hasRemote == false, !BaseSync.isInICloud(lebase.root, root: BaseSync.iCloudRoot()), let tm = timeMachine else { return false }
        return TimeMachineReminder.text(tm) != nil
    }

    /// Нагадування про Time Machine в історії: «Лише цей Mac» (без GitHub і не в iCloud), раз; «Пізніше» — 30 днів.
    var timeMachineReminder: String? {
        guard sync?.hasRemote == false, !BaseSync.isInICloud(lebase.root, root: BaseSync.iCloudRoot()), let tm = timeMachine,
              TimeMachineReminder.due(laterUntil: defaults.object(forKey: "timeMachineLaterUntil") as? Date) else { return nil }
        return TimeMachineReminder.text(tm)
    }

    func timeMachineLater() {
        defaults.set(Date().addingTimeInterval(30 * 86400), forKey: "timeMachineLaterUntil")
        objectWillChange.send()
    }

    /// Дані артефакту зібрано пізніше, ніж його востаннє опублікували: `claude -p` не має конектора артефактів,
    /// тож публікує інтерактивна сесія і пише `.lebase/artifact-published.json` (`{"at": ISO, "version": "…"}`).
    static func artifactStaleSince(_ root: URL) -> Date? {
        let data = root.appendingPathComponent("me/lebase-overview-data.json")
        guard let built = (try? FileManager.default.attributesOfItem(atPath: data.path))?[.modificationDate] as? Date else { return nil }
        let marker = root.appendingPathComponent(".lebase/artifact-published.json")
        let published = (try? Data(contentsOf: marker))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            .flatMap { $0["at"] as? String }
            .flatMap { DateFormats.iso8601.date(from: $0) }
        guard let published else { return built }
        return built > published.addingTimeInterval(60) ? built : nil
    }

    // MARK: - Агент

    /// `trigger` — хто запустив (у повідомленні коміту): кнопки й ⌘K — вручну, launchd і «пропущений» — розклад.
    /// `from` — підпис у черзі (MAIN-04c); без нього — «вручну» / «за розкладом <слот>».
    func runZvodka(trigger: ZvodkaTrigger = .manual, from origin: AgentJobOrigin? = nil) {
        writeCalendarForZvodka()
        let queued = agent.queue.contains(where: \.isZvodka)
        if !queued { agent.nextZvodkaTrigger = trigger }
        let slot = agent.schedule.lastSlot(before: Date().addingTimeInterval(60)).map { DateFormats.HHmm.string(from: $0) }
        agent.enqueue(.zvodka, from: origin ?? (trigger == .manual ? .manual : .schedule(slot)))
        showToast(agent.isRunning ? "Збір — у черзі" : "Збір запущено")
    }

    /// «Попросити агента» в «Хвостах» (сортування «порада агента»): агент переписує `.lebase/priority.json`.
    func runPriority(from origin: AgentJobOrigin = .tails) {
        agent.enqueue(.priority, from: origin)
        showToast(agent.isRunning ? "Порядок хвостів — у черзі" : "Агент складає порядок хвостів")
    }

    var priorityActive: Bool {
        agent.runs.contains { $0.record.kind == .priority } || agent.queue.contains(.priority)
    }

    /// Пропозиції агента для записів Inbox (`.lebase/inbox.json`), за іменем файлу.
    /// Слот розкладу, для якого вже прийнято `lebase://run/zvodka` (лише в памʼяті).
    var lastLinkZvodkaSlot: Date?

    @Published private(set) var inboxSuggestions: [String: InboxSuggestion] = [:]
    @Published private(set) var inboxSuggesting = false
    /// `lebase://debug/inbox?state=looking|off` — показати «Агент дивиться…» (MAIN-07b) без запуску агента.
    /// Для смужки прогресу — два «розібраних» рядки, якщо за цей захід ще нічого не розібрано (лише в пам'яті, файли не чіпає).
    func debugInbox(looking: Bool) {
        inboxShown = true
        inboxSuggesting = looking
        if looking, triagedLog.isEmpty { triagedLog = [("Подякувати Ігорю за ревʼю", "хвіст · Work"), ("Ідея для блогу", "нотатка · Me")] }
    }

    /// «Попросити пропозиції»: агент дивиться inbox/ і базу, пише лише .lebase/inbox.json.
    func suggestInbox() {
        let files = inboxVisible.map { $0.url.lastPathComponent }
        guard !files.isEmpty, !inboxSuggesting else { return }
        inboxSuggesting = true
        agent.enqueue(.custom(prompt: InboxSuggestion.prompt(files: files, spheres: spheres.filter { !$0.isArchived }.map { ($0.code, $0.title) })), from: .inbox)
        showToast(agent.isRunning ? "Пропозиції для Inbox — у черзі" : "Агент дивиться Inbox…")
    }

    func acceptSuggestion(_ item: InboxItem) {
        guard let s = inboxSuggestions[item.url.lastPathComponent] else { return }
        let p = s.project.map(ProjectCode.init) ?? item.project ?? defaultProject   // без зашитої «me» (20.11)
        switch s.action {
        case "task": triage(item, .task(p))
        case "note": triage(item, .note(p))
        case "agent": triage(item, .agent)
        case "later": triage(item, .snooze)
        case "delete": triage(item, .delete)
        default: break
        }
    }

    func runInbox(from origin: AgentJobOrigin = .inbox) {
        agent.enqueue(.inbox, from: origin)
        showToast(agent.isRunning ? "Розбір inbox — у черзі" : "Агент розбирає inbox/")
    }

    /// Задачі, віддані агенту в цій сесії (за текстом): рядок підсвічується і показує стан запуску.
    @Published private(set) var givenToAgent: Set<String> = []

    func giveToAgent(_ item: TaskItem) {
        givenToAgent.insert(item.text)
        agent.enqueue(.task(text: item.text, project: item.project?.code), from: .tails)
        showToast(agent.isRunning ? "Агенту — у черзі" : "Віддано агенту")
    }

    struct AgentMark { let label: String; let tint: Color; let active: Bool }

    /// Стан агента по задачі: у черзі / працює / результат останнього запуску. nil — не віддавали.
    func agentMark(for item: TaskItem) -> AgentMark? {
        guard givenToAgent.contains(item.text) else { return nil }
        func isMine(_ k: AgentJobKind) -> Bool { if case .task(let t, _) = k { return t == item.text } else { return false } }
        if agent.runs.contains(where: { isMine($0.record.kind) }) { return AgentMark(label: "агент працює", tint: .green, active: true) }
        if agent.queue.contains(where: isMine) { return AgentMark(label: "агент · у черзі", tint: .orange, active: true) }
        if let last = agent.history.first(where: { isMine($0.kind) }) {
            switch last.status {
            case .success: return AgentMark(label: "агент: готово", tint: .green, active: false)
            case .question: return AgentMark(label: "агент питає", tint: .orange, active: false)
            case .error: return AgentMark(label: "агент: впало", tint: .red, active: false)
            case .stopped: return AgentMark(label: "агент: зупинено", tint: Z.muted, active: false)
            case .running: return AgentMark(label: "агент працює", tint: .green, active: true)
            }
        }
        return AgentMark(label: "агенту", tint: Z.muted, active: true)
    }

    func runCustom(_ prompt: String, from origin: AgentJobOrigin? = nil) {
        let p = prompt.trimmed
        guard !p.isEmpty else { return }
        agent.enqueue(.custom(prompt: p), from: origin)
    }

    /// «AI агенту» з Quick-панелі — запуск агента із задачею і проєктом.
    func addAITask(_ text: String, project: ProjectCode, from origin: AgentJobOrigin? = nil) {
        // «зроби модуль …», «хочу модуль …» — у розмову «Новий модуль», а не звичайною задачею.
        let low = text.trimmed.lowercased()
        if ["зроби модуль", "створи модуль", "хочу модуль", "новий модуль", "зробити модуль"].contains(where: low.hasPrefix) {
            moduleCreation = ModuleCreation(existing: Set(modules.map(\.folder)))
            createModule(text)
            return
        }
        agent.enqueue(.task(text: text, project: project.code), from: origin)
        if let e = agent.lastError { error = .io(e); return }
        showToast(agent.isRunning ? "Агенту — у черзі (\(agent.queue.count))" : "Агент узяв задачу · \(sphereTitle(project))")
    }

    private func applyDeferred() {
        let work = deferred
        deferred = []
        deferredLabels = []
        deferredCount = 0
        guard !work.isEmpty else { return }
        work.forEach { $0() }
        showToast("Застосовано \(work.count) змін, що чекали на агента")
    }

    // MARK: - Правки бази

    // MARK: MAIN-01h «Порядок»

    /// Дія на пропозиції «Порядку»: злити / закрити / проєкт міту. «Скасувати ⌘Z» — повернути рядки, якщо файл не чіпали.
    func tidyAccept(_ s: TidySuggestion) {
        let runner = TidyRunner.shared
        switch s.kind {
        case .merge:
            guard let doc = tasks, let keep = Tidy.item(s.task, in: doc), let other = s.other, let drop = Tidy.item(other, in: doc) else {
                runner.resolve(s, outcome: .ignored, done: .init(text: "Цього вже немає — пропозицію прибрано.", before: nil, after: nil, id: s.id)); return
            }
            var before: [String] = [], after: [String] = []
            mutateTasks({ doc in
                before = doc.lines
                after = try Tidy.merge(keep: keep, drop: drop, in: doc)
                return after
            }) {
                runner.resolve(s, outcome: .accepted, done: .init(text: "Злито в «\(String(s.task.prefix(60)))» — друга стала коментарем.",
                                                                  before: before, after: after, id: s.id))
            }
        case .stale:
            guard let doc = tasks, let it = Tidy.item(s.task, in: doc) else { runner.resolve(s, outcome: .ignored, done: .init(text: "Цього вже немає — пропозицію прибрано.", before: nil, after: nil, id: s.id)); return }
            var before: [String] = [], after: [String] = []
            mutateTasks({ doc in
                before = doc.lines
                after = try TasksEditor.complete(it, in: doc)
                return after
            }) { [weak self] in
                self?.pending.closed += 1
                runner.resolve(s, outcome: .accepted, done: .init(text: "Закрито «\(String(s.task.prefix(60)))».", before: before, after: after, id: s.id))
            }
        case .meeting:
            guard let target = s.target, let other = s.other,
                  let m = allMeetings.first(where: { "meetings/" + $0.url.lastPathComponent == other }) else {
                runner.resolve(s, outcome: .ignored, done: .init(text: "Цього вже немає — пропозицію прибрано.", before: nil, after: nil, id: s.id)); return
            }
            setMeetingProject(ProjectCode(target), meeting: m)
            runner.resolve(s, outcome: .accepted, done: .init(text: "Міт «\(s.task)» → \(sphereTitle(ProjectCode(target))).", before: nil, after: nil, id: s.id))
        case .sphere:
            guard let target = s.target, let doc = tasks, let it = Tidy.item(s.task, in: doc) else { runner.resolve(s, outcome: .ignored, done: .init(text: "Цього вже немає — пропозицію прибрано.", before: nil, after: nil, id: s.id)); return }
            var before: [String] = [], after: [String] = []
            mutateTasks({ doc in
                before = doc.lines
                after = try TasksEditor.move(it, to: .project(ProjectCode(target), notMine: false), in: doc)
                return after
            }) { [weak self] in
                guard let self else { return }
                runner.resolve(s, outcome: .accepted, done: .init(text: "«\(String(s.task.prefix(60)))» → \(self.sphereTitle(ProjectCode(target))).",
                                                                  before: before, after: after, id: s.id))
            }
        }
    }

    /// «Агенту» на застарілому хвості — тред задачі з питанням, що з нею робити.
    func tidyToAgent(_ s: TidySuggestion) {
        guard let doc = tasks, let it = Tidy.item(s.task, in: doc) else {
            TidyRunner.shared.resolve(s, outcome: .ignored, done: .init(text: "Цього вже немає — пропозицію прибрано.", before: nil, after: nil, id: s.id)); return
        }
        sendToThread("Цей хвіст \(s.why ?? "давно") — глянь, чи він ще актуальний: запропонуй закрити, уточнити або наступний крок.", item: it)
        TidyRunner.shared.resolve(s, outcome: .accepted, done: .init(text: "Віддано агенту — відповідь у треді задачі.", before: nil, after: nil, id: s.id))
    }

    /// Сфери для локальної моделі (підказка сфери в ⌥Space, проєкт міту в «Порядку»): назва, опис з конфігу, а без опису —
    /// до 3 відкритих хвостів цієї сфери як приклад (без них модель вгадувала лише за назвою). Приватне сюди не йде.
    func sphereHintsForModel() -> [(code: String, title: String)] {
        let open = tasks?.openItems.filter { !$0.isAI && !$0.isNotMine } ?? []
        return spheres.filter { $0.archived == nil }.map { s in
            if let a = s.about?.trimmed, !a.isEmpty { return (s.code, "\(s.title) — \(a)") }
            let ex = open.filter { $0.project?.code == s.code }.prefix(3).map { "«\($0.text.prefix(60))»" }
            return (s.code, ex.isEmpty ? s.title : "\(s.title) — напр. \(ex.joined(separator: ", "))")
        }
    }

    /// «Не треба»: як і інші дії — підсумок зі «Скасувати ⌘Z» і «наступна ›». Без підсумку картка зникала,
    /// бо сьогоднішню пропозицію вже показали (`current` → nil), хоча інші ще чекали.
    func tidyDismiss(_ s: TidySuggestion) {
        TidyRunner.shared.resolve(s, outcome: .rejected, done: .init(text: "Більше не пропоную «\(String(s.task.prefix(60)))».",
                                                                     before: nil, after: nil, id: s.id, restore: s))
    }

    func tidyUndo() {
        if let d = TidyRunner.shared.done, let s = d.restore { TidyRunner.shared.undismiss(s); return }
        guard let d = TidyRunner.shared.done, let before = d.before, let after = d.after else { return }
        mutateTasks({ doc in
            guard let back = Tidy.undo(before: before, after: after, current: doc.lines) else { throw TasksEditError.itemNotFound("змінено після дії") }
            return back
        }) { TidyRunner.shared.done = .init(text: "Скасовано.", before: nil, after: nil, id: d.id) }
    }

    func complete(_ item: TaskItem) {
        mutateTasks({ try TasksEditor.complete(item, in: $0) }) { [weak self] in
            self?.pending.closed += 1
            self?.markFirstRun(.closeTail)
            self?.showToast("«\(item.text.prefix(48))\(item.text.count > 48 ? "…" : "")» → Закрито")
        }
    }

    /// Нова задача від людини (task-create.md): той самий рядок з будь-якого входу, різниться лише `source`
    /// («аппка», «Quick-панель», …). `toAgent` — у «AI агенту»; `openThread` — ⌘↵, одразу тред задачі.
    /// MAIN-41a: `attachments` — вкладення, уже скопійовані в базу; лінки — у кінець тексту, перед джерелом (рядок — один).
    /// MAIN-40: щойно доданий рядок (`Insertion.line`) — коротка підсвітка в Хвостах (2,5 с).
    @Published var justAddedLine: String?

    func addTask(_ text: String, project: ProjectCode, source: String = "аппка", toAgent: Bool = false, openThread: Bool = false,
                 attachments: [String] = [], fromModule: String? = nil) {
        let kind: TasksSectionKind = toAgent ? .ai : .project(project, notMine: false)
        if source == "Quick-панель" { markFirstRun(.quick) }
        var added: TasksEditor.Insertion?
        let text = Attachments.appending(attachments, to: text)
        registerAttachments(attachments)
        mutateTasks({ doc in
            let r = TasksEditor.insert(text, to: kind, source: source, in: doc)
            added = r.insertion
            return r.lines
        }) { [weak self] in
            guard let self else { return }
            self.pending.added += 1
            let ins = added
            if let line = ins?.line {
                self.justAddedLine = line
                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
                    if self?.justAddedLine == line { withMotion { self?.justAddedLine = nil } }
                }
            }
            if let mod = fromModule, let i = ins {
                // MOD-21b: «✓ Задача → Сфера · від модуля «…»» · «Відкрити» · «Скасувати ⌘Z».
                self.showToast("Задача → \(self.sphereTitle(project)) · від модуля «\(mod)»",
                               action: ToastAction(title: "Відкрити", shortcut: nil) { [weak self] in
                                   guard let self, let item = self.tasks?.items.first(where: { $0.rawLine == i.line }) else { return }
                                   self.openThread(for: item); MainWindowController.shared.show()
                               },
                               extra: ToastExtra(secondary: ToastAction(title: "Скасувати") { [weak self] in self?.undoAdd(i) }, done: true))
            } else {
                self.showToast("Задача → \(toAgent ? "AI агенту" : self.sphereTitle(project))",
                               action: ins.map { i in ToastAction(title: "Скасувати") { [weak self] in self?.undoAdd(i) } })
            }
            if openThread, let i = ins {
                DispatchQueue.main.async { [weak self] in
                    guard let self, let item = self.tasks?.items.first(where: { $0.rawLine == i.line }) else { return }
                    self.openThread(for: item)
                }
            }
        }
    }

    /// MAIN-41b: щойно додана задача схожа на відкриту — тост у два рядки «Задача → Сфера» / «Схоже, вже є «…»» з
    /// «Коментарем туди» і «Скасувати ⌘Z», 8 с (наведення зупиняє). «Коментарем туди» — новий рядок прибрати, у схожу
    /// дописати текст і джерело («з міту Weekly sync 18.11»); далі «✓ Коментар у «…» · Відкрити · Скасувати ⌘Z».
    func offerSimilarMerge(_ ins: TasksEditor.Insertion, text: String, similar: TaskItem, sphere: String, origin: String) {
        let title = similar.text.count > 60 ? String(similar.text.prefix(60)).trimmed + "…" : similar.text
        showToast("Задача → \(sphere)",
                  action: ToastAction(title: "Коментарем туди") { [weak self] in self?.mergeAsComment(ins, text: text, similar: similar, origin: origin, title: title) },
                  extra: ToastExtra(pillAction: true, secondary: ToastAction(title: "Скасувати ⌘Z", shortcut: KeyboardShortcut("z", modifiers: .command)) { [weak self] in
                      self?.undoAdd(ins)
                  }, subtitle: "Схоже, вже є «\(title)»", mark: "≈", duration: 8))
    }

    private func mergeAsComment(_ ins: TasksEditor.Insertion, text: String, similar: TaskItem, origin: String, title: String) {
        let before = (try? SafeFile.read(lebase.tasks))?.text
        mutateTasks({ try TasksEditor.undoAdd(ins, in: $0) }) { [weak self] in
            guard let self else { return }
            self.pending.added = max(0, self.pending.added - 1)
            guard let fresh = self.tasks?.items.first(where: { $0.rawLine == similar.rawLine }) else { return }
            self.mutateTasks({ try TasksEditor.comment("\(text) (\(origin))", on: fresh, in: $0) }) { [weak self] in
                guard let self else { return }
                let after = (try? SafeFile.read(self.lebase.tasks))?.text
                self.showToast("Коментар у «\(title)»",
                               action: ToastAction(title: "Відкрити") { [weak self] in
                                   guard let self, let it = self.tasks?.items.first(where: { $0.text == similar.text }) else { return }
                                   self.openThread(for: it)
                               },
                               extra: ToastExtra(secondary: ToastAction(title: "Скасувати ⌘Z", shortcut: KeyboardShortcut("z", modifiers: .command)) { [weak self] in
                                   self?.restoreTasks(before: before, after: after, toast: "Знову окремий хвіст")
                               }, done: true, duration: 8))
            }
        }
    }

    /// MAIN-40a: додати вибрані хвости з пропозиції однією правкою tasks.md (джерело «тред»); у картці — «✓ У Хвостах».
    func addProposedTasks(_ drafts: [TaskDraft], key: String) {
        let drafts = drafts.filter { !$0.isEmpty }
        guard !drafts.isEmpty else { return }
        let before = (try? SafeFile.read(lebase.tasks))?.text
        mutateTasks({ doc in
            var lines = doc.lines
            for d in drafts {
                let cur = TasksDocument(text: lines.joined(separator: "\n"))
                lines = TasksEditor.insert(d.text, to: d.toAgent ? .ai : .project(d.project, notMine: false), source: TaskProposal.source, in: cur).lines
            }
            return lines
        }) { [weak self] in
            guard let self else { return }
            self.pending.added += drafts.count
            let after = (try? SafeFile.read(self.lebase.tasks))?.text
            TaskProposalStore.shared.remember(key, before: before, after: after)
            TaskProposalStore.shared.set(key, .added(drafts.map {
                .init(text: $0.text, sphere: $0.toAgent ? "AI агенту" : self.sphereTitle($0.project), deadline: $0.deadline.map { TaskDraft.deadlineLabel($0) })
            }))
        }
    }

    /// «Скасувати» в рядку «✓ У Хвостах» (10 с).
    func undoProposedTasks(key: String) {
        guard let u = TaskProposalStore.shared.undo[key] else { return }
        restoreTasks(before: u.before, after: u.after, toast: "Хвости з пропозиції прибрано")
        TaskProposalStore.shared.set(key, nil)
    }

    /// Повернути tasks.md як було, якщо після нашої правки його ніхто не змінив.
    func restoreTasks(before: String?, after: String?, toast: String) {
        guard let before, let after, let snap = try? SafeFile.read(lebase.tasks), snap.text == after else {
            showToast("Файл уже змінився — скасувати не вийде"); return
        }
        do {
            try SafeFile.write(before, replacing: snap)
            showToast(toast)
            reload()
            scheduleCommit()
        } catch { self.error = .io(error.localizedDescription) }
    }

    /// «Скасувати» в тості: прибрати щойно доданий рядок; решта tasks.md не змінюється.
    func undoAdd(_ ins: TasksEditor.Insertion) {
        mutateTasks({ try TasksEditor.undoAdd(ins, in: $0) }) { [weak self] in
            guard let self else { return }
            self.pending.added = max(0, self.pending.added - 1)
            self.showToast("Задачу прибрано")
        }
    }

    /// Перенести задачу в іншу сферу (`task-sphere-move.md`, MAIN-02b/02c): рядок з підрядками і позначкою треда →
    /// секція сфери, `project:` треда — за нею. Тост з «Скасувати» і, для задач зі Збору, пропозицією правила — `tails.moved`.
    /// MAIN-02b: закрита задача — змінити лише сферу треду (профіль агента й фільтри), рядок у «Закрито» не чіпати.
    func setThreadProject(_ id: String, to p: ProjectCode) {
        do { try Threads.setProject(p.code, id: id, lebase: lebase.root) } catch { self.error = .io(error.localizedDescription); return }
        pending.threadSphere = sphereTitle(p)
        pending.threadTitle = threads[id]?.task ?? pending.threadTitle
        reload()
        scheduleCommit()
        showToast("Сфера треду — «\(sphereTitle(p))». Закриті задачі не переносяться між секціями")
    }

    func moveTask(_ item: TaskItem, to p: ProjectCode) {
        let kind = TasksSectionKind.project(p, notMine: false)
        if !item.isOpen { showToast("Закриті задачі не переносяться між секціями"); return }
        guard item.isOpen, item.project?.normalized != p.normalized || item.isNotMine else { return }
        var before = "", after = ""
        mutateTasks({ doc in
            let lines = try TasksEditor.move(item, to: kind, in: doc)
            before = doc.text; after = lines.joined(separator: "\n")
            return lines
        }, deferredToast: "Перенесу в «\(sphereTitle(p))», коли агент закінчить") { [weak self] in
            guard let self, before != after else { return }
            let threadId = item.threadId ?? self.thread(for: item)?.id
            let oldProject = threadId.flatMap { self.threads[$0]?.project }
            if let id = threadId { _ = try? Threads.setProject(p.code, id: id, lebase: self.lebase.root) }
            self.pending.moved += 1
            self.pending.movedTitle = item.text
            self.pending.movedTo = self.sphereTitle(p)
            var rule: String?
            if let src = item.parts.collectedSource, self.config.zvodka?.learn ?? true,
               !ZvodkaRuns.hasSphereRule(source: src, in: ZvodkaRuns.rules(lebase: self.lebase.root)),
               !self.tails.ruleAsked.contains(src) {
                rule = src
            }
            self.tails.show(TailsMove(text: item.text, from: item.project, to: p, before: before, after: after,
                                      threadId: threadId, oldThreadProject: oldProject, ruleSource: rule))
        }
    }

    /// «Скасувати ⌘Z»: файл не мінявся після переносу — повернути як було (рядок на те саме місце); інакше — зворотний перенос.
    func undoMove(_ m: TailsMove) {
        tails.moved = nil
        tails.movedFrom[m.text] = nil
        if let id = m.threadId { _ = try? Threads.setProject(m.oldThreadProject ?? m.from?.code ?? "", id: id, lebase: lebase.root) }
        pending.moved = max(0, pending.moved - 1)
        if let snap = try? SafeFile.read(lebase.tasks), snap.text == m.after {
            do {
                try SafeFile.write(m.before, replacing: snap)
                showToast("Перенос скасовано")
                reload()
                scheduleCommit()
                return
            } catch SafeFileError.changedSinceRead {
            } catch { self.error = .io(error.localizedDescription); return }
        }
        guard let from = m.from else { return }
        mutateTasks({ doc in
            guard let it = doc.openItems.first(where: { $0.text == m.text && $0.project?.normalized == m.to.normalized }) else {
                throw TasksEditError.itemNotFound(m.text)
            }
            return try TasksEditor.move(it, to: .project(from, notMine: false), in: doc)
        }) { [weak self] in self?.showToast("Перенос скасовано") }
    }

    /// SET-04c: правило, яке щойно запамʼятали з тосту, — підсвітити в Налаштування → Збір (рамка 3 с і «щойно»).
    @Published var highlightRule: String?
    func openRule(source: String) {
        highlightRule = ZvodkaRuns.ruleFragment(source)
        SettingsOpener.open(section: .zvodka)
    }

    /// «Запамʼятати для Збору»: нове з цього джерела класти в цю сферу — рядок у `.lebase/zvodka/rules.md`.
    func rememberMoveRule(_ m: TailsMove) {
        guard let src = m.ruleSource else { return }
        tails.ruleAsked.insert(src)
        tails.moved?.ruleSource = nil
        do {
            try ZvodkaRuns.appendRule(ZvodkaRuns.sphereRule(source: src, sphereTitle: sphereTitle(m.to), code: m.to.code, origin: ZvodkaRule.fromToast),
                                      lebase: lebase.root)
            pending.zvodka += 1
            scheduleCommit()
            showToast("Правило збору збережено")
        } catch { self.error = .io(error.localizedDescription) }
    }

    /// Масовий перенос вибраних у «Хвостах» (MAIN-02c): одна правка tasks.md, `project:` кожного треда — за сферою,
    /// тост «N задачі → <сфера>» зі «Скасувати ⌘Z» (MAIN-02f), коміт «хвости: N задач → <сфера>».
    func moveTasks(_ items: [TaskItem], to p: ProjectCode) {
        let closed = items.filter { !$0.isOpen }.count
        if closed > 0 { showToast("\(closed) \(Plural.uk(closed, "закрита задача лишилась", "закриті задачі лишились", "закритих задач лишились")) на місці — закриті не переносяться між секціями") }
        let items = items.filter { $0.isOpen && $0.project != nil && ($0.project?.normalized != p.normalized || $0.isNotMine) }
        guard !items.isEmpty else { return }
        if items.count == 1 { moveTask(items[0], to: p); return }
        var before = "", after = ""
        mutateTasks({ doc in
            let lines = try TasksEditor.move(items, to: .project(p, notMine: false), in: doc)
            before = doc.text; after = lines.joined(separator: "\n")
            return lines
        }, deferredToast: "Перенесу \(items.count) \(Plural.uk(items.count, "задачу", "задачі", "задач")) в «\(sphereTitle(p))», коли агент закінчить") { [weak self] in
            guard let self, before != after else { return }
            let moved = items.map { item -> TailsBulkMove.Item in
                let id = item.threadId ?? self.thread(for: item)?.id
                let old = id.flatMap { self.threads[$0]?.project }
                if let id { _ = try? Threads.setProject(p.code, id: id, lebase: self.lebase.root) }
                if let f = item.project { self.tails.movedFrom[item.text] = f }
                return TailsBulkMove.Item(text: item.text, from: item.project, threadId: id, oldThreadProject: old)
            }
            self.pending.moved += moved.count
            self.pending.movedTo = self.sphereTitle(p)
            self.tails.selection.clear()
            let m = TailsBulkMove(items: moved, to: p, before: before, after: after)
            // MAIN-02f: «3 задачі → Блог · Скасувати ⌘Z» — тост у «Хвостах» (`TailsBulkToast`).
            self.tails.show(m)
        }
    }

    /// «Скасувати» масового переносу: файл не мінявся — як було; інакше кожну назад у її секцію.
    func undoMoves(_ m: TailsBulkMove) {
        for it in m.items {
            tails.movedFrom[it.text] = nil
            if let id = it.threadId { _ = try? Threads.setProject(it.oldThreadProject ?? it.from?.code ?? "", id: id, lebase: lebase.root) }
        }
        pending.moved = max(0, pending.moved - m.items.count)
        if let snap = try? SafeFile.read(lebase.tasks), snap.text == m.after {
            do {
                try SafeFile.write(m.before, replacing: snap)
                showToast("Перенос скасовано")
                reload()
                scheduleCommit()
                return
            } catch SafeFileError.changedSinceRead {
            } catch { self.error = .io(error.localizedDescription); return }
        }
        mutateTasks({ doc in
            var lines = doc.lines
            for it in m.items {
                guard let from = it.from else { continue }
                let cur = TasksDocument(text: lines.joined(separator: "\n"))
                guard let t = cur.openItems.first(where: { $0.text == it.text && $0.project?.normalized == m.to.normalized }) else { continue }
                lines = try TasksEditor.move(t, to: .project(from, notMine: false), in: cur)
            }
            return lines
        }) { [weak self] in self?.showToast("Перенос скасовано") }
    }

    /// «Закрити» на смузі вибору: усі вибрані — у «Закрито» однією правкою.
    func completeTasks(_ items: [TaskItem]) {
        let items = items.filter(\.isOpen)
        guard !items.isEmpty else { return }
        if items.count == 1 { complete(items[0]); tails.selection.clear(); return }
        markFirstRun(.closeTail)
        mutateTasks({ try TasksEditor.complete(items, in: $0) }) { [weak self] in
            guard let self else { return }
            self.pending.closed += items.count
            self.tails.selection.clear()
            self.showToast("Закрито \(items.count) \(Plural.uk(items.count, "задачу", "задачі", "задач"))")
        }
    }

    /// «Агенту» на смузі вибору: кожна вибрана — окремим запуском у черзі.
    func giveToAgent(_ items: [TaskItem]) {
        let items = items.filter(\.isOpen)
        guard !items.isEmpty else { return }
        for item in items {
            givenToAgent.insert(item.text)
            agent.enqueue(.task(text: item.text, project: item.project?.code), from: .tails)
        }
        tails.selection.clear()
        let n = items.count
        showToast("Агенту — \(n) \(Plural.uk(n, "задача", "задачі", "задач")) у черзі")
    }

    /// Ключі action items з мітів, уже відправлених у хвости (у т. ч. відкладених, поки працює агент).
    @Published private(set) var queuedMeetingActions: Set<String> = []

    enum MeetingActionState { case none, queued, open(TaskItem), closed(TaskItem) }

    func meetingActionState(_ action: String, meeting: MeetingFile) -> MeetingActionState {
        if let doc = tasks, let t = MeetingTasks.existing(action, in: doc, meeting: meeting.stem) { return t.isOpen ? .open(t) : .closed(t) }
        return queuedMeetingActions.contains(MeetingTasks.key(action)) ? .queued : .none
    }

    /// Action item міту → tasks.md з джерелом «аппка, міт <файл>». Повторно не додає.
    func addMeetingAction(_ action: String, meeting: MeetingFile, project: ProjectCode) {
        let key = MeetingTasks.key(action)
        guard !queuedMeetingActions.contains(key) else { return }
        if let doc = tasks, MeetingTasks.existing(action, in: doc, meeting: meeting.stem) != nil { showToast("Уже в хвостах"); return }
        queuedMeetingActions.insert(key)
        let text = MeetingTasks.cleanAction(action)
        let similar = tasks.flatMap { SimilarTask.find(text, in: $0) }   // MAIN-40: схожа відкрита — запропонувати коментар
        var ins: TasksEditor.Insertion?
        mutateTasks({ doc in
            if MeetingTasks.existing(action, in: doc, meeting: meeting.stem) != nil { return doc.lines }
            let r = TasksEditor.insert(text, to: .project(project, notMine: false), source: MeetingTasks.source(for: meeting), in: doc)
            ins = r.insertion
            return r.lines
        }) { [weak self] in
            guard let self else { return }
            self.pending.added += 1
            let toast = "Задача з міту → \(self.sphereTitle(project))"
            if let s = similar, let i = ins {
                self.offerSimilarMerge(i, text: text, similar: s, sphere: self.sphereTitle(project),
                                       origin: "з міту \(meeting.title) \(String(meeting.stem.prefix(10)).split(separator: "-").reversed().prefix(2).joined(separator: "."))")
            } else { self.showToast(toast) }
        }
    }

    /// MAIN-06f (21.11): відкотити один файл до версії перед `c` — новою версією «відкат <файл> до версії перед HH:MM»;
    /// тост «Відкочено · Скасувати» повертає вміст, що був до відкату (теж новою версією).
    func revertFile(_ c: GitCommit, path: String) {
        let repo = lebase.root, online = network.isOnline, url = repo.appendingPathComponent(path)
        flushCommit()
        let before = try? String(contentsOf: url, encoding: .utf8)
        guard let old = FileVersionDiff.contentBefore(sha: c.sha, path: path, repo: repo) else { showToast("Не вдалося прочитати попередню версію"); return }
        do {
            try LebaseFormat.guardWritable()
            if let text = old { try text.write(to: url, atomically: true, encoding: .utf8) } else { try FileManager.default.removeItem(at: url) }
        } catch { self.error = .io(error.localizedDescription); return }
        let name = (path as NSString).lastPathComponent
        let msg = "відкат \(name) до версії перед \(DateFormats.HHmm.string(from: c.date))"
        Task.detached(priority: .userInitiated) {
            let sha = try? Git.commit(paths: [path], message: msg, repo: repo)
            let r = Git.sync(repo: repo, online: online)
            await MainActor.run {
                if let sha, !r.ok { self.handleSync(r, sha: sha) }
                self.reload()
                self.showToast("Відкочено \(name)", action: ToastAction(title: "Скасувати", shortcut: nil) { [weak self] in
                    guard let self else { return }
                    if let before { try? before.write(to: url, atomically: true, encoding: .utf8) }
                    let repo = self.lebase.root, online = self.network.isOnline
                    Task.detached {
                        _ = try? Git.commit(paths: [path], message: "повернуто \(name) після відкату", repo: repo)
                        _ = Git.sync(repo: repo, online: online)
                        await MainActor.run { self.reload() }
                    }
                })
            }
        }
    }

    /// Галочка на action item у файлі міту. Поки агент працює — після запуску, як і правки tasks.md.
    func setMeetingAction(_ ordinal: Int, done: Bool, meeting: MeetingFile) {
        if agent.isRunning {
            enqueueDeferred("Міт «\(meeting.title)»: action item \(done ? "виконано" : "знову відкрито")") { [weak self] in self?.setMeetingAction(ordinal, done: done, meeting: meeting) }
            showToast("Агент працює — відмічу після запуску")
            return
        }
        do {
            let snap = try SafeFile.read(meeting.url)
            guard let lines = MeetingEditor.setAction(ordinal, done: done, in: snap.text.components(separatedBy: "\n")) else { return }
            try SafeFile.write(lines.joined(separator: "\n"), replacing: snap)
            pending.meetings += 1
            showToast(done ? "Action item відмічено" : "Галочку знято")
            reload()
            scheduleCommit()
        } catch SafeFileError.changedSinceRead {
            retryAfterConflict = { [weak self] in self?.setMeetingAction(ordinal, done: done, meeting: meeting) }
            conflictFile = meeting.url.path.replacingOccurrences(of: lebase.root.path + "/", with: "")
            error = .fileChanged(meeting.url.lastPathComponent)
            reload()
        } catch {
            self.error = .io(error.localizedDescription)
        }
    }

    /// MAIN-05c, «для всіх пунктів цього міту»: `project: <code>` у frontmatter міту — далі «В Хвости» без меню,
    /// і Збір розкладатиме пункти сам. Поки агент працює — після запуску; коміт разом з рештою правок («міти: …»).
    func setMeetingProject(_ p: ProjectCode, meeting: MeetingFile) {
        if agent.isRunning {
            enqueueDeferred("Міт «\(meeting.title)»: сфера «\(sphereTitle(p))»") { [weak self] in self?.setMeetingProject(p, meeting: meeting) }
            return
        }
        do {
            let snap = try SafeFile.read(meeting.url)
            let lines = MeetingEditor.setProject(p.code, in: snap.text.components(separatedBy: "\n"))
            try SafeFile.write(lines.joined(separator: "\n"), replacing: snap)
            pending.meetings += 1
            reload()
            scheduleCommit()
        } catch SafeFileError.changedSinceRead {
            retryAfterConflict = { [weak self] in self?.setMeetingProject(p, meeting: meeting) }
            conflictFile = meeting.url.path.replacingOccurrences(of: lebase.root.path + "/", with: "")
            error = .fileChanged(meeting.url.lastPathComponent)
            reload()
        } catch {
            self.error = .io(error.localizedDescription)
        }
    }

    /// Відкрити міт за іменем файлу у вкладці «Міти».
    func openMeeting(stem: String) {
        guard let m = allMeetings.first(where: { $0.stem == stem }) else { return }
        meetingsState.filter = .all
        meetingsState.search = ""
        meetingsState.selectedId = m.id
        tab = .meetings
        MainWindowController.shared.show()
    }

    /// MAIN-41a: `attachments` — шляхи вкладень (уже в базі), лінки на них ідуть у кінець коментаря.
    func addComment(_ text: String, to item: TaskItem, attachments: [String] = []) {
        let full = Attachments.appending(attachments, to: text)
        registerAttachments(attachments)
        mutateTasks({ try TasksEditor.comment(full, on: item, in: $0) }) { [weak self] in
            self?.showToast(attachments.isEmpty ? "Коментар дописано" : "Коментар дописано · зображень \(attachments.count)")
        }
    }

    /// MAIN-41a: файли вкладень, які вже лежать у базі, — у найближчий коміт разом з правкою, що на них посилається.
    func registerAttachments(_ paths: [String]) {
        guard !paths.isEmpty else { return }
        pending.attachments.formUnion(paths)
        scheduleCommit()
    }

    func addNote(_ text: String, project: ProjectCode, attachments: [String] = []) {
        do {
            let url = try Inbox.write(note: text, project: project, lebase: lebase.root, attachments: attachments)
            pending.attachments.formUnion(attachments)
            pending.notes += 1
            showToast("Нотатка → inbox/\(url.lastPathComponent)")
            reload()
            scheduleCommit()
        } catch {
            self.error = .io(error.localizedDescription)
        }
    }

    /// Правка з кількох файлів (перенос / видалення сфери): поки агент працює — у ту саму чергу, що й `mutateTasks`.
    /// true — відкладено.
    func deferWhileAgentRuns(_ label: String = "Сфери: перенос чи видалення", _ f: @escaping () -> Void) -> Bool {
        guard agent.isRunning else { return false }
        enqueueDeferred(label, f)
        showToast("Агент працює — застосую після запуску (\(deferred.count))")
        return true
    }

    /// Поки агент працює, правки стають у чергу — щоб не ловити «файл змінено» на кожній галочці.
    /// `deferredToast` — свій текст тосту, коли правка чекає агента (перенос: «Перенесу, коли агент закінчить»).
    private func mutateTasks(_ edit: @escaping (TasksDocument) throws -> [String], deferredToast: String? = nil,
                             onSuccess: @escaping () -> Void) {
        if agent.isRunning {
            enqueueDeferred(deferredLabel(edit)) { [weak self] in self?.mutateTasks(edit, onSuccess: onSuccess) }
            showToast(deferredToast ?? "Агент працює — застосую після запуску (\(deferred.count))")
            return
        }
        do {
            let snapshot = try SafeFile.read(lebase.tasks)
            let doc = TasksDocument(text: snapshot.text)
            let lines = try edit(doc)
            try SafeFile.write(lines.joined(separator: "\n"), replacing: snapshot)
            onSuccess()
            reload()
            scheduleCommit()
        } catch SafeFileError.changedSinceRead {
            // «Перечитати і застосувати» — та сама правка поверх свіжого файлу (SafeFile знову перевірить).
            retryAfterConflict = { [weak self] in self?.mutateTasks(edit, onSuccess: onSuccess) }
            conflictFile = "tasks.md"
            error = .fileChanged("tasks.md")
            reload()
        } catch {
            self.error = .io(error.localizedDescription)
            reload()
        }
    }

    // MARK: - Menu bar

    /// Треди, де агент чекає на відповідь.
    var askingThreads: [TaskThread] {
        threads.values.filter { threadState($0) == .asks }.sorted { ($0.messages.last?.at ?? .distantPast) > ($1.messages.last?.at ?? .distantPast) }
    }

    var menuIconState: MenuBarIcon.State {
        // Пріоритет (BR-04a) — MenuDot.resolve у ядрі; без мережі — порожнє кільце, не жовта пауза.
        // Блокер перевірки при запуску (ST-40) — теж червона крапка (BR-04a).
        MenuDot.resolve(.init(error: agent.lastError != nil || error != nil || agent.history.first?.status == .error || !HealthCheck.blockers(health).isEmpty,
                              attention: agent.pending != nil || !askingThreads.isEmpty || agent.history.first?.status == .question,
                              limited: agent.limit != nil,
                              running: agent.isRunning || !board.refreshing.isEmpty,
                              online: network.isOnline, agentAvailable: agent.isAvailable, focus: onlyFocus,
                              criticalUpdate: Updater.shared.critical != nil))
    }

    // MARK: - Синхронізація

    var syncOK: Bool {
        guard let s = sync else { return true }
        return s.inSync && pendingCommitLabel == nil && pushProblem == nil
    }

    /// Колір чипа синку в шапці (ST-01a): зелена крапка — гаразд, помаранчевий — remote новіший, жовтий — не відправлено,
    /// червоний — «не відправляється».
    var syncTone: SyncBanner.Tone {
        guard let s = sync, pendingCommitLabel == nil else { return .ok }
        return SyncBanner.chip(s, pushFailures: pushFailures)?.tone ?? .ok
    }

    /// Банер «Історії змін» (ST-01a).
    var syncBanner: SyncBanner {
        SyncBanner.resolve(sync, branch: git?.branch ?? "main", online: network.isOnline, pushFailures: pushFailures,
                           iCloud: BaseSync.isInICloud(lebase.root, root: BaseSync.iCloudRoot()), cloud: iCloudSync)
    }

    /// «синхр. 1 хв тому» / «коміт за хвилину» / «не запушено 2» — у шапці вікна, клік відкриває «Історію змін».
    /// Лічильник біля розділу: «Сьогодні» — з дедлайном і AI, «Хвости» — відкриті.
    func tabCount(_ tab: MainTab) -> Int? {
        switch tab {
        case .today: let n = visibleSections(todayOnly: true).reduce(0) { $0 + $1.items.count }; return n > 0 ? n : nil
        case .tails: return openCount
        default: return nil
        }
    }

    /// Крапка біля «Агента»: зелена — працює, акцентна — чекає коміту або питає.
    var agentDot: Color? {
        if agent.isRunning { return Z.green }
        if agent.pending != nil || agent.history.first?.status == .question { return Z.accent }
        return nil
    }

    /// Коротко для шапки v2: «1 хв», «щойно», «3 год»; проблеми — як у `syncLabel`.
    func syncShortLabel(now: Date = Date()) -> String {
        let l = syncLabel(now: now)
        guard l.hasPrefix("синхр. ") else { return l }
        return String(l.dropFirst(7)).replacingOccurrences(of: " тому", with: "")
    }

    func syncLabel(now: Date = Date()) -> String {
        if pendingCommitLabel != nil { return sync?.hasRemote == false ? "збережу за хвилину" : "синхр. за хвилину" }
        guard let s = sync else { return git?.label ?? "" }
        // ST-01d: чип iCloud — «↑ 3 файли», «копія файлу», «iCloud вимкнено».
        if let c = iCloudSync {
            if c.off { return "iCloud вимкнено" }
            if !c.conflictCopies.isEmpty { return "копія файлу" }
            if c.uploading > 0 { return "↑ \(c.uploading) \(Plural.uk(c.uploading, "файл", "файли", "файлів"))" }
        }
        // ST-01a: «не відправляється» — без upstream або після 2 невдалих спроб; «↓ 3 нових», «↑ 2 не відправлено».
        if let c = SyncBanner.chip(s, pushFailures: pushFailures) { return c.label }
        guard let d = s.lastPush ?? s.lastCommit else { return s.hasRemote ? "синхр." : "збережено" }
        let m = Int(now.timeIntervalSince(d) / 60)
        // ST-01d: без GitHub — «збережено …», бо синхронізувати нема з чим.
        let w = s.hasRemote ? "синхр." : "збережено"
        switch m {
        case ..<1: return "\(w) щойно"
        case ..<60: return "\(w) \(m) хв тому"
        case ..<(24 * 60): return "\(w) \(m / 60) год тому"
        default: return "\(w) \(DateFormats.ddMM.string(from: d))"
        }
    }

    // MARK: - Треди задач

    /// MOD-12a: що відкрито в головному вікні — «з контекстом: …» у режимі модуля ⌥Space (лише коли вікно видно).
    var quickContext: String? {
        guard MainWindowController.shared.isVisible, moduleShown == nil else { return nil }
        switch tab {
        case .meetings:
            guard let id = meetingsState.selectedId else { return nil }
            let title = meetings.first { $0.id == id }?.title
                ?? ((id as NSString).lastPathComponent as NSString).deletingPathExtension
            return "міт \(title)"
        case .tails:
            guard let t = openThread?.taskText, !t.isEmpty else { return nil }
            return "задача \(t.prefix(50))"
        default:
            return nil
        }
    }

    struct ThreadTarget: Equatable {
        var threadId: String?
        var taskText: String
    }

    enum ThreadState: Equatable { case none, running, queued, asks, done }

    func thread(for item: TaskItem) -> TaskThread? {
        if let id = item.threadId, let t = threads[id] { return t }
        let key = TasksEditor.singleLine(item.text)
        return threads.values.first { $0.task == key }
    }

    func threadState(_ t: TaskThread?) -> ThreadState {
        guard let t else { return .none }
        if agent.run(forThread: t.id) != nil { return .running }
        if agent.queue.contains(where: { $0.threadId == t.id }) { return .queued }
        if t.pendingQuestion != nil { return .asks }
        if t.messages.last?.author == .agent { return .done }
        return .none
    }

    /// Рядок задачі для відкритого треда (після перечитування tasks.md id рядків змінюються).
    var openThreadItem: TaskItem? {
        guard let o = openThread, let doc = tasks else { return nil }
        let items = doc.sections.flatMap(\.items)
        if let id = o.threadId, let it = items.first(where: { $0.threadId == id }) { return it }
        return items.first { $0.isOpen && $0.text == o.taskText }
    }

    func openThread(for item: TaskItem) {
        openThread = ThreadTarget(threadId: thread(for: item)?.id ?? item.threadId, taskText: item.text)
        tab = .tails
    }

    func openThread(id: String) {
        if let file = threads[id]?.file {
            openBase(file, thread: true)
            MainWindowController.shared.show()
            return
        }
        let text = tasks?.sections.flatMap(\.items).first(where: { $0.threadId == id })?.text ?? threads[id]?.task ?? ""
        openThread = ThreadTarget(threadId: id, taskText: text)
        tab = .tails
        MainWindowController.shared.show()
    }

    func thread(for subject: ThreadSubject) -> TaskThread? {
        switch subject {
        case .task(let item): return thread(for: item)
        case .file(let path): return fileThread(path)
        }
    }

    func fileThread(_ path: String) -> TaskThread? {
        threads.values.filter { $0.file == path }.max { ($0.messages.last?.at ?? .distantPast) < ($1.messages.last?.at ?? .distantPast) }
    }

    /// Хід у треді з вкладки «Агент» (розмова = тред): знайти хвіст або файл треда.
    func sendToThread(id: String, text: String, from origin: AgentJobOrigin? = nil) {
        guard let t = threads[id] else { showToast("Тред не знайдено"); return }
        if let f = t.file { sendToFileThread(text, path: f, from: origin ?? .base); return }
        if let item = tasks?.sections.flatMap(\.items).first(where: { $0.isOpen && ($0.threadId == id || $0.text == t.task) }) {
            sendToThread(text, item: item, from: origin ?? .tails)
        } else {
            showToast("Хвіст треда вже закрито")
        }
    }

    func sendToThread(_ text: String, subject: ThreadSubject) {
        switch subject {
        case .task(let item): sendToThread(text, item: item)
        case .file(let path): sendToFileThread(text, path: path)
        }
    }

    /// «База» → відкрити файл (і, якщо треба, його тред праворуч).
    func openBase(_ path: String, thread: Bool = false) {
        tab = .base
        // Шлях з посилання чи треду — нормалізований і в межах бази (`BasePath.normalize`): інакше `..`
        // чи симлінк показали б приватне без замка, а `../../…` — файл поза базою. Корінь зони лишається як є (`openZone`).
        guard let path = BaseIndex.isPrivateRoot(path) ? path : BasePath.normalize(path, root: lebase.root) else {
            showToast("Відкриваю лише файли з бази"); return
        }
        base.open(path)
        if thread { base.threadOpen = true }
    }

    /// «Запитати агента про цей файл»: тред `.lebase/threads/` з `file:`, без позначки в tasks.md; приватне агенту не йде.
    func sendToFileThread(_ text: String, path: String, from origin: AgentJobOrigin = .base) {
        let msg = text.trimmed
        guard !msg.isEmpty else { return }
        guard let path = BasePath.normalize(path, root: lebase.root) else { showToast("Відкриваю лише файли з бази"); return }
        guard !BaseIndex.isPrivate(path) else { showToast("Приватне — агенту не йде"); return }
        let own = (try? String(contentsOf: lebase.root.appendingPathComponent(path), encoding: .utf8)) ?? ""
        let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var t = fileThread(path) ?? TaskThread(id: TaskThread.makeId(task: "файл " + name), task: "Файл: \(path)",
                                               project: BaseLinks.project(path: path, text: own), file: path)
        guard threadState(t) != .running, threadState(t) != .queued else { showToast("Агент ще відповідає в цьому треді"); return }
        markFirstRun(.thread)
        t.messages.append(.init(author: .me, at: Date(), text: msg))
        do { try Threads.save(t, lebase: lebase.root) } catch { self.error = .io(error.localizedDescription); return }
        threads[t.id] = t
        base.threadOpen = true
        pending.threadMsgs += 1
        pending.threadTitle = t.task
        scheduleCommit()
        let prompt = t.session != nil ? msg
            : AgentJobKind.fileThreadPrompt(file: path, project: t.project, threadPath: Threads.relativePath(id: t.id), message: msg)
        agent.enqueue(.thread(threadId: t.id, title: "файл \(path)", text: msg, prompt: prompt, sessionId: t.session), from: origin)
    }

    /// Моє повідомлення в тред: файл треда, позначка в рядку задачі (перший раз), запуск агента в ту ж сесію.
    func sendToThread(_ text: String, item: TaskItem, from origin: AgentJobOrigin = .tails) {
        let msg = text.trimmed
        guard !msg.isEmpty else { return }
        var t = thread(for: item) ?? TaskThread(id: TaskThread.makeId(task: item.text), task: item.text, project: item.project?.code)
        guard threadState(t) != .running, threadState(t) != .queued else { showToast("Агент ще відповідає в цьому треді"); return }
        t.messages.append(.init(author: .me, at: Date(), text: msg))
        do { try Threads.save(t, lebase: lebase.root) } catch { self.error = .io(error.localizedDescription); return }
        threads[t.id] = t
        openThread = ThreadTarget(threadId: t.id, taskText: item.text)
        pending.threadMsgs += 1
        pending.threadTitle = t.task
        if item.threadId == nil {
            let id = t.id
            mutateTasks({ try TasksEditor.attachThread(id, to: item, in: $0) }) {}
        } else {
            scheduleCommit()
        }
        let prompt = t.session != nil ? msg
            : AgentJobKind.threadPrompt(task: threadTaskLine(item),
                                         project: item.project?.code, threadPath: Threads.relativePath(id: t.id), message: msg)
        agent.enqueue(.thread(threadId: t.id, title: item.text, text: msg, prompt: prompt, sessionId: t.session), from: origin)
    }

    /// Рядок задачі для першого повідомлення треда: текст, зображення (MAIN-41a; приватні — ні, агенту не йдуть) і джерело.
    private func threadTaskLine(_ item: TaskItem) -> String {
        let images = item.attachments.map(\.path).filter { !Attachments.isPrivate($0, privatePaths: PrivatePaths.current) }
        let text = Attachments.appending(images, to: item.text)
        return item.parts.source.map { "\(text) (\($0))" } ?? text
    }

    /// Запуск треда завершився: відповідь агента — у файл треда (до підрахунку змін, щоб піти тим самим комітом).
    private func recordAgentReply(_ rec: AgentRunRecord, tools: Int) {
        guard let id = rec.kind.threadId, var t = Threads.load(id: id, lebase: lebase.root) else { return }
        // Сесія існує, лише якщо агент зробив хоч один хід; інакше (не залогінений, сесію не знайдено)
        // наступне повідомлення почне нову сесію з повним контекстом треда, а не --resume у порожнечу.
        if let sid = rec.sessionId, (rec.turns ?? 0) > 0 { t.session = sid }
        else if rec.lostSession, case .thread(_, let title, let msg, _, _) = rec.kind {
            // Сесію не знайдено (11.11: тред від 03.11 пішов профілем сфери, а сесія лежала в іншому): помилку в тред
            // не пишемо — те саме повідомлення йде ще раз новою сесією, з історією з файлу треда.
            t.session = nil
            try? Threads.save(t, lebase: lebase.root)
            threads[id] = t
            let item = tasks?.sections.flatMap(\.items).first { $0.threadId == id }
            let path = Threads.relativePath(id: id)
            let prompt = t.file.map { AgentJobKind.fileThreadPrompt(file: $0, project: t.project, threadPath: path, message: msg) }
                ?? AgentJobKind.threadPrompt(task: item.map(threadTaskLine) ?? t.task, project: item?.project?.code ?? t.project,
                                             threadPath: path, message: msg)
            let origin = agent.origins.first { $0.job == rec.kind }?.origin
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.agent.enqueue(.thread(threadId: id, title: title, text: msg, prompt: prompt, sessionId: nil), from: origin)
                }
            }
            return
        }
        var meta: [String] = []
        let isPrep = prepPending.remove(id) != nil
        if isPrep, rec.status != .error, rec.status != .stopped {
            meta.append(TailsPrep.mark)
            updatePrep { s in if let i = s.entries.lastIndex(where: { $0.thread == id }) { s.entries[i].costUSD = rec.apiKey == true ? rec.costUSD : nil } }
        } else if isPrep {
            updatePrep { s in s.entries.removeAll { $0.thread == id && Date().timeIntervalSince($0.at) < 3600 } }   // не вдалося — не рахуємо
        }
        if let d = rec.durationLabel { meta.append(d) }
        if let c = rec.costUSD { meta.append(String(format: "$%.2f", c)) }
        if tools > 0 { meta.append("інструментів \(tools)") }
        let author: TaskThread.Author = rec.status == .error ? .error : .agent
        let text = rec.status == .stopped ? "_зупинено_" : (rec.resultText?.trimmed).flatMap { $0.isEmpty ? nil : $0 } ?? "_без відповіді_"
        t.messages.append(.init(author: author, at: rec.endedAt ?? Date(), meta: meta.isEmpty ? nil : meta.joined(separator: " · "), text: text))
        try? Threads.save(t, lebase: lebase.root)
        threads[id] = t
    }

    // MARK: - Коміт пакетом

    private func scheduleCommit() {
        commitWork?.cancel()
        pendingCommitLabel = pending.message
        let w = DispatchWorkItem { [weak self] in self?.flushCommit() }
        commitWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + commitDelay, execute: w)
    }

    func flushCommit() {
        commitWork?.cancel()
        commitWork = nil
        guard !pending.isEmpty else { return }
        let message = pending.message
        let paths = pending.paths
        pending = Pending()
        pendingCommitLabel = nil
        let repo = lebase.root, online = network.isOnline
        Task.detached(priority: .utility) {
            do {
                let sha = try Git.commit(paths: paths, message: message, repo: repo)
                // Офлайн — коміт локальний, push при поверненні мережі (`pushIfAhead`); remote новіший — сам pull --rebase.
                let r = Git.sync(repo: repo, online: online)
                await MainActor.run { self.handleSync(r, sha: sha) }
            } catch GitError.nothingToCommit {
                await MainActor.run { self.refreshGit() }   // уже в іншому коміті (агент закомітив ті самі файли)
            } catch {
                await MainActor.run { self.error = .git(error.localizedDescription); self.refreshGit() }
            }
        }
    }

    /// Остання невдала спроба push, коли мережа є (конфлікт rebase, auth, без upstream) — «не відправляється».
    /// Помилка й сповіщення — лише при переході в цей стан, не на кожен коміт.
    @Published var pushProblem: String?
    /// 24.11: останній збій синку — саме конфлікт rebase (`SyncOutcome.conflict`), а не мережа чи доступ.
    @Published var pushConflict = false
    /// Невдалі спроби push поспіль (мережа є): з 2-ї чип у шапці червоний «не відправляється» (ST-01a).
    @Published var pushFailures = 0

    private var zvodkaActive: Bool {
        agent.runs.contains { $0.record.kind.isZvodka } || agent.queue.contains(where: \.isZvodka)
    }

    /// Є незапушені коміти (офлайн, push агента не пройшов) — допушити одним push. Викликається, коли мережа повернулась.
    func pushIfAhead() {
        let repo = lebase.root
        Task.detached(priority: .utility) {
            let st = Git.syncState(repo: repo)
            guard st.hasUpstream, st.ahead > 0 else { return }
            let r = Git.sync(repo: repo)
            await MainActor.run { self.handleSync(r, sha: nil) }
        }
    }

    /// Підсумок `Git.sync` → тост / тиша (офлайн) / помилка з «Pull --rebase і повторити» + сповіщення «Push не пройшов».
    /// `quiet` — фонові коміти (запуски агента, скіл модулів): без тосту про успіх / офлайн, помилка — як завжди.
    func handleSync(_ r: SyncOutcome, sha: String?, quiet: Bool = false) {
        let was = pushProblem
        switch r {
        case .pushed, .rebasedAndPushed:
            pushProblem = nil
            pushFailures = 0
            // ST-02a: після успішної дії картка «Push не пройшов» зникає сама.
            errorCards.removeAll { if case .push = $0.value { return true }; return false }
            let rebased = r == .rebasedAndPushed ? " (на GitHub було новіше — підтягнув)" : ""
            if !quiet { showToast(sha.map { "Збережено \($0) і відправлено на GitHub\(rebased)" } ?? "Відправлено на GitHub\(rebased)") }
            if r == .rebasedAndPushed { reload() }
        case .offline:
            if let sha, !quiet { showToast("Збережено на цьому Mac — відправлю на GitHub, коли повернеться мережа") }
        case .local:
            pushProblem = nil
            pushFailures = 0
            errorCards.removeAll { if case .push = $0.value { return true }; return false }
            if let sha, !quiet { showToast("Збережено \(sha) на цьому Mac") }
        case .deferred:
            if let sha, !quiet { showToast("Збережено — відправлю на GitHub " + (Git.pushEvery == .hour ? "за годину" : "по «Синхронізувати»")) }
        case .conflict(let m), .failed(let m):
            pushProblem = m
            if case .conflict = r { pushConflict = true } else { pushConflict = false }
            pushFailures += 1
            guard was == nil else { break }
            // ST-02a: картка під шапкою, не модалка; коміти лежать локально.
            let ahead = max(sync?.ahead ?? 0, sha == nil ? 0 : 1)
            errorCards.removeAll { if case .push = $0.value { return true }; return false }
            if case .conflict = r {
                error = .push(ahead: ahead, conflict: true, log: m)
                Notifier.shared.notifyPushFailed(body: "На GitHub новіші зміни, що конфліктують з твоїми. Твої зміни — на цьому Mac.")
            } else {
                error = .push(ahead: ahead, conflict: false, log: m)
                Notifier.shared.notifyPushFailed(body: String(m.prefix(160)))
            }
        }
        refreshGit()
    }

    /// «Синхронізувати зараз» (ST-01b): відкладений коміт — одразу (коміт + синк), інакше pull --rebase і push.
    func syncNow() {
        if pendingCommitLabel != nil { flushCommit() } else { pullRebaseAndPush() }
    }

    /// «Раз на годину» (SET-05): раз на 5 хв перевіряємо, чи є невідправлене і чи минула година з останнього push.
    private var hourlyTimer: Timer?
    func startHourlyPush() {
        hourlyTimer?.invalidate()
        hourlyTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, Git.pushEvery == .hour, self.network.isOnline, self.pushProblem == nil,
                      BaseSync.hourlyDue(ahead: self.sync?.ahead ?? 0, lastPush: self.sync?.lastPush) else { return }
                self.pullRebaseAndPush()
            }
        }
    }

    func pullRebaseAndPush() {
        let repo = lebase.root, online = network.isOnline
        pushProblem = nil
        Task.detached(priority: .utility) {
            // Спершу pull --rebase (remote міг бути новішим і без наших комітів), далі — той самий синк.
            if online, let p = try? Shell.run(Git.pullRebase, cwd: repo), !p.ok {
                _ = try? Shell.run(["git", "rebase", "--abort"], cwd: repo)
                let m = (p.stderr.isEmpty ? p.stdout : p.stderr).trimmed
                await MainActor.run { self.handleSync(.conflict(m), sha: nil) }
                return
            }
            let r = Git.sync(repo: repo, online: online, force: true)
            await MainActor.run { self.handleSync(r, sha: nil); self.reload() }
        }
    }

    // MARK: - Похідні для UI

    /// Тост; з дією («Скасувати ⌘Z») тримається довше, дія ховає тост.
    func showToast(_ text: String, action: ToastAction? = nil, extra: ToastExtra? = nil) {
        toast = text
        Announce.say(text)   // ST-21: тост — зміна стану, VoiceOver читає
        let wrap: (ToastAction) -> ToastAction = { a in ToastAction(title: a.title, shortcut: a.shortcut) { [weak self] in
            self?.toast = nil; self?.toastAction = nil; self?.toastExtra = nil; a.run()
        } }
        toastAction = action.map(wrap)
        var e = extra
        e?.secondary = extra?.secondary.map(wrap)
        toastExtra = e
        toastWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.toast = nil; self?.toastAction = nil; self?.toastExtra = nil }
        toastWork = w
        let secs = extra?.duration ?? (action == nil && extra?.secondary == nil ? 3.5 : 6)
        toastSeconds = secs
        DispatchQueue.main.asyncAfter(deadline: .now() + secs, execute: w)
    }

    private var toastSeconds: TimeInterval = 3.5
    /// MAIN-41b: наведення на тост зупиняє таймер; курсор пішов — ще 3 с.
    func pauseToast(_ hovering: Bool) {
        guard toast != nil else { return }
        toastWork?.cancel()
        guard !hovering else { return }
        let w = DispatchWorkItem { [weak self] in self?.toast = nil; self?.toastAction = nil; self?.toastExtra = nil }
        toastWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: w)
    }

    private func sectionVisible(_ sec: TasksSection) -> Bool {
        if sec.kind == .closed || sec.kind.isNotMine { return false }
        if onlyFocus, let p = sec.kind.project, p.normalized != focusProject.normalized { return false }
        if projectFilter == Self.noProject { return sec.kind.project == nil }
        if let f = projectFilter, sec.kind != .ai, sec.kind.project != f { return false }
        return true
    }

    /// Секції з відкритими задачами, з урахуванням фільтрів. todayOnly — лише з дедлайном або AI.
    func visibleSections(todayOnly: Bool) -> [(section: TasksSection, items: [TaskItem])] {
        guard let doc = tasks else { return [] }
        return doc.sections.compactMap { sec in
            guard sectionVisible(sec) else { return nil }
            let items = sec.openItems.filter { !todayOnly || $0.deadline != nil || $0.isAI }
            return items.isEmpty ? nil : (sec, todayOnly ? Self.sorted(items, by: .deadline) : items)
        }
    }

    /// Вкладка «Хвости»: усі секції з фільтрами; «в циклі, не моє» додає секції без чекбоксів.
    /// «порада агента»: спершу одна група з задачами з `.lebase/priority.json` у його порядку (через усі проєкти), далі секції з рештою.
    func tailsSections(_ f: TailsState) -> [TailsGroup] {
        guard let doc = tasks else { return [] }
        let q = f.search.trimmed.lowercased()
        let filtered: [(section: TasksSection, items: [TaskItem])] = doc.sections.compactMap { sec in
            if sec.kind == .closed { return nil }
            if sec.kind.isNotMine {
                guard f.notMine else { return nil }
                if onlyFocus, sec.kind.project?.normalized != focusProject.normalized { return nil }
                if let p = projectFilter, sec.kind.project != (p == Self.noProject ? nil : p) { return nil }
            } else {
                guard sectionVisible(sec) else { return nil }
            }
            let now = Date()
            let items = sec.items.filter { i in
                guard i.kind != .done else { return false }
                if WeeklyReview.isSnoozed(i, state: reviewState, now: now) { return false }   // «Відкласти» з розбору тижня
                if f.deadline, i.deadline == nil { return false }
                if f.ai, !i.isAI { return false }
                if f.commented, i.parts.comments.isEmpty && i.parts.aiNotes.isEmpty { return false }
                if f.asks, threadState(thread(for: i)) != .asks { return false }
                if f.waiting, i.waitingFor == nil { return false }
                if f.stale, !i.isStale() { return false }
                if !q.isEmpty, !i.body.lowercased().contains(q) { return false }
                return true
            }
            return items.isEmpty ? nil : (sec, items)
        }
        // MAIN-02h: «Зараз» — 3–5 за порадою агента над сферами, у сферах їх уже немає; сортування «порада агента» —
        // решта в секції за місцем у пораді, далі як у файлі.
        guard let pr = priority else {
            let by: TailsSort = f.sort == .agent ? .file : f.sort
            return filtered.map { TailsGroup(title: $0.section.title, items: Self.sorted($0.items, by: by)) }
        }
        let picks = pr.now(for: filtered.filter { !$0.section.kind.isNotMine && $0.section.kind != .ai }.flatMap(\.items))
        let picked = Set(picks.map(\.item.id))
        let ranks = f.sort == .agent ? pr.ranks(for: filtered.flatMap(\.items).filter(\.isOpen)) : [:]
        let fresh = f.sort == .agent ? pr.fresh(filtered.flatMap(\.items), ranks: ranks) : []
        var groups: [TailsGroup] = []
        if !picks.isEmpty {
            groups.append(TailsGroup(title: "Зараз", items: picks.map(\.item),
                                     why: Dictionary(uniqueKeysWithValues: picks.map { ($0.item.id, $0.why ?? "") }), ranked: true,
                                     can: Dictionary(uniqueKeysWithValues: picks.map { ($0.item.id, $0.can) }), now: picks))
        }
        for g in filtered {
            var rest = g.items.filter { !picked.contains($0.id) }
            if f.sort == .agent {
                rest = rest.enumerated().sorted { a, b in
                    let ra = ranks[a.element.id]?.rank ?? Int.max, rb = ranks[b.element.id]?.rank ?? Int.max
                    return ra != rb ? ra < rb : a.offset < b.offset
                }.map(\.element)
            } else {
                rest = Self.sorted(rest, by: f.sort)
            }
            if !rest.isEmpty { groups.append(TailsGroup(title: g.section.title, items: rest, fresh: fresh)) }
        }
        return groups
    }

    /// Лічильники на фільтрах «Хвостів» (v2): відкриті задачі видимих секцій з дедлайном / AI / де агент питає.
    func tailsCounts() -> (deadline: Int, ai: Int, asks: Int) {
        let items = (tasks?.sections ?? []).filter(sectionVisible).flatMap(\.openItems)
        return (items.filter { $0.deadline != nil }.count, items.filter(\.isAI).count,
                items.filter { threadState(thread(for: $0)) == .asks }.count)
    }

    /// Стабільне сортування: рівні лишаються в порядку файлу.
    static func sorted(_ items: [TaskItem], by sort: TailsSort) -> [TaskItem] {
        switch sort {
        case .file, .agent:
            return items
        case .deadline:
            let far = Date.distantFuture
            return items.enumerated().sorted { a, b in
                let da = a.element.deadline?.date ?? far, db = b.element.deadline?.date ?? far
                return da != db ? da < db : a.offset < b.offset
            }.map(\.element)
        case .date:
            let old = Date.distantPast
            return items.enumerated().sorted { a, b in
                let da = a.element.sourceDate() ?? old, db = b.element.sourceDate() ?? old
                return da != db ? da > db : a.offset < b.offset
            }.map(\.element)
        case .dateOld:
            let far = Date.distantFuture
            return items.enumerated().sorted { a, b in
                let da = a.element.sourceDate() ?? far, db = b.element.sourceDate() ?? far
                return da != db ? da < db : a.offset < b.offset
            }.map(\.element)
        case .commented:
            func has(_ i: TaskItem) -> Bool { !i.parts.comments.isEmpty || !i.parts.aiNotes.isEmpty }
            return items.filter(has) + items.filter { !has($0) }
        }
    }

    /// Код проєкту проходить фільтри: «тільки <проєкт>» і чип проєкту. Без коду — показуємо завжди.
    func passesProjectFilter(_ code: String?) -> Bool {
        if !onlyFocus, projectFilter == Self.noProject { return code == nil }
        guard let code else { return true }
        let norm = ProjectCode(code).normalized
        if onlyFocus { return norm == focusProject.normalized }
        if let f = projectFilter { return norm == f.normalized }
        return true
    }

    /// Сфери для вибору (Quick-панель, нова задача, параметри агента): активні сфери конфігу, далі секції tasks.md і папки
    /// projects/ без архівних. Зашитих проєктів більше немає (20.11).
    var selectableProjects: [ProjectCode] {
        let fromTasks = (tasks?.sections ?? []).filter { !$0.kind.isNotMine }.compactMap { $0.kind.project }
        return ProjectCode.selectable(spheres: config.spheres.map(\.code),
                                      archived: Set(config.spheres.filter(\.isArchived).map(\.code)), found: fromTasks + projectDirs)
    }

    /// Сфера, з якої починається вибір, коли фільтра й фокуса немає: перша зі списку.
    var defaultProject: ProjectCode { selectableProjects.first ?? .preferred }

    /// «тільки Work» / «тільки zvod».
    var focusLabel: String { "тільки \(sphereTitle(focusProject))" }

    /// «Останні міти» на «Сьогодні»: з урахуванням фільтрів, 6 найновіших.
    var visibleMeetings: [MeetingSummary] {
        Array(meetings.filter { passesProjectFilter($0.project) }.prefix(6))
    }

    /// Inbox на «Сьогодні»: без відкладених до завтра і з фільтрами сфери.
    var visibleInbox: [InboxItem] {
        inboxVisible.filter { passesProjectFilter($0.project?.code) }
    }

    var closedItems: [TaskItem] {
        tasks?.sections.first(where: { $0.kind == .closed })?.items.filter { $0.kind == .done } ?? []
    }

    var openCount: Int {
        tasks?.sections.filter(sectionVisible).reduce(0) { $0 + $1.openItems.count } ?? 0
    }

    /// Відкриті задачі проєкту (без «в циклі, не моє») — лічильник на чипах проєктів; nil — усі проєкти.
    func openCount(for p: ProjectCode?) -> Int {
        (tasks?.sections ?? []).filter { sec in
            sec.kind != .closed && !sec.kind.isNotMine && (p == nil || sec.kind.project == (p == Self.noProject ? nil : p))
        }.reduce(0) { $0 + $1.openItems.count }
    }

    var projectsPresent: [ProjectCode] {
        var seen: [ProjectCode] = []
        let archived = Set(config.spheres.filter(\.isArchived).map(\.code))
        for sec in tasks?.sections ?? [] where sec.kind != .closed && !sec.kind.isNotMine && !sec.openItems.isEmpty {
            if let p = sec.kind.project, !seen.contains(p), !archived.contains(p.normalized.code) { seen.append(p) }
        }
        return seen
    }

    // MARK: - Сфери і спільні налаштування (.lebase/config.json)

    @Published private(set) var config = LebaseConfig()
    /// Сервери Claude Code (`claude mcp list`) — для «Джерел»; nil — ще не перевіряли.
    @Published private(set) var mcpServers: [McpServer]?
    @Published private(set) var mcpChecking = false

    /// Усі сфери: з конфіга + знайдені в базі (секції tasks.md, projects/).
    var spheres: [LebaseConfig.Sphere] {
        let fromTasks = (tasks?.sections ?? []).filter { !$0.kind.isNotMine }.compactMap { $0.kind.project }
        var found: [ProjectCode] = []
        for p in fromTasks + projectDirs where !found.contains(p) { found.append(p) }
        return config.spheres(found: found)
    }

    /// Коди проєктів, які вже є в базі: секції tasks.md і папки projects/.
    var foundProjectCodes: Set<String> {
        Set(((tasks?.sections ?? []).compactMap { $0.kind.project } + projectDirs).map { $0.normalized.code })
    }

    func sphere(_ p: ProjectCode?) -> LebaseConfig.Sphere? {
        guard let c = p?.normalized.code else { return nil }
        return spheres.first { $0.code == c }
    }

    /// Колір сфери (крапка біля назви, рамка фокусу); нейтральний — якщо сфери немає.
    func sphereColor(_ p: ProjectCode?) -> Color {
        guard let hex = sphere(p)?.color, let v = UInt32(hex.dropFirst(), radix: 16) else { return Z.faint }
        return Color(hex: v)
    }

    /// Назва сфери скрізь у UI — з конфіга, тож «Змінити…» в Налаштуваннях одразу видно всюди (`spheres.md`).
    func sphereTitle(_ p: ProjectCode) -> String { p == Self.noProject ? "Без проєкту" : spheres.sphereTitle(p) }

    /// Підпис секції tasks.md: секція сфери — назвою сфери, решта — як у файлі.
    func sectionLabel(_ sectionTitle: String) -> String { spheres.sectionLabel(sectionTitle) }

    /// Змінити спільні налаштування: запис у .lebase/config.json і коміт пакетом.
    func updateConfig(_ change: (inout LebaseConfig) -> Void) {
        var c = config
        // Знайдені в базі сфери фіксуємо в конфігу при першій зміні — щоб колір не «переїжджав».
        for s in spheres where !c.spheres.contains(where: { $0.code == s.code }) { c.spheres.append(s) }
        change(&c)
        guard c != config else { return }
        do {
            try c.save(lebase: lebase.root)
            config = c
            agent.tailsOff = tailsOff
            stopScriptsOfDisabledModules()
            ModuleViewCache.shared.prune(enabled: Set(enabledModules.map(\.id)))
            if PrivatePaths.current != c.privatePathsResolved {
                PrivatePaths.current = c.privatePathsResolved
                PrivateZone.shared.lock()
                base.reload(root: lebase.root)
            }
            agent.aboutPrompt = c.about?.systemPrompt
            pending.config += 1
            scheduleCommit()
        } catch { self.error = .io(error.localizedDescription) }
    }

    /// Додати своє джерело: MCP-сервер у Claude Code (scope user). Команда або URL (HTTP/SSE); токен з команди
    /// (`--token …`, `API_KEY=…`) — у Keychain, команда обгортається так, щоб сервер брав його звідти (у конфіг Claude і в базу він не потрапляє).
    func addMcpSource(name: String, commandOrURL: String, isURL: Bool, role: String, skipTools: [String] = [], done: @escaping (String?) -> Void) {
        guard let claude = agent.claudePath else { done("Claude Code не знайдено"); return }
        var n = SourceQuick.serverName(name)   // лише латиниця, цифри, «-», «_» — ім'я йде в shell-обгортку
        if SourceToolGuard.ownServers.contains(n) { n += "-source" }   // «lebase» — сервер аппки, хук його не блокує
        let cmd = commandOrURL.trimmed
        guard !n.isEmpty, !cmd.isEmpty else {
            done(!name.trimmed.isEmpty && !cmd.isEmpty ? "Назва — латиницею: літери, цифри, «-»" : "Вкажи назву і команду або URL"); return
        }
        var args = [claude.path, "mcp", "add", "--scope", "user"]
        if isURL {
            args += ["--transport", McpCommandSecret.transport(forURL: cmd), n, cmd]
        } else if let split = McpCommandSecret.split(cmd) {
            do { try Secrets.set(source: n, value: split.secret, label: "Lebase · \(name.trimmed)") } catch { done("Keychain: \(error.localizedDescription)"); return }
            args += [n, "--"] + Secrets.wrap(command: split.command, env: split.env, source: n)
        } else {
            args += [n, "--"] + cmd.split(separator: " ").map(String.init)
        }
        let cwd = lebase.root
        let env = agent.cliEnv
        Task.detached(priority: .userInitiated) {
            let r = try? Shell.run(args, cwd: cwd, env: env)
            await MainActor.run {
                if r?.ok == true {
                    self.updateConfig { c in
                        c.sources.removeAll { $0.name == n }
                        var b = LebaseConfig.SourceBinding(name: n, role: role, custom: true)
                        b.skipTools = skipTools.isEmpty ? nil : skipTools   // SET-03r: без галочки «брати в збір»
                        c.sources.append(b)
                    }
                    self.refreshMcp()
                    done(nil)
                } else {
                    done((r?.stderr.trimmed).flatMap { $0.isEmpty ? nil : $0 } ?? "claude mcp add не вдалося")
                }
            }
        }
    }

    /// SET-03b «Перевірити»: свій MCP відповідає на `initialize`? Далі — `tools/list` (що вміє сервер).
    /// Команда — до 20 с на відповідь (npx може качати пакет) і ще 8 с на інструменти; URL — 10 с на кожен запит.
    /// SET-03r: результат, інструменти, за скільки запустився, лог (stderr) для «не запустився · лог».
    func probeMcp(_ commandOrURL: String, isURL: Bool, done: @escaping (McpProbe.Result, [McpProbe.Tool], TimeInterval, String) -> Void) {
        let started = Date()
        let cmd = commandOrURL.trimmed
        guard !cmd.isEmpty else { done(.failed("вкажи команду або URL"), [], 0, ""); return }
        if isURL {
            guard let u = URL(string: cmd), u.scheme?.hasPrefix("http") == true else { done(.failed("це не URL"), [], 0, ""); return }
            Task.detached(priority: .userInitiated) {
                func post(_ body: String, session: String?) async throws -> (String, HTTPURLResponse?) {
                    var req = URLRequest(url: u, timeoutInterval: 10)
                    req.httpMethod = "POST"
                    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    req.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
                    if let session { req.setValue(session, forHTTPHeaderField: "Mcp-Session-Id") }
                    req.httpBody = Data(body.utf8)
                    let (d, r) = try await URLSession.shared.data(for: req)
                    return (String(decoding: d, as: UTF8.self), r as? HTTPURLResponse)
                }
                var result: McpProbe.Result
                var tools: [McpProbe.Tool] = []
                do {
                    let (body, resp) = try await post(McpProbe.initialize, session: nil)
                    let code = resp?.statusCode ?? 0
                    result = code == 401 || code == 403 ? .needsLogin : McpProbe.parse(body) ?? .failed("HTTP \(code)")
                    if case .ok = result {
                        let sid = resp?.value(forHTTPHeaderField: "Mcp-Session-Id")
                        _ = try? await post(McpProbe.initialized, session: sid)
                        if let (b, _) = try? await post(McpProbe.toolsList, session: sid) { tools = McpProbe.parseTools(b) ?? [] }
                    }
                } catch { result = .failed(error.localizedDescription) }
                let r = result, ts = tools
                await MainActor.run { done(r, ts, Date().timeIntervalSince(started), "") }
            }
            return
        }
        let (env, args) = McpProbe.argv(cmd)
        guard let exe = args.first else { done(.failed("порожня команда"), [], 0, ""); return }
        Task.detached(priority: .userInitiated) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            p.arguments = args
            var e = ProcessInfo.processInfo.environment
            e["PATH"] = (e["PATH"] ?? "") + ":/opt/homebrew/bin:/usr/local/bin"
            env.forEach { e[$0.key] = $0.value }
            p.environment = e
            let inp = Pipe(), out = Pipe(), errPipe = Pipe()
            p.standardInput = inp; p.standardOutput = out; p.standardError = errPipe
            Shell.noSigPipe(inp)
            final class Log: @unchecked Sendable { var text = ""; let lock = NSLock() }
            let log = Log()
            errPipe.fileHandleForReading.readabilityHandler = { h in
                let s = String(decoding: h.availableData, as: UTF8.self)
                log.lock.lock(); if log.text.count < 20_000 { log.text += s }; log.lock.unlock()
            }
            do { try p.run() } catch {
                await MainActor.run { done(.failed("не запускається «\(exe)»"), [], 0, "") }; return
            }
            try? inp.fileHandleForWriting.write(contentsOf: Data((McpProbe.initialize + "\n").utf8))   // сервер міг уже впасти — без винятку
            var buf = ""
            var result: McpProbe.Result?
            var tools: [McpProbe.Tool]?
            var deadline = Date().addingTimeInterval(15)
            while tools == nil, Date() < deadline, p.isRunning {
                let d = out.fileHandleForReading.availableData
                if d.isEmpty { try? await Task.sleep(nanoseconds: 200_000_000); continue }
                buf += String(decoding: d, as: UTF8.self)
                if result == nil, let r = McpProbe.parse(buf) {
                    result = r
                    guard case .ok = r else { break }
                    // Відповів — питаємо, що вміє (ще до 8 с).
                    try? inp.fileHandleForWriting.write(contentsOf: Data((McpProbe.initialized + "\n" + McpProbe.toolsList + "\n").utf8))
                    deadline = Date().addingTimeInterval(8)
                }
                if result != nil { tools = McpProbe.parseTools(buf) }
            }
            if p.isRunning { p.terminate() }
            errPipe.fileHandleForReading.readabilityHandler = nil
            let final = result ?? (Date() >= deadline ? .failed("не запустився за 15 с") : .failed("процес завершився без відповіді"))
            let ts = tools ?? []
            log.lock.lock(); let errText = log.text; log.lock.unlock()
            let secs = Date().timeIntervalSince(started)
            await MainActor.run { done(final, ts, secs, errText) }
        }
    }

    /// SET-03c «Відʼєднати»: config.json за планом, токен з Keychain, свій сервер — `claude mcp remove --scope user`.
    /// Помилку CLI повертаємо, але config і Keychain уже прибрано (збір його більше не читає).
    func disconnectSource(_ d: SourceDisconnect, done: @escaping (String?) -> Void) {
        updateConfig { d.apply(&$0) }
        if d.deleteSecret, let it = Secrets.list().first(where: { $0.source == d.name }) { Secrets.delete(it) }
        // SET-03e: свій сервер Telegram — разом із сесією прибираємо і API ID/hash та ім'я входу; список чатів лишається.
        if d.removesMcp, d.name == TelegramSetup.serverName {
            Secrets.list().filter { $0.source == TelegramSetup.apiSource }.forEach(Secrets.delete)
            defaults.removeObject(forKey: "telegramUser")
        }
        guard d.removesMcp, let claude = agent.claudePath else { refreshMcp(); done(nil); return }
        let args = [claude.path] + d.removeArgs
        let cwd = lebase.root
        let env = agent.cliEnv
        Task.detached(priority: .userInitiated) {
            let r = try? Shell.run(args, cwd: cwd, env: env)
            await MainActor.run {
                self.refreshMcp()
                done(r?.ok == true ? nil : ((r?.stderr.trimmed).flatMap { $0.isEmpty ? nil : $0 } ?? "claude mcp remove не вдалося"))
            }
        }
    }

    /// Нова сфера: порожня секція у tasks.md (перед «Закрито»), якщо її ще немає. Заголовок — назва сфери
    /// (`Sphere.sectionTitle`: «## Університет»), якщо з неї розбором виходить той самий код; інакше — код.
    func addSphereSection(_ p: ProjectCode, title: String? = nil) {
        guard tasks?.section(.project(p, notMine: false)) == nil else { return }
        let header = title.map { ProjectCode.fromTitle($0) == p ? $0 : p.tasksSectionTitle } ?? p.tasksSectionTitle
        mutateTasks({ doc in
            var lines = doc.lines
            let block = ["## \(header)", ""]
            if let closed = doc.section(.closed) { lines.insert(contentsOf: block, at: closed.headerLine) }
            else { if !(lines.last ?? "").trimmed.isEmpty { lines.append("") }; lines.append(contentsOf: block) }
            return lines
        }) { [weak self] in self?.pending.added += 0; self?.pending.config += 1 }
    }

    /// Правила збору змінено руками в налаштуваннях — у коміт пакетом.
    func zvodkaRulesSaved(quiet: Bool = false) {
        pending.zvodka += 1
        scheduleCommit()
        if !quiet { showToast("Правила збору збережено") }   // список правил (SET-04c) зберігає кожну правку сам — без тосту
    }

    /// Профіль аппки при старті: вимкнути синхронізовані плагіни і один раз перенести user-scope MCP-сервери
    /// (свої джерела, додані аппкою) з типового профілю Claude Code — інакше Збір їх у новому профілі не побачить.
    func prepareAppProfile() {
        guard let dir = agent.activeAppProfile else { returnAppProfileSources(); return }
        AppProfile.ensurePluginsOff(dir: dir)
        let key = "appProfileMcpMigrated:" + dir
        guard !defaults.bool(forKey: key) else { return }
        let env = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { AppProfile.expand($0) }
        let source = env.map { $0 + "/.claude.json" } ?? (NSHomeDirectory() + "/.claude.json")
        let target = dir + "/.claude.json"
        if source != target,
           let m = AppProfile.mergedMcpServers(from: FileManager.default.contents(atPath: source),
                                               into: FileManager.default.contents(atPath: target)) {
            // .claude.json може містити токени в env серверів — лише власнику, як у самого Claude Code.
            if (try? m.data.write(to: URL(fileURLWithPath: target), options: .atomic)) != nil {
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target)
            }
        }
        defaults.set(true, forKey: key)
    }

    /// Основний профіль знову типовий (12.11, `AgentTrim`): свої джерела, які аппка встигла додати в профіль аппки
    /// (Telegram, «Свій MCP-сервер»), — в основний, один раз, через `claude mcp add-json --scope user` (файл профілю
    /// сама не правлю: його пише й термінальний Claude Code). Чого в основному вже є — не чіпаю.
    private func returnAppProfileSources() {
        guard let claude = agent.claudePath else { return }
        let raw = agent.appProfileDir.trimmed
        let dir = AppProfile.expand(raw.isEmpty ? AppProfile.defaultDir : raw)
        let env = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"].map { AppProfile.expand($0) }
        let main = env.map { $0 + "/.claude.json" } ?? (NSHomeDirectory() + "/.claude.json")
        guard main != dir + "/.claude.json" else { return }
        // Позначка — на пару «звідки → куди»: аппка, запущена з термінала з чужим CLAUDE_CONFIG_DIR (12.11 — із сесії
        // Claude Code), не має закрити перенесення для звичайного запуску.
        let key = "appProfileMcpReturned:" + dir + "→" + main
        guard !defaults.bool(forKey: key) else { return }
        let missing = AppProfile.missingMcpServers(from: FileManager.default.contents(atPath: dir + "/.claude.json"),
                                                   in: FileManager.default.contents(atPath: main))
        defaults.set(true, forKey: key)
        guard !missing.isEmpty else { return }
        let cwd = lebase.root
        Task.detached(priority: .utility) {
            for m in missing { _ = try? Shell.run([claude.path, "mcp", "add-json", "--scope", "user", m.name, m.json], cwd: cwd, env: [:]) }
            await MainActor.run { self.refreshMcp() }
        }
    }

    /// Конектори за задачею (`AgentConnectors`, `agent.md`): збір — лише увімкнені в «Джерелах», синк модуля — згадані
    /// в його маніфесті, порядок хвостів і Inbox — без MCP, решта — підключені. Список серверів ще не знаємо — нічого не прибираємо.
    func disallowedConnectors(for job: AgentJobKind) -> [String] { connectors(for: job).disallow }

    /// Що хід бачить з MCP: набір за задачею, заборонені інструменти і сервери, які йому можуть знадобитись
    /// (від них залежить, які плагіни лишити — `AgentTrim`). Список серверів ще не знаємо — набір є, решта порожня.
    func connectors(for job: AgentJobKind) -> (scope: AgentConnectors.Scope, disallow: [String], needed: Set<String>?) {
        guard let servers = mcpServers, !servers.isEmpty else {
            return (AgentConnectors.scope(for: job, collect: [], moduleSources: nil), [], nil)
        }
        // Відповідь у сесію — тими ж конекторами, що й запуск, з якого сесія почалась (відповідь у розмову модуля — як модуль).
        if case .reply(let sid, _) = job, let origin = AgentConversations.sessionOrigin(sid, in: agent.runs.map(\.record) + agent.history),
           origin.kind != job {
            if case .reply = origin.kind {} else { return connectors(for: origin.kind) }
        }
        let collect = Set(servers.filter { srv in
            SourcesSettings.collects(srv, config.sources.first { $0.name == srv.name })
        }.map(\.name))
        func described(_ m: ModuleManifest?) -> [String] { [m?.sync?.source, m?.sync?.prompt, m?.name, m?.description].compactMap { $0 } }
        var moduleSources: Set<String>?
        switch job {
        case .custom(let p):
            if let id = ModuleSync.moduleId(inPrompt: p) {
                let m = modules.first { $0.folder == id }?.manifest
                moduleSources = AgentConnectors.mentioned(in: described(m).joined(separator: " "), servers: servers)
            }
        case .moduleChange(let id, _, let prompt):
            // Запит — перший рядок промпту зміни; джерела модуля — з маніфесту.
            let m = modules.first { $0.folder == id }?.manifest
            let text = described(m) + [ModuleProposal.request(fromPrompt: prompt) ?? ""]
            moduleSources = AgentConnectors.mentioned(in: text.joined(separator: " "), servers: servers)
        case .moduleCreate(let t, _, _, _):
            // Уся розмова: мої повідомлення і відповіді агента («?? Підключити Google Таблиці?» → «так»).
            let turns = moduleCreation?.turns ?? []
            let text = turns.flatMap { turn -> [String] in
                guard case .moduleCreate(let mine, _, _, _) = turn else { return [] }
                return [mine, runRecord(for: turn)?.resultText ?? ""]
            } + [t]
            moduleSources = AgentConnectors.mentioned(in: text.joined(separator: " "), servers: servers)
        default: break
        }
        let scope = AgentConnectors.scope(for: job, collect: collect, moduleSources: moduleSources)
        var off = AgentConnectors.disallowed(servers, scope: scope)
        if job.isZvodka { off += AgentConnectors.skippedTools(config.sources) }   // SET-03r: «брати в збір» без галочки
        return (scope, off, AgentTrim.neededServers(servers, scope: scope))
    }

    /// Те, що відповів `claude mcp list`; `mcpServers` — це ж, але так, як побачить агент (з API-ключем — без claude.ai).
    private var mcpRaw: [McpServer]?
    /// Перерахувати `mcpServers` після перевірки або зміни «На чому працює».
    func applyMcpAccess() {
        guard let raw = mcpRaw else { return }
        mcpServers = McpServer.asAgentSees(raw, usesApiKey: agent.useApiKey && Secrets.exists(source: "anthropic"))
    }

    /// `claude mcp list` у фоні (кілька секунд: перевіряє кожен сервер) — тим профілем, яким іде агент.
    func refreshMcp() {
        guard let claude = agent.claudePath, !mcpChecking else { return }
        mcpChecking = true
        let cwd = lebase.root
        let env = agent.cliEnv
        Task.detached(priority: .utility) {
            let r = try? Shell.run([claude.path, "mcp", "list"], cwd: cwd, env: env)
            let list = McpServer.parseList((r?.stdout ?? "") + "\n" + (r?.stderr ?? ""))
            await MainActor.run { self.mcpRaw = list; self.applyMcpAccess(); self.mcpChecking = false }
        }
    }

    /// Для menu bar: найближчі дедлайни.
    var deadlineTasks: [TaskItem] {
        visibleSections(todayOnly: false)
            .flatMap(\.items)
            .filter { $0.deadline?.date != nil }
            .sorted { ($0.deadline!.date!) < ($1.deadline!.date!) }
    }

    /// Події календаря на сьогодні, що ще попереду, з урахуванням фільтра проєкту (для menu bar).
    func upcomingEvents(now: Date = Date()) -> [CalendarFile.Event] {
        guard let day = calendar?.days.first(where: { DateFormats.isoDay.date(from: $0.date).map(Calendar.local.isDateInToday) ?? false }) else { return [] }
        let nowHM = DateFormats.HHmm.string(from: now)
        return day.events.filter { e in
            passesProjectFilter(e.project) && (e.time.map { $0.count == 4 ? "0" + $0 : $0 } ?? "99:99") >= nowHM
        }
    }

    /// Підпис активного фільтра проєкту: «тільки Work» / «shop» / nil.
    var projectFilterLabel: String? {
        if onlyFocus { return focusLabel }
        return projectFilter.map(sphereTitle)
    }

    /// `lebase://run/zvodka` (LaunchAgent або будь-яке посилання): один Збір на слот розкладу (`linkTriggerAllowed`).
    func runZvodkaFromLink(dev: Bool) {
        let now = Date()
        guard dev || agent.schedule.linkTriggerAllowed(now: now, lastRun: zvodka?.ranAt, lastLinkSlot: lastLinkZvodkaSlot) else {
            NSLog("Lebase: run/zvodka з посилання пропущено — не час розкладу або збір для цього слота вже був")
            return
        }
        lastLinkZvodkaSlot = agent.schedule.lastSlot(before: now.addingTimeInterval(60))
        runZvodka(trigger: .schedule)
    }

    /// «При відкритті Mac, якщо пропущено»: Mac спав чи був вимкнений у час збору — запустити один раз, коли прокинувся.
    func catchUpZvodka() {
        // Розкладу в пісочниці, з --lebase і в dev-збірці немає — «наздоганяти» нічого (20.11: у тестовій базі сам став
        // у чергу Збір, що читав би справжні джерела).
        let bundle = Bundle.main.bundlePath
        guard !(isSandbox || CommandLine.arguments.contains("--lebase") || bundle.contains("/.build/")) else { return }
        guard defaults.object(forKey: "zvodkaCatchUp") as? Bool ?? true, agent.isAvailable, network.isOnline,
              let slot = agent.schedule.lastSlot(before: Date()) else { return }
        let last = zvodka?.ranAt ?? .distantPast
        guard last < slot, Date().timeIntervalSince(slot) < 12 * 3600,
              !agent.queue.contains(where: \.isZvodka), !(agent.current?.kind.isZvodka ?? false) else { return }
        runZvodka(trigger: .schedule, from: .catchUp(DateFormats.HHmm.string(from: slot)))
    }

    var lastZvodkaLabel: String? {
        guard let d = zvodka?.ranAt else { return nil }
        if Calendar.local.isDateInToday(d) { return "Останній збір \(DateFormats.HHmm.string(from: d))" }
        return "Останній збір \(DateFormats.ddMM.string(from: d)) \(DateFormats.HHmm.string(from: d))"
    }
}

import Combine

// MARK: - Перевірка при запуску

extension AppModel {
    /// Чи вистачає аппці всього (`HealthCheck` у ядрі): при запуску, зміні бази, після виправлення і з Налаштувань → Загальне.
    /// `force` — «Перевірити ще раз»: профілі перевіряються наново, без кешу на хвилину.
    func runHealthCheck(force: Bool = false) {
        let root = lebase.root
        let claude = agent.claudePath ?? ClaudeCLI.locate()
        let apiKey = agent.useApiKey
        let sch = agent.schedule
        let bundle = Bundle.main.bundleURL.path
        // Dev-збірка (.build/) і пісочниця свідомо не та копія, що в розкладі — не тривожимо.
        let scheduleApplies = !(isSandbox || CommandLine.arguments.contains("--lebase") || bundle.contains("/.build/"))
        // Профілі, якими реально йде агент: типовий (сфери без свого профілю + Збір) і `configDirs` активних сфер.
        var byDir: [String: [String]] = [:]
        var defaultSpheres: [String] = []
        for s in spheres where !s.isArchived {
            if let d = agent.configDir(for: s.code) { byDir[d, default: []].append(s.title) } else { defaultSpheres.append(s.title) }
        }
        // Типовий для аппки — профіль аппки, якщо ним ідемо (`activeAppProfile`), інакше типовий Claude Code.
        let profileList: [(String?, [String])] = [(agent.activeAppProfile, defaultSpheres)] + byDir.keys.sorted().map { ($0, byDir[$0] ?? []) }
        let runsKey = root.path
        let declined = (defaults.stringArray(forKey: "healthRunsDeclined") ?? []).contains(runsKey)
        let fixedAt = (defaults.dictionary(forKey: "healthRunsAutoFixed") as? [String: Double])?[runsKey].map(Date.init(timeIntervalSince1970:))
        healthChecking = true
        let claudeLatest = ClaudeUpdater.cached?.version
        // Найновіша версія Claude Code — раз на добу, у фоні; змінилась — перевірити ще раз.
        if claude != nil { ClaudeUpdater.refreshIfDue { [weak self] in self?.runHealthCheck() } }
        let devBuild = URLRoutePolicy.isDevBuild(bundlePath: Bundle.main.bundlePath, arguments: CommandLine.arguments)
        Task.detached {
            var f = HealthFacts.gather(root: root)
            f.devBuild = devBuild
            f.claudeFound = claude != nil
            if let claude {
                let local = ClaudeUpdater.localFacts(claude: claude)
                f.claudeVersion = local.version; f.claudeInstall = local.install; f.claudeLatest = claudeLatest
            }
            f.usesApiKey = apiKey
            if let claude, !apiKey {
                f.profiles = profileList.map { dir, names in
                    if !force, var c = ProfileAuthCache.shared.get(dir) { c.spheres = names; return c }
                    let p = ProfileAuth.check(claude: claude, dir: dir, spheres: names)
                    ProfileAuthCache.shared.set(p)
                    return p
                }
            }
            // Єдине автовиправлення: `.lebase/runs/` у `.gitignore` — файл аппки, без коміту, з «Відкотити».
            var autoFixed = fixedAt
            if f.isGitRepo, !f.runsIgnored, !declined {
                let u = root.appendingPathComponent(".gitignore")
                let text = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
                if (try? HealthCheck.ignoringRuns(text).write(to: u, atomically: true, encoding: .utf8)) != nil {
                    f.runsIgnored = (try? Shell.run(["git", "check-ignore", "-q", ".lebase/runs/probe.jsonl"], cwd: root))?.ok ?? false
                    if f.runsIgnored { autoFixed = Date() }
                }
            }
            if let d = autoFixed, f.runsIgnored, Date().timeIntervalSince(d) < 7 * 86400 { f.runsAutoFixedAt = d } else { autoFixed = nil }
            if f.isGitRepo, !f.gitIdentity { f.identityPrefill = GitIdentityPrefill.suggest(current: f.gitName, email: f.gitEmail) }
            f.scheduleApplies = scheduleApplies
            f.scheduleEnabled = sch.enabled && !sch.times.isEmpty
            if f.scheduleEnabled, scheduleApplies {
                let plist = (try? String(contentsOf: LaunchAgent.plistURL, encoding: .utf8)) ?? ""
                f.scheduleInstalled = plist.contains(bundle)
            }
            let facts = f
            let fixedStamp = autoFixed
            await MainActor.run {
                var g = facts
                g.accessibility = Permissions.accessibilityGranted
                g.zvodkaSourcesEmpty = self.zvodkaSourcesEmpty
                if self.debugReadOnlyOn { g.formatVersion = LebaseFormat.current + 1 }
                var rec = self.defaults.dictionary(forKey: "healthRunsAutoFixed") as? [String: Double] ?? [:]
                rec[runsKey] = fixedStamp?.timeIntervalSince1970
                self.defaults.set(rec, forKey: "healthRunsAutoFixed")
                self.health = HealthCheck.evaluate(g)
                // Відкладення, що вже не діють (строк минув, проблема зникла чи змінилась), — забути.
                if let sn = self.healthSnooze {
                    let p = sn.pruned(for: self.health, today: DateFormats.isoDay.string(from: Date()))
                    if p != sn { self.healthSnooze = p.entries.isEmpty ? nil : p }
                }
                self.healthCheckedAt = Date()
                self.healthChecking = false
            }
        }
    }

    var healthProblems: [HealthItem] { health.filter { $0.level != .ok }.sorted { $0.level > $1.level } }
    /// Блокери — смуга на «Сьогодні» (ST-40).
    var healthBlockers: [HealthItem] { HealthCheck.blockers(health) }
    /// Попередження без «Пізніше» — у чип шапки.
    var healthVisibleWarnings: [HealthItem] {
        HealthCheck.visibleWarnings(health, snooze: healthSnooze, today: DateFormats.isoDay.string(from: Date()))
    }

    /// «Пізніше» (ST-40a) — лише попередження: завтра / через тиждень / до нової версії; блокери не ховаються.
    func snoozeHealth(_ item: HealthItem, _ kind: HealthSnooze.Kind) {
        healthSnooze = (healthSnooze ?? HealthSnooze()).snoozing(item, kind)
    }

    func unsnoozeHealth(_ item: HealthItem) {
        healthSnooze = healthSnooze?.unsnoozing(item.id)
    }

    /// Поля «Імʼя / Пошта» в рядку «Git не знає, хто комітить» → `git config` у базі (лише для цієї бази).
    func saveGitIdentity(name: String, email: String) {
        let root = lebase.root
        let n = name.trimmed, e = email.trimmed
        guard !n.isEmpty, !e.isEmpty else { return }
        let a = try? Shell.run(["git", "config", "user.name", n], cwd: root)
        let b = try? Shell.run(["git", "config", "user.email", e], cwd: root)
        if a?.ok == true, b?.ok == true {
            showToast("Записав у git config бази: \(n) <\(e)>")
            // ST-40a: картка на «Сьогодні» 3 с зелена «Виправлено» і зникає.
            healthJustFixed = "історія змін знає, хто ти: \(n) <\(e)>"
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in self?.healthJustFixed = nil }
        }
        else { self.error = .git("git config: " + (a?.stderr ?? "") + (b?.stderr ?? "")) }
        runHealthCheck()
    }

    // MARK: Скіл Збору (SET-04d)

    /// Свій скіл Збору в базі (інакше — вбудований); на основі якої версії.
    var zvodkaOwnSkill: Bool { ZvodkaSkill.hasOwn(lebase: lebase.root) }
    var zvodkaOwnBasedOn: Int? {
        (try? String(contentsOf: lebase.root.appendingPathComponent(ZvodkaSkill.basePath), encoding: .utf8)).flatMap(ZvodkaSkill.basedOn)
    }
    /// «Вбудований оновився до vN» — свій скіл на старішій версії і людина не сказала «Лишити як є» для цієї версії.
    var zvodkaUpdateOffer: Int? {
        guard zvodkaOwnSkill, let b = zvodkaOwnBasedOn, b < ZvodkaSkill.version,
              defaults.integer(forKey: "zvodkaSkillKeep") < ZvodkaSkill.version else { return nil }
        return ZvodkaSkill.version
    }
    func keepZvodkaSkill() { defaults.set(ZvodkaSkill.version, forKey: "zvodkaSkillKeep"); objectWillChange.send() }

    /// Поточний скіл людини (свій у базі) або копія вбудованого — від нього рахується різниця.
    var zvodkaSkillCurrent: String {
        (try? String(contentsOf: lebase.root.appendingPathComponent(ZvodkaSkill.basePath), encoding: .utf8)) ?? ZvodkaSkill.copyForBase
    }

    /// SET-04d (2): чернетка правки з агентом — текст і запит; nil — немає.
    var zvodkaSkillDraft: (request: String, text: String)? {
        guard let t = try? String(contentsOf: lebase.root.appendingPathComponent(ZvodkaSkill.draftPath), encoding: .utf8) else { return nil }
        return (defaults.string(forKey: "zvodkaSkillDraftRequest") ?? "", t)
    }

    /// Хід агента над чернеткою ще в черзі чи йде.
    var zvodkaSkillDraftBusy: Bool {
        let mine: (AgentJobKind) -> Bool = {
            if case .custom(let p) = $0 { return p.hasPrefix(ZvodkaSkillPrompts.marker) && p.contains(ZvodkaSkill.draftPath) }
            return false
        }
        return agent.runs.contains { mine($0.record.kind) } || agent.queue.contains(where: mine)
    }

    /// Відповідь агента з останнього ходу над чернеткою (2–3 рядки «що змінив»).
    var zvodkaSkillDraftReply: String? {
        agent.history.first { r in
            if case .custom(let p) = r.kind { return p.hasPrefix(ZvodkaSkillPrompts.marker) && p.contains(ZvodkaSkill.draftPath) }
            return false
        }?.resultText
    }

    /// «Правити з агентом…» (SET-04d (2), 20.11): копія твого скіла (або вбудованого) — у чернетку поза git, агент править її;
    /// у картці — відповідь, «+6 −1», «Показати зміни / Відкинути / Прийняти». У базу й коміт — лише «Прийняти».
    /// `adapt` — «Адаптувати з агентом»: те саме, але агент переносить зміни нового вбудованого.
    func editZvodkaSkill(_ request: String, adapt: Bool = false) {
        let u = lebase.root.appendingPathComponent(ZvodkaSkill.draftPath)
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        // Друга правка поспіль — поверх чернетки, якщо вона ще не прийнята.
        let base = zvodkaSkillDraft?.text ?? zvodkaSkillCurrent
        guard (try? base.write(to: u, atomically: true, encoding: .utf8)) != nil else { return }
        let prev = defaults.string(forKey: "zvodkaSkillDraftRequest").flatMap { $0.isEmpty ? nil : $0 }
        let req = adapt ? "адаптувати до вбудованого v\(ZvodkaSkill.version)" : request.trimmed
        defaults.set(zvodkaSkillDraft != nil && prev != nil && base != zvodkaSkillCurrent ? prev! + "; " + req : req, forKey: "zvodkaSkillDraftRequest")
        agent.enqueue(.custom(prompt: adapt ? ZvodkaSkillPrompts.adaptDraft() : ZvodkaSkillPrompts.editDraft(request)), from: .settings)
        objectWillChange.send()
    }

    /// «Прийняти»: чернетка стає своїм скілом у базі — один коміт.
    func acceptZvodkaSkillDraft() {
        guard let d = zvodkaSkillDraft else { return }
        let root = lebase.root, u = root.appendingPathComponent(ZvodkaSkill.basePath)
        let first = !zvodkaOwnSkill
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? d.text.write(to: u, atomically: true, encoding: .utf8)) != nil else { return }
        _ = try? Git.commit(paths: [ZvodkaSkill.basePath],
                            message: first ? "збір: свій скіл у базі на основі вбудованого v\(ZvodkaSkill.version)" : "збір: скіл — \(String(d.request.prefix(60)))",
                            repo: root)
        discardZvodkaSkillDraft()
        showToast("Скіл Збору змінено — наступний збір піде за ним")
        runHealthCheck()
    }

    func discardZvodkaSkillDraft() {
        try? FileManager.default.removeItem(at: lebase.root.appendingPathComponent(ZvodkaSkill.draftPath))
        defaults.removeObject(forKey: "zvodkaSkillDraftRequest")
        objectWillChange.send()
    }

    /// «Показати зміни» — чернетка проти поточного скіла; «Порівняти» (SET-04d (4)) — твій скіл проти нового вбудованого.
    func showZvodkaSkillDiff(compareBuiltin: Bool = false) {
        let d = compareBuiltin ? TextDiff.make(old: zvodkaSkillCurrent, new: ZvodkaSkill.copyForBase)
                               : TextDiff.make(old: zvodkaSkillCurrent, new: zvodkaSkillDraft?.text ?? zvodkaSkillCurrent)
        DiffWindow.show(title: compareBuiltin ? "Скіл збору · твій → вбудований v\(ZvodkaSkill.version)" : "Скіл збору · зміни агента",
                        text: d.isEmpty ? "Різниці немає." : d.text)
    }

    /// «Повернути вбудований…»: свій скіл з бази прибрати (в історії git лишається).
    func restoreBuiltinZvodka() {
        let root = lebase.root
        let dir = root.appendingPathComponent(ZvodkaSkill.basePath).deletingLastPathComponent()
        let skill = root.appendingPathComponent(ZvodkaSkill.basePath)
        try? FileManager.default.removeItem(at: skill)
        if ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).isEmpty { try? FileManager.default.removeItem(at: dir) }
        _ = try? Git.commit(paths: [ZvodkaSkill.basePath], message: "збір: повернуто вбудований скіл", repo: root)
        showToast("Збір іде за вбудованим скілом v\(ZvodkaSkill.version)")
        objectWillChange.send()
        runHealthCheck()
    }

    /// «Адаптувати з агентом»: агент переносить зміни нової версії вбудованого у свій скіл людини.
    func adaptZvodkaSkill() {
        guard zvodkaOwnSkill else { return }
        editZvodkaSkill("", adapt: true)
    }

    func fixHealth(_ item: HealthItem) {
        guard let fix = item.fix else { return }
        let root = lebase.root
        switch fix {
        case .chooseBase: SettingsOpener.open(section: .base)
        case .onboarding: OnboardingController.shared.show()
        case .gitInit:
            _ = try? Shell.run(["git", "init", "-b", "main"], cwd: root)
        case .gitIdentity:
            // Поля з підстановкою — у Налаштування → Загальне → «Стан аппки» (ST-41).
            SettingsOpener.open(section: .general)
            return
        case .ignoreRuns:
            // Лише дописати рядок у .gitignore; не комітимо — там можуть бути твої незакомічені правки.
            let u = root.appendingPathComponent(".gitignore")
            let text = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
            try? HealthCheck.ignoringRuns(text).write(to: u, atomically: true, encoding: .utf8)
            defaults.set((defaults.stringArray(forKey: "healthRunsDeclined") ?? []).filter { $0 != root.path }, forKey: "healthRunsDeclined")
            showToast(".lebase/runs/, queue.json і stats.json додано в .gitignore — лише на цьому Mac")
        case .revertIgnoreRuns:
            let u = root.appendingPathComponent(".gitignore")
            let text = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
            try? HealthCheck.unignoringRuns(text).write(to: u, atomically: true, encoding: .utf8)
            // Відкотив — сам більше не дописую; лишається попередження з кнопкою «Додати в .gitignore».
            defaults.set((defaults.stringArray(forKey: "healthRunsDeclined") ?? []).filter { $0 != root.path } + [root.path], forKey: "healthRunsDeclined")
            var rec = defaults.dictionary(forKey: "healthRunsAutoFixed") as? [String: Double] ?? [:]
            rec[root.path] = nil
            defaults.set(rec, forKey: "healthRunsAutoFixed")
        case .updateClaude: updateClaude(); return
        case .updateApp: Updater.shared.checkNow(); SettingsOpener.open(section: .updates); return
        case .zvodkaSources: SettingsOpener.open(section: .zvodka); return
        case .installClaude: OnboardingController.shared.show(); OnboardingController.shared.model.draft.step = 1; OnboardingController.shared.model.screen = .steps
        case .login:
            // Вхід саме в профіль, що не увійшов: той самий CLAUDE_CONFIG_DIR, що в агента цієї сфери.
            if let dir = item.profileDir {
                PauseBanner.openLoginCommand("CLAUDE_CONFIG_DIR=\(ShellQuote.sh(dir)) claude auth login")
            } else { PauseBanner.openLoginCommand("claude auth login") }
        case .reinstallSchedule:
            do { try agent.applySchedule(agent.schedule) } catch { self.error = .git("Розклад: \(error.localizedDescription)") }
        case .accessibility: Permissions.requestAccessibility(); Permissions.openAccessibilitySettings()
        case .adaptZvodka: adaptZvodkaSkill()
        case .openZvodka: SettingsOpener.open(section: .zvodka)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { self.runHealthCheck(force: fix == .login) }
    }
}

/// Запит модуля до агента, що чекає рішення людини (`ModuleAgentAsk`, MOD-21). `decide` — рівно один раз.
struct ModuleAgentRequest: Identifiable {
    let id = UUID()
    let module: String
    var icon: String? = nil
    /// `origin: import` — « · імпорт» у чипі, «Не питати» немає (MOD-21a).
    var imported = false
    /// Чи показувати «Не питати для «<назва>»» — `ModuleAgentAsk.canTrust`.
    var canTrust = false
    let text: String
    /// Що просить модуль: задачу агенту (`lebase.agent`) чи новий рядок у Хвостах (`lebase.tasks.propose`, v1.1) зі сферою.
    enum Purpose { case agent, task(String?) }
    var purpose: Purpose = .agent
    /// `trust` — людина відмітила «Не питати» (лише з `ok`).
    let decide: (_ ok: Bool, _ trust: Bool) -> Void
}

extension AppModel {
    func answerModuleAgent(_ ok: Bool, trust: Bool = false) {
        guard let r = moduleAgentAsk else { return }
        moduleAgentAsk = nil
        r.decide(ok, ok && trust)
        // MOD-21b: пропозиція задачі агента не запускає — свій тост «Задача → Сфера · Скасувати» дає `addTask`, не перекриваємо.
        if ok, case .agent = r.purpose {
            showToast(agent.isRunning ? "Задача модуля «\(r.module)» — у черзі агента" : "Агент узявся за задачу модуля «\(r.module)»")
        }
    }
}
