import Foundation

/// Перший день і перший тиждень (`first-run.md`, MAIN-01d / MAIN-01e / ST-03a–c / FB-03, 20.11).
/// Стан — `.lebase/local.json` → `firstRun`: локально для Mac, не в git (як `queue.json`). База нічого не пише лише
/// через показ пояснень.
public struct FirstRunState: Codable, Equatable, Sendable {
    /// Коли закінчився перший збір. Поки nil — «Сьогодні» в режимі першого дня.
    public var firstZbirAt: Date?
    /// Розділи, чиє пояснення людина вже бачила («?» або порожній стан з даними після нього).
    public var seenIntro: [String] = []
    /// Розділи, де рядок «перші дані» вже показали (або закрили ×).
    public var firstDataHint: [String] = []
    /// Скільки знахідок отримали підпис «✦ чому».
    public var whyShown: Int = 0
    public var week = Week()
    /// Базу з `.lebase/` підключено на цьому Mac — рядок «Вітаю знову» ще не закрили.
    public var welcomeBack = false
    /// Одноразова підказка біля ✈ на першій картці помилки.
    public var errorSendTipShown = false

    public struct Week: Codable, Equatable, Sendable {
        public var startedAt: Date?
        public var dismissed = false
        public var done: [String] = []
        /// ONB-06g: «Ще не маю — нагадати» — види імпорту (`ImportKind.rawValue`), пункти чекліста; зникають після імпорту або ×.
        public var importReminders: [String] = []
        /// MAIN-01g: сповіщення на 3-й день уже було.
        public var importNotifiedAt: Date?
        public init(startedAt: Date? = nil, dismissed: Bool = false, done: [String] = [], importReminders: [String] = []) {
            self.startedAt = startedAt; self.dismissed = dismissed; self.done = done; self.importReminders = importReminders
        }
        enum CodingKeys: String, CodingKey { case startedAt, dismissed, done, importReminders, importNotifiedAt }
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            startedAt = try c.decodeIfPresent(Date.self, forKey: .startedAt)
            dismissed = try c.decodeIfPresent(Bool.self, forKey: .dismissed) ?? false
            done = try c.decodeIfPresent([String].self, forKey: .done) ?? []
            importReminders = try c.decodeIfPresent([String].self, forKey: .importReminders) ?? []
            importNotifiedAt = try c.decodeIfPresent(Date.self, forKey: .importNotifiedAt)
        }
    }

    public init() {}

    enum CodingKeys: String, CodingKey { case firstZbirAt, seenIntro, firstDataHint, whyShown, week, welcomeBack, errorSendTipShown }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        firstZbirAt = try c.decodeIfPresent(Date.self, forKey: .firstZbirAt)
        seenIntro = try c.decodeIfPresent([String].self, forKey: .seenIntro) ?? []
        firstDataHint = try c.decodeIfPresent([String].self, forKey: .firstDataHint) ?? []
        whyShown = try c.decodeIfPresent(Int.self, forKey: .whyShown) ?? 0
        week = try c.decodeIfPresent(Week.self, forKey: .week) ?? Week()
        welcomeBack = try c.decodeIfPresent(Bool.self, forKey: .welcomeBack) ?? false
        errorSendTipShown = try c.decodeIfPresent(Bool.self, forKey: .errorSendTipShown) ?? false
    }
}

public enum FirstRun {
    public static let relativePath = ".lebase/local.json"
    /// Підпис «✦ чому» — під першими ~10 знахідками.
    public static let whyLimit = 10
    public static let weekDays = 7
    /// Глибина першого прогону Збору (MAIN-10c), днів.
    public static let firstDepthDays = 7

    /// Пункти чекліста першого тижня (MAIN-01e) — закриваються самі за подією.
    public enum Step: String, CaseIterable, Sendable {
        case zbir, quick, closeTail, thread, rightCmd
        public var title: String {
            switch self {
            case .zbir: return "Перший збір"
            case .quick: return "Записати задачу через ⌥Space"
            case .closeTail: return "Закрити хвіст"
            case .thread: return "Обговорити задачу з агентом у треді"
            case .rightCmd: return "Правий ⌘ — показати й сховати Lebase"
            }
        }
    }

