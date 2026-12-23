import Foundation

/// `.lebase/priority.json` — у якому порядку робити хвости, на думку агента. Пише агент (`/zvodka` або
/// «Попросити агента» у «Хвостах»), аппка лише читає. Формат задає цей файл:
///
///     {"generated_at": "2026-11-07T09:05:00+02:00",
///      "items": [{"task": "<текст задачі з tasks.md до дужки з джерелом>", "project": "work", "why": "дедлайн пн, чекає Максим"}]}
///
/// Порядок `items` — порядок, у якому робити (перший — зараз).
public struct PriorityFile: Codable, Sendable, Equatable {
    public struct Entry: Codable, Hashable, Sendable {
        public var task: String
        public var project: String?
        public var why: String?
        /// MAIN-02h «✦ Можу»: що агент справді може для цього хвоста — id з `TailsAssist.all` (1–3).
        public var can: [String]?
        public init(task: String, project: String? = nil, why: String? = nil, can: [String]? = nil) {
            self.task = task; self.project = project; self.why = why; self.can = can
        }
    }
    public var generated_at: String?
    public var items: [Entry]

    public init(generated_at: String? = nil, items: [Entry]) {
        self.generated_at = generated_at; self.items = items
    }

    public var generatedAt: Date? { generated_at.flatMap { DateFormats.iso8601.date(from: $0) } }

    public static func load(lebase: URL) -> PriorityFile? {
        guard let data = try? Data(contentsOf: Lebase(root: lebase).priorityFile) else { return nil }
        return try? JSONDecoder().decode(PriorityFile.self, from: data)
    }

    /// Місце задачі у пораді (0 — перша) і пояснення; nil — агент її не оцінював.
    /// Збіг — за нормалізованим текстом: агент може обрізати текст або лишити хвіст рядка, тож досить префікса в будь-який бік
    /// (від 12 символів, щоб короткий рядок не чіплявся до всього). Кожен пункт поради бере одну задачу — першу за порядком файлу.
    public func ranks(for items: [TaskItem]) -> [String: (rank: Int, why: String?)] {
        var out: [String: (Int, String?)] = [:]
        let keys = items.map { (id: $0.id, key: Self.normalize($0.text)) }
        for (rank, e) in self.items.enumerated() {
            let k = Self.normalize(Self.stripSource(e.task))
            guard !k.isEmpty else { continue }
            let hit = keys.first { c in
                guard out[c.id] == nil, !c.key.isEmpty else { return false }
                if c.key == k { return true }
                let (short, long) = c.key.count < k.count ? (c.key, k) : (k, c.key)
                return short.count >= 12 && long.hasPrefix(short)
            }
            if let h = hit { out[h.id] = (rank, e.why?.trimmingCharacters(in: .whitespaces).nilIfEmpty) }
        }
        return out
    }

    /// MAIN-40 «нова»: задачі, яких порада ще не бачила — у ній їх немає, а дата в дужках не раніша за день поради
    /// (без дати поради — будь-яка, якої в пораді немає, не старша за 2 дні). Їм місце внизу секції з міткою «нова».
    public func fresh(_ items: [TaskItem], ranks: [String: (rank: Int, why: String?)], now: Date = Date(), calendar: Calendar = .local) -> Set<String> {
        let since = generated_at.flatMap { DateFormats.iso8601.date(from: $0) }.map { calendar.startOfDay(for: $0) }
            ?? calendar.date(byAdding: .day, value: -2, to: calendar.startOfDay(for: now))!
        return Set(items.filter { i in
            guard i.isOpen, ranks[i.id] == nil, let d = i.sourceDate(now: now) else { return false }
            return d >= since
        }.map(\.id))
    }

    /// «✦ Можу» для будь-якого хвоста поради (не лише «Зараз»): `can` його пункту.
    public func assists(for item: TaskItem) -> [TailsAssist] {
        guard let r = ranks(for: [item])[item.id] else { return [] }
        return TailsAssist.chips(items[r.rank].can)
    }

    /// MAIN-02h / MAIN-01f «Зараз»: перші `limit` (3–5) хвостів поради, що є серед `items` (відкриті, видимі), у порядку поради.
    public func now(for items: [TaskItem], limit: Int = TailsNow.limit) -> [TailsNow.Pick] {
        let open = items.filter(\.isOpen)
        let r = ranks(for: open)
        return open.compactMap { i in r[i.id].map { (i, $0.rank, $0.why) } }
            .sorted { $0.1 < $1.1 }
            .prefix(limit)
            .map { TailsNow.Pick(item: $0.0, why: $0.2, can: TailsAssist.chips(self.items[$0.1].can)) }
    }

    /// Агент інколи копіює рядок цілком: відрізати « (дд.мм, …)» і все після.
    static func stripSource(_ s: String) -> String {
        guard let r = s.range(of: #"\s\(\d{1,2}\.\d{1,2}[,)]"#, options: .regularExpression) else { return s }
        return String(s[..<r.lowerBound])
    }

    public static func normalize(_ s: String) -> String {
        var t = s.lowercased()
        if t.hasPrefix("- [ ] ") { t.removeFirst(6) }
        t = t.replacingOccurrences(of: #"[*`_~]"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"[’ʼ']"#, with: "'", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return t.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".;:")))
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}


/// «Зараз» (MAIN-02h, MAIN-01f): 3–5 хвостів за порадою агента — секція над сферами в Хвостах і блок на «Сьогодні».
public enum TailsNow {
    public static let limit = 5
    public struct Pick: Equatable, Sendable {
        public let item: TaskItem
        public let why: String?
        public let can: [TailsAssist]
    }
}

/// «✦ Можу» (MAIN-02h): що агент може зробити для хвоста всередині — чернетка, контекст, кроки, оцінка. Назовні — нічого
/// без «так» (конституція і `AgentExternal`). Клік — повідомлення в тред хвоста тією ж сесією.
public struct TailsAssist: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let prompt: String

    public static let draft = TailsAssist(id: "draft", title: "чернетка відповіді",
        prompt: "Підготуй чернетку відповіді для цього хвоста: кому, що саме, коротко. Спирайся на базу (міти, треди, Jira, нотатки); у кінці — одним рядком, на що спирався. Нічого не надсилай.")
    public static let context = TailsAssist(id: "context", title: "зібрати контекст",
        prompt: "Збери контекст для цього хвоста з бази: що вже відомо, хто причетний, що вирішили, що блокує — коротким списком з посиланнями на файли. У кінці — що я маю зробити першим.")
    public static let steps = TailsAssist(id: "steps", title: "розбити на кроки",
        prompt: "Розбий цей хвіст на 3–6 конкретних кроків, кожен — дія на 15–60 хв; познач, які можеш зробити сам усередині бази.")
    public static let estimate = TailsAssist(id: "estimate", title: "оцінити",
        prompt: "Оціни цей хвіст: скільки часу, що невідомо, які ризики — коротко, з тим, на що спирався.")

    public static let all: [TailsAssist] = [draft, context, steps, estimate]

    /// Ідентифікатори з `priority.json` → відомі дії, без повторів, до трьох.
    public static func chips(_ ids: [String]?) -> [TailsAssist] {
        var out: [TailsAssist] = []
        for id in ids ?? [] {
            if let a = all.first(where: { $0.id == id.trimmingCharacters(in: .whitespaces).lowercased() }), !out.contains(a) { out.append(a) }
        }
        return Array(out.prefix(3))
    }
}
