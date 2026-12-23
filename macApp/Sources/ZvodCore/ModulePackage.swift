import Foundation

/// Обмін модулями (`MOD-11`, modules.md «Імпорт і експорт»): `.lebasemodule` — zip папки модуля без даних (`data/`),
/// без значень `settings.json` (типові — у маніфесті) і без секретів; маніфест + код + README.
/// Імпорт — з файлу (zip / .lebasemodule), папки або git (`clone --depth 1` у тимчасову папку поза базою):
/// розпакувати → перевірити (`ModuleImportReview`) → людина вирішує → `install` у `.lebase/modules/<id>/`.
public enum ModulePackage {
    public static let fileExtension = "lebasemodule"
    /// Межі пакета: модуль — це HTML/JS і маніфест, не дані.
    public static let maxBytes = 10 * 1024 * 1024
    public static let maxFiles = 400

    public enum PackError: Error, LocalizedError, Equatable {
        case notZip, zip64, unsafePath(String), symlink(String), tooBig, tooMany
        case noManifest, manyManifests, badManifest(String), badId(String), badURL, failed(String)
        /// Клонування не вийшло: немає репо, приватне без ключів цього Mac, немає мережі (MOD-11a). Рядок — що сказав git.
        case repoNotFound(String)
        /// `apiVersion` модуля новіший за цю Lebase.
        case newerAPI(Int)

        /// Помилка — сам пакет не модуль (рядок «що має бути» біля неї, MOD-11a).
        public var isNotModule: Bool { self == .noManifest }

        public var errorDescription: String? {
            switch self {
            case .notZip: return "Це не zip і не .lebasemodule"
            case .zip64: return "Архів у форматі zip64 — модуль такого розміру не буває"
            case .unsafePath(let p): return "Небезпечний шлях в архіві: «\(p)» — виходить за папку модуля"
            case .symlink(let p): return "Посилання (symlink) в модулі: «\(p)» — такі не встановлюю"
            case .tooBig: return "Завеликий модуль — понад \(ModulePackage.maxBytes / 1024 / 1024) МБ"
            case .tooMany: return "Забагато файлів — понад \(ModulePackage.maxFiles)"
            case .noManifest: return "Це не модуль Lebase: у корені немає manifest.json"
            case .manyManifests: return "Кілька модулів в одному пакеті — імпортуй по одному"
            case .badManifest(let e): return "manifest.json не читається: \(e)"
            case .badId(let id): return "id модуля «\(id)» — лише латиниця, цифри й «-»"
            case .badURL: return "Посилання — лише https://, ssh:// або git@…"
            case .failed(let e): return e
            case .repoNotFound: return "Репо не знайдено або немає доступу"
            case .newerAPI: return "Версія модуля новіша за аппку — онови Lebase"
            }
        }
    }

    // MARK: Що йде в пакет

    /// Чому файл не йде в пакет (і не встановлюється з чужого): `nil` — іде.
    public static func excluded(_ rel: String) -> String? {
        let parts = rel.split(separator: "/").map(String.init)
        guard let name = parts.last?.lowercased() else { return "службовий файл" }
        if parts.first == "data" { return "дані модуля" }
        if parts.first == ModuleRefs.folder { return "референси" }
        if parts == ["settings.json"] { return "налаштування" }
        if parts.contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" }) { return "службовий файл" }
        // Інструкції агенту (CLAUDE.md у будь-якій папці) — не частина модуля (`ModuleAPI.isReserved` так само).
        if parts.contains(where: { $0.lowercased() == "claude.md" }) { return "службовий файл" }
        let ext = (name as NSString).pathExtension
        if ["pem", "key", "p12", "pfx", "keychain", "token"].contains(ext) || name.hasPrefix("id_rsa") || name.hasPrefix("id_ed25519")
            || ["secrets", "secret", "credentials"].contains((name as NSString).deletingPathExtension) {
            return "схоже на секрет"
        }
        return nil
    }

    static let textExtensions: Set<String> = ["html", "htm", "js", "mjs", "css", "json", "md", "txt", "yml", "yaml", "py", "sh", "csv", "svg", "xml"]
    /// Що модуль Lebase може містити; решту аппка не запускає, але показує «глянь, що в них».
    static let moduleExtensions: Set<String> = ["html", "htm", "js", "mjs", "css", "json", "md", "txt", "csv", "svg", "png", "jpg", "jpeg", "gif", "webp", "woff", "woff2"]

