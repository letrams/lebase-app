import Foundation

/// Чернетка майстра «Налаштувати Lebase» (макет «Перший запуск: онбординг»). Нічого не створюється до «Налаштувати»
/// на кроці «План» — до того все живе тут (UserDefaults, щоб пережити закриття вікна: «Продовжимо з кроку N?»).
public struct OnboardingDraft: Codable, Equatable, Sendable {
    public enum Path: String, Codable, Sendable { case fresh, existing, chat }
    public enum Sync: String, Codable, Sendable { case mac, icloud, github }

    public var step: Int = 0
    public var path: Path = .fresh
    public var about = LebaseConfig.About()
    public var spheres: [LebaseConfig.Sphere] = []
    public var focus: String?
    public var sources: [LebaseConfig.SourceBinding] = []
    /// Де база: існуюча папка або нова (`~/lebase`, або в iCloud Drive).
    public var basePath: String = "~/lebase"
    public var baseExists = false
    public var sync: Sync = .mac
    /// Людина сама вибрала спосіб синку (ONB-06c) — типове «iCloud, якщо увімкнений» більше не підставляємо.
    public var syncChosen: Bool?
    /// Людина сама вибрала базу на кроці «База» (`touched` у `onboarding-base.md`) — вибір на «Старті» її більше не міняє.
    public var baseTouched: Bool?
    public var githubRepo: String = "lebase"
    public var times: [String] = ["09:00", "18:00"]
    public var weekdaysOnly = true
    public var nav: String = "auto"
    public var theme: String = "system"
    public var external: String = "drafts"
    public var dailyLimit: Int = 20
    /// ONB-02 (21.11): з API-ключем ліміт у доларах на день (0 — без ліміту); nil — не чіпали, лишається як в аппці.
    public var dailyLimitUSD: Double?
    /// ONB-08a: що шукати Збору (nil — під роль, `Zvodka.look(forRole:)`) і своя інструкція (рядки → .lebase/zvodka/rules.md).
    public var zvodkaLook: [String]?
    public var zvodkaInstruction: String?
    public var chatText: String = ""
    /// «Що в тебе вже є»: adapt — працювати з твоєю структурою, rebuild — перезібрати під формат (окрема гілка).
    public var existingMode: String?
    /// Наявна папка з незакоміченими змінами: людина погодилась закомітити їх «до Lebase» (лише відстежувані, `git add -u`).
    public var commitBefore: Bool?
    /// Висновок агента про наявну папку (`ExistingStudy`); nil — не вивчав.
    public var existingStudy: String?
    /// Файли, схожі на паролі: private — у приватну зону, skip — не імпортувати (у .gitignore).
    public var secretsAction: String?
    /// ONB-06a: рішення на файл — відносний шлях → private | skip | keep («Це не секрет»); немає — `secretsAction`.
    public var secretDecisions: [String: String]?
    /// ONB-06b: готова база Lebase — підхопити сфери, джерела і «Про тебе» з її `.lebase/config.json` (типово так).
    public var adoptSettings: Bool?
    /// ONB-06 «Що ще перенести»: шлях імпорту → тип (google-tasks | keep | notion | folder).
    public var importKinds: [String: String]?
    /// ONB-06g «Ще не маю — нагадати»: види імпорту (`ImportKind.rawValue`) → пункти першого тижня після збірки.
    public var importReminders: [String]?
    /// ONB-06a: своя папка поза хмарою + «Перенести в iCloud Drive…» (підтверджено) — перенести під час збірки.
    public var moveToICloud: Bool?
    /// Звідки ще імпортувати після збірки: шляхи до експорту (Google Takeout, Notion export).
    public var imports: [String]?
    /// Модулі-шаблони, які створити після збірки (крок «План» → «Модулі, які створю»), id з `ModuleTemplates`.
    public var modules: [String]?
    /// ONB-08 «+ Попросити свій»: модулі, описані словами («трекер звичок з серіями») — агент пише їх після збірки.
    public var askedModules: [String]?
    /// ONB-05d: джерела, які розклав по сферах агент (мітка «агент»); зміна руками прибирає назву.
    public var agentRouted: [String]?
    /// Модулі з коробки (MOD-30–32), id з `BuiltinModules`; nil — типові за календарем (`BuiltinModules.defaults`).
    public var builtinModules: [String]?
    /// Сервіси з кроку «Джерела», які підключаються через MCP (Telegram, GitHub): після збірки агент знаходить сервер
    /// і підключає після «так».
    public var connectLater: [String]?
    /// «Команди в терміналі» на кроці «Агент»: true — агент запускає команди (`AgentAccess.all`), false — лише правки
    /// файлів бази; nil — як є в налаштуваннях.
    public var terminal: Bool?
    /// Крок «Допоможи розробці» (скорочення 30.11): true — «Так, ділитися цифрами», false — «Ні, дякую», nil — ще не вибрано
    /// (заздалегідь нічого не вибрано, «Далі» — після вибору). Застосовується збіркою в UserDefaults `analytics`.
    public var shareStats: Bool?

    public init() {}

    /// Чи є крок «Допоможи розробці»: лише коли збірка має куди надсилати цифри (`DevSender.configured`); ставить аппка.
    nonisolated(unsafe) public static var statsStep = false

    /// Назви кроків за номером екрана (`step`); 8 — «Допоможи розробці», стоїть перед «Планом» (див. `order`).
    public static let stepTitles = ["Старт", "Агент", "Про тебе", "Сфери", "Джерела", "База", "Ритм і вигляд", "План", "Допоможи розробці"]

    /// Папка iCloud Drive для бази.
    public static var icloudBase: String { "~/Library/Mobile Documents/com~apple~CloudDocs/lebase" }

    public var expandedBasePath: String { (basePath as NSString).expandingTildeInPath }

    /// Короткі назви кроків для «Далі: база, ритм, план» (ONB-13).
    public static let stepShort = ["старт", "агент", "про тебе", "сфери", "джерела", "база", "ритм", "план", "розробнику"]

    /// Номер останнього екрана — «План».
    public static let planStep = 7
    /// Номер екрана «Допоможи розробці».
    public static let statsStepIndex = 8
    /// Назва кроку за номером; невідомий номер — «План».
    public static func title(_ step: Int) -> String { stepTitles.indices.contains(step) ? stepTitles[step] : stepTitles[planStep] }

