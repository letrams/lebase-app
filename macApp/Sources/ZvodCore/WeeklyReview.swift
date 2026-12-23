import Foundation

/// Розбір тижня (MAIN-02i (4), 20.11): раз на тиждень замість смужки «N хвостів старші за 30 днів». Дві групи:
/// «Схоже, вже зроблено» — з доказом (задача Jira в Done — аппка бачить сама зі знімків; відповідь у чаті тощо — агент
/// заздалегідь пише в `.lebase/review.json`) і «Без руху» — старші 2 тижнів без коментарів. Дії: Закрити / Передати
/// (у «в циклі, не моє» тієї ж сфери) / Агенту (у «AI агенту») / Відкласти (сховати на 2 тижні, не видаляє).
/// Налаштування (день і час) — UserDefaults; стан — `.lebase/local.json` → `weeklyReview` (не в git).
public enum WeeklyReview {
    public static let staleDays = 14
    public static let snoozeDays = 14
    public static let evidencePath = ".lebase/review.json"
    public static let marker = "[розбір тижня]"

    public struct Settings: Codable, Equatable, Sendable {
        /// День тижня як у `Calendar` (1 — нд, 2 — пн … 6 — пт).
        public var weekday: Int = 6
        public var hour: Int = 16
        public init() {}
        public static let weekdays: [(Int, String)] = [(2, "пн"), (3, "вт"), (4, "ср"), (5, "чт"), (6, "пт")]
        public static let hours = [10, 13, 16, 18]
        public var title: String {
            let d = ["нд", "пн", "вт", "ср", "чт", "пт", "сб"][max(0, min(6, weekday - 1))]
            return "\(d) \(hour):00"
        }
    }

    public struct State: Codable, Equatable, Sendable {
        /// Коли розібрали востаннє (натиснули «Застосувати»).
        public var lastDone: Date?
        /// «Пізніше» — не показувати до цього часу.
        public var laterUntil: Date?
        /// «Відкласти»: нормалізований текст хвоста → до коли сховано.
        public var snoozed: [String: Date] = [:]
        /// Коли востаннє просили агента пошукати докази (раз на тиждень).
        public var evidenceAskedAt: Date?
        public init() {}
    }

    public enum Action: String, CaseIterable, Codable, Sendable {
        case close, handOff, agent, snooze
        public var title: String {
            switch self { case .close: return "Закрити"; case .handOff: return "Передати"; case .agent: return "Агенту"; case .snooze: return "Відкласти" }
        }
    }

    public struct Candidate: Equatable, Sendable, Identifiable {
        public let item: TaskItem
        /// «Jira DES-41 — Done 14.11», «ти відповів у Telegram 12.11».
        public let evidence: String?
        /// Скільки днів без руху (для «Без руху»).
        public let days: Int?
        public var id: String { item.id }
    }

    /// Доказ від агента: `.lebase/review.json` → `{"generated_at": "…", "done": [{"task": "…", "evidence": "…"}]}`.
    public struct EvidenceFile: Codable, Equatable, Sendable {
        public struct Entry: Codable, Equatable, Sendable {
            public var task: String
            public var evidence: String
            public init(task: String, evidence: String) { self.task = task; self.evidence = evidence }
        }
        public var generated_at: String?
        public var done: [Entry]
        public init(generated_at: String? = nil, done: [Entry]) { self.generated_at = generated_at; self.done = done }
        public var generatedAt: Date? { generated_at.flatMap { DateFormats.iso8601.date(from: $0) } }

        public static func load(lebase: URL) -> EvidenceFile? {
            (try? Data(contentsOf: lebase.appendingPathComponent(WeeklyReview.evidencePath)))
                .flatMap { try? JSONDecoder().decode(EvidenceFile.self, from: $0) }
        }
    }

    // MARK: Коли

    /// Час розбору цього тижня (той самий тиждень, що `now`; тиждень з понеділка).
    public static func slot(_ s: Settings, now: Date, calendar: Calendar = .current) -> Date? {
        var cal = calendar; cal.firstWeekday = 2
        guard let week = cal.dateInterval(of: .weekOfYear, for: now) else { return nil }
        let offset = (s.weekday - 2 + 7) % 7
        guard let day = cal.date(byAdding: .day, value: offset, to: week.start) else { return nil }
        return cal.date(bySettingHour: s.hour, minute: 0, second: 0, of: day)
    }

    /// Пора показати: настав час цього тижня, ще не розбирали після нього і не відклали «Пізніше».
    public static func due(_ s: Settings, state: State, now: Date, calendar: Calendar = .current) -> Bool {
        guard let slot = slot(s, now: now, calendar: calendar), now >= slot else { return false }
        if let d = state.lastDone, d >= slot { return false }
        if let l = state.laterUntil, l > now { return false }
        return true
    }

    /// Чи пора просити агента пошукати докази: день розбору, за 2 год до часу, цього тижня ще не просили.
    public static func evidenceDue(_ s: Settings, state: State, now: Date, calendar: Calendar = .current) -> Bool {
        guard let slot = slot(s, now: now, calendar: calendar), now >= slot.addingTimeInterval(-2 * 3600) else { return false }
        if let a = state.evidenceAskedAt, a >= slot.addingTimeInterval(-2 * 3600) { return false }
        if let d = state.lastDone, d >= slot { return false }
        return true
    }

    public static func isSnoozed(_ item: TaskItem, state: State, now: Date) -> Bool {
        (state.snoozed[PriorityFile.normalize(item.text)] ?? .distantPast) > now
    }

    // MARK: Що

