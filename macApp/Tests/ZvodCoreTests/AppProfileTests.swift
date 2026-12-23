import Foundation
import Testing
@testable import ZvodCore

@Suite struct AppProfileTests {
    private func tempDir() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("appprofile-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private func plugin(_ root: URL, _ folder: String, name: String) throws {
        let d = root.appendingPathComponent("plugins/synced/acc_1/\(folder)/.claude-plugin")
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        try Data(#"{"name":"\#(name)","version":"1.0"}"#.utf8).write(to: d.appendingPathComponent("plugin.json"))
    }

    @Test func findsSyncedPluginsByManifestName() throws {
        let root = tempDir()
        try plugin(root, "8d52a3a6", name: "productivity")
        try plugin(root, "engineering", name: "engineering")
        #expect(AppProfile.syncedPlugins(in: root.path) == ["engineering", "productivity"])
    }

    @Test func disablesOnlyPluginsWithoutEntry() throws {
        let old = Data(#"{"model":"opus","enabledPlugins":{"design@synced":true}}"#.utf8)
        let new = try #require(AppProfile.disablingSynced(old, plugins: ["design", "telegram"]))
        let j = try #require(try JSONSerialization.jsonObject(with: new) as? [String: Any])
        let e = try #require(j["enabledPlugins"] as? [String: Bool])
        #expect(e["design@synced"] == true)      // людина ввімкнула сама — не чіпаємо
        #expect(e["telegram@synced"] == false)
        #expect(j["model"] as? String == "opus")
        // Усе вже записано — змінювати нічого.
        #expect(AppProfile.disablingSynced(new, plugins: ["design", "telegram"]) == nil)
        // Бите JSON — не перезаписуємо.
        #expect(AppProfile.disablingSynced(Data("{oops".utf8), plugins: ["x"]) == nil)
    }

    @Test func ensurePluginsOffWritesSettings() throws {
        let root = tempDir()
        try plugin(root, "a", name: "productivity")
        #expect(AppProfile.ensurePluginsOff(dir: root.path) == ["productivity"])
        #expect(AppProfile.ensurePluginsOff(dir: root.path).isEmpty)
        let s = try String(contentsOf: root.appendingPathComponent("settings.json"), encoding: .utf8)
        #expect(s.contains("productivity@synced"))
    }

    @Test func loggedInMeansOauthAccount() throws {
        let root = tempDir()
        #expect(!AppProfile.isLoggedIn(root.path))
        try Data(#"{"oauthAccount":{"emailAddress":"a@b.c"}}"#.utf8).write(to: root.appendingPathComponent(".claude.json"))
        #expect(AppProfile.isLoggedIn(root.path))
    }

    @Test func mergesOnlyMissingMcpServers() throws {
        let src = Data(#"{"mcpServers":{"telegram":{"command":"a"},"pencil":{"command":"b"}}}"#.utf8)
        let dst = Data(#"{"oauthAccount":{"x":1},"mcpServers":{"pencil":{"command":"mine"}}}"#.utf8)
        let m = try #require(AppProfile.mergedMcpServers(from: src, into: dst))
        #expect(m.added == ["telegram"])
        let j = try #require(try JSONSerialization.jsonObject(with: m.data) as? [String: Any])
        let servers = try #require(j["mcpServers"] as? [String: [String: String]])
        #expect(servers["pencil"]?["command"] == "mine")
        #expect(servers["telegram"]?["command"] == "a")
        #expect(j["oauthAccount"] != nil)
        #expect(AppProfile.mergedMcpServers(from: m.data, into: m.data) == nil)
        #expect(AppProfile.mergedMcpServers(from: Data("{}".utf8), into: dst) == nil)
    }
}

@Suite struct AgentConnectorsTests {
    let servers = [
        McpServer(name: "claude.ai Slack", status: .connected),
        McpServer(name: "claude.ai Google Calendar", status: .connected),
        McpServer(name: "plugin:productivity:clickup", status: .needsAuth),
        McpServer(name: "plugin:design:figma", status: .connected),
        McpServer(name: "telegram", status: .connected),
    ]

    @Test func toolPrefixMatchesClaudeNaming() {
        #expect(AgentConnectors.toolPrefix("claude.ai Google Calendar") == "mcp__claude_ai_Google_Calendar")
        #expect(AgentConnectors.toolPrefix("plugin:design:figma") == "mcp__plugin_design_figma")
        #expect(AgentConnectors.toolPrefix("telegram") == "mcp__telegram")
        #expect(AgentConnectors.toolPrefix("my-server") == "mcp__my-server")
    }

    @Test func connectedDropsBrokenOnes() {
        #expect(AgentConnectors.disallowed(servers, scope: .connected) == ["mcp__plugin_productivity_clickup"])
    }

    @Test func zvodkaGetsOnlyCollectSources() {
        let sc = AgentConnectors.scope(for: .zvodka, collect: ["claude.ai Slack", "telegram"], moduleSources: nil)
        #expect(AgentConnectors.disallowed(servers, scope: sc)
                == ["mcp__claude_ai_Google_Calendar", "mcp__plugin_productivity_clickup", "mcp__plugin_design_figma"])
    }

    @Test func priorityAndInboxGetNone() {
        #expect(AgentConnectors.scope(for: .priority, collect: [], moduleSources: nil) == .none)
        #expect(AgentConnectors.scope(for: .custom(prompt: InboxSuggestion.marker + " x"), collect: [], moduleSources: nil) == .none)
        #expect(AgentConnectors.disallowed(servers, scope: .none).count == servers.count)
    }

    @Test func threadsAndTasksGetConnected() {
        #expect(AgentConnectors.scope(for: .task(text: "x", project: nil), collect: [], moduleSources: nil) == .connected)
        #expect(AgentConnectors.scope(for: .reply(sessionId: "s", text: "t"), collect: [], moduleSources: nil) == .connected)
    }

    @Test func moduleSyncGetsMentionedServers() {
        let m = AgentConnectors.mentioned(in: "mcp:telegram, повідомлення з Slack", servers: servers)
        #expect(m == ["telegram", "claude.ai Slack"])
        let sync = AgentJobKind.custom(prompt: ModuleSync.marker("eng") + " онови")
        #expect(AgentConnectors.scope(for: sync, collect: [], moduleSources: m) == .only(m))
        // Нічого не згадано — підключені (не вгадуємо, що синку треба).
        #expect(AgentConnectors.scope(for: sync, collect: [], moduleSources: []) == .connected)
    }

    /// 19.11 (`make agent-usage`): зміна і створення модуля стартували з усіма підключеними — 220–290 інструментів.
    /// Тепер лише згадані в модулі / запиті / розмові, нічого не згадано — без MCP; скидання прогресу — без MCP.
    @Test func moduleWorkGetsOnlyMentionedServers() {
        let change = AgentJobKind.moduleChange(moduleId: "eng", worktree: "/w", prompt: "p")
        let create = AgentJobKind.moduleCreate(text: "звички", prompt: "p", sessionId: nil, build: false)
        #expect(AgentConnectors.scope(for: change, collect: [], moduleSources: []) == .none)
        #expect(AgentConnectors.scope(for: change, collect: [], moduleSources: nil) == .none)
        #expect(AgentConnectors.scope(for: create, collect: [], moduleSources: ["telegram"]) == .only(["telegram"]))
        let reset = AgentJobKind.custom(prompt: AppPrompts.moduleReset(id: "eng", name: "Англійська", writes: ["english/**"]))
        #expect(AgentConnectors.scope(for: reset, collect: [], moduleSources: nil) == .none)
        #expect(AgentConnectors.disallowed(servers, scope: .none).count == Set(servers.map { AgentConnectors.toolPrefix($0.name) }).count)
    }
}

@Suite struct AgentModelRouteTests {
    @Test func lightJobsGoSonnet() {
        let thread = AgentJobKind.thread(threadId: "t", title: "x", text: "y", prompt: "p", sessionId: nil)
        #expect(AgentModelRoute.model(for: thread, setting: "opus", lightJobs: true) == "sonnet")
        #expect(AgentModelRoute.model(for: .priority, setting: "", lightJobs: true) == "sonnet")
        #expect(AgentModelRoute.model(for: .custom(prompt: ModuleSync.marker("eng") + " x"), setting: "", lightJobs: true) == "sonnet")
        #expect(AgentModelRoute.model(for: thread, setting: "opus", lightJobs: false) == "opus")
    }

    @Test func heavyJobsKeepSetting() {
        #expect(AgentModelRoute.model(for: .zvodka, setting: "", lightJobs: true, zvodka: "agent") == "")   // «як в агента»; типово — Opus (ZvodkaModelTests)
        #expect(AgentModelRoute.model(for: .moduleCreate(text: "", prompt: "", sessionId: nil, build: true), setting: "opus", lightJobs: true) == "opus")
        #expect(AgentModelRoute.model(for: .custom(prompt: "що завтра?"), setting: "fable", lightJobs: true) == "fable")
    }
}

@Suite struct AgentAccessDisallowTests {
    @Test func oneDisallowedFlag() {
        let a = AgentAccess.readOnly.modeArgs(disallow: ["mcp__telegram"])
        #expect(a.filter { $0 == "--disallowedTools" }.count == 1)
        #expect(a.last == "Edit,Write,NotebookEdit,MultiEdit,mcp__telegram")
        #expect(AgentAccess.all.modeArgs(disallow: []) == ["--dangerously-skip-permissions"])
        #expect(AgentAccess.edit.modeArgs(disallow: ["mcp__x"]) == ["--permission-mode", "acceptEdits", "--disallowedTools", "mcp__x"])
    }
}

@Suite struct AgentTrimTests {
    let settings = Data(#"{"enabledPlugins":{"superpowers@official":true,"postman@official":true,"old@official":false},"model":"opus"}"#.utf8)

    @Test func pluginsOffListsEnabledAndSynced() {
        let off = AgentTrim.pluginsOff(settings: settings, synced: ["design", "productivity"], keepServers: [])
        #expect(off == ["design@synced", "postman@official", "productivity@synced", "superpowers@official"])   // уже вимкнений не повторюємо
        #expect(AgentTrim.pluginsOff(settings: nil, synced: [], keepServers: []).isEmpty)
        #expect(AgentTrim.pluginsOff(settings: Data("не json".utf8), synced: ["design"], keepServers: []) == ["design@synced"])
    }

    @Test func pluginWithNeededServerStays() {
        // Slack підключено плагіном «productivity» — задача його читає, плагін лишається.
        let off = AgentTrim.pluginsOff(settings: settings, synced: ["design", "productivity"],
                                       keepServers: ["plugin:productivity:slack", "claude.ai Gmail", "telegram", "plugin:postman:postman"])
        #expect(off == ["design@synced", "superpowers@official"])
    }

    @Test func neededServersFollowScope() {
        let servers = [McpServer(name: "claude.ai Slack", status: .connected), McpServer(name: "telegram", status: .connected),
                       McpServer(name: "plugin:design:figma", status: .needsAuth)]
        #expect(AgentTrim.neededServers(servers, scope: .none).isEmpty)
        #expect(AgentTrim.neededServers(servers, scope: .connected) == ["claude.ai Slack", "telegram"])
        #expect(AgentTrim.neededServers(servers, scope: .only(["telegram", "plugin:design:figma"])) == ["telegram"])
    }

    @Test func strictOnlyForJobsWithoutSources() {
        #expect(AgentTrim.mcpArgs(scope: .none) == ["--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#])
        #expect(AgentTrim.mcpArgs(scope: .connected).isEmpty)          // конектори claude.ai у --mcp-config не описати
        #expect(AgentTrim.mcpArgs(scope: .only(["telegram"])).isEmpty)
    }

    @Test func defaultProfileDir() {
        #expect(AgentTrim.defaultProfileDir(env: [:], home: "/Users/x") == "/Users/x/.claude")
        #expect(AgentTrim.defaultProfileDir(env: ["CLAUDE_CONFIG_DIR": "/Users/x/.claude-personal/"], home: "/Users/x") == "/Users/x/.claude-personal")
        #expect(AgentTrim.defaultProfileDir(env: ["CLAUDE_CONFIG_DIR": " "], home: "/Users/x") == "/Users/x/.claude")
    }

    @Test func settingsCarryPluginsOffTogetherWithDeny() throws {
        let json = AgentPrivacy.settingsJSON(privatePaths: ["me/med"], root: "/base", pluginsOff: ["design@synced", "design@synced", "a@b"])
        let obj = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        #expect(obj["enabledPlugins"] as? [String: Bool] == ["design@synced": false, "a@b": false])
        #expect(((obj["permissions"] as? [String: Any])?["deny"] as? [String])?.contains("Read(./me/med/**)") == true)
        // Без плагінів JSON той самий, що й був.
        #expect(!AgentPrivacy.settingsJSON(privatePaths: ["me/med"]).contains("enabledPlugins"))
        #expect(AgentPrivacy.denyArgs(privatePaths: [], pluginsOff: ["a@b"]).first == "--settings")
        #expect(AgentAccess.all.cliArgs(privatePaths: [], pluginsOff: ["a@b"]).contains { $0.contains(#""a@b":false"#) })
    }

    @Test func appProfileSourcesReturnToMainProfile() {
        let app = Data(#"{"mcpServers":{"telegram":{"type":"stdio","command":"/bin/sh","args":["-c","x"]},"pencil":{"command":"p"}},"oauthAccount":{"a":1}}"#.utf8)
        let main = Data(#"{"mcpServers":{"pencil":{"command":"other"}}}"#.utf8)
        let m = AppProfile.missingMcpServers(from: app, in: main)
        #expect(m.map(\.name) == ["telegram"])
        #expect(m.first?.json == #"{"args":["-c","x"],"command":"/bin/sh","type":"stdio"}"#)
        #expect(AppProfile.missingMcpServers(from: app, in: nil).map(\.name) == ["pencil", "telegram"])
        #expect(AppProfile.missingMcpServers(from: nil, in: main).isEmpty)
        #expect(AppProfile.missingMcpServers(from: app, in: Data("бите".utf8)).isEmpty)   // чужий битий файл не доповнюємо
    }
}

/// ST-04a «Перейти на work до кінця сесії» (20.11).
@Suite struct AgentSessionSwitchTests {
    let home = NSHomeDirectory()

    @Test func replacesOnlyExhaustedProfile() {
        let s = AgentSessionSwitch(from: nil, to: "~/.claude-work", until: Date().addingTimeInterval(3600))
        let task = AgentJobKind.task(text: "x", project: nil)
        #expect(s.apply(nil, job: task) == home + "/.claude-work", "типовий вичерпано → work")
        #expect(s.apply(home + "/.claude-client", job: task) == home + "/.claude-client", "сфера зі своїм профілем — не чіпаємо")
        #expect(s.apply(nil, job: .reply(sessionId: "s", text: "t")) == nil, "розпочата розмова — на своєму профілі")
    }

    @Test func expiresAtLimitReset() {
        let now = Date()
        let s = AgentSessionSwitch(from: "~/.claude-work", to: nil, until: now.addingTimeInterval(60))
        #expect(!s.expired(now: now) && s.expired(now: now.addingTimeInterval(61)))
        #expect(!AgentSessionSwitch(from: nil, to: nil, until: nil).expired(now: now.addingTimeInterval(1e6)), "без часу — до перезапуску аппки")
        let chip = AgentSessionSwitch(from: nil, to: "~/.claude-work", until: now).chip { _ in "14:00" }
        #expect(chip == "на work до 14:00")
    }

    @Test func moduleProfileDecodesAndDefaultsToSphere() throws {
        let st = try JSONDecoder().decode(ModuleState.self, from: Data(#"{"id":"eng","enabled":true,"tab":true,"today":true,"commands":true,"pinned":true}"#.utf8))
        #expect(st.agentProfile == nil, "типово — як у сфери")
        var s2 = st; s2.agentProfile = ""
        let back = try JSONDecoder().decode(ModuleState.self, from: JSONEncoder().encode(s2))
        #expect(back.agentProfile == "", "\"\" — типовий профіль, не «як у сфери»")
    }
}
