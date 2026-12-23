import Foundation

/// API модулів v1.1 (21.11, `docs/modules-api.md`): доступ до бази через аппку, а не сирими файлами, і стан агента.
/// Право — у маніфесті: `base: ["search", "tasks:read", "tasks:propose", "meetings:read", "people:read"]`, `agentState: true`;
/// показується при встановленні. Приватне — ніколи: пошук і люди йдуть лише по `BaseIndex.searchable`, міти — без приватних шляхів.
/// Тут — чисті функції: що дозволено і як виглядає відповідь мосту.
public enum ModuleBaseAPI {
    public static let rights = ["search", "tasks:read", "tasks:propose", "meetings:read", "people:read"]

    public static func allows(_ m: ModuleManifest, _ right: String) -> Bool { m.base?.contains(right) ?? false }

    /// Невідомі права в `base` — проблема маніфесту.
    public static func unknown(_ m: ModuleManifest) -> [String] { (m.base ?? []).filter { !rights.contains($0) } }

    /// Для картки встановлення й «Права»: що модуль бачить через аппку, людською мовою.
    public static func describe(_ m: ModuleManifest) -> [String] {
        var out: [String] = []
        let b = Set(m.base ?? [])
        if b.contains("search") { out.append("шукає по базі (без приватного)") }
        if b.contains("tasks:read") { out.append("читає задачі") }
        if b.contains("tasks:propose") { out.append("пропонує нові задачі — додаються лише після твого «Додати»") }
        if b.contains("meetings:read") { out.append("читає міти") }
        if b.contains("people:read") { out.append("читає нотатки про людей") }
        if m.agentState == true { out.append("бачить, що робить агент і Збір (без змісту розмов)") }
        return out
    }

    /// Помилка мосту, коли права немає.
    public static func denied(_ right: String) -> String { "немає права: \(right) — додай у маніфест" }

    // MARK: Сфери

    public static func areas(_ spheres: [LebaseConfig.Sphere]) -> [[String: Any]] {
        spheres.filter { !$0.isArchived }.map { s in
            var o: [String: Any] = ["id": s.code, "title": s.title]
            if let k = s.kind { o["kind"] = k }
            o["color"] = s.color
            return o
        }
    }

    // MARK: Задачі

    /// `status`: open (типово) | closed | all; `due`: overdue | today | week | any (є дедлайн) | nil (усі).
    public static func tasks(_ doc: TasksDocument?, sphere: String?, status: String?, due: String?, now: Date = Date(),
                             calendar: Calendar = .local, limit: Int = 500) -> [[String: Any]] {
        guard let doc else { return [] }
        let st = status ?? "open"
        let iso = ISO8601DateFormatter()
        var out: [[String: Any]] = []
        for t in doc.items {
            if st == "open", !t.isOpen { continue }
            if st == "closed", t.isOpen { continue }
            if let s = sphere, !s.isEmpty, t.project?.normalized.code != ProjectCode(s).normalized.code { continue }
            if let d = due {
                guard let h = t.deadline else { continue }
                switch d {
                case "overdue": if !h.isOverdue { continue }
                case "today": guard let dd = h.date, calendar.isDate(dd, inSameDayAs: now) || h.isOverdue else { continue }
                case "week": guard let dd = h.date, dd < now.addingTimeInterval(7 * 86400) else { continue }
                default: break
                }
            }
            var o: [String: Any] = ["id": taskId(t.text), "text": t.text, "done": !t.isOpen,
                                    "section": t.isAI ? "agent" : t.isNotMine ? "notMine" : t.isOpen ? "mine" : "closed"]
            if let p = t.project?.normalized.code { o["sphere"] = p }
            if let s = t.parts.source { o["source"] = s }
            if !t.parts.comments.isEmpty { o["comments"] = t.parts.comments }
            if let c = t.closedDate { o["closed"] = c }
            if let h = t.deadline {
                var dl: [String: Any] = ["label": h.label, "overdue": h.isOverdue]
                if let dd = h.date { dl["date"] = iso.string(from: dd) }
                o["deadline"] = dl
            }
            out.append(o)
            if out.count >= limit { break }
        }
        return out
    }

