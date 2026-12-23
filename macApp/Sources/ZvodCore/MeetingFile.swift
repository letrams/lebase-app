import Foundation

/// Повний розбір meetings/*.md для вкладки «Міти»: frontmatter, заголовок, секції `## …`.
public struct MeetingFile: Identifiable, Hashable, Sendable {
    public struct Section: Hashable, Sendable {
        public let title: String
        public let lines: [String]
    }

    public let url: URL
    public let date: String
    public let title: String
    public let project: String?
    public let people: [String]
    public let source: String?
    /// Вступ до першої секції (час, хто був).
    public let intro: String
    public let sections: [Section]
    /// Час і місце з frontmatter (`time`, `place` / `where` / `location`) або з першого рядка вступу,
    /// що починається з часу («11:30–12:10, Google Meet.»). Шапка міту MAIN-05: «дата · сфера · <when>».
    public let when: String?
    /// Вступ без рядка, що пішов у `when`.
    public let introRest: String

    public var id: String { url.path }
    public var gist: String { section("Суть")?.lines.joined(separator: " ").trimmed ?? intro }
    public var decisions: [String] { section("Рішення").map(Self.bulletTexts) ?? [] }
    public var actionItems: [String] { section("Action items").map(Self.bulletTexts) ?? [] }
    /// 1:1 (MAIN-05a): у міті рівно двоє — я і одна людина в `people`; або «1on1» / «-1-1-» в імені, «1:1» на початку назви.
    public var isOneOnOne: Bool {
        let n = url.lastPathComponent.lowercased()
        return people.count == 1 || n.contains("1on1") || n.contains("-1-1-") || title.lowercased().hasPrefix("1:1")
    }
    public var hasDecisions: Bool { !decisions.isEmpty }
    /// Мої action items: «**Я:**», «Я —», «- [ ] Я …».
    public var myActionItems: [String] {
        actionItems.filter { $0.range(of: #"^(?:\[[ x]\]\s*)?(?:\*\*)?Я(?:\*\*)?[:\s—]"#, options: .regularExpression) != nil }
    }

    public func section(_ title: String) -> Section? {
        sections.first { $0.title.lowercased().hasPrefix(title.lowercased()) }
    }

    static func bulletTexts(_ s: Section) -> [String] {
        var out: [String] = []
        for line in s.lines {
            if line.hasPrefix("- ") || line.hasPrefix("* ") {
                out.append(String(line.dropFirst(2)).trimmed)
            } else if line.hasPrefix("  "), !out.isEmpty, !line.trimmed.isEmpty {
                out[out.count - 1] += " " + line.trimmed
            }
        }
        return out
    }

    static let fmLineRE = NSRegularExpression(#"^([a-z_]+):\s*(.*?)\s*$"#)
    static let timeLeadRE = NSRegularExpression(#"^[*_]*\d{1,2}[:.]\d{2}"#)

    /// Час/місце: frontmatter важливіший; інакше перший непорожній рядок вступу, якщо він починається з часу.
    static func when(fm: [String: String], intro: [String]) -> (when: String?, rest: [String]) {
        let time = fm["time"].flatMap { $0.isEmpty ? nil : $0 }
        let place = (fm["place"] ?? fm["where"] ?? fm["location"]).flatMap { $0.isEmpty ? nil : $0 }
        if time != nil || place != nil { return ([time, place].compactMap { $0 }.joined(separator: ", "), intro) }
        guard let i = intro.firstIndex(where: { !$0.trimmed.isEmpty }), intro[i].trimmed.firstMatch(timeLeadRE) != nil else { return (nil, intro) }
        var line = intro[i].trimmed.replacingOccurrences(of: "**", with: "")
        while line.hasSuffix(".") { line.removeLast() }
        var rest = intro
        rest.remove(at: i)
        return (line.trimmed, rest)
    }

    public static func parse(url: URL, text: String) -> MeetingFile {
        var lines = text.components(separatedBy: "\n")
        var title: String?
        var fm: [String: String] = [:]
        // Заголовок може стояти до frontmatter.
        if let first = lines.first, first.hasPrefix("# ") {
            title = String(first.dropFirst(2)).trimmed
            lines.removeFirst()
            while lines.first?.trimmed.isEmpty == true { lines.removeFirst() }
        }
        if lines.first?.trimmed == "---", let end = lines.dropFirst().firstIndex(where: { $0.trimmed == "---" }) {
            for l in lines[1..<end] {
                if let m = l.firstMatch(fmLineRE), let k = l.substring(m.range(at: 1)), let v = l.substring(m.range(at: 2)) {
                    fm[k] = v.replacingOccurrences(of: #"\s+#.*$"#, with: "", options: .regularExpression)
                }
            }
            lines = Array(lines[(end + 1)...])
        }
        var intro: [String] = []
        var sections: [Section] = []
        var curTitle: String?
        var cur: [String] = []
        for l in lines {
            if l.hasPrefix("# "), title == nil { title = String(l.dropFirst(2)).trimmed; continue }
            if l.hasPrefix("## ") {
                if let t = curTitle { sections.append(Section(title: t, lines: trimEmpty(cur))) }
                curTitle = String(l.dropFirst(3)).trimmed
                cur = []
                continue
            }
            if curTitle == nil { intro.append(l) } else { cur.append(l) }
        }
        if let t = curTitle { sections.append(Section(title: t, lines: trimEmpty(cur))) }

        let (whenLine, introRest) = Self.when(fm: fm, intro: trimEmpty(intro))
        let name = url.deletingPathExtension().lastPathComponent
        let fileDate = String(name.prefix(10))
        let people = (fm["people"] ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
            .split(separator: ",").map { String($0).trimmed }.filter { !$0.isEmpty }
        let project = fm["project"].flatMap { $0.isEmpty ? nil : $0.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")) }
            ?? name.dropFirst(11).split(separator: "-").first.map(String.init)
        return MeetingFile(url: url, date: fm["date"].flatMap { $0.isEmpty ? nil : $0 } ?? fileDate,
                           title: title ?? name, project: project, people: people,
                           source: fm["source"].flatMap { $0.isEmpty ? nil : $0 },
                           intro: trimEmpty(intro).joined(separator: " ").trimmed, sections: sections,
                           when: whenLine, introRest: trimEmpty(introRest).joined(separator: " ").trimmed)
    }

    static func trimEmpty(_ l: [String]) -> [String] {
        var a = l
        while a.first?.trimmed.isEmpty == true { a.removeFirst() }
        while a.last?.trimmed.isEmpty == true { a.removeLast() }
        return a
    }
}

public extension Meetings {
    /// Усі міти, новіші зверху.
    static func all(lebase: URL) -> [MeetingFile] {
        let dir = lebase.appendingPathComponent("meetings")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        let files = names.filter { $0.hasSuffix(".md") && $0.first?.isNumber == true }.map { dir.appendingPathComponent($0) }
            .filter { BasePath.isPublic($0, root: lebase) }   // приватна зона на meetings/ чи симлінк у неї — не показуємо
        // Розбір — з кешу, поки файл не змінився: викликається на кожну подію FSEvents (`AppModel.reload`).
        let out = files.compactMap { url in meetingCache.value(url) { MeetingFile.parse(url: url, text: $0) } }
        meetingCache.keep(only: Set(files.map(\.path)), under: dir)
        return out.sorted { $0.date != $1.date ? $0.date > $1.date : $0.url.lastPathComponent > $1.url.lastPathComponent }
    }
}

private let meetingCache = FileCache<MeetingFile>()
