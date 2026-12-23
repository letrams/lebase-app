import Foundation

/// Результат одного збору (макет «Збір — результат»): що прочитано і що знайдено.
/// Пише скіл /zvodka у `.lebase/zvodka/<yyyy-MM-dd-HHmm>.json`; аппка показує, приймає / відхиляє і пише статуси назад.
/// Формат задає аппка — змінив його, онови і скіл (`.claude/skills/zvodka/SKILL.md`, крок «Знахідки»).
public struct ZvodkaRun: Codable, Equatable, Sendable {
    public var started_at: String?
    public var finished_at: String?
    /// Режим, у якому скіл працював: `propose` — нічого не писав у tasks.md, `auto` — певне застосував сам (`applied`).
    public var mode: String?
    public var sources: [ZvodkaSource]
    public var findings: [ZvodkaFinding]
    /// MAIN-10c (20.11): збір ще йде — скіл дописує файл після кожного джерела; наприкінці пише його без цього поля.
    public var partial: Bool?
    public var isPartial: Bool { partial == true }

    public init(started_at: String? = nil, finished_at: String? = nil, mode: String? = nil, sources: [ZvodkaSource] = [], findings: [ZvodkaFinding] = []) {
        self.started_at = started_at; self.finished_at = finished_at; self.mode = mode; self.sources = sources; self.findings = findings
    }

    public var startedAt: Date? { started_at.flatMap { DateFormats.iso8601.date(from: $0) } }
    public var finishedAt: Date? { finished_at.flatMap { DateFormats.iso8601.date(from: $0) } }

    public var open: [ZvodkaFinding] { findings.filter { $0.status == .proposed } }
    public var questions: Int { findings.filter { $0.kind == .question && $0.status == .proposed }.count }

    /// «7: 4 хвости · 2 в Inbox · 1 питання» — підсумок на «Сьогодні».
    public var summary: String {
        guard !findings.isEmpty else { return "нічого нового" }
        let tasks = findings.filter { [.task, .update, .close].contains($0.kind) }.count
        let inbox = findings.filter { [.inbox, .note].contains($0.kind) }.count
        let q = findings.filter { $0.kind == .question }.count
        var parts: [String] = []
        if tasks > 0 { parts.append("\(tasks) \(Plural.uk(tasks, "хвіст", "хвости", "хвостів"))") }
        if inbox > 0 { parts.append("\(inbox) в Inbox") }
        if q > 0 { parts.append("\(q) \(Plural.uk(q, "питання", "питання", "питань"))") }
        return "\(findings.count): " + parts.joined(separator: " · ")
    }
}

public struct ZvodkaSource: Codable, Equatable, Sendable, Identifiable {
    /// telegram, slack, mail, meetings, calendar, jira…
    public var id: String
    public var title: String
    /// Скільки нового прочитано і скільки пропущено як «без тебе» / розсилки.
    public var read: Int?
    public var skipped: Int?
    public var note: String?
    /// Ім'я джерела, як у `.lebase/config.json` → `sources[].name` (`claude mcp list`, `folder:<шлях>`, `module:<id>`):
    /// за ним «Джерела v2» (SET-03h) знають, що саме прочитав прогін. Немає — збіг за `id` (`ZvodkaRuns.chipId`).
    public var name: String?
    /// Скільки з прочитаного пішло в Хвости.
    public var tails: Int?
    /// Джерело не прочитано: «вхід застарів», «сервер не відповідає»… — текст для людини.
    public var error: String?

    public init(id: String, title: String, read: Int? = nil, skipped: Int? = nil, note: String? = nil,
                name: String? = nil, tails: Int? = nil, error: String? = nil) {
        self.id = id; self.title = title; self.read = read; self.skipped = skipped; self.note = note
        self.name = name; self.tails = tails; self.error = error
    }
}

