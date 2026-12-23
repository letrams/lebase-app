import Foundation

/// Вид підключення джерела (SET-03h «Джерела v2»): через Claude — конектори claude.ai і MCP-сервери Claude Code,
/// їх читає агент під час збору; вбудовані — Lebase підключає сама (вхід Telegram, папка з файлами);
/// скрипти — модулі з `sync.by: script` і позначкою `source` у маніфесті.
public enum SourceKind: String, Sendable, CaseIterable, Equatable {
    case claude, builtin, script

    /// Заголовок групи: «ЧЕРЕЗ CLAUDE».
    public var title: String {
        switch self {
        case .claude: return "Через Claude"
        case .builtin: return "Вбудовані в Lebase"
        case .script: return "Скрипти"
        }
    }

    /// Бейдж у рядку каталогу і на сторінці джерела.
    public var badge: String {
        switch self {
        case .claude: return "через Claude"
        case .builtin: return "вбудоване"
        case .script: return "скрипт"
        }
    }

    /// Підпис групи на SET-03h.
    public var about: String {
        switch self {
        case .claude: return "конектори claude.ai і MCP-сервери Claude Code · читає агент під час збору"
        case .builtin: return "Lebase підключає сам — Claude для входу не потрібен"
        case .script: return "модулі, які написав агент: забирають дані за розкладом і кладуть у базу"
        }
    }

    /// Пояснення виду в каталозі (SET-03m).
    public var explain: String {
        switch self {
        case .claude: return "конектор claude.ai або MCP-сервер Claude Code. Читає агент під час збору; на API-ключі — лише свої MCP."
        case .builtin: return "Lebase підключає сама: вхід Telegram, папка з файлами. Не залежить від конекторів Claude."
        case .script: return "модуль зі скриптом (sync.by: script): агент пише один раз, далі скрипт забирає дані сам за розкладом."
        }
    }

    /// Вид пункту каталогу: Telegram і папки — вбудовані, решта — через Claude.
    public static func of(_ item: SourceCatalogItem) -> SourceKind {
        if item.kind == .folder || item.kind == .builtin || item.match.contains("telegram") { return .builtin }
        return .claude
    }
}

/// Рядок «Джерел v2»: одне джерело з видом, чесним станом і підсумком останнього збору.
public struct SourceRow: Equatable, Sendable, Identifiable {
    /// Словник станів (SET-03i).
    public enum State: Equatable, Sendable {
        /// Збір читав джерело в останньому прогоні без помилок.
        case collecting
        /// Додано після останнього збору (або збору ще не було).
        case notReadYet
        /// Вхід застарів.
        case needsLogin
        /// Конектор claude.ai, а агент іде через API-ключ.
        case subscriptionOnly
        /// Сервер не стартував, скрипт упав або прогін не прочитав — з текстом.
        case failed(String?)
        /// Підключено в Claude, але Lebase не читає.
        case notCollected
        /// Підключено, але Збір не запускається без Claude Code.
        case waitingClaude
        /// Сервер у минулому прогоні не встиг стартувати (Claude Code показав його `pending`), а зараз підключений —
        /// разове, не помилка (17.11: Telegram «не підключився в цій сесії», хоча вхід у порядку).
        case slowStart

        public var label: String {
            switch self {
            case .collecting: return "у зборі"
            case .notReadYet: return "ще не читав"
            case .needsLogin: return "треба увійти"
            case .subscriptionOnly: return "лише з підпискою"
            case .failed: return "помилка"
            case .notCollected: return "не в зборі"
            case .waitingClaude: return "чекає Claude Code"
            case .slowStart: return "не встиг"
            }
        }

        /// Колір бейджа: green | yellow | red | faint.
        public var tone: String {
            switch self {
            case .collecting: return "green"
            case .needsLogin, .subscriptionOnly, .waitingClaude, .slowStart: return "yellow"
            case .failed: return "red"
            case .notReadYet, .notCollected: return "faint"
            }
        }

        /// Джерело не читається з причини, яку людина може прибрати (рядок «! 2 не читаються» над списком).
        public var isProblem: Bool {
            switch self {
            case .needsLogin, .subscriptionOnly, .failed: return true
            default: return false
            }
        }
    }

