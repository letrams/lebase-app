import Foundation

/// `.lebase/config.json` — налаштування, спільні з базою (у git, переїжджають на інший Mac разом з нею):
/// сфери, «Про тебе», прив'язка джерел до сфер. Локальне для Mac (клавіші, вигляд, шляхи) — у UserDefaults.
/// Аппка пише, скіл /zvodka читає (`sources` — у яку сферу класти нове з джерела).
public struct LebaseConfig: Codable, Equatable, Sendable {
    public var about: About?
    public var spheres: [Sphere]
    public var sources: [SourceBinding]
    /// Стан модулів: увімкнено, де показувати, порядок (= порядок у масиві), закріплено у вкладках.
    public var modules: [ModuleState]
    /// Як збирати (Налаштування → Збір і Джерела): що шукати, що брати, чи вчитись з правок. Читає скіл /zvodka.
    public var zvodka: Zvodka?
    /// Налаштування борд трекера по проєктах (board.md, «Які статуси показує борда»). nil — ще не засіяно.
    public var boards: [Board]?
    /// Вкладки в меню (Налаштування → Модулі, SET-09): спільний порядок вбудованих і модулів, вимкнені вбудовані.
    /// nil — ще не налаштовано (типовий порядок; аппка один раз переносить сюди старі UserDefaults `tabOrder`/`hiddenTabs`).
    public var tabs: Tabs?
    /// Приватна зона (Налаштування → Лабораторія → Розширене, раніше База, SET-05): відносні шляхи від кореня бази. nil — типовий `["me/med"]`.
    /// Читати лише через `privatePathsResolved` / `PrivatePaths.current`, не напряму.
    public var privatePaths: [String]?
    /// Вбудоване джерело Jira (20.11): сайти, розклад знімка, Збір. nil — не підключено.
    public var jira: Jira?
    /// Вбудоване джерело «Календар» (SET-03p, 20.11): Календар macOS через EventKit. nil — типові налаштування (`MacCalendar.Config()`).
    public var calendar: MacCalendar.Config?
    /// Формат бази (`versioning.md` §4, 21.11): `LebaseFormat.current` пишеться при збереженні, якщо ще немає.
    /// Більше, ніж знає аппка, — база від новішої Lebase: лише читання (`LebaseFormat.readOnly`).
    public var formatVersion: Int?

    /// `order` — ключі `MenuTabs` («tails», «agent», «meetings», «base», «board», «module:<id>»); «Сьогодні» не пишеться — вона завжди перша.
    /// `hidden` — вимкнені вбудовані; nil — типові (`MenuTabs.defaultHidden`: Борда без трекера, Міти без джерела зустрічей).
    public struct Tabs: Codable, Equatable, Sendable {
        public var order: [String]
        public var hidden: [String]?
        public init(order: [String] = [], hidden: [String]? = nil) { self.order = order; self.hidden = hidden }
    }

    /// Борда проєкту: які статуси не показувати (типово Backlog; категорія Done не показується ніколи).
    public struct Board: Codable, Equatable, Sendable, Identifiable {
        /// Сфера дошки (`projects/<code>/`).
        public var project: String
        public var hiddenStatuses: [String]
        /// Ключ дошки, якщо в сфері їх кілька (дамп `jira-dump-<key>.json`); nil — дошка-сфера (`jira-dump.json`).
        public var key: String?
        /// Назва для людей («Acme · Portal»), сайт Jira, JQL; номер дошки Jira, якщо вибрано зі списку; знімок з коментарями.
        public var title: String?
        public var site: String?
        public var jql: String?
        public var boardId: Int?
        public var comments: Bool?
        /// «Історія переходів» (21.11, board.md «Опції дошки»): знімок з `changelog` — `status_since` і переходи; Борда — «N дн у статусі».
        public var history: Bool?
        /// MAIN-03a «Статуси на Борді»: nil — лише активні (без `hiddenStatuses`), `all` — усі відкриті, `none` — без статусів.
        public var statuses: StatusMode?
        public var statusMode: StatusMode { statuses ?? .active }
        public var boardKey: String { key ?? project }
        public var id: String { boardKey }
        public init(project: String, hiddenStatuses: [String], key: String? = nil, title: String? = nil, site: String? = nil,
                    jql: String? = nil, boardId: Int? = nil, comments: Bool? = nil) {
            self.project = project; self.hiddenStatuses = hiddenStatuses; self.key = key; self.title = title; self.site = site
            self.jql = jql; self.boardId = boardId; self.comments = comments
        }
        enum CodingKeys: String, CodingKey {
            case project, key, title, site, jql, comments, statuses, history
            case hiddenStatuses = "hidden_statuses", boardId = "board_id"
        }
    }