    static let secretRE = try! NSRegularExpression(pattern:
        #"(sk-(?:ant-)?[A-Za-z0-9_\-]{20,}|gh[pousr]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}|xox[abprs]-[A-Za-z0-9\-]{10,}|AKIA[0-9A-Z]{16}|ATATT[A-Za-z0-9_\-=]{20,}|AIza[0-9A-Za-z_\-]{35}|-----BEGIN [A-Z ]*PRIVATE KEY-----)"#)

    /// Схоже на токен чи ключ у тексті (регулярки відомих форматів) — скільки збігів.
    public static func secretHits(_ text: String) -> Int {
        secretRE.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
    }

    static func isText(_ rel: String) -> Bool { textExtensions.contains((rel as NSString).pathExtension.lowercased()) }

    /// Файли папки (відносні шляхи, відсортовані). Посилання — помилка, `.git/` і `__MACOSX/` пропускаються, межі розміру.
    public static func files(in folder: URL) throws -> [String] {
        let fm = FileManager.default
        var out: [String] = [], total = 0
        func walk(_ rel: String) throws {
            let dir = rel.isEmpty ? folder : folder.appendingPathComponent(rel)
            for name in try fm.contentsOfDirectory(atPath: dir.path).sorted() {
                let r = rel.isEmpty ? name : rel + "/" + name
                let attrs = try fm.attributesOfItem(atPath: dir.appendingPathComponent(name).path)   // lstat: посилання не розкриває
                switch attrs[.type] as? FileAttributeType {
                case .typeSymbolicLink?: throw PackError.symlink(r)
                case .typeDirectory?:
                    if name == ".git" || name == "__MACOSX" { continue }
                    try walk(r)
                case .typeRegular?:
                    total += (attrs[.size] as? Int) ?? 0
                    out.append(r)
                    if total > maxBytes { throw PackError.tooBig }
                    if out.count > maxFiles { throw PackError.tooMany }
                default: continue   // сокети, пристрої — не модуль
                }
            }
        }
        try walk("")
        return out
    }

    public struct ExportPlan: Equatable, Sendable {
        public var include: [String]
        public var skipped: [Skipped]
        /// README немає — згенерувати з маніфесту.
        public var needsReadme: Bool
        public struct Skipped: Equatable, Sendable { public var path: String; public var reason: String }
    }

    /// Що піде в `.lebasemodule`: без даних, налаштувань, службового і того, що схоже на секрет (за назвою чи вмістом).
    public static func exportPlan(folder: URL) throws -> ExportPlan {
        var include: [String] = [], skipped: [ExportPlan.Skipped] = []
        for rel in try files(in: folder) {
            if let why = excluded(rel) { skipped.append(.init(path: rel, reason: why)); continue }
            if isText(rel), let t = try? String(contentsOf: folder.appendingPathComponent(rel), encoding: .utf8), secretHits(t) > 0 {
                skipped.append(.init(path: rel, reason: "схоже на токен у тексті")); continue
            }
            include.append(rel)
        }
        let readme = include.contains { $0.lowercased() == "readme.md" }
        return ExportPlan(include: include, skipped: skipped, needsReadme: !readme)
    }

    /// Де модуль може з'явитись — людською мовою.
    public static func places(_ m: ModuleManifest) -> [String] {
        var out: [String] = []
        if m.placement.tab == true { out.append("вкладка") }
        if m.placement.today == true { out.append("блок на «Сьогодні»") }
        if m.placement.commands == true || !(m.commands ?? []).isEmpty { out.append("⌘K") }
        return out
    }

    public static func syncLabel(_ every: String?) -> String {
        switch every {
        case "15m": return "кожні 15 хв"
        case "1h": return "щогодини"
        case "3h": return "кожні 3 год"
        case "6h": return "кожні 6 год"
        case "1d": return "раз на день"   // MOD-06c / MOD-11c (19.11): інтервал словами, як у маніфесті
        case nil, "manual": return "вручну"
        case let e?: return e
        }
    }

    /// README з маніфесту — коли автор свого не написав.
    public static func readme(_ m: ModuleManifest) -> String {
        var lines = ["# \(m.name)", ""]
        if let d = m.description, !d.isEmpty { lines += [d, ""] }
        lines.append("Модуль Lebase: версія \(m.version), API модулів \(m.apiVersion). Встановити — Lebase → Налаштування → Лабораторія → Свої модулі → «Імпортувати…».")
        lines.append("")
        lines.append("- Читає: " + (m.reads.isEmpty ? "нічого" : m.reads.map { "`\($0)`" }.joined(separator: ", ")))
        lines.append("- Пише: " + (m.writes.isEmpty ? "нічого" : m.writes.map { "`\($0)`" }.joined(separator: ", ")))
        lines.append("- Мережа: " + m.net.label)
        let p = places(m)
        if !p.isEmpty { lines.append("- Де: " + p.joined(separator: " · ")) }
        if let s = m.sync { lines.append("- Синк: \(syncLabel(s.every))" + (s.source.map { " · \($0)" } ?? "")) }
        if let st = m.settings, !st.isEmpty {
            lines.append("- Налаштування: " + st.map { s in s.title + (s.default.map { " (типово \(Self.describe($0)))" } ?? "") }.joined(separator: ", "))
        }
        lines.append("")
        lines.append("Дані модуля і налаштування автора в пакет не входять.")
        return lines.joined(separator: "\n") + "\n"
    }

    static func describe(_ v: SettingValue) -> String {
        switch v {
        case .bool(let b): return b ? "так" : "ні"
        case .number(let d): return d.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(d)) : String(d)
        case .string(let s): return s.isEmpty ? "порожньо" : "«\(s)»"
        case .list(let l): return l.isEmpty ? "нічого" : l.map { "«\($0)»" }.joined(separator: ", ")
        case .dict: return v.timeValue.map { "\($0.time) · \($0.days == "daily" ? "щодня" : "Пн–Пт")" } ?? "—"
        }
    }