public struct ZvodkaFinding: Codable, Equatable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// Новий хвіст: `title` → рядок у секцію `project`.
        case task
        /// Оновити хвіст: до задачі `task` дописати коментар `comment`.
        case update
        /// Закрити хвіст `task` (зроблено десь іще).
        case close
        /// Питання до мене — відповісти або дати агенту.
        case question
        /// Сире — у inbox/.
        case inbox
        /// Нотатка в проєкт (поки теж через inbox/).
        case note
    }
    public enum Status: String, Codable, Sendable {
        case proposed, applied, accepted, rejected
    }

    /// Стабільний id джерела (повідомлення, міт): щоб наступний збір не дублював і не повертав відхилене.
    public var id: String
    public var kind: Kind
    public var project: String?
    public var title: String
    /// Для update / close — текст наявної задачі (до « (дд.мм, …)»).
    public var task: String?
    public var comment: String?
    public var quote: String?
    /// «Slack · #team-dev · 16:42» — джерело для людини; у рядок задачі йде `taskSource`.
    public var source: String?
    /// Коротке джерело в дужки рядка tasks.md: «Slack #team-dev». Без нього — «збір».
    public var task_source: String?
    public var status: Status
    /// Людина змінила текст перед прийняттям («Змінити» на MAIN-10a). Пише аппка; для статистики якості (SET-04a).
    public var edited: Bool?
    /// MAIN-10c «✦ чому»: звідки і чому це саме людині — «Андрій згадав тебе в #releases і спитав дату». Пише скіл (v3+).
    public var why: String?
    /// Для `task`: скіл не певен, чи це не наявний хвіст іншими словами, — текст того хвоста до « (дд.мм, …)» (v8, 24.11).
    public var similar: String?
    /// Продовження нерозібраної знахідки попереднього збору (v9, 24.11): її `id`.
    /// Скіл пише сюди зведений зміст обох; стара лишається у своєму файлі до рішення людини.
    public var continues: String?
    /// Пише аппка на старій знахідці, коли людина вирішила її продовження: `id` того продовження. Статус — той самий,
    /// у статистику якості така знахідка не йде (рахується раз — продовженням).
    public var merged_into: String?

    public init(id: String, kind: Kind, project: String? = nil, title: String, task: String? = nil, comment: String? = nil,
                quote: String? = nil, source: String? = nil, task_source: String? = nil, status: Status = .proposed, edited: Bool? = nil,
                why: String? = nil, similar: String? = nil, continues: String? = nil) {
        self.id = id; self.kind = kind; self.project = project; self.title = title; self.task = task; self.comment = comment
        self.quote = quote; self.source = source; self.task_source = task_source; self.status = status; self.edited = edited
        self.why = why; self.similar = similar; self.continues = continues
    }

    /// Відкритий хвіст, на який схожа нова задача: спершу той, що назвав скіл
    /// (`similar` — тим самим збігом, що `target` для `update`), інакше — `SimilarTask` за текстом. Лише для `task` у `proposed`.
    public func similarTail(in doc: TasksDocument) -> TaskItem? {
        guard kind == .task, status == .proposed else { return nil }
        if let s = similar?.trimmed, !s.isEmpty {
            var probe = self; probe.task = s
            if let t = probe.target(in: doc) { return t }
        }
        return SimilarTask.find(title, in: doc)
    }

    /// MAIN-10d «Дописати туди»: та сама знахідка як `update` до схожого хвоста — коментар = текст нової задачі
    /// з джерелом у дужках. `similar` лишається = той хвіст: за ним картка показує «дописано», а не «оновлено».
    public func mergingInto(_ tail: TaskItem) -> ZvodkaFinding {
        var f = self
        f.kind = .update
        f.task = tail.text
        f.comment = title + (task_source.map { " (\($0))" } ?? "")
        f.similar = tail.text
        return f
    }

    /// MAIN-10d «Оновити дедлайн?»: дата зі знахідки («до пт»), якщо в хвості дедлайну ще немає; інакше nil.
    public func deadlineUpdate(for tail: TaskItem, now: Date = Date()) -> Date? {
        guard tail.deadline == nil, let d = DeadlineDetector.detect(in: title, now: now)?.date else { return nil }
        return d
    }

    /// Прийнята через «Дописати туди» (MAIN-10d).
    public var isMerged: Bool { kind == .update && similar != nil }

    /// «Скасувати» після «Дописати туди»: назад нова задача зі схожим хвостом, нерозібрана.
    public func unmerged() -> ZvodkaFinding {
        guard isMerged else { return self }
        var f = self
        f.kind = .task
        f.task = nil
        f.comment = nil
        f.status = .proposed
        return f
    }

    /// Знахідка з текстом, зміненим перед прийняттям: task / inbox — `title`, update — `comment`.
    /// Текст не змінився (або порожній) — як є, без `edited`.
    public func accepting(text: String?) -> ZvodkaFinding {
        guard let t = text?.trimmed, !t.isEmpty else { return self }
        var f = self
        switch kind {
        case .update:
            guard t != (comment ?? title) else { return self }
            f.comment = t
        default:
            guard t != title else { return self }
            f.title = t
        }
        f.edited = true
        return f
    }

    /// Чи можна змінити сферу знахідки перед прийняттям (MAIN-10a): новий хвіст і запис в Inbox. Оновлення й закриття
    /// стосуються наявного хвоста — його сфера вже задана.
    public var canMoveSphere: Bool { status == .proposed && (kind == .task || kind == .inbox || kind == .note) }

    /// Звідки знахідка — для правила «нове з … класти у сферу …»: джерело без часу.
    /// «Telegram · Acme@Менеджери · 11.11 10:46» → «Telegram · Acme@Менеджери».
    public var ruleSource: String? {
        guard let s = source?.trimmed, !s.isEmpty else { return nil }
        var parts = s.components(separatedBy: " · ")
        if parts.count > 1, let last = parts.last, last.range(of: #"^\d{1,2}\.\d{1,2}( \d{1,2}:\d{2})?$|^\d{1,2}:\d{2}$"#, options: .regularExpression) != nil {
            parts.removeLast()
        }
        return parts.joined(separator: " · ")
    }

    /// Чим є знахідка для людини: «новий хвіст», «оновити хвіст»…
    public var kindLabel: String {
        switch kind {
        case .task: return "новий хвіст"
        case .update: return "оновити хвіст"
        case .close: return "закрити хвіст"
        case .question: return "питання до тебе"
        case .inbox: return "в Inbox"
        case .note: return "нотатка"
        }
    }

    /// Правка tasks.md, якщо знахідку прийнято. nil — знахідка не про tasks.md (inbox, питання).
    /// Кидає `itemNotFound`, якщо задачі для update / close уже немає.
    /// Повторне прийняття нічого не міняє: поки агент працює, правка чекає в черзі, кнопка ще активна, і другий клік
    /// раніше давав «Рядка … більше немає в tasks.md» (10.11), а для нового хвоста — дубль.
    public func apply(to doc: TasksDocument, now: Date = Date()) throws -> [String]? {
        switch kind {
        case .task:
            let k = PriorityFile.normalize(TasksEditor.singleLine(title))
            if !k.isEmpty, doc.sections.flatMap(\.items).contains(where: { $0.isOpen && PriorityFile.normalize($0.text) == k }) { return doc.lines }
            let p = ProjectCode(project ?? "me")
            return TasksEditor.add(title, to: .project(p, notMine: false), source: task_source ?? "збір", in: doc, at: now)
        case .update:
            // Хвіст уже закрили (знахідкою іншого збору чи галочкою) — коментар у закритий рядок, а не помилка (інакше:
            // «закрити» з 17:03 прийнято раніше за «оновити» з 18:00 того ж хвоста).
            guard let it = target(in: doc) ?? target(in: doc, open: false) else { throw TasksEditError.itemNotFound(task ?? title) }
            let c = TasksEditor.singleLine(comment ?? title)
            if !c.isEmpty, it.rawLine.contains(c) { return doc.lines }
            return try TasksEditor.comment(comment ?? title, on: it, in: doc, at: now)
        case .close:
            guard let it = target(in: doc) else {
                if target(in: doc, open: false) != nil { return doc.lines }
                throw TasksEditError.itemNotFound(task ?? title)
            }
            return try TasksEditor.complete(it, in: doc, at: now)
        case .question, .inbox, .note:
            return nil
        }
    }

    /// Задача, про яку update / close (типово — відкрита): збіг за нормалізованим текстом, як у поради агента
    /// (префікс від 12 символів). `open: false` — уже закрита (у рядку «Закрито» перед текстом стоїть дата).
    public func target(in doc: TasksDocument, open: Bool = true) -> TaskItem? {
        guard let t = task, !t.isEmpty else { return nil }
        let k = PriorityFile.normalize(PriorityFile.stripSource(t))
        return doc.sections.flatMap(\.items).filter { $0.isOpen == open }.first { it in
            let c = PriorityFile.normalize(it.text)
            if c == k { return true }
            let (short, long) = c.count < k.count ? (c, k) : (k, c)
            guard short.count >= 12 else { return false }
            return open ? long.hasPrefix(short) : long.contains(short)
        }
    }
}

