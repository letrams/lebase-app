import Foundation

// SET-03e «Джерела → Telegram»: вхід Lebase (QR або номер і код, хмарний пароль) і вибір чатів.
// Читає Telegram MCP-сервер nskondratev/telegram-mcp (лише читання, allowlist по чатах), сесію він бере з Keychain
// при запуску. Вхід і список чатів — помічник Support/telegram-login.py (Telethon) з JSON-рядками на stdin/stdout.
// Тут — протокол, стан входу, allowlist і команда сервера; процес, Keychain і вигляд — в аппці (`TelegramSource`).

public struct TelegramUser: Equatable, Sendable, Codable {
    public let id: Int64
    public let name: String
    public let username: String
    public init(id: Int64, name: String, username: String = "") { self.id = id; self.name = name; self.username = username }
    /// «olena» у «Підключено · olena»: нік, інакше ім'я.
    public var shown: String { username.isEmpty ? name : username }
}

public struct TelegramChat: Equatable, Sendable, Identifiable, Codable {
    public let id: Int64
    public let title: String
    /// direct | group | channel | bot
    public let kind: String
    public init(id: Int64, title: String, kind: String) { self.id = id; self.title = title; self.kind = kind }

    public var kindTitle: String {
        switch kind {
        case "direct": return "особистий"
        case "channel": return "канал"
        case "bot": return "бот"
        default: return "група"
        }
    }
}

/// Папка чатів Telegram (chat folder): назва і id чатів, явно доданих у неї (закріплені + включені).
public struct TelegramFolder: Equatable, Sendable, Codable {
    public let title: String
    public let ids: [Int64]
    public init(title: String, ids: [Int64]) { self.title = title; self.ids = ids }
}

// MARK: - Протокол помічника

public enum TelegramCommand: Equatable, Sendable {
    case qrStart, phone(String), code(String), resend, password(String), useSession(String), status, dialogs, logout, quit

    /// Один JSON-рядок для stdin помічника (без «\n»).
    public var line: String {
        var o: [String: String] = [:]
        switch self {
        case .qrStart: o["cmd"] = "qr_start"
        case .phone(let p): o = ["cmd": "phone", "phone": p]
        case .code(let c): o = ["cmd": "code", "code": c]
        case .resend: o["cmd"] = "resend"
        case .password(let p): o = ["cmd": "password", "password": p]
        case .useSession(let s): o = ["cmd": "use_session", "session": s]
        case .status: o["cmd"] = "status"
        case .dialogs: o["cmd"] = "dialogs"
        case .logout: o["cmd"] = "logout"
        case .quit: o["cmd"] = "quit"
        }
        let d = (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data("{}".utf8)
        return String(decoding: d, as: UTF8.self)
    }
}

public struct TelegramError: Equatable, Sendable {
    /// Код Telegram (PHONE_CODE_INVALID…) або помічника (FLOOD_WAIT, NETWORK, SESSION_REVOKED, NO_TELETHON, NO_API_ID, HELPER_EXIT…).
    public let code: String
    public let seconds: Int?
    public let message: String?
    public init(code: String, seconds: Int? = nil, message: String? = nil) { self.code = code; self.seconds = seconds; self.message = message }

    public var isSessionRevoked: Bool { ["SESSION_REVOKED", "AUTH_KEY_UNREGISTERED", "SESSION_EXPIRED", "USER_DEACTIVATED"].contains(code) }

