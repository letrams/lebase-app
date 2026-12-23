import Foundation

/// SET-03f «Нове джерело за хвилину»: назва сервісу → (уже підключений конектор | один короткий хід агента) →
/// «знайшов готове» (токен → Keychain, `claude mcp add` робить аппка) або «зроблю адаптер модулем» → перевірка.
/// JSON людина не бачить (агент повертає один блок ```source {json}```, аппка його розбирає тут), а команду запуску
/// і звідки пакет — бачить на картці до «Підключити» (`installLine`).
public struct SourceQuick: Equatable, Sendable {
    public enum Kind: String, Sendable { case found, notFound }

    /// Як запускати готовий сервер: команда (npx/uvx/…) або URL HTTP/SSE.
    public enum Install: Equatable, Sendable {
        case command(String)
        case url(String)
    }

    public var kind: Kind
    /// Назва для людей: «PeopleForce».
    public var service: String
    /// Ім'я сервера для `claude mcp add` (і для Keychain `app.lebase.<server>`).
    public var server: String
    public var install: Install?
    /// Змінна оточення, з якої сервер бере токен (`PEOPLEFORCE_API_KEY`); nil — токен не потрібен (URL входить сам).
    public var tokenEnv: String?
    public var author: String?
    public var link: String?
    /// «Що братиму в збір» — 2–4 пункти.
    public var take: [String]
    /// Роль джерела (`SourceRole`), «other» — якщо агент не впевнений.
    public var role: String
    /// Код сфери — здогадка агента; nil — «за змістом».
    public var sphere: String?
    /// Де взяти токен: «PeopleForce → Налаштування → API → «Створити ключ»».
    public var tokenHint: String?
    /// Для «не знайшов»: що відомо про API сервісу (посилання на документацію) — у опис модуля.
    public var api: String?

    public init(kind: Kind, service: String, server: String, install: Install? = nil, tokenEnv: String? = nil,
                author: String? = nil, link: String? = nil, take: [String] = [], role: String = "other",
                sphere: String? = nil, tokenHint: String? = nil, api: String? = nil) {
        self.kind = kind; self.service = service; self.server = server; self.install = install; self.tokenEnv = tokenEnv
        self.author = author; self.link = link; self.take = take; self.role = role; self.sphere = sphere
        self.tokenHint = tokenHint; self.api = api
    }

    // MARK: - Хід агента

    /// Маркер службових запусків (назва в «Агенті», маршрут моделі й конекторів).
    public static let marker = "[нове джерело]"
    public static let probeMarker = "[проба джерела]"

    /// Один короткий хід: знайти готовий MCP для сервісу або сказати, що його немає; відповідь — лише блок ```source```.
    /// `connected` — назви вже підключених конекторів (claude.ai, плагіни, свої): спершу — вони, без пошуку в інтернеті.
    public static func searchPrompt(service: String, connected: [String], spheres: [(code: String, title: String)]) -> String {
        let s = service.trimmingCharacters(in: .whitespacesAndNewlines)
        let roles = SourceRole.all.map(\.id).joined(separator: "|")
        let sph = spheres.isEmpty ? "немає" : spheres.map { "\($0.code) (\($0.title))" }.joined(separator: ", ")
        let conn = connected.isEmpty ? "немає" : connected.joined(separator: ", ")
        return """
        \(marker) Знайди, як підключити «\(s)» як джерело для збору Lebase (MCP-сервер Claude Code). Коротко, без розмови.

        1) Уже підключені конектори: \(conn). Якщо серед них є «\(s)» або конектор, що його покриває, — нічого не шукай, \
        поверни found з "existing": "<назва конектора як у списку>".
        2) Інакше — MCP-реєстр (registry.modelcontextprotocol.io), npm, PyPI і GitHub: готовий MCP-сервер для «\(s)», \
        бажано офіційний або з активним репо. Запуск — лише `npx -y <пакет>`, `uvx <пакет>` або https-URL віддаленого сервера.
        3) Немає готового — подивись публічне API «\(s)»: чи можна зробити адаптер (поверни notFound з посиланням на документацію).

        Нічого не встановлюй, не запускай `claude mcp add`, не пиши в базу і не питай мене. Токенів не проси і не вигадуй.
        Сфери: \(sph). Ролі: \(roles).

        Відповідь — лише один блок, без тексту навколо:
        ```source
        {"found": true, "service": "\(s)", "server": "<коротке ім'я латиницею>", "install": "npx -y <пакет> | uvx <пакет> | https://…", \
        "token_env": "<змінна для токена або null>", "author": "<хто зробив>", "link": "<сторінка>", \
        "take": ["<2–4 пункти: що братиму в збір>"], "role": "<роль>", "sphere": "<код сфери або null>", \
        "token_hint": "<де взяти токен у \(s), одне речення>", "api": "<документація API або null>"}
        ```
        """
    }