    /// Ім'я в `.lebase/config.json` → `sources[].name`: сервер (`claude mcp list`), `folder:<шлях>`, `module:<id>`.
    public var id: String
    public var kind: SourceKind
    public var title: String
    /// Звідки: «claude.ai · конектор», «Claude Code · свій сервер», «вхід у Lebase», «модуль · щодня 8:00 · v2».
    public var origin: String
    public var role: String
    public var state: State
    /// Колонка «ОСТАННІЙ ЗБІР»: «14 нових → 5 у Хвости», «нового немає», «не читав — вхід застарів».
    public var lastLine: String
    /// Ім'я сервера Claude Code (лише `.claude` і Telegram).
    public var server: String?
    /// Модуль (лише `.script`).
    public var moduleId: String?

    public init(id: String, kind: SourceKind, title: String, origin: String, role: String, state: State, lastLine: String,
                server: String? = nil, moduleId: String? = nil) {
        self.id = id; self.kind = kind; self.title = title; self.origin = origin; self.role = role; self.state = state
        self.lastLine = lastLine; self.server = server; self.moduleId = moduleId
    }

    /// Рядок «! не читаються»: «Gmail — треба увійти в claude.ai», «Grafana — скрипт впав».
    public var problemText: String {
        switch state {
        case .needsLogin: return "\(title) — треба увійти" + (origin.hasPrefix("claude.ai") ? " в claude.ai" : "")
        case .subscriptionOnly: return "\(title) — лише з підпискою"
        case .failed(let e):
            if kind == .script { return "\(title) — скрипт упав" + (e.map { ": \($0)" } ?? "") }
            return "\(title) — " + (e ?? "не відповідає")
        default: return title
        }
    }
}

/// Скрипт-модуль, позначений як джерело: що про нього знає аппка (маніфест і журнал синку).
public struct ScriptSource: Equatable, Sendable {
    public var id: String
    public var name: String
    public var version: Int
    public var role: String
    public var takes: String?
    /// `sync.every` маніфесту.
    public var every: String?
    /// Останній запуск: вдався чи ні (nil — ще не було), коли і що сказав.
    public var ok: Bool?
    public var at: Date?
    public var note: String?
    /// Скрипт імпортованого модуля вимкнено людиною.
    public var off: Bool

    public init(id: String, name: String, version: Int, role: String, takes: String? = nil, every: String? = nil,
                ok: Bool? = nil, at: Date? = nil, note: String? = nil, off: Bool = false) {
        self.id = id; self.name = name; self.version = version; self.role = role; self.takes = takes; self.every = every
        self.ok = ok; self.at = at; self.note = note; self.off = off
    }

    /// Модуль стає джерелом лише з позначкою `source` і скриптом синку.
    public init?(_ m: ModuleManifest, sync: ModuleSyncState? = nil, off: Bool = false) {
        guard let s = m.source, m.isScriptSync else { return nil }
        self.init(id: m.id, name: m.name, version: m.version, role: s.role, takes: s.takes, every: m.sync?.every,
                  ok: sync?.ok, at: sync?.lastAt, note: sync?.note, off: off)
    }
}

/// «Джерела v2» (SET-03h / SET-03i): три групи, чесний стан і «N з M джерел читає Збір».
public struct SourcesBoard: Equatable, Sendable {
    /// Що відомо про список Claude Code.
    public enum ClaudeList: Equatable, Sendable {
        case listed
        /// `claude mcp list` ще йде.
        case checking
        /// Ще не питали.
        case unknown
        /// Claude Code не знайдено.
        case noClaude
    }

    /// Плашка над списком.
    public enum Banner: Equatable, Sendable { case apiKey, noClaude, empty }

    public var claude: [SourceRow] = []
    public var builtin: [SourceRow] = []
    public var script: [SourceRow] = []
    /// Конектори Claude Code, які Збір не читає («Ще 3 конектори… · Показати»).
    public var others: [SourceRow] = []
    public var claudeList: ClaudeList = .listed
    public var usesApiKey = false

    public init() {}

    public var rows: [SourceRow] { claude + builtin + script }
    /// «6 з 8 джерел читає Збір»: у зборі — лише прочитані останнім прогоном.
    public var reading: Int { rows.filter { $0.state == .collecting }.count }
    public var total: Int { rows.filter { $0.state != .notCollected }.count }
    public var problems: [SourceRow] { rows.filter { $0.state.isProblem } }

