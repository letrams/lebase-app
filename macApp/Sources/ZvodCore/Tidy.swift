import Foundation

/// MAIN-01h «Порядок» (24.11): пропозиції локальної моделі, як навести лад у хвостах і мітах — злити схожі, закрити
/// застарілі, дати міту проєкт. Модель лише пропонує; дія — людини, наявними редакторами. Тут — кандидати без моделі
/// (модель їх підтверджує в аппці, `LocalTidy`), сховище і застосування. `local-model.md`.
public struct TidySuggestion: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case merge, stale, meeting
        /// MAIN-01h «сфера» (25.11): хвіст, схоже, не в тій сфері — «Перенести».
        case sphere
        /// Мітка в «усі ›» і на хвості.
        public var tag: String {
            switch self {
            case .merge: return "злити"
            case .stale: return "застаріла"
            case .meeting: return "міт"
            case .sphere: return "сфера"
            }
        }
        /// Вид для `LocalModelStats`.
        public var statKind: String { "tidy-" + rawValue }
    }

    public var id: String
    public var kind: Kind
    /// Код сфери (фокус фільтрує за ним).
    public var project: String?
    /// merge — хвіст, що лишається; stale — сам хвіст; meeting — назва міту.
    public var task: String
    /// merge — хвіст, що стане коментарем; meeting — файл міту (`meetings/…md`).
    public var other: String?
    /// meeting — запропонований код проєкту.
    public var target: String?
    /// Коротко чому: «той самий клієнт і місяць», «34 дні без руху».
    public var why: String?
    public var createdAt: Date

    public init(id: String, kind: Kind, project: String? = nil, task: String, other: String? = nil, target: String? = nil,
                why: String? = nil, createdAt: Date = Date()) {
        self.id = id; self.kind = kind; self.project = project; self.task = task; self.other = other; self.target = target
        self.why = why; self.createdAt = createdAt
    }
}

public struct TidyState: Codable, Equatable, Sendable {
    public var suggestions: [TidySuggestion] = []
    /// «Не треба» — ці id більше не пропонуємо.
    public var dismissed: [String] = []
    /// Остання робота моделі (SET-14c): коли, скільки переглянула, скільки пропозицій дала.
    public var lastRun: Date?
    public var scannedTails = 0
    public var scannedMeetings = 0
    public var proposed = 0
    /// Нова пропозиція на «Сьогодні» — не частіше разу на день: яку показали і коли.
    public var shownId: String?
    public var shownDay: String?
    /// MAIN-01h «сфера»: хвости, які модель уже перевірила (id `sphere:<ключ>`), — вдруге не питаємо; до 500.
    public var sphereChecked: [String]?
    public init() {}

    public mutating func markSphereChecked(_ ids: [String]) {
        var all = (sphereChecked ?? []) + ids.filter { !(sphereChecked ?? []).contains($0) }
        if all.count > 500 { all.removeFirst(all.count - 500) }
        sphereChecked = all
    }

    public static let key = "tidy"

    public static func load(lebase: URL) -> TidyState {
        guard let data = try? Data(contentsOf: lebase.appendingPathComponent(FirstRun.relativePath)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let v = obj[key], let raw = try? JSONSerialization.data(withJSONObject: v) else { return TidyState() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(TidyState.self, from: raw)) ?? TidyState()
    }

    public static func save(_ s: TidyState, lebase: URL) {
        var s = s
        s.dismissed = Array(s.dismissed.suffix(500))
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let raw = try? enc.encode(s), let v = try? JSONSerialization.jsonObject(with: raw) else { return }
        LocalFile.update(lebase: lebase) { $0[key] = v }
    }

    /// Пропозиції до показу: не відхилені, у фокусі — лише цієї сфери.
    public func pending(focus: String?) -> [TidySuggestion] {
        let gone = Set(dismissed)
        return suggestions.filter { !gone.contains($0.id) && (focus == nil || $0.project == nil || $0.project == focus) }
    }

    /// Додати нові (не відхилені й не наявні), прибрати ті, чиїх хвостів уже немає (`alive` — чи ще актуальна).
    public mutating func merge(_ fresh: [TidySuggestion], alive: (TidySuggestion) -> Bool) {
        let gone = Set(dismissed)
        suggestions = suggestions.filter(alive)
        let have = Set(suggestions.map(\.id))
        suggestions += fresh.filter { !gone.contains($0.id) && !have.contains($0.id) && alive($0) }
    }

    public mutating func dismiss(_ id: String) {
        suggestions.removeAll { $0.id == id }
        if !dismissed.contains(id) { dismissed.append(id) }
    }

    /// Повернути відхилену «Не треба» (скасування): знову серед пропозицій і не в `dismissed`.
    public mutating func undismiss(_ s: TidySuggestion) {
        dismissed.removeAll { $0 == s.id }
        if !suggestions.contains(where: { $0.id == s.id }) { suggestions.append(s) }
    }

    public mutating func resolve(_ id: String) { suggestions.removeAll { $0.id == id } }

    /// SET-14c: «остання робота 16:40 · переглянула 62 хвости і 3 міти · 4 пропозиції»; ще не працювала — «чекаю змін у базі».
    public func lastWorkLine(calendar: Calendar = .local) -> String {
        guard let at = lastRun else { return "чекаю змін у базі" }
        let f = DateFormatter(); f.calendar = calendar; f.timeZone = calendar.timeZone
        f.dateFormat = calendar.isDateInToday(at) ? "HH:mm" : "dd.MM HH:mm"
        var s = "остання робота \(f.string(from: at)) · переглянула \(scannedTails) \(Plural.uk(scannedTails, "хвіст", "хвости", "хвостів"))"
        if scannedMeetings > 0 { s += " і \(scannedMeetings) \(Plural.uk(scannedMeetings, "міт", "міти", "мітів"))" }
        return s + " · \(proposed) \(Plural.uk(proposed, "пропозиція", "пропозиції", "пропозицій"))"
    }
}

public enum Tidy {
    /// Хвіст без руху довше — кандидат «застаріла».
    public static let staleDays = 30
    /// Скільки пар «злити» показувати моделі за прогін (кожна ~1 с).
    public static let maxPairs = 6

