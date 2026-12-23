import Foundation
import Testing
@testable import ZvodCore

@Suite struct ModulesTests {
    @Test func globs() {
        #expect(ModuleAPI.glob("english/**", "english/words.md"))
        #expect(ModuleAPI.glob("english/**", "english/a/b.md"))
        #expect(ModuleAPI.glob("english/*.md", "english/words.md"))
        #expect(!ModuleAPI.glob("english/*.md", "english/a/b.md"))
        #expect(!ModuleAPI.glob("english/**", "englishx/words.md"))
        #expect(ModuleAPI.glob("tasks.md", "tasks.md"))
        #expect(ModuleAPI.glob("**/*.md", "people/x.md"))
    }

    @Test func allowedNeverPrivateOrOutside() {
        let p = ["**"]
        #expect(ModuleAPI.allowed("people/x.md", patterns: p))
        #expect(!ModuleAPI.allowed("me/med/notes.md", patterns: p))
        #expect(!ModuleAPI.allowed("../secret", patterns: p))
        #expect(!ModuleAPI.allowed("/etc/passwd", patterns: p))
        #expect(!ModuleAPI.allowed(".git/config", patterns: p))
        #expect(!ModuleAPI.allowed("tasks.md", patterns: ["english/**"]))
    }

    @Test func listAndSettings() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mod-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = ModuleAPI.dir(root).appendingPathComponent("english")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try """
        {"id": "english", "name": "Англійська", "version": 3, "apiVersion": 1, "placement": {"tab": true, "today": true},
         "reads": ["english/**"], "writes": ["english/**"], "panel": "panel.html", "widget": "widget.html",
         "settings": [{"key": "perDay", "title": "Слів на день", "type": "number", "default": 10},
                      {"key": "voice", "title": "Вимова", "type": "bool", "default": false}]}
        """.write(to: dir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(at: ModuleAPI.dir(root).appendingPathComponent("broken"), withIntermediateDirectories: true)
        let l = ModuleAPI.list(lebase: root)
        #expect(l.map(\.folder) == ["broken", "english"])
        #expect(l[0].manifest == nil && l[0].error != nil)
        let m = try #require(l[1].manifest)
        #expect(m.problems(folder: "english").isEmpty)
        #expect(ModuleAPI.settings(m, lebase: root) == ["perDay": .number(10), "voice": .bool(false)])
        try ModuleAPI.saveSettings(["perDay": .number(5)], module: "english", lebase: root)
        #expect(ModuleAPI.settings(m, lebase: root)["perDay"] == .number(5))
        var bad = m; bad.writes = ["me/med/**"]; bad.apiVersion = 99
        #expect(bad.problems(folder: "x").count == 3)
    }

    @Test func todayLayoutResolves() {
        let l = TodayLayout(blocks: [.init(id: "calendar"), .init(id: "module:gone"), .init(id: "focus", size: "L", hidden: true)])
        let r = l.resolved(widgets: ["english"])
        #expect(r.map(\.id) == ["calendar", "focus", "tails", "agent", "inbox", "meetings", "board", "module:english"])
        #expect(r[1].hidden && r[1].size == "L")
        #expect(r.last?.moduleId == "english")
    }