    /// Стабільний id задачі: від тексту (без джерела й коментарів) — не міняється, коли рядки вище зсуваються.
    public static func taskId(_ text: String) -> String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in text.lowercased().utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return "t" + String(h, radix: 16)
    }

    /// `tasks.propose({text, sphere})`: текст одним рядком, до 300 символів; nil — помилка для мосту.
    public static func proposal(_ body: [String: Any]) -> (text: String, sphere: String?)? {
        let t = ((body["text"] as? String) ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty, t.count <= 300 else { return nil }
        let s = (body["sphere"] as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        return (t, s)
    }

    // MARK: Міти

    /// `from` / `to` — «YYYY-MM-DD» включно. Приватних мітів немає у відповіді.
    public static func meetings(_ all: [MeetingFile], root: URL, from: String?, to: String?, limit: Int = 200) -> [[String: Any]] {
        var out: [[String: Any]] = []
        for m in all.sorted(by: { $0.date > $1.date }) {
            let rel = relative(m.url, root: root)
            if BaseIndex.isPrivate(rel) { continue }
            if let f = from, m.date < f { continue }
            if let t = to, m.date > t { continue }
            var o: [String: Any] = ["path": rel, "date": m.date, "title": m.title, "people": m.people,
                                    "gist": m.gist, "decisions": m.decisions, "actionItems": m.actionItems, "mine": m.myActionItems]
            if let p = m.project { o["sphere"] = p }
            out.append(o)
            if out.count >= limit { break }
        }
        return out
    }

    // MARK: Люди

    /// `people/<id>.md` поза приватним: список `{id, name}`.
    public static func people(paths: [String], root: URL) -> [[String: Any]] {
        paths.filter { $0.hasPrefix("people/") && $0.hasSuffix(".md") && !BaseIndex.isPrivate($0) }.sorted().map { p in
            let id = String(p.dropFirst("people/".count).dropLast(3))
            let text = (try? String(contentsOf: root.appendingPathComponent(p), encoding: .utf8)) ?? ""
            return ["id": id, "name": MarkdownDoc.parse(text).title ?? id]
        }
    }

    /// Одна людина: `{id, name, text}` або nil (немає, приватне, вихід за межі).
    public static func person(_ id: String, paths: [String], root: URL) -> [String: Any]? {
        guard !id.contains("/"), !id.contains(".."), !id.isEmpty else { return nil }
        let p = "people/\(id).md"
        guard paths.contains(p), !BaseIndex.isPrivate(p), let text = try? String(contentsOf: root.appendingPathComponent(p), encoding: .utf8) else { return nil }
        return ["id": id, "name": MarkdownDoc.parse(text).title ?? id, "text": text]
    }

    // MARK: Пошук

    /// `type`: tasks | meetings | people | notes (решта) | nil; `sphere` — шляхи `projects/<сфера>/`, міти й задачі цієї сфери за шляхом не відфільтруєш — лише projects.
    public static func search(_ hits: [BaseSearchHit], type: String?, sphere: String?, limit: Int = 100) -> [[String: Any]] {
        hits.filter { h in
            if BaseIndex.isPrivate(h.path) { return false }
            switch type {
            case "tasks": if h.path != "tasks.md" { return false }
            case "meetings": if !h.path.hasPrefix("meetings/") { return false }
            case "people": if !h.path.hasPrefix("people/") { return false }
            case "notes": if h.path == "tasks.md" || h.path.hasPrefix("meetings/") || h.path.hasPrefix("people/") { return false }
            default: break
            }
            if let s = sphere, !s.isEmpty, !h.path.hasPrefix("projects/\(s)/") { return false }
            return true
        }
        .prefix(limit).map { ["path": $0.path, "line": $0.line, "snippet": $0.snippet] }
    }

    // MARK: Стан агента і Збору

    public struct Run: Sendable {
        public var id: String, title: String, sphere: String?, state: String, startedAt: Date?, lastStep: String?
        public init(id: String, title: String, sphere: String?, state: String, startedAt: Date?, lastStep: String?) {
            self.id = id; self.title = title; self.sphere = sphere; self.state = state; self.startedAt = startedAt; self.lastStep = lastStep
        }
    }

    /// Стан запису: running → working; question → asks; success → done; error/stopped → error.
    public static func state(_ s: AgentRunStatus) -> String {
        switch s { case .running: "working"; case .question: "asks"; case .success: "done"; case .error, .stopped: "error" }
    }

    /// Крок без змісту: лише назва інструмента («Read», «Edit», «Bash») з рядка стенограми «⏺ Read tasks.md».
    public static func stepName(_ line: String?) -> String? {
        guard let l = line?.trimmingCharacters(in: .whitespaces), !l.isEmpty else { return nil }
        let word = l.drop { !$0.isLetter }.prefix { $0.isLetter || $0 == "_" }
        return word.isEmpty ? nil : String(word.prefix(40))
    }

    public static func agentJSON(_ runs: [Run]) -> [[String: Any]] {
        let iso = ISO8601DateFormatter()
        return runs.map { r in
            var o: [String: Any] = ["id": r.id, "title": r.title, "state": r.state]
            if let s = r.sphere { o["sphere"] = s }
            if let d = r.startedAt { o["startedAt"] = iso.string(from: d) }
            if let s = r.lastStep { o["lastStep"] = s }
            return o
        }
    }

    /// `zbirState()`: `{running, done, total, found, lastAt}` — total nil, поки скіл не сказав, скільки джерел.
    public static func zbirJSON(running: Bool, done: Int, total: Int?, found: Int, lastAt: Date?) -> [String: Any] {
        var o: [String: Any] = ["running": running, "done": done, "found": found]
        if let t = total { o["total"] = t }
        if let d = lastAt { o["lastAt"] = ISO8601DateFormatter().string(from: d) }
        return o
    }

    static func relative(_ url: URL, root: URL) -> String {
        let r = root.standardizedFileURL.path, p = url.standardizedFileURL.path
        return p.hasPrefix(r + "/") ? String(p.dropFirst(r.count + 1)) : url.lastPathComponent
    }
}
