import Foundation

/// Коротка давність для правої колонки рядків (MAIN-06d): «2 хв», «14:03», «вчора», «чт», «02.11».
public enum ShortAge {
    static let weekdays = ["нд", "пн", "вт", "ср", "чт", "пт", "сб"]

    /// «Нещодавні»: до години — хвилини, сьогодні — час, вчора, цей тиждень — день тижня, далі — дата.
    public static func label(_ d: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let s = now.timeIntervalSince(d)
        if s < 60 { return "щойно" }
        if s < 3600 { return "\(Int(s / 60)) хв" }
        if calendar.isDate(d, inSameDayAs: now) { return DateFormats.HHmm.string(from: d) }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)).day ?? 99
        if days == 1 { return "вчора" }
        if days > 1 && days < 7 { return weekdays[calendar.component(.weekday, from: d) - 1] }
        return DateFormats.ddMM.string(from: d)
    }

    /// Коміти файлу: сьогодні — час, інакше дата.
    public static func commitLabel(_ d: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        calendar.isDate(d, inSameDayAs: now) ? DateFormats.HHmm.string(from: d) : DateFormats.ddMM.string(from: d)
    }
}
