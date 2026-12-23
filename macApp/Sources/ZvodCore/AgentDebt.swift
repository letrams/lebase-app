import Foundation

// Дрібна логіка до макета «Борг 10.11 — Агент» (MAIN-04f) і «Поза вікном, Налаштування, Сфери» (SET-12).

extension AgentProfileRoute {
    /// ST-04 кілька профілів: не більше `max` кнопок «Інший акаунт: <назва>», решта — у «Інший профіль…».
    public static func split(_ alternatives: [String?], max: Int = 2) -> (buttons: [String?], more: [String?]) {
        (Array(alternatives.prefix(max)), Array(alternatives.dropFirst(max)))
    }

    /// «⏸ Ліміт підписки olena@example.com до 16:30»: акаунт профілю з `auth status`, без нього — коротка назва профілю.
    public static func limitHeadline(account: String?, profile: String?, until: String?) -> String {
        let who = account.flatMap { $0.isEmpty ? nil : $0 } ?? shortName(profile)
        return "⏸ Ліміт підписки \(who)" + (until.map { " до \($0)" } ?? "")
    }
}

extension AgentConversationList {
    /// Тост «Копіювати всю розмову» — однаковий у треді, «Новому модулі» і MAIN-04d.
    public static func copiedToast(_ n: Int) -> String {
        "Розмову скопійовано · \(n) \(plural(n, "повідомлення", "повідомлення", "повідомлень")), як Markdown"
    }

    /// Скільки повідомлень у розмові для тосту: мої, агента і помилки, без блоків кроків.
    public static func messageCount(_ msgs: [AgentConversationMessage]) -> Int {
        msgs.filter { $0.role != .steps }.count
    }
}

extension TaskThread {
    /// «Копіювати всю розмову» у треді: Markdown, як у вкладці «Агент» (`AgentConversationList.markdown`).
    public func markdown(timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA"); f.timeZone = timeZone; f.dateFormat = "dd.MM HH:mm"
        var out = ["# \(file ?? task)"]
        for m in messages {
            let who: String
            switch m.author {
            case .me: who = "**Ти**"
            case .agent: who = "**Агент**"
            case .error: who = "**Помилка**"
            }
            out.append("\(who) · \(f.string(from: m.at))\n\n\(m.text.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return out.joined(separator: "\n\n")
    }
}

/// MAIN-04d картка «Зміна модуля «Спринт» · v5 → v6» з одним рядком, що змінилось.
public enum ModuleChangeCard {
    /// Назва: з версіями, коли є пропозиція; інакше — поточна версія модуля, якщо відома.
    public static func title(name: String, proposal: ModuleProposal?, version: Int?) -> String {
        if let p = proposal { return "Зміна модуля «\(name)» · v\(p.fromVersion) → v\(p.toVersion)" }
        if let v = version { return "Зміна модуля «\(name)» · v\(v)" }
        return "Зміна модуля «\(name)»"
    }

    /// Один рядок: назва картки зміни (з усіх ходів версії, `combinedCard`), без пропозиції — з відповіді останнього ходу,
    /// далі — запит. «· превʼю на місці», поки зміна чекає рішення у вкладці модуля.
    public static func line(proposal: ModuleProposal?, lastReply: String?, request: String?) -> String? {
        let what = proposal?.combinedCard?.title
            ?? ModuleProposal.card(from: lastReply)?.title
            ?? request.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        let base = what.map { $0.count > 90 ? String($0.prefix(90)) + "…" : $0 }
        guard proposal != nil else { return base }
        return [base, "превʼю на місці"].compactMap { $0 }.joined(separator: " · ")
    }
}

/// SET-12: запасна панель меню menu bar (правий ⌘ + ⌥, іконку сховав виріз) — під вирізом, по його центру.
public enum FallbackMenuPlacement {
    /// Відступ від низу menu bar / вирізу до панелі (макет: виріз 26, панель з 34).
    public static let gap: Double = 8

    /// Початок панелі (лівий нижній кут, координати AppKit). `menuBarBottom` — низ menu bar (`visibleFrame.maxY`, коли
    /// menu bar не ховається); `safeTop` — висота вирізу (`safeAreaInsets.top`); `notchMidX` — центр вирізу (між
    /// `auxiliaryTopLeftArea` і `auxiliaryTopRightArea`), без вирізу — центр екрана. Панель не виходить за краї екрана.
    public static func origin(screen: Frame, menuBarBottom: Double, safeTop: Double, notchMidX: Double?,
                              width: Double, height: Double, margin: Double = 8) -> (x: Double, y: Double) {
        let barBottom = min(menuBarBottom, screen.maxY - safeTop)
        let top = barBottom - gap
        let mid = notchMidX ?? (screen.x + screen.width / 2)
        let x = min(max(mid - width / 2, screen.x + margin), screen.x + screen.width - margin - width)
        return (x, top - height)
    }

    /// Рамка екрана (AppKit: початок — лівий нижній кут).
    public struct Frame: Equatable, Sendable {
        public var x, y, width, height: Double
        public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
        public var maxY: Double { y + height }
    }
}

extension LebaseConfig.SourceBinding {
    /// «Нова сфера» в Налаштуваннях: джерела — лише з підключених (SET-12). Папки (`folder:`) підключені завжди;
    /// MCP — коли `claude mcp list` каже «Connected». Список серверів ще не читали (nil) — увімкнені в збір.
    public static func connected(_ bindings: [Self], servers: [McpServer]?) -> [Self] {
        guard let servers else { return bindings.filter(\.enabled) }
        let on = Set(servers.filter { $0.status == .connected }.map(\.name))
        let onTitles = Set(servers.filter { $0.status == .connected }.map { $0.title.lowercased() })
        return bindings.filter { b in
            b.name.hasPrefix("folder:") || on.contains(b.name) || onTitles.contains(McpServer.title(of: b.name).lowercased())
        }
    }
}
