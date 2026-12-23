import Foundation

/// Вкладка «База» (⌘6): дерево md-файлів lebase. Приховано: усе з крапкою (.git, .idea, .lebase, .claude),
/// `repo*` (симлінки на робочі репо) і папки без md. Приватне (`PrivatePaths.current`, типово `me/med`) видно в дереві, але воно не індексується
/// для пошуку і згадок і не йде агенту.
public struct BaseNode: Identifiable, Hashable, Sendable {
    /// Відносний шлях від кореня lebase: «people/x.md», «people».
    public let path: String
    public let name: String
    public let isDir: Bool
    public let isPrivate: Bool
    public var children: [BaseNode]
    /// Скільки md-файлів у папці (рекурсивно); для файлу — 1.
    public var mdCount: Int
    public var id: String { path }

    public init(path: String, name: String, isDir: Bool, isPrivate: Bool, children: [BaseNode] = [], mdCount: Int = 1) {
        self.path = path; self.name = name; self.isDir = isDir; self.isPrivate = isPrivate
        self.children = children; self.mdCount = mdCount
    }
}

public struct BaseFile: Hashable, Sendable {
    public let path: String
    public let modified: Date
    public let isPrivate: Bool
    public var name: String { (path as NSString).lastPathComponent }
    public init(path: String, modified: Date, isPrivate: Bool) {
        self.path = path; self.modified = modified; self.isPrivate = isPrivate
    }
}

public struct BaseIndex: Sendable {
    /// Верхній рівень дерева.
    public let nodes: [BaseNode]
    /// Усі md з дерева (з приватними).
    public let files: [BaseFile]
    /// Треди `.lebase/threads/*.md`: у дереві їх нема, але пошук по них іде.
    public let threadFiles: [String]

    public init(nodes: [BaseNode], files: [BaseFile], threadFiles: [String]) {
        self.nodes = nodes; self.files = files; self.threadFiles = threadFiles
    }

    /// Шляхи приватної зони цієї бази (`.lebase/config.json` → `private_paths`, типово `me/med`; див. `PrivatePaths`).
    public static var privatePaths: [String] { PrivatePaths.current }
    /// Порядок верхнього рівня як у макеті: спершу index і tasks, далі робочі папки, решта — за абеткою.
    static let pinnedFiles = ["index.md", "tasks.md"]
    static let dirOrder = ["inbox", "journal", "meetings", "people", "projects", "knowledge", "me"]

    public static func isPrivate(_ path: String) -> Bool { PrivatePaths.contains(path, in: privatePaths) }

    /// Корінь зони, якщо `path` — сама папка зони («me/med»), а не файл у ній.
    public static func isPrivateRoot(_ path: String) -> Bool { privatePaths.contains(path) }

    public static func isHidden(_ name: String) -> Bool {
        name.hasPrefix(".") || name.hasPrefix("repo") || name == "node_modules" || name.hasPrefix("_")
    }

    /// Файли, які можна шукати й давати агенту: без приватних, разом із тредами.
    public var searchable: [String] { files.filter { !$0.isPrivate }.map(\.path) + threadFiles }

    public var publicCount: Int { files.filter { !$0.isPrivate }.count }

    public func recent(limit: Int = 30) -> [BaseFile] {
        Array(files.filter { !$0.isPrivate }.sorted { $0.modified > $1.modified }.prefix(limit))
    }

    public func contains(_ path: String) -> Bool { files.contains { $0.path == path } }

    /// ⌘P: файли за назвою. Усі слова запиту мають бути в шляху; вище — збіг на початку імені файлу.
    public func matching(_ query: String, limit: Int = 60) -> [BaseFile] {
        let words = query.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        let hits = files.filter { f in
            let p = Self.fold(f.path)
            return words.allSatisfy { p.contains(Self.fold($0)) }
        }
        let first = Self.fold(words[0])
        return Array(hits.sorted { a, b in
            let pa = Self.fold(a.name).hasPrefix(first), pb = Self.fold(b.name).hasPrefix(first)
            if pa != pb { return pa }
            return a.modified > b.modified
        }.prefix(limit))
    }

