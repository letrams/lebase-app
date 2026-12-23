import AppKit
import Sparkle
import ZvodCore

/// Оновлення аппки (docs/specs/updates.md). Sparkle 2 шукає версію в appcast, качає, перевіряє підпис EdDSA і ставить;
/// своїх вікон Sparkle не показує — `LebaseUserDriver` перекладає його кроки в `phase`, а видно їх у SET-10 (Налаштування →
/// Оновлення), SET-10a (низ бічної панелі), MAIN-11a (блок на «Сьогодні») і пункті menu bar.
///
/// Порядок: знайшли версію → `release-<build>.json` поруч з appcast (API модулів, що зламано, «Що нового») → перевірка
/// кожного увімкненого модуля (`UpdateCompat`) → «Оновити» стає активною. Несумісні модулі вимикаються перед встановленням
/// (`adaptModules`, «Адаптувати» — зміна модуля агентом). Режим «автоматично» ставить о 23:00, лише коли агент вільний і все сумісно.
@MainActor
final class Updater: NSObject, ObservableObject {
    static let shared = Updater()

    struct ModuleRow: Identifiable, Equatable {
        let id: String
        let name: String
        /// «шаблон» / «агент».
        let origin: String
        /// nil — ще перевіряю.
        var result: ModuleCompat?
    }

    @Published private(set) var phase: UpdatePhase = .current {
        didSet { if phase != oldValue { DispatchQueue.main.async { DockPolicy.updateBadge() } } }   // SET-10a
    }
    @Published private(set) var release: UpdateRelease?
    @Published private(set) var size: String?
    @Published private(set) var rows: [ModuleRow] = []
    @Published private(set) var lastCheck: Date? = UserDefaults.standard.object(forKey: Keys.lastCheck) as? Date
    @Published private(set) var lastError: String?
    /// Скільки разів Sparkle повернув помилку — майстер (ONB-00c) бачить «не вдалося» після свого «Оновити».
    @Published private(set) var failures = 0
    /// «11 з 18 МБ» під час завантаження (ONB-00c).
    @Published private(set) var downloadText: String?
    /// Скасувати завантаження — від Sparkle (`showDownloadInitiated`).
    private var cancelDownloadHandler: (() -> Void)?
    /// × на блоці «Сьогодні» — до наступної версії.
    @Published private(set) var hiddenVersion: String? = UserDefaults.standard.string(forKey: Keys.hidden)
    /// MAIN-11a (5): з якої версії оновились — блок «Оновлено до …» раз після перезапуску.
    @Published private(set) var updatedFrom: String?
    /// MAIN-11c: критичне оновлення (підписаний опис релізу каже `critical`): версія і чому. Тримається, доки не встановлено
    /// або нова перевірка не скаже інакше.
    @Published private(set) var critical: (version: String, reason: String?)? {
        didSet { DispatchQueue.main.async { DockPolicy.updateBadge() } }
    }
    /// Критичне не завантажилось — причина; «Спробувати ще» і повтор, коли повернеться мережа.
    @Published private(set) var criticalError: String?
    /// «Оновити зараз», а агент працює — чекаємо кінця ходу; черга не стартує.
    @Published private(set) var criticalWaitsAgent = false
    /// Після перезапуску: з якої версії поставили критичне — тост «критичне виправлення встановлено».
    @Published var criticalInstalled: String?
    /// Режим «вручну»: перевірка лише заради критичного — звичайну версію не показуємо.
    private var probeOnly = false
    private var lastProbe: Date?

    /// Модулі, вимкнені до адаптації під нову версію: id → причина.
    @Published private(set) var adaptModules: [String: String] = UserDefaults.standard.dictionary(forKey: Keys.adapt) as? [String: String] ?? [:]