    /// Людський текст під полем / у червоній плашці.
    public var text: String {
        switch code {
        case "PHONE_CODE_INVALID": return "Код не підходить — перевір і введи ще раз"
        case "PHONE_CODE_EXPIRED": return "Код застарів — надішли новий"
        case "PHONE_CODE_EMPTY": return "Введи код з Telegram"
        case "PASSWORD_HASH_INVALID": return "Пароль не підходить"
        case "PHONE_NUMBER_INVALID": return "Номер не схожий на справжній — з кодом країни, напр. +380…"
        case "PHONE_NUMBER_BANNED": return "Telegram заблокував цей номер"
        case "PHONE_NUMBER_UNOCCUPIED": return "На цей номер немає акаунта Telegram"
        case "FLOOD_WAIT": return "Забагато спроб — Telegram просить зачекати " + Self.wait(seconds ?? 0)
        case "NETWORK": return "Немає зʼєднання з Telegram — перевір мережу"
        case "API_ID_INVALID", "API_ID_PUBLISHED_FLOOD": return "API ID або hash не підходять — перевір на my.telegram.org"
        case "NO_API_ID": return "Потрібні API ID і hash з my.telegram.org"
        case "NO_TELETHON": return "Немає Telethon: постав uv (brew install uv) — Lebase візьме Telethon сам"
        case "NO_PYTHON": return "Немає python3 і uv — постав uv (brew install uv)"
        case "HELPER_EXIT": return "Помічник входу зупинився" + (message.map { ": \($0)" } ?? "")
        case "AUTH_TOKEN_EXPIRED", "AUTH_TOKEN_INVALID": return "QR-код застарів — показую новий"
        default:
            if isSessionRevoked { return "Telegram завершив сесію (вихід на іншому пристрої)" }
            return "Telegram: \(code.lowercased().replacingOccurrences(of: "_", with: " "))"
        }
    }

    /// «2 хв», «40 с», «3 год».
    public static func wait(_ s: Int) -> String {
        if s >= 3600 { return "\((s + 1799) / 3600) год" }
        if s >= 60 { return "\((s + 59) / 60) хв" }
        return "\(max(s, 1)) с"
    }
}

public enum TelegramEvent: Equatable, Sendable, CustomStringConvertible {
    case ready
    case qr(url: String, expires: Date)
    /// Код надіслано: app — у чат «Telegram» на телефоні, sms, call; `timeout` — через скільки можна надіслати ще раз.
    case codeSent(type: String, timeout: Int)
    case passwordNeeded(hint: String)
    /// Вхід готовий: рядок сесії — лише в Keychain.
    case done(session: String, user: TelegramUser)
    case authorized(TelegramUser)
    case unauthorized
    case dialogs([TelegramChat], [TelegramFolder])
    case loggedOut
    case error(TelegramError)

    /// Без рядка сесії — щоб він не потрапив у лог через `print`/інтерполяцію.
    public var description: String {
        switch self {
        case .done(_, let u): return "done(user: \(u.id))"
        case .qr: return "qr"
        default: return String(describing: Mirror(reflecting: self).children.first?.label ?? "event")
        }
    }

    public static func parse(_ line: String) -> TelegramEvent? {
        guard let d = line.data(using: .utf8), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let ev = o["event"] as? String else { return nil }
        func user(_ x: Any?) -> TelegramUser? {
            guard let u = x as? [String: Any], let id = int64(u["id"]) else { return nil }
            return TelegramUser(id: id, name: u["name"] as? String ?? "", username: u["username"] as? String ?? "")
        }
        switch ev {
        case "ready": return .ready
        case "qr":
            guard let url = o["url"] as? String, url.hasPrefix("tg://login?token=") else { return nil }
            return .qr(url: url, expires: Date(timeIntervalSince1970: (o["expires"] as? Double) ?? 0))
        case "code_sent": return .codeSent(type: o["type"] as? String ?? "app", timeout: (o["timeout"] as? Int) ?? 0)
        case "password_needed": return .passwordNeeded(hint: o["hint"] as? String ?? "")
        case "done":
            guard let s = o["session"] as? String, !s.isEmpty, let u = user(o["user"]) else { return nil }
            return .done(session: s, user: u)
        case "authorized": return user(o["user"]).map { .authorized($0) }
        case "unauthorized": return .unauthorized
        case "dialogs":
            let chats = (o["chats"] as? [[String: Any]] ?? []).compactMap { c -> TelegramChat? in
                guard let id = int64(c["id"]) else { return nil }
                return TelegramChat(id: id, title: c["title"] as? String ?? String(id), kind: c["kind"] as? String ?? "group")
            }
            let folders = (o["folders"] as? [[String: Any]] ?? []).map { f in
                TelegramFolder(title: f["title"] as? String ?? "", ids: (f["ids"] as? [Any] ?? []).compactMap(int64))
            }
            return .dialogs(chats, folders)
        case "logged_out": return .loggedOut
        case "error":
            return .error(TelegramError(code: (o["code"] as? String ?? "UNKNOWN").uppercased(), seconds: o["seconds"] as? Int,
                                        message: o["message"] as? String))
        default: return nil
        }
    }

