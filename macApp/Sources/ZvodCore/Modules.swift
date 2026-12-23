import Foundation

/// Модуль Lebase (макети «Модулі: попросив → план → підключив → живе в аппці»): папка `.lebase/modules/<id>/`
/// з `manifest.json`, панеллю (HTML/JS у WKWebView) і, за бажанням, віджетом для «Сьогодні» і скілом для агента.
/// Модуль — звичайні файли в базі: у git, версії = історія папки, відкат = повернути папку.
public struct ModuleManifest: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var version: Int
    /// Версія API аппки, під яку написано модуль (`ModuleAPI.version`).
    public var apiVersion: Int
    public var icon: String?
    public var description: String?
    /// ST-03a / ST-03c: до 3 підказок «→ …» для порожнього стану, «?» у шапці й деталі в Налаштування → Модулі
    /// (лише модулі з шаблону й імпортовані; свій модуль — без пояснень).
    public var intro: [String]?
    /// Код сфери, до якої модуль належить (групи в меню «Модулі ▾»).
    public var sphere: String?
    /// Група в «Модулі ▾» і бічній панелі («Робота», «Особисте»…; MOD-10). Немає — за видом сфери (`ModuleMenu.group`).
    public var group: String?
    /// Де модуль може з'явитись — сам пропонує; вмикає людина (`ModuleState`).
    public var placement: Placement
    /// Glob-шляхи відносно кореня бази: що панель може читати і писати через `lebase.readFile` / `writeFile`.
    public var reads: [String]
    public var writes: [String]
    /// Мережа з панелі (`ModuleNetwork`): `false` / немає — ні (WKContentRuleList блокує http(s) і ws(s)),
    /// `true` — без обмежень, `["api.dictionaryapi.dev"]` — лише https/wss до цих доменів.
    public var network: ModuleNetwork?
    public var panel: String?
    /// Розділи панелі в перемикачі шапки («Повторення / Слова» + «Налаштування», MOD-06); вибраний аппка передає панелі
    /// (`lebase.section()`, `lebase.on('section')`). Немає — перемикача немає (налаштування — ⚙, MOD-03, 17.11).
    public var sections: [Section]?
    public var widget: String?
    /// Рядок у menu bar (зона 7, OUT-02c): шлях від кореня бази до JSON `{"text": "10 слів", "state": "ok|error"}`
    /// у межах `writes` — його пишуть панель (`writeFile`) і синк; аппка читає, коли меню відкривається (`ModuleBadge`).
    public var menubar: String?
    public var commands: [Command]?
    /// Зона 6 (MOD-12a, 20.11): режим у ⌥Space — назва режиму й підказка поля; текст іде `window.onLebaseQuick(text)`.
    public var quick: Quick?
    public var settings: [Setting]?
    public var skill: String?
    /// Дані за розкладом (макет «Дані модуля»): поки лише показуємо.
    public var sync: Sync?
    /// Звідки модуль: «template» — з шаблону (`ModuleTemplates`), інакше — написав агент на прохання.
    public var origin: String?
    /// Ключі, які потрібні скрипту синку (`module-scripts.md`): назва й підказка — тут, значення — лише Keychain.
    public var secrets: [Secret]?
    /// Скрипт-модуль як джерело Збору (SET-03h, «Скрипти»): лише з цією позначкою, не кожен модуль зі скриптом.
    /// Збір читає файли, які скрипт змінив після минулого прогону (`SourcesBoard`, `sources.md`).
    public var source: SourceMark?
    /// v1.1 (21.11): доступ до бази через аппку — `search`, `tasks:read`, `tasks:propose`, `meetings:read`, `people:read` (`ModuleBaseAPI`).
    public var base: [String]?
    /// v1.1: читати стан агента і Збору (`lebase.agentState()`, `zbirState()`, події `agent` / `zbir`).
    public var agentState: Bool?
    /// Експериментально (MOD-11f, 24.11): `"local"` — модуль просить локальну модель Apple (`lebase.ai.ask`, `ModuleAI`).
    public var ai: String?
    /// MOD-23 (24.11): вхід через браузер (`ModuleLogin`) — сервіс, домен (з `network`), звідки почати, назва cookie сесії.
    public var login: Login?

    public struct SourceMark: Codable, Equatable, Sendable {
        /// Роль джерела, як у `SourceRole`: meetings | chats | mail | calendar | tasks | notes | code | other.
        public var role: String
        /// Що забирає — для людини: «відпустки, лікарняні, дні народження».
        public var takes: String?
        public init(role: String, takes: String? = nil) { self.role = role; self.takes = takes }
    }

    public struct Secret: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        /// Де взяти: «Settings → API → Create key».
        public var hint: String?
        public init(id: String, title: String, hint: String? = nil) { self.id = id; self.title = title; self.hint = hint }
    }

    public struct Placement: Codable, Equatable, Sendable {
        public var tab: Bool?
        public var today: Bool?
        public var commands: Bool?
        /// [v2] режим ⌥Space: ключ читається, але аппка його не показує (`ModuleZones.visible`).
        public var quick: Bool?
        /// [v1] рядок у блоці «МОДУЛІ» menu bar — лише разом із файлом `ModuleManifest.menubar`.
        public var menubar: Bool?
        public init(tab: Bool? = nil, today: Bool? = nil, commands: Bool? = nil, quick: Bool? = nil, menubar: Bool? = nil) {
            self.tab = tab; self.today = today; self.commands = commands; self.quick = quick; self.menubar = menubar
        }
    }

    public struct Section: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public init(id: String, title: String) { self.id = id; self.title = title }
    }

    /// Розділи для перемикача: з непорожніми id і назвою, без повторів і без зарезервованого `settings`.
    public var panelSections: [Section] {
        var seen = Set<String>()
        return (sections ?? []).filter {
            let id = $0.id.trimmingCharacters(in: .whitespaces)
            return !id.isEmpty && id != ModuleManifest.settingsSection
                && !$0.title.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert(id).inserted
        }
    }

    /// Ключ сегмента «Налаштування» в перемикачі — розділ панелі з таким id не приймається.
    public static let settingsSection = "settings"

    /// Який розділ панелі показати: збережений, якщо він ще є в маніфесті, інакше перший; nil — розділів немає.
    public func resolveSection(_ stored: String?) -> String? {
        let list = panelSections
        if let stored, list.contains(where: { $0.id == stored }) { return stored }
        return list.first?.id
    }

    public struct Command: Codable, Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        /// MOD-12b: `"quiet"` — виконати без вкладки (сторінка модуля у фоні), відповідь — тостом; інакше — відкрити вкладку.
        public var run: String?
        public init(id: String, title: String, run: String? = nil) { self.id = id; self.title = title; self.run = run }
        public var isQuiet: Bool { run == "quiet" }
    }

    /// MOD-12a: режим модуля в ⌥Space.
    public struct Quick: Codable, Equatable, Sendable {
        /// Назва режиму поруч із «Задача / Нотатка / AI агенту»: «Слово».
        public var mode: String
        public var placeholder: String?
        public init(mode: String, placeholder: String? = nil) { self.mode = mode; self.placeholder = placeholder }
    }

    /// Налаштування з маніфесту → аппка малює форму сама (число / так-ні / вибір / текст).
    public struct Setting: Codable, Equatable, Sendable, Identifiable {
        public var key: String
        public var title: String
        public var type: String           // number | bool | choice | text
        public var options: [String]?
        public var min: Double?
        public var max: Double?
        public var hint: String?
        public var `default`: SettingValue?
        /// Розділ форми («Навчання», «Нагадування») — картка з заголовком у вкладці модуля (MOD-06); немає — «Налаштування».
        public var section: String?
        public var id: String { key }
    }

    public struct Sync: Codable, Equatable, Sendable {
        /// Звідки: «mcp:grafana», «mcp:telegram», «files:english/inbox»… — підказка агенту.
        public var source: String?
        /// 15m · 1h · 3h · 6h · 1d · manual
        public var every: String?
        /// agent (за замовчуванням) | script — `sync.js` без агента (`ModuleScriptRunner`, `module-scripts.md`).
        public var by: String?
        /// Файл скрипта в папці модуля (типово `sync.js`).
        public var script: String?
        /// Змішаний режим: скрипт забирає сирі дані, агент на своєму рідшому розкладі опрацьовує готові файли.
        public var then: Then?

        public struct Then: Codable, Equatable, Sendable {
            /// Що зробити з уже забраними даними — інструкція агенту.
            public var prompt: String
            /// `1d` (типово) · інший інтервал · `each` — після кожного оновлення з новим · `manual` — лише коли натиснуть.
            public var every: String?
            public init(prompt: String, every: String? = nil) { self.prompt = prompt; self.every = every }
        }
        public var keep: String?
        public var onError: String?
        /// Що саме оновити — інструкція агенту; без неї — опис модуля.
        public var prompt: String?
        public init(source: String? = nil, every: String? = nil, by: String? = nil, prompt: String? = nil) {
            self.source = source; self.every = every; self.by = by; self.prompt = prompt
        }
    }

    /// Що не так з маніфестом (для картки підключення): порожньо — валідний.
    public func problems(folder: String) -> [String] {
        var out: [String] = []
        if id != folder { out.append("id «\(id)» не збігається з папкою «\(folder)»") }
        if name.trimmingCharacters(in: .whitespaces).isEmpty { out.append("немає назви") }
        if apiVersion > ModuleAPI.version { out.append("потрібна новіша Lebase (API \(apiVersion))") }
        for p in reads + writes where p.contains("..") || p.hasPrefix("/") { out.append("шлях «\(p)» виходить за межі бази") }
        for p in writes where BaseIndex.privatePaths.contains(where: { p.hasPrefix($0) }) { out.append("запис у приватну зону заборонено") }
        if placement.tab == true || placement.today == true, panel == nil && widget == nil { out.append("немає панелі чи віджета") }
        if let f = menubar {
            if f.contains("..") || f.hasPrefix("/") { out.append("шлях «\(f)» виходить за межі бази") }
            else if !ModuleAPI.allowed(f, patterns: writes) { out.append("файл menu bar «\(f)» не в writes") }
        }
        for d in network?.invalid ?? [] { out.append("«\(d)» у network — не домен (лише імʼя на кшталт api.example.com, без localhost та IP)") }
        for r in ModuleBaseAPI.unknown(self) { out.append("невідоме право «\(r)» у base (є: \(ModuleBaseAPI.rights.joined(separator: ", ")))") }
        out += ModuleScriptPolicy.problems(self)
        out += ModuleLogin.problems(self)
        return out
    }
}

