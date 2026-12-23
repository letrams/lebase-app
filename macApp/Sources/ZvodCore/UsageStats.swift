import Foundation

/// Статистика використання (SET-01b, `docs/specs/settings.md` → «Використання»): лише цей Mac, лише цифри.
///
/// Файл `.lebase/stats.json` (gitignored, як `runs/`): те, чого з логів не відновити, — час у вікні по розділах,
/// відкриття і звідки, ⌥Space. Розмови з агентом і прогони Збору не дублюються — рахуються на льоту з
/// `.lebase/runs/*.jsonl` і `.lebase/zvodka/*.json`.
///
/// ```json
/// {"version": 1,
///  "days": {"2026-11-08": {"active_seconds": 2580, "sections": {"today": 1060, "tails": 560, "module:english": 90},
///                          "opens": {"right_cmd": 6, "menu_bar": 2, "notification": 1}, "quick": 14, "quick_seconds": 21}}}
/// ```
/// Ключ розділу — лише ідентифікатор вкладки (`today`, `tails`…) або `module:<id>`; шляхів, назв файлів і текстів
/// тут не буває (`sectionKey` відкидає все інше), тож приватне `me/med` у статистику не потрапляє навіть назвою.
public struct UsageStats: Codable, Equatable, Sendable {
    public static let version = 1
    public static let relativePath = ".lebase/stats.json"
    /// Скільки днів зберігати (екран показує тиждень; запас — на «місяць» і порівняння).
    public static let keepDays = 92
    /// Простій довший — не рахується як час у Lebase.
    public static let idleLimit: TimeInterval = 120

    public enum OpenSource: String, Codable, CaseIterable, Sendable {
        case rightCommand = "right_cmd", menuBar = "menu_bar", notification, hotkey, other
        public var title: String {
            switch self {
            case .rightCommand: return "правий ⌘"
            case .menuBar: return "menu bar"
            case .notification: return "сповіщення"
            case .hotkey: return "⌥⇧L"
            case .other: return "інше"
            }
        }
    }

    public struct Day: Codable, Equatable, Sendable {
        public var active: Double = 0
        public var sections: [String: Double] = [:]
        public var opens: [String: Int] = [:]
        public var quick: Int = 0
        public var quickSeconds: Double = 0

        public init() {}

        public var isActive: Bool { active > 0 || quick > 0 || opens.values.contains { $0 > 0 } }
        public var openCount: Int { opens.values.reduce(0, +) }

        enum CodingKeys: String, CodingKey {
            case active = "active_seconds", sections, opens, quick, quickSeconds = "quick_seconds"
        }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            active = try c.decodeIfPresent(Double.self, forKey: .active) ?? 0
            sections = try c.decodeIfPresent([String: Double].self, forKey: .sections) ?? [:]
            opens = try c.decodeIfPresent([String: Int].self, forKey: .opens) ?? [:]
            quick = try c.decodeIfPresent(Int.self, forKey: .quick) ?? 0
            quickSeconds = try c.decodeIfPresent(Double.self, forKey: .quickSeconds) ?? 0
        }
    }

    public var version: Int
    public var days: [String: Day]

    public init(days: [String: Day] = [:]) { self.version = Self.version; self.days = days }

    enum CodingKeys: String, CodingKey { case version, days }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? Self.version
        days = try c.decodeIfPresent([String: Day].self, forKey: .days) ?? [:]
    }

    // MARK: - Запис

    public static func dayKey(_ date: Date, calendar: Calendar = .local) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Ключ розділу: вбудована вкладка (`today`, `tails`…) або `module:<id>`. Будь-що інше (шлях, текст) — nil.
    public static func sectionKey(_ raw: String) -> String? {
        let ok = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-_")
        func plain(_ s: Substring) -> Bool { !s.isEmpty && s.count <= 40 && s.unicodeScalars.allSatisfy(ok.contains) }
        if raw.hasPrefix("module:") { return plain(raw.dropFirst(7)) ? raw : nil }
        return plain(Substring(raw)) ? raw : nil
    }

    /// Секунди у вікні: `idle` — скільки триває простій зараз; довший за `idleLimit` — інтервал не рахується.
    public mutating func addActive(_ seconds: Double, section: String, idle: TimeInterval = 0, at date: Date, calendar: Calendar = .local) {
        guard seconds > 0, seconds < 3600, idle < Self.idleLimit else { return }
        let k = Self.dayKey(date, calendar: calendar)
        var d = days[k] ?? Day()
        d.active += seconds
        if let s = Self.sectionKey(section) { d.sections[s, default: 0] += seconds }
        days[k] = d
    }

    public mutating func addOpen(_ source: OpenSource, at date: Date, calendar: Calendar = .local) {
        let k = Self.dayKey(date, calendar: calendar)
        days[k, default: Day()].opens[source.rawValue, default: 0] += 1
    }

    /// Одне відкриття ⌥Space-панелі і скільки вона була відкрита (довше за 10 хв — забута, рахуємо лише раз).
    public mutating func addQuick(seconds: Double, at date: Date, calendar: Calendar = .local) {
        let k = Self.dayKey(date, calendar: calendar)
        var d = days[k] ?? Day()
        d.quick += 1
        if seconds > 0, seconds < 600 { d.quickSeconds += seconds }
        days[k] = d
    }

    /// Старші за `keepDays` — геть.
    public mutating func prune(now: Date, calendar: Calendar = .local) {
        guard let edge = calendar.date(byAdding: .day, value: -Self.keepDays, to: now) else { return }
        let cut = Self.dayKey(edge, calendar: calendar)
        days = days.filter { $0.key >= cut }
    }

    // MARK: - Файл

    public static func url(lebase: URL) -> URL { lebase.appendingPathComponent(relativePath) }

    public static func load(lebase: URL) -> UsageStats {
        guard let data = try? Data(contentsOf: url(lebase: lebase)),
              let s = try? JSONDecoder().decode(UsageStats.self, from: data) else { return UsageStats() }
        return s
    }

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try e.encode(self)
    }

    public func save(lebase: URL) throws {
        let u = Self.url(lebase: lebase)
        guard FileManager.default.fileExists(atPath: lebase.path) else { return }   // стару (перенесену) базу файлом статистики не відтворюємо
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: u, options: .atomic)
    }
}

