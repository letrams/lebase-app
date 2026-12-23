import AppKit
import LocalAuthentication
import SwiftUI
import ZvodCore

/// Приватна зона (`BaseIndex.privatePaths`, напр. me/med), макет «База — приватна зона»: вміст видно лише після
/// Touch ID або пароля Mac, відкрито на N хв (Налаштування), сон, блокування екрана або ⌘L — одразу закривається.
/// Агенту, пошуку, ⌘K і згадкам приватне не віддається ніколи — незалежно від того, відкрито чи ні.
@MainActor
final class PrivateZone: ObservableObject {
    static let shared = PrivateZone()

    @Published private(set) var unlockedUntil: Date?
    @Published private(set) var lastError: String?
    /// Скільки хвилин тримати відкритим (Налаштування → Лабораторія → Розширене → «Приватна зона»).
    @Published var minutes: Int = UserDefaults.standard.object(forKey: "privateMinutes") as? Int ?? 5 {
        didSet { UserDefaults.standard.set(minutes, forKey: "privateMinutes") }
    }

    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    var isUnlocked: Bool { (unlockedUntil ?? .distantPast) > Date() }

    private init() {
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification, NSWorkspace.sessionDidResignActiveNotification] {
            observers.append(ws.addObserver(forName: n, object: nil, queue: .main) { _ in MainActor.assumeIsolated { PrivateZone.shared.lock() } })
        }
        observers.append(DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { PrivateZone.shared.lock() }
        })
    }

    /// Touch ID скасовано або не пройшов — стан MAIN-06c «Не вдалося підтвердити» до наступної спроби.
    @Published private(set) var failed = false
    private var evaluating = false

    /// `password` — «Паролем Mac» з MAIN-06c: та сама політика `deviceOwnerAuthentication` (у системному запиті —
    /// одразу кнопка «Ввести пароль…»); окремої політики «лише пароль» у LocalAuthentication на macOS немає.
    func unlock(password: Bool = false) {
        guard !evaluating, !isUnlocked else { return }
        let ctx = LAContext()
        ctx.localizedCancelTitle = "Скасувати"
        ctx.localizedFallbackTitle = "Ввести пароль…"
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &err) else {
            lastError = Self.unavailableText   // MAIN-06c: червоним під «Відкрити · Touch ID»
            return
        }
        evaluating = true
        failed = false
        ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "відкрити приватну зону") { ok, e in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.evaluating = false
                    if ok { self.open(); return }
                    switch (e as? LAError)?.code {
                    case .userCancel?, .authenticationFailed?, .biometryLockout?, .systemCancel?, .appCancel?, .userFallback?:
                        self.lastError = nil; self.failed = true
                    case .passcodeNotSet?, .biometryNotAvailable?, .biometryNotEnrolled?:
                        self.lastError = Self.unavailableText
                    default:
                        self.lastError = e?.localizedDescription ?? Self.unavailableText
                    }
                }
            }
        }
    }

    static let unavailableText = "Touch ID і пароль недоступні на цьому Mac — налаштуй їх у Системних параметрах"

    private func open() {
        lastError = nil; failed = false
        unlockedUntil = Date().addingTimeInterval(TimeInterval(max(1, minutes) * 60))
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            MainActor.assumeIsolated {
                let z = PrivateZone.shared
                if !z.isUnlocked { z.lock() } else { z.objectWillChange.send() }
            }
        }
    }

    func lock() {
        timer?.invalidate(); timer = nil
        guard unlockedUntil != nil else { return }
        unlockedUntil = nil
        // Буфер з приватним — очистити (макет: «буфер очищається через 30 с»; при блокуванні — одразу).
        if copiedFromPrivate { NSPasteboard.general.clearContents(); copiedFromPrivate = false }
    }

    var copiedFromPrivate = false

    /// Скопіювати значення з приватного: буфер очиститься через 30 с.
    func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        // Позначки nspasteboard.org: менеджери буфера не зберігають у свою історію — інакше 30 с нічого не дають.
        for t in ["org.nspasteboard.ConcealedType", "org.nspasteboard.TransientType"] {
            NSPasteboard.general.setString("", forType: NSPasteboard.PasteboardType(t))
        }
        copiedFromPrivate = true
        let change = NSPasteboard.general.changeCount
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            if NSPasteboard.general.changeCount == change { NSPasteboard.general.clearContents() }
        }
    }

    var remainingLabel: String {
        guard let u = unlockedUntil else { return "" }
        let s = max(0, Int(u.timeIntervalSinceNow))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Замок на приватному: вміст — лише коли зону відкрито (MAIN-06a); помилка Touch ID — MAIN-06c.
/// ⌘L закриває зону з будь-якого місця вікна (`MainWindow`), не лише тут.
struct PrivateGate<Content: View>: View {
    @ObservedObject var zone = PrivateZone.shared
    var files: Int
    /// Шлях зони і її стан git (`BaseModel.zoneGitState`): «не в git» або попередження `ZoneGitWarnings`.
    var zonePath: String? = nil
    var git: PrivatePaths.GitState? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        if zone.isUnlocked {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "lock.open").foregroundStyle(Z.green)
                    Text("Відкрито").font(.z(size: 13, weight: .semibold))
                    Text("· заблокується через \(zone.remainingLabel) · \(PrivacyCopy.agentShort(AppModel.shared.agent.access))").font(.z(size: 13)).foregroundStyle(Z.muted)
                        .monospacedDigit()
                    Spacer()
                    Button("Заблокувати") { zone.lock() }.buttonStyle(PillButtonStyle()).help("⌘L")
                }
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(Z.green.opacity(0.08))
                .overlay(alignment: .bottom) { Rectangle().fill(Z.green.opacity(0.3)).frame(height: 1) }
                // MAIN-06a → відкрито: коротке «<зона>/ не в .gitignore» над вмістом (дія — на замку і в SET-05).
                if let z = zonePath, let g = git, g.needsIgnore {
                    ZoneWarning(text: "\(z)/ не в .gitignore", tone: Z.yellow)
                        .padding(.horizontal, 16).padding(.top, 10)
                }
                content()
            }
        } else if zone.failed {
            // MAIN-06c · «Приватна зона: Touch ID не пройшов»
            VStack(spacing: 12) {
                lockIcon
                Text("Не вдалося підтвердити").font(.z(size: 18, weight: .bold))
                Text("Touch ID скасовано або 3 спроби не пройшли. Приватна зона лишається закритою.")
                    .font(.z(size: 13)).foregroundStyle(Z.muted).multilineTextAlignment(.center).frame(maxWidth: 360)
                HStack(spacing: 8) {
                    Button("Спробувати ще раз") { zone.unlock() }.buttonStyle(PillButtonStyle(primary: true, height: 34))
                    Button("Паролем Mac") { zone.unlock(password: true) }.buttonStyle(PillButtonStyle(height: 34))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 12) {
                lockIcon
                Text("Приватна зона").font(.z(size: 18, weight: .bold))
                Text((["\(files) \(Plural.uk(files, "файл", "файли", "файлів"))", PrivacyCopy.agentShort(AppModel.shared.agent.access)] + (git.map(Self.outsideGit) == true ? ["не в git"] : []))
                        .joined(separator: " · "))
                    .font(.z(size: 13)).foregroundStyle(Z.muted)
                // MAIN-06a: не в .gitignore / уже в git — замість «не в git» попередження з дією (як у SET-05).
                if let z = zonePath, let g = git { ZoneGitWarnings(zone: z, state: g).frame(maxWidth: 460) }
                Button("Відкрити · Touch ID") { zone.unlock() }.buttonStyle(PillButtonStyle(primary: true, height: 34))
                if let e = zone.lastError { Text(e).font(.z(size: 12)).foregroundStyle(Z.red) }
                Text("Відкрито на \(zone.minutes) хв · сон Mac, блокування екрана або ⌘L — одразу закривається")
                    .font(.z(size: 12)).foregroundStyle(Z.faint)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    static func outsideGit(_ g: PrivatePaths.GitState) -> Bool { g == .ignored || g == .noRepo }

    private var lockIcon: some View {
        Image(systemName: "lock").font(.z(size: 24)).foregroundStyle(Z.muted)
            .frame(width: 56, height: 56).background(Z.raised, in: RoundedRectangle(cornerRadius: 16))
    }
}