    /// MAIN-03a: які статуси бачить Борда. `none` — задачі ті самі, що в «лише активні», але без статусів:
    /// групи лише по людях, без фільтра й бейджів статусу.
    public enum StatusMode: String, Codable, Sendable, CaseIterable { case all, active, none }

    /// Приховані статуси дошки: з налаштувань, інакше типові (`JiraBoard.defaultHiddenStatuses`); «Усі» — нічого (Done — і так ніколи).
    public func hiddenStatuses(board: String) -> [String] {
        let b = boards?.first { $0.boardKey == board }
        if b?.statusMode == .all { return [] }
        return b?.hiddenStatuses ?? JiraBoard.defaultHiddenStatuses
    }

    public func statusMode(board: String) -> StatusMode { boards?.first { $0.boardKey == board }?.statusMode ?? .active }

    /// Стартові значення, що раніше були зашиті в коді: Work ховав ще To Do і Reopened
    /// (INBOX — ні: за рішенням 08.11 він показується, як на MAIN-03).
    public static let seedBoards: [Board] = [Board(project: "work", hiddenStatuses: ["Backlog", "To Do", "Reopened"])]

    /// Перенести стартові значення в конфіг один раз: лише коли `boards` ще не було, і лише для борд, чий дамп є в базі.
    /// Повертає true, якщо щось змінилось (треба зберегти).
    public mutating func seedBoardsIfNeeded(present: Set<String>) -> Bool {
        guard boards == nil else { return false }
        let seed = Self.seedBoards.filter { present.contains($0.project) }
        guard !seed.isEmpty else { return false }
        boards = seed
        return true
    }

    public struct Zvodka: Codable, Equatable, Sendable {
        /// Що шукати: tasks, agreements, questions, deadlines, status, ideas.
        public var look: [String]?
        /// Що брати з джерел за замовчуванням: mentions (згадки і відповіді мені) | all (усе нове).
        public var take: String?
        /// Вчитись з моїх правок: нерозкладене — в Inbox без сфери, мій вибір сфери → правило.
        public var learn: Bool?
        public init(look: [String]? = nil, take: String? = nil, learn: Bool? = nil) { self.look = look; self.take = take; self.learn = learn }

        public static let lookAll: [(id: String, title: String)] = [
            ("tasks", "задачі для мене"), ("agreements", "домовленості"), ("questions", "питання до мене"),
            ("deadlines", "дедлайни"), ("status", "зміни статусу"), ("ideas", "ідеї"),
            // ONB-08a (20.11): типи під роль — тімлід, розробник, фриланс, керівник.
            ("waiting", "чекаю від інших"), ("blockers", "блокери"), ("reviews", "рев’ю"), ("bugs", "баги"),
            ("invoices", "рахунки й інвойси"), ("client_edits", "правки від клієнтів"), ("decisions", "рішення"),
            ("risks", "ризики"), ("reports", "звіти"),
        ]
        public static let lookDefault = ["tasks", "agreements", "questions", "deadlines", "status"]
        /// Набір для старту, коли людина майже нічого про себе не сказала (ONB-08a, стан 2).
        public static let lookMinimal = ["tasks", "questions", "deadlines"]

        /// ONB-08a: що шукати під роль (з «Про тебе»); роль невідома — типовий набір.
        public static func look(forRole role: String?) -> [String] {
            let r = (role ?? "").lowercased()
            if r.isEmpty { return lookMinimal }
            if r.contains("тімлід") || r.contains("лід") || r.contains("lead") { return ["agreements", "waiting", "blockers", "deadlines", "questions"] }
            if r.contains("розроб") || r.contains("dev") || r.contains("інженер") { return ["reviews", "bugs", "questions", "deadlines"] }
            if r.contains("фриланс") || r.contains("freelanc") { return ["invoices", "client_edits", "deadlines", "questions"] }
            if r.contains("керівн") || r.contains("менедж") || r.contains("ceo") || r.contains("засновн") { return ["decisions", "risks", "reports", "questions"] }
            return lookDefault
        }
        public static func title(_ id: String) -> String { lookAll.first { $0.id == id }?.title ?? id }
        public var lookResolved: [String] { look ?? Self.lookDefault }
    }

