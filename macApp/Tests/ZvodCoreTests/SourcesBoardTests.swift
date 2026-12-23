import Foundation
import Testing
@testable import ZvodCore

@Suite struct SourcesBoardTests {
    let slack = McpServer(name: "claude.ai Slack", target: "https://mcp.slack.com", status: .connected)
    let gmail = McpServer(name: "claude.ai Gmail", target: "https://gmail", status: .needsAuth)
    let notion = McpServer(name: "claude.ai Notion", target: "https://notion", status: .connected)
    let linear = McpServer(name: "linear", target: "npx -y linear-mcp", status: .connected)

    func run(_ sources: [ZvodkaSource], findings: [ZvodkaFinding] = []) -> ZvodkaRun {
        ZvodkaRun(started_at: "2026-11-17T10:38:00+02:00", finished_at: "2026-11-17T10:40:00+02:00", sources: sources, findings: findings)
    }

    @Test func greenOnlyWhenLastRunRead() {
        let r = run([ZvodkaSource(id: "slack", title: "Slack", read: 14)])
        let b = SourcesBoard.build(servers: [slack, linear], checking: false, claudeFound: true, usesApiKey: false,
                                   bindings: [.init(name: "linear", role: "tasks")], scripts: [], lastRun: r)
        #expect(b.claude.map(\.id) == ["claude.ai Slack", "linear"])
        #expect(b.claude[0].state == .collecting)
        #expect(b.claude[0].lastLine == "14 нових")
        #expect(b.claude[1].state == .notReadYet)
        #expect(b.reading == 1 && b.total == 2)
    }

    @Test func matchByNameAndTails() {
        let r = run([ZvodkaSource(id: "tasks", title: "Linear", read: 3, name: "linear", tails: 3)])
        let b = SourcesBoard.build(servers: [linear], checking: false, claudeFound: true, usesApiKey: false,
                                   bindings: [.init(name: "linear", role: "tasks", custom: true)], scripts: [], lastRun: r)
        #expect(b.claude[0].state == .collecting)
        #expect(b.claude[0].lastLine == "3 нові → 3 у Хвости")
        #expect(b.claude[0].origin == "Claude Code · свій сервер")
    }

    /// Без запису в `sources[]` скіл пише коротку назву («Slack») — рядок усе одно «у зборі», а не «ще не читав».
    @Test func matchByShortName() {
        let build = { (name: String) in
            SourcesBoard.build(servers: [self.slack], checking: false, claudeFound: true, usesApiKey: false, bindings: [], scripts: [],
                               lastRun: self.run([ZvodkaSource(id: "slack", title: "Slack", read: 0, name: name)])).claude[0].state
        }
        #expect(build("Slack") == .collecting)
        #expect(build("slack") == .collecting)
        #expect(build("folder:/x/slack") == .notReadYet, "папка — інше джерело")
        #expect(build("claude.ai Slack Test") == .notReadYet, "повна назва іншого сервера")
    }

    @Test func tailsFromFindings() {
        let f = [ZvodkaFinding(id: "1", kind: .task, project: "work", title: "Реліз 2.4", source: "Slack · #releases · 10:12", status: .accepted),
                 ZvodkaFinding(id: "2", kind: .inbox, title: "Файли", source: "Slack · #design · 09:40")]
        let r = run([ZvodkaSource(id: "slack", title: "Slack", read: 14)], findings: f)
        let b = SourcesBoard.build(servers: [slack], checking: false, claudeFound: true, usesApiKey: false, bindings: [], scripts: [], lastRun: r)
        #expect(b.claude[0].lastLine == "14 нових → 1 у Хвости")
        let found = SourcesBoard.findings(for: b.claude[0], in: r)
        #expect(found.count == 2)
        #expect(SourcesBoard.outcome(found[0]) == "у Хвостах")
        #expect(SourcesBoard.outcome(found[1]) == "чекає")
    }

