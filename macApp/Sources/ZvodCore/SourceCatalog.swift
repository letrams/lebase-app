import Foundation

/// Каталог джерел за ролями (макет «Джерела → Додати джерело»): що можна підключити і як —
/// готовий конектор claude.ai, MCP-сервер Claude Code або папка з файлами.
public struct SourceCatalogItem: Equatable, Sendable, Identifiable {
    /// `builtin` — вбудоване джерело Lebase зі своїм входом (Jira, 20.11).
    public enum Kind: String, Sendable { case connector, mcp, folder, builtin }
    public let name: String
    public let letter: String
    public let kind: Kind
    public let about: String
    /// Як впізнати вже підключений сервер у `claude mcp list` (підрядок у назві, нижній регістр).
    public let match: [String]
    public var id: String { name }

    public var kindTitle: String {
        switch kind { case .connector: return "готовий конектор"; case .mcp: return "через MCP"; case .folder: return "папка з файлами"; case .builtin: return "вбудоване в Lebase" }
    }

    public func isConnected(in servers: [McpServer]) -> Bool {
        guard !match.isEmpty else { return false }
        return servers.contains { s in s.status == .connected && match.contains { s.name.lowercased().contains($0) } }
    }
}

public enum SourceCatalog {
    /// Що роль дає Lebase (рядок над списком).
    public static let roleNote: [String: String] = [
        "meetings": "Будь-яке джерело мітів дає Lebase одне й те саме: назва, дата, учасники, самарі, action items. Тому збір і хвости працюють однаково — хоч з Granola, хоч з Notion.",
        "chats": "З чатів збір бере лише згадки й відповіді тобі (або все нове — у налаштуваннях джерела) і розкладає по сферах за каналами й папками.",
        "mail": "З пошти — листи, де від тебе чогось чекають: питання, домовленості, дедлайни.",
        "calendar": "Календар дає «Сьогодні» розклад на сьогодні й завтра — з Календаря macOS (вбудоване джерело) або від Збору.",
        "tasks": "Трекери — твої задачі і борда команди; змін з аппки в трекер немає.",
        "notes": "Нотатки й документи — як джерело нового, не як база: збір шукає там домовленості й задачі.",
        "code": "Код — PR на ревʼю, згадки, падіння CI.",
        "other": "Будь-що інше — свій MCP або опиши словами, агент знайде чи напише адаптер.",
    ]

    public static let items: [String: [SourceCatalogItem]] = [
        "meetings": [
            .init(name: "Granola", letter: "G", kind: .connector, about: "самарі, учасники, action items", match: ["granola"]),
            .init(name: "Notion AI · нотатки мітів", letter: "N", kind: .mcp, about: "через Notion MCP — сторінки з бази «Meetings»", match: ["notion"]),
            .init(name: "Otter.ai", letter: "O", kind: .mcp, about: "транскрипти і самарі", match: ["otter"]),
            .init(name: "Fireflies", letter: "F", kind: .mcp, about: "транскрипти, action items", match: ["fireflies"]),
            .init(name: "Zoom / Google Meet", letter: "Zo", kind: .connector, about: "транскрипти після дзвінка", match: ["zoom", "meet"]),
            .init(name: "Папка з транскриптами", letter: "П", kind: .folder, about: "будь-які .md / .txt / .vtt — напр. експорт з іншого сервісу", match: []),
        ],
        "chats": [
            .init(name: "Slack", letter: "S", kind: .connector, about: "згадки, DM, вибрані канали", match: ["slack"]),
            .init(name: "Telegram", letter: "T", kind: .mcp, about: "лише вибрані папки чатів, читання", match: ["telegram"]),
            .init(name: "Discord", letter: "D", kind: .mcp, about: "сервери і DM", match: ["discord"]),
            .init(name: "Microsoft Teams", letter: "Te", kind: .mcp, about: "чати і канали", match: ["teams"]),
            .init(name: "WhatsApp", letter: "W", kind: .mcp, about: "особисті й групові чати", match: ["whatsapp"]),
        ],
        "mail": [
            .init(name: "Gmail", letter: "G", kind: .connector, about: "листи, де від тебе чогось чекають", match: ["gmail"]),
            .init(name: "Outlook", letter: "O", kind: .mcp, about: "пошта Microsoft 365", match: ["outlook"]),
            .init(name: "Папка з листами", letter: "П", kind: .folder, about: ".eml / .mbox експорт", match: []),
        ],
        "calendar": [
            .init(name: "Google Calendar", letter: "G", kind: .connector, about: "зустрічі на сьогодні й завтра", match: ["calendar"]),
            .init(name: "Outlook Calendar", letter: "O", kind: .mcp, about: "календар Microsoft 365", match: ["outlook"]),
        ],
        "tasks": [
            .init(name: "Jira", letter: "J", kind: .builtin, about: "дошки й задачі, вхід токеном у Lebase", match: ["jira-builtin"]),
            .init(name: "Jira / Confluence", letter: "J", kind: .connector, about: "через конектор claude.ai — коментарі, Confluence", match: ["atlassian", "jira"]),
            .init(name: "Linear", letter: "L", kind: .connector, about: "задачі й цикли", match: ["linear"]),
            .init(name: "ClickUp", letter: "C", kind: .connector, about: "задачі і списки", match: ["clickup"]),
            .init(name: "monday.com", letter: "M", kind: .connector, about: "дошки і задачі", match: ["monday"]),
            .init(name: "Asana", letter: "A", kind: .mcp, about: "задачі і проєкти", match: ["asana"]),
            .init(name: "Todoist", letter: "T", kind: .mcp, about: "особисті задачі", match: ["todoist"]),
        ],
        "notes": [
            .init(name: "Notion", letter: "N", kind: .connector, about: "сторінки і бази — як джерело, не як база", match: ["notion"]),
            .init(name: "Google Drive", letter: "G", kind: .connector, about: "документи і таблиці", match: ["drive"]),
            .init(name: "Confluence", letter: "C", kind: .connector, about: "простори команди", match: ["atlassian", "confluence"]),
            .init(name: "Obsidian", letter: "O", kind: .folder, about: "папка vault — читаю нове", match: []),
        ],
        "code": [
            .init(name: "GitHub", letter: "G", kind: .mcp, about: "PR на ревʼю, згадки, CI — через gh або GitHub MCP", match: ["github"]),
            .init(name: "GitLab", letter: "GL", kind: .mcp, about: "MR на ревʼю, пайплайни", match: ["gitlab"]),
        ],
        "other": [],
    ]

    /// Пошук по всьому каталогу («Знайти: Notion, Linear, Teams…»).
    public static func search(_ q: String) -> [(role: String, item: SourceCatalogItem)] {
        let t = q.trimmingCharacters(in: .whitespaces).lowercased()
        guard !t.isEmpty else { return [] }
        return SourceRole.all.flatMap { r in (items[r.id] ?? []).filter { $0.name.lowercased().contains(t) || $0.about.lowercased().contains(t) }.map { (r.id, $0) } }
    }

    /// Прохання агенту підключити MCP-сервер до Claude Code.
    public static func connectPrompt(_ it: SourceCatalogItem, role: String) -> String {
        "Підключи джерело «\(it.name)» (\(SourceRole.title(role).lowercased())) як MCP-сервер до Claude Code: знайди офіційний або найнадійніший сервер, " +
        "скажи, що він читатиме і які дані потрібні; токен проси вставити в Налаштування → Сфери і джерела → «Свій MCP-сервер» (Keychain), сам у файли не пиши. " +
        "Команду `claude mcp add --scope user …` запускай лише після мого «так»."
    }
}