    /// Розбір відповіді агента. nil — блоку немає або він битий; тоді UI каже «не вдалося розібрати» і пропонує повторити.
    /// Готовий сервер з командою поза дозволеними (`install(_:)`) стає «не знайшов» — запускати чужу команду аппка не буде.
    public static func parse(_ text: String, service: String) -> SourceQuick? {
        guard let body = block(text, tag: "source"),
              let data = body.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        func str(_ k: String) -> String? {
            guard let v = obj[k] as? String else { return nil }
            let t = v.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty || t.lowercased() == "null" ? nil : t
        }
        let name = str("service") ?? service.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        let found = (obj["found"] as? Bool) ?? (str("found").map { $0 == "true" } ?? false)
        let take = ((obj["take"] as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.prefix(4)
        let roleRaw = str("role")?.lowercased() ?? "other"
        let role = SourceRole.all.contains { $0.id == roleRaw } ? roleRaw : "other"
        let install = str("install").flatMap(Self.install)
        let env = str("token_env").flatMap { McpCommandSecret.isEnvName($0) ? $0 : nil }
        let server = serverName(str("server") ?? name)
        var q = SourceQuick(kind: found && install != nil ? .found : .notFound, service: name,
                            server: server.isEmpty ? serverName(name) : server,
                            install: found ? install : nil, tokenEnv: env, author: str("author"),
                            link: str("link").flatMap(httpsLink), take: Array(take), role: role,
                            sphere: str("sphere").map { ProjectCode($0.lowercased()).normalized.code }, tokenHint: str("token_hint"),
                            api: str("api"))
        if case .url = q.install { q.tokenEnv = nil }   // URL-сервер входить сам; токен у заголовку ліг би в ~/.claude.json
        if q.kind == .notFound { q.tokenEnv = nil }
        return q
    }

    /// «Вже підключений конектор» з відповіді агента (`"existing": "claude.ai Notion"`), якщо такий справді є в списку.
    public static func existingName(_ text: String, in servers: [McpServer]) -> McpServer? {
        guard let body = block(text, tag: "source"), let data = body.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let e = (obj["existing"] as? String)?.trimmingCharacters(in: .whitespaces), !e.isEmpty else { return nil }
        return servers.first { $0.name == e } ?? servers.first { $0.title.lowercased() == e.lowercased() }
    }

    /// Перший крок без агента: уже підключений конектор того ж сервісу (claude.ai, плагін, свій) — беремо його.
    public static func existing(_ service: String, in servers: [McpServer]) -> McpServer? {
        let key = normalizedKey(service)
        guard key.count >= 3 else { return nil }
        let usable = servers.filter { $0.status == .connected || $0.status == .needsAuth }
        return usable.first { normalizedKey($0.title) == key }
            ?? usable.first { s in
                let t = normalizedKey(s.title)
                return t.count >= 4 && key.count >= 4 && (t.contains(key) || key.contains(t))
            }
    }

    static func normalizedKey(_ s: String) -> String {
        String(s.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
            .replacingOccurrences(of: "mcp", with: "")
    }

    /// Дозволений запуск: `npx|uvx|bunx|pipx` з пакетом без символів оболонки або https-URL. Інакше nil.
    public static func install(_ raw: String) -> Install? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.lowercased().hasPrefix("https://") {
            guard let u = URL(string: t), u.host?.isEmpty == false, !t.contains(" ") else { return nil }
            return .url(t)
        }
        let banned = CharacterSet(charactersIn: ";|&$`<>(){}[]!*?'\"\\\n\r\t")
        guard t.unicodeScalars.allSatisfy({ !banned.contains($0) }) else { return nil }
        let parts = t.split(separator: " ").map(String.init)
        guard let first = parts.first, ["npx", "uvx", "bunx", "pipx"].contains(first), parts.count >= 2 else { return nil }
        if first == "pipx", parts[1] != "run" { return nil }
        // Аудит 18.11: лише пакет з реєстру за назвою — не git, не URL, не шлях і не свій реєстр/індекс; прапорці до
        // пакета — лише «так, без питань». Аргументи після пакета — серверу, їх не чіпаємо.
        guard package(parts) != nil else { return nil }
        return .command(parts.joined(separator: " "))
    }

    static let quietFlags: Set<String> = ["-y", "--yes", "-q", "--quiet", "--silent", "--bun"]

    /// Пакет, який запустить лаунчер (перший аргумент не-прапорець), якщо він — назва з npm / PyPI. Інакше nil.
    static func package(_ parts: [String]) -> String? {
        guard let first = parts.first else { return nil }
        var rest = parts.dropFirst()
        if first == "pipx" { rest = rest.dropFirst() }   // «run»
        while let a = rest.first, a.hasPrefix("-") {
            guard quietFlags.contains(a) else { return nil }
            rest = rest.dropFirst()
        }
        guard let pkg = rest.first else { return nil }
        let npm = #"^(@[a-z0-9][a-z0-9._-]*/)?[a-z0-9][a-z0-9._-]*(@[A-Za-z0-9._-]+)?$"#
        let pypi = #"^[A-Za-z0-9][A-Za-z0-9._-]*(\[[A-Za-z0-9,._-]+\])?((==|@)[A-Za-z0-9._-]+)?$"#
        let re = (first == "npx" || first == "bunx") ? npm : pypi
        return pkg.range(of: re, options: .regularExpression) != nil ? pkg : nil
    }

    /// Рядок картки (SET-03f): що саме запустить аппка і звідки пакет — людина бачить це до «Підключити».
    public var installLine: (command: String, origin: String, page: URL?)? {
        switch install {
        case .url(let u):
            return (u, "сервер в інтернеті: \(URL(string: u)?.host ?? u)", nil)
        case .command(let c):
            let parts = c.split(separator: " ").map(String.init)
            guard let launcher = parts.first, let pkg = Self.package(parts) else { return nil }
            if launcher == "npx" || launcher == "bunx" {
                let name = pkg.hasPrefix("@") ? pkg.split(separator: "@", maxSplits: 2, omittingEmptySubsequences: true)
                    .first.map { "@" + $0 } ?? pkg : String(pkg.split(separator: "@").first ?? Substring(pkg))
                return (c, "пакет npm «\(name)»", URL(string: "https://www.npmjs.com/package/\(name)"))
            }
            let name = String(pkg.split(whereSeparator: { "[=@".contains($0) }).first ?? Substring(pkg))
            return (c, "пакет PyPI «\(name)»", URL(string: "https://pypi.org/project/\(name)/"))
        case nil:
            return nil
        }
    }

    /// Ім'я сервера: латиниця, цифри, «-» (`McpCommandSecret.serverName` + без інших символів), до 40.
    public static func serverName(_ s: String) -> String {
        let base = McpCommandSecret.serverName(s)
        let kept = base.unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_") }
        return String(String.UnicodeScalarView(kept)).trimmingCharacters(in: CharacterSet(charactersIn: "-_")).prefix(40).description
    }

    static func httpsLink(_ s: String) -> String? {
        let l = s.lowercased()
        return l.hasPrefix("https://") ? s : nil   // лише https, як і в назві
    }

    /// Вміст останнього блоку ```tag … ```.
    static func block(_ text: String, tag: String) -> String? {
        let open = "```" + tag
        guard let start = text.range(of: open, options: .backwards) else { return nil }
        let rest = text[start.upperBound...]
        guard let nl = rest.firstIndex(of: "\n") else { return nil }
        let after = rest[rest.index(after: nl)...]
        guard let end = after.range(of: "```") else { return nil }
        return String(after[..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Підключення (робить аппка)

    /// Чи питати токен: команда, що бере його зі змінної оточення.
    public var needsToken: Bool {
        if case .command = install { return tokenEnv != nil }
        return false
    }

    /// Аргументи `claude mcp add --scope user …` (без шляху до claude). `wrap` — `Secrets.wrap` аппки: команда, що бере
    /// токен з Keychain у змінну `env`. Токен сюди не потрапляє ніколи.
    public func addArgs(name: String? = nil, wrap: (_ command: String, _ env: String) -> [String]) -> [String]? {
        let n = name ?? server
        guard !n.isEmpty, let install else { return nil }
        let head = ["mcp", "add", "--scope", "user"]
        switch install {
        case .url(let u):
            return head + ["--transport", McpCommandSecret.transport(forURL: u), n, u]
        case .command(let c):
            if let env = tokenEnv { return head + [n, "--"] + wrap(c, env) }
            return head + [n, "--"] + c.split(separator: " ").map(String.init)
        }
    }

    /// Ім'я, яке не перетирає чужий сервер: зайняте не нами — «<ім'я>-lebase».
    /// Ім'я нового джерела з «Нове джерело за хвилину»: назву обирає агент, тож збіг з будь-яким наявним сервером
    /// чи джерелом у config (і своїм теж) — нове ім'я з суфіксом, а не заміна наявного разом з його токеном у Keychain.
    public static func freshName(_ name: String, existing: Set<String>) -> String {
        var base = name
        if SourceToolGuard.ownServers.contains(base.lowercased()) { base += "-source" }
        guard existing.contains(base) else { return base }
        var i = 2
        while existing.contains("\(base)-\(i)") { i += 1 }
        return "\(base)-\(i)"
    }

    public static func freeName(_ name: String, taken: [McpServer], own: Set<String>) -> String {
        // «lebase» — сервер самої аппки (`LebaseMCP.serverName`), його інструменти хук не блокує: чуже так не назвати.
        if SourceToolGuard.ownServers.contains(name.lowercased()) { return name + "-source" }
        guard taken.contains(where: { $0.name == name }), !own.contains(name) else { return name }
        return name + "-lebase"
    }

    /// Запис у `config.json` → `sources[]`.
    public func binding(name: String? = nil, role: String, sphere: String?) -> LebaseConfig.SourceBinding {
        .init(name: name ?? server, role: role, spheres: sphere.map { [$0] } ?? [], enabled: true, custom: true)
    }

    /// «Зробити модуль» (MOD-01): готовий опис адаптера в поле розмови «Новий модуль».
    public func moduleIdea(role: String, sphereTitle: String?) -> String {
        // SET-03l (6): скрипт-модуль (`sync.by: script`) з позначкою `source` — ляже в «Скрипти» на SET-03h.
        var parts = ["Скрипт-джерело для збору: \(service)."]
        if let api { parts.append("API: \(api).") }
        if !take.isEmpty { parts.append("Що брати: " + take.joined(separator: "; ") + ".") }
        parts.append("Дані забирає скрипт (sync.by: script) за розкладом; у маніфесті — \"source\": {\"role\": \"\(role)\"}.")
        parts.append("Роль: \(SourceRole.title(role).lowercased()).")
        parts.append("Сфера: \(sphereTitle ?? "за змістом").")
        parts.append("Ключ — поле в плані, у Keychain; агент його не бачить.")
        return parts.joined(separator: " ")
    }

    // MARK: - Перевірка

    /// Пробний запит: один інструмент читання нового сервера; відповідь — лише ```probe```.
    public static func probePrompt(server: String, service: String) -> String {
        """
        \(probeMarker) mcp:\(server) Перевір джерело «\(service)»: виклич один інструмент читання сервера \(AgentConnectors.toolPrefix(server)) \
        (список останніх записів, до 3). Нічого не змінюй ні в базі, ні в сервісі.
        Відповідь — лише один блок, без тексту навколо:
        ```probe
        {"ok": true, "items": ["<запис одним рядком, до 60 символів>"]}
        ```
        або при помилці: {"ok": false, "error": "auth|network|timeout|other", "detail": "<коротко>"}
        """
    }

    /// Ім'я сервера з промпту проби (`mcp:<ім'я>`) — щоб хід бачив лише його.
    public static func probeServer(inPrompt p: String) -> String? {
        guard p.hasPrefix(probeMarker), let r = p.range(of: "mcp:") else { return nil }
        let name = p[r.upperBound...].prefix { !$0.isWhitespace }
        return name.isEmpty ? nil : String(name)
    }

    /// Сервіс з промпту пошуку чи проби — для назви запуску в «Агенті».
    public static func title(inPrompt p: String) -> String? {
        let isSearch = p.hasPrefix(marker), isProbe = p.hasPrefix(probeMarker)
        guard isSearch || isProbe else { return nil }
        let name = p.range(of: "«").flatMap { o in p[o.upperBound...].range(of: "»").map { String(p[o.upperBound..<$0.lowerBound]) } } ?? "?"
        return (isSearch ? "Нове джерело «" : "Перевірка джерела «") + name + "»"
    }

    public struct Probe: Equatable, Sendable {
        public let items: [String]
        public let failure: Failure?
    }

    public static func parseProbe(_ text: String, service: String) -> Probe? {
        guard let body = block(text, tag: "probe"), let data = body.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if (obj["ok"] as? Bool) == false {
            let code = (obj["error"] as? String) ?? "other"
            let detail = (obj["detail"] as? String) ?? ""
            let f: Failure = code == "auth" ? .token : code == "network" ? .network : code == "timeout" ? .timeout(service)
                : (Failure.classify(detail, service: service) ?? .other(detail.isEmpty ? "пробний запит не вдався" : detail))
            return Probe(items: [], failure: f)
        }
        let items = ((obj["items"] as? [Any]) ?? []).compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.prefix(3)
        return Probe(items: Array(items), failure: nil)
    }

    /// Статус з `claude mcp get <ім'я>` (рядок «Status: ✓ Connected» / «✗ Failed to connect» / «Needs authentication»).
    /// `.unknown` — рядка немає (інший формат CLI): тоді аппка питає `claude mcp list`.
    public static func status(fromGet text: String) -> McpServer.Status {
        guard let line = text.split(separator: "\n").first(where: { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("status:") })
        else { return .unknown }
        let st = line.lowercased()
        if st.contains("authentication") { return .needsAuth }
        if st.contains("failed") { return .failed }
        if st.contains("connected") { return .connected }
        return .unknown
    }

    /// «прочитав 3 записи».
    public static func readLabel(_ n: Int) -> String { "прочитав \(n) " + Plural.uk(n, "запис", "записи", "записів") }

    /// Помилки — кожна з однією дією (макет, крок 5).
    public enum Failure: Equatable, Sendable {
        case token
        case network
        case timeout(String)
        /// URL-сервер чекає входу в браузері.
        case login(String)
        case other(String)

        public var title: String {
            switch self {
            case .token: return "Токен не підходить (401)"
            case .network: return "Немає мережі — перевірю, коли з’явиться"
            case .timeout(let s): return "\(s) не відповідає 30 с"
            case .login(let s): return "\(s) чекає входу — відкрий «Перевірити ще раз» після входу в браузері"
            case .other(let t): return t
            }
        }

        public var action: String {
            switch self {
            case .token: return "Ввести інший"
            case .network: return "Повторити"
            case .timeout: return "Спробувати ще раз"
            case .login: return "Перевірити ще раз"
            case .other: return "Спробувати ще раз"
            }
        }

        /// Текст помилки CLI / агента → вид. nil — не впізнали.
        public static func classify(_ text: String, service: String) -> Failure? {
            let t = text.lowercased()
            if ["401", "403", "unauthorized", "forbidden", "invalid token", "invalid api key", "invalid_token", "authentication failed"]
                .contains(where: t.contains) { return .token }
            if ["enotfound", "econnrefused", "network", "offline", "getaddrinfo", "no internet"].contains(where: t.contains) { return .network }
            if ["timeout", "timed out", "etimedout"].contains(where: t.contains) { return .timeout(service) }
            return nil
        }

        /// Статус сервера з `claude mcp list` після `add`. nil — підключено.
        public static func from(status: McpServer.Status?, service: String, isURL: Bool) -> Failure? {
            switch status {
            case .connected, .subscriptionOnly: return nil   // другого з `claude mcp list` не буває — його ставить аппка
            case .needsAuth: return isURL ? .login(service) : .token
            case .failed, .unknown: return .timeout(service)
            case .notConfigured, nil: return .other("\(service) не з’явився в Claude Code")
            }
        }
    }
}
