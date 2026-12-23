import Foundation
import Testing
@testable import ZvodCore

@Suite struct ModuleSyncLogTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func man(_ json: String = #"{"id":"infra","name":"Інфра","version":1,"apiVersion":1,"placement":{},"reads":["infra/**"],"writes":["infra/**"],"sync":{"source":"mcp:grafana","every":"15m","keep":"30d"}}"#) throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8))
    }

    @Test func choicesAndOptions() {
        #expect(ModuleSync.choices.map(\.0) == ["5m", "15m", "1h", "manual"])
        #expect(ModuleSync.options(current: "15m").count == 4)
        let o = ModuleSync.options(current: "3h")
        #expect(o.map(\.0) == ["5m", "15m", "1h", "3h", "manual"] && o[3].1 == "3 год")
        #expect(ModuleSync.options(current: "zzz").count == 4)
    }

    @Test func errorPolicy() {
        #expect(ModuleSync.ErrorPolicy.parse(nil) == .init(retries: 3, notify: true))
        #expect(ModuleSync.ErrorPolicy.parse("retry3") == .init(retries: 3, notify: true))
        #expect(ModuleSync.ErrorPolicy.parse("retry2-silent") == .init(retries: 2, notify: false))
        #expect(ModuleSync.ErrorPolicy.parse("silent") == .init(retries: 0, notify: false))
        #expect(ModuleSync.ErrorPolicy(retries: 3, notify: false).raw == "retry3-silent")
        #expect(ModuleSync.ErrorPolicy.parse(ModuleSync.ErrorPolicy(retries: 0, notify: true).raw) == .init(retries: 0, notify: true))
    }

    @Test func keepInPrompt() throws {
        #expect(ModuleSync.keepDays("30d") == 30 && ModuleSync.keepDays("all") == nil && ModuleSync.keepDays(nil) == nil)
        let m = try man()
        #expect(ModuleSync.prompt(m).contains("останні 30 дн."))
        #expect(ModuleSync.prompt(m, keep: "7d").contains("останні 7 дн."))
        #expect(!ModuleSync.prompt(m, keep: "all").contains("останні"))
    }

    @Test func dueWithRetries() {
        let ok = ModuleSyncEntry(at: now.addingTimeInterval(-600), status: .ok)
        #expect(!ModuleSync.isDue(every: "15m", log: [ok], now: now))
        #expect(ModuleSync.isDue(every: "5m", log: [ok], now: now))
        let retry = ModuleSyncEntry(at: now.addingTimeInterval(-90), status: .retry)
        #expect(ModuleSync.isDue(every: "1h", log: [retry, ok], now: now))          // повтор через хвилину
        let err = ModuleSyncEntry(at: now.addingTimeInterval(-90), status: .error)
        #expect(!ModuleSync.isDue(every: "1h", log: [err, retry, ok], now: now))    // повтори вичерпано — за розкладом
        #expect(!ModuleSync.isDue(every: "manual", log: [], now: now))
        #expect(ModuleSync.failuresInRow([err, retry, ok]) == 2)
    }

    @Test func entryStatusAndVolume() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("msync-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("infra"), withIntermediateDirectories: true)
        try String(repeating: "x", count: 2048).write(to: root.appendingPathComponent("infra/metrics.md"), atomically: true, encoding: .utf8)
        let m = try man()
        var rec = AgentRunRecord(id: "r1", kind: .custom(prompt: ModuleSync.prompt(m)), startedAt: now.addingTimeInterval(-2), endedAt: now,
                                 status: .success, resultText: "оновлено 4 метрики\nдеталі", changedFiles: ["infra/metrics.md", "tasks.md"])
        let p = ModuleSync.ErrorPolicy(retries: 2, notify: true)
        let e = ModuleSyncLog.entry(from: rec, manifest: m, log: [], policy: p, scheduled: true, lebase: root)
        #expect(e.status == .ok && e.files == 1 && e.bytes == 2048 && e.note == "оновлено 4 метрики" && e.runId == "r1")
        #expect(e.volumeLabel == "1 файл · 2 КБ" && e.durationLabel == "2,0 с")
        rec.status = .error; rec.changedFiles = []
        let f1 = ModuleSyncLog.entry(from: rec, manifest: m, log: [e], policy: p, scheduled: true, lebase: root)
        #expect(f1.status == .retry && f1.volumeLabel == nil)
        let f2 = ModuleSyncLog.entry(from: rec, manifest: m, log: [f1, e], policy: p, scheduled: true, lebase: root)
        #expect(f2.status == .retry)
        let f3 = ModuleSyncLog.entry(from: rec, manifest: m, log: [f2, f1, e], policy: p, scheduled: true, lebase: root)
        #expect(f3.status == .error)
        #expect(ModuleSyncLog.entry(from: rec, manifest: m, log: [], policy: p, scheduled: false, lebase: root).status == .error)
    }

    @Test func logFileKeepsSevenDays() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("msync-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(ModuleSyncLog.url("infra", lebase: root).path.hasSuffix(".lebase/runs/module-sync/infra.jsonl"))
        try ModuleSyncLog.append(.init(at: now.addingTimeInterval(-8 * 86_400), status: .ok), module: "infra", lebase: root, now: now.addingTimeInterval(-8 * 86_400))
        try ModuleSyncLog.append(.init(at: now.addingTimeInterval(-3600), status: .ok, note: "a"), module: "infra", lebase: root, now: now)
        let all = try ModuleSyncLog.append(.init(at: now, status: .retry, note: "b"), module: "infra", lebase: root, now: now)
        #expect(all.map(\.note) == ["b", "a"])
        #expect(ModuleSyncLog.load("infra", lebase: root, now: now).map(\.note) == ["b", "a"])
        // журнал не потрапляє в історію запусків агента
        #expect(AgentRuns.list(lebase: root).isEmpty)
    }

    @Test func state() {
        let ok = ModuleSyncEntry(at: now.addingTimeInterval(-600), status: .ok, note: "4 метрики")
        var s = ModuleSyncState.make(log: [ok], every: "15m", paused: false, running: false, now: now)
        #expect(s.ok == true && !s.stale && s.dot == .ok && s.lastOkAt == ok.at)
        s = ModuleSyncState.make(log: [ok], every: "15m", paused: false, running: false, now: now.addingTimeInterval(7200))
        #expect(s.stale && s.dot == .stale)
        s = ModuleSyncState.make(log: [.init(at: now, status: .error, note: "502"), ok], every: "15m", paused: false, running: false, now: now)
        #expect(s.stale && s.note == "502" && s.ok == false && s.failures == 1 && s.lastOkAt == ok.at)
        s = ModuleSyncState.make(log: [.init(at: now, status: .error)], every: "15m", paused: true, running: false, now: now)
        #expect(!s.stale)
        s = ModuleSyncState.make(log: [], every: "15m", paused: false, running: true, now: now)
        #expect(s.dot == .running && (s.json["running"] as? Bool) == true && s.json["last"] == nil)
        #expect(ModuleSyncState.make(log: [], every: nil, paused: false, running: false, hasSync: false, now: now).dot == nil)
    }

    @Test func dataFilesAndCSV() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mdata-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("english/sub"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent("me/med"), withIntermediateDirectories: true)
        try "# Слова\n\n- serendipity — щаслива випадковість — what a serendipity\n- leverage — важіль, \"вплив\"\n".write(to: root.appendingPathComponent("english/words.md"), atomically: true, encoding: .utf8)
        try "# Прогрес\n\n- 2026-11-08 leverage знаю\n".write(to: root.appendingPathComponent("english/progress.md"), atomically: true, encoding: .utf8)
        try "x".write(to: root.appendingPathComponent("english/sub/a.md"), atomically: true, encoding: .utf8)
        try "x".write(to: root.appendingPathComponent("me/med/secret.md"), atomically: true, encoding: .utf8)
        let m = try man(#"{"id":"english","name":"Англійська","version":1,"apiVersion":1,"placement":{},"reads":["english/**"],"writes":["english/**","me/**"]}"#)
        let files = ModuleData.files(m, lebase: root)
        #expect(files == ["english/progress.md", "english/sub/a.md", "english/words.md"])
        #expect(ModuleData.folderLabel(try man(#"{"id":"e","name":"E","version":1,"apiVersion":1,"placement":{},"reads":[],"writes":["english/**","english/x/*.md"]}"#)) == "english/")
        #expect(ModuleData.staticPrefix("english/**") == "english" && ModuleData.staticPrefix("a/b.md") == "a/b.md" && ModuleData.staticPrefix("**/*.md") == "")
        let ex = try #require(ModuleData.csvExport(m, lebase: root))
        #expect(ex.name == "english-words.csv")
        #expect(ex.csv == "serendipity,щаслива випадковість,what a serendipity\nleverage,\"важіль, \"\"вплив\"\"\"\n")
        #expect(ModuleData.table(path: "t.md", text: "| a | b |\n|---|---|\n| 1 | 2 |\n") == [["a", "b"], ["1", "2"]])
        #expect(ModuleData.table(path: "t.json", text: #"[{"a":1,"b":"x"},{"a":2}]"#) == [["a", "b"], ["1", "x"], ["2", ""]])
        #expect(ModuleData.table(path: "t.md", text: "просто текст\n- один пункт\n") == nil)
        let plain = try man(#"{"id":"n","name":"N","version":1,"apiVersion":1,"placement":{},"reads":[],"writes":["english/progress.md"]}"#)
        #expect(ModuleData.files(plain, lebase: root) == ["english/progress.md"] && ModuleData.csvExport(plain, lebase: root) == nil)
    }
}
