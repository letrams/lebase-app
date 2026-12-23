import Foundation

/// `projects/<code>/jira-dump.json` — повний дамп задач (gitignored у lebase); з 20.11 його робить аппка (`JiraSource.swift`).
public struct JiraIssue: Codable, Hashable, Identifiable, Sendable {
    public var key: String
    public var url: String
    public var project: String
    public var summary: String
    public var type: String
    public var status: String
    public var statusCat: String
    public var priority: String
    public var assignee: String
    public var reporter: String
    public var created: String
    public var updated: String
    public var resolved: String
    public var due: String
    public var labels: [String]
    public var parent: String
    public var parentSummary: String
    /// «Історія переходів» (21.11): коли задача стала в нинішній статус (yyyy-MM-dd); "" — знімок без історії.
    public var statusSince: String = ""

    /// Скільки повних днів у нинішньому статусі; nil — знімок без історії.
    public func daysInStatus(now: Date = Date(), calendar: Calendar = .local) -> Int? {
        guard !statusSince.isEmpty, let d = DateFormats.isoDay.date(from: String(statusSince.prefix(10))) else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: d), to: calendar.startOfDay(for: now)).day
    }

    public var id: String { key }
    public var isDone: Bool { statusCat == "Done" }
    public var assigneeLabel: String { assignee.isEmpty ? "без виконавця" : assignee }

    enum CodingKeys: String, CodingKey {
        case key, url, project, summary, type, status, priority, assignee, reporter, created, updated, resolved, due, labels, parent
        case statusCat = "status_cat", parentSummary = "parent_summary", statusSince = "status_since"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func s(_ k: CodingKeys) -> String { (try? c.decodeIfPresent(String.self, forKey: k)) ?? "" }
        key = try c.decode(String.self, forKey: .key)
        url = s(.url); project = s(.project); summary = s(.summary); type = s(.type); status = s(.status); statusCat = s(.statusCat)
        priority = s(.priority); assignee = s(.assignee); reporter = s(.reporter); created = s(.created); updated = s(.updated)
        resolved = s(.resolved); due = s(.due); parent = s(.parent); parentSummary = s(.parentSummary); statusSince = s(.statusSince)
        labels = (try? c.decodeIfPresent([String].self, forKey: .labels)) ?? []
    }
}

public struct JiraDump: Codable, Sendable {
    public var site: String
    public var jql: String
    public var fetched_at: String?
    public var issues: [JiraIssue]

    public var fetchedAt: Date? {
        guard let f = fetched_at else { return nil }
        return DateFormats.iso8601.date(from: f) ?? DateFormats.isoMinute.date(from: f)
    }
}

/// Борда = один дамп. Які статуси ховати — не тут, а в налаштуваннях
/// проєкту борди (`LebaseConfig.boards`, `hiddenStatuses(board:)`), типово лише Backlog (board.md, рішення 08.11).
public struct JiraBoard: Hashable, Identifiable, Sendable {
    public let id: String            // код проєкту = board-key
    public let title: String
    public let site: String
    public let jql: String
    public let boardName: String
    public let project: ProjectCode

    /// Приховані статуси, коли в налаштуваннях проєкту нічого не задано.
    public static let defaultHiddenStatuses = ["Backlog"]

    public init(id: String, title: String, site: String, jql: String, boardName: String, project: ProjectCode) {
        self.id = id; self.title = title; self.site = site; self.jql = jql; self.boardName = boardName; self.project = project
    }

    /// Дошка-сфера (ключ = код сфери) — `projects/<код>/jira-dump.json`, як завжди; інші дошки сфери — `jira-dump-<ключ>.json`.
    public var dumpPath: String {
        id == project.code ? "projects/\(project.code)/jira-dump.json" : "projects/\(project.code)/jira-dump-\(id).json"
    }

    public func dumpURL(lebase: URL) -> URL { lebase.appendingPathComponent(dumpPath) }

    /// У роботі = не категорія Done і не прихований статус.
    public static func isInWork(_ i: JiraIssue, hidden: [String]) -> Bool { !i.isDone && !hidden.contains(i.status) }
}

public struct JiraBoardData: Sendable {
    public let board: JiraBoard
    public let fetchedAt: Date?
    public let total: Int
    public let inWork: [JiraIssue]

    public init(board: JiraBoard, fetchedAt: Date?, total: Int, inWork: [JiraIssue]) {
        self.board = board; self.fetchedAt = fetchedAt; self.total = total; self.inWork = inWork
    }

