import Foundation

/// Нагадування модулів з коробки без відкритого вікна (20.11): раніше їх робив віджет, лише поки живий блок «Сьогодні».
/// Аппка щохвилини перевіряє сама (`AppModel.tickBuiltinReminders`) і показує сповіщення та спалах біля камери.
/// - «Зустрічі» (MOD-32): за `lead` хв до зустрічі дня, крім «Не готувати»; раз на зустріч; вимикається «Сповіщення перед зустріччю».
/// - «Тиждень» (MOD-31): у день і час з ⚙ (пт 16:00 / пн 9:00), раз на тиждень, якщо чернетки тижня ще немає.
public enum BuiltinReminders {
    public struct Meeting: Equatable, Sendable {
        /// Ключ «раз на зустріч»: дата, час, назва.
        public let key: String
        public let time: String
        public let title: String
        public let minutes: Int
        public var notifyTitle: String { "через \(minutes) хв: \(title)" }
        public static let body = "Що обіцяли минулого разу і відкрите з цими людьми — у «Зустрічах»"
    }

    static func string(_ v: SettingValue?) -> String? { if case .string(let s) = v { return s }; return nil }
    static func bool(_ v: SettingValue?) -> Bool? { if case .bool(let b) = v { return b }; return nil }

    /// Найближча зустріч, про яку час нагадати; nil — нема.
    public static func meeting(now: Date, calendar file: CalendarFile?, settings: [String: SettingValue], told: Set<String>,
                               calendar: Calendar = .local) -> Meeting? {
        guard bool(settings["notify"]) != false, let file else { return nil }
        let lead = Int((string(settings["lead"]) ?? "10").prefix { $0.isNumber }) ?? 10
        let skip = (string(settings["skip"]) ?? BuiltinModules.dailyWords).lowercased()
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 2 }
        let today = DateFormats.isoDay.string(from: now)
        guard let day = file.days.first(where: { $0.date == today }) else { return nil }
        let start = calendar.startOfDay(for: now)
        for e in day.events {
            guard let t = e.time, t.count == 5, let h = Int(t.prefix(2)), let m = Int(t.suffix(2)),
                  let at = calendar.date(bySettingHour: h, minute: m, second: 0, of: start) else { continue }
            let title = e.title.lowercased()
            if skip.contains(where: { title.contains($0) }) { continue }
            let mins = Int((at.timeIntervalSince(now) / 60).rounded(.up))
            let key = "\(today) \(t) \(e.title)"
            guard (0...lead).contains(mins), !told.contains(key) else { continue }
            return Meeting(key: key, time: t, title: e.title, minutes: mins)
        }
        return nil
    }

    /// «Тиждень»: ключ тижня чернетки («2026-W47»), якщо саме час нагадати; nil — ні.
    /// `day` з ⚙: «пт 16:00» — чернетка поточного тижня; «пн 9:00» — минулого. `last` — ключ, про який уже нагадали.
    public static func week(now: Date, settings: [String: SettingValue], last: String?, draftExists: (String) -> Bool,
                            calendar: Calendar = .local) -> String? {
        let setting = string(settings["day"]) ?? "пт 16:00"
        let monday = setting.lowercased().hasPrefix("пн")
        let hm = setting.split(separator: " ").last.map(String.init) ?? "16:00"
        let parts = hm.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        let wd = calendar.component(.weekday, from: now)   // 1 — нд, 2 — пн, 6 — пт
        guard wd == (monday ? 2 : 6) else { return nil }
        let start = calendar.startOfDay(for: now)
        guard let at = calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: start), now >= at else { return nil }
        let ref = monday ? calendar.date(byAdding: .day, value: -3, to: now) ?? now : now
        let key = isoWeek(ref)
        guard key != last, !draftExists(key) else { return nil }
        return key
    }

    public static let weekTitle = "Підсумок тижня"
    public static let weekBody = "Час зібрати чернетку — для себе, керівника чи клієнта"

    /// «2026-W47» — ISO-тиждень, як у файлах `week/`.
    public static func isoWeek(_ d: Date) -> String {
        var c = Calendar(identifier: .iso8601)
        c.timeZone = Calendar.local.timeZone
        let y = c.component(.yearForWeekOfYear, from: d), w = c.component(.weekOfYear, from: d)
        return String(format: "%04d-W%02d", y, w)
    }
}