    @Test func todayLayoutsPickByDayAndFocus() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let sat = cal.date(from: DateComponents(year: 2026, month: 11, day: 7, hour: 10))!
        let mon = cal.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 10))!
        var l = TodayLayout()
        #expect(l.active(date: sat, focusOn: true, calendar: cal) == .weekdays)   // своїх макетів ще нема
        l.set(.weekend, [.init(id: "calendar")])
        l.set(.focus, [.init(id: "tails", size: "L")])
        #expect(l.active(date: sat, focusOn: false, calendar: cal) == .weekend)
        #expect(l.active(date: mon, focusOn: false, calendar: cal) == .weekdays)
        #expect(l.active(date: sat, focusOn: true, calendar: cal) == .focus)
        l.manual = "weekdays"
        #expect(l.active(date: sat, focusOn: true, calendar: cal) == .weekdays)
        #expect(l.resolved(widgets: [], kind: .weekend).first?.id == "calendar")
        let old = try JSONDecoder().decode(TodayLayout.self, from: Data(#"{"blocks":[{"id":"focus","size":"L","hidden":false}],"greeting":true,"composer":true}"#.utf8))
        #expect(old.weekend == nil && old.manual == nil && old.blocks.count == 1)
    }

    @Test func moduleSync() throws {
        #expect(ModuleSync.interval("15m") == 900 && ModuleSync.interval("1h") == 3600 && ModuleSync.interval("1d") == 86_400)
        #expect(ModuleSync.interval("5m") == 300 && ModuleSync.interval("1m") == 300)     // не частіше 5 хв
        #expect(ModuleSync.interval("manual") == nil && ModuleSync.interval(nil) == nil && ModuleSync.interval("x") == nil)
        let now = Date()
        #expect(ModuleSync.isDue(every: "1h", last: nil, now: now))
        #expect(!ModuleSync.isDue(every: "1h", last: now.addingTimeInterval(-1800), now: now))
        #expect(ModuleSync.isDue(every: "1h", last: now.addingTimeInterval(-3700), now: now))
        #expect(!ModuleSync.isDue(every: "manual", last: nil, now: now))
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id":"infra","name":"Інфра","version":1,"apiVersion":1,"placement":{},"reads":["infra/**"],"writes":["infra/**"],"sync":{"source":"mcp:grafana","every":"15m"}}"#.utf8))
        let p = ModuleSync.prompt(m)
        #expect(ModuleSync.moduleId(inPrompt: p) == "infra")
        #expect(p.contains("ЛИШЕ у infra/**") && p.contains("mcp:grafana"))
        #expect(ModuleSync.moduleId(inPrompt: "звичайна задача") == nil)
    }

    @Test func proposalRights() throws {
        func man(_ json: String) throws -> ModuleManifest { try JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8)) }
        let old = try man(#"{"id":"e","name":"E","version":1,"apiVersion":1,"placement":{},"reads":["english/**"],"writes":["english/**"]}"#)
        let same = try man(#"{"id":"e","name":"E","version":2,"apiVersion":1,"placement":{},"reads":["english/**"],"writes":["english/**"]}"#)
        let wider = try man(#"{"id":"e","name":"E","version":2,"apiVersion":1,"placement":{},"reads":["english/**","meetings/**"],"writes":["english/**"],"network":true}"#)
        #expect(ModuleProposal.rightsChanges(from: old, to: same).isEmpty)
        #expect(ModuleProposal.rightsChanges(from: old, to: wider) == ["читатиме ще: meetings/**", "мережа: будь-які адреси"])
        let now = Date()
        var p = ModuleProposal(moduleId: "e", request: "вимова", worktree: "/tmp/wt", branch: "lebase/module-e", fromVersion: 1, toVersion: 2)
        #expect(!p.isTrialActive(now: now) && !p.trialEnded(now: now))
        p.trialUntil = now.addingTimeInterval(60)
        #expect(p.isTrialActive(now: now) && !p.trialEnded(now: now))
        #expect(p.trialEnded(now: now.addingTimeInterval(120)))
        #expect(p.moduleFolder.path == "/tmp/wt/.lebase/modules/e")
        #expect(ModuleProposal.prompt(old, request: "x", worktree: "/tmp/wt").contains("ЛИШЕ в /tmp/wt/.lebase/modules/e/"))
    }

    @Test func moduleChatParse() {
        let r = ModuleChat.parse("""
        Зроблю модуль. Три питання, щоб не вгадувати:
        ?? Скільки слів на день? || 5 || 10 || 20
        ?? Коли нагадувати? || 9:00 || після збору || не треба
        """)
        #expect(r.body == "Зроблю модуль. Три питання, щоб не вгадувати:")
        #expect(r.questions.count == 2 && r.questions[0].options == ["5", "10", "20"] && r.questions[1].text == "Коли нагадувати?")
        #expect(r.plan == nil)
        let p = ModuleChat.parse("""
        Ось план:
        ```plan
        {"name": "Англійська", "rows": [{"label": "Дані", "value": "english/words.md"}]}
        ```
        Створити?
        """)
        #expect(p.plan?.name == "Англійська" && p.plan?.rows.first?.value == "english/words.md")
        #expect(p.body == "Ось план:\n\nСтворити?" && p.questions.isEmpty)
    }

    @Test func proposalRequestFromPrompt() throws {
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id":"e","name":"Англійська","version":3,"apiVersion":1,"placement":{},"reads":[],"writes":[]}"#.utf8))
        let p = ModuleProposal.prompt(m, request: "додай вимову", worktree: "/tmp/wt")
        #expect(ModuleProposal.request(fromPrompt: p) == "додай вимову")
        #expect(ModuleProposal.request(fromPrompt: "інше") == nil)
    }

    @Test func templatesForRole() {
        let t = ModuleTemplates.forRole("Тімлід").map(\.id)
        #expect(t.first == "one-on-one" && t.contains("pr-review") && t.contains("habits") && !t.contains("clients"))
        // План онбордингу бере перші 4 — для тімліда це всі шаблони його ролі.
        #expect(Array(t.prefix(4)) == ["one-on-one", "pr-review", "releases", "newcomer"])
        #expect(ModuleTemplates.forRole("Менеджер / ПМ").map(\.id).prefix(3) == ["one-on-one", "releases", "newcomer"])
        #expect(!ModuleTemplates.forRole("Розробник").map(\.id).contains("releases"))
        #expect(ModuleTemplates.forRole(nil).count == ModuleTemplates.all.count)
        #expect(ModuleTemplates.all[0].prompt.hasSuffix("[шаблон day-overview]"))
    }

    @Test func versionsGroup() {
        let v = ModuleVersions.group([
            ("a", "налаштування: сфери і джерела"),
            ("b", "модуль «Англійська»: v2 → v3 — додай вимову"),
            ("c", "агент 08.11: Зміни модуль"),
            ("d", "модуль «Англійська»: v1 → v2 — віджет на Сьогодні"),
            ("e", "пісочниця: вигадана база"),
        ], current: 3)
        #expect(v.map(\.version) == [3, 2, 1])
        #expect(v[0].sha == "a" && v[0].title == "додай вимову")
        #expect(v[1].sha == "c" && v[1].title == "віджет на Сьогодні")
        #expect(v[2].sha == "e" && v[2].title == "вигадана база")
    }

    /// 19.11: скіл — у вбудованому плагіні (`AgentPlugin`), не в базі.
    @Test func moduleSkillInPlugin() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("plugin-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(try AgentPlugin.install(at: dir))
        #expect(!(try AgentPlugin.install(at: dir)))
        let manifest = try Data(contentsOf: dir.appendingPathComponent(".claude-plugin/plugin.json"))
        let obj = try JSONSerialization.jsonObject(with: manifest) as? [String: Any]
        #expect(obj?["name"] as? String == "lebase")
        let t = try String(contentsOf: dir.appendingPathComponent("skills/lebase-module/SKILL.md"), encoding: .utf8)
        #expect(t.hasPrefix("---\nname: lebase-module\ndescription: "))
        #expect(t.contains("✎ Змінити") && t.contains("Відповідай людині українською") && t.contains("lebase-sf://") && t.contains("\"apiVersion\": \(ModuleAPI.version)"))
        #expect(AgentPlugin.moduleSkillRef == "lebase:lebase-module")
    }

    /// Стару копію в базі аппка прибирає, лише якщо сама її згенерувала.
    @Test func moduleSkillRemovedFromBase() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("skill-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let u = ModuleSkill.url(root)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "---\nname: lebase-module\n---\nмій власний текст\n".write(to: u, atomically: true, encoding: .utf8)
        #expect(!(try ModuleSkill.removeFromBase(lebase: root)))
        #expect(FileManager.default.fileExists(atPath: u.path))
        try ModuleSkill.text.write(to: u, atomically: true, encoding: .utf8)
        #expect(try ModuleSkill.removeFromBase(lebase: root))
        #expect(!FileManager.default.fileExists(atPath: u.deletingLastPathComponent().path))
        #expect(!(try ModuleSkill.removeFromBase(lebase: root)))
    }

    @Test func changeCard() throws {
        let c = ModuleProposal.card(from: """
        Зробив.
        ```change
        {"title": "Під словом — вимова", "added": ["вимова", "робочі слова першими"], "notes": ["емодзі замість іконки"]}
        ```
        """)
        #expect(c == .init(title: "Під словом — вимова", added: ["вимова", "робочі слова першими"], notes: ["емодзі замість іконки"]))
        let f = ModuleProposal.card(from: "**Додав квіз.**\n- картка\n- вписати\n- мікс\n- ще")
        #expect(f?.title == "Додав квіз." && f?.added.count == 3 && f?.notes.isEmpty == true)
        var p = ModuleProposal(moduleId: "h", request: "", worktree: "/w", branch: "b", fromVersion: 1, toVersion: 2)
        p.files = ["widget.html", "manifest.json"]
        #expect(p.isWidgetOnly)
        p.files = ["panel.html", "widget.html"]
        #expect(!p.isWidgetOnly)
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id":"h","name":"Звички","version":1,"apiVersion":1,"placement":{},"reads":[],"writes":[]}"#.utf8))
        #expect(ModuleProposal.followUp(m, request: "менший", worktree: "/w", toVersion: 2).contains("лишай 2"))
    }

    /// Ліміт посеред допрацювання ставав назвою версії, а картка показувала лише останню правку.
    @Test func proposalRoundsAccumulateAndSkipFailures() {
        #expect(ModuleProposal.roundSummary("You've hit your 5-hour limit · resets 7pm (Europe/Oslo)", failed: false) == nil)
        #expect(ModuleProposal.roundSummary("Зробив реліз", failed: true) == nil)
        #expect(ModuleProposal.roundSummary("  ", failed: false) == nil)
        #expect(ModuleProposal.roundSummary("Зробив реліз\n", failed: false) == "Зробив реліз")

        let r1 = "Готово.\n```change\n{\"title\": \"Ревʼю по задачах\", \"added\": [\"групи по задачах\", \"мої PR зверху\"], \"notes\": [\"емодзі\"]}\n```"
        let r2 = "Ще.\n```change\n{\"title\": \"Реліз і фільтр\", \"added\": [\"чип релізу\", \"мої PR зверху\"], \"notes\": []}\n```"
        var rounds = ModuleProposal.accumulate([], round: r1)
        rounds = ModuleProposal.accumulate(rounds, round: nil)          // впалий хід — нічого не додає
        rounds = ModuleProposal.accumulate(rounds, round: r2)
        #expect(rounds == [r1, r2])
        let c = ModuleProposal.combinedCard(rounds)
        #expect(c?.title == "Ревʼю по задачах · і ще 1 правка")
        #expect(c?.added == ["групи по задачах", "мої PR зверху", "чип релізу"])
        #expect(c?.notes == [])
        var p = ModuleProposal(moduleId: "cr", request: "", worktree: "/w", branch: "b", fromVersion: 1, toVersion: 2, summary: r2)
        #expect(p.rounds == [r2])           // старий запис — лише summary
        p.summaries = rounds
        #expect(p.combinedCard == c)
        #expect(p.fullSummary == "Готово.\n\n---\n\nЩе.")
        #expect(ModuleProposal.combinedCard([r1]) == ModuleProposal.card(from: r1))
    }

    @Test func fixAllRequest() {
        let r = ModuleProposal.fixAllRequest([" Дати релізів — з Jira? ", "", "Пріоритет можна сховати"])
        #expect(r.contains("1. Дати релізів — з Jira?\n2. Пріоритет можна сховати"))
        #expect(!r.contains("3."))
        #expect(r.contains("найпростіший варіант"))
    }
}
