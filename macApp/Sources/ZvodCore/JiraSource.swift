import Foundation

// Jira — вбудоване джерело (20.11, board.md «Джерело «Jira» замість зашитих дошок», SET-03n / SET-03o / MAIN-03c).
// Вхід — сайт + пошта + API-токен (токен лише в Keychain, `app.lebase.jira.<site>`); дошки — з `.lebase/config.json`;
// знімок робить аппка сама (REST Jira Cloud), у тому ж форматі `projects/<сфера>/jira-dump.json`, що й колишній
// `jira-dump.py`, — Борда, Збір, модулі й агент читають один файл. Змін у Jira з аппки немає.

public extension LebaseConfig {
    /// Налаштування джерела Jira: сайти (без токенів), як часто оновлювати, чи брати в Збір.
    struct Jira: Codable, Equatable, Sendable {
        public struct Site: Codable, Equatable, Sendable, Identifiable {
            public var site: String
            public var email: String
            public var id: String { site }
            public init(site: String, email: String) { self.site = site; self.email = email }
        }
        public var sites: [Site]
        /// `1h` (типово) | `15m` | `manual`.
        public var every: String?
        /// Брати знімок у Збір (типово так).
        public var collect: Bool?
        /// SET-04: «ще коментарі й історія змін — через Jira MCP» (типово ні).
        public var mcpExtras: Bool?
        public init(sites: [Site] = [], every: String? = nil, collect: Bool? = nil, mcpExtras: Bool? = nil) {
            self.sites = sites; self.every = every; self.collect = collect; self.mcpExtras = mcpExtras
        }
        enum CodingKeys: String, CodingKey { case sites, every, collect, mcpExtras = "mcp_extras" }
        public var interval: TimeInterval? { every == "manual" ? nil : every == "15m" ? 15 * 60 : 3600 }
    }
}

/// Дошка для Борди й знімка — з запису `config.boards`.
public extension JiraBoard {
    init(_ b: LebaseConfig.Board) {
        let id = b.boardKey
        self.init(id: id, title: b.title ?? b.project, site: b.site ?? "", jql: b.jql ?? "", boardName: b.title ?? b.project,
                  project: ProjectCode(b.project))
    }
}

public extension LebaseConfig {
    /// Дошки з налаштувань, лише повні (є сайт і JQL).
    var jiraBoards: [JiraBoard] {
        (boards ?? []).filter { !($0.site ?? "").isEmpty && !($0.jql ?? "").isEmpty }.map(JiraBoard.init)
    }

    /// Міграція (20.11): дошки, що раніше були зашиті в коді, — з наявних дампів `projects/<код>/jira-dump.json`
    /// (у кожному є `site` і `jql`); приховані статуси, вже задані в `boards`, лишаються. true — щось змінилось.
    mutating func migrateJiraBoards(dumps: [(project: String, site: String, jql: String)]) -> Bool {
        var list = boards ?? []
        var changed = false
        for d in dumps where !d.site.isEmpty && !d.jql.isEmpty {
            if let i = list.firstIndex(where: { $0.project == d.project && $0.boardKey == d.project }) {
                guard (list[i].site ?? "").isEmpty else { continue }
                list[i].site = d.site; list[i].jql = d.jql
                if list[i].title == nil { list[i].title = sphereTitle(d.project) }
                changed = true
            } else {
                list.append(Board(project: d.project, hiddenStatuses: JiraBoard.defaultHiddenStatuses, title: sphereTitle(d.project),
                                  site: d.site, jql: d.jql))
                changed = true
            }
        }
        if changed { boards = list }
        var j = jira ?? Jira()
        var sitesChanged = false
        for s in Set(dumps.map(\.site)).sorted() where !s.isEmpty && !j.sites.contains(where: { $0.site == s }) {
            j.sites.append(.init(site: s, email: "")); sitesChanged = true
        }
        if sitesChanged { jira = j }
        return changed || sitesChanged
    }

    private func sphereTitle(_ code: String) -> String { spheres.first { $0.code == code }?.title ?? code }
}

/// `~/.config/jira/env` (`JIRA_SITE_n` / `JIRA_EMAIL_n` / `JIRA_TOKEN_n`) — «Знайшов N сайтів — взяти?» (SET-03o).
public enum JiraEnvFile {
    public struct Entry: Equatable, Sendable { public let site, email, token: String }

    public static var defaultPath: String { NSHomeDirectory() + "/.config/jira/env" }

    public static func parse(_ text: String) -> [Entry] {
        var env: [String: String] = [:]
        for raw in text.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
            var v = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            v = v.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            env[String(line[..<eq]).trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "export ", with: "")] = v
        }
        return (1...9).compactMap { n in
            guard let s = env["JIRA_SITE_\(n)"], let e = env["JIRA_EMAIL_\(n)"], let t = env["JIRA_TOKEN_\(n)"], !s.isEmpty, !t.isEmpty else { return nil }
            return Entry(site: JiraClient.normalizeSite(s), email: e, token: t)
        }
    }
}

