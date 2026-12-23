import Foundation

public struct ShellResult: Sendable {
    public let status: Int32
    public let stdout: String
    public let stderr: String
    public var ok: Bool { status == 0 }
}

public enum Shell {
    public static let path = "/usr/bin:/bin:/usr/local/bin:/opt/homebrew/bin"

    /// Де шукати інструмент (`gh`, `uv`…): PATH аппки, типові теки Homebrew / MacPorts і домашні `~/.local/bin`, `~/bin`.
    public static func searchDirs(env: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) -> [String] {
        var out: [String] = []
        let dirs = (env["PATH"] ?? "").split(separator: ":").map(String.init)
            + path.split(separator: ":").map(String.init) + ["/opt/local/bin", home + "/.local/bin", home + "/bin"]
        for d in dirs where !d.isEmpty && !out.contains(d) { out.append(d) }
        return out
    }

    /// Повний шлях до виконуваного `name` або nil.
    public static func find(_ name: String, in dirs: [String] = searchDirs()) -> String? {
        dirs.map { $0 + "/" + name }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Запис у цей канал, коли процес на тому боці вже завершився, дає помилку EPIPE, а не сигнал SIGPIPE, що вбиває
    /// всю аппку без звіту (21.11: помічник скрипта модуля після тайм-ауту). Ставити на кожен stdin дочірнього процесу.
    public static func noSigPipe(_ pipe: Pipe) {
        _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    /// `env` — додаткові змінні поверх середовища аппки (напр. `CLAUDE_CONFIG_DIR` профілю).
    public static func run(_ args: [String], cwd: URL? = nil, env extra: [String: String] = [:]) throws -> ShellResult {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = args
        p.currentDirectoryURL = cwd
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = path + ":" + (env["PATH"] ?? "")
        env.merge(GitHubAuth.envFor(args)) { $1 }   // вхід у GitHub кодом — токен лише цьому git
        env.merge(extra) { $1 }
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        try p.run()
        let o = out.fileHandleForReading.readDataToEndOfFile()
        let e = err.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return ShellResult(status: p.terminationStatus, stdout: String(decoding: o, as: UTF8.self), stderr: String(decoding: e, as: UTF8.self))
    }
}

public struct GitSummary: Hashable, Sendable {
    public let branch: String
    public let changed: [String]
    public var isClean: Bool { changed.isEmpty }
    /// «main · чисто» / «main · 3 змін»
    public var label: String { "\(branch) · \(isClean ? "чисто" : "\(changed.count) змін")" }
}

public enum GitError: Error, LocalizedError {
    case failed(String, String)
    /// Змін у цих шляхах немає (уже закомічено іншим комітом) — не помилка для людини.
    case nothingToCommit
    public var errorDescription: String? {
        switch self {
        case .failed(let cmd, let msg): return "\(cmd): \(msg.trimmed)"
        case .nothingToCommit: return "нічого зберігати"
        }
    }
}

public enum Git {
    public static func summary(repo: URL) throws -> GitSummary {
        let r = try Shell.run(["git", "-c", "core.quotepath=off", "status", "--porcelain=v1", "-b"], cwd: repo)
        guard r.ok else { throw GitError.failed("git status", r.stderr) }
        var lines = r.stdout.components(separatedBy: "\n").filter { !$0.isEmpty }
        var branch = "?"
        if let first = lines.first, first.hasPrefix("## ") {
            lines.removeFirst()
            let b = String(first.dropFirst(3))
            branch = String(b.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)[0]).components(separatedBy: " ")[0]
        }
        return GitSummary(branch: branch, changed: lines.map { String($0.dropFirst(3)) })
    }

    /// Коміти аппки (відкладений коміт правок, запуски агента, модулі) ідуть з різних черг в один репо:
    /// без замка один `git commit` забирав індекс, який щойно наповнив інший, і другий падав з «no changes added».
    nonisolated(unsafe) private static let lock = NSLock()

    /// Коміт лише цих шляхів (`git commit -- paths`: чуже в індексі не захоплюється). Змін немає — `.nothingToCommit`.
    @discardableResult
    public static func commit(paths: [String], message: String, repo: URL) throws -> String {
        lock.lock(); defer { lock.unlock() }
        // Шлях, якого немає ні на диску, ні в git (напр. .lebase/today.json, поки макет «Сьогодні» не міняли),
        // валив увесь коміт: «pathspec … did not match any files». Такі пропускаємо; видалені відстежувані лишаються.
        let fm = FileManager.default
        let tracked = Set((try? Shell.run(["git", "ls-files", "--"] + paths, cwd: repo))?.stdout.split(separator: "\n").map(String.init) ?? [])
        // Явно названий ігнорований шлях (вкладення *.pdf, `me/med/attachments/…` у приватній зоні) валить `git add`
        // («paths are ignored»): такі, якщо їх немає в git, просто не комітяться — лишаються локально.
        let ignored = Set((try? Shell.run(["git", "check-ignore", "--"] + paths, cwd: repo))?.stdout.split(separator: "\n").map(String.init) ?? [])
        let paths = paths.filter { p in
            if ignored.contains(p), !tracked.contains(p) { return false }
            return fm.fileExists(atPath: repo.appendingPathComponent(p).path) || tracked.contains(p) || tracked.contains { $0.hasPrefix(p.hasSuffix("/") ? p : p + "/") }
        }
        if paths.isEmpty { throw GitError.nothingToCommit }
        let add = try Shell.run(["git", "add", "--"] + paths, cwd: repo)
        guard add.ok else { throw GitError.failed("git add", add.stderr) }
        let staged = try Shell.run(["git", "diff", "--cached", "--quiet", "--"] + paths, cwd: repo)
        if staged.ok { throw GitError.nothingToCommit }
        let c = try Shell.run(["git", "commit", "-m", message, "--"] + paths, cwd: repo)
        guard c.ok else { throw GitError.failed("git commit", c.stderr.isEmpty ? c.stdout : c.stderr) }
        let sha = try Shell.run(["git", "rev-parse", "--short", "HEAD"], cwd: repo)
        return sha.stdout.trimmed
    }

    public static func push(repo: URL) throws {
        lock.lock(); defer { lock.unlock() }
        let r = try Shell.run(["git", "push"], cwd: repo)
        guard r.ok else { throw GitError.failed("git push", r.stderr) }
    }

    /// Push з самовідновленням: відхилено (remote новіший) — `pull --rebase` і ще раз; конфлікт rebase — `rebase --abort`,
    /// коміт лишається локально (`.conflict`). `online == false` — нічого не робить (`.offline`).
    public static func sync(repo: URL, online: Bool = true, force: Bool = false, every: BaseSyncEvery? = nil) -> SyncOutcome {
        // «Лише цей Mac» (SET-05): remote немає — пушити нікуди, і це не помилка.
        if !hasRemote(repo: repo) { return .local }
        guard online else { return .offline }
        // «Як часто: раз на годину / вручну» (SET-05) — відправляє розклад або «Синхронізувати зараз» (`force`).
        if !force && (every ?? pushEvery) != .each { return .deferred }
        lock.lock(); defer { lock.unlock() }
        func push() -> PushOutcome {
            guard let r = try? Shell.run(["git", "push"], cwd: repo) else { return .failed("git push не запустився") }
            return classifyPush(status: r.status, stderr: r.stderr)
        }
        func done(_ o: PushOutcome, rebased: Bool) -> SyncOutcome? {
            switch o {
            case .pushed: return rebased ? .rebasedAndPushed : .pushed
            case .unreachable: return .offline
            case .noUpstream: return .failed("Гілка без upstream — push нікуди")
            case .auth(let m), .failed(let m): return .failed(m)
            case .rejected: return rebased ? .conflict("remote змінився ще раз під час rebase") : nil
            }
        }
        if let r = done(push(), rebased: false) { return r }
        guard let pull = try? Shell.run(pullRebase, cwd: repo) else { return .failed("git pull --rebase не запустився") }
        if !pull.ok {
            if classifyPush(status: pull.status, stderr: pull.stderr) == .unreachable { return .offline }
            _ = try? Shell.run(["git", "rebase", "--abort"], cwd: repo)
            return .conflict((pull.stderr.isEmpty ? pull.stdout : pull.stderr).trimmed)
        }
        return done(push(), rebased: true) ?? .conflict("push відхилено після rebase")
    }

    /// `pull --rebase` з `--autostash`: незакомічені правки (агент ще пише, відкладений коміт) не валять rebase — git сховає й поверне їх.
    public static let pullRebase = ["git", "pull", "--rebase", "--autostash"]

    /// Є хоч один remote (`git remote` не порожній).
    public static func hasRemote(repo: URL) -> Bool {
        !((try? Shell.run(["git", "remote"], cwd: repo))?.stdout.trimmed.isEmpty ?? true)
    }

    /// Розбір виводу `git push`: код виходу і stderr → що робити далі.
    public static func classifyPush(status: Int32, stderr: String) -> PushOutcome {
        if status == 0 { return .pushed }
        let e = stderr.lowercased()
        if e.contains("has no upstream branch") || e.contains("no configured push destination") { return .noUpstream }
        if e.contains("[rejected]") || e.contains("non-fast-forward") || e.contains("fetch first") || e.contains("updates were rejected") {
            return .rejected
        }
        if e.contains("authentication failed") || e.contains("permission denied") || e.contains("could not read username")
            || e.contains("error: 403") || e.contains("returned error: 403") {
            return .auth(stderr.trimmed)
        }
        let net = ["could not resolve host", "unable to access", "connection timed out", "operation timed out",
                   "network is unreachable", "connection refused", "no route to host", "could not resolve hostname",
                   "failed to connect", "connection closed by", "connection reset by", "kex_exchange_identification",
                   "broken pipe", "the remote end hung up unexpectedly"]
        if net.contains(where: e.contains) { return .unreachable }
        return .failed(stderr.trimmed)
    }

    /// Коли востаннє рухався upstream-реф: push (і fetch) оновлюють `refs/remotes/…` і пишуть у його reflog.
    public static func lastPush(repo: URL) -> Date? {
        guard let up = try? Shell.run(["git", "rev-parse", "--symbolic-full-name", "@{u}"], cwd: repo), up.ok else { return nil }
        let ref = up.stdout.trimmed
        guard !ref.isEmpty, let r = try? Shell.run(["git", "log", "-g", "-1", "--date=unix", "--format=%gd", ref], cwd: repo), r.ok else { return nil }
        return parseReflogDate(r.stdout)
    }

    /// `refs/remotes/origin/main@{1731000000}` → дата.
    public static func parseReflogDate(_ s: String) -> Date? {
        guard let a = s.lastIndex(of: "{"), let b = s.lastIndex(of: "}"), a < b,
              let t = TimeInterval(s[s.index(after: a)..<b]) else { return nil }
        return Date(timeIntervalSince1970: t)
    }
}

/// Чим закінчився `git push` (`Git.classifyPush`).
public enum PushOutcome: Equatable, Sendable {
    case pushed
    /// Remote має коміти, яких немає локально (non-fast-forward / fetch first) — лікується `pull --rebase`.
    case rejected
    /// Не дістались до remote (DNS, таймаут): це офлайн, не помилка для людини.
    case unreachable
    case noUpstream
    case auth(String)
    case failed(String)
}

/// Підсумок синку (`Git.sync`).
public enum SyncOutcome: Equatable, Sendable {
    case pushed
    /// Remote був новіший — rebase пройшов, push теж.
    case rebasedAndPushed
    /// Офлайн (за `NetworkMonitor` або remote недосяжний) — коміти лишились локально, push при поверненні мережі.
    case offline
    /// `pull --rebase` дав конфлікт — rebase скасовано, коміт лишився локально.
    case conflict(String)
    case failed(String)
    /// «Як часто» — не після кожної зміни: коміт лишився локально до розкладу або «Синхронізувати зараз».
    case deferred
    /// У бази немає remote («Лише цей Mac») — коміт лишився тут, push не потрібен.
    case local

    public var ok: Bool { self == .pushed || self == .rebasedAndPushed }
}
