import Foundation

/// Скільки використано з лімітів підписки Claude — з події `rate_limit_event` у stream-json `claude -p`
/// (`{"type":"rate_limit_event","rate_limit_info":{…,"unifiedWindows":{"five_hour":{"utilization":0.21,"resetsAt":…},"seven_day":{…}}}}`).
/// Події лежать у записах запусків `.lebase/runs/*.jsonl`; беремо останню на профіль (`CLAUDE_CONFIG_DIR`), ходи через API-ключ — ні.
/// Показ — блок ліміту в меню menu bar (OUT-02b, `outside-window.md`): заголовок профілю, смужки «5 год» / «тиждень».
public struct ClaudeUsage: Equatable, Sendable {
    public struct Window: Equatable, Sendable {
        /// 0…1.
        public var utilization: Double
        public var resetsAt: Date?
        public init(utilization: Double, resetsAt: Date?) { self.utilization = utilization; self.resetsAt = resetsAt }
        /// «21%».
        public var percent: String { "\(Int((min(max(utilization, 0), 1) * 100).rounded()))%" }
    }

    public var fiveHour: Window?
    public var sevenDay: Window?
    /// allowed / allowed_warning / rejected.
    public var status: String?
    /// Коли подію бачили (час запису запуску).
    public var observedAt: Date
    /// Профіль Claude; "" — типовий.
    public var configDir: String

    public init(fiveHour: Window?, sevenDay: Window?, status: String?, observedAt: Date, configDir: String) {
        self.fiveHour = fiveHour; self.sevenDay = sevenDay; self.status = status
        self.observedAt = observedAt; self.configDir = configDir
    }

    /// Вікно 5 годин: старші дані вже нічого не кажуть про поточне вікно.
    public static let freshFor: TimeInterval = 5 * 3600

    /// Розібрати рядок stream-json. nil — не `rate_limit_event` або без жодного вікна.
    public static func parse(line: String, observedAt: Date, configDir: String = "") -> ClaudeUsage? {
        guard line.contains("rate_limit_event"), let data = line.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              obj["type"] as? String == "rate_limit_event",
              let info = obj["rate_limit_info"] as? [String: Any] else { return nil }
        func window(_ d: Any?) -> Window? {
            guard let d = d as? [String: Any], let u = number(d["utilization"]) else { return nil }
            return Window(utilization: u, resetsAt: number(d["resetsAt"]).map { Date(timeIntervalSince1970: $0) })
        }
        let unified = info["unifiedWindows"] as? [String: Any]
        var five = window(unified?["five_hour"])
        var week = window(unified?["seven_day"])
        // Старіший вигляд події — одне вікно в корені (`rateLimitType` + `utilization`).
        if unified == nil, let u = number(info["utilization"]) {
            let w = Window(utilization: u, resetsAt: number(info["resetsAt"]).map { Date(timeIntervalSince1970: $0) })
            switch info["rateLimitType"] as? String {
            case "five_hour": five = w
            case "seven_day", "seven_day_opus", "seven_day_sonnet": week = w
            default: break
            }
        }
        guard five != nil || week != nil else { return nil }
        return ClaudeUsage(fiveHour: five, sevenDay: week, status: info["status"] as? String, observedAt: observedAt, configDir: configDir)
    }

    /// Остання подія в тексті запису запуску.
    public static func last(in text: String, observedAt: Date, configDir: String = "") -> ClaudeUsage? {
        for line in text.split(separator: "\n").reversed() where line.contains("rate_limit_event") {
            if let u = parse(line: String(line), observedAt: observedAt, configDir: configDir) { return u }
        }
        return nil
    }

    /// Чи показувати: дані не старші за вікно 5 годин і вікно 5 годин ще не скинулось.
    public func isFresh(now: Date = Date()) -> Bool {
        guard now.timeIntervalSince(observedAt) < Self.freshFor else { return false }
        if let r = fiveHour?.resetsAt, r <= now { return false }
        return fiveHour != nil || sevenDay.map { ($0.resetsAt ?? .distantFuture) > now } == true
    }