/// Значення налаштування: число, так/ні або рядок.
/// Значення налаштування модуля. `list` — тип `multi` (вибрані варіанти), `dict` — тип `time`
/// (`{"time": "09:00", "days": "weekdays" | "daily"}`, MOD-06, 20.11).
public enum SettingValue: Codable, Equatable, Sendable {
    case number(Double), bool(Bool), string(String), list([String]), dict([String: String])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = .bool(b) }
        else if let d = try? c.decode(Double.self) { self = .number(d) }
        else if let s = try? c.decode(String.self) { self = .string(s) }
        else if let l = try? c.decode([String].self) { self = .list(l) }
        else { self = .dict(try c.decode([String: String].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .number(let d): try c.encode(d)
        case .bool(let b): try c.encode(b)
        case .string(let s): try c.encode(s)
        case .list(let l): try c.encode(l)
        case .dict(let d): try c.encode(d)
        }
    }

    public var json: Any {
        switch self {
        case .number(let d): return d
        case .bool(let b): return b
        case .string(let s): return s
        case .list(let l): return l
        case .dict(let d): return d
        }
    }

    /// Тип `time`: «09:00» і дні; рядок «09:00» (старий запис) — дні Пн–Пт.
    public var timeValue: (time: String, days: String)? {
        switch self {
        case .dict(let d): return (d["time"] ?? "09:00", d["days"] ?? "weekdays")
        case .string(let s) where SettingValue.isTime(s): return (s, "weekdays")
        default: return nil
        }
    }

    /// «9:00», «09:00», «23:59» — так; «24:00», «9», «9:0» — ні.
    public static func isTime(_ s: String) -> Bool {
        let p = s.split(separator: ":")
        guard p.count == 2, p[1].count == 2, let h = Int(p[0]), let m = Int(p[1]) else { return false }
        return (0...23).contains(h) && (0...59).contains(m)
    }

    /// «9:5» → nil, «9:05» → «09:05».
    public static func normalizedTime(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard isTime(t) else { return nil }
        let p = t.split(separator: ":")
        return String(format: "%02d:%@", Int(p[0])!, String(p[1]))
    }
}

public enum ModuleAPI {
    /// Що вміє міст `lebase.*` у цій версії аппки. Змінив міст несумісно — підняти.
    public static let version = 1

    public static func dir(_ lebase: URL) -> URL { lebase.appendingPathComponent(".lebase/modules") }

