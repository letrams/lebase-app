import Foundation

/// Черга агента на диску: `.lebase/queue.json` (gitignored, як `runs/`), переживає перезапуск і вихід аппки.
/// Пишеться на кожну зміну черги і на старт / кінець запуску. `running` — що йшло в момент запису: якщо аппка
/// вийшла, не дочекавшись кінця, ці задачі при старті стають на голову черги (нічого не губиться).
///
/// ```json
/// {"version": 1, "saved_at": "2026-11-08T10:42:00Z",
///  "running": [{"thread": {"threadId": "…", "title": "…", "text": "…", "prompt": "…"}}],
///  "queue": [{"zvodka": {}, "from": "schedule:18:00"}, {"task": {"text": "…", "project": "zvod"}, "from": "tails"}]}
/// ```
/// Задача — `AgentJobKind` у тому ж кодуванні, що й у заголовку `.lebase/runs/*.jsonl`; `from` — звідки прийшла
/// (`AgentJobOrigin`, MAIN-04c), необовʼязковий: старі файли без нього читаються.
public struct AgentQueueFile: Equatable, Sendable {
    public static let version = 1
    public static let relativePath = ".lebase/queue.json"

    public var running: [AgentJobKind]
    public var queue: [AgentJobKind]
    public var savedAt: Date
    /// Звідки прийшли задачі (`running` і `queue`); задачі без пари — без джерела.
    public var origins: [AgentQueueEntry]

    public init(running: [AgentJobKind] = [], queue: [AgentJobKind] = [], savedAt: Date = Date(), origins: [AgentQueueEntry] = []) {
        self.running = running; self.queue = queue; self.savedAt = savedAt
        // У порядку задач (рівність файлів не залежить від того, в якому порядку ставили джерела).
        var out: [AgentQueueEntry] = []
        for j in running + queue where !out.contains(where: { $0.job == j }) {
            if let o = AgentQueueEntry.origin(of: j, in: origins) { out.append(AgentQueueEntry(j, o)) }
        }
        self.origins = out
    }

    public func origin(of job: AgentJobKind) -> AgentJobOrigin? { AgentQueueEntry.origin(of: job, in: origins) }

    /// Що поставити в чергу при старті: обірвані запуски — першими, далі черга як була. Повторний збір — один.
    public var restored: [AgentJobKind] {
        var out: [AgentJobKind] = []
        for job in running + queue {
            if job.isZvodka, out.contains(where: \.isZvodka) { continue }
            out.append(job)
        }
        return out
    }

    public var isEmpty: Bool { running.isEmpty && queue.isEmpty }

    public static func url(lebase: URL) -> URL { lebase.appendingPathComponent(relativePath) }

    // MARK: - Кодування

    public func encoded() throws -> Data {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let entry = { (j: AgentJobKind) in Entry(job: j, from: origin(of: j)) }
        return try e.encode(Wire(version: Self.version, saved_at: savedAt, running: running.map(entry), queue: queue.map(entry)))
    }

    public enum LoadError: Error, Equatable, CustomStringConvertible {
        /// Не JSON або не той вигляд — файл пошкоджений.
        case corrupt(String)
        /// Записала новіша версія аппки — читаємо, що зрозуміли.
        case newerVersion(Int)
        public var description: String {
            switch self {
            case .corrupt(let s): return "черга пошкоджена: \(s)"
            case .newerVersion(let v): return "черга з новішої версії аппки (v\(v))"
            }
        }
    }

    /// Розбір. Задачі, яких ця версія не знає (новий вид, інші поля), пропускаються по одній, решта лишається;
    /// `skipped` — скільки пропущено. Зіпсований файл — помилка `corrupt`, а не виняток в аппці.
    public static func decode(_ data: Data) -> (file: AgentQueueFile, skipped: Int, error: LoadError?) {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        guard let w = try? d.decode(LossyWire.self, from: data) else {
            let head = String(decoding: data.prefix(60), as: UTF8.self)
            return (AgentQueueFile(), 0, .corrupt(head.isEmpty ? "порожній файл" : head))
        }
        let all = (w.running ?? []) + (w.queue ?? [])
        let running = w.running?.compactMap(\.job) ?? []
        let queue = w.queue?.compactMap(\.job) ?? []
        let skipped = all.count - running.count - queue.count
        let origins = all.compactMap { e in e.job.flatMap { j in e.from.map { AgentQueueEntry(j, $0) } } }
        let file = AgentQueueFile(running: running, queue: queue, savedAt: w.saved_at ?? Date(), origins: origins)
        let v = w.version ?? 0
        return (file, skipped, v > version ? .newerVersion(v) : nil)
    }

    /// Прочитати з бази. Файлу немає — порожня черга без помилки. Пошкоджений — порожня черга, а сам файл
    /// відкладається поруч як `queue.json.bad` (щоб наступний запис його не затер і було що показати розробнику).
    public static func load(lebase: URL) -> (file: AgentQueueFile, skipped: Int, error: LoadError?) {
        let u = url(lebase: lebase)
        guard let data = try? Data(contentsOf: u) else { return (AgentQueueFile(), 0, nil) }
        let r = decode(data)
        if case .corrupt = r.error {
            let bad = u.appendingPathExtension("bad")
            try? FileManager.default.removeItem(at: bad)
            try? FileManager.default.moveItem(at: u, to: bad)
        }
        return r
    }

    /// Записати атомарно. Порожня черга — файл видаляється (у базі нема зайвого).
    public func save(lebase: URL) throws {
        let u = Self.url(lebase: lebase)
        // Бази за цим шляхом уже немає (перенесли в iCloud чи назад, SET-05a) — не відтворювати стару теку файлом черги.
        guard FileManager.default.fileExists(atPath: lebase.path) else { return }
        if isEmpty {
            if FileManager.default.fileExists(atPath: u.path) { try FileManager.default.removeItem(at: u) }
            return
        }
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: u, options: .atomic)
    }

    // MARK: - Порядок

    /// Перенести задачу з `from` так, щоб вона стала на місце `to` (кинули на рядок `to` — стає ним, решта зсувається).
    /// Поза межами — черга без змін.
    public static func move(_ queue: [AgentJobKind], from: Int, to: Int) -> [AgentJobKind] {
        guard queue.indices.contains(from), queue.indices.contains(to), from != to else { return queue }
        var q = queue
        q.insert(q.remove(at: from), at: to)
        return q
    }

    private struct Wire: Encodable {
        var version: Int
        var saved_at: Date
        var running: [Entry]
        var queue: [Entry]
    }

    /// Задача в тому ж обʼєкті, що й `"from"`: `{"task": {…}, "from": "tails"}`.
    private struct Entry: Encodable {
        var job: AgentJobKind
        var from: AgentJobOrigin?
        enum K: String, CodingKey { case from }
        func encode(to encoder: Encoder) throws {
            try job.encode(to: encoder)
            guard let from else { return }
            var c = encoder.container(keyedBy: K.self)
            try c.encode(from, forKey: .from)
        }
    }

    private struct LossyWire: Decodable {
        var version: Int?
        var saved_at: Date?
        var running: [LossyJob]?
        var queue: [LossyJob]?
    }

    private struct LossyJob: Decodable {
        var job: AgentJobKind?
        var from: AgentJobOrigin?
        init(from decoder: Decoder) throws {
            job = try? AgentJobKind(from: decoder)
            from = try? decoder.container(keyedBy: Entry.K.self).decodeIfPresent(AgentJobOrigin.self, forKey: .from)
        }
    }
}
