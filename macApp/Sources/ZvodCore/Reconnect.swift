import Foundation

/// Мережа повернулась (`offline.md`): що показати. Миготіння мережі (офлайн коротше за `minOutage`) — без «відправляю…»
/// і без сповіщення; сповіщення — лише якщо щось чекало в черзі агента.
public struct Reconnect: Equatable, Sendable {
    public static let minOutage: TimeInterval = 5
    /// Показати «відправляю N…» / «синхронізую…» у шапці.
    public var announce: Bool
    /// Текст сповіщення «Мережа повернулась · …» або nil.
    public var notification: String?

    /// `now` — момент повернення: пропущений збір названо проміжком офлайну («збір за 10:42–13:10 запущено», `ST-10a`).
    public init(offlineFor: TimeInterval?, queued: Int, zvodkaStarted: Bool, now: Date = Date()) {
        announce = (offlineFor ?? 0) >= Self.minOutage
        guard announce, queued > 0 else { notification = nil; return }
        var parts = ["відправив " + AboutContext.plural(queued, "задачу", "задачі", "задач") + " агенту"]
        if zvodkaStarted, let gap = offlineFor {
            let from = DateFormats.HHmm.string(from: now.addingTimeInterval(-gap)), to = DateFormats.HHmm.string(from: now)
            parts.append("збір за \(from)–\(to) запущено")
        }
        notification = parts.joined(separator: " · ")
    }
}
