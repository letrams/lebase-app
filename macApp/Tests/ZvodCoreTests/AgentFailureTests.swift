import Foundation
import Testing
@testable import ZvodCore

@Suite struct AgentFailureTests {
    @Test func loginExpired() {
        let f = AgentFailure.classify("claude завершився з кодом 1\nOAuth session expired. Please run /login")
        #expect(f == .loginExpired)
        #expect(f.action == "Увійти знову")
        #expect(f.reason == "вхід у Claude протерміновано")
        #expect(AgentLimit.detect("OAuth session expired") == .auth)
    }

    @Test func apiKeyInvalid() {
        let f = AgentFailure.classify("claude завершився з кодом 1\nInvalid API key · Please run /login")
        #expect(f == .apiKeyInvalid)
        #expect(f.action == "Змінити ключ")
        #expect(UsageShare.errorCode("Invalid API key · Please run /login") == "api_key")
    }

    @Test func claudeMissing() {
        #expect(AgentFailure.classify("Не вдалося запустити claude: Файлу «claude» не існує.") == .claudeMissing)
        #expect(AgentFailure.classify("The file “claude” doesn’t exist.") == .claudeMissing)
        #expect(AgentFailure.classify("zsh: command not found: claude").action == "Вказати шлях…")
        // ENOENT про файл бази — не про claude
        #expect(AgentFailure.classify("ENOENT: no such file or directory, open 'tasks.md'") == .other("ENOENT: no such file or directory, open 'tasks.md'"))
    }

    @Test func network() {
        #expect(AgentFailure.classify("API Error: Connection error.") == .network)
        #expect(AgentFailure.classify("claude завершився з кодом 1\nError: getaddrinfo ENOTFOUND api.anthropic.com") == .network)
        #expect(AgentFailure.isNetwork("TypeError: fetch failed"))
        // окремий MCP-сервер недоступний — це не обрив мережі агента
        #expect(!AgentFailure.isNetwork("telegram MCP: connection refused"))
        #expect(AgentFailure.network.action == nil)
    }

    @Test func otherTakesMeaningfulLine() {
        #expect(AgentFailure.classify("claude завершився з кодом 1\n\ntelegram MCP: connection refused\nmore").reason == "telegram MCP: connection refused")
        #expect(AgentFailure.classify("claude завершився з кодом 2").reason == "claude завершився з кодом 2")
        #expect(AgentFailure.classify("").reason == "невідома помилка")
        #expect(AgentFailure.classify(String(repeating: "x", count: 200)).reason.count == 141)
    }

    @Test func queueEdit() {
        #expect(AgentJobKind.task(text: "a", project: "acme").replacingText(" b ") == .task(text: "b", project: "acme"))
        #expect(AgentJobKind.custom(prompt: "зроби").editableText == "зроби")
        #expect(AgentJobKind.reply(sessionId: "s", text: "так").replacingText("ні") == .reply(sessionId: "s", text: "ні"))
        #expect(AgentJobKind.zvodka.editableText == nil)
        #expect(AgentJobKind.custom(prompt: "x").replacingText("  ") == nil)
        #expect(AgentJobKind.custom(prompt: InboxSuggestion.marker + " …").editableText == nil)
    }
}