    public init(about: About? = nil, spheres: [Sphere] = [], sources: [SourceBinding] = [], modules: [ModuleState] = [], zvodka: Zvodka? = nil,
                boards: [Board]? = nil, tabs: Tabs? = nil, privatePaths: [String]? = nil) {
        self.about = about; self.spheres = spheres; self.sources = sources; self.modules = modules; self.zvodka = zvodka; self.boards = boards
        self.tabs = tabs; self.privatePaths = privatePaths
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        about = try c.decodeIfPresent(About.self, forKey: .about)
        spheres = try c.decodeIfPresent([Sphere].self, forKey: .spheres) ?? []
        sources = try c.decodeIfPresent([SourceBinding].self, forKey: .sources) ?? []
        modules = try c.decodeIfPresent([ModuleState].self, forKey: .modules) ?? []
        zvodka = try c.decodeIfPresent(Zvodka.self, forKey: .zvodka)
        boards = try c.decodeIfPresent([Board].self, forKey: .boards)
        tabs = try? c.decodeIfPresent(Tabs.self, forKey: .tabs)
        // Битий тип — не валить увесь конфіг; `PrivatePaths.resolve` тоді дасть типовий me/med.
        privatePaths = try? c.decodeIfPresent([String].self, forKey: .privatePaths)
        jira = try? c.decodeIfPresent(Jira.self, forKey: .jira)
        calendar = try? c.decodeIfPresent(MacCalendar.Config.self, forKey: .calendar)
        formatVersion = try? c.decodeIfPresent(Int.self, forKey: .formatVersion)
    }

    enum CodingKeys: String, CodingKey {
        case about, spheres, sources, modules, zvodka, boards, tabs, jira, calendar, formatVersion
        case privatePaths = "private_paths"
    }

    /// Робочі шляхи приватної зони: з конфіга, а порожні/биті — типовий `me/med` (`PrivatePaths.resolve`).
    public var privatePathsResolved: [String] { PrivatePaths.resolve(privatePaths) }

    public struct About: Codable, Equatable, Sendable {
        /// Роль: «Тімлід», «Фрилансер»… — від неї агент пропонує модулі й джерела.
        public var role: String?
        /// «Чим займаєшся» — агент читає перед кожною задачею.
        public var text: String?
        /// Звертатися на «ви».
        public var formal: Bool?
        /// Мова відповідей агента: nil / «uk» — українська (як інтерфейс і база), «en» — англійська.
        public var language: String?
        public init(role: String? = nil, text: String? = nil, formal: Bool? = nil, language: String? = nil) {
            self.role = role; self.text = text; self.formal = formal; self.language = language
        }

        public static let languages: [(id: String, title: String)] = [("uk", "Українська"), ("en", "English")]
        public var languageTitle: String { Self.languages.first { $0.id == (language ?? "uk") }?.title ?? "Українська" }

        /// Що дописати в системний промпт агента; nil — нічого не задано.
        public var systemPrompt: String? {
            var parts: [String] = []
            if let r = role?.trimmed, !r.isEmpty { parts.append("Моя роль: \(r).") }
            if let t = text?.trimmed, !t.isEmpty { parts.append("Про мене: \(t)") }
            if formal == true { parts.append("Звертайся до мене на «ви».") }
            if let l = language, l != "uk", let t = Self.languages.first(where: { $0.id == l })?.title {
                parts.append("Відповідай мені мовою: \(t). Нотатки, задачі й коміти в базі — як і раніше, за правилами бази.")
            }
            return parts.isEmpty ? nil : parts.joined(separator: " ")
        }
    }

