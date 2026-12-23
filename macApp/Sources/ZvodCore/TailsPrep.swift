import Foundation

/// Фонова підготовка хвостів (MAIN-02h / MAIN-02i, 20.11): агент сам, до N хвостів на день, готує «Зараз» — чернетку,
/// контекст, кроки — у треді хвоста тією ж сесією. Усередині бази — сам; назовні — нічого без «так» (конституція,
/// `AgentExternal`). Налаштування — Налаштування → Агент → «Хвости» (UserDefaults, локально для Mac); стан —
/// `.lebase/local.json` → `tailsPrep` (не в git). Позначка в треді — meta відповіді «✦ підготував».
public enum TailsPrep {
    /// Meta відповіді агента в треді: за нею тред показує картку «✦ АГЕНТ ПІДГОТУВАВ».
    public static let mark = "✦ підготував"
    /// Скільки хвилин триває зустріч, якщо календар дає лише початок.
    public static let meetingMinutes = 50

    public enum When: String, CaseIterable, Codable, Sendable {
        case night, meetings, any
        public var title: String {
            switch self { case .night: return "вночі"; case .meetings: return "поки я на зустрічі"; case .any: return "будь-коли" }
        }
    }

    public struct Settings: Codable, Equatable, Sendable {
        /// 0 — вимкнено (типово з 30.11, скорочення: фонове — лише якщо людина ввімкнула); 3 або 5 на день.
        public var limit: Int = 0
        public var when: When = .meetings
        /// Бюджет на день з API-ключем; з підпискою — частина ліміту, на паузі ліміту — не готуємо.
        public var budgetUSD: Double = 1
        public init() {}
        public static let limits = [0, 3, 5]
        public static func limitTitle(_ n: Int) -> String { n == 0 ? "вимкнено" : n == 3 ? "до 3 на день" : "до \(n)" }
    }

    /// Одна підготовка: тред, текст хвоста, коли, скільки коштувала (з API-ключем).
    public struct Entry: Codable, Equatable, Sendable {
        public var thread: String
        public var task: String
        public var at: Date
        public var costUSD: Double?
        public var seen: Bool
        public init(thread: String, task: String, at: Date, costUSD: Double? = nil, seen: Bool = false) {
            self.thread = thread; self.task = task; self.at = at; self.costUSD = costUSD; self.seen = seen
        }
    }

    public struct State: Codable, Equatable, Sendable {
        public var entries: [Entry] = []
        /// «Відкинути»: нормалізований текст хвоста → рядок задачі, яким він був. Поки рядок той самий — знову не готуємо.
        public var dismissed: [String: String] = [:]
        public init() {}
    }

    /// Що знаємо про тред хвоста, щоб вирішити, чи його чіпати.
    public struct ThreadInfo: Equatable, Sendable {
        public var busy: Bool          // агент працює чи в черзі
        public var mineRecently: Bool  // людина писала в тред за останню добу — «не чіпаю»
        public init(busy: Bool = false, mineRecently: Bool = false) { self.busy = busy; self.mineRecently = mineRecently }
    }

    // MARK: Коли можна

    /// Вікно часу: вночі — 0:00–6:00; «поки на зустрічі» — від початку події календаря сьогодні до +50 хв; будь-коли — так.
    public static func inWindow(_ when: When, now: Date, meetingStarts: [Date], calendar: Calendar = .current) -> Bool {
        switch when {
        case .any: return true
        case .night: return (0..<6).contains(calendar.component(.hour, from: now))
        case .meetings:
            return meetingStarts.contains { s in now >= s && now < s.addingTimeInterval(Double(meetingMinutes) * 60) }
        }
    }

    /// Початки сьогоднішніх подій з `calendar.json` («10:30»).
    public static func meetingStarts(_ file: CalendarFile?, now: Date, calendar: Calendar = .current) -> [Date] {
        guard let file else { return [] }
        let day = DateFormats.isoDay.string(from: now)
        guard let d = file.days.first(where: { $0.date == day }) else { return [] }
        return d.events.compactMap { e in
            guard let time = e.time else { return nil }
            let p = time.split(separator: ":").compactMap { Int($0) }
            guard p.count == 2 else { return nil }
            return calendar.date(bySettingHour: p[0], minute: p[1], second: 0, of: now)
        }
    }

