import Foundation
import Testing
@testable import ZvodCore

@Suite struct AgentDebtTests {
    @Test func profileButtonsAtMostTwo() {
        let alts: [String?] = [nil, "/u/.claude-pro", "/u/.claude-work", "/u/.claude-x"]
        let s = AgentProfileRoute.split(alts)
        #expect(s.buttons == [nil, "/u/.claude-pro"])
        #expect(s.more == ["/u/.claude-work", "/u/.claude-x"])
        #expect(AgentProfileRoute.split([nil]).more.isEmpty)
    }

    @Test func limitHeadlineUsesAccountOrProfile() {
        #expect(AgentProfileRoute.limitHeadline(account: "olena@example.com", profile: nil, until: "16:30")
                == "⏸ Ліміт підписки olena@example.com до 16:30")
        #expect(AgentProfileRoute.limitHeadline(account: nil, profile: "/u/.claude-work", until: nil) == "⏸ Ліміт підписки work")
    }

    @Test func copiedToastPlural() {
        #expect(AgentConversationList.copiedToast(14) == "Розмову скопійовано · 14 повідомлень, як Markdown")
        #expect(AgentConversationList.copiedToast(1) == "Розмову скопійовано · 1 повідомлення, як Markdown")
        #expect(AgentConversationList.copiedToast(3) == "Розмову скопійовано · 3 повідомлення, як Markdown")
    }

    @Test func threadMarkdown() {
        let d = Date(timeIntervalSince1970: 1_762_700_000)
        let t = TaskThread(id: "x", task: "Звіт", project: nil, messages: [
            .init(author: .me, at: d, text: "що там?"), .init(author: .agent, at: d, text: "готово\n")])
        let md = t.markdown(timeZone: TimeZone(identifier: "UTC")!)
        #expect(md.hasPrefix("# Звіт\n\n**Ти** · "))
        #expect(md.hasSuffix("**Агент** · 09.11 14:53\n\nготово"))
    }

    @Test func moduleChangeCard() {
        var p = ModuleProposal(moduleId: "sprint", request: "додай velocity", worktree: "/tmp/w", branch: "b", fromVersion: 5, toVersion: 6,
                               summary: "Колонка velocity\n- сума поінтів")
        p.summaries = ["Колонка velocity\n- сума поінтів"]
        #expect(ModuleChangeCard.title(name: "Спринт", proposal: p, version: 5) == "Зміна модуля «Спринт» · v5 → v6")
        #expect(ModuleChangeCard.title(name: "Спринт", proposal: nil, version: 6) == "Зміна модуля «Спринт» · v6")
        #expect(ModuleChangeCard.line(proposal: p, lastReply: nil, request: nil) == "Колонка velocity · превʼю на місці")
        #expect(ModuleChangeCard.line(proposal: nil, lastReply: "Додав колонку", request: "x") == "Додав колонку")
        #expect(ModuleChangeCard.line(proposal: nil, lastReply: nil, request: "  ") == nil)
    }

    @Test func fallbackPanelUnderNotchCentered() {
        let screen = FallbackMenuPlacement.Frame(x: 0, y: 0, width: 1512, height: 982)
        let o = FallbackMenuPlacement.origin(screen: screen, menuBarBottom: 945, safeTop: 37, notchMidX: 756, width: 352, height: 400)
        #expect(o.x == 756 - 176)
        #expect(o.y == 945 - 8 - 400)
        // Menu bar ховається: visibleFrame до верху — все одно під вирізом.
        let h = FallbackMenuPlacement.origin(screen: screen, menuBarBottom: 982, safeTop: 37, notchMidX: nil, width: 352, height: 400)
        #expect(h.y == 982 - 37 - 8 - 400)
        // Не за край екрана.
        let e = FallbackMenuPlacement.origin(screen: screen, menuBarBottom: 945, safeTop: 0, notchMidX: 1500, width: 352, height: 400)
        #expect(e.x == 1512 - 8 - 352)
    }

    @Test func sphereSourcesOnlyConnected() {
        let b: [LebaseConfig.SourceBinding] = [
            .init(name: "claude.ai Slack", role: "chats"), .init(name: "telegram", role: "chats"),
            .init(name: "folder:notes", role: "notes"), .init(name: "claude.ai Gmail", role: "mail", enabled: false)]
        let servers = [McpServer(name: "plugin:productivity:slack", status: .connected),
                       McpServer(name: "telegram", status: .needsAuth),
                       McpServer(name: "claude.ai Gmail", status: .connected)]
        #expect(LebaseConfig.SourceBinding.connected(b, servers: servers).map(\.name) == ["claude.ai Slack", "folder:notes", "claude.ai Gmail"])
        #expect(LebaseConfig.SourceBinding.connected(b, servers: nil).map(\.name) == ["claude.ai Slack", "telegram", "folder:notes"])
    }
}
