import Foundation
import Testing
@testable import ZvodCore

@Suite struct LebaseConfigTests {
    @Test func spheresMergeFoundProjects() {
        OwnerSpheres.install()
        var c = LebaseConfig()
        c.upsert(.init(code: "work", title: "Робота", kind: "work", color: "#7AA7FF"))
        let s = c.spheres(found: [.work, .pd, .shop, ProjectCode("home")])
        #expect(s.map(\.code) == ["work", "shop", "home"])
        #expect(s[0].title == "Робота")
        #expect(s[1].title == "Shop" && s[1].color == LebaseConfig.palette[1])
        #expect(s[2].title == "Home")
    }

    @Test func roundTripAndTolerantDecode() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cfg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(LebaseConfig.load(lebase: root) == LebaseConfig())
        var c = LebaseConfig(about: .init(role: "Тімлід", text: "веду команду", formal: false))
        c.upsert(.init(code: "me", title: "Особисте", color: "#FBBF24", archived: "2026-11-02"))
        c.sources = [.init(name: "telegram", role: "chats", spheres: ["me"])]
        c.formatVersion = LebaseFormat.current   // save пише поточний формат
        try c.save(lebase: root)
        #expect(LebaseConfig.load(lebase: root) == c)
        try "{\"spheres\": []}".write(to: LebaseConfig.url(root), atomically: true, encoding: .utf8)
        #expect(LebaseConfig.load(lebase: root).sources.isEmpty)
    }

    @Test func boardHiddenStatuses() throws {
        var c = LebaseConfig()
        #expect(c.hiddenStatuses(board: "work") == ["Backlog"])
        // Засіяти лише борди з дампом і лише раз.
        let none = c.seedBoardsIfNeeded(present: [])
        #expect(!none)
        #expect(c.boards == nil)
        let seeded = c.seedBoardsIfNeeded(present: ["work", "shop"])
        #expect(seeded)
        #expect(c.hiddenStatuses(board: "work") == ["Backlog", "To Do", "Reopened"])
        #expect(!c.hiddenStatuses(board: "work").contains("INBOX"))
        #expect(c.hiddenStatuses(board: "shop") == ["Backlog"])
        c.boards = [.init(project: "work", hiddenStatuses: ["Backlog"])]
        let again = c.seedBoardsIfNeeded(present: ["work"])
        #expect(!again)
        #expect(c.hiddenStatuses(board: "work") == ["Backlog"])

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("cfg-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        c.formatVersion = LebaseFormat.current   // save пише поточний формат
        try c.save(lebase: root)
        let raw = try String(contentsOf: LebaseConfig.url(root), encoding: .utf8)
        #expect(raw.contains("\"hidden_statuses\""))
        #expect(LebaseConfig.load(lebase: root) == c)
    }

    @Test func aboutPrompt() {
        #expect(LebaseConfig.About().systemPrompt == nil)
        #expect(LebaseConfig.About(role: "Тімлід", text: "веду команду", formal: true).systemPrompt
                == "Моя роль: Тімлід. Про мене: веду команду Звертайся до мене на «ви».")
        #expect(LebaseConfig.About(language: "uk").systemPrompt == nil)
        #expect(LebaseConfig.About(language: "en").systemPrompt?.hasPrefix("Відповідай мені мовою: English.") == true)
        #expect(LebaseConfig.About(language: "en").languageTitle == "English")
    }

    @Test func parseMcpList() {
        let out = """
        Checking MCP server health…

        claude.ai Granola: https://mcp.granola.ai/mcp - ✔ Connected
        plugin:productivity:linear: https://mcp.linear.app/mcp (HTTP) - ! Needs authentication
        plugin:productivity:gmail:  (HTTP) - - Not configured
        plugin:telegram:telegram: bun run --cwd /x - y --silent start - ✘ Failed to connect — CONNECTION_CLOSED: Connection closed
        telegram: /Users/x/.config/telegram-mcp/serve.sh  - ✔ Connected
        """
        let s = McpServer.parseList(out)
        #expect(s.map(\.name) == ["claude.ai Granola", "plugin:productivity:linear", "plugin:productivity:gmail", "plugin:telegram:telegram", "telegram"])
        #expect(s.map(\.status) == [.connected, .needsAuth, .notConfigured, .failed, .connected])
        #expect(s[0].title == "Granola" && s[0].guessedRole == "meetings")
        #expect(s[1].title == "linear" && s[1].guessedRole == "tasks")
        #expect(s[4].guessedRole == "chats" && s[4].target == "/Users/x/.config/telegram-mcp/serve.sh")
    }

    @Test func sourceRoutesAndZvodkaPrefs() throws {
        let json = #"{"spheres": [], "sources": [{"name": "claude.ai Slack", "role": "chats", "spheres": [], "enabled": true, "#
            + ##""routes": [{"id": "1", "match": "#team-dev, #releases", "sphere": "work"}, {"id": "2", "match": "особисті повідомлення"}], "take": "mentions"}], "##
            + #""zvodka": {"look": ["tasks", "ideas"], "learn": true}}"#
        let c = try JSONDecoder().decode(LebaseConfig.self, from: Data(json.utf8))
        #expect(c.sources[0].routes?.count == 2 && c.sources[0].routes?[1].sphere == nil && c.sources[0].take == "mentions")
        #expect(c.zvodka?.lookResolved == ["tasks", "ideas"] && c.zvodka?.learn == true)
        #expect(LebaseConfig().zvodka?.lookResolved == nil && LebaseConfig.Zvodka().lookResolved == LebaseConfig.Zvodka.lookDefault)
        let old = try JSONDecoder().decode(LebaseConfig.self, from: Data(#"{"sources": [{"name": "x", "role": "chats", "spheres": [], "enabled": true}]}"#.utf8))
        #expect(old.sources[0].routes == nil && old.zvodka == nil)
    }

    @Test func mcpDedupe() {
        let l = McpServer.deduped([
            .init(name: "plugin:productivity:slack", target: "x", status: .needsAuth),
            .init(name: "claude.ai Slack", target: "y", status: .connected),
            .init(name: "claude.ai Notion", target: "z", status: .connected),
        ])
        #expect(l.map(\.name) == ["claude.ai Slack", "claude.ai Notion"])
    }

    @Test func scheduleLastSlot() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let s = ZvodkaSchedule(enabled: true, times: ["09:00", "13:30"], weekdaysOnly: true)
        let mon10 = cal.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 10))!
        #expect(s.lastSlot(before: mon10, calendar: cal) == cal.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 9)))
        let mon8 = cal.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 8))!
        #expect(s.lastSlot(before: mon8, calendar: cal) == cal.date(from: DateComponents(year: 2026, month: 11, day: 6, hour: 13, minute: 30)))
        #expect(ZvodkaSchedule(enabled: false, times: ["09:00"], weekdaysOnly: false).lastSlot(before: mon10, calendar: cal) == nil)
    }
}