    /// Зібрати `.lebasemodule`: тимчасова копія лише з `include` (+ README) → `ditto -c -k` без resource fork і xattr.
    @discardableResult
    public static func export(folder: URL, manifest: ModuleManifest, to out: URL) throws -> ExportPlan {
        let plan = try exportPlan(folder: folder)
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("lebase-export-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: work) }
        let stage = work.appendingPathComponent(manifest.id)
        for rel in plan.include {
            let dst = stage.appendingPathComponent(rel)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: folder.appendingPathComponent(rel), to: dst)
        }
        if plan.needsReadme { try readme(manifest).write(to: stage.appendingPathComponent("README.md"), atomically: true, encoding: .utf8) }
        try? fm.removeItem(at: out)
        let r = try Shell.run(["ditto", "-c", "-k", "--norsrc", "--noextattr", "--noqtn", "--noacl", "--keepParent", stage.path, out.path])
        guard r.ok else { throw PackError.failed("ditto: \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))") }
        return plan
    }

    // MARK: Zip: зміст без розпакування

    public struct ZipEntry: Equatable, Sendable {
        public var name: String
        public var size: UInt64
        public var isDirectory: Bool
        public var isSymlink: Bool
    }

    /// Центральний каталог zip (без розпакування): імена, розміри, чи посилання. Zip64 — відмова.
    public static func zipEntries(_ data: Data) throws -> [ZipEntry] {
        let b = [UInt8](data)
        func u16(_ o: Int) -> Int { Int(b[o]) | Int(b[o + 1]) << 8 }
        func u32(_ o: Int) -> UInt32 { UInt32(b[o]) | UInt32(b[o + 1]) << 8 | UInt32(b[o + 2]) << 16 | UInt32(b[o + 3]) << 24 }
        guard b.count >= 22 else { throw PackError.notZip }
        var eocd = -1
        var i = b.count - 22
        let floor = max(0, b.count - 22 - 65_535)
        while i >= floor {
            if b[i] == 0x50, b[i + 1] == 0x4b, b[i + 2] == 0x05, b[i + 3] == 0x06 { eocd = i; break }
            i -= 1
        }
        guard eocd >= 0 else { throw PackError.notZip }
        let count = u16(eocd + 10), cdOffset = u32(eocd + 16)
        if count == 0xFFFF || cdOffset == 0xFFFF_FFFF { throw PackError.zip64 }
        var o = Int(cdOffset), out: [ZipEntry] = []
        for _ in 0..<count {
            guard o + 46 <= b.count, u32(o) == 0x0201_4b50 else { throw PackError.notZip }
            let host = Int(b[o + 5])
            let size = u32(o + 24)
            if size == 0xFFFF_FFFF { throw PackError.zip64 }
            let nameLen = u16(o + 28), extraLen = u16(o + 30), commentLen = u16(o + 32)
            let ext = u32(o + 38)
            guard o + 46 + nameLen <= b.count else { throw PackError.notZip }
            let name = String(decoding: b[(o + 46)..<(o + 46 + nameLen)], as: UTF8.self)
            let mode = host == 3 ? (ext >> 16) & 0o170000 : 0
            out.append(ZipEntry(name: name, size: UInt64(size), isDirectory: name.hasSuffix("/"), isSymlink: mode == 0o120000))
            o += 46 + nameLen + extraLen + commentLen
        }
        return out
    }

