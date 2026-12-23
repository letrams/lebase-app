import Foundation
import Testing
@testable import ZvodCore

/// `GitHistory.swift`: «Історія змін» (`ST-01`) — log з файлами, хто зробив, стан відносно origin, відкат.
@Suite struct GitHistoryRepoTests {
    private func sh(_ args: [String], _ cwd: URL) throws {
        let r = try Shell.run(args, cwd: cwd)
        #expect(r.ok, "\(args.joined(separator: " ")): \(r.stderr)")
    }

    private func write(_ text: String, _ path: String, in repo: URL) throws {
        let u = repo.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
    }

    private func commit(_ msg: String, _ repo: URL) throws {
        try sh(["git", "add", "-A"], repo)
        try sh(["git", "commit", "-q", "-m", msg], repo)
    }

    /// Репо з bare-remote; `clone: true` — ще другий клон того ж remote.
    private func repo(clone: Bool = false) throws -> (a: URL, b: URL?) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("githist-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try sh(["git", "init", "-q", "--bare", "-b", "main", "remote.git"], root)
        func configure(_ d: URL) throws {
            try sh(["git", "config", "user.name", "Тест"], d)
            try sh(["git", "config", "user.email", "t@example.com"], d)
            try sh(["git", "config", "commit.gpgsign", "false"], d)
        }
        let a = root.appendingPathComponent("a")
        try FileManager.default.createDirectory(at: a, withIntermediateDirectories: true)
        try sh(["git", "init", "-q", "-b", "main"], a)
        try configure(a)
        try write("# база\n", "index.md", in: a)
        try commit("початок", a)
        try sh(["git", "remote", "add", "origin", root.appendingPathComponent("remote.git").path], a)
        try sh(["git", "push", "-q", "-u", "origin", "main"], a)
        guard clone else { return (a, nil) }
        try sh(["git", "clone", "-q", "remote.git", "b"], root)
        let b = root.appendingPathComponent("b")
        try configure(b)
        return (a, b)
    }

    // MARK: - Розбір log

    @Test func parseLogKeepsFilesAndSeparatorInSubject() {
        let s = Git.logSep
        let out = "@@aaa\(s)a1\(s)1762585200\(s)хвости: закрито 2\(s)і ще\n\ntasks.md\nmeetings/x.md\n\n"
            + "@@bbb\(s)b1\(s)не-число\(s)битий\n"
            + "@@ccc\(s)c1\(s)1762585100\(s)зводка 08.11\n\n"
        let c = Git.parseLog(out)
        #expect(c.map(\.sha) == ["aaa", "ccc"])                 // коміт з битим часом пропускається
        #expect(c[0].subject == "хвости: закрито 2\(s)і ще")   // роздільник у темі не ріже її
        #expect(c[0].files == ["tasks.md", "meetings/x.md"])
        #expect(c[0].date == Date(timeIntervalSince1970: 1_762_585_200))
        #expect(c[1].files.isEmpty && c[1].short == "c1")
        #expect(Git.parseLog("").isEmpty)
    }

    @Test func originFromSubject() {
        func o(_ s: String) -> GitCommit.Origin {
            GitCommit(sha: "x", short: "x", date: .now, subject: s, files: []).origin
        }
        #expect(o("зводка 08.11: 3 хвости") == .schedule)
        #expect(o("Зводка 08.11 (аппка)") == .schedule)
        #expect(o("агент 08.11: оновив README") == .agent)
        #expect(o("тред «Сайт»: відповідь агента") == .agent)
        #expect(o("inbox: розібрано агентом 3") == .agent)
        #expect(o("хвости: закрито 2") == .me)
        #expect(o("inbox: розібрано 4") == .me)
        #expect(o("Revert \"агент 08.11: щось\"") == .me)      // відкат робить людина, навіть коміту агента
        #expect(o("відкат: зводка 08.11") == .me)
    }

    // MARK: - Справжні репо

