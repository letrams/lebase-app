import Foundation

/// Відгук розробнику (FB-01, `docs/specs/feedback.md`): тип, технічні дані і текст issue. Чисті функції — без UI і без системних викликів.
public enum FeedbackKind: String, CaseIterable, Sendable {
    case bug, idea, friction

    public var title: String {
        switch self {
        case .bug: return "Баг"
        case .idea: return "Ідея"
        case .friction: return "Незручно"
        }
    }

    /// Плейсхолдер порожнього поля (`FB-01a`): для бага — що сталось і що робив перед цим.
    public var placeholder: String {
        self == .bug ? "Що сталось і що ти робив перед цим?" : "Що сталось або що змінити в аппці?"
    }
}

/// «Технічні дані — що саме піде»: версії, Mac, агент, модулі, навігація, остання помилка.
/// Ніколи — вміст бази, задач, листів, розмов; шляхи в приватне замінюються, домашня папка і корінь бази скорочуються.
public struct FeedbackDiagnostics: Equatable, Sendable {
    public struct Module: Equatable, Sendable {
        public var id: String
        public var version: Int
        public init(id: String, version: Int) { self.id = id; self.version = version }
    }
    public struct LastError: Equatable, Sendable {
        public var source: String
        public var text: String
        public var date: Date
        public init(source: String, text: String, date: Date) { self.source = source; self.text = text; self.date = date }
    }

    public var appVersion: String
    public var build: String?
    public var macOS: String
    /// `hw.model` (Mac15,3) і чип (`machdep.cpu.brand_string`, Apple M3).
    public var macModel: String?
    public var chip: String?
    /// Вивід `claude --version` (напр. «2.1.4 (Claude Code)»); nil — не знайдено / ще не перевірено.
    public var claudeCode: String?
    public var modules: [Module]
    public var nav: String
    public var lastError: LastError?

    public init(appVersion: String, build: String? = nil, macOS: String, macModel: String? = nil, chip: String? = nil,
                claudeCode: String? = nil, modules: [Module] = [], nav: String, lastError: LastError? = nil) {
        self.appVersion = appVersion; self.build = build; self.macOS = macOS; self.macModel = macModel; self.chip = chip
        self.claudeCode = claudeCode; self.modules = modules; self.nav = nav; self.lastError = lastError
    }

    public static let footer = "без вмісту бази, задач, листів і розмов"
    /// Скільки символів з кінця тексту помилки йде у відгук (кінець важливіший: там причина).
    public static let errorTail = 240

    /// Повний текст, який бачить людина до відправки і який іде в issue.
    /// `home` і `lebase` — абсолютні шляхи (для скорочення), `privatePaths` — відносні від кореня бази (`BaseIndex.privatePaths`).
    public func text(home: String, lebase: String, privatePaths: [String], now: Date = Date()) -> String {
        var lines: [String] = []
        let ver = "Lebase \(appVersion)" + (build.map { $0.isEmpty || $0 == appVersion ? "" : " (\($0))" } ?? "")
        let mac = [macModel, chip].compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        lines.append([ver, "macOS \(macOS)", mac].filter { !$0.isEmpty }.joined(separator: " · "))
        let mods = modules.isEmpty ? "немає" : "\(modules.count): " + modules.map { "\($0.id) v\($0.version)" }.joined(separator: ", ")
        lines.append("агент: \(claudeCode.map { "Claude Code \($0)" } ?? "Claude Code не знайдено") · модулі \(mods) · навігація: \(nav)")
        if let e = lastError {
            let t = Self.sanitize(e.text, home: home, lebase: lebase, privatePaths: privatePaths)
            lines.append("остання помилка: \(e.source) · \(t) · \(Self.when(e.date, now: now))")
        }
        lines.append(Self.footer)
        return lines.joined(separator: "\n")
    }

    static func when(_ d: Date, now: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.dateFormat = Calendar.current.isDate(d, inSameDayAs: now) ? "HH:mm" : "dd.MM HH:mm"
        return f.string(from: d)
    }

    /// Текст помилки для відгуку: один рядок, кінець не довший за `errorTail`; шляхи в приватне — «‹приватне›»,
    /// корінь бази — «<база>», домашня папка — «~».
    public static func sanitize(_ s: String, home: String, lebase: String, privatePaths: [String]) -> String {
        var t = s.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        // Приватне: будь-яке слово-шлях, що містить приватний шлях (абсолютний чи відносний), — цілком.
        let words = t.split(separator: " ", omittingEmptySubsequences: false).map { w -> String in
            let word = String(w)
            let rel = lebase.isEmpty ? word : word.replacingOccurrences(of: lebase.hasSuffix("/") ? lebase : lebase + "/", with: "")
            let trimmed = rel.trimmingCharacters(in: CharacterSet(charactersIn: "\"'«»()[],:;`"))
            for p in privatePaths where trimmed == p || trimmed.hasPrefix(p + "/") || trimmed.contains("/" + p + "/") || trimmed.hasSuffix("/" + p) {
                return "‹приватне›"
            }
            return word
        }
        t = words.joined(separator: " ")
        if !lebase.isEmpty { t = t.replacingOccurrences(of: lebase, with: "<база>") }
        if !home.isEmpty { t = t.replacingOccurrences(of: home, with: "~") }
        while t.contains("  ") { t = t.replacingOccurrences(of: "  ", with: " ") }
        t = t.trimmingCharacters(in: .whitespaces)
        if t.count > errorTail { t = "…" + String(t.suffix(errorTail)) }
        return t
    }
}