    /// Шлях з архіву безпечний: відносний, без «..», «\», NUL і порожніх сегментів (zip-slip).
    public static func safePath(_ name: String) -> Bool {
        guard !name.isEmpty, !name.hasPrefix("/"), !name.hasPrefix("~"), !name.contains("\\"), !name.contains("\0") else { return false }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false)
        let body = name.hasSuffix("/") ? parts.dropLast() : parts[...]
        return !body.contains { $0.isEmpty || $0 == ".." || $0 == "." }
    }

    /// Перевірка змісту архіву до розпакування.
    public static func validate(_ entries: [ZipEntry]) throws {
        var total: UInt64 = 0
        for e in entries {
            guard safePath(e.name) else { throw PackError.unsafePath(e.name) }
            if e.isSymlink { throw PackError.symlink(e.name) }
            total += e.size
        }
        if total > UInt64(maxBytes) { throw PackError.tooBig }
        if entries.filter({ !$0.isDirectory }).count > maxFiles { throw PackError.tooMany }
    }

    // MARK: Розпакувати в тимчасову папку

    /// Пакет, розпакований поза базою, — ще не встановлений.
    public struct Staged: Equatable, Sendable {
        /// Папка модуля (з manifest.json) у тимчасовій.
        public var root: URL
        /// Тимчасова папка — прибрати після рішення (`discard`).
        public var work: URL
        public var manifest: ModuleManifest
        public var author: String?
        public var files: [String]
        /// Звідки — для заголовка: «спринт.lebasemodule», «github.com/…», «папка sprint».
        public var source: String
    }

    static func tempWork() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("lebase-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// Файл `.lebasemodule` / zip: зміст перевіряється до розпакування, після — ще раз обхід без посилань.
    public static func stage(archive: URL) throws -> Staged {
        let size = (try? FileManager.default.attributesOfItem(atPath: archive.path)[.size] as? Int) ?? 0
        if size > maxBytes { throw PackError.tooBig }
        let entries = try zipEntries(try Data(contentsOf: archive))
        try validate(entries)
        let work = try tempWork()
        do {
            let dst = work.appendingPathComponent("x")
            let r = try Shell.run(["ditto", "-x", "-k", "--norsrc", "--noextattr", "--noqtn", archive.path, dst.path])
            guard r.ok else { throw PackError.failed("Не розпакувався: \(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines))") }
            return try locate(dst, work: work, source: archive.lastPathComponent)
        } catch { try? FileManager.default.removeItem(at: work); throw error }
    }

    /// Готовий модуль на диску: копія в тимчасову (щоб встановлювалось саме те, що перевірили).
    public static func stage(folder: URL) throws -> Staged {
        let list = try files(in: folder)
        let work = try tempWork()
        do {
            let dst = work.appendingPathComponent("x")
            for rel in list {
                let u = dst.appendingPathComponent(rel)
                try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: folder.appendingPathComponent(rel), to: u)
            }
            try FileManager.default.createDirectory(at: dst, withIntermediateDirectories: true)
            return try locate(dst, work: work, source: "папка \(folder.lastPathComponent)")
        } catch { try? FileManager.default.removeItem(at: work); throw error }
    }

    /// Посилання на git, яке можна клонувати: https / ssh / git@, без опцій і `ext::`.
    public static func gitURLAllowed(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.hasPrefix("https://") || t.hasPrefix("ssh://") || t.hasPrefix("git@") else { return false }
        return t.range(of: #"^[A-Za-z0-9._@:/~+%=-]+$"#, options: .regularExpression) != nil && !t.contains("::")
    }

    /// Репо з manifest.json: `git clone --depth 1` у тимчасову папку поза базою; `.git` прибирається до перевірки.
    public static func stage(git url: String) throws -> Staged {
        let u = url.trimmingCharacters(in: .whitespaces)
        guard gitURLAllowed(u) else { throw PackError.badURL }
        let work = try tempWork()
        do {
            let dst = work.appendingPathComponent("x")
            let r = try Shell.run(["git", "-c", "protocol.ext.allow=never", "-c", "protocol.file.allow=never",
                                   "clone", "--depth", "1", "--no-tags", "--", u, dst.path],
                                  env: ["GIT_TERMINAL_PROMPT": "0", "GIT_LFS_SKIP_SMUDGE": "1"])
            guard r.ok else { throw PackError.repoNotFound(r.stderr.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last.map(String.init) ?? "") }
            try? FileManager.default.removeItem(at: dst.appendingPathComponent(".git"))
            let short = u.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: ".git", with: "")
            return try locate(dst, work: work, source: short)
        } catch { try? FileManager.default.removeItem(at: work); throw error }
    }

    static let idRE = #"^[a-z0-9][a-z0-9-]{0,63}$"#

    /// id модуля, придатний як імʼя папки: латиниця, цифри, «-», без «/» і «..». Перевіряти все, що приходить ззовні
    /// (`lebase://module/sync?id=…`, `debug/check`), перш ніж складати з нього шлях.
    public static func isValidID(_ id: String) -> Bool { id.range(of: idRE, options: .regularExpression) != nil }

    /// Папка модуля в розпакованому: manifest.json у корені або в єдиній підпапці.
    static func locate(_ dir: URL, work: URL, source: String) throws -> Staged {
        let fm = FileManager.default
        var root = dir
        if !fm.fileExists(atPath: dir.appendingPathComponent("manifest.json").path) {
            let subs = ((try? fm.contentsOfDirectory(atPath: dir.path)) ?? [])
                .filter { !$0.hasPrefix(".") && $0 != "__MACOSX" }
                .filter { fm.fileExists(atPath: dir.appendingPathComponent($0).appendingPathComponent("manifest.json").path) }
            if subs.count > 1 { throw PackError.manyManifests }
            guard let s = subs.first else { throw PackError.noManifest }
            root = dir.appendingPathComponent(s)
        }
        let list = try files(in: root)
        let data = try Data(contentsOf: root.appendingPathComponent("manifest.json"))
        let m: ModuleManifest
        do { m = try JSONDecoder().decode(ModuleManifest.self, from: data) }
        catch { throw PackError.badManifest(Self.decodingMessage(error)) }
        guard m.id.range(of: idRE, options: .regularExpression) != nil else { throw PackError.badId(m.id) }
        guard m.apiVersion <= ModuleAPI.version else { throw PackError.newerAPI(m.apiVersion) }
        return Staged(root: root, work: work, manifest: m, author: author(manifestData: data), files: list, source: source)
    }

    static func decodingMessage(_ e: Error) -> String {
        if case DecodingError.keyNotFound(let k, _) = e { return "немає поля «\(k.stringValue)»" }
        if case DecodingError.typeMismatch(_, let c) = e { return "не той тип у «\(c.codingPath.map(\.stringValue).joined(separator: "."))»" }
        return "не JSON"
    }

    /// Автор з маніфесту (`"author": "Марта"` або `{"name": "Марта"}`) — у `ModuleManifest` поля немає, читаємо окремо.
    public static func author(manifestData: Data) -> String? {
        guard let d = try? JSONSerialization.jsonObject(with: manifestData) as? [String: Any] else { return nil }
        if let s = d["author"] as? String, !s.isEmpty { return s }
        if let o = d["author"] as? [String: Any], let s = o["name"] as? String, !s.isEmpty { return s }
        return nil
    }

    public static func discard(_ s: Staged) { try? FileManager.default.removeItem(at: s.work) }

    /// MOD-11b: перша зміна імпортованого модуля через агента — він уже свій: `origin: import` прибирається
    /// (бейдж «імпорт» → «модуль · vN»). Повертає, чи щось змінилось.
    @discardableResult
    public static func clearImportOrigin(folder: URL) throws -> Bool {
        let mu = folder.appendingPathComponent("manifest.json")
        guard var d = try JSONSerialization.jsonObject(with: Data(contentsOf: mu)) as? [String: Any],
              (d["origin"] as? String) == "import" else { return false }
        d.removeValue(forKey: "origin")
        try JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: mu, options: .atomic)
        return true
    }

    // MARK: Встановити

    /// Скопіювати перевірене в `.lebase/modules/<id>/` (крім даних, налаштувань і службового автора).
    /// Заміна наявного — свої `settings.json` і `data/` лишаються. У маніфест пишуться `origin: import` і вибрана сфера.
    /// Повертає шлях папки модуля відносно бази (для коміту).
    @discardableResult
    public static func install(_ s: Staged, lebase: URL, sphere: String?) throws -> String {
        let fm = FileManager.default
        let id = s.manifest.id
        guard id.range(of: idRE, options: .regularExpression) != nil else { throw PackError.badId(id) }
        let dir = ModuleAPI.dir(lebase)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(id)
        let tmp = dir.appendingPathComponent(".\(id).import-\(UUID().uuidString.prefix(8))")
        defer { try? fm.removeItem(at: tmp) }
        for rel in try files(in: s.root) where excluded(rel) == nil {
            let u = tmp.appendingPathComponent(rel)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: s.root.appendingPathComponent(rel), to: u)
            quarantine(u)
        }
        try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
        // «origin: import» — у списку модулів бейдж «імпорт», а не «агент»; сфера — своя, не автора.
        let mu = tmp.appendingPathComponent("manifest.json")
        if var d = try JSONSerialization.jsonObject(with: Data(contentsOf: mu)) as? [String: Any] {
            d["origin"] = "import"
            if let sphere { d["sphere"] = sphere }
            try JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: mu, options: .atomic)
        }
        if fm.fileExists(atPath: dest.path) {
            for keep in ["settings.json", "data", ModuleRefs.folder] where fm.fileExists(atPath: dest.appendingPathComponent(keep).path) {
                try fm.moveItem(at: dest.appendingPathComponent(keep), to: tmp.appendingPathComponent(keep))
            }
            try fm.removeItem(at: dest)
        }
        try fm.moveItem(at: tmp, to: dest)
        return ".lebase/modules/\(id)"
    }
}

