import Foundation
import Testing
@testable import ZvodCore

/// Аудит 18.11: Збір не пише назовні інструментами джерел — хук `lebase-mcp --guard-zvodka`.
@Suite struct SourceToolGuardTests {
    @Test func writeToolsOfRealConnectorsAreBlocked() {
        for t in ["mcp__claude_ai_Slack__slack_send_message", "mcp__claude_ai_Slack__slack_schedule_message",
                  "mcp__claude_ai_Slack__slack_add_reaction", "mcp__claude_ai_Gmail__send_message", "mcp__claude_ai_Gmail__reply",
                  "mcp__claude_ai_Gmail__forward", "mcp__claude_ai_Gmail__create_draft", "mcp__claude_ai_Gmail__trash_thread",
                  "mcp__claude_ai_Google_Calendar__create_event", "mcp__claude_ai_Google_Calendar__respond_to_event",
                  "mcp__claude_ai_Google_Drive__share_file", "mcp__claude_ai_Notion__notion-update-page",
                  "mcp__claude_ai_Notion__notion-create-comment", "mcp__plugin_productivity_atlassian__createJiraIssue",
                  "mcp__plugin_productivity_atlassian__addCommentToJiraIssue", "mcp__plugin_productivity_atlassian__transitionJiraIssue",
                  "mcp__claude_ai_Granola__sign_out", "mcp__x__execute_sql"] {
            #expect(SourceToolGuard.blocks(t), "\(t)")
        }
    }

    @Test func readToolsPass() {
        for t in ["mcp__claude_ai_Slack__slack_read_channel", "mcp__claude_ai_Slack__slack_search_public", "mcp__claude_ai_Gmail__get_thread",
                  "mcp__claude_ai_Gmail__list_labels", "mcp__claude_ai_Gmail__search_threads", "mcp__claude_ai_Gmail__download_gmail_attachment",
                  "mcp__claude_ai_Google_Calendar__list_events", "mcp__claude_ai_Notion__notion-calendar-list-events",
                  "mcp__claude_ai_Notion__notion-get-comments", "mcp__claude_ai_Granola__query_granola_meetings",
                  "mcp__claude_ai_Granola__get_meeting_transcript", "mcp__plugin_productivity_atlassian__searchJiraIssuesUsingJql",
                  "mcp__telegram__get_messages", "mcp__telegram__get_message_reactions", "mcp__lebase__lebase_module_write",
                  "Bash", "Read", "Write"] {
            #expect(!SourceToolGuard.blocks(t), "\(t)")
        }
    }

    /// Вирішує перше слово читання/запису; невідомий інструмент — блок.
    @Test func unknownVerbsAreBlockedReadFirstWins() {
        for t in ["mcp__plugin_design_figma__use_figma", "mcp__plugin_design_figma__generate_figma_design",
                  "mcp__claude-in-chrome__computer", "mcp__claude-in-chrome__navigate", "mcp__claude-in-chrome__form_input",
                  "mcp__plugin_desktop-commander_desktop-commander__start_process", "mcp__telegram__press_inline_button",
                  "mcp__x__send__now", "mcp__x__frobnicate", "mcp__x"] {
            #expect(SourceToolGuard.blocks(t), "\(t)")
        }
        for t in ["mcp__claude_ai_Gmail__list_drafts", "mcp__claude_ai_Gmail__get_draft", "mcp__claude_ai_Granola__get_account_info",
                  "mcp__claude_ai_Slack__slack_read_user_profile", "mcp__claude_ai_Google_Calendar__suggest_time"] {
            #expect(!SourceToolGuard.blocks(t), "\(t)")
        }
        #expect(SourceQuick.freeName("lebase", taken: [], own: []) == "lebase-source")
    }

    @Test func hookVerdictAndSettings() throws {
        let stop = Data(#"{"tool_name": "mcp__claude_ai_Slack__slack_send_message", "tool_input": {"text": "x"}}"#.utf8)
        #expect(SourceToolGuard.hookVerdict(stdin: stop)?.contains("Збір лише читає") == true)
        #expect(SourceToolGuard.hookVerdict(stdin: Data(#"{"tool_name": "mcp__telegram__get_messages"}"#.utf8)) == nil)
        #expect(SourceToolGuard.hookVerdict(stdin: Data("не json".utf8)) != nil, "незрозумілий виклик — блок")
        let json = AgentPrivacy.settingsJSON(hooks: SourceToolGuard.hooks(binary: "/Applications/Le base.app/Contents/MacOS/lebase-mcp"))
        let o = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let pre = try #require((o["hooks"] as? [String: Any])?["PreToolUse"] as? [[String: Any]])
        #expect(pre.first?["matcher"] as? String == "mcp__.*")
        let cmd = try #require(((pre.first?["hooks"] as? [[String: Any]])?.first)?["command"] as? String)
        #expect(cmd == "'/Applications/Le base.app/Contents/MacOS/lebase-mcp' --guard-zvodka")
        #expect((o["permissions"] as? [String: Any])?["deny"] != nil)
    }
}
