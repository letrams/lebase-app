import Foundation

/// Вибір кількох рядків у «Хвостах» (`task-sphere-move.md`, MAIN-02c): ⌘-клік — додати / прибрати рядок,
/// Shift-клік — діапазон від останнього кліку (якоря) до цього в порядку показу, Esc — зняти.
/// Ключ рядка — `TaskItem.rawLine`: id з номером рядка міняється після кожного перечитування tasks.md.
public struct TaskSelection: Equatable, Sendable {
    public enum Click: Sendable { case toggle, extend }

    public private(set) var keys: Set<String> = []
    /// Від чого рахується Shift-діапазон: останній ⌘-клік або перший вибраний.
    public private(set) var anchor: String?

    public init() {}

    public var isEmpty: Bool { keys.isEmpty }
    public var count: Int { keys.count }
    public func contains(_ key: String) -> Bool { keys.contains(key) }

    /// `order` — ключі рядків у порядку, як їх видно на екрані.
    public mutating func click(_ key: String, _ mode: Click, order: [String]) {
        switch mode {
        case .toggle:
            if keys.contains(key) { keys.remove(key) } else { keys.insert(key) }
            anchor = key
        case .extend:
            guard let a = anchor, let i = order.firstIndex(of: a), let j = order.firstIndex(of: key) else {
                keys.insert(key); anchor = key; return
            }
            keys.formUnion(order[min(i, j)...max(i, j)])
        }
    }

    public mutating func clear() { keys = []; anchor = nil }

    /// Після перечитування: лишити тільки рядки, які ще видно.
    public mutating func prune(to order: [String]) {
        let visible = Set(order)
        keys.formIntersection(visible)
        if let a = anchor, !visible.contains(a) { anchor = nil }
    }

    /// Вибрані — у порядку показу.
    public func ordered(_ order: [String]) -> [String] { order.filter(keys.contains) }
}

/// Пошук у поповері сфер («Перенести в сферу…»): за назвою або кодом, без регістру; порожній запит — усі.
public enum SphereSearch {
    public static func filter<T>(_ items: [T], query: String, title: (T) -> String, code: (T) -> String) -> [T] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return items }
        let starts = items.filter { title($0).lowercased().hasPrefix(q) || code($0).lowercased().hasPrefix(q) }
        let rest = items.filter { t in
            !(title(t).lowercased().hasPrefix(q) || code(t).lowercased().hasPrefix(q))
                && (title(t).lowercased().contains(q) || code(t).lowercased().contains(q))
        }
        return starts + rest
    }
}
