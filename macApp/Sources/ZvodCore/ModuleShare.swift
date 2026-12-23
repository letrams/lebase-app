import Foundation

/// MOD-11d «Поділитися модулем цілком» (20.11): свій модуль — розробникам, з переглядом «що піде».
/// Файли — як в експорті (`ModulePackage.exportPlan`), дані модуля (`data/`) — за бажанням, секрети — ніколи.
/// Схоже на приватне (імена людей з бази, назви сфер-компаній, сайти Jira, пошта, канали) шукає аппка локально,
/// заміна — лише в копії, що піде. Іде текстом у полі технічних даних відгуку (бекенд не змінюється).
public enum ModuleShare {
    public struct File: Equatable, Sendable, Identifiable {
        public var path: String
        public var text: String
        /// Дані модуля — вимкнено за замовчуванням.
        public var isData: Bool
        public var id: String { path }
        public init(path: String, text: String, isData: Bool) { self.path = path; self.text = text; self.isData = isData }
    }

    /// Схоже на приватне: що → на що замінити і в скількох файлах.
    public struct Hit: Equatable, Sendable, Identifiable {
        public var original: String
        public var placeholder: String
        public var files: [String]
        public var id: String { original }
        public init(original: String, placeholder: String, files: [String]) {
            self.original = original; self.placeholder = placeholder; self.files = files
        }
    }

    /// Що можна показати: текстові файли модуля (як в експорті) + текстові з `data/`. Секрети й службове — ні.
    public static func files(folder: URL) throws -> [File] {
        var out: [File] = []
        for rel in try ModulePackage.files(in: folder) where ModulePackage.isText(rel) {
            let why = ModulePackage.excluded(rel)
            guard why == nil || why == "дані модуля" else { continue }
            guard let t = try? String(contentsOf: folder.appendingPathComponent(rel), encoding: .utf8),
                  ModulePackage.secretHits(t) == 0 else { continue }
            out.append(File(path: rel, text: t, isData: why != nil))
        }
        return out
    }

    /// Свої модулі: не з каталогу шаблонів і не з коробки.
    public static func isOwn(_ m: ModuleManifest, builtinIds: Set<String>) -> Bool {
        m.origin != "template" && !builtinIds.contains(m.id)
    }

    static let emailRE = try! NSRegularExpression(pattern: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#)
    static let channelRE = try! NSRegularExpression(pattern: #"(?<![\w&])#[\p{L}][\p{L}\p{N}_\-]{2,}"#)
    static let hexRE = try! NSRegularExpression(pattern: #"^#[0-9A-Fa-f]{3,8}$"#)

    /// Пошук схожого на приватне. `people` — імена з `people/*.md` бази, `spheres` — назви сфер (крім загальних
    /// «Робота», «Особисте»…), `sites` — сайти Jira.
    public static func hits(_ files: [File], people: [String], spheres: [String], sites: [String]) -> [Hit] {
        var found: [String: (String, Set<String>)] = [:]
        func add(_ s: String, _ placeholder: String, _ path: String) {
            let k = s.trimmingCharacters(in: .whitespaces)
            guard k.count >= 3 else { return }
            var e = found[k] ?? (placeholder, [])
            e.1.insert(path)
            found[k] = e
        }
        let generic: Set<String> = ["робота", "особисте", "навчання", "фриланс", "блог", "me", "work", "personal"]
        for f in files {
            let t = f.text, range = NSRange(t.startIndex..., in: t)
            for m in emailRE.matches(in: t, range: range) { if let r = Range(m.range, in: t) { add(String(t[r]), "name@example.com", f.path) } }
            // Канали — лише в тексті (md, txt, csv): у коді «#list» — CSS-селектор чи якір, не канал.
            let prose = ["md", "txt", "csv", "markdown"].contains((f.path as NSString).pathExtension.lowercased())
            for m in prose ? channelRE.matches(in: t, range: range) : [] {
                guard let r = Range(m.range, in: t) else { continue }
                let s = String(t[r])
                if hexRE.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) == nil { add(s, "#канал", f.path) }
            }
            for p in people where p.count >= 3 && t.contains(p) { add(p, "Колега", f.path) }
            for s in spheres where s.count >= 3 && !generic.contains(s.lowercased()) && t.contains(s) { add(s, "Компанія", f.path) }
            for s in sites where t.contains(s) { add(s, "company.atlassian.net", f.path) }
        }
        return found.map { Hit(original: $0.key, placeholder: $0.value.0, files: $0.value.1.sorted()) }
            .sorted { $0.files.count != $1.files.count ? $0.files.count > $1.files.count : $0.original < $1.original }
    }

    /// Текст з замінами (довші — першими, щоб «Андрій Петренко» не став «Колега Петренко»).
    public static func scrub(_ text: String, _ replace: [Hit]) -> String {
        var t = text
        for h in replace.sorted(by: { $0.original.count > $1.original.count }) { t = t.replacingOccurrences(of: h.original, with: h.placeholder) }
        return t
    }

    /// Пакет текстом для поля технічних даних: шапка і файли по черзі.
    public static func bundle(_ m: ModuleManifest, files: [File], replace: [Hit], limit: Int = 150_000) -> String {
        var out = "МОДУЛЬ \(m.id) · «\(m.name)» · v\(m.version) · API \(m.apiVersion) · файлів \(files.count) · замін \(replace.count) · без ключів\n"
        for f in files {
            out += "\n===== \(f.path) =====\n" + scrub(f.text, replace) + "\n"
            if out.count > limit { out = String(out.prefix(limit)) + "\n…(обрізано)"; break }
        }
        return out
    }

    /// «14 КБ».
    public static func size(_ files: [File]) -> String {
        let b = files.reduce(0) { $0 + $1.text.utf8.count }
        return b < 1024 ? "\(b) Б" : "\(max(1, b / 1024)) КБ"
    }

    /// Імена людей з `people/*.md`: перший заголовок «# Андрій Петренко (Андрій)» → «Андрій Петренко», «Андрій».
    public static func people(lebase: URL) -> [String] {
        let dir = lebase.appendingPathComponent("people")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        var out: [String] = []
        for n in names where n.hasSuffix(".md") {
            guard let t = try? String(contentsOf: dir.appendingPathComponent(n), encoding: .utf8),
                  let h = t.split(separator: "\n").first(where: { $0.hasPrefix("# ") }) else { continue }
            let title = h.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if let p = title.firstIndex(of: "(") {
                out.append(title[..<p].trimmingCharacters(in: .whitespaces))
                out.append(title[title.index(after: p)...].trimmingCharacters(in: CharacterSet(charactersIn: ") ")))
            } else { out.append(title) }
        }
        return out.filter { $0.count >= 3 }
    }
}
