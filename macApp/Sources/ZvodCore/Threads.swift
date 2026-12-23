import Foundation

/// Тред задачі: розмова з агентом по одному хвосту. Файл `.lebase/threads/<id>.md`, id = `<yyyy-MM-dd>-<slug>`;
/// у рядку tasks.md — позначка `<!-- t:<id> -->`. Один тред = одна сесія claude (`--resume`).
///
///     ---
///     id: 2026-11-02-shop-new-site
///     task: Глянути новий сайт магазину — повільний і зависає
///     project: shop
///     session: 7a2c…
///     ---
///
///     ## ти · 2026-11-03 10:12
///     Зроби цю задачу…
///
///     ## агент · 2026-11-03 10:18 · 1:12 · $0.22 · інструментів 9
///     **Розібрав** …
public struct TaskThread: Equatable, Sendable {
    public enum Author: String, Sendable { case me = "ти", agent = "агент", error = "помилка" }

    public struct Message: Equatable, Sendable {
        public var author: Author
        public var at: Date
        /// Підпис після часу: «1:12 · $0.22 · інструментів 9».
        public var meta: String?
        public var text: String
        public init(author: Author, at: Date, meta: String? = nil, text: String) {
            self.author = author; self.at = at; self.meta = meta; self.text = text
        }
    }

    public var id: String
    public var task: String
    public var project: String?
    public var session: String?
    /// Тред про файл бази (вкладка «База», «Запитати агента про цей файл»): відносний шлях; nil — тред задачі.
    public var file: String?
    public var messages: [Message]

    public init(id: String, task: String, project: String?, session: String? = nil, file: String? = nil, messages: [Message] = []) {
        self.id = id; self.task = task; self.project = project; self.session = session; self.file = file; self.messages = messages
    }

    public var lastAgentMessage: Message? { messages.last(where: { $0.author == .agent }) }

    /// Агент питає, якщо останнє повідомлення — його і в ньому є питання.
    public var pendingQuestion: ThreadQuestion? {
        guard let last = messages.last, last.author == .agent else { return nil }
        return ThreadQuestion.parse(last.text).question
    }

