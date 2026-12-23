import Foundation

/// API-ключ Anthropic у Налаштування → Агент і в онбордингу (`settings.md`, SET-06): перевірка до збереження в Keychain.
/// Спершу формат (без мережі), потім `GET /v1/models` з цим ключем — 200 = ключ живий, 401 = ні.
/// Ключ ніде не логуємо і не показуємо; тут лише рядок у заголовку запиту.
public enum AnthropicKey {
    public static let modelsURL = URL(string: "https://api.anthropic.com/v1/models?limit=1")!
    public static let apiVersion = "2023-06-01"

    /// Що не так з виглядом ключа; nil — схоже на ключ (перевіряти вже запитом).
    public static func formatProblem(_ raw: String) -> String? {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.isEmpty { return "Встав ключ" }
        if k.hasPrefix("sk-ant-oat") { return "Це токен підписки (claude setup-token), а не API-ключ — для підписки вибери «Мій Claude»" }
        guard k.hasPrefix("sk-ant-") else { return "API-ключ Anthropic починається з «sk-ant-»" }
        if k.contains(where: { $0.isWhitespace }) { return "У ключі пробіл чи перенос — скопіюй його ще раз цілим" }
        guard k.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }) else {
            return "У ключі зайві символи — скопіюй його ще раз з Console"
        }
        if k.count < 40 { return "Ключ закороткий — схоже, скопійовано не весь" }
        return nil
    }

    /// Запит перевірки: найдешевший GET, що вимагає ключа і не витрачає токенів.
    public static func request(key: String, timeout: TimeInterval = 10) -> URLRequest {
        var r = URLRequest(url: modelsURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.httpMethod = "GET"
        r.setValue(key.trimmingCharacters(in: .whitespacesAndNewlines), forHTTPHeaderField: "x-api-key")
        r.setValue(apiVersion, forHTTPHeaderField: "anthropic-version")
        return r
    }

    /// Результат перевірки ключа (SET-06b). Ключ зберігається лише після `canSave` — «зберегти без перевірки» немає.
    public enum Check: Equatable, Sendable {
        case valid
        /// 401 — ключ не приймається (неправильний, відкликаний).
        case invalid
        /// 403 — ключ є, але без доступу (організація вимкнула, права ключа).
        case forbidden
        /// 429 / 529 — ключ, найімовірніше, живий, але Anthropic зараз обмежує; можна зберегти.
        case busy
        /// Немає мережі — перевірити ще раз, щойно вона з'явиться; поки не зберігати.
        case offline
        /// Таймаут, DNS чи 5xx — перевірити не вдалося; не зберігати, «Перевірити» ще раз.
        case unreachable(String)

        /// Чи зберігати ключ (перевірку пройдено).
        public var canSave: Bool {
            switch self {
            case .valid, .busy: return true
            case .invalid, .forbidden, .offline, .unreachable: return false
            }
        }

        /// Повторити перевірку саму, коли повернеться мережа.
        public var retryWhenOnline: Bool { self == .offline }

        public enum Tone: Equatable, Sendable { case ok, bad, wait }

        /// Колір рядка під полем: зелений / червоний / жовтий.
        public var tone: Tone {
            switch self {
            case .valid, .busy: return .ok
            case .invalid, .forbidden: return .bad
            case .offline, .unreachable: return .wait
            }
        }

        /// Рядок під полем (SET-06b).
        public var line: String {
            switch self {
            case .valid: return "✓ ключ підходить"
            case .busy: return "✓ ключ підходить · Anthropic зараз перевантажений, запуски можуть чекати"
            case .invalid: return "✗ не підходить: ключ відкликано або з помилкою"
            case .forbidden: return "✗ не підходить: у ключа немає доступу до API (403)"
            case .offline: return "Немає мережі — перевірю, коли з’явиться. Поки не зберігаю."
            case .unreachable(let why): return "Не вдалося перевірити: \(why). Поки не зберігаю."
            }
        }
    }

    /// Останні 4 символи — єдине, що видно після збереження (SET-06b).
    public static func suffix(_ key: String) -> String { String(key.trimmingCharacters(in: .whitespacesAndNewlines).suffix(4)) }

    /// «••••••••••••7Kq2» у полі збереженого ключа.
    public static func masked(suffix: String) -> String { String(repeating: "•", count: 12) + suffix }

    /// «···7Kq2» у menu bar (OUT-02b).
    public static func short(suffix: String) -> String { "···" + suffix }

    /// Відповідь `/v1/models` → результат. `body` — лише для типу помилки, ключ у ньому не повертається.
    public static func classify(status: Int, body: Data? = nil) -> Check {
        switch status {
        case 200..<300: return .valid
        case 401: return .invalid
        case 403: return .forbidden
        case 429, 529: return .busy
        case 400:
            // 400 з authentication_error трапляється на зіпсованому заголовку — це той самий «ключ не той».
            if let body, String(decoding: body, as: UTF8.self).contains("authentication_error") { return .invalid }
            return .unreachable("відповідь 400")
        default: return .unreachable(status >= 500 ? "Anthropic відповів \(status), спробуй пізніше" : "відповідь \(status)")
        }
    }

    /// Помилка мережі → людський текст (без URL і заголовків).
    public static func classify(error: Error) -> Check {
        let ns = error as NSError
        if ns.domain == NSURLErrorDomain {
            switch ns.code {
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed: return .offline
            case NSURLErrorTimedOut: return .unreachable("Anthropic не відповів за 10 с")
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed, NSURLErrorCannotConnectToHost: return .unreachable("api.anthropic.com недоступний")
            default: break
            }
        }
        return .unreachable("помилка мережі")
    }
}
