import Foundation

/// Крапка іконки menu bar (`BR-04`, `BR-04a`). Пріоритет: помилка → немає Claude Code → чекає тебе → пауза (ліміт) →
/// працює → офлайн (немає мережі) → фокус → спокій. Офлайн — порожнє кільце; «немає Claude Code» — червона крапка.
public enum MenuDot: String, CaseIterable, Sendable {
    case idle, running, attention, error, focus, offline, noAgent, paused
    /// MAIN-11c: потрібне критичне оновлення — червона крапка, одразу після помилки.
    case criticalUpdate

    public struct Facts: Sendable {
        public var error = false
        public var attention = false
        public var limited = false
        public var running = false
        public var online = true
        public var agentAvailable = true
        public var focus = false
        public var criticalUpdate = false
        public init(error: Bool = false, attention: Bool = false, limited: Bool = false, running: Bool = false,
                    online: Bool = true, agentAvailable: Bool = true, focus: Bool = false, criticalUpdate: Bool = false) {
            self.error = error; self.attention = attention; self.limited = limited; self.running = running
            self.online = online; self.agentAvailable = agentAvailable; self.focus = focus; self.criticalUpdate = criticalUpdate
        }
    }

    /// Пріоритет BR-04a: помилка → «Claude Code не знайдено» (теж червона) → питає → пауза → працює → офлайн → фокус → спокій.
    public static func resolve(_ f: Facts) -> MenuDot {
        if f.error { return .error }
        if f.criticalUpdate { return .criticalUpdate }   // MAIN-11c: помилка → критичне оновлення → чекає тебе → …
        if !f.agentAvailable { return .noAgent }
        if f.attention { return .attention }
        if f.limited { return .paused }
        if f.running { return .running }
        if !f.online { return .offline }
        if f.focus { return .focus }
        return .idle
    }

    /// Порожнє кільце замість крапки — лише офлайн (BR-04a); «немає Claude Code» — червона крапка, як помилка (MAIN-04b).
    public var isRing: Bool { self == .offline }

    /// Червона крапка: помилка або агент не працює.
    public var isError: Bool { self == .error || self == .noAgent || self == .criticalUpdate }

    /// Підпис для VoiceOver.
    public var label: String {
        switch self {
        case .idle: return "Lebase"
        case .running: return "Lebase — агент працює"
        case .attention: return "Lebase — чекає тебе"
        case .error: return "Lebase — помилка"
        case .focus: return "Lebase — фокус"
        case .offline: return "Lebase — немає мережі"
        case .noAgent: return "Lebase — Claude Code не знайдено"
        case .paused: return "Lebase — агент на паузі"
        case .criticalUpdate: return "Lebase — потрібне оновлення"
        }
    }
}

/// Що показує меню menu bar поза картою стану (`OUT-02`, `OUT-02a`, `ST-11`).
public enum MenuBarItems {
    /// Лічильник Inbox праворуч від знака — лише за перемикачем `menuInboxCount` і коли є що.
    public static func inboxBadge(enabled: Bool, count: Int) -> String? {
        guard enabled, count > 0 else { return nil }
        return count > 99 ? "99+" : String(count)
    }

    /// Підказка рядка «Відкрити Lebase»: без «Універсального доступу» правий ⌘ не працює — тоді запасна ⌥⇧L.
    public static func openWindowHint(accessibility: Bool, trigger: RightCommandTap.Trigger = .rightCommand) -> String { accessibility ? trigger.title : "⌥⇧L" }

    /// Підказка при наведенні на іконку в паузі (BR-04a): «Агент на паузі до 15:00»; денний ліміт — «до завтра».
    public static func pausedTooltip(_ limit: AgentLimit, now: Date = Date(), calendar: Calendar = .local) -> String {
        if let d = limit.resumesAt, d > now {
            let c = calendar.dateComponents([.hour, .minute], from: d)
            let hm = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
            return calendar.isDate(d, inSameDayAs: now) ? "Агент на паузі до \(hm)" : "Агент на паузі до завтра, \(hm)"
        }
        if limit.isDaily { return "Агент на паузі до завтра" }
        return "Агент на паузі"
    }