    public var banner: Banner? {
        if claudeList == .noClaude { return .noClaude }
        if usesApiKey, claude.contains(where: { $0.state == .subscriptionOnly }) { return .apiKey }
        if claudeList == .listed, rows.isEmpty { return .empty }
        return nil
    }

    /// Ролі, з яких без запису в конфігу Збір читає підключені джерела (як `SourcesSettings.collectRoles`).
    public static let collectRoles: Set<String> = ["meetings", "chats", "mail", "calendar", "tasks"]

    /// Без запису в конфігу збір читає лише підключені джерела ролей, звідки буває нове для мене.
    public static func collects(_ srv: McpServer, _ b: LebaseConfig.SourceBinding?) -> Bool {
        b?.enabled ?? (collectRoles.contains(srv.guessedRole) && srv.status == .connected)
    }

    public static func moduleName(_ id: String) -> String { "module:" + id }

    /// Зібрати дошку. `servers` nil — список ще не отримано (`checking` — питаємо зараз).
    public static func build(servers: [McpServer]?, checking: Bool, claudeFound: Bool, usesApiKey: Bool,
                             bindings: [LebaseConfig.SourceBinding], scripts: [ScriptSource],
                             lastRun: ZvodkaRun?, home: String = NSHomeDirectory(), now: Date = Date()) -> SourcesBoard {
        var b = SourcesBoard()
        b.usesApiKey = usesApiKey
        b.claudeList = !claudeFound ? .noClaude : servers != nil ? .listed : checking ? .checking : .unknown
        let all = McpServer.deduped((servers ?? []).filter { $0.status != .notConfigured })
        let telegramOwn = TelegramSetup.detect(servers ?? []) == .lebase
        func binding(_ name: String) -> LebaseConfig.SourceBinding? { bindings.first { $0.name == name } }

        // Через Claude: усе з `claude mcp list`, крім Telegram від Lebase (він вбудований).
        if claudeFound {
            for srv in all where !(telegramOwn && srv.name == TelegramSetup.serverName) {
                let bnd = binding(srv.name)
                let role = bnd?.role ?? srv.guessedRole
                let origin = srv.isClaudeAi ? "claude.ai · конектор"
                    : srv.name.hasPrefix("plugin:") ? "Claude Code · плагін"
                    : bnd?.custom == true ? "Claude Code · свій сервер" : "Claude Code · сервер"
                var row = SourceRow(id: srv.name, kind: .claude, title: srv.title.capitalizedFirst, origin: origin, role: role,
                                    state: .notCollected, lastLine: "", server: srv.name)
                // Конектор claude.ai на API-ключі лишається в групі з жовтим «лише з підпискою», а не ховається в «Ще N».
                let shown = collects(srv, bnd) || (bnd == nil && srv.status == .subscriptionOnly && collectRoles.contains(srv.guessedRole))
                if shown {
                    resolve(&row, serverStatus: srv.status, run: lastRun)
                    b.claude.append(row)
                } else {
                    row.lastLine = "підключено в Claude"
                    b.others.append(row)
                }
            }
        }

        // Вбудовані: Telegram від Lebase і папки з файлами.
        if telegramOwn, let srv = (servers ?? []).first(where: { $0.name == TelegramSetup.serverName }), binding(srv.name)?.enabled != false {
            var row = SourceRow(id: srv.name, kind: .builtin, title: "Telegram", origin: "вхід у Lebase · читає telegram-mcp", role: "chats",
                                state: .notReadYet, lastLine: "", server: srv.name)
            if claudeFound { resolve(&row, serverStatus: srv.status, run: lastRun) } else { waiting(&row, run: lastRun) }
            b.builtin.append(row)
        }
        for f in bindings where f.name.hasPrefix("folder:") && f.enabled {
            let path = String(f.name.dropFirst(7))
            let short = (path as NSString).lastPathComponent
            var row = SourceRow(id: f.name, kind: .builtin, title: "Папка «\(short)»", origin: path, role: f.role,
                                state: .notReadYet, lastLine: "")
            if claudeFound { resolve(&row, serverStatus: nil, run: lastRun) } else { waiting(&row, run: lastRun) }
            b.builtin.append(row)
        }

        // Скрипти: модулі з позначкою `source`.
        for s in scripts {
            let name = moduleName(s.id)
            let on = binding(name)?.enabled ?? true
            var row = SourceRow(id: name, kind: .script, title: s.name, origin: scriptOrigin(s), role: binding(name)?.role ?? s.role,
                                state: .notCollected, lastLine: scriptLine(s), moduleId: s.id)
            if on {
                if s.ok == false { row.state = .failed(s.note) }
                else if !claudeFound { row.state = .waitingClaude; row.lastLine = s.at.map { DateFormats.HHmm.string(from: $0) + " · дані лежать у базі" } ?? "чекає Claude Code" }
                else { resolve(&row, serverStatus: nil, run: lastRun, keepLine: true) }
            }
            b.script.append(row)
        }
        return b
    }

