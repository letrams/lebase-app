import SwiftUI
import ZvodCore

/// Вкладка «Борда» і вбудоване джерело Jira (MAIN-03c, SET-03n): дошки — з `.lebase/config.json` → `boards`, знімок робить
/// аппка сама (`JiraClient` → `JiraSnapshot`, той самий `projects/<сфера>/jira-dump.json`), повз чергу агента.
/// Токен — Keychain `app.lebase.jira.<site>`; пошта — `config.jira.sites`.
@MainActor
final class BoardModel: ObservableObject {
    /// Вибрана дошка (ключ `JiraBoard.id`); nil — перша.
    @Published var selectedId: String? { didSet { if oldValue != selectedId { statusFilter = nil; assigneeFilter = nil; noteRecent() } } }
    @Published private(set) var data: [String: JiraBoardData] = [:]
    @Published private(set) var loadErrors: [String: String] = [:]
    @Published var statusFilter: String?
    @Published var assigneeFilter: String?
    @Published var byPerson = true
    @Published var search = ""
    /// Групи, розгорнуті повністю («ще N»); решта — перші 3 задачі.
    @Published var expanded: Set<String> = []
    @Published private(set) var refreshing: Set<String> = []
    /// Останнє оновлення по дошках: коли і, якщо не вдалося, — чому.
    struct RefreshResult { let at: Date; let error: JiraError? }
    @Published private(set) var refreshResults: [String: RefreshResult] = [:]
    /// Стан сайту: «токен не приймається» / «немає мережі» — для банера Борди і рядка джерела.
    @Published private(set) var siteErrors: [String: JiraError] = [:]
    /// Хто увійшов на сайті (displayName з `/myself`).
    @Published private(set) var whoami: [String: String] = (UserDefaults.standard.dictionary(forKey: "jiraWhoami") as? [String: String]) ?? [:] {
        didSet { UserDefaults.standard.set(whoami, forKey: "jiraWhoami") }   // MAIN-08: «мої задачі» без входу щоразу
    }
    /// MAIN-08 «Борда коротко»: мої задачі в роботі по всіх дошках (за `whoami` сайту дошки).
    var myInProgress: [JiraIssue] {
        var seen = Set<String>()
        return boards.flatMap { b in data[b.id].map { $0.mine(whoami[b.site] ?? "") } ?? [] }
            .filter { seen.insert($0.key).inserted }.sorted { $0.updated > $1.updated }
    }
    /// Останні відкриті дошки — зверху списку «більше 5» (MAIN-03c).
    @Published private(set) var recent: [String] = UserDefaults.standard.stringArray(forKey: "boardRecent") ?? []
    /// Дошці немає дампу — порожній стан.
    @Published private(set) var missing: Set<String> = []
    @Published private(set) var hidden: [String: [String]] = [:]

    var lebase: URL { didSet { data = [:]; migrated = false; loadAll() } }
    private var loaded = false
    private var migrated = false
    private var timer: Timer?

    init(lebase: URL) {
        self.lebase = lebase
        // Розклад знімка (SET-03n «Як часто»): раз на хвилину перевіряємо, чи настав час, — лише в робочий час.
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    // MARK: Дошки і сайти

    var config: LebaseConfig { AppModel.shared.config }
    /// Усі дошки з налаштувань.
    var boards: [JiraBoard] { config.jiraBoards }
    var selected: JiraBoard? { boards.first { $0.id == selectedId } ?? boards.first }
    var current: JiraBoardData? { selected.flatMap { data[$0.id] } }
    var currentError: String? { selected.flatMap { loadErrors[$0.id] } }
    var sites: [LebaseConfig.Jira.Site] { config.jira?.sites ?? [] }
    var isConnected: Bool { sites.contains { hasToken($0.site) } }

    /// Лише наявність запису (атрибути) — без запиту доступу macOS; можна з таймера і `body`.
    func hasToken(_ site: String) -> Bool { Secrets.exists(source: tokenSource(site)) }
    func tokenSource(_ site: String) -> String { "jira." + site }

    /// Сам токен — поза головним потоком: читання може показати системний запит доступу до Keychain (після нової збірки
    /// чи оновлення змінився підпис), і поки людина не відповість, головний потік стояв би — уся аппка завмирала (23.11).
    private func client(_ site: String) async -> JiraClient? {
        guard let s = sites.first(where: { $0.site == site }) else { return nil }
        let source = tokenSource(site)
        guard let t = await Task.detached(priority: .utility, operation: { Secrets.value(source: source) }).value else { return nil }
        return JiraClient(site: site, email: s.email, token: t)
    }

    func hiddenStatuses(_ b: JiraBoard) -> [String] { hidden[b.id] ?? JiraBoard.defaultHiddenStatuses }

    func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        migrateIfNeeded()
        loadAll()
        for s in sites where whoami[s.site] == nil { checkSite(s.site) }   // MAIN-08: хто я — раз, далі з UserDefaults
    }