    /// «Далі сьогодні» — до 3 подій.
    public static let upcomingLimit = 3

    /// «за 20 хв», якщо подія почнеться протягом години; інакше nil. `time` — «HH:MM» або «H:MM».
    public static func startsIn(_ time: String?, now: Date, calendar: Calendar = .local) -> String? {
        guard let time else { return nil }
        let p = time.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2 else { return nil }
        let c = calendar.dateComponents([.hour, .minute], from: now)
        guard let h = c.hour, let m = c.minute else { return nil }
        let diff = p[0] * 60 + p[1] - (h * 60 + m)
        guard diff >= 0, diff <= 60 else { return nil }
        return diff == 0 ? "зараз" : "за \(diff) хв"
    }
}

/// Дії сповіщень (`OUT-03`): категорія UNNotificationCategory і її кнопки. Ідентифікатори стабільні — їх пам'ятає macOS.
public enum NoticeCategory: String, CaseIterable, Sendable {
    /// «Агент питає · <тред>» — відповідь текстом і «Відкрити тред».
    case ask
    /// «Агент закінчив · <сфера>», закомічено — «Відкрити тред / Відкотити».
    case done
    /// «Збір готовий», закомічено — «Відкрити / Відкотити».
    case zvodka
    /// «Push не пройшов» — «Pull і повторити / Відкрити».
    case push
    /// MAIN-01g: «Архів Google Takeout уже мав прийти» — «Вибрати архів… / Пізніше».
    case importRemind

    public struct Action: Equatable, Sendable {
        public let id: String
        public let title: String
        /// Поле відповіді (UNTextInputNotificationAction).
        public var textInput = false
        /// Відкрити аппку на передньому плані.
        public var foreground = false
    }

    public static let reply = "reply", openThread = "openThread", revert = "revert", open = "open", pull = "pull"
    public static let pickImport = "pickImport", later = "later"

    public var actions: [Action] {
        switch self {
        case .ask:
            return [Action(id: Self.reply, title: "Відповісти", textInput: true),
                    Action(id: Self.openThread, title: "Відкрити тред", foreground: true)]
        case .done:
            return [Action(id: Self.openThread, title: "Відкрити тред", foreground: true),
                    Action(id: Self.revert, title: "Відкотити", foreground: true)]
        case .zvodka:
            return [Action(id: Self.open, title: "Відкрити", foreground: true),
                    Action(id: Self.revert, title: "Відкотити", foreground: true)]
        case .push:
            return [Action(id: Self.pull, title: "Підтягнути і повторити"),
                    Action(id: Self.open, title: "Відкрити", foreground: true)]
        case .importRemind:
            return [Action(id: Self.pickImport, title: "Вибрати архів…", foreground: true),
                    Action(id: Self.later, title: "Пізніше")]
        }
    }

    /// Плейсхолдер поля відповіді.
    public static let replyPlaceholder = "Відповісти агенту…"

    /// Категорія сповіщення треда: питання — завжди з відповіддю; «закінчив» — з «Відкотити» лише якщо є коміт запуску.
    public static func forThread(question: Bool, committed: String?) -> NoticeCategory? {
        if question { return .ask }
        return committed?.isEmpty == false ? .done : nil
    }

    /// «Збір готовий» — «Відкотити» лише коли збір закомітив.
    public static func forZvodka(committed: String?) -> NoticeCategory? {
        committed?.isEmpty == false ? .zvodka : nil
    }

    /// Що робити з відповіддю: порожня відповідь — просто відкрити тред.
    public enum Response: Equatable, Sendable {
        case reply(thread: String, text: String)
        case openThread(String)
        case revert(sha: String)
        case pull
        case openHistory
        case openDefault
        /// Сповіщення модуля (`lebase.notify`) — клік відкриває вкладку модуля.
        case openModule(String)
        /// MAIN-01g: «Вибрати архів…» (клік по сповіщенню — теж); «Пізніше» — нічого.
        case pickImport
        case none
    }

