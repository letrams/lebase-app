import AppKit
import LocalAuthentication
import ZvodCore

/// Touch ID перед незворотною дією назовні (21.11, рішення людини: «лише незворотне»; notch.md, `ExternalActionCard`):
/// лист, повідомлення, зміна в Jira чи календарі — відбиток або пароль Mac; чернетка й реакція — одразу.
/// Один відбиток — одна дія. «Скасувати» — нічого не надсилаємо, картка лишається.
@MainActor
enum ExternalTouchID {
    static func confirm(_ a: ExternalAction, then go: @escaping () -> Void) {
        guard a.irreversible else { go(); return }
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Не надсилати"
        var err: NSError?
        // Ні Touch ID, ні пароля перевірити не можна (дуже рідко) — підтвердження в картці вже було.
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else { go(); return }
        let what = "\(a.verb ?? "надіслати") в \(a.service)" + (a.target.map { " · \($0)" } ?? "")
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: what) { ok, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { if ok { go() } } }
        }
    }
}
