import Foundation

// Вкладка «Агент» (MAIN-04d / MAIN-04e): тип розмови й фільтр, групи за днями, пошук по назвах і тексту ходів,
// повідомлення для виділення і копіювання Markdown, «Повторити» в ту саму сесію, кроки «Новий модуль». UI лише показує.

/// Тип розмови — бейдж у рядку списку і в шапці розмови.
public enum AgentConversationKind: String, CaseIterable, Sendable {
    case tail, file, moduleCreate, moduleChange, zvodka, run

    public var title: String {
        switch self {
        case .tail: return "хвіст"
        case .file: return "файл"
        case .moduleCreate: return "новий модуль"
        case .moduleChange: return "зміна модуля"
        case .zvodka: return "Збір"
        case .run: return "запуск"
        }
    }

    public var filter: AgentConversationFilter {
        switch self {
        case .tail: return .tails
        case .moduleCreate, .moduleChange: return .modules
        case .zvodka: return .zvodka
        case .file, .run: return .other
        }
    }
}

/// Чипи над списком розмов: «Усі · Хвости · Модулі · Збір · Інше».
public enum AgentConversationFilter: String, CaseIterable, Sendable {
    case all, tails, modules, zvodka, other

    public var title: String {
        switch self {
        case .all: return "Усі"
        case .tails: return "Хвости"
        case .modules: return "Модулі"
        case .zvodka: return "Збір"
        case .other: return "Інше"
        }
    }

    public func matches(_ kind: AgentConversationKind) -> Bool { self == .all || kind.filter == self }
}

extension AgentConversation {
    /// `isFileThread` — тред про файл бази (у записі запуску цього немає, знає файл треда).
    public func kind(isFileThread: (String) -> Bool = { _ in false }) -> AgentConversationKind {
        if isZvodka { return .zvodka }
        if let t = threadId { return isFileThread(t) ? .file : .tail }
        switch route {
        case .moduleCreate: return .moduleCreate
        case .moduleChange: return .moduleChange
        case .chat: return .run
        }
    }

    /// Номер ходу в розмові з 1 («Хід 2 обірвався…»).
    public func turnNumber(of runId: String) -> Int? { runs.firstIndex { $0.id == runId }.map { $0 + 1 } }

    /// Задача впала на ліміті й стоїть на голові черги (`AgentRunner` повертає її туди) — у списку «на паузі», жовта крапка.
    public func isPaused(limited: Bool, queueHead: AgentJobKind?) -> Bool {
        guard limited, let l = last, l.status == .error, let h = queueHead else { return false }
        return l.kind == h
    }
}

/// Група списку розмов (MAIN-04e «50+ розмов»): «Зараз / Сьогодні / Вчора / Цей тиждень / Раніше».
public struct AgentConversationSection: Equatable, Sendable {
    public enum Day: String, CaseIterable, Sendable { case now, today, yesterday, week, earlier }
    public var day: Day
    public var conversations: [AgentConversation]

    public var title: String {
        switch day {
        case .now: return "Зараз"
        case .today: return "Сьогодні"
        case .yesterday: return "Вчора"
        case .week: return "Цей тиждень"
        case .earlier: return "Раніше"
        }
    }
    /// Минулі групи — з кількістю («ВЧОРА · 12»).
    public var showsCount: Bool { day == .yesterday || day == .week || day == .earlier }
}

/// Збіг пошуку: шматок тексту навколо слова (жирним у рядку списку).
public struct AgentConversationSnippet: Equatable, Sendable {
    public var before: String
    public var match: String
    public var after: String
}

/// Одне повідомлення розмови — одиниця виділення («Вибрано 3 повідомлення») і копіювання.
public struct AgentConversationMessage: Identifiable, Equatable, Sendable {
    public enum Role: String, Sendable { case me, agent, steps, error }
    public var runId: String
    public var role: Role
    public var text: String
    public var at: Date
    /// Номер ходу з 1.
    public var turn: Int
    /// Для `steps` — рядки кроків.
    public var steps: [String] = []
    public var id: String { runId + ":" + role.rawValue }
}

