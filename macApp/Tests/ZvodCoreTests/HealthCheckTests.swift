import Foundation
import Testing
@testable import ZvodCore

@Suite struct HealthCheckTests {
    @Test func allGoodHasNoProblems() {
        var f = HealthFacts(); f.profiles = [ProfileAuth(spheres: ["Особисте"])]
        let items = HealthCheck.evaluate(f)
        #expect(items.allSatisfy { $0.level == .ok })
        #expect(items.map(\.id).contains("claude") && items.map(\.id).contains("profile"))
    }

    @Test func missingBaseSkipsGit() {
        var f = HealthFacts(); f.baseExists = false; f.basePath = "~/lebase"
        let items = HealthCheck.evaluate(f)
        #expect(items.first?.id == "base" && items.first?.level == .error && items.first?.fix == .chooseBase)
        #expect(!items.contains { $0.id == "git" })
    }

    @Test func problemsCarryFixes() {
        var f = HealthFacts()
        f.gitIdentity = false; f.runsIgnored = false; f.profiles = [ProfileAuth(loggedIn: false)]
        f.scheduleEnabled = true; f.scheduleInstalled = false; f.needsPython = true; f.pythonFound = false
        let bad = Dictionary(uniqueKeysWithValues: HealthCheck.evaluate(f).filter { $0.level != .ok }.map { ($0.id, $0) })
        #expect(bad["identity"]?.fix == .gitIdentity && bad["identity"]?.level == .error)
        #expect(bad["runs"]?.fix == .ignoreRuns && bad["runs"]?.level == .warning)
        #expect(bad["profile"]?.fix == .login && bad["profile"]?.profileDir == nil)
        #expect(bad["profile"]?.summary.contains("Збір") == true)
        #expect(bad["schedule"]?.fix == .reinstallSchedule)
        #expect(bad["python"]?.level == .warning)
        f.usesApiKey = true
        #expect(!HealthCheck.evaluate(f).contains { $0.id.hasPrefix("profile") && $0.level != .ok })
    }

    /// Протухлий вхід одного профілю блокує лише його сфери, і текст їх називає.
    @Test func profileBlocksOnlyItsSpheres() {
        var f = HealthFacts()
        f.profiles = [ProfileAuth(spheres: ["Особисте"], account: "olena@example.com"),
                      ProfileAuth(dir: "/Users/x/.claude-work", spheres: ["Робота"], loggedIn: false)]
        let bad = HealthCheck.evaluate(f).filter { $0.level == .error }
        #expect(bad.count == 1)
        let p = bad[0]
        #expect(p.fix == .login && p.profileDir == "/Users/x/.claude-work")
        #expect(p.summary.contains("«Робота»") && p.summary.contains("Інші сфери працюють"))
        #expect(p.detail.contains("olena@example.com"))
        // Невідомо (CLI не відповів) — не тривожимо.
        f.profiles[1].loggedIn = nil
        #expect(HealthCheck.blockers(HealthCheck.evaluate(f)).isEmpty)
    }