    /// Порядок кроків (`step` — номер екрана, не позиція): «У мене вже є» — «База» одразу після «Агента» (ONB-06a),
    /// бо з папки агент бере сфери, людей і проєкти.
    /// «Допоможи розробці» (8) — перед «Планом», лише з `statsStep`.
    public var order: [Int] { Self.order(path: path, stats: Self.statsStep) }
    public static func order(path: Path, stats: Bool) -> [Int] {
        (path == .existing ? [0, 1, 5, 2, 3, 4, 6] : Array(0...6)) + (stats ? [statsStepIndex] : []) + [planStep]
    }
    /// Позиція поточного кроку в `order`; невідомий номер (немає кроку «Допоможи розробці») — «План».
    public var position: Int { order.firstIndex(of: max(step, 0)) ?? order.count - 1 }
    public func isDone(_ s: Int) -> Bool { (order.firstIndex(of: s) ?? s) < position }
    public mutating func goNext() { step = order[min(position + 1, order.count - 1)] }
    public mutating func goBack() { step = order[max(position - 1, 0)] }

    /// Для показу: «~/Library/Mobile Documents/com~apple~CloudDocs/lebase» → «iCloud Drive/lebase».
    public static func shortPath(_ path: String) -> String {
        path.replacingOccurrences(of: "~/Library/Mobile Documents/com~apple~CloudDocs", with: "iCloud Drive")
            .replacingOccurrences(of: NSHomeDirectory() + "/Library/Mobile Documents/com~apple~CloudDocs", with: "iCloud Drive")
    }

    /// Папка вже є і в ній щось, крім прихованих файлів («~/lebase» не порожня → «Використати як є» / «~/lebase-2»).
    public static func folderHasNotes(_ path: String) -> Bool {
        let p = (path as NSString).expandingTildeInPath
        return ((try? FileManager.default.contentsOfDirectory(atPath: p)) ?? []).contains { !$0.hasPrefix(".") }
    }

    /// «~/lebase» → «~/lebase-2» (перша вільна).
    /// Папка під захистом macOS (TCC): у ній чи під нею база → система спитає дозвіл. Назва як у Finder або nil.
    public static func protectedFolder(_ path: String, home: String = NSHomeDirectory()) -> String? {
        let p = ((path as NSString).expandingTildeInPath as NSString).standardizingPath
        for (dir, name) in [("Documents", "Документи"), ("Desktop", "Робочий стіл"), ("Downloads", "Завантаження")] {
            let d = home + "/" + dir
            if p == d || p.hasPrefix(d + "/") { return name }
        }
        return nil
    }

    public static func freeSibling(_ path: String) -> String {
        var n = 2
        while FileManager.default.fileExists(atPath: (("\(path)-\(n)") as NSString).expandingTildeInPath) { n += 1 }
        return "\(path)-\(n)"
    }

    /// Чому папку не можна взяти під базу: корінь диска чи `~`, системна, без права запису, всередині чужого git-репо.
    public static func folderProblem(_ path: String, home: String = NSHomeDirectory()) -> String? {
        let p = ((path as NSString).expandingTildeInPath as NSString).standardizingPath
        if p == "/" || p == home { return "Це корінь — вибери окрему папку для бази" }
        if ["/System", "/Library", "/Applications", "/usr", "/bin", "/private", "/Volumes"].contains(where: { p == $0 || p.hasPrefix($0 + "/") && $0 != "/Volumes" })
            || p.hasPrefix(home + "/Library/") && !p.contains("/Library/Mobile Documents/") && !p.contains("/Library/CloudStorage/") {
            return "Системна папка — вибери папку в Документах чи iCloud Drive"
        }
        let fm = FileManager.default
        if fm.fileExists(atPath: p), !fm.isWritableFile(atPath: p) { return "Немає права запису в цю папку" }
        var up = (p as NSString).deletingLastPathComponent
        while up.count > 1, up != home {
            if fm.fileExists(atPath: up + "/.git") { return "Папка всередині іншого git-репозиторію (\((up as NSString).lastPathComponent)) — вибери окрему, щоб історії не змішались" }
            up = (up as NSString).deletingLastPathComponent
        }
        return nil
    }

    /// Рішення про файл, схожий на пароль: на файл, інакше загальне, інакше «у приватну зону».
    public func secretAction(_ path: String) -> String { secretDecisions?[path] ?? secretsAction ?? "private" }

    /// «Лишилось ~N хвилин» (ONB-13): увесь майстер ~5 хв на 8 кроків, від поточного включно.
    public var minutesLeft: Int { let n = Double(order.count); return max(1, Int(((n - Double(position)) * 5 / n).rounded(.up))) }

    /// Рядки повернення (ONB-13): зроблені кроки й поточний — назва і що вибрано; «Старт» не показується.
    /// `agent` — підсумок кроку «Агент» з аппки (мій Claude / API-ключ, дії назовні).
    public func resumeLines(agent: String?) -> [(step: Int, title: String, value: String)] {
        func value(_ i: Int) -> String {
            switch i {
            case 1: return agent ?? "не підключено"
            case 2:
                var p: [String] = []
                if let r = about.role?.trimmingCharacters(in: .whitespaces), !r.isEmpty { p.append(r.lowercased()) }
                p.append(about.languageTitle.lowercased())
                p.append(about.formal == true ? "на ви" : "на ти")
                return p.joined(separator: ", ")
            case 3:
                let t = spheres.filter { !$0.isArchived }.map { $0.code == focus ? "\($0.title) (фокус)" : $0.title }
                return t.isEmpty ? "ще не вибрано" : t.joined(separator: ", ")
            case 4:
                let on = sources.filter(\.enabled).map(\.name) + (connectLater ?? [])
                return on.isEmpty ? "ще нічого" : on.joined(separator: ", ")
            case 5: return basePath + (baseExists ? " · наявна" : " · нова")
            case 6: return times.isEmpty ? "збір вручну" : times.joined(separator: ", ") + (weekdaysOnly ? " · Пн–Пт" : " · щодня")
            case Self.statsStepIndex: return shareStats == true ? "цифри раз на тиждень" : shareStats == false ? "не ділюсь" : "ще не вибрано"
            default: return ""
            }
        }
        let pos = position
        guard pos >= 1 else { return [] }
        return order[1...pos].filter { $0 != Self.planStep }.map { (step: $0, title: Self.stepTitles[$0], value: value($0)) }
    }

    /// «Далі: база, ритм, план» — кроки після поточного.
    public var nextStepsSummary: String? {
        let pos = position
        guard pos < order.count - 1 else { return nil }
        return order[(pos + 1)...].map { Self.stepShort[$0] }.joined(separator: ", ")
    }

