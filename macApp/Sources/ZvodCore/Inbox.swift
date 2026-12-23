import Foundation

public struct InboxItem: Identifiable, Hashable, Sendable {
    public let url: URL
    public let title: String
    public let kind: String?
    public let project: ProjectCode?
    public let modified: Date
    /// Звідки запис (MAIN-07 «звідки · коли»): ⌥Space, збір чи просто файл у inbox/.
    public var origin: Origin = .file
    public var id: String { url.path }

    public enum Origin: String, Sendable {
        /// Quick-панель ⌥Space: хвіст `(…, аппка)`.
        case quick
        /// Знахідка збору, прийнята в Inbox: хвіст `(…, аппка, збір)`.
        case zvodka
        /// Без хвоста аппки: файл, покладений у inbox/ руками чи агентом.
        case file

        public var label: String {
            switch self {
            case .quick: return "⌥Space"
            case .zvodka: return "збір"
            case .file: return "файл"
            }
        }
    }
}

/// inbox/ — усе сире. Quick-панель у режимі «Нотатка» пише сюди файл; /zvodka розбирає.
public enum Inbox {
    static let trailerRE = NSRegularExpression(#"\((нотатка|задача), ([a-z-]+), \d{1,2}\.\d{1,2} \d{1,2}:\d{2}, аппка(, збір)?\)"#)

    /// `fromZvodka` — запис зі збору: хвіст `(…, аппка, збір)`, щоб у розборі було видно «звідки».
    /// `attachments` (MAIN-41a) — вкладення, уже скопійовані в базу: окремим абзацом лінків від inbox/ (`../attachments/…`);
    /// нотатка лише із зображень — з першим рядком «Зображення».
    public static func write(note: String, project: ProjectCode, lebase: URL, now: Date = Date(), fromZvodka: Bool = false,
                             attachments: [String] = []) throws -> URL {
        try LebaseFormat.guardWritable()
        let dir = lebase.appendingPathComponent("inbox")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var note = note.trimmed
        if !attachments.isEmpty {
            if note.isEmpty { note = attachments.count == 1 ? "Зображення" : "Зображення (\(attachments.count))" }
            note += "\n\n" + attachments.map { Attachments.link($0, from: "inbox") }.joined(separator: " ")
        }
        let firstLine = note.split(whereSeparator: \.isNewline).first.map(String.init) ?? "нотатка"
        let slug = Slug.make(firstLine)
        let stamp = DateFormats.fileStamp.string(from: now)
        var url = dir.appendingPathComponent("\(stamp)-\(slug).md")
        var n = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(stamp)-\(slug)-\(n).md"); n += 1
        }
        let body = note.trimmed + "\n\n(нотатка, \(project.code), \(DateFormats.ddMM.string(from: now)) \(DateFormats.HHmm.string(from: now)), аппка\(fromZvodka ? ", збір" : ""))\n"
        try body.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    public static func list(lebase: URL) -> [InboxItem] {
        let dir = lebase.appendingPathComponent("inbox")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        var items: [InboxItem] = []
        for name in names where name.hasSuffix(".md") && name.lowercased() != "readme.md" {
            let url = dir.appendingPathComponent(name)
            guard BasePath.isPublic(url, root: lebase), let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            let modified = attrs?[.modificationDate] as? Date ?? .distantPast
            let title = text.split(whereSeparator: \.isNewline).first.map { String($0).replacingOccurrences(of: "# ", with: "") } ?? name
            var kind: String?
            var project: ProjectCode?
            var origin = InboxItem.Origin.file
            if let m = text.firstMatch(trailerRE) {
                kind = text.substring(m.range(at: 1))
                project = text.substring(m.range(at: 2)).map(ProjectCode.init)
                origin = m.range(at: 3).location == NSNotFound ? .quick : .zvodka
            }
            items.append(InboxItem(url: url, title: title, kind: kind, project: project, modified: modified, origin: origin))
        }
        return items.sorted { $0.modified > $1.modified }
    }
}

/// Імена файлів у lebase — латиниця, kebab-case. Транслітерація за КМУ-2010.
public enum Slug {
    static let map: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "h", "ґ": "g", "д": "d", "е": "e", "є": "ie", "ж": "zh", "з": "z",
        "и": "y", "і": "i", "ї": "i", "й": "i", "к": "k", "л": "l", "м": "m", "н": "n", "о": "o", "п": "p",
        "р": "r", "с": "s", "т": "t", "у": "u", "ф": "f", "х": "kh", "ц": "ts", "ч": "ch", "ш": "sh", "щ": "shch",
        "ь": "", "ю": "iu", "я": "ia", "ʼ": "", "'": "", "’": "",
        "ы": "y", "э": "e", "ё": "io", "ъ": "",
    ]
    static let wordStart: [Character: String] = ["є": "ye", "ї": "yi", "й": "y", "ю": "yu", "я": "ya"]