    /// Ключі Jira в тексті: «WEB-2041», «DES-41».
    public static func jiraKeys(in text: String) -> [String] {
        guard let re = try? NSRegularExpression(pattern: #"\b[A-Z][A-Z0-9]+-\d+\b"#) else { return [] }
        return re.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    /// Ключ → задача з усіх знімків Борди.
    public static func jiraIndex(lebase: URL) -> [String: JiraIssue] {
        var out: [String: JiraIssue] = [:]
        for u in JiraSnapshot.dumpFiles(lebase: lebase) {
            guard let d = try? Data(contentsOf: u), let dump = try? JSONDecoder().decode(JiraDump.self, from: d) else { continue }
            for i in dump.issues where out[i.key] == nil { out[i.key] = i }
        }
        return out
    }

    /// Дві групи розбору з відкритих хвостів (без «AI агенту», «не моє» і відкладених).
    public static func build(items: [TaskItem], jira: [String: JiraIssue], evidence: EvidenceFile?, state: State,
                             now: Date = Date(), calendar: Calendar = .current) -> (done: [Candidate], stale: [Candidate]) {
        let open = items.filter { $0.isOpen && !$0.isAI && !$0.isNotMine && !isSnoozed($0, state: state, now: now) }
        var done: [Candidate] = []
        var picked = Set<String>()
        for i in open {
            if let k = jiraKeys(in: i.text).first(where: { jira[$0]?.isDone == true }), let issue = jira[k] {
                let when = issue.resolved.isEmpty ? "" : " " + shortDay(issue.resolved)
                done.append(.init(item: i, evidence: "Jira \(k) — \(issue.status)\(when)", days: nil)); picked.insert(i.id); continue
            }
            let key = PriorityFile.normalize(i.text)
            if let e = evidence?.done.first(where: { e in
                let k = PriorityFile.normalize(e.task)
                guard !k.isEmpty else { return false }
                let (short, long) = k.count < key.count ? (k, key) : (key, k)
                return k == key || (short.count >= 12 && long.hasPrefix(short))
            }) {
                done.append(.init(item: i, evidence: e.evidence, days: nil)); picked.insert(i.id)
            }
        }
        let stale = open.filter { !picked.contains($0.id) && $0.isStale(now: now, days: staleDays) }.map { i in
            Candidate(item: i, evidence: nil, days: i.sourceDate(now: now).map { calendar.dateComponents([.day], from: $0, to: now).day ?? 0 })
        }.sorted { ($0.days ?? 0) > ($1.days ?? 0) }
        return (done, stale)
    }

    private static func shortDay(_ s: String) -> String {
        let p = s.prefix(10).split(separator: "-")
        return p.count == 3 ? "\(p[2]).\(p[1])" : String(s.prefix(10))
    }

    /// Промпт агенту: знайти докази, що хвіст уже зроблено, і записати `.lebase/review.json`. Нічого не закривати.
    public static func evidencePrompt(tasks: [String]) -> String {
        """
        \(marker) Скоро розбір тижня. Перевір ці хвости з tasks.md — чи не зроблено їх уже: моя відповідь у чатах чи пошті, \
        статус задачі в трекері, домовленість у міті, файл у базі. Читай лише, нічого не змінюй і не закривай.
        \(tasks.map { "- \($0)" }.joined(separator: "\n"))

        Запиши в \(evidencePath) (UTF-8): {"generated_at": "<ISO з поясом>", "done": [{"task": "<текст хвоста дослівно>", \
        "evidence": "<до 8 слів: де видно, що зроблено, з датою>"}]} — лише ті, де доказ справді є; немає — порожній масив.
        У відповіді — одним рядком: скільки знайшов.
        """
    }

    /// «Застосувати»: закрити, передати в «в циклі, не моє» тієї ж сфери, віддати в «AI агенту» — по черзі над tasks.md,
    /// рядки шукаються наново після кожного кроку (за `rawLine`). «Відкласти» файл не чіпає.
    public static func apply(_ decisions: [(TaskItem, Action)], to doc: TasksDocument, now: Date = Date()) throws -> [String] {
        var d = doc
        func refind(_ items: [TaskItem]) -> [TaskItem] {
            items.compactMap { it in d.sections.flatMap(\.items).first { $0.isOpen && $0.rawLine == it.rawLine } }
        }
        let of: (Action) -> [TaskItem] = { a in decisions.filter { $0.1 == a }.map(\.0) }
        let closes = refind(of(.close))
        if !closes.isEmpty { d = TasksDocument(text: try TasksEditor.complete(closes, in: d, at: now).joined(separator: "\n"), now: now) }
        for it in of(.handOff) {
            guard let r = refind([it]).first, let p = r.project else { continue }
            d = TasksDocument(text: try TasksEditor.move(r, to: .project(p, notMine: true), in: d).joined(separator: "\n"), now: now)
        }
        let ai = refind(of(.agent))
        if !ai.isEmpty { d = TasksDocument(text: try TasksEditor.move(ai, to: .ai, in: d).joined(separator: "\n"), now: now) }
        return d.lines
    }

    // MARK: Файл

    public static func load(lebase: URL) -> State {
        guard let data = try? Data(contentsOf: lebase.appendingPathComponent(FirstRun.relativePath)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let v = obj["weeklyReview"], let raw = try? JSONSerialization.data(withJSONObject: v) else { return State() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(State.self, from: raw)) ?? State()
    }

    /// Пише ключ `weeklyReview`; минулі «Відкласти» викидає.
    public static func save(_ s: State, lebase: URL, now: Date = Date()) {
        var s = s
        s.snoozed = s.snoozed.filter { $0.value > now }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let raw = try? enc.encode(s), let v = try? JSONSerialization.jsonObject(with: raw) else { return }
        LocalFile.update(lebase: lebase) { $0["weeklyReview"] = v }
    }
}