/// Тиждень для екрана SET-01b: пн…нд поточного тижня (пояс Mac), середні — на активний день.
public struct UsageWeek: Equatable, Sendable {
    public struct Bar: Equatable, Sendable {
        public var label: String
        public var minutes: Int
        public var future: Bool
    }
    public struct Section: Equatable, Sendable {
        public var key: String
        public var seconds: Double
        public var days: Int
    }

    public var start: Date
    /// Днів тижня до сьогодні включно.
    public var elapsed: Int
    public var activeDays: Int
    /// Минулі дні без жодної активності (сьогодні сюди не входить).
    public var missed: [String]
    public var minutesPerDay: Int
    public var opensPerDay: Int
    public var opensBySource: [(source: UsageStats.OpenSource, perDay: Int)]
    public var bars: [Bar]
    /// Час по розділах, найбільші зверху.
    public var sections: [Section]
    public var quickPerDay: Int
    public var quickAvgSeconds: Double
    public var quickSeconds: Double

    public static func == (a: UsageWeek, b: UsageWeek) -> Bool {
        a.start == b.start && a.elapsed == b.elapsed && a.activeDays == b.activeDays && a.missed == b.missed
            && a.minutesPerDay == b.minutesPerDay && a.opensPerDay == b.opensPerDay && a.bars == b.bars && a.sections == b.sections
            && a.opensBySource.map(\.source) == b.opensBySource.map(\.source) && a.opensBySource.map(\.perDay) == b.opensBySource.map(\.perDay)
            && a.quickPerDay == b.quickPerDay && a.quickAvgSeconds == b.quickAvgSeconds
    }

    public var isEmpty: Bool { activeDays == 0 }
    public var totalSeconds: Double { sections.map(\.seconds).reduce(0, +) }

    static let weekdays = ["пн", "вт", "ср", "чт", "пт", "сб", "нд"]

