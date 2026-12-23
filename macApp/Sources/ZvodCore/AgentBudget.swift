import Foundation

/// Вартість одного ходу. CLI в `total_cost_usd` з `--resume` віддає накопичене за всю сесію (11.11: чотири ходи
/// однієї розмови — $0.28, $0.52, $0.59, $0.75, а сума по рахунку — $0.75, не $2.14), тож від числа CLI віднімаємо
/// те, що сесія вже коштувала на момент попереднього ходу.
public enum RunCost {
    /// `total` — число з CLI; `sessions` — сесія ходу і та, яку він продовжував; `earlier` — інші записи (будь-які).
    public static func turn(total: Double?, sessions: [String?], earlier: [AgentRunRecord]) -> Double? {
        guard let total else { return nil }
        let ids = Set(sessions.compactMap { $0 })
        guard !ids.isEmpty else { return total }
        let before = earlier.filter { r in r.sessionId.map(ids.contains) == true }
            .compactMap { $0.sessionCostUSD ?? $0.costUSD }.max() ?? 0
        // Менше за вже нараховане — сесію почато заново, число не накопичене.
        return total >= before ? total - before : total
    }
}

/// Денний ліміт Lebase (`agent.md`, SET-06 «Межі», ST-04): з підпискою — кількість запусків, з API-ключем — долари
/// (сума `costUSD` ходів через ключ за сьогодні з `.lebase/runs/*.jsonl`). Плюс оцінка вартості задачі для «Зараз через API-ключ · ~$0.40».
public enum AgentBudget {
    /// Скільки запусків почато сьогодні (усі види). Записи без повторів за `id` (живий запуск є і в історії, і серед активних).
    public static func runsToday(_ records: [AgentRunRecord], now: Date = Date(), calendar: Calendar = .current) -> Int {
        today(records, now: now, calendar: calendar).filter { $0.skipped != true }.count
    }

    /// Скільки витрачено сьогодні через API-ключ, $. Ходи на підписці (і старі записи без `apiKey`) не рахуються.
    public static func spentToday(_ records: [AgentRunRecord], now: Date = Date(), calendar: Calendar = .current) -> Double {
        today(records, now: now, calendar: calendar).filter { $0.apiKey == true }.compactMap(\.costUSD).reduce(0, +)
    }

    /// Чи впирається черга в денний ліміт. `runLimit` / `usdLimit` = 0 — без ліміту; `extra*` — «+10 на сьогодні» / «+$5 на сьогодні».
    public static func check(_ records: [AgentRunRecord], usesApiKey: Bool, runLimit: Int, usdLimit: Double,
                             extraRuns: Int = 0, extraUSD: Double = 0,
                             now: Date = Date(), calendar: Calendar = .current) -> AgentLimit? {
        if usesApiKey {
            guard usdLimit > 0 else { return nil }
            let spent = spentToday(records, now: now, calendar: calendar)
            let cap = usdLimit + extraUSD
            return spent >= cap ? .dailyCost(spent: spent, limit: cap) : nil
        }
        guard runLimit > 0 else { return nil }
        let used = runsToday(records, now: now, calendar: calendar)
        let cap = runLimit + extraRuns
        return used >= cap ? .daily(used: used, limit: cap) : nil
    }

    /// Оцінка вартості задачі: середнє `costUSD` останніх `last` завершених ходів того ж виду (`fileTag`). Немає даних — nil.
    public static func estimate(for kind: AgentJobKind, in records: [AgentRunRecord], last: Int = 10) -> Double? {
        var seen: Set<String> = []
        let costs = records
            .filter { $0.kind.fileTag == kind.fileTag && $0.status != .running && seen.insert($0.id).inserted }
            .sorted { $0.startedAt > $1.startedAt }
            .compactMap(\.costUSD).filter { $0 > 0 }
            .prefix(last)
        guard !costs.isEmpty else { return nil }
        return costs.reduce(0, +) / Double(costs.count)
    }

    /// «$0.40».
    public static func usd(_ v: Double) -> String { String(format: "$%.2f", v) }

    private static func today(_ records: [AgentRunRecord], now: Date, calendar: Calendar) -> [AgentRunRecord] {
        var seen: Set<String> = []
        return records.filter { calendar.isDate($0.startedAt, inSameDayAs: now) && seen.insert($0.id).inserted }
    }
}

/// Яким профілем Claude (`CLAUDE_CONFIG_DIR`) іде хід, і на який можна перемкнути задачу «Інший акаунт: work» (ST-04).
public enum AgentProfileRoute {
    /// Профіль ходу. Відповідь у сесію — тим профілем, яким сесію створено (записано в `configDir` першого ходу; "" — типовий),
    /// інакше CLI її не знайде; потім — разове «Інший акаунт» для цієї задачі; інакше — профіль сфери.
    /// `override`: nil — немає; `.some(nil)` — типовий профіль.
    public static func resolve(_ job: AgentJobKind, projectDir: String?, override: String?? = nil,
                               records: [AgentRunRecord] = []) -> String? {
        if let sid = job.resumeSessionId {
            if let d = AgentConversations.sessionOrigin(sid, in: records)?.configDir { return d.isEmpty ? nil : d }
            return projectDir
        }
        if let o = override { return o }
        return projectDir
    }