    /// Один раз: дошки, що раніше були зашиті в коді, — у налаштування з наявних дампів (у них є сайт і JQL).
    private func migrateIfNeeded() {
        guard !migrated else { return }
        migrated = true
        let dumps = JiraSnapshot.legacyDumps(lebase: lebase)
        guard !dumps.isEmpty else { return }
        var probe = config
        guard probe.migrateJiraBoards(dumps: dumps) else { return }
        AppModel.shared.updateConfig { _ = $0.migrateJiraBoards(dumps: dumps) }
    }

    /// Перечитати дампи (FSEvents після оновлення чи Збору).
    func loadAll() {
        guard loaded else { return }
        let root = lebase
        let previous = data
        let list = boards
        let config = self.config
        Task.detached(priority: .utility) {
            var result: [String: JiraBoardData] = [:]
            var errors: [String: String] = [:]
            var missing: Set<String> = []
            var hidden: [String: [String]] = [:]
            for b in list {
                let h = config.hiddenStatuses(board: b.id)
                hidden[b.id] = h
                do { result[b.id] = try JiraBoardData.load(b, lebase: root, hidden: h) }
                catch {
                    if FileManager.default.fileExists(atPath: b.dumpURL(lebase: root).path) {
                        errors[b.id] = "Не розібрав \(b.dumpPath): \(error.localizedDescription)"
                        if let old = previous[b.id] { result[b.id] = old }   // MAIN-03a: попередній знімок лишається
                    } else {
                        missing.insert(b.id)
                    }
                }
            }
            let (d, e, m, h) = (result, errors, missing, hidden)
            await MainActor.run {
                self.data = d; self.loadErrors = e; self.missing = m; self.hidden = h
                AppModel.shared.agent.hasJiraSnapshot = !d.isEmpty
            }
        }
    }

    // MARK: Знімок

    /// Оновити одну дошку: REST Jira → `jira-dump*.json`. Стан сайту — у `siteErrors`.
    func refresh(_ board: JiraBoard) {
        guard !refreshing.contains(board.id) else { return }
        guard hasToken(board.site) else {
            refreshResults[board.id] = RefreshResult(at: Date(), error: .unauthorized)
            siteErrors[board.site] = .unauthorized
            return
        }
        guard AppModel.shared.network.isOnline else {
            siteErrors[board.site] = .offline
            return
        }
        refreshing.insert(board.id)
        let root = lebase
        let comments = config.boards?.first { $0.boardKey == board.id }?.comments ?? false
        let history = config.boards?.first { $0.boardKey == board.id }?.history ?? false
        Task {
            guard let c = await client(board.site) else {
                // Запис є, але прочитати не дали (відмовили в запиті доступу) — як без токена.
                refreshResults[board.id] = RefreshResult(at: Date(), error: .unauthorized)
                siteErrors[board.site] = .unauthorized
                refreshing.remove(board.id)
                return
            }
            do {
                let rows = try await c.search(jql: board.jql, comments: comments, history: history)
                Self.ensureIgnored(root)
                let url = board.dumpURL(lebase: root)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JiraSnapshot.data(site: board.site, jql: board.jql, rows: rows).write(to: url, options: .atomic)
                refreshResults[board.id] = RefreshResult(at: Date(), error: nil)
                siteErrors[board.site] = nil
            } catch {
                let e = error as? JiraError ?? .http(0, error.localizedDescription)
                refreshResults[board.id] = RefreshResult(at: Date(), error: e)
                if e == .unauthorized || e == .offline { siteErrors[board.site] = e }
                // MOD-30: модулі бачать лише файл — позначка невдалої спроби поруч із попереднім знімком.
                if e != .offline {
                    let url = board.dumpURL(lebase: root)
                    if let d = try? Data(contentsOf: url), let marked = JiraSnapshot.markFailed(d, error: e.text) { try? marked.write(to: url, options: .atomic) }
                }
            }
            refreshing.remove(board.id)
            loadAll()
        }
    }

