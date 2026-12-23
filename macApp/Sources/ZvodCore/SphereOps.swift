import Foundation

// Сфери: додати, архів, перенос в іншу, видалення порожньої (`docs/specs/spheres.md`, SET-02 / 02a / 02b).
// Тут — чисті функції над конфігом, рядками tasks.md і списками файлів; запис і коміт — в аппці.

public extension LebaseConfig.Sphere {
    /// Код нової сфери з назви — як в онбордингу (`Slug`, латиниця, до 24 символів); зайнятий — «-2», «-3»…
    static func newCode(title: String, taken: Set<String>) -> String {
        let base = Slug.make(title.trimmed, maxLength: 24)
        var code = base, n = 2
        while taken.contains(code) { code = "\(base)-\(n)"; n += 1 }
        return code
    }

    /// Заголовок секції tasks.md: назва, якщо з неї розбором виходить той самий код (`ProjectCode.fromTitle`),
    /// інакше — код (щоб секція й сфера не розійшлись): «Університет» → `## Університет`, «Блог (пет)» → `## bloh-pet`.
    var sectionTitle: String {
        ProjectCode.fromTitle(title).code == code || SphereAliases.resolve(title) == code ? title : code
    }
}

/// Що стоїть на заваді, щоб прибрати сферу (SET-02b).
public enum SphereRemovalBlocker: Equatable, Sendable {
    /// Сфера у фокусі — спершу зняти фокус або переключити на іншу.
    case focus
    /// Остання активна — без сфер нікуди класти задачі.
    case last

    public static func check(code: String, focus: String?, spheres: [LebaseConfig.Sphere]) -> SphereRemovalBlocker? {
        let active = spheres.filter { !$0.isArchived }
        if active.count <= 1, active.contains(where: { $0.code == code }) { return .last }
        if focus == code { return .focus }
        return nil
    }
}

public extension LebaseConfig {
    /// Прив'язки джерел до сфери — для наслідків у SET-02a: «Slack #blog», «GitHub» (усе джерело).
    func boundSources(to code: String) -> [String] {
        var out: [String] = []
        for s in sources {
            let title = McpServer.title(of: s.name)
            if s.spheres.contains(code) { out.append(title) }
            for r in s.routes ?? [] where r.sphere == code { out.append("\(title) \(r.match)") }
        }
        return out
    }

    /// В архів: `archived = today`; прив'язки джерел до неї → «за змістом», але запам'ятовуються в `unbound`,
    /// щоб «Повернути» відновило все як було. Файли й tasks.md не чіпаються.
    mutating func archiveSphere(_ code: String, today: String) {
        guard let i = spheres.firstIndex(where: { $0.code == code }), !spheres[i].isArchived else { return }
        var mem = Sphere.Unbound()
        for k in sources.indices {
            if sources[k].spheres.contains(code) { mem.sources.append(sources[k].name); sources[k].spheres.removeAll { $0 == code } }
            if var r = sources[k].routes {
                for j in r.indices where r[j].sphere == code { mem.routes.append(r[j].id); r[j].sphere = nil }
                sources[k].routes = r
            }
        }
        spheres[i].archived = today
        spheres[i].unbound = mem.sources.isEmpty && mem.routes.isEmpty ? nil : mem
    }

    /// «Повернути»: сфера знову активна, прив'язки з `unbound` — назад (лише ті джерела й маршрути, що ще є
    /// і за цей час не прив'язані до іншої сфери).
    mutating func restoreSphere(_ code: String) {
        guard let i = spheres.firstIndex(where: { $0.code == code }) else { return }
        if let mem = spheres[i].unbound {
            for k in sources.indices {
                if mem.sources.contains(sources[k].name), !sources[k].spheres.contains(code) { sources[k].spheres.append(code) }
                if var r = sources[k].routes {
                    for j in r.indices where mem.routes.contains(r[j].id) && r[j].sphere == nil { r[j].sphere = code }
                    sources[k].routes = r
                }
            }
        }
        spheres[i].archived = nil
        spheres[i].unbound = nil
    }

    /// Перенос сфери в іншу: джерела і маршрути → ціль (без дублів), модулі сфери вимикаються, запис сфери зникає.
    mutating func mergeSphere(_ code: String, into target: String, modules ids: [String]) {
        for k in sources.indices {
            if sources[k].spheres.contains(code) {
                sources[k].spheres.removeAll { $0 == code }
                if !sources[k].spheres.contains(target) { sources[k].spheres.append(target) }
            }
            if var r = sources[k].routes {
                for j in r.indices where r[j].sphere == code { r[j].sphere = target }
                sources[k].routes = r
            }
        }
        disableModules(ids)
        spheres.removeAll { $0.code == code }
    }