    /// Модулі з `.lebase/modules/*/manifest.json` (з битими — окремо, щоб показати помилку, а не мовчки сховати).
    public static func list(lebase: URL) -> [(folder: String, manifest: ModuleManifest?, error: String?)] {
        let d = dir(lebase)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: d.path) else { return [] }
        return names.filter { !$0.hasPrefix(".") && !$0.hasPrefix("_") }.sorted().compactMap { name in
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: d.appendingPathComponent(name).path, isDirectory: &isDir), isDir.boolValue else { return nil }
            let url = d.appendingPathComponent(name).appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: url) else { return (name, nil, "немає manifest.json") }
            do { return (name, try JSONDecoder().decode(ModuleManifest.self, from: data), nil) }
            catch { return (name, nil, "manifest.json не читається: \(error.localizedDescription)") }
        }
    }

    /// Значення налаштувань модуля: збережені (`settings.json` у папці модуля) поверх типових з маніфесту.
    public static func settings(_ m: ModuleManifest, lebase: URL) -> [String: SettingValue] {
        var out: [String: SettingValue] = [:]
        for s in m.settings ?? [] { if let d = s.default { out[s.key] = d } }
        let url = dir(lebase).appendingPathComponent(m.id).appendingPathComponent("settings.json")
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([String: SettingValue].self, from: data) {
            for (k, v) in saved { out[k] = v }
        }
        return out
    }

    public static func saveSettings(_ values: [String: SettingValue], module id: String, lebase: URL) throws {
        try LebaseFormat.guardWritable()
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(values).write(to: dir(lebase).appendingPathComponent(id).appendingPathComponent("settings.json"), options: .atomic)
    }

    /// Чи можна модулю цей шлях (відносно бази): збіг з одним із glob і ніколи — приватне, службове і вихід за межі.
    /// Шлях спершу нормалізується (`normalized`: без `.` і порожніх сегментів, NFC), службове — без огляду на регістр
    /// (APFS регістронезалежний): інакше `././.git/config` чи `.GIT/config` проходили б повз заборону.
    /// `module` — хто питає: дані `.lebase/modules/<id>/data/` — лише свої, чужий модуль їх не читає і не пише,
    /// хоч би який glob мав у reads/writes (`isReserved` пропускає `data/` будь-якого id).
    public static func allowed(_ path: String, patterns: [String], module: String? = nil) -> Bool {
        guard let p = normalized(path), !BaseIndex.isPrivate(p), !isReserved(p) else { return false }
        if let module, isOtherModuleData(p, module: module) { return false }
        return patterns.contains { pat in normalized(pat).map { glob($0, p) } ?? false }
    }

    /// Що комітити після запису модуля: записані шляхи (дозволені `writes`), а без них — папки до першої зірочки з `writes`.
    /// `./**`, `**`, `*.md` папки не дають — краще не закомітити, ніж забрати чужі брудні файли бази.
    public static func commitPaths(written: [String]?, writes: [String]) -> [String] {
        if let written {
            return written.compactMap { p in normalized(p).flatMap { allowed($0, patterns: writes) ? $0 : nil } }
        }
        return writes.compactMap { w in
            guard let n = normalized(w) else { return nil }
            let segs = n.split(separator: "/").map(String.init)
            let fixed = segs.prefix { !$0.contains("*") && !$0.contains("?") }
            guard !fixed.isEmpty else { return nil }
            let p = fixed.joined(separator: "/")
            return isReserved(p) && !p.hasPrefix(".lebase/modules/") ? nil : p
        }
    }

    /// `.lebase/modules/<інший id>/…` — дані чи файли іншого модуля.
    public static func isOtherModuleData(_ path: String, module: String) -> Bool {
        let parts = path.split(separator: "/").map { $0.lowercased() }
        return parts.count >= 3 && parts[0] == ".lebase" && parts[1] == "modules" && parts[2] != module.lowercased()
    }

    /// Шлях відносно бази без `.` і порожніх сегментів, у NFC; nil — порожній, абсолютний або з `..`.
    public static func normalized(_ path: String) -> String? {
        guard !path.hasPrefix("/") else { return nil }
        let parts = path.precomposedStringWithCanonicalMapping.split(separator: "/").map(String.init).filter { $0 != "." }
        guard !parts.isEmpty, !parts.contains("..") else { return nil }
        return parts.joined(separator: "/")
    }

    /// Службові шляхи бази, яких модуль не читає і не пише за жодних `reads`/`writes`: git (у будь-якому сегменті),
    /// налаштування й хуки агента (`.claude/`, `CLAUDE.md`, `.mcp.json`), стан аппки (`.lebase/`, крім даних модулів
    /// `.lebase/modules/<id>/data/`, які панель читає за `reads`), `.gitignore`, маркер пісочниці. Запис туди — це вже
    /// не дані модуля, а код і політика аппки чи агента.
    static let reservedRoots: Set<String> = [".git", ".claude", ".lebase", "claude.md", ".mcp.json", ".gitignore",
                                              ".gitattributes", ".gitmodules", ".sandbox"]

    public static func isReserved(_ path: String) -> Bool {
        let parts = path.split(separator: "/").map { $0.lowercased() }
        if parts.contains(".git") { return true }
        // Налаштування й інструкції агента — у будь-якій папці: Claude Code підхоплює і вкладені CLAUDE.md / .claude/.
        if parts.contains(".claude") || parts.contains(".mcp.json") || parts.last == "claude.md" { return true }
        guard let first = parts.first, reservedRoots.contains(first) else { return false }
        if first == ".lebase", parts.count >= 4, parts[1] == "modules", parts[3] == "data" { return false }
        return true
    }

    /// Glob: `**` — будь-які папки, `*` — будь-що в межах одного сегмента, `?` — один символ.
    public static func glob(_ pattern: String, _ path: String) -> Bool {
        var re = "^"
        var i = pattern.startIndex
        while i < pattern.endIndex {
            let c = pattern[i]
            if c == "*" {
                let n = pattern.index(after: i)
                if n < pattern.endIndex, pattern[n] == "*" {
                    re += ".*"; i = pattern.index(after: n)
                    if i < pattern.endIndex, pattern[i] == "/" { i = pattern.index(after: i); re += "(?:/)?" }
                    continue
                }
                re += "[^/]*"
            } else if c == "?" { re += "[^/]" }
            else { re += NSRegularExpression.escapedPattern(for: String(c)) }
            i = pattern.index(after: i)
        }
        re += "$"
        return path.range(of: re, options: .regularExpression) != nil
    }

    /// Специфікація для агента: як написати модуль (дається в промпті «Новий модуль» / «Змінити модуль»).
    /// Текст — блоки `agent:spec` з docs/modules-api.md (`ModuleAPIDoc`), не окремий рядок у коді.
    public static var spec: String { ModuleAPIDoc.spec }
}

/// Синк даних модуля агентом (макет «Дані модуля»): розклад, «чи пора», промпт.
public enum ModuleSync {
    /// Частота синку (макет MOD-09): 5 хв / 15 хв / година / вручну. Інші значення з маніфесту («3h», «1d») теж працюють — `options(current:)`.
    public static let choices: [(String, String)] = [("5m", "5 хв"), ("15m", "15 хв"), ("1h", "година"), ("manual", "вручну")]

    /// Мінімальний інтервал синку — 5 хв (кожен синк агентом — запуск у денний ліміт).
    public static let minInterval: TimeInterval = 5 * 60

    /// Інтервал у секундах; nil — вручну або не розібрано. Не частіше `minInterval`.
    public static func interval(_ every: String?) -> TimeInterval? {
        guard let e = every?.trimmingCharacters(in: .whitespaces).lowercased(), e != "manual", let unit = e.last,
              let n = Double(e.dropLast()), n > 0 else { return nil }
        let sec: Double
        switch unit {
        case "m": sec = n * 60
        case "h": sec = n * 3600
        case "d": sec = n * 86_400
        default: return nil
        }
        return max(sec, minInterval)
    }

    public static func isDue(every: String?, last: Date?, now: Date = Date()) -> Bool {
        guard let i = interval(every) else { return false }
        guard let last else { return true }
        return now.timeIntervalSince(last) >= i
    }

    /// Мітка запуску в промпті — за нею аппка впізнає, що це синк модуля, коли запуск закінчиться.
    public static func marker(_ id: String) -> String { "[синк модуля \(id)]" }

    public static func moduleId(inPrompt p: String) -> String? {
        guard let r = p.range(of: #"^\[синк модуля ([a-z0-9-]+)\]"#, options: .regularExpression) else { return nil }
        return String(p[r].dropFirst("[синк модуля ".count).dropLast())
    }

    /// `keep` — скільки зберігати (ModuleState.syncKeep поверх маніфесту): старіше агент прибирає з файлів writes.
    public static func prompt(_ m: ModuleManifest, keep: String? = nil) -> String {
        let what = m.sync?.prompt ?? m.description ?? "онови дані модуля"
        let keepLine = keepDays(keep ?? m.sync?.keep).map { "\nЗберігай дані лише за останні \($0) дн. — старіші записи з цих файлів прибери." } ?? ""
        // Рядок у menu bar (OUT-02c): число модуля оновлює той самий синк.
        let badgeLine = ModuleZones.visible(m).contains(.menubar) ? m.menubar.map {
            "\nОнови й рядок menu bar \($0): {\"text\": \"<одне число коротко, напр. 10 слів>\", \"state\": \"ok\"}; не вдалося оновити — \"state\": \"error\"."
        } ?? "" : ""
        return """
        \(marker(m.id)) Онови дані модуля Lebase «\(m.name)»: \(what)
        Джерело: \(m.sync?.source ?? "на твій розсуд, з того, що підключено").
        Пиши ЛИШЕ у \(m.writes.joined(separator: ", ")) — інші файли бази не чіпай. Модуль (.lebase/modules/\(m.id)/) не змінюй.\(keepLine)\(badgeLine)
        Нового немає — нічого не пиши. Відповідь — один рядок: що оновлено (або «без змін»).
        """
    }
}

/// Стан модулів у цій базі (`.lebase/config.json` → `modules`): увімкнено, де показувати, порядок, закріплено.
public struct ModuleState: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var enabled: Bool
    public var tab: Bool
    public var today: Bool
    public var commands: Bool
    public var pinned: Bool
    /// Синк даних: пауза і свій інтервал поверх маніфесту.
    public var syncPaused: Bool?
    public var syncEvery: String?
    /// Група в меню, задана людиною, поверх `manifest.group` (MOD-10).
    public var group: String?
    /// Скільки зберігати (`7d` / `30d` / `90d` / `all`) і що робити з помилкою (`retry3`, `retry3-silent`…) — поверх маніфесту.
    public var syncKeep: String?
    public var syncOnError: String?
    /// Рядок у menu bar (OUT-02c); nil — як типово (так, якщо модуль його просить).
    public var menubar: Bool?
    public var showsMenubar: Bool { menubar ?? true }
    /// MOD-12a: режим у ⌥Space; nil — так (якщо модуль його просить).
    public var quick: Bool?
    /// Скрипт синку: `false` — вимкнено (так встановлюється імпортований модуль, поки людина не ввімкне), nil — свій модуль, працює.
    public var scriptEnabled: Bool?
    /// «Лагодити агентом»: скрипт упав і повтори вичерпано — раз на добу агент пропонує виправлення; nil — так.
    public var fixByAgent: Bool?
    /// MOD-06d «Акаунт агента»: nil — як у сфери модуля; "" — типовий профіль; інакше папка профілю Claude.
    public var agentProfile: String?
    /// «Не питати для «<назва>»» (MOD-21a): задачі агенту від модуля без підтвердження — лише цій версії, лише свому модулю.
    public var agentTrust: ModuleAgentTrust?
    /// Модуль колись встановлено імпортом (MOD-21a): позначка не знімається, навіть коли перша зміна агентом прибирає
    /// `origin: import` з маніфесту (MOD-11b) — «Не питати» такому модулю не дається (рішення 19.11).
    public var everImported: Bool?
    public init(id: String, enabled: Bool = false, tab: Bool = true, today: Bool = true, commands: Bool = true, pinned: Bool = true) {
        self.id = id; self.enabled = enabled; self.tab = tab; self.today = today; self.commands = commands; self.pinned = pinned
    }
}

