import Foundation
import Testing
@testable import ZvodCore

/// lebase-MCP: протокол і межа модуля (`docs/specs/lebase-mcp.md`).
@Suite(.serialized) struct LebaseMCPTests {
    /// Тимчасова база з модулем «words» (reads: notes/**, writes: words/**), приватною me/med і файлами поза межами.
    func makeBase() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("lebase-mcp-\(UUID().uuidString)")
        let fm = FileManager.default
        for d in [".lebase/modules/words", "words", "notes", "me/med"] {
            try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true)
        }
        let manifest = """
        {"id": "words", "name": "Слова", "version": 2, "apiVersion": 1, "placement": {"tab": true},
         "reads": ["notes/**"], "writes": ["words/**"], "panel": "panel.html",
         "sync": {"every": "1h", "by": "agent"}}
        """
        try manifest.write(to: root.appendingPathComponent(".lebase/modules/words/manifest.json"), atomically: true, encoding: .utf8)
        try "- hello".write(to: root.appendingPathComponent("words/list.md"), atomically: true, encoding: .utf8)
        try "нотатка".write(to: root.appendingPathComponent("notes/a.md"), atomically: true, encoding: .utf8)
        try "секрет".write(to: root.appendingPathComponent("me/med/x.md"), atomically: true, encoding: .utf8)
        try "- [ ] задача (10.11, аппка)".write(to: root.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        return root
    }

    func json(_ s: String?) throws -> [String: Any] {
        let line = try #require(s)
        let obj = try JSONSerialization.jsonObject(with: Data(line.utf8))
        return try #require(obj as? [String: Any])
    }

    func call(_ mcp: LebaseMCP, _ name: String, _ args: [String: String]) throws -> (String, Bool) {
        let req: [String: Any] = ["jsonrpc": "2.0", "id": 7, "method": "tools/call", "params": ["name": name, "arguments": args]]
        let line = String(data: try JSONSerialization.data(withJSONObject: req), encoding: .utf8)!
        let r = try json(mcp.handle(line))["result"] as? [String: Any]
        let text = ((r?["content"] as? [[String: Any]])?.first?["text"] as? String) ?? ""
        return (text, r?["isError"] as? Bool ?? false)
    }

    @Test func initializeListAndNotifications() throws {
        let mcp = LebaseMCP(lebase: try makeBase())
        let ini = try json(mcp.handle(#"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26"}}"#))
        let res = try #require(ini["result"] as? [String: Any])
        #expect(res["protocolVersion"] as? String == "2025-03-26")
        #expect((res["serverInfo"] as? [String: Any])?["name"] as? String == "lebase")
        #expect(mcp.handle(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
        #expect(mcp.handle("   ") == nil)
        let list = try json(mcp.handle(#"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#))
        let tools = try #require((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.compactMap { $0["name"] as? String } == LebaseMCP.tools.map(\.name))
        let bad = try json(mcp.handle(#"{"jsonrpc":"2.0","id":3,"method":"nope"}"#))
        #expect((bad["error"] as? [String: Any])?["code"] as? Int == -32601)
        let parse = try json(mcp.handle("{не json"))
        #expect((parse["error"] as? [String: Any])?["code"] as? Int == -32700)
    }

    @Test func readWithinModuleOnly() throws {
        let mcp = LebaseMCP(lebase: try makeBase())
        #expect(try call(mcp, "lebase_module_read", ["id": "words", "path": "words/list.md"]) == ("- hello", false))
        #expect(try call(mcp, "lebase_module_read", ["id": "words", "path": "notes/a.md"]) == ("нотатка", false))
        #expect(try call(mcp, "lebase_module_read", ["id": "words", "path": "words"]).0 == "words/list.md")
        for p in ["tasks.md", "me/med/x.md", "../etc/passwd", ".git/config", "/etc/hosts", "words/../tasks.md"] {
            let (text, err) = try call(mcp, "lebase_module_read", ["id": "words", "path": p])
            #expect(err, "\(p) має бути відмовою")
            #expect(!text.contains("секрет") && !text.contains("задача"))
        }
        #expect(try call(mcp, "lebase_module_read", ["id": "nope", "path": "words/list.md"]).1)
        #expect(try call(mcp, "lebase_module_read", ["id": "../words", "path": "words/list.md"]).1)
    }

    @Test func writeOnlyToWrites() throws {
        let root = try makeBase()
        let mcp = LebaseMCP(lebase: root)
        #expect(try call(mcp, "lebase_module_write", ["id": "words", "path": "words/new/day.md", "text": "ok"]).1 == false)
        #expect(try String(contentsOf: root.appendingPathComponent("words/new/day.md"), encoding: .utf8) == "ok")
        // reads — лише читати; поза writes, приватне, tasks.md — ні.
        for p in ["notes/a.md", "tasks.md", "me/med/x.md", "words/../tasks.md"] {
            #expect(try call(mcp, "lebase_module_write", ["id": "words", "path": p, "text": "зламано"]).1, "\(p)")
        }
        #expect(try String(contentsOf: root.appendingPathComponent("tasks.md"), encoding: .utf8).contains("задача"))
        #expect(try String(contentsOf: root.appendingPathComponent("me/med/x.md"), encoding: .utf8) == "секрет")
    }

    @Test func symlinkOutOfBaseRefused() throws {
        let root = try makeBase()
        let outside = FileManager.default.temporaryDirectory.appendingPathComponent("lebase-mcp-out-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("words/link"), withDestinationURL: outside)
        let mcp = LebaseMCP(lebase: root)
        #expect(try call(mcp, "lebase_module_write", ["id": "words", "path": "words/link/x.md", "text": "назовні"]).1)
        #expect(!FileManager.default.fileExists(atPath: outside.appendingPathComponent("x.md").path))
    }

    @Test func infoListAndCheck() throws {
        let root = try makeBase()
        var mcp = LebaseMCP(lebase: root)
        let info = try call(mcp, "lebase_app_info", [:]).0
        #expect(info.contains("вкладка в меню") && info.contains("Модулів: 1"))
        #expect(!info.contains("me/med"), "шляхи приватної зони не перелічуються")
        #expect(try call(mcp, "lebase_module_list", [:]).0.contains("words · «Слова» v2"))
        #expect(try call(mcp, "lebase_module_api", [:]).0 == ModuleAPI.spec)
        // Аппка не відповіла — помилка з порадою; відповіла — зауваження і знімки.
        #expect(try call(mcp, "lebase_module_check", ["id": "words"]).1)
        mcp.check = { _ in .init(issues: [], shots: ["/tmp/a.png"]) }
        let ok = try call(mcp, "lebase_module_check", ["id": "words"])
        #expect(ok.1 == false && ok.0.contains("Зауважень немає") && ok.0.contains("/tmp/a.png"))
        mcp.check = { _ in .init(issues: ["емодзі в panel.html"], shots: []) }
        #expect(try call(mcp, "lebase_module_check", ["id": "words"]) == ("Зауваження (1):\n- емодзі в panel.html", true))
    }

    @Test func cliArgsAndJobs() throws {
        let args = LebaseMCP.cliArgs(binary: "/A/Lebase.app/Contents/MacOS/lebase-mcp", lebase: "/base", readOnly: true)
        #expect(args.first == "--mcp-config" && args[2] == "--allowedTools")
        let cfg = try json(args[1])
        let srv = try #require((cfg["mcpServers"] as? [String: Any])?["lebase"] as? [String: Any])
        #expect(srv["command"] as? String == "/A/Lebase.app/Contents/MacOS/lebase-mcp")
        #expect(srv["args"] as? [String] == ["--base", "/base"])
        #expect(!args[3].contains("lebase_module_write"), "лише читати — без запису")
        #expect(LebaseMCP.cliArgs(binary: "/x", lebase: "/b", readOnly: false)[3].contains("mcp__lebase__lebase_module_write"))
        #expect(LebaseMCP.wants(.moduleCreate(text: "x", prompt: "p", sessionId: nil, build: false)))
        #expect(LebaseMCP.wants(.custom(prompt: ModuleSync.marker("words") + " онови")))
        #expect(!LebaseMCP.wants(.zvodka) && !LebaseMCP.wants(.custom(prompt: "просто питання")))
    }

    @Test func appInfoTellsWhereThingsAre() {
        // 11.11: агент вигадав «Налаштування → Паролі й токени» і дав команду в термінал.
        let g = LebaseMCP.appGuide
        for sec in LebaseMCP.appGuideSections { #expect(g.contains(sec)) }
        #expect(g.contains("«+ Додати джерело»") && g.contains("«Свій MCP-сервер»"))
        #expect(g.contains("«Паролі й токени» немає"))
        #expect(g.contains("одне питання за раз"))
    }

    @Test func apiKeyHidesClaudeAiConnectors() {
        let list = [McpServer(name: "claude.ai Slack", status: .connected), McpServer(name: "telegram", status: .connected),
                    McpServer(name: "claude.ai Notion", status: .notConfigured), McpServer(name: "claude.ai Gmail", status: .needsAuth)]
        #expect(McpServer.asAgentSees(list, usesApiKey: false) == list)
        let seen = McpServer.asAgentSees(list, usesApiKey: true)
        #expect(seen.map(\.status) == [.subscriptionOnly, .connected, .notConfigured, .subscriptionOnly])
        // Усе, що питає «підключено?», такі джерела більше не рахує.
        #expect(AgentConnectors.disallowed(seen, scope: .connected).contains(AgentConnectors.toolPrefix("claude.ai Slack")))
    }

    @Test func answerPromiseMatchesExternalMode() {
        let h = ZvodkaAnswer.prompt(source: "Telegram · Acme", question: "скільки ще?", answer: "до чт", sends: .human)
        #expect(h.contains("Сам нічого не надсилай") && h.contains("«скільки ще?»") && h.contains("до чт"))
        #expect(ZvodkaAnswer.toast(sends: .human, queued: false).contains("надішлеш сам"))
        #expect(ZvodkaAnswer.placeholder(sends: .human).contains("надішлеш сам"))
        #expect(!ZvodkaAnswer.prompt(source: nil, question: "q", answer: "a", sends: .agent).contains("нічого не надсилай"))
        #expect(ZvodkaAnswer.toast(sends: .agent, queued: false) == "Агент відповідає")
        #expect(ZvodkaAnswer.toast(sends: .afterConfirm, queued: true).contains("спитає перед відправкою"))
    }

    @Test func infoOnlyForConversations() throws {
        // 17.11: агент у розмові не знав назв кнопок — довідку отримують треди, задачі й запити людини, не Збір і не службові ходи.
        #expect(LebaseMCP.wantsInfo(.thread(threadId: "t", title: "x", text: "y", prompt: "p", sessionId: nil)))
        #expect(LebaseMCP.wantsInfo(.task(text: "підключи PeopleForce", project: nil)))
        #expect(LebaseMCP.wantsInfo(.custom(prompt: "як додати джерело?")))
        #expect(!LebaseMCP.wantsInfo(.zvodka) && !LebaseMCP.wantsInfo(.inbox) && !LebaseMCP.wantsInfo(.priority))
        #expect(!LebaseMCP.wantsInfo(.custom(prompt: InboxSuggestion.marker + " …")))
        #expect(!LebaseMCP.wantsInfo(.moduleChange(moduleId: "m", worktree: "/w", prompt: "p")))
        let args = LebaseMCP.cliArgs(binary: "/b", lebase: "/r", readOnly: false, infoOnly: true)
        #expect(args.last == "mcp__lebase__lebase_app_info")
        #expect(args[1].contains("\"--tools\",\"info\""))

        var mcp = LebaseMCP(lebase: try makeBase())
        mcp.only = LebaseMCP.infoTools
        let list = mcp.handle(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#) ?? ""
        #expect(list.contains("lebase_app_info") && !list.contains("lebase_module_write"))
        let denied = mcp.handle(#"{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"lebase_module_list","arguments":{}}}"#) ?? ""
        #expect(denied.contains("недоступний") && denied.contains("\"isError\":true"))
    }
}