    /// Видалення (лише порожньої): джерела відв'язуються («за змістом»), модулі вимикаються, запис зникає.
    mutating func deleteSphere(_ code: String, modules ids: [String]) {
        for k in sources.indices {
            sources[k].spheres.removeAll { $0 == code }
            if var r = sources[k].routes {
                for j in r.indices where r[j].sphere == code { r[j].sphere = nil }
                sources[k].routes = r
            }
        }
        disableModules(ids)
        spheres.removeAll { $0.code == code }
    }

    /// Вимкнути модулі (не видаляючи): `modules[].enabled = false`.
    mutating func disableModules(_ ids: [String]) {
        for i in modules.indices where ids.contains(modules[i].id) { modules[i].enabled = false }
    }
}

/// Файли `projects/<код>/` при переносі сфери.
public enum SphereFiles {
    /// Усі файли папки (рекурсивно, з прихованими), відносні шляхи з «/»; папки немає — порожньо. Симлінки не обходяться.
    public static func list(_ dir: URL) -> [String] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: keys) else { return [] }
        let base = dir.resolvingSymlinksInPath().standardizedFileURL.path
        var out: [String] = []
        for case let u as URL in e {
            let v = try? u.resourceValues(forKeys: Set(keys))
            guard v?.isRegularFile == true || v?.isSymbolicLink == true else { continue }
            // Батьківську папку розгортаємо (/var → /private/var), сам файл — ні (симлінк лишається собою).
            let full = u.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path + "/" + u.lastPathComponent
            guard full.hasPrefix(base + "/") else { continue }
            out.append(String(full.dropFirst(base.count + 1)))
        }
        return out.sorted()
    }

    /// Куди перенести кожен файл: той самий відносний шлях, а при збігу з наявним у цілі — суфікс «-2» (далі «-3»…)
    /// перед розширенням: `notes.md` → `notes-2.md`, `a/b.tar.gz` → `a/b-2.tar.gz`, `.env` → `.env-2`.
    public static func plan(moving files: [String], into existing: Set<String>) -> [(from: String, to: String)] {
        var taken = existing
        return files.map { f in
            var to = f, n = 2
            while taken.contains(to) { to = suffixed(f, n); n += 1 }
            taken.insert(to)
            return (f, to)
        }
    }

    static func suffixed(_ path: String, _ n: Int) -> String {
        let dir = (path as NSString).deletingLastPathComponent
        let name = (path as NSString).lastPathComponent
        let named: String
        if let dot = name.dropFirst().firstIndex(of: ".") {
            named = "\(name[..<dot])-\(n)\(name[dot...])"
        } else {
            named = "\(name)-\(n)"
        }
        return dir.isEmpty ? named : "\(dir)/\(named)"
    }
}

/// Лічильники сфери для SET-02 / 02a: задачі в її секціях (відкриті, разом з «в циклі, не моє»).
public enum SphereStats {
    public static func taskCount(_ doc: TasksDocument?, code: String) -> Int {
        (doc?.sections ?? []).filter { $0.kind.project?.normalized.code == code }.reduce(0) { $0 + $1.items.count }
    }
}