    static func int64(_ x: Any?) -> Int64? {
        if let n = x as? NSNumber { return n.int64Value }
        if let s = x as? String { return Int64(s) }
        return nil
    }
}

// MARK: - Стан входу

/// Вхід (SET-03e): QR-код або номер → код → хмарний пароль, якщо є → готово. Чиста машина станів:
/// дії людини повертають команду для помічника, події помічника змінюють крок.
public struct TelegramLogin: Equatable, Sendable {
    public enum Method: String, Equatable, Sendable { case qr, phone }
    public enum Step: Equatable, Sendable {
        /// Помічник запускається / чекаємо перший QR.
        case starting
        case qr(url: String, expires: Date)
        case phone
        case code
        case password(hint: String)
        case done(TelegramUser)
    }

    public var method: Method
    public var step: Step
    public var phone = ""
    public var error: TelegramError?
    /// Чекаємо відповідь помічника на надіслане (кнопка «Увійти» неактивна).
    public var busy = false
    /// Коли можна «Надіслати ще раз».
    public var resendAt: Date?
    /// FLOOD_WAIT: до цього часу кнопки неактивні.
    public var blockedUntil: Date?
    public var codeType = "app"

    public init(method: Method = .qr) {
        self.method = method
        self.step = method == .qr ? .starting : .phone
    }

    /// Перемикач «QR-код / Номер і код». QR — помічник починає показувати коди одразу.
    public mutating func choose(_ m: Method) -> TelegramCommand? {
        method = m; error = nil; busy = false
        switch m {
        case .qr: step = .starting; return .qrStart
        case .phone: step = .phone; return nil
        }
    }

    public func isBlocked(now: Date) -> Bool { blockedUntil.map { $0 > now } ?? false }

    public mutating func submitPhone(_ raw: String, now: Date = Date()) -> TelegramCommand? {
        guard !busy, !isBlocked(now: now) else { return nil }
        guard let p = TelegramPhone.normalize(raw) else { error = TelegramError(code: "PHONE_NUMBER_INVALID"); return nil }
        phone = p; error = nil; busy = true
        return .phone(p)
    }

    public mutating func submitCode(_ raw: String, now: Date = Date()) -> TelegramCommand? {
        let c = raw.filter(\.isNumber)
        guard !busy, !isBlocked(now: now) else { return nil }
        guard c.count >= 5 else { error = TelegramError(code: "PHONE_CODE_EMPTY"); return nil }
        error = nil; busy = true
        return .code(c)
    }

    public mutating func resend(now: Date = Date()) -> TelegramCommand? {
        guard step == .code, !busy, (resendAt ?? .distantPast) <= now, !isBlocked(now: now) else { return nil }
        error = nil; busy = true
        return .resend
    }

    public mutating func submitPassword(_ pw: String, now: Date = Date()) -> TelegramCommand? {
        guard case .password = step, !busy, !pw.isEmpty, !isBlocked(now: now) else { return nil }
        error = nil; busy = true
        return .password(pw)
    }

    /// «змінити» номер — назад до поля номера.
    public mutating func editPhone() { step = .phone; error = nil; busy = false; resendAt = nil }

