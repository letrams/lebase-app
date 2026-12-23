import Foundation

/// Де лежить історія змін (git) бази (ST-01d, 20.11). В iCloud Drive історія не переїжджає: iCloud синкає `.git`
/// по файлах і ламає його між двома Mac. Тому для бази в iCloud git-каталог лежить на цьому Mac —
/// `~/Library/Application Support/Lebase/history/<назва>.git`, а в папці бази — файл `.git` з `gitdir: <шлях>`
/// (стандартний механізм git, як `--separate-git-dir`). На іншому Mac вказівник веде в нікуди — там заводиться своя
/// історія (`ensureLocal`): «у кожного Mac своя історія».
public enum BaseHistory {
    public static func root(home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent("Library/Application Support/Lebase/history")
    }

    /// Каталог історії для бази: за назвою папки (латиницею), однаковий на всіх Mac з тим самим іменем користувача.
    public static func dir(for base: URL, home: String = NSHomeDirectory()) -> URL {
        let name = Slug.make(base.lastPathComponent, maxLength: 40)
        return root(home: home).appendingPathComponent((name.isEmpty ? "lebase" : name) + ".git")
    }

    public enum Placement: Equatable, Sendable {
        /// `.git` — каталог у базі.
        case inside
        /// `.git` — файл-вказівник на каталог, що є.
        case external(URL)
        /// `.git` — вказівник, але каталогу немає (інший Mac, база прийшла з iCloud).
        case missing(URL)
        /// Не git-репозиторій.
        case none
    }

    public static func placement(_ base: URL) -> Placement {
        let g = base.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: g.path, isDirectory: &isDir) else { return .none }
        if isDir.boolValue { return .inside }
        guard let target = pointer(in: (try? String(contentsOf: g, encoding: .utf8)) ?? "", base: base) else { return .none }
        return FileManager.default.fileExists(atPath: target.path) ? .external(target) : .missing(target)
    }

    /// «gitdir: /шлях» або відносний шлях від бази.
    public static func pointer(in text: String, base: URL) -> URL? {
        guard let line = text.split(separator: "\n").first(where: { $0.hasPrefix("gitdir:") }) else { return nil }
        let p = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
        guard !p.isEmpty else { return nil }
        return p.hasPrefix("/") ? URL(fileURLWithPath: p) : base.appendingPathComponent(p).standardizedFileURL
    }

    public enum MoveError: Error, LocalizedError {
        case targetExists(String)
        public var errorDescription: String? {
            switch self { case .targetExists(let p): return "Історія вже є в \(p) — не перезаписую" }
        }
    }

    /// Винести `.git` з бази на цей Mac (перед переносом в iCloud). Уже винесено — нічого.
    @discardableResult
    public static func externalize(_ base: URL, home: String = NSHomeDirectory()) throws -> URL? {
        guard placement(base) == .inside else { return nil }
        let fm = FileManager.default
        var dest = dir(for: base, home: home)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = dest.deletingLastPathComponent().appendingPathComponent(dest.deletingPathExtension().lastPathComponent + "-\(n).git")
            n += 1
        }
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let g = base.appendingPathComponent(".git")
        try fm.moveItem(at: g, to: dest)
        try "gitdir: \(dest.path)\n".write(to: g, atomically: true, encoding: .utf8)
        return dest
    }

    /// Повернути історію в базу (після переносу з iCloud назад на Mac). Не винесена — нічого.
    public static func internalize(_ base: URL) throws {
        guard case .external(let src) = placement(base) else { return }
        let fm = FileManager.default
        let g = base.appendingPathComponent(".git")
        try fm.removeItem(at: g)
        do { try fm.moveItem(at: src, to: g) }
        catch {
            try? "gitdir: \(src.path)\n".write(to: g, atomically: true, encoding: .utf8)   // не вдалося — вказівник назад
            throw error
        }
    }

    /// Вказівник веде в нікуди (інший Mac) — завести тут свою історію: новий каталог, вказівник, перше збереження.
    /// `git` — шлях до git; повертає true, якщо історію заведено.
    @discardableResult
    public static func ensureLocal(_ base: URL, home: String = NSHomeDirectory(), git: String = "/usr/bin/git") -> Bool {
        guard case .missing = placement(base) else { return false }
        let fm = FileManager.default
        var dest = dir(for: base, home: home)
        var n = 2
        while fm.fileExists(atPath: dest.path) {
            dest = dest.deletingLastPathComponent().appendingPathComponent(dest.deletingPathExtension().lastPathComponent + "-\(n).git")
            n += 1
        }
        try? fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: base.appendingPathComponent(".git"))
        let ok = (try? Shell.run([git, "init", "-q", "--separate-git-dir=\(dest.path)"], cwd: base))?.ok ?? false
        guard ok else { return false }
        _ = try? Shell.run([git, "add", "-A"], cwd: base)
        _ = try? Shell.run([git, "commit", "-q", "-m", "історія змін на цьому Mac"], cwd: base)
        return true
    }
}


