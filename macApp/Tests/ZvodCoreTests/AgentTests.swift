import Testing
import Foundation
@testable import ZvodCore

private func tempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct AgentStreamTests {
    @Test func parsesInitTextToolAndResult() {
        let initLine = #"{"type":"system","subtype":"init","cwd":"/x","session_id":"s-1","tools":["Bash"]}"#
        #expect(AgentEvent.parse(line: initLine) == .started(sessionId: "s-1"))

        let text = #"{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Читаю tasks.md"}]}}"#
        #expect(AgentEvent.parse(line: text) == .text("Читаю tasks.md"))

        let tool = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/Users/x/lebase/tasks.md"}}]}}"#
        #expect(AgentEvent.parse(line: tool) == .toolUse(name: "Read", summary: "Read tasks.md"))

        let bash = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"git status\n--short"}}]}}"#
        #expect(AgentEvent.parse(line: bash) == .toolUse(name: "Bash", summary: "Bash git status --short"))

        let toolResult = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","content":"ok","is_error":true}]}}"#
        #expect(AgentEvent.parse(line: toolResult) == .toolResult(isError: true))

        let result = #"{"type":"result","subtype":"success","is_error":false,"result":"Готово.\nЩо з Левчуком?","session_id":"s-1","total_cost_usd":0.7,"num_turns":3,"duration_ms":2528}"#
        guard case .result(let r)? = AgentEvent.parse(line: result) else { Issue.record("not a result"); return }
        #expect(r.success)
        #expect(r.sessionId == "s-1")
        #expect(r.costUSD == 0.7)
        #expect(r.turns == 3)
        #expect(r.looksLikeQuestion)

        #expect(AgentEvent.parse(line: "not json") == nil)
        #expect(AgentEvent.parse(line: #"{"type":"rate_limit_event"}"#) == .other(type: "rate_limit_event"))
    }

    @Test func errorResult() {
        let line = #"{"type":"result","subtype":"error_max_turns","is_error":true,"result":"","session_id":"s"}"#
        guard case .result(let r)? = AgentEvent.parse(line: line) else { Issue.record("not a result"); return }
        #expect(!r.success)
        #expect(r.subtype == "error_max_turns")
        #expect(!r.looksLikeQuestion)
    }

    @Test func errorTextFromErrorsArray() {
        let line = #"{"type":"result","subtype":"error_during_execution","is_error":true,"num_turns":0,"session_id":"s","errors":["No conversation found with session ID: s"]}"#
        guard case .result(let r)? = AgentEvent.parse(line: line) else { Issue.record("not a result"); return }
        #expect(!r.success)
        #expect(r.text == "No conversation found with session ID: s")
        #expect(r.turns == 0)
    }
}

