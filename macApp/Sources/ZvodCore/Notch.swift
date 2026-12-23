import Foundation

/// «Біля камери» (docs/specs/notch.md, OUT-10…OUT-10b): що показати біля вирізу / пігулкою, з яким пріоритетом і як довго.
/// Лише рішення над фактами; вікна, таймери й анімації — `NotchIndicator` в аппці.
public enum NotchMode: String, CaseIterable, Sendable {
    case off, asks, all

    /// UserDefaults `notchMode`; хто не вибирав — «лише питання агента».
    public init(stored: String?) { self = stored.flatMap(NotchMode.init(rawValue:)) ?? .asks }
}

/// Короткий спалах після запуску: готово / помилка (OUT-10), для Збору з новими — підсумок OUT-10a.
public struct NotchFlash: Equatable, Sendable {
    public enum Kind: String, Sendable { case done, error }
    public var kind: Kind
    /// «Збір · 4 нових», «агент: помилка».
    public var text: String
    public var zvodka: Bool
    /// Нових знахідок Збору (для OUT-10a «Збір завершився»); nil — не Збір.
    public var findings: Int?
    public var until: Date
    /// MOD-02b: id нового модуля, що зібрався і пройшов перевірку, — «Англійська готова · Увімкнути» при наведенні.
    public var module: String?
    /// MOD-32 (20.11): нагадування модуля («за 10 хв · Weekly Acme») — клік відкриває модуль; видно й у режимі «лише питання».
    public var reminder: String?

    public init(kind: Kind, text: String, zvodka: Bool = false, findings: Int? = nil, until: Date, module: String? = nil, reminder: String? = nil) {
        self.kind = kind; self.text = text; self.zvodka = zvodka; self.findings = findings; self.until = until; self.module = module
        self.reminder = reminder
    }

    public static let reminderDuration: TimeInterval = 60
    public static func reminder(module: String, text: String, at now: Date) -> NotchFlash {
        NotchFlash(kind: .done, text: text, until: now.addingTimeInterval(reminderDuration), reminder: module)
    }

    /// Чи можна розгорнути підсумок OUT-10a (є що переглянути).
    public var hasSummary: Bool { zvodka && kind == .done && (findings ?? 0) > 0 }

    /// MOD-02b: модуль зібрався — спалах «готово» з назвою; тримається, як підсумок Збору, щоб встигнути навести.
    public static func moduleReady(id: String, name: String, endedAt: Date) -> NotchFlash {
        NotchFlash(kind: .done, text: "\(name) готова", until: endedAt.addingTimeInterval(NotchLogic.summaryDuration), module: id)
    }

    /// Збір без нових (OUT-10e): замість спалаху «готово» — сірий рядок «Збір · нового немає» на 2 с.
    public var quiet: Bool { zvodka && kind == .done && findings == 0 }
}

/// MOD-02b: збірка модуля — назва, пройдено кроків з `ModuleBuild.total`, викликів агента (стовпчики), відколи.
public struct NotchBuild: Equatable, Sendable {
    public var name: String
    public var done: Int
    public var total: Int
    public var tools: Int
    public var since: Date
    public init(name: String, done: Int, total: Int = ModuleBuild.total, tools: Int, since: Date) {
        self.name = name; self.done = done; self.total = total; self.tools = tools; self.since = since
    }
}

/// Що зараз біля камери. nil — спокій (вікна немає).
public enum NotchPhase: Equatable, Sendable {
    /// Агент питає (тред з `??` або зовнішня дія на підтвердження).
    case asks
    /// Спалах «! агент: помилка».
    case error(NotchFlash)
    /// Збір іде: пройдено `done` з `total` джерел (total nil — невідомо скільки).
    case zvodka(done: Int, total: Int?)
    /// Агент працює з `since`.
    case working(since: Date)
    /// MOD-02b: агент збирає модуль — «везуть кубики».
    case building(NotchBuild)
    /// Спалах «готово» / «Збір · N нових».
    case done(NotchFlash)