    @Test func problemsAndOthers() {
        let b = SourcesBoard.build(servers: [slack, gmail, notion], checking: false, claudeFound: true, usesApiKey: false,
                                   bindings: [.init(name: "claude.ai Gmail", role: "mail")], scripts: [], lastRun: nil)
        // Notion — роль «нотатки», без запису в конфігу Збір його не читає.
        #expect(b.others.map(\.id) == ["claude.ai Notion"])
        #expect(b.claude.first { $0.id == "claude.ai Gmail" }?.state == .needsLogin)
        #expect(b.problems.map(\.problemText) == ["Gmail — треба увійти в claude.ai"])
        #expect(b.claude.first { $0.id == "claude.ai Slack" }?.lastLine == "збору ще не було")
    }

    @Test func apiKeyBanner() {
        let seen = McpServer.asAgentSees([slack, linear], usesApiKey: true)
        let b = SourcesBoard.build(servers: seen, checking: false, claudeFound: true, usesApiKey: true,
                                   bindings: [.init(name: "linear", role: "tasks")], scripts: [], lastRun: nil)
        #expect(b.banner == .apiKey)
        #expect(b.claude[0].state == .subscriptionOnly)
    }

    @Test func noClaudeKeepsBuiltinAndScripts() {
        let s = ScriptSource(id: "pf", name: "PeopleForce", version: 2, role: "calendar", every: "1d", ok: true,
                             at: Date(timeIntervalSince1970: 1_800_000_000), note: "3 записи")
        let b = SourcesBoard.build(servers: nil, checking: false, claudeFound: false, usesApiKey: false,
                                   bindings: [.init(name: "folder:~/Documents/Transcripts", role: "meetings")], scripts: [s], lastRun: nil)
        #expect(b.banner == .noClaude)
        #expect(b.claude.isEmpty)
        #expect(b.builtin.map(\.title) == ["Папка «Transcripts»"])
        #expect(b.builtin[0].state == .waitingClaude)
        #expect(b.script[0].state == .waitingClaude)
        #expect(b.script[0].origin == "модуль · щодня · v2")
    }

    @Test func scriptFailureAndOptOut() {
        let bad = ScriptSource(id: "grafana", name: "Grafana · алерти", version: 1, role: "other", every: "1h", ok: false,
                               at: Date(), note: "ключ не підходить (401)")
        let off = ScriptSource(id: "pf", name: "PeopleForce", version: 2, role: "calendar")
        let b = SourcesBoard.build(servers: [], checking: false, claudeFound: true, usesApiKey: false,
                                   bindings: [.init(name: "module:pf", role: "calendar", enabled: false)], scripts: [bad, off], lastRun: nil)
        #expect(b.script[0].state == .failed("ключ не підходить (401)"))
        #expect(b.problems.first?.problemText == "Grafana · алерти — скрипт упав: ключ не підходить (401)")
        #expect(b.script[1].state == .notCollected)
        #expect(b.total == 1)
    }

    @Test func scriptReadByRun() {
        let s = ScriptSource(id: "pf", name: "PeopleForce", version: 2, role: "calendar", ok: true, at: Date(), note: "3 записи")
        let r = run([ZvodkaSource(id: "pf", title: "PeopleForce", read: 3, name: "module:pf", tails: 1)])
        let b = SourcesBoard.build(servers: [], checking: false, claudeFound: true, usesApiKey: false, bindings: [], scripts: [s], lastRun: r)
        #expect(b.script[0].state == .collecting)
        #expect(b.script[0].lastLine == "3 нові → 1 у Хвости")
    }

    @Test func telegramFromLebaseIsBuiltin() {
        let tg = McpServer(name: "telegram", target: "/bin/sh -c export S=\"$(security find-generic-password -s app.lebase.telegram -a lebase -w)\"", status: .connected)
        let b = SourcesBoard.build(servers: [tg], checking: false, claudeFound: true, usesApiKey: false,
                                   bindings: [.init(name: "telegram", role: "chats", custom: true)], scripts: [], lastRun: nil)
        #expect(b.claude.isEmpty)
        #expect(b.builtin.map(\.title) == ["Telegram"])
    }

