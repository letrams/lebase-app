import Foundation

/// Дедлайн, витягнутий з тексту задачі. У tasks.md структурованого поля немає —
/// дедлайни живуть у словах: «обіцяв у пн», «навчання вт 3.11 15:00», «до кінця року».
public struct DeadlineHint: Hashable, Sendable {
    public let label: String
    public let date: Date?
    public let isOverdue: Bool
}

public enum DeadlineDetector {
    static let weekdayNumbers: [String: Int] = ["нд": 1, "пн": 2, "вт": 3, "ср": 4, "чт": 5, "пт": 6, "сб": 7]
    static let weekdayAlt = "пн|вт|ср|чт|пт|сб|нд"
    static let tail = #"(?=$|[\s,.;:)!?—])"#

    /// «вт 3.11», «до 31.10», «дедлайн 5.11»
    static let dateRE = NSRegularExpression(#"(?:^|[\s(])(?<!з )(?<!із )(?:"# + weekdayAlt + #"|до|дедлайн|deadline)\s+(\d{1,2})\.(\d{1,2})"# + tail)
    /// «у пн», «в пн», «до пт», «на ср», «обіцяв у пн»
    static let weekdayRE = NSRegularExpression(#"(?:^|[\s(])(?<!з )(?:до|у|в|на)\s+("# + weekdayAlt + ")" + tail)
    static let bareWeekdayRE = NSRegularExpression(#"(?:^|[\s(])обіцяв\s+("# + weekdayAlt + ")" + tail)
    static let periodRE = NSRegularExpression(#"до кінця (дня|тижня|місяця|року)"#)
    static let todayRE = NSRegularExpression(#"(?:^|[\s(])(сьогодні|протягом години|до вечора)"# + tail)
    static let tomorrowRE = NSRegularExpression(#"(?:^|[\s(])(завтра)"# + tail)

    public static func detect(in text: String, now: Date = Date(), calendar: Calendar = .local) -> DeadlineHint? {
        let today = calendar.startOfDay(for: now)
        func hint(_ label: String, _ date: Date?) -> DeadlineHint {
            DeadlineHint(label: label, date: date, isOverdue: date.map { $0 < today } ?? false)
        }

        if let m = text.firstMatch(dateRE), let d = text.substring(m.range(at: 1)), let mo = text.substring(m.range(at: 2)),
           let day = Int(d), let month = Int(mo), (1...31).contains(day), (1...12).contains(month) {
            let date = resolve(day: day, month: month, now: now, calendar: calendar)
            return hint(String(format: "%d.%02d", day, month), date)
        }
        for re in [weekdayRE, bareWeekdayRE] {
            if let m = text.firstMatch(re), let wd = text.substring(m.range(at: 1)), let n = weekdayNumbers[wd] {
                let date = calendar.nextDate(after: today.addingTimeInterval(-1), matching: DateComponents(weekday: n), matchingPolicy: .nextTime)
                return hint(wd, date)
            }
        }
        if let m = text.firstMatch(periodRE), let what = text.substring(m.range(at: 1)) {
            let date: Date?
            switch what {
            case "дня": date = today
            case "тижня": date = calendar.dateInterval(of: .weekOfYear, for: now).map { $0.end.addingTimeInterval(-1) }
            case "місяця": date = calendar.dateInterval(of: .month, for: now).map { $0.end.addingTimeInterval(-1) }
            case "року": date = calendar.dateInterval(of: .year, for: now).map { $0.end.addingTimeInterval(-1) }
            default: date = nil
            }
            return hint("до кінця \(what)", date.map { calendar.startOfDay(for: $0) })
        }
        if text.firstMatch(todayRE) != nil { return hint("сьогодні", today) }
        if text.firstMatch(tomorrowRE) != nil { return hint("завтра", calendar.date(byAdding: .day, value: 1, to: today)) }
        return nil
    }

    /// d.mm без року: той рік, у якому дата не далі ніж ~2 місяці в минулому.
    static func resolve(day: Int, month: Int, now: Date, calendar: Calendar) -> Date? {
        let year = calendar.component(.year, from: now)
        guard let d = calendar.date(from: DateComponents(year: year, month: month, day: day)) else { return nil }
        if d < now.addingTimeInterval(-60 * 86400) {
            return calendar.date(from: DateComponents(year: year + 1, month: month, day: day))
        }
        return d
    }
}

/// MAIN-40 «Нагадування»: у день дедлайну — сповіщення (від 9:00, раз на день на задачу, одним сповіщенням на всі).
/// Дедлайн — той самий, що бейдж (`TaskItem.deadline`, з тексту); `sent` — ключ задачі → день, коли вже сказали (UserDefaults).
public enum DeadlineNotice {
    public static let fromHour = 9

    public static func key(_ item: TaskItem) -> String { PriorityFile.normalize(item.text) }

    /// Відкриті задачі (не «не моє») з дедлайном сьогодні, про які сьогодні ще не казали.
    public static func due(_ items: [TaskItem], sent: [String: String], now: Date = Date(), calendar: Calendar = .local) -> [TaskItem] {
        guard calendar.component(.hour, from: now) >= fromHour else { return [] }
        let today = DateFormats.isoDay.string(from: now)
        return items.filter { i in
            guard i.isOpen, !i.isNotMine, let d = i.deadline?.date, calendar.isDate(d, inSameDayAs: now) else { return false }
            return sent[key(i)] != today
        }
    }

    /// «Сьогодні дедлайн» · «Підготувати план релізу» / «3 задачі: …; …; …».
    public static func text(_ items: [TaskItem]) -> (title: String, body: String) {
        if items.count == 1 { return ("Сьогодні дедлайн", items[0].text) }
        let list = items.prefix(3).map(\.text).joined(separator: "; ") + (items.count > 3 ? " і ще \(items.count - 3)" : "")
        return ("Сьогодні дедлайн · \(items.count) \(items.count < 5 ? "задачі" : "задач")", list)
    }

    /// Записати сказане сьогодні; старіші за тиждень — геть.
    public static func mark(_ items: [TaskItem], in sent: [String: String], now: Date = Date()) -> [String: String] {
        let today = DateFormats.isoDay.string(from: now)
        let weekAgo = DateFormats.isoDay.string(from: now.addingTimeInterval(-7 * 86400))
        var out = sent.filter { $0.value >= weekAgo }
        for i in items { out[key(i)] = today }
        return out
    }
}
