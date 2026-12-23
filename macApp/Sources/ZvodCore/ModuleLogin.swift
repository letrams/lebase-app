import Foundation
import CryptoKit

/// MOD-23 (24.11, макет `ModLogin`): модуль входить у сервіс, який пускає лише через браузер (Cloudflare Access, SSO),
/// кнопкою «Увійти», а не командою в терміналі. Маніфест `login {service, domain, start, cookie}`; вхід — окреме вікно
/// Lebase з чистою сесією, звідки береться лише названа cookie з `domain`; сесія — Keychain модуля (`app.lebase.module.<id>`,
/// ключ `login`). Скрипт синку отримує її як `lebase.secret("login")`, а запити на `domain` аппка сама підписує нею
/// (`Cookie: <cookie>=<сесія>`). Агенту, базі, експорту, журналу — ніколи (`modules.md`, `module-scripts.md`).
public extension ModuleManifest {
    struct Login: Codable, Equatable, Sendable {
        /// Назва для людини: «GitLab».
        public var service: String
        /// Домен, з якого береться сесія і куди її підставляємо; має бути в `network` модуля.
        public var domain: String
        /// Звідки почати вхід (https) — сторінка сервісу або його SSO.
        public var start: String
        /// Назва cookie сесії: «CF_Authorization». З `oauth` — не потрібна.
        public var cookie: String
        /// Сервіс уміє OAuth (25.11): замість вікна — системний браузер і повернення в `lebase://module/oauth`.
        public var oauth: OAuth?

        public init(service: String, domain: String, start: String, cookie: String, oauth: OAuth? = nil) {
            self.service = service; self.domain = domain; self.start = start; self.cookie = cookie; self.oauth = oauth
        }

        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            service = try c.decode(String.self, forKey: .service)
            domain = try c.decode(String.self, forKey: .domain)
            oauth = try c.decodeIfPresent(OAuth.self, forKey: .oauth)
            start = try c.decodeIfPresent(String.self, forKey: .start) ?? ""
            cookie = try c.decodeIfPresent(String.self, forKey: .cookie) ?? ""
        }
    }

    /// OAuth 2.0 з PKCE (публічний клієнт, без секрету): `authorize` відкривається в системному браузері,
    /// `token` (хост — у `network` модуля) міняє код на токен; токен іде запитам на `domain` як `Authorization: Bearer`.
    struct OAuth: Codable, Equatable, Sendable {
        public var authorize: String
        public var token: String
        public var client: String
        public var scope: String?
        public init(authorize: String, token: String, client: String, scope: String? = nil) {
            self.authorize = authorize; self.token = token; self.client = client; self.scope = scope
        }
    }
}

public enum ModuleLogin {
    /// Ключ Keychain і `lebase.secret("login")`.
    public static let secretId = "login"
    /// Скільки чекати cookie у вікні входу, далі — «Вхід не вдався».
    public static let timeout: TimeInterval = 5 * 60

    /// Ключ Keychain для refresh-токена OAuth; скрипту не віддається.
    public static let refreshId = "login.refresh"
    /// Куди сервіс повертає після входу (реєструється в OAuth-додатку сервісу).
    public static let redirect = "lebase://module/oauth"

    /// Помилки в маніфесті (для `ModuleManifest.problems`).
    public static func problems(_ m: ModuleManifest) -> [String] {
        guard let l = m.login else { return [] }
        var out: [String] = []
        if let o = l.oauth {
            if l.service.trimmingCharacters(in: .whitespaces).isEmpty { out.append("login: немає service") }
            if ModuleNetwork.normalize(l.domain) == nil { out.append("login: «\(l.domain)» — не домен") }
            else if !(m.network ?? .off).allows(URL(string: "https://\(ModuleNetwork.normalize(l.domain)!)/")!) || m.network == .any {
                out.append("login: домен «\(l.domain)» має бути в network модуля списком доменів")
            }
            if !isHTTPS(o.authorize) { out.append("login.oauth: authorize має бути https-адресою") }
            if !isHTTPS(o.token) { out.append("login.oauth: token має бути https-адресою") }
            else if let u = URL(string: o.token), !(m.network ?? .off).allows(u) || m.network == .any {
                out.append("login.oauth: хост token має бути в network модуля")
            }
            if o.client.trimmingCharacters(in: .whitespaces).isEmpty { out.append("login.oauth: немає client") }
            if m.declaredSecrets.contains(where: { $0.id == secretId || $0.id == refreshId }) { out.append("login: ключ «\(secretId)» у secrets зайнятий входом") }
            return out
        }
        if l.service.trimmingCharacters(in: .whitespaces).isEmpty { out.append("login: немає service") }
        if let d = ModuleNetwork.normalize(l.domain), !d.hasPrefix("*.") {
            if !(m.network ?? .off).allows(URL(string: "https://\(d)/")!) || m.network == .any {
                out.append("login: домен «\(l.domain)» має бути в network модуля списком доменів")
            }
        } else {
            out.append("login: «\(l.domain)» — не домен")
        }
        if URL(string: l.start).map({ $0.scheme?.lowercased() == "https" && $0.host != nil }) != true { out.append("login: start має бути https-адресою") }
        if !validCookie(l.cookie) { out.append("login: «\(l.cookie)» — не назва cookie") }
        if m.declaredSecrets.contains(where: { $0.id == secretId }) { out.append("login: ключ «\(secretId)» у secrets зайнятий входом") }
        return out
    }