public extension TasksEditor {
    /// Перенести всі рядки секцій сфери `from` (і її «— в циклі, не моє») нагору відповідних секцій `to`; секції `from`
    /// зникають. Секції цілі немає — створюється з заголовком `toTitle` перед «Закрито». Решта файлу не чіпається.
    static func moveSection(from: ProjectCode, to: ProjectCode, toTitle: String, in doc: TasksDocument) -> [String] {
        var lines = doc.lines
        for notMine in [false, true] {
            let cur = TasksDocument(text: lines.joined(separator: "\n"))
            guard let src = cur.section(.project(from, notMine: notMine)) else { continue }
            var body = Array(lines[(src.headerLine + 1)..<max(src.headerLine + 1, src.endLine)])
            while body.first?.trimmed.isEmpty == true { body.removeFirst() }
            while body.last?.trimmed.isEmpty == true { body.removeLast() }
            lines.removeSubrange(src.headerLine..<src.endLine)
            guard !body.isEmpty else { continue }
            let rest = TasksDocument(text: lines.joined(separator: "\n"))
            if let dst = rest.section(.project(to, notMine: notMine)) {
                let range = (dst.headerLine + 1)..<max(dst.headerLine + 1, dst.endLine)
                if let first = range.first(where: { lines[$0].hasPrefix("- ") }) {
                    let tail = body.last.map { $0.hasPrefix("- ") || $0.first == " " || $0.first == "\t" } ?? true
                    lines.insert(contentsOf: tail ? body : body + [""], at: first)
                } else {
                    var last = dst.headerLine
                    for i in range where !lines[i].trimmed.isEmpty { last = i }
                    var ins = [""] + body
                    if last + 1 < lines.count, !lines[last + 1].trimmed.isEmpty { ins.append("") }
                    lines.insert(contentsOf: ins, at: last + 1)
                }
            } else {
                let title = notMine ? "\(toTitle) — в циклі, не моє" : toTitle
                let section = ["## \(title)", ""] + body + [""]
                if notMine, let mine = rest.section(.project(to, notMine: false)) {
                    // «в циклі, не моє» — одразу під своєю секцією, як у базі.
                    if mine.endLine > 0, !lines[mine.endLine - 1].trimmed.isEmpty { lines.insert("", at: mine.endLine); lines.insert(contentsOf: section, at: mine.endLine + 1) }
                    else { lines.insert(contentsOf: section, at: mine.endLine) }
                } else if let closed = rest.section(.closed) {
                    lines.insert(contentsOf: section, at: closed.headerLine)
                } else {
                    if !(lines.last ?? "").trimmed.isEmpty { lines.append("") }
                    lines.append(contentsOf: section)
                }
            }
        }
        return lines
    }

    /// Прибрати секції сфери (її і «в циклі, не моє») разом із вмістом — для видалення порожньої сфери.
    static func removeSections(of p: ProjectCode, in doc: TasksDocument) -> [String] {
        var lines = doc.lines
        for notMine in [false, true] {
            let cur = TasksDocument(text: lines.joined(separator: "\n"))
            guard let s = cur.section(.project(p, notMine: notMine)) else { continue }
            lines.removeSubrange(s.headerLine..<s.endLine)
        }
        return lines
    }
}

public extension AgentSetupSuggestion {
    /// «Нова сфера → Описати словами» (ONB-04b) у Налаштуваннях: одна сфера з опису; відповідь — той самий JSON,
    /// що в онбордингу (`parse`), береться перша сфера. `sources` — імена підключених джерел, з яких агент може вибрати.
    static func spherePrompt(description: String, sources: [String]) -> String {
        """
        Ти допомагаєш додати в аппку Lebase одну нову сферу (сфера = секція задач і папка: «Робота», «Фриланс», «Університет»…).
        Людина описала її так: «\(description)»
        Підключені джерела: \(sources.isEmpty ? "немає" : sources.joined(separator: ", ")).

        Дай рівно одну сферу: title (коротка назва, 1–2 слова), kind (work | client | pet | study | personal | other),
        about (2–4 слова), sources — імена з переліку вище, звідки брати нове для цієї сфери (або порожньо).
        routes — лише якщо людина сама назвала канали, чати, папки пошти чи календарі всередині джерела: імʼя джерела з переліку →
        список того, що саме («#team-dev», «папка «Робота»», «календар «Університет»»). Не вигадуй; не назвала — порожньо.
        Відповідай ЛИШЕ JSON без пояснень і без ```:
        {"spheres": [{"title": "…", "kind": "study", "about": "…"}], "sources": ["…"], "routes": {"…": ["…"]}}
        """
    }
}

/// Відповідь на `spherePrompt`: сфера + джерела з переліку.
public struct SphereFromWords: Equatable, Sendable {
    public var title: String
    public var kind: String?
    public var about: String?
    public var sources: [String]
    /// ONB-04b (21.11): канали / папки / календарі всередині джерела, які людина назвала, — маршрути до нової сфери.
    /// Лише відомі джерела; джерело з маршрутом теж потрапляє в `sources`.
    public var routes: [String: [String]] = [:]

    public init(title: String, kind: String?, about: String?, sources: [String], routes: [String: [String]] = [:]) {
        self.title = title; self.kind = kind; self.about = about; self.sources = sources; self.routes = routes
    }