    /// Форма «Нова сфера» (ONB-04a) у майстрі: сфера в чернетку (код — вільний серед `taken` і сфер чернетки),
    /// вибрані джерела чернетки прив'язуються до неї, «зробити фокусом» або перша сфера — фокус. Повертає код.
    @discardableResult
    public mutating func addSphere(title: String, kind: String?, color: String, about: String?, sources picked: [String],
                                   focus makeFocus: Bool, taken: Set<String> = [], routes: [String: [String]] = [:]) -> String? {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        let code = LebaseConfig.Sphere.newCode(title: t, taken: taken.union(spheres.map(\.code)))
        guard !code.isEmpty else { return nil }
        let a = about?.trimmingCharacters(in: .whitespacesAndNewlines)
        spheres.append(.init(code: code, title: t, kind: kind, color: color, about: a?.isEmpty == false ? a : nil))
        for i in sources.indices where picked.contains(sources[i].name) && !sources[i].spheres.contains(code) {
            sources[i].spheres.append(code)
        }
        for i in sources.indices where picked.contains(sources[i].name) {
            if let m = routes[sources[i].name] { sources[i].addRoutes(m, sphere: code) }
        }
        if makeFocus || focus == nil { focus = code }
        return code
    }
}

/// Нова база з шаблону (макет «База — з нуля»): ті самі формати, що читає аппка.
public enum BaseTemplate {
    /// Відносний шлях → вміст. Порожні папки — через README.md (git порожні не тримає).
    public static func files(spheres: [LebaseConfig.Sphere], about: LebaseConfig.About, now: Date = Date()) -> [String: String] {
        let active = spheres.filter { !$0.isArchived }
        var tasks = "# Задачі\n\nМої відкриті. Джерело в дужках.\n\n"
        for s in active { tasks += "## \(s.code == ProjectCode.fromTitle(s.title).code ? s.title : s.code)\n\n" }
        tasks += "## AI агенту\n\nЗадачі, які я віддаю агенту.\n\n## Закрито\n\n"
        var index = "# Index\n\nТочка входу. Тримати коротким: що зараз у фокусі і де що лежить.\n\n## Зараз у фокусі\n\n"
        index += active.prefix(3).map { "- \($0.title): <!-- уточнити: що зараз головне -->\n" }.joined()
        index += "\n## Сфери\n\n| Код | Що |\n|---|---|\n"
        index += active.map { "| `\($0.code)` | \($0.title)\($0.about.map { " — \($0)" } ?? "") |\n" }.joined()
        var claude = """
        # Правила бази

        Це особиста база знань у Markdown. Аппка Lebase читає й пише ці файли; агент (Claude Code) працює тут же.

        - `tasks.md` — секції `## <Сфера>`, рядок задачі: `- [ ] <текст> (дд.мм, <джерело>)`; коментар — ` — коментар дд.мм: …`;
          звіт агента — ` — AI дд.мм: …`. Закрите — у `## Закрито` як `- [x] YYYY-MM-DD — <рядок як був>`.
        - `index.md` — лише блок «## Зараз у фокусі» (3–5 рядків).
        - `inbox/` — сире з ⌥Space; розбирається в аппці або збором.
        - `meetings/YYYY-MM-DD-<сфера>-<slug>.md` — frontmatter date / project / people / source; «Суть», «Рішення», «Action items».
        - `people/<ім'я>.md`, `projects/<код>/README.md` — люди і стан сфер.
        - Імена файлів — латиницею, kebab-case. Мова — українська.
        - `me/med/` — приватне: не читати, не цитувати, не віддавати назовні.

        """
        if let p = about.systemPrompt { claude += "\n## Про мене\n\n\(p)\n" }
        var out: [String: String] = [
            "tasks.md": tasks,
            "index.md": index,
            "CLAUDE.md": claude,
            "README.md": "# lebase\n\nМоя база знань. Див. CLAUDE.md.\n",
            "inbox/README.md": "# inbox\n\nСире. Розбирати до нуля.\n",
            "meetings/README.md": "# Міти\n",
            "people/README.md": "# Люди\n",
            "journal/README.md": "# Журнал\n",
            "me/README.md": "# me\n\nОсобисте.\n",
            ".gitignore": ".lebase/runs/\n.lebase/queue.json\n.lebase/stats.json\n.lebase/local.json\n.lebase/calendar-mac.json\nme/med/\nprojects/*/jira-dump.json\n.DS_Store\n",
        ]
        for s in active {
            out["projects/\(s.code)/README.md"] = "# \(s.title)\n\n\(s.about ?? "")\n\n## Стан\n\n## Нотатки\n"
        }
        return out
    }
}

/// Пропозиція агента з опису людини (крок «Сфери» і «Розкажу словами»): JSON у відповіді `claude -p`.
public struct AgentSetupSuggestion: Codable, Equatable, Sendable {
    public struct SphereSuggestion: Codable, Equatable, Sendable {
        public var title: String
        public var kind: String?
        public var about: String?
    }
    public var role: String?
    public var spheres: [SphereSuggestion]
    public var focus: String?
    public var times: [String]?

    /// Промпт для `claude -p`: відповісти лише JSON.
    public static func prompt(description: String, role: String?) -> String {
        """
        Ти допомагаєш налаштувати аппку Lebase (база знань у Markdown + агент). Людина описала себе:
        «\(description)»\(role.map { " Роль: \($0)." } ?? "")

        Виділи 2–6 сфер життя й роботи (сфера = секція задач і папка: «Робота», «Фриланс», «Блог», «Особисте»…),
        для кожної — kind (work | client | pet | study | personal) і about (2–4 слова). focus — назва головної робочої сфери.
        Якщо з опису видно ритм збору — times у форматі HH:MM, інакше null. role — коротко, якщо не дана.
        Відповідай ЛИШЕ JSON без пояснень і без ```:
        {"role": "…", "spheres": [{"title": "…", "kind": "work", "about": "…"}], "focus": "…", "times": ["09:00", "18:00"]}
        """
    }

    /// Дістати JSON з відповіді (агент інколи обгортає ```json … ``` або додає речення).
    public static func parse(_ text: String) -> AgentSetupSuggestion? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { return nil }
        let json = String(text[start...end])
        guard let s = try? JSONDecoder().decode(AgentSetupSuggestion.self, from: Data(json.utf8)), !s.spheres.isEmpty else { return nil }
        return s
    }

    /// Сфери з кодами (латиницею) і кольорами палітри.
    public func makeSpheres() -> [LebaseConfig.Sphere] {
        var used = Set<String>()
        return spheres.enumerated().compactMap { i, s in
            let code = Slug.make(s.title, maxLength: 24)
            guard !code.isEmpty, used.insert(code).inserted else { return nil }
            return LebaseConfig.Sphere(code: code, title: s.title, kind: s.kind, color: LebaseConfig.palette[i % LebaseConfig.palette.count], about: s.about)
        }
    }
}