    /// Стан, коли файлу ще немає. База з історією (збори, треди) — людина вже користувалась Lebase (новий Mac або
    /// давня база): пояснення вимкнено, чекліста немає, лише «Вітаю знову» один раз. Інакше — новий старт.
    public static func initial(hasHistory: Bool, now: Date = Date()) -> FirstRunState {
        var s = FirstRunState()
        if hasHistory {
            s.firstZbirAt = now
            s.seenIntro = SectionIntro.all.map(\.id)
            s.firstDataHint = SectionIntro.all.map(\.id)
            s.whyShown = whyLimit
            s.week = .init(startedAt: now, dismissed: true)
            s.welcomeBack = true
            s.errorSendTipShown = true
        } else {
            s.week = .init(startedAt: now)
        }
        return s
    }

    /// Чи є в базі сліди роботи Lebase: прогони Збору чи треди.
    public static func hasHistory(lebase: URL) -> Bool {
        let fm = FileManager.default
        // Онбординг пише .lebase/zvodka/rules.md — це ще не історія; рахуємо лише прогони (*.json, крім state.json) і треди.
        let runs = (try? fm.contentsOfDirectory(atPath: lebase.appendingPathComponent(".lebase/zvodka").path)) ?? []
        if runs.contains(where: { $0.hasSuffix(".json") && $0 != "state.json" }) { return true }
        let threads = (try? fm.contentsOfDirectory(atPath: lebase.appendingPathComponent(".lebase/threads").path)) ?? []
        return threads.contains { $0.hasSuffix(".md") }
    }

    public static func load(lebase: URL) -> FirstRunState? {
        guard let data = try? Data(contentsOf: lebase.appendingPathComponent(relativePath)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let fr = obj["firstRun"], let raw = try? JSONSerialization.data(withJSONObject: fr) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(FirstRunState.self, from: raw)
    }

    /// Пише лише ключ `firstRun`, інші ключі файлу лишає. Теки бази немає (перенесли, видалили) — не пише.
    public static func save(_ s: FirstRunState, lebase: URL) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let raw = try? enc.encode(s), let fr = try? JSONSerialization.jsonObject(with: raw) else { return }
        LocalFile.update(lebase: lebase) { $0["firstRun"] = fr }
    }

    /// Режим першого дня (MAIN-01d): перший збір ще не закінчився і прогонів у базі немає.
    public static func isFirstDay(_ s: FirstRunState, zvodkaRuns: Int) -> Bool {
        s.firstZbirAt == nil && zvodkaRuns == 0
    }

    /// Чекліст першого тижня видно: не закрили ×, не все зроблено, не минуло 7 днів.
    public static func weekVisible(_ s: FirstRunState, now: Date = Date()) -> Bool {
        guard !s.week.dismissed, let start = s.week.startedAt else { return false }
        guard Step.allCases.contains(where: { !s.week.done.contains($0.rawValue) }) || !s.week.importReminders.isEmpty else { return false }
        return now.timeIntervalSince(start) < Double(weekDays) * 86400
    }

    /// MAIN-01g: нагадування про імпорт живуть 30 днів від початку першого тижня.
    public static let importRemindDays = 30
    /// Сповіщення — на 3-й день, о 10:00 і пізніше, у робочий день.
    public static let importNotifyDay = 3

    /// Рядок «Чекаю експорти…» на «Сьогодні»: нагадування є, чекліст уже сховано (7 днів або ×), 30 днів ще не минуло.
    public static func importLineVisible(_ s: FirstRunState, now: Date = Date()) -> Bool {
        guard !s.week.importReminders.isEmpty, !weekVisible(s, now: now), let start = s.week.startedAt else { return false }
        return now.timeIntervalSince(start) < Double(importRemindDays) * 86400
    }

