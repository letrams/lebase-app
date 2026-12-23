import Foundation

/// lebase-MCP (`docs/specs/lebase-mcp.md`): інструменти аппки для агента, який пише і доглядає модулі.
/// MCP через stdio, JSON-RPC 2.0 рядками. Усе — в межах модуля: читати лише `reads` + `writes`, писати лише `writes`
/// (`ModuleAPI.allowed`: приватне, `.git` і вихід за межі — ніколи). Сервер запускає `claude -p` аппки
/// (`--mcp-config`), бінар `lebase-mcp` у бандлі — лише обгортка над `handle(_:)`.
public struct LebaseMCP {
    public static let serverName = "lebase"
    public static let protocolVersion = "2025-06-18"
    /// Найбільший файл, що віддаємо або приймаємо за один виклик.
    public static let maxBytes = 512 * 1024

    /// Результат перевірки модуля аппкою (`lebase://debug/check`): зауваження і знімки.
    public struct CheckResult: Equatable, Sendable {
        public var issues: [String]
        public var shots: [String]
        public init(issues: [String], shots: [String]) { self.issues = issues; self.shots = shots }
    }

    public let lebase: URL
    /// Які інструменти видно (`--tools info` → лише довідка про аппку); nil — усі.
    public var only: Set<String>?
    /// Перевірка зі знімками — її вміє лише запущена аппка (рендер WKWebView); nil — аппка не відповіла.
    public var check: (String) -> CheckResult?
    public var version: String
    /// Запуск скрипта синку модуля — теж лише запущена аппка (ключі в Keychain, мережа, межі); nil — не відповіла.
    /// Другий аргумент — копія бази зі зміною модуля (пробний запуск з копії, без запису) або nil.
    public var syncRun: (String, String?) -> SyncRunResult?

    public struct SyncRunResult: Sendable {
        public var ok: Bool
        public var note: String
        /// `secret` / `offline` / `timeout` / `script` / `helper` — чому впав.
        public var reason: String
        public var log: [String]
        public var files: Int
        /// Пробний запуск з копії зміни: нічого не записано; `wouldWrite` — що скрипт записав би.
        public var dry: Bool
        public var wouldWrite: [String]
        public init(ok: Bool, note: String, reason: String = "", log: [String] = [], files: Int = 0, dry: Bool = false, wouldWrite: [String] = []) {
            self.ok = ok; self.note = note; self.reason = reason; self.log = log; self.files = files; self.dry = dry; self.wouldWrite = wouldWrite
        }
    }

    public init(lebase: URL, version: String = "1", check: @escaping (String) -> CheckResult? = { _ in nil },
                syncRun: @escaping (String, String?) -> SyncRunResult? = { _, _ in nil }) {
        self.lebase = lebase; self.version = version; self.check = check; self.syncRun = syncRun
    }

    // MARK: - Інструменти

    public struct Tool: Sendable {
        public let name: String
        public let description: String
        public let properties: [String: String]   // імʼя → опис (усі рядки)
        public let required: [String]
        /// Пише в базу — у «лише читати» агенту не дається.
        public let writes: Bool
    }