/// «Налаштування розмовою» (макет OnbChat): агент веде розмову, кожна відповідь — текст, 0–2 питання з варіантами
/// (`?? Питання || варіант || варіант`) і блок ```setup {json}``` з усім, що вже зрозумів; аппка заповнює чернетку.
public enum OnboardingChat {
    /// ONB-12 скріпка: вкладення йде агенту в тексті повідомлення після маркера; у розмові видно лише назву.
    public static let attachmentMarker = "\n\n[вкладення «"
    public static let attachmentLimit = 8000

    /// Повідомлення з вкладенням: текст + «[вкладення «назва»]» + початок файлу (до `attachmentLimit` символів).
    public static func withAttachment(_ text: String, name: String, content: String) -> String {
        let body = content.count > attachmentLimit ? String(content.prefix(attachmentLimit)) + "\n…(обрізано)" : content
        return text + attachmentMarker + name + "»]\n" + body
    }

    /// Що показати в розмові: текст без вмісту вкладення і назва вкладення (якщо є).
    public static func display(_ text: String) -> (text: String, attachment: String?) {
        guard let r = text.range(of: attachmentMarker) else { return (text, nil) }
        let rest = text[r.upperBound...]
        let name = rest.range(of: "»]").map { String(rest[..<$0.lowerBound]) }
        return (String(text[..<r.lowerBound]), name)
    }

    public struct Turn: Codable, Equatable, Sendable {
        public var mine: Bool
        public var text: String
        public init(mine: Bool, text: String) { self.mine = mine; self.text = text }
    }

    public struct Setup: Codable, Equatable, Sendable {
        public var role: String?
        public var spheres: [AgentSetupSuggestion.SphereSuggestion]?
        public var focus: String?
        public var sources: [String]?
        /// Що вже є: «Obsidian», «Notion», «Google Keep»…
        public var existing: String?
        public var times: [String]?
    }

    public struct Reply: Equatable, Sendable {
        public var body: String
        public var questions: [ModuleChat.Question]
        public var setup: Setup?
    }

    public static let greeting = "Привіт! Розкажи, чим займаєшся і що зараз ведеш — у будь-якому порядку. Я заповню налаштування сам, ти перевіриш у кінці."

    public static func prompt(history: [Turn]) -> String {
        let log = history.map { ($0.mine ? "Людина: " : "Ти: ") + $0.text }.joined(separator: "\n")
        return """
        Ти налаштовуєш з людиною аппку Lebase (база знань у Markdown + агент Claude Code). Розмова досі:
        \(log)

        Відповідай українською, коротко (1–3 речення): що зрозумів і чого бракує. Потім 0–2 питання, кожне окремим рядком:
        ?? Питання || варіант || варіант
        (варіанти — 1–4 слова; питай про те, чого бракує: сфери, де задачі й міти, що вже є з нотаток, коли збирати порядок денний).
        Закінчи блоком з усім, що вже відомо (невідоме — null):
        ```setup
        {"role": "Тімлід", "spheres": [{"title": "Робота", "kind": "work|client|pet|study|personal", "about": "2–4 слова"}],
         "focus": "<назва головної сфери>", "sources": ["Jira", "Granola", "Slack"], "existing": "Obsidian", "times": ["09:00", "18:00"]}
        ```
        """
    }

    public static func parse(_ text: String) -> Reply {
        var rest = text
        var setup: Setup?
        if let r = text.range(of: "```setup"), let e = text.range(of: "```", range: r.upperBound..<text.endIndex) {
            setup = try? JSONDecoder().decode(Setup.self, from: Data(text[r.upperBound..<e.lowerBound].utf8))
            rest = String(text[..<r.lowerBound]) + String(text[e.upperBound...])
        }
        let m = ModuleChat.parse(rest)
        return Reply(body: m.body, questions: m.questions, setup: setup)
    }

    /// Перенести зрозуміле в чернетку: роль, сфери (нові — перед ручними), фокус, ритм. Своє людина не втрачає.
    public static func apply(_ s: Setup, to d: inout OnboardingDraft, palette: [String] = LebaseConfig.palette) {
        if let r = s.role, !r.isEmpty, d.about.role?.isEmpty ?? true { d.about.role = r }
        if let sp = s.spheres, !sp.isEmpty {
            let made = AgentSetupSuggestion(role: nil, spheres: sp, focus: nil, times: nil).makeSpheres()
            d.spheres = made + d.spheres.filter { old in !made.contains { $0.code == old.code } }
        }
        if let f = s.focus { d.focus = d.spheres.first { $0.title == f }?.code ?? d.focus ?? d.spheres.first?.code }
        if let t = s.times, !t.isEmpty { d.times = t }
        if let e = s.existing, !e.isEmpty, d.path == .chat { d.existingMode = d.existingMode ?? "adapt" }
    }
}

/// «Що в тебе вже є» (ONB-06a / ONB-06b): швидкий розбір папки без агента — тип, скільки нотаток, відкритих задач (окремо
/// від чекбоксів у мітах, шаблонах і архіві), мітів, людей, проєктів за папками; файли, схожі на паролі (агенту не
/// показуються); для готової бази Lebase — що знайшлось у `.lebase/config.json`; remote і хмара — для «Копія і синхронізація».
/// Крок «База» (`onboarding-base.md`, «Аналіз і секрети» 3, 21.11): агент глибше вивчає наявну папку — лише читання,
/// з бюджетом, без файлів-секретів; висновок рядками в картці і в промпт збірки (агенту там не треба вивчати заново).
public enum ExistingStudy {
    public static let budgetUSD = 0.5

    public static func prompt(kind: String) -> String {
        """
        Це мої нотатки (\(kind)). Нічого не змінюй — лише прочитай і коротко опиши структуру для аппки Lebase.
        Відповідь — до 6 рядків, кожен з мітки, без вступу і без Markdown:
        Задачі: де відкриті задачі; окремо — скільки чекбоксів у мітах і архіві
        Міти: де нотатки зустрічей і в якому вигляді
        Люди: де нотатки про людей
        Проєкти: які проєкти чи сфери видно — і за папками, і за тегами
        Дати: формат дат у файлах
        Порада: одне речення — як працювати з цією структурою, нічого не переносячи
        Якщо файлів дуже багато — дивись вибірково і допиши в кінці «(вибірково)».
        """
    }

    /// Заборони читання файлів, які людина не позначила «Це не секрет» (`Read(//<абсолютний шлях>)`).
    public static func denyRules(secrets: [String], root: String, action: (String) -> String) -> [String] {
        secrets.filter { action($0) != "keep" }.map { "Read(/" + (root as NSString).appendingPathComponent($0) + ")" }
    }

