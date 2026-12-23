import Foundation

// Відгук і статистика розробнику (docs/specs/feedback.md → «Доставка», settings.md → «Розробникам»): бекенд Lebase
// (`backend/`, Cloudflare Worker) — `POST /v1/feedback` і `/v1/stats`. Відправлене спершу лягає в чергу на диску
// (`~/Library/Application Support/Lebase/outbox/`, не в базу і не в git) і йде, коли є мережа (offline.md).

/// Адреса й ключ бекенду — з Info.plist збірки (`LebaseBackendURL`, `LebaseIngestKey`; підставляє `make-app.sh` з
/// `Support/backend.local`, якого немає в git). Ключ вважається публічним — він лише відсікає випадкове сміття.
public struct DevBackend: Equatable, Sendable {
    public var url: URL
    public var key: String

    public init?(url: String?, key: String?) {
        guard let s = url?.trimmingCharacters(in: .whitespaces), let u = URL(string: s), u.scheme == "https",
              let k = key?.trimmingCharacters(in: .whitespaces), !k.isEmpty else { return nil }
        self.url = u; self.key = k
    }

    public func request(_ item: OutboxItem, install: String) -> URLRequest {
        var r = URLRequest(url: url.appendingPathComponent(item.kind == .feedback ? "v1/feedback" : "v1/stats"), timeoutInterval: 60)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue(key, forHTTPHeaderField: "X-Lebase-Key")
        r.setValue(install, forHTTPHeaderField: "X-Lebase-Install")
        r.httpBody = item.body
        return r
    }
}

/// Відгук у форматі бекенду (`backend/README.md`).
public struct FeedbackPayload: Codable, Equatable, Sendable {
    public struct Moment: Codable, Equatable, Sendable {
        public var question: String; public var answer: String
        public init(question: String, answer: String) { self.question = question; self.answer = answer }
    }
    public struct Shot: Codable, Equatable, Sendable { public var png_base64: String; public var redacted: Int }

    public var id: String
    public var kind: String
    public var text: String
    public var source: String
    public var moment: Moment?
    public var diagnostics: String?
    /// «Як відповісти» (FB-01, 19.11): @telegram чи пошта — лише якщо людина сама вписала в аркуші; nil — анонімно.
    public var contact: String?
    public var screenshot: Shot?
    public var app_version: String
    public var build: String
    public var created_at: String

    public init(id: String = UUID().uuidString.lowercased(), kind: FeedbackKind, text: String, source: String,
                moment: Moment? = nil, diagnostics: String?, contact: String? = nil, png: Data?, redacted: Int,
                appVersion: String, build: String, now: Date = Date()) {
        self.id = id; self.kind = kind.rawValue; self.text = text; self.source = source; self.moment = moment
        self.diagnostics = diagnostics
        self.contact = Self.contact(contact)
        self.screenshot = png.map { Shot(png_base64: $0.base64EncodedString(), redacted: redacted) }
        self.app_version = appVersion; self.build = build
        let f = ISO8601DateFormatter(); f.timeZone = .current
        self.created_at = f.string(from: now)
    }

    public func encoded() -> Data { (try? JSONEncoder().encode(self)) ?? Data() }

    /// Контакт для відповіді: один рядок, обрізаний, до 200 символів (ліміт бекенду); порожній — nil.
    public static func contact(_ s: String?) -> String? {
        guard let t = s?.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return String(t.prefix(200))
    }

    /// FB-01c: що людина вписала в «Як відповісти». `other` — не схоже на пошту чи @нік (жовта підказка, надіслати можна).
    public enum ContactKind: Equatable, Sendable {
        case none, telegram, email, other
    }

    public static func contactKind(_ s: String?) -> ContactKind {
        guard let t = contact(s) else { return .none }
        if t.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]{2,}$"#, options: .regularExpression) != nil { return .email }
        if t.range(of: #"^(@|(https?://)?t\.me/)[A-Za-z0-9_]{4,32}$"#, options: .regularExpression) != nil { return .telegram }
        return .other
    }