public enum AgentConversationList {
    /// Групи за днями; `isNow` — що працює або питає сьогодні. Порожні групи не повертаються, порядок розмов зберігається.
    public static func sections(_ convs: [AgentConversation], now: Date = Date(), calendar: Calendar = .local,
                                isNow: (AgentConversation) -> Bool) -> [AgentConversationSection] {
        var buckets: [AgentConversationSection.Day: [AgentConversation]] = [:]
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let week = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        for c in convs {
            let d = c.updatedAt
            let day: AgentConversationSection.Day
            if isNow(c) { day = .now }
            else if d >= today { day = .today }
            else if d >= yesterday { day = .yesterday }
            else if d >= week { day = .week }
            else { day = .earlier }
            buckets[day, default: []].append(c)
        }
        return AgentConversationSection.Day.allCases.compactMap { day in
            buckets[day].map { AgentConversationSection(day: day, conversations: $0) }
        }
    }

    public enum Match: Equatable, Sendable {
        /// Порожній запит або збіг у назві.
        case title
        /// Збіг у тексті ходу — шматок навколо.
        case text(AgentConversationSnippet)
    }

    /// Пошук по назвах і тексту ходів (моє повідомлення і відповідь агента), без регістру й діакритики; nil — не збіглося.
    public static func match(_ c: AgentConversation, query: String) -> Match? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return .title }
        if c.title.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) != nil { return .title }
        for r in c.runs.reversed() {
            for text in [r.resultText ?? "", AgentConversations.myText(r.kind)] {
                if let s = snippet(text, query: q) { return .text(s) }
            }
        }
        return nil
    }

    /// Розмови, що підходять під фільтр і пошук, у тому ж порядку.
    public static func filter(_ convs: [AgentConversation], query: String, filter: AgentConversationFilter,
                              kind: (AgentConversation) -> AgentConversationKind) -> [AgentConversation] {
        convs.filter { filter.matches(kind($0)) && match($0, query: query) != nil }
    }

    /// Скільки розмов під кожен чип з урахуванням пошуку («Усі · 3», «Хвости · 2»).
    public static func counts(_ convs: [AgentConversation], query: String,
                              kind: (AgentConversation) -> AgentConversationKind) -> [AgentConversationFilter: Int] {
        var out: [AgentConversationFilter: Int] = [:]
        for c in convs where match(c, query: query) != nil {
            out[.all, default: 0] += 1
            out[kind(c).filter, default: 0] += 1
        }
        return out
    }

    /// «…правило **Cloudflare** вже додано?» — до 24 символів перед збігом і до 60 після, в один рядок.
    public static func snippet(_ text: String, query: String, before: Int = 24, after: Int = 60) -> AgentConversationSnippet? {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        guard let r = flat.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        let head = flat[..<r.lowerBound]
        let tail = flat[r.upperBound...]
        var b = String(head.suffix(before))
        if b.count < head.count { b = "…" + String(b.drop(while: { $0 != " " }).drop(while: { $0 == " " })) }
        var a = String(tail.prefix(after))
        if a.count < tail.count { a += "…" }
        return AgentConversationSnippet(before: b, match: String(flat[r]), after: a)
    }

    /// Повідомлення розмови по порядку: моє → кроки ходу (якщо були) → відповідь агента або помилка.
    /// `steps` — рядки кроків ходу (аппка читає з запису запуску).
    public static func messages(_ runs: [AgentRunRecord], steps: (AgentRunRecord) -> [String] = { _ in [] }) -> [AgentConversationMessage] {
        var out: [AgentConversationMessage] = []
        for (i, r) in runs.enumerated() {
            let turn = i + 1
            out.append(.init(runId: r.id, role: .me, text: AgentConversations.myText(r.kind).trimmingCharacters(in: .whitespacesAndNewlines),
                             at: r.startedAt, turn: turn))
            let s = steps(r)
            if !s.isEmpty { out.append(.init(runId: r.id, role: .steps, text: "", at: r.startedAt, turn: turn, steps: s)) }
            let reply = (r.resultText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            switch r.status {
            case .running: break
            case .error, .stopped:
                out.append(.init(runId: r.id, role: .error, text: reply.isEmpty ? r.status.title : reply, at: r.endedAt ?? r.startedAt, turn: turn))
            case .success, .question:
                if !reply.isEmpty { out.append(.init(runId: r.id, role: .agent, text: reply, at: r.endedAt ?? r.startedAt, turn: turn)) }
            }
        }
        return out
    }

    /// Вибране (або вся розмова з кроками — «Копіювати все») як Markdown.
    public static func markdown(_ msgs: [AgentConversationMessage], title: String? = nil, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA"); f.timeZone = timeZone; f.dateFormat = "dd.MM HH:mm"
        var out: [String] = title.map { ["# \($0)"] } ?? []
        for m in msgs {
            switch m.role {
            case .me: out.append("**Ти** · \(f.string(from: m.at))\n\n\(m.text)")
            case .agent: out.append("**Агент** · \(f.string(from: m.at))\n\n\(m.text)")
            case .error: out.append("**Агент** · \(f.string(from: m.at)) · хід \(m.turn) обірвався\n\n\(m.text)")
            case .steps:
                out.append("**Хід \(m.turn) · \(m.steps.count) \(plural(m.steps.count, "крок", "кроки", "кроків"))**\n\n"
                           + m.steps.map { "- `\($0.replacingOccurrences(of: "`", with: "'"))`" }.joined(separator: "\n"))
            }
        }
        return out.joined(separator: "\n\n")
    }

    /// Діапазон виділення ⇧-кліком або перетягуванням: від `anchor` до `id` у порядку `order` (обидва включно).
    public static func range(from anchor: String, to id: String, in order: [String]) -> [String] {
        guard let a = order.firstIndex(of: anchor), let b = order.firstIndex(of: id) else { return [id] }
        return Array(order[min(a, b)...max(a, b)])
    }

    /// «Повторити» після помилки: розмова лишається, хід іде в ту саму сесію (MAIN-04e). Треди, Збір, модулі й службові
    /// запуски повторюються своїм видом; задача і свій промпт, якщо сесія вже є, — відповіддю в неї.
    public static func retryJob(for r: AgentRunRecord, in c: AgentConversation) -> AgentJobKind {
        switch r.kind {
        case .task, .custom:
            if let sid = c.runs.last(where: { $0.sessionId != nil })?.sessionId { return .reply(sessionId: sid, text: AgentConversations.myText(r.kind)) }
            return r.kind
        default:
            return r.kind
        }
    }

    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let m10 = n % 10, m100 = n % 100
        if m10 == 1 && m100 != 11 { return one }
        if (2...4).contains(m10) && !(12...14).contains(m100) { return few }
        return many
    }
}

extension ModuleCreate {
    /// Крок розмови «Новий модуль» на картці у вкладці «Агент»: «план ✓ дані ✓ код перевірка увімкнути» (MAIN-04d).
    public struct Step: Equatable, Sendable {
        public enum State: Equatable, Sendable { case done, current, todo }
        public var title: String
        public var state: State
    }

    /// Перший незроблений крок — поточний (акцентом), решта після нього — сірі.
    /// `planned` — агент відповів хоч раз; `data` — показав зразок даних або вже почали писати; `written` — папка модуля є;
    /// `checked` — написано і агент більше не працює; `enabled` — модуль увімкнено.
    public static func steps(planned: Bool, data: Bool, written: Bool, checked: Bool, enabled: Bool) -> [Step] {
        let flags = [("план", planned), ("дані", data || written), ("код", written), ("перевірка", checked), ("увімкнути", enabled)]
        var current = false
        return flags.map { title, done in
            if done { return Step(title: title, state: .done) }
            if !current { current = true; return Step(title: title, state: .current) }
            return Step(title: title, state: .todo)
        }
    }
}