/// Помилки REST Jira — для станів SET-03o / MAIN-03c.
public enum JiraError: Error, Equatable, Sendable {
    case unauthorized          // 401 / 403 — «токен не приймається»
    case offline               // немає мережі / таймаут
    case notFound              // сайт не той
    case rateLimited           // 429 — повторю пізніше
    case http(Int, String)
    case decode

    public var text: String {
        switch self {
        case .unauthorized: return "токен не приймається (401)"
        case .offline: return "немає мережі"
        case .notFound: return "сайт не знайдено — перевір адресу"
        case .rateLimited: return "Jira просить зачекати — повторю пізніше"
        case .http(let c, let m): return "Jira відповіла \(c)" + (m.isEmpty ? "" : ": \(m)")
        case .decode: return "незрозуміла відповідь Jira"
        }
    }
}

/// REST Jira Cloud: хто я, список дошок, JQL дошки, пошук з пагінацією. Розбір відповідей — чисті функції (тести).
public struct JiraClient: Sendable {
    public let site: String
    public let email: String
    public let token: String
    public init(site: String, email: String, token: String) { self.site = Self.normalizeSite(site); self.email = email; self.token = token }

    /// Поля знімка — ті самі, що в `jira-dump.py`.
    public static let fields = ["summary", "status", "issuetype", "priority", "project", "assignee", "reporter", "created", "updated",
                                "resolutiondate", "duedate", "labels", "components", "parent", "fixVersions", "issuelinks"]

    /// «https://acme.atlassian.net/jira/…» → «acme.atlassian.net».
    public static func normalizeSite(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for p in ["https://", "http://"] where t.hasPrefix(p) { t = String(t.dropFirst(p.count)) }
        if let slash = t.firstIndex(of: "/") { t = String(t[..<slash]) }
        return t
    }