/// Текст і заголовок issue (доставка поки — нова issue на GitHub у браузері, людина надсилає сама).
public enum FeedbackIssue {
    public static func title(kind: FeedbackKind, text: String) -> String {
        let first = text.split(separator: "\n").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        return "[\(kind.title)] " + String(first.prefix(70))
    }

    /// `screenshot` — nil, якщо скріншот прибрали; інакше кількість замазаних прямокутників.
    public static func body(kind: FeedbackKind, text: String, diagnostics: String?, screenshot: Int?) -> String {
        var parts = [text.trimmingCharacters(in: .whitespacesAndNewlines)]
        if let n = screenshot {
            parts.append("_Скріншот вікна — у вкладенні" + (n > 0 ? " (замазано \(n))" : "") + "._")
        }
        if let d = diagnostics { parts.append("---\n" + d) }
        return parts.joined(separator: "\n\n")
    }

    /// Підстановка для «Надіслати розробнику» з упалого запуску агента: назва, відносний шлях до логу, кінець тексту помилки.
    public static func runFailure(label: String, logPath: String, text: String) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let tail = t.count > FeedbackDiagnostics.errorTail ? "…" + String(t.suffix(FeedbackDiagnostics.errorTail)) : t
        return "Запуск агента впав: \(label)\nлог: \(logPath)" + (tail.isEmpty ? "" : "\n\(tail)")
    }
}

/// `FB-02` / `FB-02a` — питання в моменті. Відповідь іде тихо через `DevSender` (бекенд, без технічних даних);
/// «погано» ще й відкриває `FB-01` з підставленим текстом — людина сама вирішує, чи дописати й надіслати.
public enum FeedbackMoment: String, CaseIterable, Sendable {
    /// Після першого Збору; картка — першою в правій колонці «Сьогодні», над «Агентом» (не блок, у редакторі її немає).
    case firstZvodka
    /// FB-02 (20.11): на 7-й день першого тижня — «Тиждень з Lebase», 5 питань; «Пізніше» — завтра знову.
    case week

    public struct Answer: Equatable, Sendable {
        public let title: String
        /// false — відкрити відгук з `prefill`.
        public let good: Bool
        public let prefill: String
    }

    public var question: String {
        switch self {
        case .firstZvodka: return "Як тобі перший Збір?"
        case .week: return "Тиждень з Lebase"
        }
    }

    public var answers: [Answer] {
        switch self {
        case .firstZvodka:
            return [Answer(title: "корисно", good: true, prefill: ""),
                    Answer(title: "так собі", good: false, prefill: "Перший Збір — так собі: "),
                    Answer(title: "багато зайвого", good: false, prefill: "Перший Збір — багато зайвого: ")]
        case .week: return []
        }
    }

    /// Стан показу (UserDefaults аппки): сховані назавжди і день першого показу кожного питання (`yyyy-MM-dd`, пояс Mac).
    public struct Seen: Codable, Equatable, Sendable {
        public var hidden: Set<String> = []
        public var shownOn: [String: String] = [:]
        /// «Пізніше» (тиждень): день, коли відклали, — сьогодні не показувати.
        public var later: [String: String]? = nil
        public init(hidden: Set<String> = [], shownOn: [String: String] = [:]) { self.hidden = hidden; self.shownOn = shownOn }
    }

    /// Питання, яке показати зараз, або nil. Одне на день; кожне — лише в день першого показу (далі мовчки зникає);
    /// відповідь чи × — сховати назавжди. `zvodkaRuns` — кількість результатів збору в `.lebase/zvodka/`.
    /// `weekStart` — початок першого тижня (`FirstRunState.week.startedAt`): «Тиждень» — з 7-го дня і доки не відповіли
    /// чи не сховали (не лише в день першого показу), «Пізніше» — до завтра.
    public static func due(now: Date, zvodkaRuns: Int, seen: Seen, weekStart: Date? = nil) -> FeedbackMoment? {
        let today = day(now)
        let shownToday = seen.shownOn.filter { $0.value == today }.map(\.key)
        for m in allCases where !seen.hidden.contains(m.rawValue) {
            if m != .week, let d = seen.shownOn[m.rawValue], d != today { continue }
            if shownToday.contains(where: { $0 != m.rawValue }) { return nil }
            switch m {
            case .firstZvodka: if zvodkaRuns >= 1 { return m }
            case .week:
                guard seen.later?[m.rawValue] != today, let s = weekStart,
                      let days = Calendar.local.dateComponents([.day], from: Calendar.local.startOfDay(for: s), to: Calendar.local.startOfDay(for: now)).day,
                      days >= 6 else { continue }
                return m
            }
        }
        return nil
    }

    /// FB-02: питання тижня (ті самі 5, що в презентації).
    public static let weekQuestions = ["Що було зручно щодня?", "Що заважало чи було незрозуміло?", "Який модуль ти попросив би першим?",
                                       "Що робив поза Lebase, хоча міг би в ній?", "Порадив би комусь — і кому саме?"]

    /// Відповіді тижня одним текстом: «1. питання\nвідповідь» — лише ті, де щось написано.
    public static func weekText(_ answers: [String]) -> String {
        zip(weekQuestions.indices, weekQuestions).compactMap { i, q in
            let a = i < answers.count ? answers[i].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            return a.isEmpty ? nil : "\(i + 1). \(q)\n\(a)"
        }.joined(separator: "\n\n")
    }

    public static func day(_ d: Date) -> String {
        let c = Calendar.local.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}