/// «Сьогодні» блоками (макет «"Сьогодні" в режимі редагування»): порядок, розмір, видимість. `.lebase/today.json`, у git.
public struct TodayLayout: Codable, Equatable, Sendable {
    public struct Block: Codable, Equatable, Sendable, Identifiable {
        /// Вбудований: focus, tails, agent, calendar, inbox, meetings; модуль — «module:<id>».
        public var id: String
        public var size: String   // S | M | L
        public var hidden: Bool
        /// Налаштування блоку (⚙, макет «Налаштування блоку»): «Зараз» — deadline/asks/waiting/ai = "1"|"0", max, projects all|focus.
        public var options: [String: String]?
        public init(id: String, size: String = "M", hidden: Bool = false, options: [String: String]? = nil) {
            self.id = id; self.size = size; self.hidden = hidden; self.options = options
        }
        public var moduleId: String? { id.hasPrefix("module:") ? String(id.dropFirst(7)) : nil }
        public func option(_ key: String, default d: String) -> String { options?[key] ?? d }
    }

    /// «Будні» — основний макет (і всі дні, поки інших нема).
    public var blocks: [Block]
    /// «Вихідні» і «Фокус» — свої набори; nil — як «Будні».
    public var weekend: [Block]?
    public var focus: [Block]?
    /// Вибраний вручну макет; nil — сам за днем тижня і перемикачем фокусу.
    public var manual: String?
    public var greeting: Bool
    public var composer: Bool
    /// Компактний режим: щільніші блоки й відступи.
    public var compact: Bool = false
    /// Розмір блоків — у клітинках сітки з 3 колонок (21.11, today_rules): S/M/L = 1/2/3. nil — старий макет із двох
    /// колонок (L — широка ліва ≈ ⅔, S/M — права ≈ ⅓); при читанні мігрується `L → M`, `M/S → S`, щоб вигляд лишився.
    public var grid: Int? = TodayLayout.gridVersion
    public static let gridVersion = 3

    /// Старий розмір (дві колонки) → клітинки сітки.
    public static func migratedSize(_ s: String) -> String { s == "L" ? "M" : "S" }

    public enum Kind: String, CaseIterable, Sendable {
        case weekdays, weekend, focus
        public var title: String {
            switch self { case .weekdays: return "Будні"; case .weekend: return "Вихідні"; case .focus: return "Фокус" }
        }
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        blocks = try c.decode([Block].self, forKey: .blocks)
        weekend = try c.decodeIfPresent([Block].self, forKey: .weekend)
        focus = try c.decodeIfPresent([Block].self, forKey: .focus)
        manual = try c.decodeIfPresent(String.self, forKey: .manual)
        greeting = try c.decodeIfPresent(Bool.self, forKey: .greeting) ?? true
        composer = try c.decodeIfPresent(Bool.self, forKey: .composer) ?? true
        compact = try c.decodeIfPresent(Bool.self, forKey: .compact) ?? false
        grid = try c.decodeIfPresent(Int.self, forKey: .grid)
        if grid == nil {
            func m(_ b: [Block]) -> [Block] { b.map { var x = $0; x.size = Self.migratedSize(x.size); return x } }
            blocks = m(blocks); weekend = weekend.map(m); focus = focus.map(m)
            grid = Self.gridVersion
        }
    }

    /// Який макет зараз: вручну вибраний → фокус (якщо увімкнено і є свій) → вихідні (сб, нд, якщо є свій) → будні.
    public func active(date: Date = Date(), focusOn: Bool, calendar: Calendar = .current) -> Kind {
        if let m = manual, let k = Kind(rawValue: m) { return k }
        if focusOn, focus != nil { return .focus }
        if calendar.isDateInWeekend(date), weekend != nil { return .weekend }
        return .weekdays
    }

    /// Блоки макета; свого нема — копія «Будні» (перше редагування макета з неї і стартує).
    public func blocks(_ k: Kind) -> [Block] {
        switch k {
        case .weekdays: return blocks
        case .weekend: return weekend ?? blocks
        case .focus: return focus ?? blocks
        }
    }

    public mutating func set(_ k: Kind, _ b: [Block]) {
        switch k {
        case .weekdays: blocks = b
        case .weekend: weekend = b
        case .focus: focus = b
        }
    }

    public init(blocks: [Block] = TodayLayout.builtIn.map { Block(id: $0, size: TodayLayout.defaultSize($0), hidden: TodayLayout.hiddenByDefault.contains($0)) }, greeting: Bool = true, composer: Bool = true) {
        self.blocks = blocks; self.greeting = greeting; self.composer = composer
    }

    /// MAIN-01f: «Зараз» (id `tails`, колишнє «Горить») — перший за замовчуванням; збережений порядок не чіпаємо.
    public static let builtIn = ["tails", "focus", "agent", "calendar", "inbox", "meetings", "board"]
    /// Вбудовані, що з'являються схованими (MAIN-08 «Борда коротко» — додає людина з каталогу).
    public static let hiddenByDefault: Set<String> = ["board"]
    /// Клітинки сітки (S/M/L = 1/2/3): «Зараз» і фокус — дві третини, решта — по одній; щільне розкладання ставить
    /// S поруч (`TodayGrid`), тож вигляд — як колишні «широка зліва + колонка справа».
    public static func defaultSize(_ id: String) -> String { ["focus", "tails"].contains(id) ? "M" : "S" }

    public static func url(_ lebase: URL) -> URL { lebase.appendingPathComponent(".lebase/today.json") }

    public static func load(lebase: URL) -> TodayLayout {
        guard let d = try? Data(contentsOf: url(lebase)), let l = try? JSONDecoder().decode(TodayLayout.self, from: d) else { return TodayLayout() }
        return l
    }

    public func save(lebase: URL) throws {
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: Self.url(lebase).deletingLastPathComponent(), withIntermediateDirectories: true)
        try enc.encode(self).write(to: Self.url(lebase), options: .atomic)
    }

    /// Вбудовані, яких нема в збереженому (нова версія аппки), і віджети увімкнених модулів — у кінець; зниклих модулів — геть.
    public func resolved(widgets: [String], kind: Kind = .weekdays) -> [Block] {
        var out = blocks(kind).filter { b in b.moduleId.map { widgets.contains($0) } ?? TodayLayout.builtIn.contains(b.id) }
        for b in TodayLayout.builtIn where !out.contains(where: { $0.id == b }) {
            out.append(Block(id: b, size: TodayLayout.defaultSize(b), hidden: TodayLayout.hiddenByDefault.contains(b)))
        }
        for w in widgets where !out.contains(where: { $0.id == "module:\(w)" }) { out.append(Block(id: "module:\(w)", size: "S")) }
        return out
    }
}

