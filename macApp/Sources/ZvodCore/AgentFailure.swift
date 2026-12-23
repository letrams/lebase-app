import Foundation

/// Чому впав запуск агента — людською мовою (`errors-empty.md`, `zvodka.md` «Помилки прогону зрозуміло»).
/// «OAuth session expired» → «Вхід протерміновано» з «Увійти знову»; «Файлу claude не існує» → «Claude Code не знайдено»
/// з «Вказати шлях…»; мережа — не помилка, а пауза (хід повертається на голову черги, `offline.md`).
public enum AgentFailure: Equatable, Sendable {
    case network
    case loginExpired
    /// API-ключ Anthropic не приймається — «Змінити ключ» у Налаштування → Агент.
    case apiKeyInvalid
    case claudeMissing
    /// Інше — перший змістовний рядок тексту помилки (до 140 символів).
    case other(String)

    public static func classify(_ text: String) -> AgentFailure {
        let t = text.lowercased()
        let missing = ["не існує", "doesn’t exist", "doesn't exist", "no such file or directory", "command not found", "claude code не знайдено"]
        if t.contains("claude"), missing.contains(where: t.contains) { return .claudeMissing }
        if t.contains("invalid api key") || t.contains("invalid x-api-key") { return .apiKeyInvalid }
        let login = ["oauth session expired", "oauth token has expired", "session expired", "not logged in", "please run /login",
                     "authentication_error", "401 unauthorized"]
        if login.contains(where: t.contains) { return .loginExpired }
        if isNetwork(text) { return .network }
        return .other(firstLine(text))
    }

    /// Обрив мережі в тексті помилки CLI (Node: ENOTFOUND, ECONNRESET…; Anthropic SDK: «Connection error»).
    /// «connection refused» без «api» — не мережа: так падає окремий MCP-сервер, а не сам агент.
    public static func isNetwork(_ text: String) -> Bool {
        let t = text.lowercased()
        let net = ["api error: connection error", "unable to connect to api", "connection error.", "enotfound", "eai_again",
                   "getaddrinfo", "econnreset", "etimedout", "enetunreach", "ehostunreach", "fetch failed", "socket hang up",
                   "network is unreachable", "request timed out", "could not resolve host"]
        return net.contains(where: t.contains)
    }

    /// Коротко, для заголовка «Збір не вдався · <причина>».
    public var reason: String {
        switch self {
        case .network: return "немає мережі"
        case .loginExpired: return "вхід у Claude протерміновано"
        case .apiKeyInvalid: return "API-ключ Anthropic не приймається"
        case .claudeMissing: return "Claude Code не знайдено"
        case .other(let s): return s
        }
    }

    /// Що зробити (назва кнопки з макета); nil — лише «Відкрити лог» / «Перезапустити».
    public var action: String? {
        switch self {
        case .loginExpired: return "Увійти знову"
        case .apiKeyInvalid: return "Змінити ключ"
        case .claudeMissing: return "Вказати шлях…"
        case .network, .other: return nil
        }
    }

    static func firstLine(_ text: String) -> String {
        let lines = text.split(separator: "\n").map { String($0).trimmed }.filter { !$0.isEmpty }
        // «claude завершився з кодом 1» — лише обгортка; змістовне — далі (хвіст stderr).
        let line = lines.first { !$0.lowercased().hasPrefix("claude завершився з кодом") } ?? lines.first ?? "невідома помилка"
        return line.count > 140 ? String(line.prefix(140)) + "…" : line
    }
}

/// Хто запустив Збір — видно в повідомленні коміту (`sync-history.md`) і в «Історії змін».
public enum ZvodkaTrigger: String, Codable, Sendable {
    case manual = "вручну"
    case schedule = "розклад"
}

public extension AgentJobKind {
    /// Текст, який можна «змінити» в рядку черги (`ST-10a`): задача, власний промпт, відповідь. Треди, збір, модулі — ні.
    var editableText: String? {
        switch self {
        case .task(let t, _): return t
        case .custom(let p): return AgentConversations.customTitle(p) == nil ? p : nil   // службові промпти (синк модуля, Inbox) — ні
        case .reply(_, let t): return t
        default: return nil
        }
    }

    /// Та сама задача з новим текстом; порожній текст або нередагований вид — nil.
    func replacingText(_ text: String) -> AgentJobKind? {
        let s = text.trimmed
        guard !s.isEmpty, editableText != nil else { return nil }
        switch self {
        case .task(_, let p): return .task(text: s, project: p)
        case .custom: return .custom(prompt: s)
        case .reply(let sid, _): return .reply(sessionId: sid, text: s)
        default: return nil
        }
    }
}