@Suite struct WatcherNoiseTests {
    @Test func gitAndRunsAreNoise() {
        #expect(LebaseWatcher.onlyNoise(["/b/.git/index", "/b/.lebase/runs/x.jsonl"]))
        #expect(!LebaseWatcher.onlyNoise(["/b/.git/index", "/b/tasks.md"]))
        #expect(!LebaseWatcher.onlyNoise([]))
    }
}

@Suite struct ReplaceSpheresTests {
    @Test func archivesOldAndUnbindsSources() {
        var c = LebaseConfig()
        c.spheres = [.init(code: "work", title: "Work", color: "#7AA7FF"),
                     .init(code: "me", title: "Я", color: "#FF7A45"),
                     .init(code: "old", title: "Старе", color: "#FF7A45", archived: "2026-01-01")]
        c.sources = [.init(name: "slack", role: "chats", spheres: ["work"],
                           routes: [.init(match: "#dev", sphere: "work"), .init(match: "дм", sphere: "studio")])]
        c.replaceSpheres(with: [.init(code: "studio", title: "Студія", color: "#7AA7FF")], today: "2026-11-08")
        #expect(c.spheres.first { $0.code == "work" }?.archived == "2026-11-08")
        #expect(c.spheres.first { $0.code == "me" }?.isArchived == true)
        #expect(c.spheres.first { $0.code == "old" }?.archived == "2026-01-01")
        #expect(c.spheres.first { $0.code == "studio" }?.isArchived == false)
        #expect(c.sources[0].spheres.isEmpty)
        #expect(c.sources[0].routes?.map(\.sphere) == [nil, "studio"])
        #expect(c.spheres(found: [ProjectCode("work")]).filter { !$0.isArchived }.map(\.code) == ["studio"])
    }