/// Зміна модуля агентом (макет «Зміна через агента — було → стане»): агент пише в окремий git worktree, аппка показує
/// було / стане і чекає рішення. Нічого не потрапляє в базу до «Застосувати».
public struct ModuleProposal: Codable, Equatable, Sendable, Identifiable {
    public var moduleId: String
    public var request: String
    /// Папка worktree (поза базою) і гілка в репо бази.
    public var worktree: String
    public var branch: String
    public var fromVersion: Int
    public var toVersion: Int
    /// Що агент сказав наприкінці останнього успішного ходу («було → стане» словами).
    public var summary: String?
    /// Підсумки всіх ходів цієї версії по порядку (перша зміна, «Ще щось змінити…», «Виправити»): картка — їх сума
    /// (`combinedCard`), а не лише остання правка. nil — старий запис: лише `summary`.
    public var summaries: [String]?
    public var createdAt: Date
    /// «Спробувати день»: до цього моменту модуль вантажиться з worktree; потім — «лишити?».
    public var trialUntil: Date?
    /// Змінені файли модуля (відносно папки модуля): panel.html — превʼю у вкладці, widget.html — на «Сьогодні».
    public var files: [String]?
    /// Самоперевірка перед показом: скільки станів відрендерено, що лишилось після виправлення, шляхи знімків.
    public var check: Check?
    /// MOD-07b: остання версія — після «Виправити все» на стількох зауваженнях («✓ Виправлено N зауважень»).
    public var fixedAll: Int?

    public struct Check: Codable, Equatable, Sendable {
        public var states: Int
        public var issues: [String]
        public var shots: [String]
        public init(states: Int, issues: [String], shots: [String]) { self.states = states; self.issues = issues; self.shots = shots }
    }

    /// Один раунд самовиправлення: аппка перевірила модуль і відрендерила стани — агент дивиться знімки і правит.
    public static func selfCheck(_ m: ModuleManifest, issues: [String], shots: [String], worktree: String, toVersion: Int) -> String {
        """
        The app checked the module «\(m.name)» before showing it to the user. Fix everything below in \(worktree)/.lebase/modules/\(m.id)/
        (same copy, keep "version" \(toVersion)); do not touch the main base. Reply to the user in Ukrainian.

        Automatic check found:
        \(issues.map { "- " + $0 }.joined(separator: "\n"))

        Rendered states (open them with Read and look): \(shots.joined(separator: ", ")).
        Check that both themes are readable (no white panel in dark, no dark text on dark), nothing is cut at 360 px,
        the first-run shot shows a skeleton and everything that does not wait for the agent, the syncing shot keeps the old data
        with a quiet indicator, content is top-aligned (rules: «Обовʼязкові стани» and «Правила» in the lebase-module skill).
        \(cardRule)
        """
    }
    public var id: String { moduleId }

    /// Зміна торкається лише блоку на «Сьогодні» — превʼю там, а не у вкладці.
    public var isWidgetOnly: Bool {
        guard let f = files, !f.isEmpty else { return false }
        return f.contains { $0.hasPrefix("widget") } && !f.contains { $0.hasPrefix("panel") }
    }

    /// Коротка картка в треді (макет V2ModEdit): рядок простими словами, 2–3 «+», зауваження поза запитом.
    public struct Card: Codable, Equatable, Sendable {
        public var title: String
        public var added: [String]
        public var notes: [String]
        public init(title: String, added: [String] = [], notes: [String] = []) { self.title = title; self.added = added; self.notes = notes }
    }

    /// Підсумки ходів версії (старий запис — один `summary`).
    public var rounds: [String] { summaries ?? summary.map { [$0] } ?? [] }

    /// Підсумок ходу, який іде в картку: впалий хід (ліміт, кошти, вхід, будь-яка помилка) — nil,
    /// інакше «You've hit your 5-hour limit» стає назвою версії.
    public static func roundSummary(_ text: String?, failed: Bool) -> String? {
        guard !failed, let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        if AgentLimit.detect(t) != nil { return nil }
        return t
    }

    /// Підсумки версії після ходу: попередні ходи тієї самої копії + цей (якщо він вдався).
    public static func accumulate(_ previous: [String], round: String?) -> [String] {
        guard let r = round, !r.isEmpty else { return previous }
        return previous.last == r ? previous : previous + [r]
    }

    /// Картка всієї версії: назва — з першої зміни (+ «і ще N правок»), «+» — з усіх ходів без повторів,
    /// зауваження — з останнього (раніші агент уже виправляв).
    public var combinedCard: Card? { Self.combinedCard(rounds) }

    public static func combinedCard(_ rounds: [String]) -> Card? {
        let cards = rounds.compactMap { card(from: $0) }
        guard let first = cards.first else { return nil }
        guard cards.count > 1 else { return first }
        var added: [String] = []
        for a in cards.flatMap(\.added) where !added.contains(a) { added.append(a) }
        let more = cards.count - 1
        return Card(title: "\(first.title) · і ще \(more) \(Plural.uk(more, "правка", "правки", "правок"))", added: added, notes: cards.last?.notes ?? [])
    }

    /// Повний текст усіх ходів для «Деталей»: без блоків «change», ходи — через лінію.
    public var fullSummary: String? {
        let parts = rounds.map { ($0.components(separatedBy: "```change").first ?? $0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: "\n\n---\n\n")
    }

    /// Картка з підсумку агента: блок ```change {json}```; без нього — перший рядок і булети.
    public static func card(from summary: String?) -> Card? {
        guard let s = summary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        if let r = s.range(of: "```change"), let e = s.range(of: "```", range: r.upperBound..<s.endIndex),
           let c = try? JSONDecoder().decode(Card.self, from: Data(s[r.upperBound..<e.lowerBound].utf8)) {
            return c
        }
        let lines = s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let bullets = lines.filter { $0.hasPrefix("- ") || $0.hasPrefix("+ ") || $0.hasPrefix("* ") }.map { String($0.dropFirst(2)) }
        let title = lines.first { !$0.hasPrefix("- ") && !$0.hasPrefix("+ ") && !$0.hasPrefix("* ") && !$0.hasPrefix("#") } ?? lines[0]
        return Card(title: title.replacingOccurrences(of: "**", with: ""), added: Array(bullets.prefix(3)).map { $0.replacingOccurrences(of: "**", with: "") })
    }

    public init(moduleId: String, request: String, worktree: String, branch: String, fromVersion: Int, toVersion: Int,
                summary: String? = nil, createdAt: Date = Date(), trialUntil: Date? = nil) {
        self.moduleId = moduleId; self.request = request; self.worktree = worktree; self.branch = branch
        self.fromVersion = fromVersion; self.toVersion = toVersion; self.summary = summary; self.createdAt = createdAt; self.trialUntil = trialUntil
    }

    public func isTrialActive(now: Date = Date()) -> Bool { trialUntil.map { $0 > now } ?? false }
    public func trialEnded(now: Date = Date()) -> Bool { trialUntil.map { $0 <= now } ?? false }

    /// Папка модуля в worktree.
    public var moduleFolder: URL { URL(fileURLWithPath: worktree).appendingPathComponent(".lebase/modules/\(moduleId)") }

    /// Як змінились права між версіями: розширення — людині треба явно погодитись.
    public static func rightsChanges(from old: ModuleManifest, to new: ModuleManifest) -> [String] {
        var out: [String] = []
        let r = Set(new.reads).subtracting(old.reads), w = Set(new.writes).subtracting(old.writes)
        if !r.isEmpty { out.append("читатиме ще: \(r.sorted().joined(separator: ", "))") }
        if !w.isEmpty { out.append("писатиме ще: \(w.sorted().joined(separator: ", "))") }
        if let n = ModuleNetwork.widened(from: old.network, to: new.network) { out.append(n) }
        if new.sync != old.sync, new.sync != nil { out.append("синк даних: \(new.sync?.every ?? "?") з \(new.sync?.source ?? "?")") }
        // MOD-23: інший домен чи cookie входу — нова згода, сесію буде скинуто.
        if let l = new.login, ModuleLogin.changed(from: old, to: new) { out.append("вхід через браузер у \(l.domain) — сесію скину, увійдеш знову") }
        return out
    }

    /// Що я просив — з промпту зміни («Зміни модуль Lebase «X» (зараз version N): <запит>»).
    public static func request(fromPrompt p: String) -> String? {
        guard let first = p.split(separator: "\n").first, let r = first.range(of: "): ") else { return nil }
        return String(first[r.upperBound...])
    }

    public static func prompt(_ m: ModuleManifest, request: String, worktree: String) -> String {
        """
        Зміни модуль Lebase «\(m.name)» (зараз version \(m.version)): \(request.trimmingCharacters(in: .whitespacesAndNewlines))

        ВАЖЛИВО: пиши ЛИШЕ в \(worktree)/.lebase/modules/\(m.id)/ — це копія бази в окремій гілці; людина подивиться «було → стане»
        і вирішить, чи брати зміну. Основну базу (поточну папку) не чіпай, дані модуля не мігруй. Підніми "version" до \(m.version + 1).
        Якщо зміна потребує нових прав (reads/writes ширше, network) — зроби, але чесно скажи про це в підсумку.
        Що можна зробити налаштуванням — додай у settings маніфесту.
        \(ModuleBrief.changeRule(m, folder: "\(worktree)/.lebase/modules/\(m.id)"))
        \(cardRule)

        \(ModuleAPI.spec)
        """
    }

    /// «Виправити все» в картці зміни: усі зауваження одним запитом. Зауваження-питання агент вирішує сам найпростішим
    /// варіантом і пише, що вибрав; що без людини не вирішити — лишає зауваженням.
    public static func fixAllRequest(_ notes: [String]) -> String {
        let list = notes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return "виправ усі зауваження з минулої картки:\n"
            + list.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            + "\nДе зауваження — питання, вибери найпростіший варіант, що не потребує нових прав, і скажи в підсумку, що вибрав."
            + " Що без людини не вирішити — лиши в notes картки."
    }

    /// Допрацювати ту саму зміну (картка «Ще щось змінити…», «Виправити» зауваження): та сама копія, версія вже піднята.
    public static func followUp(_ m: ModuleManifest, request: String, worktree: String, toVersion: Int) -> String {
        """
        Допрацюй зміну модуля Lebase «\(m.name)» (нова версія \(toVersion) уже в копії): \(request.trimmingCharacters(in: .whitespacesAndNewlines))

        ВАЖЛИВО: пиши ЛИШЕ в \(worktree)/.lebase/modules/\(m.id)/ — це та сама копія, що й минулого разу; "version" лишай \(toVersion).
        Основну базу (поточну папку) не чіпай.
        \(ModuleBrief.changeRule(m, folder: "\(worktree)/.lebase/modules/\(m.id)"))
        \(cardRule)

        \(ModuleAPI.spec)
        """
    }

    /// Як закінчити відповідь, щоб аппка показала коротку картку (V2ModEdit).
    static let cardRule = """
    Закінчи відповідь блоком (і нічим після нього):
    ```change
    {"title": "<одне речення простими словами: що стане>", "added": ["<2–3 короткі пункти, що додано/змінено>"],
     "notes": ["<зауваження поза запитом, якщо є: «У картці емодзі замість іконки — замінити на системну?»>"]}
    ```
    """
}

/// Розмова «Новий модуль» (макет «Створення — розмова з агентом, план модуля»): агент уточнює питаннями з варіантами
/// (`?? Питання || варіант || варіант`, по рядку на питання), потім показує план блоком ```plan {json}```.
/// До «Створити модуль» агент працює в режимі лише читання — нічого не пише.
public enum ModuleChat {
    /// Сфера з першого повідомлення розмови про модуль: `#код` однієї зі сфер (регістр не важить). Без збігу — nil.
    public static func sphereTag(_ text: String, spheres: [String]) -> String? {
        for w in text.split(whereSeparator: { $0.isWhitespace }) where w.hasPrefix("#") {
            let tag = w.dropFirst().trimmingCharacters(in: .punctuationCharacters).lowercased()
            if let s = spheres.first(where: { $0.lowercased() == tag }) { return s }
        }
        return nil
    }