    @Test func historyAndFileHistory() throws {
        let (a, _) = try repo()
        try write("- [ ] а\n", "tasks.md", in: a)
        try commit("хвости: +1", a)
        try write("нотатка\n", "inbox/2026-11-08-1200-x.md", in: a)
        try write("- [x] а\n", "tasks.md", in: a)
        try commit("хвости: закрито 1", a)

        let h = try Git.history(repo: a)
        #expect(h.map(\.subject) == ["хвости: закрито 1", "хвости: +1", "початок"])
        #expect(Set(h[0].files) == ["tasks.md", "inbox/2026-11-08-1200-x.md"])
        #expect(h[0].short.count >= 7 && h[0].sha.hasPrefix(h[0].short))
        #expect(try Git.history(repo: a, limit: 1).count == 1)

        let f = try Git.fileHistory("tasks.md", repo: a)
        #expect(f.map(\.subject) == ["хвости: закрито 1", "хвости: +1"])
        #expect(try Git.fileHistory("немає.md", repo: a).isEmpty)
    }

    @Test func historyOutsideRepoThrows() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("nogit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        #expect(throws: GitError.self) { try Git.history(repo: d) }
    }

    /// «Лише цей Mac»: без remote push не пробуємо і помилки «без upstream» немає (23.11 — банер після онбордингу).
    @Test func syncWithoutRemoteIsLocal() throws {
        let (a, _) = try repo(clone: false)
        #expect(Git.hasRemote(repo: a))
        try sh(["git", "remote", "remove", "origin"], a)
        #expect(!Git.hasRemote(repo: a))
        #expect(Git.sync(repo: a, online: true, force: true) == .local)
        #expect(Git.sync(repo: a, online: false) == .local)
    }

    @Test func syncStateAheadBehindDirty() throws {
        let (a, b) = try repo(clone: true)
        var s = Git.syncState(repo: a)
        #expect(s.hasUpstream && s.inSync && s.dirty == 0)
        #expect(s.lastCommit != nil && s.lastPush != nil)

        // локальний коміт без push
        try write("- [ ] а\n", "tasks.md", in: a)
        try commit("хвости: +1", a)
        s = Git.syncState(repo: a)
        #expect(s.ahead == 1 && s.behind == 0 && !s.inSync)

        // хтось інший запушив — після fetch ми позаду
        try write("з іншого Mac\n", "notes.md", in: b!)
        try commit("нотатка", b!)
        try sh(["git", "push", "-q"], b!)
        try sh(["git", "fetch", "-q"], a)
        s = Git.syncState(repo: a)
        #expect(s.ahead == 1 && s.behind == 1)

        // брудні файли рахуються, службові (логи й черга агента) — ні
        try write("змінено\n", "index.md", in: a)
        try write("{}\n", ".lebase/runs/x.jsonl", in: a)
        try write("{}\n", AgentQueueFile.relativePath, in: a)
        #expect(Git.syncState(repo: a).dirty == 1)
    }

    @Test func syncStateWithoutUpstream() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("noup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try sh(["git", "init", "-q", "-b", "main"], d)
        try sh(["git", "config", "user.name", "Т"], d)
        try sh(["git", "config", "user.email", "t@example.com"], d)
        try write("x\n", "index.md", in: d)
        try commit("початок", d)
        let s = Git.syncState(repo: d)
        #expect(!s.hasUpstream && !s.inSync && s.ahead == 0 && s.lastPush == nil && s.lastCommit != nil)
    }

    @Test func revertMakesNewCommit() throws {
        let (a, _) = try repo()
        try write("- [ ] а\n", "tasks.md", in: a)
        try commit("хвости: +1", a)
        let sha = try Git.history(repo: a)[0].sha
        let short = try Git.revert(sha: sha, repo: a)
        let h = try Git.history(repo: a)
        #expect(h[0].short == short && h[0].subject.hasPrefix("Revert"))
        #expect(h.count == 3)                                     // історію не переписано
        #expect(!FileManager.default.fileExists(atPath: a.appendingPathComponent("tasks.md").path))
    }

    @Test func revertConflictLeavesRepoClean() throws {
        let (a, _) = try repo()
        try write("v1\n", "tasks.md", in: a)
        try commit("v1", a)
        let first = try Git.history(repo: a)[0].sha
        try write("v2\n", "tasks.md", in: a)
        try commit("v2", a)
        #expect(throws: GitError.self) { try Git.revert(sha: first, repo: a) }
        // не лишились посеред revert
        #expect(!FileManager.default.fileExists(atPath: a.appendingPathComponent(".git/REVERT_HEAD").path))
        #expect(try String(contentsOf: a.appendingPathComponent("tasks.md"), encoding: .utf8) == "v2\n")
        #expect(try Git.history(repo: a)[0].subject == "v2")
    }
}