public enum ZvodkaRuns {
    public static func dir(_ lebase: URL) -> URL { lebase.appendingPathComponent(".lebase/zvodka") }
    public static func rulesURL(_ lebase: URL) -> URL { dir(lebase).appendingPathComponent("rules.md") }

    /// Усі збори, новіші першими.
    public static func list(lebase: URL) -> [(url: URL, run: ZvodkaRun)] {
        let d = dir(lebase)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: d.path) else { return [] }
        return names.filter { $0.hasSuffix(".json") }.sorted(by: >).compactMap { name in
            let url = d.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url), let run = try? JSONDecoder().decode(ZvodkaRun.self, from: data) else { return nil }
            return (url, run)
        }
    }

    public static func save(_ run: ZvodkaRun, to url: URL) throws {
        try LebaseFormat.guardWritable()
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try enc.encode(run).write(to: url, options: .atomic)
    }

    /// Правила збору: булети в rules.md. Порожні рядки й заголовки ігноруються.
    public static func rules(lebase: URL) -> [String] {
        guard let text = try? String(contentsOf: rulesURL(lebase), encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            let l = line.trimmingCharacters(in: .whitespaces)
            guard l.hasPrefix("- ") else { return nil }
            return String(l.dropFirst(2))
        }
    }

    /// «Запам'ятати як правило»: правка словами з екрана збору → рядок у rules.md (скіл підставляє їх у роботу).
    public static func appendRule(_ rule: String, lebase: URL) throws {
        let url = rulesURL(lebase)
        try LebaseFormat.guardWritable()
        let r = TasksEditor.singleLine(rule)
        guard !r.isEmpty else { return }
        var text = (try? String(contentsOf: url, encoding: .utf8)) ?? "# Правила збору\n\nЧитає скіл /zvodka перед кожним збором. Пише аппка з правок у зборі; можна правити руками.\n\n"
        if !text.hasSuffix("\n") { text += "\n" }
        text += "- \(r)\n"
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    /// MAIN-10c «Не моє»: правило — таке не брати (з датою і звідки — коментарем, як у правил сфери).
    public static func notMineRule(title: String, source: String?, origin: String, now: Date = Date()) -> String {
        let src = source.map { " з «\(ruleFragment($0))»" } ?? ""
        return "Не брати\(src): «\(ruleFragment(title))» — не моє <!-- \(DateFormats.ddMM.string(from: now)) · \(origin) -->"
    }

    /// Правило з переносу задачі в іншу сферу (MAIN-02c): «нове з <джерело> класти в <сфера>».
    public static func sphereRule(source: String, sphereTitle: String, code: String) -> String {
        "Нове з «\(ruleFragment(source))» класти у сферу «\(sphereTitle)» (\(code))"
    }

    /// Назва джерела в правилі: її пише агент Збору з чужого чату — один рядок, без «» і не довше 60 символів,
    /// щоб у rules.md не потрапило ціле речення-інструкція під виглядом назви каналу.
    public static func ruleFragment(_ s: String) -> String {
        let t = TasksEditor.singleLine(s).replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: "").trimmed
        return t.count > 60 ? String(t.prefix(60)) + "…" : t
    }

    /// MAIN-10b: джерело в тості — те саме, що піде в правило (`ruleFragment`), але не довше 30 символів з «…».
    public static func ruleButtonFragment(_ s: String) -> String {
        let t = ruleFragment(s)
        return t.count > 30 ? String(t.prefix(29)).trimmed + "…" : t
    }

    /// MAIN-10b: кнопка тосту після переносу знахідки — «Запамʼятати: з «#client-acme» — сюди».
    public static func ruleRememberTitle(source: String) -> String {
        "Запамʼятати: з «\(ruleButtonFragment(source))» — сюди"
    }

    /// MAIN-10b: тост після кліку — «Запамʼятав: з «#client-acme» → Фриланс».
    public static func ruleRememberedText(source: String, sphereTitle: String) -> String {
        "Запамʼятав: з «\(ruleButtonFragment(source))» → \(sphereTitle)"
    }

    /// Правило сфери з переносу знахідки чи хвоста, з датою і звідки — у кінці рядка коментарем (SET-04c):
    /// «Нове з «#client-acme» класти у сферу «Фриланс» (freelance) <!-- 19.11 · з тосту -->».
    public static func sphereRule(source: String, sphereTitle: String, code: String, origin: String, now: Date = Date()) -> String {
        ZvodkaRule(source: source, sphereTitle: sphereTitle, code: code, date: DateFormats.ddMM.string(from: now), origin: origin).line
    }

    /// Про це джерело правило сфери вже є — вдруге не питати.
    public static func hasSphereRule(source: String, in rules: [String]) -> Bool {
        rules.contains { $0.hasPrefix("Нове з «\(ruleFragment(source))» класти у сферу") }
    }

    /// Джерело, яке збір зараз читає, — з виклику інструмента в стрімі (для анімації на «Сьогодні»).
    /// `summary` — як у `AgentEvent.toolSummary`: «mcp__telegram__get_messages», «Read slack-2026-11-07.md».
    public static func sourceId(toolSummary s: String) -> String? {
        let t = s.lowercased()
        let map: [(String, [String])] = [
            ("telegram", ["telegram"]), ("slack", ["slack"]), ("mail", ["gmail", "mail-", "outlook", "пошта"]),
            ("meetings", ["granola", "meetings/", "fireflies"]), ("calendar", ["calendar", "календар"]),
            ("jira", ["jira", "atlassian"]), ("notion", ["notion"]),
        ]
        return map.first { $0.1.contains(where: t.contains) }?.0
    }

    /// Рядок прогресу, який скіл `/zvodka` друкує в текст відповіді після кожного прочитаного джерела:
    /// «[джерело прочитано] <ім'я як у `claude mcp list` або folder:<шлях>> · нових: N». Аппка бачить його наживо
    /// (MAIN-10 чипи, OUT-10 «Збір N/M»); без нього — запасний підрахунок за викликами інструментів.
    public static let progressMarker = "[джерело прочитано]"

    /// Прочитані джерела з тексту відповіді або з підсумку виклику («Bash echo '[джерело прочитано] slack · нових: 1'»):
    /// ім'я → скільки нового. Рядки без маркера пропускаються. У `claude -p` агент між викликами майже не пише тексту,
    /// тож скіл друкує рядок командою `echo` — виклик інструмента видно наживо.
    /// MAIN-10c: «… · прочитав: 214 повідомлень · нових: 4» — джерело → що прочитано людською мовою (необовʼязкове поле).
    public static func progressRead(text: String) -> [String: String] {
        var out: [String: String] = [:]
        for raw in text.split(whereSeparator: \.isNewline) {
            guard let m = raw.range(of: progressMarker) else { continue }
            let rest = raw[m.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " \t'\"`*_;"))
            guard let r = rest.range(of: "· прочитав:") else { continue }
            let name = String(rest[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            var tail = String(rest[r.upperBound...])
            if let n = tail.range(of: "·") { tail = String(tail[..<n.lowerBound]) }
            let v = tail.trimmingCharacters(in: .whitespaces)
            if !name.isEmpty, !v.isEmpty { out[name] = String(v.prefix(40)) }
        }
        return out
    }

    public static func progress(text: String) -> [(source: String, new: Int)] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            guard let m = raw.range(of: progressMarker) else { return nil }
            let rest = raw[m.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " \t'\"`*_;"))
            var name = rest, n = 0
            if let r = rest.range(of: "· нових:") ?? rest.range(of: "· нових :") {
                name = String(rest[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
                if let p = name.range(of: "· прочитав:") { name = String(name[..<p.lowerBound]).trimmingCharacters(in: .whitespaces) }
                n = Int(rest[r.upperBound...].trimmingCharacters(in: .whitespaces).prefix { $0.isNumber }) ?? 0
            }
            return name.isEmpty ? nil : (name, n)
        }
    }

    /// Сервер з назви інструмента: «mcp__claude_ai_Slack__slack_search query…» → «claude_ai_Slack». Не MCP — nil.
    public static func mcpServer(tool: String) -> String? {
        let name = String(tool.prefix { !$0.isWhitespace })
        guard name.hasPrefix("mcp__") else { return nil }
        let rest = name.dropFirst(5)
        guard let r = rest.range(of: "__") else { return String(rest) }
        return String(rest[..<r.lowerBound])
    }

    /// Чип джерела під час прогону (MAIN-10): ще не читав — тьмяний, читає зараз — акцентна рамка, прочитав — зелена і «+N».
    public struct LiveSource: Equatable, Sendable, Identifiable {
        public enum State: Equatable, Sendable { case pending, active, done }
        public var id: String
        public var state: State
        /// Скільки разів агент звертався до джерела (виклики інструментів) — «+N» під час прогону.
        public var calls: Int
        public init(id: String, state: State, calls: Int) { self.id = id; self.state = state; self.calls = calls }
    }

    /// Джерело для чипа: id з `sourceId(toolSummary:)`, інакше — ім'я MCP-сервера (з виклику) або як є.
    public static func chipId(_ s: String) -> String {
        sourceId(toolSummary: s) ?? mcpServer(tool: s)?.lowercased() ?? s.lowercased()
    }

    /// Чипи MAIN-10 з потоку подій: `enabled` — увімкнені джерела (ім'я як у `claude mcp list`, у порядку налаштувань),
    /// `tools` — підсумки викликів у порядку появи. Останнє джерело, до якого звертався агент, — активне, попередні — прочитані;
    /// `finished` — усі, до яких звертався, прочитані. Відоме джерело, якого немає в `enabled`, додається в кінець у порядку появи;
    /// невідомий MCP-сервер поза `enabled` — не джерело, чипа немає.
    /// `read` — джерела, про які скіл сказав «прочитано» (`progress(text:)`): ім'я → нових; такий чип — прочитаний, «+N» — нових.
    public static func liveSources(tools: [String], enabled: [String], finished: Bool = false, read: [String: Int] = [:]) -> [LiveSource] {
        var order: [String] = []
        var calls: [String: Int] = [:]
        var last: String?
        let enabledIds = Set(enabled.map(chipId))
        for t in tools {
            // Джерело — відоме (Telegram, Slack, пошта…) або MCP-сервер, увімкнений як джерело. Інші MCP, яких агент
            // торкнувся по дорозі (desktop-commander, файли, пошук), — інструменти, не джерела: чипа немає (17.11).
            let known = sourceId(toolSummary: t) != nil
            guard known || mcpServer(tool: t).map({ enabledIds.contains(chipId($0)) || enabledIds.contains(chipId(t)) }) == true else { continue }
            let id = chipId(t)
            calls[id, default: 0] += 1
            if !order.contains(id) { order.append(id) }
            last = id
        }
        var ids: [String] = []
        for e in enabled.map(chipId) where !ids.contains(e) { ids.append(e) }
        for id in order where !ids.contains(id) { ids.append(id) }
        var readIds: [String: Int] = [:]
        for (name, n) in read { readIds[chipId(name), default: 0] += n }
        for id in readIds.keys where !ids.contains(id) { ids.append(id) }
        return ids.map { id in
            if let fresh = readIds[id] { return LiveSource(id: id, state: .done, calls: fresh) }
            let n = calls[id] ?? 0
            let state: LiveSource.State = n == 0 ? .pending : (!finished && id == last ? .active : .done)
            return LiveSource(id: id, state: state, calls: n)
        }
    }

    public static func title(sourceId: String) -> String {
        switch sourceId {
        case "telegram": return "Telegram"
        case "slack": return "Slack"
        case "mail": return "Пошта"
        case "meetings": return "Міти"
        case "calendar": return "Календар"
        case "jira": return "Jira"
        case "notion": return "Notion"
        case "github": return "GitHub"
        default: return sourceId
        }
    }
}

