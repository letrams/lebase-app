import Foundation
import Network
import ZvodCore

/// Є мережа чи ні (макет «Офлайн: що працює, що чекає»). База локальна, тож без мережі чекають лише агент, збір і git push.
@MainActor
final class NetworkMonitor: ObservableObject {
    @Published private(set) var isOnline = true
    @Published private(set) var offlineSince: Date?
    /// Мережа повернулась після офлайну довше за `Reconnect.minOutage` — коротко показуємо «відправляю…» (кілька секунд).
    @Published private(set) var justReconnected = false
    /// Скільки тривав останній офлайн (виставляється в момент повернення, до `onChange`).
    private(set) var lastOutage: TimeInterval?
    var onChange: ((Bool) -> Void)?

    private let monitor = NWPathMonitor()

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.set(online) } }
        }
        monitor.start(queue: DispatchQueue(label: "dev.letrams.lebase.net"))
    }

    /// Для перевірки без вимикання Wi-Fi: lebase://debug/offline?on=1.
    func simulate(online: Bool) { set(online) }

    private func set(_ online: Bool) {
        guard online != isOnline else { return }
        lastOutage = online ? offlineSince.map { Date().timeIntervalSince($0) } : nil
        isOnline = online
        offlineSince = online ? nil : Date()
        // Мережа миготить — не спамимо «відправляю…».
        if online, (lastOutage ?? 0) >= Reconnect.minOutage {
            justReconnected = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.justReconnected = false }
        }
        onChange?(online)
    }
}