    /// Сфера = секція `## Назва` у tasks.md + папка `projects/<code>/` + колір і фільтр на всю аппку.
    public struct Sphere: Codable, Equatable, Sendable, Identifiable {
        public var code: String
        public var title: String
        /// work | client | pet | study | personal
        public var kind: String?
        /// «#7AA7FF»
        public var color: String
        public var about: String?
        /// Дата архівування (ISO-день); nil — активна.
        public var archived: String?
        /// Прив'язки джерел, зняті при архівуванні (`archiveSphere`) — «Повернути» ставить їх назад.
        public var unbound: Unbound?
        public var id: String { code }

        public struct Unbound: Codable, Equatable, Sendable {
            /// Імена джерел (`SourceBinding.name`), де сфера була в `spheres`.
            public var sources: [String] = []
            /// `Route.id`, що вели в цю сферу.
            public var routes: [String] = []
            public init(sources: [String] = [], routes: [String] = []) { self.sources = sources; self.routes = routes }
        }

        public init(code: String, title: String, kind: String? = nil, color: String, about: String? = nil, archived: String? = nil) {
            self.code = code; self.title = title; self.kind = kind; self.color = color; self.about = about; self.archived = archived
        }

        public var isArchived: Bool { archived != nil }
    }

    /// Джерело (MCP-сервер Claude Code) → роль і сфери, куди збір кладе нове з нього.
    public struct SourceBinding: Codable, Equatable, Sendable, Identifiable {
        /// Ім'я сервера, як у `claude mcp list`.
        public var name: String
        /// meetings | chats | mail | calendar | tasks | notes | code | other
        public var role: String
        /// Коди сфер; порожньо — «за змістом» (агент вирішує сам).
        public var spheres: [String]
        public var enabled: Bool
        /// Канали / папки / акаунти → сфера (макет «Налаштування → Джерела»): «#team-dev, #releases» → work;
        /// sphere nil — «за змістом». Порожньо — усе джерело за `spheres`.
        public var routes: [Route]?
        /// mentions | all; nil — як у `zvodka.take`.
        public var take: String?
        /// SET-03j «Канали»: читати лише ці канали / папки / акаунти («#team-dev, #releases, особисті»); nil — усі, де людина є.
        public var only: String?
        /// true — сервер додала аппка («Свій MCP-сервер», `claude mcp add --scope user`): «Відʼєднати» його і прибирає.
        /// nil — чужий сервер Claude Code (claude.ai-конектор, плагін, доданий руками): лише вимикаємо в збір.
        public var custom: Bool?
        /// SET-03r (20.11): читальні інструменти сервера без галочки «брати в збір» — Збору їх не даємо (`--disallowedTools`).
        public var skipTools: [String]?
        public var id: String { name }
        enum CodingKeys: String, CodingKey { case name, role, spheres, enabled, routes, take, only, custom, skipTools = "skip_tools" }
        public init(name: String, role: String, spheres: [String] = [], enabled: Bool = true, routes: [Route]? = nil, take: String? = nil,
                    custom: Bool? = nil) {
            self.name = name; self.role = role; self.spheres = spheres; self.enabled = enabled; self.routes = routes; self.take = take
            self.custom = custom
        }

        public struct Route: Codable, Equatable, Sendable, Identifiable {
            public var id: String
            /// Що саме: «#team-dev, #releases», «папка «Робота»», «особисті повідомлення», «робочий · work.example».
            public var match: String
            public var sphere: String?
            public init(id: String = UUID().uuidString, match: String, sphere: String? = nil) { self.id = id; self.match = match; self.sphere = sphere }
        }
    }

    /// Кольори сфер з кіту (сторінка «Бренд Lebase → 7»): по колу.
    public static let palette = ["#7AA7FF", "#4ADE80", "#C08CF0", "#FBBF24", "#FF7A45", "#F87171"]

    public static func url(_ lebase: URL) -> URL { lebase.appendingPathComponent(".lebase/config.json") }

    public static func load(lebase: URL) -> LebaseConfig {
        guard let data = try? Data(contentsOf: url(lebase)), let c = try? JSONDecoder().decode(LebaseConfig.self, from: data) else { return LebaseConfig() }
        return c
    }

    public func save(lebase: URL) throws {
        try LebaseFormat.guardWritable()
        var c = self
        if c.formatVersion == nil { c.formatVersion = LebaseFormat.current }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let u = Self.url(lebase)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try enc.encode(c).write(to: u, options: .atomic)
    }

