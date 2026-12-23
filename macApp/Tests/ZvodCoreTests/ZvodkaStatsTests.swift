import Foundation
import Testing
@testable import ZvodCore

@Suite struct ZvodkaStatsTests {
    let now = DateFormats.iso8601.date(from: "2026-11-08T20:00:00+02:00")!
    func at(_ s: String) -> Date { DateFormats.iso8601.date(from: s)! }

    func log(_ start: String, mins: Double = 2, status: AgentRunStatus = .success, cost: Double? = 1, text: String? = nil,
             skipped: Bool = false, trigger: ZvodkaTrigger? = .schedule) -> ZvodkaRunLog {
        let s = at(start)
        var r = AgentRunRecord(id: "\(start)-zvodka", kind: .zvodka, startedAt: s, endedAt: s.addingTimeInterval(mins * 60),
                               status: status, resultText: text, costUSD: cost, turns: 12)
        r.skipped = skipped ? true : nil
        r.trigger = trigger
        return ZvodkaRunLog(record: r, model: "claude-opus-5-5")
    }

    func finding(_ id: String, _ status: ZvodkaFinding.Status, source: String? = nil, kind: ZvodkaFinding.Kind = .task,
                 title: String = "x", edited: Bool? = nil) -> ZvodkaFinding {
        ZvodkaFinding(id: id, kind: kind, title: title == "x" ? "задача \(id)" : title, source: source, status: status, edited: edited)
    }

    @Test func runsCostAndOutcomes() {
        let logs = [
            log("2026-11-08T09:00:00+02:00", mins: 0, cost: 0, text: ZvodkaStats.skippedText, skipped: true),
            log("2026-11-07T19:06:00+02:00", mins: 1, cost: 0.5),
            log("2026-11-07T19:00:00+02:00", cost: 0.3),                       // без файлу збору — обірвався
            log("2026-11-07T14:30:00+02:00", status: .error, cost: nil, text: "Файлу claude не існує"),
            log("2026-11-06T11:10:00+02:00", status: .error, cost: nil, text: "OAuth session expired"),
            log("2026-10-20T09:00:00+02:00", cost: 5),                       // поза тижнем
        ]
        let zv = [(id: "2026-11-07-1906.json", run: ZvodkaRun(started_at: "2026-11-07T19:06:10+02:00",
                                                                findings: [finding("a", .accepted), finding("b", .proposed, kind: .question)]))]
        let s = ZvodkaStats.compute(logs: logs, zvodka: zv, tasks: nil, period: .week, now: now)
        #expect(s.runs == 5)
        #expect(s.ok == 1 && s.skipped == 1 && s.errors == 3)
        #expect(abs(s.cost - 0.8) < 0.0001)
        #expect(s.avgMinutes == 1)
        #expect(s.recent.first?.outcome == .skipped && s.recent.first?.cost == 0)
        #expect(s.recent[1].text == "знайшов 2: 1 хвіст · 1 питання")
        #expect(s.recent[2].noResult && s.recent[2].action == "Відкрити лог" && s.recent[2].text == "обірвався без результату")
        #expect(s.recent[3].action == "Вказати шлях…" && s.recent[3].text == "Claude Code не знайдено")
        #expect(s.recent[4].action == "Увійти знову")
        #expect(s.recent[1].model == "claude-opus-5-5" && s.recent[1].turns == 12)
        let month = ZvodkaStats.compute(logs: logs, zvodka: zv, tasks: nil, period: .month, now: now)
        #expect(month.runs == 6)
    }

    @Test func qualityBySourceKindAndNoise() {
        var f: [ZvodkaFinding] = []
        for i in 0..<4 { f.append(finding("slack:r\(i)", .rejected, source: "Slack · #releases · 1\(i):00")) }
        f.append(finding("slack:t", .accepted, source: "Slack · #team-dev · 16:42", edited: true))
        f.append(finding("telegram:-100:1", .accepted, source: "Telegram · Acme · 15:20"))
        f.append(finding("telegram:-100:2", .applied, source: "Telegram · Acme · 15:21", kind: .update))
        f.append(finding("m1", .rejected, source: "Міт «Product Sync» · 11:30"))
        f.append(finding("m2", .proposed, source: "Міт «Product Sync» · 11:30"))
        let zv = [(id: "2026-11-08-1800.json", run: ZvodkaRun(started_at: "2026-11-08T18:00:00+02:00", findings: f))]
        let s = ZvodkaStats.compute(logs: [], zvodka: zv, tasks: nil, period: .week, now: now)
        #expect(s.findings == 9 && s.accepted == 3 && s.rejected == 5 && s.edited == 1)
        let slack = s.sources.first { $0.id == "slack" }!
        #expect(slack.total == 5 && slack.accepted == 1 && slack.isLow)
        #expect(slack.noise == ZvodkaStats.Noise(channel: "#releases", rejected: 4))
        let tg = s.sources.first { $0.id == "telegram" }!
        #expect(tg.share == 1 && tg.noise == nil)
        #expect(s.sources.first { $0.id == "meetings" }?.total == 2)
        #expect(s.sources.first?.id == "slack")   // за кількістю
        #expect(s.kinds.first { $0.id == "update" }?.accepted == 1)
    }

