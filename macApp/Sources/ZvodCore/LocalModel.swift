import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Локальна модель Apple (FoundationModels, macOS 26+): чат без мережі й без витрат на токени.
/// Проба: стан доступності, текстова розмова (цілком і потоком) і одна структурована відповідь (`@Generable`).
/// Контекст ≈ 4K токенів — лише короткі шматки, не файли бази; приватне сюди так само не віддається.
public enum LocalModel {
    public enum Status: Equatable, Sendable {
        case available
        /// Apple Intelligence вимкнено в Системних параметрах.
        case notEnabled
        /// Mac не підтримує Apple Intelligence.
        case notEligible
        /// Модель ще завантажується.
        case notReady
        /// macOS старша за 26 або SDK без FoundationModels.
        case unsupported
        case other(String)
    }

    public static var status: Status {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            switch SystemLanguageModel.default.availability {
            case .available: return .available
            case .unavailable(.appleIntelligenceNotEnabled): return .notEnabled
            case .unavailable(.deviceNotEligible): return .notEligible
            case .unavailable(.modelNotReady): return .notReady
            case .unavailable(let reason): return .other(String(describing: reason))
            }
        }
        #endif
        return .unsupported
    }

    /// UserDefaults: перемикач «Локальна модель» у Лабораторії (SET-14). Типово вимкнено; без нього локальну модель ніщо не кличе.
    public static let enabledKey = "localModel"

    public enum Failure: Error, Equatable {
        case unavailable(Status)
    }
}

extension LocalModel.Status {
    /// Рядок під перемикачем у Лабораторії.
    public var label: String {
        switch self {
        case .available: return "готова, працює на цьому Mac"
        case .notEnabled: return "увімкни Apple Intelligence у Системних параметрах"
        case .notEligible: return "цей Mac не підтримує Apple Intelligence"
        case .notReady: return "модель ще завантажується — спробуй пізніше"
        case .unsupported: return "потрібна macOS 26 або новіша"
        case .other: return "зараз недоступна"
        }
    }
    public var isAvailable: Bool { self == .available }
    /// На цьому Mac модель не запрацює ніколи (стара macOS, Mac без Apple Intelligence) — рядок у Лабораторії заблокований.
    public var isPermanent: Bool { self == .unsupported || self == .notEligible }
}

extension LocalModel {
    /// Чи підтримує модель українську офіційно (`supportsLocale(uk_UA)`). На 24.11 — ні: відповідає українською,
    /// але Apple її не обіцяє, тож якість міряє `LocalModelStats`, а не блокує.
    public static var ukrainianOfficial: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26, *) { return SystemLanguageModel.default.supportsLocale(Locale(identifier: "uk_UA")) }
        #endif
        return false
    }
}

/// Чим закінчилась одна пропозиція локальної моделі. Кожна пропозиція записується рівно один раз.
public enum LocalModelOutcome: String, Codable, Sendable, CaseIterable {
    /// Прийнято як є.
    case accepted
    /// Прийнято, але людина змінила текст / сферу перед прийняттям.
    case edited
    /// Відхилено.
    case rejected
    /// Не вирішено: пропозиція застаріла (задачу закрили, файл змінився, минуло 7 днів).
    case ignored
    /// Модель не відповіла: помилка, відмова, відповідь поза списком — людина пропозиції не бачила.
    case failed
}

/// Стата якості локальної моделі по видах пропозицій (`kind`: «sphere», «duplicate», «meeting-project»…) —
/// щоб зрозуміти, чи фіча норм. Лежить у `.lebase/local.json` → `localModel` (на цьому Mac, не в git).
/// Один вид у «Ділитися цифрами»: лише лічильники і середній час.
public struct LocalModelShare: Encodable, Equatable, Sendable {
    public var decided: Int, useful: Int, exact: Int, ms: Int
}

public struct LocalModelStats: Codable, Equatable, Sendable {
    public struct Kind: Codable, Equatable, Sendable {
        public var accepted = 0, edited = 0, rejected = 0, ignored = 0, failed = 0
        /// Сума й кількість замірів часу відповіді (мс).
        public var latencyMs = 0, timed = 0
        public init() {}

