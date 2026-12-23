import Foundation

/// SET-03c «Відʼєднати джерело»: що саме зробити і що сказати людині перед підтвердженням.
/// Свій MCP (доданий аппкою) — `claude mcp remove`, токен з Keychain, запис з `sources[]`;
/// чужий сервер Claude Code (claude.ai-конектор, плагін, доданий руками) — лише вимкнути в збір і забути прив'язки;
/// папка з файлами — прибрати запис без підтвердження (токена немає, файли не чіпаємо).
public struct SourceDisconnect: Equatable, Sendable {
    public enum Kind: String, Sendable { case folder, ownMcp, foreign }

    /// Прив'язка, яку забуваємо: сфера ← що саме («#web-dev» або «решта»).
    public struct Link: Equatable, Sendable {
        public let sphere: String
        public let match: String
    }

    public let name: String
    public let title: String
    public let kind: Kind
    /// Видалити запис Keychain `app.lebase.<name>`.
    public let deleteSecret: Bool
    public let links: [Link]
    /// Що Збір перестане читати: правила «що → сфера»; порожньо — усе джерело.
    public let reads: [String]
    /// Запис у config.json до відʼєднання — для «Підключити знову».
    public let previous: LebaseConfig.SourceBinding?
    let role: String

    /// Префікс сервісу Keychain (`app.lebase.<джерело>`, той самий, що `Secrets.prefix` в аппці).
    public static let keychainPrefix = "app.lebase."

    public var needsConfirm: Bool { kind != .folder }
    /// `claude mcp remove` лише для свого сервера.
    public var removesMcp: Bool { kind == .ownMcp }
    public var removeArgs: [String] { ["mcp", "remove", "--scope", "user", name] }

    /// SET-03c «Також відкликати доступ…»: де в сервісі відкликати доступ (відкриваємо сторінку — відкликає людина).
    /// claude.ai-конектор — сторінка конекторів; свій сервер відомого сервісу — його сторінка доступів; інше — nil (галочки немає).
    public var revoke: (service: String, place: String, url: String)? {
        if name.hasPrefix("claude.ai ") { return ("Claude", "сторінку конекторів", "https://claude.ai/settings/connectors") }
        guard kind == .ownMcp else { return nil }
        let n = (name + " " + title).lowercased()
        let known: [(String, String, String, String)] = [
            ("slack", "Slack", "сторінку застосунків", "https://slack.com/apps/manage"),
            ("github", "GitHub", "сторінку токенів", "https://github.com/settings/tokens"),
            ("notion", "Notion", "сторінку інтеграцій", "https://www.notion.so/my-integrations"),
            ("linear", "Linear", "налаштування API", "https://linear.app/settings/api"),
            ("atlassian", "Atlassian", "сторінку API-токенів", "https://id.atlassian.com/manage-profile/security/api-tokens"),
            ("jira", "Atlassian", "сторінку API-токенів", "https://id.atlassian.com/manage-profile/security/api-tokens"),
            ("google", "Google", "сторінку доступів", "https://myaccount.google.com/permissions"),
            ("gmail", "Google", "сторінку доступів", "https://myaccount.google.com/permissions"),
            ("todoist", "Todoist", "сторінку інтеграцій", "https://app.todoist.com/app/settings/integrations"),
        ]
        return known.first { n.contains($0.0) }.map { ($0.1, $0.2, $0.3) }
    }
    public var revokeURL: String? { revoke?.url }
    /// «Також відкликати доступ у Slack (відкрию сторінку застосунків)».
    public var revokeLabel: String? { revoke.map { "Також відкликати доступ у \($0.service) (відкрию \($0.place))" } }