    public struct Question: Equatable, Sendable {
        public var text: String
        public var options: [String]
        /// `??+` — можна вибрати кілька варіантів («на що дивитись агенту» — і назва, і опис, і код).
        public var multi = false
        public init(text: String, options: [String], multi: Bool = false) { self.text = text; self.options = options; self.multi = multi }
    }

    public struct Plan: Codable, Equatable, Sendable {
        public struct Row: Codable, Equatable, Sendable {
            public var label: String
            public var value: String
            public init(label: String, value: String) { self.label = label; self.value = value }
        }
        public var name: String
        public var rows: [Row]
        /// MOD-01c: зони, які радить агент (`tab`, `today`, `commands`, `menubar`); немає — з тексту «Де з'явиться».
        public var zones: [String]?
        /// Зони, яких модулю не треба, з причиною («menubar»: «модулю нема що показати в menu bar»).
        public var unavailable: [String: String]?
        /// Що агент вирішив сам (людина не відповіла або «Досить питань») — у плані виділено, іде в `brief.md`.
        public var assumptions: [String]?
        /// Майбутній id модуля (папка в `.lebase/modules/`): під ним аппка зберігає ключі ще до збірки.
        public var id: String?
        /// Ключі, які потрібні скрипту синку: назва й підказка, де взяти. Значення людина вводить у картці плану — у Keychain.
        public var secrets: [ModuleManifest.Secret]?
        /// Хто оновлює дані: `script` / `script+agent` / `agent` (немає — як раніше, агент або дані свої).
        public var sync: String?
        /// MOD-23 (1): джерело вимагає входу — який доступ агент вибрав і чому не легший (блок «ДОСТУП»).
        public var access: Access?

        /// Доступ до джерела, від найлегшого: ключ надовго → готовий конектор → вхід через браузер.
        public struct Access: Codable, Equatable, Sendable {
            public enum Way: String, Codable, Sendable, CaseIterable {
                case key, connector, login
                public var title: String {
                    switch self {
                    case .key: return "Ключ надовго"
                    case .connector: return "Готовий конектор"
                    case .login: return "Вхід через браузер"
                    }
                }
            }
            /// «GitLab».
            public var service: String
            /// «gitlab.acme.dev за Cloudflare Access».
            public var place: String?
            public var chosen: Way
            /// По реченню на кожен спосіб: чому так чи чому ні.
            public var key: String?
            public var connector: String?
            public var login: String?
            enum CodingKeys: String, CodingKey { case service, place = "where", chosen, key, connector, login }

            public init(service: String, place: String? = nil, chosen: Way, key: String? = nil, connector: String? = nil, login: String? = nil) {
                self.service = service; self.place = place; self.chosen = chosen; self.key = key; self.connector = connector; self.login = login
            }

            public func note(_ w: Way) -> String? {
                switch w { case .key: return key; case .connector: return connector; case .login: return login }
            }
        }
        public init(name: String, rows: [Row], zones: [String]? = nil, unavailable: [String: String]? = nil, assumptions: [String]? = nil) {
            self.name = name; self.rows = rows; self.zones = zones; self.unavailable = unavailable; self.assumptions = assumptions
        }
        /// Припущення без порожніх рядків.
        public var assumed: [String] {
            (assumptions ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        }
    }

    /// MOD-23 (1): «У мене є service token» у блоці «ДОСТУП» — агент переходить на ключ.
    public static let haveKeyText = "У мене є ключ надовго (API-токен або service token) — заміни вхід через браузер на ключ у secrets."

    public struct Reply: Equatable, Sendable {
        public var body: String
        public var questions: [Question]
        public var plan: Plan?
        /// Крок «дані» (```data```): звідки дані і зразок, як агент їх прочитав (`ModuleCreate.gate`).
        public var data: DataCheck?
        /// Тема пачки питань і скільки лишилось (`@@ Дані || 2`).
        public var topic: Topic?
        /// Переказ референса (```ref```): що агент побачив на зображенні і що бере.
        public var ref: RefCheck?
        public init(body: String, questions: [Question], plan: Plan?, data: DataCheck? = nil, topic: Topic? = nil, ref: RefCheck? = nil) {
            self.body = body; self.questions = questions; self.plan = plan; self.data = data; self.topic = topic; self.ref = ref
        }
    }