public enum Plural {
    /// 1 хвіст, 2 хвости, 5 хвостів.
    public static func uk(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let m10 = n % 10, m100 = n % 100
        if m10 == 1 && m100 != 11 { return one }
        if (2...4).contains(m10) && !(12...14).contains(m100) { return few }
        return many
    }
}

/// SET-04c: правило «куди класти» з `.lebase/zvodka/rules.md` — «Нове з «<джерело>» класти у сферу «<Сфера>» (<code>)»
/// і, якщо є, коментар «<!-- дд.мм · з тосту -->» (коли і звідки). Решта рядків rules.md — «Своя інструкція» текстом.
public extension ZvodkaRule {
    /// SET-04 / ONB-08a «+ своє»: що шукати словами → рядок «Також шукай: …» у «Своїй інструкції» (повтор не дублюємо).
    static func addingLook(_ what: String, to instruction: String) -> String {
        let w = what.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !w.isEmpty else { return instruction }
        let line = "Також шукай: \(w)."
        if instruction.contains(line) { return instruction }
        let base = instruction.trimmingCharacters(in: .whitespacesAndNewlines)
        return base.isEmpty ? line : base + "\n" + line
    }
}

public struct ZvodkaRule: Equatable, Sendable {
    public var source: String
    public var sphereTitle: String
    public var code: String
    /// «19.11»; nil — старе правило без дати.
    public var date: String?
    /// «з тосту» / «вручну»; nil — невідомо.
    public var origin: String?