@Suite struct AgentRunsTests {
    @Test func roundTripAndHistory() throws {
        let lebase = try tempDir()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var rec = AgentRunRecord(id: AgentRuns.makeId(kind: .zvodka, now: now), kind: .zvodka, startedAt: now, endedAt: nil,
                                 status: .running, sessionId: nil, resultText: nil, costUSD: nil, turns: nil, changedFiles: [], committed: nil)
        let url = try AgentRuns.begin(rec, lebase: lebase)
        #expect(url.lastPathComponent.hasSuffix("-zvodka.jsonl"))
        AgentRuns.append(line: #"{"type":"system","subtype":"init","session_id":"s-9"}"#, to: url)
        AgentRuns.append(line: #"{"type":"assistant","message":{"content":[{"type":"text","text":"привіт"}]}}"#, to: url)

        // Обірваний запуск читається як stopped.
        #expect(AgentRuns.list(lebase: lebase).first?.status == .stopped)

        rec.status = .question
        rec.sessionId = "s-9"
        rec.endedAt = now.addingTimeInterval(65)
        rec.resultText = "Що далі?"
        rec.changedFiles = ["tasks.md"]
        try AgentRuns.end(rec, lebase: lebase)

        let listed = AgentRuns.list(lebase: lebase)
        #expect(listed.count == 1)
        #expect(listed[0] == rec)
        #expect(listed[0].durationLabel == "1 хв 5 с")
        #expect(listed[0].canReply)

        let events = AgentRuns.events(url: url)
        #expect(events == [.started(sessionId: "s-9"), .text("привіт")])
    }

    /// Перший і останній рядки — шматками з обох кінців; рядки довші за шматок, порожні рядки, один рядок.
    @Test func edgeLinesReadsOnlyEnds() throws {
        let dir = try tempDir()
        let u = dir.appendingPathComponent("x.jsonl")
        func check(_ text: String, _ first: String?, _ last: String?, line: Int = #line) throws {
            try text.write(to: u, atomically: true, encoding: .utf8)
            for chunk in [1, 3, 7, 64 * 1024] {
                let e = AgentRuns.edgeLines(url: u, chunk: chunk)
                #expect(e?.first == first, "chunk \(chunk), line \(line)")
                #expect(e?.last == last, "chunk \(chunk), line \(line)")
            }
        }
        try check("", nil, nil)
        try check("\n\n", nil, nil)
        try check("header", "header", nil)
        try check("header\n", "header", nil)
        try check("\nheader\n\n", "header", nil)
        try check("header\nfooter", "header", "footer")
        try check("header\nmid\nдовгий футер — кирилиця\n\n", "header", "довгий футер — кирилиця")
        try check("h\n" + String(repeating: "x", count: 300) + "\nкінець\n", "h", "кінець")
        try check(String(repeating: "я", count: 200) + "\n" + String(repeating: "ж", count: 150), String(repeating: "я", count: 200), String(repeating: "ж", count: 150))
    }

    @Test func kindsAndPrompts() {
        #expect(AgentJobKind.zvodka.prompt == "/zvodka")
        #expect(AgentJobKind.zvodka.isZvodka)
        let t = AgentJobKind.task(text: "перевірити фіди", project: "shop")
        #expect(t.prompt.hasPrefix("Проєкт: shop. Задача від мене: перевірити фіди"))
        #expect(t.label == "перевірити фіди")
        #expect(AgentJobKind.reply(sessionId: "s", text: "так").resumeSessionId == "s")
        #expect(AgentJobKind.reply(sessionId: "s", text: "так").prompt == "так")
    }
}

@Suite struct RunChangesTests {
    @Test func diffIgnoresPreexistingDirtyFiles() {
        let before = [" M tasks.md", "?? inbox/old.md"]
        let after = [" M tasks.md", "?? inbox/old.md", " M index.md", "?? meetings/2026-11-02-x.md", " D people/a.md", "R  a.md -> b.md", "?? .lebase/runs/2026-11-02-1200-task.jsonl"]
        let d = RunChanges.diff(before: before, after: after)
        #expect(d.modified == ["index.md", "people/a.md", "b.md"])
        #expect(d.added == ["meetings/2026-11-02-x.md"])
        #expect(RunChanges.path("?? \"з пробілом.md\"") == "з пробілом.md")
    }

    @Test func gitRoundTrip() throws {
        let repo = try tempDir()
        func sh(_ a: [String]) throws { let r = try Shell.run(a, cwd: repo); #expect(r.ok, "\(a) → \(r.stderr)") }
        try sh(["git", "init", "-q"])
        try sh(["git", "config", "user.email", "t@t"]); try sh(["git", "config", "user.name", "t"])
        try "a\n".write(to: repo.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        try sh(["git", "add", "."]); try sh(["git", "commit", "-qm", "init"])
        try "dirty\n".write(to: repo.appendingPathComponent("mine.md"), atomically: true, encoding: .utf8)   // було до запуску

        let before = try Git.porcelain(repo: repo)
        try "a\nb\n".write(to: repo.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        try "new\n".write(to: repo.appendingPathComponent("note.md"), atomically: true, encoding: .utf8)

        let c = try Git.changes(since: before, repo: repo)
        #expect(c.modified == ["tasks.md"])
        #expect(c.added == ["note.md"])
        #expect(c.diffStat.contains("tasks.md"))
        #expect(c.diffStat.contains("note.md (новий)"))

        try Git.discard(c, repo: repo)
        #expect(try String(contentsOf: repo.appendingPathComponent("tasks.md"), encoding: .utf8) == "a\n")
        #expect(!FileManager.default.fileExists(atPath: repo.appendingPathComponent("note.md").path))
        #expect(FileManager.default.fileExists(atPath: repo.appendingPathComponent("mine.md").path))
    }
}

@Suite struct LaunchAgentTests {
    @Test func parseTimes() {
        #expect(ZvodkaSchedule.parseTimes("9:00, 13:30; 18 abc 25:00 7:61") == ["09:00", "13:30", "18:00"])
    }

    @Test func plist() {
        let s = ZvodkaSchedule(enabled: true, times: ["09:00", "13:30"], weekdaysOnly: true)
        let p = LaunchAgent.plist(schedule: s, appBundle: URL(fileURLWithPath: "/Users/x/zvod/.build/Lebase.app"))
        #expect(p.contains("<string>dev.letrams.lebase.zvodka</string>"))
        #expect(p.contains("<string>/Users/x/zvod/.build/Lebase.app</string>"))
        #expect(p.contains("<string>lebase://run/zvodka</string>"))
        #expect(p.components(separatedBy: "<key>Hour</key>").count - 1 == 10)   // 2 часи × 5 днів
        #expect(p.contains("<key>Minute</key><integer>30</integer>"))
        #expect(!p.contains("<key>Weekday</key><integer>0</integer>"))
        #expect((try? PropertyListSerialization.propertyList(from: p.data(using: .utf8)!, format: nil)) != nil)
    }
}
