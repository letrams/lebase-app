import Foundation

/// Які назви означають яку сферу (20.11; раніше — зашиті в `ProjectCode` проєкти: Work, «Shop / PD»,
/// ReaderApp, pd = shop). Тепер — з бази: код і назва кожної сфери з `.lebase/config.json`, плюс секції tasks.md
/// виду «## Shop / PD»: якщо перша частина — сфера, решта частин стають її аліасами (міт з `project: pd`
/// потрапляє у Shop). Порожньо (інша база без конфігу) — назва секції розбирається загально (`ProjectCode.fromTitle`).
///
/// Аппка ставить `current` при кожному `reload()` до розбору tasks.md (як `PrivatePaths.current`).
public enum SphereAliases {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored: [String: String] = [:]
    nonisolated(unsafe) private static var storedFirst: String?

    /// Назва в нижньому регістрі (або код з неї) → код сфери.
    public static var current: [String: String] {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }

    /// Перша активна сфера конфігу — типова, де людина ще нічого не вибирала (Quick-панель, нова задача, фокус).
    public static var first: String? {
        get { lock.lock(); defer { lock.unlock() }; return storedFirst }
        set { lock.lock(); storedFirst = newValue; lock.unlock() }
    }

    /// Побудувати з конфігу і заголовків секцій tasks.md (без «## »). Коди мають пріоритет над назвами,
    /// назви — над аліасами з секцій.
    public static func build(spheres: [(code: String, title: String)], sectionTitles: [String]) -> [String: String] {
        var m: [String: String] = [:]
        func put(_ key: String, _ code: String) {
            let k = key.trimmed.lowercased()
            guard !k.isEmpty, m[k] == nil else { return }
            m[k] = code
        }
        for s in spheres { put(s.code, s.code) }
        for s in spheres { put(s.title, s.code); put(ProjectCode.fromTitle(s.title).code, s.code) }
        for raw in sectionTitles {
            let name = baseName(raw)
            let parts = name.components(separatedBy: " / ").map(\.trimmed).filter { !$0.isEmpty }
            guard parts.count > 1 else { continue }
            let head = parts[0].lowercased()
            guard let code = m[head] ?? m[ProjectCode.fromTitle(parts[0]).code] else { continue }
            put(name, code)
            for p in parts.dropFirst() { put(p, code); put(ProjectCode.fromTitle(p).code, code) }
        }
        return m
    }

    /// Код сфери для назви секції чи коду з міту; nil — невідома назва.
    public static func resolve(_ name: String) -> String? {
        let m = current
        let t = name.trimmed.lowercased()
        return m[t] ?? m[ProjectCode.fromTitle(name).code]
    }

    /// Назва секції без « — в циклі, не моє».
    static func baseName(_ title: String) -> String {
        let t = title.trimmed
        if let r = t.range(of: " — ") { return String(t[..<r.lowerBound]).trimmed }
        return t
    }
}