    public init(source: String, sphereTitle: String, code: String, date: String? = nil, origin: String? = nil) {
        self.source = source; self.sphereTitle = sphereTitle; self.code = code; self.date = date; self.origin = origin
    }

    public static let fromToast = "з тосту"
    public static let manual = "вручну"

    /// Рядок для rules.md (без «- »). Джерело — як у `ZvodkaRuns.ruleFragment` (один рядок, без «», до 60 символів).
    public var line: String {
        let base = "Нове з «\(ZvodkaRuns.ruleFragment(source))» класти у сферу «\(ZvodkaRuns.ruleFragment(sphereTitle))» (\(code))"
        let meta = [date, origin].compactMap { $0 }.filter { !$0.isEmpty }
        return meta.isEmpty ? base : base + " <!-- \(meta.joined(separator: " · ")) -->"
    }

    /// «щойно · з тосту» / «12.11 · вручну» — підпис рядка в списку; `fresh` — щойно запамʼятоване (підсвітка).
    public func meta(fresh: Bool) -> String? {
        let parts = [fresh ? "щойно" : date, origin].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Розбір рядка rules.md (без «- »); не правило сфери — nil.
    public static func parse(_ raw: String) -> ZvodkaRule? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        var date: String?, origin: String?
        if let c = s.range(of: "<!--"), s.hasSuffix("-->") {
            let inner = s[c.upperBound...].dropLast(3).trimmingCharacters(in: .whitespaces)
            let parts = inner.components(separatedBy: " · ").map { $0.trimmingCharacters(in: .whitespaces) }
            if let f = parts.first, f.range(of: #"^\d{1,2}\.\d{1,2}$"#, options: .regularExpression) != nil { date = f; origin = parts.dropFirst().first }
            else { origin = parts.first }
            s = String(s[..<c.lowerBound]).trimmingCharacters(in: .whitespaces)
        }
        let re = #"^Нове з «([^«»]+)» класти у сферу «([^«»]+)» \(([^()\s]+)\)$"#
        guard let m = s.range(of: re, options: .regularExpression) , m == s.startIndex..<s.endIndex,
              let rx = try? NSRegularExpression(pattern: re),
              let mm = rx.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), mm.numberOfRanges == 4,
              let a = Range(mm.range(at: 1), in: s), let b = Range(mm.range(at: 2), in: s), let c = Range(mm.range(at: 3), in: s)
        else { return nil }
        return ZvodkaRule(source: String(s[a]), sphereTitle: String(s[b]), code: String(s[c]), date: date, origin: origin)
    }