    @Test func parsesAuthStatus() {
        let s = ProfileAuth.parseStatus(#"{"loggedIn": true, "authMethod": "claude.ai", "email": "a@b.c"}"#)
        #expect(s.loggedIn == true && s.account == "a@b.c")
        #expect(ProfileAuth.parseStatus(#"{"loggedIn": false}"#).loggedIn == false)
        #expect(ProfileAuth.parseStatus("Not logged in").loggedIn == nil)
    }

    @Test func gitHubPrefill() {
        let g = GitIdentityPrefill.parseGitHubUser(#"{"login": "olena", "id": 42, "name": "Олена Коваль", "email": null}"#,
                                                    emails: #"[{"email": "x@y.z", "primary": false}, {"email": "olena@work.example", "primary": true}]"#)
        #expect(g?.name == "Олена Коваль" && g?.email == "olena@work.example")
        let n = GitIdentityPrefill.parseGitHubUser(#"{"login": "olena", "id": 42, "name": null}"#)
        #expect(n?.name == "olena" && n?.email == "42+olena@users.noreply.github.com")
        #expect(GitIdentityPrefill.parseGitHubUser("gh: not logged in") == nil)
    }

    @Test func scheduleHiddenInDevAndSandbox() {
        var f = HealthFacts(); f.scheduleEnabled = true; f.scheduleInstalled = false
        #expect(HealthCheck.evaluate(f).contains { $0.id == "schedule" && $0.level == .warning })
        f.scheduleApplies = false
        #expect(!HealthCheck.evaluate(f).contains { $0.id == "schedule" })
    }

    @Test func autoFixedRunsOffersRevert() {
        var f = HealthFacts(); f.runsAutoFixedAt = Date()
        let i = HealthCheck.evaluate(f).first { $0.id == "runs" }
        #expect(i?.autoFixed == true && i?.level == .ok && i?.fix == .revertIgnoreRuns)
        #expect(i?.detail.contains("Сьогодні") == true)
    }

    @Test func snoozeHidesEachWarningSeparately() {
        let w1 = HealthItem(id: "python", level: .warning, title: "w")
        let w2 = HealthItem(id: "zvodka", level: .warning, title: "w")
        let e = HealthItem(id: "git", level: .error, title: "e")
        let now = DateFormats.isoDay.date(from: "2026-11-08")!.addingTimeInterval(12 * 3600)
        let s = HealthSnooze().snoozing(w1, .tomorrow, now: now)
        #expect(s.entries.first?.until == "2026-11-09")
        #expect(HealthCheck.visibleWarnings([w1, e], snooze: s, today: "2026-11-08").isEmpty)
        #expect(HealthCheck.visibleWarnings([w1, e], snooze: s, today: "2026-11-09").count == 1)
        // Інше попередження не ховається разом з першим.
        #expect(HealthCheck.visibleWarnings([w1, w2, e], snooze: s, today: "2026-11-08").map(\.id) == ["zvodka"])
        let week = HealthSnooze().snoozing(w1, .week, now: now)
        #expect(week.hides(w1, today: "2026-11-14") && !week.hides(w1, today: "2026-11-15"))
        #expect(week.label(for: w1) == "до 15.11")
        #expect(HealthCheck.blockers([w1, e]).map(\.id) == ["git"])
        #expect(HealthCheck.moreLabel(1) == "ще 1 проблема" && HealthCheck.moreLabel(3) == "ще 3 проблеми" && HealthCheck.moreLabel(5) == "ще 5 проблем")
    }

    @Test func snoozeNotForBlockersAndVersionOnlyForVersionWarnings() {
        let e = HealthItem(id: "identity", level: .error, title: "e")
        #expect(HealthSnooze.options(for: e).isEmpty)
        #expect(HealthSnooze().snoozing(e, .tomorrow).entries.isEmpty)
        let w = HealthItem(id: "python", level: .warning, title: "w")
        #expect(HealthSnooze.options(for: w) == [.tomorrow, .week])
        var v = HealthItem(id: "claude-version", level: .warning, title: "Claude Code 1.0.8 — є 1.1.2")
        v.version = "1.1.2"
        #expect(HealthSnooze.options(for: v) == [.tomorrow, .week, .version])
        let s = HealthSnooze().snoozing(v, .version)
        #expect(s.hides(v, today: "2027-01-01") && s.label(for: v) == "до нової версії")
        // Нова версія — показати знову.
        var v2 = v; v2.title = "Claude Code 1.0.8 — є 1.2.0"; v2.version = "1.2.0"
        #expect(!s.hides(v2, today: "2026-11-08"))
        #expect(s.unsnoozing(v.id).entries.isEmpty)
    }

    @Test func newProblemOfSameKindCancelsSnooze() {
        let w = HealthItem(id: "schedule", level: .warning, title: "Розклад відкриває іншу копію", detail: "a")
        let s = HealthSnooze().snoozing(w, .week, now: DateFormats.isoDay.date(from: "2026-11-08")!)
        var changed = w; changed.detail = "b"
        #expect(s.hides(w, today: "2026-11-09") && !s.hides(changed, today: "2026-11-09"))
        // Перевірка забуває відкладення, що вже не діють: змінилось, зникло, минуло.
        #expect(s.pruned(for: [changed], today: "2026-11-09").entries.isEmpty)
        #expect(s.pruned(for: [], today: "2026-11-09").entries.isEmpty)
        #expect(s.pruned(for: [w], today: "2026-11-20").entries.isEmpty)
        #expect(s.pruned(for: [w], today: "2026-11-09") == s)
    }

    @Test func ignoringRunsAppendsOnceAndReverts() {
        let once = HealthCheck.ignoringRuns("*.zip")
        #expect(once.hasSuffix(".lebase/runs/\n.lebase/queue.json\n.lebase/stats.json\n.lebase/local.json\n.lebase/calendar-mac.json\n") && once.hasPrefix("*.zip\n"))
        #expect(HealthCheck.ignoringRuns(".lebase/runs/\n").hasSuffix("лише локально\n.lebase/queue.json\n.lebase/stats.json\n.lebase/local.json\n.lebase/calendar-mac.json\n"))
        #expect(HealthCheck.ignoringRuns(once) == once)
        #expect(HealthCheck.unignoringRuns(once) == "*.zip\n")
        #expect(HealthCheck.unignoringRuns(HealthCheck.ignoringRuns("")) == "")
    }

    @Test func gathersFromDisk() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("health-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var f = HealthFacts.gather(root: root)
        #expect(f.baseExists && !f.baseValid && !f.isGitRepo && !f.zvodkaSkill)
        for n in ["tasks.md", "index.md"] { try "x".write(to: root.appendingPathComponent(n), atomically: true, encoding: .utf8) }
        _ = try Shell.run(["git", "init", "-q"], cwd: root)
        // Імʼя в git config бази — його бачить той самий git, що комітить.
        _ = try Shell.run(["git", "config", "user.name", "Тест"], cwd: root)
        _ = try Shell.run(["git", "config", "user.email", "t@e.st"], cwd: root)
        f = HealthFacts.gather(root: root)
        #expect(f.baseValid && f.isGitRepo && !f.runsIgnored)
        #expect(f.gitIdentity && f.gitName == "Тест" && f.gitEmail == "t@e.st")
        #expect(!HealthFacts.gather(root: root.appendingPathComponent("nope")).baseExists)
    }
}