    /// Висновок: лише рядки з мітками (або весь текст, якщо міток немає), до 900 символів.
    public static func parse(_ out: String) -> String? {
        let lines = out.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let tagged = lines.filter { l in ["Задачі:", "Міти:", "Люди:", "Проєкти:", "Дати:", "Порада:", "(вибірково)"].contains { l.hasPrefix($0) } }
        let text = (tagged.isEmpty ? lines : tagged).joined(separator: "\n")
        return text.isEmpty ? nil : String(text.prefix(900))
    }

    /// Для промпту збірки: «Що вже зʼясовано…».
    public static func note(_ s: String?) -> String {
        guard let s, !s.isEmpty else { return "" }
        return "\n\nЩо вже зʼясовано на кроці «База» (не вивчай заново, лише перевір):\n" + s
    }
}

public struct ExistingNotes: Equatable, Sendable {
    /// «lebase», «Obsidian», «Logseq», «Markdown» — визначає аппка за маркерами, не агент.
    public var kind: String
    public var notes = 0
    /// Відкриті задачі: `- [ ]` поза мітами, шаблонами й архівом (у базі Lebase — лише в `tasks.md`).
    public var tasks = 0
    /// Усі `- [ ]` разом із мітами, шаблонами й архівом.
    public var checkboxes = 0
    public var meetings = 0
    public var people = 0
    public var projects = 0
    /// Відносні шляхи.
    public var secrets: [String] = []
    /// Готова база Lebase: що знайшлось у налаштуваннях.
    public var settings: Settings?
    /// `git remote get-url origin`, якщо є.
    public var remote: String?
    /// Відстежувані файли зі змінами без коміту (`git status --porcelain`, без «??») — пропозиція коміту «до Lebase».
    public var dirty = 0
    /// Папка вже в хмарі: «iCloud» / «Dropbox» / «Google Drive».
    public var cloud: String?
    /// Розбір обірвано на `limit` файлах — «проаналізовано частково».
    public var partial = false

    public struct Settings: Equatable, Sendable {
        public var spheres = 0
        public var sources = 0
        public var modules = 0
        public var rules = false
        public init(spheres: Int = 0, sources: Int = 0, modules: Int = 0, rules: Bool = false) {
            self.spheres = spheres; self.sources = sources; self.modules = modules; self.rules = rules
        }
    }

    public var isLebase: Bool { kind == "lebase" }
    /// Бейдж у картці: «база Lebase», «Obsidian», «Logseq», «Markdown».
    public var kindTitle: String { isLebase ? "база Lebase" : kind }

    /// «412 нотаток · 38 відкритих задач (усього 214) · 12 мітів · 6 людей · 3 проєкти за папками».
    public var summary: String {
        var p = [AboutContext.plural(notes, "нотатка", "нотатки", "нотаток")]
        p.append(AboutContext.plural(tasks, "відкрита задача", "відкриті задачі", "відкритих задач") + (checkboxes > tasks ? " (усього \(checkboxes))" : ""))
        if meetings > 0 { p.append(AboutContext.plural(meetings, "міт", "міти", "мітів")) }
        if people > 0 { p.append(AboutContext.plural(people, "людина", "людини", "людей")) }
        if projects > 0 { p.append(AboutContext.plural(projects, "проєкт", "проєкти", "проєктів") + " за папками") }
        return p.joined(separator: " · ") + (partial ? " · проаналізовано частково" : "")
    }

    /// «3 сфери · 4 джерела · 2 модулі».
    public var settingsSummary: String? {
        guard let s = settings else { return nil }
        return [AboutContext.plural(s.spheres, "сфера", "сфери", "сфер"), AboutContext.plural(s.sources, "джерело", "джерела", "джерел"),
                AboutContext.plural(s.modules, "модуль", "модулі", "модулів")].joined(separator: " · ")
    }

    static let secretNames = ["password", "passwd", "pass", "secret", "token", "creds", "credential", "api-key", "apikey", "api_key", "keys", "wifi", ".env", "servers", "парол", "ключ", "доступ"]
    static let secretContent = try! NSRegularExpression(pattern: #"(?i)(password|пароль|api[_-]?key|secret|token)\s*[:=]\s*\S{6,}|-----BEGIN [A-Z ]*PRIVATE KEY-----|\b(sk-|ghp_|gho_|ghs_|github_pat_|xox[bpa]-|glpat-)[A-Za-z0-9_-]{16,}|\bAKIA[0-9A-Z]{16}\b"#)
    /// Кандидати для перевірки ентропією: довгі рядки без пробілів з символів ключів.
    static let tokenCandidate = try! NSRegularExpression(pattern: #"[A-Za-z0-9+/_=-]{32,200}"#)

    /// `onboarding-base.md` «Аналіз і секрети» 1 (21.11): випадковий рядок, схожий на ключ, без слова «password» поруч.
    /// Від 32 символів, є цифри, великі й малі літери, ентропія Шеннона ≥ 4,2 біта на символ; хеш (лише hex), base64
    /// зображень (data:) і шляхи / адреси — ні.
    public static func highEntropy(_ text: String) -> Bool {
        let ns = text as NSString
        for m in tokenCandidate.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let s = ns.substring(with: m.range)
            let start = max(0, m.range.location - 12)
            let before = ns.substring(with: NSRange(location: start, length: m.range.location - start)).lowercased()
            if before.contains("data:") || before.contains("http") || before.contains("/") { continue }
            if s.allSatisfy({ $0.isHexDigit }) { continue }
            guard s.contains(where: \.isNumber), s.contains(where: \.isUppercase), s.contains(where: \.isLowercase) else { continue }
            if entropy(s) >= 4.2 { return true }
        }
        return false
    }

    static func entropy(_ s: String) -> Double {
        var counts: [Character: Int] = [:]
        for c in s { counts[c, default: 0] += 1 }
        let n = Double(s.count)
        return counts.values.reduce(0) { acc, k in let p = Double(k) / n; return acc - p * log2(p) }
    }
    static let meetingDirs: Set<String> = ["meetings", "міти", "зустрічі", "calls"]
    static let skipTaskDirs: Set<String> = ["archive", "архів", "_archive", "templates", "шаблони", "_templates", "template"]

    /// Тип за маркерами: `.lebase/config.json` (або `tasks.md` + `meetings/`) → lebase; `.obsidian/` → Obsidian;
    /// `logseq/` → Logseq; інакше Markdown.
    public static func kind(of root: URL) -> String {
        let fm = FileManager.default
        func has(_ p: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(p).path) }
        if has(".lebase/config.json") || (has("tasks.md") && has("meetings")) { return "lebase" }
        if has(".obsidian") { return "Obsidian" }
        if has("logseq") { return "Logseq" }
        return "Markdown"
    }