    /// Подія помічника. Повертає сесію, коли вхід готовий (її — у Keychain, далі вибір чатів).
    @discardableResult
    public mutating func apply(_ e: TelegramEvent, now: Date = Date()) -> (session: String, user: TelegramUser)? {
        switch e {
        case .ready:
            return nil
        case .qr(let url, let exp):
            guard method == .qr else { return nil }
            step = .qr(url: url, expires: exp); error = nil
        case .codeSent(let type, let timeout):
            step = .code; busy = false; error = nil; codeType = type
            resendAt = now.addingTimeInterval(TimeInterval(timeout > 0 ? timeout : 60))
        case .passwordNeeded(let hint):
            step = .password(hint: hint); busy = false; error = nil
        case .done(let s, let u):
            step = .done(u); busy = false; error = nil
            return (s, u)
        case .error(let err):
            busy = false
            if err.code == "FLOOD_WAIT", let s = err.seconds { blockedUntil = now.addingTimeInterval(TimeInterval(s)) }
            switch err.code {
            case "PHONE_NUMBER_INVALID", "PHONE_NUMBER_BANNED", "PHONE_NUMBER_UNOCCUPIED": if method == .phone { step = .phone }
            case "PHONE_CODE_EXPIRED": resendAt = now
            default: break
            }
            error = err
        case .authorized, .unauthorized, .dialogs, .loggedOut:
            return nil
        }
        return nil
    }

    /// Підпис під QR: скільки лишилось до нового коду.
    public static func qrSecondsLeft(_ expires: Date, now: Date) -> Int { max(0, Int(expires.timeIntervalSince(now).rounded(.up))) }
}

public enum TelegramPhone {
    /// «+380 (67) 123-45-00» → «+380671234500»; без «+» — додаємо; 8–15 цифр за E.164, інакше nil.
    public static func normalize(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespaces)
        var digits = t.filter { $0.isASCII && $0.isNumber }
        if t.hasPrefix("00") { digits = String(digits.dropFirst(2)) }
        guard (8...15).contains(digits.count), t.allSatisfy({ $0.isNumber || " +-()".contains($0) }) else { return nil }
        return "+" + digits
    }

    /// «+380 •• ••• •• 00» — номер на екрані коду (макет ONB-05b).
    public static func masked(_ phone: String) -> String {
        let d = phone.filter(\.isNumber)
        guard d.count > 5 else { return phone }
        let cc = d.count >= 12 ? String(d.prefix(3)) : String(d.prefix(1))
        return "+\(cc) •• ••• •• \(d.suffix(2))"
    }
}

// MARK: - API ID і hash

/// api_id / api_hash застосунку Telegram (my.telegram.org → API development tools). Свої в кожного; у Keychain
/// `app.lebase.telegram-api` значенням «id:hash». Наявне ручне налаштування (`~/.config/telegram-mcp/env`) — підставляємо.
public struct TelegramCredentials: Equatable, Sendable {
    public let apiId: String
    public let apiHash: String
    public init?(apiId: String, apiHash: String) {
        let id = apiId.trimmingCharacters(in: .whitespaces), h = apiHash.trimmingCharacters(in: .whitespaces).lowercased()
        guard !id.isEmpty, id.count <= 12, id.allSatisfy({ $0.isASCII && $0.isNumber }),
              h.count == 32, h.allSatisfy({ $0.isHexDigit }) else { return nil }
        self.apiId = id; self.apiHash = h
    }

    public var keychainValue: String { "\(apiId):\(apiHash)" }

    public static func parse(_ v: String) -> TelegramCredentials? {
        let p = v.split(separator: ":", maxSplits: 1).map(String.init)
        return p.count == 2 ? TelegramCredentials(apiId: p[0], apiHash: p[1]) : nil
    }