/// Копії Time Machine для «Лише цей Mac» (ST-01d): з виводу `tmutil destinationinfo` і `tmutil latestbackup`.
public enum TimeMachineStatus: Equatable, Sendable {
    case off
    case on(last: Date?)

    /// `latestbackup` — шлях виду «…/2026-11-20-101500.backup» (або порожньо / помилка); `destinations` — вивід destinationinfo.
    public static func parse(destinations: String, latestbackup: String) -> TimeMachineStatus {
        if destinations.contains("No destinations configured") || destinations.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .off }
        guard let r = latestbackup.range(of: #"\d{4}-\d{2}-\d{2}-\d{6}"#, options: .regularExpression) else { return .on(last: nil) }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd-HHmmss"
        return .on(last: f.date(from: String(latestbackup[r])))
    }

    /// «Time Machine · 2 год тому» / «Time Machine вимкнено — копії бази немає».
    public func label(now: Date = Date()) -> String {
        switch self {
        case .off: return "Time Machine вимкнено — копії бази немає"
        case .on(nil): return "Time Machine увімкнено"
        case .on(let d?):
            let h = Int(now.timeIntervalSince(d) / 3600)
            return "Time Machine · " + (h < 1 ? "щойно" : h < 24 ? "\(h) год тому" : "\(h / 24) дн. тому")
        }
    }
}


/// Стан iCloud для банера й чипа історії (ST-01d): що ще вивантажується, копії від конфлікту, чи живий iCloud.
public struct ICloudSync: Equatable, Sendable {
    public var uploading: Int = 0
    /// Копії, які iCloud створив, коли файл змінили на двох Mac одночасно: «tasks 2.md» поруч з «tasks.md».
    public var conflictCopies: [String] = []
    /// iCloud вимкнено (вийшли з акаунта / iCloud Drive off) або менше 100 МБ вільно.
    public var off = false
    public var freeBytes: Int64?
    public init(uploading: Int = 0, conflictCopies: [String] = [], off: Bool = false, freeBytes: Int64? = nil) {
        self.uploading = uploading; self.conflictCopies = conflictCopies; self.off = off; self.freeBytes = freeBytes
    }

    /// Підпис збереження змін, що прийшли не з Lebase (інший Mac через iCloud або редактор).
    public static let otherMacPrefix = "зміни з іншого mac"

    /// Файли аппки, які вона пише сама й зберігає своїм записом (або навмисно не зберігає — `.gitignore` з «Відкотити»):
    /// їх у «зміни з іншого Mac» не беремо, щоб не підписати неправдою.
    public static let ownFiles: Set<String> = [".gitignore", ".lebase/config.json", ".lebase/today.json"]

    public static func otherMacFiles(_ dirty: [String]) -> [String] { dirty.filter { !ownFiles.contains($0) } }

    public static func otherMacMessage(_ files: [String]) -> String {
        let shown = files.prefix(3).joined(separator: ", ")
        return "зміни з іншого Mac · " + shown + (files.count > 3 ? " і ще \(files.count - 3)" : "")
    }

    /// Шляхи (відносно бази), серед яких шукати копії «назва 2.md»: копія — коли поруч є оригінал без « N».
    public static func conflictCopies(in paths: [String]) -> [String] {
        let set = Set(paths)
        return paths.filter { p in
            guard let r = p.range(of: #" \d+(\.[A-Za-z0-9]+)$"#, options: .regularExpression) else { return false }
            let ext = String(p[r]).split(separator: ".").last.map { "." + $0 } ?? ""
            return set.contains(String(p[..<r.lowerBound]) + ext)
        }.sorted()
    }

    /// «41 ГБ» / «850 МБ».
    public static func size(_ b: Int64) -> String {
        b >= 1_000_000_000 ? "\(b / 1_000_000_000) ГБ" : "\(b / 1_000_000) МБ"
    }
}

/// Коли нагадувати про Time Machine (ST-01d): «Лише цей Mac», вимкнено або остання копія старша 7 днів; раз, «Пізніше» — 30 днів.
public enum TimeMachineReminder {
    public static func text(_ s: TimeMachineStatus, now: Date = Date()) -> String? {
        switch s {
        case .off: return "Резервної копії немає — Time Machine вимкнено. Якщо Mac зламається, базу не повернути."
        case .on(let d?) where now.timeIntervalSince(d) > 7 * 86400:
            return "Остання копія Time Machine — \(Int(now.timeIntervalSince(d) / 86400)) днів тому"
        default: return nil
        }
    }

    public static func due(laterUntil: Date?, now: Date = Date()) -> Bool { (laterUntil ?? .distantPast) <= now }
}