    public static func parse(_ text: String) -> Reply {
        var body = text
        var plan: Plan?
        if let r = body.range(of: #"```plan\s*\n?([\s\S]*?)```"#, options: .regularExpression) {
            let block = String(body[r])
            if let s = block.firstIndex(of: "{"), let e = block.lastIndex(of: "}"),
               let p = try? JSONDecoder().decode(Plan.self, from: Data(block[s...e].utf8)) { plan = p }
            body.removeSubrange(r)
        }
        var data: DataCheck?
        if let r = body.range(of: #"```data\s*\n?([\s\S]*?)```"#, options: .regularExpression) {
            let block = String(body[r])
            if let s = block.firstIndex(of: "{"), let e = block.lastIndex(of: "}") {
                data = try? JSONDecoder().decode(DataCheck.self, from: Data(block[s...e].utf8))
            }
            body.removeSubrange(r)
        }
        var ref: RefCheck?
        if let r = body.range(of: #"```ref\s*\n?([\s\S]*?)```"#, options: .regularExpression) {
            let block = String(body[r])
            if let s = block.firstIndex(of: "{"), let e = block.lastIndex(of: "}"),
               let c = try? JSONDecoder().decode(RefCheck.self, from: Data(block[s...e].utf8)), !c.isEmpty { ref = c }
            body.removeSubrange(r)
        }
        var questions: [Question] = []
        var kept: [String] = []
        var topic: Topic?
        for line in body.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("@@") {
                if topic == nil { topic = Topic.parse(t) }
            } else if t.hasPrefix("??") {
                let multi = t.hasPrefix("??+")
                let parts = t.dropFirst(multi ? 3 : 2).components(separatedBy: "||").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if let q = parts.first { questions.append(Question(text: q, options: Array(parts.dropFirst()), multi: multi)) }
            } else {
                kept.append(line)
            }
        }
        return Reply(body: kept.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), questions: questions, plan: plan, data: data,
                     topic: questions.isEmpty ? nil : topic, ref: ref)
    }

    /// Перший хід: розпитати за темами (`grillRule`), показати зразок даних і план; нічого не писати (запуск лише на читання,
    /// `AgentAccess.readOnly`). Порядок — рішення 08.11 (дані перед планом) і рішення 17.11 (спершу вся логіка, потім план).
    public static func askPrompt(_ idea: String) -> String {
        """
        Ти допомагаєш створити модуль для аппки Lebase. Людина хоче: «\(idea.trimmingCharacters(in: .whitespacesAndNewlines))»

        Зараз — лише розмова, файли НЕ пиши. Пиши просто, без технічних слів (API, JSON, SKILL.md — не для людини).

        \(grillRule)

        \(refRule)

        ДАНІ — ПЕРЕД планом (у темі «Дані»). Знайди, звідки модуль братиме дані (файли бази, підключене джерело, таблиця
        за посиланням), і справді прочитай його. Покажи, що бачиш, блоком:
        \(dataRule)
        Немає доступу (джерело не підключене, потрібна мережа) — заповни "need" і спитай про це питанням
        («?? Підключити Google Таблиці? || так || ні, вестиму тут»); плану ще не показуй.
        Виняток — дані забиратиме СКРИПТ, а прочитати джерело в цій розмові ти не можеш (у розмові в тебе немає мережі, а ключа
        немає і не буде). Тоді НЕ зупиняйся, дозволу на мережу не проси і зразок не вигадуй: у блоці data — "sample": [] і
        "need": "" (потрібен ключ — "need": "<назва ключа>"), а план показуй одразу — з "sync": "script" (або "script+agent"),
        "id" і, якщо треба, "secrets". Справжні дані перевірить запуск скрипта під час створення: не прийдуть — модуль не ввімкнеться.
        Модуль заводить нові дані сам (звички, слова) — "kind": "new", "sample" — 1–2 рядки, як виглядатиме запис.

        ПЛАН — лише коли теми закрито (або людина сказала «досить питань») і є зразок даних (або "kind": "new"), блоком:
        ```plan
        {"name": "<назва>", "zones": ["tab", "today", "commands", "menubar"], "unavailable": {"menubar": "<чому не треба>"},
         "rows": [{"label": "Де з'явиться", "value": "…"}, {"label": "Дані", "value": "…"}, {"label": "Логіка", "value": "…"},
         {"label": "Інтерфейс", "value": "…"}, {"label": "Як працює", "value": "кодом: …; агентом: …"},
         {"label": "Налаштування", "value": "…"}, {"label": "Розклад", "value": "…"},
         {"label": "Мережа", "value": "ні / <домен> — за згодою"}, {"label": "Запис назовні", "value": "ні / <куди> — за згодою"}],
         "assumptions": ["<що вирішив сам>"],
         "id": "<id модуля латинкою: english, sprint-load>", "sync": "<script | script+agent | agent — хто оновлює дані; свої дані — не пиши>",
         "secrets": [{"id": "token", "title": "<назва ключа для людини>", "hint": "<де його взяти, кроками>"}]}
        ```
        \(planLogicRule)
        "zones" — де радиш показати модуль: "tab" (вкладка з повною панеллю), "today" (блок на «Сьогодні»), "commands" (команди в ⌘K),
        "menubar" (рядок у menu bar з одним числом). Людина перемкне плитками — про місця окремо не питай.
        "menubar" радь, лише коли в модуля є одне число
        на сьогодні, яке варто бачити без відкриття аппки («10 слів», «2 алерти», «3 дні до релізу»); немає такого числа —
        "unavailable": {"menubar": "модулю нема що показати в menu bar"}. Так само "unavailable" для вкладки чи блоку, якщо вони модулю не потрібні.
        Потрібна мережа чи запис назовні (таблиця, календар, CRM) — спитай питанням поруч із планом
        («?? Модулю потрібен docs.google.com — дозволити? || так || ні», «?? Бронь писати в таблицю? || так || ні, лише тут»).
        Чогось не вміє аппка — скажи в плані прямо, не обходь через службові файли .lebase/.
        Де з'явиться — лише \(workingZones). Режим ⌥Space — лише коли людина прямо хоче швидко вводити короткий текст у модуль.
        Дані — у Markdown у базі (нова папка), щоб їх читали і люди, й агент. Подивись базу, щоб план був під неї.

        \(ModuleAPI.spec)
        """
    }

    /// Блок кроку «дані» — однаково в промпті й у розборі (`DataCheck`).
    static let dataRule = """
    ```data
    {"source": "<звідки: english/words.md · mcp:gsheets «Розклад» · нові>", "kind": "base|external|new",
     "sample": ["<запис 1, як є>", "<запис 2>", "<запис 3>"], "need": "<чого бракує для доступу; порожньо — доступ є>"}
    ```
    """

    /// Зони зі статусом «працює» (`module-zones.md`, `ModuleZone.works`) — лише їх агент пропонує в плані.
    public static var workingZones: String {
        (ModuleZone.allCases.filter(\.works).map(\.title) + ["налаштування модуля", "сповіщення"]).joined(separator: ", ")
    }

    /// «Створити модуль»: тепер писати можна (запуск уже не в режимі plan). Ліміт і чесне «готово».
    public static let buildPrompt = """
    Створюй модуль за погодженим планом: .lebase/modules/<id>/ (manifest.json, panel.html, widget.html, за потреби skill/) і папку даних.
    На першу робочу версію в тебе ~10 хвилин. Головне — щоб модуль працював на РЕАЛЬНИХ даних, які ти показав у зразку:
    перенеси/прочитай їх у файли з "writes", а панель і блок мають їх показувати.
    Перевір сам, перш ніж сказати «готово»: manifest.json — валідний JSON за специфікацією, шляхи reads/writes існують,
    у HTML є <meta charset="utf-8">, файли даних не порожні (якщо джерело є), панель показує ці записи, а не порожній стан.
    Порожньо при налаштованому джерелі — це провал, не «готово». «Готово» пиши лише, коли головний сценарій працює на цих даних.
    Не встигаєш або щось блокує — зупинись і закінчи відповідь одним рядком: ?? <одне речення, що заважає> || <одна дія>
    НЕ вмикай модуль (не чіпай .lebase/config.json) — аппка покаже картку «Увімкнути». У кінці 2–3 рядки простими словами: що створено.
    \(ModuleBrief.writeRule)
    \(ModuleBrief.scriptRule)
    """
}