    /// Лише TELEGRAM_API_ID і TELEGRAM_API_HASH з env-файла (`KEY=value`, `export KEY="value"`); решту рядків
    /// (зокрема рядок сесії) не читаємо.
    public static func fromEnv(_ text: String) -> TelegramCredentials? {
        var id: String?, hash: String?
        for raw in text.split(separator: "\n") {
            var l = raw.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("export ") { l = String(l.dropFirst(7)).trimmingCharacters(in: .whitespaces) }
            guard let eq = l.firstIndex(of: "=") else { continue }
            let k = String(l[..<eq])
            guard k == "TELEGRAM_API_ID" || k == "TELEGRAM_API_HASH" else { continue }
            var v = String(l[l.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
            if v.count >= 2, let f = v.first, f == v.last, f == "\"" || f == "'" { v = String(v.dropFirst().dropLast()) }
            if k == "TELEGRAM_API_ID" { id = v } else { hash = v }
        }
        guard let id, let hash else { return nil }
        return TelegramCredentials(apiId: id, apiHash: hash)
    }
}

// MARK: - Allowlist

/// `allowed_chats.json` сервера nskondratev/telegram-mcp: `{"chats": [{"alias", "id", "title", "note"}]}` — той самий формат,
/// що й у ручного telegram-mcp. Свій файл Lebase — `TelegramSetup.allowlistPath`; ручний `~/.config/telegram-mcp/` не чіпаємо.
public enum TelegramAllowlist {
    public struct Entry: Codable, Equatable, Sendable {
        public let alias: String
        public let id: Int64
        public let title: String
        public let note: String
    }
    struct File: Codable { let chats: [Entry] }

    /// Як у ручного налаштування: нижній регістр, не-літери → «-», до 40 символів.
    public static func slug(_ s: String) -> String {
        var out = ""
        var dash = false
        for ch in s.lowercased() {
            if ch.isLetter || ch.isNumber || ch == "_" { out.append(ch); dash = false }
            else if !dash { out.append("-"); dash = true }
        }
        let t = String(out.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(40))
        return t.isEmpty ? "chat" : t
    }

    /// Перша папка, де є чат (для підпису «група · Фриланс» і alias).
    public static func folder(of id: Int64, in folders: [TelegramFolder]) -> String? {
        folders.first { $0.ids.contains(id) }?.title
    }

    public static func entries(chats: [TelegramChat], selected: Set<Int64>, folders: [TelegramFolder]) -> [Entry] {
        var out: [Entry] = []
        var aliases = Set<String>()
        for c in chats where selected.contains(c.id) && !out.contains(where: { $0.id == c.id }) {
            let f = folder(of: c.id, in: folders)
            let base = (f.map { slug($0) + "-" } ?? "") + slug(c.title)
            var alias = base, n = 2
            while aliases.contains(alias) { alias = "\(base)-\(n)"; n += 1 }
            aliases.insert(alias)
            out.append(Entry(alias: alias, id: c.id, title: c.title, note: (f.map { "folder \($0), " } ?? "") + c.kind + ", lebase"))
        }
        return out
    }

    public static func encode(_ entries: [Entry]) -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return ((try? enc.encode(File(chats: entries))) ?? Data("{\"chats\":[]}".utf8)) + Data("\n".utf8)
    }

    public static func parse(_ data: Data) -> [Entry]? { (try? JSONDecoder().decode(File.self, from: data))?.chats }
}

// MARK: - Сервер і де що лежить

public enum TelegramSetup: Equatable, Sendable {
    /// Сервера `telegram` у Claude Code немає.
    case none
    /// Є, але не Lebase (напр. `~/.config/telegram-mcp/serve.sh`, доданий руками) — показуємо як підключений, не ламаємо.
    case manual(target: String)
    /// Додала Lebase: обгортка бере сесію з Keychain `app.lebase.telegram`.
    case lebase

    public static let serverName = "telegram"
    /// Keychain: `app.lebase.telegram` — рядок сесії; `app.lebase.telegram-api` — «api_id:api_hash».
    public static let sessionSource = "telegram"
    public static let apiSource = "telegram-api"
    /// Закріплено на коміті: сервер отримує повну сесію Telegram, тож код не має мінятись разом з гілкою чужого репо.
    /// Оновити — новий коміт сюди (переглянувши зміни upstream) і «Підключити» Telegram наново.
    public static let serverCommit = "700f708790bd929828f53ae4f3b9d7046810b859"   // 29.10.2026, «Sign in by QR code» (#9)
    public static let serverPackage = "git+https://github.com/nskondratev/telegram-mcp@" + serverCommit