    public var isAsks: Bool { self == .asks }
    public var flash: NotchFlash? {
        switch self {
        case .error(let f), .done(let f): return f
        default: return nil
        }
    }
}

/// Де малювати на конкретному екрані.
public enum NotchSurface: Equatable, Sendable {
    /// Виріз вбудованого екрана: знак ліворуч, текст праворуч по боках камери.
    case notch
    /// Без вирізу (зовнішній монітор, Mac без вирізу): пігулка під menu bar по центру (OUT-10b).
    case pill
    /// Нічого: зону вирізу тримає інша notch-аппка.
    case none
}

public enum NotchLogic {
    /// Спалах готово / помилка (OUT-10: «2–3 с»).
    public static let flashDuration: TimeInterval = 2.5
    /// «Збір · нового немає» — сірий рядок (OUT-10e: 2 с).
    public static let quietDuration: TimeInterval = 2
    /// Збір завершився з новими — стільки тримається, щоб встигнути навести (OUT-10a: «сама згортається за 6 с»).
    public static let summaryDuration: TimeInterval = 6
    /// Розгорнуте без наведення згортається за стільки (Esc і відведений курсор — одразу).
    public static let idleCollapse: TimeInterval = 6

    /// Пріоритет: питає → помилка → Збір іде → збірка модуля → агент працює → готово → нічого.
    /// `off` — нічого; `asks` — лише питання; `all` — усе. Прострочений спалах не рахується.
    public static func phase(mode: NotchMode, asking: Bool, flash: NotchFlash?, zvodka: (done: Int, total: Int?)?,
                             building: NotchBuild? = nil, workingSince: Date?, now: Date) -> NotchPhase? {
        guard mode != .off else { return nil }
        if asking { return .asks }
        let live = flash.flatMap { $0.until > now ? $0 : nil }
        if let f = live, f.reminder != nil { return .done(f) }   // MOD-32: нагадування — і в режимі «лише питання»
        guard mode == .all else { return nil }
        if let f = live, f.kind == .error { return .error(f) }
        if let z = zvodka { return .zvodka(done: z.done, total: z.total) }
        if let b = building { return .building(b) }
        if let s = workingSince { return .working(since: s) }
        if let f = live { return .done(f) }
        return nil
    }

    /// На екрані з аппкою на весь екран — лише «агент питає».
    public static func visible(_ phase: NotchPhase, fullscreen: Bool) -> Bool { !fullscreen || phase.isAsks }

    /// Розгортатись самому: лише те, що чекає на людину (агент питає), і не поверх аппки на весь екран.
    public static func autoExpands(_ phase: NotchPhase, fullscreen: Bool) -> Bool { phase.isAsks && !fullscreen }

    /// Чи є що показати розгорнутим: питання / дія, або підсумок Збору з новими.
    public static func canExpand(_ phase: NotchPhase) -> Bool {
        switch phase {
        case .asks: return true
        case .done(let f): return f.hasSummary || f.module != nil
        default: return false
        }
    }

    /// Спалах після запуску. Зупинений і «питання» — без спалаху (питання показує .asks).
    public static func flash(status: AgentRunStatus, isZvodka: Bool, newFindings: Int?, endedAt: Date) -> NotchFlash? {
        switch status {
        case .error:
            return NotchFlash(kind: .error, text: isZvodka ? "Збір: помилка" : "агент: помилка", zvodka: isZvodka,
                              until: endedAt.addingTimeInterval(flashDuration))
        case .success:
            if isZvodka {
                let n = newFindings ?? 0
                return NotchFlash(kind: .done, text: n > 0 ? "Збір · \(n) \(newWord(n))" : "Збір · нового немає",
                                  zvodka: true, findings: n,
                                  until: endedAt.addingTimeInterval(n > 0 ? summaryDuration : quietDuration))
            }
            return NotchFlash(kind: .done, text: "агент · готово", until: endedAt.addingTimeInterval(flashDuration))
        case .running, .question, .stopped:
            return nil
        }
    }