    /// Сфери з конфіга + проєкти, знайдені в базі (секції tasks.md, `projects/`), яких у конфігу ще немає —
    /// з назвою з `ProjectCode.displayName` і наступним кольором палітри. pd = shop (не окрема сфера).
    public func spheres(found: [ProjectCode]) -> [Sphere] {
        var out = spheres
        var used = Set(out.map(\.code))
        for p in found.map(\.normalized) where !used.contains(p.code) {
            out.append(Sphere(code: p.code, title: p.displayName == p.code ? p.code.capitalizedFirst : p.displayName,
                              color: Self.palette[out.count % Self.palette.count]))
            used.insert(p.code)
        }
        return out
    }

    /// Змінити або додати сферу (за кодом).
    public mutating func upsert(_ s: Sphere) {
        if let i = spheres.firstIndex(where: { $0.code == s.code }) { spheres[i] = s } else { spheres.append(s) }
    }

    /// Онбординг: сфери — рівно ті, що в плані. Решту (старі з бази чи прибрані) — в архів: дані лишаються,
    /// але вони зникають з чипів і `spheres(found:)` не поверне їх за секціями tasks.md. Прив'язки джерел до них — «за змістом».
    /// Порожній план нічого не архівує (крок пропустили).
    public mutating func replaceSpheres(with new: [Sphere], today: String) {
        guard !new.isEmpty else { return }
        for s in new { upsert(s) }
        let keep = Set(new.filter { !$0.isArchived }.map(\.code))
        for i in spheres.indices where !keep.contains(spheres[i].code) && !spheres[i].isArchived { spheres[i].archived = today }
        for i in sources.indices {
            sources[i].spheres = sources[i].spheres.filter { keep.contains($0) }
            if var r = sources[i].routes {
                for j in r.indices where r[j].sphere.map({ !keep.contains($0) }) ?? false { r[j].sphere = nil }
                sources[i].routes = r
            }
        }
    }
}

/// Вкладки головного вікна (SET-09): вбудовані розділи й модулі з вкладкою — один порядок; «Сьогодні» завжди перша і ⌘1,
/// ⌘1…⌘9 — за порядком видимих, без пропусків. Ключі: «today», «tails», «agent», «meetings», «base», «board», «module:<id>».
public enum MenuTabs {
    public static let today = "today"
    /// Вбудовані, крім «Сьогодні», у типовому порядку.
    public static let builtins = ["tails", "agent", "meetings", "base", "board"]

    public static func moduleKey(_ id: String) -> String { "module:" + id }
    public static func moduleId(_ key: String) -> String? { key.hasPrefix("module:") ? String(key.dropFirst(7)) : nil }

    /// Повний порядок без «Сьогодні»: збережений (лише відомі ключі, без повторів), далі вбудовані, яких там немає
    /// (нові з оновлення аппки), далі модулі з вкладкою, яких там немає (у порядку `modules`).
    public static func ordered(_ tabs: LebaseConfig.Tabs?, modules: [String]) -> [String] {
        let known = Set(builtins + modules.map(moduleKey))
        var out: [String] = []
        for k in tabs?.order ?? [] where known.contains(k) && !out.contains(k) { out.append(k) }
        for k in builtins + modules.map(moduleKey) where !out.contains(k) { out.append(k) }
        return out
    }

    /// Типово вимкнені: Борда без трекера, Міти без джерела зустрічей (підключиш — увімкнуться самі, поки `hidden` не задано).
    public static func defaultHidden(hasTracker: Bool, hasMeetings: Bool) -> [String] {
        (hasTracker ? [] : ["board"]) + (hasMeetings ? [] : ["meetings"])
    }

    /// Скорочення 30.11 (вкладки, варіант A): Міти — лише за джерелом зустрічей (зʼявляються самі, зникають, коли відʼєднали;
    /// збережене `hidden` на них не діє); Борда й решта — як збережено або типово.
    public static func hidden(_ tabs: LebaseConfig.Tabs?, hasTracker: Bool, hasMeetings: Bool) -> Set<String> {
        var h = Set(tabs?.hidden ?? defaultHidden(hasTracker: hasTracker, hasMeetings: hasMeetings)).subtracting([today])
        if hasMeetings { h.remove("meetings") } else { h.insert("meetings") }
        return h
    }