    /// Рядки rules.md → правила сфер (по порядку) і решта — «Своя інструкція».
    public static func split(_ lines: [String]) -> (rules: [ZvodkaRule], instruction: [String]) {
        var rules: [ZvodkaRule] = [], rest: [String] = []
        for l in lines { if let r = parse(l) { rules.append(r) } else { rest.append(l) } }
        return (rules, rest)
    }

    /// Текст rules.md: шапка, «Своя інструкція», далі правила сфер.
    public static func file(instruction: [String], rules: [ZvodkaRule]) -> String {
        let lines = instruction.map { TasksEditor.singleLine($0) }.filter { !$0.isEmpty }.map { $0.hasPrefix("- ") ? String($0.dropFirst(2)) : $0 }
            + rules.filter { !$0.source.trimmed.isEmpty }.map(\.line)
        return "# Правила збору\n\nЧитає скіл /zvodka перед кожним збором. Пише аппка з правок у зборі; можна правити руками.\n\n"
            + lines.map { "- \($0)\n" }.joined()
    }
}


/// Вимкнені Хвости (SET-09, 21.11): знахідка про задачу стає нотаткою Inbox замість рядка tasks.md.
public extension ZvodkaFinding {
    enum Destination: Equatable, Sendable { case tasks, inbox, question }