    /// Лише транслітерація кирилиці (ті самі правила, що в `make`); латиниця, цифри й розділові знаки — як є.
    /// «Пет-проєкт» → «pet-proiekt», «Zvod Ideas» → «Zvod Ideas».
    public static func transliterate(_ text: String) -> String {
        var out = ""
        var atWordStart = true
        for ch in text {
            let low = Character(ch.lowercased())
            if let t = atWordStart ? (wordStart[low] ?? map[low]) : map[low] {
                out += ch.isUppercase ? t.capitalizedFirst : t; atWordStart = false
            } else {
                out.append(ch); atWordStart = !(ch.isLetter || ch.isNumber)
            }
        }
        return out
    }

    public static func make(_ text: String, maxLength: Int = 40) -> String {
        var out = ""
        var atWordStart = true
        for ch in text.lowercased() {
            if let t = atWordStart ? (wordStart[ch] ?? map[ch]) : map[ch] {
                out += t; atWordStart = false
            } else if ch.isLetter || ch.isNumber {
                out.append(ch); atWordStart = false
            } else {
                out += "-"; atWordStart = true
            }
        }
        var parts = out.split(separator: "-").map(String.init).filter { !$0.isEmpty }
        var slug = ""
        while !parts.isEmpty {
            let next = slug.isEmpty ? parts[0] : slug + "-" + parts[0]
            if next.count > maxLength && !slug.isEmpty { break }
            slug = next; parts.removeFirst()
        }
        return slug.isEmpty ? "note" : String(slug.prefix(maxLength))
    }
}

// MARK: - Розбір Inbox (макет «Inbox — розбір»)

public extension Inbox {
    /// Текст запису без підпису «(нотатка, proj, дд.мм HH:MM, аппка)» і без заголовка «# ».
    static func body(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        lines.removeAll { $0.firstMatch(trailerRE) != nil }
        let t = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.hasPrefix("# ") ? String(t.dropFirst(2)) : t
    }

    /// Нотатка в проєкт: дописати в кінець `projects/<code>/README.md` секції «## Нотатки» рядком «- дд.мм: текст».
    /// Секції немає — додати в кінець; файлу немає — створити з заголовком.
    static func appendNote(_ note: String, project: ProjectCode, readme: String?, now: Date = Date()) -> String {
        let line = "- \(DateFormats.ddMM.string(from: now)): \(TasksEditor.singleLine(note))"
        guard var text = readme, !text.trimmed.isEmpty else {
            return "# \(project.displayName)\n\n## Нотатки\n\n\(line)\n"
        }
        var lines = text.components(separatedBy: "\n")
        if let h = lines.firstIndex(where: { $0.trimmed == "## Нотатки" }) {
            var end = h + 1
            while end < lines.count, !lines[end].hasPrefix("## ") { end += 1 }
            var at = end
            while at > h + 1, lines[at - 1].trimmed.isEmpty { at -= 1 }
            lines.insert(line, at: at == h + 1 ? h + 1 : at)
            if at == h + 1 { lines.insert("", at: h + 1) }
            return lines.joined(separator: "\n")
        }
        if !text.hasSuffix("\n") { text += "\n" }
        return text + "\n## Нотатки\n\n\(line)\n"
    }
}