    /// Лише сервер з точною назвою `telegram`: `plugin:telegram:telegram` — це канал Claude Code, не читач чатів.
    public static func detect(_ servers: [McpServer]) -> TelegramSetup {
        guard let s = servers.first(where: { $0.name == serverName }) else { return .none }
        return s.target.contains(SourceDisconnect.keychainPrefix + sessionSource) ? .lebase : .manual(target: s.target)
    }

    public var isConnected: Bool { self != .none }

    /// allowlist Lebase: поза базою (особисті назви чатів — не в git), у папці підтримки аппки.
    public static func allowlistPath(home: String) -> String { home + "/Library/Application Support/Lebase/telegram/allowed_chats.json" }

    /// Ручне налаштування: allowlist поруч зі serve.sh — лише прочитати, скільки чатів.
    public static func manualAllowlistPath(target: String, home: String) -> String? {
        guard target.contains(".config/telegram-mcp/") else { return nil }
        return home + "/.config/telegram-mcp/allowed_chats.json"
    }

    public static func manualEnvPath(home: String) -> String { home + "/.config/telegram-mcp/env" }

    static func shQuote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    /// Команда сервера для `claude mcp add`: сесія й api з Keychain у змінні оточення, allowlist Lebase, `uvx … serve`.
    /// Значень у команді немає — лише `security find-generic-password`.
    public static func serverCommand(uvx: String, allowlist: String) -> [String] {
        let get = { (src: String) in "security find-generic-password -s \(SourceDisconnect.keychainPrefix)\(src) -a lebase -w" }
        let script = [
            "export TELEGRAM_SESSION_STRING=\"$(\(get(sessionSource)))\"",
            "c=\"$(\(get(apiSource)))\"",
            "export TELEGRAM_API_ID=\"${c%%:*}\" TELEGRAM_API_HASH=\"${c#*:}\"",
            "export TG_ALLOWED_CHATS_FILE=\(shQuote(allowlist))",
            "exec \(shQuote(uvx)) --from \(serverPackage) telegram-mcp serve",
        ].joined(separator: "; ")
        return ["/bin/sh", "-c", script]
    }

    public static func addArgs(uvx: String, allowlist: String) -> [String] {
        ["mcp", "add", "--scope", "user", serverName, "--"] + serverCommand(uvx: uvx, allowlist: allowlist)
    }

    public static let removeArgs = ["mcp", "remove", "--scope", "user", serverName]
    /// Знімок ручного сервера перед заміною (`claude mcp get telegram`) — у `manualBackupPath`.
    public static let getArgs = ["mcp", "get", serverName]

    /// Куди зберегти налаштування ручного сервера перед заміною («Замінити ручний сервер?»): поруч з allowlist Lebase,
    /// права 600 (у знімку може бути env з секретами — як і в самому `~/.claude.json`).
    public static func manualBackupPath(home: String) -> String { home + "/Library/Application Support/Lebase/telegram/manual-server.bak" }