extension ModulePackage {
    /// Чужий файл у базі не запускається подвійним кліком без Gatekeeper: біт виконання знято, карантин —
    /// як у завантаженого. Читанню (панель, `sync.js`, `python3 скрипт.py` агентом) карантин не заважає.
    static func quarantine(_ u: URL) {
        let fm = FileManager.default
        if let p = (try? fm.attributesOfItem(atPath: u.path))?[.posixPermissions] as? Int, p & 0o111 != 0 {
            try? fm.setAttributes([.posixPermissions: p & ~0o111], ofItemAtPath: u.path)
        }
        let v = String(format: "0081;%08x;Lebase;", Int(Date().timeIntervalSince1970))
        _ = v.withCString { c in setxattr(u.path, quarantineKey, c, strlen(c), 0, 0) }
    }
    static let quarantineKey = "com.apple.quarantine"
}

/// Картка перед встановленням (`MOD-11`): що просить модуль і що перевірила аппка — за кодом, без агента; рендер — окремим рядком (`renderLine`).
public struct ModuleImportReview: Equatable, Sendable {
    public enum Level: Equatable, Sendable { case ok, warn, block }
    public struct Line: Equatable, Sendable {
        public var level: Level
        public var text: String
        public init(_ level: Level, _ text: String) { self.level = level; self.text = text }
    }
    /// «ЩО ПРОСИТЬ»: читає / пише / мережа / синк / де.
    public struct Ask: Equatable, Sendable {
        public var kind: String
        public var title: String
        public var value: String
        public var note: String?
        /// MOD-11c: кроки синку під значенням («скрипт забирає з …», «завдання агенту:»); у змішаному режимі нумеруються.
        public var steps: [String] = []
        /// Завдання агенту дослівно (його написав автор модуля) — моноширинним блоком під кроками; nil — агент не ходить.
        public var task: String? = nil
    }

