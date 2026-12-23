import Foundation

/// `network` у маніфесті модуля: `false` (типово) — панель без мережі; `true` — мережа без обмежень (як було в v1);
/// `["api.dictionaryapi.dev", …]` — лише https/wss до цих доменів (і їхніх піддоменів — лише якщо записано `*.domain`).
/// Приватне, локальні адреси (localhost, IP) і будь-які інші домени — ніколи.
public enum ModuleNetwork: Codable, Equatable, Sendable, ExpressibleByBooleanLiteral {
    case off
    case any
    case domains([String])

    public init(booleanLiteral value: Bool) { self = value ? .any : .off }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { self = b ? .any : .off; return }
        let list = try c.decode([String].self)
        self = list.isEmpty ? .off : .domains(list)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .off: try c.encode(false)
        case .any: try c.encode(true)
        case .domains(let d): try c.encode(d)
        }
    }

    /// Чи просить мережу взагалі (будь-яку чи до доменів).
    public var isOn: Bool {
        switch self { case .off: return false; case .any: return true; case .domains: return !hosts.isEmpty }
    }

    /// Дозволені домени, нормалізовані й без некоректних (порожньо для `.off` і `.any`).
    public var hosts: [String] {
        guard case .domains(let d) = self else { return [] }
        var seen = Set<String>()
        return d.compactMap(Self.normalize).filter { seen.insert($0).inserted }
    }

    /// Записи зі списку, які аппка не прийме (не домен, localhost, IP, шлях…) — для перевірки маніфесту.
    public var invalid: [String] {
        guard case .domains(let d) = self else { return [] }
        return d.filter { Self.normalize($0) == nil }
    }

    /// «api.dictionaryapi.dev» з «https://API.dictionaryapi.dev/» → «api.dictionaryapi.dev»; `*.x.com` лишається з зірочкою.
    /// nil — не домен: порожньо, з портом, шляхом, логіном, IP, localhost, без крапки, зірочка не на початку.
    public static func normalize(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        for p in ["https://", "wss://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
        if s.hasSuffix("/") { s.removeLast() }
        if s.hasSuffix(".") { s.removeLast() }
        var wildcard = false
        if s.hasPrefix("*.") { wildcard = true; s.removeFirst(2) }
        let labels = s.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, s.count <= 253 else { return nil }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        for l in labels {
            guard !l.isEmpty, l.count <= 63, !l.hasPrefix("-"), !l.hasSuffix("-"),
                  l.unicodeScalars.allSatisfy({ allowed.contains($0) }) else { return nil }
        }
        // IP-адреса (усі мітки — цифри) і локальні імена — ніколи.
        if labels.allSatisfy({ $0.allSatisfy(\.isNumber) }) { return nil }
        if let tld = labels.last, tld.allSatisfy(\.isNumber) || ["localhost", "local", "internal", "lan", "home", "arpa"].contains(String(tld)) { return nil }
        return wildcard ? "*." + s : s
    }

    /// Чи пускає модуль запит панелі на цю адресу. `.any` — будь-який http(s)/ws(s); `.domains` — лише https/wss до доменів.
    /// Файли, data:, blob: та інші схеми — не мережа, вирішує не це правило (file:// обмежує WKWebView папкою модуля).
    public func allows(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased() else { return false }
        switch self {
        case .off: return false
        case .any: return ["http", "https", "ws", "wss"].contains(scheme)
        case .domains:
            guard ["https", "wss"].contains(scheme), url.user == nil, url.password == nil,
                  let host = url.host?.lowercased() else { return false }
            return hosts.contains { d in
                d.hasPrefix("*.") ? host.hasSuffix("." + d.dropFirst(2)) : host == d
            }
        }
    }

    /// Правила `WKContentRuleList`: блок http(s) і ws(s), далі виняток (`ignore-previous-rules`) для кожного домену.
    /// nil — блокувати нічого (`.any`). Регулярки — без `|`: WebKit диз'юнкцій не підтримує і без них не компілює список.
    public var contentRules: String? {
        if case .any = self { return nil }
        var rules: [[String: Any]] = [
            ["trigger": ["url-filter": "^https?:"], "action": ["type": "block"]],
            ["trigger": ["url-filter": "^wss?:"], "action": ["type": "block"]],
        ]
        for d in hosts {
            let sub = d.hasPrefix("*.")
            let host = NSRegularExpression.escapedPattern(for: sub ? String(d.dropFirst(2)) : d)
            let hostPart = sub ? "[^/:@?#]+\\." + host : host
            for scheme in ["https", "wss"] {
                for tail in ["(:[0-9]+)?[/?#]", "(:[0-9]+)?$"] {
                    rules.append(["trigger": ["url-filter": "^\(scheme)://\(hostPart)\(tail)"], "action": ["type": "ignore-previous-rules"]])
                }
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Стабільний ключ скомпільованого списку в `WKContentRuleListStore` (той самий набір доменів — той самий список).
    public var ruleListId: String {
        var h: UInt64 = 0xcbf29ce484222325
        for b in (contentRules ?? "").utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        return "lebase.net." + String(h, radix: 36)
    }

    /// Підпис для карток: «ні» / «будь-які адреси» / «api.dictionaryapi.dev, …».
    public var label: String {
        switch self {
        case .off: return "ні"
        case .any: return "будь-які адреси"
        case .domains: return hosts.isEmpty ? "ні" : hosts.joined(separator: ", ")
        }
    }

    /// Нові мережеві права проти старих — «мережа: api.dictionaryapi.dev» (у картках «+ Мережа: …»); nil — не розширились.
    public static func widened(from old: ModuleNetwork?, to new: ModuleNetwork?) -> String? {
        let o = old ?? .off, n = new ?? .off
        switch (o, n) {
        case (_, .off), (.any, _): return nil
        case (_, .any): return "мережа: будь-які адреси"
        case (_, .domains):
            let added = n.hosts.filter { !o.hosts.contains($0) }
            return added.isEmpty ? nil : "мережа: " + added.joined(separator: ", ")
        }
    }
}

extension ModuleManifest {
    /// Мережа, як її просить маніфест (немає поля — без мережі).
    public var net: ModuleNetwork { network ?? .off }
}

/// Клік по посиланню в панелі модуля (MOD-22): модуль без мережі міг закодувати дані з бази в адресу
/// посилання і «клікнути» його скриптом — браузер відніс би їх на чужий сайт. Тож у браузер без питань — лише адреси,
/// куди модуль і так може ходити (`network`); решта http(s) і mailto — з підтвердженням і повною адресою; інші схеми — ні.
public enum ModuleLinkPolicy {
    public enum Action: Equatable { case open, ask(String), block }

    public static func decide(_ url: URL, network: ModuleNetwork) -> Action {
        switch url.scheme?.lowercased() {
        case "http", "https":
            if network.allows(url) { return .open }
            return url.host.map { .ask($0.lowercased()) } ?? .block
        case "mailto": return .ask("лист")
        default: return .block
        }
    }

    public static func title(_ target: String) -> String {
        target == "лист" ? "Модуль хоче написати лист" : "Модуль відкриває \(target)"
    }

    public static func message(module: String) -> String {
        "«\(module)» не має доступу до цього сайту. Усе, що в адресі нижче, піде туди — відкривай, лише якщо адреса знайома і в ній немає твоїх даних."
    }

    public static let mailMessage = "Відкриється Пошта з готовим листом — нічого не надсилається, доки ти сам не натиснеш «Надіслати»."
    public static let queryNote = "Жовтим — параметри адреси: те, що модуль передає сайту."
    public static func confirm(_ target: String) -> String { target == "лист" ? "Відкрити в Пошті" : "Відкрити" }

    /// Адреса для діалогу MOD-22: до «?» — звичайним, від «?» (без нього — від «#») — жовтим, бо саме там дані модуля.
    public static func split(_ address: String) -> (base: String, params: String?) {
        guard let i = address.firstIndex(of: "?") ?? address.firstIndex(of: "#") else { return (address, nil) }
        return (String(address[..<i]), String(address[i...]))
    }
}

/// `mailto:` з панелі модуля, розібраний для діалогу MOD-22 (кому / тема / текст замість сирої адреси).
public struct MailtoDraft: Equatable, Sendable {
    public var to: String
    public var cc: String
    public var subject: String
    public var body: String

    public init(to: String = "", cc: String = "", subject: String = "", body: String = "") {
        self.to = to; self.cc = cc; self.subject = subject; self.body = body
    }

    /// nil — не mailto. Адресати з шляху і з `to=` склеюються через «, »; `bcc` додається до «Копія», щоб людина його бачила.
    public static func parse(_ url: URL) -> MailtoDraft? {
        guard url.scheme?.lowercased() == "mailto" else { return nil }
        let raw = url.absoluteString.dropFirst("mailto:".count)
        let parts = raw.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let path = parts.first.map(String.init) ?? ""
        var to = (path.removingPercentEncoding ?? path).isEmpty ? [] : [path.removingPercentEncoding ?? path]
        var cc: [String] = [], d = MailtoDraft()
        if parts.count > 1 {
            for pair in parts[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                let key = String(kv[0]).lowercased()
                let v = kv.count > 1 ? decode(String(kv[1])) : ""
                switch key {
                case "to": if !v.isEmpty { to.append(v) }
                case "cc", "bcc": if !v.isEmpty { cc.append(v) }
                case "subject": d.subject = v
                case "body": d.body = v
                default: break
                }
            }
        }
        d.to = to.joined(separator: ", ")
        d.cc = cc.joined(separator: ", ")
        return d
    }

    /// RFC 6068: «+» — це плюс, не пробіл; лише %-кодування.
    private static func decode(_ s: String) -> String { s.removingPercentEncoding ?? s }
}

/// Будь-який перехід у панелі модуля: раніше в `ModuleLinkPolicy` йшли лише клікнуті http/https/mailto, а решта
/// схем (`lebase://`, `mailto:` скриптом, `data:`/`blob:` у головному фреймі) — дозволялась. Тепер головний фрейм лишається
/// файлом модуля, чужі схеми скасовуються, http(s)-клік і будь-який `mailto:` — через `ModuleLinkPolicy`.
public enum ModuleNavPolicy {
    public enum Action: Equatable { case allow, cancel, link }

    public static func decide(scheme: String?, linkActivated: Bool, mainFrame: Bool) -> Action {
        switch scheme?.lowercased() ?? "" {
        case "mailto": return .link
        case "http", "https": return linkActivated ? .link : mainFrame ? .cancel : .allow   // підфрейм — фільтрують content rules
        case "ws", "wss": return mainFrame ? .cancel : .allow
        case "file", "about": return .allow
        case "data", "blob", "lebase-sf": return mainFrame ? .cancel : .allow
        default: return .cancel   // lebase://, zvod://, x-apple-…, будь-яка інша програма
        }
    }

    /// Міст — лише сторінці модуля: головний фрейм, і ні адреса, ні походження документа не з мережі
    /// (документ `blob:`, який створила чужа сторінка, має походження https).
    public static func bridgeAllowed(isMainFrame: Bool, urlScheme: String?, originProtocol: String?) -> Bool {
        let net: Set<String> = ["http", "https", "ws", "wss"]
        return isMainFrame && !net.contains(urlScheme?.lowercased() ?? "") && !net.contains(originProtocol?.lowercased() ?? "")
    }
}