/// Пропозиція агента для запису Inbox (макет «Inbox»: «Агент пропонує: хвіст у «Робота» … · Прийняти пропозицію ↵»).
/// Файл `.lebase/inbox.json` пише агент («Попросити пропозиції» в Inbox або /zvodka), аппка лише читає.
public struct InboxSuggestion: Codable, Equatable, Sendable {
    /// Ім'я файлу в inbox/ («2026-11-07-1840-bag-kabinetu.md»).
    public var file: String
    /// task | note | agent | later | delete
    public var action: String
    /// Код сфери для task / note.
    public var project: String?
    /// Чому — одне речення («схожої задачі в Jira немає, дедлайн — пн»).
    public var why: String

    public init(file: String, action: String, project: String? = nil, why: String) {
        self.file = file; self.action = action; self.project = project; self.why = why
    }

    /// «хвіст у «Робота»», «нотатка в «Блог»», «агенту», «відкласти до завтра», «видалити».
    /// Коротко для рядка списку (MAIN-07b, «✦ задача»): на що агент пропонує перетворити запис.
    public var shortLabel: String {
        switch action {
        case "task": return "задача"
        case "note": return "нотатка"
        case "agent": return "агенту"
        case "later": return "на завтра"
        case "delete": return "видалити"
        default: return action
        }
    }

    public func label(sphereTitle: (String) -> String) -> String {
        switch action {
        case "task": return "хвіст у «\(sphereTitle(project ?? "me"))»"
        case "note": return "нотатка в «\(sphereTitle(project ?? "me"))»"
        case "agent": return "дати агенту як задачу"
        case "later": return "відкласти до завтра"
        case "delete": return "видалити"
        default: return action
        }
    }

    public struct File: Codable, Sendable {
        public var generated_at: String?
        public var items: [InboxSuggestion]
    }

    public static func url(_ lebase: URL) -> URL { lebase.appendingPathComponent(".lebase/inbox.json") }

    /// Пропозиції за іменем файлу.
    public static func load(lebase: URL) -> [String: InboxSuggestion] {
        guard let d = try? Data(contentsOf: url(lebase)), let f = try? JSONDecoder().decode(File.self, from: d) else { return [:] }
        return Dictionary(f.items.map { ($0.file, $0) }, uniquingKeysWith: { _, b in b })
    }

    /// Мітка в промпті — за нею аппка знає, що запуск лише пропонує, а не розбирає.
    public static let marker = "[пропозиції inbox]"

    public static func prompt(files: [String], spheres: [(code: String, title: String)]) -> String {
        """
        \(marker) Подивись записи в inbox/: \(files.joined(separator: ", ")).
        Нічого не переноси і не видаляй — лише запропонуй, що зробити з кожним. Сфери: \(spheres.map { "\($0.code) (\($0.title))" }.joined(separator: ", ")).
        Дії: task — хвіст у tasks.md сфери, note — нотатка в projects/<код>/README.md, agent — віддати агенту як задачу,
        later — відкласти до завтра, delete — видалити (лише явне сміття чи дубль). Перевір базу (tasks.md, міти), чи такого ще немає.
        Запиши .lebase/inbox.json (інші записи, яких уже немає в inbox/, прибери):
        {"generated_at": "<ISO-час>", "items": [{"file": "<ім'я файлу>", "action": "task|note|agent|later|delete", "project": "<код сфери>", "why": "<одне речення: чому так, що знайшов>"}]}
        Інших файлів не змінюй. Відповідь — один рядок: скільки записів і що пропонуєш.
        """
    }
}
