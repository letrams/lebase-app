import Foundation

/// SET-03j «Канали · вибрати…» (20.11): аппка каналів джерела не знає — їх знає лише конектор. Тому список приносить
/// агент одним коротким ходом лише з цим сервером і лише читанням (`AgentConnectors.scope`), пише файл
/// `.lebase/sources/<сервер>.channels.json`, а аппка показує його галочками. Вибране — те саме поле `only` у config.json
/// (скіл Збору v6 читає лише перелічені), тож формат для Збору не змінився.
public enum SourceChannels {
    public static let marker = "[канали джерела]"

    public struct Item: Codable, Equatable, Sendable, Identifiable {
        /// «#team-dev», «особисті повідомлення», «Вхідні».
        public var name: String
        /// channel | dm | folder
        public var kind: String?
        public var id: String { name }
        public init(name: String, kind: String? = nil) { self.name = name; self.kind = kind }
    }

    public struct Snapshot: Codable, Equatable, Sendable {
        public var server: String
        public var fetchedAt: String?
        public var items: [Item]
        public init(server: String, fetchedAt: String? = nil, items: [Item]) { self.server = server; self.fetchedAt = fetchedAt; self.items = items }
        enum CodingKeys: String, CodingKey { case server, items; case fetchedAt = "fetched_at" }

        /// Канали без особистих — для «(18)».
        public var channelCount: Int { items.filter { $0.kind != "dm" }.count }
        public var hasDirect: Bool { items.contains { $0.kind == "dm" } }
    }

    /// Файл списку: назва сервера → безпечне імʼя (`claude.ai Slack` → `claude-ai-slack`).
    public static func file(lebase: URL, server: String) -> URL {
        let slug = server.lowercased().map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
            .split(separator: "-").joined(separator: "-")
        return lebase.appendingPathComponent(".lebase/sources/\(slug.isEmpty ? "source" : slug).channels.json")
    }

    public static func load(lebase: URL, server: String) -> Snapshot? {
        guard let d = try? Data(contentsOf: file(lebase: lebase, server: server)),
              var s = try? JSONDecoder().decode(Snapshot.self, from: d) else { return nil }
        var seen = Set<String>()
        s.items = s.items.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty && seen.insert($0.name.lowercased()).inserted }
        return s
    }

    /// Хід агента: лише цей сервер, лише читання; відповідь — файл, у чаті один рядок.
    public static func prompt(server: String, title: String, role: String, path: String) -> String {
        let what = role == "mail" ? "папки й мітки пошти (Вхідні, свої папки)" : "канали й групи, де я учасник, і чи є особисті повідомлення"
        let kinds = role == "mail" ? "\"folder\"" : "\"channel\" для каналів і груп, \"dm\" — один запис «особисті повідомлення», якщо вони є"
        return """
        \(marker)
        mcp:\(server)
        Через інструменти джерела «\(title)» — лише читання (list / search / get) — збери \(what). Нічого не надсилай, \
        не позначай прочитаним і не змінюй. Не читай вміст повідомлень — лише назви.
        Запиши JSON у файл \(path) (папку створи, якщо немає):
        {"server": "\(server)", "fetched_at": "<ISO-час>", "items": [{"name": "#team-dev", "kind": "channel"}]}
        kind — \(kinds). Канали — з «#» на початку, як у Slack. Не більше 200 записів, найактивніші першими.
        Відповідь у чаті — один рядок: «Знайшов N».
        """
    }

    /// Сервер з промпту — щоб дати агенту лише його (`AgentConnectors.scope`).
    public static func server(inPrompt p: String) -> String? {
        guard p.hasPrefix(marker) else { return nil }
        let lines = p.split(separator: "\n", omittingEmptySubsequences: false)
        guard lines.count > 1, lines[1].hasPrefix("mcp:") else { return nil }
        let name = lines[1].dropFirst(4).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }

    /// Назва запуску у вкладці «Агент»: «Канали «Slack»».
    public static func title(inPrompt p: String) -> String? {
        guard p.hasPrefix(marker), let o = p.range(of: "джерела «"), let c = p[o.upperBound...].range(of: "»") else { return nil }
        return "Канали «\(p[o.upperBound..<c.lowerBound])»"
    }

    /// `only` у config.json ↔ вибрані назви. Порожньо — усі.
    public static func selected(only: String?) -> [String] {
        (only ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    public static func only(_ names: [String]) -> String? {
        let n = names.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return n.isEmpty ? nil : n.joined(separator: ", ")
    }

    /// Рядок «Канали»: «усі, де я є (18) · особисті повідомлення» / «#team-dev, #releases і ще 2».
    public static func summary(only: String?, snapshot: Snapshot?, role: String) -> String {
        let sel = selected(only: only)
        guard sel.isEmpty else {
            return sel.count <= 3 ? sel.joined(separator: ", ") : sel.prefix(2).joined(separator: ", ") + " і ще \(sel.count - 2)"
        }
        let all = role == "mail" ? "усі папки" : "усі, де я є"
        guard let s = snapshot else { return all }
        let n = s.channelCount
        return all + (n > 0 ? " (\(n))" : "") + (s.hasDirect ? " · особисті повідомлення" : "")
    }
}
