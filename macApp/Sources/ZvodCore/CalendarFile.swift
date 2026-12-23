import Foundation

/// .lebase/calendar.json — пише /zvodka, аппка лише читає. Формат задає цей файл.
public struct CalendarFile: Codable, Sendable {
    public struct Event: Codable, Hashable, Sendable {
        public var time: String?
        public var title: String
        public var project: String?
        /// MOD-32 (20.11): учасники, крім мене, — лише з Календаря macOS (Збір їх не пише); імена або пошта.
        public var people: [String]?
        /// Посилання на дзвінок і опис події — лише з Календаря macOS (21.11).
        public var link: String?
        public var about: String?
        public init(time: String?, title: String, project: String?, people: [String]? = nil, link: String? = nil, about: String? = nil) {
            self.time = time; self.title = title; self.project = project; self.people = people; self.link = link; self.about = about
        }
    }
    public struct Day: Codable, Hashable, Sendable {
        public var date: String       // yyyy-MM-dd
        public var note: String?      // «вихідний», «відпустка»
        public var events: [Event]
        public init(date: String, note: String?, events: [Event]) { self.date = date; self.note = note; self.events = events }
    }
    public var generated_at: String?
    public var days: [Day]
    public init(generated_at: String?, days: [Day]) { self.generated_at = generated_at; self.days = days }

    public var generatedAt: Date? { generated_at.flatMap { DateFormats.iso8601.date(from: $0) } }

    public static func load(lebase: URL) -> CalendarFile? {
        let url = Lebase(root: lebase).calendarFile
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(CalendarFile.self, from: data)
    }
}

/// Який день показує блок «Календар» на «Сьогодні» (MAIN-01, today.md).
public struct CalendarPick: Equatable, Sendable {
    /// Початок вибраного дня.
    public var date: Date
    /// yyyy-MM-dd
    public var iso: String
    public var isToday: Bool
    /// День із файлу; nil — у `calendar.json` такого дня немає (Збір пише лише сьогодні і завтра).
    public var day: CalendarFile.Day?
}

extension CalendarFile {
    /// Сьогодні — якщо це робочий день (Пн–Пт, не «вихідний / відпустка» без подій у файлі) і остання подія ще не почалась
    /// (або подій із часом немає). Інакше — наступний Пн–Пт.
    /// Примітка дня означає вихідний: «вихідний», «відпустка», «свято», «лікарняний». Інша примітка («у дорозі») — ні.
    public static func isDayOff(note: String?) -> Bool {
        let n = (note ?? "").lowercased()
        return ["вихідн", "відпуст", "свят", "лікарнян", "day off", "vacation", "holiday"].contains { n.contains($0) }
    }

    public func pick(now: Date = Date(), calendar: Calendar = .local) -> CalendarPick {
        let today = calendar.startOfDay(for: now)
        let iso = { (d: Date) -> String in
            let c = calendar.dateComponents([.year, .month, .day], from: d)
            return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
        }
        func day(_ d: Date) -> Day? { days.first { $0.date == iso(d) } }
        func weekday(_ d: Date) -> Bool { !calendar.isDateInWeekend(d) }

        let t = day(today)
        let offDay = t.map { Self.isDayOff(note: $0.note) && $0.events.isEmpty } ?? false
        let minutesNow = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        let starts = (t?.events ?? []).compactMap { e -> Int? in
            guard let p = e.time?.split(separator: ":").compactMap({ Int($0) }), p.count == 2 else { return nil }
            return p[0] * 60 + p[1]
        }
        let over = starts.max().map { $0 <= minutesNow } ?? false
        if weekday(today), !offDay, !over {
            return CalendarPick(date: today, iso: iso(today), isToday: true, day: t)
        }
        var next = calendar.date(byAdding: .day, value: 1, to: today) ?? today
        while !weekday(next) { next = calendar.date(byAdding: .day, value: 1, to: next) ?? next }
        return CalendarPick(date: next, iso: iso(next), isToday: false, day: day(next))
    }
}

/// .claude/skills/zvodka/state.json — стан скіла; аппка його не редагує.
public struct ZvodkaState: Codable, Sendable {
    public var since: String?
    public var ran_at: String?

    public var ranAt: Date? { ran_at.flatMap { DateFormats.iso8601.date(from: $0) } }

    public static func load(lebase: URL) -> ZvodkaState? {
        let url = Lebase(root: lebase).zvodkaState
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ZvodkaState.self, from: data)
    }
}
