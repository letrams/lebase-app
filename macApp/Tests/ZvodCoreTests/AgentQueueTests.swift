import Foundation
import Testing
@testable import ZvodCore

private func tempBase() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-queue-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct AgentQueueTests {
    static let jobs: [AgentJobKind] = [
        .zvodka, .inbox, .priority,
        .task(text: "Відписати Олені «так»", project: "work"),
        .task(text: "без проєкту", project: nil),
        .custom(prompt: "[пропозиції inbox]\nрядок 2"),
        .reply(sessionId: "9d3a", text: "продовжуй"),
        .thread(threadId: "2026-11-08-x", title: "Тред", text: "що там?", prompt: "контекст…", sessionId: nil),
        .thread(threadId: "2026-11-08-y", title: "Тред 2", text: "і ще", prompt: "і ще", sessionId: "s1"),
        .moduleChange(moduleId: "english", worktree: "/tmp/wt", prompt: "зміни"),
        .moduleCreate(text: "трекер", prompt: "план", sessionId: nil, build: true),
    ]

    @Test func roundTripAllKinds() throws {
        let f = AgentQueueFile(running: [Self.jobs[7]], queue: Self.jobs, savedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let r = AgentQueueFile.decode(try f.encoded())
        #expect(r.error == nil && r.skipped == 0)
        #expect(r.file == f)
    }

    @Test func saveLoadAndEmptyRemovesFile() throws {
        let base = try tempBase()
        defer { try? FileManager.default.removeItem(at: base) }
        #expect(AgentQueueFile.load(lebase: base).file.isEmpty)   // файлу немає — порожня черга, без помилки
        #expect(AgentQueueFile.load(lebase: base).error == nil)
        let f = AgentQueueFile(queue: [.zvodka, .task(text: "x", project: "zvod")])
        try f.save(lebase: base)
        let url = AgentQueueFile.url(lebase: base)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(AgentQueueFile.load(lebase: base).file.queue == f.queue)
        try AgentQueueFile().save(lebase: base)
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func interruptedRunsGoFirst() {
        let f = AgentQueueFile(running: [.reply(sessionId: "s", text: "a")], queue: [.zvodka, .inbox, .zvodka])
        #expect(f.restored == [.reply(sessionId: "s", text: "a"), .zvodka, .inbox])   // збір — один
    }

    @Test func corruptFileGivesEmptyQueueAndIsKept() throws {
        let base = try tempBase()
        defer { try? FileManager.default.removeItem(at: base) }
        let url = AgentQueueFile.url(lebase: base)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "{\"queue\": [обірвано".write(to: url, atomically: true, encoding: .utf8)
        let r = AgentQueueFile.load(lebase: base)
        #expect(r.file.isEmpty)
        if case .corrupt = r.error {} else { Issue.record("очікували corrupt, маємо \(String(describing: r.error))") }
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(FileManager.default.fileExists(atPath: url.appendingPathExtension("bad").path))
        #expect(AgentQueueFile.decode(Data()).error != nil)
        #expect(AgentQueueFile.decode(Data("[1,2]".utf8)).error != nil)
    }

    @Test func unknownJobsAreSkippedOneByOne() {
        // Старий/новіший файл: без версії і saved_at, один вид невідомий, у задачі бракує поля.
        let json = """
        {"queue": [{"zvodka": {}}, {"teleport": {"to": "mars"}}, {"task": {"project": "x"}},
                   {"task": {"text": "лишилась", "project": null}}]}
        """
        let r = AgentQueueFile.decode(Data(json.utf8))
        #expect(r.error == nil)
        #expect(r.skipped == 2)
        #expect(r.file.queue == [.zvodka, .task(text: "лишилась", project: nil)])
        #expect(r.file.running.isEmpty)
    }

    @Test func newerVersionStillReads() {
        let r = AgentQueueFile.decode(Data(#"{"version": 9, "queue": [{"inbox": {}}]}"#.utf8))
        #expect(r.error == .newerVersion(9))
        #expect(r.file.queue == [.inbox])
    }

    @Test func move() {
        let q: [AgentJobKind] = [.zvodka, .inbox, .priority, .custom(prompt: "d")]
        #expect(AgentQueueFile.move(q, from: 3, to: 0) == [.custom(prompt: "d"), .zvodka, .inbox, .priority])
        #expect(AgentQueueFile.move(q, from: 0, to: 2) == [.inbox, .priority, .zvodka, .custom(prompt: "d")])
        #expect(AgentQueueFile.move(q, from: 1, to: 1) == q)
        #expect(AgentQueueFile.move(q, from: 5, to: 0) == q)
        #expect(AgentQueueFile.move(q, from: 0, to: 4) == q)
    }

    @Test func serviceFilesAreNotChanges() {
        let d = RunChanges.diff(before: [], after: ["?? .lebase/queue.json", "?? .lebase/queue.json.bad", " M tasks.md"])
        #expect(d.modified == ["tasks.md"] && d.added.isEmpty)
        #expect(LebaseWatcher.onlyNoise(["/b/.lebase/queue.json"]))
        #expect(!LebaseWatcher.onlyNoise(["/b/.lebase/priority.json"]))
        // ST-41a: зміна налаштувань Claude Code у базі — одразу перевірка стану аппки.
        let root = URL(fileURLWithPath: "/b")
        #expect(LebaseWatcher.touchesAgentConfig(["/b/tasks.md", "/b/.claude/settings.json"], root: root))
        #expect(LebaseWatcher.touchesAgentConfig(["/b/.claude/hooks/pre.sh"], root: root))
        #expect(LebaseWatcher.touchesAgentConfig(["/b/.mcp.json"], root: root))
        #expect(!LebaseWatcher.touchesAgentConfig(["/b/.claude/skills/zvodka/SKILL.md", "/b/tasks.md"], root: root))
        #expect(!LebaseWatcher.touchesAgentConfig(["/b/.claude/settings.jsonx", "/other/.mcp.json"], root: root))
    }
}

@Suite struct AgentConcurrencyTests {
    let zvodka = AgentJobKind.zvodka
    let sync = AgentJobKind.custom(prompt: ModuleSync.marker("code-review") + " онови")
    let sync2 = AgentJobKind.custom(prompt: ModuleSync.marker("english") + " онови")
    func thread(_ id: String) -> AgentJobKind { .thread(threadId: id, title: id, text: id, prompt: id, sessionId: nil) }

    @Test func syncRunsAlongsideZvodka() {
        #expect(sync.syncModuleId == "code-review")
        #expect(AgentConcurrency.canStart(sync, running: [zvodka], limit: 3))
        #expect(AgentConcurrency.canStart(zvodka, running: [sync], limit: 3))
        #expect(!AgentConcurrency.canStart(sync, running: [zvodka, sync], limit: 3))   // той самий модуль — ні
        #expect(AgentConcurrency.canStart(sync2, running: [zvodka, sync], limit: 3))
        #expect(!AgentConcurrency.canStart(sync2, running: [zvodka, sync, thread("a")], limit: 3))   // межа
    }

    @Test func threadsAndExclusive() {
        #expect(AgentConcurrency.canStart(thread("b"), running: [thread("a"), sync], limit: 3))
        #expect(!AgentConcurrency.canStart(thread("a"), running: [thread("a")], limit: 3))
        #expect(!AgentConcurrency.canStart(thread("a"), running: [zvodka], limit: 3))
        #expect(!AgentConcurrency.canStart(zvodka, running: [thread("a")], limit: 3))
        #expect(!AgentConcurrency.canStart(.inbox, running: [zvodka], limit: 3))
        #expect(!AgentConcurrency.canStart(sync, running: [zvodka], limit: 1))   // без автокоміту — по одному
        #expect(AgentConcurrency.mayPass(sync) && !AgentConcurrency.mayPass(thread("a")))
    }
}