    @Published var mode: UpdateMode = UpdateMode(rawValue: UserDefaults.standard.string(forKey: Keys.mode) ?? "") ?? .ask {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode); applySettings() }
    }
    @Published var channel: UpdateChannel = UpdateChannel(rawValue: UserDefaults.standard.string(forKey: Keys.channel) ?? "") ?? .stable {
        didSet { UserDefaults.standard.set(channel.rawValue, forKey: Keys.channel); if channel != oldValue { checkNow() } }
    }

    /// Чи перевіряє ця збірка оновлення взагалі (не dev з `.build/`, не пісочниця, є адреса і ключ).
    private(set) var enabled = false

    private enum Keys {
        static let mode = "updateMode", channel = "updateChannel", hidden = "updateHiddenVersion"
        static let lastCheck = "lastUpdateCheck", from = "updateFrom", adapt = "updateAdaptModules", criticalFrom = "updateCriticalFrom"
    }

    private var updater: SPUUpdater?
    private lazy var driver = LebaseUserDriver(owner: self)
    private var foundReply: ((SPUUserUpdateChoice) -> Void)?
    private var readyReply: ((SPUUserUpdateChoice) -> Void)?
    private var foundVersion: String?
    private var foundBuild: String?
    private var expected: UInt64 = 0
    private var received: UInt64 = 0
    /// Людина натиснула «Оновити» (а не ніч): після завантаження — одразу ставити й перезапускати.
    private var installRequested = false
    private var nightTimer: Timer?
    private var checkTask: Task<Void, Never>?

    var feedURL: URL? { (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String).flatMap(URL.init(string:)) }
    var currentVersion: String { SplashController.currentVersion }
    /// `versioning.md` крок 5 (21.11): мітка збірки — у dev-збірці `LebaseBuildLabel` («0.8.0-dev · a1b2c3d»), у релізі — номер збірки.
    var buildLabel: String? {
        let info = Bundle.main.infoDictionary ?? [:]
        if let l = info["LebaseBuildLabel"] as? String, !l.isEmpty { return l }
        return (info["CFBundleVersion"] as? String).map { "збірка \($0)" }
    }
    var devHint: String { UpdateEligibility.devHint(bundlePath: Bundle.main.bundlePath, sandbox: AppModel.shared.isSandbox) }

    // MARK: Старт і налаштування

    func start() {
        let from = UserDefaults.standard.string(forKey: Keys.from)
        if let from, from != currentVersion {
            updatedFrom = from
            // SET-10 (21.11): перший запуск нової версії — справжня перевірка модулів (рендер), коли база вже прочитана.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { Task { @MainActor in await self.verifyModulesAfterUpdate() } }
        }
        UserDefaults.standard.removeObject(forKey: Keys.from)
        // MAIN-11c: перший запуск після критичного — тост «критичне виправлення встановлено».
        if let cf = UserDefaults.standard.string(forKey: Keys.criticalFrom) {
            UserDefaults.standard.removeObject(forKey: Keys.criticalFrom)
            if cf != currentVersion {
                criticalInstalled = cf
                let v = currentVersion
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    AppModel.shared.showToast("Оновлено до \(v) — критичне виправлення встановлено",
                                              action: ToastAction(title: "що нового", shortcut: nil) { WhatsNewController.show(from: cf) })
                }
            }
        }
        enabled = UpdateEligibility.enabled(bundlePath: Bundle.main.bundlePath,
                                            feedURL: Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String,
                                            publicKey: Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
                                            sandbox: AppModel.shared.isSandbox)
        guard enabled else { return }
        let u = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        do { try u.start() } catch { lastError = error.localizedDescription; enabled = false; return }
        updater = u
        applySettings()
        // Перевірка при запуску (і далі раз на день — сам Sparkle); у режимі «вручну» — лише заради критичного (MAIN-11c).
        probe()
    }

    /// MAIN-11c: перевірка при запуску і при відкритті вікна, не частіше разу на годину. У «вручну» — `probeOnly`:
    /// знайдена некритична версія відпускається мовчки.
    func probe(force: Bool = true) {
        guard enabled, let updater, AppModel.shared.network.isOnline, foundReply == nil, readyReply == nil else { return }
        if !force, let l = lastProbe, Date().timeIntervalSince(l) < 3600 { return }
        lastProbe = Date()
        probeOnly = mode == .manual
        updater.checkForUpdatesInBackground()
    }

    /// Відкрили головне вікно.
    func windowOpened() { probe(force: false) }

    /// MAIN-11c «Оновити зараз»: агент працює — дочекатись (черга стоїть), потім поставити й перезапустити.
    func installCritical() {
        criticalError = nil
        let agent = AppModel.shared.agent
        if agent.isRunning {
            criticalWaitsAgent = true
            agent.holdForAppUpdate = true
            return
        }
        if let c = critical { UserDefaults.standard.set(currentVersion, forKey: Keys.criticalFrom); _ = c }
        if phase.canInstall { install() } else { checkNow() }   // відповіді Sparkle вже немає (не вдалося) — знайти ще раз
    }

    /// «Зупинити агента й оновити».
    func stopAgentAndInstall() {
        AgentRunnerTerminator.stopNow()
        criticalWaitsAgent = false
        AppModel.shared.agent.holdForAppUpdate = false
        installCritical()
    }

    /// Агент закінчив хід (`AppModel.onFinished`): чекали — ставимо.
    func agentFinished() {
        guard criticalWaitsAgent, !AppModel.shared.agent.isRunning else { return }
        criticalWaitsAgent = false
        installCritical()
    }

    /// Мережа повернулась — не завантажене критичне пробуємо ще раз.
    func networkBack() { if criticalError != nil { criticalError = nil; probe() } }

    private func applySettings() {
        guard let updater else { return }
        updater.automaticallyChecksForUpdates = mode != .manual
        updater.updateCheckInterval = 86_400
        updater.automaticallyDownloadsUpdates = false
        reschedule()
    }

    /// «Перевірити зараз».
    func checkNow() {
        guard let updater, AppModel.shared.network.isOnline else { return }
        // Уже знайдена версія чекає відповіді — відпускаємо її, щоб Sparkle перечитав appcast (інший канал теж).
        if let r = foundReply { foundReply = nil; r(.dismiss) }
        phase = .checking
        updater.checkForUpdates()
    }

    /// × на блоці «Сьогодні».
    func hide() {
        hiddenVersion = phase.version
        UserDefaults.standard.set(hiddenVersion, forKey: Keys.hidden)
    }

    func dismissUpdated() { updatedFrom = nil }

    /// «Скасувати» під час завантаження (ONB-00c): Sparkle зупиняє завантаження і закриває цикл (`dismissed`).
    func cancelDownload() {
        guard let c = cancelDownloadHandler else { return }
        cancelDownloadHandler = nil; installRequested = false
        UserDefaults.standard.removeObject(forKey: Keys.from)
        c()
    }

    /// Тиха перевірка на старті майстра (ONB-00c): лише якщо оновлення ввімкнені, є мережа і зараз нічого не йде.
    func checkQuietly() {
        guard enabled, mode != .manual, AppModel.shared.network.isOnline, phase == .current else { return }
        checkNow()
    }

    // MARK: Встановлення

    /// «Оновити» / «Оновити і перезапустити» / «Оновити зараз» / «Перезапустити».
    func install() {
        guard phase.canInstall else { return }
        if let r = readyReply { readyReply = nil; relaunch(r); return }
        guard let r = foundReply, let v = foundVersion else { return }
        foundReply = nil
        installRequested = true
        UserDefaults.standard.set(currentVersion, forKey: Keys.from)
        phase = .downloading(version: v, fraction: nil)
        r(.install)
    }

    private func relaunch(_ reply: @escaping (SPUUserUpdateChoice) -> Void) {
        // Модулі вимикаємо лише тут: Sparkle вже завантажив і перевірив підпис архіву (раніше до завантаження).
        disableIncompatible()
        if let v = phase.version { phase = .installing(version: v) }
        UserDefaults.standard.set(currentVersion, forKey: Keys.from)
        // Агент працює — Sparkle закриває аппку через NSApp.terminate, а там той самий вибір, що при виході (ST-22).
        reply(.install)
    }

    /// Несумісний модуль вимикається до адаптації, решта працює (критерій приймання).
    private func disableIncompatible() {
        var adapt = adaptModules
        for r in rows { if case .adapt(let reason) = r.result { adapt[r.id] = reason; AppModel.shared.setModule(r.id) { $0.enabled = false } } }
        adaptModules = adapt
        UserDefaults.standard.set(adapt, forKey: Keys.adapt)
    }

    /// «Адаптувати» — зміна модуля агентом (`changeModule`: vN → vN+1, «було → стане»).
    func adapt(_ id: String) {
        let model = AppModel.shared
        guard let m = model.modules.first(where: { $0.manifest?.id == id })?.manifest else { return }
        let reason = rows.first { $0.id == id }.flatMap { r -> String? in if case .adapt(let s) = r.result { return s }; return nil } ?? adaptModules[id] ?? ""
        let target = release?.moduleApi ?? ModuleAPI.version
        model.changeModule(m, request: "Адаптуй модуль під API модулів v\(target) (Lebase \(UpdateRelease.plainVersion(release?.version) ?? currentVersion)): \(reason). Онови `apiVersion` у маніфесті до \(target) і нічого більше не міняй у поведінці.")
        model.openModule(id)
    }

    /// Після «Застосувати» зміни модуля (21.11): модуль у «треба адаптувати» з `apiVersion` під цю версію (не старіший за
    /// цільовий API релізу і не новіший за аппку) — прибрати зі списку й увімкнути знову. Повертає, чи так сталося.
    @discardableResult
    func adaptedIfCompatible(_ m: ModuleManifest) -> Bool {
        guard adaptModules[m.id] != nil else { return false }
        let target = release?.moduleApi ?? ModuleAPI.version
        guard m.apiVersion >= min(target, ModuleAPI.version), m.apiVersion <= ModuleAPI.version else { return false }
        adapted(m.id)
        AppModel.shared.setModule(m.id) { $0.enabled = true }
        return true
    }

    /// Перевірка модулів на новій версії (SET-10, 21.11): до встановлення — статична, за списком змін API релізу; а на першому
    /// запуску нової версії кожен увімкнений модуль з панеллю чи блоком справді рендериться (`ModuleSnapshot`, як при створенні).
    /// Не пройшов — лише справжня поломка: маніфест не проходить перевірку цієї версії (`problems`) або жоден знімок не вийшов
    /// (сторінка не рендериться). Стиль лінту і «немає даних» — ні. Такий модуль вимикається і стає в «треба адаптувати».
    func verifyModulesAfterUpdate() async {
        let model = AppModel.shared
        let mods = model.enabledModules.filter { $0.panel != nil || $0.widget != nil }
        guard !mods.isEmpty else { return }
        let v = currentVersion
        var broken: [(ModuleManifest, String)] = []
        for (i, m) in mods.enumerated() {
            phase = .checkingModules(version: v, done: i, total: mods.count)
            let folder = ModuleAPI.dir(model.lebase.root).appendingPathComponent(m.id)
            if let p = m.problems(folder: m.id).first { broken.append((m, p)); continue }
            let out = FileManager.default.temporaryDirectory.appendingPathComponent("lebase-update-check/\(m.id)")
            let shots = await ModuleSnapshot.renderAll(manifest: m, folder: folder, lebase: model.lebase.root, out: out)
            if shots.isEmpty { broken.append((m, "сторінка модуля не відкривається на \(v)")) }
        }
        phase = .current
        guard !broken.isEmpty else { return }
        var adapt = adaptModules
        for (m, why) in broken {
            adapt[m.id] = why
            model.setModule(m.id) { $0.enabled = false }
        }
        adaptModules = adapt
        UserDefaults.standard.set(adapt, forKey: Keys.adapt)
        model.showToast(broken.count == 1 ? "«\(broken[0].0.name)» не працює на новій версії — вимкнено до адаптації, деталі в Оновленнях"
                                          : "\(broken.count) модулі не працюють на новій версії — вимкнено до адаптації, деталі в Оновленнях")
    }

    /// Модуль адаптовано і ввімкнено — прибрати з «треба адаптувати».
    func adapted(_ id: String) {
        adaptModules[id] = nil
        UserDefaults.standard.set(adaptModules, forKey: Keys.adapt)
    }

    // MARK: Перевірка вигляду

    /// `lebase://debug/update?state=…` — показати стан без appcast (у dev-збірці й пісочниці теж). Нічого не ставить.
    func debug(_ state: String) {
        enabled = true
        checkTask?.cancel(); nightTimer?.invalidate()
        let v = "0.5.0"
        let mods = AppModel.shared.enabledModules
        let names = mods.isEmpty ? [("day", "Огляд дня", "template"), ("ha", "Home Assistant", "agent")] : mods.map { ($0.id, $0.name, $0.origin ?? "agent") }
        release = UpdateRelease(version: v, build: "999", summary: "Оновлення з аппки, перевірка модулів перед встановленням, відгук розробнику одразу з аппки.",
                                moduleApi: ModuleAPI.version + 1, breaking: [.init(api: "lebase.notify", replacement: "lebase.alert")],
                                notes: [.init(icon: "arrow.clockwise", title: "Оновлення з аппки", line: "перевіряю модулі, ставлю вночі, коли агент вільний"),
                                        .init(icon: "paperplane", title: "Відгук одразу розробнику", line: "зі скріншотом, без GitHub")])
        size = "12 МБ"
        rows = names.enumerated().map { i, n in
            ModuleRow(id: n.0, name: n.1, origin: n.2 == "template" ? "шаблон" : "агент",
                      result: state == "adapt" && i == names.count - 1 ? .adapt(reason: "`lebase.notify` перейменовано на `lebase.alert`") : .compatible)
        }
        updatedFrom = nil
        switch state {
        case "off": phase = .current; rows = []; release = nil; size = nil; critical = nil; criticalError = nil; criticalWaitsAgent = false
        case "checking":
            phase = .checkingModules(version: v, done: max(0, rows.count - 1), total: rows.count)
            if let i = rows.indices.last { rows[i].result = nil }
        case "adapt": phase = .available(version: v, modules: rows.count, adapt: 1)
        case "night": phase = .scheduled(version: v, at: UpdateSchedule.nextNight(after: Date()))
        case "download": phase = .downloading(version: v, fraction: 0.42)
        case "ready": phase = .readyToRelaunch(version: v)
        case "updated": phase = .current; rows = []; updatedFrom = "0.3.1"
        case "critical", "critical-agent", "critical-failed", "critical-done":
            release?.critical = true
            release?.reason = "Виправляє втрату задач у Хвостах: з 0.9.0 прийняті в Зборі задачі потрапляли в Inbox."
            critical = (v, release?.reason)
            phase = .available(version: v, modules: rows.count, adapt: 0)
            criticalWaitsAgent = state == "critical-agent"
            criticalError = state == "critical-failed" ? "немає зʼєднання з сервером" : nil
            if state == "critical-done" {
                critical = nil; phase = .current; criticalInstalled = "0.9.6"
                AppModel.shared.showToast("Оновлено до \(currentVersion) — критичне виправлення встановлено",
                                          action: ToastAction(title: "що нового", shortcut: nil) { WhatsNewController.show(from: "0.9.6") })
            }
        default: phase = .available(version: v, modules: rows.count, adapt: 0)
        }
    }

    // MARK: Ніч

    private func reschedule() {
        nightTimer?.invalidate(); nightTimer = nil
        guard case .available(let v, _, 0) = phase, mode == .auto else {
            if case .scheduled(let v, _) = phase, mode != .auto { phase = .available(version: v, modules: rows.count, adapt: 0) }
            return
        }
        let at = UpdateSchedule.nextNight(after: Date())
        phase = .scheduled(version: v, at: at)
        nightTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.nightTick(due: at) }
        }
    }

    private func nightTick(due: Date) {
        let agent = AppModel.shared.agent
        let idle = !agent.isRunning && agent.queue.isEmpty
        let allOk = rows.allSatisfy { $0.result?.isCompatible == true }
        guard UpdateSchedule.canInstallNow(mode: mode, agentIdle: idle, allCompatible: allOk, now: Date(), due: due) else { return }
        nightTimer?.invalidate(); nightTimer = nil
        installRequested = true
        if let r = foundReply, let v = foundVersion {
            foundReply = nil
            UserDefaults.standard.set(currentVersion, forKey: Keys.from)
            phase = .downloading(version: v, fraction: nil)
            r(.install)
        }
    }

    // MARK: Кроки Sparkle (викликає LebaseUserDriver на головному потоці)

    fileprivate func found(_ item: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        noteChecked()
        if item.isInformationOnlyUpdate { reply(.dismiss); phase = .current; return }
        let v = item.displayVersionString, build = item.versionString
        foundReply = reply; foundVersion = v; foundBuild = build
        size = UpdateLabels.size(item.contentLength)
        // Модулі могли змінитись з минулої перевірки — перевіряємо щоразу, навіть якщо версію вже завантажено.
        checkModules(version: v, build: build)
    }

    fileprivate func notFound() {
        noteChecked()
        probeOnly = false
        if foundReply == nil, readyReply == nil { phase = .current }
    }

    fileprivate func failed(_ error: Error) {
        noteChecked()
        lastError = error.localizedDescription
        if critical != nil { criticalError = error.localizedDescription }   // MAIN-11c: «Не вдалося завантажити X»
        failures += 1
        installRequested = false
        if foundReply == nil, readyReply == nil { phase = .current }
    }

    fileprivate func downloadStarted(cancel: @escaping () -> Void) {
        cancelDownloadHandler = cancel
        if let v = foundVersion { phase = .downloading(version: v, fraction: nil) }
    }
    fileprivate func expectLength(_ n: UInt64) { expected = n; received = 0; downloadText = OnboardingUpdate.progress(received: 0, expected: n) }
    fileprivate func receive(_ n: UInt64) {
        received += n
        downloadText = OnboardingUpdate.progress(received: received, expected: expected)
        if let v = foundVersion { phase = .downloading(version: v, fraction: expected > 0 ? min(1, Double(received) / Double(expected)) : nil) }
    }

    fileprivate func ready(_ reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard let v = foundVersion else { reply(.dismiss); return }
        if installRequested { installRequested = false; phase = .readyToRelaunch(version: v); relaunch(reply); return }
        readyReply = reply
        phase = .readyToRelaunch(version: v)
    }

    fileprivate func installing() { if let v = foundVersion { phase = .installing(version: v) } }

    fileprivate func dismissed() {
        foundReply = nil; readyReply = nil; installRequested = false; cancelDownloadHandler = nil; downloadText = nil
        phase = .current
    }

    fileprivate func noteChecked() {
        lastCheck = Date()
        UserDefaults.standard.set(lastCheck, forKey: Keys.lastCheck)
    }

    // MARK: Перевірка модулів

    private func checkModules(version v: String, build: String) {
        let model = AppModel.shared
        let modules = model.enabledModules
        rows = modules.map { ModuleRow(id: $0.id, name: $0.name, origin: $0.origin == "template" ? "шаблон" : "агент", result: nil) }
        phase = .checkingModules(version: v, done: 0, total: modules.count)
        let root = model.lebase.root.appendingPathComponent(".lebase/modules")
        let folders = Dictionary(uniqueKeysWithValues: model.modules.compactMap { e in e.manifest.map { ($0.id, e.folder) } })
        let feed = feedURL
        checkTask?.cancel()
        checkTask = Task { [weak self] in
            let release = await Self.fetchRelease(feed: feed, version: v, build: build)
            guard let self, !Task.isCancelled else { return }
            self.release = release
            // MAIN-11c: критичне — лише з підписаного опису; «вручну» і не критичне — відпускаємо мовчки.
            self.critical = release.isCritical ? (v, release.reason) : nil
            if self.probeOnly {
                self.probeOnly = false
                if !release.isCritical { self.foundReply?(.dismiss); self.foundReply = nil; self.phase = .current; return }
            }
            for (i, m) in modules.enumerated() {
                let folder = root.appendingPathComponent(folders[m.id] ?? m.id)
                let result = await Task.detached(priority: .utility) {
                    UpdateCompat.check(manifest: m, code: Self.moduleCode(folder), release: release)
                }.value
                guard !Task.isCancelled else { return }
                // Пауза між модулями — щоб прогрес «3 з 5» було видно, а не лише фінал.
                try? await Task.sleep(nanoseconds: 250_000_000)
                self.rows[i].result = result
                self.phase = .checkingModules(version: v, done: i + 1, total: modules.count)
            }
            let adapt = self.rows.filter { $0.result?.isCompatible == false }.count
            self.phase = .available(version: v, modules: modules.count, adapt: adapt)
            self.reschedule()
        }
    }

    /// Нема опису релізу (мережа, старий appcast) — вважаємо, що API модулів не мінявся: перевіряється лише `apiVersion`.
    private nonisolated static func fetchRelease(feed: URL?, version: String, build: String) async -> UpdateRelease {
        let fallback = UpdateRelease(version: version, build: build, moduleApi: ModuleAPI.version)
        guard let feed else { return fallback }
        var req = URLRequest(url: UpdateRelease.url(feed: feed, build: build), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.setValue("Lebase", forHTTPHeaderField: "User-Agent")
        var sreq = URLRequest(url: UpdateRelease.signatureURL(feed: feed, build: build), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        sreq.setValue("Lebase", forHTTPHeaderField: "User-Agent")
        // Без підпису чи з чужим — як без опису: файл з Pages сам по собі нічому не довіряє.
        guard let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String,
              let (data, resp) = try? await URLSession.shared.data(for: req), (resp as? HTTPURLResponse)?.statusCode == 200,
              let (sdata, sresp) = try? await URLSession.shared.data(for: sreq), (sresp as? HTTPURLResponse)?.statusCode == 200,
              let r = UpdateRelease.verified(data, signature: String(decoding: sdata, as: UTF8.self), publicKey: key,
                                             version: version, build: build) else { return fallback }
        return r
    }

    /// Маніфест, HTML і JS модуля одним текстом (до 2 МБ) — у них шукаються зламані виклики API.
    private nonisolated static func moduleCode(_ folder: URL) -> String {
        let fm = FileManager.default
        guard let e = fm.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isSymbolicLinkKey],
                                    options: [.skipsHiddenFiles]) else { return "" }
        var out = "", total = 0
        for case let url as URL in e {
            let rel = url.path.dropFirst(folder.path.count)
            if rel.hasPrefix("/data/") || rel.hasPrefix("/refs/") { e.skipDescendants(); continue }
            guard ["json", "html", "js", "css"].contains(url.pathExtension.lowercased()),
                  (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true,
                  let s = try? String(contentsOf: url, encoding: .utf8) else { continue }
            total += s.utf8.count
            if total > 2_000_000 { break }
            out += s + "\n"
        }
        return out
    }
}

