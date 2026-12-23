import AppKit
import ZvodCore

/// Agent Runner: `claude -p … --output-format stream-json --verbose` у cwd lebase, один запуск за раз, решта в черзі.
/// Стрім пишеться в `.lebase/runs/<id>.jsonl` як є; UI бачить лише текст, виклики інструментів і результат.
@MainActor
final class AgentRunner: ObservableObject {
    struct LiveLine: Identifiable, Equatable {
        enum Kind { case text, tool, toolError, info, error }
        let id: Int
        let kind: Kind
        let text: String
    }

    /// Запуск, після якого в репо є зміни, а рішення «закомітити / відкинути» ще не ухвалене. Поки він є, черга стоїть.
    struct Pending: Equatable {
        var run: AgentRunRecord
        var changes: RunChanges
        var baseline: [String]
    }

    /// Запуск, що зараз працює: запис і стенограма наживо.
    struct ActiveRun: Identifiable, Equatable {
        var record: AgentRunRecord
        var live: [LiveLine]
        /// Збір: джерела, про які скіл сказав «[джерело прочитано] …» (ім'я → нових); стенограма обрізається, це — ні.
        var zvodkaRead: [String: Int] = [:]
        /// MAIN-10c: що прочитано по джерелу («214 повідомлень») — з «· прочитав: …» у тому ж рядку.
        var zvodkaReadText: [String: String] = [:]
        /// MAIN-02k «ПИШЕ ЗАРАЗ»: файли бази, які хід уже записав (Edit / Write), за порядком.
        var written: [String] = []
        var id: String { record.id }
    }

    /// Усе, що треба процесу запуску, але не UI.
    private final class RunContext {
        /// Файл одноразового дозволу на дію назовні (`ExternalApproval`) для цього ходу.
        var approvalFile: String?
        var process: Process?
        var runFile: URL?
        var buffer = Data()
        var stderrText = ""
        var stopRequested = false
        var result: AgentResult?
        var written: Set<String> = []
        var tools = 0
        /// Хто запустив збір — у повідомлення коміту (`sync-history.md`).
        var zvodkaTrigger: ZvodkaTrigger = .schedule
    }

    @Published private(set) var runs: [ActiveRun] = []
    /// Який із паралельних запусків показувати у вкладці «Агент» (nil — перший).
    @Published var focusedRunId: String?
    /// Стенограма останнього завершеного запуску — лишається на екрані після кінця.
    @Published private(set) var lastLive: [LiveLine] = []
    /// Черга; кожна зміна — у `.lebase/queue.json` (переживає перезапуск, див. `AgentQueueFile`).
    @Published private(set) var queue: [AgentJobKind] = [] { didSet { persistQueue() } }
    /// Звідки прийшли задачі черги (MAIN-04c, `AgentJobOrigin`); міняється разом із `queue`.
    private(set) var origins: [AgentQueueEntry] = []
    func origin(of job: AgentJobKind) -> AgentJobOrigin? { AgentQueueEntry.origin(of: job, in: origins) }
    @Published private(set) var history: [AgentRunRecord] = []
    @Published private(set) var pending: Pending?
    @Published private(set) var selected: AgentRunRecord?
    @Published private(set) var selectedLines: [LiveLine] = []
    @Published var draftPrompt = ""
    @Published var draftReply = ""
    @Published var draftCommitMessage = ""
    @Published var lastError: String?
    @Published private(set) var busyLabel: String?
    /// Агент на паузі через ліміт (макет «Агент: ліміти»): черга стоїть, задачі не губляться.
    @Published private(set) var limit: AgentLimit?
    /// SET-06c: профілі сфер, що не увійшли, — їхні задачі стоять, решта черги йде далі. Знімається перевіркою входу.
    @Published private(set) var blockedProfiles: Set<String> = []
    /// Мережа є (ставить AppModel з NWPathMonitor). Без неї черга чекає, нічого не запускається.
    @Published var isOnline = true { didSet { if isOnline && !oldValue { pump() } } }
    /// Денний ліміт запусків Lebase (0 — без ліміту) і «+10 на сьогодні».
    @Published var dailyLimit: Int { didSet { defaults.set(dailyLimit, forKey: "agentDailyLimit"); recheckDaily() } }
    @Published private(set) var dailyExtra = 0
    /// Денний ліміт у доларах з API-ключем (0 — без ліміту) і «+$5 на сьогодні» (`AgentBudget`).
    @Published var dailyLimitUSD: Double { didSet { defaults.set(dailyLimitUSD, forKey: "agentDailyLimitUSD"); recheckDaily() } }
    @Published private(set) var dailyExtraUSD: Double = 0
    /// «Інший акаунт: work» (ST-04): профіль лише для наступної задачі з голови черги. `.some(nil)` — типовий.
    private var nextConfigOverride: (job: AgentJobKind, dir: String?)?
    /// ST-04a «Перейти на work до кінця сесії»: лише в памʼяті — перезапуск аппки повертає основний профіль.
    @Published private(set) var sessionSwitch: AgentSessionSwitch?
    /// Є знімки Jira в базі (вбудоване джерело) — конституція підказує агенту читати їх.
    var hasJiraSnapshot = false
    /// MOD-06d: свій профіль модуля для запуску (nil — немає; "" — типовий; інакше папка).
    var moduleProfileFor: ((AgentJobKind) -> String?)?

    /// Що агент може (поповер «Параметри»): усе без питань / читати і писати базу / лише читати.
    @Published var access: AgentAccess { didSet { defaults.set(access.rawValue, forKey: "agentAccess") } }
    /// Зовнішні дії (Jira, Slack, листи): дозволено / лише чернетки / заборонено — інструкцією в системному промпті.
    @Published var external: AgentExternal { didSet { defaults.set(external.rawValue, forKey: "agentExternal") } }
    /// Старий перемикач налаштувань: «без запитів» = `access == .all`.
    var skipPermissions: Bool {
        get { access == .all }
        set { access = newValue ? .all : .edit }
    }
    /// Знахідки збору: `propose` — пропонувати (за замовчуванням), `auto` — певне додавати одразу.
    @Published var zvodkaMode: String = UserDefaults.standard.string(forKey: "zvodkaMode") ?? "propose" {
        didSet { defaults.set(zvodkaMode, forKey: "zvodkaMode") }
    }
    @Published var zvodkaAutocommit: Bool { didSet { defaults.set(zvodkaAutocommit, forKey: "zvodkaAutocommit") } }
    /// Інші запуски (треди, завдання, inbox) — одним комітом і push одразу після завершення, без «чекає коміту».
    @Published var agentAutocommit: Bool { didSet { defaults.set(agentAutocommit, forKey: "agentAutocommit") } }
    /// Скільки тредів можуть іти одночасно (лише з автокомітом: «чекає коміту» буває одне).
    @Published var maxParallel: Int { didSet { defaults.set(maxParallel, forKey: "agentMaxParallel"); pump() } }
    /// Профіль Claude на проєкт: код → CLAUDE_CONFIG_DIR (напр. work → ~/.claude-work, як alias cc-work).
    @Published var configDirs: [String: String] { didSet { defaults.set(configDirs, forKey: "agentConfigDirs") } }
    /// Модель для запусків (`--model`): "" — як у профілі Claude («Auto»), інакше аліас (opus, sonnet, haiku, fable).
    @Published var model: String { didSet { defaults.set(model, forKey: "agentModel") } }
    /// Профіль аппки (`AppProfile`, `agent.md` → «Профіль аппки»): ходи без свого профілю сфери йдуть `appProfileDir`
    /// з вимкненими синхронізованими плагінами. Не увійдено в нього — тихо типовим профілем, як раніше.
    /// SET-14: Лабораторія «Без моїх плагінів у Зборі й фонових» (`AgentTrim.isLean`).
    @Published var leanPlugins: Bool = UserDefaults.standard.bool(forKey: "agentLeanPlugins") { didSet { defaults.set(leanPlugins, forKey: "agentLeanPlugins") } }
    @Published var appProfile: Bool { didSet { defaults.set(appProfile, forKey: "agentAppProfile"); onProfileChanged?() } }
    @Published var appProfileDir: String { didSet { defaults.set(appProfileDir, forKey: "agentAppProfileDir") } }
    /// «Легкі задачі — Sonnet» (`AgentModelRoute`): треди, порядок хвостів, пропозиції Inbox, синк модулів.
    @Published var lightModels: Bool { didSet { defaults.set(lightModels, forKey: "agentLightModels") } }
    /// Які MCP-сервери прибрати з ходу (`AgentConnectors`, рахує AppModel з «Джерел» і маніфесту модуля).
    /// Конектори за задачею (`AppModel.connectors(for:)`): набір, заборонені інструменти, потрібні сервери.
    var connectorsFor: ((AgentJobKind) -> (scope: AgentConnectors.Scope, disallow: [String], needed: Set<String>?)?)?
    /// «Думати довше» — `--effort xhigh`.
    @Published var thinkLonger: Bool { didSet { defaults.set(thinkLonger, forKey: "agentThinkLonger") } }
    static let models: [(alias: String, title: String)] = [("", "Auto"), ("opus", "Opus"), ("sonnet", "Sonnet"), ("haiku", "Haiku"), ("fable", "Fable")]
    var modelTitle: String { Self.models.first { $0.alias == model }?.title ?? model }
    @Published var schedule: ZvodkaSchedule {
        didSet { if let d = try? JSONEncoder().encode(schedule) { defaults.set(d, forKey: "zvodkaSchedule") } }
    }