    public static func parse(_ text: String, known: [String]) -> SphereFromWords? {
        guard let s = AgentSetupSuggestion.parse(text), let first = s.spheres.first, !first.title.trimmed.isEmpty else { return nil }
        struct Extra: Decodable { var sources: [String]?; var routes: [String: [String]]? }
        var src: [String] = []
        var routes: [String: [String]] = [:]
        if let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
           let e = try? JSONDecoder().decode(Extra.self, from: Data(text[a...b].utf8)) {
            src = (e.sources ?? []).filter { known.contains($0) }
            for (k, v) in e.routes ?? [:] where known.contains(k) {
                let m = v.map(\.trimmed).filter { !$0.isEmpty }
                guard !m.isEmpty else { continue }
                routes[k] = m
                if !src.contains(k) { src.append(k) }
            }
        }
        return SphereFromWords(title: first.title.trimmed, kind: first.kind, about: first.about, sources: src, routes: routes)
    }
}

/// Назви сфер на екрані (`spheres.md`, «Назва скрізь»): «Змінити…» міняє лише `title` у конфігу — код, секція
/// `## <код>` у tasks.md і `projects/<код>/` лишаються. Тому все, що бачить людина (заголовки секцій «Хвостів»,
/// фільтр, фокус, тости, підписи), бере назву звідси, а не з коду чи заголовка секції.
public extension LebaseConfig.SourceBinding {
    /// Маршрути «що саме → сфера» з «Описати словами»: без повторів за текстом (регістр не важить).
    mutating func addRoutes(_ matches: [String], sphere: String) {
        var r = routes ?? []
        for m in matches where !r.contains(where: { $0.match.lowercased() == m.lowercased() }) {
            r.append(.init(match: m, sphere: sphere))
        }
        routes = r
    }
}

public extension Array where Element == LebaseConfig.Sphere {
    /// Назва сфери проєкту (аліас — як його сфера, `SphereAliases`); сфери немає — код.
    func sphereTitle(_ p: ProjectCode) -> String {
        let c = p.normalized.code
        return first { $0.code == c }?.title ?? p.displayName
    }

    /// Підпис секції tasks.md: секція сфери — назва сфери («Lebase-app», «Lebase-app — в циклі, не моє»),
    /// «AI агенту», «Закрито» та інші — як у файлі.
    func sectionLabel(_ sectionTitle: String) -> String {
        guard case .project(let p, let notMine) = TasksSectionKind(sectionTitle: sectionTitle) else { return sectionTitle }
        let t = self.sphereTitle(p)
        return notMine ? "\(t) — в циклі, не моє" : t
    }
}

/// Перенос сфери (SET-02a, 21.11): `project:` у frontmatter мітів (`meetings/*.md`) і тредів (`.lebase/threads/*.md`)
/// перенесеної сфери — на нову. Лише перший блок `---…---` на початку файла; значення — код або назва старої сфери
/// (без лапок чи в лапках, регістр не важить). Імена файлів мітів не міняються.
public enum SphereRetag {
    /// Новий текст файла або nil — у frontmatter немає `project:` старої сфери.
    public static func retag(_ text: String, from names: [String], to code: String) -> String? {
        let keys = Set(names.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty })
        guard !keys.isEmpty else { return nil }
        var lines = text.components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else { return nil }
        var changed = false
        for i in 1..<lines.count {
            let l = lines[i]
            if l.trimmingCharacters(in: .whitespaces) == "---" { break }
            guard l.hasPrefix("project:") else { continue }
            var v = String(l.dropFirst("project:".count)).trimmingCharacters(in: .whitespaces)
            if v.count >= 2, let f = v.first, (f == "\"" || f == "'"), v.last == f { v = String(v.dropFirst().dropLast()) }
            if keys.contains(v.lowercased()) { lines[i] = "project: \(code)"; changed = true }
        }
        return changed ? lines.joined(separator: "\n") : nil
    }

    /// Файли бази, де є що переписати: відносні шляхи «meetings/…» і «.lebase/threads/…».
    public static func apply(lebase root: URL, from names: [String], to code: String) throws -> [String] {
        var touched: [String] = []
        for dir in ["meetings", ".lebase/threads"] {
            let d = root.appendingPathComponent(dir)
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: d.path)) ?? []).filter { $0.hasSuffix(".md") }.sorted()
            for f in files {
                let u = d.appendingPathComponent(f)
                guard let text = try? String(contentsOf: u, encoding: .utf8), let new = retag(text, from: names, to: code) else { continue }
                try new.write(to: u, atomically: true, encoding: .utf8)
                touched.append("\(dir)/\(f)")
            }
        }
        return touched
    }
}
