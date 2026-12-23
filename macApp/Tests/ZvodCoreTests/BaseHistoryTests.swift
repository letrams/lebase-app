import Foundation
import Testing
@testable import ZvodCore

struct BaseHistoryTests {
    private func repo() throws -> (base: URL, home: String) {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("hist-\(UUID().uuidString)")
        let base = tmp.appendingPathComponent("Моя база")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try "# Задачі\n".write(to: base.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        for c in [["init", "-q"], ["add", "-A"], ["-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "-m", "старт"]] {
            _ = try Shell.run(["git"] + c, cwd: base)
        }
        return (base, tmp.appendingPathComponent("home").path)
    }

    private func log(_ base: URL) -> String { (try? Shell.run(["git", "log", "--format=%s"], cwd: base))?.stdout.trimmed ?? "" }

    @Test func externalizeKeepsHistoryAndInternalizeBringsItBack() throws {
        let (base, home) = try repo()
        #expect(BaseHistory.placement(base) == .inside)
        let dest = try BaseHistory.externalize(base, home: home)
        #expect(dest?.path.hasPrefix(home + "/Library/Application Support/Lebase/history/") == true)
        guard case .external = BaseHistory.placement(base) else { Issue.record("не винесено"); return }
        #expect(log(base) == "старт")   // git працює через вказівник
        // Перенос папки (як в iCloud) — вказівник абсолютний, історія на місці.
        let moved = base.deletingLastPathComponent().appendingPathComponent("iCloud копія")
        try FileManager.default.moveItem(at: base, to: moved)
        #expect(log(moved) == "старт")
        try BaseHistory.internalize(moved)
        #expect(BaseHistory.placement(moved) == .inside)
        #expect(log(moved) == "старт")
        #expect(try BaseHistory.externalize(moved, home: home) != nil)   // удруге — новий каталог «-2», не перезапис
    }

    @Test func missingPointerStartsLocalHistory() throws {
        let (base, home) = try repo()
        try FileManager.default.removeItem(at: base.appendingPathComponent(".git"))
        try "gitdir: /nowhere/else.git\n".write(to: base.appendingPathComponent(".git"), atomically: true, encoding: .utf8)
        guard case .missing = BaseHistory.placement(base) else { Issue.record("не missing"); return }
        #expect(BaseHistory.ensureLocal(base, home: home, git: "/usr/bin/git"))
        if case .external = BaseHistory.placement(base) {} else { Issue.record("немає своєї історії") }
    }

    @Test func pointerParsing() {
        let b = URL(fileURLWithPath: "/tmp/base")
        #expect(BaseHistory.pointer(in: "gitdir: /a/b.git\n", base: b)?.path == "/a/b.git")
        #expect(BaseHistory.pointer(in: "gitdir: .git.local\n", base: b)?.path == "/tmp/base/.git.local")
        #expect(BaseHistory.pointer(in: "щось інше", base: b) == nil)
    }

    @Test func timeMachineParse() {
        #expect(TimeMachineStatus.parse(destinations: "tmutil: No destinations configured.", latestbackup: "") == .off)
        #expect(TimeMachineStatus.parse(destinations: "Name : Backups\nKind : Local", latestbackup: "Failed to mount") == .on(last: nil))
        guard case .on(let d?) = TimeMachineStatus.parse(destinations: "Name : Backups", latestbackup: "/Volumes/.timemachine/x/2026-11-20-101500.backup") else {
            Issue.record("немає дати"); return
        }
        #expect(TimeMachineStatus.on(last: d).label(now: d.addingTimeInterval(7200)) == "Time Machine · 2 год тому")
        #expect(TimeMachineStatus.off.label().contains("вимкнено"))
    }

    @Test func iCloudConflictCopies() {
        let paths = ["tasks.md", "tasks 2.md", "inbox/ідея.md", "inbox/ідея 3.md", "notes 2.md", "projects/a/README.md"]
        #expect(ICloudSync.conflictCopies(in: paths) == ["inbox/ідея 3.md", "tasks 2.md"])   // «notes 2.md» — без оригіналу
        #expect(ICloudSync.size(41_000_000_000) == "41 ГБ")
        #expect(ICloudSync.size(850_000_000) == "850 МБ")
    }

    @Test func otherMacMessageAndOrigin() {
        let m = ICloudSync.otherMacMessage(["tasks.md", "inbox/a.md", "inbox/b.md", "inbox/c.md"])
        #expect(m == "зміни з іншого Mac · tasks.md, inbox/a.md, inbox/b.md і ще 1")
        let c = GitCommit(sha: "a", short: "a", date: Date(), subject: m, files: [])
        #expect(c.origin == .otherMac)
        #expect(ICloudSync.otherMacFiles([".gitignore", ".lebase/config.json", "tasks.md"]) == ["tasks.md"])
    }

    @Test func iCloudBannerStates() {
        var s = GitSyncState(ahead: 0, behind: 0, dirty: 0, lastCommit: nil, hasUpstream: false); s.hasRemote = false
        #expect(SyncBanner.resolve(s, branch: "main", online: true, pushFailures: 0, iCloud: true, cloud: .init(uploading: 3)) == .iCloudUploading(3))
        #expect(SyncBanner.resolve(s, branch: "main", online: true, pushFailures: 0, iCloud: true, cloud: .init(conflictCopies: ["tasks 2.md"])).action == "Об’єднати з агентом")
        #expect(SyncBanner.resolve(s, branch: "main", online: true, pushFailures: 0, iCloud: true, cloud: .init(off: true)) == .iCloudOff)
        #expect(SyncBanner.resolve(s, branch: "main", online: false, pushFailures: 0, iCloud: true, cloud: .init()) == .iCloudOffline)
        #expect(SyncBanner.resolve(s, branch: "main", online: true, pushFailures: 0, iCloud: true, cloud: .init()).text == "iCloud: усе оновлено")
        #expect(SyncBanner.iCloudUploading(3).text == "Вивантажую в iCloud 3 файли…")
    }

    @Test func timeMachineReminder() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(TimeMachineReminder.text(.off, now: now)?.contains("Time Machine вимкнено") == true)
        #expect(TimeMachineReminder.text(.on(last: now.addingTimeInterval(-9 * 86400)), now: now) == "Остання копія Time Machine — 9 днів тому")
        #expect(TimeMachineReminder.text(.on(last: now.addingTimeInterval(-86400)), now: now) == nil)
        #expect(TimeMachineReminder.due(laterUntil: now.addingTimeInterval(10), now: now) == false)
        #expect(TimeMachineReminder.due(laterUntil: nil, now: now))
    }
}