    var lebase: URL {
        didSet {
            reloadHistory()
            if oldValue != lebase { restoreQueue() }   // інша база — своя черга
        }
    }
    /// Агент працює через API-ключ Anthropic (Keychain `app.lebase.anthropic`), а не підписку Claude.
    @Published var useApiKey: Bool = UserDefaults.standard.bool(forKey: "agentUseApiKey") {
        didSet { defaults.set(useApiKey, forKey: "agentUseApiKey"); recheckDaily(); onEngineChanged?() }
    }
    /// «Про тебе» з .lebase/config.json — агент читає перед кожною задачею.
    var aboutPrompt: String?
    /// Вбудований плагін зі скілами аппки (`AgentPlugin`, `--plugin-dir`): аппка записує його при запуску, в базу скіли не кладе.
    nonisolated static let pluginDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Lebase/agent-plugin")
    nonisolated static func installPlugin() {
        do { try AgentPlugin.install(at: pluginDir) } catch { NSLog("Lebase: не вдалося записати плагін агента: \(error)") }
    }
    /// Немає (`MAIN-04b`) — задачі стоять у черзі; знайшовся (вказали шлях, «Перевірити ще раз») — черга рушає.
    var claudePath: URL? { didSet { if claudePath != nil, oldValue == nil { pump() } } }
    /// Перед стартом: аппка комітить свої галочки, щоб не змішувати їх зі змінами агента.
    var willStart: (() -> Void)?
    var onFinished: ((AgentRunRecord) -> Void)?
    /// Запуск завершився, але зміни ще не пораховані: аппка дописує відповідь у тред, щоб вона пішла в той самий коміт.
    /// Аргументи — запис і кількість викликів інструментів.
    var beforeComplete: ((AgentRunRecord, Int) -> Void)?
    /// Проєкт запуску (для профілю Claude): у треда — з файла треда.
    var projectOf: ((AgentJobKind) -> String?)?
    /// Перемкнули «Мій Claude» ↔ «API-ключ»: від цього залежить, які джерела бачить агент (`McpServer.asAgentSees`).
    var onEngineChanged: (() -> Void)?
    /// Увімкнули / вимкнули «Профіль аппки»: інший `CLAUDE_CONFIG_DIR` — інший список джерел.
    var onProfileChanged: (() -> Void)?
    /// Підсумок push після коміту запуску (`Git.sync`): AppModel показує помилку / «не відправляється» (`handleSync`).
    var onSync: ((SyncOutcome, String?) -> Void)?
    /// Хто ставить наступний збір у чергу (AppModel.runZvodka): «вручну» / «розклад» — у повідомлення коміту і скілу.
    var nextZvodkaTrigger: ZvodkaTrigger = .schedule
    /// MAIN-10c: глибина першого прогону (днів) — лише коли стану Збору ще немає; один раз.
    var nextZvodkaDepth: Int?
    /// «Чи є нове» перед Збором (AppModel, `ZvodkaPrecheck`): true — точно нічого нового, агента не запускати.
    var zvodkaNothingNew: (() -> Bool)?
    /// Хід упав на мережевій помилці, хоча NWPathMonitor каже «мережа є»: черга чекає до цього часу (`offline.md`).
    private var networkHoldUntil: Date?
    /// Хвости вимкнено в Налаштування → Модулі (ставить AppModel): агенту — заборона tasks.md і правило, Збору — `хвости=вимкнено`.
    var tailsOff = false
    /// Оновлення Claude Code (`AppModel.updateClaude`) — нових запусків не починаємо, щоб не впасти посеред `brew upgrade` (health-check.md).
    var holdForUpdate = false { didSet { if !holdForUpdate { pump() } } }
    /// MAIN-11c: чекаємо кінця ходу, щоб поставити критичне оновлення, — нові задачі черги не стартують.
    var holdForAppUpdate = false { didSet { if !holdForAppUpdate { pump() } } }
    private var networkRetries = 0

    private let defaults = UserDefaults.standard
    private var contexts: [String: RunContext] = [:]
    /// `git status` перед першим із групи одночасних запусків: брудне до нього — не наше.
    private var groupBaseline: [String]?
    private var counter = 0
    /// Коміти й підрахунок змін — строго по одному, інакше паралельні запуски ловлять index.lock.
    private let gitQueue = DispatchQueue(label: "dev.letrams.zvod.git")

    init(lebase: URL, claudePath: URL?) {
        self.lebase = lebase
        self.claudePath = claudePath
        access = AgentAccess(rawValue: defaults.string(forKey: "agentAccess") ?? "")
            ?? ((defaults.object(forKey: "agentSkipPermissions") as? Bool ?? true) ? .all : .edit)
        external = AgentExternal(rawValue: defaults.string(forKey: "agentExternal") ?? "") ?? .drafts
        zvodkaAutocommit = defaults.object(forKey: "zvodkaAutocommit") as? Bool ?? true
        agentAutocommit = defaults.object(forKey: "agentAutocommit") as? Bool ?? true
        maxParallel = defaults.object(forKey: "agentMaxParallel") as? Int ?? 3
        configDirs = defaults.dictionary(forKey: "agentConfigDirs") as? [String: String] ?? [:]
        model = defaults.string(forKey: "agentModel") ?? ""
        thinkLonger = defaults.bool(forKey: "agentThinkLonger")
        // 12.11: типово — основний профіль Claude Code з обрізанням на запуск (`AgentTrim`); окремий профіль — за бажанням.
        appProfile = defaults.object(forKey: "agentAppProfile") as? Bool ?? false
        appProfileDir = defaults.string(forKey: "agentAppProfileDir") ?? AppProfile.defaultDir
        lightModels = defaults.object(forKey: "agentLightModels") as? Bool ?? true
        dailyLimit = defaults.integer(forKey: "agentDailyLimit")
        if defaults.string(forKey: "agentDailyExtraDay") == DateFormats.ddMM.string(from: Date()) {
            dailyExtra = defaults.integer(forKey: "agentDailyExtra")
            dailyExtraUSD = defaults.double(forKey: "agentDailyExtraUSD")
        }
        dailyLimitUSD = defaults.double(forKey: "agentDailyLimitUSD")
        schedule = defaults.data(forKey: "zvodkaSchedule").flatMap { try? JSONDecoder().decode(ZvodkaSchedule.self, from: $0) } ?? .default
        reloadHistory()
    }

    // MARK: - Стан для UI

    var isRunning: Bool { !runs.isEmpty }
    var isAvailable: Bool { claudePath != nil }

    /// Запуск, який показуємо (вибраний або перший).
    var focusedRun: ActiveRun? { runs.first { $0.id == focusedRunId } ?? runs.first }
    var current: AgentRunRecord? { focusedRun?.record }
    var live: [LiveLine] { focusedRun?.live ?? lastLive }

    func run(forThread id: String) -> ActiveRun? { runs.first { $0.record.kind.threadId == id } }

    var statusLine: String {
        if runs.count > 1 { return "працює \(runs.count) запуски" }
        if let c = current { return "працює · \(c.label)" }
        if let p = pending { return "чекає збереження · \(p.changes.summary)" }
        if let last = history.first { return "\(last.status.title) · \(last.label)" }
        return "не запущено"
    }

    var menuBarLine: String {
        if runs.count > 1 { return "Агент: \(runs.count) запуски паралельно" }
        if let c = current { return "Агент: \(c.label) · \(elapsedLabel(c))" }
        if let p = pending { return "Агент: чекає збереження (\(p.changes.files.count) файл.)" }
        return "Агент: не запущено"
    }