    static func isHTTPS(_ s: String) -> Bool { URL(string: s).map { $0.scheme?.lowercased() == "https" && $0.host != nil } == true }

    static func validCookie(_ s: String) -> Bool {
        let ok = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.")
        return !s.isEmpty && s.count <= 128 && s.unicodeScalars.allSatisfy { ok.contains($0) }
    }

    /// Хост належить домену входу (сам домен або піддомен).
    public static func matches(host: String?, _ l: ModuleManifest.Login) -> Bool {
        guard let h = host?.lowercased(), let d = ModuleNetwork.normalize(l.domain) else { return false }
        return h == d || h.hasSuffix("." + d)
    }

    /// Cookie з вікна входу, яку беремо: назва збігається, домен cookie — домен входу (з крапкою чи без) або його піддомен.
    public static func accepts(name: String, domain: String, _ l: ModuleManifest.Login) -> Bool {
        guard name == l.cookie else { return false }
        var d = domain.lowercased()
        if d.hasPrefix(".") { d.removeFirst() }
        return matches(host: d, l)
    }

    /// Нова версія входить в інший домен чи іншою cookie — «Нові дозволи» з галочкою, сесію скинуто.
    public static func changed(from old: ModuleManifest?, to new: ModuleManifest) -> Bool {
        guard let n = new.login else { return false }
        guard let o = old?.login else { return true }
        return ModuleNetwork.normalize(o.domain) != ModuleNetwork.normalize(n.domain) || o.cookie != n.cookie
            || o.oauth?.authorize != n.oauth?.authorize || o.oauth?.token != n.oauth?.token || o.oauth?.client != n.oauth?.client
    }

    /// Заголовок запиту на домен входу: OAuth — `Authorization: Bearer`, інакше — cookie сесії.
    public static func header(_ l: ModuleManifest.Login, value: String) -> (name: String, value: String) {
        l.oauth != nil ? ("Authorization", "Bearer \(value)") : ("Cookie", "\(l.cookie)=\(value)")
    }

    // MARK: OAuth (PKCE)

    /// Випадковий рядок base64url: `state` і `code_verifier` (43+ символи).
    public static func randomToken(bytes: Int = 32) -> String {
        var b = [UInt8](repeating: 0, count: bytes)
        for i in b.indices { b[i] = UInt8.random(in: 0...255) }
        return base64url(Data(b))
    }