    public static func plan(name: String, title: String? = nil, server: McpServer? = nil,
                            binding: LebaseConfig.SourceBinding?, hasSecret: Bool) -> SourceDisconnect {
        let kind: Kind
        if name.hasPrefix("folder:") { kind = .folder }
        else if name.hasPrefix("claude.ai ") || name.hasPrefix("plugin:") { kind = .foreign }
        else if binding?.custom == true || hasSecret || (server?.target.contains(Self.keychainPrefix) ?? false) { kind = .ownMcp }
        else { kind = .foreign }
        let shown = title ?? (kind == .folder ? "Папка " + String(name.dropFirst(7)) : server?.title.capitalizedFirst ?? name)
        var links: [Link] = []
        var reads: [String] = []
        for r in binding?.routes ?? [] {
            let m = r.match.trimmingCharacters(in: .whitespaces)
            guard !m.isEmpty else { continue }
            reads.append(m)
            if let s = r.sphere { links.append(Link(sphere: s, match: m)) }
        }
        for s in binding?.spheres ?? [] { links.append(Link(sphere: s, match: "решта")) }
        return SourceDisconnect(name: name, title: shown, kind: kind, deleteSecret: kind != .folder && hasSecret, links: links,
                                reads: reads, previous: binding, role: binding?.role ?? server?.guessedRole ?? "other")
    }

    public var confirmTitle: String { "Відʼєднати \(title)?" }

    /// SET-03d: звідки чужий конектор — у шапці підтвердження («Notion · з claude.ai»).
    public var origin: String? {
        guard kind == .foreign else { return nil }
        if name.hasPrefix("claude.ai ") { return "з claude.ai" }
        if name.hasPrefix("plugin:") { return "з плагіна" }
        return "з Claude Code"
    }

    /// SET-03d: перше речення підтвердження для чужого конектора; далі — жирне «Конектор лишається в Claude Code» і `foreignTail`.
    public var foreignLead: String? {
        guard kind == .foreign else { return nil }
        if name.hasPrefix("claude.ai ") { return "Цей конектор підключено в Claude (claude.ai), не в Lebase." }
        if name.hasPrefix("plugin:") { return "Цей конектор підключено плагіном Claude Code, не в Lebase." }
        return "Цей конектор підключено в Claude Code, не в Lebase."
    }
    public static let foreignKeeps = "Конектор лишається в Claude Code"
    public static let foreignTail = " — Lebase лише перестане його читати у Зборі і прибере прив’язки до сфер."

    /// Кнопка підтвердження: чужий — «Не читати в Lebase» (нічого не видаляє), свій — «Відʼєднати».
    public var confirmButton: String { kind == .foreign ? "Не читати в Lebase" : "Відʼєднати" }

    /// SET-03d, жовта помилка `claude mcp remove`: що виконати руками.
    public var manualRemoveCommand: String { "claude mcp remove \(name)" }
    public var removeFailedTitle: String { "Не вдалося прибрати «\(name)» з Claude Code: claude mcp remove завершився з помилкою" }

    /// «Що зміниться» (макет SET-03c), по рядку.
    public func lines(sphereTitle: (String) -> String) -> [String] {
        var out: [String] = []
        out.append(reads.isEmpty ? "Збір більше не читає \(title) — нове звідти не прийде."
                                 : "Збір більше не читає \(reads.joined(separator: ", ")) — нове звідти не прийде.")
        switch kind {
        case .ownMcp:
            out.append(deleteSecret ? "Токен видалю з Keychain; MCP-сервер прибираю з конфігу агента." : "MCP-сервер прибираю з конфігу агента.")
        case .foreign:
            out.append((deleteSecret ? "Токен видалю з Keychain. " : "") + "Конектор лишається в Claude Code — Lebase лише перестає брати його в збір.")
        case .folder:
            out.append("Файли в папці не чіпаю.")
        }
        out.append("Задачі, нотатки і треди, що вже прийшли звідти, лишаються як є.")
        if !links.isEmpty {
            var order: [String] = []
            var bySphere: [String: [String]] = [:]
            for l in links {
                if bySphere[l.sphere] == nil { order.append(l.sphere) }
                bySphere[l.sphere, default: []].append(l.match)
            }
            let text = order.map { "\(sphereTitle($0)): \(bySphere[$0]!.joined(separator: ", "))" }.joined(separator: "; ")
            out.append("Прив’язки до сфер (\(text)) забуваю.")
        }
        return out
    }