    @Test func missedCountsManualTasksFromReadSources() {
        let tasks = TasksDocument(text: """
        ## Work
        - [ ] Ревʼю PR Андрія (07.11, Slack #code-review)
        - [ ] Задача від збору (07.11, Telegram Acme)
        - [ ] Своя думка (07.11, аппка)
        - [ ] Стара задача (10.10, Slack DM)
        - [ ] Пошта, якої Збір не читав (07.11, Gmail)
        """, now: now)
        let zv = [(id: "2026-11-07-1800.json", run: ZvodkaRun(started_at: "2026-11-07T18:00:00+02:00",
                                                                sources: [ZvodkaSource(id: "slack", title: "Slack"), ZvodkaSource(id: "telegram", title: "Telegram")],
                                                                findings: [finding("telegram:1", .accepted, title: "Задача від збору")]))]
        let s = ZvodkaStats.compute(logs: [], zvodka: zv, tasks: tasks, period: .week, now: now)
        #expect(s.missed == 1)
    }

    @Test func findingSourceAndChannel() {
        #expect(ZvodkaStats.sourceId(finding: finding("telegram:-1001234:5678", .proposed)) == "telegram")
        #expect(ZvodkaStats.sourceId(finding: finding("x1", .proposed, source: "Пошта · Acme · 12:02")) == "mail")
        #expect(ZvodkaStats.sourceId(finding: finding("github:318", .proposed, source: "GitHub · PR #318 · 14:10")) == "github")
        #expect(ZvodkaStats.channel(of: finding("a", .proposed, source: "Slack · #releases · 16:42")) == "#releases")
        #expect(ZvodkaStats.channel(of: finding("a", .proposed, source: "Slack · 16:42")) == nil)
    }

    @Test func periodLabel() {
        let i = ZvodkaStats.Period.week.interval(now: now)
        #expect(ZvodkaStats.label(i).hasPrefix("2–8 "))
    }

    @Test func modelFromLog() {
        let text = """
        {"type":"zvod_run","run":{}}
        {"type":"system","subtype":"init","session_id":"s","model":"claude-sonnet-5"}
        """
        #expect(ZvodkaRunLogs.model(inLog: text) == "claude-sonnet-5")
    }

    /// З файлу — шматками до першого збігу; рядок init на межі шматків, без переносу в кінці, кирилиця.
    @Test func modelFromLogFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-zmodel-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let u = dir.appendingPathComponent("a.jsonl")
        let initLine = #"{"type":"system","subtype":"init","session_id":"с","model":"claude-sonnet-5"}"#
        let hook = #"{"type":"system","subtype":"hook","note":"\"init\" тут не те"}"#
        for tail in ["\n" + String(repeating: "x", count: 500) + "\n", ""] {
            try ("{\"type\":\"zvod_run\",\"run\":{}}\n" + hook + "\n" + initLine + tail).write(to: u, atomically: true, encoding: .utf8)
            for chunk in [1, 7, 40, 64 * 1024] { #expect(ZvodkaRunLogs.model(inLogAt: u, chunk: chunk) == "claude-sonnet-5") }
        }
        try ("{\"type\":\"zvod_run\",\"run\":{}}\n" + hook).write(to: u, atomically: true, encoding: .utf8)
        #expect(ZvodkaRunLogs.model(inLogAt: u, chunk: 7) == nil)
    }

    @Test func runLogsRoundTripWithTriggerAndSkipped() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-zstats-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        var r = AgentRunRecord(id: AgentRuns.makeId(kind: .zvodka, now: now), kind: .zvodka, startedAt: now, endedAt: now,
                               status: .success, resultText: ZvodkaStats.skippedText, costUSD: 0)
        r.trigger = .manual; r.skipped = true
        _ = try AgentRuns.begin(r, lebase: dir)
        try AgentRuns.end(r, lebase: dir)
        let logs = ZvodkaRunLogs.load(lebase: dir, since: now.addingTimeInterval(-3600))
        #expect(logs.count == 1)
        #expect(logs.first?.record.trigger == .manual && logs.first?.record.skipped == true)
        #expect(ZvodkaRunLogs.load(lebase: dir, since: now.addingTimeInterval(60)).isEmpty)
    }
}