    /// Хмара за шляхом: iCloud Drive, Dropbox, Google Drive.
    public static func cloud(of root: URL) -> String? {
        let p = root.resolvingSymlinksInPath().path
        if p.contains("/Library/Mobile Documents/") { return "iCloud" }
        if p.contains("/Library/CloudStorage/Dropbox") || p.contains("/Dropbox/") { return "Dropbox" }
        if p.contains("/Library/CloudStorage/GoogleDrive") { return "Google Drive" }
        return nil
    }

    /// Основні файли бази в корені — ніколи не «схожі на паролі», хоч би що в них було (токени в задачах, хеші).
    public static let coreFiles: Set<String> = ["tasks.md", "index.md", "CLAUDE.md", "README.md"]

    public static func analyze(_ root: URL, limit: Int = 5000) -> ExistingNotes {
        let fm = FileManager.default
        var out = ExistingNotes(kind: kind(of: root))
        out.cloud = cloud(of: root)
        if out.isLebase, let d = try? Data(contentsOf: root.appendingPathComponent(".lebase/config.json")),
           let c = try? JSONDecoder().decode(LebaseConfig.self, from: d) {
            let rules = fm.fileExists(atPath: root.appendingPathComponent(".lebase/zvodka/rules.md").path)
            out.settings = Settings(spheres: c.spheres.filter { !$0.isArchived }.count, sources: c.sources.count, modules: c.modules.count, rules: rules)
        } else if out.isLebase {
            out.settings = Settings()
        }
        // Приховані теки (.git, .obsidian) — повз; приховані файли — лише як можливі секрети (.env), не як нотатки.
        guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { return out }
        var peopleDirs = 0, projectDirs = Set<String>()
        let base = root.resolvingSymlinksInPath().path
        for case let u as URL in en {
            if out.notes >= limit { out.partial = true; break }
            let rel = u.resolvingSymlinksInPath().path.replacingOccurrences(of: base + "/", with: "")
            let parts = rel.split(separator: "/").map { $0.lowercased() }
            let hidden = u.lastPathComponent.hasPrefix(".")
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                if hidden { en.skipDescendants(); continue }
                if parts.count == 2, ["projects", "проєкти", "проекти"].contains(parts[0]) { projectDirs.insert(parts[1]) }
                continue
            }
            let name = u.lastPathComponent.lowercased()
            let isPrivate = parts.starts(with: ["me", "med"])
            let byName = secretNames.contains { name.contains($0) }
            if hidden, !byName { continue }
            guard u.pathExtension.lowercased() == "md" || (byName && !isPrivate) else { continue }
            if u.pathExtension.lowercased() != "md" { if !out.isLebase { out.secrets.append(rel) }; continue }   // .env, keys.txt — за назвою
            out.notes += 1
            let stem = u.deletingPathExtension().lastPathComponent.lowercased()
            if parts.contains(where: { ["people", "люди", "persons", "contacts"].contains($0) }) { peopleDirs += 1 }
            let inMeetings = parts.contains(where: { meetingDirs.contains($0) }) || stem.contains("meeting") || stem.contains("міт")
            if inMeetings { out.meetings += 1 }
            guard let text = try? String(contentsOf: u, encoding: .utf8) else { continue }
            let open = text.components(separatedBy: "\n").filter { $0.trimmingCharacters(in: .whitespaces).hasPrefix("- [ ]") }.count
            out.checkboxes += open
            let skipped = inMeetings || parts.dropLast().contains(where: { skipTaskDirs.contains($0) })
            if out.isLebase ? rel == "tasks.md" : !skipped { out.tasks += open }
            let byContent = secretContent.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil || highEntropy(text)
            // 23.11: готова база Lebase — нічого не переносимо (своя приватна зона і заборони агенту вже є; онбординг
            // переніс tasks.md у me/med, а коміт налаштувань записав це як видалення); основні файли бази — ніколи.
            if byName || byContent, !isPrivate, !out.isLebase, !coreFiles.contains(rel) { out.secrets.append(rel) }
        }
        out.people = peopleDirs
        out.projects = projectDirs.count
        return out
    }
}

/// Крок «Про тебе» → «Заповнити з того, що знає агент» (макети OnbAboutAsk / OnbAboutAnim / OnbAboutFilled):
/// аппка сама збирає на цьому Mac, що Claude Code вже знає про людину — CLAUDE.md профілів, нотатки пам'яті,
/// запити з history.jsonl за місяць, README бази, — і віддає агенту; агент складає ролі, опис і мову.
public struct AboutContext: Equatable, Sendable {
    public struct Source: Equatable, Sendable, Identifiable {
        public var title: String
        /// Що звідти береться — для стану «агент читає…».
        public var detail: String
        public var id: String { title }
    }
    public var claudeMd: [String] = []
    public var memories: [String] = []
    public var prompts: [String] = []
    public var projects: [String] = []
    public var readme: String?
    public var sources: [Source] = []
    /// Розмов (сесій) за 30 днів.
    public var conversations = 0
    public var isEmpty: Bool { claudeMd.isEmpty && memories.isEmpty && prompts.isEmpty && readme == nil }

    /// «знайшов про тебе: CLAUDE.md і 23 розмови».
    public var summary: String? {
        var parts: [String] = []
        if !claudeMd.isEmpty { parts.append("CLAUDE.md") }
        if !memories.isEmpty { parts.append("пам'ять Claude") }
        if conversations > 0 { parts.append(Self.plural(conversations, "розмова", "розмови", "розмов")) }
        if readme != nil { parts.append("README бази") }
        guard !parts.isEmpty else { return nil }
        return parts.count == 1 ? parts[0] : parts.dropLast().joined(separator: ", ") + " і " + parts.last!
    }