    /// Тост «Після»: «Slack ACME відʼєднано · токен видалено».
    public var doneText: String { "\(title) відʼєднано" + (deleteSecret ? " · токен видалено" : "") }

    /// Запис у config.json: свій сервер і папка — геть зі `sources[]`; чужий — вимкнено, без прив'язок.
    public func apply(_ c: inout LebaseConfig) {
        switch kind {
        case .folder, .ownMcp:
            c.sources.removeAll { $0.name == name }
        case .foreign:
            var b = c.sources.first { $0.name == name } ?? .init(name: name, role: role)
            b.enabled = false; b.routes = nil; b.spheres = []
            c.sources.removeAll { $0.name == name }
            c.sources.append(b)
        }
    }

    /// «Підключити знову» для чужого сервера і папки: повернути запис як був. Свій сервер — заново через «Свій MCP-сервер».
    public func restore(_ c: inout LebaseConfig) {
        c.sources.removeAll { $0.name == name }
        if let p = previous { c.sources.append(p) }
        else if kind == .foreign { c.sources.append(.init(name: name, role: role)) }
    }
}


/// «Свій MCP-сервер» (SET-03b): токен вставляють прямо в команду (`npx -y @acme/crm-mcp --token …`, `API_KEY=… npx …`) —
/// аппка виймає його в Keychain, а в команді лишає змінну оточення, яку обгортка заповнює з Keychain при запуску.
public enum McpCommandSecret {
    public struct Split: Equatable, Sendable {
        /// Команда без токена: значення замінено на `"$ENV"` або змінну прибрано з початку.
        public let command: String
        public let env: String
        public let secret: String
    }

    static let flags: Set<String> = ["--token", "--api-key", "--apikey", "--key", "--secret", "--password", "--access-token",
                                     "--auth-token", "--api-token", "--bearer"]
    public static let defaultEnv = "LEBASE_TOKEN"

    /// Перший токен у команді; nil — немає (або там лише заглушка «…», «<token>», «$VAR»).
    public static func split(_ command: String) -> Split? {
        var parts = command.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        // API_KEY=xxx npx … — змінні оточення на початку.
        var i = 0
        while i < parts.count, let eq = parts[i].firstIndex(of: "="), isEnvName(String(parts[i][..<eq])) {
            let name = String(parts[i][..<eq]), value = String(parts[i][parts[i].index(after: eq)...])
            if isSecretName(name), isValue(value) {
                parts.remove(at: i)
                return Split(command: parts.joined(separator: " "), env: name, secret: unquote(value))
            }
            i += 1
        }
        for j in parts.indices {
            let p = parts[j]
            if let eq = p.firstIndex(of: "="), flags.contains(String(p[..<eq]).lowercased()) {
                let value = String(p[p.index(after: eq)...])
                guard isValue(value) else { continue }
                parts[j] = String(p[..<eq]) + "=\"$\(defaultEnv)\""
                return Split(command: parts.joined(separator: " "), env: defaultEnv, secret: unquote(value))
            }
            if flags.contains(p.lowercased()), j + 1 < parts.count, isValue(parts[j + 1]) {
                let value = parts[j + 1]
                parts[j + 1] = "\"$\(defaultEnv)\""
                return Split(command: parts.joined(separator: " "), env: defaultEnv, secret: unquote(value))
            }
        }
        return nil
    }