    func elapsedLabel(_ run: AgentRunRecord, now: Date = Date()) -> String {
        let s = Int((run.endedAt ?? now).timeIntervalSince(run.startedAt))
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: - Черга

    func enqueue(_ job: AgentJobKind, from origin: AgentJobOrigin? = nil) {
        // MAIN-04b: без Claude Code задача теж стає в чергу — «Агент недоступний — напиши, і задача стане в чергу».
        if job.isZvodka, runs.contains(where: { $0.record.kind.isZvodka }) || queue.contains(where: \.isZvodka) { return }   // не дублювати зводку
        if let origin { origins = AgentQueueEntry.set(origin, for: job, in: AgentQueueEntry.pruned(origins, keep: queue + runs.map(\.record.kind))) }
        queue.append(job)
        pump()
    }

    func removeFromQueue(at index: Int) {
        guard queue.indices.contains(index) else { return }
        queue.remove(at: index)
    }

    /// `ST-10a` «змінити»: новий текст задачі в черзі (лише задача / свій промпт / відповідь — `AgentJobKind.replacingText`).
    func replaceInQueue(at index: Int, text: String) {
        guard queue.indices.contains(index), let job = queue[index].replacingText(text), job != queue[index] else { return }
        if let o = origin(of: queue[index]) { origins = AgentQueueEntry.set(o, for: job, in: origins) }
        queue[index] = job
    }

    /// ST-04 «Порядок можна змінити»: задача з `from` стає на місце `to` (перетягування в рядку черги).
    func moveInQueue(from: Int, to: Int) {
        let q = AgentQueueFile.move(queue, from: from, to: to)
        if q != queue { queue = q; pump() }
    }

    // MARK: - Черга на диску

    /// Після «Вийти зараз» більше не пишемо: запуски, що зупиняються, мають лишитись у файлі як обірвані.
    private var queueFrozen = false
    private var savedQueue: AgentQueueFile?

    /// Що йде зараз (процес живий). Запуск, що вже закінчився і рахує зміни, — не «обірваний».
    private var runningJobs: [AgentJobKind] {
        runs.filter { contexts[$0.id]?.process != nil }.map(\.record.kind)
    }

    private func persistQueue() {
        guard !queueFrozen else { return }
        let file = AgentQueueFile(running: runningJobs, queue: queue, origins: origins)
        if let s = savedQueue, s.running == file.running, s.queue == file.queue, s.origins == file.origins { return }
        do {
            try file.save(lebase: lebase)
            savedQueue = file
        } catch {
            NSLog("Lebase: не вдалося записати .lebase/queue.json: \(error.localizedDescription)")
        }
    }

    /// Старт аппки / інша база: черга з `.lebase/queue.json`, обірвані запуски — на голову. Нічого не запускає,
    /// поки не покличуть `pump` (`delay` — дати NetworkMonitor сказати, чи є мережа).
    func restoreQueue(pumpAfter delay: TimeInterval? = 0) {
        let r = AgentQueueFile.load(lebase: lebase)
        if let e = r.error { NSLog("Lebase: \(AgentQueueFile.relativePath) — \(e.description)") }
        if r.skipped > 0 { NSLog("Lebase: у черзі пропущено \(r.skipped) задач невідомого виду") }
        savedQueue = nil
        origins = r.file.origins
        queue = r.file.restored
        guard let delay, !queue.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in MainActor.assumeIsolated { self?.pump() } }
    }

    /// «Вийти зараз»: записати чергу разом із тим, що працює (стане на голову після запуску), і більше не писати.
    func prepareForQuit() {
        savedQueue = nil
        persistQueue()
        queueFrozen = true
    }

    func reply(_ text: String, to run: AgentRunRecord) {
        guard let sid = run.sessionId, !text.trimmed.isEmpty else { return }
        enqueue(.reply(sessionId: sid, text: text.trimmed))
    }

    /// `Lebase.app/Contents/MacOS/lebase-mcp` (кладе `scripts/make-app.sh`); поза бандлом — nil, агент працює без нього.
    static var mcpBinary: String? {
        let p = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/lebase-mcp").path
        return FileManager.default.isExecutableFile(atPath: p) ? p : nil
    }

    private var parallelLimit: Int { agentAutocommit ? max(1, maxParallel) : 1 }

    private func canStart(_ job: AgentJobKind) -> Bool {
        if let p = pending { return runs.isEmpty && job.resumeSessionId == p.run.sessionId }   // чекаємо рішення по попередньому
        return AgentConcurrency.canStart(job, running: runs.map(\.record.kind), limit: parallelLimit)
    }

    // MARK: - Ліміти і пауза

    /// Скільки запусків почато сьогодні (усі види: треди, задачі, збір).
    var runsToday: Int { AgentBudget.runsToday(runs.map(\.record) + history) }

    /// Скільки витрачено сьогодні через API-ключ, $ (ходи на підписці не рахуються).
    var spentToday: Double { AgentBudget.spentToday(runs.map(\.record) + history) }

    /// Денний ліміт зараз: з API-ключем — у доларах, з підпискою — у запусках.
    private var dailyCheck: AgentLimit? {
        AgentBudget.check(runs.map(\.record) + history, usesApiKey: useApiKey && Secrets.exists(source: "anthropic"),
                          runLimit: dailyLimit, usdLimit: dailyLimitUSD, extraRuns: dailyExtra, extraUSD: dailyExtraUSD)
    }

    /// «Зараз через API-ключ · ~$0.40»: середнє `costUSD` останніх ходів того ж виду, що на голові черги.
    var headEstimate: Double? {
        guard let job = queue.first else { return nil }
        return AgentBudget.estimate(for: job, in: history)
    }

    /// Поточний профіль задачі на голові черги і на які можна перемкнути її (ST-04 «Інший акаунт: work»).
    var headProfileAlternatives: [String?] {
        guard let job = queue.first else { return [] }
        return AgentProfileRoute.alternatives(for: job, current: headProfile, configured: Array(configDirs.values))
    }

    /// Профіль, яким піде задача з голови черги (ST-04 «Ліміт підписки <акаунт> до 16:30»); nil — типовий.
    var headProfile: String? {
        guard let job = queue.first else { return nil }
        let r = AgentProfileRoute.resolve(job, projectDir: baseProfileDir(for: job), records: runs.map(\.record) + history)
        return sessionSwitch?.apply(r, job: job) ?? r
    }

    /// Профіль задачі без разових перемикань: свій профіль модуля (MOD-06d), інакше профіль сфери.
    func baseProfileDir(for job: AgentJobKind) -> String? {
        if let m = moduleProfileFor?(job) { return m.isEmpty ? nil : (m as NSString).expandingTildeInPath }
        return configDir(for: project(of: job))
    }

    /// Усі відомі профілі: типовий (nil) + профілі сфер і модулів — для вибору в MOD-06d і банера ліміту.
    var knownProfiles: [String?] {
        var out: [String?] = [nil]
        for d in configDirs.values.map(AgentProfileRoute.normalize).sorted() where !d.isEmpty && !out.contains(d) { out.append(d) }
        return out
    }

    /// ST-04a: нові запуски, що йшли б профілем голови черги, — профілем `dir` до скидання ліміту або перезапуску аппки.
    func switchForSession(to dir: String?) {
        sessionSwitch = AgentSessionSwitch(from: headProfile, to: dir.map { ($0 as NSString).expandingTildeInPath }, until: limit?.resumesAt)
        resumeNow()
    }

    /// «Повернути» (або час скидання настав): нові запуски — знову основним профілем. `auto` — сказати один раз.
    func endSessionSwitch(auto: Bool = false) {
        guard let s = sessionSwitch else { return }
        sessionSwitch = nil
        if auto {
            Notifier.shared.notify(title: "Агент знову на основному акаунті",
                                   body: "Ліміт скинувся — нові запуски йдуть звичайним профілем, а не \(AgentProfileRoute.shortName(s.to)).")
        }
    }

    /// Запустити задачу з голови черги іншим профілем — лише її; далі сфера йде своїм.
    func runHead(onProfile dir: String?) {
        guard let job = queue.first else { return }
        nextConfigOverride = (job, dir.map { ($0 as NSString).expandingTildeInPath })
        resumeNow()
    }

