import Foundation

/// «Зараз» на «Сьогодні» без поради агента (колишнє «Горить», MAIN-01f, today.md): які відкриті хвости показати і скільки.
/// Налаштування — `TodayLayout.Block.options` блоку `tails` (⚙, MAIN-08a): deadline/asks/waiting/ai = "1"|"0", max, projects all|focus.
public struct BurnRule: Equatable, Sendable {
    public static let defaultMax = 5
    /// «чекає: хто» горить, лише якщо рядок не чіпали понад стільки днів.
    public static let waitingDays = 3
    /// Дедлайн горить, якщо він раніше за сьогодні + стільки днів (тобто ≤ 2 дні вперед).
    public static let deadlineDays = 3

    public var deadline: Bool
    public var asks: Bool
    public var waiting: Bool
    public var ai: Bool
    public var max: Int
    public var focusOnly: Bool

    public init(deadline: Bool = true, asks: Bool = true, waiting: Bool = true, ai: Bool = true, max: Int = BurnRule.defaultMax, focusOnly: Bool = false) {
        self.deadline = deadline; self.asks = asks; self.waiting = waiting; self.ai = ai; self.max = max; self.focusOnly = focusOnly
    }

    public init(options: [String: String]?) {
        let o = options ?? [:]
        func on(_ k: String) -> Bool { (o[k] ?? "1") == "1" }
        self.init(deadline: on("deadline"), asks: on("asks"), waiting: on("waiting"), ai: on("ai"),
                  max: Swift.max(1, Int(o["max"] ?? "") ?? Self.defaultMax), focusOnly: o["projects"] == "focus")
    }

    /// Чи горить задача. `asking` — тред задачі в стані «агент питає» (стан тредів знає лише аппка).
    public func matches(_ item: TaskItem, asking: Bool, now: Date = Date(), calendar: Calendar = .local) -> Bool {
        guard item.isOpen else { return false }
        if deadline, let d = item.deadline {
            let soon = calendar.date(byAdding: .day, value: Self.deadlineDays, to: calendar.startOfDay(for: now)) ?? now
            if d.isOverdue || (d.date.map { $0 < soon } ?? true) { return true }
        }
        if asks, asking { return true }
        if waiting, item.waitingLong(now: now, calendar: calendar) != nil { return true }
        if ai, item.isAI { return true }
        return false
    }

    /// Одним списком: групи (секції) в порядку файлу, всередині — за дедлайном (без дедлайну — в кінці, порядок файлу);
    /// ліміт `max` — через усі групи.
    public func select(_ groups: [[TaskItem]], asking: (TaskItem) -> Bool, now: Date = Date(), calendar: Calendar = .local) -> [TaskItem] {
        var out: [TaskItem] = []
        for g in groups {
            let hit = g.filter { matches($0, asking: asking($0), now: now, calendar: calendar) }
            out += Self.byDeadline(hit)
            if out.count >= max { break }
        }
        return Array(out.prefix(max))
    }

    static func byDeadline(_ items: [TaskItem]) -> [TaskItem] {
        let far = Date.distantFuture
        return items.enumerated().sorted { a, b in
            let da = a.element.deadline?.date ?? far, db = b.element.deadline?.date ?? far
            return da != db ? da < db : a.offset < b.offset
        }.map(\.element)
    }
}

extension TaskItem {
    /// Коли рядок чіпали востаннє: дата з джерела «(30.10, …)» або найпізніший « — коментар дд.мм:» / « — AI дд.мм:».
    public func lastTouched(now: Date = Date(), calendar: Calendar = .local) -> Date? {
        let notes = (parts.comments + parts.aiNotes).compactMap { entry -> Date? in
            guard let m = entry.firstMatch(TaskItem.sourceDateRE), let d = Int(entry.substring(m.range(at: 1)) ?? ""),
                  let mo = Int(entry.substring(m.range(at: 2)) ?? "") else { return nil }
            return Self.pastDate(day: d, month: mo, now: now, calendar: calendar)
        }
        return (notes + [sourceDate(now: now)].compactMap { $0 }).max()
    }

    /// «чекає: хто», якщо рядок не чіпали понад `days` днів; без дати — nil (не знаємо, скільки чекає).
    public func waitingLong(now: Date = Date(), days: Int = BurnRule.waitingDays, calendar: Calendar = .local) -> String? {
        guard let who = waitingFor, let d = waitingDays(now: now, calendar: calendar), d > days else { return nil }
        return who
    }

    /// Скільки повних днів минуло від `lastTouched` до сьогодні.
    public func waitingDays(now: Date = Date(), calendar: Calendar = .local) -> Int? {
        guard let t = lastTouched(now: now, calendar: calendar) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: t), to: calendar.startOfDay(for: now)).day
    }

    /// Джерело без дати: «30.10, Slack DM Максим» → «Slack DM Максим»; лише дата — nil.
    public var sourceLabel: String? {
        guard let s = parts.source else { return nil }
        let rest = s.replacingOccurrences(of: #"^\d{1,2}\.\d{1,2}\s*,?\s*"#, with: "", options: .regularExpression).trimmed
        return rest.isEmpty ? nil : rest
    }

    static func pastDate(day: Int, month: Int, now: Date, calendar: Calendar) -> Date? {
        guard let date = calendar.date(from: DateComponents(year: calendar.component(.year, from: now), month: month, day: day)) else { return nil }
        return date > now ? calendar.date(byAdding: .year, value: -1, to: date) : date
    }
}
