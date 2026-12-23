import Foundation
import IOKit.pwr_mgt
import IOKit.ps

/// «Сон Mac» (Налаштування → Агент): поки агент працює чи йде збір — Mac не засинає від простою;
/// на зарядці (за перемикачем) — не засинає взагалі, щоб збір за розкладом і задачі з телефона відпрацювали вночі.
/// Закрита кришка все одно кладе Mac спати (крім зовнішнього монітора) — це рішення macOS.
@MainActor
final class PowerGuard: ObservableObject {
    static let shared = PowerGuard()

    @Published var whileAgent: Bool = UserDefaults.standard.object(forKey: "sleepWhileAgent") as? Bool ?? true {
        didSet { UserDefaults.standard.set(whileAgent, forKey: "sleepWhileAgent"); update() }
    }
    @Published var onCharger: Bool = UserDefaults.standard.bool(forKey: "sleepOnCharger") {
        didSet { UserDefaults.standard.set(onCharger, forKey: "sleepOnCharger"); update() }
    }
    @Published private(set) var held = false
    @Published private(set) var isOnAC = true

    private var assertion: IOPMAssertionID = 0
    private var timer: Timer?
    var agentBusy: () -> Bool = { false }

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in MainActor.assumeIsolated { self.update() } }
        update()
    }

    /// Викликати, коли змінився стан агента.
    func update() {
        isOnAC = Self.onAC()
        let busy = agentBusy()
        let want = (whileAgent && busy) || (onCharger && isOnAC)
        if want && !held {
            let reason = (busy ? "Lebase: агент працює" : "Lebase: на зарядці, чекаю збору") as CFString
            held = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString,
                                               IOPMAssertionLevel(kIOPMAssertionLevelOn), reason, &assertion) == kIOReturnSuccess
        } else if !want && held {
            IOPMAssertionRelease(assertion)
            held = false
        }
    }

    /// «зараз: на зарядці · агент працює — не засне».
    var statusLabel: String {
        let power = isOnAC ? "на зарядці" : "від батареї"
        let busy = agentBusy() ? "агент працює" : "агент вільний"
        return "зараз: \(power) · \(busy) — \(held ? "не засне" : "звичайний сон")"
    }

    static func onAC() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return true }
        return type == kIOPSACPowerValue
    }
}