    public static func response(category: String, action: String, thread: String?, commit: String?, text: String?,
                                module: String? = nil) -> Response {
        let cat = NoticeCategory(rawValue: category)
        if cat == .push { return action == pull ? .pull : .openHistory }
        if cat == .importRemind { return action == later ? .none : .pickImport }
        switch action {
        case reply:
            let t = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard let thread else { return .openDefault }
            return t.isEmpty ? .openThread(thread) : .reply(thread: thread, text: t)
        case revert:
            if let commit, !commit.isEmpty { return .revert(sha: commit) }
            return .openHistory
        default:
            if let thread { return .openThread(thread) }
            if let module, !module.isEmpty { return .openModule(module) }
            return .openDefault
        }
    }
}

/// Сповіщення від модуля (`lebase.notify`, зона 5): назва модуля завжди в заголовку і не частіше `perHour` на годину.
public enum ModuleNotice {
    public static let perHour = 3

    /// «Англійська» або «Англійська · 10 слів на сьогодні»; заголовок, що й так є назвою, не дублюється.
    public static func title(module: String, title: String?) -> String {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || t == module ? module : "\(module) · \(t)"
    }

    /// Чи можна ще одне сповіщення: за останню годину їх менше за `perHour`.
    public static func allow(sent: [Date], now: Date = Date()) -> Bool {
        sent.filter { now.timeIntervalSince($0) < 3600 && now >= $0 }.count < perHour
    }
}

/// Стартовий екран (`BR-05`, `BR-05a`): тривалість разом з появою і зниканням і рядки статусу.
public enum SplashPlan {
    public static let fadeIn: Double = 0.12
    public static let fadeOut: Double = 0.2
    /// Слово і статус: з 1.5 с, проявляються 0.35 с.
    public static let wordAt: Double = 1.5
    public static let wordDuration: Double = 0.35
    /// Готовий знак зі словом і статусом стоїть ще 1.2 с — щоб встигнути прочитати (17.11: 0.15 с було замало).
    public static let hold: Double = 1.2
    /// Коли починати зникати — від початку анімації (не від створення панелі: після оновлення аппка стартує повільно).
    public static var fadeOutAt: Double { wordAt + wordDuration + hold }
    /// Уся вистава разом з появою і зниканням — ≈ 3.2 с.
    public static var total: Double { fadeOutAt + fadeOut }
    /// Запасний таймер: анімація так і не почалась (панель не намалювалась) — однаково прибрати.
    public static let safety: Double = 8

    /// Статус під знаком і другий рядок (дрібніше): перший запуск, після оновлення, звичайний.
    public static func status(firstRun: Bool, previous: String?, current: String) -> (String, String?) {
        if firstRun { return ("Налаштуємо все за ~5 хвилин", nil) }
        if let previous, previous != current { return ("Оновлено до \(current)", "було \(previous)") }
        return ("Відкриваю базу…", nil)
    }

    /// BR-05a (20.11): після оновлення частину модулів вимкнено до адаптації — другий рядок про них (крапка жовта).
    public static func disabledLine(_ names: [String]) -> String? {
        guard let first = names.first else { return nil }
        let who = names.count == 1 ? "«\(first)»" : "«\(first)» і ще \(names.count - 1)"
        return "\(who) вимкнено до перевірки — деталі в Оновленнях"
    }
}

/// Чи відкривати головне вікно одразу після запуску (brand.md → «Стартовий екран»: «потім онбординг або «Сьогодні»»).
/// Людина запустила аппку сама або вона перезапустилась після оновлення — так; при вході в систему, на першому запуску
/// (там онбординг) і коли аппку розбудив URL (`lebase://run/zvodka` з launchd, Shortcuts) — ні.
public enum LaunchWindow {
    public static func shouldOpen(firstRun: Bool, loginItem: Bool, openedByURL: Bool, windowArg: Bool) -> Bool {
        !firstRun && !loginItem && !openedByURL && !windowArg
    }
}