    static func isEnvName(_ s: String) -> Bool {
        !s.isEmpty && s.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber || $0 == "_") } && !(s.first?.isNumber ?? true)
    }

    static func isSecretName(_ s: String) -> Bool {
        ["TOKEN", "KEY", "SECRET", "PASSWORD", "BEARER"].contains { s.contains($0) }
    }

    static func isValue(_ v: String) -> Bool {
        let t = unquote(v)
        if t.isEmpty || t.hasPrefix("$") || t.hasPrefix("-") { return false }
        if t.allSatisfy({ $0 == "." || $0 == "…" }) { return false }
        if t.hasPrefix("<") && t.hasSuffix(">") { return false }
        return true
    }

    static func unquote(_ v: String) -> String {
        if v.count >= 2, let f = v.first, f == v.last, f == "\"" || f == "'" { return String(v.dropFirst().dropLast()) }
        return v
    }

    /// URL (HTTP/SSE): `…/sse` — транспорт sse, інакше http.
    public static func transport(forURL url: String) -> String {
        let path = (URL(string: url.trimmingCharacters(in: .whitespaces))?.path ?? url).lowercased()
        return path.hasSuffix("/sse") || path.hasSuffix("/sse/") ? "sse" : "http"
    }

    /// Ім'я сервера для `claude mcp add`: нижній регістр, пробіли → «-».
    public static func serverName(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: " ", with: "-")
    }
}

/// SET-03b «Перевірити» (20.11): чи відповідає свій MCP-сервер, до `claude mcp add`. Команда — запуск з `initialize`
/// у stdin (JSON-RPC по рядку) і чекаємо відповідь; URL — POST `initialize`. Нічого не зберігаємо.
public enum McpProbe {
    public static let initialize = #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"lebase-probe","version":"1"}}}"#
    public static let initialized = #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#
    public static let toolsList = #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#

    /// SET-03b (20.11): інструмент сервера після «Перевірити». `writes` — Збір його не викличе (`SourceToolGuard`).
    public struct Tool: Equatable, Sendable, Identifiable {
        public var name: String
        public var summary: String
        public var writes: Bool
        public var id: String { name }
        public init(name: String, summary: String, writes: Bool) { self.name = name; self.summary = summary; self.writes = writes }
    }

    /// Відповідь на `tools/list` (id 2): назва, перше речення опису, чи пише назовні.
    public static func parseTools(_ output: String) -> [Tool]? {
        for raw in output.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("data:") { line = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
            guard line.hasPrefix("{"), let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  (o["id"] as? Int) == 2 else { continue }
            guard let r = o["result"] as? [String: Any], let list = r["tools"] as? [[String: Any]] else { return [] }
            return list.compactMap { t in
                guard let n = t["name"] as? String, !n.isEmpty else { return nil }
                let d = (t["description"] as? String ?? "").replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
                let first = d.split(separator: ".", maxSplits: 1).first.map(String.init) ?? d
                let a = t["annotations"] as? [String: Any]
                return Tool(name: n, summary: String(first.prefix(90)),
                            writes: writes(name: n, readOnly: a?["readOnlyHint"] as? Bool, destructive: a?["destructiveHint"] as? Bool))
            }
        }
        return nil
    }

    /// SET-03r: «пише» — з анотацій сервера (`readOnlyHint` / `destructiveHint`), без них — за назвою (`SourceToolGuard`);
    /// сумнівне — «пише».
    public static func writes(name: String, readOnly: Bool?, destructive: Bool?) -> Bool {
        if destructive == true { return true }
        if readOnly == true { return false }
        if readOnly == false { return true }
        return SourceToolGuard.blocks("mcp__probe__" + name)
    }

    /// Галочка «брати в збір» за замовчуванням: читальні, крім пошукових (`search`, `query`, `find`…) — ті агент
    /// викликає лише з конкретним запитом, Збору вони не потрібні.
    public static func defaultTake(_ t: Tool) -> Bool {
        guard !t.writes else { return false }
        let first = SourceToolGuard.words(t.name).first ?? ""
        return !["search", "query", "find", "lookup", "browse"].contains(first)
    }

