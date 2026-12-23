import Foundation
import Testing
@testable import ZvodCore

/// Вбудований скіл Збору (20.11, SET-04d) і налаштування Збору в онбордингу (ONB-08a).
@Suite struct ZvodkaSkillTests {
    @Test func builtinSkillCarriesAppFormat() {
        let t = ZvodkaSkill.text
        #expect(t.hasPrefix("---\nname: zvodka\n"))
        #expect(t.contains(ZvodkaRuns.progressMarker), "рядок прогресу — той, що читає аппка")
        #expect(t.contains(".lebase/zvodka/<YYYY-MM-DD-HHmm>.json") && t.contains("\"findings\"") && t.contains("task_source"))
        #expect(t.contains(AgentJobKind.priorityCore), "порада — той самий текст, що й «Перерахувати»")
        #expect(!t.contains("Більше нічого в базі не змінюй"), "хвіст окремого запуску в скіл не потрапляє")
        #expect(t.contains(ZvodkaSkill.statePath) && t.contains("jira-dump"))
        for item in LebaseConfig.Zvodka.lookAll { #expect(t.contains("`\(item.id)`")) }
        #expect(AgentPlugin.files["skills/zvodka/SKILL.md"] == t)
    }

    @Test func commandAndOwnSkillVersion() {
        #expect(ZvodkaSkill.command(ownSkill: false, mode: "propose", trigger: "розклад") == "/lebase:zvodka режим=propose запуск=розклад")
        #expect(ZvodkaSkill.command(ownSkill: true, mode: "auto", trigger: "вручну") == "/zvodka режим=auto запуск=вручну")
        #expect(ZvodkaSkill.basedOn(ZvodkaSkill.copyForBase) == ZvodkaSkill.version)
        #expect(ZvodkaSkill.basedOn(ZvodkaSkill.text) == nil)
        #expect(ZvodkaSkill.basedOn("---\nname: zvodka\nbased_on: 3\n---\n") == 3)
        #expect(ZvodkaSkillPrompts.adapt().contains("based_on: \(ZvodkaSkill.version)"))
        #expect(AgentConnectors.scope(for: .custom(prompt: ZvodkaSkillPrompts.edit("x")), collect: [], moduleSources: nil) == .none)
    }

    @Test func healthNoLongerBlocksWithoutOwnSkill() {
        var f = HealthFacts(); f.baseExists = true; f.baseValid = true
        let items = HealthCheck.evaluate(f)
        #expect(items.first { $0.id == "zvodka" }?.level == .ok)
        f.zvodkaSkill = true; f.zvodkaBasedOn = 1; f.zvodkaWritesRuns = false
        let own = HealthCheck.evaluate(f)
        #expect(own.first { $0.id == "zvodka-format" }?.fix == .adaptZvodka)
        #expect(own.first { $0.id == "zvodka" }?.title == "Збір іде за твоїм скілом")
    }

    @Test func lookByRole() {
        #expect(LebaseConfig.Zvodka.look(forRole: "Тімлід") == ["agreements", "waiting", "blockers", "deadlines", "questions"])
        #expect(LebaseConfig.Zvodka.look(forRole: "Фрилансер").contains("invoices"))
        #expect(LebaseConfig.Zvodka.look(forRole: nil) == LebaseConfig.Zvodka.lookMinimal)
        #expect(LebaseConfig.Zvodka.look(forRole: "Дизайнер") == LebaseConfig.Zvodka.lookDefault)
        #expect(LebaseConfig.Zvodka.title("waiting") == "чекаю від інших")
    }
}

/// «Імпортувати…» у Лабораторії (SET-14): службові ключі не повертаються, конфіг бази — окремо.
@Suite struct SettingsImportTests {
    @Test func importableSkipsServiceKeys() throws {
        let d = SettingsExport.data(defaults: ["agentModel": "opus", "lebasePath": "/x", "SULastCheckTime": "t", "NSWindow": 1],
                                    config: ["spheres": []])!
        let i = try #require(SettingsExport.importable(d))
        #expect(i.defaults.keys.sorted() == ["agentModel"])
        #expect(i.config != nil)
        #expect(SettingsExport.importable(Data("[1]".utf8)) == nil)
    }
}

/// Синк бази (SET-05/05a, 20.11).
@Suite struct BaseSyncTests {
    @Test func modeAndRepo() {
        let cloud = URL(fileURLWithPath: "/Users/o/Library/Mobile Documents/com~apple~CloudDocs")
        #expect(BaseSync.mode(base: cloud.appendingPathComponent("Lebase"), remote: nil, iCloudRoot: cloud) == .icloud)
        #expect(BaseSync.mode(base: URL(fileURLWithPath: "/Users/o/notes"), remote: "git@github.com:olena/notes.git", iCloudRoot: cloud) == .github)
        #expect(BaseSync.mode(base: URL(fileURLWithPath: "/Users/o/notes"), remote: "/tmp/x.git", iCloudRoot: cloud) == .mac)
        #expect(BaseSync.githubRepo(remote: "https://github.com/olena/notes.git") == "olena/notes")
        #expect(BaseSync.githubRepo(remote: "https://gitlab.com/olena/notes.git") == nil)
        #expect(BaseSync.deviceCode(in: "! First copy your one-time code: 4F2A-91BC\nPress Enter") == "4F2A-91BC")
    }