    @Test func emptyAndChecking() {
        #expect(SourcesBoard.build(servers: [], checking: false, claudeFound: true, usesApiKey: false, bindings: [], scripts: [], lastRun: nil).banner == .empty)
        let c = SourcesBoard.build(servers: nil, checking: true, claudeFound: true, usesApiKey: false, bindings: [], scripts: [], lastRun: nil)
        #expect(c.claudeList == .checking)
        #expect(c.banner == nil)
    }

    @Test func manifestSourceMark() throws {
        let json = #"{"id":"pf","name":"PeopleForce","version":2,"apiVersion":1,"placement":{},"reads":[],"writes":["pf/**"],"network":["api.peopleforce.io"],"sync":{"by":"script","every":"1d"},"source":{"role":"calendar","takes":"відпустки"}}"#
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8))
        let s = try #require(ScriptSource(m))
        #expect(s.role == "calendar" && s.takes == "відпустки")
        var plain = m; plain.source = nil
        #expect(ScriptSource(plain) == nil)
    }

    @Test func catalogKinds() {
        let tg = SourceCatalog.items.values.flatMap { $0 }.first { $0.match.contains("telegram") }
        if let tg { #expect(SourceKind.of(tg) == .builtin) }
        let folder = SourceCatalog.items.values.flatMap { $0 }.first { $0.kind == .folder }
        if let folder { #expect(SourceKind.of(folder) == .builtin) }
    }

    @Test func scriptBindingsAndFolders() {
        let s = ScriptSource(id: "pf", name: "PeopleForce", version: 2, role: "calendar")
        let add = SourcesBoard.missingScriptBindings(bindings: [], scripts: [s])
        #expect(add == [.init(name: "module:pf", role: "calendar", enabled: true)])
        #expect(SourcesBoard.missingScriptBindings(bindings: [.init(name: "module:pf", role: "calendar", enabled: false)], scripts: [s]).isEmpty)
        #expect(SourcesBoard.scriptFolders(bindings: add + [.init(name: "folder:~/x", role: "meetings")]) == [".lebase/modules/pf"])
    }

    @Test func kindTexts() {
        // Кожен вид має свій заголовок групи, бейдж і пояснення — без порожніх і без повторів.
        let all: [SourceKind] = [.claude, .builtin, .script]
        #expect(all.map(\.title) == ["Через Claude", "Вбудовані в Lebase", "Скрипти"])
        #expect(all.map(\.badge) == ["через Claude", "вбудоване", "скрипт"])
        for k in all { #expect(!k.about.isEmpty && !k.explain.isEmpty) }
        #expect(Set(all.map(\.about)).count == 3 && Set(all.map(\.explain)).count == 3)
        let connector = SourceCatalog.items.values.flatMap { $0 }.first { $0.kind == .connector || $0.kind == .mcp }
        if let connector { #expect(SourceKind.of(connector) == .claude) }
        // Jira (20.11) — вбудоване джерело в каталозі.
        let jira = SourceCatalog.items["tasks"]?.first { $0.kind == .builtin }
        #expect(jira.map(SourceKind.of) == .builtin)
    }

    @Test func stateLabelsAndTones() {
        let cases: [(SourceRow.State, String, String, Bool)] = [
            (.collecting, "у зборі", "green", false),
            (.notReadYet, "ще не читав", "faint", false),
            (.needsLogin, "треба увійти", "yellow", true),
            (.subscriptionOnly, "лише з підпискою", "yellow", true),
            (.failed("x"), "помилка", "red", true),
            (.notCollected, "не в зборі", "faint", false),
            (.waitingClaude, "чекає Claude Code", "yellow", false),
            (.slowStart, "не встиг", "yellow", false),
        ]
        for (s, label, tone, problem) in cases {
            #expect(s.label == label)
            #expect(s.tone == tone)
            #expect(s.isProblem == problem, "\(label)")
        }
    }

    @Test func problemTextVariants() {
        func row(_ kind: SourceKind, _ origin: String, _ s: SourceRow.State) -> SourceRow {
            SourceRow(id: "x", kind: kind, title: "Linear", origin: origin, role: "tasks", state: s, lastLine: "")
        }
        #expect(row(.claude, "Claude Code · свій сервер", .needsLogin).problemText == "Linear — треба увійти")
        #expect(row(.claude, "claude.ai · конектор", .subscriptionOnly).problemText == "Linear — лише з підпискою")
        #expect(row(.claude, "Claude Code · свій сервер", .failed(nil)).problemText == "Linear — не відповідає")
        #expect(row(.claude, "Claude Code · свій сервер", .failed("таймаут")).problemText == "Linear — таймаут")
        #expect(row(.script, "модуль", .failed(nil)).problemText == "Linear — скрипт упав")
        #expect(row(.claude, "claude.ai · конектор", .collecting).problemText == "Linear")
    }

    @Test func everyLabels() {
        #expect(SourcesBoard.everyLabel("manual") == "вручну")
        #expect(SourcesBoard.everyLabel("1D") == "щодня")
        #expect(SourcesBoard.everyLabel("1h") == "щогодини")
        #expect(SourcesBoard.everyLabel("30m") == "кожні 30 хв")
        #expect(SourcesBoard.everyLabel("1m") == "кожні 5 хв")   // не частіше minInterval
        #expect(SourcesBoard.everyLabel("6h") == "кожні 6 год")
        #expect(SourcesBoard.everyLabel("3d") == "раз на 3 дн.")
        #expect(SourcesBoard.everyLabel("щовівторка") == "щовівторка")   // не розібрано — як є
    }

    @Test func runTotals() {
        let f: [ZvodkaFinding] = [
            .init(id: "1", kind: .task, title: "a", status: .accepted),
            .init(id: "2", kind: .update, title: "b", status: .applied),
            .init(id: "3", kind: .close, title: "c", status: .rejected),   // відхилене не рахується
            .init(id: "4", kind: .question, title: "d"),                   // питання — не в Хвости
            .init(id: "5", kind: .inbox, title: "e"),
        ]
        let r = run([ZvodkaSource(id: "slack", title: "Slack", read: 14), ZvodkaSource(id: "mail", title: "Пошта", error: "вхід"),
                     ZvodkaSource(id: "tg", title: "Telegram", read: 6)], findings: f)
        let t = SourcesBoard.totals(r)
        #expect(t.read == 20 && t.tails == 2)
        #expect(SourcesBoard.totals(run([])) == (0, 0))
    }

    @Test func slowStartIsNotError() {
        // 17.11: Telegram у прогоні «pending» — «MCP-сервер telegram не підключився в цій сесії», а вхід у порядку.
        #expect(SourcesBoard.isSlowStart("MCP-сервер telegram не підключився в цій сесії"))
        #expect(!SourcesBoard.isSlowStart("401 Unauthorized"))
        var row = SourceRow(id: "telegram", kind: .builtin, title: "Telegram", origin: "вхід у Lebase", role: "chats", state: .notReadYet, lastLine: "")
        let r = ZvodkaRun(started_at: "2026-11-17T20:40:00+01:00", sources: [ZvodkaSource(id: "telegram", title: "Telegram", name: "telegram", error: "MCP-сервер telegram не підключився в цій сесії")])
        SourcesBoard.resolve(&row, serverStatus: .connected, run: r)
        #expect(row.state == .slowStart && !row.state.isProblem)
        SourcesBoard.resolve(&row, serverStatus: .connected, run: ZvodkaRun(started_at: "x", sources: [ZvodkaSource(id: "telegram", title: "Telegram", name: "telegram", error: "сесію скасовано")]))
        #expect(row.state == .failed("сесію скасовано"))
    }
}