    public var asks: [Ask]
    public var checks: [Line]
    /// Версія наявного модуля з тим самим id (заміна), інакше nil.
    public var replaces: Int?
    /// Нові права проти наявного — без явної згоди модуль не вмикається.
    public var newRights: [String]
    /// Права, що лишились як були (рядки «= …» у блоці заміни).
    public var keptRights: [String] = []
    /// MOD-11f: «+ Локальна модель · на цьому Mac, без мережі» — звичайним кольором і без галочки згоди.
    public var addedModel: String? = nil
    /// Заміна з ширшою мережею скине ключі модуля (`ModuleScriptGate.resetsSecrets`): нові домени; nil — ключі лишаться.
    public var secretsReset: [String]? = nil
    public var canInstall: Bool { !checks.contains { $0.level == .block } }

    /// MOD-11 (21.11): рендер сторінки модуля перед встановленням (той самий `ModuleSnapshot`, що при створенні).
    /// `shots` — скільки знімків вийшло з `planned`; nil — ще рендериться. Жовте, не червоне: рендер міг не встигнути.
    public static let renderPending = "Відкриваю сторінку модуля — чи вона працює…"
    public static func renderLine(shots: Int?, planned: Int) -> Line {
        guard let shots else { return Line(.ok, renderPending) }
        if planned == 0 { return Line(.ok, "Сторінок немає — модуль працює без панелі") }
        return shots == 0 ? Line(.warn, "Сторінка модуля не відкрилась у перевірці — після встановлення може бути порожньою")
                          : Line(.ok, "Сторінка відкривається (\(shots) \(shots == 1 ? "знімок" : shots < 5 ? "знімки" : "знімків"))")
    }

    public static func make(_ s: ModulePackage.Staged, lebase: URL, existing: ModuleManifest?) -> ModuleImportReview {
        make(manifest: s.manifest, folder: s.root, files: s.files, lebase: lebase, existing: existing)
    }