    /// Видимі вкладки за порядком: «Сьогодні», далі увімкнені вбудовані й модулі, що зараз мають вкладку (`shownModules`).
    public static func visible(order: [String], hidden: Set<String>, shownModules: Set<String>) -> [String] {
        [today] + order.filter { k in
            if let id = moduleId(k) { return shownModules.contains(id) }
            return k != today && !hidden.contains(k)
        }
    }

    /// Номер ⌘ (1…9) за видимим порядком; поза першими дев'ятьма — nil.
    public static func shortcut(_ key: String, visible: [String]) -> Int? {
        guard let i = visible.firstIndex(of: key), i < 9 else { return nil }
        return i + 1
    }

    /// Перетягування: поставити `key` на місце `target` (перед ним). «Сьогодні» не рухається і нічого не стає перед нею.
    public static func moving(_ key: String, before target: String, in order: [String]) -> [String] {
        guard key != today, key != target, order.contains(key) else { return order }
        var o = order
        o.removeAll { $0 == key }
        if target == today { o.insert(key, at: 0) } else { o.insert(key, at: o.firstIndex(of: target) ?? o.count) }
        return o
    }

    /// «Перемістити ліворуч / праворуч» (правий клік по вкладці): помінятись місцем із сусідом серед видимих.
    /// «Сьогодні» не рухається і нічого не стає перед нею; крайня вкладка далі не йде.
    public static func shifting(_ key: String, by d: Int, visible: [String], order: [String]) -> [String] {
        guard key != today, let i = visible.firstIndex(of: key) else { return order }
        let j = i + d
        guard j >= 1, j < visible.count else { return order }
        let other = visible[j]
        return d < 0 ? moving(key, before: other, in: order) : moving(other, before: key, in: order)
    }

    /// Перетягування на «⋯» / в кінець смуги — вкладка стає останньою.
    public static func movingToEnd(_ key: String, in order: [String]) -> [String] {
        guard key != today, order.contains(key) else { return order }
        return order.filter { $0 != key } + [key]
    }

    /// Увімкнути / вимкнути вбудовану: явний список з поточних (типових чи збережених). «Сьогодні» не вимикається.
    public static func settingHidden(_ key: String, _ off: Bool, tabs: LebaseConfig.Tabs?, current: Set<String>, order: [String]) -> LebaseConfig.Tabs {
        var t = tabs ?? LebaseConfig.Tabs(order: order)
        guard key != today, moduleId(key) == nil else { return t }
        var h = current
        if off { h.insert(key) } else { h.remove(key) }
        t.hidden = builtins.filter(h.contains)
        return t
    }

    /// Одноразова міграція зі старих UserDefaults (`tabOrder` / `hiddenTabs`, ключі вже переведені з номерів).
    /// Обидва nil — переносити нічого (типові значення). «Сьогодні» відкидається.
    public static func migrated(legacyOrder: [String]?, legacyHidden: [String]?) -> LebaseConfig.Tabs? {
        guard legacyOrder != nil || legacyHidden != nil else { return nil }
        let order = (legacyOrder ?? []).filter { builtins.contains($0) }
        return LebaseConfig.Tabs(order: order, hidden: legacyHidden.map { h in builtins.filter(h.contains) })
    }
}

/// Сервер з `claude mcp list`: «name: target - ✔ Connected».
public struct McpServer: Equatable, Sendable, Identifiable {
    /// `subscriptionOnly` — конектор claude.ai, а агент іде через API-ключ: такі сервери приходять з акаунта підписки,
    /// з ключем CLI їх не підвантажує (11.11: у всіх ходах на ключі — лише локальні MCP). `claude mcp list` при цьому
    /// й далі каже «Connected», бо питає профіль, у який увійдено.
    public enum Status: String, Sendable { case connected, needsAuth, failed, notConfigured, unknown, subscriptionOnly }
    public let name: String
    public let target: String
    public let status: Status
    public var id: String { name }
    public init(name: String, target: String = "", status: Status) { self.name = name; self.target = target; self.status = status }

    /// Ім'я для людей: «claude.ai Granola» → «Granola», «plugin:productivity:slack» → «slack».
    public var title: String { Self.title(of: name) }

