import Foundation

/// «Історія змін»: останні коміти lebase з файлами, хто зробив (за повідомленням коміту), стан відносно origin, відкат.
public struct GitCommit: Identifiable, Hashable, Sendable {
    public enum Origin: String, Sendable { case me = "ти", agent = "агент", schedule = "розклад", otherMac = "інший Mac" }
    public let sha: String
    public let short: String
    public let date: Date
    public let subject: String
    public let files: [String]
    public var id: String { sha }

    /// Повідомлення комітів пише аппка, тож автора видно з префікса. Збір (`зводка дд.мм`) — «розклад».
    public var origin: Origin {
        let s = subject.lowercased()
        if s.hasPrefix("revert") || s.hasPrefix("відкат") { return .me }
        if s.hasPrefix(ICloudSync.otherMacPrefix) { return .otherMac }
        if s.hasPrefix("зводка") { return Self.isManualZvodka(s) ? .me : .schedule }
        if s.hasPrefix("агент") || s.contains("відповідь агента") || s.contains("від агента") || s.contains("розібрано агентом") { return .agent }
        return .me
    }

    /// Людська назва рядка історії (`ST-01`): «2 галочки, 1 нова задача», «Збір: 2 міти, календар». Лише відображення —
    /// повідомлення коміту не міняється.
    public var title: String { CommitTitle.human(subject, files: files) }

    /// Збір, запущений руками: `зводка дд.мм вручну: …` (скіл) або `зводка дд.мм (аппка, вручну)` (коміт аппки).
    static func isManualZvodka(_ lowSubject: String) -> Bool {
        let head = lowSubject.split(separator: ":", maxSplits: 1).first.map(String.init) ?? lowSubject
        return head.contains(ZvodkaTrigger.manual.rawValue)
    }

    /// Повідомлення коміту, яким аппка докомічує збір: «зводка 08.11 (аппка, вручну)».
    public static func zvodkaMessage(date: Date, trigger: ZvodkaTrigger) -> String {
        "зводка \(DateFormats.ddMM.string(from: date)) (аппка, \(trigger.rawValue))"
    }
}

public struct GitSyncState: Equatable, Sendable {
    public var ahead: Int
    public var behind: Int
    public var dirty: Int
    public var lastCommit: Date?
    public var hasUpstream: Bool
    /// Коли востаннє рухався upstream (push / fetch) — «push 10:45» у `ST-01`.
    public var lastPush: Date? = nil
    /// Є хоч якийсь remote (GitHub). Немає — база «Лише цей Mac» / iCloud: без «push» і тривог (ST-01d).
    public var hasRemote: Bool = true
    public var inSync: Bool { hasUpstream && ahead == 0 && behind == 0 }
}

public extension Git {
    static let logSep = "\u{1f}"

    static func history(repo: URL, limit: Int = 40) throws -> [GitCommit] {
        let r = try Shell.run(["git", "-c", "core.quotepath=off", "log", "-n", "\(limit)", "--format=@@%H\(logSep)%h\(logSep)%ct\(logSep)%s", "--name-only"], cwd: repo)
        guard r.ok else { throw GitError.failed("git log", r.stderr) }
        return parseLog(r.stdout)
    }

    /// Останні коміти, що чіпали файл (права колонка «Бази»: «Зміни»).
    static func fileHistory(_ path: String, repo: URL, limit: Int = 5) throws -> [GitCommit] {
        let r = try Shell.run(["git", "log", "-n", "\(limit)", "--format=@@%H\(logSep)%h\(logSep)%ct\(logSep)%s", "--", path], cwd: repo)
        guard r.ok else { throw GitError.failed("git log", r.stderr) }
        return parseLog(r.stdout)
    }

    /// Один коміт за sha (MAIN-02k: різниця файлу з ходу агента в треді).
    static func commit(sha: String, repo: URL) -> GitCommit? {
        guard let r = try? Shell.run(["git", "log", "-1", "--format=@@%H\(logSep)%h\(logSep)%ct\(logSep)%s", sha, "--"], cwd: repo), r.ok else { return nil }
        return parseLog(r.stdout).first
    }