    /// Скрипт-джерела без запису в `sources[]`: скіл Збору читає джерела з конфігу, тож модулю з позначкою `source`
    /// потрібен запис `module:<id>` (роль з маніфесту, увімкнено). Наявний запис (зокрема вимкнений) не чіпаємо.
    public static func missingScriptBindings(bindings: [LebaseConfig.SourceBinding], scripts: [ScriptSource]) -> [LebaseConfig.SourceBinding] {
        scripts.filter { s in !bindings.contains { $0.name == moduleName(s.id) } }
            .map { LebaseConfig.SourceBinding(name: moduleName($0.id), role: $0.role, enabled: true) }
    }

    /// Без повторів за `name` (перший лишається): ранні версії могли дописати те саме `module:<id>` кілька разів.
    public static func dedupedBindings(_ b: [LebaseConfig.SourceBinding]) -> [LebaseConfig.SourceBinding] {
        var seen = Set<String>()
        return b.filter { seen.insert($0.name).inserted }
    }

    /// Папки скрипт-джерел для «чи є нове» (`ZvodkaPrecheck`): папка модуля відносно кореня бази.
    public static func scriptFolders(bindings: [LebaseConfig.SourceBinding]) -> [String] {
        bindings.filter { $0.enabled && $0.name.hasPrefix("module:") }.map { ".lebase/modules/" + $0.name.dropFirst(7) }
    }

    /// «модуль · щодня 8:00 · v2».
    public static func scriptOrigin(_ s: ScriptSource) -> String {
        var parts = ["модуль"]
        if let e = s.every { parts.append(everyLabel(e)) }
        parts.append("v\(s.version)")
        return parts.joined(separator: " · ")
    }

    public static func everyLabel(_ every: String) -> String {
        switch every.lowercased() {
        case "manual": return "вручну"
        case "1d": return "щодня"
        case "1h": return "щогодини"
        default:
            guard let i = ModuleSync.interval(every) else { return every }
            return i >= 86_400 ? "раз на \(Int(i / 86_400)) дн." : i >= 3600 ? "кожні \(Int(i / 3600)) год" : "кожні \(Int(i / 60)) хв"
        }
    }

    /// «08:00 · 3 записи» / «10:00 — ключ не підходить (401)» / «ще не запускався».
    public static func scriptLine(_ s: ScriptSource) -> String {
        guard let at = s.at else { return s.off ? "скрипт вимкнено" : "ще не запускався" }
        let t = DateFormats.HHmm.string(from: at)
        let note = s.note.map { $0.replacingOccurrences(of: "\n", with: " ") } ?? ""
        if s.ok == false { return t + " — " + (note.isEmpty ? "скрипт упав" : note) }
        return note.isEmpty ? t : t + " · " + note
    }

    /// Стан з `claude mcp list` і останнього прогону: зелене — лише якщо прогін справді прочитав джерело.
    static func resolve(_ row: inout SourceRow, serverStatus: McpServer.Status?, run: ZvodkaRun?, keepLine: Bool = false) {
        switch serverStatus {
        case .needsAuth?: row.state = .needsLogin; row.lastLine = "не читає — вхід застарів"; return
        case .failed?: row.state = .failed("сервер не відповідає"); row.lastLine = "не читає — сервер не відповідає"; return
        case .subscriptionOnly?: row.state = .subscriptionOnly; row.lastLine = "агент на API-ключі цього конектора не бачить"; return
        default: break
        }
        guard let run else { row.state = .notReadYet; if !keepLine { row.lastLine = "збору ще не було" }; return }
        guard let s = match(row, in: run) else { row.state = .notReadYet; if !keepLine { row.lastLine = "ще не читав" }; return }
        if let e = s.error, !e.isEmpty {
            if isSlowStart(e), serverStatus == .connected || serverStatus == nil {
                row.state = .slowStart; row.lastLine = "не встиг підключитись — спробую наступного разу"; return
            }
            row.state = .failed(e); row.lastLine = "не прочитав — " + e; return
        }
        row.state = .collecting
        if !keepLine || (s.read ?? 0) > 0 { row.lastLine = readLine(row, s, run: run) }
    }

