import Foundation
import Testing
@testable import ZvodCore

@Suite struct AgentLimitTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Kyiv")!; return c }
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 7, hour: 16, minute: 26))! }

    @Test func epochFormat() {
        let l = AgentLimit.detect("Claude AI usage limit reached|1762534800", now: now, calendar: cal)
        #expect(l == .usage(resetsAt: Date(timeIntervalSince1970: 1762534800)))
    }

    @Test func resetsPm() {
        guard case .usage(let d?) = AgentLimit.detect("You've hit your limit · resets 6:40pm (Europe/Kyiv)", now: now, calendar: cal) else {
            Issue.record("не розпізнано"); return
        }
        let c = cal.dateComponents([.day, .hour, .minute], from: d)
        #expect(c.day == 7 && c.hour == 18 && c.minute == 40)
    }

    @Test func resetsTomorrowWhenPast() {
        guard case .usage(let d?) = AgentLimit.detect("5-hour limit reached ∙ resets 9am", now: now, calendar: cal) else {
            Issue.record("не розпізнано"); return
        }
        let c = cal.dateComponents([.day, .hour], from: d)
        #expect(c.day == 8 && c.hour == 9)
    }

    @Test func usageWithoutTime() {
        #expect(AgentLimit.detect("Error: rate_limit_error", now: now, calendar: cal) == .usage(resetsAt: nil))
    }

    @Test func creditsAndAuth() {
        #expect(AgentLimit.detect("API Error: 400 Your credit balance is too low to access the Anthropic API") == .credits)
        #expect(AgentLimit.detect("Invalid API key · Please run /login") == .apiKey)
        #expect(AgentLimit.detect("authentication_error")?.forRun(usedApiKey: true) == .apiKey)
        #expect(AgentLimit.detect("authentication_error")?.forRun(usedApiKey: false) == .auth)
        #expect(AgentLimit.usage(resetsAt: nil).forRun(usedApiKey: true) == .usage(resetsAt: nil))
        #expect(AgentLimit.detect("OAuth token has expired. Please obtain a new token") == .auth)
        // Вхід протух назавжди — це вхід, не ліміт і не звичайна помилка.
        #expect(AgentLimit.detect("Failed to authenticate: this login reached its time limit and cannot be renewed. Run `claude auth login` to sign in again, or use `claude setup-token` and set CLAUDE_CODE_OAUTH_TOKEN for unattended jobs") == .auth)
    }

    @Test func textReplyNeedsLogin() {
        #expect(AgentLimit.needsLogin(stdout: "Not logged in · Please run /login", stderr: ""))
        #expect(AgentLimit.needsLogin(stdout: "", stderr: "Invalid API key · Please run /login"))
        #expect(!AgentLimit.needsLogin(stdout: "{\"text\": \"тімлід\"}", stderr: ""))
        #expect(!AgentLimit.needsLogin(stdout: "", stderr: "You've hit your weekly limit · resets 12pm"))
    }

    @Test func ordinaryError() {
        #expect(AgentLimit.detect("claude завершився з кодом 1\nENOENT tasks.md") == nil)
    }
}