    /// «Налаштовано вручну: ~/.config/telegram-mcp/serve.sh» — що запускає ручний сервер, домашня папка як «~»,
    /// задовге — з «…» посередині.
    public static func manualCaption(target: String, home: String, limit: Int = 64) -> String {
        var t = target.trimmingCharacters(in: .whitespacesAndNewlines)
        if !home.isEmpty { t = t.replacingOccurrences(of: home.hasSuffix("/") ? String(home.dropLast()) : home, with: "~") }
        guard t.count > limit, limit > 8 else { return t }
        let half = (limit - 1) / 2
        return String(t.prefix(half)) + "…" + String(t.suffix(limit - 1 - half))
    }
}

/// Вибір чатів (SET-03g): чипи папок «Усі / <папка>» і «Знайти чат…» над списком.
public enum TelegramPicker {
    /// Список: фільтр папкою (nil — «Усі») і пошуком (без регістру), далі вибрані зверху, потім чати з папок, решта —
    /// у порядку Telegram (свіжі вище).
    public static func shown(chats: [TelegramChat], folders: [TelegramFolder], selected: Set<Int64>,
                             folder: String?, query: String) -> [TelegramChat] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let inFolders = Set(folders.flatMap(\.ids))
        let only = folder.flatMap { f in folders.first { $0.title == f } }.map { Set($0.ids) }
        let list = chats.filter { c in
            (only.map { $0.contains(c.id) } ?? true) && (q.isEmpty || c.title.lowercased().contains(q))
        }
        func rank(_ c: TelegramChat) -> Int { selected.contains(c.id) ? 0 : inFolders.contains(c.id) ? 1 : 2 }
        return list.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// Чипи: папки, у яких є хоч один чат зі списку, з кількістю.
    public static func chips(chats: [TelegramChat], folders: [TelegramFolder]) -> [(title: String, ids: [Int64])] {
        let have = Set(chats.map(\.id))
        return folders.map { ($0.title, $0.ids.filter(have.contains)) }.filter { !$0.ids.isEmpty }
    }

    /// Поле коду (одне, не 5 клітинок): лише цифри, до 6 — так вставка «Код: 4 8 2 1 3» з буфера дає «48213».
    public static func codeInput(_ raw: String) -> String { String(raw.filter(\.isNumber).prefix(6)) }
}

/// Де взяти uv / python3 для помічника входу і uvx для сервера (у GUI-аппки PATH короткий).
public enum TelegramTools {
    public static func dirs(home: String) -> [String] {
        [home + "/.local/bin", home + "/.cargo/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin"]
    }

    public static func locate(_ name: String, home: String, exists: (String) -> Bool) -> String? {
        dirs(home: home).map { $0 + "/" + name }.first(where: exists)
    }

    /// Версія Telethon для помічника входу — закріплена: він бачить номер, код і хмарний пароль, тож нова
    /// версія з PyPI не має підтягуватись сама. Оновлювати — після перегляду змін, тут і в тесті.
    public static let telethonPin = "telethon==1.46.0"

    /// Аргументи помічника: з uv — Telethon підтягується сам; без uv — системний python3 (тоді Telethon має стояти).
    public static func helperArgs(uv: String?, python: String?, script: String) -> [String]? {
        if let uv { return [uv, "run", "--quiet", "--no-project", "--with", telethonPin, "python", "-I", script] }
        if let python { return [python, "-I", script] }
        return nil
    }
}

// MARK: - Стан картки

/// Що показати в картці Telegram (SET-03e).
public enum TelegramStatus: Equatable, Sendable {
    /// Не підключено — «Підключити».
    case off
    /// Підключено входом Lebase.
    case connected(user: TelegramUser?, chats: Int)
    /// Сервер доданий руками — працює як є; chats nil — allowlist не знайдено.
    case manual(chats: Int?)
    /// Telegram завершив сесію — «Увійти знову»; вибір чатів лишається.
    case revoked
    /// «Вийти з Telegram» — сесії немає, вибір чатів збережено.
    case loggedOut

    public static func resolve(setup: TelegramSetup, hasSession: Bool, check: TelegramEvent?, user: TelegramUser?,
                               chats: Int, manualChats: Int?) -> TelegramStatus {
        switch setup {
        case .none: return hasSession ? .connected(user: user, chats: chats) : .off
        case .manual: return hasSession ? .connected(user: user, chats: chats) : .manual(chats: manualChats)
        case .lebase:
            guard hasSession else { return .loggedOut }
            switch check {
            case .unauthorized?: return .revoked
            case .error(let e)? where e.isSessionRevoked: return .revoked
            case .authorized(let u)?: return .connected(user: u, chats: chats)
            default: return .connected(user: user, chats: chats)
            }
        }
    }
}