    /// Помилка прогону — лише повільний старт сервера: «не підключився в цій сесії», «pending», «ще стартував».
    public static func isSlowStart(_ e: String) -> Bool {
        let t = e.lowercased()
        return ["не підключився в цій сесії", "не встиг", "pending", "still connecting", "ще стартував", "ще запускався"].contains { t.contains($0) }
    }

    /// Без Claude Code Збір не йде: вбудовані показують, що вже чекає.
    static func waiting(_ row: inout SourceRow, run: ZvodkaRun?) {
        row.state = .waitingClaude
        row.lastLine = run?.finishedAt.map { "останній збір " + DateFormats.ddMM.string(from: $0) } ?? "чекає Claude Code"
    }

    /// «14 нових → 5 у Хвости» / «нового немає».
    public static func readLine(_ row: SourceRow, _ s: ZvodkaSource, run: ZvodkaRun) -> String {
        let read = s.read ?? 0
        let tails = s.tails ?? findings(for: row, in: run).filter { [.task, .update, .close].contains($0.kind) }.count
        if read == 0 { return row.id.hasPrefix("folder:") ? "нових файлів немає" : "нового немає" }
        let noun = row.id.hasPrefix("folder:") ? "\(read) \(Plural.uk(read, "новий файл", "нові файли", "нових файлів"))"
            : "\(read) \(Plural.uk(read, "нове", "нові", "нових"))"
        return tails > 0 ? "\(noun) → \(tails) у Хвости" : noun
    }

    /// Запис прогону про це джерело: за точним `name`, інакше за коротким `name` чи id чипа («slack» ↔ «claude.ai Slack»).
    public static func match(_ row: SourceRow, in run: ZvodkaRun) -> ZvodkaSource? {
        if let s = run.sources.first(where: { $0.name == row.id }) { return s }
        let key = chipKey(row)
        return run.sources.first { s in
            // Коротка назва («Slack», «slack») — те саме джерело; повна назва іншого сервера, папка чи модуль — ні.
            if let n = s.name, n.contains(":") || n.hasPrefix("claude.ai ") { return false }
            return ZvodkaRuns.chipId(s.name ?? s.id) == key
        }
    }

    static func chipKey(_ row: SourceRow) -> String {
        if let m = row.moduleId { return m.lowercased() }
        return ZvodkaRuns.chipId(row.server.map { McpServer.title(of: $0) } ?? row.title)
    }

    /// Знахідки прогону з цього джерела («Slack · #team-dev · 16:42» → slack) — «ЩО ВЗЯВ ОСТАННІЙ ЗБІР» (SET-03j).
    public static func findings(for row: SourceRow, in run: ZvodkaRun) -> [ZvodkaFinding] {
        let key = chipKey(row)
        return run.findings.filter { f in
            guard let src = f.source ?? f.task_source else { return false }
            let head = src.components(separatedBy: " · ").first ?? src
            return ZvodkaRuns.chipId(head) == key || ZvodkaRuns.chipId(src) == key
        }
    }

    /// Що сталося зі знахідкою — для рядка «ЩО ВЗЯВ»: «у Хвостах», «в Inbox», «чекає», «відхилено».
    public static func outcome(_ f: ZvodkaFinding) -> String {
        switch f.status {
        case .rejected: return "відхилено"
        case .proposed: return "чекає"
        case .applied, .accepted:
            switch f.kind {
            case .task, .update, .close: return "у Хвостах"
            case .inbox, .note: return "в Inbox"
            case .question: return "відповів"
            }
        }
    }

    /// Підсумок прогону над списком: прочитано і пішло в Хвости по всіх джерелах.
    public static func totals(_ run: ZvodkaRun) -> (read: Int, tails: Int) {
        let read = run.sources.reduce(0) { $0 + ($1.read ?? 0) }
        let tails = run.findings.filter { [.task, .update, .close].contains($0.kind) && $0.status != .rejected }.count
        return (read, tails)
    }
}