    /// Те саме для імені з `SourceBinding.name`, коли сервера під рукою немає.
    public static func title(of name: String) -> String {
        if name.hasPrefix("claude.ai ") { return String(name.dropFirst(10)) }
        if name.hasPrefix("plugin:") { return name.split(separator: ":").last.map(String.init) ?? name }
        return name
    }

    /// Роль за назвою: міти / чати / пошта / календар / задачі / нотатки / код / інше.
    public var guessedRole: String {
        let t = name.lowercased()
        let map: [(String, [String])] = [
            ("meetings", ["granola", "fireflies", "otter", "fathom", "zoom"]),
            ("chats", ["telegram", "slack", "discord", "teams", "whatsapp"]),
            ("mail", ["gmail", "mail", "outlook"]),
            ("calendar", ["calendar"]),
            ("tasks", ["atlassian", "jira", "linear", "clickup", "monday", "asana", "todoist"]),
            ("notes", ["notion", "drive", "docs", "obsidian", "confluence"]),
            ("code", ["github", "gitlab"]),
        ]
        return map.first { $0.1.contains(where: t.contains) }?.0 ?? "other"
    }

    /// Конектор claude.ai (приходить з акаунта підписки, не з конфіга MCP).
    public var isClaudeAi: Bool { name.hasPrefix("claude.ai ") }

    /// Список так, як його побачить агент: з API-ключем конектори claude.ai недоступні, хоч би що казав `claude mcp list`.
    public static func asAgentSees(_ list: [McpServer], usesApiKey: Bool) -> [McpServer] {
        guard usesApiKey else { return list }
        return list.map { $0.isClaudeAi && $0.status != .notConfigured ? McpServer(name: $0.name, target: $0.target, status: .subscriptionOnly) : $0 }
    }

    /// Один рядок на сервіс: «claude.ai Slack» і «plugin:productivity:slack» — те саме джерело; лишаємо підключений.
    public static func deduped(_ list: [McpServer]) -> [McpServer] {
        var out: [McpServer] = []
        for s in list {
            let key = s.title.lowercased()
            if let i = out.firstIndex(where: { $0.title.lowercased() == key }) {
                if out[i].status != .connected && s.status == .connected { out[i] = s }
            } else { out.append(s) }
        }
        return out
    }

    /// Розбір виводу `claude mcp list`. Рядок «Checking MCP server health…» і порожні — пропускаємо.
    public static func parseList(_ text: String) -> [McpServer] {
        text.split(separator: "\n").compactMap { raw in
            let line = String(raw)
            guard let dash = line.range(of: " - ", options: .backwards), let colon = line.range(of: ": ") else { return nil }
            guard colon.lowerBound < dash.lowerBound else { return nil }
            let name = String(line[..<colon.lowerBound]).trimmed
            let target = String(line[colon.upperBound..<dash.lowerBound]).trimmed
            let st = String(line[dash.upperBound...]).lowercased()
            let status: Status = st.contains("connected") && !st.contains("failed") ? .connected
                : st.contains("authentication") ? .needsAuth
                : st.contains("not configured") ? .notConfigured
                : st.contains("failed") ? .failed : .unknown
            return name.isEmpty ? nil : McpServer(name: name, target: target, status: status)
        }
    }
}

public enum SourceRole {
    /// SF Symbol ролі джерела (ONB-05d).
    public static func icon(_ role: String) -> String {
        switch role {
        case "meetings": return "sparkles"
        case "chats": return "bubble.left.and.bubble.right"
        case "mail": return "envelope"
        case "calendar": return "calendar"
        case "tasks": return "checklist"
        case "notes": return "doc.text"
        case "code": return "chevron.left.forwardslash.chevron.right"
        default: return "circle.grid.2x2"
        }
    }

    public static let all: [(id: String, title: String)] = [
        ("meetings", "Міти"), ("chats", "Чати"), ("mail", "Пошта"), ("calendar", "Календар"),
        ("tasks", "Задачі"), ("notes", "Нотатки і документи"), ("code", "Код"), ("other", "Інше"),
    ]
    public static func title(_ id: String) -> String { all.first { $0.id == id }?.title ?? id }
}

extension String {
    public var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