    /// На які профілі можна перемкнути задачу: усі налаштовані + типовий, крім поточного. Відповідь у сесію — нікуди.
    public static func alternatives(for job: AgentJobKind, current: String?, configured: [String]) -> [String?] {
        guard job.resumeSessionId == nil else { return [] }
        var all: [String?] = [nil]
        for d in configured.map(normalize).sorted() where !all.contains(d) { all.append(d) }
        let cur = current.map(normalize)
        return all.filter { $0 != cur }
    }

    /// «work» для `~/.claude-work`, «типовий» для типового профілю; інша папка — її назва.
    public static func shortName(_ dir: String?) -> String {
        guard let dir else { return "типовий" }
        let name = (normalize(dir) as NSString).lastPathComponent
        if name == ".claude" { return "типовий" }
        if name.hasPrefix(".claude-") { return String(name.dropFirst(".claude-".count)) }
        return name.hasPrefix(".") ? String(name.dropFirst()) : name
    }

    public static func normalize(_ d: String) -> String {
        let e = (d.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        return e.hasSuffix("/") && e.count > 1 ? String(e.dropLast()) : e
    }
}

/// SET-06 «Мій Claude · Claude Code 2.1, підписка Max» + бейдж «увійдено».
public enum ClaudeEngine {
    /// `claude --version` → «2.1.319 (Claude Code)» → «2.1.319».
    public static func parseVersion(_ stdout: String) -> String? {
        guard let r = stdout.range(of: #"\d+\.\d+(\.\d+)?"#, options: .regularExpression) else { return nil }
        return String(stdout[r])
    }

    /// «2.1.319» → «2.1» (як на макеті).
    public static func shortVersion(_ v: String) -> String {
        v.split(separator: ".").prefix(2).joined(separator: ".")
    }

    /// Підпис рядка «Мій Claude»; `latest` новіша за `version` — « · є нова: 2.2.0».
    public static func subtitle(found: Bool, version: String?, profile: ProfileAuth?, latest: String? = nil) -> String {
        guard found else { return "Claude Code не знайдено на цьому Mac" }
        var s = "Claude Code" + (version.map { " " + shortVersion($0) } ?? "")
        if let p = profile {
            if p.loggedIn == true, let plan = p.plan { s += plan == "API-ключ" ? ", API-ключ у профілі" : ", підписка \(plan)" }
        }
        if let latest, SemVer.isNewer(latest, than: version) { s += " · є нова: \(latest)" }
        return s
    }

    public enum Badge: Equatable, Sendable {
        case missing, checking, loggedIn, loggedOut, unknown
        public var title: String {
            switch self {
            case .missing: return "не знайдено"
            case .checking: return "перевіряю…"
            case .loggedIn: return "увійдено"
            case .loggedOut: return "не увійдено"
            case .unknown: return "знайдено"
            }
        }
    }

    public static func badge(found: Bool, profile: ProfileAuth?, checking: Bool) -> Badge {
        guard found else { return .missing }
        guard let p = profile else { return checking ? .checking : .unknown }
        switch p.loggedIn {
        case true?: return .loggedIn
        case false?: return .loggedOut
        case nil: return .unknown
        }
    }
}

/// ST-04a «Перейти на work до кінця сесії» (20.11): після ліміту підписки нові запуски, що йшли б вичерпаним профілем,
/// ідуть іншим — доки аппку не перезапущено (стан лише в памʼяті) або не настав час скидання ліміту (`until`).
/// Відповіді в уже початі розмови (`--resume`) лишаються на профілі, де розмову почато, — інакше CLI не знайде сесію.
/// Модулі й сфери з власним профілем це не зачіпає: підміняється лише профіль, що дорівнює вичерпаному.
public struct AgentSessionSwitch: Equatable, Sendable {
    /// Вичерпаний профіль: "" — типовий.
    public let from: String
    /// Куди: nil — типовий.
    public let to: String?
    /// Час скидання ліміту — тоді повертаємось самі.
    public let until: Date?

    public init(from: String?, to: String?, until: Date?) {
        self.from = from.map(AgentProfileRoute.normalize) ?? ""
        self.to = to.map(AgentProfileRoute.normalize)
        self.until = until
    }

    /// Профіль ходу після перемикання: `resolved` — що вийшло з `AgentProfileRoute.resolve` (nil — типовий).
    public func apply(_ resolved: String?, job: AgentJobKind) -> String? {
        guard job.resumeSessionId == nil else { return resolved }
        return (resolved.map(AgentProfileRoute.normalize) ?? "") == from ? to : resolved
    }

    public func expired(now: Date = Date()) -> Bool { until.map { now >= $0 } ?? false }

    /// «на work до 14:00».
    public func chip(time: (Date) -> String) -> String {
        "на \(AgentProfileRoute.shortName(to))" + (until.map { " до \(time($0))" } ?? "")
    }
}