    public static func make(manifest m: ModuleManifest, folder: URL, files: [String], lebase: URL, existing: ModuleManifest?) -> ModuleImportReview {
        let fm = FileManager.default
        func missing(_ patterns: [String]) -> Bool {
            patterns.contains { p in
                let prefix = String(p.prefix { $0 != "*" && $0 != "?" }).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                return !prefix.isEmpty && !fm.fileExists(atPath: lebase.appendingPathComponent(prefix).path)
            }
        }
        var asks: [Ask] = []
        asks.append(Ask(kind: "reads", title: "Читає", value: m.reads.isEmpty ? "нічого" : m.reads.joined(separator: ", "),
                        note: missing(m.reads) ? "такої папки в базі ще немає" : nil))
        asks.append(Ask(kind: "writes", title: "Пише", value: m.writes.isEmpty ? "нічого" : m.writes.joined(separator: ", "),
                        note: missing(m.writes) ? "з'явиться з першим записом" : nil))
        // v1.1: база через аппку і стан агента — окремим рядком прав.
        let via = ModuleBaseAPI.describe(m)
        if !via.isEmpty {
            asks.append(Ask(kind: "base", title: "Через аппку", value: via.joined(separator: "; "), note: "приватне — ніколи"))
        }
        let net = m.net
        asks.append(Ask(kind: "network", title: "Мережа", value: net.label,
                        note: net == .any ? "без обмежень — панель зможе ходити куди завгодно" : net.isOn ? "лише https до цих адрес" : nil))
        // MOD-23: вхід через браузер — після «Мережа»: окреме вікно Lebase, береться лише cookie сесії.
        if let l = m.login {
            asks.append(Ask(kind: "login", title: "Вхід", value: "через браузер у \(l.domain)",
                            note: l.oauth != nil ? "системний браузер (OAuth) і повернення в Lebase; токен — у Keychain модуля, пароль Lebase не бачить"
                                                 : "окреме вікно Lebase; береться лише \(l.cookie), пароль не зберігається"))
        }
        // MOD-11f: після «Мережа», до «Синк» — звичайним кольором, без згоди: нового доступу до даних модель не дає.
        if ModuleAI.wants(m) { asks.append(Ask(kind: "ai", title: "Модель", value: "локальна · \(ModuleAI.rightDetail)", note: ModuleAI.rightNote)) }
        if let sync = m.sync {
            // Завдання агенту дослівно (MOD-11c): його написав автор модуля, а агент виконає з правами людини, щойно синк увімкнуть.
            let task = ModuleScriptGate.agentTask(m)
            let mixed = m.isScriptSync && task != nil
            let by = mixed ? "скрипт, потім агент"
                : m.isScriptSync ? "скрипт" + (m.net.isOn ? " · мережа лише до: \(m.net.label)" : "") : "агент"
            var steps: [String] = []
            if mixed { steps.append(m.net.isOn ? "скрипт забирає з \(m.net.label)" : "скрипт забирає дані") }
            if task != nil { steps.append("завдання агенту:") }
            asks.append(Ask(kind: "sync", title: "Синк", value: ModulePackage.syncLabel(sync.every) + " · " + by, note: sync.source,
                            steps: steps, task: task))
        }
        let places = ModulePackage.places(m)
        asks.append(Ask(kind: "places", title: "Де", value: places.isEmpty ? "ніде — лише дані" : places.joined(separator: " · "), note: nil))

        var checks: [Line] = []
        let problems = m.problems(folder: m.id)
        if problems.isEmpty { checks.append(Line(.ok, "маніфест валідний, API \(m.apiVersion) сумісне з цією Lebase (API \(ModuleAPI.version))")) }
        else { checks += problems.map { Line(.block, $0) } }

        // Мережа: лише те, що в маніфесті; адреси в коді — запити не пройдуть.
        var hosts: Set<String> = [], secrets: [String] = []
        let hostRE = try! NSRegularExpression(pattern: #"https?://([A-Za-z0-9.-]+\.[A-Za-z]{2,})"#)
        for rel in files where ModulePackage.isText(rel) {
            guard let t = try? String(contentsOf: folder.appendingPathComponent(rel), encoding: .utf8) else { continue }
            if ModulePackage.secretHits(t) > 0 { secrets.append(rel) }
            guard ["html", "htm", "js", "mjs", "css"].contains((rel as NSString).pathExtension.lowercased()) else { continue }
            for h in hostRE.matches(in: t, range: NSRange(t.startIndex..., in: t)) {
                if let r = Range(h.range(at: 1), in: t) { hosts.insert(String(t[r]).lowercased()) }
            }
        }
        hosts = hosts.filter { !$0.hasSuffix("w3.org") }
        if net == .any { checks.append(Line(.warn, "просить мережу без обмежень — краще перелік доменів у network")) }
        else if net.isOn { checks.append(Line(.ok, "мережа лише до: \(net.hosts.joined(separator: ", "))")) }
        let outside = net == .any ? [] : hosts.filter { h in !(URL(string: "https://\(h)/").map(net.allows) ?? false) }
        if !outside.isEmpty { checks.append(Line(.warn, "у коді є адреси (\(outside.sorted().prefix(3).joined(separator: ", "))) — запити не пройдуть, \(net.isOn ? "їх немає в network" : "мережа закрита")")) }
        else if !net.isOn { checks.append(Line(.ok, "мережі не просить, адрес у коді немає")) }

        // Стиль і файли панелей — ті самі правила, що для модуля від агента (без рендеру).
        let style = ModuleLint.check(folder: folder, manifest: m).filter { !problems.contains($0) }
        if style.isEmpty { checks.append(Line(.ok, "панель у стилі аппки")) }
        else {
            checks += style.prefix(3).map { Line(.warn, $0) }
            if style.count > 3 { checks.append(Line(.warn, "і ще \(style.count - 3) зауважень до стилю")) }
        }

        let authorStuff = files.filter { $0.hasPrefix("data/") || $0 == "settings.json" || $0.hasPrefix(ModuleRefs.folder + "/") }
        if authorStuff.isEmpty { checks.append(Line(.ok, "даних і налаштувань автора немає")) }
        else { checks.append(Line(.warn, "є дані чи налаштування автора — не встановлю їх")) }

        let secretNames = files.filter { ModulePackage.excluded($0) == "схоже на секрет" }
        if !secrets.isEmpty || !secretNames.isEmpty {
            checks.append(Line(.warn, "схоже на чужий токен чи ключ: \((secretNames + secrets).prefix(3).joined(separator: ", ")) — глянь код"))
        }
        let odd = files.filter { ModulePackage.excluded($0) == nil && !ModulePackage.moduleExtensions.contains(($0 as NSString).pathExtension.lowercased()) }
        if !odd.isEmpty { checks.append(Line(.warn, "файли, які аппка не запускає: \(odd.prefix(3).joined(separator: ", ")) — глянь, що в них")) }
        checks += ModuleScriptGate.importLines(m).map { Line(.warn, $0) }
        checks += rightsWarnings(m).map { Line(.warn, $0) }

        let rights = existing.map { ModuleProposal.rightsChanges(from: $0, to: m) } ?? []
        return ModuleImportReview(asks: asks, checks: checks, replaces: existing?.version, newRights: rights,
                                  keptRights: existing.map { keptRights(from: $0, to: m) } ?? [],
                                  addedModel: existing.flatMap { ModuleAI.added(from: $0, to: m) },
                                  secretsReset: existing.flatMap { ModuleScriptGate.resetsSecrets(new: m, old: $0) ? ModuleScriptGate.newDomains(new: m, old: $0) : nil })
    }

    /// MOD-11c «ПЕРЕВІРКА»: жовтий рядок до «Встановити», коли заміна скине ключі.
    public var secretsResetLine: String? {
        secretsReset.map { "Нова версія ходить на інші домени: + \($0.joined(separator: ", ")). Ключі модуля скину — введеш знову після встановлення." }
    }

    /// Спільні папки бази: модуль, що пише в них зірочкою, правитиме чуже (усі сфери, усі міти).
    static let sharedRoots: Set<String> = ["projects", "meetings", "inbox", "knowledge", "me", "attachments"]

    /// Права, на які варто глянути перед імпортом: запис ширше своєї папки, у дані іншого модуля,
    /// у службове (аппка однаково не дасть) і читання всієї бази разом з мережею.
    public static func rightsWarnings(_ m: ModuleManifest) -> [String] {
        var out: [String] = []
        func segs(_ p: String) -> [String] { (ModuleAPI.normalized(p) ?? p).split(separator: "/").map(String.init) }
        func otherModule(_ p: String) -> String? {
            let s = segs(p).map { $0.lowercased() }
            guard s.count >= 3, s[0] == ".lebase", s[1] == "modules", s[2] != m.id else { return nil }
            return s[2]
        }
        func broad(_ p: String) -> Bool {
            let s = segs(p)
            guard let first = s.first else { return false }
            if first.contains("*") || first.contains("?") { return true }
            if ["tasks.md", "index.md"].contains(first.lowercased()) && s.count == 1 { return true }
            return sharedRoots.contains(first.lowercased()) && s.count >= 2 && (s[1].contains("*") || s[1].contains("?"))
        }
        for w in m.writes {
            if let other = otherModule(w) { out.append("пише в дані іншого модуля «\(other)»: \(w)") }
            else if ModuleAPI.isReserved(segs(w).joined(separator: "/")) { out.append("просить запис у службове (\(w)) — аппка його не дасть, модуль може не працювати") }
            else if broad(w) { out.append("пише ширше за свою папку: \(w)") }
        }
        for r in m.reads {
            if let other = otherModule(r) { out.append("читає дані іншого модуля «\(other)»: \(r)") }
        }
        if m.net.isOn, ModuleBaseAPI.allows(m, "search") || ModuleBaseAPI.allows(m, "tasks:read") || ModuleBaseAPI.allows(m, "meetings:read") || ModuleBaseAPI.allows(m, "people:read") {
            out.append("читає базу через аппку і має мережу — зможе передати прочитане назовні")
        }
        if m.net.isOn, m.reads.contains(where: broad) {
            out.append("читає \(m.reads.filter(broad).prefix(2).joined(separator: ", ")) і має мережу — зможе передати це назовні")
        }
        return out
    }

    /// MOD-11b: «= Читає і пише лише english/ (як було)» — права, що при заміні не змінились.
    public static func keptRights(from old: ModuleManifest, to new: ModuleManifest) -> [String] {
        func dirs(_ p: [String]) -> String {
            p.sorted().map { $0.replacingOccurrences(of: "/**", with: "/").replacingOccurrences(of: "**", with: "уся база") }.joined(separator: ", ")
        }
        var out: [String] = []
        let sameR = Set(new.reads) == Set(old.reads), sameW = Set(new.writes) == Set(old.writes)
        if sameR && sameW && Set(new.reads) == Set(new.writes) && !new.reads.isEmpty { out.append("Читає і пише лише \(dirs(new.reads)) (як було)") }
        else {
            if sameR && !new.reads.isEmpty { out.append("Читає \(dirs(new.reads)) (як було)") }
            if sameW && !new.writes.isEmpty { out.append("Пише \(dirs(new.writes)) (як було)") }
        }
        if let l = new.login, old.login != nil, !ModuleLogin.changed(from: old, to: new) { out.append("Вхід через браузер у \(l.domain) (як було)") }
        if !new.net.isOn && !old.net.isOn { out.append("Мережі не просить (як було)") }
        else if new.net == old.net {
            out.append("Мережа: \(new.net.label) (як було)")
        }
        return out
    }
}
