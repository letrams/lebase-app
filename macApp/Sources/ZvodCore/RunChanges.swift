import Foundation

/// Що змінив запуск агента в репо: різниця між `git status --porcelain` до і після.
/// Файли, які були брудні ще до запуску, не чіпаємо ні в коміті, ні у «Відкинути».
public struct RunChanges: Equatable, Sendable {
    public var modified: [String]     // були чисті, стали змінені (або видалені)
    public var added: [String]        // нові untracked
    public var diffStat: String

    public init(modified: [String], added: [String], diffStat: String) { self.modified = modified; self.added = added; self.diffStat = diffStat }
    public static let empty = RunChanges(modified: [], added: [], diffStat: "")

    public var isEmpty: Bool { modified.isEmpty && added.isEmpty }
    public var files: [String] { (modified + added).sorted() }
    public var summary: String {
        var parts: [String] = []
        if !modified.isEmpty { parts.append("змінено \(modified.count)") }
        if !added.isEmpty { parts.append("нових \(added.count)") }
        return parts.joined(separator: ", ")
    }

    /// Службові файли аппки, що лише локально (gitignored): стенограми `.lebase/runs/`, черга `.lebase/queue.json`
    /// і статистика `.lebase/stats.json`.
    /// Не рахуються ні змінами агента, ні «брудним» у синку, навіть якщо в старій базі ще не в .gitignore.
    public static func isServiceFile(_ path: String) -> Bool {
        path.hasPrefix(".lebase/runs/") || path.hasPrefix(AgentQueueFile.relativePath) || path == UsageStats.relativePath
    }

    /// Чисті функції над рядками porcelain — тестуються без git.
    public static func diff(before: [String], after: [String]) -> (modified: [String], added: [String]) {
        let beforePaths = Set(before.map(path))
        var modified: [String] = [], added: [String] = []
        for line in after {
            let p = path(line)
            guard !beforePaths.contains(p), !isServiceFile(p) else { continue }   // стенограми й черга — не зміни агента
            if line.hasPrefix("??") { added.append(p) } else { modified.append(p) }
        }
        return (modified, added)
    }

    /// Паралельні запуски: поки інші ще працюють, запуск комітить лише свої файли (що писав сам + `own`, напр. файл треда).
    /// Спільний файл (tasks.md), який писали обидва, іде з тим, хто закінчив першим. Останній забирає решту.
    public func attributed(to written: Set<String>, othersActive: Bool) -> RunChanges {
        guard othersActive else { return self }
        let m = modified.filter(written.contains), a = added.filter(written.contains)
        return RunChanges(modified: m, added: a, diffStat: diffStat.split(separator: "\n").filter { line in
            (m + a).contains { line.contains($0) }
        }.joined(separator: "\n"))
    }

    /// Абсолютний шлях з інструмента → відносний від кореня репо; поза репо — nil.
    public static func relative(_ path: String, root: URL) -> String? {
        let base = root.standardizedFileURL.path + "/"
        guard path.hasPrefix("/") else { return path }
        let std = URL(fileURLWithPath: path).standardizedFileURL.path
        if std.hasPrefix(base) { return String(std.dropFirst(base.count)) }
        let resolved = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
        let rbase = root.resolvingSymlinksInPath().path + "/"
        return resolved.hasPrefix(rbase) ? String(resolved.dropFirst(rbase.count)) : nil
    }

    static func path(_ porcelainLine: String) -> String {
        var p = String(porcelainLine.dropFirst(3))
        if let r = p.range(of: " -> ") { p = String(p[r.upperBound...]) }   // rename
        if p.hasPrefix("\"") && p.hasSuffix("\"") { p = String(p.dropFirst().dropLast()) }
        return p
    }
}

public extension Git {
    static func porcelain(repo: URL) throws -> [String] {
        // core.quotepath=off: кирилиця в шляхах — як є, а не «\320\267…» (20.11: так шлях потрапляв у підпис збереження).
        let r = try Shell.run(["git", "-c", "core.quotepath=off", "status", "--porcelain=v1", "--untracked-files=all"], cwd: repo)
        guard r.ok else { throw GitError.failed("git status", r.stderr) }
        return r.stdout.components(separatedBy: "\n").filter { !$0.isEmpty }
    }

    static func changes(since before: [String], repo: URL) throws -> RunChanges {
        let after = try porcelain(repo: repo)
        let d = RunChanges.diff(before: before, after: after)
        var stat = ""
        if !d.modified.isEmpty {
            let r = try Shell.run(["git", "diff", "--stat", "--"] + d.modified, cwd: repo)
            stat = r.stdout.trimmed
        }
        if !d.added.isEmpty {
            stat += (stat.isEmpty ? "" : "\n") + d.added.map { " + \($0) (новий)" }.joined(separator: "\n")
        }
        return RunChanges(modified: d.modified, added: d.added, diffStat: stat)
    }

    /// `git restore` для змінених + видалити нові файли. Чужі зміни (що були до запуску) лишаються.
    static func discard(_ c: RunChanges, repo: URL) throws {
        if !c.modified.isEmpty {
            let r = try Shell.run(["git", "checkout", "--"] + c.modified, cwd: repo)
            guard r.ok else { throw GitError.failed("git checkout", r.stderr) }
        }
        for p in c.added {
            try? FileManager.default.removeItem(at: repo.appendingPathComponent(p))
        }
    }

    static func lastCommitSummary(repo: URL) -> String? {
        let r = try? Shell.run(["git", "log", "-1", "--format=%h %s"], cwd: repo)
        return r?.ok == true ? r?.stdout.trimmed : nil
    }

    static func headSha(repo: URL) -> String? {
        let r = try? Shell.run(["git", "rev-parse", "--short", "HEAD"], cwd: repo)
        return r?.ok == true ? r?.stdout.trimmed : nil
    }
}
