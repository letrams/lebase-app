import Foundation

/// SET-14d (25.11, макет чекає): історія того, що робила локальна модель — кожна пропозиція окремим записом:
/// коли, який вид, коротко що саме, чим скінчилось. Підсумки (`LocalModelStats`, «остання робота» `TidyState`) не
/// кажуть, що саме вона пропонувала вчора. Лежить у `.lebase/local.json` → `localModelLog` (на цьому Mac, не в git,
/// нікуди не відправляється); 30 днів, до 500 записів. Екрана ще немає — запис іде, щоб історія накопичилась до макета.
public struct LocalModelLog: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable, Identifiable {
        /// id пропозиції (як у `TidySuggestion.id`) або випадковий для разових.
        public var id: String
        public var at: Date
        /// Вид як у `LocalModelStats`: `sphere`, `tidy-merge`, `tidy-stale`, `tidy-meeting`, `module:<id>`.
        public var kind: String
        /// Що саме, для людини: «злити «…» і «…»».
        public var what: String
        /// nil — чекає рішення (або рішення не буває: підказка модулю).
        public var outcome: LocalModelOutcome?
        public var decidedAt: Date?
        /// Куди лягло / на що дивитись: текст задачі (злити, закрити, сфера), `meetings/<файл>` (міт), id модуля.
        public var ref: String?
        /// Другий рядок: чому зникла без рішення, причина збою.
        public var reason: String?

        /// Мітка виду в рядку історії (SET-14d).
        public var tag: String {
            if outcome == .failed { return "збій" }
            switch kind {
            case "tidy-merge": return "злити"
            case "tidy-stale": return "закрити"
            case "tidy-meeting": return "міт"
            case "tidy-sphere": return "сфера"
            case "sphere": return "сфера"
            default: return kind.hasPrefix("module:") ? "модуль" : kind
            }
        }

