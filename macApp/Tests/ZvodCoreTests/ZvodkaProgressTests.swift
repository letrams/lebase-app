import Foundation
import Testing
@testable import ZvodCore

/// Рядок прогресу скіла /zvodka: «[джерело прочитано] <ім'я> · нових: N» (MAIN-10, OUT-10).
@Suite struct ZvodkaProgressTests {
    @Test func parsesMarkersFromText() {
        let text = """
        Читаю Slack.
        [джерело прочитано] claude.ai Slack · нових: 3
        **[джерело прочитано] folder:~/Docs/Робота · нових: 0**
        `[джерело прочитано] granola`
        """
        let p = ZvodkaRuns.progress(text: text)
        #expect(p.map(\.source) == ["claude.ai Slack", "folder:~/Docs/Робота", "granola"])
        #expect(p.map(\.new) == [3, 0, 0])
        #expect(ZvodkaRuns.progress(text: "[джерело прочитано]   ").isEmpty)
        // Підсумок виклику Bash: скіл друкує рядок командою echo.
        let b = ZvodkaRuns.progress(text: "Bash echo '[джерело прочитано] slack · нових: 1'")
        #expect(b.count == 1 && b[0].source == "slack" && b[0].new == 1)
    }

    @Test func readSourcesCountInNotch() {
        // Скіл сказав «прочитано» — джерело пройдене, навіть якщо викликів ще не видно (стенограма обрізана).
        let sources = ["claude.ai Slack", "granola", "folder:~/Docs/Робота"]
        #expect(NotchLogic.zvodkaDone(tools: [], sources: sources, read: ["claude.ai Slack", "folder:~/Docs/Робота"], home: "/Users/me") == 2)
        // Звіт і виклик того самого джерела — один раз.
        #expect(NotchLogic.zvodkaDone(tools: ["mcp__claude_ai_Slack__search"], sources: sources, read: ["claude.ai Slack"], home: "/Users/me") == 1)
    }

    @Test func readSourcesMarkChipsDoneWithNewCount() {
        let chips = ZvodkaRuns.liveSources(tools: ["mcp__telegram__get_messages", "mcp__telegram__get_messages"],
                                           enabled: ["telegram", "claude.ai Slack"], read: ["claude.ai Slack": 4])
        let slack = chips.first { $0.id == ZvodkaRuns.chipId("claude.ai Slack") }
        #expect(slack?.state == .done && slack?.calls == 4)
        let tg = chips.first { $0.id == "telegram" }
        #expect(tg?.state == .active && tg?.calls == 2)
    }
}