    /// Чому черга стоїть — для банера, menu bar і підказок; nil — не стоїть.
    var pauseLabel: String? {
        if let l = limit {
            if let d = l.resumesAt { return "Агент на паузі до \(DateFormats.HHmm.string(from: d))" }
            return "Агент на паузі · \(l.title.lowercased())"
        }
        if !isOnline { return "Офлайн — агент чекає мережу" }
        if let h = networkHoldUntil, h > Date() { return "Немає звʼязку з Claude — повторю о \(DateFormats.HHmm.string(from: h))" }
        return nil
    }

    /// Профіль, яким піде задача (без разових перемикань) — для паузи профілю (SET-06c).
    func jobProfile(_ job: AgentJobKind) -> String? {
        AgentProfileRoute.resolve(job, projectDir: baseProfileDir(for: job) ?? activeAppProfile, records: runs.map(\.record) + history)
            .map(AgentProfileRoute.normalize).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Задачі цього профілю в черзі.
    func waiting(onProfile dir: String) -> Int { queue.filter { jobProfile($0) == dir }.count }

    /// SET-06c: пауза одного профілю. Сповіщення — раз.
    func blockProfile(_ dir: String) {
        guard !blockedProfiles.contains(dir) else { return }
        blockedProfiles.insert(dir)
        Notifier.shared.notify(title: "Профіль Claude не увійшов",
                               body: "\(dir.replacingOccurrences(of: NSHomeDirectory(), with: "~")): задачі його сфер чекають, решта йде далі.")
        pump()
    }

    /// Профіль знову увійшов (перевірка входу, «Увійти…») — його задачі йдуть.
    func unblockProfile(_ dir: String) {
        guard blockedProfiles.remove(AgentProfileRoute.normalize(dir)) != nil else { return }
        pump()
    }

    /// Перевірити заблоковані профілі (`auth status`) і зняти паузу з тих, що увійшли. Кличуть таймер і повернення в аппку.
    func recheckBlockedProfiles() {
        guard let claude = claudePath, !blockedProfiles.isEmpty else { return }
        let dirs = Array(blockedProfiles)
        Task.detached(priority: .utility) {
            let ok = dirs.filter { ProfileAuth.check(claude: claude, dir: $0, spheres: []).loggedIn == true }
            await MainActor.run { for d in ok { self.unblockProfile(d) } }
        }
    }

    /// Ліміт поставити: черга стоїть; за ліміту підписки — сама продовжить у час скидання. Сповіщення — один раз.
    func setLimit(_ l: AgentLimit) {
        let was = limit
        limit = l
        if was != l {
            let q = queue.count
            Notifier.shared.notify(title: pauseLabel ?? "Агент на паузі",
                                   body: l.title + (q > 0 ? ". \(q) у черзі — не загублю." : "."))
        }
        if let d = l.resumesAt {
            let delay = max(1, d.timeIntervalSinceNow + 5)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.limit == l else { return }
                    self.resumeNow()
                }
            }
        }
    }

    /// Спробувати чергу, нічого не знімаючи (база знову придатна для запису).
    func pumpQueue() { pump() }

    /// «Перевірити ще раз» / «Продовжити зараз»: зняти паузу і спробувати чергу.
    func resumeNow() {
        limit = nil
        recheckDaily()
        pump()
    }

    /// «+10 на сьогодні» для денного ліміту.
    func addDaily(_ n: Int = 10) {
        dailyExtra += n
        defaults.set(dailyExtra, forKey: "agentDailyExtra")
        defaults.set(DateFormats.ddMM.string(from: Date()), forKey: "agentDailyExtraDay")
        if limit?.isDaily == true { limit = nil }
        pump()
    }

    /// «+$5 на сьогодні» для денного ліміту в доларах.
    func addDailyUSD(_ v: Double = 5) {
        dailyExtraUSD += v
        defaults.set(dailyExtraUSD, forKey: "agentDailyExtraUSD")
        defaults.set(DateFormats.ddMM.string(from: Date()), forKey: "agentDailyExtraDay")
        if limit?.isDaily == true { limit = nil }
        pump()
    }

    private func recheckDaily() {
        if limit?.isDaily == true, dailyCheck == nil { limit = nil }
    }

    /// FIFO: виключний запуск на голові черги чекає, доки всі закінчать, і не пропускає нікого вперед.
    private func pump() {
        if let s = sessionSwitch, s.expired() { endSessionSwitch(auto: true) }
        // База від новішої Lebase (`LebaseFormat.readOnly`) — агент не запускається, черга чекає.
        guard isAvailable, limit == nil, isOnline, !queue.isEmpty, !LebaseFormat.readOnly, !holdForUpdate, !holdForAppUpdate, (networkHoldUntil ?? .distantPast) <= Date() else { return }
        if let d = dailyCheck {
            setLimit(d)
            return
        }
        var i = 0
        var blocked = false   // виключний запуск чекає: далі пропускаємо лише синки модулів
        while i < queue.count {
            let job = queue[i]
            // SET-06c: задача профілю, що не увійшов, — чекає; інші йдуть повз неї.
            if !blockedProfiles.isEmpty, let d = jobProfile(job), blockedProfiles.contains(d) { i += 1; continue }
            if (!blocked || AgentConcurrency.mayPass(job)), canStart(job) {
                queue.remove(at: i)
                start(job)
                continue
            }
            if pending != nil { return }
            if !job.canRunInParallel && job.syncModuleId == nil { blocked = true }
            i += 1
        }
    }

    // MARK: - Процес

    /// Дії, на які людина натиснула «Надіслати» (`ExternalActionCard`): чекають свого ходу з `confirmPrompt`.
    private var approvals: [(action: ExternalAction, at: Date)] = []

    /// «Надіслати» в картці: наступний хід з `confirmPrompt` цієї дії отримає один дозвіл (`--guard-external <файл>`).
    func approve(_ a: ExternalAction) { approvals.append((a, Date())) }

    /// Дозвіл живе годину: хід, що так і не стартував, не лишає його назавжди.
    private func takeApproval(for job: AgentJobKind) -> String? {
        let text = job.prompt
        approvals.removeAll { Date().timeIntervalSince($0.at) > 3600 }
        guard let i = approvals.firstIndex(where: { text.contains($0.action.confirmPrompt) }) else { return nil }
        let a = approvals.remove(at: i).action
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lebase-approval-\(UUID().uuidString).json")
        guard let d = try? JSONEncoder().encode(ExternalApproval(a)),
              FileManager.default.createFile(atPath: url.path, contents: d, attributes: [.posixPermissions: 0o600]) else { return nil }
        return url.path
    }

    private func start(_ job: AgentJobKind) {
        guard let claude = claudePath else { lastError = "Claude Code не знайдено"; return }
        // «Чи є нове» (zvodka.md, крок 1): точно нічого нового — агента не запускаємо, прогін $0 лише в логах.
        if job.isZvodka, zvodkaNothingNew?() == true { skipZvodka(job); return }
        let wasIdle = runs.isEmpty
        if wasIdle { willStart?() }
        let now = Date()
        // Профіль: сесії — її власний, інакше разове «Інший акаунт» (ST-04), інакше свій модуля (MOD-06d) чи сфери.
        var override: String??
        if let o = nextConfigOverride, o.job == job { override = .some(o.dir); nextConfigOverride = nil }
        // Без профілю сфери — профіль аппки (якщо увійдено); «Інший акаунт: типовий» — теж він.
        let appDir = activeAppProfile
        let resolved = AgentProfileRoute.resolve(job, projectDir: baseProfileDir(for: job) ?? appDir,
                                                 override: override.map { $0 ?? appDir },
                                                 records: runs.map(\.record) + history)
        // ST-04a: «до кінця сесії» — підміняє лише вичерпаний профіль; разове «Інший акаунт» важливіше.
        let profileDir = override == nil ? (sessionSwitch?.apply(resolved, job: job) ?? resolved) : resolved
        // claude.ai досинхронізовує нові плагіни акаунта в профіль — вимикаємо їх перед кожним ходом (кілька мс).
        if let d = profileDir, d == appDir { AppProfile.ensurePluginsOff(dir: d) }
        let apiKey = useApiKey ? Secrets.value(source: "anthropic") : nil
        var rec = AgentRunRecord(id: AgentRuns.makeId(kind: job, now: now), kind: job, startedAt: now, endedAt: nil,
                                 status: .running, sessionId: job.resumeSessionId, resultText: nil, costUSD: nil, turns: nil,
                                 changedFiles: [], committed: nil, apiKey: apiKey != nil, configDir: profileDir ?? "")
        if job.isZvodka { rec.trigger = nextZvodkaTrigger }
        if let p = pending, job.resumeSessionId == p.run.sessionId {
            groupBaseline = p.baseline     // відповідь у ту ж сесію: зміни рахуємо від початку першого запуску
        } else if wasIdle || groupBaseline == nil {
            groupBaseline = (try? Git.porcelain(repo: lebase)) ?? []
        }
        let ctx = RunContext()
        do {
            ctx.runFile = try AgentRuns.begin(rec, lebase: lebase)
        } catch {
            lastError = "Не вдалося створити .lebase/runs: \(error.localizedDescription)"
            return
        }
        if let tid = job.threadId { ctx.written.insert(Threads.relativePath(id: tid)) }
        if job.isZvodka { ctx.zvodkaTrigger = nextZvodkaTrigger; nextZvodkaTrigger = .schedule }

        let p = Process()
        p.executableURL = claude
        // Збір: режим — аргументом скіла (propose — лише знахідки, auto — певне застосовує сам).
        // Хто запустив — `запуск=вручну|розклад`: скіл ставить це в повідомлення свого коміту.
        // Свій скіл у базі — `/zvodka`, інакше вбудований `/lebase:zvodka` (SET-04d).
        let ownZvodka = job.isZvodka && ZvodkaSkill.hasOwn(lebase: lebase)
        var depth: Int?
        if job.isZvodka, ZvodkaState.load(lebase: lebase) == nil { depth = nextZvodkaDepth ?? FirstRun.firstDepthDays }
        if job.isZvodka { nextZvodkaDepth = nil }
        let prompt = job.isZvodka ? ZvodkaSkill.command(ownSkill: ownZvodka, mode: zvodkaMode, trigger: ctx.zvodkaTrigger.rawValue, depth: depth, tailsOff: tailsOff) : job.prompt
        var args = ["-p", prompt, "--output-format", "stream-json", "--verbose"]
        if let sid = job.resumeSessionId { args += ["--resume", sid] }
        // /zvodka мусить писати базу і читати джерела: «лише читати» для неї = acceptEdits, зовнішні обмеження не діють
        // (вона нічого не надсилає назовні, лише читає Telegram/Granola/календар).
        var acc: AgentAccess = job.isZvodka && access == .readOnly ? .edit : access
        // Новий модуль: до «Створити модуль» — лише читати (не plan mode, `AgentAccess`), після — щонайменше писати базу.
        if case .moduleCreate(_, _, _, let build) = job { acc = build ? (access == .all ? .all : .edit) : .readOnly }
        // Режим + приватна зона deny-правилами Claude Code для кожного запуску й --resume, у будь-якому режимі доступу (base.md);
        // «лише читати» додає в той самий --settings заборону інструментів запису.
        // Конектори за задачею: MCP-сервери поза задачею — в той самий --disallowedTools.
        // Обрізання на запуск (`AgentTrim`): плагіни профілю вимкнено лише на цей хід — в тому ж --settings; задачі без
        // джерел — зі --strict-mcp-config. Сервери ще не питали (needed == nil) — плагіни не чіпаємо: серед них можуть бути джерела.
        let conn = connectorsFor?(job)
        let home = profileDir ?? AgentTrim.defaultProfileDir(env: ProcessInfo.processInfo.environment, home: NSHomeDirectory())
        var pluginsOff = conn?.needed.map { needed in
            AgentTrim.pluginsOff(settings: FileManager.default.contents(atPath: home + "/settings.json"),
                                 synced: AppProfile.syncedPlugins(in: home), keepServers: needed)
        } ?? []
        // SET-14 (21.11): Лабораторія «Без моїх плагінів у Зборі й фонових» — коли серверів ще не знаємо, плагіни без MCP усе одно геть.
        if conn?.needed == nil, leanPlugins, AgentTrim.isLean(job) {
            pluginsOff = AgentTrim.pluginsOffLean(settings: FileManager.default.contents(atPath: home + "/settings.json"),
                                                  synced: AppProfile.syncedPlugins(in: home), withMcp: AgentTrim.pluginsWithMcp(in: home))
        }
        // Збір читає чуже з правами людини: інструменти джерел, що пишуть назовні, блокує хук (`SourceToolGuard`).
        // «Дії назовні» не «самостійно» — той самий блок і для інших запусків; після «Надіслати» — один дозвіл на цю дію.
        var guardHooks: [String: Any]?
        if let bin = Self.mcpBinary {
            if job.isZvodka { guardHooks = SourceToolGuard.hooks(binary: bin) }
            else if external != .allowed {
                ctx.approvalFile = external == .confirm ? takeApproval(for: job) : nil
                guardHooks = SourceToolGuard.externalHooks(binary: bin, approval: ctx.approvalFile)
            }
        }
        // Копія бази для зміни модуля (`--add-dir` нижче) — під тими самими заборонами приватного й налаштувань.
        var extraRoots: [String] = []
        if case .moduleChange(_, let wt, _) = job { extraRoots = [wt] }
        // SET-09 (21.11): Хвости вимкнено — tasks.md агенту не писати (і Збору теж), не лише правилом у промпті.
        let tailsDeny = tailsOff ? ["Edit(./tasks.md)", "Edit(/\(lebase.path)/tasks.md)"] : []
        args += acc.cliArgs(root: lebase.path, disallow: conn?.disallow ?? [], pluginsOff: pluginsOff, hooks: guardHooks, extraRoots: extraRoots, extraDeny: tailsDeny)
        // lebase-MCP (docs/specs/lebase-mcp.md): робота з модулями — інструменти аппки в межах модуля; «лише читати» — без запису.
        // Інші розмови (треди, задачі агенту, запити людини) — лише довідка `lebase_app_info`: де що в аппці (17.11).
        let infoOnly = LebaseMCP.wantsInfo(job)
        if let scope = conn?.scope, !LebaseMCP.wants(job) {
            // Без джерел — лише наш сервер (strict), а не порожній конфіг.
            args += scope == .none && infoOnly && Self.mcpBinary != nil ? ["--strict-mcp-config"] : AgentTrim.mcpArgs(scope: scope)
        }
        if LebaseMCP.wants(job) || infoOnly, let mcp = Self.mcpBinary {
            args += LebaseMCP.cliArgs(binary: mcp, lebase: lebase.path, readOnly: acc == .readOnly, infoOnly: infoOnly)
        }
        // Системний промпт: конституція (`AgentConstitution`, спільні правила замість повторів у промптах задач) — завжди;
        // «Про тебе» (Налаштування → Загальне) — завжди; зовнішні дії — крім збору.
        // Збір у базі з історією поза папкою (iCloud) або без remote — комітить аппка: зі sandbox скіл цього не зробить (18.12).
        let appCommits = job.isZvodka && AgentConstitution.appCommitsZvodka(placement: BaseHistory.placement(lebase), hasRemote: Git.hasRemote(repo: lebase))
        let notes = [AgentConstitution.text(for: job, privatePaths: PrivatePaths.agentDeny, jira: hasJiraSnapshot, tailsOff: tailsOff,
                                            appCommits: appCommits), aboutPrompt,
                     job.isZvodka ? nil : external.systemPrompt].compactMap { $0 }
        args += ["--append-system-prompt", notes.joined(separator: "\n\n")]
        // Скіли аппки (`lebase-module`, вбудований Збір) — плагіном з Application Support, не з бази; Збору зі своїм скілом не треба.
        if !ownZvodka, FileManager.default.fileExists(atPath: Self.pluginDir.appendingPathComponent(".claude-plugin/plugin.json").path) {
            args += ["--plugin-dir", Self.pluginDir.path]
        }
        let jobModel = AgentModelRoute.model(for: job, setting: model, lightJobs: lightModels, zvodka: defaults.string(forKey: "zvodkaModel"))
        if !jobModel.isEmpty { args += ["--model", jobModel] }
        // Зміна модуля: агенту — доступ до worktree поза базою (там він пише нову версію).
        if case .moduleChange(_, let wt, _) = job { args += ["--add-dir", wt] }
        if thinkLonger { args += ["--effort", "xhigh"] }
        p.arguments = args
        p.currentDirectoryURL = lebase
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Shell.path + ":" + (env["PATH"] ?? "")
        env.removeValue(forKey: "CLAUDECODE")   // інакше CLI думає, що його запустили зсередини сесії
        if let dir = profileDir { env["CLAUDE_CONFIG_DIR"] = dir }
        // «API-ключ Anthropic» (онбординг / Налаштування → Агент): ключ з Keychain — лише в оточення процесу.
        if let key = apiKey { env["ANTHROPIC_API_KEY"] = key }
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice

        let id = rec.id
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.consume(data, run: id) } }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard !data.isEmpty else { return }
            let s = String(decoding: data, as: UTF8.self)
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.contexts[id]?.stderrText += s } }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            let rest = out.fileHandleForReading.readDataToEndOfFile()
            let errRest = err.fileHandleForReading.readDataToEndOfFile()
            let status = proc.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.contexts[id]?.stderrText += String(decoding: errRest, as: UTF8.self)
                    self?.finish(id, exitCode: status, rest: rest)
                }
            }
        }

        var info = "claude -p · \(job.label)"
        if let dir = profileDir { info += " · профіль \((dir as NSString).lastPathComponent)" }
        if AgentModelRoute.isLight(job), jobModel == AgentModelRoute.light { info += " · \(jobModel)" }
        contexts[id] = ctx
        runs.append(ActiveRun(record: rec, live: [LiveLine(id: nextId(), kind: .info, text: info)]))
        if wasIdle { selected = nil; focusedRunId = id }
        lastError = nil
        do {
            try p.run()
            ctx.process = p
            persistQueue()
        } catch {
            runs.removeAll { $0.id == id }
            contexts[id] = nil
            if runs.isEmpty { groupBaseline = nil }
            lastError = "Не вдалося запустити claude: \(error.localizedDescription)"
            var failed = rec
            failed.status = .error; failed.endedAt = Date(); failed.resultText = lastError
            try? AgentRuns.end(failed, lebase: lebase)
            reloadHistory()
            notify(failed, pendingChanges: nil)
        }
    }

    /// Збір без агента: запис у `.lebase/runs/` (не комітиться) «нового немає — агента не запускали», $0; далі — черга.
    private func skipZvodka(_ job: AgentJobKind) {
        let now = Date()
        var rec = AgentRunRecord(id: AgentRuns.makeId(kind: job, now: now), kind: job, startedAt: now, endedAt: now,
                                 status: .success, resultText: ZvodkaStats.skippedText, costUSD: 0, turns: 0)
        rec.trigger = nextZvodkaTrigger
        rec.skipped = true
        nextZvodkaTrigger = .schedule
        _ = try? AgentRuns.begin(rec, lebase: lebase)
        try? AgentRuns.end(rec, lebase: lebase)
        reloadHistory()
        DispatchQueue.main.async { [weak self] in MainActor.assumeIsolated { self?.pump() } }
    }

    /// CLAUDE_CONFIG_DIR для проєкту (аліас сфери — як сама сфера, `SphereAliases`); порожнє — типовий профіль.
    /// Проєкт запуску — від нього залежить профіль Claude (`CLAUDE_CONFIG_DIR`). Відповідь у сесію (`reply`) мусить іти
    /// в тому ж профілі, де сесію створено, інакше CLI не знайде її («No conversation found with session ID»):
    /// беремо проєкт запуску, що видав цю сесію, і так по ланцюжку відповідей.
    func project(of job: AgentJobKind) -> String? {
        if let p = projectOf?(job) { return p }
        switch job {
        case .task(_, let p): return p
        case .reply(let sid, _):
            guard let origin = AgentConversations.sessionOrigin(sid, in: runs.map(\.record) + history) else { return nil }
            if case .reply = origin.kind { return nil }
            return project(of: origin.kind)
        default: return nil
        }
    }

    /// Профіль аппки, якщо ним можна йти: увімкнено і увійдено (з API-ключем вхід не потрібен). nil — типовий профіль.
    var activeAppProfile: String? {
        guard appProfile, !appProfileDir.trimmed.isEmpty else { return nil }
        let d = AppProfile.expand(appProfileDir)
        return useApiKey || AppProfile.isLoggedIn(d) ? d : nil
    }

    /// Оточення для інших викликів CLI аппки (`claude mcp list/add/remove`): той самий профіль, що в агента.
    var cliEnv: [String: String] { activeAppProfile.map { ["CLAUDE_CONFIG_DIR": $0] } ?? [:] }

    func configDir(for project: String?) -> String? {
        guard let project else { return nil }
        let raw = configDirs[project] ?? configDirs[ProjectCode(project).normalized.code]
        guard let r = raw?.trimmed, !r.isEmpty else { return nil }
        return (r as NSString).expandingTildeInPath
    }

    /// Зупинити запуск, який показуємо (або вказаний).
    func stop(_ runId: String? = nil) {
        guard let id = runId ?? focusedRun?.id, let ctx = contexts[id], let p = ctx.process, p.isRunning else { return }
        ctx.stopRequested = true
        appendLive(id, LiveLine(id: nextId(), kind: .info, text: "зупиняю…"))
        p.interrupt()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak p] in
            if let p, p.isRunning { p.terminate() }
        }
    }

    func stopAll() { runs.map(\.id).forEach { stop($0) } }

    private func nextId() -> Int { counter += 1; return counter }

    private func appendLive(_ id: String, _ line: LiveLine) {
        guard let i = runs.firstIndex(where: { $0.id == id }) else { return }
        runs[i].live.append(line)
        if runs[i].live.count > 400 { runs[i].live.removeFirst(runs[i].live.count - 400) }
    }

    private func consume(_ data: Data, run id: String) {
        guard let ctx = contexts[id] else { return }
        ctx.buffer.append(data)
        while let nl = ctx.buffer.firstIndex(of: 0x0A) {
            let lineData = ctx.buffer.subdata(in: ctx.buffer.startIndex..<nl)
            ctx.buffer.removeSubrange(ctx.buffer.startIndex...nl)
            handle(line: String(decoding: lineData, as: UTF8.self), run: id)
        }
    }

    private func handle(line: String, run id: String) {
        guard !line.trimmed.isEmpty, let ctx = contexts[id] else { return }
        if let f = ctx.runFile { AgentRuns.append(line: line, to: f) }
        for path in AgentEvent.writtenPaths(line: line) {
            if let rel = RunChanges.relative(path, root: lebase), ctx.written.insert(rel).inserted,
               let i = runs.firstIndex(where: { $0.id == id }) { runs[i].written.append(rel) }
        }
        guard let event = AgentEvent.parse(line: line) else { return }
        switch event {
        case .started(let sid):
            if let i = runs.firstIndex(where: { $0.id == id }) { runs[i].record.sessionId = sid }
        case .text(let t):
            appendLive(id, LiveLine(id: nextId(), kind: .text, text: t))
            let read = ZvodkaRuns.progress(text: t)
            if !read.isEmpty, let i = runs.firstIndex(where: { $0.id == id }) {
                for r in read { runs[i].zvodkaRead[r.source] = r.new }
                for (k, v) in ZvodkaRuns.progressRead(text: t) { runs[i].zvodkaReadText[k] = v }
            }
        case .toolUse(_, let summary):
            ctx.tools += 1
            let read = ZvodkaRuns.progress(text: summary)   // скіл: «echo '[джерело прочитано] …'»
            if !read.isEmpty, let i = runs.firstIndex(where: { $0.id == id }) {
                for r in read { runs[i].zvodkaRead[r.source] = r.new }
                for (k, v) in ZvodkaRuns.progressRead(text: summary) { runs[i].zvodkaReadText[k] = v }
            }
            appendLive(id, LiveLine(id: nextId(), kind: .tool, text: summary))
        case .toolResult(let isError):
            if isError { appendLive(id, LiveLine(id: nextId(), kind: .toolError, text: "інструмент повернув помилку")) }
        case .result(let r):
            ctx.result = r
        case .other:
            break
        }
    }

    private func finish(_ id: String, exitCode: Int32, rest: Data) {
        guard let ctx = contexts[id] else { return }
        if let f = ctx.approvalFile { try? FileManager.default.removeItem(atPath: f) }   // дозвіл не пережив хід
        if !rest.isEmpty { consume(rest, run: id) }
        if !ctx.buffer.isEmpty { handle(line: String(decoding: ctx.buffer, as: UTF8.self), run: id); ctx.buffer = Data() }
        guard var rec = runs.first(where: { $0.id == id })?.record else { return }
        ctx.process = nil
        persistQueue()   // запуск закінчився — більше не «обірваний»
        rec.endedAt = Date()
        if let r = ctx.result {
            rec.sessionId = r.sessionId ?? rec.sessionId
            rec.resultText = r.text
            rec.sessionCostUSD = r.costUSD
            rec.costUSD = RunCost.turn(total: r.costUSD, sessions: [rec.sessionId, rec.kind.resumeSessionId],
                                       earlier: (runs.map(\.record) + history).filter { $0.id != rec.id })
            rec.turns = r.turns
        }
        if ctx.stopRequested {
            rec.status = .stopped
        } else if let r = ctx.result {
            rec.status = r.success ? (r.looksLikeQuestion ? .question : .success) : .error
            if !r.success, rec.resultText?.isEmpty ?? true { rec.resultText = "claude: \(r.subtype)" }
        } else {
            rec.status = .error
            let tail = ctx.stderrText.trimmed.split(separator: "\n").suffix(6).joined(separator: "\n")
            rec.resultText = "claude завершився з кодом \(exitCode)" + (tail.isEmpty ? "" : "\n\(tail)")
        }
        if let i = runs.firstIndex(where: { $0.id == id }) { runs[i].record = rec }
        if rec.status == .error { appendLive(id, LiveLine(id: nextId(), kind: .error, text: rec.resultText ?? "помилка")) }
        // Ліміт / кошти / вхід: задачу назад на голову черги — не губимо; черга на паузі.
        let errorText = (rec.resultText ?? "") + "\n" + ctx.stderrText
        var pausedByNetwork = false
        if rec.status == .error, let l = AgentLimit.detect(errorText)?.forRun(usedApiKey: rec.apiKey == true),
           let dir = ProfilePause.scope(l, dir: rec.configDir, appDir: activeAppProfile) {
            // SET-06c: вхід протух у профілі сфери — на паузі лише його задачі, решта черги йде далі.
            queue.insert(rec.kind, at: 0)
            blockProfile(dir)
        } else if rec.status == .error, let l = AgentLimit.detect(errorText)?.forRun(usedApiKey: rec.apiKey == true) {
            queue.insert(rec.kind, at: 0)
            setLimit(l)
        } else if rec.status == .error, !isOnline || (AgentFailure.isNetwork(errorText) && networkRetries < 3) {
            // Мережа пропала посеред ходу (`offline.md`): не помилка в історії, а пауза — той самий хід на голову черги,
            // піде сам, коли мережа повернеться. Мережа «є», а Claude недоступний — до 3 повторів, кожен через хвилину.
            pausedByNetwork = true
            rec.status = .stopped
            rec.resultText = "на паузі — чекає мережу"
            if let i = runs.firstIndex(where: { $0.id == id }) { runs[i].record = rec }
            queue.insert(rec.kind, at: 0)
            if isOnline {
                networkRetries += 1
                let until = Date().addingTimeInterval(60)
                networkHoldUntil = until
                DispatchQueue.main.asyncAfter(deadline: .now() + 61) { [weak self] in
                    MainActor.assumeIsolated {
                        guard let self, self.networkHoldUntil == until else { return }
                        self.networkHoldUntil = nil
                        self.pump()
                    }
                }
            }
        }
        if rec.status == .success || rec.status == .question { networkRetries = 0 }
        // Хід на паузі через мережу — у тред нічого не пишемо: він повториться з тим самим повідомленням.
        if !pausedByNetwork { beforeComplete?(rec, ctx.tools) }

        let base = groupBaseline ?? [], repo = lebase
        let othersActive = runs.contains { $0.id != id && contexts[$0.id]?.process != nil }
        let written = ctx.written
        let autocommit = rec.kind.isZvodka ? zvodkaAutocommit : agentAutocommit
        let message = rec.kind.isZvodka ? GitCommit.zvodkaMessage(date: Date(), trigger: ctx.zvodkaTrigger) : suggestedMessage(rec)
        let online = isOnline
        busyLabel = "рахую зміни в репо…"
        // Підрахунок і коміт — в одній серійній черзі: інакше два запуски, що закінчились разом, побачать файли один одного.
        gitQueue.async {
            let all = (try? Git.changes(since: base, repo: repo)) ?? RunChanges.empty
            let mine = all.attributed(to: written, othersActive: othersActive)
            var sha: String?, commitError: String?, sync: SyncOutcome?
            if autocommit, !mine.isEmpty {
                do {
                    sha = try Git.commit(paths: mine.files, message: message, repo: repo)
                    // Офлайн — коміт локальний, допушиться при поверненні (`pushIfAhead`); remote новіший — сам pull --rebase.
                    sync = Git.sync(repo: repo, online: online)
                } catch GitError.nothingToCommit {
                    // ті самі файли вже закомітив інший коміт — не помилка
                } catch { commitError = error.localizedDescription }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if let e = commitError { self.lastError = e }
                    if let sync { self.onSync?(sync, sha) }
                    self.complete(id, rec, changes: mine, committed: sha, autocommit: autocommit && commitError == nil, baseline: base)
                }
            }
        }
    }

    private func complete(_ id: String, _ run: AgentRunRecord, changes: RunChanges, committed: String?, autocommit: Bool, baseline: [String]) {
        var rec = run
        rec.changedFiles = changes.files
        rec.committed = committed
        busyLabel = nil
        let lines = runs.first { $0.id == id }?.live ?? []
        loadTranscript(rec, placeholder: lines)   // поки файл читається у фоні — кроки з живих рядків, без блимання
        runs.removeAll { $0.id == id }
        contexts[id] = nil
        persistQueue()
        if focusedRunId == id { focusedRunId = runs.first?.id }
        if runs.isEmpty { groupBaseline = nil }
        store(rec)
        let pendingChanges = changes.isEmpty || (autocommit && committed != nil) ? nil : changes
        if let c = pendingChanges {
            pending = Pending(run: rec, changes: c, baseline: baseline)
            draftCommitMessage = suggestedMessage(rec)
        }
        lastLive = lines + [LiveLine(id: nextId(), kind: .info, text: finishLine(rec, pendingChanges: pendingChanges))]
        reloadHistory()
        notify(rec, pendingChanges: pendingChanges)
        onFinished?(rec)
        pump()
    }

    private func finishLine(_ rec: AgentRunRecord, pendingChanges: RunChanges?) -> String {
        var s = "\(rec.status.title) за \(rec.durationLabel ?? "?")"
        if let c = rec.costUSD { s += String(format: " · $%.2f", c) }
        if let sha = rec.committed { s += " · збережено \(sha)" }
        else if let c = pendingChanges { s += " · \(c.summary) — чекає збереження" }
        return s
    }

    private func suggestedMessage(_ rec: AgentRunRecord) -> String {
        let d = DateFormats.ddMM.string(from: Date())
        switch rec.kind {
        case .zvodka: return "зводка \(d)"
        case .inbox: return "inbox \(d): розібрано агентом"
        case .priority: return "хвости \(d): порядок від агента"
        case .task(let t, _): return "агент \(d): \(t.prefix(48))"
        case .custom(let p): return "агент \(d): \(p.prefix(48))"
        case .reply: return "агент \(d): продовження"
        case .thread(_, let title, _, _, _): return "тред «\(title.prefix(40))»: відповідь агента"
        case .moduleChange(let id, _, _): return "модуль \(id): зміна від агента"
        case .moduleCreate: return "модуль: новий від агента"
        }
    }

    private func notify(_ rec: AgentRunRecord, pendingChanges: RunChanges?) {
        if rec.status == .error, limit != nil { return }   // про паузу вже сповістив setLimit, один раз
        // Синк модуля сповіщає AppModel.recordModuleSync — за «Якщо помилка» модуля (повтори, мовчки / сказати).
        if case .custom(let p) = rec.kind, ModuleSync.moduleId(inPrompt: p) != nil, rec.status == .error || rec.status == .success { return }
        // Збір: «Збір не вдався · <причина>» (ST-02); вхід і ліміт уже сповістив setLimit (вище).
        if rec.kind.isZvodka, rec.status == .error {
            let f = AgentFailure.classify(rec.resultText ?? "")
            Notifier.shared.notify(title: "Збір не вдався · \(f.reason)",
                                   body: f.action.map { "\($0) — у вкладці «Агент»." } ?? "Лог і «Перезапустити» — у вкладці «Агент».")
            return
        }
        if case .thread(let id, let title, _, _, _) = rec.kind {
            let text = rec.resultText.map { ThreadQuestion.parse($0) }
            switch rec.status {
            case .error: Notifier.shared.notify(title: "Агент впав · \(title)", body: rec.resultText ?? "", threadId: id)
            case .stopped: break
            default:
                if let ext = ExternalAction.split(rec.resultText ?? "").action {
                    Notifier.shared.notify(title: "Агент хоче \(ext.verb ?? "надіслати") в \(ext.service) · \(title)", body: ext.text, threadId: id)
                } else if let q = text?.question {
                    Notifier.shared.notify(title: "Агент питає · \(title)", body: q.text, threadId: id, category: .ask)
                } else {
                    let first = text?.body.split(separator: "\n").first.map(String.init) ?? ""
                    Notifier.shared.notify(title: "Агент закінчив · \(title)", body: first + (rec.committed != nil ? " Синхронізовано." : ""), threadId: id,
                                           category: NoticeCategory.forThread(question: false, committed: rec.committed), commit: rec.committed)
                }
            }
            return
        }
        if rec.status == .success, let ext = ExternalAction.split(rec.resultText ?? "").action {
            Notifier.shared.notify(title: "Агент хоче \(ext.verb ?? "надіслати") в \(ext.service)", body: ext.text)
            return
        }
        switch rec.status {
        case .question:
            Notifier.shared.notify(title: "Агент питає", body: rec.resultText?.split(separator: "\n").last.map(String.init) ?? rec.label)
        case .error:
            Notifier.shared.notify(title: "Запуск агента впав", body: rec.resultText ?? rec.label)
        case .success, .stopped:
            if pendingChanges != nil {
                Notifier.shared.notify(title: "Агент: \(rec.label)", body: "\(rec.status.title), зміни чекають збереження")
            }   // збір сповіщає AppModel.notifyZvodka — за налаштуванням і з підсумком знахідок
        case .running:
            break
        }
    }

    private func store(_ rec: AgentRunRecord) {
        try? AgentRuns.end(rec, lebase: lebase)
    }

    // MARK: - Чекає коміту

    func commitPending(message: String) {
        guard let p = pending else { return }
        let msg = message.trimmed.isEmpty ? suggestedMessage(p.run) : message.trimmed
        busyLabel = "зберігаю…"
        commit(files: p.changes.files, message: msg, repo: lebase) { [weak self] sha in
            guard let self else { return }
            var rec = p.run
            rec.committed = sha
            self.store(rec)
            self.pending = nil
            self.busyLabel = nil
            self.reloadHistory()
            self.pump()
        } failure: { [weak self] in
            self?.busyLabel = nil
        }
    }

    func discardPending() {
        guard let p = pending else { return }
        do {
            try Git.discard(p.changes, repo: lebase)
            pending = nil
            lastLive.append(LiveLine(id: nextId(), kind: .info, text: "зміни відкинуто: \(p.changes.files.joined(separator: ", "))"))
            pump()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func commit(files: [String], message: String, repo: URL, success: @escaping (String) -> Void, failure: @escaping () -> Void) {
        let online = isOnline
        gitQueue.async {
            do {
                let sha = try Git.commit(paths: files, message: message, repo: repo)
                let sync = Git.sync(repo: repo, online: online)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        self.onSync?(sync, sha)
                        success(sha)
                    }
                }
            } catch GitError.nothingToCommit {
                DispatchQueue.main.async { MainActor.assumeIsolated { failure() } }
            } catch {
                let e = error.localizedDescription
                DispatchQueue.main.async { MainActor.assumeIsolated { self.lastError = e; failure() } }
            }
        }
    }

    // MARK: - Історія

    func reloadHistory() {
        history = AgentRuns.list(lebase: lebase, limit: 120)
    }

    /// Розмови (дизайн v2): історія з `.lebase/runs`, де активні запуски підмінені живими записами.
    var conversations: [AgentConversation] {
        let active = Dictionary(uniqueKeysWithValues: runs.map { ($0.id, $0.record) })
        var recs = history.map { active[$0.id] ?? $0 }
        for r in runs where !recs.contains(where: { $0.id == r.id }) { recs.append(r.record) }
        return AgentConversations.group(recs)
    }

    private var transcriptCache: [String: [LiveLine]] = [:]
    /// Файл ходу ще читається (поза головним потоком); поки — живі рядки, якщо хід щойно закінчився.
    private var transcriptLoading: [String: [LiveLine]] = [:]

    /// Кроки ходу: живі рядки для активного запуску, інакше — з файлу (кеш на сесію аппки).
    /// Файл читається у фоні: лог ходу — до кількох МБ (збір, модулі), а викликається з body вкладки «Агент» —
    /// синхронний розбір підвішував перехід на вкладку на сотні мс. Прочитали — `objectWillChange`, body перемалюється.
    func transcript(_ run: AgentRunRecord) -> [LiveLine] {
        if let a = runs.first(where: { $0.id == run.id }) { return a.live }
        if let c = transcriptCache[run.id] { return c }
        if let l = transcriptLoading[run.id] { return l }
        loadTranscript(run, placeholder: [])
        return []
    }

    private func loadTranscript(_ run: AgentRunRecord, placeholder: [LiveLine]) {
        guard transcriptLoading[run.id] == nil, transcriptCache[run.id] == nil else { return }
        transcriptLoading[run.id] = placeholder
        let url = AgentRuns.fileURL(for: run, lebase: lebase), id = run.id
        Task.detached(priority: .userInitiated) {
            let lines = Self.transcriptLines(url)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.transcriptCache[id] = lines
                self.transcriptLoading[id] = nil
                self.objectWillChange.send()
            }
        }
    }

    nonisolated private static func transcriptLines(_ url: URL) -> [LiveLine] {
        var id = 0
        return AgentRuns.events(url: url).compactMap { e in
            id += 1
            switch e {
            case .text(let t): return LiveLine(id: id, kind: .text, text: t)
            case .toolUse(_, let s): return LiveLine(id: id, kind: .tool, text: s)
            case .toolResult(let err): return err ? LiveLine(id: id, kind: .toolError, text: "інструмент повернув помилку") : nil
            default: return nil
            }
        }
    }

    func select(_ run: AgentRunRecord?) {
        selected = run
        guard let run else { selectedLines = []; return }
        var id = 0
        selectedLines = AgentRuns.events(url: AgentRuns.fileURL(for: run, lebase: lebase)).compactMap { e in
            id += 1
            switch e {
            case .text(let t): return LiveLine(id: id, kind: .text, text: t)
            case .toolUse(_, let s): return LiveLine(id: id, kind: .tool, text: s)
            case .toolResult(let err): return err ? LiveLine(id: id, kind: .toolError, text: "інструмент повернув помилку") : nil
            default: return nil
            }
        }
        if let r = run.resultText, !r.isEmpty, run.status != .success || selectedLines.last?.text != r {
            selectedLines.append(LiveLine(id: id + 1, kind: run.status == .error ? .error : .text, text: r))
        }
    }

    // MARK: - Розклад

    func applySchedule(_ s: ZvodkaSchedule) throws {
        schedule = s
        if s.enabled, !s.times.isEmpty {
            try LaunchAgent.install(schedule: s, appBundle: Bundle.main.bundleURL)
        } else {
            try LaunchAgent.uninstall()
        }
    }
}