    static func key(_ t: String) -> String { MeetingTasks.key(t) }

    public static func mergeId(_ a: String, _ b: String) -> String {
        let k = [key(a), key(b)].sorted()
        return "merge:" + k.joined(separator: "|")
    }

    /// Пари відкритих хвостів однієї сфери, схожі словами (частина спільних основ ≥ 0,5): модель вирішить, чи це одна задача.
    /// Дуже схожі (≥ 0,7) теж сюди — `SimilarTask` ловить їх лише при створенні.
    public static func mergeCandidates(_ doc: TasksDocument, limit: Int = maxPairs) -> [(TaskItem, TaskItem, Double)] {
        let open = doc.openItems.filter { !$0.isAI && !$0.isNotMine }
        let stems = open.map { SimilarTask.stems($0.text) }
        var out: [(TaskItem, TaskItem, Double)] = []
        for i in open.indices {
            for j in open.indices where j > i && open[i].project == open[j].project {
                let s = SimilarTask.score(stems[i], stems[j])
                if s >= 0.5 { out.append((open[i], open[j], s)) }
            }
        }
        return Array(out.sorted { $0.2 > $1.2 }.prefix(limit))
    }

    /// Відкриті хвости без руху понад `days` (дата джерела і коментарів — `lastTouched`), без дедлайну попереду.
    public static func staleCandidates(_ doc: TasksDocument, now: Date = Date(), days: Int = staleDays, calendar: Calendar = .local) -> [TidySuggestion] {
        doc.openItems.filter { !$0.isAI && !$0.isNotMine }.compactMap { t in
            guard let last = t.lastTouched(now: now, calendar: calendar) else { return nil }
            let d = calendar.dateComponents([.day], from: calendar.startOfDay(for: last), to: calendar.startOfDay(for: now)).day ?? 0
            guard d > days else { return nil }
            if let due = t.deadline?.date, due >= calendar.startOfDay(for: now) { return nil }
            return TidySuggestion(id: "stale:" + key(t.text), kind: .stale, project: t.project?.code, task: t.text,
                                  why: "\(d) \(Plural.uk(d, "день", "дні", "днів")) без руху", createdAt: now)
        }
    }

    /// MAIN-01h «сфера»: свіжі хвости (джерело за `days` днів) зі сферою, яких модель ще не перевіряла; до `limit` за прогін.
    public static func sphereCandidates(_ doc: TasksDocument, checked: Set<String>, now: Date = Date(), days: Int = 14, limit: Int = 4) -> [TaskItem] {
        let cut = now.addingTimeInterval(-Double(days) * 86400)
        return Array(doc.openItems.filter { t in
            guard !t.isAI, !t.isNotMine, t.project != nil, !checked.contains(sphereId(t.text)) else { return false }
            return (t.sourceDate(now: now) ?? .distantPast) >= cut
        }.prefix(limit))
    }

    public static func sphereId(_ text: String) -> String { "sphere:" + key(text) }

    /// Чи ще актуальна пропозиція для цього стану tasks.md (хвости на місці, відкриті).
    public static func alive(_ s: TidySuggestion, in doc: TasksDocument) -> Bool {
        let open = Set(doc.openItems.map { key($0.text) })
        switch s.kind {
        case .merge: return open.contains(key(s.task)) && s.other.map { open.contains(key($0)) } == true
        case .stale: return open.contains(key(s.task))
        case .meeting: return true
        case .sphere:   // хвіст відкритий і досі в тій самій сфері (не перенесли руками)
            return doc.openItems.contains { key($0.text) == key(s.task) && $0.project?.code == s.project }
        }
    }

    public static func item(_ text: String, in doc: TasksDocument) -> TaskItem? {
        let k = key(text)
        return doc.openItems.first { key($0.text) == k }
    }

    /// «Злити»: `drop` стає коментарем у `keep` («злито: <текст>»), її рядок прибирається.
    public static func merge(keep: TaskItem, drop: TaskItem, in doc: TasksDocument, at now: Date = Date()) throws -> [String] {
        var lines = try TasksEditor.comment("злито: " + drop.text, on: keep, in: doc, at: now)
        guard let i = TasksEditor.locate(drop, in: lines) else { throw TasksEditError.itemNotFound(drop.text) }
        lines.remove(at: i)
        return lines
    }

    /// «Скасувати ⌘Z» для будь-якої дії «Порядку»: повернути рядки, якщо файл з тих пір не змінювали; інакше nil.
    public static func undo(before: [String], after: [String], current: [String]) -> [String]? {
        current == after ? before : nil
    }
}