    /// «Ліміт Claude · 5 год 21% · тиждень 65%»; `profile` — коротка назва профілю, коли їх кілька.
    public func title(profile: String? = nil, now: Date = Date()) -> String {
        var parts = ["Ліміт Claude" + (profile.map { " · \($0)" } ?? "")]
        if let f = fiveHour { parts.append("5 год \(f.percent)") }
        if let w = sevenDay, (w.resetsAt ?? .distantFuture) > now { parts.append("тиждень \(w.percent)") }
        return parts.joined(separator: " · ")
    }

    /// «5 год — до 18:40 · тиждень — до пт 09:00».
    public func resets(now: Date = Date(), calendar: Calendar = .local) -> String? {
        var parts: [String] = []
        if let d = fiveHour?.resetsAt, d > now { parts.append("5 год — до \(Self.when(d, now: now, calendar: calendar))") }
        if let d = sevenDay?.resetsAt, d > now { parts.append("тиждень — до \(Self.when(d, now: now, calendar: calendar))") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Чи близько до межі (≥ 80% у будь-якому вікні) — тоді рядок жовтий.
    public var isNearLimit: Bool {
        [fiveHour, sevenDay].compactMap { $0?.utilization }.contains { $0 >= 0.8 } || status == "allowed_warning" || status == "rejected"
    }

    /// «18:40» сьогодні, «завтра 09:00», далі — «пт 09:00».
    static func when(_ d: Date, now: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute, .weekday], from: d)
        let hm = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        if calendar.isDate(d, inSameDayAs: now) { return hm }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(d, inSameDayAs: t) { return "завтра \(hm)" }
        let names = ["нд", "пн", "вт", "ср", "чт", "пт", "сб"]
        return "\(names[((c.weekday ?? 1) - 1) % 7]) \(hm)"
    }

    /// Останні події на профіль з записів запусків: свіжі, лише підписка, новіші зверху.
    /// `files` — (вміст, час зміни, запис) уже прочитаних файлів; читає аппка (`latest(lebase:)`).
    public static func latest(_ files: [(text: String, modified: Date, record: AgentRunRecord?)], now: Date = Date()) -> [ClaudeUsage] {
        var byProfile: [String: ClaudeUsage] = [:]
        for f in files where f.record?.apiKey != true {
            let dir = f.record?.configDir ?? ""
            guard let u = last(in: f.text, observedAt: f.modified, configDir: dir) else { continue }
            if let had = byProfile[dir], had.observedAt >= u.observedAt { continue }
            byProfile[dir] = u
        }
        return byProfile.values.filter { $0.isFresh(now: now) }.sorted { $0.observedAt > $1.observedAt }
    }

    /// Прочитати останні `limit` записів запусків, свіжіших за вікно 5 годин (за часом зміни файла).
    public static func latest(lebase: URL, limit: Int = 30, now: Date = Date()) -> [ClaudeUsage] {
        let dir = AgentRuns.dir(lebase: lebase)
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        var files: [(text: String, modified: Date, record: AgentRunRecord?)] = []
        for name in names.filter({ $0.hasSuffix(".jsonl") }).sorted(by: >).prefix(limit) {
            let url = dir.appendingPathComponent(name)
            guard let m = (try? fm.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date,
                  now.timeIntervalSince(m) < freshFor,
                  let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            files.append((text, m, AgentRuns.load(url: url)))
        }
        return latest(files, now: now)
    }

    private static func number(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }
}

// MARK: - OUT-02b · блок ліміту в меню menu bar

/// Рівень заповнення смужки: зелений < 80 %, жовтий від 80 %, червоний — вичерпано.
public enum LimitLevel: Equatable, Sendable {
    case ok, near, exhausted
    public init(fraction: Double) { self = fraction >= 1 ? .exhausted : fraction >= 0.8 ? .near : .ok }
}

extension ClaudeUsage.Window {
    /// Частка для смужки, 0…1.
    public var fraction: Double { min(max(utilization, 0), 1) }
    public var level: LimitLevel { LimitLevel(fraction: utilization) }
}

extension ClaudeUsage {
    /// Вікно тижня, якщо воно ще діє (після скидання дані вже не про поточний тиждень).
    public func week(now: Date = Date()) -> Window? {
        guard let w = sevenDay, (w.resetsAt ?? .distantFuture) > now else { return nil }
        return w
    }

    /// Вичерпано: 100 % у будь-якому вікні або CLI вже відмовив (`rejected`).
    public func isExhausted(now: Date = Date()) -> Bool {
        status == "rejected" || fiveHour?.level == .exhausted || week(now: now)?.level == .exhausted
    }

