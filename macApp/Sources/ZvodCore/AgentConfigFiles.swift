import Foundation

/// ST-41a: файл налаштувань Claude Code у базі (`AgentPrivacy.agentConfigFiles`), що є на диску, —
/// для рядка «У базі є налаштування Claude Code»: коли змінено і хто (з git).
public struct AgentConfigFile: Equatable, Sendable {
    public enum Author: String, Sendable { case agent = "агент", me = "ти" }

    /// Шлях від кореня бази, як у `agentConfigFiles` (`.claude/hooks` — без «/»).
    public var path: String
    public var isDirectory = false
    /// Для папки (`.claude/hooks/`) — скільки в ній файлів.
    public var fileCount = 0
    /// mtime файлу; для папки — найновіший файл у ній.
    public var modified: Date?
    /// Хто зробив останній коміт файлу; nil — не в git, ігнорується або змінено після коміту.
    public var author: Author?

    public init(path: String, isDirectory: Bool = false, fileCount: Int = 0, modified: Date? = nil, author: Author? = nil) {
        self.path = path; self.isDirectory = isDirectory; self.fileCount = fileCount; self.modified = modified; self.author = author
    }

    /// «.claude/hooks/» / «.mcp.json».
    public var label: String { isDirectory ? path + "/" : path }

    /// «змінено 17.11 · агент» / «змінено 12.11» / «2 файли · змінено 17.11 · агент» (папка хуків — 19.11: хук,
    /// доданий агентом, — найважливіший сигнал, тож автор видно й тут).
    public var note: String {
        var parts: [String] = isDirectory ? [AboutContext.plural(fileCount, "файл", "файли", "файлів")] : []
        if let m = modified { parts.append("змінено " + DateFormats.ddMM.string(from: m)) }
        if let a = author { parts.append(a.rawValue) }
        return parts.joined(separator: " · ")
    }

    /// Частина ключа «Пізніше»: змінився файл (mtime, кількість у папці) — попередження повертається.
    public var stamp: String {
        "\(path)@\(Int(modified?.timeIntervalSince1970 ?? 0))#\(fileCount)"
    }

    /// Хто комітив — з повідомлення коміту: коміти пише аппка (`GitCommit.origin`); Збір — теж агент
    /// (і за розкладом, і вручну: файли пише скіл), решта — людина.
    public static func author(subject: String) -> Author {
        if subject.trimmed.lowercased().hasPrefix("зводка") { return .agent }
        let c = GitCommit(sha: "", short: "", date: Date(), subject: subject, files: [])
        return c.origin == .agent ? .agent : .me
    }

    /// Папка (хуки): агент — якщо хоч один коміт його; інакше «ти», якщо історія є і папка чиста; брудна без агента — nil.
    public static func author(subjects: [String], dirty: Bool) -> Author? {
        let subs = subjects.map(\.trimmed).filter { !$0.isEmpty }
        if subs.contains(where: { author(subject: $0) == .agent }) { return .agent }
        return subs.isEmpty || dirty ? nil : .me
    }

    /// Ті з `paths`, що є на диску, з датою і автором; git — у cwd бази.
    public static func gather(root: URL, paths: [String] = AgentPrivacy.agentConfigFiles, git: Bool = true) -> [AgentConfigFile] {
        let fm = FileManager.default
        return paths.compactMap { rel in
            let u = root.appendingPathComponent(rel)
            var dir: ObjCBool = false
            guard fm.fileExists(atPath: u.path, isDirectory: &dir) else { return nil }
            var f = AgentConfigFile(path: rel, isDirectory: dir.boolValue)
            if dir.boolValue {
                let all = fm.enumerator(at: u, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                                        options: [.skipsHiddenFiles])?.allObjects as? [URL] ?? []
                let files = all.filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
                f.fileCount = files.count
                f.modified = files.compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
            } else {
                f.modified = try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            }
            if git {
                let dirty = (try? Shell.run(["git", "status", "--porcelain", "--", rel], cwd: root))?.stdout.trimmed ?? ""
                if f.isDirectory {
                    // Папка хуків: «агент», якщо агент хоч раз її комітив — доданий ним хук лишається і після твоїх комітів.
                    let subjects = (try? Shell.run(["git", "log", "--format=%s", "--", rel], cwd: root))?.stdout
                        .split(separator: "\n").map(String.init) ?? []
                    f.author = author(subjects: subjects, dirty: !dirty.isEmpty)
                } else {
                    let subject = (try? Shell.run(["git", "log", "-1", "--format=%s", "--", rel], cwd: root))?.stdout.trimmed ?? ""
                    if dirty.isEmpty, !subject.isEmpty { f.author = author(subject: subject) }
                }
            }
            return f
        }
    }
}