    /// Чипи статусів — за кількістю (MAIN-03), рівні — за назвою.
    public var statuses: [(name: String, count: Int)] {
        let counts = Dictionary(grouping: inWork, by: \.status).mapValues(\.count)
        return counts.keys.sorted { a, b in
            if counts[a] != counts[b] { return counts[a]! > counts[b]! }
            return a < b
        }.map { ($0, counts[$0]!) }
    }

    /// Люди — за кількістю; «без виконавця» — завжди останнім (і в чипах, і в групах).
    public var assignees: [(name: String, count: Int)] {
        let counts = Dictionary(grouping: inWork, by: \.assigneeLabel).mapValues(\.count)
        return counts.keys.sorted { a, b in
            if a == "без виконавця" { return false }
            if b == "без виконавця" { return true }
            if counts[a] != counts[b] { return counts[a]! > counts[b]! }
            return a < b
        }.map { ($0, counts[$0]!) }
    }

    public static func load(_ board: JiraBoard, lebase: URL, hidden: [String] = JiraBoard.defaultHiddenStatuses) throws -> JiraBoardData {
        let data = try Data(contentsOf: board.dumpURL(lebase: lebase))
        let dump = try JSONDecoder().decode(JiraDump.self, from: data)
        return JiraBoardData(board: board, fetchedAt: dump.fetchedAt, total: dump.issues.count,
                             inWork: dump.issues.filter { JiraBoard.isInWork($0, hidden: hidden) })
    }

    /// MAIN-08 «Борда коротко»: мої задачі в роботі (категорія «In Progress»), найсвіжіші зверху.
    public func mine(_ me: String) -> [JiraIssue] {
        let m = me.trimmed.lowercased()
        guard !m.isEmpty else { return [] }
        return inWork.filter { $0.assignee.lowercased() == m && $0.statusCat == "In Progress" }.sorted { $0.updated > $1.updated }
    }

    /// Фільтри й групування — чиста функція, щоб тестувати без UI.
    public func groups(status: String?, assignee: String?, search: String, byPerson: Bool) -> [(title: String, items: [JiraIssue])] {
        let q = search.trimmed.lowercased()
        let items = inWork.filter { i in
            (status == nil || i.status == status) && (assignee == nil || i.assigneeLabel == assignee) &&
            (q.isEmpty || i.key.lowercased().contains(q) || i.summary.lowercased().contains(q))
        }
        let keyOrder: [String] = byPerson ? assignees.map(\.name) : statuses.map(\.name)
        let grouped = Dictionary(grouping: items, by: { byPerson ? $0.assigneeLabel : $0.status })
        return keyOrder.compactMap { k in
            guard let g = grouped[k], !g.isEmpty else { return nil }
            return (k, g.sorted { $0.updated > $1.updated })
        }
    }
}

public extension DateFormats {
    /// "2026-11-02T11:05" — як пише jira-dump.py у fetched_at
    static let isoMinute: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.timeZone = Calendar.local.timeZone
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        return f
    }()
}


/// Префікси ключів Jira → сайт, з дампів Борди `projects/*/jira-dump.json` (для лінків `WEB-12` у тексті, `InlineMarks`).
/// Дамп читається заново, лише коли змінився його mtime.
public enum JiraSites {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: (Date, [String: String])] = [:]

    public static func scan(lebase: URL) -> [String: String] {
        let fm = FileManager.default
        var out: [String: String] = [:]
        for u in JiraSnapshot.dumpFiles(lebase: lebase) {
            guard let mtime = (try? fm.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date else { continue }
            lock.lock(); let hit = cache[u.path]; lock.unlock()
            var map = hit?.0 == mtime ? hit?.1 : nil
            if map == nil {
                map = sites(in: (try? Data(contentsOf: u)) ?? Data())
                lock.lock(); cache[u.path] = (mtime, map ?? [:]); lock.unlock()
            }
            for (k, v) in map ?? [:] where out[k] == nil { out[k] = v }
        }
        return out
    }

    /// З одного дампу: префікс ключа кожної задачі → `site` дампу.
    public static func sites(in data: Data) -> [String: String] {
        guard let d = try? JSONDecoder().decode(JiraDump.self, from: data), !d.site.isEmpty else { return [:] }
        var out: [String: String] = [:]
        for i in d.issues {
            guard let dash = i.key.firstIndex(of: "-") else { continue }
            out[String(i.key[..<dash])] = d.site
        }
        return out
    }
}
