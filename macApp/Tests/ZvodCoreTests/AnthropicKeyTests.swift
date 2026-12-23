import Foundation
import Testing
@testable import ZvodCore

@Suite struct AnthropicKeyTests {
    // Вигаданий ключ потрібного вигляду — не справжній.
    let fake = "sk-ant-api03-" + String(repeating: "A1b2_", count: 18)

    @Test func format() {
        #expect(AnthropicKey.formatProblem(fake) == nil)
        #expect(AnthropicKey.formatProblem("  \(fake)\n") == nil)
        #expect(AnthropicKey.formatProblem("") == "Встав ключ")
        #expect(AnthropicKey.formatProblem("hello")?.contains("sk-ant-") == true)
        #expect(AnthropicKey.formatProblem("sk-proj-abcdef")?.contains("sk-ant-") == true)
        #expect(AnthropicKey.formatProblem("sk-ant-api03-short")?.contains("закороткий") == true)
        #expect(AnthropicKey.formatProblem("sk-ant-api03-aaaa aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")?.contains("пробіл") == true)
        #expect(AnthropicKey.formatProblem("sk-ant-api03-ключ-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa")?.contains("символи") == true)
        #expect(AnthropicKey.formatProblem("sk-ant-oat01-" + String(repeating: "x", count: 60))?.contains("токен підписки") == true)
    }

    @Test func request() {
        let r = AnthropicKey.request(key: " \(fake) ")
        #expect(r.httpMethod == "GET")
        #expect(r.url?.host == "api.anthropic.com")
        #expect(r.url?.path == "/v1/models")
        #expect(r.value(forHTTPHeaderField: "x-api-key") == fake)
        #expect(r.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
        #expect(r.httpBody == nil)
    }

    @Test func classifyStatus() {
        #expect(AnthropicKey.classify(status: 200) == .valid)
        #expect(AnthropicKey.classify(status: 401) == .invalid)
        #expect(AnthropicKey.classify(status: 403) == .forbidden)
        #expect(AnthropicKey.classify(status: 429) == .busy)
        #expect(AnthropicKey.classify(status: 529).canSave)
        let body = Data(#"{"type":"error","error":{"type":"authentication_error","message":"invalid x-api-key"}}"#.utf8)
        #expect(AnthropicKey.classify(status: 400, body: body) == .invalid)
        let e500 = AnthropicKey.classify(status: 503)
        #expect(!e500.canSave && !e500.retryWhenOnline && e500.tone == .wait)
        #expect(e500.line.contains("503") && e500.line.contains("Поки не зберігаю"))
        #expect(!AnthropicKey.Check.invalid.canSave && AnthropicKey.Check.invalid.tone == .bad)
        #expect(AnthropicKey.Check.invalid.line == "✗ не підходить: ключ відкликано або з помилкою")
        #expect(AnthropicKey.Check.valid.line == "✓ ключ підходить")
        #expect(AnthropicKey.Check.busy.canSave && AnthropicKey.Check.busy.tone == .ok)
    }

    @Test func classifyNetwork() {
        let off = AnthropicKey.classify(error: URLError(.notConnectedToInternet))
        #expect(off == .offline)
        // Без мережі ключ не зберігається; перевірка повториться сама, коли мережа з'явиться.
        #expect(!off.canSave && off.retryWhenOnline)
        #expect(off.line == "Немає мережі — перевірю, коли з’явиться. Поки не зберігаю.")
        #expect(AnthropicKey.classify(error: URLError(.networkConnectionLost)) == .offline)
        let slow = AnthropicKey.classify(error: URLError(.timedOut))
        #expect(slow.line.contains("10 с") && !slow.retryWhenOnline && !slow.canSave)
    }

    @Test func suffixAndMask() {
        #expect(AnthropicKey.suffix(" \(fake)\n") == "1b2_")
        #expect(AnthropicKey.masked(suffix: "7Kq2") == "••••••••••••7Kq2")
        #expect(AnthropicKey.short(suffix: "7Kq2") == "···7Kq2")
    }
}