    public static func today(_ s: State, now: Date, calendar: Calendar = .current) -> [Entry] {
        s.entries.filter { calendar.isDate($0.at, inSameDayAs: now) }
    }

    public static func spentToday(_ s: State, now: Date, calendar: Calendar = .current) -> Double {
        today(s, now: now, calendar: calendar).compactMap(\.costUSD).reduce(0, +)
    }

    /// Хто чекає перегляду: підготовлено і тред ще не відкривали.
    public static func unseen(_ s: State) -> [Entry] { s.entries.filter { !$0.seen } }

    // MARK: Що готувати

    /// Наступний хвіст: перший з «Зараз», де агент щось може (`can`), тред вільний, людина в ньому не пише, його ще не
    /// готували за останні 3 дні і не відкинули з тим самим рядком. nil — нічого.
    public static func next(picks: [TailsNow.Pick], state: State, info: (TaskItem) -> ThreadInfo,
                            now: Date = Date()) -> (item: TaskItem, assist: TailsAssist)? {
        for p in picks {
            guard let a = p.can.first else { continue }
            let i = info(p.item)
            if i.busy || i.mineRecently { continue }
            let key = PriorityFile.normalize(p.item.text)
            if state.dismissed[key] == p.item.rawLine { continue }
            if state.entries.contains(where: { PriorityFile.normalize($0.task) == key && now.timeIntervalSince($0.at) < 3 * 86400 }) { continue }
            return (p.item, a)
        }
        return nil
    }

    /// Чи можна зараз запускати ще одну: увімкнено, не вичерпано N на день, бюджет з ключем, вікно часу.
    public static func allowed(_ settings: Settings, state: State, apiKey: Bool, now: Date, meetingStarts: [Date],
                               calendar: Calendar = .current) -> Bool {
        guard settings.limit > 0, today(state, now: now, calendar: calendar).count < settings.limit else { return false }
        if apiKey, spentToday(state, now: now, calendar: calendar) >= settings.budgetUSD { return false }
        return inWindow(settings.when, now: now, meetingStarts: meetingStarts, calendar: calendar)
    }

    /// Повідомлення агенту в тред: дія з «✦ Можу» + вимога першим рядком сказати, що зробив і на що спирався.
    public static func prompt(_ a: TailsAssist) -> String {
        """
        [підготовка] Людина зараз зайнята — підготуй цей хвіст заздалегідь, щоб їй лишилось переглянути. \(a.prompt)
        Перший рядок відповіді — «Що зробив і на що спирався: …» одним реченням. Нічого не надсилай і не змінюй назовні; \
        якщо треба надіслати — блок ```external``` чернеткою, людина вирішить.
        """
    }

    // MARK: Файл

    public static func load(lebase: URL) -> State {
        guard let data = try? Data(contentsOf: lebase.appendingPathComponent(FirstRun.relativePath)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let v = obj["tailsPrep"], let raw = try? JSONSerialization.data(withJSONObject: v) else { return State() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(State.self, from: raw)) ?? State()
    }

    /// Пише лише ключ `tailsPrep` у `.lebase/local.json`; записи старші 14 днів викидає.
    public static func save(_ s: State, lebase: URL, now: Date = Date()) {
        var s = s
        s.entries = s.entries.filter { now.timeIntervalSince($0.at) < 14 * 86400 }
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let raw = try? enc.encode(s), let v = try? JSONSerialization.jsonObject(with: raw) else { return }
        LocalFile.update(lebase: lebase) { $0["tailsPrep"] = v }
    }
}

/// `.lebase/local.json` — локальний для Mac стан аппки в базі (gitignored): `firstRun`, `tailsPrep`.
public enum LocalFile {
    /// Читає об'єкт, дає змінити, пише атомарно. Теки бази немає — нічого.
    public static func update(lebase: URL, _ change: (inout [String: Any]) -> Void) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: lebase.path) else { return }
        let url = lebase.appendingPathComponent(FirstRun.relativePath)
        var obj = (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        change(&obj)
        guard let out = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? out.write(to: url, options: .atomic)
    }
}
