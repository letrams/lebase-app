import Foundation

/// Чому агент не може працювати зараз (макет «Агент: ліміт підписки, денний ліміт, кошти на ключі, вихід з акаунта»).
/// Задача при цьому не губиться: стоїть у черзі, доки людина не вибере, що робити.
public enum AgentLimit: Equatable, Sendable {
    /// Вікно використання Pro/Max закінчилось; `resetsAt` — коли відновиться (якщо CLI сказав).
    case usage(resetsAt: Date?)
    /// HTTP 402 / credit balance — на API-ключі немає коштів.
    case credits
    /// 401 / not logged in / токен прострочено — треба увійти знову.
    case auth
    /// API-ключ Anthropic не приймається (401 / «Invalid API key») — хід ішов через ключ: виправляти ключ, не вхід у Claude Code.
    case apiKey
    /// Денний ліміт запусків, який людина сама поставила в налаштуваннях.
    case daily(used: Int, limit: Int)
    /// Денний ліміт у доларах — з API-ключем (`AgentBudget`): витрачено за сьогодні з ліміту.
    case dailyCost(spent: Double, limit: Double)

    public var title: String {
        switch self {
        case .usage: return "Ліміт підписки Claude"
        case .credits: return "На API-ключі закінчились кошти"
        case .auth: return "Підписка неактивна або вийшов з акаунта"
        case .apiKey: return "API-ключ Anthropic не приймається"
        case .daily(let u, let l): return "Денний ліміт Lebase · \(u) з \(l)"
        case .dailyCost(let s, let l): return "Денний ліміт Lebase · \(AgentBudget.usd(s)) з \(AgentBudget.usd(l))"
        }
    }

    /// Денний ліміт Lebase — у запусках чи в доларах.
    public var isDaily: Bool {
        switch self {
        case .daily, .dailyCost: return true
        default: return false
        }
    }

    /// Чи відновиться саме (за часом), без дій людини.
    public var resumesAt: Date? {
        if case .usage(let d) = self { return d }
        return nil
    }

    /// Ліміт з огляду на те, чим ішов хід: з API-ключем «не авторизований» — це ключ, а не вхід (`agent.md`).
    public func forRun(usedApiKey: Bool) -> AgentLimit {
        usedApiKey && self == .auth ? .apiKey : self
    }

    /// Текстовий `claude -p` аппки (онбординг, «Про тебе», сфери словами) впав через вхід: не увійдено, вхід протух чи ключ невірний.
    /// Тоді людині — «Claude не увійшов», а не «агент не відповів як треба».
    public static func needsLogin(stdout: String, stderr: String) -> Bool {
        switch detect(stdout + "\n" + stderr) {
        case .auth?, .apiKey?: return true
        default: return false
        }
    }

    /// Розпізнати ліміт у тексті помилки CLI (result.errors / result / stderr). nil — звичайна помилка.
    public static func detect(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> AgentLimit? {
        let t = text.lowercased()
        if t.contains("credit balance") || t.contains("402") && t.contains("payment") || t.contains("insufficient credit") {
            return .credits
        }
        if t.contains("invalid api key") || t.contains("invalid x-api-key") { return .apiKey }
        if t.contains("not logged in") || t.contains("please run /login")
            || t.contains("failed to authenticate") || t.contains("claude auth login") || t.contains("cannot be renewed")
            || t.contains("oauth token has expired") || t.contains("oauth session expired") || t.contains("authentication_error") || t.contains("401 unauthorized")
            || t.contains("subscription") && (t.contains("inactive") || t.contains("expired")) {
            return .auth
        }
        let usage = ["usage limit", "limit reached", "hit your limit", "rate_limit", "out of extra usage", "weekly limit", "5-hour limit"]
        guard usage.contains(where: t.contains) else { return nil }
        return .usage(resetsAt: resetTime(text, now: now, calendar: calendar))
    }

    /// «Claude AI usage limit reached|1762534800» (epoch) або «… resets 6:40pm» / «resets 18:40» / «resets 6pm (Europe/Kyiv)».
    static func resetTime(_ text: String, now: Date, calendar: Calendar) -> Date? {
        if let r = text.range(of: #"\|(\d{10})"#, options: .regularExpression) {
            let digits = text[r].dropFirst()
            if let epoch = TimeInterval(digits) { return Date(timeIntervalSince1970: epoch) }
        }
        let lower = text.lowercased()
        guard let r = lower.range(of: #"resets?(?: at)? (\d{1,2})(?::(\d{2}))?\s*(am|pm)?"#, options: .regularExpression) else { return nil }
        let frag = String(lower[r])
        let nums = frag.split(whereSeparator: { !$0.isNumber }).compactMap { Int($0) }
        guard var h = nums.first else { return nil }
        let m = nums.count > 1 ? nums[1] : 0
        if frag.hasSuffix("pm"), h < 12 { h += 12 }
        if frag.hasSuffix("am"), h == 12 { h = 0 }
        guard (0...23).contains(h), (0...59).contains(m) else { return nil }
        var c = calendar.dateComponents([.year, .month, .day], from: now)
        c.hour = h; c.minute = m
        guard let today = calendar.date(from: c) else { return nil }
        return today > now ? today : calendar.date(byAdding: .day, value: 1, to: today)
    }
}