    /// Перед першим знімком: `projects/*/jira-dump*.json` у `.gitignore` бази — окремим комітом, щоб знімки не пішли в git.
    nonisolated static func ensureIgnored(_ root: URL) {
        let u = root.appendingPathComponent(".gitignore")
        let text = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        guard let new = JiraSnapshot.ignoring(text), (try? new.write(to: u, atomically: true, encoding: .utf8)) != nil else { return }
        _ = try? Git.commit(paths: [".gitignore"], message: "jira: знімки не в git", repo: root)
    }

    /// «Оновити зараз» на сторінці джерела: усі дошки по черзі (не всі разом — обмеження частоти Atlassian).
    func refreshAll() {
        Task {
            for b in boards {
                refresh(b)
                while refreshing.contains(b.id) { try? await Task.sleep(nanoseconds: 300_000_000) }
            }
        }
    }

    /// Розклад: настав інтервал і робочий час — оновити дошки, які давно не оновлювались (давно не відкриті — раз на день).
    private func tick() {
        guard loaded || isConnected, let interval = config.jira?.interval, AppModel.shared.network.isOnline else { return }
        loadIfNeeded()
        for b in boards where !refreshing.contains(b.id) && hasToken(b.site) {
            let last = data[b.id]?.fetchedAt
            let opened = recent.contains(b.id) || b.id == selected?.id
            if JiraSchedule.due(last: last, interval: opened ? interval : 24 * 3600) { refresh(b); return }
        }
    }

    /// Борду відкрили — знімок старший за 15 хв: оновити вибрану дошку (не в режимі «вручну»).
    func refreshOnOpenIfStale() {
        guard let b = selected, config.jira?.interval != nil, hasToken(b.site) else { return }
        if JiraSchedule.staleOnOpen(last: data[b.id]?.fetchedAt) { refresh(b) }
    }

    // MARK: Вхід (SET-03n)

    /// Перевірити і зберегти сайт: `/myself` → токен у Keychain, сайт у конфіг. Повертає ім'я або помилку.
    func signIn(site raw: String, email: String, token: String) async -> Result<String, JiraError> {
        let site = JiraClient.normalizeSite(raw)
        let c = JiraClient(site: site, email: email.trimmed, token: token.trimmed)
        do {
            let who = try await c.myself()
            try? Secrets.set(source: tokenSource(site), value: token.trimmed, label: "Jira · \(site)", kind: "API-токен — лише читання задач")
            AppModel.shared.updateConfig { cfg in
                var j = cfg.jira ?? .init()
                j.sites.removeAll { $0.site == site }
                j.sites.append(.init(site: site, email: email.trimmed))
                cfg.jira = j
            }
            whoami[site] = who
            siteErrors[site] = nil
            return .success(who)
        } catch {
            return .failure(error as? JiraError ?? .http(0, error.localizedDescription))
        }
    }

    /// Перевірити вже збережений вхід (сторінка джерела): «увійшов як …» або червоний стан.
    func checkSite(_ site: String) {
        Task {
            guard let c = await client(site) else { siteErrors[site] = .unauthorized; return }
            do { whoami[site] = try await c.myself(); siteErrors[site] = nil }
            catch { siteErrors[site] = error as? JiraError ?? .offline }
        }
    }