    public static let tools: [Tool] = [
        Tool(name: "lebase_module_api", description: "Специфікація модулів Lebase: маніфест, міст window.lebase, стиль lebase.css, обовʼязкові стани, правила. Читай замість коду аппки.",
             properties: [:], required: [], writes: false),
        Tool(name: "lebase_app_info", description: "Де що в аппці Lebase (екрани, налаштування, точні назви кнопок) і що в базі: сфери, підключені джерела за ролями, модулі. Виклич, перш ніж пояснювати людині, куди натиснути. Без приватного.",
             properties: [:], required: [], writes: false),
        Tool(name: "lebase_module_list", description: "Модулі в .lebase/modules: id, назва, версія, увімкнено, місця, синк, останній синк.",
             properties: [:], required: [], writes: false),
        Tool(name: "lebase_module_read", description: "Прочитати файл даних модуля або перелічити папку — лише в межах reads і writes його маніфесту.",
             properties: ["id": "id модуля (папка в .lebase/modules)", "path": "шлях відносно кореня бази, напр. english/words.md"],
             required: ["id", "path"], writes: false),
        Tool(name: "lebase_module_write", description: "Записати текстовий файл даних модуля (UTF-8, цілком) — лише в межах writes його маніфесту. Коміт робить аппка.",
             properties: ["id": "id модуля", "path": "шлях відносно кореня бази", "text": "увесь новий вміст файлу"],
             required: ["id", "path", "text"], writes: true),
        Tool(name: "lebase_module_check", description: "Перевірка модуля аппкою: маніфест, стиль, контраст, знімки панелі й блоку в обох темах. Повертає зауваження і шляхи PNG. Кажи «готово» лише після чистої перевірки.",
             properties: ["id": "id модуля"], required: ["id"], writes: false),
        Tool(name: "lebase_module_sync_run", description: "Запустити скрипт синку модуля (sync.js, sync.by: \"script\") у справжній аппці: з ключами з Keychain, мережею лише до network модуля і записом у його файли. Повертає підсумок, журнал lebase.log і помилку. Кажи «готово» лише після вдалого запуску. Коли міняєш модуль у копії бази (worktree), передай її шлях у worktree: скрипт візьметься з копії і запуститься пробно — нічого не запише, покаже, що записав би.",
             properties: ["id": "id модуля", "worktree": "шлях копії бази зі зміною модуля (лише під час зміни модуля): пробний запуск sync.js з копії, без запису"],
             required: ["id"], writes: true),
    ]

    public static func toolNames(readOnly: Bool, infoOnly: Bool = false) -> [String] {
        tools.filter { (!readOnly || !$0.writes) && (!infoOnly || infoTools.contains($0.name)) }.map { "mcp__\(serverName)__\($0.name)" }
    }

    /// Довідка для розмов поза модулями: де що в аппці, сфери, джерела — щоб агент не вигадував назв кнопок (17.11).
    public static let infoTools: Set<String> = ["lebase_app_info"]

    /// Чи давати розмові лише довідку `lebase_app_info`: треди, задачі агенту, відповіді, довільні запити людини.
    /// Збір, Inbox, порядок хвостів і службові ходи (пропозиції Inbox, нове джерело, синк модуля) — ні: їм вона не потрібна.
    public static func wantsInfo(_ job: AgentJobKind) -> Bool {
        if wants(job) { return false }
        switch job {
        case .thread, .task, .reply: return true
        case .custom(let p):
            return !(p.hasPrefix(InboxSuggestion.marker) || p.hasPrefix(SourceQuick.marker) || p.hasPrefix(SourceQuick.probeMarker))
        default: return false
        }
    }

    // MARK: - Аргументи для claude -p

    /// Чи давати lebase-MCP цьому запуску: лише роботі з модулями (створення, зміна, синк, скидання прогресу) —
    /// іншим запускам ці інструменти лише додають контексту.
    public static func wants(_ job: AgentJobKind) -> Bool {
        switch job {
        case .moduleCreate, .moduleChange: return true
        case .custom(let p): return ModuleSync.moduleId(inPrompt: p) != nil || p.hasPrefix(AppPrompts.moduleResetMarker)
        default: return false
        }
    }

    /// `--mcp-config` з одним сервером і `--allowedTools` на його інструменти (у режимах з підтвердженням MCP без
    /// allow-правила відхиляється). «Лише читати» — без інструментів запису.
    public static func cliArgs(binary: String, lebase: String, readOnly: Bool, infoOnly: Bool = false) -> [String] {
        let serverArgs = ["--base", lebase] + (infoOnly ? ["--tools", "info"] : [])
        let cfg: [String: Any] = ["mcpServers": [serverName: ["type": "stdio", "command": binary, "args": serverArgs]]]
        guard let data = try? JSONSerialization.data(withJSONObject: cfg, options: [.sortedKeys, .withoutEscapingSlashes]),
              let json = String(data: data, encoding: .utf8) else { return [] }
        return ["--mcp-config", json, "--allowedTools", toolNames(readOnly: readOnly, infoOnly: infoOnly).joined(separator: ",")]
    }

    // MARK: - JSON-RPC