        public var decided: Int { accepted + edited + rejected }
        public var total: Int { decided + ignored + failed }
        /// Корисні з тих, що людина вирішила: (прийнято + прийнято з правкою) / вирішені. Менше 5 рішень — nil, рано судити.
        public var useful: Double? { decided >= LocalModelStats.minDecided ? Double(accepted + edited) / Double(decided) : nil }
        /// Влучні без правки: прийнято як є / вирішені.
        public var exact: Double? { decided >= LocalModelStats.minDecided ? Double(accepted) / Double(decided) : nil }
        public var avgMs: Int? { timed > 0 ? latencyMs / timed : nil }

        mutating func add(_ o: LocalModelOutcome) {
            switch o {
            case .accepted: accepted += 1
            case .edited: edited += 1
            case .rejected: rejected += 1
            case .ignored: ignored += 1
            case .failed: failed += 1
            }
        }
    }

    public static let minDecided = 5
    public static let key = "localModel"

    public var since: Date?
    public var kinds: [String: Kind] = [:]
    public init() {}

    public mutating func record(_ kind: String, _ outcome: LocalModelOutcome, at now: Date = Date()) {
        if since == nil { since = now }
        kinds[kind, default: Kind()].add(outcome)
    }

    public mutating func timing(_ kind: String, ms: Int) {
        kinds[kind, default: Kind()].latencyMs += max(0, ms)
        kinds[kind, default: Kind()].timed += 1
    }

    /// Усі види разом — для одного рядка в Лабораторії.
    public var overall: Kind {
        kinds.values.reduce(into: Kind()) { a, k in
            a.accepted += k.accepted; a.edited += k.edited; a.rejected += k.rejected
            a.ignored += k.ignored; a.failed += k.failed; a.latencyMs += k.latencyMs; a.timed += k.timed
        }
    }

    /// SET-14b: «прийнято 14 з 18 · 78 %», до `minDecided` рішень — «прийнято 3 з 4 · рано судити»; nil, поки нічого не вирішено.
    public var summary: String? {
        let o = overall
        guard o.decided > 0 else { return nil }
        let base = "прийнято \(o.accepted + o.edited) з \(o.decided)"
        guard let u = o.useful else { return base + " · рано судити" }
        return base + " · \(Int((u * 100).rounded())) %"
    }

    // MARK: SET-14e — по видах

    /// Рядок таблиці «по видах ▾».
    public struct Row: Equatable, Sendable {
        public enum Tone: Equatable, Sendable { case good, normal, low }
        public var kind: String
        public var title: String
        public var decided: Int
        /// «80 %» або «мало рішень» (< `minDecided`).
        public var useful: String
        /// «73 %» або «—».
        public var exact: String
        /// «0,6 с» або «—».
        public var time: String
        /// Менше `minDecided` рішень — рядок приглушений.
        public var few: Bool
        /// Колір «корисні»: від 75 % зелений, нижче 50 % жовтий.
        public var tone: Tone
    }

    /// Назва виду людською мовою; `moduleName` — назва модуля за id (немає — сам id).
    public static func kindTitle(_ kind: String, moduleName: (String) -> String?) -> String {
        switch kind {
        case "sphere": return "Сфера в ⌥Space"
        case "tidy-merge": return "Порядок · злити схожі"
        case "tidy-stale": return "Порядок · закрити застарілі"
        case "tidy-meeting": return "Порядок · сфера міту"
        case "tidy-sphere": return "Порядок · хвіст не в тій сфері"
        default:
            if kind.hasPrefix("module:") { let id = String(kind.dropFirst(7)); return "Модуль «\(moduleName(id) ?? id)»" }
            return kind
        }
    }

    static func order(_ kind: String) -> Int {
        ["sphere": 0, "tidy-merge": 1, "tidy-stale": 2, "tidy-meeting": 3, "tidy-sphere": 4][kind] ?? (kind.hasPrefix("module:") ? 10 : 20)
    }