    /// FB-01c: тост після «Надіслати» (з мережею): «Дякую! Відповімо в Telegram — @нік» / «Надіслано анонімно».
    public static func thanks(contact s: String?) -> String {
        guard let t = contact(s) else { return "Дякую! Надіслано анонімно" }
        switch contactKind(t) {
        case .telegram:
            let nick = t.replacingOccurrences(of: #"^(https?://)?t\.me/"#, with: "@", options: .regularExpression)
            return "Дякую! Відповімо в Telegram — \(nick)"
        case .email: return "Дякую! Відповімо на пошту — \(t)"
        case .none, .other: return "Дякую! Відповімо — \(t)"
        }
    }
}

/// Елемент черги — файл `<id>.json`: що і куди, тіло як піде, скільки спроб.
public struct OutboxItem: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case feedback, stats }
    public var id: String
    public var kind: Kind
    public var body: Data
    public var attempts: Int
    public var createdAt: Date
    public var nextAttempt: Date?

    public init(id: String, kind: Kind, body: Data, createdAt: Date = Date()) {
        self.id = id; self.kind = kind; self.body = body; self.attempts = 0; self.createdAt = createdAt
    }
}

public enum OutboxOutcome: Equatable, Sendable {
    /// Прийнято (або вже було прийнято) — прибрати з черги.
    case done
    /// Бекенд відмовив назавжди (не той формат, завелике) — прибрати, повтор не допоможе.
    case drop
    /// Мережа, 5xx, 429, ключ — спробувати пізніше.
    case retry(after: TimeInterval)
}

public enum Outbox {
    /// Тиждень у черзі без успіху — відгук застарів, статистика тим паче.
    public static let maxAge: TimeInterval = 14 * 86_400

    public static func outcome(status: Int?, retryAfter: String?, attempts: Int) -> OutboxOutcome {
        guard let status else { return .retry(after: backoff(attempts)) }
        switch status {
        case 200..<300, 409: return .done
        case 400, 413, 415, 422: return .drop
        case 429:
            let s = retryAfter.flatMap(TimeInterval.init) ?? 3600
            return .retry(after: max(60, min(s, 86_400)))
        default: return .retry(after: backoff(attempts))
        }
    }

    /// 1, 2, 4… хв, не довше години.
    public static func backoff(_ attempts: Int) -> TimeInterval { min(3600, 60 * pow(2, Double(max(0, min(attempts, 6))))) }

    public static func expired(_ item: OutboxItem, now: Date) -> Bool { now.timeIntervalSince(item.createdAt) > maxAge }

    public static func due(_ item: OutboxItem, now: Date) -> Bool { item.nextAttempt.map { $0 <= now } ?? true }

    // MARK: Файли

    public static func save(_ item: OutboxItem, dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        try e.encode(item).write(to: dir.appendingPathComponent("\(item.id).json"), options: .atomic)
    }

    public static func load(dir: URL) -> [OutboxItem] {
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? d.decode(OutboxItem.self, from: Data(contentsOf: $0)) }
            .sorted { $0.createdAt < $1.createdAt }
    }

    public static func remove(_ id: String, dir: URL) {
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("\(id).json"))
    }
}

/// Тижнева статистика (SET-01b «Ділитися цифрами з розробниками»): раз на тиждень — за минулий повний тиждень.
public enum StatsShare {
    /// Понеділок минулого тижня (ключ `week` у `UsageShare`), якщо його ще не відправляли.
    public static func dueWeek(now: Date, lastSent: String?, calendar: Calendar = .local) -> Date? {
        var cal = calendar; cal.firstWeekday = 2
        guard let thisWeek = cal.dateInterval(of: .weekOfYear, for: now)?.start,
              let last = cal.date(byAdding: .day, value: -7, to: thisWeek) else { return nil }
        let key = UsageStats.dayKey(last, calendar: cal)
        return key == lastSent ? nil : last
    }
}
