import Foundation
import ZvodCore
import Security

/// Паролі й токени джерел — лише в Keychain цього Mac (service `app.lebase.<джерело>`, без синхронізації iCloud).
/// У базу, .lebase/, git і логи не пишемо; агенту не віддаємо — MCP-сервер дістає токен сам при запуску
/// (`security find-generic-password -s … -w`), у промпт і stream-json він не потрапляє.
///
/// Доступ: запис у файловій Keychain входу з типовим ACL — без запиту його читає лише аппка, що створила запис
/// (Lebase); інші, зокрема `security` для MCP-сервера, — лише після «Дозволити» в системному діалозі.
/// «Лише для підпису Lebase» через data protection keychain (`kSecUseDataProtectionKeychain` + `kSecAttrAccessGroup`)
/// потребує entitlement `keychain-access-groups` з provisioning profile — у бандлі його немає (settings.md, SET-01a).
enum Secrets {
    static let prefix = "app.lebase."

    struct Item: Identifiable, Equatable {
        let service: String
        let account: String
        let label: String?
        /// Що за доступ («токен — згадки і DM», «OAuth — лише читання») — `kSecAttrDescription`.
        let kind: String?
        let modified: Date?
        var id: String { service + "/" + account }
        var source: String { String(service.dropFirst(Secrets.prefix.count)) }
    }

    static func list() -> [Item] {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecMatchLimit as String: kSecMatchLimitAll,
                                kSecReturnAttributes as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let arr = out as? [[String: Any]] else { return [] }
        return arr.compactMap { a in
            guard let s = a[kSecAttrService as String] as? String, s.hasPrefix(prefix) else { return nil }
            return Item(service: s, account: a[kSecAttrAccount as String] as? String ?? "", label: a[kSecAttrLabel as String] as? String,
                        kind: a[kSecAttrDescription as String] as? String,
                        modified: a[kSecAttrModificationDate as String] as? Date)
        }
        .sorted { $0.service < $1.service }
    }

    static func set(source: String, value: String, label: String? = nil, kind: String? = nil) throws {
        let service = prefix + source
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: "lebase"]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrSynchronizable as String] = false
        if let label { add[kSecAttrLabel as String] = label }
        if let kind { add[kSecAttrDescription as String] = kind }
        let st = SecItemAdd(add as CFDictionary, nil)
        guard st == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(st)) }
    }

    /// Чи є запис — лише атрибути, без значення: macOS не питає доступу до Keychain (запит «дозволити Lebase…»
    /// з'являється лише на читання самого секрету), тож безпечно з головного потоку і з `body`.
    static func exists(source: String) -> Bool {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: prefix + source,
                                kSecAttrAccount as String: "lebase", kSecReturnAttributes as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess
    }

    /// Значення — лише для передачі процесу (env), ніколи в UI, промпт чи лог. Може показати системний запит доступу
    /// (нова збірка з іншим підписом) і чекати на людину — не з головного потоку (`BoardModel.client`, 23.11).
    static func value(source: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: prefix + source,
                                kSecAttrAccount as String: "lebase", kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func delete(_ item: Item) {
        SecItemDelete([kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: item.service,
                       kSecAttrAccount as String: item.account] as CFDictionary)
    }

    static func deleteAll() { list().forEach(delete) }

    /// Прибрати запис джерела (`app.lebase.<source>`), якщо є.
    static func remove(source: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: prefix + source,
                                kSecAttrAccount as String: "lebase"]
        SecItemDelete(q as CFDictionary)
    }

    /// Команда MCP-сервера, яка бере токен з Keychain у змінну оточення і запускає сервер.
    /// Сервіс і ім'я змінної — у лапках / лише допустимі символи; `command` — сама команда людини, як є.
    static func wrap(command: String, env: String, source: String) -> [String] {
        let get = "security find-generic-password -s \(ShellQuote.sh(prefix + source)) -a lebase -w"
        let name = ShellQuote.envName(env) ?? "LEBASE_TOKEN"
        return ["/bin/sh", "-c", "export \(name)=\"$(\(get))\"; exec \(command)"]
    }
}