    /// Один рядок запиту → рядок відповіді; nil — сповіщення (відповіді немає) або порожній рядок.
    public func handle(_ line: String) -> String? {
        let t = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        guard let obj = try? JSONSerialization.jsonObject(with: Data(t.utf8)) as? [String: Any] else {
            return Self.encode(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"]])
        }
        let id = obj["id"]
        guard let method = obj["method"] as? String else {
            return id == nil ? nil : Self.encode(["jsonrpc": "2.0", "id": id!, "error": ["code": -32600, "message": "Invalid request"]])
        }
        // Сповіщення (без id) — без відповіді.
        guard let id else { return nil }
        let params = obj["params"] as? [String: Any] ?? [:]
        func ok(_ result: Any) -> String? { Self.encode(["jsonrpc": "2.0", "id": id, "result": result]) }
        switch method {
        case "initialize":
            let asked = params["protocolVersion"] as? String
            return ok(["protocolVersion": asked ?? Self.protocolVersion,
                       "capabilities": ["tools": ["listChanged": false]],
                       "serverInfo": ["name": Self.serverName, "version": version]])
        case "ping":
            return ok([String: Any]())
        case "tools/list":
            return ok(["tools": Self.tools.filter { only?.contains($0.name) ?? true }.map(Self.schema)])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            if let only, !only.contains(name) { return ok(["content": [["type": "text", "text": "Інструмент \(name) у цій розмові недоступний."]], "isError": true]) }
            let (text, isError) = call(name, args)
            return ok(["content": [["type": "text", "text": text]], "isError": isError])
        default:
            return Self.encode(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]])
        }
    }

    static func schema(_ t: Tool) -> [String: Any] {
        var props: [String: Any] = [:]
        for (k, d) in t.properties { props[k] = ["type": "string", "description": d] }
        return ["name": t.name, "description": t.description,
                "inputSchema": ["type": "object", "properties": props, "required": t.required]]
    }

    static func encode(_ obj: [String: Any]) -> String? {
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    // MARK: - Виклики

    /// (текст відповіді, чи помилка).
    public func call(_ name: String, _ args: [String: Any]) -> (String, Bool) {
        func str(_ k: String) -> String? { (args[k] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
        switch name {
        case "lebase_module_api":
            return (ModuleAPI.spec, false)
        case "lebase_app_info":
            return (appInfo(), false)
        case "lebase_module_list":
            return (moduleList(), false)
        case "lebase_module_read":
            guard let id = str("id"), let path = str("path") else { return ("Потрібні id і path.", true) }
            return read(id: id, path: path)
        case "lebase_module_write":
            guard let id = str("id"), let path = str("path"), let text = args["text"] as? String else { return ("Потрібні id, path і text.", true) }
            return write(id: id, path: path, text: text)
        case "lebase_module_check":
            guard let id = str("id") else { return ("Потрібен id.", true) }
            guard manifest(id) != nil else { return ("Модуля «\(id)» немає або manifest.json не читається.", true) }
            guard let r = check(id) else {
                return ("Аппка не відповіла на перевірку за 90 с (вона має бути запущена). Перевір сам: manifest.json, <meta charset>, лише lebase.css.", true)
            }
            let head = r.issues.isEmpty ? "Зауважень немає." : "Зауваження (\(r.issues.count)):\n" + r.issues.map { "- \($0)" }.joined(separator: "\n")
            let shots = r.shots.isEmpty ? "" : "\n\nЗнімки (подивись кожен):\n" + r.shots.map { "- \($0)" }.joined(separator: "\n")
            return (head + shots, !r.issues.isEmpty)
        case "lebase_module_sync_run":
            guard let id = str("id") else { return ("Потрібен id.", true) }
            let worktree = str("worktree").flatMap { $0.isEmpty ? nil : $0 }
            if worktree == nil {
                guard let m = manifest(id) else { return ("Модуля «\(id)» немає або manifest.json не читається.", true) }
                guard m.isScriptSync else { return ("У модуля «\(id)» немає скрипта синку: у manifest.json потрібне \"sync\": {\"by\": \"script\"}.", true) }
            } else if id.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) == nil {
                return ("Негодящий id модуля.", true)
            }
            guard let r = syncRun(id, worktree) else { return ("Аппка не відповіла на запуск скрипта за 90 с (вона має бути запущена).", true) }
            return (Self.syncRunText(r), !r.ok)
        default:
            return ("Невідомий інструмент: \(name)", true)
        }
    }

    /// Підсумок запуску скрипта для агента: що сталось і що робити далі.
    static func syncRunText(_ r: SyncRunResult) -> String {
        var lines: [String] = []
        if r.ok, r.dry {
            lines.append("Пробний запуск з копії пройшов: \(r.note.isEmpty ? "без підсумку" : r.note). У базу нічого не записано.")
            lines.append(r.wouldWrite.isEmpty ? "Скрипт нічого не записав би (якщо мав — перевір lebase.write і шляхи; «без змін» — теж нормально)."
                         : "Записав би:\n" + r.wouldWrite.map { "  \($0)" }.joined(separator: "\n"))
        } else if r.ok {
            lines.append("Скрипт пройшов: \(r.note.isEmpty ? "без підсумку" : r.note). Змінено файлів: \(r.files).")
            if r.files == 0 { lines.append("Жодного файлу не змінено — якщо це перший запуск, скрипт нічого не записав: перевір lebase.write і шляхи.") }
        } else {
            lines.append("Скрипт упав: \(r.note)")
            switch r.reason {
            case "secret": lines.append("Бракує ключа: людина ще не додала його. Це не помилка скрипта — не обходь, лиши зрозумілу помилку «Додай … у налаштуваннях модуля».")
            case "offline": lines.append("Немає мережі — це не помилка скрипта; спробуй ще раз пізніше.")
            case "timeout": lines.append("Скрипт має вкладатись у 60 с і 50 запитів: менше сторінок, без зайвих запитів.")
            case ModuleScriptGate.offReason: lines.append("Модуль імпортований, і людина ще не ввімкнула його скрипт — запустити не можна. Скажи їй: Налаштування модуля → «Скрипт увімкнено».")
            case "helper": lines.append("У цій збірці аппки немає помічника скриптів — запуск неможливий, скажи про це людині.")
            default: lines.append("Виправ sync.js і запусти ще раз.")
            }
        }
        if !r.log.isEmpty { lines.append("Журнал:\n" + r.log.map { "  \($0)" }.joined(separator: "\n")) }
        return lines.joined(separator: "\n")
    }

    /// Приватна зона цієї бази — з її конфіга (порожньо / бите → `me/med`) плюс типова, як `PrivatePaths.agentDeny`.
    /// Власний список, а не глобальний `PrivatePaths.current`: сервер не залежить від того, хто і що туди поставив.
    var privateList: [String] {
        var out = PrivatePaths.resolve(LebaseConfig.load(lebase: lebase).privatePaths)
        for d in PrivatePaths.resolve(nil) where !out.contains(d) { out.append(d) }
        return out
    }

    func isPrivate(_ p: String) -> Bool { PrivatePaths.contains(p, in: privateList) }

    func manifest(_ id: String) -> ModuleManifest? {
        guard id.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) != nil else { return nil }
        return ModuleAPI.list(lebase: lebase).first { $0.folder == id }?.manifest
    }

    func read(id: String, path: String) -> (String, Bool) {
        guard let m = manifest(id) else { return ("Модуля «\(id)» немає або manifest.json не читається.", true) }
        let p = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        let url = lebase.appendingPathComponent(p)
        var isDir: ObjCBool = false
        let exists = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        if exists, isDir.boolValue {
            // Папка: лише записи, які модуль має право читати.
            // Після симлінків — у межах бази і не в службовому/приватному; чужий модуль — ні.
            guard Self.dirAllowed(p, patterns: m.reads + m.writes), !isPrivate(p), !Self.escapes(url, root: lebase),
                  !ModuleAPI.isOtherModuleData(p, module: m.id) else { return (denied(p, m, write: false), true) }
            let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
            let rel = names.filter { !$0.hasPrefix(".") }.sorted().map { (p.hasSuffix("/") ? p : p + "/") + $0 }
                .filter { !isPrivate($0) && !ModuleAPI.isOtherModuleData($0, module: m.id)
                    && (ModuleAPI.allowed($0, patterns: m.reads + m.writes, module: m.id) || Self.dirAllowed($0, patterns: m.reads + m.writes)) }
            return (rel.isEmpty ? "Порожньо." : rel.joined(separator: "\n"), false)
        }
        guard ModuleAPI.allowed(p, patterns: m.reads + m.writes, module: m.id), !isPrivate(p), !Self.escapes(url, root: lebase) else { return (denied(p, m, write: false), true) }
        guard exists else { return ("Файлу \(p) ще немає.", false) }
        guard let data = try? Data(contentsOf: url) else { return ("Не вдалося прочитати \(p).", true) }
        guard data.count <= Self.maxBytes else { return ("\(p) більший за \(Self.maxBytes / 1024) КБ — читай частинами через Read.", true) }
        return (String(decoding: data, as: UTF8.self), false)
    }

    func write(id: String, path: String, text: String) -> (String, Bool) {
        guard let m = manifest(id) else { return ("Модуля «\(id)» немає або manifest.json не читається.", true) }
        let p = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        let url = lebase.appendingPathComponent(p)
        guard ModuleAPI.allowed(p, patterns: m.writes, module: m.id), !isPrivate(p), !Self.escapes(url, root: lebase) else { return (denied(p, m, write: true), true) }
        let data = Data(text.utf8)
        guard data.count <= Self.maxBytes else { return ("Завеликий файл: \(data.count / 1024) КБ, межа \(Self.maxBytes / 1024) КБ.", true) }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch { return ("Не вдалося записати \(p): \(error.localizedDescription)", true) }
        return ("Записано \(p) · \(data.count) Б.", false)
    }

    func denied(_ p: String, _ m: ModuleManifest, write: Bool) -> String {
        var scope: [String] = []
        for g in (write ? m.writes : m.reads + m.writes) where !scope.contains(g) { scope.append(g) }
        return "Модулю «\(m.id)» не можна \(write ? "писати" : "читати") \(p). Дозволено: \(scope.joined(separator: ", ")). Приватне, .git і вихід за межі бази — ніколи."
    }

    /// Папку можна перелічити, якщо під нею є хоч один дозволений шлях (glob починається з неї), і вона не приватна.
    static func dirAllowed(_ dir: String, patterns: [String]) -> Bool {
        let d = dir.hasSuffix("/") ? String(dir.dropLast()) : dir
        guard !d.isEmpty, !d.hasPrefix("/"), !d.split(separator: "/").contains(".."), !BaseIndex.isPrivate(d),
              !d.hasPrefix(".git"), d != ".git" else { return false }
        return patterns.contains { $0.hasPrefix(d + "/") || ModuleAPI.allowed(d, patterns: [$0]) }
    }

    /// Симлінк, що веде за межі бази.
    static func escapes(_ url: URL, root: URL) -> Bool { ModuleAPI.escapesBase(url, root: root) }

    func appInfo() -> String {
        let c = LebaseConfig.load(lebase: lebase)
        var out: [String] = []
        out.append("Зони модулів, що працюють: " + ModuleZone.allCases.filter(\.works).map(\.title).joined(separator: ", ")
                   + ". Не показуються: " + ModuleZone.allCases.filter { !$0.works }.map(\.title).joined(separator: ", ") + ".")
        out.append("API модулів: v\(ModuleAPI.version).")
        let spheres = c.spheres.filter { $0.archived == nil }
        out.append("Сфери: " + (spheres.isEmpty ? "немає" : spheres.map { "\($0.title) (\($0.code))" }.joined(separator: ", ")) + ".")
        let src = c.sources.filter(\.enabled)
        out.append("Джерела (MCP Claude Code): " + (src.isEmpty ? "не налаштовано" : src.map { "\($0.name) — \($0.role)" }.joined(separator: ", ")) + ".")
        let mods = ModuleAPI.list(lebase: lebase).compactMap(\.manifest)
        out.append("Модулів: \(mods.count)" + (mods.isEmpty ? "." : " — " + mods.map(\.name).joined(separator: ", ") + "."))
        out.append("Приватна зона: \(privateList.count) шл. — закрита для модулів і агента завжди.")
        out.append("Профіль Claude і модель запуску вибирає аппка — маніфест на це не впливає.")
        out.append(Self.appGuide)
        return out.joined(separator: "\n")
    }

    /// Де що в аппці — щоб агент вів людину справжніми назвами, а не вгадував («коду аппки не бачу», 11.11).
    /// Назви — як в UI; змінив розділ чи кнопку — онови тут (тест звіряє розділи з `appGuideSections`).
    public static let appGuideSections = ["Загальне", "Сфери і джерела", "Збір", "Агент", "База", "Оновлення", "Лабораторія"]
    public static let appGuide = """
    Де що в аппці Lebase (називай людині саме так, іншого не вигадуй; чого тут немає — скажи, що не знаєш):
    - Налаштування (⌘,) — розділи: \(appGuideSections.joined(separator: ", ")). Рідкісне в розділі — за «Більше налаштувань ›» \
    (клавіші й вигляд — у «Загальне → Більше налаштувань»).
    - Нове джерело для збору: Налаштування → Сфери і джерела → «+ Додати джерело». Там каталог за ролями з кнопкою «Підключити», \
    рядок «Свій MCP-сервер» (поля: назва, команда або URL, роль джерела, кнопка «Додати») і «Немає в списку?» — назвати сервіс словами. \
    Токен з команди аппка сама ховає в Keychain; окремого розділу «Паролі й токени» немає.
    - Команду `claude mcp add` людині в термінал не давай: «Свій MCP-сервер» робить те саме. У файли й конфіг токени не пиши.
    - Що читає збір і в яку сферу кладе: Налаштування → Сфери і джерела (рядок джерела → «налаштувати»); розклад і режим — Налаштування → Збір.
    - API-ключ Anthropic, модель, «Дії назовні», ліміти: Налаштування → Агент. З API-ключем конектори claude.ai (Slack, Gmail, \
    Calendar, Granola, Atlassian…) агенту недоступні — лише локальні MCP.
    - Вкладки й модулі: порядок — перетягнути вкладку або правий клік → «Перемістити ліворуч / праворуч»; які модулі вкладками — \
    «⋯» праворуч від вкладок (модулі з коробки ставляться звідти без агента); правий клік по вкладці модуля — «Налаштування модуля…», \
    «Сховати вкладку». Міти зʼявляються вкладкою самі, коли підключено джерело мітів; Борда — перемикач у Налаштування → Лабораторія \
    → «Розширене». Свої модулі (створити, імпорт) і приватна зона — Налаштування → Лабораторія → «Розширене».
    - Став одне питання за раз і лише про поточну задачу.
    """

    func moduleList() -> String {
        let states = LebaseConfig.load(lebase: lebase).modules
        let rows = ModuleAPI.list(lebase: lebase).map { e -> String in
            guard let m = e.manifest else { return "- \(e.folder): помилка — \(e.error ?? "невідомо")" }
            let st = states.first { $0.id == m.id }
            let zones = ModuleZones.requested(m).map(\.title).joined(separator: ", ")
            var s = "- \(m.id) · «\(m.name)» v\(m.version) · \(st?.enabled == true ? "увімкнено" : "вимкнено") · місця: \(zones.isEmpty ? "—" : zones)"
            if let sync = m.sync {
                s += " · синк: \(sync.every ?? "вручну") \(sync.by ?? "agent")"
                if let last = ModuleSyncLog.load(m.id, lebase: lebase).last {
                    s += " · останній: \(DateFormats.isoDay.string(from: last.at)) \(last.status.rawValue)"
                }
            }
            return s
        }
        return rows.isEmpty ? "Модулів ще немає." : rows.joined(separator: "\n")
    }
}