    public static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let m10 = n % 10, m100 = n % 100
        let w = m10 == 1 && m100 != 11 ? one : (2...4).contains(m10) && !(12...14).contains(m100) ? few : many
        return "\(n) \(w)"
    }

    /// `dirs` — профілі Claude Code (~/.claude, CLAUDE_CONFIG_DIR, профілі сфер); `readme` — README наявної бази.
    public static func gather(dirs: [URL], readme: URL? = nil, now: Date = Date()) -> AboutContext {
        let fm = FileManager.default
        var c = AboutContext()
        let home = NSHomeDirectory()
        let short = { (u: URL) in u.path.replacingOccurrences(of: home, with: "~") }
        var seen = Set<String>()
        var sessions = Set<String>()
        var prompts: [(Double, String)] = []
        var projects: [String: Int] = [:]
        let since = (now.timeIntervalSince1970 - 30 * 86400) * 1000
        var mdPaths: [String] = []
        for dir in dirs where seen.insert(dir.standardizedFileURL.path).inserted {
            let md = dir.appendingPathComponent("CLAUDE.md")
            if let t = try? String(contentsOf: md, encoding: .utf8), !t.trimmed.isEmpty {
                c.claudeMd.append(String(t.prefix(6000))); mdPaths.append(short(md))
            }
            let projectsDir = dir.appendingPathComponent("projects")
            for p in (try? fm.contentsOfDirectory(atPath: projectsDir.path)) ?? [] {
                let mem = projectsDir.appendingPathComponent(p).appendingPathComponent("memory")
                for f in ((try? fm.contentsOfDirectory(atPath: mem.path)) ?? []).sorted() where f.hasSuffix(".md") && f != "MEMORY.md" && c.memories.count < 40 {
                    if let t = try? String(contentsOf: mem.appendingPathComponent(f), encoding: .utf8) { c.memories.append(String(t.prefix(600))) }
                }
            }
            guard let h = try? String(contentsOf: dir.appendingPathComponent("history.jsonl"), encoding: .utf8) else { continue }
            for line in h.split(separator: "\n").suffix(3000) {
                guard let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                      let ts = o["timestamp"] as? Double, ts >= since else { continue }
                if let sid = o["sessionId"] as? String { sessions.insert(sid) }
                if let pr = o["project"] as? String, pr != home { projects[URL(fileURLWithPath: pr).lastPathComponent, default: 0] += 1 }
                if let d = (o["display"] as? String)?.trimmed, d.count >= 15, !d.hasPrefix("/"), !d.hasPrefix("!") {
                    prompts.append((ts, String(d.prefix(160)).replacingOccurrences(of: "\n", with: " ")))
                }
            }
        }
        c.conversations = sessions.count
        c.prompts = prompts.sorted { $0.0 > $1.0 }.prefix(80).map(\.1)
        c.projects = projects.sorted { $0.value > $1.value }.prefix(12).map(\.key)
        if let readme, let t = try? String(contentsOf: readme, encoding: .utf8), !t.trimmed.isEmpty { c.readme = String(t.prefix(4000)) }
        if !mdPaths.isEmpty { c.sources.append(.init(title: mdPaths.joined(separator: ", "), detail: "роль, стек, команда")) }
        if !c.memories.isEmpty { c.sources.append(.init(title: "пам'ять Claude Code", detail: "що він запам'ятав про тебе")) }
        if c.conversations > 0 {
            c.sources.append(.init(title: "\(plural(c.conversations, "розмова", "розмови", "розмов")) з Claude Code за місяць", detail: "теми й проєкти"))
        }
        if c.readme != nil { c.sources.append(.init(title: "README бази", detail: "сфери")) }
        return c
    }
}

public struct AboutSuggestion: Codable, Equatable, Sendable {
    public var roles: [String]?
    public var text: String?
    /// uk | en | null
    public var language: String?
    /// true — людина пише формально, агенту звертатись «на ви»; null — невідомо (лишаємо, як вибрано).
    public var formal: Bool?
    /// Звідки агент узяв (назви з `AboutContext.sources`) — рядок «Звідки» під полем.
    public var sources: [String]?

    public init(roles: [String]? = nil, text: String? = nil, language: String? = nil, formal: Bool? = nil, sources: [String]? = nil) {
        self.roles = roles; self.text = text; self.language = language; self.formal = formal; self.sources = sources
    }

    /// Джерела контексту, які агент назвав; не назвав нічого впізнаваного — усі (рядок «Звідки» видно завжди).
    public func usedSources(in c: AboutContext) -> [AboutContext.Source] {
        let named = Set(sources ?? [])
        let hit = c.sources.filter { named.contains($0.title) }
        return hit.isEmpty ? c.sources : hit
    }

    /// `existing` — що людина вже написала в «Про тебе» (SET-01c): агент це не затирає, а доповнює.
    public static func prompt(_ c: AboutContext, roles known: [String], existing: String? = nil) -> String {
        var m: [String] = []
        if !c.claudeMd.isEmpty { m.append("## CLAUDE.md\n" + c.claudeMd.joined(separator: "\n---\n")) }
        if !c.memories.isEmpty { m.append("## Пам'ять Claude Code\n" + c.memories.joined(separator: "\n---\n")) }
        if !c.projects.isEmpty { m.append("## Папки, де працював за місяць\n" + c.projects.joined(separator: ", ")) }
        if !c.prompts.isEmpty { m.append("## Запити до Claude Code за місяць (новіші зверху)\n" + c.prompts.map { "- " + $0 }.joined(separator: "\n")) }
        if let r = c.readme { m.append("## README бази\n" + r) }
        let mine = existing?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let keep = mine.isEmpty ? "" : "\nЛюдина вже написала про себе: «\(mine)». Не затирай і не переписуй це — text почни з її слів дослівно і лише доповни тим, чого там немає.\n"
        return """
        Ти допомагаєш налаштувати аппку Lebase (база знань у Markdown + агент). Нижче — те, що Claude Code вже знає про людину на цьому Mac.
        Склади з цього її «Про тебе». Нічого не вигадуй і не здогадуйся понад матеріал.\(keep)
        roles — 1–2 ролі в роботі; бери з переліку [\(known.joined(separator: ", "))], якщо підходить, інакше коротко своїми словами.
        text — 2–4 речення від першої особи українською: чим займається, які проєкти й команди, де задачі й спілкування (Jira, Slack…).
        Не бери здоров'я, фінанси, стосунки, паролі й інше особисте.
        language — мова, якою людина пише запити: "uk" або "en".
        formal — true, якщо людина пише формально і їй звичніше «на ви», false — «на ти», null — не видно.
        sources — з яких джерел ти справді взяв (назви з переліку: \(c.sources.map { "«\($0.title)»" }.joined(separator: ", "))).
        Якщо матеріалу замало — roles і text null.
        Відповідай ЛИШЕ JSON без пояснень і без ```:
        {"roles": ["…"], "text": "…", "language": "uk", "formal": false, "sources": ["…"]}

        \(m.joined(separator: "\n\n"))
        """
    }

    /// Написане людиною не затирається (SET-01c): відповідь агента, що вже містить її текст, — як є; інакше — її текст і далі агентове.
    public static func merge(human: String, agent: String) -> String {
        let h = human.trimmingCharacters(in: .whitespacesAndNewlines), a = agent.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.isEmpty { return a }
        if a.isEmpty { return h }
        func norm(_ s: String) -> String {
            s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                .trimmingCharacters(in: CharacterSet(charactersIn: ".!?;,… "))
        }
        let nh = norm(h), na = norm(a)
        if na.contains(nh) { return a }
        if nh.contains(na) { return h }
        let sep = ".!?…".contains(h.last ?? " ") ? " " : ". "
        return h + sep + a
    }