extension Updater: SPUUpdaterDelegate {
    nonisolated func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        MainActor.assumeIsolated { channel.sparkleChannels }
    }

    // Фонова перевірка без нової версії до драйвера не доходить — «Остання перевірка» ставимо тут.
    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: (any Error)?) {
        MainActor.assumeIsolated {
            noteChecked()
            if phase == .checking { phase = .current }
        }
    }
}

/// Кроки Sparkle → `Updater`. Sparkle викликає драйвер на головному потоці.
final class LebaseUserDriver: NSObject, SPUUserDriver {
    weak var owner: Updater?
    init(owner: Updater) { self.owner = owner }

    private func main(_ f: @MainActor (Updater) -> Void) { MainActor.assumeIsolated { if let o = owner { f(o) } } }

    // Дозвіл на автоперевірку не питаємо: режим — у Налаштування → Оновлення.
    func show(_ request: SPUUpdatePermissionRequest, reply: @escaping (SUUpdatePermissionResponse) -> Void) {
        reply(SUUpdatePermissionResponse(automaticUpdateChecks: true, sendSystemProfile: false))
    }
    func showUserInitiatedUpdateCheck(cancellation: @escaping () -> Void) {}
    func showUpdateFound(with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void) {
        main { $0.found(appcastItem, state: state, reply: reply) }
    }
    func showUpdateReleaseNotes(with downloadData: SPUDownloadData) {}
    func showUpdateReleaseNotesFailedToDownloadWithError(_ error: any Error) {}
    func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        main { $0.notFound() }; acknowledgement()
    }
    func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        main { $0.failed(error) }; acknowledgement()
    }
    func showDownloadInitiated(cancellation: @escaping () -> Void) { main { $0.downloadStarted(cancel: cancellation) } }
    func showDownloadDidReceiveExpectedContentLength(_ expectedContentLength: UInt64) { main { $0.expectLength(expectedContentLength) } }
    func showDownloadDidReceiveData(ofLength length: UInt64) { main { $0.receive(length) } }
    func showDownloadDidStartExtractingUpdate() {}
    func showExtractionReceivedProgress(_ progress: Double) {}
    func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) { main { $0.ready(reply) } }
    func showInstallingUpdate(withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void) {
        main { $0.installing() }
    }
    func showUpdateInstalledAndRelaunched(_ relaunched: Bool, acknowledgement: @escaping () -> Void) { acknowledgement() }
    func showUpdateInFocus() { MainActor.assumeIsolated { SettingsOpener.open(section: .updates) } }
    func dismissUpdateInstallation() { main { $0.dismissed() } }
}