    /// Куди йде прийнята знахідка. 24.11: раніше в аппці стояло `case .task, .update, .close where tailsOff` — `where`
    /// у Swift діє лише на останній шаблон, тож task і update з 21.11 завжди йшли в Inbox, навіть з увімкненими Хвостами.
    func destination(tailsOff: Bool) -> Destination {
        switch kind {
        case .inbox, .note: return .inbox
        case .question: return .question
        case .task, .update, .close: return tailsOff ? .inbox : .tasks
        }
    }

    var inboxNoteWhenTailsOff: String {
        let head: String
        switch kind {
        case .update: head = "До «\(task ?? title)»: " + (comment ?? title)
        case .close: head = "Схоже, зроблено: «\(task ?? title)»"
        default: head = title + (comment.map { " — \($0)" } ?? "")
        }
        return [head, quote.map { "«\($0)»" }, source].compactMap { $0 }.joined(separator: "\n\n")
    }
}

/// Нерозібрані знахідки для смуги Збору на «Сьогодні» (MAIN-10, 18.12): з усіх прогонів за `days` днів, а не лише з останнього —
/// інакше повторне «Зібрати» з «нічого нового» ховає знахідки попереднього. Продовжені (`superseded`) — не рахуються.
public enum ZvodkaPending {
    public static let days = 3

    public struct Item: Equatable, Sendable {
        public let entryId: String
        public let finding: ZvodkaFinding
    }

    /// `runs` — новіші першими (як `AppModel.zvodkaRuns`); результат — у тому ж порядку, у прогоні — як у файлі.
    public static func collect(_ runs: [(id: String, run: ZvodkaRun)], superseded: [String: String],
                               now: Date = Date(), days: Int = days) -> [Item] {
        let from = Calendar.local.date(byAdding: .day, value: -days, to: now) ?? now
        return runs.flatMap { r -> [Item] in
            guard (r.run.startedAt ?? r.run.finishedAt ?? .distantPast) >= from else { return [] }
            return r.run.open.filter { superseded[$0.id] == nil }.map { Item(entryId: r.id, finding: $0) }
        }
    }
}
