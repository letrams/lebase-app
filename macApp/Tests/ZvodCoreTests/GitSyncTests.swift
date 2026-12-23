import Foundation
import Testing
@testable import ZvodCore

@Suite struct GitSyncTests {
    // MARK: - Розбір виводу git push

    @Test func classifiesRejectedPush() {
        let e = """
        To /tmp/remote.git
         ! [rejected]        main -> main (fetch first)
        error: failed to push some refs to '/tmp/remote.git'
        hint: Updates were rejected because the remote contains work that you do not
        """
        #expect(Git.classifyPush(status: 1, stderr: e) == .rejected)
        #expect(Git.classifyPush(status: 1, stderr: " ! [rejected]        main -> main (non-fast-forward)") == .rejected)
    }

    @Test func classifiesNetworkAsUnreachable() {
        #expect(Git.classifyPush(status: 128, stderr: "fatal: unable to access 'https://github.com/x/y.git/': Could not resolve host: github.com") == .unreachable)
        #expect(Git.classifyPush(status: 128, stderr: "ssh: connect to host github.com port 22: Operation timed out\nfatal: Could not read from remote repository.") == .unreachable)
        #expect(Git.classifyPush(status: 128, stderr: "ssh: Could not resolve hostname github.com: nodename nor servname provided") == .unreachable)
        // SSH обірвав з'єднання — офлайн, не червона картка.
        #expect(Git.classifyPush(status: 128, stderr: "Connection closed by 140.82.121.4 port 22\nfatal: Could not read from remote repository.\n\nPlease make sure you have the correct access rights\nand the repository exists.") == .unreachable)
        #expect(Git.classifyPush(status: 128, stderr: "kex_exchange_identification: read: Connection reset by peer") == .unreachable)
        // Без мережі, але з відмовою в ключі — це вхід.
        #expect(Git.classifyPush(status: 128, stderr: "git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.") == .auth("git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository."))
    }

    @Test func classifiesAuthNoUpstreamAndOther() {
        #expect(Git.classifyPush(status: 0, stderr: "Everything up-to-date") == .pushed)
        if case .auth = Git.classifyPush(status: 128, stderr: "git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository.") {} else { Issue.record("auth") }
        if case .auth = Git.classifyPush(status: 128, stderr: "remote: Invalid username or password.\nfatal: Authentication failed for 'https://github.com/x/y.git/'") {} else { Issue.record("auth https") }
        #expect(Git.classifyPush(status: 128, stderr: "fatal: The current branch main has no upstream branch.") == .noUpstream)
        #expect(Git.classifyPush(status: 1, stderr: "remote: error: GH013: Repository rule violations") == .failed("remote: error: GH013: Repository rule violations"))
    }

    @Test func parsesReflogDate() {
        #expect(Git.parseReflogDate("refs/remotes/origin/main@{1731000000}\n") == Date(timeIntervalSince1970: 1731000000))
        #expect(Git.parseReflogDate("") == nil)
        #expect(Git.parseReflogDate("refs/remotes/origin/main@{0}") == Date(timeIntervalSince1970: 0))
    }

    // MARK: - Повернення мережі