extension ModuleAPI {
    /// Шлях (або найближча наявна папка над ним) через симлінк веде за межі бази — або всередині бази в приватне,
    /// у `.git` чи `.claude`. Перевіряють усі, хто читає й пише за модуль: міст панелі, `lebase-mcp`, скрипт синку
    /// (`ModuleScriptHost`, `ModuleScriptRunner.apply`) — `allowed` дивиться лише на рядок шляху.
    public static func escapesBase(_ url: URL, root: URL) -> Bool {
        let r = root.resolvingSymlinksInPath().standardizedFileURL.path
        var u = url.standardizedFileURL, tail: [String] = []
        // Файлу може ще не бути — розв'язуємо найближчу наявну папку, а решту шляху дописуємо як є.
        while !FileManager.default.fileExists(atPath: u.path), u.pathComponents.count > 1 {
            tail.insert(u.lastPathComponent, at: 0); u = u.deletingLastPathComponent()
        }
        let resolved = u.resolvingSymlinksInPath().standardizedFileURL.path
        guard resolved == r || resolved.hasPrefix(r + "/") else { return true }
        let rel = ((resolved == r ? [] : [String(resolved.dropFirst(r.count + 1))]) + tail).joined(separator: "/")
        guard !rel.isEmpty else { return false }
        // Після симлінків — ті самі заборони, що й за текстом шляху: приватне і все службове (`CLAUDE.md`, `.lebase/config.json`…).
        return BaseIndex.isPrivate(rel) || isReserved(rel)
    }
}