    /// Одне сповіщення: нагадування ще є, не надсилали, від початку ≥ 3 днів (і < 30), робочий день, 10:00 і пізніше.
    public static func importNotifyDue(_ s: FirstRunState, now: Date = Date(), calendar: Calendar = .local) -> Bool {
        guard !s.week.importReminders.isEmpty, s.week.importNotifiedAt == nil, let start = s.week.startedAt else { return false }
        let age = now.timeIntervalSince(start)
        guard age >= Double(importNotifyDay) * 86400, age < Double(importRemindDays) * 86400 else { return false }
        let wd = calendar.component(.weekday, from: now), h = calendar.component(.hour, from: now)
        return (2...6).contains(wd) && h >= 10 && h < 19
    }

    /// Текст рядка / сповіщення: один сервіс — питання про його архів і «Перенеси <сервіс> у Lebase»; кілька — переліком.
    public static func importLine(_ kinds: [ImportKind]) -> (title: String, detail: String) {
        guard kinds.count > 1 else {
            guard let k = kinds.first else { return ("", "") }
            return (k.archiveQuestion, "Перенеси \(k.title) у Lebase")
        }
        return ("Чекаю експорти:", kinds.map(\.title).joined(separator: ", "))
    }

    public static func importNotice(_ kinds: [ImportKind]) -> (title: String, body: String) {
        guard kinds.count > 1 else {
            guard let k = kinds.first else { return ("", "") }
            return (k.archiveQuestion.replacingOccurrences(of: " прийшов?", with: " уже мав прийти"), "Перенести \(k.title) у Lebase?")
        }
        let names = kinds.map(\.title)
        return ("Експорти вже мали прийти", "Перенести \(names.dropLast().joined(separator: ", ")) і \(names.last!) у Lebase?")
    }

    /// Рядок «перші дані» (ST-03b): у розділі вперше є дані, пояснення вже бачили (порожній стан чи «?»), рядок ще не показували.
    public static func showsFirstDataHint(_ s: FirstRunState, section: String, hasData: Bool) -> Bool {
        hasData && s.seenIntro.contains(section) && !s.firstDataHint.contains(section)
    }

    /// «Знайомство» (SET-08): показати знову пояснення розділів; тур фішок запускає аппка.
    public static func resetIntro(_ s: FirstRunState) -> FirstRunState {
        var s = s
        s.seenIntro = []; s.firstDataHint = []; s.welcomeBack = false
        return s
    }
}

/// Тексти розділів (ST-03c): один текст на розділ — порожній стан, поповер «?», опис у Налаштування → Модулі.
/// Три частини: що це → звідки дані → 1–3 дії. Без маркетингу.
public struct SectionIntro: Equatable, Sendable, Identifiable {
    public let id: String
    /// «Хвости — усе, що чекає на тебе».
    public let title: String
    public let what: String
    public let from: String
    public let hints: [String]

    public static let today = SectionIntro(id: "today", title: "Сьогодні — з чого почати день",
        what: "Що горить, міти, нове від Збору і віджети модулів — на одному екрані.",
        from: "Збирається з Хвостів, календаря і Збору; завжди перша вкладка.",
        hints: ["⚙ — які блоки й у якому порядку", "↻ — зібрати зараз, не чекаючи розкладу"])
    public static let tails = SectionIntro(id: "tails", title: "Хвости — усе, що чекає на тебе",
        what: "Задачі по сферах. Це звичайний файл tasks.md у твоїй базі — можна правити й руками.",
        from: "Додаєш ти (⌥Space), Збір пропонує — з твого підтвердження.",
        hints: ["Чекаю — м’яч не в тебе; Агенту — візьме агент", "Клік — тред з агентом по задачі", "Сортування «порада агента» — з чого почати"])
    public static let board = SectionIntro(id: "board", title: "Борда — задачі команди з трекера",
        what: "Дошки Jira по людях і статусах: хто чим зайнятий, що застрягло.",
        from: "Знімок оновлюється сам; дошки — Налаштування → Сфери і джерела → Jira.",
        hints: ["Фільтр за статусом і людиною", "Клік — задача в Jira"])
    public static let agent = SectionIntro(id: "agent", title: "Агент — пишеш як колезі",
        what: "Зробити, знайти, підготувати. Бачить твою базу; назовні — лише з твого «так».",
        from: "Збір — окрема розмова, за розкладом.",
        hints: ["Одна розмова — одна тема", "Зелена крапка — зараз працює"])
    public static let meetings = SectionIntro(id: "meetings", title: "Міти — висновки зустрічей",
        what: "Що вирішили і хто що робить — з кожної зустрічі.",
        from: "Будь-яке джерело записів: Granola, Zoom, Meet, Otter, Notion. Твої action items Збір пропонує в Хвости.",
        hints: ["Клік — висновки, рішення, транскрипт"])
    public static let base = SectionIntro(id: "base", title: "База — твої файли",
        what: "Звичайна папка з Markdown; працює й без Lebase.",
        from: "Історія змін — кожну правку можна відкотити.",
        hints: ["⌘K — пошук по всій базі"])