    /// «7 інструментів · 2 пишуть назовні — Збір їх не викликає».
    public static func toolsLine(_ tools: [Tool]) -> String {
        let n = tools.count, w = tools.filter(\.writes).count
        var s = "\(n) \(Plural.uk(n, "інструмент", "інструменти", "інструментів"))"
        if w > 0 { s += " · \(w) \(Plural.uk(w, "пише", "пишуть", "пишуть")) назовні — Збір \(w == 1 ? "його" : "їх") не викликає" }
        return s
    }

    public enum Result: Equatable, Sendable {
        case ok(name: String?)
        case needsLogin
        case failed(String)

        /// Рядок під формою.
        public var text: String {
            switch self {
            case .ok(let n): return "✓ відповідає" + (n.map { " · \($0)" } ?? "")
            case .needsLogin: return "✓ сервер є — потрібен вхід (після «Додати» Claude відкриє браузер)"
            case .failed(let why): return "не відповідає: \(why)"
            }
        }
        public var isOK: Bool { if case .failed = self { return false }; return true }
    }

    /// Відповідь на `initialize` у виводі (stdio — рядки JSON; HTTP — JSON або SSE «data: …»).
    public static func parse(_ output: String) -> Result? {
        for raw in output.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("data:") { line = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces) }
            guard line.hasPrefix("{"), let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  (o["id"] as? Int) == 1 else { continue }
            if let r = o["result"] as? [String: Any] {
                return .ok(name: (r["serverInfo"] as? [String: Any])?["name"] as? String)
            }
            if let e = o["error"] as? [String: Any] { return .failed((e["message"] as? String) ?? "помилка initialize") }
        }
        return nil
    }

    /// Команда, як її запускатиме Claude: `KEY=v cmd args` → env + argv.
    public static func argv(_ command: String) -> (env: [String: String], args: [String]) {
        var env: [String: String] = [:]
        var parts = command.split(separator: " ").map(String.init)
        while let f = parts.first, f.contains("="), !f.hasPrefix("-"), f.first?.isLetter == true {
            let kv = f.split(separator: "=", maxSplits: 1).map(String.init)
            if kv.count == 2 { env[kv[0]] = kv[1] }
            parts.removeFirst()
        }
        return (env, parts)
    }
}

/// SET-03k «Файли» (20.11): що лежить у папці-джерелі — розширення за кількістю, скільки файлів, чи є підпапки.
public struct FolderFiles: Equatable, Sendable {
    public var count: Int
    public var exts: [String]
    public var subfolders: Bool
    public var partial: Bool
    public init(count: Int, exts: [String], subfolders: Bool, partial: Bool) {
        self.count = count; self.exts = exts; self.subfolders = subfolders; self.partial = partial
    }

    /// Без прихованих; до `limit` файлів (далі — «partial»). nil — папки немає.
    public static func scan(_ path: String, limit: Int = 5000) -> FolderFiles? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue,
              let e = fm.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else { return nil }
        var n = 0, sub = false, counts: [String: Int] = [:], partial = false
        for case let u as URL in e {
            if (try? u.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true { sub = true; continue }
            n += 1
            let x = u.pathExtension.lowercased()
            if !x.isEmpty { counts[x, default: 0] += 1 }
            if n >= limit { partial = true; break }
        }
        let exts = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map(\.key)
        return FolderFiles(count: n, exts: exts, subfolders: sub, partial: partial)
    }

    /// «.md .txt .vtt · 42 файли · підпапки теж».
    public var label: String {
        var p: [String] = []
        if !exts.isEmpty { p.append(exts.prefix(4).map { "." + $0 }.joined(separator: " ") + (exts.count > 4 ? " …" : "")) }
        p.append((partial ? "понад " : "") + "\(count) " + (count % 10 == 1 && count % 100 != 11 ? "файл" : (2...4).contains(count % 10) && !(12...14).contains(count % 100) ? "файли" : "файлів"))
        if subfolders { p.append("підпапки теж") }
        return p.joined(separator: " · ")
    }
}