        /// Чим скінчилось — праворуч; nil — нічого (підказка модулю без відповіді «згодилась / ні»).
        public var outcomeLabel: String? {
            switch outcome {
            case .accepted?, .edited?: return "прийнято"
            case .rejected?: return "не треба"
            case .ignored?: return "без рішення"
            case .failed?: return "збій"
            case nil: return kind.hasPrefix("tidy-") ? "чекає ›" : nil
            }
        }
    }

    /// Чипи-фільтр SET-14d: Усе / Порядок / ⌥Space / Модулі.
    public enum Group: String, CaseIterable, Sendable {
        case all, tidy, quick, modules
        public var title: String {
            switch self {
            case .all: return "Усе"
            case .tidy: return "Порядок"
            case .quick: return "⌥Space"
            case .modules: return "Модулі"
            }
        }
        public func matches(_ e: Entry) -> Bool {
            switch self {
            case .all: return true
            case .tidy: return e.kind.hasPrefix("tidy-")
            case .quick: return e.kind == "sphere"
            case .modules: return e.kind.hasPrefix("module:")
            }
        }
    }

    /// «прийнято 31 · не треба 9 · без рішення 4 · збоїв 2» — за весь журнал (30 днів); нульові частини не пишемо.
    public var summary: String {
        var acc = 0, rej = 0, ign = 0, fail = 0
        for e in entries {
            switch e.outcome {
            case .accepted?, .edited?: acc += 1
            case .rejected?: rej += 1
            case .ignored?: ign += 1
            case .failed?: fail += 1
            case nil: break
            }
        }
        return [acc > 0 ? "прийнято \(acc)" : nil, rej > 0 ? "не треба \(rej)" : nil,
                ign > 0 ? "без рішення \(ign)" : nil, fail > 0 ? "збоїв \(fail)" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    /// «СЬОГОДНІ» / «ВЧОРА» / «ПН, 23 ЛИСТОПАДА».
    public static func dayTitle(_ day: String, now: Date) -> String {
        guard let d = DateFormats.isoDay.date(from: day) else { return day }
        if Calendar.local.isDate(d, inSameDayAs: now) { return "СЬОГОДНІ" }
        if let y = Calendar.local.date(byAdding: .day, value: -1, to: now), Calendar.local.isDate(d, inSameDayAs: y) { return "ВЧОРА" }
        let f = DateFormatter(); f.locale = Locale(identifier: "uk_UA"); f.timeZone = .current; f.dateFormat = "EE, d MMMM"
        return f.string(from: d).uppercased()
    }

    /// Збоїв поспіль наприкінці журналу (від найновішого) — з 3 і більше «Надіслати розробнику».
    public var failuresInARow: Int {
        var n = 0
        for e in entries.reversed() { if e.outcome == .failed { n += 1 } else { break } }   // записи йдуть за часом
        return n
    }

    public mutating func clear() { entries = [] }

    public static let key = "localModelLog"
    public static let keepDays = 30
    public static let maxEntries = 500
    static let maxWhat = 160

    public var entries: [Entry] = []
    public init(entries: [Entry] = []) { self.entries = entries }

    static func short(_ s: String) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        return one.count > maxWhat ? String(one.prefix(maxWhat - 1)) + "…" : one
    }

    /// Нова пропозиція, що чекає рішення (та сама вже є — нічого).
    public mutating func proposed(id: String, kind: String, what: String, ref: String? = nil, at now: Date = Date()) {
        guard !entries.contains(where: { $0.id == id && $0.outcome == nil }) else { return }
        entries.append(Entry(id: id, at: now, kind: kind, what: Self.short(what), ref: ref))
        prune(now: now)
    }

    /// Рішення по пропозиції; немає такої, що чекає, — новий запис уже з рішенням.
    public mutating func decide(id: String, kind: String, what: String, ref: String? = nil, _ outcome: LocalModelOutcome, at now: Date = Date()) {
        if let i = entries.lastIndex(where: { $0.id == id && $0.outcome == nil }) {
            entries[i].outcome = outcome; entries[i].decidedAt = now
        } else {
            entries.append(Entry(id: id, at: now, kind: kind, what: Self.short(what), outcome: outcome, decidedAt: now, ref: ref))
        }
        prune(now: now)
    }

    /// Разовий запис (вгадана сфера, збій, підказка модулю).
    public mutating func add(kind: String, what: String, ref: String? = nil, reason: String? = nil, _ outcome: LocalModelOutcome?, at now: Date = Date()) {
        entries.append(Entry(id: UUID().uuidString, at: now, kind: kind, what: Self.short(what), outcome: outcome,
                             decidedAt: outcome == nil ? nil : now, ref: ref, reason: reason.map(Self.short)))
        prune(now: now)
    }

    /// Модуль сказав, чи згодилась підказка: остання без рішення від цього модуля.
    public mutating func decideLatest(kind: String, _ outcome: LocalModelOutcome, at now: Date = Date()) {
        guard let i = entries.lastIndex(where: { $0.kind == kind && $0.outcome == nil }) else { return }
        entries[i].outcome = outcome; entries[i].decidedAt = now
    }

    /// Пропозиції «Порядку», що зникли без рішення (задачу закрили, файл змінився), — `ignored`.
    public mutating func expire(alive: Set<String>, kinds: Set<String>, at now: Date = Date()) {
        for i in entries.indices where entries[i].outcome == nil && kinds.contains(entries[i].kind) && !alive.contains(entries[i].id) {
            entries[i].outcome = .ignored; entries[i].decidedAt = now
            let days = Int(now.timeIntervalSince(entries[i].at) / 86400)
            entries[i].reason = (days >= 1 ? "зникла через \(days) \(Plural.uk(days, "день", "дні", "днів"))" : "зникла того ж дня")
                + " — задачу закрито чи змінено"
        }
    }

    mutating func prune(now: Date) {
        let cut = now.addingTimeInterval(-Double(Self.keepDays) * 86400)
        entries.removeAll { $0.at < cut }
        if entries.count > Self.maxEntries { entries.removeFirst(entries.count - Self.maxEntries) }
    }

    /// Новіші зверху, по днях — для майбутнього екрана.
    public func byDay() -> [(day: String, entries: [Entry])] {
        let groups = Dictionary(grouping: entries.sorted { $0.at > $1.at }) { DateFormats.isoDay.string(from: $0.at) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!) }
    }

    // MARK: Файл

    public static func load(lebase: URL) -> LocalModelLog {
        guard let data = try? Data(contentsOf: lebase.appendingPathComponent(FirstRun.relativePath)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let v = obj[key], let raw = try? JSONSerialization.data(withJSONObject: v) else { return LocalModelLog() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(LocalModelLog.self, from: raw)) ?? LocalModelLog()
    }

    public static func save(_ l: LocalModelLog, lebase: URL) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let raw = try? enc.encode(l), let v = try? JSONSerialization.jsonObject(with: raw) else { return }
        LocalFile.update(lebase: lebase) { $0[key] = v }
    }

    /// Змінити й зберегти одним кроком.
    public static func update(lebase: URL, _ f: (inout LocalModelLog) -> Void) {
        var l = load(lebase: lebase)
        f(&l)
        save(l, lebase: lebase)
    }
}

public extension TidySuggestion {
    /// Ціль для історії: merge / stale — задача, що лишається; meeting — файл міту.
    var logRef: String? { kind == .meeting ? other : task }

    /// Рядок для історії моделі: що саме пропонувала.
    var logLine: String {
        switch kind {
        case .merge: return "злити «\(task)» і «\(other ?? "")»"
        case .stale: return "закрити «\(task)»" + (why.map { " — \($0)" } ?? "")
        case .meeting: return "міту «\(task)» — сфера \(target ?? "?")"
        case .sphere: return "«\(task)» → сфера \(target ?? "?")"
        }
    }
}