    /// «1 нова», «2 нових», «5 нових» — як «Збір · 4 нових» на макеті.
    static func newWord(_ n: Int) -> String { n % 10 == 1 && n % 100 != 11 ? "нова" : "нових" }

    /// Виріз — на екрані з вирізом, якщо його не тримає інша notch-аппка; інакше — пігулка.
    public static func surface(hasNotch: Bool, otherNotchApp: Bool) -> NotchSurface {
        guard hasNotch else { return .pill }
        return otherNotchApp ? .none : .notch
    }

    /// Аппки, що самі малюють біля вирізу (за назвою запущеної аппки): тоді Lebase виріз не займає.
    public static let notchApps = ["notchnook", "alcove", "boringnotch", "boring notch", "dynamicnotch", "mediamate"]
    public static func otherNotchApp(runningNames: [String]) -> Bool {
        runningNames.contains { n in notchApps.contains(n.lowercased()) }
    }

    /// «2:14», «1:02:05» — час розмови праворуч від вирізу.
    public static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s >= 3600 { return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    /// Зразок найширшого часу для ширини крила (OUT-10e): до години «00:00», від години — «0:00:00».
    /// Крило ширшає раз — на годині, а не щосекунди.
    public static func clockTemplate(_ seconds: TimeInterval) -> String { seconds >= 3600 ? "0:00:00" : "00:00" }

    /// Скільки джерел Збору вже пройдено (OUT-10 «Збір 4/7»). `sources` — ті самі, що «з N джерел» на «Сьогодні»
    /// (`AppModel.zvodkaSourceNames`): MCP-сервери (ім'я як у `claude mcp list`) і папки `folder:<шлях>`.
    /// Сервер пройдено, коли агент викликав його інструмент (`mcp__<сервер>__…`; без регістру й розділювачів);
    /// папку — коли агент звернувся до чогось усередині неї (шлях є в підсумку виклику: Read, Grep, Bash…).
    /// `tools` — назви або підсумки викликів («mcp__claude_ai_Slack__slack_search query…», «Read ~/Docs/Робота/x.md»).
    /// `read` — джерела, про які скіл сказав «прочитано» (`ZvodkaRuns.progress`); вони пройдені незалежно від викликів.
    public static func zvodkaDone(tools: [String], sources: [String], read: [String] = [], home: String = NSHomeDirectory()) -> Int {
        let servers = Set(tools.compactMap { ZvodkaRuns.mcpServer(tool: $0).map(squash) })
        let reported = Set(read.map(squash))
        var done: Set<String> = []
        for s in sources {
            if reported.contains(squash(s)) { done.insert(s.hasPrefix("folder:") ? s : squash(s)); continue }
            if s.hasPrefix("folder:") {
                var raw = String(s.dropFirst(7))
                while raw.count > 1, raw.hasSuffix("/") { raw.removeLast() }
                guard !raw.isEmpty, raw != "~", raw != "/" else { continue }
                let full = raw.hasPrefix("~/") ? home + raw.dropFirst() : raw
                if tools.contains(where: { $0.contains(full + "/") || $0.contains(raw + "/") || $0.hasSuffix(full) || $0.hasSuffix(raw) }) {
                    done.insert(s)
                }
            } else {
                let q = squash(s)
                if !q.isEmpty, servers.contains(where: { $0 == q || $0.hasSuffix(q) }) { done.insert(q) }
            }
        }
        return done.count
    }

    static func squash(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
}

extension TaskThread {
    /// Зовнішня дія з останньої відповіді агента, що чекає «Так / Ні» (блок ```external```), — теж «агент питає».
    public var pendingExternal: ExternalAction? {
        guard let last = messages.last, last.author == .agent else { return nil }
        return ExternalAction.split(last.text).action
    }
}
