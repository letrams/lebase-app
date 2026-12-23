import Foundation

/// Вбудоване джерело «Календар» (SET-03p / SET-03q, 20.11): події Календаря macOS (усі акаунти, додані в системі —
/// Google, Exchange, iCloud) через EventKit, лише читання. Аппка показує зустрічі на «Сьогодні» одразу, не чекаючи
/// Збору: події з EventKit замінюють `calendar.json` для показу (файл Збору лишається запасним). Логіка без EventKit —
/// тут; читання подій — `MacCalendarStore` в аппці.
public enum MacCalendar {
    public static let horizons = [2, 7, 14]
    /// Події з Календаря macOS для Збору (контекст): аппка пише перед прогоном, лише локально (gitignored).
    public static let zvodkaPath = ".lebase/calendar-mac.json"

    /// Зустрічі сьогодні з файлу (для «Мітів»): дата сьогодні.
    public static func today(_ f: CalendarFile?, now: Date = Date()) -> [CalendarFile.Event] {
        let d = DateFormats.isoDay.string(from: now)
        return f?.days.first { $0.date == d }?.events ?? []
    }

    /// Нотатка міту до події: та сама дата і назва міту містить назву події (або навпаки), без регістру.
    public static func matches(_ e: CalendarFile.Event, meetingTitle: String, meetingDate: String, day: String) -> Bool {
        guard meetingDate == day else { return false }
        let a = e.title.lowercased(), b = meetingTitle.lowercased()
        return !a.isEmpty && (a.contains(b) || b.contains(a))
    }

    /// `config.calendar`: що брати і куди. Ключ календаря — «акаунт/назва» (ідентифікатори EventKit різні на різних Mac).
    public struct Config: Codable, Equatable, Sendable {
        public var enabled: Bool = true
        /// Наперед, днів: 2 / 7 / 14.
        public var days: Int = 7
        /// Лише де я учасник чи організатор (події без учасників — мої).
        public var onlyMine: Bool = true
        /// Цілоденні — рядком «сьогодні: …» (`Day.note`), не подією.
        public var allDayAsNote: Bool = false
        /// Посилання на дзвінок і учасники — у міт.
        public var details: Bool = true
        /// Брати в Збір як контекст.
        public var inZvodka: Bool = true
        public var calendars: [Cal] = []

        public struct Cal: Codable, Equatable, Sendable {
            public var key: String
            public var enabled: Bool
            /// Код сфери; nil — без сфери.
            public var sphere: String?
            public init(key: String, enabled: Bool, sphere: String? = nil) { self.key = key; self.enabled = enabled; self.sphere = sphere }
        }

        public init() {}

        enum CodingKeys: String, CodingKey { case enabled, days, onlyMine = "only_mine", allDayAsNote = "all_day_as_note", details, inZvodka = "in_zvodka", calendars }

        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            enabled = (try? c.decodeIfPresent(Bool.self, forKey: .enabled)) ?? true
            days = (try? c.decodeIfPresent(Int.self, forKey: .days)) ?? 7
            onlyMine = (try? c.decodeIfPresent(Bool.self, forKey: .onlyMine)) ?? true
            allDayAsNote = (try? c.decodeIfPresent(Bool.self, forKey: .allDayAsNote)) ?? false
            details = (try? c.decodeIfPresent(Bool.self, forKey: .details)) ?? true
            inZvodka = (try? c.decodeIfPresent(Bool.self, forKey: .inZvodka)) ?? true
            calendars = (try? c.decodeIfPresent([Cal].self, forKey: .calendars)) ?? []
        }