    /// «0,6 с»; до 100 мс — «0,1 с».
    public static func seconds(_ ms: Int) -> String {
        let v = max(0.1, (Double(ms) / 100).rounded() / 10)
        return String(format: "%.1f с", v).replacingOccurrences(of: ".", with: ",")
    }

    static func pct(_ v: Double) -> String { "\(Int((v * 100).rounded())) %" }

    /// Рядки таблиці: лише види, де є хоч одне рішення; порядок — ⌥Space, «Порядок», модулі за назвою.
    public func rows(moduleName: (String) -> String?) -> [Row] {
        kinds.filter { $0.value.decided > 0 }
            .map { (k, v) -> Row in
                let few = v.useful == nil
                let u = v.useful
                let tone: Row.Tone = u.map { $0 >= 0.75 ? .good : $0 < 0.5 ? .low : .normal } ?? .normal
                return Row(kind: k, title: Self.kindTitle(k, moduleName: moduleName), decided: v.decided,
                           useful: u.map(Self.pct) ?? "мало рішень", exact: few ? "—" : v.exact.map(Self.pct) ?? "—",
                           time: v.avgMs.map(Self.seconds) ?? "—", few: few, tone: few ? .normal : tone)
            }
            .sorted { (Self.order($0.kind), $0.title) < (Self.order($1.kind), $1.title) }
    }

    /// Під таблицею: «з 18 листопада · без рішення 4 · збоїв 2» (нулі не показуються).
    public func footer(calendar: Calendar = .local) -> String {
        let o = overall
        var parts: [String] = []
        if let since {
            let f = DateFormatter(); f.locale = Locale(identifier: "uk_UA"); f.calendar = calendar; f.timeZone = calendar.timeZone
            f.dateFormat = "d MMMM"
            parts.append("з " + f.string(from: since))
        }
        if o.ignored > 0 { parts.append("без рішення \(o.ignored)") }
        if o.failed > 0 { parts.append("збоїв \(o.failed)") }
        return parts.joined(separator: " · ")
    }

    /// «Ділитися цифрами» (SET-14e): по видах лише числа {decided, useful, exact, ms}. Модулі — як у `UsageShare`:
    /// з коробки `module:<id>` (дефіс → «_»), свої — однією сумою `module:own`; `modules == false` — усі модулі одним `modules`.
    public func share(modules: Bool, builtin: Set<String>) -> [String: LocalModelShare] {
        var merged: [String: Kind] = [:]
        for (k, v) in kinds {
            var key = k
            if k.hasPrefix("module:") {
                let id = String(k.dropFirst(7))
                key = !modules ? "modules" : builtin.contains(id) ? "module:" + id.replacingOccurrences(of: "-", with: "_") : "module:own"
            }
            var m = merged[key, default: Kind()]
            m.accepted += v.accepted; m.edited += v.edited; m.rejected += v.rejected
            m.ignored += v.ignored; m.failed += v.failed; m.latencyMs += v.latencyMs; m.timed += v.timed
            merged[key] = m
        }
        return merged.filter { $0.value.decided > 0 }.mapValues {
            LocalModelShare(decided: $0.decided, useful: $0.accepted + $0.edited, exact: $0.accepted, ms: $0.avgMs ?? 0)
        }
    }

    // MARK: Файл

    public static func load(lebase: URL) -> LocalModelStats {
        guard let data = try? Data(contentsOf: lebase.appendingPathComponent(FirstRun.relativePath)),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let v = obj[key], let raw = try? JSONSerialization.data(withJSONObject: v) else { return LocalModelStats() }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode(LocalModelStats.self, from: raw)) ?? LocalModelStats()
    }

    public static func save(_ s: LocalModelStats, lebase: URL) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        guard let raw = try? enc.encode(s), let v = try? JSONSerialization.jsonObject(with: raw) else { return }
        LocalFile.update(lebase: lebase) { $0[key] = v }
    }
}

extension LocalModel {
    /// Прогріти модель (перший запит без цього ≈ 8 с): при старті з увімкненим перемикачем і при ввімкненні.
    /// Без моделі — нічого.
    @MainActor public static func prewarm() {
        #if canImport(FoundationModels)
        if #available(macOS 26, *), status.isAvailable {
            let s = LanguageModelSession()
            s.prewarm()
            warm = s
        }
        #endif
    }
    @MainActor static var warm: AnyObject?
}