    public static func parse(_ out: String) -> AboutSuggestion? {
        guard let start = out.firstIndex(of: "{"), let end = out.lastIndex(of: "}"), start < end,
              var s = try? JSONDecoder().decode(AboutSuggestion.self, from: Data(String(out[start...end]).utf8)) else { return nil }
        func clean(_ v: String?) -> String? { v.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 } }
        let r = (s.roles ?? []).compactMap(clean)
        s.roles = r.isEmpty ? nil : r
        s.text = clean(s.text)
        s.language = ["uk", "en"].contains(s.language ?? "") ? s.language : nil
        let src = (s.sources ?? []).compactMap(clean)
        s.sources = src.isEmpty ? nil : src
        return s
    }
}

/// ONB-13 (20.11): «Пізніше» на екрані повернення — нагадувати раз на день (сповіщення, з 10:00), поки налаштування
/// не завершене; рядок «Продовжити налаштування · крок N з 8» у меню menu bar — весь цей час.
public enum OnboardingReminder {
    public static let fromHour = 10

    /// Пора сказати сьогодні: людина натиснула «Пізніше», чернетка є, не завершено, сьогодні ще не казали.
    public static func due(later: Bool, done: Bool, hasDraft: Bool, lastDay: String?, now: Date = Date(), calendar: Calendar = .local) -> Bool {
        guard later, !done, hasDraft, calendar.component(.hour, from: now) >= fromHour else { return false }
        return lastDay != DateFormats.isoDay.string(from: now)
    }

    /// «Ти зупинився на «Джерела» — лишилось ~3 хвилини.»
    public static func body(_ d: OnboardingDraft) -> String {
        let t = OnboardingDraft.title(d.step)
        return "Ти зупинився на «\(t)» — лишилось ~\(d.minutesLeft) \(AboutContext.plural(d.minutesLeft, "хвилина", "хвилини", "хвилин").split(separator: " ").last ?? "хв")."
    }
}

/// ONB-08a (20.11): «Своя інструкція» Збору — агент складає з ролі, «Чим займаєшся», сфер і джерел (людина правиться).
/// Разовий текстовий виклик, як `AgentSetupSuggestion`; нічого не вигадувати — лише те, що прямо випливає з опису.
public enum ZvodkaInstructionSuggestion {
    public static func prompt(role: String?, about: String, spheres: [String], sources: [String]) -> String {
        """
        Склади для Збору Lebase (агент, що читає чати, пошту, міти й пропонує задачі) коротку інструкцію людини — \
        2–4 рядки українською, кожен до 90 символів, у формі правил: що брати, що ігнорувати, куди класти. \
        Лише те, що прямо випливає з опису; не вигадуй імен, каналів і клієнтів, яких немає в описі.
        Роль: \(role ?? "—")
        Чим займається: \(about)
        Сфери: \(spheres.isEmpty ? "—" : spheres.joined(separator: ", "))
        Джерела: \(sources.isEmpty ? "—" : sources.joined(separator: ", "))
        Відповідь — лише JSON: {"instruction": ["рядок", "рядок"]}
        """
    }

    /// Рядки інструкції з відповіді (JSON у тексті); нічого придатного — nil.
    public static func parse(_ text: String) -> [String]? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
              let obj = try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8)) as? [String: Any],
              let lines = obj["instruction"] as? [String] else { return nil }
        let out = lines.map { TasksEditor.singleLine($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(4).map { String($0.prefix(120)) }
        return out.isEmpty ? nil : Array(out)
    }
}


/// ONB-05d (20.11): агент розкладає підключені джерела по сферах — разовий `claude -p` без інструментів.
/// Відповідь — сфера назвою або null («за змістом»); незнайомі джерела й сфери відкидаються.
public enum SourceRoutingSuggestion {
    public static func prompt(about: String, sources: [(name: String, role: String)], spheres: [(title: String, about: String?)]) -> String {
        let src = sources.map { "- \($0.name) (\(SourceRole.title($0.role).lowercased()))" }.joined(separator: "\n")
        let sp = spheres.map { "- \($0.title)" + (($0.about ?? "").isEmpty ? "" : ": \($0.about!)") }.joined(separator: "\n")
        return """
        Розклади джерела Збору Lebase по сферах людини. Якщо все з джерела явно належить одній сфері (робочий Slack, \
        Jira команди) — назви її; якщо теми змішані (особистий Telegram, міти, пошта) — null, тоді агент вирішуватиме \
        для кожного повідомлення. Не вигадуй сфер, яких немає в списку.
        Про людину: \(about.isEmpty ? "—" : about)
        Сфери:
        \(sp)
        Джерела:
        \(src)
        Відповідь — лише JSON: {"routes": [{"source": "<назва джерела>", "sphere": "<назва сфери або null>"}]}
        """
    }

    /// Назва джерела → код сфери (nil — «за змістом»).
    public static func parse(_ text: String, sources: [String], spheres: [LebaseConfig.Sphere]) -> [String: String?]? {
        guard let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
              let obj = try? JSONSerialization.jsonObject(with: Data(text[a...b].utf8)) as? [String: Any],
              let routes = obj["routes"] as? [[String: Any]] else { return nil }
        var out: [String: String?] = [:]
        for r in routes {
            guard let name = r["source"] as? String, sources.contains(name) else { continue }
            if let t = r["sphere"] as? String {
                guard let sp = spheres.first(where: { $0.title.lowercased() == t.lowercased() || $0.code == t }) else { continue }
                out[name] = .some(sp.code)
            } else {
                out[name] = .some(nil)
            }
        }
        return out.isEmpty ? nil : out
    }
}


/// ONB-09a (20.11): скільки нотаток в експорті для імпорту — для рядка збірки «імпорт Notion-export · 412 нотаток».
/// Сам імпорт робить агент одним запуском у фоні; лічильника «зупинився на N з M» і «Пропустити файл» немає —
/// агент сам обходить файли, які не читаються, і пише про них у підсумку (рішення 20.11).
public enum ImportCount {
    public static let exts: Set<String> = ["md", "markdown", "txt", "html", "htm", "enex", "json", "csv"]

    /// Файли нотаток у папці (рекурсивно, без прихованих) або 1 для окремого файлу; nil — шляху немає. До `limit`.
    public static func notes(at path: String, limit: Int = 20000) -> Int? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else { return nil }
        guard isDir.boolValue else { return 1 }
        guard let e = fm.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return 0 }
        var n = 0
        for case let u as URL in e where exts.contains(u.pathExtension.lowercased()) {
            n += 1
            if n >= limit { break }
        }
        return n
    }
}