    @Test func historyAndBlockers() {
        #expect(BaseSync.relation(localRoots: ["a"], remoteRoots: []) == .empty)
        #expect(BaseSync.relation(localRoots: ["a"], remoteRoots: ["a"]) == .same)
        #expect(BaseSync.relation(localRoots: ["a"], remoteRoots: ["b"]) == .different)
        #expect(BaseSync.moveBlocker(toICloud: true, iCloudOn: true, privateFiles: 3, busy: false)?.contains("приватній зоні") == true)
        #expect(BaseSync.moveBlocker(toICloud: true, iCloudOn: false, privateFiles: 0, busy: false) != nil)
        #expect(BaseSync.moveBlocker(toICloud: false, iCloudOn: false, privateFiles: 3, busy: false) == nil, "назад — можна завжди")
        #expect(BaseSync.hourlyDue(ahead: 2, lastPush: Date().addingTimeInterval(-3700)))
        #expect(!BaseSync.hourlyDue(ahead: 0, lastPush: nil))
    }

    @Test func pushEveryDefersWithoutForce() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        _ = try Shell.run(["git", "init", "-q"], cwd: dir)
        _ = try Shell.run(["git", "remote", "add", "origin", "/nonexistent/remote.git"], cwd: dir)
        #expect(Git.sync(repo: dir, every: .manual) == .deferred)
        #expect(Git.sync(repo: dir, every: .hour) == .deferred)
        #expect(Git.sync(repo: dir, online: false, every: .manual) == .offline)
    }
}

@Suite struct BaseSyncPrivateTests {
    @Test func privateCountFromDisk() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("priv-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("me/med/x"), withIntermediateDirectories: true)
        try "a".write(to: root.appendingPathComponent("me/med/a.md"), atomically: true, encoding: .utf8)
        try "b".write(to: root.appendingPathComponent("me/med/x/b.md"), atomically: true, encoding: .utf8)
        #expect(BaseSync.privateFileCount(root: root, paths: ["me/med"]) == 2)
        #expect(BaseSync.privateFileCount(root: root, paths: ["nope"]) == 0)
    }
}

/// Після переносу бази (SET-05a) черга і статистика не відтворюють стару теку.
@Suite struct MovedBaseWritesTests {
    @Test func noWritesIntoMissingBase() throws {
        let gone = FileManager.default.temporaryDirectory.appendingPathComponent("gone-\(UUID().uuidString)")
        try UsageStats().save(lebase: gone)
        #expect(!FileManager.default.fileExists(atPath: gone.path))
    }
}