    public static let all: [SectionIntro] = [today, tails, board, agent, meetings, base]
    public static func of(_ id: String) -> SectionIntro? { all.first { $0.id == id } }

    /// MAIN-01e (6) «Поясни цей розділ»: коротка розмова з агентом про розділ — на даних цієї бази, не загальний текст.
    public var explainPrompt: String {
        let name = title.components(separatedBy: " — ").first ?? title
        return "Поясни розділ «\(name)» в Lebase саме для мене. Що це: \(what) Звідки дані: \(from) "
            + "Подивись мої сфери, джерела, розклад Збору й що вже є в базі для цього розділу і коротко, 3–4 реченнями, скажи, "
            + "що тут зʼявиться саме в мене і коли. Закінчи однією дією, з якої почати (якщо можеш зробити її сам — запропонуй). "
            + "Нічого не змінюй у базі."
    }

    /// ST-03a / ST-03c: текст модуля — `description` + `intro` маніфесту (до 3 підказок). Лише модулі з шаблону, з коробки
    /// й імпортовані (`origin`); свій модуль (попросив агента) — nil, без пояснень. `id` — id модуля (`seenIntro`).
    public static func module(_ m: ModuleManifest) -> SectionIntro? {
        guard let o = m.origin, !o.isEmpty else { return nil }
        let from: String
        if let s = m.sync {
            let manual = (s.every ?? "manual") == "manual"
            let every = manual ? "коли натиснеш «Оновити»" : SourcesBoard.everyLabel(s.every ?? "manual")
            from = m.isScriptSync ? "Оновлюється скриптом модуля — \(every), без агента." : "Оновлює агент — \(every), у межах денного ліміту."
        } else {
            from = "Рахує з твоєї бази й календаря сам — нічого не треба запускати."
        }
        return SectionIntro(id: m.id, title: "\(m.name) — модуль", what: m.description ?? "",
                            from: from, hints: Array((m.intro ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(3)))
    }
}


/// Перший збір (MAIN-10c): глибина і оцінка до кліку.
public enum FirstZbir {
    public static let depths = [FirstRun.firstDepthDays, 3]

    /// Орієнтовно: хвилина на джерело за тиждень; вартість з API-ключа — близько $0.06 на джерело за тиждень.
    /// Точних цифр до прогону немає — тому «≈» і «близько».
    public static func estimate(sources: Int, days: Int, apiKey: Bool) -> String {
        let n = max(1, sources)
        let k = Double(days) / 7
        let lo = max(2, Int((1 + Double(n) * k).rounded()))
        let hi = lo + max(2, Int((Double(lo) * 0.4).rounded()))
        let usd = (0.05 + 0.06 * Double(n) * k)
        let money = apiKey ? String(format: "близько $%.2f з API-ключа", (usd * 20).rounded() / 20) : "частина ліміту підписки"
        return "≈ \(lo)–\(hi) хв · \(money)"
    }

    /// Підпис «✦ чому» — під першими `FirstRun.whyLimit` знахідками; налаштування: auto / always / never.
    public static func showsWhy(mode: String, shown: Int) -> Bool {
        switch mode { case "always": return true; case "never": return false; default: return shown < FirstRun.whyLimit }
    }
}
