import Foundation
import Security
import ZvodCore

// Скрипт синку модуля — сторона аппки (docs/specs/module-scripts.md): ключі в Keychain і мережа для `lebase.fetch`.
// Межі, виклики і запуск помічника — `ModuleScriptPolicy` / `ModuleScriptHost` / `ModuleScriptRunner` у ядрі.

/// Ключі модуля — лише Keychain цього Mac: service `app.lebase.module.<id модуля>`, account — id ключа з `secrets` маніфесту.
/// У маніфест, базу, git, експорт, промпт і журнал значення не потрапляє; модуль бачить лише свої.
enum ModuleSecrets {
    private static func query(_ module: String, _ id: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: ModuleScriptPolicy.keychainService(module: module),
         kSecAttrAccount as String: id]
    }

    static func get(module: String, id: String) -> String? {
        var q = query(module, id)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func has(module: String, id: String) -> Bool { !(get(module: module, id: id) ?? "").isEmpty }

    static func set(module: String, id: String, value: String, label: String? = nil) throws {
        let base = query(module, id)
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
        add[kSecAttrSynchronizable as String] = false
        add[kSecAttrLabel as String] = label ?? "Lebase · модуль \(module) · \(id)"
        add[kSecAttrDescription as String] = "ключ скрипта модуля"
        let st = SecItemAdd(add as CFDictionary, nil)
        guard st == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(st)) }
    }

    static func delete(module: String, id: String) { SecItemDelete(query(module, id) as CFDictionary) }

    /// Видалили модуль — його ключі теж.
    static func deleteAll(module: String) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword,
                       kSecAttrService as String: ModuleScriptPolicy.keychainService(module: module)] as CFDictionary)
    }

    /// Ключі з маніфесту (чи плану), яких ще немає.
    static func missing(module: String, _ secrets: [ModuleManifest.Secret]) -> [ModuleManifest.Secret] {
        secrets.filter { !has(module: module, id: $0.id) }
    }
}

/// Мережа скрипта: ефемерна сесія (без cookie і кешу), кожна переадресація — лише на дозволену адресу.
enum ModuleScriptFetch {
    private final class Redirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        let allow: @Sendable (URL) -> Bool
        var refused: URL?
        init(_ allow: @escaping @Sendable (URL) -> Bool) { self.allow = allow }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? {
            guard let u = request.url, allow(u), !ModuleScriptFetch.local(u) else { refused = request.url; return nil }
            return request
        }
    }

    static let tooBig = ModuleScriptHost.FetchResult.failed("відповідь завелика — понад \(ModuleScriptPolicy.maxResponseBytes / 1_048_576) МБ", offline: false)

    /// Хост розвʼязується в локальну чи приватну адресу: дозволений домен не веде скрипт у домашню мережу.
    static func local(_ u: URL) -> Bool {
        guard let h = u.host else { return true }
        return PrivateAddress.resolve(h).contains(where: PrivateAddress.isPrivate)
    }

    static let fetch: ModuleScriptHost.Fetch = { req, allow in
        if let u = req.url, local(u) {
            return .failed("\(u.host ?? "адреса") веде в локальну мережу — туди скрипт не ходить", offline: false)
        }
        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.urlCache = nil
        cfg.httpShouldSetCookies = false
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 45
        let session = URLSession(configuration: cfg)
        defer { session.invalidateAndCancel() }
        let delegate = Redirects(allow)
        do {
            // Потоком, з обривом за лімітом: `data(for:)` спершу забирав би в памʼять усю відповідь, хоч 500 МБ.
            let (stream, resp) = try await session.bytes(for: req, delegate: delegate)
            let cap = ModuleScriptPolicy.maxResponseBytes
            if resp.expectedContentLength > Int64(cap) { return tooBig }
            var data = Data()
            data.reserveCapacity(min(Int(max(resp.expectedContentLength, 0)), cap))
            for try await b in stream {
                data.append(b)
                if data.count > cap { return tooBig }
            }
            if let r = delegate.refused { return .failed("переадресація на \(r.host ?? "іншу адресу") — її немає в network модуля", offline: false) }
            guard let http = resp as? HTTPURLResponse else { return .failed("відповідь не HTTP", offline: false) }
            var headers: [String: String] = [:]
            for (k, v) in http.allHeaderFields { headers["\(k)".lowercased()] = "\(v)" }
            return .ok(status: http.statusCode, headers: headers, body: data)
        } catch {
            let code = (error as? URLError)?.code
            let offline = [.notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .dnsLookupFailed, .dataNotAllowed, .internationalRoamingOff]
                .contains { $0 == code }
            return .failed(offline ? "немає мережі" : code == .timedOut ? "джерело не відповіло за 30 с" : error.localizedDescription, offline: offline)
        }
    }
}