/// «Дії назовні» (макет «Налаштування → Агент → Межі»): лише чернетки / з підтвердженням / самостійно.
/// `off` — старе «заборонено», у виборі більше не показується, але збережене значення працює.
enum AgentExternal: String, CaseIterable, Identifiable {
    case drafts, confirm, allowed, off
    var id: String { rawValue }
    static var visible: [AgentExternal] { [.drafts, .confirm, .allowed] }
    var title: String {
        switch self {
        case .allowed: return "самостійно"
        case .confirm: return "з підтвердженням"
        case .drafts: return "лише чернетки"
        case .off: return "заборонено"
        }
    }
    /// Що станеться з відповіддю на питання зі збору (`ZvodkaAnswer`): агент лише готує текст / просить підтвердити / надсилає.
    var answerSends: ZvodkaAnswer.Sends {
        switch self {
        case .allowed: return .agent
        case .confirm: return .afterConfirm
        case .drafts, .off: return .human
        }
    }
    var systemPrompt: String? {
        switch self {
        case .allowed: return nil
        case .confirm: return ExternalAction.systemPrompt
        case .drafts: return "Зовнішні дії (Jira, Slack, Telegram, пошта, календар): нічого не створюй, не змінюй і не надсилай. Читати можна. Що треба зробити назовні — підготуй чернеткою у відповіді, я зроблю сам."
        case .off: return "Зовнішні сервіси (Jira, Slack, Telegram, пошта, календар, будь-які MCP) не використовуй узагалі, навіть для читання. Працюй лише з файлами бази lebase."
        }
    }
}