    func request(_ path: String, body: [String: Any]? = nil) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://\(site)\(path)")!, timeoutInterval: 90)
        let auth = Data("\(email):\(token)".utf8).base64EncodedString()
        r.setValue("Basic \(auth)", forHTTPHeaderField: "Authorization")
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        return r
    }

    func send(_ r: URLRequest) async throws -> Data {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.waitsForConnectivity = false
        let session = URLSession(configuration: cfg)
        let (data, resp): (Data, URLResponse)
        do { (data, resp) = try await session.data(for: r) } catch { throw JiraError.offline }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        switch code {
        case 200..<300: return data
        case 401, 403: throw JiraError.unauthorized
        case 404: throw JiraError.notFound
        case 429: throw JiraError.rateLimited
        default: throw JiraError.http(code, String(data: data.prefix(200), encoding: .utf8) ?? "")
        }
    }

    /// Хто я: «Олена Коваль» (displayName).
    public func myself() async throws -> String {
        let d = try await send(request("/rest/api/3/myself"))
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw JiraError.decode }
        return (o["displayName"] as? String) ?? (o["emailAddress"] as? String) ?? email
    }

    public struct AgileBoard: Equatable, Sendable, Identifiable {
        public let id: Int
        public let name: String
        public let projectKey: String?
    }

    /// Дошки сайту (Jira Software), з пагінацією, до 500.
    public func boards() async throws -> [AgileBoard] {
        var out: [AgileBoard] = []
        var start = 0
        while out.count < 500 {
            let d = try await send(request("/rest/agile/1.0/board?maxResults=50&startAt=\(start)"))
            let (page, last) = Self.parseBoards(d)
            out += page
            if last || page.isEmpty { break }
            start += page.count
        }
        return out
    }

    /// JQL дошки: конфігурація → фільтр → jql.
    public func boardJQL(_ id: Int) async throws -> String {
        let c = try await send(request("/rest/agile/1.0/board/\(id)/configuration"))
        guard let co = try? JSONSerialization.jsonObject(with: c) as? [String: Any],
              let fid = (co["filter"] as? [String: Any])?["id"] else { throw JiraError.decode }
        let f = try await send(request("/rest/api/3/filter/\(fid)"))
        guard let fo = try? JSONSerialization.jsonObject(with: f) as? [String: Any], let jql = fo["jql"] as? String else { throw JiraError.decode }
        return Self.stripOrderBy(jql)
    }

    /// Усі задачі за JQL (сторінками по 100, `nextPageToken`), уже пласкими рядками знімка.
    public func search(jql: String, comments: Bool, history: Bool = false) async throws -> [[String: Any]] {
        var out: [[String: Any]] = []
        var token: String?
        repeat {
            var body: [String: Any] = ["jql": jql, "fields": Self.fields + (comments ? ["description", "comment"] : []), "maxResults": 100]
            if let token { body["nextPageToken"] = token }
            if history { body["expand"] = "changelog" }
            let d = try await send(request("/rest/api/3/search/jql", body: body))
            guard let page = Self.parseSearch(d) else { throw JiraError.decode }
            out += page.issues.map { Self.flatten($0, site: site, comments: comments, history: history) }
            token = page.isLast ? nil : page.next
        } while token != nil && out.count < 20_000
        return out
    }

    // MARK: - Розбір

    public static func parseBoards(_ d: Data) -> (boards: [AgileBoard], isLast: Bool) {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return ([], true) }
        let values = (o["values"] as? [[String: Any]]) ?? []
        let boards = values.compactMap { v -> AgileBoard? in
            guard let id = v["id"] as? Int, let name = v["name"] as? String else { return nil }
            return AgileBoard(id: id, name: name, projectKey: (v["location"] as? [String: Any])?["projectKey"] as? String)
        }
        return (boards, (o["isLast"] as? Bool) ?? true)
    }

    public static func parseSearch(_ d: Data) -> (issues: [[String: Any]], next: String?, isLast: Bool)? {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        let next = o["nextPageToken"] as? String
        return ((o["issues"] as? [[String: Any]]) ?? [], next, (o["isLast"] as? Bool) ?? (next == nil))
    }

    /// «… ORDER BY Rank ASC» з фільтра дошки — порядок нам не потрібен.
    public static func stripOrderBy(_ jql: String) -> String {
        guard let r = jql.range(of: "order by", options: [.caseInsensitive, .backwards]) else { return jql.trimmingCharacters(in: .whitespaces) }
        return String(jql[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
    }

    /// Задача REST → рядок знімка (ключі як у `jira-dump.py`, `JiraIssue`).
    public static func flatten(_ i: [String: Any], site: String, comments: Bool, history: Bool = false) -> [String: Any] {
        let f = (i["fields"] as? [String: Any]) ?? [:]
        let key = (i["key"] as? String) ?? ""
        func obj(_ k: String) -> [String: Any] { (f[k] as? [String: Any]) ?? [:] }
        func name(_ o: Any?) -> String {
            guard let d = o as? [String: Any] else { return "" }
            return (d["displayName"] as? String) ?? (d["name"] as? String) ?? ""
        }
        func day(_ k: String) -> String { ((f[k] as? String) ?? "").prefix(10).description }
        let parent = obj("parent")
        var r: [String: Any] = [
            "key": key, "url": "https://\(site)/browse/\(key)", "project": (obj("project")["key"] as? String) ?? "",
            "summary": (f["summary"] as? String) ?? "", "type": (obj("issuetype")["name"] as? String) ?? "",
            "status": (obj("status")["name"] as? String) ?? "",
            "status_cat": ((obj("status")["statusCategory"] as? [String: Any])?["name"] as? String) ?? "",
            "priority": name(f["priority"]), "assignee": name(f["assignee"]), "reporter": name(f["reporter"]),
            "created": day("created"), "updated": day("updated"), "resolved": day("resolutiondate"),
            "due": (f["duedate"] as? String) ?? "", "labels": (f["labels"] as? [String]) ?? [],
            "components": ((f["components"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String },
            "parent": (parent["key"] as? String) ?? "",
            "parent_summary": ((parent["fields"] as? [String: Any])?["summary"] as? String) ?? "",
            "fix_versions": ((f["fixVersions"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String },
            "links": ((f["issuelinks"] as? [[String: Any]]) ?? []).compactMap {
                (($0["outwardIssue"] ?? $0["inwardIssue"]) as? [String: Any])?["key"] as? String
            },
        ]
        if comments {
            r["description"] = adfText(f["description"]).trimmingCharacters(in: .whitespacesAndNewlines)
            let list = ((f["comment"] as? [String: Any])?["comments"] as? [[String: Any]]) ?? []
            r["comments"] = list.map { c -> [String: Any] in
                ["author": name(c["author"]), "created": ((c["created"] as? String) ?? "").prefix(10).description,
                 "body": adfText(c["body"]).trimmingCharacters(in: .whitespacesAndNewlines)]
            }
        }
        if history {
            // «Історія переходів»: зміни статусу з `changelog` — від старших до новіших; `status_since` — коли задача
            // стала в нинішній статус (останній перехід), без переходів — дата створення.
            let hist = ((i["changelog"] as? [String: Any])?["histories"] as? [[String: Any]]) ?? []
            var moves: [[String: String]] = []
            for h in hist {
                let at = ((h["created"] as? String) ?? "").prefix(10).description
                for it in (h["items"] as? [[String: Any]]) ?? [] where (it["field"] as? String) == "status" {
                    moves.append(["at": at, "from": (it["fromString"] as? String) ?? "", "to": (it["toString"] as? String) ?? ""])
                }
            }
            moves.sort { $0["at"]! < $1["at"]! }
            r["transitions"] = moves
            r["status_since"] = moves.last?["at"] ?? (r["created"] as? String ?? "")
        }
        return r
    }

    /// Atlassian Document Format → текст.
    public static func adfText(_ node: Any?) -> String {
        if let s = node as? String { return s }
        if let a = node as? [Any] { return a.map(adfText).joined() }
        guard let d = node as? [String: Any] else { return "" }
        let t = d["type"] as? String
        var s = t == "text" ? ((d["text"] as? String) ?? "") : ""
        s += adfText(d["content"])
        if ["paragraph", "heading", "listItem", "codeBlock", "blockquote"].contains(t ?? "") { s += "\n" }
        return s
    }
}

/// Запис знімка — формат `jira-dump.json`.
public enum JiraSnapshot {
    public static func data(site: String, jql: String, rows: [[String: Any]], now: Date = Date()) -> Data {
        let obj: [String: Any] = ["site": site, "jql": jql, "fetched_at": DateFormats.isoMinute.string(from: now), "issues": rows]
        return (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
    }

    /// MOD-30 «Jira не відповіла» (20.11): невдала спроба знімка — у наявний дамп дописуються `failed_at` (той самий
    /// формат, що `fetched_at`) і `error`; задачі й `fetched_at` лишаються. Успішний знімок (`data`) пише файл заново — без них.
    /// nil — дампа немає або він битий (тоді нічого не пишемо).
    public static func markFailed(_ existing: Data, error: String, now: Date = Date()) -> Data? {
        guard var o = try? JSONSerialization.jsonObject(with: existing) as? [String: Any] else { return nil }
        o["failed_at"] = DateFormats.isoMinute.string(from: now)
        o["error"] = error
        return try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])
    }

    /// Шляхи дампів у базі: `projects/*/jira-dump*.json` (дошка-сфера — `jira-dump.json`, інші дошки сфери — `jira-dump-<id>.json`).
    public static func dumpFiles(lebase: URL) -> [URL] {
        let projects = lebase.appendingPathComponent("projects")
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(atPath: projects.path)) ?? []).sorted().flatMap { d -> [URL] in
            let dir = projects.appendingPathComponent(d)
            return ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
                .filter { $0.hasPrefix("jira-dump") && $0.hasSuffix(".json") }.map { dir.appendingPathComponent($0) }
        }
    }

    /// Знімки — не в git (у них імена, статуси, коментарі команди). Рядок для `.gitignore` бази.
    public static let ignoreLine = "projects/*/jira-dump*.json"

    /// Новий текст `.gitignore`, якщо рядка ще немає; nil — уже є.
    public static func ignoring(_ text: String) -> String? {
        let lines = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
        guard !lines.contains(ignoreLine) else { return nil }
        return text + (text.isEmpty || text.hasSuffix("\n") ? "" : "\n") + "# знімки Jira (Lebase) — не в git\n" + ignoreLine + "\n"
    }

    /// Для міграції: (сфера, сайт, jql) з наявних `projects/<код>/jira-dump.json`.
    public static func legacyDumps(lebase: URL) -> [(project: String, site: String, jql: String)] {
        let projects = lebase.appendingPathComponent("projects")
        return ((try? FileManager.default.contentsOfDirectory(atPath: projects.path)) ?? []).sorted().compactMap { d in
            let u = projects.appendingPathComponent(d).appendingPathComponent("jira-dump.json")
            guard let data = try? Data(contentsOf: u),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let site = o["site"] as? String, let jql = o["jql"] as? String else { return nil }
            return (d, site, jql)
        }
    }
}

/// Коли оновлювати знімок за розкладом: інтервал минув і зараз робочий час (Пн–Пт, 9–18 за годинником Mac).
public enum JiraSchedule {
    public static func due(last: Date?, interval: TimeInterval?, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let interval else { return false }
        let wd = calendar.component(.weekday, from: now), h = calendar.component(.hour, from: now)
        guard (2...6).contains(wd), (9..<18).contains(h) else { return false }
        guard let last else { return true }
        return now.timeIntervalSince(last) >= interval
    }

    /// Борда відкрита, а знімку понад 15 хв — оновити (незалежно від розкладу, але не вручну-режим).
    public static func staleOnOpen(last: Date?, now: Date = Date()) -> Bool {
        guard let last else { return true }
        return now.timeIntervalSince(last) > 15 * 60
    }
}
