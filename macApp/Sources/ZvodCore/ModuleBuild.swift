import Foundation

/// MOD-02b «Збірка модуля»: живі дії на екрані створення і «Збираю модуль · 3/5» біля камери.
/// Пʼять кроків людською мовою з викликів інструментів агента (`AgentStream.toolSummary`: «Write manifest.json», «mcp__…»)
/// і стану перевірки аппки. Лише рішення над фактами; вигляд — `ModuleCreatePage`, `NotchIndicator`.
public enum ModuleBuild {
    public struct Step: Equatable, Sendable {
        public enum State: String, Sendable { case done, active, pending }
        public var text: String
        public var state: State
        public init(_ text: String, _ state: State) { self.text = text; self.state = state }
    }

    /// Кроків завжди пʼять: доступ / читання → manifest.json → панель → перевірка → готово до ввімкнення.
    public static let total = 5
    /// «зазвичай 3–6 хв» біля таймера.
    public static let usual = "зазвичай 3–6 хв"

    /// Факти збірки. `tools` — підсумки викликів поточного ходу (і попередніх, якщо є), старі першими;
    /// `source` — назва джерела з плану («GitLab»), nil — модуль з власними даними (читає базу);
    /// `checking` — аппка рендерить знімки й лінтує; `fixing` — агент виправляє після перевірки (спроба `attempt`);
    /// `finished` — збірка закінчилась (модуль є, ходів немає); `passed` — ✓-список пройдено.
    public struct Facts: Equatable, Sendable {
        public var tools: [String]
        public var source: String?
        public var checking: Bool
        public var fixing: Bool
        public var attempt: Int
        public var finished: Bool
        public var passed: Bool
        public init(tools: [String], source: String? = nil, checking: Bool = false, fixing: Bool = false, attempt: Int = 0,
                    finished: Bool = false, passed: Bool = false) {
            self.tools = tools; self.source = source; self.checking = checking; self.fixing = fixing; self.attempt = attempt
            self.finished = finished; self.passed = passed
        }
    }

    /// Файл, який записав / правив виклик («Write manifest.json» → «manifest.json»), nil — не запис.
    static func written(_ tool: String) -> String? {
        for verb in ["Write ", "Edit ", "MultiEdit "] where tool.hasPrefix(verb) {
            let f = String(tool.dropFirst(verb.count)).trimmingCharacters(in: .whitespaces)
            return f.isEmpty ? nil : (f as NSString).lastPathComponent
        }
        return nil
    }

    static func isPanelFile(_ f: String) -> Bool {
        let l = f.lowercased()
        return l.hasSuffix(".html") || l.hasSuffix(".css") || l.hasSuffix(".js")
    }

    public static func steps(_ f: Facts) -> [Step] {
        let files = f.tools.compactMap(written)
        let manifest = files.contains { $0.lowercased() == "manifest.json" }
        let panelFiles = files.filter(isPanelFile)
        let anyWrite = !files.isEmpty
        let afterBuild = f.checking || f.fixing || f.finished
        let mcp = f.tools.contains { $0.hasPrefix("mcp__") }

        // 1. Доступ до джерела або читання бази — пройдено, щойно агент почав писати (або сходив у джерело).
        let s1Done = anyWrite || mcp || afterBuild
        let s1 = f.source.map { s1Done ? "перевірив доступ до \($0)" : "перевіряю доступ до \($0)…" }
            ?? (s1Done ? "прочитав базу і план" : "читаю базу і план…")
        // 2. manifest.json.
        let s2Done = manifest || afterBuild
        // 3. Панель і віджет — активний, поки пише html/css/js; пройдено, коли почалась перевірка.
        let s3Done = afterBuild
        let lastPanel = panelFiles.last ?? "panel.html"
        let s3 = s3Done ? (panelFiles.isEmpty ? "написав панель" : "написав \(Array(Set(panelFiles)).sorted().prefix(2).joined(separator: ", "))")
            : "пишу \(lastPanel)…"
        // 4. Перевірка аппки (знімки в обох темах, дані, лінт), виправлення агентом.
        let s4: String
        let s4State: Step.State
        if f.finished {
            s4 = f.passed ? "перевірка пройдена: знімки, дані, лінт" : "перевірка не пройдена"
            s4State = f.passed ? .done : .active
        } else if f.fixing {
            s4 = "агент виправляє · спроба \(max(1, f.attempt)) з \(ModuleCreate.maxFixAttempts)…"
            s4State = .active
        } else if f.checking {
            s4 = "перевіряю: знімки в обох темах, дані…"
            s4State = .active
        } else {
            s4 = "перевірка: знімки, дані, лінт"
            s4State = .pending
        }
        let s5Done = f.finished && f.passed

        var out: [Step] = []
        out.append(Step(s1, s1Done ? .done : .active))
        out.append(Step(s2Done ? "написав manifest.json" : "пишу manifest.json…", s2Done ? .done : (s1Done ? .active : .pending)))
        out.append(Step(s3, s3Done ? .done : (s2Done ? .active : .pending)))
        out.append(Step(s4, s4State))
        out.append(Step("готово до ввімкнення", s5Done ? .done : .pending))
        return out
    }