        /// Чи брати календар: явний вибір людини, інакше — типово (підписки й «Дні народження» — ні).
        public func takes(_ c: CalendarInfo) -> Bool {
            calendars.first { $0.key == c.key }?.enabled ?? c.takenByDefault
        }
        public func sphere(_ c: CalendarInfo) -> String? { calendars.first { $0.key == c.key }?.sphere }
    }

    /// Календар з EventKit без EventKit: для сторінки джерела і відбору.
    public struct CalendarInfo: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case regular, subscription, birthdays, holidays }
        public let title: String
        /// «olena@acme.com · Google», «iCloud», «Контакти».
        public let account: String
        public let kind: Kind
        /// Колір календаря з Календаря macOS («#3B82F6») — крапкою в списку календарів (SET-03p).
        public var color: String?
        public var key: String { account + "/" + title }
        public var id: String { key }
        public init(title: String, account: String, kind: Kind, color: String? = nil) {
            self.title = title; self.account = account; self.kind = kind; self.color = color
        }
        public var takenByDefault: Bool { kind == .regular }
    }

    /// Подія з EventKit без EventKit.
    public struct Event: Equatable, Sendable {
        public let uid: String          // iCalUID — щоб не дублювати однакові події з різних акаунтів
        public let title: String
        public let start: Date
        public let end: Date
        public let allDay: Bool
        public let calendarKey: String
        /// У події є учасники, і я серед них (прийняв / під питанням / ще не відповів) або організатор.
        public let mine: Bool
        public let hasAttendees: Bool
        public let declined: Bool
        /// Учасники, крім мене (імʼя або пошта) — для модулів (MOD-32 «хто»).
        public let people: [String]
        /// Посилання на дзвінок (URL події або перше Zoom / Meet / Teams з місця чи опису) і опис — для «Зустрічей».
        public var link: String? = nil
        public var about: String? = nil
        public init(uid: String, title: String, start: Date, end: Date, allDay: Bool, calendarKey: String,
                    mine: Bool, hasAttendees: Bool, declined: Bool = false, people: [String] = []) {
            self.uid = uid; self.title = title; self.start = start; self.end = end; self.allDay = allDay
            self.calendarKey = calendarKey; self.mine = mine; self.hasAttendees = hasAttendees; self.declined = declined
            self.people = people
        }
    }

    /// Події → `CalendarFile` у форматі Збору: сьогодні + `days` наперед; цілоденні — у `note`; без дублів за iCalUID;
    /// відхилені — ні; «лише мої» — події з учасниками, де мене немає, відкидаються.
    public static func file(events: [Event], calendars: [CalendarInfo], config: Config, now: Date,
                            calendar: Calendar = .current) -> CalendarFile {
        let byKey = Dictionary(calendars.map { ($0.key, $0) }, uniquingKeysWith: { a, _ in a })
        var seen = Set<String>()
        let taken = events.filter { e in
            guard let c = byKey[e.calendarKey], config.takes(c), !e.declined else { return false }
            if config.onlyMine, e.hasAttendees, !e.mine { return false }
            return seen.insert(e.uid).inserted
        }.sorted { $0.start < $1.start }
        let start = calendar.startOfDay(for: now)
        var days: [CalendarFile.Day] = []
        for n in 0..<max(1, config.days) {
            guard let d = calendar.date(byAdding: .day, value: n, to: start),
                  let next = calendar.date(byAdding: .day, value: 1, to: d) else { continue }
            let today = taken.filter { $0.start < next && $0.end > d }
            let timed = today.filter { !$0.allDay || !config.allDayAsNote }.filter { $0.start >= d || !$0.allDay }
            let notes = config.allDayAsNote ? today.filter(\.allDay).map(\.title) : []
            let evs = timed.filter { $0.start >= d }.map { e in
                CalendarFile.Event(time: e.allDay ? nil : DateFormats.HHmm.string(from: e.start), title: e.title,
                                   project: byKey[e.calendarKey].flatMap(config.sphere),
                                   // «посилання на дзвінок і учасники — у міт» вимкнено — модулям лише час і назва.
                                   people: config.details && !e.people.isEmpty ? e.people : nil,
                                   link: config.details ? e.link : nil, about: config.details ? e.about : nil)
            }
            days.append(.init(date: DateFormats.isoDay.string(from: d), note: notes.isEmpty ? nil : notes.joined(separator: ", "), events: evs))
        }
        return CalendarFile(generated_at: DateFormats.iso8601.string(from: now), days: days)
    }

    /// MAIN-05d (21.11): поточна подія дня — остання, що вже почалась, якщо від початку не минуло години і наступна ще не почалась.
    public static func nowIndex(_ events: [CalendarFile.Event], at now: Date, calendar: Calendar = .local) -> Int? {
        let starts = events.map { minutes($0.time) }
        let m = calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now)
        guard let i = starts.indices.last(where: { starts[$0].map { $0 <= m } ?? false }), let s = starts[i], m - s < 60 else { return nil }
        if i + 1 < starts.count, let n = starts[i + 1], n <= m { return nil }
        return i
    }

    /// Подія вже минула (почалась понад годину тому) — коли поточної немає.
    public static func isPast(_ e: CalendarFile.Event, at now: Date, calendar: Calendar = .local) -> Bool {
        guard let s = minutes(e.time) else { return false }
        return calendar.component(.hour, from: now) * 60 + calendar.component(.minute, from: now) - s >= 60
    }

    static func minutes(_ t: String?) -> Int? {
        guard let t, t.count == 5, let h = Int(t.prefix(2)), let m = Int(t.suffix(2)) else { return nil }
        return h * 60 + m
    }

    /// Посилання на дзвінок: явний URL події (http/https), інакше перше посилання Zoom / Meet / Teams / Webex з місця чи опису.
    public static func callLink(url: String?, location: String?, notes: String?) -> String? {
        if let u = url, u.hasPrefix("https://") || u.hasPrefix("http://") { return u }
        let hosts = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "whereby.com", "around.co"]
        for text in [location, notes].compactMap({ $0 }) {
            let det = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
            for m in det?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? [] {
                guard let u = m.url, u.scheme == "https" || u.scheme == "http", let h = u.host?.lowercased() else { continue }
                if hosts.contains(where: { h == $0 || h.hasSuffix("." + $0) }) { return u.absoluteString }
            }
        }
        return nil
    }

    /// Опис події для модулів: без посилань на дзвінок і зайвих порожніх рядків, до 300 символів.
    public static func about(_ notes: String?) -> String? {
        guard let n = notes else { return nil }
        let lines = n.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.contains("zoom.us/") && !$0.contains("meet.google.com/") && !$0.contains("teams.microsoft.com/") && !$0.hasPrefix("─") && !$0.hasPrefix("-::") }
        let t = lines.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? nil : String(t.prefix(300))
    }

    /// Учасник для людей: імʼя, інакше пошта з `mailto:`; ресурси (переговорки) і порожні — ні.
    public static func person(name: String?, url: String?, isRoom: Bool) -> String? {
        guard !isRoom else { return nil }
        if let n = name?.trimmingCharacters(in: .whitespaces), !n.isEmpty, !n.contains("@") { return n }
        let mail = (url ?? name ?? "").replacingOccurrences(of: "mailto:", with: "").trimmingCharacters(in: .whitespaces)
        return mail.contains("@") ? mail : nil
    }

    /// Скільки подій у файлі (для рядка «14 подій на 7 днів · 3 календарі»).
    public static func count(_ f: CalendarFile) -> Int { f.days.reduce(0) { $0 + $1.events.count } }
}