#if canImport(FoundationModels)
/// Розмова з локальною моделлю. Історію тримає сесія; один запит за раз.
@available(macOS 26, *)
public final class LocalChat: @unchecked Sendable {
    private let session: LanguageModelSession

    public init(instructions: String) throws {
        let status = LocalModel.status
        guard status == .available else { throw LocalModel.Failure.unavailable(status) }
        session = LanguageModelSession(instructions: instructions)
    }

    public var isResponding: Bool { session.isResponding }

    public func send(_ prompt: String) async throws -> String {
        try await session.respond(to: prompt).content
    }

    /// Потік накопиченого тексту: кожен елемент — уся відповідь на цю мить, не приріст.
    public func stream(_ prompt: String) -> AsyncThrowingStream<String, Error> {
        let stream = session.streamResponse(to: prompt)
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await snapshot in stream { continuation.yield(snapshot.content) }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

/// Структурована відповідь: до якої сфери віднести задачу (перевірка `@Generable` у збірці SwiftPM).
@available(macOS 26, *)
@Generable
struct LocalSpherePick {
    @Guide(description: "Код сфери — рівно один зі списку")
    var code: String
    @Guide(description: "Коротко, чому саме ця сфера, українською")
    var why: String
}

@available(macOS 26, *)
public enum LocalSphereGuess {
    /// `spheres` — пари (код, назва). Відповідь поза списком → nil.
    public static func guess(task: String, spheres: [(code: String, title: String)]) async throws -> (code: String, why: String)? {
        let status = LocalModel.status
        guard status == .available else { throw LocalModel.Failure.unavailable(status) }
        let list = spheres.map { "\($0.code) — \($0.title)" }.joined(separator: "\n")
        let session = LanguageModelSession(instructions: "Ти розкладаєш задачі людини по сферах її життя й роботи. Сфери:\n\(list)")
        let pick = try await session.respond(to: "Задача: \(task)", generating: LocalSpherePick.self).content
        guard spheres.contains(where: { $0.code == pick.code }) else { return nil }
        return (pick.code, pick.why)
    }
}
#endif

#if canImport(FoundationModels)
@available(macOS 26, *)
@Generable
struct LocalSameTask {
    @Guide(description: "true, якщо це та сама справа, лише сформульована інакше; false, якщо різні справи")
    var same: Bool
    @Guide(description: "До 6 слів українською: що спільне — «той самий клієнт і місяць»")
    var why: String
}

/// MAIN-01h «Порядок»: модель підтверджує кандидатів, яких знайшов код (`Tidy`). Приватне сюди не потрапляє —
/// аппка дає лише хвости з tasks.md і назви мітів.
@available(macOS 26, *)
public enum LocalTidy {
    /// Чи дві задачі — одна справа. nil — модель не відповіла (рахується як `failed`).
    public static func sameTask(_ a: String, _ b: String) async throws -> (same: Bool, why: String) {
        let status = LocalModel.status
        guard status == .available else { throw LocalModel.Failure.unavailable(status) }
        let session = LanguageModelSession(instructions: """
            Ти допомагаєш навести лад у списку задач людини. Людина часто записує ту саму справу двічі різними словами: \
            коротко («Рахунок Acme за жовтень») і як дію («Скинути Acme рахунок за жовтень»). Це одна справа — same = true. \
            Ще приклади однієї справи: «Дати Олені доступ до адмінки» і «Доступи Олені в адмінку»; «1:1 з Мариною» і «Провести 1:1 з Мариною». \
            Різні справи — different об'єкти або різні дії з ними: «Рахунок Acme за жовтень» і «Рахунок Acme за листопад»; \
            «Підготувати план релізу» і «Провести реліз». Відповідай same = true, коли це той самий обʼєкт і та сама мета.
            """)
        let r = try await session.respond(to: "Задача 1: \(a)\nЗадача 2: \(b)", generating: LocalSameTask.self).content
        return (r.same, r.why)
    }
}
#endif