/// Шаблони модулів під роль (Налаштування → Модулі → «Шаблони під мою роль», крок «План» онбордингу).
/// Шаблон — не готовий код, а перевірене прохання агенту: модуль усе одно пише агент під цю базу.
public struct ModuleTemplate: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let icon: String
    public let about: String
    /// Ролі з онбордингу; порожньо — для всіх.
    public let roles: [String]
    public let idea: String

    /// Прохання агенту з маркером шаблону (агент ставить `"origin": "template"`).
    public var prompt: String { "\(idea) [шаблон \(id)]" }
}

public enum ModuleTemplates {
    public static let all: [ModuleTemplate] = [
        .init(id: "day-overview", name: "Огляд дня", icon: "house", about: "нічого не пропустити · усі сфери", roles: [],
              idea: "Модуль «Огляд дня»: віджет на «Сьогодні» — що горить, міти, чекаю відповіді, по всіх сферах, з посиланнями на файли бази."),
        .init(id: "one-on-one", name: "Підготовка до 1:1", icon: "bubble.left.and.bubble.right", about: "профіль + міти + хвости",
              roles: ["Тімлід", "Менеджер / ПМ"],
              idea: "Модуль «Підготовка до 1:1»: вибираю людину з people/ — бачу її профіль, останні міти з нею і хвости, де вона згадана; нотатка до наступного 1:1."),
        .init(id: "pr-review", name: "PR на ревʼю", icon: "arrow.triangle.pull", about: "з GitHub", roles: ["Тімлід", "Розробник"],
              idea: "Модуль «PR на ревʼю»: список PR, де чекають мого ревʼю, синк через gh раз на годину, віджет на «Сьогодні»."),
        .init(id: "releases", name: "Релізи і чергування", icon: "shippingbox", about: "що виходить, хто чергує",
              roles: ["Тімлід", "Менеджер / ПМ"],
              idea: "Модуль «Релізи і чергування»: найближчі релізи з датами і що в них іде (з Jira, хвостів і мітів), хто цього тижня черговий і хто наступний; віджет на «Сьогодні» в день релізу і нагадування черговому."),
        .init(id: "newcomer", name: "Онбординг новачка", icon: "person.badge.plus", about: "план перших тижнів, хто допомагає",
              roles: ["Тімлід", "Менеджер / ПМ"],
              idea: "Модуль «Онбординг новачка»: людина з people/, план перших тижнів по днях з галочками, хто з команди за що допомагає, зустрічі-знайомства; хвости про новачка — в один список."),
        .init(id: "clients", name: "Клієнти й рахунки", icon: "person.2", about: "хто, що в роботі, кому виставити", roles: ["Фрилансер", "Підприємець"],
              idea: "Модуль «Клієнти й рахунки»: клієнти з projects/, що в роботі, години й рахунки до виставлення, нагадування про оплату."),
        .init(id: "habits", name: "Звички", icon: "flame", about: "щоденні галочки і серії", roles: [],
              idea: "Модуль «Звички»: кілька щоденних звичок з галочками і серіями днів, дані в habits/, віджет на «Сьогодні»."),
        .init(id: "english", name: "Англійська", icon: "character.book.closed", about: "картки, повторення, нагадування", roles: [],
              idea: "Модуль «Англійська»: слова з контекстом у english/words.md, квіз з 3–4 варіантами, інтервальні повторення, команда «Додати слово» в ⌘K."),
        .init(id: "study", name: "Навчання", icon: "graduationcap", about: "курси, дедлайни, конспекти", roles: ["Студент"],
              idea: "Модуль «Навчання»: курси, дедлайни здач і конспекти з study/, віджет «що здати цього тижня»."),
        .init(id: "design-review", name: "Дизайн-ревʼю", icon: "paintpalette", about: "макети на фідбек", roles: ["Дизайнер"],
              idea: "Модуль «Дизайн-ревʼю»: макети, що чекають фідбеку, хто і коли відповів, нотатки з мітів про дизайн."),
    ]

    /// Під роль — спершу свої, далі загальні; роль невідома — усі.
    public static func forRole(_ role: String?) -> [ModuleTemplate] {
        guard let r = role?.trimmed, !r.isEmpty else { return all }
        let mine = all.filter { $0.roles.contains(r) }
        return mine + all.filter { $0.roles.isEmpty }
    }
}


/// Версії модуля з git-історії його папки (Налаштування → Модулі, тред модуля): коміти «модуль «X»: vA → vB — запит»
/// задають номери; решта комітів (дані, налаштування, синк) належать до версії, що тоді діяла, і не множать список.
public enum ModuleVersions {
    public struct Entry: Equatable, Sendable {
        public let version: Int
        /// Що змінилось: запит з коміту зміни, інакше — тема найстаршого коміту версії.
        public let title: String
        /// Найновіший коміт версії — на нього відкат.
        public let sha: String
    }

    public static func group(_ commits: [(sha: String, subject: String)], current: Int) -> [Entry] {
        var out: [Entry] = []
        var cur = current
        var groupSha: String?, groupTitle = "", groupVersion = current, explicit = false
        func flush() { if let s = groupSha { out.append(Entry(version: groupVersion, title: groupTitle, sha: s)) } }
        for c in commits {
            var label = cur, from: Int?
            if let r = c.subject.range(of: #"v(\d+) → v(\d+)"#, options: .regularExpression) {
                let nums = c.subject[r].split(separator: "→").map { Int($0.trimmingCharacters(in: .whitespaces).dropFirst()) }
                label = nums.last.flatMap { $0 } ?? cur
                from = nums.first.flatMap { $0 }
            }
            if label != groupVersion || groupSha == nil {
                flush()
                groupSha = c.sha; groupVersion = label; groupTitle = title(c.subject); explicit = false
            } else if !explicit {
                groupTitle = title(c.subject)
            }
            if from != nil { groupTitle = title(c.subject); explicit = true }
            if let f = from { cur = f }
        }
        flush()
        return out
    }

    static func title(_ subject: String) -> String {
        if let d = subject.range(of: " — ") { return String(subject[d.upperBound...]) }
        if let c = subject.range(of: ": ") { return String(subject[c.upperBound...]) }
        return subject
    }
}


/// Скіл `lebase-module`: Claude Code підхоплює його сам за описом, тож агент знає формат модулів і поза потоками аппки —
/// у тредах, ⌥Space, полі агента. Текст генерує аппка з docs/modules-api.md (`ModuleAPIDoc`). З 19.11 живе у вбудованому
/// плагіні (`AgentPlugin`, `--plugin-dir`), а не в базі; `url` / `relativePath` — стара копія в базі, яку аппка прибирає.
public enum ModuleSkill {
    public static let name = "lebase-module"
    public static func url(_ lebase: URL) -> URL { lebase.appendingPathComponent(".claude/skills/\(name)/SKILL.md") }
    public static var relativePath: String { ".claude/skills/\(name)/SKILL.md" }
    /// Позначка згенерованого тексту: копію з нею аппка поклала сама, тож може й прибрати.
    static let generatedMark = "<!-- Згенеровано аппкою Lebase"

    /// Прибрати з бази копію, яку колись записала аппка (є `generatedMark`). true — видалено (треба закомітити).
    /// Без позначки (людина переписала) — не чіпати.
    @discardableResult
    public static func removeFromBase(lebase: URL) throws -> Bool {
        let u = url(lebase)
        guard let cur = try? String(contentsOf: u, encoding: .utf8), cur.contains(generatedMark) else { return false }
        try FileManager.default.removeItem(at: u)
        let dir = u.deletingLastPathComponent()
        if (try? FileManager.default.contentsOfDirectory(atPath: dir.path))?.isEmpty == true { try? FileManager.default.removeItem(at: dir) }
        return true
    }

    /// SKILL.md: frontmatter + тіло з docs/modules-api.md (блоки `agent:skill` і `agent:spec`, `ModuleAPIDoc.skillBody`).
    public static var text: String {
        """
        ---
        name: \(name)
        description: \(ModuleAPIDoc.skillDescription)
        ---

        <!-- Згенеровано аппкою Lebase з docs/modules-api.md (API модулів v\(ModuleAPI.version)); руками не правити — затреться. -->

        # Модулі Lebase

        \(ModuleAPIDoc.skillBody)

        """
    }
}
