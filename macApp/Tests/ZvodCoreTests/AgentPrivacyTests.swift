import Testing
import Foundation
@testable import ZvodCore

@Suite struct AgentPrivacyTests {
    @Test func rulesCoverFileToolsForPrivatePath() {
        let r = AgentPrivacy.denyRules(privatePaths: ["me/med"])
        for tool in ["Read", "Edit"] {
            #expect(r.contains("\(tool)(./me/med/**)"))
            #expect(r.contains("\(tool)(./me/med)"))
        }
        #expect(r.contains("Bash(*me/med*)"))
    }

    @Test func absoluteRulesFromRoot() {
        let r = AgentPrivacy.denyRules(privatePaths: ["me/med"], root: "/Users/x/lebase/")
        #expect(r.contains("Read(//Users/x/lebase/me/med/**)"))
        #expect(r.contains("Edit(//Users/x/lebase/me/med)"))
    }

    @Test func skipsEmptyAndEscapingPaths() {
        #expect(AgentPrivacy.denyRules(privatePaths: ["", "/", "../etc"]).isEmpty)
        // Без приватної зони --settings лишається — заборона писати налаштування Claude Code у базі діє завжди.
        #expect(AgentPrivacy.denyArgs(privatePaths: []).last?.contains("Edit(./.mcp.json)") == true)
        #expect(AgentPrivacy.denyRules(privatePaths: ["/me/med/"]).contains("Read(./me/med/**)"))
    }

    @Test func defaultUsesBaseIndexPrivatePaths() {
        let r = AgentPrivacy.denyRules()
        for p in PrivatePaths.defaultPaths { #expect(r.contains("Read(./\(p)/**)")) }   // типовий — завжди в deny
    }

    @Test func argsAreSettingsWithDenyJSON() throws {
        let a = AgentPrivacy.denyArgs(privatePaths: ["me/med"], root: "/r")
        #expect(a.count == 2 && a[0] == "--settings")
        let obj = try JSONSerialization.jsonObject(with: Data(a[1].utf8)) as? [String: Any]
        let deny = try #require((obj?["permissions"] as? [String: [String]])?["deny"])
        #expect(deny == AgentPrivacy.denyRules(privatePaths: ["me/med"], root: "/r") + AgentPrivacy.configDenyRules(root: "/r"))
        #expect(a[1].contains("Read(./me/med/**)"))   // без екранування «/»
        // Sandbox Bash (21.11): приватне не читає жоден підпроцес, повтору поза sandbox немає.
        let sb = try #require(obj?["sandbox"] as? [String: Any])
        #expect(sb["enabled"] as? Bool == true && sb["allowUnsandboxedCommands"] as? Bool == false)
        let fs = try #require(sb["filesystem"] as? [String: [String]])
        #expect(fs["denyRead"] == ["/r/me/med"] && fs["denyWrite"]?.contains("/r/.lebase/config.json") == true)
        #expect((sb["excludedCommands"] as? [String])?.contains("git push *") == true)
    }

    /// «Лише читати» — не plan mode (розбір 09.11: агент писав ~/.claude/plans/*.md замість відповіді).
    @Test func readOnlyIsNotPlanMode() throws {
        let a = AgentAccess.readOnly.cliArgs(privatePaths: ["me/med"], root: "/r")
        #expect(!a.contains("plan"))
        let mode = try #require(a.firstIndex(of: "--permission-mode"))
        #expect(a[mode + 1] == "default")
        let dis = try #require(a.firstIndex(of: "--disallowedTools"))
        #expect(a[dis + 1] == "Edit,Write,NotebookEdit,MultiEdit")
        // Один --settings: і приватна зона, і інструменти запису.
        #expect(a.filter { $0 == "--settings" }.count == 1)
        let json = try #require(a.last)
        let obj = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        let deny = try #require((obj?["permissions"] as? [String: [String]])?["deny"])
        for t in AgentAccess.writeTools { #expect(deny.contains(t)) }
        #expect(deny.contains("Read(./me/med/**)"))
    }

    @Test func otherModesKeepPrivacyOnly() throws {
        let all = AgentAccess.all.cliArgs(privatePaths: ["me/med"], root: "/r")
        #expect(all.first == "--dangerously-skip-permissions")
        #expect(all.filter { $0 == "--settings" }.count == 1)
        #expect(!(all.last ?? "").contains("\"Write\""))
        #expect(AgentAccess.edit.cliArgs(privatePaths: ["me/med"], root: "/r").prefix(2) == ["--permission-mode", "acceptEdits"])
        // Без приватної зони «лише читати» все одно має --settings із забороною запису.
        let ro = AgentAccess.readOnly.cliArgs(privatePaths: [])
        #expect(ro.contains("--settings"))
        let ed = AgentAccess.edit.cliArgs(privatePaths: [])
        #expect(Array(ed.prefix(2)) == ["--permission-mode", "acceptEdits"] && ed.contains("--settings"))
        // Копія бази (`--add-dir`) — під тими самими абсолютними заборонами.
        let wt = AgentPrivacy.settingsJSON(privatePaths: ["me/med"], root: "/b", extraRoots: ["/w"])
        #expect(wt.contains("Read(//w/me/med/**)") && wt.contains("Edit(//w/.mcp.json)"))
    }
}

@Suite struct AgentAccessTests {
    @Test func modesMapToCliFlags() {
        #expect(AgentAccess.all.modeArgs == ["--dangerously-skip-permissions"])
        #expect(AgentAccess.edit.modeArgs == ["--permission-mode", "acceptEdits"])
        #expect(AgentAccess.readOnly.modeArgs == ["--permission-mode", "default", "--disallowedTools", "Edit,Write,NotebookEdit,MultiEdit"])
        // Конектори поза задачею — в той самий --disallowedTools, після інструментів запису.
        #expect(AgentAccess.readOnly.modeArgs(disallow: ["mcp__telegram"]).last == "Edit,Write,NotebookEdit,MultiEdit,mcp__telegram")
        #expect(AgentAccess.edit.modeArgs(disallow: ["mcp__a", "mcp__b"]) == ["--permission-mode", "acceptEdits", "--disallowedTools", "mcp__a,mcp__b"])
        #expect(AgentAccess.all.denyRules.isEmpty && AgentAccess.readOnly.denyRules == AgentAccess.writeTools)
    }

    @Test func everyModeIsNamedAndExplained() {
        #expect(AgentAccess.allCases.map(\.title) == ["усе, без питань", "читати і писати базу", "лише читати"])
        for a in AgentAccess.allCases {
            #expect(a.id == a.rawValue)
            #expect(a.help.hasPrefix("--"))
        }
        #expect(!AgentAccess.readOnly.help.contains("plan"))   // «лише читати» — не plan mode
    }
}