    static func parseLog(_ out: String) -> [GitCommit] {
        var res: [GitCommit] = []
        for chunk in out.components(separatedBy: "@@").dropFirst() {
            let lines = chunk.components(separatedBy: "\n")
            let head = lines[0].components(separatedBy: logSep)
            guard head.count >= 4, let ts = TimeInterval(head[2]) else { continue }
            let files = lines.dropFirst().map { $0.trimmed }.filter { !$0.isEmpty }
            res.append(GitCommit(sha: head[0], short: head[1], date: Date(timeIntervalSince1970: ts),
                                 subject: head[3...].joined(separator: logSep), files: files))
        }
        return res
    }

    /// Незакомічені файли робочої копії (змінені й нові), без службових `.lebase/runs/`, черги і статистики —
    /// для банера «… N незакомічені файли (не з аппки)» (ST-01c): «Показати» — цей список, «закомітити» — ці шляхи.
    static func dirtyFiles(repo: URL) -> [String] {
        ((try? Git.porcelain(repo: repo)) ?? []).map(RunChanges.path).filter { !RunChanges.isServiceFile($0) }
    }

    static func syncState(repo: URL) -> GitSyncState {
        let up = (try? Shell.run(["git", "rev-list", "--left-right", "--count", "HEAD...@{u}"], cwd: repo))
        var ahead = 0, behind = 0, hasUp = false
        if let up, up.ok {
            let p = up.stdout.trimmed.split(whereSeparator: { $0 == "\t" || $0 == " " })
            if p.count == 2 { ahead = Int(p[0]) ?? 0; behind = Int(p[1]) ?? 0; hasUp = true }
        }
        let dirty = dirtyFiles(repo: repo).count
        let ct = (try? Shell.run(["git", "log", "-1", "--format=%ct"], cwd: repo)).flatMap { TimeInterval($0.stdout.trimmed) }
        let remote = Git.hasRemote(repo: repo)
        return GitSyncState(ahead: ahead, behind: behind, dirty: dirty, lastCommit: ct.map { Date(timeIntervalSince1970: $0) }, hasUpstream: hasUp,
                            lastPush: hasUp ? Git.lastPush(repo: repo) : nil, hasRemote: remote)
    }

    /// Відкотити коміт новим комітом (`git revert`) і запушити. Історію не переписуємо.
    @discardableResult
    static func revert(sha: String, repo: URL) throws -> String {
        let r = try Shell.run(["git", "revert", "--no-edit", sha], cwd: repo)
        guard r.ok else {
            _ = try? Shell.run(["git", "revert", "--abort"], cwd: repo)
            throw GitError.failed("git revert", r.stderr.isEmpty ? r.stdout : r.stderr)
        }
        let s = try Shell.run(["git", "rev-parse", "--short", "HEAD"], cwd: repo)
        return s.stdout.trimmed
    }
}

/// MAIN-06f (21.11): різниця версії одного файлу для вікна «Зміни» — без службових рядків git і без слова «коміт».
public enum FileVersionDiff {
    public enum Kind: Sendable { case context, added, removed, gap }
    public struct Line: Equatable, Sendable { public let kind: Kind; public let text: String }

    /// З виводу `git show --format= <sha> -- <файл>`: рядки змін і контекст; між шматками — розрив.
    public static func parse(_ out: String) -> (lines: [Line], added: Int, removed: Int) {
        var lines: [Line] = [], add = 0, rem = 0, inHunk = false
        for l in out.components(separatedBy: "\n") {
            if l.hasPrefix("@@") { if inHunk { lines.append(Line(kind: .gap, text: "…")) }; inHunk = true; continue }
            guard inHunk else { continue }
            if l.hasPrefix("+") { lines.append(Line(kind: .added, text: String(l.dropFirst()))); add += 1 }
            else if l.hasPrefix("-") { lines.append(Line(kind: .removed, text: String(l.dropFirst()))); rem += 1 }
            else if l.hasPrefix(" ") { lines.append(Line(kind: .context, text: String(l.dropFirst()))) }
            else if l.hasPrefix("\\") { continue }   // «\ No newline at end of file»
        }
        while lines.last?.kind == .context, lines.last?.text.isEmpty == true { lines.removeLast() }
        return (lines, add, rem)
    }

    /// Відкат одного файлу до версії перед `sha`: вміст файлу з `sha^` (nil — файла тоді не було, тож прибрати).
    public static func contentBefore(sha: String, path: String, repo: URL) -> String?? {
        guard let r = try? Shell.run(["git", "show", "\(sha)^:\(path)"], cwd: repo) else { return nil }
        return r.ok ? .some(r.stdout) : .some(nil)
    }
}