    @Test func reconnectDebouncesFlicker() {
        let blink = Reconnect(offlineFor: 2, queued: 3, zvodkaStarted: true)
        #expect(!blink.announce && blink.notification == nil)
        let empty = Reconnect(offlineFor: 600, queued: 0, zvodkaStarted: true)
        #expect(empty.announce && empty.notification == nil)
        let back = ISO8601DateFormatter().date(from: "2026-11-07T11:10:00Z")!   // 13:10 за Києвом
        #expect(Reconnect(offlineFor: 148 * 60, queued: 2, zvodkaStarted: true, now: back).notification
                == "відправив 2 задачі агенту · збір за 10:42–13:10 запущено")
        #expect(Reconnect(offlineFor: 60, queued: 1, zvodkaStarted: false).notification == "відправив 1 задачу агенту")
        #expect(!Reconnect(offlineFor: nil, queued: 1, zvodkaStarted: false).announce)
    }

    // MARK: - Синк на справжніх репо (bare-remote + два клони)

    private func sh(_ args: [String], _ cwd: URL) throws -> ShellResult { try Shell.run(args, cwd: cwd) }

    private func setup() throws -> (root: URL, a: URL, b: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("gitsync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try sh(["git", "init", "-q", "--bare", "-b", "main", "remote.git"], root)
        let a = root.appendingPathComponent("a"), b = root.appendingPathComponent("b")
        func configure(_ d: URL) throws {
            for cfg in [["user.email", "t@t"], ["user.name", "t"], ["pull.rebase", "false"], ["commit.gpgsign", "false"]] { _ = try sh(["git", "config"] + cfg, d) }
        }
        _ = try sh(["git", "clone", "-q", "remote.git", "a"], root)
        try configure(a)
        _ = try sh(["git", "checkout", "-q", "-b", "main"], a)
        try "1\n2\n3\n".write(to: a.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        try Git.commit(paths: ["tasks.md"], message: "init", repo: a)
        _ = try sh(["git", "push", "-q", "-u", "origin", "main"], a)
        _ = try sh(["git", "clone", "-q", "remote.git", "b"], root)
        try configure(b)
        return (root, a, b)
    }

    @Test func offlineSkipsPushAndKeepsCommit() throws {
        let (root, a, _) = try setup()
        defer { try? FileManager.default.removeItem(at: root) }
        try "x".write(to: a.appendingPathComponent("n.md"), atomically: true, encoding: .utf8)
        try Git.commit(paths: ["n.md"], message: "хвости: +1", repo: a)
        #expect(Git.sync(repo: a, online: false) == .offline)
        #expect(Git.syncState(repo: a).ahead == 1)
        #expect(Git.sync(repo: a) == .pushed)
        let st = Git.syncState(repo: a)
        #expect(st.ahead == 0 && st.lastPush != nil)
    }

    @Test func rejectedPushRebasesAndRetries() throws {
        let (root, a, b) = try setup()
        defer { try? FileManager.default.removeItem(at: root) }
        try "other".write(to: b.appendingPathComponent("other.md"), atomically: true, encoding: .utf8)
        try Git.commit(paths: ["other.md"], message: "інший Mac", repo: b)
        _ = try sh(["git", "push", "-q"], b)
        try "mine".write(to: a.appendingPathComponent("mine.md"), atomically: true, encoding: .utf8)
        try Git.commit(paths: ["mine.md"], message: "хвости: закрито 1", repo: a)
        #expect(Git.sync(repo: a) == .rebasedAndPushed)
        let st = Git.syncState(repo: a)
        #expect(st.ahead == 0 && st.behind == 0)
        #expect(FileManager.default.fileExists(atPath: a.appendingPathComponent("other.md").path))
    }

    @Test func conflictAbortsRebaseAndKeepsCommitLocal() throws {
        let (root, a, b) = try setup()
        defer { try? FileManager.default.removeItem(at: root) }
        try "1\nB\n3\n".write(to: b.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        try Git.commit(paths: ["tasks.md"], message: "інший Mac", repo: b)
        _ = try sh(["git", "push", "-q"], b)
        try "1\nA\n3\n".write(to: a.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        try Git.commit(paths: ["tasks.md"], message: "хвости: закрито 1", repo: a)
        guard case .conflict = Git.sync(repo: a) else { Issue.record("очікував конфлікт"); return }
        // rebase скасовано: не посеред rebase, мій коміт на місці, файл — мій
        #expect(!FileManager.default.fileExists(atPath: a.appendingPathComponent(".git/rebase-merge").path))
        #expect(try sh(["git", "log", "-1", "--format=%s"], a).stdout.trimmed == "хвости: закрито 1")
        #expect(try String(contentsOf: a.appendingPathComponent("tasks.md"), encoding: .utf8) == "1\nA\n3\n")
        #expect(Git.syncState(repo: a).ahead == 1)
    }

    /// У базі незакомічена правка (агент ще пише) — rebase не падає, правка лишається.
    @Test func rebaseWithDirtyTreeAutostashes() throws {
        let (root, a, b) = try setup()
        defer { try? FileManager.default.removeItem(at: root) }
        try "other".write(to: b.appendingPathComponent("other.md"), atomically: true, encoding: .utf8)
        try Git.commit(paths: ["other.md"], message: "інший Mac", repo: b)
        _ = try sh(["git", "push", "-q"], b)
        try "mine".write(to: a.appendingPathComponent("mine.md"), atomically: true, encoding: .utf8)
        try Git.commit(paths: ["mine.md"], message: "хвости: закрито 1", repo: a)
        try "1\n2\n3\nчернетка\n".write(to: a.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        #expect(Git.sync(repo: a) == .rebasedAndPushed)
        #expect(Git.syncState(repo: a).ahead == 0)
        #expect(try String(contentsOf: a.appendingPathComponent("tasks.md"), encoding: .utf8) == "1\n2\n3\nчернетка\n")
    }
}