    public static func make(_ stats: UsageStats, now: Date, calendar: Calendar = .local) -> UsageWeek {
        var cal = calendar; cal.firstWeekday = 2
        let today = cal.startOfDay(for: now)
        let start = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        var bars: [Bar] = [], missed: [String] = []
        var active = 0, elapsed = 0, seconds = 0.0, opens = 0, quick = 0, quickSec = 0.0
        var bySource: [String: Int] = [:]
        var sec: [String: (Double, Int)] = [:]
        for i in 0..<7 {
            let date = cal.date(byAdding: .day, value: i, to: start)!
            let future = date > today
            let d = stats.days[UsageStats.dayKey(date, calendar: cal)]
            bars.append(Bar(label: weekdays[i], minutes: Int(((d?.active ?? 0) / 60).rounded()), future: future))
            if future { continue }
            elapsed += 1
            guard let d, d.isActive else { if date < today { missed.append(weekdays[i]) }; continue }
            active += 1
            seconds += d.active; opens += d.openCount; quick += d.quick; quickSec += d.quickSeconds
            for (k, v) in d.opens { bySource[k, default: 0] += v }
            for (k, v) in d.sections where v > 0 { let o = sec[k] ?? (0, 0); sec[k] = (o.0 + v, o.1 + 1) }
        }
        let n = Double(max(active, 1))
        let sources = UsageStats.OpenSource.allCases.compactMap { s -> (source: UsageStats.OpenSource, perDay: Int)? in
            guard let v = bySource[s.rawValue], v > 0 else { return nil }
            return (s, max(1, Int((Double(v) / n).rounded())))
        }.sorted { $0.perDay > $1.perDay }
        return UsageWeek(start: start, elapsed: elapsed, activeDays: active, missed: missed,
                         minutesPerDay: Int((seconds / n / 60).rounded()), opensPerDay: Int((Double(opens) / n).rounded()),
                         opensBySource: sources, bars: bars,
                         sections: sec.map { Section(key: $0.key, seconds: $0.value.0, days: $0.value.1) }
                            .sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.key < $1.key },
                         quickPerDay: Int((Double(quick) / n).rounded()), quickAvgSeconds: quick > 0 ? quickSec / Double(quick) : 0,
                         quickSeconds: quickSec)
    }

    /// Рядок «На що йде час» (SET-01b).
    public struct Row: Equatable, Sendable {
        public var title: String
        public var share: Double
        public var detail: String
    }

    /// Великі розділи окремо (частка від 5 %), далі ⌥Space, модулі одним рядком (з назвами — лише на цьому Mac),
    /// дрібні вбудовані — разом («Міти, База · разом 3 %»).
    public func rows(conversations: Int, title: (String) -> String, moduleTitle: (String) -> String) -> [Row] {
        let total = totalSeconds
        guard total > 0 else { return [] }
        func pct(_ v: Double) -> String { let p = Int((v * 100).rounded()); return v > 0 && p == 0 ? "<1 %" : "\(p) %" }
        func days(_ s: Section) -> String { s.days >= activeDays ? "щодня" : "\(s.days) \(Plural.uk(s.days, "день", "дні", "днів"))" }
        let builtins = sections.filter { !$0.key.hasPrefix("module:") }
        let modules = sections.filter { $0.key.hasPrefix("module:") }
        var out: [Row] = []
        var small: [Section] = []
        for s in builtins {
            let share = s.seconds / total
            if share < 0.05, !out.isEmpty { small.append(s); continue }
            let tail = s.key == "agent" && conversations > 0
                ? "\(conversations) \(Plural.uk(conversations, "розмова", "розмови", "розмов"))" : days(s)
            out.append(Row(title: title(s.key), share: share, detail: "\(pct(share))\(out.isEmpty ? " часу" : "") · \(tail)"))
        }
        if quickPerDay > 0 {
            let avg = max(1, Int(quickAvgSeconds.rounded()))
            out.append(Row(title: "⌥Space", share: quickSeconds / (total + quickSeconds),
                           detail: "\(quickPerDay) \(Plural.uk(quickPerDay, "раз", "рази", "разів")) на день · ≈ \(avg) с"))
        }
        if !modules.isEmpty {
            let share = modules.map(\.seconds).reduce(0, +) / total
            let names = modules.map { moduleTitle(String($0.key.dropFirst(7))) }.joined(separator: ", ")
            out.append(Row(title: "Модулі", share: share, detail: "\(names) · \(pct(share))"))
        }
        if small.count == 1, let s = small.first {
            out.append(Row(title: title(s.key), share: s.seconds / total, detail: "\(pct(s.seconds / total)) · \(days(s))"))
        } else if small.count > 1 {
            let share = small.map(\.seconds).reduce(0, +) / total
            out.append(Row(title: small.map { title($0.key) }.joined(separator: ", "), share: share, detail: "разом \(pct(share))"))
        }
        return out
    }
}

/// «Ділитися цифрами з розробниками» — що саме піде (SET-01b, «Показати, що саме піде»). Лише цифри й коди:
/// жодних текстів, назв задач, файлів, імен, назв чатів і модулів (модулі — однією сумою `modules`).
/// Відправки поки немає — це лише попередній перегляд.
public struct UsageShare: Encodable, Equatable, Sendable {
    public var app_version: String
    public var week: String
    public var active_days: Int
    public var minutes_per_day: Int
    public var opens_per_day: Int
    public var minutes_by_section: [String: Int]
    public var zvodka_runs: Int
    public var cost_usd: Double
    public var accepted_share: Double?
    public var error_codes: [String: Int]
    /// MAIN-02i (21.11): хвостів закрито за тиждень і скільки з них — з агентом (тред `<!-- t:… -->` або «— AI дд.мм:» у рядку).
    public var tails_closed: Int? = nil
    public var tails_closed_with_agent: Int? = nil
    /// SET-14e (26.11): локальна модель по видах — лише числа (`LocalModelStats.share`); вимкнена чи без рішень — немає.
    public var local_model: [String: LocalModelShare]? = nil