    /// Скільки кроків пройдено (3 з 5 біля камери; стовпчики ростуть з кожним).
    public static func done(_ f: Facts) -> Int { steps(f).filter { $0.state == .done }.count }

    /// Біля камери стовпчики ростуть з кожною дією агента, а не лише з кроком: висота стовпчика `i` (0…4) у пунктах
    /// (5, 9, 13, 17, 21) — за кількістю викликів; кожен пʼятий виклик додає крок одному стовпчику по колу.
    public static func barHeights(tools: Int, bars: Int = 5, min: Double = 5, step: Double = 4, levels: Int = 4) -> [Double] {
        (0..<bars).map { i in
            let n = tools / bars + (i < tools % bars ? 1 : 0)
            return min + step * Double(Swift.min(levels, n))
        }
    }
}

/// MOD-06a «Стани панелі»: один шаблон для всіх модулів, малює аппка навколо панелі (модулю нічого робити не треба).
/// Порожньо — замість панелі; помилка й «застаріло» — над панеллю, поки показуються збережені дані.
public enum ModulePanelState: Equatable, Sendable {
    /// «Даних ще немає» — синк ще не вдавався, даних немає.
    case empty
    /// «Не вдалося оновити» — остання спроба впала.
    case error
    /// «Дані застаріли» — давно не оновлювалось (на паузі або пропущено).
    case stale

    /// Пауза довша за добу без успіху — теж «застаріло» (з «Продовжити»).
    public static let pausedStaleAfter: TimeInterval = 86_400

    /// nil — панель як є. Без синку в маніфесті і поки оновлюється — аппка нічого не малює.
    /// `manual` — синк лише за кнопкою (`every: "manual"`): панель працює й без нього (модулі з коробки MOD-30–32 рахують
    /// усе з бази самі), тож «Даних ще немає» замість панелі не ставимо — свій перший стан панель малює сама.
    public static func resolve(_ s: ModuleSyncState, hasData: Bool, manual: Bool = false, now: Date = Date()) -> ModulePanelState? {
        guard s.hasSync, !s.running else { return nil }
        if !hasData, s.lastOkAt == nil { return manual ? nil : .empty }
        if s.ok == false, !s.paused { return .error }
        if s.stale { return .stale }
        if s.paused, let ok = s.lastOkAt, now.timeIntervalSince(ok) > pausedStaleAfter { return .stale }
        if s.paused, s.lastOkAt == nil { return .stale }
        return nil
    }

    /// Коли перший запуск синку: «за 15 хв», «за годину»; вручну — nil.
    public static func next(every: String?) -> String? {
        guard let e = every, e != "manual", !e.isEmpty else { return nil }
        if e == "1h" { return "за годину" }
        if let c = ModuleSync.choices.first(where: { $0.0 == e }) { return "за " + c.1 }
        // «1d», «3h», «30m» — людськими словами, не «за 1d».
        guard let i = ModuleSync.interval(e) else { return nil }
        if i >= 86_400 { let d = Int(i / 86_400); return d == 1 ? "за добу" : "за \(d) дн." }
        if i >= 3600 { return "за \(Int(i / 3600)) год" }
        return "за \(Int(i / 60)) хв"
    }

    public struct Copy: Equatable, Sendable {
        public var title: String
        public var text: String
        /// Кнопка: «Оновити зараз» / «Повторити» / «Продовжити».
        public var action: String
        /// Що робить кнопка: оновити (агентом) чи зняти паузу.
        public var resumes: Bool
    }

    /// Тексти за макетом MOD-06a. `next` — «о 9:00» / «щогодини»; `ago` — «3 дні тому»; `failedAt` / `okAt` — «10:25», «10:10».
    public func copy(_ s: ModuleSyncState, next: String?, ago: String?, failedAt: String?, okAt: String?) -> Copy {
        switch self {
        case .empty:
            let when = s.paused ? "Синк на паузі." : next.map { "Перший запуск — \($0). Можна раніше." } ?? "Оновлення — вручну."
            return Copy(title: "Даних ще немає", text: when, action: s.paused ? "Продовжити" : "Оновити зараз", resumes: s.paused)
        case .error:
            let why = s.note.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ". \n")) }.flatMap { $0.isEmpty ? nil : $0 }
            var t = [why, failedAt].compactMap { $0 }.joined(separator: " · ")
            if t.isEmpty { t = "Агент не зміг оновити дані" }
            t += okAt.map { ". Показую дані з \($0)." } ?? "."
            return Copy(title: "Не вдалося оновити", text: t, action: "Повторити", resumes: false)
        case .stale:
            let last = ago.map { "Останнє оновлення — \($0)" } ?? "Ще жодного вдалого оновлення"
            return Copy(title: "Дані застаріли", text: last + (s.paused ? "; синк на паузі." : "."),
                        action: s.paused ? "Продовжити" : "Оновити зараз", resumes: s.paused)
        }
    }
}