    public static func challenge(_ verifier: String) -> String {
        base64url(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    static func base64url(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// Адреса для системного браузера.
    public static func authorizeURL(_ o: ModuleManifest.OAuth, state: String, verifier: String) -> URL? {
        guard var c = URLComponents(string: o.authorize) else { return nil }
        var q = c.queryItems ?? []
        q += [URLQueryItem(name: "response_type", value: "code"), URLQueryItem(name: "client_id", value: o.client),
              URLQueryItem(name: "redirect_uri", value: redirect), URLQueryItem(name: "state", value: state),
              URLQueryItem(name: "code_challenge", value: challenge(verifier)), URLQueryItem(name: "code_challenge_method", value: "S256")]
        if let sc = o.scope, !sc.isEmpty { q.append(URLQueryItem(name: "scope", value: sc)) }
        c.queryItems = q
        return c.url
    }

    /// Що повернув сервіс у `lebase://module/oauth?…`.
    public struct Callback: Equatable, Sendable {
        public var state: String
        public var code: String?
        public var error: String?
    }

    public static func callback(_ url: URL) -> Callback? {
        guard let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let st = q.first(where: { $0.name == "state" })?.value, !st.isEmpty else { return nil }
        let v = { (n: String) in q.first(where: { $0.name == n })?.value.flatMap { $0.isEmpty ? nil : $0 } }
        return Callback(state: st, code: v("code"), error: v("error_description") ?? v("error"))
    }

    /// Тіло POST на `token` (application/x-www-form-urlencoded).
    public static func tokenBody(_ o: ModuleManifest.OAuth, code: String, verifier: String) -> Data {
        form(["grant_type": "authorization_code", "code": code, "redirect_uri": redirect, "client_id": o.client, "code_verifier": verifier])
    }

    public static func refreshBody(_ o: ModuleManifest.OAuth, refresh: String) -> Data {
        form(["grant_type": "refresh_token", "refresh_token": refresh, "client_id": o.client])
    }

    static func form(_ f: [String: String]) -> Data {
        var allowed = CharacterSet.alphanumerics; allowed.insert(charactersIn: "-._~")
        return Data(f.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")" }.joined(separator: "&").utf8)
    }

    public struct Token: Equatable, Sendable {
        public var access: String
        public var refresh: String?
        public var expires: Date?
        public init(access: String, refresh: String?, expires: Date?) { self.access = access; self.refresh = refresh; self.expires = expires }
    }

    /// Відповідь `token`: токен або текст помилки для людини.
    public static func parseToken(_ data: Data, status: Int, now: Date) -> Result<Token, TokenError> {
        let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if let a = j?["access_token"] as? String, !a.isEmpty, (200..<300).contains(status) {
            let ttl = (j?["expires_in"] as? Double) ?? (j?["expires_in"] as? String).flatMap(Double.init)
            return .success(Token(access: a, refresh: (j?["refresh_token"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                                  expires: ttl.map { now.addingTimeInterval($0) }))
        }
        let e = (j?["error_description"] as? String) ?? (j?["error"] as? String) ?? "сервіс відповів \(status)"
        return .failure(TokenError(text: String(e.prefix(160))))
    }

    public struct TokenError: Error, Equatable, Sendable { public var text: String; public init(text: String) { self.text = text } }

    /// Чи пора оновити токен перед синком: скінчився або скінчиться за 2 хв, а refresh є.
    public static func needsRefresh(_ s: Session?, hasRefresh: Bool, now: Date) -> Bool {
        guard hasRefresh, let e = s?.expires else { return false }
        return e.timeIntervalSince(now) < 120
    }

    /// Що відомо про сесію (UserDefaults `moduleLogin.<id>`, сама сесія — лише Keychain).
    public struct Session: Codable, Equatable, Sendable {
        /// Коли cookie скінчиться (з самої cookie); nil — сесійна, живе до «Вийти» або 401/403.
        public var expires: Date?
        public var updated: Date
        /// Сервіс відповів 401 / 403 із сесією — вона більше не підходить.
        public var rejectedAt: Date?
        public init(expires: Date?, updated: Date, rejectedAt: Date? = nil) { self.expires = expires; self.updated = updated; self.rejectedAt = rejectedAt }
    }

    public enum State: Equatable, Sendable {
        case none
        case active(until: Date?)
        case expired(at: Date)
    }

    /// `hasSecret` — чи є значення в Keychain.
    public static func state(_ s: Session?, hasSecret: Bool, now: Date) -> State {
        guard let s, hasSecret else { return .none }
        if let r = s.rejectedAt { return .expired(at: r) }
        if let e = s.expires, e <= now { return .expired(at: e) }
        return .active(until: s.expires)
    }

    /// «до сьогодні 18:40» / «до 26.11 18:40» / «поки не вийдеш».
    public static func untilLabel(_ d: Date?, now: Date) -> String {
        guard let d else { return "поки не вийдеш" }
        let t = DateFormats.HHmm.string(from: d)
        if Calendar.local.isDate(d, inSameDayAs: now) { return "до сьогодні \(t)" }
        if let tm = Calendar.local.date(byAdding: .day, value: 1, to: now), Calendar.local.isDate(d, inSameDayAs: tm) { return "до завтра \(t)" }
        return "до \(DateFormats.ddMM.string(from: d)) \(t)"
    }
}