    /// Закриті за тиждень `[start, start + 7 днів)` з tasks.md: (усі, з агентом).
    public static func closedTails(_ doc: TasksDocument, weekStart: Date, calendar: Calendar = .local) -> (all: Int, withAgent: Int) {
        let end = calendar.date(byAdding: .day, value: 7, to: weekStart) ?? weekStart
        let from = UsageStats.dayKey(weekStart, calendar: calendar), to = UsageStats.dayKey(end, calendar: calendar)
        let closed = doc.items.filter { $0.kind == .done && ($0.closedDate.map { $0 >= from && $0 < to } ?? false) }
        let agent = closed.filter { $0.rawLine.contains("<!-- t:") || !$0.parts.aiNotes.isEmpty }
        return (closed.count, agent.count)
    }

    public static let builtinKeys: Set<String> = ["today", "tails", "agent", "meetings", "base", "board"]

    /// `zvodka` — прогони Збору тижня (зі статусом і вартістю), `findings` — статуси знахідок тижня.
    /// `modules` — «і які модулі використовую» (SET-14): модулі з коробки — `module:<id>` (дефіс → «_», як вимагає бекенд),
    /// свої — однією сумою `module:own`, без назв; вимкнено — усі модулі однією сумою `modules`, як раніше.
    public static func make(week: UsageWeek, version: String, records: [AgentRunRecord],
                            findings: [ZvodkaFinding.Status], modules: Bool = false, tasks: TasksDocument? = nil,
                            localModel: LocalModelStats? = nil, calendar: Calendar = .local) -> UsageShare {
        var mins: [String: Int] = [:]
        let boxed = Set(BuiltinModules.all.map(\.id))
        for s in week.sections {
            let k: String
            if builtinKeys.contains(s.key) { k = s.key }
            else if !modules { k = "modules" }
            else {
                let id = s.key.hasPrefix("module:") ? String(s.key.dropFirst(7)) : s.key
                k = boxed.contains(id) ? "module:" + id.replacingOccurrences(of: "-", with: "_") : "module:own"
            }
            mins[k, default: 0] += Int((s.seconds / 60).rounded())
        }
        let end = calendar.date(byAdding: .day, value: 7, to: week.start) ?? week.start
        let inWeek = records.filter { $0.startedAt >= week.start && $0.startedAt < end }
        var errors: [String: Int] = [:]
        for r in inWeek where r.status == .error { errors[errorCode(r.resultText ?? ""), default: 0] += 1 }
        let accepted = findings.filter { $0 == .accepted || $0 == .applied }.count
        let decided = accepted + findings.filter { $0 == .rejected }.count
        let zv = inWeek.filter(\.kind.isZvodka)
        var share = UsageShare(app_version: version, week: UsageStats.dayKey(week.start, calendar: calendar),
                               active_days: week.activeDays, minutes_per_day: week.minutesPerDay, opens_per_day: week.opensPerDay,
                               minutes_by_section: mins, zvodka_runs: zv.count,
                               cost_usd: (inWeek.compactMap(\.costUSD).reduce(0, +) * 100).rounded() / 100,
                               accepted_share: decided > 0 ? (Double(accepted) / Double(decided) * 100).rounded() / 100 : nil,
                               error_codes: errors)
        if let lm = localModel?.share(modules: modules, builtin: boxed), !lm.isEmpty { share.local_model = lm }
        if let tasks {
            let c = closedTails(tasks, weekStart: week.start, calendar: calendar)
            share.tails_closed = c.all; share.tails_closed_with_agent = c.withAgent
        }
        return share
    }

    /// Код помилки без тексту: `network`, `login`, `api_key`, `claude_missing`, `limit_usage|credits|daily`, `other`.
    public static func errorCode(_ text: String) -> String {
        switch AgentLimit.detect(text) {
        case .usage: return "limit_usage"
        case .credits: return "limit_credits"
        case .auth: return "login"
        case .apiKey: return "api_key"
        case .daily, .dailyCost: return "limit_daily"
        case nil: break
        }
        switch AgentFailure.classify(text) {
        case .network: return "network"
        case .loginExpired: return "login"
        case .apiKeyInvalid: return "api_key"
        case .claudeMissing: return "claude_missing"
        case .other: return "other"
        }
    }

    public func json() -> String {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? e.encode(self)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }
}