    /// «Копіювати все» у треді: про що тред і повідомлення «ти · 2026-11-09 15:29» по порядку, без службового frontmatter.
    public var plainText: String {
        var out = [file ?? task]
        for m in messages {
            out.append("\(m.author.rawValue) · \(Self.stamp.string(from: m.at))\n\(m.text.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return out.joined(separator: "\n\n")
    }

    static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static let headerRE = NSRegularExpression(#"^## (ти|агент|помилка) · (\d{4}-\d{2}-\d{2} \d{2}:\d{2})(?: · (.*))?$"#)

    public static func parse(_ text: String) -> TaskThread {
        var lines = text.components(separatedBy: "\n")
        var fm: [String: String] = [:]
        if lines.first?.trimmed == "---", let end = lines.dropFirst().firstIndex(where: { $0.trimmed == "---" }) {
            for l in lines[1..<end] {
                guard let c = l.firstIndex(of: ":") else { continue }
                fm[String(l[..<c]).trimmed] = String(l[l.index(after: c)...]).trimmed
            }
            lines = Array(lines[(end + 1)...])
        }
        var msgs: [Message] = []
        var cur: Message?
        var body: [String] = []
        func flush() {
            if var m = cur { m.text = body.joined(separator: "\n").trimmed; msgs.append(m) }
            body = []
        }
        for l in lines {
            if let m = l.firstMatch(headerRE), let a = l.substring(m.range(at: 1)), let d = l.substring(m.range(at: 2)) {
                flush()
                cur = Message(author: Author(rawValue: a) ?? .agent, at: stamp.date(from: d) ?? Date(), meta: l.substring(m.range(at: 3)), text: "")
            } else if cur != nil {
                // Заголовки всередині повідомлення екрануються зсувом на рівень (### …), тож «## » тут не трапляється.
                body.append(l)
            }
        }
        flush()
        func v(_ k: String) -> String? { fm[k].flatMap { $0.isEmpty ? nil : $0 } }
        return TaskThread(id: v("id") ?? "", task: v("task") ?? "", project: v("project"), session: v("session"), file: v("file"), messages: msgs)
    }

    public func serialized() -> String {
        var out = ["---", "id: \(id)", "task: \(TasksEditor.singleLine(task))"]
        if let p = project { out.append("project: \(p)") }
        if let s = session { out.append("session: \(s)") }
        if let f = file { out.append("file: \(f)") }
        out += ["---", ""]
        for m in messages {
            out.append("## \(m.author.rawValue) · \(Self.stamp.string(from: m.at))" + (m.meta.map { " · \($0)" } ?? ""))
            out.append(Self.demoteHeadings(m.text))
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    /// `## X` усередині повідомлення → `### X`, щоб не зламати розбір на повідомлення.
    static func demoteHeadings(_ text: String) -> String {
        text.components(separatedBy: "\n").map { $0.hasPrefix("## ") || $0 == "##" ? "#" + $0 : $0 }.joined(separator: "\n")
    }

    public static func makeId(task: String, now: Date = Date()) -> String {
        let slug = Slug.make(task, maxLength: 32)
        return DateFormats.isoDay.string(from: now) + "-" + (slug.isEmpty ? "task" : slug)
    }
}

/// Питання агента з варіантами. Агента просимо закінчувати питання рядком
/// `?? <питання> || <варіант> || <варіант>`; без нього питанням вважається останній рядок, що закінчується «?».
public struct ThreadQuestion: Equatable, Sendable {
    public var text: String
    public var options: [String]

    public init(text: String, options: [String]) { self.text = text; self.options = options }

    public static func parse(_ message: String) -> (body: String, question: ThreadQuestion?) {
        var lines = message.trimmed.components(separatedBy: "\n")
        if let i = lines.lastIndex(where: { $0.trimmed.hasPrefix("??") }) {
            let raw = String(lines[i].trimmed.dropFirst(2))
            let parts = raw.components(separatedBy: "||").map { $0.trimmed }.filter { !$0.isEmpty }
            lines.remove(at: i)
            let body = lines.joined(separator: "\n").trimmed
            guard let q = parts.first else { return (body, nil) }
            return (body, ThreadQuestion(text: q, options: Array(parts.dropFirst().prefix(4))))
        }
        if let last = lines.last?.trimmed, last.hasSuffix("?") {
            let q = last.replacingOccurrences(of: #"^[-*]\s+|\*\*"#, with: "", options: .regularExpression)
            return (message.trimmed, ThreadQuestion(text: q, options: []))
        }
        return (message.trimmed, nil)
    }
}

public enum Threads {
    public static func dir(lebase: URL) -> URL { lebase.appendingPathComponent(".lebase/threads") }
    public static func url(id: String, lebase: URL) -> URL { dir(lebase: lebase).appendingPathComponent(id + ".md") }
    public static func relativePath(id: String) -> String { ".lebase/threads/\(id).md" }

    public static func load(id: String, lebase: URL) -> TaskThread? {
        guard let t = try? String(contentsOf: url(id: id, lebase: lebase), encoding: .utf8) else { return nil }
        var th = TaskThread.parse(t)
        if th.id.isEmpty { th.id = id }
        return th
    }

    public static func save(_ t: TaskThread, lebase: URL) throws {
        try LebaseFormat.guardWritable()   // база від новішої Lebase — лише читання (versioning.md §4)
        try FileManager.default.createDirectory(at: dir(lebase: lebase), withIntermediateDirectories: true)
        try t.serialized().write(to: url(id: t.id, lebase: lebase), atomically: true, encoding: .utf8)
    }

    /// Задачу перенесли в іншу сферу — `project:` треда за нею (наступний хід — профілем нової сфери).
    /// true — файл переписано; треда немає або сфера та сама — false.
    @discardableResult
    public static func setProject(_ project: String, id: String, lebase: URL) throws -> Bool {
        guard var t = load(id: id, lebase: lebase), t.project != project else { return false }
        t.project = project
        try save(t, lebase: lebase)
        return true
    }

    /// Усі треди (id → тред) — для бейджів у списку хвостів.
    /// Розбір — з кешу, поки файл не змінився (`FileCache`): викликається на кожну подію FSEvents.
    public static func all(lebase: URL) -> [String: TaskThread] {
        let d = dir(lebase: lebase)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: d.path) else { return [:] }
        var out: [String: TaskThread] = [:]
        var seen = Set<String>()
        for n in names where n.hasSuffix(".md") {
            let id = String(n.dropLast(3))
            let u = url(id: id, lebase: lebase)
            seen.insert(u.path)
            if var t = cache.value(u, parse: TaskThread.parse) {
                if t.id.isEmpty { t.id = id }
                out[id] = t
            }
        }
        cache.keep(only: seen, under: d)
        return out
    }

    private static let cache = FileCache<TaskThread>()
}

public extension TasksEditor {
    /// Прив'язати тред до рядка: позначка `<!-- t:<id> -->` у кінці (аппка ставить сама, руками не треба).
    static func attachThread(_ id: String, to item: TaskItem, in doc: TasksDocument) throws -> [String] {
        var lines = doc.lines
        guard let idx = locate(item, in: lines) else { throw TasksEditError.itemNotFound(item.text) }
        if TaskLineParts.threadId(in: lines[idx]) == nil { lines[idx] += " <!-- t:\(id) -->" }
        return lines
    }
}

public extension TaskLineParts {
    static let threadRE = NSRegularExpression(#"\s*<!--\s*t:([\w.-]+)\s*-->"#)

    static func threadId(in line: String) -> String? {
        guard let m = line.firstMatch(threadRE) else { return nil }
        return line.substring(m.range(at: 1))
    }

    static func strippingThread(_ s: String) -> String {
        let ns = s as NSString
        return threadRE.stringByReplacingMatches(in: s, range: NSRange(location: 0, length: ns.length), withTemplate: "")
    }
}

public extension TaskItem {
    var threadId: String? { TaskLineParts.threadId(in: rawLine) }
    /// Тіло рядка без службової позначки треда — для показу.
    var displayBody: String { TaskLineParts.strippingThread(body) }
}

/// Відповідь агента в треді, розкладена для панелі: підсумок (перший абзац) — окремим блоком,
/// «Що лишилось» / «Не зроблено» — окремим, решта — як є.
public struct ReplySummary: Sendable {
    public let lead: [MarkdownDoc.Block]
    public let rest: [MarkdownDoc.Block]
    public let leftover: [MarkdownDoc.Block]

    public var hasLead: Bool { !lead.isEmpty }

    static let leftoverRE = try! NSRegularExpression(pattern: #"^\s*(?:\*\*)?\s*(?:що\s+)?(?:(?:за)?лишилось|лишається|не\s+зроблено)\b"#, options: [.caseInsensitive])

    public static func split(_ doc: MarkdownDoc) -> ReplySummary {
        var blocks = doc.blocks
        var lead: [MarkdownDoc.Block] = []
        if case .paragraph? = blocks.first { lead.append(blocks.removeFirst()) }
        var rest: [MarkdownDoc.Block] = [], leftover: [MarkdownDoc.Block] = []
        var i = 0
        while i < blocks.count {
            let b = blocks[i]
            let title: String? = {
                switch b {
                case .paragraph(let t): return t
                case .heading(_, let t): return t
                default: return nil
                }
            }()
            if leftover.isEmpty, let t = title, t.count < 80, t.firstMatch(leftoverRE) != nil,
               i + 1 < blocks.count, case .list = blocks[i + 1] {
                leftover = [b, blocks[i + 1]]
                i += 2
                continue
            }
            rest.append(b)
            i += 1
        }
        return ReplySummary(lead: lead, rest: rest, leftover: leftover)
    }
}
