import Foundation

/// Вхід у GitHub без `gh` (21.11, `sync-history.md`, `onboarding-base.md`): device flow OAuth App Lebase
/// (`LebaseGitHubClientID` в Info.plist; порожньо — аппка, як і раніше, іде через `gh`). Токен (scope `repo`) — лише Keychain
/// (`app.lebase.github`), у базу, git-конфіг і логи не потрапляє. Тут — запити й розбір відповідей, без мережі й Keychain.
public enum GitHubDevice {
    public static let scope = "repo"

    public struct Code: Equatable, Sendable {
        public var deviceCode: String
        public var userCode: String
        public var verificationURI: String
        public var interval: Int
        public var expiresIn: Int
    }

    public enum Poll: Equatable, Sendable {
        case token(String)
        case pending
        case slowDown(Int)
        case denied
        case expired
        case error(String)
    }

    public static func codeRequest(clientId: String) -> URLRequest {
        form("https://github.com/login/device/code", ["client_id": clientId, "scope": scope])
    }

    public static func tokenRequest(clientId: String, deviceCode: String) -> URLRequest {
        form("https://github.com/login/oauth/access_token",
             ["client_id": clientId, "device_code": deviceCode, "grant_type": "urn:ietf:params:oauth:grant-type:device_code"])
    }

    public static func parseCode(_ data: Data) -> Code? {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let dc = j["device_code"] as? String, let uc = j["user_code"] as? String else { return nil }
        return Code(deviceCode: dc, userCode: uc, verificationURI: j["verification_uri"] as? String ?? "https://github.com/login/device",
                    interval: j["interval"] as? Int ?? 5, expiresIn: j["expires_in"] as? Int ?? 900)
    }

    public static func parsePoll(_ data: Data) -> Poll {
        guard let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .error("GitHub відповів незрозуміло") }
        if let t = j["access_token"] as? String, !t.isEmpty { return .token(t) }
        switch j["error"] as? String {
        case "authorization_pending": return .pending
        case "slow_down": return .slowDown(j["interval"] as? Int ?? 10)
        case "access_denied": return .denied
        case "expired_token": return .expired
        case let e?: return .error(j["error_description"] as? String ?? e)
        case nil: return .error("GitHub не дав токена")
        }
    }

    // MARK: REST

    public static func api(_ path: String, token: String, method: String = "GET", body: [String: Any]? = nil) -> URLRequest {
        var r = URLRequest(url: URL(string: "https://api.github.com" + path)!)
        r.httpMethod = method
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        if let body {
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return r
    }

    public static func userRequest(token: String) -> URLRequest { api("/user", token: token) }
    /// Приватні репозиторії, де людина власник (сторінка по 100).
    public static func reposRequest(token: String, page: Int) -> URLRequest {
        api("/user/repos?visibility=private&affiliation=owner&per_page=100&page=\(page)", token: token)
    }
    public static func createRequest(token: String, name: String) -> URLRequest {
        api("/user/repos", token: token, method: "POST", body: ["name": name, "private": true, "auto_init": false])
    }

    public static func parseLogin(_ data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["login"] as? String
    }
    public static func parseRepos(_ data: Data) -> [String] {
        ((try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? []).compactMap { $0["full_name"] as? String }
    }
    /// Створений репозиторій: «owner/name»; помилка — повідомлення GitHub («name already exists on this account»).
    public static func parseCreated(_ data: Data) -> (repo: String?, error: String?) {
        let j = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        if let n = j["full_name"] as? String { return (n, nil) }
        let detail = (j["errors"] as? [[String: Any]])?.compactMap { $0["message"] as? String }.joined(separator: "; ")
        return (nil, [j["message"] as? String, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ": "))
    }

    public static func remoteURL(_ repo: String) -> String { "https://github.com/\(repo).git" }

    private static func form(_ url: String, _ fields: [String: String]) -> URLRequest {
        var r = URLRequest(url: URL(string: url)!)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var c = URLComponents()
        c.queryItems = fields.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        r.httpBody = Data((c.percentEncodedQuery ?? "").utf8)
        return r
    }
}

/// Токен для `git` аппки: credential helper лише на цей виклик через `GIT_CONFIG_*` (у `.git/config` нічого не пишемо),
/// значення — змінною оточення процесу git. Порожній перший helper скидає системні (osxkeychain) для github.com.
public enum GitHubAuth {
    /// Ставить аппка: токен з Keychain або nil (входу кодом не було — git іде як завжди, через gh / osxkeychain).
    nonisolated(unsafe) public static var token: (@Sendable () -> String?)?

    static let helper = #"!f() { test "$1" = get && echo username=x-access-token && echo "password=$LEBASE_GITHUB_TOKEN"; }; f"#

    public static func env(token t: String?) -> [String: String] {
        guard let t, !t.isEmpty else { return [:] }
        return ["GIT_CONFIG_COUNT": "2",
                "GIT_CONFIG_KEY_0": "credential.https://github.com.helper", "GIT_CONFIG_VALUE_0": "",
                "GIT_CONFIG_KEY_1": "credential.https://github.com.helper", "GIT_CONFIG_VALUE_1": helper,
                "LEBASE_GITHUB_TOKEN": t]
    }

    /// Для `Shell.run`: лише для `git`, лише коли є токен.
    static func envFor(_ args: [String]) -> [String: String] {
        guard args.first == "git" || args.first?.hasSuffix("/git") == true else { return [:] }
        return env(token: token?())
    }
}