@Suite struct ZvodkaPrecheckTests {
    func base() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-pre-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("inbox"), withIntermediateDirectories: true)
        try "## Work\n- [ ] щось (01.11, аппка)\n".write(to: dir.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        return dir
    }

    @Test func mcpOrUnknownAlwaysRuns() throws {
        let dir = try base(); defer { try? FileManager.default.removeItem(at: dir) }
        let since = Date()
        #expect(ZvodkaPrecheck.verdict(lebase: dir, mcp: nil, folders: [], since: since) != .nothingNew)
        #expect(ZvodkaPrecheck.verdict(lebase: dir, mcp: ["telegram"], folders: [], since: since) != .nothingNew)
        #expect(ZvodkaPrecheck.verdict(lebase: dir, mcp: [], folders: [], since: nil) != .nothingNew)
    }

    @Test func localOnlyNothingNew() throws {
        let dir = try base(); defer { try? FileManager.default.removeItem(at: dir) }
        let folder = dir.appendingPathComponent("transcripts")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "old".write(to: folder.appendingPathComponent("a.md"), atomically: true, encoding: .utf8)
        let since = Date().addingTimeInterval(60)
        #expect(ZvodkaPrecheck.verdict(lebase: dir, mcp: [], folders: ["folder:transcripts"], since: since) == .nothingNew)
        // нове в папці
        let later = Date().addingTimeInterval(-60)
        #expect(ZvodkaPrecheck.verdict(lebase: dir, mcp: [], folders: ["folder:transcripts"], since: later) != .nothingNew)
    }

    @Test func inboxAndAgentTasksRun() throws {
        let dir = try base(); defer { try? FileManager.default.removeItem(at: dir) }
        let since = Date().addingTimeInterval(-60)
        try "нотатка".write(to: dir.appendingPathComponent("inbox/2026-11-08-1200-x.md"), atomically: true, encoding: .utf8)
        #expect(ZvodkaPrecheck.verdict(lebase: dir, mcp: [], folders: [], since: since) == .run("нове в inbox/"))
        try FileManager.default.removeItem(at: dir.appendingPathComponent("inbox/2026-11-08-1200-x.md"))
        try "## AI агенту\n- [ ] зроби щось (01.11, аппка)\n".write(to: dir.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        #expect(ZvodkaPrecheck.verdict(lebase: dir, mcp: [], folders: [], since: Date().addingTimeInterval(60)) == .run("є задачі в «AI агенту»"))
    }
}

@Suite struct ZvodkaLiveTests {
    @Test func chipsLightUpInOrder() {
        let tools = ["mcp__telegram__get_messages chat", "mcp__telegram__get_messages chat2", "mcp__claude_ai_Slack__slack_search q"]
        let chips = ZvodkaRuns.liveSources(tools: tools, enabled: ["telegram", "claude.ai Slack", "claude_ai_Gmail"])
        #expect(chips.map(\.id) == ["telegram", "slack", "mail"])
        #expect(chips.map(\.state) == [.done, .active, .pending])
        #expect(chips[0].calls == 2)
        let end = ZvodkaRuns.liveSources(tools: tools, enabled: [], finished: true)
        #expect(end.map(\.state) == [.done, .done])
        // Read / Bash — не джерела
        #expect(ZvodkaRuns.liveSources(tools: ["Read tasks.md", "Bash git status"], enabled: []).isEmpty)
    }

    @Test func findingSphereMove() {
        var f = ZvodkaFinding(id: "1", kind: .task, title: "Рахунок Acme")
        f.source = "Telegram · Acme@Менеджери · 11.11 10:46"
        #expect(f.canMoveSphere && f.ruleSource == "Telegram · Acme@Менеджери")
        f.source = "Slack · #releases"
        #expect(f.ruleSource == "Slack · #releases")
        f.status = .accepted
        #expect(!f.canMoveSphere)
        #expect(!ZvodkaFinding(id: "2", kind: .close, title: "x").canMoveSphere)
    }

    @Test func toolServersAreNotSources() {
        let tools = ["mcp__plugin_desktop-commander_desktop-commander__read_file x", "mcp__telegram__get_messages c", "mcp__linear__list_issues"]
        // desktop-commander — інструмент, не джерело; linear — лише якщо увімкнений як джерело.
        #expect(ZvodkaRuns.liveSources(tools: tools, enabled: ["telegram"]).map(\.id) == ["telegram"])
        #expect(ZvodkaRuns.liveSources(tools: tools, enabled: ["telegram", "linear"]).map(\.id) == ["telegram", "linear"])
    }

    @Test func editedOnlyWhenTextChanged() {
        let f = ZvodkaFinding(id: "1", kind: .task, title: "Рахунок Acme")
        #expect(f.accepting(text: "Рахунок Acme").edited == nil)
        #expect(f.accepting(text: " ").edited == nil)
        let e = f.accepting(text: "Рахунок Acme до пт")
        #expect(e.edited == true && e.title == "Рахунок Acme до пт")
        let u = ZvodkaFinding(id: "2", kind: .update, title: "реліз", comment: "реліз у пт").accepting(text: "реліз у чт")
        #expect(u.comment == "реліз у чт" && u.title == "реліз" && u.edited == true)
        let data = try! JSONEncoder().encode(f)
        #expect(!String(decoding: data, as: UTF8.self).contains("edited"))
    }
}