    /// Вікно, що впирається: тиждень — коли вичерпано саме його, інакше 5 год (немає — тиждень).
    public func blockingWindow(now: Date = Date()) -> (name: String, window: Window)? {
        if let w = week(now: now), w.level == .exhausted, fiveHour?.level != .exhausted { return ("тиждень", w) }
        if let f = fiveHour { return ("5 год", f) }
        return week(now: now).map { ("тиждень", $0) }
    }

    /// Праворуч у заголовку: «скинеться о 18:00» / «скинеться завтра 09:00» / «скинеться пт 09:00».
    public func resetLabel(now: Date = Date(), calendar: Calendar = .local) -> String? {
        guard let d = blockingWindow(now: now)?.window.resetsAt, d > now else { return nil }
        return "скинеться " + Self.at(d, now: now, calendar: calendar)
    }

    /// Ліворуч у заголовку. Один профіль — «Ліміт Claude · Max»; кілька — «olena@acme.dev · Max · Робота»
    /// (акаунт або коротка назва профілю, підписка, сфери, що йдуть цим профілем).
    public static func header(several: Bool, profileName: String, account: String?, plan: String?, spheres: [String]) -> String {
        let plan = plan == "API-ключ" ? nil : plan
        guard several else { return (["Ліміт Claude"] + [plan].compactMap { $0 }).joined(separator: " · ") }
        let who = account.flatMap { $0.isEmpty ? nil : $0 } ?? profileName
        return ([who, plan].compactMap { $0 } + (spheres.isEmpty ? [] : [spheres.joined(separator: ", ")])).joined(separator: " · ")
    }

    /// Рядок стану в меню, поки агент на паузі через ліміт підписки: «На паузі до 15:00 — ліміт 5 год».
    /// `usage` — дані профілю, що вперся (якщо є): з них — яке саме вікно.
    public static func pauseLine(resetsAt: Date?, usage: ClaudeUsage?, now: Date = Date(), calendar: Calendar = .local) -> String {
        let which = usage?.blockingWindow(now: now).map { $0.name == "тиждень" ? "ліміт тижня" : "ліміт 5 год" } ?? "ліміт підписки"
        guard let d = resetsAt ?? usage?.blockingWindow(now: now)?.window.resetsAt, d > now else { return "На паузі — \(which)" }
        return "На паузі до \(when(d, now: now, calendar: calendar)) — \(which)"
    }

    /// «о 18:00» сьогодні, інакше — як `when` («завтра 09:00», «пт 09:00»).
    static func at(_ d: Date, now: Date, calendar: Calendar) -> String {
        calendar.isDate(d, inSameDayAs: now) ? "о " + when(d, now: now, calendar: calendar) : when(d, now: now, calendar: calendar)
    }
}

extension AgentBudget {
    /// Скільки витрачено через API-ключ цього календарного місяця, $ (OUT-02b «цей місяць · $84.10»).
    public static func spentThisMonth(_ records: [AgentRunRecord], now: Date = Date(), calendar: Calendar = .current) -> Double {
        var seen: Set<String> = []
        return records.filter {
            $0.apiKey == true && calendar.isDate($0.startedAt, equalTo: now, toGranularity: .month) && seen.insert($0.id).inserted
        }.compactMap(\.costUSD).reduce(0, +)
    }

    /// Префікс імен записів запусків цього місяця (`.lebase/runs/2026-11-…jsonl`) — щоб не читати старші.
    public static func monthPrefix(_ now: Date = Date(), calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month], from: now)
        return String(format: "%04d-%02d-", c.year ?? 0, c.month ?? 0)
    }

    /// Смужка «сьогодні» з API-ключем: частка денного ліміту; без ліміту — nil (смужки немає).
    public static func fraction(spent: Double, limit: Double) -> Double? {
        limit > 0 ? min(max(spent / limit, 0), 1) : nil
    }

    /// «ліміт $20 / день», «ліміт $7.50 / день»; 0 — «без ліміту».
    public static func limitLabel(_ limit: Double) -> String {
        guard limit > 0 else { return "без ліміту" }
        return "ліміт " + (limit.rounded() == limit ? "$\(Int(limit))" : usd(limit)) + " / день"
    }
}
