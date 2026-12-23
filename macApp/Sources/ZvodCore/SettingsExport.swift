import Foundation

/// «Експортувати налаштування» (Налаштування → Загальне, і «спершу експортувати» в ST-22): UserDefaults аппки + конфіг бази
/// одним JSON. У UserDefaults лежать і дати (`crashSentAt`, `lastUpdateCheck`, `SULastCheckTime` від Sparkle, дати
/// всередині словників), і `Data` — а `JSONSerialization` на них кидає виняток Objective-C, який `try?` не ловить:
/// аппка зависала і падала. Тому все значення перетворюються рекурсивно, а перед записом — перевірка.
public enum SettingsExport {
    /// JSON-сумісне значення: дата — ISO 8601, `Data` — base64, словники й масиви — рекурсивно; чого JSON не вміє — рядком.
    public static func jsonSafe(_ v: Any) -> Any {
        switch v {
        case let s as String: return s
        case let n as NSNumber:
            // NaN і нескінченність JSON не приймає.
            if CFGetTypeID(n) != CFBooleanGetTypeID(), !n.doubleValue.isFinite { return String(describing: n) }
            return n
        case let d as Date:
            let f = ISO8601DateFormatter(); f.timeZone = .current
            return f.string(from: d)
        case let d as Data: return d.base64EncodedString()
        case let a as [Any]: return a.map(jsonSafe)
        case let m as [String: Any]: return m.mapValues(jsonSafe)
        case is NSNull: return NSNull()
        default: return String(describing: v)
        }
    }

    /// Готовий файл: налаштування без системних `NS…` ключів, конфіг бази — `lebaseConfig`. nil — не вийшло зібрати JSON.
    public static func data(defaults: [String: Any], config: Any?) -> Data? {
        var plain = defaults.filter { !$0.key.hasPrefix("NS") }.mapValues(jsonSafe)
        if let config { plain["lebaseConfig"] = jsonSafe(config) }
        guard JSONSerialization.isValidJSONObject(plain) else { return nil }
        return try? JSONSerialization.data(withJSONObject: plain, options: [.prettyPrinted, .sortedKeys])
    }

    /// Що з файлу експорту можна повернути («Імпортувати…» у Лабораторії): налаштування Mac без службових ключів
    /// (шлях до бази, стан онбордингу, дати перевірок, Sparkle) і конфіг бази. nil — не файл експорту Lebase.
    public static func importable(_ data: Data) -> (defaults: [String: Any], config: Data?)? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let skip: Set<String> = ["lebasePath", "onboardingDone", "onboardingDraft", "migratedFromZvod", "lastLaunchedVersion",
                                 "crashSentAt", "lastUpdateCheck", "lebaseConfig"]
        let defaults = o.filter { k, _ in !skip.contains(k) && !k.hasPrefix("NS") && !k.hasPrefix("SU") && !k.hasPrefix("Apple") }
        let config = o["lebaseConfig"].flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        guard !defaults.isEmpty || config != nil else { return nil }
        return (defaults, config)
    }
}