    /// Дошки сайту для «+ Дошка».
    func agileBoards(site: String) async -> Result<[JiraClient.AgileBoard], JiraError> {
        guard let c = await client(site) else { return .failure(.unauthorized) }
        do { return .success(try await c.boards()) } catch { return .failure(error as? JiraError ?? .offline) }
    }

    func boardJQL(site: String, id: Int) async -> String? {
        guard let c = await client(site) else { return nil }
        return try? await c.boardJQL(id)
    }

    /// «+ Дошка» → «Додати»: запис у `config.boards` і перше оновлення.
    func addBoard(site: String, title: String, jql: String, sphere: String, boardId: Int?, hidden: [String], comments: Bool) {
        var keyOut = sphere
        AppModel.shared.updateConfig { cfg in
            var list = cfg.boards ?? []
            let taken = Set(list.map(\.boardKey))
            var key: String? = taken.contains(sphere) ? nil : sphere
            if key == nil {
                let base = Slug.make(title, maxLength: 24)
                var k = base.isEmpty ? "board" : base, n = 2
                while taken.contains(k) { k = "\(base)-\(n)"; n += 1 }
                key = k
            }
            keyOut = key!
            list.append(.init(project: sphere, hiddenStatuses: hidden, key: key == sphere ? nil : key, title: title, site: site,
                              jql: jql, boardId: boardId, comments: comments ? true : nil))
            cfg.boards = list
        }
        selectedId = keyOut
        if let b = boards.first(where: { $0.id == keyOut }) { refresh(b) }
    }

    func removeBoard(_ id: String) {
        AppModel.shared.updateConfig { cfg in cfg.boards?.removeAll { $0.boardKey == id } }
        if selectedId == id { selectedId = nil }
        loadAll()
    }

    func updateBoard(_ id: String, _ change: @escaping (inout LebaseConfig.Board) -> Void) {
        AppModel.shared.updateConfig { cfg in
            guard let i = cfg.boards?.firstIndex(where: { $0.boardKey == id }) else { return }
            change(&cfg.boards![i])
        }
        loadAll()
    }

    /// «Відʼєднати…»: сайти з конфігу і токени з Keychain; дошки і знімки в базі лишаються.
    func disconnect() {
        for s in sites { Secrets.remove(source: tokenSource(s.site)) }
        AppModel.shared.updateConfig { $0.jira = nil }
        siteErrors = [:]; whoami = [:]
    }

    /// «Взяти» з `~/.config/jira/env`: токени — у Keychain, сайти — у конфіг (перевірка — при першому оновленні).
    func importEnv(_ entries: [JiraEnvFile.Entry]) {
        for e in entries {
            try? Secrets.set(source: tokenSource(e.site), value: e.token, label: "Jira · \(e.site)", kind: "API-токен — лише читання задач")
        }
        AppModel.shared.updateConfig { cfg in
            var j = cfg.jira ?? .init()
            for e in entries {
                j.sites.removeAll { $0.site == e.site }
                j.sites.append(.init(site: e.site, email: e.email))
            }
            cfg.jira = j
        }
        for e in entries { checkSite(e.site) }
    }

    private func noteRecent() {
        guard let id = selectedId else { return }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        recent = Array(recent.prefix(5))
        UserDefaults.standard.set(recent, forKey: "boardRecent")
    }

    func resetFilters() { statusFilter = nil; assigneeFilter = nil; search = "" }

    /// MAIN-03a «Не показувати»: Борда без статусів — лише по людях.
    var statusesOff: Bool { selected.map { config.statusMode(board: $0.id) == .none } ?? false }

    var groups: [(title: String, items: [JiraIssue])] {
        current?.groups(status: statusesOff ? nil : statusFilter, assignee: assigneeFilter, search: search, byPerson: byPerson || statusesOff) ?? []
    }

    var shownCount: Int { groups.reduce(0) { $0 + $1.items.count } }
}