    @Test func emptyPlanKeepsEverything() {
        var c = LebaseConfig()
        c.spheres = [.init(code: "me", title: "Я", color: "#FF7A45")]
        c.replaceSpheres(with: [], today: "2026-11-08")
        #expect(c.spheres.first?.isArchived == false)
    }
}

@Suite struct AboutSuggestionTests {
    @Test func parsesWrappedJson() {
        let s = AboutSuggestion.parse("Ось:\n```json\n{\"roles\": [\" Тімлід \", \"\"], \"text\": \"Веду команду Web.\", \"language\": \"de\"}\n```")
        #expect(s == AboutSuggestion(roles: ["Тімлід"], text: "Веду команду Web.", language: nil))
    }
    @Test func unknownIsEmpty() {
        let s = AboutSuggestion.parse("{\"roles\": null, \"text\": \"  \"}")
        #expect(s?.roles == nil && s?.text == nil)
        #expect(AboutSuggestion.parse("не знаю") == nil)
    }
    @Test func plural() {
        #expect(AboutContext.plural(23, "розмова", "розмови", "розмов") == "23 розмови")
        #expect(AboutContext.plural(11, "розмова", "розмови", "розмов") == "11 розмов")
        #expect(AboutContext.plural(21, "розмова", "розмови", "розмов") == "21 розмова")
    }
    @Test func gathersFromProfile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("about-\(UUID().uuidString)")
        let mem = dir.appendingPathComponent("projects/-x/memory")
        try FileManager.default.createDirectory(at: mem, withIntermediateDirectories: true)
        try "Я тімлід команди Web.".write(to: dir.appendingPathComponent("CLAUDE.md"), atomically: true, encoding: .utf8)
        try "- [x](x.md)".write(to: mem.appendingPathComponent("MEMORY.md"), atomically: true, encoding: .utf8)
        try "Відповідати українською".write(to: mem.appendingPathComponent("lang.md"), atomically: true, encoding: .utf8)
        let now = Date(timeIntervalSince1970: 2_000_000_000)
        let ms = { (d: Double) in Int((now.timeIntervalSince1970 - d * 86400) * 1000) }
        let lines = [
            "{\"display\":\"зроби ревʼю PR про оплату на сайті\",\"timestamp\":\(ms(1)),\"project\":\"/p/crm\",\"sessionId\":\"a\"}",
            "{\"display\":\"/exit\",\"timestamp\":\(ms(1)),\"project\":\"/p/crm\",\"sessionId\":\"a\"}",
            "{\"display\":\"напиши пост для блогу про SwiftUI\",\"timestamp\":\(ms(2)),\"project\":\"/p/blog\",\"sessionId\":\"b\"}",
            "{\"display\":\"старе, давно минуло і не рахується\",\"timestamp\":\(ms(60)),\"project\":\"/p/old\",\"sessionId\":\"c\"}",
        ]
        try lines.joined(separator: "\n").write(to: dir.appendingPathComponent("history.jsonl"), atomically: true, encoding: .utf8)
        let c = AboutContext.gather(dirs: [dir, dir], now: now)
        #expect(c.claudeMd == ["Я тімлід команди Web."])
        #expect(c.memories == ["Відповідати українською"])
        #expect(c.conversations == 2)
        #expect(c.prompts == ["зроби ревʼю PR про оплату на сайті", "напиши пост для блогу про SwiftUI"])
        #expect(Set(c.projects) == ["crm", "blog"])
        #expect(c.summary == "CLAUDE.md, пам'ять Claude і 2 розмови")
        #expect(c.sources.count == 3)
        #expect(AboutSuggestion.prompt(c, roles: ["Тімлід"]).contains("напиши пост для блогу"))
    }
}