    static func fold(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// Шляхи всіх предків файлу («people/x.md» → ["people"]), щоб розгорнути дерево до нього.
    public static func ancestors(of path: String) -> [String] {
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count > 1 else { return [] }
        return (1..<parts.count).map { parts[0..<$0].joined(separator: "/") }
    }

    // MARK: Скан

    /// `privatePaths` знімаються один раз на скан — щоб зміна налаштувань посеред скану не дала змішаний індекс.
    /// `progress` — скільки md-файлів знайдено (кожні 50; SET-05a (8) «індексую 680 з 1 240»).
    public static func scan(root: URL, privatePaths: [String] = privatePaths, progress: ((Int) -> Void)? = nil) -> BaseIndex {
        var files: [BaseFile] = []
        let nodes = scanDir(root: root, rel: "", privatePaths: PrivatePaths.resolve(privatePaths), files: &files, depth: 0, progress: progress)
        let threadsDir = root.appendingPathComponent(".lebase/threads")
        let threads = ((try? FileManager.default.contentsOfDirectory(atPath: threadsDir.path)) ?? [])
            .filter { $0.hasSuffix(".md") }.sorted().map { ".lebase/threads/\($0)" }
        return BaseIndex(nodes: order(nodes, top: true), files: files, threadFiles: threads)
    }

    private static func scanDir(root: URL, rel: String, privatePaths: [String], files: inout [BaseFile], depth: Int,
                                progress: ((Int) -> Void)? = nil) -> [BaseNode] {
        guard depth < 8 else { return [] }
        let fm = FileManager.default
        let dir = rel.isEmpty ? root : root.appendingPathComponent(rel)
        guard let names = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
        var out: [BaseNode] = []
        for name in names where !isHidden(name) {
            let path = rel.isEmpty ? name : rel + "/" + name
            let url = dir.appendingPathComponent(name)
            let priv = PrivatePaths.contains(path, in: privatePaths)
            let attrs = try? fm.attributesOfItem(atPath: url.path)
            let isLink = attrs?[.type] as? FileAttributeType == .typeSymbolicLink
            // Симлінки не обходимо (repo*, чужі папки), крім явно приватних — їх видно, але не індексуємо.
            if isLink && !priv { continue }
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let kids = scanDir(root: root, rel: path, privatePaths: privatePaths, files: &files, depth: depth + 1, progress: progress)
                guard kids.reduce(0, { $0 + $1.mdCount }) > 0 else { continue }
                // Приватне не додається до лічильника батьківської папки (у ньому — замок).
                let count = priv ? kids.reduce(0) { $0 + $1.mdCount } : kids.filter { !$0.isPrivate }.reduce(0) { $0 + $1.mdCount }
                out.append(BaseNode(path: path, name: name, isDir: true, isPrivate: priv, children: order(kids, top: false), mdCount: count))
            } else if name.lowercased().hasSuffix(".md") {
                let m = (try? fm.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date ?? .distantPast
                files.append(BaseFile(path: path, modified: m, isPrivate: priv))
                if files.count % 50 == 0 { progress?(files.count) }
                out.append(BaseNode(path: path, name: name, isDir: false, isPrivate: priv))
            }
        }
        return out
    }

    /// Папки з файлами-датами (meetings, journal) — новіші зверху; решта — папки, потім файли, за абеткою.
    static func order(_ nodes: [BaseNode], top: Bool) -> [BaseNode] {
        if top {
            let pinned = pinnedFiles.compactMap { p in nodes.first { $0.path == p } }
            let dirs = nodes.filter(\.isDir).sorted { a, b in
                let ia = dirOrder.firstIndex(of: a.name) ?? Int.max, ib = dirOrder.firstIndex(of: b.name) ?? Int.max
                return ia != ib ? ia < ib : a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
            let rest = nodes.filter { !$0.isDir && !pinnedFiles.contains($0.path) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            return pinned + dirs + rest
        }
        let dirs = nodes.filter(\.isDir).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let fileNodes = nodes.filter { !$0.isDir }
        let dated = !fileNodes.isEmpty && fileNodes.filter { $0.name.firstMatch(datePrefixRE) != nil }.count * 2 > fileNodes.count
        let sortedFiles = fileNodes.sorted { a, b in
            let r = a.name.localizedStandardCompare(b.name)
            return dated ? r == .orderedDescending : r == .orderedAscending
        }
        return dirs + sortedFiles
    }

    static let datePrefixRE = NSRegularExpression(#"^\d{4}-\d{2}-\d{2}"#)
}

// MARK: - Пошук по тексту (⌘⇧F)

public struct BaseSearchHit: Hashable, Sendable, Identifiable {
    public let path: String
    /// Номер рядка з 1.
    public let line: Int
    public let snippet: String
    public let group: String
    public var id: String { "\(path):\(line)" }
    public init(path: String, line: Int, snippet: String, group: String) { self.path = path; self.line = line; self.snippet = snippet; self.group = group }
}

public enum BaseSearch {
    /// Групи для чипів над результатами.
    public static func group(of path: String) -> String {
        if path == "tasks.md" { return "tasks.md" }
        if path.hasPrefix(".lebase/threads/") { return "треди" }
        if let first = path.split(separator: "/").first, path.contains("/") { return String(first) }
        return "корінь"
    }

    /// Регістр і діакритика не важать. До `perFile` збігів на файл, усього до `limit`.
    public static func search(_ query: String, root: URL, paths: [String], perFile: Int = 3, limit: Int = 300) -> [BaseSearchHit] {
        let q = query.trimmed
        guard q.count >= 2 else { return [] }
        var out: [BaseSearchHit] = []
        for p in paths {
            guard let text = try? String(contentsOf: root.appendingPathComponent(p), encoding: .utf8) else { continue }
            out += search(q, in: text, path: p, perFile: perFile)
            if out.count >= limit { break }
        }
        return Array(out.prefix(limit))
    }

    public static func search(_ q: String, in text: String, path: String, perFile: Int = 3) -> [BaseSearchHit] {
        var out: [BaseSearchHit] = []
        for (i, line) in text.components(separatedBy: "\n").enumerated() {
            guard let r = line.range(of: q, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            out.append(BaseSearchHit(path: path, line: i + 1, snippet: snippet(line, match: r), group: group(of: path)))
            if out.count >= perFile { break }
        }
        return out
    }

    /// Шматок рядка навколо збігу: ~50 символів до і ~70 після, з «…» по краях; markdown-маркери на початку — геть.
    public static func snippet(_ line: String, match r: Range<String.Index>, before: Int = 50, after: Int = 70) -> String {
        let lo = line.index(r.lowerBound, offsetBy: -before, limitedBy: line.startIndex) ?? line.startIndex
        let hi = line.index(r.upperBound, offsetBy: after, limitedBy: line.endIndex) ?? line.endIndex
        var s = String(line[lo..<hi]).trimmed
        if lo == line.startIndex {
            s = s.replacingOccurrences(of: #"^(#+|[-*+]|\d+[.)])\s+(\[[ xX]\]\s+)?"#, with: "", options: .regularExpression)
        }
        return (lo > line.startIndex ? "…" : "") + s + (hi < line.endIndex ? "…" : "")
    }
}

// MARK: - Де згадується файл

public struct BaseMention: Hashable, Sendable, Identifiable {
    public let path: String
    public let title: String
    /// «meetings · 02.11»
    public let meta: String
    public var id: String { path }
}

public enum BaseLinks {
    /// Чим файл можуть згадувати, крім лінка: slug (ім'я без .md) і, для людей, ім'я з заголовка
    /// («# Mykyta Bondar (Микита)» → «Mykyta Bondar», «Микит» — основа без закінчення, щоб ловити відмінки).
    public static func aliases(path: String, text: String) -> [String] {
        let stem = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        var out = [stem]
        guard path.hasPrefix("people/"), let title = MarkdownDoc.parse(text).title ?? firstHeading(text) else { return out }
        let names = title.components(separatedBy: CharacterSet(charactersIn: "()—,")).map(\.trimmed).filter { $0.count >= 3 }
        for n in names {
            out.append(n)
            // Одне кириличне слово — основа: «Микита» → «Микит» (Микитою, Микиті).
            if !n.contains(" "), n.count >= 5, n.unicodeScalars.contains(where: { (0x400...0x4FF).contains($0.value) }) {
                out.append(String(n.dropLast()))
            }
        }
        return Array(NSOrderedSet(array: out).array as! [String])
    }

    static func firstHeading(_ text: String) -> String? {
        text.components(separatedBy: "\n").first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)).trimmed }
    }

    static let linkRE = NSRegularExpression(#"\]\(([^)\s#]+)(?:#[^)]*)?\)"#)

    /// Чи згадує `text` (з файлу `from`) файл `target`: md-лінк, що веде на нього, або один з `aliases` як окреме слово.
    public static func mentions(_ text: String, from: String, target: String, aliases: [String]) -> Bool {
        mentions(text, lower: text.lowercased(), from: from, target: target, lowerAliases: aliases.map { $0.lowercased() })
    }

    /// Те саме з уже опущеним регістром (25.11): `find` опускає аліаси один раз, а текст файлу — один раз на файл,
    /// замість Foundation `.caseInsensitive` на кожен аліас (на великій базі це забирало хвилини CPU).
    static func mentions(_ text: String, lower: String, from: String, target: String, lowerAliases: [String]) -> Bool {
        if lowerAliases.contains(where: { containsWordLower(lower, $0) }) { return true }
        guard text.contains("](") else { return false }
        let dir = (from as NSString).deletingLastPathComponent
        for m in linkRE.matches(in: text, range: text.nsRange) {
            guard var link = text.substring(m.range(at: 1)) else { continue }
            link = link.removingPercentEncoding ?? link
            if link.contains("://") || link.hasPrefix("mailto:") { continue }
            if resolve(link, from: dir) == target { return true }
        }
        return false
    }

    /// `../people/x.md` від папки `meetings` → `people/x.md`.
    public static func resolve(_ link: String, from dir: String) -> String {
        var parts = link.hasPrefix("/") ? [] : dir.split(separator: "/").map(String.init)
        for c in link.split(separator: "/").map(String.init) {
            if c == "." || c.isEmpty { continue }
            if c == ".." { if !parts.isEmpty { parts.removeLast() } } else { parts.append(c) }
        }
        return parts.joined(separator: "/")
    }

    /// Слово цілком: ліворуч не буква/цифра; праворуч — будь-що для основи (закінчення відмінка).
    static func containsWord(_ text: String, _ word: String) -> Bool {
        containsWordLower(text.lowercased(), word.lowercased())
    }

    /// `text` і `word` уже в нижньому регістрі: звичайний пошук підрядка, без порівняння з урахуванням локалі.
    static func containsWordLower(_ text: String, _ word: String) -> Bool {
        guard !word.isEmpty else { return false }
        var start = text.startIndex
        while let r = text.range(of: word, options: [.literal], range: start..<text.endIndex) {
            let okLeft = r.lowerBound == text.startIndex || !isWordChar(text[text.index(before: r.lowerBound)])
            if okLeft { return true }
            start = r.upperBound
        }
        return false
    }

    static func isWordChar(_ c: Character) -> Bool { c.isLetter || c.isNumber || c == "-" || c == "_" }

    /// Хто згадує `target` серед `paths`. Новіші (за датою в імені) зверху.
    /// `cancelled` — новий вибір файлу скасував цей пошук (перевіряється між файлами; повертає що встиг).
    public static func find(target: String, root: URL, paths: [String], cancelled: () -> Bool = { false }) -> [BaseMention] {
        guard let own = try? String(contentsOf: root.appendingPathComponent(target), encoding: .utf8) else { return [] }
        let al = aliases(path: target, text: own).map { $0.lowercased() }
        var out: [BaseMention] = []
        for p in paths where p != target {
            if cancelled() { return [] }
            guard let text = try? String(contentsOf: root.appendingPathComponent(p), encoding: .utf8),
                  mentions(text, lower: text.lowercased(), from: p, target: target, lowerAliases: al) else { continue }
            out.append(mention(path: p, text: text))
        }
        return out.sorted { a, b in
            let da = datePrefix(a.path), db = datePrefix(b.path)
            if da != db { return (da ?? "") > (db ?? "") }
            return a.path < b.path
        }
    }

    static func mention(path: String, text: String) -> BaseMention {
        var title: String
        if path.hasPrefix(".lebase/threads/") {
            title = TaskThread.parse(text).task
        } else {
            title = MarkdownDoc.parse(text).title ?? firstHeading(text) ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        }
        if title.isEmpty { title = (path as NSString).lastPathComponent }
        var meta = BaseSearch.group(of: path)
        if let d = datePrefix(path), let date = DateFormats.isoDay.date(from: d) { meta += " · " + DateFormats.ddMM.string(from: date) }
        return BaseMention(path: path, title: title, meta: meta)
    }

    static func datePrefix(_ path: String) -> String? {
        let name = (path as NSString).lastPathComponent
        guard let m = name.firstMatch(BaseIndex.datePrefixRE) else { return nil }
        return name.substring(m.range)
    }

    /// Проєкт файлу — для профілю Claude і контексту агента: projects/<code>/…, інакше `project:` з frontmatter.
    public static func project(path: String, text: String) -> String? {
        let parts = path.split(separator: "/")
        if parts.count > 2, parts[0] == "projects" { return String(parts[1]) }
        let p = MarkdownDoc.parse(text).frontmatter.first { $0.key == "project" }?.value
            .split(separator: ",").first.map { String($0).trimmed }
        return p.flatMap { $0.isEmpty ? nil : $0.lowercased() }
    }
}
