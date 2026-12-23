import Combine
import SwiftUI
import ServiceManagement
import UserNotifications
import ZvodCore

// MARK: - Модель майстра

/// Майстер «Налаштувати Lebase» (макети «Перший запуск: стартовий екран і онбординг»): знайомство → 8 кроків → збірка →
/// фішки → «Сьогодні». Нічого не створюється до «Налаштувати» на кроці «План»; чернетка переживає закриття вікна.
@MainActor
final class OnboardingModel: ObservableObject {
    enum Screen: Equatable { case intro, resume, steps, chat, build, tour, done }
    enum Claude: Equatable { case checking, missing, installing, found(String), loggedIn(String), failed(String) }
    struct BuildItem: Identifiable, Equatable {
        enum State: Equatable { case pending, running, ok(String?), failed(String), skipped }
        let id: String
        let title: String
        var state: State = .pending
    }

    @Published var screen: Screen = .steps
    /// ONB-08a: блок «Як збиратиму» в плані розгорнуто.
    @Published var zvodkaPlanOpen = false
    /// ONB-06a: «Переглянути» файли, схожі на паролі; підтвердження «Перенести в iCloud Drive…».
    @Published var secretsOpen = false
    @Published var confirmICloudMove = false
    @Published var draft = OnboardingDraft() { didSet { save() } }
    /// Крок «Допоможи розробці» є лише в збірці, яка має куди надсилати цифри.
    private let statsStepOn: Void = { OnboardingDraft.statsStep = DevSender.shared.configured }()
    /// Скорочення 30.11: «Що куди йде» на «Джерелах», «Інші способи» на «Базі», «Збір» на «Плані» — згорнуті, поки не розгорнеш.
    @Published var routesOpen = false
    @Published var baseOthersOpen = false
    @Published var claude: Claude = .checking
    /// ONB-00c: «Оновити і продовжити» натиснуто в майстрі / «Продовжити на цій» / помилки Sparkle до натиску / «Ще раз» чекає знахідки.
    @Published var updateStarted = false
    @Published var updateDeclined = false
    var updateFailBase = 0
    @Published var updateRetry = false
    /// ONB-00c (3): після перезапуску на новій версії — рядок «Lebase X — продовжуємо з кроку …» (6 с).
    @Published var resumedVersion: String?
    static let afterUpdateKey = "onboardingAfterUpdate"

    /// Картка оновлення над кроком (ONB-00c).
    var updateCard: OnboardingUpdate.Card? {
        let u = Updater.shared
        return OnboardingUpdate.card(phase: u.phase, started: updateStarted, failed: u.failures > updateFailBase,
                                     declined: updateDeclined, lastVersion: u.phase.version ?? lastUpdateVersion)
    }
    var lastUpdateVersion: String?

    /// «Оновити і продовжити»: майстер відкриється на цьому ж кроці після перезапуску (чернетка вже в UserDefaults).
    func startUpdate() {
        let u = Updater.shared
        guard u.phase.canInstall else { return }
        lastUpdateVersion = u.phase.version
        updateFailBase = u.failures
        updateStarted = true; updateRetry = false
        UserDefaults.standard.set(true, forKey: Self.afterUpdateKey)
        if screen == .resume { screen = .steps }
        u.install()
    }

    /// «Ще раз» після помилки: Sparkle закрив цикл — перевіряю знову і, щойно знайде, ставлю (`updateRetry`).
    func retryUpdate() {
        updateStarted = false; updateRetry = true
        Updater.shared.checkNow()
    }

    /// «Продовжити на <поточна>» / «Скасувати»: до кінця сесії майстра картки немає; оновлення — як звичайно.
    func declineUpdate() {
        if case .downloading? = updateCard { Updater.shared.cancelDownload() }
        updateDeclined = true; updateStarted = false; updateRetry = false
        UserDefaults.standard.removeObject(forKey: Self.afterUpdateKey)
    }
    @Published var suggesting = false
    @Published var suggestError: String?
    /// «Про тебе» від агента (OnbAboutAsk → OnbAboutAnim → OnbAboutFilled): що знайдено на цьому Mac, фаза, помилка.
    enum AboutPhase { case idle, reading, typing, filled }
    @Published var aboutContext: AboutContext?
    @Published var aboutPhase: AboutPhase = .idle
    @Published var aboutShownSources = 0
    @Published var aboutNote: String?
    /// «Заповнити» впав, бо Claude не увійшов: поруч із підказкою — «Увійти».
    @Published var aboutNeedsLogin = false
    static let loginNote = "Claude не увійшов — увійди, і я заповню"
    @Published var newSphere = ""
    /// ONB-04c: тип нової сфери біля поля назви.
    @Published var newSphereKind = "work"
    /// ONB-05a: поповер «Як зберігаються доступи».
    @Published var keychainPopover = false
    /// ONB-08: «+ Попросити свій» — поле опису модуля.
    @Published var askingModule = false
    @Published var askedModule = ""
    /// ONB-08a: агент складає «Свою інструкцію» Збору; `instructionFor` — з якого опису (вдруге для того ж — ні).
    @Published var instructionFilling = false
    /// ONB-05d: агент розкладає джерела; `routedFor` — для якого набору (джерела + сфери), щоб не повторювати.
    @Published var routing = false
    var routedFor: String?
    var instructionFor: String?
    /// На кроці «Про тебе» вибрано «Інше…» — показати поле своєї ролі.
    @Published var otherRole = false
    @Published var keychainMore = false
    /// SET-03e на кроці «Джерела»: вхід у Telegram аркушем.
    @Published var telegramOpen = false
    /// ONB-09: «Пізніше» на смузі «Telegram: увійди…» — до кінця збірки не показувати.
    @Published var telegramLater = false
    /// Крок «Сфери»: прибрані (до «Налаштувати» — лише з плану, «Повернути»), редагування і форма «Додати сферу».
    @Published var removedSpheres: [LebaseConfig.Sphere] = []
    @Published var editingSphere: String?
    @Published var editTitle = ""
    @Published var editAbout = ""
    /// Форма «Нова сфера» (ONB-04a / 04b) — та сама, що в Налаштування → Сфери; тут пише в чернетку.
    let sphereForm = SpheresUIState()
    private var sphereFormSink: AnyCancellable?
    /// Claude Code поставили з майстра (ONB-02a): лишаємо кроки «1 Встановити ✓ · 2 Увійти».
    @Published var installedHere = false
    /// Звідки агент узяв «Про тебе» (ONB-03c, `AboutSuggestion.sources`).
    @Published var aboutUsed: [AboutContext.Source] = []
    /// ONB-09a «Вставити API-ключ» прямо на збірці.
    @Published var buildApiKey = false
    /// Сфери поточної бази, якими заповнено чернетку («Налаштувати з початку»). «З нуля» / «розкажу словами» їх не беруть:
    /// сфери — з того, що людина розкаже про себе.
    var baseSpheres: [LebaseConfig.Sphere] = []
    var baseFocus: String?
    /// «Про тебе» з конфігу бази — «з нуля» його теж не бере.
    var baseAbout = LebaseConfig.About()
    /// Додані руками — «Запропонувати з опису» їх не замінює.
    var manualSpheres: Set<String> = []
    /// Опис, з якого агент востаннє пропонував сфери.
    @Published var suggestedFrom: String?
    @Published var build: [BuildItem] = []
    @Published var tourDone: Set<String> = []
    @Published var tourIndex = 0
    /// «Налаштування розмовою»: ходи, останні питання з варіантами, усе зрозуміле агентом.
    @Published var chatLog: [OnboardingChat.Turn] = [.init(mine: false, text: OnboardingChat.greeting)]
    @Published var chatQuestions: [ModuleChat.Question] = []
    @Published var chatSetup: OnboardingChat.Setup?
    @Published var chatBusy = false
    @Published var chatInput = ""
    /// ONB-12: прикріплений файл до наступного повідомлення (назва, текст).
    @Published var chatAttachment: (name: String, text: String)?
    /// «Що в тебе вже є»: розбір вибраної папки.
    @Published var existing: ExistingNotes?
    /// `onboarding-base.md` (21.11): Time Machine для «Лише цей Mac» — `tmutil` раз за майстер; nil — ще не перевіряли.
    @Published var timeMachine: TimeMachineStatus?
    func checkTimeMachine() {
        guard timeMachine == nil else { return }
        Task.detached {
            let dest = (try? Shell.run(["/usr/bin/tmutil", "destinationinfo"])).map { $0.stdout + $0.stderr } ?? ""
            let last = (try? Shell.run(["/usr/bin/tmutil", "latestbackup"])).map { $0.stdout } ?? ""
            let tm = TimeMachineStatus.parse(destinations: dest, latestbackup: last)
            await MainActor.run { self.timeMachine = tm }
        }
    }
    @Published var analyzing = false

    static let draftKey = "onboardingDraft"
    private var tourObserver: NSObjectProtocol?

    var hasSavedDraft: Bool { UserDefaults.standard.data(forKey: Self.draftKey) != nil }

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.draftKey), let v = try? JSONDecoder().decode(OnboardingDraft.self, from: d) { draft = v }
        if AppModel.shared.lebase.looksValid {
            baseSpheres = AppModel.shared.spheres.filter { !$0.isArchived }
            baseFocus = AppModel.shared.focusProject.normalized.code
            baseAbout = AppModel.shared.config.about ?? .init()
        }
        sphereFormSink = sphereForm.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        checkTimeMachine()   // для «Плану» навіть без заходу на «Базу»
        tourObserver = NotificationCenter.default.addObserver(forName: .lebaseTour, object: nil, queue: .main) { n in
            guard let k = n.object as? String else { return }
            MainActor.assumeIsolated { OnboardingController.shared.model.tourDone.insert(k) }
        }
    }

    private func save() {
        // Після «Далі» на збірці чернетки вже немає; дії на збірці (ONB-09a) її не воскрешають.
        guard !UserDefaults.standard.bool(forKey: OnboardingController.doneKey) else { return }
        if let d = try? JSONEncoder().encode(draft) { UserDefaults.standard.set(d, forKey: Self.draftKey) }
    }

    func clearDraft() { UserDefaults.standard.removeObject(forKey: Self.draftKey) }

    /// «Налаштувати з початку» — з поточними значеннями (базу не чіпаємо).
    func prefillFromApp() {
        let m = AppModel.shared
        var d = OnboardingDraft()
        d.path = m.lebase.looksValid ? .existing : .fresh
        d.about = m.config.about ?? .init()
        d.spheres = m.spheres.filter { !$0.isArchived }
        d.focus = m.focusProject.normalized.code
        baseSpheres = d.spheres; baseFocus = d.focus; baseAbout = d.about
        removedSpheres = []; manualSpheres = []; suggestedFrom = nil
        d.sources = m.config.sources
        if m.lebase.looksValid { d.basePath = m.lebase.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"); d.baseExists = true }
        let sch = m.agent.schedule
        if sch.enabled { d.times = sch.times; d.weekdaysOnly = sch.weekdaysOnly }
        d.nav = m.navStyle.rawValue
        d.theme = AppTheme.current.rawValue
        d.external = m.agent.external.rawValue
        d.dailyLimit = m.agent.dailyLimit
        d.terminal = m.agent.access == .all
        draft = d
    }

    // MARK: Агент

    func checkClaude() {
        guard let path = ClaudeCLI.locate() else { claude = .missing; return }
        AppModel.shared.agent.claudePath = path
        claude = .checking
        Task.detached {
            let v = try? Shell.run([path.path, "--version"])
            let logged = OnboardingModel.authLoggedIn(path)
            let version = v?.stdout.trimmed ?? ""
            await MainActor.run {
                if v?.ok != true { self.claude = .failed("не запускається: \(v?.stderr.trimmed ?? "")") }
                else { self.claude = logged ? .loggedIn(version) : .found(version) }
            }
        }
    }

    /// Офіційний інсталятор Claude Code (без терміналу; ставить у ~/.local/bin).
    func installClaude(then done: (() -> Void)? = nil) {
        claude = .installing
        Task.detached {
            let r = try? Shell.run(["/bin/bash", "-c", "curl -fsSL https://claude.ai/install.sh | bash"])
            await MainActor.run {
                if ClaudeCLI.locate() != nil { self.installedHere = true; self.checkClaude() }
                else { self.claude = .failed((r?.stderr.trimmed).flatMap { $0.isEmpty ? nil : String($0.suffix(200)) } ?? "інсталятор не спрацював") }
                done?()
            }
        }
    }

    /// Ручна інструкція встановлення Claude Code (ONB-09a «Інструкція вручну»).
    static let claudeSetupURL = URL(string: "https://docs.claude.com/en/docs/claude-code/setup")!

    func login() {
        PauseBanner.openLoginCommand("claude auth login")
        watchLogin()
    }

    private var loginWatch: Task<Void, Never>?

    /// Після «Увійти» вхід перевіряємо самі — кожні 3 с до 2 хв: людина повертається з браузера, а не шукає «Перевірити».
    func watchLogin() {
        loginWatch?.cancel()
        guard let path = AppModel.shared.agent.claudePath ?? ClaudeCLI.locate() else { return }
        loginWatch = Task { @MainActor in
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                guard await Task.detached(operation: { OnboardingModel.authLoggedIn(path) }).value else { continue }
                if case .found(let v) = self.claude { self.claude = .loggedIn(v) } else { self.checkClaude() }
                if self.aboutNeedsLogin { self.aboutNeedsLogin = false; self.aboutNote = nil }
                return
            }
        }
    }

    /// `claude auth status` → увійдено (типовий профіль — той, куди веде «Увійти» майстра).
    nonisolated static func authLoggedIn(_ path: URL) -> Bool {
        guard let a = try? Shell.run([path.path, "auth", "status"]),
              let obj = try? JSONSerialization.jsonObject(with: Data(a.stdout.utf8)) as? [String: Any] else { return false }
        return obj["loggedIn"] as? Bool == true
    }

    var agentReady: Bool {
        switch claude { case .found, .loggedIn: return true; default: return AppModel.shared.agent.useApiKey }
    }

    // MARK: Сфери від агента

    /// `claude -p` з описом → JSON зі сферами (і ролю, фокусом, ритмом для «розкажу словами»).
    func suggest(from text: String, thenPlan: Bool = false) {
        guard let claude = AppModel.shared.agent.claudePath ?? ClaudeCLI.locate() else { suggestError = "Агента не підключено — додай сфери вручну"; return }
        let prompt = AgentSetupSuggestion.prompt(description: text, role: draft.about.role)
        suggesting = true; suggestError = nil
        let cwd = FileManager.default.homeDirectoryForCurrentUser
        let privateRoot = draft.expandedBasePath   // cwd — домівка, тож приватну зону бази забороняємо абсолютним шляхом
        let env = AppModel.shared.agent.cliEnv   // той самий профіль Claude, що в агента
        Task.detached {
            let r = try? Shell.run([claude.path, "-p", prompt, "--output-format", "text"] + AgentAccess.textOnlyArgs(root: privateRoot), cwd: cwd, env: env)
            let s = AgentSetupSuggestion.parse(r?.stdout ?? "")
            let login = r.map { AgentLimit.needsLogin(stdout: $0.stdout, stderr: $0.stderr) } ?? false
            await MainActor.run {
                self.suggesting = false
                if login { self.suggestError = "Claude не увійшов — увійди на кроці «Агент» або додай сфери вручну"; return }
                guard let s else { self.suggestError = "Агент не відповів як треба — додай сфери вручну або спробуй ще раз"; return }
                var d = self.draft
                if d.about.role?.isEmpty ?? true { d.about.role = s.role }
                if d.about.text?.isEmpty ?? true { d.about.text = text }
                // Замінюємо запропоноване раніше і старі сфери бази; лишаються лише додані руками.
                let made = s.makeSpheres()
                let keep = d.spheres.filter { sp in self.manualSpheres.contains(sp.code) && !made.contains { $0.code == sp.code } }
                d.spheres = made + keep
                self.removedSpheres = []
                self.suggestedFrom = text.trimmed
                if let f = s.focus { d.focus = d.spheres.first { $0.title == f }?.code ?? d.spheres.first?.code }
                else if !d.spheres.contains(where: { $0.code == d.focus }) { d.focus = d.spheres.first?.code }
                if let t = s.times, !t.isEmpty { d.times = t }
                if thenPlan { d.step = 7 }
                self.draft = d
                if thenPlan { self.screen = .steps }
            }
        }
    }

    /// ONB-08a: заповнити «Свою інструкцію» агентом, якщо вона порожня і про людину щось відомо. Один раз на опис.
    func fillZvodkaInstruction() {
        let about = (draft.about.text ?? "").trimmed
        guard (draft.zvodkaInstruction ?? "").trimmed.isEmpty, !about.isEmpty, instructionFor != about, !instructionFilling,
              let claude = AppModel.shared.agent.claudePath ?? ClaudeCLI.locate() else { return }
        instructionFor = about
        let prompt = ZvodkaInstructionSuggestion.prompt(role: draft.about.role, about: about, spheres: draft.spheres.filter { !$0.isArchived }.map(\.title),
                                                        sources: draft.sources.filter(\.enabled).map(\.name) + (draft.connectLater ?? []))
        instructionFilling = true
        let cwd = FileManager.default.homeDirectoryForCurrentUser
        let privateRoot = draft.expandedBasePath
        let env = AppModel.shared.agent.cliEnv   // той самий профіль Claude, що в агента
        Task.detached {
            let r = try? Shell.run([claude.path, "-p", prompt, "--output-format", "text"] + AgentAccess.textOnlyArgs(root: privateRoot), cwd: cwd, env: env)
            let lines = ZvodkaInstructionSuggestion.parse(r?.stdout ?? "")
            await MainActor.run {
                self.instructionFilling = false
                // Людина вже щось написала, поки агент думав, — не перетираємо.
                if let lines, (self.draft.zvodkaInstruction ?? "").trimmed.isEmpty { self.draft.zvodkaInstruction = lines.joined(separator: "\n") }
            }
        }
    }

    /// ONB-05d: агент розкладає по сферах джерела, яких людина ще не чіпала; розкладені — з міткою «агент».
    func routeSources(_ servers: [McpServer]) {
        let untouched = servers.filter { s in !draft.sources.contains { $0.name == s.name } }
        let spheres = draft.spheres.filter { !$0.isArchived }
        let sig = untouched.map(\.name).sorted().joined(separator: ",") + "|" + spheres.map(\.code).joined(separator: ",")
        guard !untouched.isEmpty, spheres.count > 1, routedFor != sig, !routing,
              let claude = AppModel.shared.agent.claudePath ?? ClaudeCLI.locate() else { return }
        routedFor = sig
        let prompt = SourceRoutingSuggestion.prompt(about: (draft.about.text ?? "").trimmed, sources: untouched.map { ($0.name, $0.guessedRole) },
                                                    spheres: spheres.map { ($0.title, $0.about) })
        routing = true
        let cwd = FileManager.default.homeDirectoryForCurrentUser, privateRoot = draft.expandedBasePath
        let names = untouched.map(\.name)
        let env = AppModel.shared.agent.cliEnv   // той самий профіль Claude, що в агента
        Task.detached {
            let r = try? Shell.run([claude.path, "-p", prompt, "--output-format", "text"] + AgentAccess.textOnlyArgs(root: privateRoot), cwd: cwd, env: env)
            await MainActor.run {
                self.routing = false
                guard let map = SourceRoutingSuggestion.parse(r?.stdout ?? "", sources: names, spheres: spheres) else { return }
                var d = self.draft
                for srv in untouched {
                    guard let code = map[srv.name], !d.sources.contains(where: { $0.name == srv.name }) else { continue }   // людина встигла сама
                    d.sources.append(.init(name: srv.name, role: srv.guessedRole, spheres: code.map { [$0] } ?? [],
                                           enabled: SourcesSettings.collectRoles.contains(srv.guessedRole)))
                    d.agentRouted = (d.agentRouted ?? []) + [srv.name]
                }
                self.draft = d
            }
        }
    }

    /// Профілі Claude Code на цьому Mac: ~/.claude, ~/.claude-* (cc-work тощо) і профілі сфер з налаштувань.
    static func claudeProfiles() -> [URL] {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let fm = FileManager.default
        var out: [URL] = []
        if let env = ProcessInfo.processInfo.environment["CLAUDE_CONFIG_DIR"] { out.append(URL(fileURLWithPath: (env as NSString).expandingTildeInPath)) }
        for name in ((try? fm.contentsOfDirectory(atPath: home.path)) ?? []).sorted() where name == ".claude" || name.hasPrefix(".claude-") {
            let u = home.appendingPathComponent(name)
            if fm.fileExists(atPath: u.appendingPathComponent("history.jsonl").path) || fm.fileExists(atPath: u.appendingPathComponent("CLAUDE.md").path) { out.append(u) }
        }
        for d in AppModel.shared.agent.configDirs.values { out.append(URL(fileURLWithPath: (d as NSString).expandingTildeInPath)) }
        return out
    }

    /// Що вже відомо на цьому Mac — для підпису «знайшов про тебе: …» (без агента, локально).
    func loadAboutContext() {
        guard aboutContext == nil else { return }
        let readme: URL? = draft.path == .existing && draft.baseExists ? URL(fileURLWithPath: draft.expandedBasePath).appendingPathComponent("README.md") : nil
        let dirs = Self.claudeProfiles()
        Task.detached {
            let c = AboutContext.gather(dirs: dirs, readme: readme)
            await MainActor.run { self.aboutContext = c }
        }
    }

    /// «Заповнити з того, що знає агент»: ролі, опис і мова — чернетка, яку людина править.
    func suggestAbout() {
        guard let claude = AppModel.shared.agent.claudePath ?? ClaudeCLI.locate() else { aboutNote = "Агента не підключено — напиши кілька слів сам"; return }
        guard let ctx = aboutContext, !ctx.isEmpty else { aboutNote = "Claude Code поки нічого про тебе не знає — напиши кілька слів сам"; return }
        // Вхід ще не підтверджено — не граємо «Агент читає…», щоб потім не лишити поле порожнім.
        if case .found = self.claude, !AppModel.shared.agent.useApiKey, AppModel.shared.agent.activeAppProfile == nil {
            aboutNeedsLogin = true; aboutNote = Self.loginNote; return
        }
        aboutPhase = .reading; aboutNote = nil; aboutNeedsLogin = false; aboutShownSources = 0
        Task { @MainActor in
            for k in 1...max(1, ctx.sources.count) {
                try? await Task.sleep(nanoseconds: 450_000_000)
                guard self.aboutPhase == .reading else { return }
                withAnimation(.easeOut(duration: 0.25)) { self.aboutShownSources = k }
            }
        }
        let prompt = AboutSuggestion.prompt(ctx, roles: OnboardingView.roles)
        let cwd = FileManager.default.homeDirectoryForCurrentUser
        let privateRoot = draft.expandedBasePath   // cwd — домівка, тож приватну зону бази забороняємо абсолютним шляхом
        let env = AppModel.shared.agent.cliEnv   // той самий профіль Claude, що в агента
        Task.detached {
            let r = try? Shell.run([claude.path, "-p", prompt, "--output-format", "text"] + AgentAccess.textOnlyArgs(root: privateRoot), cwd: cwd, env: env)
            let s = AboutSuggestion.parse(r?.stdout ?? "")
            let login = r.map { AgentLimit.needsLogin(stdout: $0.stdout, stderr: $0.stderr) } ?? false
            await MainActor.run { self.applyAbout(s, needsLogin: login) }
        }
    }

    private func applyAbout(_ s: AboutSuggestion?, needsLogin: Bool = false) {
        if needsLogin { aboutPhase = .idle; aboutNeedsLogin = true; aboutNote = Self.loginNote; return }
        guard let s else { aboutPhase = .idle; aboutNote = "Агент не відповів як треба — спробуй ще раз або напиши сам"; return }
        guard let text = s.text else { aboutPhase = .idle; aboutNote = "Агент не знайшов про тебе нічого певного — напиши кілька слів сам"; return }
        if let roles = s.roles {
            draft.about.role = roles.joined(separator: ", ")
            otherRole = roles.contains { !OnboardingView.roles.contains($0) }
        }
        if let l = s.language { draft.about.language = l == "uk" ? nil : l }
        if let f = s.formal { draft.about.formal = f }
        aboutUsed = aboutContext.map { s.usedSources(in: $0) } ?? []
        aboutPhase = .typing
        Task { @MainActor in
            if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { self.draft.about.text = text }
            else {
                let words = text.split(separator: " ", omittingEmptySubsequences: false)
                for k in 1...words.count {
                    guard self.aboutPhase == .typing else { return }
                    self.draft.about.text = words.prefix(k).joined(separator: " ")
                    try? await Task.sleep(nanoseconds: 35_000_000)
                }
            }
            self.aboutPhase = .filled
        }
    }

    func clearAbout() {
        aboutPhase = .idle; aboutNote = nil
        draft.about.text = nil
    }

    // MARK: Розмова

    /// ONB-12 «Прикріпити файл»: текстовий файл (нотатки, експорт, опис команди) — агенту разом з повідомленням.
    func attachToChat() {
        let p = NSOpenPanel()
        p.canChooseFiles = true; p.canChooseDirectories = false; p.allowedContentTypes = [.plainText, .text, .json, .commaSeparatedText]
        p.prompt = "Прикріпити"; p.message = "Текстовий файл: нотатки, експорт задач, опис команди — агент візьме з нього, що стосується налаштувань"
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url, let s = try? String(contentsOf: u, encoding: .utf8) else { return }
        chatAttachment = (u.lastPathComponent, s)
    }

    func sendChat(_ text: String) {
        var t = text.trimmed
        if let a = chatAttachment {
            if t.isEmpty { t = "Ось мій файл «\(a.name)» — подивись, що звідти взяти в налаштування." }
            t = OnboardingChat.withAttachment(t, name: a.name, content: a.text)
            chatAttachment = nil
        }
        guard !t.isEmpty, !chatBusy else { return }
        guard let claude = AppModel.shared.agent.claudePath ?? ClaudeCLI.locate() else { suggestError = "Агента не підключено — заповни кроки вручну"; return }
        chatLog.append(.init(mine: true, text: t))
        chatInput = ""; chatQuestions = []; chatBusy = true; suggestError = nil
        if draft.about.text?.isEmpty ?? true { draft.about.text = OnboardingChat.display(t).text }
        let prompt = OnboardingChat.prompt(history: chatLog)
        let cwd = FileManager.default.homeDirectoryForCurrentUser
        let privateRoot = draft.expandedBasePath   // cwd — домівка, тож приватну зону бази забороняємо абсолютним шляхом
        let env = AppModel.shared.agent.cliEnv   // той самий профіль Claude, що в агента
        Task.detached {
            let r = try? Shell.run([claude.path, "-p", prompt, "--output-format", "text"] + AgentAccess.textOnlyArgs(root: privateRoot), cwd: cwd, env: env)
            let reply = OnboardingChat.parse(r?.stdout ?? "")
            let login = r.map { AgentLimit.needsLogin(stdout: $0.stdout, stderr: $0.stderr) } ?? false
            await MainActor.run {
                self.chatBusy = false
                if login { self.suggestError = "Claude не увійшов — увійди на кроці «Агент» або перейди до кроків"; return }
                guard r?.ok == true, !reply.body.isEmpty || reply.setup != nil else {
                    self.suggestError = "Агент не відповів — спробуй ще раз або перейди до кроків"; return
                }
                self.chatLog.append(.init(mine: false, text: reply.body))
                self.chatQuestions = reply.questions
                if let s = reply.setup {
                    self.chatSetup = s
                    var d = self.draft
                    OnboardingChat.apply(s, to: &d)
                    self.draft = d
                }
            }
        }
    }

    // MARK: Що вже є

    // MARK: Вивчити агентом (крок «База», 21.11)

    @Published var studying = false
    @Published var studyError: String?
    private var studyProcess: Process?

    /// `claude -p` у папці: лише читання, `--max-budget-usd`, без MCP, без файлів-секретів; Sonnet.
    func startStudy() {
        guard !studying, let claude = AppModel.shared.agent.claudePath else { return }
        let root = draft.expandedBasePath
        let deny = ExistingStudy.denyRules(secrets: existing?.secrets ?? [], root: root) { self.draft.secretAction($0) }
        let args = ["-p", ExistingStudy.prompt(kind: existing?.kind ?? "Markdown"), "--output-format", "text",
                    "--max-budget-usd", String(format: "%.2f", ExistingStudy.budgetUSD), "--model", AgentModelRoute.light]
            + AgentAccess.readOnly.cliArgs(root: root, extraDeny: deny) + ["--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#]
        let p = Process()
        p.executableURL = claude
        p.arguments = args
        p.currentDirectoryURL = URL(fileURLWithPath: root)
        var env = ProcessInfo.processInfo.environment
        env["CLAUDECODE"] = nil
        for (k, v) in AppModel.shared.agent.cliEnv { env[k] = v }
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out; p.standardError = err
        studying = true; studyError = nil
        studyProcess = p
        p.terminationHandler = { [weak self] proc in
            let o = String(data: out.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let e = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            let cancelled = proc.terminationReason == .uncaughtSignal
            Task { @MainActor in
                guard let self else { return }
                self.studying = false; self.studyProcess = nil
                if cancelled { return }
                if let s = ExistingStudy.parse(o) { self.draft.existingStudy = s }
                else {
                    let budget = (o + e).lowercased().contains("budget")
                    self.studyError = budget ? "Бюджет \(String(format: "$%.2f", ExistingStudy.budgetUSD).replacingOccurrences(of: ".", with: ",")) вичерпано раніше, ніж агент дописав — на збірці він довивчить сам"
                                             : "Агент не відповів — на збірці він вивчить папку сам"
                }
            }
        }
        do { try p.run() } catch { studying = false; studyProcess = nil; studyError = error.localizedDescription }
    }

    func cancelStudy() { studyProcess?.terminate(); studyProcess = nil; studying = false }

    func analyze(_ path: String) {
        let url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
        analyzing = true; existing = nil; draft.existingStudy = nil; studyError = nil
        Task.detached {
            var found = ExistingNotes.analyze(url)
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path),
               let r = try? Shell.run(["git", "remote", "get-url", "origin"], cwd: url), r.ok, !r.stdout.trimmed.isEmpty {
                found.remote = r.stdout.trimmed
            }
            if FileManager.default.fileExists(atPath: url.appendingPathComponent(".git").path),
               let st = try? Shell.run(["git", "status", "--porcelain"], cwd: url), st.ok {
                found.dirty = st.stdout.split(separator: "\n").filter { !$0.hasPrefix("??") && !$0.isEmpty }.count
            }
            let a = found
            await MainActor.run {
                self.analyzing = false; self.existing = a
                // Вибрана папка — не поточна база аппки: її сфери в чернетці чужі (ONB-04 показував сфери старої бази).
                if url.standardizedFileURL.path != AppModel.shared.lebase.root.standardizedFileURL.path { self.forgetAppBaseSpheres() }
                // ONB-06b: готова база Lebase — сфери, джерела, «Про тебе» з її налаштувань (перемикач, типово так);
                // з remote — «Приватний GitHub», лишаю як є; папка в iCloud — «вже в iCloud».
                if a.isLebase, self.draft.adoptSettings != false { self.adoptBaseSettings(true) }
                if let r = a.remote {
                    // ONB-06f: remote на GitHub — «Приватний GitHub» з міткою; чужий — лишаю як є.
                    self.draft.sync = BaseSync.githubRepo(remote: r) != nil ? .github : .mac
                    if let gh = BaseSync.githubRepo(remote: r) { self.draft.githubRepo = gh }
                    self.draft.syncChosen = true; self.draft.moveToICloud = nil
                }
                else if a.cloud == "iCloud" { self.draft.sync = .icloud; self.draft.syncChosen = true; self.draft.moveToICloud = nil }
                else if self.draft.sync == .icloud, self.draft.moveToICloud != true { self.draft.sync = .mac }
                if !a.isLebase, self.draft.existingMode == nil { self.draft.existingMode = "adapt" }
                if a.isLebase { self.draft.existingMode = nil }
            }
        }
    }

    /// Сфери, підставлені з поточної бази аппки (`init` / «Налаштувати з початку»), — геть з чернетки, коли базою вибрано
    /// іншу папку; додані руками лишаються. База Lebase у вибраній папці далі дає свої через `adoptBaseSettings`.
    func forgetAppBaseSpheres() {
        let base = Set(baseSpheres.map(\.code))
        guard !base.isEmpty else { return }
        draft.spheres.removeAll { base.contains($0.code) && !manualSpheres.contains($0.code) }
        removedSpheres.removeAll { base.contains($0.code) }
        if !draft.spheres.contains(where: { $0.code == draft.focus }) { draft.focus = draft.spheres.first?.code }
        baseSpheres = []; baseFocus = nil
    }

    /// ONB-06b «Підхопити налаштування з бази»: увімкнено — сфери, джерела, «Про тебе» і фокус з `.lebase/config.json`
    /// вибраної бази; вимкнено — сфери й джерела, взяті звідти, прибираються з чернетки (вибереш на кроках самі).
    func adoptBaseSettings(_ on: Bool) {
        draft.adoptSettings = on
        let url = URL(fileURLWithPath: draft.expandedBasePath).appendingPathComponent(".lebase/config.json")
        guard let data = try? Data(contentsOf: url), let c = try? JSONDecoder().decode(LebaseConfig.self, from: data) else { return }
        let spheres = c.spheres.filter { !$0.isArchived }
        if on {
            draft.spheres = spheres
            draft.sources = c.sources
            if let a = c.about { draft.about = a }
            if draft.focus == nil || !spheres.contains(where: { $0.code == draft.focus }) { draft.focus = spheres.first?.code }
            baseSpheres = spheres; baseFocus = draft.focus; baseAbout = draft.about
        } else {
            let codes = Set(spheres.map(\.code)), names = Set(c.sources.map(\.name))
            draft.spheres.removeAll { codes.contains($0.code) }
            draft.sources.removeAll { names.contains($0.name) }
            if let f = draft.focus, codes.contains(f) { draft.focus = draft.spheres.first?.code }
        }
    }

    /// ONB-06g: скільки всередині кожного вибраного експорту (шлях → число) — для чипа; рахується у фоні.
    @Published var importCounts: [String: Int] = [:]
    /// Відкритий поповер «як отримати експорт».
    @Published var importPopover: ImportKind?
    /// ONB-06f: розгорнуто «Як зробити вручну» в рядку iCloud.
    @Published var iCloudHowTo = false

    /// «Що ще перенести»: системний вибір за типом (Takeout / Notion zip / папка) → чип із кількістю.
    func addImport(_ kind: ImportKind) {
        importPopover = nil
        guard let u = ImportPicker.choose(kind) else { return }
        guard !(draft.imports ?? []).contains(u.path) else { return }
        draft.imports = (draft.imports ?? []) + [u.path]
        var k = draft.importKinds ?? [:]; k[u.path] = kind.rawValue; draft.importKinds = k
        draft.importReminders?.removeAll { $0 == kind.rawValue }
        countImport(u.path, kind)
    }

    func countImport(_ path: String, _ kind: ImportKind) {
        guard importCounts[path] == nil else { return }
        Task.detached(priority: .utility) {
            let n = ImportCount.count(at: path, kind: kind)
            await MainActor.run { if let n { self.importCounts[path] = n } }
        }
    }

    /// «Ще не маю — нагадати»: пунктирний чип, після збірки — пункт першого тижня.
    func remindImport(_ kind: ImportKind) {
        importPopover = nil
        guard !(draft.importReminders ?? []).contains(kind.rawValue) else { return }
        draft.importReminders = (draft.importReminders ?? []) + [kind.rawValue]
    }

    func removeImport(_ path: String) {
        draft.imports?.removeAll { $0 == path }
        draft.importKinds?[path] = nil
    }

    /// Для рядка збірки: «Google Keep, Папка F, Google Tasks (нагадати)».
    var importTitles: [String] {
        (draft.imports ?? []).map { p in (ImportKind(rawValue: draft.importKinds?[p] ?? "") ?? .folder).chipTitle(path: p) }
            + (draft.importReminders ?? []).compactMap { ImportKind(rawValue: $0).map { "\($0.title) (нагадати)" } }
    }

    func addSphere(_ title: String, kind: String = "work") {
        let t = title.trimmed
        let code = Slug.make(t, maxLength: 24)
        guard !t.isEmpty, !code.isEmpty, !draft.spheres.contains(where: { $0.code == code }) else { return }
        draft.spheres.append(.init(code: code, title: t, kind: kind, color: LebaseConfig.palette[draft.spheres.count % LebaseConfig.palette.count]))
        manualSpheres.insert(code)
        if draft.focus == nil { draft.focus = code }
    }

    /// Форма «Нова сфера» → чернетка (у базу — лише на «Налаштувати»).
    var sphereFormColor: String { LebaseConfig.palette[draft.spheres.count % LebaseConfig.palette.count] }

    func addSphereFromForm() {
        let f = sphereForm
        let taken = Set(baseSpheres.map(\.code) + removedSpheres.map(\.code))
        guard let code = draft.addSphere(title: f.newTitle, kind: f.newKind, color: f.newColor ?? sphereFormColor, about: f.newAbout,
                                         sources: Array(f.newSources), focus: f.newFocus, taken: taken, routes: f.newRoutes) else { return }
        manualSpheres.insert(code)
        f.resetNew()
    }

    /// «Про тебе» з того, що знає агент, — і для майстра, і для Налаштування → Загальне: контекст з цього Mac,
    /// `claude -p` у режимі plan з забороною приватного. Нічого не пише.
    nonisolated static func fetchAbout(claude: URL, dirs: [URL], readme: URL?, privateRoot: String, roles: [String], existing: String? = nil,
                                       env: [String: String] = [:]) async -> (AboutContext, AboutSuggestion?, needsLogin: Bool) {
        let ctx = AboutContext.gather(dirs: dirs, readme: readme)
        guard !ctx.isEmpty else { return (ctx, nil, false) }
        let prompt = AboutSuggestion.prompt(ctx, roles: roles, existing: existing)
        let r = try? Shell.run([claude.path, "-p", prompt, "--output-format", "text"] + AgentAccess.textOnlyArgs(root: privateRoot),
                               cwd: FileManager.default.homeDirectoryForCurrentUser, env: env)
        return (ctx, AboutSuggestion.parse(r?.stdout ?? ""), r.map { AgentLimit.needsLogin(stdout: $0.stdout, stderr: $0.stderr) } ?? false)
    }

    /// Нова база замість наявної (крок «База» → «Нова» або «Почати з нуля» на «Старті»).
    func switchToNewBase() {
        draft.baseExists = false
        draft.basePath = draft.sync == .icloud ? OnboardingDraft.icloudBase : "~/lebase"
        if draft.sync == .github, existing?.remote != nil { draft.sync = .mac }
        draft.moveToICloud = nil
        if draft.adoptSettings != false, existing?.isLebase == true { adoptBaseSettings(false); draft.adoptSettings = nil }
    }

    /// Наявна папка як база: розібрати, що в ній.
    func useExistingFolder(_ path: String) {
        draft.basePath = path
        draft.baseExists = true
        draft.moveToICloud = nil
        analyze(path)
    }

    /// Вибір на кроці «Старт»: «з нуля» і «розкажу словами» — без сфер і «Про тебе» старої бази; «вже є нотатки» — повертає їх.
    func choosePath(_ p: OnboardingDraft.Path) {
        draft.path = p
        let base = Set(baseSpheres.map(\.code))
        if p == .existing {
            if draft.spheres.allSatisfy({ manualSpheres.contains($0.code) }) {
                draft.spheres = baseSpheres + draft.spheres.filter { !base.contains($0.code) }
                if draft.focus == nil { draft.focus = baseFocus }
            }
            if (draft.about.text ?? "").trimmed.isEmpty { draft.about.text = baseAbout.text }
            if (draft.about.role ?? "").isEmpty { draft.about.role = baseAbout.role }
        } else {
            // Опис і роль старої бази — геть; написане вже тут (інше, ніж у базі) лишається.
            if draft.about.text == baseAbout.text { draft.about.text = nil }
            if draft.about.role == baseAbout.role { draft.about.role = nil }
            aboutPhase = .idle
            draft.spheres.removeAll { base.contains($0.code) && !manualSpheres.contains($0.code) }
            removedSpheres = []
            if !draft.spheres.contains(where: { $0.code == draft.focus }) { draft.focus = draft.spheres.first?.code }
        }
    }

    /// Крок «Сфери»: опис є, а сфер ще немає — агент пропонує сам.
    func autoSuggestIfNeeded() {
        let text = (draft.about.text ?? "").trimmed
        guard agentReady, draft.path != .existing, !text.isEmpty, !suggesting, suggestError == nil,
              draft.spheres.allSatisfy({ manualSpheres.contains($0.code) }), suggestedFrom != text else { return }
        suggest(from: text)
    }

    // MARK: Збірка

    func startBuild() {
        screen = .build
        // Крок «Допоможи розробці» (скорочення 30.11): вибір — у той самий ключ, що «Ділитися цифрами» в Лабораторії.
        if OnboardingDraft.statsStep, let v = draft.shareStats { UserDefaults.standard.set(v, forKey: "analytics") }
        build = [
            .init(id: "base", title: draft.baseExists ? "Підключаю базу \(draft.basePath)" : "Створюю базу і сфери в \(draft.basePath)"),
            .init(id: "sync", title: syncTitle),
            .init(id: "config", title: "Записую сфери, джерела і «Про тебе»"),
            .init(id: "agent", title: "Налаштовую агента і межі"),
            .init(id: "rhythm", title: "Розклад збору, вигляд, автозапуск"),
            .init(id: "first", title: "Перший збір"),
        ]
        let builtins = draft.builtinModules ?? BuiltinModules.defaults(AppModel.shared.calendar)
        let templates = agentReady ? ModuleTemplates.all.filter { (draft.modules ?? []).contains($0.id) } : []
        let names = BuiltinModules.all.filter { builtins.contains($0.id) }.map(\.name) + templates.map(\.name)
            + (agentReady ? (draft.askedModules ?? []).map { "«\($0)»" } : [])
        if !names.isEmpty {
            build.append(.init(id: "modules", title: "Модулі: \(names.joined(separator: ", "))"))
        }
        if let later = draft.connectLater, !later.isEmpty, agentReady {
            build.append(.init(id: "connect", title: "Джерела через MCP: \(later.joined(separator: ", "))"))
        }
        if existing?.kind == "lebase" { draft.existingMode = nil }   // уже у форматі — вчити нічого
        let hasImports = !(draft.imports ?? []).isEmpty || !(draft.importReminders ?? []).isEmpty
        if draft.baseExists, draft.existingMode != nil || !(existing?.secrets ?? []).isEmpty || hasImports {
            build.insert(.init(id: "existing", title: "Що вже є: \(draft.existingMode == "rebuild" ? "план перебудови" : "вчуся твоєї структури")\(hasImports ? ", імпорт" : "")"), at: 3)
        } else if hasImports {
            // ONB-06g: імпорт і в нову базу (раніше — лише в «Мою папку»).
            build.insert(.init(id: "existing", title: "Імпорт: " + importTitles.joined(separator: ", ")), at: 3)
        }
        runBuild(from: 0)
    }

    var syncTitle: String {
        switch draft.sync {
        case .mac: return "Синхронізація: лише цей Mac (git локально)"
        case .icloud: return "Синхронізація: iCloud Drive"
        case .github: return "Синхронізація: приватний GitHub \(draft.githubRepo)"
        }
    }

    /// Лише цей крок: решта збірки вже йде далі (помилка нікого не чекає), тож повтор не запускає її вдруге.
    func retry(_ id: String) {
        guard let i = build.firstIndex(where: { $0.id == id }) else { return }
        if case .running = build[i].state { return }
        Task { @MainActor in
            set(i, .running)
            set(i, await perform(id))
        }
    }

    func skip(_ id: String) {
        guard let i = build.firstIndex(where: { $0.id == id }) else { return }
        build[i].state = .skipped
    }

    /// `lebase://onboarding/build?errors=1` — вигаданий стан збірки без жодного запису (перевірка вигляду ONB-09 / 09a).
    func debugBuild(errors: Bool) {
        if errors { draft.sync = .github }
        build = [
            .init(id: "base", title: "Створюю базу і сфери в \(draft.basePath)", state: .ok("створено файлів: 12")),
            .init(id: "sync", title: syncTitle, state: errors ? .failed("Вхід скасовано або сплив час. Поки синхронізую лише на цьому Mac — нічого не втрачено.") : .ok(nil)),
            .init(id: "config", title: "Записую сфери, джерела і «Про тебе»", state: .ok(nil)),
            .init(id: "agent", title: "Налаштовую агента і межі", state: errors ? .failed("Claude Code не встановився: потрібен пароль адміністратора Mac або мережа обмежена. Без агента працює все, крім збору й доручень.") : .running),
            .init(id: "rhythm", title: "Розклад збору, вигляд, автозапуск", state: errors ? .ok(nil) : .pending),
            .init(id: "first", title: "Перший збір", state: .pending),
        ]
        screen = .build
    }

    // ONB-09a: свої дії на кожну помилку.

    /// GitHub «Залишити лише Mac»: синхронізація — лише git локально, нічого не втрачено.
    func keepMacOnly() {
        guard let i = build.firstIndex(where: { $0.id == "sync" }) else { return }
        draft.sync = .mac
        build[i] = .init(id: "sync", title: syncTitle, state: .ok("нічого не втрачено — GitHub підключиш у Налаштування → База"))
    }

    /// GitHub «Увійти ще раз»: `gh auth login` у Терміналі, потім сам повторюю крок, щойно вхід є (до ~3 хв).
    func githubLogin() {
        PauseBanner.openLoginCommand("gh auth login")
        guard let gh = Self.ghPath else { return }
        Task { @MainActor in
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard case .failed = self.build.first(where: { $0.id == "sync" })?.state, self.draft.sync == .github else { return }
                let ok = await Task.detached { (try? Shell.run([gh, "auth", "status"]))?.ok ?? false }.value
                if ok { self.retry("sync"); return }
            }
        }
    }

    static var ghPath: String? { Shell.find("gh") }

    /// `onboarding-base.md` «Перевірки на кроці» (21.11): `gh auth status` одразу при виборі GitHub — увійдено як <login>
    /// чи ні; «Увійти» — `gh auth login` у Терміналі, перевіряю сам кожні 3 с (до ~3 хв). nil — ще не перевіряли.
    enum GhAuth: Equatable { case checking, ok(String), loggedOut, missing }
    @Published var ghAuth: GhAuth?
    func checkGhAuth(force: Bool = false) {
        guard force || ghAuth == nil || ghAuth == .loggedOut else { return }
        guard let gh = Self.ghPath else { ghAuth = .missing; return }
        if ghAuth == nil { ghAuth = .checking }
        Task.detached {
            let ok = (try? Shell.run([gh, "auth", "status", "--hostname", "github.com"]))?.ok ?? false
            let login = ok ? (try? Shell.run([gh, "api", "user", "-q", ".login"]))?.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil
            await MainActor.run { self.ghAuth = ok ? .ok(login ?? "GitHub") : .loggedOut }
        }
    }
    func ghLoginFromStep() {
        PauseBanner.openLoginCommand("gh auth login")
        Task { @MainActor in
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard self.draft.sync == .github, self.ghAuth != nil else { return }
                if case .ok = self.ghAuth { return }
                self.checkGhAuth(force: true)
            }
        }
    }

    /// Claude Code «Спробувати ще раз»: інсталятор, потім крок «агент» заново.
    func retryClaudeInstall() {
        installClaude { [weak self] in self?.retry("agent") }
    }

    /// Claude Code «Вставити API-ключ»: ключ перевірено і збережено в Keychain (`ApiKeyEntry`, діє одразу, як і на кроці «Агент»), крок «агент» заново.
    func savedBuildApiKey() {
        buildApiKey = false
        retry("agent")
    }

    private func set(_ i: Int, _ s: BuildItem.State) { build[i].state = s }

    /// Кроки по черзі; помилка не блокує наступні — лишається з «Ще раз» / «Пропустити».
    private func runBuild(from start: Int) {
        Task { @MainActor in
            for i in start..<build.count {
                if case .ok = build[i].state { continue }
                if build[i].state == .skipped { continue }
                set(i, .running)
                try? await Task.sleep(nanoseconds: 250_000_000)
                let r = await perform(build[i].id)
                set(i, r)
                // `onboarding-base.md` «Збірка»: невдалий синк (GitHub / iCloud) не блокує — чекає в menu bar і Налаштування → База.
                if build[i].id == "sync" {
                    if case .failed(let e) = r { AppModel.shared.baseSyncIssue = e } else { AppModel.shared.baseSyncIssue = nil }
                }
            }
        }
    }

    private func perform(_ id: String) async -> BuildItem.State {
        let m = AppModel.shared
        let d = draft
        let root = URL(fileURLWithPath: d.expandedBasePath)
        switch id {
        case "base":
            do {
                let fm = FileManager.default
                try fm.createDirectory(at: root, withIntermediateDirectories: true)
                let lb = Lebase(root: root)
                var created = 0
                // Нова база — з шаблону; існуюча — лише те, чого бракує (tasks.md, index.md…), нічого не перезаписуємо.
                for (path, text) in BaseTemplate.files(spheres: d.spheres, about: d.about) {
                    let u = root.appendingPathComponent(path)
                    guard !fm.fileExists(atPath: u.path) else { continue }
                    if d.baseExists && lb.looksValid { continue }   // наявна база: нічого свого не дописуємо
                    try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try text.write(to: u, atomically: true, encoding: .utf8)
                    created += 1
                }
                if !fm.fileExists(atPath: root.appendingPathComponent(".git").path) {
                    _ = try? Shell.run(["git", "init", "-b", "main"], cwd: root)
                    _ = try? Shell.run(["git", "add", "-A"], cwd: root)
                    // Схожі на паролі (крім «Це не секрет») — не в перший коміт: їх ще перенесе в приватну зону крок «Що вже є» (21.11).
                    let secrets = (d.baseExists ? (existing?.secrets ?? []) : []).filter { d.secretAction($0) != "keep" }
                    if !secrets.isEmpty { _ = try? Shell.run(["git", "reset", "-q", "--"] + secrets, cwd: root) }
                    _ = try? Shell.run(["git", "commit", "-m", d.baseExists ? "lebase: стан папки до Lebase" : "lebase: нова база з шаблону"], cwd: root)
                } else if d.baseExists, d.commitBefore == true {
                    // Згода на кроці «База»: незакомічене — окремим комітом «до Lebase», лише відстежувані файли (нові не додаю).
                    _ = try? Shell.run(["git", "add", "-u"], cwd: root)
                    _ = try? Shell.run(["git", "commit", "-m", "до Lebase"], cwd: root)
                }
                if m.lebase.root.standardizedFileURL != root.standardizedFileURL { m.setLebase(root) } else { m.reload() }
                // Секції — лише справді новим сферам (не тим, що вже є в tasks.md чи projects/).
                let known = m.foundProjectCodes
                for s in d.spheres where !s.isArchived && !known.contains(s.code) { m.addSphereSection(ProjectCode(s.code), title: s.title) }
                return .ok(created > 0 ? "створено файлів: \(created)" : "база вже на місці — нічого не перезаписано")
            } catch { return .failed(error.localizedDescription) }
        case "sync":
            switch d.sync {
            case .icloud where d.moveToICloud == true && d.baseExists && !d.expandedBasePath.contains("Mobile Documents"):
                // ONB-06a «Перенести в iCloud Drive…» (підтверджено на кроці): історію — на цей Mac, папку — в iCloud Drive/Lebase.
                let icloud = BaseSync.iCloudRoot()
                if let b = BaseSync.moveBlocker(toICloud: true, iCloudOn: BaseSync.iCloudAvailable(root: icloud),
                                                privateFiles: BaseSync.privateFileCount(root: root, paths: PrivatePaths.current), busy: false) {
                    return .failed(b + " Поки база лишилась на місці — перенести можна в Налаштування → База.")
                }
                let to = BaseSync.iCloudTarget(root: icloud)
                do {
                    m.flushCommit()
                    try BaseHistory.externalize(root)
                    try FileManager.default.moveItem(at: root, to: to)
                } catch { return .failed("Не вдалося перенести: \(error.localizedDescription). База лишилась на місці.") }
                m.setLebase(to, persist: !CommandLine.arguments.contains("--lebase"))
                draft.basePath = to.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
                return .ok("папка тепер в iCloud Drive — \(to.lastPathComponent); історія змін — на цьому Mac")
            case .mac, .icloud:
                // ST-01d: нова база в iCloud — історію змін одразу на цей Mac, iCloud не має бачити `.git`.
                if d.sync == .icloud { try? BaseHistory.externalize(root) }
                return .ok(d.sync == .icloud && !d.expandedBasePath.contains("Mobile Documents") ? "база не в iCloud Drive — перенеси її туди в Налаштування → База"
                           : d.sync == .icloud ? "історія змін — на цьому Mac" : nil)
            case .github:
                let has = (try? Shell.run(["git", "remote", "get-url", "origin"], cwd: root))?.ok ?? false
                if has { return .ok("remote уже є") }
                if GitHubLogin.preferred {
                    // Без `gh`: REST з токеном входу кодом → origin → push.
                    guard GitHubLogin.hasToken else {
                        return .failed("Не увійдено в GitHub. Поки синхронізую лише на цьому Mac — увійди в Налаштування → База → «Приватний GitHub».")
                    }
                    do {
                        let name = d.githubRepo.split(separator: "/").last.map(String.init) ?? d.githubRepo
                        let repo = try await GitHubLogin.create(name)
                        let r = await Task.detached { () -> ShellResult? in
                            _ = try? Shell.run(["git", "remote", "add", "origin", GitHubDevice.remoteURL(repo)], cwd: root)
                            let branch = (try? Shell.run(["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd: root))?.stdout.trimmed ?? "main"
                            return try? Shell.run(["git", "push", "-u", "origin", "HEAD:\(branch)"], cwd: root)
                        }.value
                        return r?.ok == true ? .ok("приватний репозиторій \(repo) створено")
                            : .failed("Репозиторій \(repo) створено, але відправити не вдалося (\((r?.stderr.trimmed).map { String($0.suffix(120)) } ?? "git не відповів")). Допушу, коли буде мережа.")
                    } catch {
                        return .failed(error.localizedDescription + " Поки синхронізую лише на цьому Mac — нічого не втрачено.")
                    }
                }
                guard let gh = Self.ghPath else {
                    return .failed("GitHub CLI (gh) не знайдено. Поки синхронізую лише на цьому Mac — нічого не втрачено.")
                }
                let r = await Task.detached { try? Shell.run([gh, "repo", "create", d.githubRepo, "--private", "--source", ".", "--push"], cwd: root) }.value
                return r?.ok == true ? .ok("приватний репозиторій створено")
                    : .failed("Вхід скасовано або сплив час (\((r?.stderr.trimmed).map { String($0.suffix(120)) } ?? "gh не відповів")). Поки синхронізую лише на цьому Mac — нічого не втрачено.")
            }
        case "config":
            m.updateConfig { c in
                c.about = d.about.systemPrompt == nil ? c.about : d.about
                for b in d.sources { c.sources.removeAll { $0.name == b.name }; c.sources.append(b) }
                // Сфери — рівно з плану; старі й прибрані — в архів (дані в базі лишаються).
                c.replaceSpheres(with: d.spheres, today: DateFormats.isoDay.string(from: Date()))
                // ONB-08a: шар 2 Збору — що шукати; скіл лишається вбудованим.
                var z = c.zvodka ?? .init()
                z.look = d.zvodkaLook ?? LebaseConfig.Zvodka.look(forRole: d.about.role)
                c.zvodka = z
            }
            // Своя інструкція → .lebase/zvodka/rules.md (до наявних правил), коміт «онбординг: налаштування збору».
            let lines = (d.zvodkaInstruction ?? "").split(whereSeparator: { $0 == "\n" || $0 == "." }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            if !lines.isEmpty {
                let root = m.lebase.root
                let have = ZvodkaRule.split(ZvodkaRuns.rules(lebase: root))
                let url = ZvodkaRuns.rulesURL(root)
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                if (try? ZvodkaRule.file(instruction: have.instruction + lines, rules: have.rules).write(to: url, atomically: true, encoding: .utf8)) != nil {
                    _ = try? Git.commit(paths: [".lebase/zvodka/rules.md"], message: "онбординг: налаштування збору", repo: root)
                }
            }
            UserDefaults.standard.set(true, forKey: "onboardingZvodkaToast")
            if let f = d.focus { m.focusProject = ProjectCode(f) }
            return .ok(nil)
        case "agent":
            if let e = AgentExternal(rawValue: d.external) { m.agent.external = e }
            m.agent.dailyLimit = d.dailyLimit
            if let usd = d.dailyLimitUSD { m.agent.dailyLimitUSD = usd }
            if let t = d.terminal { m.agent.access = t ? .all : (m.agent.access == .all ? .edit : m.agent.access) }
            if agentReady { return .ok(nil) }
            if case .failed(let e) = claude { return .failed("Claude Code не встановився: \(e). Без агента працює все, крім збору й доручень.") }
            return .failed("Claude Code не підключено. Без агента працює все, крім збору й доручень.")
        case "rhythm":
            m.navStyle = NavStyle(rawValue: d.nav) ?? .auto
            AppTheme.current = AppTheme(rawValue: d.theme) ?? .system
            var msg: [String] = []
            if !d.times.isEmpty {
                do { try m.agent.applySchedule(ZvodkaSchedule(enabled: true, times: d.times, weekdaysOnly: d.weekdaysOnly)) }
                catch { msg.append("розклад: \(error.localizedDescription)") }
            }
            if UserDefaults.standard.object(forKey: "onbAutostart") as? Bool ?? true, SMAppService.mainApp.status != .enabled {
                do { try SMAppService.mainApp.register() } catch { msg.append("автозапуск — лише з .app") }
            }
            return msg.isEmpty ? .ok(nil) : .failed(msg.joined(separator: "; "))
        case "modules":
            // ONB-08 (MOD-30–32): вибрані з коробки — одразу, без агента; картка «Увімкнути» на «Сьогодні».
            let builtins = d.builtinModules ?? BuiltinModules.defaults(m.calendar)
            for id in builtins { m.installBuiltinModule(id, quiet: true) }
            // Шаблони — кожен окремий запуск агента без питань, за скілом lebase-module; з'явиться карткою «Увімкнути».
            let picked = ModuleTemplates.all.filter { (d.modules ?? []).contains($0.id) }
            let asked = d.askedModules ?? []
            guard m.agent.isAvailable, !picked.isEmpty || !asked.isEmpty else { return .ok(builtins.isEmpty ? nil : "з коробки — \(builtins.count), увімкни на «Сьогодні»") }
            for t in picked {
                m.runCustom(AppPrompts.moduleFromTemplate(t), from: .onboarding)
            }
            for a in asked { m.runCustom(AppPrompts.moduleFromWords(a), from: .onboarding) }   // ONB-08 «попросив ти»
            return .ok("агент пише \(picked.count + asked.count) — з'являться на «Сьогодні»")
        case "connect":
            // Агент шукає сервер і пише, що він читатиме; `claude mcp add` — лише після «так» у розмові на «Агенті».
            guard m.agent.isAvailable else { return .skipped }
            let later = d.connectLater ?? []
            for name in later {
                let hit = SourceRole.all.lazy.compactMap { r in (SourceCatalog.items[r.id] ?? []).first { $0.name.hasPrefix(name) }.map { (r.id, $0) } }.first
                if let (role, it) = hit { m.runCustom(SourceCatalog.connectPrompt(it, role: role), from: .onboarding) }
            }
            return .ok("агент спитає «так» у вкладці «Агент»")
        case "existing":
            var notes: [String] = []
            let root = URL(fileURLWithPath: d.expandedBasePath)
            // Готова база Lebase — файли не переносимо ніколи (навіть зі старого розбору в чернетці).
            let all = d.baseExists && existing?.isLebase != true ? (existing?.secrets ?? []).filter { !ExistingNotes.coreFiles.contains($0) } : []
            // ONB-06a: рішення на файл — у приватну зону / не імпортувати (не в git) / це не секрет.
            let toPrivate = all.filter { d.secretAction($0) == "private" }, skipped = all.filter { d.secretAction($0) == "skip" }
            if !toPrivate.isEmpty {
                // У приватну зону (me/med): не в git, не в пошуку, агенту заборонено.
                var moved = 0
                for rel in toPrivate {
                    let src = root.appendingPathComponent(rel), dst = root.appendingPathComponent("me/med/імпорт/" + rel)
                    try? FileManager.default.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if (try? FileManager.default.moveItem(at: src, to: dst)) != nil { moved += 1 }
                }
                notes.append("\(moved) у приватну зону")
            }
            if !skipped.isEmpty {
                let gi = root.appendingPathComponent(".gitignore")
                let old = (try? String(contentsOf: gi, encoding: .utf8)) ?? ""
                let add = skipped.filter { !old.contains($0) }.map { "/" + $0 }.joined(separator: "\n")
                if !add.isEmpty { try? (old + (old.hasSuffix("\n") || old.isEmpty ? "" : "\n") + "# схоже на паролі — не в git (онбординг)\n" + add + "\n").write(to: gi, atomically: true, encoding: .utf8) }
                notes.append("\(skipped.count) не в git")
            }
            // ONB-06g «Ще не маю — нагадати» → пункти першого тижня.
            let remind = d.importReminders ?? []
            if !remind.isEmpty {
                m.updateFirstRun { fr in fr.week.importReminders = Array(NSOrderedSet(array: fr.week.importReminders + remind)) as? [String] ?? remind }
                notes.append("нагадаю про імпорт у чеклісті першого тижня")
            }
            guard m.agent.isAvailable else { return notes.isEmpty ? .skipped : .ok(notes.joined(separator: " · ")) }
            if !d.baseExists {
                // нова база — нічого не вивчаємо
            } else if d.existingMode == "rebuild" {
                m.runCustom(AppPrompts.restructure(kind: existing?.kind ?? "Markdown") + ExistingStudy.note(d.existingStudy), from: .onboarding)
                notes.append("агент готує план перебудови")
            } else if d.existingMode == "adapt" {
                m.runCustom(AppPrompts.adaptStructure(kind: existing?.kind ?? "Markdown") + ExistingStudy.note(d.existingStudy), from: .onboarding)
                notes.append("агент вивчає структуру")
            }
            for path in d.imports ?? [] {
                m.runCustom(AppPrompts.importExport(path: path), from: .onboarding)
                // ONB-09a: скільки нотаток — одразу; переносить агент у фоні (лічильника по ходу немає — рішення 20.11).
                let kind = ImportKind(rawValue: d.importKinds?[path] ?? "") ?? .folder
                let n = importCounts[path].map { " · " + kind.countLabel($0) } ?? ""
                notes.append("імпорт \(kind.chipTitle(path: path))\(n) — переносить агент у фоні")
            }
            return .ok(notes.joined(separator: " · "))
        case "first":
            guard m.agent.isAvailable, m.network.isOnline else { return .skipped }
            m.runZvodka()
            return .ok("іде у фоні — результат з'явиться на «Сьогодні»")
        default: return .ok(nil)
        }
    }

    var buildFinished: Bool { build.allSatisfy { if case .running = $0.state { return false }; return $0.state != .pending } }

    func finish() {
        UserDefaults.standard.set(true, forKey: OnboardingController.doneKey)
        UserDefaults.standard.removeObject(forKey: OnboardingController.laterKey)
        UserDefaults.standard.removeObject(forKey: Self.afterUpdateKey)
        clearDraft()
        screen = .done
    }
}

extension Notification.Name {
    /// Знайомство з фішками: «quick», «rightcmd», «menubar», «focus», «palette», «nav» — галочка ставиться сама.
    static let lebaseTour = Notification.Name("lebase.tour")
}

enum Tour {
    static func did(_ key: String) { NotificationCenter.default.post(name: .lebaseTour, object: key) }
}

// MARK: - Вікно

@MainActor
final class OnboardingController {
    static let shared = OnboardingController()
    static let doneKey = "onboardingDone"
    /// ONB-13: людина натиснула «Пізніше»; знімається, коли налаштування завершено.
    static let laterKey = "onboardingLater"
    static let remindedKey = "onboardingRemindedDay"

    /// Налаштування не завершене і відкладене — для рядка в menu bar і нагадування: крок і скільки лишилось.
    static var pending: OnboardingDraft? {
        let ud = UserDefaults.standard
        guard ud.bool(forKey: laterKey), !ud.bool(forKey: doneKey), let data = ud.data(forKey: OnboardingModel.draftKey),
              let d = try? JSONDecoder().decode(OnboardingDraft.self, from: data), d.step > 0 else { return nil }
        return d
    }

    /// Раз на день — сповіщення (кличе 5-хвилинний таймер аппки).
    static func remindIfDue() {
        let ud = UserDefaults.standard
        guard let d = pending, OnboardingReminder.due(later: true, done: false, hasDraft: true, lastDay: ud.string(forKey: remindedKey)) else { return }
        ud.set(DateFormats.isoDay.string(from: Date()), forKey: remindedKey)
        Notifier.shared.notify(title: "Доналаштувати Lebase", body: OnboardingReminder.body(d))
    }
    let model = OnboardingModel()
    private var window: NSWindow?

    var isDone: Bool { UserDefaults.standard.bool(forKey: Self.doneKey) }

    func showIfNeeded() {
        guard !isDone else { return }
        model.screen = model.hasSavedDraft && model.draft.step > 0 ? .resume : .intro
        // ONB-00c (3): перезапуск після «Оновити і продовжити» — одразу той самий крок, без «Продовжимо?».
        if UserDefaults.standard.bool(forKey: OnboardingModel.afterUpdateKey) {
            UserDefaults.standard.removeObject(forKey: OnboardingModel.afterUpdateKey)
            model.screen = .steps
            model.resumedVersion = SplashController.currentVersion
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [model] in model.resumedVersion = nil }
        }
        open()
    }

    /// «Налаштувати з початку»: майстер з поточними значеннями.
    func show() {
        if !model.hasSavedDraft || isDone { model.prefillFromApp() }
        model.screen = isDone ? .steps : (model.hasSavedDraft && model.draft.step > 0 ? .resume : .steps)
        if isDone { model.draft.step = 0 }
        open()
    }

    /// «Показати фішки ще раз» (Налаштування → Вигляд).
    func showTour() {
        model.tourDone = []; model.tourIndex = 0
        model.screen = .tour
        open()
    }

    func close() { window?.orderOut(nil) }

    private var checkedUpdate = false

    private func open() {
        model.checkClaude()
        // ONB-00c: тиха перевірка оновлення раз за запуск майстра (dev-збірка й пісочниця — без неї, `Updater.enabled`).
        if !checkedUpdate { checkedUpdate = true; Updater.shared.checkQuietly() }
        let w = window ?? make()
        w.center()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    private func make() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                         styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered, defer: false)
        w.title = "Налаштування Lebase"
        w.titleVisibility = .hidden
        w.titlebarAppearsTransparent = true
        w.isReleasedWhenClosed = false
        // Поверх повноекранного головного вікна — на тому ж робочому столі, а не на іншому Space.
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.backgroundColor = NSColor(Z.window)
        w.contentView = NSHostingView(rootView: OnboardingView(model: model).environmentObject(AppModel.shared))
        window = w
        return w
    }
}

// MARK: - Вигляд

struct OnboardingView: View {
    static func usdLimitLabel(_ v: Double) -> String { v == 0 ? "без ліміту" : "до \(AgentBudget.usd(v)) на день" }
    @EnvironmentObject var app: AppModel
    @ObservedObject var model: OnboardingModel
    @ObservedObject private var updater = Updater.shared
    @StateObject private var ghDevice = GitHubDeviceState()
    @StateObject private var share = ShareConsent()

    var body: some View {
        Group {
            switch model.screen {
            case .intro: IntroView(model: model)
            case .resume: resume
            case .chat: chat
            case .steps: steps
            case .build: buildView
            case .tour: TourView(model: model)
            case .done: done
            }
        }
        .frame(width: 1100, height: 720)
        .background(Z.window)
        .foregroundStyle(Z.text)
        .tint(Z.accent)
        .buttonStyle(PillButtonStyle())
    }

    // MARK: Кроки

    /// Бічна панель кроків: на кроках — клікабельна, на збірці (ONB-09) — усе ✓, поточний «План».
    private func sidebar(current: Int, interactive: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) { LebaseMark(size: 22); Text("Налаштування").font(.z(size: 15, weight: .bold)) }
                    .padding(.horizontal, 8).padding(.bottom, 14).padding(.top, 28)
                // ONB-06a: порядок за шляхом («У мене вже є» — «База» одразу після «Агента»); номер — позиція.
                ForEach(Array(model.draft.order.enumerated()), id: \.element) { pos, i in
                    let t = OnboardingDraft.stepTitles[i]
                    let cur = i == current, done = model.draft.isDone(i)
                    let fromBase = (i == 3 || i == 4) && model.draft.baseExists && model.existing?.isLebase == true && model.draft.adoptSettings != false
                    Button { if interactive { model.draft.step = i } } label: {
                        HStack(spacing: 10) {
                            Text(done ? "✓" : "\(pos + 1)").font(.z(size: 11, weight: .bold))
                                .frame(width: 20, height: 20)
                                .background(cur ? Z.accent : done ? Z.green.opacity(0.16) : Z.raised, in: Circle())
                                .foregroundStyle(cur ? Z.onAccent : done ? Z.green : Z.faint)
                            Text(t).font(.z(size: 13, weight: cur ? .semibold : .regular)).foregroundStyle(cur ? Z.text : done ? Z.text2 : Z.faint)
                            Spacer()
                            if fromBase { Text("з бази").font(.z(size: 10)).foregroundStyle(Z.faint) }
                        }
                        .padding(.horizontal, 10).frame(height: 34)
                        .background(cur ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .overlay { if cur { RoundedRectangle(cornerRadius: 10).strokeBorder(Z.accent, lineWidth: 2) } }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                Text("Крок \(model.draft.position + 1) з \(model.draft.order.count) · ~5 хв\nПрогрес зберігається — можна закрити й продовжити.")
                    .font(.z(size: 11)).foregroundStyle(Z.faint).padding(10)
        }
        .padding(.horizontal, 14).padding(.bottom, 14)
        .frame(width: 230)
        .background(Z.sidebar)
    }

    private var steps: some View {
        HStack(spacing: 0) {
            sidebar(current: model.draft.step, interactive: true)
            Rectangle().fill(Z.hairline).frame(width: 1)
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if let v = model.resumedVersion { resumedRow(v) }
                        if let c = model.updateCard { OnboardingUpdateCard(card: c, current: SplashController.currentVersion,
                                                                           stepTitle: OnboardingDraft.title(model.draft.step),
                                                                           downloadText: updater.downloadText, offline: !app.network.isOnline,
                                                                           summary: updater.release?.summary, model: model) }
                        // ONB-00c: поки людина не вибрала, крок під карткою приглушений.
                        let blocked = model.updateCard?.blocksStep == true
                        VStack(alignment: .leading, spacing: 16) { stepContent }
                            .opacity(blocked ? 0.4 : 1).allowsHitTesting(!blocked)
                    }
                        .padding(EdgeInsets(top: 44, leading: 32, bottom: 24, trailing: 32))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                footer
            }
        }
        // ONB-00c «Ще раз»: щойно Sparkle знову знайшов версію і перевірив модулі — ставимо.
        .onChange(of: updater.phase) { _, p in if model.updateRetry, p.canInstall { model.startUpdate() } }
    }

    /// ONB-00c (3): після перезапуску на новій версії, зникає сам через 6 с.
    private func resumedRow(_ v: String) -> some View {
        HStack(spacing: 10) {
            Text("✓").font(.z(size: 13, weight: .bold)).foregroundStyle(Z.green)
            Text(OnboardingUpdate.resumedLine(version: v, step: OnboardingDraft.title(model.draft.step)))
                .font(.z(size: 13)).foregroundStyle(Z.text)
            Spacer()
            Button { model.resumedVersion = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(Z.faint).accessibilityLabel("Закрити")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Z.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.green.opacity(0.3)))
    }

    @ViewBuilder private var stepContent: some View {
        switch model.draft.step {
        case 0: startStep
        case 1: agentStep
        case 2: aboutStep
        case 3: spheresStep
        case 4: sourcesStep
        case 5: baseStep
        case 6: rhythmStep
        case OnboardingDraft.statsStepIndex where OnboardingDraft.statsStep: statsStep
        default: planStep
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if model.draft.step > 0 { Button("Назад") { model.draft.goBack() }.buttonStyle(PillButtonStyle(height: 34)) }
            Spacer()
            let onStats = OnboardingDraft.statsStep && model.draft.step == OnboardingDraft.statsStepIndex
            let onPlan = model.draft.position == model.draft.order.count - 1
            // «Допоможи розробці»: без «Пропустити», «Далі» — лише після вибору (нічого не вибрано заздалегідь).
            if model.draft.step > 0 && !onPlan && !onStats { Button("Пропустити") { model.draft.goNext() }.buttonStyle(.plain).foregroundStyle(Z.muted) }
            if onPlan {
                Button("Налаштувати") { model.startBuild() }.buttonStyle(PillButtonStyle(primary: true, height: 34)).keyboardShortcut(.defaultAction)
            } else {
                Button(model.draft.step == 0 ? "Почати" : "Далі") {
                    if model.draft.step == 0 && model.draft.path == .chat { model.screen = .chat } else { model.draft.goNext() }
                }
                .buttonStyle(PillButtonStyle(primary: true, height: 34)).keyboardShortcut(.defaultAction)
                .disabled(onStats && model.draft.shareStats == nil)
            }
        }
        .padding(.horizontal, 32).padding(.vertical, 14)
        .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    private func header(_ title: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.z(size: 24, weight: .bold))
            Text(sub).font(.z(size: 14)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func info(_ t: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("i").font(.z(size: 12, weight: .bold)).foregroundStyle(Z.accentText)
            Text(t).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(12)
    }

    private func choice(_ title: String, _ sub: String, icon: String, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: icon).font(.z(size: 18)).foregroundStyle(selected ? Z.accentText : Z.muted)
                    .frame(width: 40, height: 40)
                    .background(selected ? Z.accent.opacity(0.14) : Z.raised, in: RoundedRectangle(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.z(size: 14, weight: .semibold))
                    Text(sub).font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }
            .padding(16)
            .background(selected ? Z.raised : Z.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? Z.accent : Z.line, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // 1. Старт

    private var startStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("Привіт! Налаштуємо Lebase під тебе", "Кілька питань — і в тебе буде база, підключені джерела, агент і «Сьогодні», зібране під твою роботу.")
            choice("Почати з нуля", "Створю базу з шаблону під твою роль. Найпростіше.", icon: "plus", selected: model.draft.path == .fresh) {
                model.choosePath(.fresh)
                // `onboarding-base.md`: «з нуля» — нова база, навіть коли поточна вже є; вибране руками на «Базі» не чіпаємо.
                if model.draft.baseTouched != true {
                    if model.draft.baseExists { model.switchToNewBase() } else { model.draft.basePath = "~/lebase" }
                }
            }
            choice("У мене вже є нотатки", "Obsidian, Notion, Google Tasks/Keep, папка з Markdown або готова база lebase — працюю з нею, нічого не перезаписую.",
                   icon: "folder", selected: model.draft.path == .existing) {
                model.choosePath(.existing)
                // Назад на наявну базу аппки, якщо «з нуля» перемкнуло на нову, а людина базу руками не вибирала.
                if model.draft.baseTouched != true, !model.draft.baseExists, app.lebase.looksValid {
                    model.useExistingFolder(app.lebase.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                }
            }
            // Скорочення 30.11: «Розкажу своїми словами» (ONB-12) — у Лабораторії → Розширене; зі «Старту» не пропонуємо.
            info("~5 хвилин. Першим кроком підключимо агента — він допомагає на всіх наступних. Будь-який крок можна пропустити, усе змінюється потім у Налаштуваннях.")
        }
    }

    // 2. Агент

    /// Показувати кроки «1 Встановити · 2 Увійти» (ONB-02a): Claude Code немає, ставиться або щойно поставлений і ще без входу.
    private var showInstall: Bool {
        switch model.claude {
        case .missing, .installing: return true
        case .found: return model.installedHere
        default: return false
        }
    }

    // ONB-02 / ONB-02a
    private var agentStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("Агент і його межі", "Спершу підключимо агента — далі він допомагає на кожному кроці: виділяє сфери, розкладає джерела, розбирає те, що в тебе вже є.")
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Circle().strokeBorder(Z.accent, lineWidth: 5).frame(width: 18, height: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Мій Claude").font(.z(size: 13, weight: .semibold))
                        Text(showInstall ? "через Claude Code і твою підписку Claude" : "Claude Code на цьому Mac, твій акаунт").font(.z(size: 13)).foregroundStyle(Z.muted)
                    }
                    Spacer()
                    claudeBadge
                }
                if showInstall { installRows }
                if case .found = model.claude, !model.installedHere {
                    HStack {
                        Text("Знайдено, але не увійдено — відкриється браузер").font(.z(size: 12)).foregroundStyle(Z.muted)
                        Spacer()
                        Button("Увійти") { model.login() }
                        Button("Перевірити") { model.checkClaude() }
                    }
                    .padding(.leading, 30)
                }
                if case .failed(let e) = model.claude {
                    HStack { Text(e).font(.z(size: 12)).foregroundStyle(Z.red).lineLimit(3); Spacer(); Button("Ще раз") { model.checkClaude() } }.padding(.leading, 30)
                }
            }
            .padding(14)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.accent, lineWidth: 2))
            HStack(spacing: 12) {
                Circle().strokeBorder(app.agent.useApiKey ? Z.accent : Z.faint, lineWidth: app.agent.useApiKey ? 5 : 2).frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text("API-ключ Anthropic").font(.z(size: 13, weight: .semibold))
                    Text(app.agent.useApiKey ? "ключ у Keychain · оплата за використання" : "оплата за використання, без підписки").font(.z(size: 13)).foregroundStyle(Z.muted)
                }
                Spacer()
                if app.agent.useApiKey {
                    Button("Повернутись на підписку") { app.agent.useApiKey = false }
                } else {
                    ApiKeyEntry(width: 200) {}
                }
            }
            .padding(14).surface(14)
            // «Вбудований» — неактивний, до підписки Lebase.
            HStack(spacing: 12) {
                Circle().strokeBorder(Z.faint, lineWidth: 2).frame(width: 18, height: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Вбудований").font(.z(size: 13, weight: .semibold))
                    Text("без налаштувань, у підписці Lebase згодом").font(.z(size: 13)).foregroundStyle(Z.muted)
                }
                Spacer()
            }
            .padding(14).surface(14).opacity(0.55)
            .accessibilityElement(children: .combine).accessibilityHint("недоступно")
            if model.agentReady {
                SCard("Межі") {
                    SRow("Дії назовні (пошта, Jira, чати)") {
                        SSegmented(options: AgentExternal.visible.map { ($0.rawValue, $0.title) }, selection: $model.draft.external)
                    }
                    SRow("Файли поза базою") {
                        VStack(alignment: .leading, spacing: 4) {
                            SSwitch("ні", isOn: .constant(false)).disabled(true)
                            SHint("агент бачить лише базу, приватну зону — ні")
                        }
                    }
                    SRow("Команди в терміналі") {
                        VStack(alignment: .leading, spacing: 4) {
                            let on = model.draft.terminal ?? (app.agent.access == .all)
                            SSwitch(on ? "так" : "ні", isOn: Binding(get: { on }, set: { model.draft.terminal = $0 }))
                            SHint(on ? "git, скрипти бази й MCP — без питань" : "лише читати й писати файли бази; команди відхиляться")
                        }
                    }
                    SRow("Ліміт на день", last: true) {
                        VStack(alignment: .leading, spacing: 4) {
                            if app.agent.useApiKey {
                                // ONB-02 (21.11): з API-ключем — долари, як у Налаштування → Агент (`dailyLimitUSD`).
                                let usd = model.draft.dailyLimitUSD ?? app.agent.dailyLimitUSD
                                let limits: [(id: String, title: String)] = [("2", "$2 на день"), ("5", "$5 на день"), ("10", "$10 на день"), ("20", "$20 на день"), ("0", "без ліміту")]
                                SDropdown(value: limits.first { Double($0.id) == usd }?.title ?? (usd == 0 ? "без ліміту" : "\(AgentBudget.usd(usd)) на день"), items: limits) { v in
                                    model.draft.dailyLimitUSD = Double(v) ?? 5
                                }
                                SHint("з API-ключем рахую долари; Збір на Opus — ≈ $2 за прогін")
                            } else {
                                let limits: [(id: String, title: String)] = [("10", "10 запусків"), ("20", "20 запусків"), ("50", "50 запусків"), ("0", "без ліміту")]
                                SDropdown(value: limits.first { $0.id == String(model.draft.dailyLimit) }?.title ?? "\(model.draft.dailyLimit) запусків", items: limits) { v in
                                    model.draft.dailyLimit = Int(v) ?? 20
                                }
                                SHint("з підпискою Claude рахую запуски")
                            }
                        }
                    }
                }
            } else {
                info("Можна пропустити — тоді далі все вручну: сфери введеш сам, джерела розкладеш по сферах сам, імпорт — лише «адаптуватись» за структурою папок. ⌥Space, задачі, борда і база працюють; збору й доручень агенту не буде, поки не підключиш.")
                Text("Межі агента (дії назовні, файли, термінал, ліміт) з'являться після підключення.").font(.z(size: 12)).foregroundStyle(Z.faint)
            }
        }
    }

    @ViewBuilder private var claudeBadge: some View {
        switch model.claude {
        case .checking: ProgressView().controlSize(.small)
        case .installing: HStack(spacing: 6) { ProgressView().controlSize(.small); Text("встановлюю…").font(.z(size: 11)) }
        case .missing: Badge(text: "не знайдено на цьому Mac", tint: Z.yellow)
        case .found: Badge(text: model.installedHere ? "встановлено · не увійдено" : "знайдено · не увійдено", tint: Z.yellow)
        case .loggedIn: Badge(text: "знайдено · увійдено", tint: Z.green)
        case .failed: Badge(text: "помилка", tint: Z.red)
        }
    }

    private var installRows: some View {
        let installed: Bool = { if case .found = model.claude { return true }; return false }()
        let installing: Bool = { if case .installing = model.claude { return true }; return false }()
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(installed ? "✓" : "1").font(.z(size: 11, weight: .bold)).frame(width: 22, height: 22)
                    .background(installed ? Z.green.opacity(0.16) : Z.surface, in: Circle()).foregroundStyle(installed ? Z.green : Z.text)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Встановити Claude Code").font(.z(size: 13, weight: .semibold))
                    Text(installed ? "встановлено" : "поставлю сам, ~1 хвилина, без терміналу").font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                Spacer()
                if !installed { Button("Встановити") { model.installClaude() }.buttonStyle(PillButtonStyle(primary: true)).disabled(installing) }
            }
            HStack {
                Text("2").font(.z(size: 11, weight: .bold)).frame(width: 22, height: 22).background(Z.surface, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("Увійти в акаунт Claude").font(.z(size: 13, weight: .semibold))
                    Text("потрібна підписка Pro або Max · відкриється браузер").font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                Spacer()
                if installed { Button("Перевірити") { model.checkClaude() } }
                Button("Увійти") { model.login() }.buttonStyle(PillButtonStyle(primary: installed)).disabled(!installed)
            }
        }
        .padding(.leading, 30).padding(.top, 6)
    }

    // 3. Про тебе

    static let roles = ["Тімлід", "Менеджер / ПМ", "Розробник", "Дизайнер", "Фрилансер", "Підприємець", "Студент"]

    /// Ролі — кілька через «, » (макет OnbAboutFilled: «Тімлід» + «Фрилансер»); не з переліку — «Інше…».
    private var roleParts: [String] {
        (model.draft.about.role ?? "").split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private func setRoles(_ parts: [String]) { model.draft.about.role = parts.isEmpty ? nil : parts.joined(separator: ", ") }

    private var aboutStep: some View {
        let parts = roleParts
        let customParts = parts.filter { !Self.roles.contains($0) }
        let custom = model.otherRole || !customParts.isEmpty
        let drafted = model.aboutPhase == .typing || model.aboutPhase == .filled
        return VStack(alignment: .leading, spacing: 16) {
            header("Розкажи трохи про себе", "Від цього залежать модулі, які я створю, блоки на «Сьогодні» і як агент з тобою говорить.")
            VStack(alignment: .leading, spacing: 8) {
                Text("Хто ти в роботі").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                FlowRow {
                    ForEach(Self.roles, id: \.self) { r in
                        Chip(title: r, selected: parts.contains(r)) {
                            setRoles(parts.contains(r) ? parts.filter { $0 != r } : parts + [r])
                        }
                    }
                    Chip(title: "Інше…", selected: custom) {
                        if custom { model.otherRole = false; setRoles(parts.filter { Self.roles.contains($0) }) } else { model.otherRole = true }
                    }
                }
                if custom {
                    TextField("", text: Binding(get: { customParts.joined(separator: ", ") },
                                                set: { v in
                                                    let known = roleParts.filter { Self.roles.contains($0) }
                                                    let mine = v.trimmingCharacters(in: .whitespaces)
                                                    model.draft.about.role = (known + (mine.isEmpty ? [] : [v])).joined(separator: ", ")
                                                }),
                              prompt: Text("Хто ти — своїми словами, напр. «Продюсер подкасту»"))
                        .textFieldStyle(ZFieldStyle()).frame(maxWidth: 360)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("Чим займаєшся — своїми словами").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                    if drafted { Text("чернетка агента — виправ як хочеш").font(.z(size: 11, weight: .medium)).foregroundStyle(Z.muted) }
                }
                aboutField(drafted: drafted)
                if drafted, let ctx = model.aboutContext {
                    FlowRow {
                        Text("Звідки:").font(.z(size: 11)).foregroundStyle(Z.muted).frame(height: 22)
                        ForEach(model.aboutUsed.isEmpty ? ctx.sources : model.aboutUsed) { src in
                            Text(src.title).font(.z(size: 11, design: src.title.contains("/") ? .monospaced : .default)).foregroundStyle(Z.text2)
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(Z.surface, in: Capsule()).overlay(Capsule().strokeBorder(Z.hairline))
                        }
                        Text("· особисте й медичне не брав").font(.z(size: 11)).foregroundStyle(Z.muted).frame(height: 22)
                    }
                    HStack(spacing: 14) {
                        LinkButton(title: "Заповнити знову") { model.suggestAbout() }
                        Button("Очистити") { model.clearAbout() }.buttonStyle(.plain).font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                    .disabled(model.aboutPhase == .typing)
                }
                // ONB-03d: «Claude не увійшов» з «Увійти» (`aboutNeedsLogin`); решта підказок — той самий жовтий рядок.
                if let n = model.aboutNote {
                    HStack(spacing: 10) {
                        Text(n).font(.z(size: 12)).foregroundStyle(Z.yellow)
                        if model.aboutNeedsLogin { LinkButton(title: "Увійти") { model.login() }.fixedSize() }
                    }
                }
            }
            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Мова").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                    SDropdown(value: model.draft.about.languageTitle, items: LebaseConfig.About.languages) { l in
                        model.draft.about.language = l == "uk" ? nil : l
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Агент звертається").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                    SSegmented(options: [(false, "на ти"), (true, "на ви")], selection: Binding(get: { model.draft.about.formal ?? false }, set: { model.draft.about.formal = $0 }))
                }
            }
            info(model.aboutPhase == .filled
                 ? "Роль, мову і звертання агент теж підставив — перевір. Нічого не збережено, поки не натиснеш «Налаштувати» на кроці «План»."
                 : "Агент прочитає опис і запропонує сфери на наступному кроці — не треба нічого перелічувати двічі.")
        }
        .onAppear { model.loadAboutContext() }
    }

    /// Поле опису: порожнє — з кнопкою агента всередині (OnbAboutAsk), читання — джерела з ✓ (OnbAboutAnim),
    /// чернетка агента — помаранчева рамка з ореолом (OnbAboutFilled).
    @ViewBuilder private func aboutField(drafted: Bool) -> some View {
        let text = model.draft.about.text ?? ""
        let shape = RoundedRectangle(cornerRadius: 12)
        if model.aboutPhase == .reading {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Агент читає, що вже знає про тебе…").font(.z(size: 13, weight: .medium)).foregroundStyle(Z.text2)
                }
                ForEach(Array((model.aboutContext?.sources ?? []).prefix(model.aboutShownSources))) { src in
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Z.green)
                        (Text(src.title).font(.z(size: 12, design: src.title.contains("/") ? .monospaced : .default)).foregroundColor(Z.text)
                         + Text(" — \(src.detail)").font(.z(size: 12)).foregroundColor(Z.muted))
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 110, alignment: .topLeading)
            .background(Z.raised, in: shape).overlay(shape.strokeBorder(Z.accent.opacity(0.45)))
        } else {
            ZStack(alignment: .topLeading) {
                TextEditor(text: Binding(get: { model.draft.about.text ?? "" }, set: { v in
                    model.draft.about.text = v
                    if v.trimmed.isEmpty, model.aboutPhase == .filled { model.aboutPhase = .idle }
                }))
                    .font(.z(size: 14)).scrollContentBackground(.hidden).padding(.horizontal, 9).padding(.vertical, 8)
                    .disabled(model.aboutPhase == .typing)
                if text.isEmpty {
                    Text(model.agentReady ? "Напиши кількома реченнями — або дай агенту заповнити" : "Напиши кількома реченнями")
                        .font(.z(size: 14)).foregroundStyle(Z.muted).padding(.horizontal, 14).padding(.vertical, 10)
                        .allowsHitTesting(false)
                }
                if text.isEmpty, model.agentReady, let ctx = model.aboutContext, !ctx.isEmpty {
                    HStack(spacing: 12) {
                        Button { model.suggestAbout() } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "sparkles").font(.system(size: 12, weight: .semibold))
                                Text("Заповнити з того, що знає агент").font(.z(size: 13, weight: .semibold))
                            }
                            .foregroundStyle(Z.accentText).padding(.horizontal, 14).frame(height: 34)
                            .background(Z.accent.opacity(0.14), in: Capsule()).overlay(Capsule().strokeBorder(Z.accent.opacity(0.45)))
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        if let sum = ctx.summary {
                            Text("знайшов про тебе: \(sum) · читаю лише на цьому Mac").font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                        }
                    }
                    .padding(.leading, 14).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
            }
            .frame(height: drafted ? 96 : 110)
            .background(Z.raised, in: shape)
            .overlay(shape.strokeBorder(drafted ? Z.accent.opacity(0.45) : Z.line))
            .background(shape.inset(by: -3).stroke(Z.accent.opacity(drafted ? 0.10 : 0), lineWidth: 3))
        }
    }

    // 4. Сфери

    static let templates: [(String, String)] = [("Робота", "work"), ("Клієнти", "client"), ("Навчання", "study"), ("Пет-проєкт", "pet"), ("Дім", "personal"), ("Здоров'я і спорт", "personal")]

    private var spheresStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("Сфери і проєкти", model.agentReady ? "Сфера — секція задач, папка в базі і фільтр на всю аппку. Агент виділить їх з твого опису."
                                                       : "Агента не підключено, тож сфери додаєш сам. Сфера — секція задач, папка в базі і фільтр на всю аппку.")
            let about = (model.draft.about.text ?? "").trimmed
            let stale = model.suggestedFrom != nil && model.suggestedFrom != about && !about.isEmpty
            if model.agentReady, model.draft.spheres.isEmpty || model.suggesting || model.suggestError != nil || stale {
                HStack(spacing: 10) {
                    Button(model.suggesting ? "агент думає…" : stale ? "Оновити з опису" : "Запропонувати з опису") { model.suggest(from: model.draft.about.text ?? "") }
                        .buttonStyle(PillButtonStyle(primary: model.draft.spheres.isEmpty)).disabled(model.suggesting || (model.draft.about.text ?? "").trimmed.isEmpty)
                    if model.suggesting { ProgressView().controlSize(.small) }
                    if about.isEmpty { SHint("спершу кілька слів про себе на кроці «Про тебе»") }
                    else if stale, !model.suggesting { SHint("опис на кроці «Про тебе» змінився") }
                    if let e = model.suggestError { Text(e).font(.z(size: 12)).foregroundStyle(Z.yellow) }
                }
            }
            // ONB-04c: без агента — банер і дві типові сфери, щоб було з чого почати.
            if !model.agentReady {
                HStack(spacing: 12) {
                    Image(systemName: "sparkle").foregroundStyle(Z.yellow)
                    Text("Без агента я не можу виділити сфери з твого опису.").font(.z(size: 13)).foregroundStyle(Z.text2)
                    Spacer(minLength: 8)
                    Button("Підключити агента") { model.draft.step = 1 }.buttonStyle(PillButtonStyle(height: 28))
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Z.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.yellow.opacity(0.3)))
                .onAppear {
                    if model.draft.spheres.isEmpty, model.removedSpheres.isEmpty, model.baseSpheres.isEmpty {
                        model.addSphere("Робота", kind: "work"); model.addSphere("Особисте", kind: "personal")
                    }
                }
            }
            VStack(spacing: 8) {
                ForEach(model.draft.spheres) { sp in sphereCard(sp) }
                ForEach(model.removedSpheres) { sp in
                    HStack(spacing: 12) {
                        Circle().strokeBorder(sphereColor(sp), lineWidth: 2).frame(width: 10, height: 10)
                        (Text(sp.title).strikethrough() + Text(" прибрано — не потрапить у план")).font(.z(size: 13)).foregroundStyle(Z.muted)
                        Spacer()
                        LinkButton(title: "Повернути") {
                            model.removedSpheres.removeAll { $0.code == sp.code }
                            model.draft.spheres.append(sp)
                        }
                    }
                    .padding(.horizontal, 14).frame(height: 40)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                }
            }
            if model.sphereForm.adding {
                // ONB-04a / ONB-04b — та сама форма, що в Налаштування → Сфери, але в чернетку.
                NewSphereForm(ui: model.sphereForm, taken: Set(model.draft.spheres.map(\.code) + model.baseSpheres.map(\.code)),
                              sources: model.draft.sources, defaultColor: model.sphereFormColor,
                              claudePath: model.agentReady ? (app.agent.claudePath ?? ClaudeCLI.locate()) : nil,
                              cwd: FileManager.default.homeDirectoryForCurrentUser, privateRoot: model.draft.expandedBasePath,
                              sourcesHint: "Підключити ще — на наступному кроці «Джерела».",
                              noSourcesHint: "Джерел ще немає — підключиш на наступному кроці і там же розкладеш по сферах.",
                              onAddSource: { model.draft.step = 4 }) { model.addSphereFromForm() }
            } else if !model.agentReady {
                // ONB-04c — без агента: назва руками і готові сфери, завжди під списком (24.11: раніше форма була лише при
                // порожньому списку, а onAppear одразу додає «Робота» і «Особисте» — без агента її майже ніхто не бачив).
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        TextField("", text: $model.newSphere, prompt: Text("Назва сфери, наприклад «Клієнти»")).textFieldStyle(ZFieldStyle())
                            .onSubmit { model.addSphere(model.newSphere, kind: model.newSphereKind); model.newSphere = "" }
                        SDropdown(value: "тип: " + (SpheresSettings.kindsLong.first { $0.0 == model.newSphereKind }?.1 ?? "Робота"),
                                  items: SpheresSettings.kindsLong) { model.newSphereKind = $0 }
                            .frame(width: 170)
                        Button("Додати") { model.addSphere(model.newSphere, kind: model.newSphereKind); model.newSphere = "" }
                            .buttonStyle(PillButtonStyle(primary: true)).disabled(model.newSphere.trimmed.isEmpty)
                    }
                    Text("Або візьми готові").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                    FlowRow {
                        ForEach(Self.templates.filter { t in !model.draft.spheres.contains { $0.title == t.0 } }, id: \.0) { t in
                            Chip(title: "+ \(t.0)", selected: false) { model.addSphere(t.0, kind: t.1) }
                        }
                    }
                }
                .padding(12).surface(14)
            } else {
                Button { model.sphereForm.resetNew(); model.sphereForm.adding = true } label: {
                    Text("+ Додати сферу").font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.accentText)
                        .padding(.horizontal, 14).frame(height: 32)
                        .overlay(Capsule().strokeBorder(Z.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            info("«Фокус» — перемикач ⌘⇧S: показує лише цю сферу у вкладках, борді, календарі й мітах.")
            if !model.agentReady { info("Пізніше, коли підключиш агента, він подивиться на твої задачі й запропонує, що розділити чи об’єднати.") }
            info(model.baseSpheres.isEmpty
                 ? "Поки нічого не створено — прибрана сфера просто не потрапить у план. Пізніше видалити можна в Налаштуваннях → Сфери: там спитаю, що зробити із задачами і папкою."
                 : "Сфери бази, яких немає в плані, підуть в архів: задачі й папки лишаються, повернути — Налаштування → Сфери.")
        }
        .onAppear { model.autoSuggestIfNeeded() }
    }

    private func sphereColor(_ sp: LebaseConfig.Sphere) -> Color { Color(hex: UInt32(sp.color.dropFirst(), radix: 16) ?? 0) }

    @ViewBuilder private func sphereCard(_ sp: LebaseConfig.Sphere) -> some View {
        let focus = model.draft.focus == sp.code
        Group {
            if model.editingSphere == sp.code {
                HStack(spacing: 8) {
                    Circle().fill(sphereColor(sp)).frame(width: 10, height: 10)
                    TextField("", text: $model.editTitle, prompt: Text("Назва")).textFieldStyle(ZFieldStyle()).frame(width: 180)
                    TextField("", text: $model.editAbout, prompt: Text("кілька слів: команда, продукт")).textFieldStyle(ZFieldStyle())
                        .onSubmit { saveSphereEdit(sp) }
                    Button("Готово") { saveSphereEdit(sp) }.buttonStyle(PillButtonStyle(primary: true)).disabled(model.editTitle.trimmed.isEmpty)
                }
            } else {
                HStack(spacing: 12) {
                    Circle().fill(sphereColor(sp)).frame(width: 10, height: 10)
                    (Text(sp.title).font(.z(size: 14, weight: .semibold)) + Text(sp.about.map { " · \($0)" } ?? "").font(.z(size: 13)).foregroundColor(Z.muted))
                        .lineLimit(1)
                    Spacer()
                    if focus { Badge(text: "фокус", tint: Z.accent) }
                    else { LinkButton(title: "зробити фокусом") { model.draft.focus = sp.code } }
                    Button { model.editingSphere = sp.code; model.editTitle = sp.title; model.editAbout = sp.about ?? "" } label: { Image(systemName: "pencil") }
                        .buttonStyle(IconButtonStyle()).help("Перейменувати і описати")
                    Button {
                        model.draft.spheres.removeAll { $0.code == sp.code }
                        model.removedSpheres.append(sp)
                        if focus { model.draft.focus = model.draft.spheres.first?.code }
                    } label: { Image(systemName: "trash") }
                        .buttonStyle(IconButtonStyle()).accessibilityLabel("Прибрати \(sp.title)")
                }
            }
        }
        .padding(.horizontal, 14).frame(minHeight: 44)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(focus ? Z.accent : Z.hairline, lineWidth: focus ? 2 : 1))
    }

    private func saveSphereEdit(_ sp: LebaseConfig.Sphere) {
        guard let i = model.draft.spheres.firstIndex(where: { $0.code == sp.code }), !model.editTitle.trimmed.isEmpty else { return }
        model.draft.spheres[i].title = model.editTitle.trimmed
        let about = model.editAbout.trimmed
        model.draft.spheres[i].about = about.isEmpty ? nil : about
        model.editingSphere = nil
    }

    // 5. Джерела

    /// Сітка сервісів (макет OnbSources): статус — за `claude mcp list`.
    struct ServiceCard: Identifiable {
        let title, about, icon: String
        let match: [String]
        let connector: Bool
        var id: String { title }
    }

    static let services: [ServiceCard] = [
        .init(title: "Календар через Claude", about: "лише якщо календаря немає в macOS", icon: "calendar", match: ["calendar"], connector: true),
        .init(title: "Пошта", about: "листи, де від тебе чогось чекають", icon: "envelope", match: ["gmail", "outlook", "mail"], connector: true),
        .init(title: "Telegram", about: "лише вибрані чати, вхід QR-кодом", icon: "paperplane", match: ["telegram"], connector: false),
        .init(title: "Slack", about: "згадки і DM", icon: "number", match: ["slack"], connector: true),
        .init(title: "Jira / Linear", about: "твої задачі і борда команди", icon: "rectangle.split.3x1", match: ["atlassian", "jira", "linear"], connector: true),
        .init(title: "Міти (Granola)", about: "самарі й action items", icon: "sparkle", match: ["granola", "fireflies", "otter"], connector: true),
        .init(title: "Notion / Obsidian", about: "як джерело, не як база", icon: "folder", match: ["notion", "obsidian"], connector: true),
        .init(title: "GitHub", about: "PR на ревʼю", icon: "arrow.triangle.branch", match: ["github"], connector: false),
    ]

    private var sourcesStep: some View {
        let servers = app.mcpServers ?? []
        let mapped = servers.filter { ($0.status == .connected || $0.status == .needsAuth) && SourcesSettings.collectRoles.union(["notes"]).contains($0.guessedRole) }
        return VStack(alignment: .leading, spacing: 14) {
            header("Звідки брати інформацію", "Підключи те, де в тебе з'являються задачі й домовленості. Збір складатиме з цього порядок денний.")
            OnboardingCalendarCard()
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Self.services) { serviceCard($0, servers: servers) }
            }
            HStack(spacing: 8) {
                if app.mcpServers == nil {
                    ProgressView().controlSize(.small)
                    Text("питаю Claude Code, що підключено…").font(.z(size: 12)).foregroundStyle(Z.muted)
                } else {
                    LinkButton(title: "Перевірити ще раз") { app.refreshMcp() }
                }
                Spacer()
            }
            if !mapped.isEmpty {
                // Скорочення 30.11: «Що куди йде» згорнуто — типово розкладає агент; розклад іде й згорнутим.
                Button { withMotion { model.routesOpen.toggle() } } label: {
                    HStack(spacing: 8) {
                        Text("Що куди йде").font(.z(size: 15, weight: .semibold))
                        Image(systemName: model.routesOpen ? "chevron.down" : "chevron.right").font(.z(size: 10, weight: .semibold)).foregroundStyle(Z.muted)
                        if !model.routesOpen {
                            Text(model.agentReady ? "агент розкладає сам" : "\(mapped.count) \(Plural.uk(mapped.count, "джерело", "джерела", "джерел")) · сфери — за правилами")
                                .font(.z(size: 12)).foregroundStyle(Z.muted)
                        }
                        if model.routing { ProgressView().controlSize(.mini) }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onAppear { if model.agentReady { model.routeSources(mapped) } }
                if model.routesOpen {
                VStack(alignment: .leading, spacing: 8) {
                    // ONB-05d / ONB-05e: рядок на джерело, а з правилами — на кожен канал / папку («#team-dev» → Робота) і «решта».
                    Text(model.agentReady
                         ? "Збір розкладатиме нове по сферах так. «За змістом» і «за учасниками» — агент сам вирішує сферу для кожного повідомлення чи міту; що не вдалось розкласти — потрапить в Inbox без сфери. «+ канал» — окреме правило для каналу, папки чи акаунта."
                         : "Вибери сферу для кожного джерела. Без агента розкладаю лише за цими правилами.")
                        .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    if model.routing {
                        HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("агент розкладає джерела по сферах…").font(.z(size: 12)).foregroundStyle(Z.faint) }
                    }
                    VStack(spacing: 0) { ForEach(mapped) { sourceRows($0) } }.surface(14)
                    if !model.agentReady {
                        info("Для чатів і мітів, де теми змішані, краще підходить «за змістом» — він з’явиться, щойно підключиш агента. Поки що такі джерела можна відправити в Inbox і розбирати руками.")
                    }
                }
                }
            }
            keychainNote
            Text("Свого сервісу немає в списку — Налаштування → Лабораторія, після налаштування.").font(.z(size: 12)).foregroundStyle(Z.faint)
        }
        .onAppear { if app.mcpServers == nil { app.refreshMcp() } }
        // SET-03g: той самий вхід, що в Налаштування → Сфери і джерела (SET-03e), аркушем поверх ONB-05; після «Зберегти» —
        // назад на крок, Telegram з галочкою; джерело — у чернетку.
        .sheet(isPresented: $model.telegramOpen) {
            TelegramSourceCard(onClose: { model.telegramOpen = false; app.refreshMcp() }) { b in
                model.draft.sources.removeAll { $0.name == b.name }
                model.draft.sources.append(b)
                model.draft.connectLater = model.draft.connectLater?.filter { $0 != "Telegram" }
                model.telegramOpen = false
            }
            .padding(20).frame(width: 560).background(Z.window).environmentObject(app)
        }
    }

    private func serviceCard(_ c: ServiceCard, servers: [McpServer]) -> some View {
        let hits = servers.filter { s in c.match.contains { s.name.lowercased().contains($0) } }
        // Telegram, щойно збережений в аркуші, — з галочкою одразу (сервер у `claude mcp list` зʼявиться після перевірки).
        let connected = hits.contains { $0.status == .connected }
            || (c.title == "Telegram" && model.draft.sources.contains { $0.name == TelegramSetup.serverName && $0.enabled })
        let waiting = !connected && hits.contains { $0.status == .needsAuth }
        return HStack(spacing: 12) {
            Image(systemName: c.icon).font(.z(size: 14)).foregroundStyle(Z.text2)
                .frame(width: 34, height: 34).background(Z.raised, in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 2) {
                Text(c.title).font(.z(size: 13, weight: .semibold))
                Text(c.about).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
            }
            Spacer(minLength: 6)
            if connected { Badge(text: "підключено", tint: Z.green) }
            else if waiting { Badge(text: "чекає входу", tint: Z.yellow) }
            else {
                Button("Підключити") { connect(c) }.buttonStyle(PillButtonStyle())
                    .help(c.connector ? "Відкриє конектори claude.ai; після підключення — «Перевірити ще раз»"
                                      : "Через MCP: після налаштування агент знайде сервер і підключить після твого «так»")
            }
        }
        .padding(12)
        .surface(14)
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.hairline))
    }

    private func connect(_ c: ServiceCard) {
        if c.title == "Telegram" { model.telegramOpen = true; return }
        if c.connector {
            NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/connectors")!)
        } else if !(model.draft.connectLater ?? []).contains(c.title) {
            model.draft.connectLater = (model.draft.connectLater ?? []) + [c.title]
        }
    }

    private var keychainNote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock").font(.z(size: 12)).foregroundStyle(Z.accentText).padding(.top, 1)
            VStack(alignment: .leading, spacing: 6) {
                Text("Доступи зберігаються в Claude Code і Keychain цього Mac. У розмову з агентом, базу і git вони не потрапляють. Читаю лише нове; від твого імені нічого не надсилаю без підтвердження.")
                    .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                if let later = model.draft.connectLater, !later.isEmpty {
                    Text("Після налаштування агент підключить: \(later.joined(separator: ", ")) — команду запустить лише після твого «так».")
                        .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            // ONB-05a: «докладніше» — поповер «Як зберігаються доступи».
            LinkButton(title: "докладніше") { model.keychainPopover = true }
                .popover(isPresented: $model.keychainPopover, arrowEdge: .top) { keychainPopover }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(12)
    }

    /// ONB-05a «Як зберігаються доступи».
    private var keychainPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "lock").foregroundStyle(Z.accentText).frame(width: 30, height: 30).background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                Text("Як зберігаються доступи").font(.z(size: 14, weight: .bold))
            }
            ForEach([("Лише в Keychain цього Mac", "паролі, токени й ключі не лежать у базі, .lebase/ чи git і не потрапляють на GitHub", true),
                     ("Не в розмові з агентом", "Lebase передає токен напряму джерелу, не в розмову з Claude — у промпт, файли бази й журнали запусків він не потрапляє", true),
                     ("Інші аппки не прочитають", "запис доступний лише підписаній Lebase; без синхронізації через iCloud", true),
                     ("Забрати доступ — в один клік", "відʼєднай джерело в Налаштування → Сфери і джерела або прибери запис у Налаштування → Загальне → «Паролі й токени»", true),
                     ("Вхід у Claude", "його веде сам Claude Code у своєму записі — Lebase його не чіпає", false)], id: \.0) { t, d, ok in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(ok ? "✓" : "·").foregroundStyle(ok ? Z.green : Z.faint).frame(width: 12)
                    (Text(t).bold() + Text(" — " + d).foregroundColor(Z.muted)).font(.z(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(18).frame(width: 520)
    }

    /// ONB-05d / 05e: рядки джерела — правила «канал → сфера» (`routes`) і рядок «усе» / «решта» (`spheres`).
    private func sourceRows(_ srv: McpServer) -> some View {
        let b = model.draft.sources.first { $0.name == srv.name }
        let on = b?.enabled ?? SourcesSettings.collectRoles.contains(srv.guessedRole)
        let role = b?.role ?? srv.guessedRole
        let routes = b?.routes ?? []
        return VStack(spacing: 0) {
            ForEach(routes) { rt in
                routeLine(srv, role: role, enabled: on) {
                    TextField("", text: Binding(get: { rt.match }, set: { v in setRoute(srv, rt.id) { $0.match = v } }),
                              prompt: Text("#канал, папка «Робота», акаунт…"))
                        .textFieldStyle(ZFieldStyle()).frame(maxWidth: 240)
                } sphere: {
                    sourceSphereMenu(rt.sphere, role: role) { v in setRoute(srv, rt.id) { $0.sphere = v } }
                } trailing: {
                    Button { bindSource(srv) { $0.routes?.removeAll { $0.id == rt.id } } } label: { Image(systemName: "xmark") }
                        .buttonStyle(IconButtonStyle()).accessibilityLabel("Прибрати правило")
                }
            }
            routeLine(srv, role: role, enabled: on) {
                HStack(spacing: 8) {
                    Text(routes.isEmpty ? Self.allOf(role) : "решта").font(.z(size: 13)).foregroundStyle(Z.text2)
                    if routes.isEmpty && srv.status != .connected {
                        Text(srv.status == .needsAuth ? "треба увійти" : "не відповідає").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.yellow)
                    }
                    LinkButton(title: "+ канал") { bindSource(srv) { x in x.routes = (x.routes ?? []) + [.init(match: "")] } }.fixedSize()
                }
            } sphere: {
                sourceSphereMenu(b?.spheres.first, role: role) { v in bindSource(srv) { $0.spheres = v.map { [$0] } ?? [] } }
            } trailing: {
                Toggle("", isOn: Binding(get: { on }, set: { v in bindSource(srv) { $0.enabled = v } })).toggleStyle(.switch).labelsHidden().controlSize(.mini)
                    .help("Брати це джерело в збір")
            }
            .overlay(alignment: .trailing) {
                if (model.draft.agentRouted ?? []).contains(srv.name) {
                    Badge(text: "агент", tint: Z.accentText).padding(.trailing, 60).allowsHitTesting(false)
                }
            }
        }
    }

    /// «усі міти», «усі чати»… — підпис рядка джерела без правил.
    static func allOf(_ role: String) -> String {
        switch role {
        case "meetings": return "усі міти"
        case "chats": return "усі чати"
        case "mail": return "уся пошта"
        case "calendar": return "усі календарі"
        case "tasks": return "усі задачі"
        default: return "усе"
        }
    }

    private func routeLine<M: View, S: View, T: View>(_ srv: McpServer, role: String, enabled: Bool, @ViewBuilder match: () -> M,
                                                      @ViewBuilder sphere: () -> S, @ViewBuilder trailing: () -> T) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: SourceRole.icon(role)).font(.z(size: 13)).foregroundStyle(Z.text2)
                    .frame(width: 28, height: 28).background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
                Text(srv.title).font(.z(size: 13, weight: .semibold)).lineLimit(1).frame(width: 130, alignment: .leading)
                match()
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.z(size: 9, weight: .semibold)).foregroundStyle(Z.faint)
                sphere().frame(width: 180, alignment: .leading)
                trailing().frame(width: 36)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .opacity(enabled ? 1 : 0.5)
            Rectangle().fill(Z.hairline).frame(height: 1)
        }
    }

    /// Вибір сфери для джерела: сфери чернетки; «за змістом» («за учасниками» для мітів) — з агентом,
    /// без агента — «Без сфери → Inbox» і неактивне «За змістом · потрібен агент» (ONB-05e).
    private func sourceSphereMenu(_ code: String?, role: String, set: @escaping (String?) -> Void) -> some View {
        let byContent = role == "meetings" ? "За учасниками" : "За змістом"
        let sp = code.flatMap { c in model.draft.spheres.first { $0.code == c } }
        let none = model.agentReady ? byContent : "Без сфери → Inbox"
        return Menu {
            ForEach(model.draft.spheres.filter { !$0.isArchived }) { s in Button(s.title) { set(s.code) } }
            Divider()
            if model.agentReady {
                Button(byContent) { set(nil) }
            } else {
                Button("Без сфери → Inbox") { set(nil) }
                Button("За змістом · потрібен агент") {}.disabled(true)
            }
        } label: {
            HStack(spacing: 8) {
                if let sp { Circle().fill(Color(hex: UInt32(sp.color.dropFirst(), radix: 16) ?? 0)).frame(width: 8, height: 8) }
                else if model.agentReady { Image(systemName: "sparkles").font(.z(size: 10)).foregroundStyle(Z.accentText) }
                Text(sp?.title ?? none).font(.z(size: 12)).foregroundStyle(sp == nil && !model.agentReady ? Z.muted : Z.text)
            }
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func setRoute(_ srv: McpServer, _ id: String, _ change: @escaping (inout LebaseConfig.SourceBinding.Route) -> Void) {
        bindSource(srv) { x in
            guard var rs = x.routes, let i = rs.firstIndex(where: { $0.id == id }) else { return }
            change(&rs[i]); x.routes = rs
        }
    }

    private func bindSource(_ srv: McpServer, _ change: (inout LebaseConfig.SourceBinding) -> Void) {
        var b = model.draft.sources.first { $0.name == srv.name }
            ?? .init(name: srv.name, role: srv.guessedRole, enabled: SourcesSettings.collectRoles.contains(srv.guessedRole))
        change(&b)
        model.draft.sources.removeAll { $0.name == srv.name }
        model.draft.sources.append(b)
        model.draft.agentRouted?.removeAll { $0 == srv.name }   // ONB-05d: поправив сам — вже не «агент»
    }

    // 6. База

    // ONB-06 / ONB-06a / ONB-06b «Твоя база»: три питання — яка база, що ще перенести, копія і синхронізація
    // (`onboarding-base.md`). Нічого не пишемо в базу до «Налаштувати».
    private var baseStep: some View {
        let own = model.draft.baseExists
        // Скорочення 30.11: «Почати з нуля» — зверху одна рекомендація, усе інше за «Інші способи ▸»; своя папка — як було.
        let short = !own && model.draft.path != .existing
        return VStack(alignment: .leading, spacing: 18) {
            if short {
                header("Де лежатиме база", "Звичайна папка з Markdown — твоя, працює й без Lebase.")
                baseRecommendation
                Button { withMotion { model.baseOthersOpen.toggle() } } label: {
                    HStack(spacing: 8) {
                        Text("Інші способи").font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.text2)
                        Image(systemName: model.baseOthersOpen ? "chevron.down" : "chevron.right").font(.z(size: 10, weight: .semibold)).foregroundStyle(Z.muted)
                        if !model.baseOthersOpen {
                            Text("лише цей Mac · приватний GitHub · своя папка · що ще перенести").font(.z(size: 12)).foregroundStyle(Z.faint).lineLimit(1)
                        }
                        Spacer()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                header("Твоя база", "Звичайна папка з Markdown — твоя, працює й без Lebase. Три питання: яка, що ще перенести, де зберігати копію.")
            }
            if !short || model.baseOthersOpen {
            question(1, "Яка база") {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        baseCard("Нова з шаблону", "під твою роль і сфери", icon: "plus", selected: !own) { pickNewBase() }
                        baseCard("Моя папка", "Obsidian, Markdown або база Lebase", icon: "folder", selected: own) { pickOwnFolder() }
                    }
                    VStack(alignment: .leading, spacing: 10) { own ? AnyView(ownDetails) : AnyView(newDetails) }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Z.raised, in: UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14))
                        .overlay(UnevenRoundedRectangle(bottomLeadingRadius: 14, bottomTrailingRadius: 14).strokeBorder(Z.accent, lineWidth: 2))
                        .padding(.top, -2)
                }
            }
            question(2, "Що ще перенести", note: "необовʼязково") { importsRow }
            question(3, "Копія і синхронізація") { syncBlock }
            info(baseInfo)
            }
        }
        .onAppear {
            if own, model.existing == nil, !model.analyzing { model.analyze(model.draft.basePath) }
            // ONB-06c: за замовчуванням — iCloud, якщо він увімкнений, база нова і людина ще не вибирала.
            if model.draft.syncChosen != true, !own, model.draft.sync == .mac, BaseSync.iCloudAvailable(root: BaseSync.iCloudRoot()) {
                model.draft.sync = .icloud
                if model.draft.basePath == "~/lebase" { model.draft.basePath = OnboardingDraft.icloudBase }
            }
        }
        .sheet(isPresented: $model.secretsOpen) { secretsSheet }
        .sheet(isPresented: $model.confirmICloudMove) {
            ConfirmDialog(title: "Перенести папку в iCloud Drive?",
                          message: "\(model.draft.basePath) переїде в iCloud Drive/Lebase під час «Налаштувати». Шлях зміниться і для інших програм (Obsidian, редактор) — відкрий її там з нового місця. Історія змін лишиться на цьому Mac.",
                          confirm: "Перенести", danger: false, cancel: { model.confirmICloudMove = false }) { _ in
                model.confirmICloudMove = false
                model.draft.sync = .icloud; model.draft.syncChosen = true; model.draft.moveToICloud = true
            }
        }
    }

    /// Скорочення 30.11: рекомендований за ситуацією спосіб (логіка ONB-06f, `BaseSync.recommended`) — одна картка;
    /// вибрав інше в «Інших способах» — картка показує вибране.
    private var baseRecommendation: some View {
        let d = model.draft
        let iCloudOn = BaseSync.iCloudAvailable(root: BaseSync.iCloudRoot())
        let rec = BaseSync.recommended(own: false, iCloudOn: iCloudOn, remote: nil).flatMap { OnboardingDraft.Sync(rawValue: $0.rawValue) } ?? .mac
        let title: String, sub: String
        switch d.sync {
        case .icloud: title = "Нова база в iCloud Drive"; sub = "копія на всіх твоїх Mac · історія змін — на цьому Mac"
        case .github: title = "Нова база з приватним GitHub"; sub = "спільна історія на всіх Mac · репозиторій лише приватний"
        case .mac: title = "Нова база на цьому Mac"; sub = "історія змін у git локально · копія — Time Machine"
        }
        let why: String
        if d.sync != rec { why = "Вибрано в «Інших способах»." }
        else if rec == .icloud { why = "Рекомендую, бо iCloud увімкнено: база буде на всіх твоїх Mac без налаштувань." }
        else { why = "Рекомендую, бо iCloud вимкнено: найпростіше — на цьому Mac; копію дасть Time Machine." }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: d.sync == .icloud ? "icloud" : d.sync == .github ? "arrow.triangle.branch" : "laptopcomputer")
                    .font(.z(size: 14)).foregroundStyle(Z.accentText)
                    .frame(width: 34, height: 34).background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.z(size: 14, weight: .semibold))
                    Text(OnboardingDraft.shortPath(d.basePath)).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.text2)
                    Text(sub).font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                Spacer()
            }
            Text(why + " Змінити можна будь-коли в Налаштування → База.").font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            if d.sync == .icloud { iCloudKeepRow }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(14)
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.accent, lineWidth: 2))
    }

    private func question<C: View>(_ n: Int, _ title: String, note: String? = nil, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("\(n)").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.muted)
                    .frame(width: 18, height: 18).background(Z.raised, in: Circle())
                Text(title).font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                Spacer()
                if let note { Text(note).font(.z(size: 12)).foregroundStyle(Z.faint) }
            }
            content()
        }
    }

    private func baseCard(_ title: String, _ sub: String, icon: String, selected: Bool, _ action: @escaping () -> Void) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: selected ? 0 : 14,
                                           bottomTrailingRadius: selected ? 0 : 14, topTrailingRadius: 14)
        return Button(action: action) {
            HStack(spacing: 12) {
                Circle().strokeBorder(selected ? Z.accent : Z.faint, lineWidth: selected ? 5 : 1.5).frame(width: 18, height: 18)
                Image(systemName: icon).font(.z(size: 14)).foregroundStyle(selected ? Z.accentText : Z.muted)
                    .frame(width: 32, height: 32).background(selected ? Z.accent.opacity(0.14) : Z.raised, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.z(size: 13, weight: .semibold))
                    Text(sub).font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(selected ? Z.raised : Z.surface, in: shape)
            .overlay(shape.strokeBorder(selected ? Z.accent : Z.line, lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func pathRow(_ path: String, badge: String?, tint: Color, change: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(OnboardingDraft.shortPath(path)).font(.z(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                if let badge { Badge(text: badge, tint: tint) }
                Spacer()
                LinkButton(title: "Змінити…", action: change)
            }
            // `onboarding-base.md` «Перевірки папки»: одним рядком до системного запиту macOS.
            if let f = OnboardingDraft.protectedFolder(path) {
                Text("macOS спитає, чи можна Lebase відкривати папку «\(f)» — натисни «Дозволити», інакше база не прочитається.")
                    .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Нова з шаблону: шлях, що створю; папка вже є й не порожня — «Використати як є» / «~/lebase-2».
    @ViewBuilder private var newDetails: some View {
        let d = model.draft
        let taken = OnboardingDraft.folderHasNotes(d.expandedBasePath)
        pathRow(d.basePath, badge: taken ? "вже є" : "нова", tint: taken ? Z.yellow : Z.green) { chooseNewLocation() }
        if taken {
            HStack(spacing: 8) {
                Text("Папка вже є і не порожня — нічого в ній не перезапишу.").font(.z(size: 12)).foregroundStyle(Z.text2)
                Spacer()
                Button("Використати як є") { useFolder(d.basePath) }.buttonStyle(PillButtonStyle(height: 26))
                Button("Створити \(OnboardingDraft.freeSibling(d.basePath))") { model.draft.basePath = OnboardingDraft.freeSibling(d.basePath); model.draft.baseTouched = true }
                    .buttonStyle(PillButtonStyle(height: 26))
            }
        }
        let names = d.spheres.filter { !$0.isArchived }.map(\.title)
        (Text("Створю: ") + Text("tasks.md").font(.z(size: 11, design: .monospaced)).foregroundColor(Z.text2)
         + Text(names.isEmpty ? "" : " із секціями \(names.joined(separator: " · "))") + Text(", ")
         + Text("inbox/ meetings/ people/ projects/<сфера>/").font(.z(size: 11, design: .monospaced)).foregroundColor(Z.text2)
         + Text(" і приватну зону." + ((d.about.role ?? "").isEmpty ? "" : " Набір — під «\(d.about.role!.lowercased())».")))
            .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
    }

    /// Моя папка: шлях і тип (визначає аппка), підсумок розбору, режим (крім бази Lebase), налаштування з бази, секрети.
    @ViewBuilder private var ownDetails: some View {
        let ex = model.existing
        pathRow(model.draft.basePath, badge: ex?.kindTitle, tint: ex?.isLebase == true ? Z.accentText : Z.blue) { chooseFolder() }
        if model.analyzing {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("дивлюсь, що там… лише читаю").font(.z(size: 12)).foregroundStyle(Z.muted) }
        } else if let ex {
            Text(ex.summary).font(.z(size: 12)).foregroundStyle(Z.muted)
            if ex.isLebase {
                if let s = ex.settingsSummary {
                    (Text("Знайшов налаштування: ") + Text(s).bold().foregroundColor(Z.text)
                     + Text(ex.settings?.rules == true ? ", правила Збору" : ""))
                        .font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                HStack(spacing: 10) {
                    Toggle("", isOn: Binding(get: { model.draft.adoptSettings != false }, set: { model.adoptBaseSettings($0) }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    Text("Підхопити налаштування з бази").font(.z(size: 13))
                    Text("— «Сфери» і «Джерела» вже заповнено, позначені «з бази»").font(.z(size: 12)).foregroundStyle(Z.faint)
                }
            } else {
                HStack(spacing: 8) {
                    modeChip("Адаптуватись", "працюю у твоїй структурі, нічого не переношу", id: "adapt")
                    modeChip("Перезібрати під формат", "план «було → стане», окрема гілка, оригінал цілий", id: "rebuild")
                }
                studyRow
            }
            if ex.dirty > 0 {
                // `onboarding-base.md` «Перевірки папки»: незакомічене — лише за згодою, мовчазних комітів немає.
                HStack(spacing: 10) {
                    Toggle("", isOn: Binding(get: { model.draft.commitBefore == true }, set: { model.draft.commitBefore = $0 }))
                        .toggleStyle(.checkbox).labelsHidden()
                    Text("У базі \(ex.dirty) \(Plural.uk(ex.dirty, "змінений файл", "змінені файли", "змінених файлів")), ще не збережених в історії, — зберегти поточний стан версією «до Lebase»?")
                        .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                }
                .help("Лише вже відстежувані файли; нові файли й схожі на паролі не додаю")
            }
            if !ex.secrets.isEmpty {
                let toPrivate = ex.secrets.filter { model.draft.secretAction($0) == "private" }.count
                HStack(spacing: 8) {
                    Text("! \(ex.secrets.count) \(Plural.uk(ex.secrets.count, "файл схожий", "файли схожі", "файлів схожі")) на паролі — "
                         + (toPrivate == ex.secrets.count ? "підуть у приватну зону" : "\(toPrivate) у приватну зону") + ", агент їх не бачив")
                        .font(.z(size: 12)).foregroundStyle(Z.yellow)
                    Spacer()
                    LinkButton(title: "Переглянути") { model.secretsOpen = true }
                }
            }
        }
    }

    // ONB-06d
    /// «Аналіз і секрети» 3 (21.11): глибше — агентом, лише читання, з бюджетом; прогрес рядком і «Скасувати».
    @ViewBuilder private var studyRow: some View {
        let usd = String(format: "$%.2f", ExistingStudy.budgetUSD).replacingOccurrences(of: ".", with: ",")
        if model.studying {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Агент вивчає папку — лише читає, до \(usd), файлів-секретів не бачить").font(.z(size: 12)).foregroundStyle(Z.muted)
                Spacer()
                LinkButton(title: "Скасувати") { model.cancelStudy() }.fixedSize()
            }
        } else if let s = model.draft.existingStudy {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Агент вивчив папку").font(.z(size: 12, weight: .semibold))
                    Spacer()
                    LinkButton(title: "Ще раз") { model.startStudy() }.fixedSize()
                }
                // ONB-06d (3): до 6 рядків «мітка: текст» — мітка колонкою, текст можна виділити.
                ForEach(Array(s.split(separator: "\n").enumerated()), id: \.offset) { _, line in
                    let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        if parts.count == 2, parts[0].count <= 16 {
                            Text(parts[0]).font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 72, alignment: .leading)
                            Text(parts[1]).font(.z(size: 12)).foregroundStyle(Z.text2)
                        } else {
                            Text(String(line)).font(.z(size: 12)).foregroundStyle(Z.text2)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                }
            }
            .padding(10).background(Z.raised, in: RoundedRectangle(cornerRadius: 10))
        } else if model.agentReady {
            HStack(spacing: 8) {
                Text(model.studyError ?? "Глибше — агент прочитає нотатки: задачі, міти, люди, проєкти (лише читання, до \(usd)).")
                    .font(.z(size: 12)).foregroundStyle(model.studyError == nil ? Z.muted : Z.yellow).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Вивчити агентом") { model.startStudy() }.buttonStyle(PillButtonStyle(height: 26))
            }
        }
    }

    private func modeChip(_ title: String, _ sub: String, id: String) -> some View {
        let sel = model.draft.existingMode == id
        return Button { model.draft.existingMode = id } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text((sel ? "● " : "○ ") + title).font(.z(size: 12, weight: .semibold)).foregroundStyle(sel ? Z.text : Z.text2)
                Text(sub).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Z.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(sel ? Z.accent : Z.line, lineWidth: sel ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// ONB-06a «Переглянути»: рішення на кожен файл — у приватну зону / не імпортувати / це не секрет.
    private var secretsSheet: some View {
        let files = model.existing?.secrets ?? []
        return VStack(alignment: .leading, spacing: 12) {
            Text("Схожі на паролі").font(.z(size: 16, weight: .bold))
            Text("Агент цих файлів не бачив. «У приватну зону» — переїдуть у me/med (не в git, не в пошуку, агенту заборонено); «Не імпортувати» — лишаться на місці, але не в git; «Це не секрет» — звичайний файл бази.")
                .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(files, id: \.self) { f in
                        HStack(spacing: 10) {
                            Text(f).font(.z(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            SSegmented(options: [("private", "У приватну зону"), ("skip", "Не імпортувати"), ("keep", "Це не секрет")],
                                       selection: Binding(get: { model.draft.secretAction(f) },
                                                          set: { v in var d = model.draft.secretDecisions ?? [:]; d[f] = v; model.draft.secretDecisions = d }))
                        }
                        .padding(.vertical, 8)
                        if f != files.last { Rectangle().fill(Z.hairline).frame(height: 1) }
                    }
                }
            }
            .frame(maxHeight: 320)
            HStack { Spacer(); Button("Готово") { model.secretsOpen = false }.buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 640)
    }

    // ONB-06g: сервіс — поповер «як отримати експорт», папка — одразу вибір; чипи з типом і кількістю, «нагадати» — пунктиром.
    private var importsRow: some View {
        let ready = model.agentReady
        let imports = model.draft.imports ?? [], reminders = (model.draft.importReminders ?? []).compactMap(ImportKind.init(rawValue:))
        return VStack(alignment: .leading, spacing: 8) {
            FlowRow {
                ImportButtons(open: $model.importPopover, disabled: !ready, pick: { model.addImport($0) }, remind: { model.remindImport($0) })
            }
            if !imports.isEmpty || !reminders.isEmpty {
                FlowRow {
                    ForEach(imports, id: \.self) { p in
                        let k = ImportKind(rawValue: model.draft.importKinds?[p] ?? "") ?? .folder
                        ImportChip(title: k.chipTitle(path: p), detail: model.importCounts[p].map(k.countLabel)) { model.removeImport(p) }
                            .help(p)
                            .onAppear { model.countImport(p, k) }
                    }
                    ForEach(reminders, id: \.self) { k in
                        ImportChip(title: k.title, detail: "нагадаю після налаштування", reminder: true) {
                            model.draft.importReminders?.removeAll { $0 == k.rawValue }
                        }
                    }
                }
            }
            if ready {
                Text(ImportKind.caption).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            } else {
                HStack(spacing: 8) {
                    Text(ImportKind.noAgent).font(.z(size: 12)).foregroundStyle(Z.yellow)
                    LinkButton(title: "До кроку «Агент»") { model.draft.step = 1 }.fixedSize()
                }
            }
        }
    }

    /// Питання 3 за ситуацією (`onboarding-base.md`): нова — три варіанти; своя поза хмарою — «Перенести в iCloud Drive…»;
    /// своя вже в iCloud / Dropbox — «вже синхронізується»; база з remote — лишаю як є.
    @ViewBuilder private var syncBlock: some View {
        let d = model.draft
        let ex = d.baseExists ? model.existing : nil
        let iCloudOn = BaseSync.iCloudAvailable(root: BaseSync.iCloudRoot())
        // ONB-06f: «РАДИМО» за ситуацією, а не завжди на iCloud.
        let rec = BaseSync.recommended(own: d.baseExists, iCloudOn: iCloudOn, remote: ex?.remote).flatMap { OnboardingDraft.Sync(rawValue: $0.rawValue) }
        if let r = ex?.remote, BaseSync.githubRepo(remote: r) == nil {
            // Чужий remote (свій сервер) — без мітки, лишаю як є.
            HStack(spacing: 8) {
                Badge(text: "Свій git-сервер", tint: Z.accentText)
                Text("свій git: \(r) — лишаю як є").font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1).truncationMode(.middle)
            }
        } else if let c = ex?.cloud, c != "iCloud" {
            HStack(spacing: 8) {
                Badge(text: "вже в \(c)", tint: Z.blue)
                Text("вже синхронізується через \(c) — історія змін лишиться на цьому Mac").font(.z(size: 12)).foregroundStyle(Z.muted)
            }
        } else {
            let inICloud = ex?.cloud == "iCloud"
            let pick: (OnboardingDraft.Sync) -> Void = { v in
                if v == .icloud, d.baseExists, !inICloud { model.confirmICloudMove = true; return }
                model.draft.sync = v; model.draft.syncChosen = true
                if v != .icloud { model.draft.moveToICloud = nil }
                if !d.baseExists {
                    if v == .icloud { model.draft.basePath = OnboardingDraft.icloudBase }
                    else if model.draft.basePath == OnboardingDraft.icloudBase { model.draft.basePath = "~/lebase" }
                }
            }
            let icloudTitle = !d.baseExists ? "iCloud Drive" : inICloud ? "вже в iCloud" : "Перенести в iCloud Drive…"
            let ghRemote = BaseSync.githubRepo(remote: ex?.remote)
            VStack(alignment: .leading, spacing: 8) {
                SSegmented(options: [(OnboardingDraft.Sync.mac, "Лише цей Mac"), (.icloud, icloudTitle), (.github, "Приватний GitHub")],
                           selection: Binding(get: { model.draft.sync }, set: { pick($0) }), recommended: rec)
                // ONB-06c: таблиця різниці; клік по стовпчику = вибір.
                SyncCompareTable(selection: d.sync, iCloudOn: iCloudOn, recommended: rec) { pick($0) }
                if let ghRemote, d.sync == .github {
                    // ONB-06f: своя папка з remote на GitHub — підхоплюємо наявний репозиторій.
                    (Text("Знайшов remote ") + Text(ghRemote).font(.z(size: 11, design: .monospaced)).foregroundColor(Z.text)
                     + Text(" на GitHub — підхоплю його, історія вже там. Вхід кодом, якщо ще не увійдено."))
                        .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                } else if let ghRemote, d.sync == .mac {
                    SHint("Remote \(ghRemote) лишиться — вимкнути синк з GitHub можна в Налаштування → База.")
                } else {
                    SHint(syncHint(own: d.baseExists, inICloud: inICloud))
                        .onAppear { if d.sync == .mac { model.checkTimeMachine() } }
                        .onChange(of: d.sync) { _, v in if v == .mac { model.checkTimeMachine() } }
                }
                if d.sync == .icloud { iCloudKeepRow }
                if d.sync == .github {
                    if ghRemote == nil {
                        HStack(spacing: 8) {
                            Text("Репозиторій").font(.z(size: 12)).foregroundStyle(Z.muted)
                            TextField("", text: $model.draft.githubRepo).textFieldStyle(ZFieldStyle()).frame(width: 220)
                        }
                    }
                    if GitHubLogin.preferred { githubDeviceRow } else { ghStatusRow }
                }
            }
        }
    }

    /// ONB-06f: iCloud — тека бази має лишатися на Mac. Програмно «Зберігати завантаженим» не ставимо (публічного API
    /// немає, 23.11) — одразу варіант «Як зробити вручну».
    private var iCloudKeepRow: some View {
        HStack(alignment: .top, spacing: 8) {
            Text("!").font(.z(size: 12, weight: .bold)).foregroundStyle(Z.yellow)
            VStack(alignment: .leading, spacing: 4) {
                (Text("Що врахувати: ").bold() + Text("тека бази має лишатися на цьому Mac. Познач її «Зберігати завантаженим» — інакше з «Оптимізувати сховище Mac» macOS може прибрати файли з диска, і Збір їх не прочитає."))
                    .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                if model.iCloudHowTo {
                    Text("Як зробити вручну: Finder → правий клік на теці бази → «Зберігати завантаженим».").font(.z(size: 12)).foregroundStyle(Z.muted)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    LinkButton(title: "Як зробити вручну") { model.iCloudHowTo = true }.fixedSize()
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Z.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Z.yellow.opacity(0.3)))
    }

    /// З `gh`: чи увійдено — одразу при виборі GitHub, без чекання збірки.
    @ViewBuilder private var ghStatusRow: some View {
        HStack(spacing: 8) {
            switch model.ghAuth {
            case .ok(let login)?:
                Text("✓ GitHub: увійдено як \(login)").font(.z(size: 12)).foregroundStyle(Z.green)
                Spacer()
            case .loggedOut?:
                Text("GitHub CLI є, але вхід не виконано — без нього репозиторій не створиться").font(.z(size: 12)).foregroundStyle(Z.yellow)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Увійти…") { model.ghLoginFromStep() }.buttonStyle(PillButtonStyle(primary: true, height: 26))
            case .missing?:
                Text("Потрібен GitHub CLI: brew install gh — або вибери «Лише цей Mac», підключиш потім").font(.z(size: 12)).foregroundStyle(Z.yellow)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
            default:
                ProgressView().controlSize(.small)
                Text("перевіряю вхід у GitHub…").font(.z(size: 12)).foregroundStyle(Z.muted)
                Spacer()
            }
        }
        .onAppear { model.checkGhAuth() }
    }

    /// Без `gh`: вхід у GitHub кодом прямо на кроці (ONB-06c) — на збірці репозиторій створюється вже з токеном.
    /// Чекає дизайну: стани рядком тими самими компонентами, що й аркуш GitHub у Налаштування → База.
    @ViewBuilder private var githubDeviceRow: some View {
        HStack(spacing: 8) {
            switch ghDevice.phase {
            case .idle:
                Text("Увійди в GitHub — код введеш у браузері").font(.z(size: 12)).foregroundStyle(Z.muted)
                Spacer()
                Button("Увійти в GitHub кодом") { ghDevice.start() }.buttonStyle(PillButtonStyle(primary: true, height: 26))
            case .asking:
                ProgressView().controlSize(.small)
                Text("питаю код у GitHub…").font(.z(size: 12)).foregroundStyle(Z.muted)
                Spacer()
            case .code(let c):
                Text(c).font(.z(size: 15, weight: .bold, design: .monospaced)).textSelection(.enabled)
                Text("чекаю підтвердження в браузері…").font(.z(size: 12)).foregroundStyle(Z.muted)
                Spacer()
                Button("Скопіювати і відкрити GitHub") {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(c, forType: .string)
                    NSWorkspace.shared.open(URL(string: "https://github.com/login/device")!)
                }.buttonStyle(PillButtonStyle(primary: true, height: 26))
                LinkButton(title: "Скасувати") { ghDevice.cancel() }.fixedSize()
            case .done(let login):
                Text("✓ увійдено як \(login)").font(.z(size: 12)).foregroundStyle(Z.green)
                Spacer()
            case .error(let e):
                Text(e).font(.z(size: 12)).foregroundStyle(Z.yellow).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Ще раз") { ghDevice.start() }.buttonStyle(PillButtonStyle(height: 26))
            }
        }
        .onAppear { ghDevice.refresh() }
    }

    private func syncHint(own: Bool, inICloud: Bool) -> String {
        switch model.draft.sync {
        case .icloud:
            if !own { return "Нова база ляже в iCloud Drive/lebase — на всіх твоїх Mac. Історія змін лишається на кожному Mac своя." }
            return inICloud ? "Папка вже в iCloud Drive — на всіх твоїх Mac. Історія змін — на цьому Mac."
                : "Під час «Налаштувати» перенесу папку в iCloud Drive/Lebase. Історія змін — на цьому Mac."
        case .github:
            return own ? "Папка лишається на місці; історія і копія — у приватному репо. Далі — вхід у GitHub кодом."
                : "Спільна історія на всіх Mac. Далі — вхід у GitHub кодом; репозиторій лише приватний."
        case .mac:
            switch model.timeMachine {
            case .off?: return "Time Machine вимкнено — копії бази немає. Увімкни її в Системних параметрах або вибери iCloud / GitHub; нагадаю в «Плані»."
            case .on?: return model.timeMachine!.label() + " — копія бази буде там."
            case nil: return "Порада: увімкни Time Machine — інакше копії бази немає."
            }
        }
    }

    private var baseInfo: String {
        let d = model.draft
        if d.baseExists, model.existing?.isLebase == true { return "Готова база — нічого не перезаписую. Змінити налаштування можна потім у Налаштуваннях." }
        if d.path == .existing { return "Шлях «У мене вже є»: цей крок іде одразу після «Агента» — сфери на наступних кроках агент запропонує з проєктів у цій папці." }
        if d.path == .fresh, !d.baseExists { return "Обрано на «Старті»: «Почати з нуля». Є старі нотатки — перемкни на «Моя папка», нічого не загубиться." }
        return "Приватна зона (me/med) не потрапляє в git і пошук, відкривається через Touch ID; агенту її заборонено."
    }

    private func pickNewBase() {
        guard model.draft.baseExists else { return }
        model.draft.baseTouched = true
        model.switchToNewBase()
    }

    /// «Моя папка»: поточна база аппки, якщо є, інакше вибір папки. Скасували діалог — вибір лишається попереднім.
    private func pickOwnFolder() {
        guard !model.draft.baseExists else { return }
        if app.lebase.looksValid {
            useFolder(app.lebase.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
        } else {
            chooseFolder()
        }
    }

    private func useFolder(_ path: String) {
        model.draft.baseTouched = true
        model.useExistingFolder(path)
    }


    private func chooseFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Вибрати"
        p.message = "Папка з нотатками: Obsidian, Markdown або база Lebase"
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url else { return }
        if let why = OnboardingDraft.folderProblem(u.path) { app.showToast(why); return }
        useFolder(u.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
    }

    /// Де створити нову базу: вибрана папка — батьківська, база — `<вона>/lebase`.
    private func chooseNewLocation() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true; p.prompt = "Тут"
        p.message = "Де створити нову базу — у вибраній папці зʼявиться lebase/"
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url else { return }
        if let why = OnboardingDraft.folderProblem(u.path) { app.showToast(why); return }
        model.draft.basePath = u.appendingPathComponent("lebase").path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        model.draft.baseTouched = true
        if model.draft.sync == .icloud, !u.path.contains("Mobile Documents") { model.draft.sync = .mac }
    }

    // 7. Ритм і вигляд

    private var rhythmStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            header("Ритм і вигляд", "Коли збирати порядок денний і як усе виглядатиме. Усе змінюється пізніше в Налаштуваннях (⌘,).")
            SCard("Збір — нове з джерел") {
                SRow("Коли") {
                    HStack(spacing: 6) {
                        ForEach([("Ранок", "09:00"), ("Обід", "13:30"), ("Вечір", "18:00")], id: \.1) { name, t in
                            Chip(title: "\(name) \(t.hasPrefix("0") ? String(t.dropFirst()) : t)", selected: model.draft.times.contains(t)) {
                                if model.draft.times.contains(t) { model.draft.times.removeAll { $0 == t } } else { model.draft.times = (model.draft.times + [t]).sorted() }
                            }
                        }
                    }
                }
                SRow("Дні", last: true) { SSegmented(options: [(true, "Пн–Пт"), (false, "щодня")], selection: $model.draft.weekdaysOnly) }
            }
            SCard("Швидкий доступ і дозволи macOS") {
                SRow("⌥ Space") { Text("записати задачу, нотатку або дати агенту — з будь-якого місця · працює").font(.z(size: 12)).foregroundStyle(Z.text2) }
                SRow("правий ⌘") {
                    HStack {
                        Text("відкрити Lebase одним натиском · потрібен «Універсальний доступ»").font(.z(size: 12)).foregroundStyle(Z.text2)
                        Spacer()
                        if Permissions.accessibilityGranted { Badge(text: "дозволено", tint: Z.green) }
                        else { Button("Дати доступ") { Permissions.requestAccessibility(); Permissions.openAccessibilitySettings() } }
                    }
                }
                SRow("сповіщення") {
                    HStack {
                        Text("агент питає, закінчив або щось пішло не так").font(.z(size: 12)).foregroundStyle(Z.text2)
                        Spacer()
                        Button("Дозволити") { Notifier.shared.setup() }
                    }
                }
                SRow("автозапуск", last: true) {
                    SSwitch("стартувати разом з Mac", isOn: Binding(get: { UserDefaults.standard.object(forKey: "onbAutostart") as? Bool ?? true },
                                                                   set: { UserDefaults.standard.set($0, forKey: "onbAutostart"); model.objectWillChange.send() }))
                }
            }
            SCard("Вигляд") {
                SRow("Навігація") {
                    NavStylePicker(selection: Binding(get: { NavStyle(rawValue: model.draft.nav) ?? .auto }, set: { model.draft.nav = $0.rawValue }))
                        .frame(height: 170)
                }
                SRow("Тема", last: true) {
                    SSegmented(options: [("system", "Системна"), ("dark", "Темна"), ("light", "Світла")], selection: Binding(
                        get: { model.draft.theme }, set: { model.draft.theme = $0; AppTheme.current = AppTheme(rawValue: $0) ?? .system }))
                }
            }
        }
    }

    // 8. План

    private var planStep: some View {
        let d = model.draft
        let focus = d.spheres.first { $0.code == d.focus }?.title
        let syncText = d.sync == .mac ? "лише цей Mac" : d.sync == .icloud ? "iCloud Drive" : "приватний GitHub \(d.githubRepo)"
        return VStack(alignment: .leading, spacing: 14) {
            header("Ось що я налаштую", "Перевір — і натисни «Налаштувати». Нічого не створюється до цього моменту.")
                .onAppear { if model.agentReady { model.fillZvodkaInstruction() } }   // ONB-08a
            VStack(spacing: 0) {
                planRow("База", baseSummary, step: 5)
                planRow("Сфери", d.spheres.isEmpty ? "—" : d.spheres.map { $0.title + ($0.code == d.focus ? " (фокус)" : "") }.joined(separator: " · "), step: 3)
                planRow("Джерела", { let on = d.sources.filter(\.enabled).count; return on == 0 ? "як підключено в Claude Code, сфери — за змістом" : "\(on) вибрано, розкладено по сферах" }(), step: 4)
                planRow("Агент", "\(model.agentReady ? (app.agent.useApiKey ? "API-ключ" : "мій Claude") : "не підключено") · назовні \(AgentExternal(rawValue: d.external)?.title ?? d.external) · \(app.agent.useApiKey ? Self.usdLimitLabel(d.dailyLimitUSD ?? app.agent.dailyLimitUSD) : d.dailyLimit == 0 ? "без ліміту" : "до \(d.dailyLimit) запусків на день")", step: 1)
                planRow("Про тебе", [d.about.role, d.about.formal == true ? "на ви" : "на ти"].compactMap { $0 }.joined(separator: " · "), step: 2)
                planRow("Ритм", "збір \(d.times.joined(separator: ", ")), \(d.weekdaysOnly ? "Пн–Пт" : "щодня") · ⌥Space · \(NavStyle(rawValue: d.nav)?.title.lowercased() ?? d.nav)", step: 6)
                zvodkaPlanRow
                // Скорочення 30.11: вибір кроку «Допоможи розробці».
                if OnboardingDraft.statsStep {
                    Rectangle().fill(Z.hairline).frame(height: 1)
                    planRow("Розробнику", d.shareStats == true ? "цифри раз на тиждень" : d.shareStats == false ? "не ділюсь" : "ще не вибрано",
                            step: OnboardingDraft.statsStepIndex, last: true)
                }
            }
            .surface(14)
            if let f = focus { SHint("Фокус ⌘⇧S — «\(f)»") }
            modulesPlan
            info("Усе змінюється в Налаштуваннях (⌘,).")
        }
    }

    /// ONB-08, рядок «База»: папка · режим · синк · N файлів у приватну зону.
    private var baseSummary: String {
        let d = model.draft, ex = d.baseExists ? model.existing : nil
        let mode = !d.baseExists ? "нова з шаблону" : ex?.isLebase == true ? "готова база" : d.existingMode == "rebuild" ? "перезбираю" : "адаптуюсь"
        let sync = ex?.remote != nil ? "приватний GitHub (вже є)" : ex?.cloud.map { "вже в \($0)" }
            ?? (d.sync == .mac ? "лише цей Mac" : d.sync == .icloud ? (d.moveToICloud == true ? "перенесу в iCloud Drive" : "iCloud Drive") : "приватний GitHub \(d.githubRepo)")
        let priv = (ex?.secrets ?? []).filter { d.secretAction($0) == "private" }.count
        let tmOff = d.sync == .mac && ex?.remote == nil && ex?.cloud == nil && model.timeMachine == .off
        return [d.basePath, mode, sync, priv > 0 ? "\(priv) у приватну зону" : nil,
                tmOff ? "⚠ Time Machine вимкнено — копії бази немає" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    // ONB-08 «Модулі з коробки» (скорочення 30.11): лише MOD-30–32 (готові, без агента; типово за календарем).
    // Шаблони під роль і «+ Попросити свій» — у Лабораторії; уже вибрані в старій чернетці лишаються видимими, щоб нічого не ставилось потай.
    private var modulesPlan: some View {
        let d = model.draft
        let builtins = d.builtinModules ?? BuiltinModules.defaults(app.calendar)
        let templates = ModuleTemplates.forRole(d.about.role).filter { (d.modules ?? []).contains($0.id) }
        return VStack(alignment: .leading, spacing: 8) {
            Text("Модулі з коробки").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(BuiltinModules.all) { b in
                    moduleTile(name: b.name, about: b.about, icon: b.icon, agent: false, on: builtins.contains(b.id)) { v in
                        var list = model.draft.builtinModules ?? BuiltinModules.defaults(app.calendar)
                        if v { if !list.contains(b.id) { list.append(b.id) } } else { list.removeAll { $0 == b.id } }
                        model.draft.builtinModules = list
                    }
                }
                ForEach(templates) { t in
                    moduleTile(name: t.name, about: t.about, icon: t.icon, agent: true, on: (d.modules ?? []).contains(t.id),
                               disabled: !model.agentReady) { v in
                        var list = model.draft.modules ?? []
                        if v { list.append(t.id) } else { list.removeAll { $0 == t.id } }
                        model.draft.modules = list
                    }
                }
                // ONB-08: свої — «попросив ти»; вимкнути = прибрати.
                ForEach(d.askedModules ?? [], id: \.self) { text in
                    moduleTile(name: text, about: "попросив ти", icon: "sparkles", agent: true, on: true, disabled: !model.agentReady) { v in
                        if !v { model.draft.askedModules?.removeAll { $0 == text } }
                    }
                }
            }
            SHint("Свої модулі й шаблони під роль — у Лабораторії, коли освоїшся.")
        }
    }

    private func addAskedModule() {
        let t = model.askedModule.trimmed
        guard !t.isEmpty else { return }
        if !(model.draft.askedModules ?? []).contains(t) { model.draft.askedModules = (model.draft.askedModules ?? []) + [t] }
        model.askedModule = ""; model.askingModule = false
    }

    private func moduleTile(name: String, about: String, icon: String, agent: Bool, on: Bool, disabled: Bool = false,
                            set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 10) {
            Toggle("", isOn: Binding(get: { on }, set: set)).toggleStyle(.switch).labelsHidden().controlSize(.small)
            Image(systemName: icon).font(.z(size: 13)).foregroundStyle(on ? Z.accentText : Z.muted).frame(width: 18)
            (Text(name).font(.z(size: 13, weight: .semibold)) + Text(" · " + about).font(.z(size: 13)).foregroundStyle(Z.muted))
                .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            if agent { Badge(text: "агент", tint: Z.accentText) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(on ? Z.raised : Z.surface))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Z.accent : Z.hairline, lineWidth: on ? 2 : 1))
        .opacity(disabled ? 0.5 : 1).disabled(disabled)
        .accessibilityElement(children: .combine)
    }

    // ONB-08a: «Збір» — підсумок одним рядком; «змінити» розгортає «Як збиратиму · підібрав під <роль>» на місці.
    private var zvodkaLook: [String] { model.draft.zvodkaLook ?? LebaseConfig.Zvodka.look(forRole: model.draft.about.role) }
    private var zvodkaRoutes: [String] {
        model.draft.sources.flatMap { b in
            (b.routes ?? []).compactMap { r in r.sphere.map { code in "\(r.match) → \(model.draft.spheres.first { $0.code == code }?.title ?? code)" } }
        }
    }

    private var zvodkaPlanRow: some View {
        let d = model.draft
        let look = zvodkaLook
        let role = d.about.role.flatMap { $0.isEmpty ? nil : $0 }
        // Скорочення 30.11: згорнуто одним рядком «під <роль>»; «змінити» розгортає «Як збиратиму».
        let summary = (role.map { "під \($0.lowercased())" } ?? "типовий набір") + " · шукаю \(look.count) \(Plural.uk(look.count, "тип", "типи", "типів"))"
            + (zvodkaRoutes.isEmpty ? "" : " · \(zvodkaRoutes.count) \(Plural.uk(zvodkaRoutes.count, "правило", "правила", "правил"))")
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("Збір").font(.z(size: 13, weight: .semibold)).frame(width: 90, alignment: .leading)
                Text(summary).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                Spacer()
                LinkButton(title: model.zvodkaPlanOpen ? "згорнути ▴" : "змінити") { withMotion { model.zvodkaPlanOpen.toggle() } }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            if model.zvodkaPlanOpen {
                VStack(alignment: .leading, spacing: 10) {
                    Text(role.map { "ЯК ЗБИРАТИМУ · ПІДІБРАВ ПІД \($0.uppercased())" } ?? "ЯК ЗБИРАТИМУ")
                        .font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted)
                    FlowRow {
                        ForEach(LebaseConfig.Zvodka.lookAll, id: \.id) { item in
                            let on = look.contains(item.id)
                            if on || role != nil {
                                Chip(title: (on ? "✓ " : "") + item.title, selected: on) {
                                    var l = look
                                    if on { l.removeAll { $0 == item.id } } else { l.append(item.id) }
                                    model.draft.zvodkaLook = l
                                }
                            }
                        }
                        // ONB-08a «+ своє» — у «Своя інструкція» чернетки.
                        LookCustomChip { what in model.draft.zvodkaInstruction = ZvodkaRule.addingLook(what, to: model.draft.zvodkaInstruction ?? "") }
                    }
                    if role == nil && (d.about.text ?? "").trimmed.isEmpty {
                        Text("Поки мало знаю про тебе — почну з типового набору і підлаштуюсь після перших зборів.")
                            .font(.z(size: 12)).foregroundStyle(Z.muted)
                    } else {
                        HStack(spacing: 6) {
                            Text("Своя інструкція").font(.z(size: 12)).foregroundStyle(Z.muted)
                            if model.instructionFilling { ProgressView().controlSize(.mini); Text("агент складає з того, що ти розповів…").font(.z(size: 11)).foregroundStyle(Z.faint) }
                        }
                        TextField("напр. «Рахунки клієнтам — у Фриланс. #random і розсилки — ігнорувати.»",
                                  text: Binding(get: { model.draft.zvodkaInstruction ?? "" }, set: { model.draft.zvodkaInstruction = $0 }), axis: .vertical)
                            .textFieldStyle(ZFieldStyle()).lineLimit(2...4)
                        if !zvodkaRoutes.isEmpty {
                            HStack(spacing: 8) {
                                Text("Куди класти:").font(.z(size: 12)).foregroundStyle(Z.muted)
                                ForEach(zvodkaRoutes.prefix(2), id: \.self) { r in
                                    Text(r).font(.z(size: 11, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(Z.raised, in: RoundedRectangle(cornerRadius: 5))
                                }
                                if zvodkaRoutes.count > 2 { Text("ще \(zvodkaRoutes.count - 2)").font(.z(size: 12)).foregroundStyle(Z.accentText) }
                            }
                        }
                    }
                    Text("далі вчуся з твоїх правок у Зборі · змінити — Налаштування → Збір").font(.z(size: 11)).foregroundStyle(Z.faint)
                }
                .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
                .onAppear { if model.agentReady { model.fillZvodkaInstruction() } }   // ONB-08a
                .background(Z.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.hairline))
                .padding(EdgeInsets(top: 0, leading: 16, bottom: 12, trailing: 16))
            }
        }
    }

    private func planRow(_ t: String, _ v: String, step: Int, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(t).font(.z(size: 13, weight: .semibold)).frame(width: 90, alignment: .leading)
                Text(v).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                Spacer()
                LinkButton(title: "змінити") { model.draft.step = step }
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            if !last { Rectangle().fill(Z.hairline).frame(height: 1) }
        }
    }

    // MARK: Розмова, збірка, готово, повернення

    /// Макет «Налаштування розмовою»: чат з агентом (кнопки-відповіді, поле як скрізь), праворуч «Що я вже зрозумів».
    private var chat: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(Array(model.chatLog.enumerated()), id: \.offset) { i, t in
                                if t.mine {
                                    let shown = OnboardingChat.display(t.text)
                                    VStack(alignment: .trailing, spacing: 4) {
                                        Text(shown.text).font(.z(size: 13))
                                        if let a = shown.attachment {
                                            Label("вкладення: \(a)", systemImage: "paperclip").font(.z(size: 11)).foregroundStyle(Z.muted)
                                        }
                                    }
                                    .padding(.horizontal, 13).padding(.vertical, 9)
                                        .background(Z.raised, in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 4, topTrailingRadius: 16))
                                        .overlay(UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 4, topTrailingRadius: 16).strokeBorder(Z.line))
                                        .frame(maxWidth: 420, alignment: .trailing).frame(maxWidth: .infinity, alignment: .trailing)
                                } else {
                                    VStack(alignment: .leading, spacing: 8) {
                                        Text(t.text).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                                        if i == model.chatLog.count - 1 {
                                            ForEach(model.chatQuestions, id: \.text) { q in
                                                VStack(alignment: .leading, spacing: 6) {
                                                    Text(q.text).font(.z(size: 13))
                                                    FlowRow {
                                                        ForEach(Array(q.options.enumerated()), id: \.offset) { j, o in
                                                            Button(o) { model.sendChat("\(q.text) — \(o)") }
                                                                .buttonStyle(PillButtonStyle(primary: j == 0, height: 28))
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                    .frame(maxWidth: 460, alignment: .leading)
                                }
                            }
                            if model.chatBusy { HStack(spacing: 8) { ProgressView().controlSize(.small); Text("агент думає…").font(.z(size: 12)).foregroundStyle(Z.muted) } }
                            if let e = model.suggestError { Text(e).font(.z(size: 12)).foregroundStyle(Z.yellow) }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .padding(EdgeInsets(top: 22, leading: 26, bottom: 12, trailing: 26))
                    }
                    .onChange(of: model.chatLog.count) { _, _ in withAnimation { proxy.scrollTo("end") } }
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 6) {
                        Button("Перейти до кроків") { model.screen = .steps; model.draft.step = 1 }
                        if !model.agentReady { Text("Спершу підключи агента — крок «Агент»").font(.z(size: 12)).foregroundStyle(Z.yellow) }
                    }
                    if let a = model.chatAttachment {
                        HStack(spacing: 6) {
                            Image(systemName: "paperclip").font(.z(size: 11))
                            Text(a.name).font(.z(size: 12)).lineLimit(1)
                            Button { model.chatAttachment = nil } label: { Image(systemName: "xmark").font(.z(size: 9, weight: .bold)) }
                                .buttonStyle(.plain).accessibilityLabel("Прибрати вкладення")
                        }
                        .foregroundStyle(Z.text2).padding(.horizontal, 10).frame(height: 24).background(Z.raised, in: Capsule())
                    }
                    HStack(spacing: 10) {
                        // ONB-12: скріпка — текстовий файл агенту разом з повідомленням.
                        Button { model.attachToChat() } label: { Image(systemName: "paperclip").font(.z(size: 14)) }
                            .buttonStyle(.plain).frame(width: 34, height: 34).background(Z.surface, in: Circle()).overlay(Circle().strokeBorder(Z.line))
                            .foregroundStyle(Z.muted).disabled(!model.agentReady).accessibilityLabel("Прикріпити файл")
                        TextField("", text: $model.chatInput, prompt: Text("Розкажи ще або відповідай кнопками…"), axis: .vertical)
                            .textFieldStyle(.plain).font(.z(size: 14)).lineLimit(1...4).onSubmit { model.sendChat(model.chatInput) }
                        Button { model.sendChat(model.chatInput) } label: { Image(systemName: "arrow.up").font(.z(size: 14, weight: .bold)) }
                            .buttonStyle(.plain).frame(width: 34, height: 34)
                            .background(model.chatInput.trimmed.isEmpty ? Z.accent.opacity(0.3) : Z.accent, in: Circle()).foregroundStyle(Z.onAccent)
                            .disabled((model.chatInput.trimmed.isEmpty && model.chatAttachment == nil) || model.chatBusy || !model.agentReady).accessibilityLabel("Надіслати")
                    }
                    .padding(.leading, 6).padding(.trailing, 6).frame(minHeight: 46)
                    .background(Z.raised, in: RoundedRectangle(cornerRadius: 23)).overlay(RoundedRectangle(cornerRadius: 23).strokeBorder(Z.line))
                }
                .padding(EdgeInsets(top: 12, leading: 26, bottom: 16, trailing: 26))
                .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
            }
            .frame(maxWidth: .infinity)
            understood.frame(width: 320)
        }
    }

    private var understood: some View {
        let d = model.draft
        let s = model.chatSetup
        let focus = d.spheres.first { $0.code == d.focus }?.title
        let rows: [(String, String?)] = [
            ("Роль", d.about.role.flatMap { $0.isEmpty ? nil : $0 }),
            ("Сфери", d.spheres.isEmpty ? nil : d.spheres.map { $0.title + ($0.title == focus ? " ★" : "") }.joined(separator: ", ")),
            ("Джерела", (s?.sources ?? []).isEmpty ? nil : s!.sources!.joined(separator: ", ")),
            ("Що вже є", s?.existing),
            ("Ритм", s?.times.map { $0.joined(separator: ", ") }),
            ("Агент", model.agentReady ? (AppModel.shared.agent.useApiKey ? "API-ключ" : "мій Claude") : nil),
            ("Вигляд", nil),
        ]
        return VStack(alignment: .leading, spacing: 0) {
            Text("ЩО Я ВЖЕ ЗРОЗУМІВ").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted).padding(.bottom, 8)
            ForEach(rows, id: \.0) { k, v in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(v == nil ? "·" : "✓").foregroundStyle(v == nil ? Z.faint : Z.green).frame(width: 12)
                    Text(k).font(.z(size: 13)).foregroundStyle(Z.muted).frame(width: 80, alignment: .leading)
                    Text(v ?? "—").font(.z(size: 13)).foregroundStyle(v == nil ? Z.faint : Z.text).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 8)
                .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
            }
            Spacer()
            Button("Показати план") { model.draft.step = 7; model.screen = .steps }
                .buttonStyle(PillButtonStyle(primary: true, height: 34)).disabled(d.spheres.isEmpty)
        }
        .padding(EdgeInsets(top: 20, leading: 18, bottom: 20, trailing: 18))
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Z.sidebar)
        .overlay(alignment: .leading) { Rectangle().fill(Z.hairline).frame(width: 1) }
    }

    /// ONB-09: Telegram-сервер є, але без входу — збір не бачитиме чатів.
    private var telegramWaiting: Bool {
        (app.mcpServers ?? []).contains { $0.name.lowercased().contains("telegram") && $0.status == .needsAuth }
            && !model.draft.sources.contains { $0.name == TelegramSetup.serverName && $0.enabled }
    }

    // ONB-09 / ONB-09a
    private var buildView: some View {
        let failed = model.build.filter { if case .failed = $0.state { return true }; return false }.count
        let done = model.build.filter { switch $0.state { case .pending, .running: return false; default: return true } }.count
        return HStack(spacing: 0) {
            sidebar(current: 7, interactive: false)
            Rectangle().fill(Z.hairline).frame(width: 1)
            VStack(alignment: .leading, spacing: 16) {
                Text("Збираю твій Lebase").font(.z(size: 24, weight: .bold))
                Text(failed == 0 ? "Можна вже користуватись ⌥Space — решта доробиться у фоні."
                     : failed == 1 ? "Майже все готово. Одна річ не вийшла — вона не блокує, можна виправити зараз або пізніше."
                     : "Майже все готово. \(failed) \(Plural.uk(failed, "річ", "речі", "речей")) не вийшли — жодна не блокує, можна виправити зараз або пізніше.")
                    .font(.z(size: 14)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                // ONB-09: смуга прогресу — частка завершених кроків збірки.
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Z.raised)
                        Capsule().fill(Z.accent).frame(width: g.size.width * CGFloat(done) / CGFloat(max(1, model.build.count)))
                    }
                }
                .frame(height: 8).animation(Motion.appear(0.3), value: done)
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if telegramWaiting {
                            HStack(spacing: 12) {
                                Text("!").foregroundStyle(Z.yellow).bold().frame(width: 18)
                                Text("Telegram чекає входу").font(.z(size: 14))
                                Spacer()
                            }
                            .padding(.horizontal, 14).padding(.vertical, 10)
                            Rectangle().fill(Z.hairline).frame(height: 1)
                        }
                        ForEach(model.build) { it in
                            buildRow(it)
                            Rectangle().fill(Z.hairline).frame(height: 1)
                        }
                    }
                    .surface(14)
                }
                if failed > 0 {
                    // ONB-09a: куди йде невдале — без обіцянок нагадування (рішення 20.11).
                    HStack(alignment: .top, spacing: 10) {
                        Text("i").font(.z(size: 12, weight: .bold)).foregroundStyle(Z.accentText)
                        Text("Що не вийшло, можна виправити й пізніше: Налаштування → Загальне показує, що заважає, з кнопкою виправити.")
                            .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading).surface(12)
                }
                if telegramWaiting && !model.telegramLater {
                    HStack(spacing: 12) {
                        Text("Telegram: увійди, щоб збір бачив чати").font(.z(size: 13))
                        Spacer()
                        Button("Увійти") { model.telegramOpen = true }.buttonStyle(PillButtonStyle(primary: true, height: 28))
                        Button("Пізніше") { model.telegramLater = true }.buttonStyle(PillButtonStyle(height: 28))
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Z.yellow.opacity(0.1), in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.yellow.opacity(0.35)))
                }
                HStack {
                    Spacer()
                    // Доступне одразу: збірка йде далі у фоні, фішки — поки вона доробляється.
                    Button("Далі — знайомство з фішками") { model.finish(); model.tourDone = []; model.screen = .tour }
                        .buttonStyle(PillButtonStyle(primary: true, height: 34)).keyboardShortcut(.defaultAction)
                }
            }
            .padding(EdgeInsets(top: 44, leading: 32, bottom: 24, trailing: 32))
        }
        // ONB-09 «Увійти» — той самий вхід, що на кроці «Джерела» (SET-03e); після «Зберегти» — джерело в конфіг.
        .sheet(isPresented: $model.telegramOpen) {
            TelegramSourceCard(onClose: { model.telegramOpen = false; app.refreshMcp() }) { b in
                app.updateConfig { c in c.sources = c.sources.filter { $0.name != b.name } + [b] }
                model.draft.sources.removeAll { $0.name == b.name }
                model.draft.sources.append(b)
                model.telegramOpen = false; app.refreshMcp()
            }
            .padding(20).frame(width: 560).background(Z.window).environmentObject(app)
        }
    }

    @ViewBuilder private func buildRow(_ it: OnboardingModel.BuildItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Group {
                    switch it.state {
                    case .pending: Text("·").foregroundStyle(Z.faint)
                    case .running: ProgressView().controlSize(.small)
                    case .ok: Image(systemName: "checkmark").foregroundStyle(Z.green)
                    case .failed: Text("!").foregroundStyle(Z.yellow).bold()
                    case .skipped: Text("—").foregroundStyle(Z.faint)
                    }
                }
                .frame(width: 18)
                Text(it.title).font(.z(size: 14))
                if case .ok(let note?) = it.state { Text("· \(note)").font(.z(size: 12)).foregroundStyle(Z.muted) }
                Spacer()
            }
            if case .failed(let e) = it.state {
                VStack(alignment: .leading, spacing: 8) {
                    Text(e).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) { buildActions(it.id) }
                    if it.id == "agent", model.buildApiKey {
                        ApiKeyEntry(width: 240) { model.savedBuildApiKey() }
                    }
                }
                .padding(.leading, 30)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    /// Свої дії на кожну помилку (ONB-09a); решта — «Ще раз / Пропустити».
    @ViewBuilder private func buildActions(_ id: String) -> some View {
        switch id {
        case "sync" where model.draft.sync == .github:
            if OnboardingModel.ghPath != nil { Button("Увійти ще раз") { model.githubLogin() }.buttonStyle(PillButtonStyle(primary: true)) }
            else { Button("Ще раз") { model.retry(id) } }
            Button("Залишити лише Mac") { model.keepMacOnly() }
        case "agent":
            let installing: Bool = { if case .installing = model.claude { return true }; return false }()
            Button(installing ? "встановлюю…" : "Спробувати ще раз") { model.retryClaudeInstall() }
                .buttonStyle(PillButtonStyle(primary: true)).disabled(installing)
            Button("Інструкція вручну") { NSWorkspace.shared.open(OnboardingModel.claudeSetupURL) }
            Button("Вставити API-ключ") { model.buildApiKey.toggle() }
        default:
            Button("Ще раз") { model.retry(id) }
            Button("Пропустити") { model.skip(id) }
        }
    }

    /// Макет «Готово»: бічна панель з усіма кроками ✓, «Перший збір знайшов N речей», три речі з моно-бейджами.
    private var done: some View {
        let open = app.latestZvodka?.run.open.count
        return HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) { LebaseMark(size: 22); Text("Налаштування").font(.z(size: 15, weight: .bold)) }
                    .padding(.horizontal, 8).padding(.bottom, 14).padding(.top, 28)
                ForEach(model.draft.order.map { OnboardingDraft.stepTitles[$0] }, id: \.self) { t in
                    HStack(spacing: 10) {
                        Text("✓").font(.z(size: 11, weight: .bold)).frame(width: 20, height: 20)
                            .background(Z.green.opacity(0.16), in: Circle()).foregroundStyle(Z.green)
                        Text(t).font(.z(size: 13)).foregroundStyle(Z.text2)
                        Spacer()
                    }
                    .padding(.horizontal, 10).frame(height: 34)
                }
                Spacer()
            }
            .padding(.horizontal, 14).padding(.bottom, 14)
            .frame(width: 230)
            .background(Z.sidebar)
            Rectangle().fill(Z.hairline).frame(width: 1)
            VStack(alignment: .leading, spacing: 18) {
                Text("Готово. Ось твоє «Сьогодні»").font(.z(size: 26, weight: .bold))
                Text((open.map { $0 > 0 ? "Перший збір знайшов \($0) \($0 == 1 ? "річ, яка чекає" : $0 < 5 ? "речі, які чекають" : "речей, які чекають") на тебе. " : "" } ?? "Перший збір іде у фоні — знахідки з'являться на «Сьогодні». ") + "Три речі, щоб спробувати:")
                    .font(.z(size: 14)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                ForEach([("збір", "Розбери перший збір", open.map { "\($0) чекають — відміть зроблене, решту зроби хвостами або віддай агенту" } ?? "прийми, зміни або відхили знахідки — «Сьогодні» → «Переглянути»"),
                         ("✦ агенту", "Дай агенту задачу з хвоста", "клік по задачі → «Візьмись»; він спитає, якщо чогось бракує"),
                         ("⌥Space", "Скинь справу з голови", "побачив, почув, пообіцяв — дві секунди, і воно в Хвостах")], id: \.1) { badge, t, sub in
                    HStack(alignment: .top, spacing: 14) {
                        Text(badge).font(.z(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Z.accentText)
                            .padding(.horizontal, 8).frame(minWidth: 84, minHeight: 24)
                            .background(Z.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t).font(.z(size: 14, weight: .semibold))
                            Text(sub).font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                // ONB-08a (4): рядок «Збір» серед налаштованого.
                let d = model.draft
                let lookN = (d.zvodkaLook ?? LebaseConfig.Zvodka.look(forRole: d.about.role)).count
                let rulesN = ZvodkaRule.split(ZvodkaRuns.rules(lebase: app.lebase.root)).rules.count
                HStack(spacing: 10) {
                    Text("✓").foregroundStyle(Z.green)
                    (Text("Збір").fontWeight(.semibold)
                     + Text(" · \(d.weekdaysOnly ? "Пн–Пт" : "щодня") \(d.times.joined(separator: " і ")) · шукаю \(lookN) \(Plural.uk(lookN, "тип", "типи", "типів"))"
                            + (rulesN > 0 ? " · \(rulesN) \(Plural.uk(rulesN, "правило", "правила", "правил"))" : "")).foregroundColor(Z.muted))
                        .font(.z(size: 13))
                    Spacer()
                    LinkButton(title: "Змінити") { SettingsOpener.open(section: .zvodka) }.fixedSize()
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .surface()
                info("Рання версія: щось не так чи є ідея — ⌘⇧/, відгук іде розробникам. Усе, що налаштували, — у Налаштуваннях (⌘,); цей майстер відкривається знову з меню Lebase → «Налаштувати з початку».")
                Spacer()
                HStack {
                    Spacer()
                    Button("Почати") {
                        OnboardingController.shared.close()
                        AppModel.shared.tab = .today
                        MainWindowController.shared.show()
                    }
                    .buttonStyle(PillButtonStyle(primary: true, height: 34)).keyboardShortcut(.defaultAction)
                }
            }
            .padding(EdgeInsets(top: 40, leading: 36, bottom: 24, trailing: 36))
        }
    }

    // Скорочення 30.11: крок «Допоможи розробці» (замість блоку ONB-11a «Допоможи нам» на «Готово»). Ключ той самий — `analytics`,
    // що «Ділитися цифрами» в Лабораторії; пишеться лише на «Налаштувати». Нічого не вибрано заздалегідь; без бекенду кроку немає.
    private var statsStep: some View {
        VStack(alignment: .leading, spacing: 16) {
            header("Допоможи зробити Lebase кращим",
                   "Lebase зараз робить одна людина для кількох перших користувачів. Я не бачу, як ти ним користуєшся, — тож не знаю, що працює, а що ні. Раз на тиждень Lebase може надсилати мені кілька чисел, і за ними я вирішую, що виправити першим і що прибрати.")
            VStack(alignment: .leading, spacing: 8) {
                (Text("Піде: ").bold() + Text("скільки днів відкривав, хвилини по розділах, скільки зборів і скільки знахідок прийнято, коди помилок.").foregroundColor(Z.text2))
                    .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
                (Text("Ніколи: ").bold() + Text("тексти, назви задач, файли, імена, назви чатів.").foregroundColor(Z.text2))
                    .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
                LinkButton(title: "Показати, що саме піде") { share.sheet = true }.fixedSize()
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading).surface(12)
            choice("Так, ділитися цифрами", "раз на тиждень · вимкнути — Налаштування → Лабораторія", icon: "chart.bar",
                   selected: model.draft.shareStats == true) { model.draft.shareStats = true }
            choice("Ні, дякую", "нічого не надсилається; відгук через ⌘⇧/ — як завжди", icon: "hand.raised",
                   selected: model.draft.shareStats == false) { model.draft.shareStats = false }
        }
        .sheet(isPresented: $share.sheet) { UsageShareSheet(agent: app.agent) { share.sheet = false }.environmentObject(app) }
    }

    /// Підсумок кроку «Агент» для повернення: що підключено і дії назовні.
    private var agentSummary: String? {
        let who: String
        if app.agent.useApiKey { who = "API-ключ" }
        else if case .loggedIn = model.claude { who = "мій Claude" }
        else if case .found = model.claude { who = "мій Claude, ще не увійдено" }
        else { return nil }
        let ext = AgentExternal(rawValue: model.draft.external)?.title ?? model.draft.external
        return "\(who), назовні \(ext)"
    }

    // ONB-13
    private var resume: some View {
        let d = model.draft
        let cur = d.position
        let title = OnboardingDraft.title(d.step)
        return VStack(alignment: .leading, spacing: 16) {
            LebaseMark(size: 40)
            Text("Продовжимо налаштування?").font(.z(size: 24, weight: .bold))
            Text("Ти зупинився на кроці \(cur + 1) з \(d.order.count) — «\(title)». Лишилось ~\(d.minutesLeft) \(Plural.uk(d.minutesLeft, "хвилина", "хвилини", "хвилин")).")
                .font(.z(size: 14)).foregroundStyle(Z.muted)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(d.resumeLines(agent: agentSummary), id: \.step) { l in
                    let done = d.isDone(l.step)
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(done ? "✓" : "").font(.z(size: 12, weight: .bold)).foregroundStyle(Z.green).frame(width: 14)
                        Text(l.title).font(.z(size: 13, weight: .semibold)).foregroundStyle(done ? Z.text : Z.accentText).frame(width: 110, alignment: .leading)
                        Text(l.value).font(.z(size: 13)).foregroundStyle(Z.text2).lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    Rectangle().fill(Z.hairline).frame(height: 1)
                }
                if let next = d.nextStepsSummary {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("").frame(width: 14)
                        Text("Далі").font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.muted).frame(width: 110, alignment: .leading)
                        Text(next).font(.z(size: 13)).foregroundStyle(Z.muted)
                        Spacer()
                    }
                    .padding(.horizontal, 14).padding(.vertical, 9)
                }
            }
            .surface(14)
            .frame(maxWidth: 620)
            // ONB-00c (4): на поверненні — рядок, головна кнопка лишається «Продовжити».
            if case .offer(let v)? = model.updateCard {
                HStack(spacing: 10) {
                    Text("Є Lebase \(v) — краще продовжити на ній").font(.z(size: 13, weight: .semibold))
                    Spacer()
                    Button("Оновити і продовжити") { model.startUpdate() }.buttonStyle(PillButtonStyle(height: 28))
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Z.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.accent.opacity(0.35)))
                .frame(maxWidth: 620)
            }
            Text("Поки налаштування не завершене, ⌥Space уже працює — записане чекає в Inbox.").font(.z(size: 12)).foregroundStyle(Z.faint)
            Spacer()
            HStack(spacing: 10) {
                // ONB-13: «Пізніше» — нагадувати раз на день, поки не завершиш (`OnboardingReminder`).
                Button("Пізніше") { UserDefaults.standard.set(true, forKey: OnboardingController.laterKey); OnboardingController.shared.close() }
                Spacer()
                Button("Почати спочатку") { model.clearDraft(); model.prefillFromApp(); model.screen = .steps }
                Button("Продовжити з «\(title)»") { model.screen = .steps }
                    .buttonStyle(PillButtonStyle(primary: true, height: 34)).keyboardShortcut(.defaultAction)
            }
            Text("«Пізніше» — нагадаю раз на день у menu bar, поки не завершиш.").font(.z(size: 11)).foregroundStyle(Z.faint)
        }
        .padding(48)
    }
}

// MARK: - Знайомство (V2Intro): знак їде вгору, можливості пливуть титрами

@MainActor
final class IntroState: ObservableObject {
    @Published var shown = 0
    @Published var markUp = false
    var timer: Timer?
}

// ONB-00a / ONB-00b
struct IntroView: View {
    @ObservedObject var model: OnboardingModel
    @StateObject private var s = IntroState()
    @FocusState private var focused: Bool

    static let lines: [(String, String, String)] = [
        ("plus.circle", "⌥Space — запиши будь-що", "з будь-якого вікна: «купити каву», «нагадай про рахунок клієнту»"),
        ("arrow.clockwise", "Збір приносить нове сам", "двічі на день: Telegram, Slack, пошта, міти, календар — в одне місце"),
        ("checklist", "Хвости не губляться", "усі домовленості й задачі по сферах, з дедлайнами й хто чекає"),
        ("sparkles", "Агент робить за тебе", "«підготуй 1:1 з Андрієм», «розбери inbox», «зроби таску в Jira»"),
        ("person.2", "Міти → дії", "action items з дзвінків одразу стають хвостами"),
        ("doc.text", "База — твої файли", "звичайний Markdown на твоєму Mac, історія змін і відкат"),
        ("square.grid.2x2", "Модулі під тебе", "«хочу вчити англійську» — агент зробить модуль і додасть у меню"),
        ("scope", "Фокус ⌘⇧S", "лише одна сфера, коли треба зосередитись"),
        ("lock", "Приватна зона", "особисте за Touch ID: агенту заборонено, не синхронізується"),
    ]
    /// «ДЛЯ КОГО» — останній титр.
    static let forWhom: [(String, String)] = [
        ("Тімлід", "1:1, ревʼю, домовленості з командою"),
        ("Фрилансер", "клієнти, дедлайни, рахунки"),
        ("Студент", "пари, здачі, нотатки лекцій"),
    ]
    /// Титрів разом: 9 можливостей + «для кого».
    static var total: Int { lines.count + 1 }

    var body: some View {
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        VStack(spacing: 18) {
            LebaseWordmark(size: s.markUp ? 30 : 64)
                .padding(.top, s.markUp ? 30 : 250)
            if s.markUp {
                Text("База, яка наповнюється сама.\nІ агент, який з нею працює.").font(.z(size: 17, weight: .semibold)).multilineTextAlignment(.center)
                    .transition(.opacity)
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(Array(Self.lines.prefix(s.shown).enumerated()), id: \.offset) { _, l in
                        HStack(spacing: 12) {
                            Image(systemName: l.0).foregroundStyle(Z.accentText).frame(width: 22)
                            Text(l.1).font(.z(size: 14, weight: .semibold))
                            Text(l.2).font(.z(size: 13)).foregroundStyle(Z.muted)
                        }
                        .transition(.opacity.combined(with: .offset(y: 8)))
                    }
                    if s.shown >= Self.total {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("ДЛЯ КОГО").font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.muted)
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(Self.forWhom, id: \.0) { w in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(w.0).font(.z(size: 13, weight: .semibold))
                                        Text(w.1).font(.z(size: 12)).foregroundStyle(Z.muted)
                                    }
                                    .padding(.horizontal, 12).padding(.vertical, 9)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .surface(10)
                                }
                            }
                        }
                        .padding(.top, 8)
                        .transition(.opacity.combined(with: .offset(y: 8)))
                    }
                }
                .frame(width: 720, alignment: .leading)
            }
            Spacer()
            if s.shown >= Self.total || reduce {
                Text("Налаштуємо все за 5 хвилин. Без терміналу. Будь-який крок можна пропустити.").font(.z(size: 14)).foregroundStyle(Z.muted)
            }
            HStack(spacing: 14) {
                Button("Почати налаштування") { start() }.buttonStyle(PillButtonStyle(primary: true, height: 36)).keyboardShortcut(.defaultAction)
                Button("Пропустити · Space — швидше") { start() }.buttonStyle(.plain).foregroundStyle(Z.muted).font(.z(size: 12))
            }
            .padding(.bottom, 30)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .focusable().focusEffectDisabled().focused($focused)
        .onKeyPress(.space) { faster(); return .handled }
        .onAppear {
            focused = true
            if reduce { s.markUp = true; s.shown = Self.total; return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation(.spring(response: 0.6, dampingFraction: 0.85)) { s.markUp = true } }
            schedule(interval: 0.9)
        }
        .onDisappear { s.timer?.invalidate() }
    }

    /// Титри по одному: 3–12 с — 10 титрів по ~0.9 с.
    private func schedule(interval: TimeInterval) {
        s.timer?.invalidate()
        s.timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { t in
            MainActor.assumeIsolated {
                guard s.markUp else { return }
                if s.shown >= Self.total { t.invalidate(); return }
                withAnimation(.easeOut(duration: 0.3)) { s.shown += 1 }
            }
        }
    }

    /// Space — прискорити: наступний титр одразу, далі втричі швидше; коли все показано — до «Старту».
    private func faster() {
        if s.shown >= Self.total { start(); return }
        withAnimation(.easeOut(duration: 0.2)) { s.markUp = true; s.shown += 1 }
        schedule(interval: 0.3)
    }

    private func start() {
        s.timer?.invalidate()
        if model.draft.spheres.isEmpty, AppModel.shared.lebase.looksValid { model.prefillFromApp() }
        model.screen = .steps
    }
}

// MARK: - Фішки (OnbTour): спробуй — галочка ставиться сама

struct TourView: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject private var app = AppModel.shared

    /// Сфери і фокус — з кроку «Сфери» онбордингу (чернетка), а не з бази, з якою аппка працювала досі; без чернетки — з аппки.
    private var tourSpheres: [LebaseConfig.Sphere] {
        model.draft.spheres.isEmpty ? app.spheres.filter { !$0.isArchived } : model.draft.spheres
    }
    private var tourFocusTitle: String {
        if !model.draft.spheres.isEmpty, let f = model.draft.focus, let sp = model.draft.spheres.first(where: { $0.code == f }) { return sp.title }
        return app.sphereTitle(app.focusProject)
    }
    private func setTourFocus(_ code: String) {
        if !model.draft.spheres.isEmpty { model.draft.focus = code }
        app.focusProject = ProjectCode(code)
    }

    struct Trick { let key: String; let title: String; let keys: String; let sub: String; let howto: String }
    static let tricks: [Trick] = [
        .init(key: "quick", title: "Швидкий запис", keys: "⌥ Space", sub: "задача, нотатка або доручення агенту — з будь-якого вікна",
              howto: "Натисни ⌥Space будь-де — у браузері, в Slack, у терміналі: панель з'явиться поверх. Tab перемикає режим."),
        .init(key: "rightcmd", title: "Відкрити і сховати Lebase", keys: "правий ⌘", sub: "одним натиском, без миші",
              howto: "Один короткий натиск правого ⌘ — Lebase поверх усього, ще раз — сховається. ⌘C, ⌘V працюють як раніше. Без «Універсального доступу» — ⌥⇧L."),
        .init(key: "menubar", title: "Menu bar", keys: "L.", sub: "стан агента, «Додати», збір зараз",
              howto: "Клікни «L.» угорі праворуч. Крапка показує агента: працює, питає, помилка. Не бачиш іконку? На MacBook вона могла сховатися за виріз камери — прибери зайві іконки або відкривай меню правим ⌘ + ⌥."),
        .init(key: "focus", title: "Фокус на сфері", keys: "⌘⇧S", sub: "лише одна сфера у вкладках, борді й календарі",
              howto: "У вікні Lebase натисни ⌘⇧S — лишиться тільки сфера фокусу. Ще раз — усі."),
        .init(key: "palette", title: "Команди і пошук", keys: "⌘K", sub: "будь-яка дія, задача, файл бази",
              howto: "У вікні Lebase натисни ⌘K і почни писати: «зібрати», «inbox», назву файлу."),
        .init(key: "nav", title: "Вигляд меню", keys: "⌘⌥S", sub: "вкладки, бічна панель, іконки — перемикай на ходу",
              howto: "У вікні Lebase ⌘⌥S перемикає навігацію по колу."),
        // FB-03 (2): останній крок — відгук, три входи.
        .init(key: "feedback", title: "Знайшов баг або чогось бракує?", keys: "⌘⇧/", sub: "відгук з будь-якого місця, навіть поза вікном",
              howto: "⌘⇧/ — з будь-якого місця. Ще: «Надіслати відгук…» у menu bar і внизу Налаштувань; ✈ на картці помилки — опис і технічні дані підставляться самі. Скріншот вікна — з «Замазати»; вміст бази, задач і листів — ніколи."),
    ]

    /// Підпис біля ✓ — що саме спрацювало.
    static func doneNote(_ key: String) -> String {
        switch key {
        case "quick": return "записав через ⌥Space"
        case "menubar": return "відкрив меню"
        case "focus": return "увімкнув і вимкнув"
        case "palette": return "знайшов через ⌘K"
        case "nav": return "перемкнув вигляд"
        case "feedback": return "відкрив відгук"
        default: return "спрацювало"
        }
    }

    /// Підпис у превʼю: що зробити і що буде.
    static func tryText(_ key: String) -> (String, String) {
        switch key {
        case "quick": return ("Натисни ⌥Space будь-де", "У браузері, в Slack, у терміналі — панель з’явиться поверх.")
        case "rightcmd": return ("Натисни \(WindowKey.trigger.title)", WindowKey.toggleHides ? "Раз — Lebase поверх усього. Ще раз — сховається." : "Lebase зʼявиться поверх усього.")
        case "menubar": return ("Клікни L. угорі праворуч", "Галочка поставиться, щойно відкриєш меню.")
        case "focus": return ("Натисни ⌘⇧S у вікні Lebase", "Лишиться тільки сфера фокусу. Ще раз — усі.")
        case "palette": return ("Натисни ⌘K у вікні Lebase", "Пиши людськими словами: «inbox», «зібрати», назву файлу.")
        case "nav": return ("Натисни ⌘⌥S у вікні Lebase", "Навігація перемикається по колу.")
        default: return ("Натисни ⌘⇧/", "Відгук відкриється з будь-якого місця.")
        }
    }

    /// «ЯК ПРАЦЮЄ» — справжні налаштування (ті самі ключі, що в Налаштуваннях).
    @ViewBuilder private func howItWorks(_ key: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(key == "palette" ? "ЩО ШУКАЄ" : key == "menubar" ? "ЯК ПОКАЗУВАТИ ІКОНКУ" : "ЯК ПРАЦЮЄ")
                .font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
            switch key {
            case "quick":
                howRow("Клавіша") { keyCap("⌥ Space"); LinkButton(title: "змінити") { SettingsOpener.open(section: .keys) }.fixedSize() }
                howRow("Режим за замовчуванням") {
                    SSegmented(options: QuickPanelState.Mode.allCases.map { ($0.rawValue, $0.title) },
                               selection: Binding(get: { UserDefaults.standard.integer(forKey: "quickDefaultMode") },
                                                  set: { UserDefaults.standard.set($0, forKey: "quickDefaultMode"); app.objectWillChange.send() }))
                }
                SSwitch("після запису ховати панель і повертати фокус",
                        isOn: Binding(get: { UserDefaults.standard.object(forKey: "quickHideAfter") as? Bool ?? true },
                                      set: { UserDefaults.standard.set($0, forKey: "quickHideAfter"); app.objectWillChange.send() }))
            case "rightcmd":
                // ONB-10b: клавіша, де відкривати, повторний натиск.
                howRow("Клавіша") {
                    SSegmented(options: RightCommandTap.Trigger.allCases.map { ($0, $0.title) },
                               selection: Binding(get: { WindowKey.trigger }, set: { WindowKey.trigger = $0; app.objectWillChange.send() }))
                }
                if WindowKey.trigger == .doubleCommand {
                    howRow("Інтервал") {
                        SSegmented(options: RightCommandTap.Interval.allCases.map { ($0, $0.title) },
                                   selection: Binding(get: { WindowKey.interval }, set: { WindowKey.interval = $0; app.objectWillChange.send() }))
                    }
                }
                howRow("Де відкривати") {
                    SSegmented(options: [(true, "екран з курсором"), (false, "головний екран")],
                               selection: Binding(get: { WindowKey.onCursorScreen }, set: { WindowKey.onCursorScreen = $0; app.objectWillChange.send() }))
                }
                SSwitch("повторний натиск ховає вікно",
                        isOn: Binding(get: { WindowKey.toggleHides }, set: { WindowKey.toggleHides = $0; app.objectWillChange.send() }))
                SHint("Звичайні комбінації з правим ⌘ (⌘C, ⌘V) працюють як раніше — спрацьовує лише одиночний натиск. Потрібен «Універсальний доступ».")
            case "menubar":
                SSwitch("крапка стану агента: працює, чекає тебе, помилка",
                        isOn: Binding(get: { UserDefaults.standard.object(forKey: "menuDot") as? Bool ?? true },
                                      set: { UserDefaults.standard.set($0, forKey: "menuDot"); app.objectWillChange.send() }))
                SSwitch("лічильник Inbox поруч з іконкою",
                        isOn: Binding(get: { UserDefaults.standard.bool(forKey: "menuInboxCount") },
                                      set: { UserDefaults.standard.set($0, forKey: "menuInboxCount"); app.objectWillChange.send() }))
                SSwitch("показувати іконку в menu bar", isOn: Binding(get: { app.showMenuBarIcon }, set: { app.showMenuBarIcon = $0 }))
            case "focus":
                howRow("Сфера фокусу") {
                    Menu {
                        ForEach(tourSpheres, id: \.code) { p in Button(p.title) { setTourFocus(p.code) } }
                    } label: { Text(tourFocusTitle).font(.z(size: 12)) }
                    .menuStyle(.borderlessButton).fixedSize()
                }
                // ONB-10d: той самий перемикач, що в Налаштування → Сфери.
                SSwitch("у фокусі глушити сповіщення інших сфер",
                        isOn: Binding(get: { UserDefaults.standard.bool(forKey: "muteOtherSpheres") },
                                      set: { UserDefaults.standard.set($0, forKey: "muteOtherSpheres"); app.objectWillChange.send() }))
                SSwitch("вмикати самому в робочі години: Пн–Пт, 9:00–18:00",
                        isOn: Binding(get: { UserDefaults.standard.bool(forKey: "focusAuto") },
                                      set: { UserDefaults.standard.set($0, forKey: "focusAuto"); app.objectWillChange.send(); app.tickFocusAuto() }))
            case "palette":
                Label("файли бази: люди, міти, проєкти, нотатки; дії і команди модулів", systemImage: "magnifyingglass").font(.z(size: 12)).foregroundStyle(Z.text2)
                Label("приватна зона — не шукається ніколи; відкрити — лише в «Базі» з Touch ID", systemImage: "lock").font(.z(size: 12)).foregroundStyle(Z.muted)
            case "nav":
                howRow("Вигляд") {
                    SSegmented(options: NavStyle.allCases.map { ($0, $0.title) }, selection: Binding(get: { app.navStyle }, set: { app.navStyle = $0 }))
                }
            default:
                EmptyView()
            }
        }
        .font(.z(size: 12))
    }

    private func howRow<C: View>(_ label: String, @ViewBuilder _ c: () -> C) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 170, alignment: .leading)
            c()
        }
    }

    private func keyCap(_ t: String) -> some View {
        Text(t).font(.z(size: 11, design: .monospaced)).padding(.horizontal, 8).padding(.vertical, 3)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Z.line))
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Знайомство · ~1 хв").font(.z(size: 12)).foregroundStyle(Z.muted)
                Text("Кілька фішок, щоб було швидше").font(.z(size: 22, weight: .bold))
                Text("Спробуй кожну — галочка поставиться сама. Клавіші й вигляд змінюються в Налаштуваннях (⌘,).")
                    .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true).padding(.bottom, 8)
                ForEach(Array(Self.tricks.enumerated()), id: \.offset) { i, t in
                    let done = model.tourDone.contains(t.key), sel = i == model.tourIndex
                    Button { model.tourIndex = i } label: {
                        HStack(spacing: 12) {
                            Image(systemName: done ? "checkmark.circle.fill" : "circle").foregroundStyle(done ? Z.green : Z.faint)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title).font(.z(size: 13, weight: .semibold))
                                Text(t.sub).font(.z(size: 11)).foregroundStyle(Z.muted).lineLimit(1)
                                if done { Text(Self.doneNote(t.key)).font(.z(size: 11)).foregroundStyle(Z.green) }
                            }
                            Spacer()
                            Text(t.keys).font(.z(size: 11, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2)
                                .background(Z.raised, in: RoundedRectangle(cornerRadius: 5))
                        }
                        .padding(10)
                        .background(sel ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .overlay { if sel { RoundedRectangle(cornerRadius: 10).strokeBorder(Z.accent, lineWidth: 2) } }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(28).frame(width: 440)
            .background(Z.sidebar)
            // ONB-10a–f: живе превʼю (мок того, що побачиш) і «ЯК ПРАЦЮЄ» — справжні налаштування, без переходу.
            VStack(alignment: .leading, spacing: 14) {
                let t = Self.tricks[model.tourIndex]
                let done = model.tourDone.contains(t.key)
                ZStack(alignment: .bottomLeading) {
                    TourPreview(key: t.key, focusTitle: tourFocusTitle)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(done ? "✓ спрацювало" : Self.tryText(t.key).0).font(.z(size: 13, weight: .bold)).foregroundStyle(done ? Z.green : Z.text)
                        Text(Self.tryText(t.key).1).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(width: 240, alignment: .leading).padding(16)
                }
                .frame(height: 280)
                .background(LinearGradient(colors: [Z.raised, Z.window], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(done ? Z.green.opacity(0.6) : Z.hairline))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                howItWorks(t.key)
                if t.key == "feedback" || t.key == "menubar" {
                    Text(t.key == "menubar" ? "Не бачиш іконку? На MacBook вона могла сховатися за виріз камери — прибери зайві іконки або відкривай меню правим ⌘ + ⌥." : t.howto)
                        .font(.z(size: 12)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                HStack {
                    Text("Спробував \(model.tourDone.count) з \(Self.tricks.count)").font(.z(size: 12)).foregroundStyle(Z.muted)
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Z.raised)
                            Capsule().fill(Z.accent).frame(width: g.size.width * CGFloat(model.tourDone.count) / CGFloat(Self.tricks.count))
                        }
                    }
                    .frame(width: 120, height: 4)
                    Spacer()
                    if model.tourIndex < Self.tricks.count - 1 { Button("Наступна") { model.tourIndex += 1 } }
                    Button("Далі — до «Сьогодні»") { model.screen = .done }.buttonStyle(PillButtonStyle(primary: true, height: 34))
                }
            }
            .padding(EdgeInsets(top: 28, leading: 28, bottom: 24, trailing: 32))
        }
        .onChange(of: model.tourDone) { _, done in
            // Спрацювала поточна — переходимо до наступної неспробованої.
            if done.contains(Self.tricks[model.tourIndex].key),
               let next = Self.tricks.firstIndex(where: { !done.contains($0.key) }) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { model.tourIndex = next }
            }
        }
    }
}


/// ONB-10a–f: мок того, що людина побачить, — намальовано компонентами аппки, без знімків екрана.
struct TourPreview: View {
    let key: String
    let focusTitle: String

    var body: some View {
        switch key {
        case "quick": quick
        case "rightcmd": rightCmd
        case "menubar": menuBar
        case "focus": focus
        case "palette": palette
        case "nav": nav
        default: feedback
        }
    }

    private var card: some ShapeStyle { Z.surface }

    private var quick: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 2) {
                ForEach(QuickPanelState.Mode.allCases.map(\.title), id: \.self) { m in
                    Text(m).font(.z(size: 12, weight: m == "Задача" ? .semibold : .regular)).foregroundStyle(m == "Задача" ? Z.text : Z.muted)
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(m == "Задача" ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .overlay { if m == "Задача" { RoundedRectangle(cornerRadius: 7).strokeBorder(Z.accent, lineWidth: 2) } }
                }
                Spacer()
                Text("Tab — режим").font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            HStack(spacing: 1) { Text("купити каву").font(.z(size: 15)); Rectangle().fill(Z.accent).frame(width: 2, height: 16) }
                .padding(.horizontal, 12).padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Z.window, in: RoundedRectangle(cornerRadius: 12))
            HStack(spacing: 6) {
                chip("→ Inbox"); chip("сфера: авто"); Spacer(); Text("↵ зберегти").font(.z(size: 11)).foregroundStyle(Z.muted)
            }
        }
        .padding(10).frame(width: 400)
        .background(card, in: RoundedRectangle(cornerRadius: 18)).overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Z.line))
        .shadow(color: .black.opacity(0.3), radius: 20, y: 10)
        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 40)
    }

    private var rightCmd: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 6) {
                ForEach(Array(["fn", "⌃", "⌥", "⌘", "", "⌘", "⌥"].enumerated()), id: \.offset) { i, k in
                    Text(k).font(.z(size: 12, weight: i == 5 ? .bold : .regular)).foregroundStyle(i == 5 ? Z.onAccent : Z.text2)
                        .padding(.leading, 8).padding(.bottom, 6)
                        .frame(width: i == 4 ? 140 : (i == 3 || i == 5) ? 58 : 44, height: 42, alignment: .bottomLeading)
                        .background(i == 5 ? Z.accent : Z.raised, in: RoundedRectangle(cornerRadius: 8))
                        .shadow(color: i == 5 ? Z.accent.opacity(0.4) : .clear, radius: 6)
                }
            }
            Text("правий ⌘ — один короткий натиск").font(.z(size: 11)).foregroundStyle(Z.faint).padding(.trailing, 50)
        }
        .padding(12).background(card, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.line))
        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 50)
    }

    private var menuBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Spacer()
                Image(systemName: "battery.75percent").foregroundStyle(Z.muted)
                Image(systemName: "wifi").foregroundStyle(Z.muted)
                LebaseMark(size: 18).padding(2).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Z.accent, lineWidth: 2))
                Text("19:42").font(.z(size: 12)).foregroundStyle(Z.text2)
            }
            .padding(.horizontal, 14).frame(height: 28).background(Z.raised.opacity(0.6))
            HStack {
                Spacer()
                VStack(alignment: .leading, spacing: 2) {
                    (Text("● ").foregroundColor(Z.green) + Text("Агент вільний · Inbox: 3")).font(.z(size: 12)).foregroundStyle(Z.muted).padding(8)
                    menuItem("Додати…", "⌥Space", on: true)
                    menuItem("Зібрати зараз", "")
                    menuItem("Відкрити Lebase", "правий ⌘")
                    menuItem("Тільки «\(focusTitle)»", "⌘⇧S")
                }
                .padding(6).frame(width: 260)
                .background(card, in: RoundedRectangle(cornerRadius: 10)).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.line))
                .padding(.trailing, 70).padding(.top, 8)
            }
            Spacer()
        }
    }

    private var focus: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                chip("Усі"); Text("⌘⇧S").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.faint); Text("→").foregroundStyle(Z.faint)
                Text("тільки «\(focusTitle)»").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.accentText)
                    .padding(.horizontal, 10).frame(height: 24).background(Z.accent.opacity(0.14), in: Capsule())
            }
            ForEach(0..<3, id: \.self) { i in
                HStack(spacing: 8) {
                    Circle().strokeBorder(Z.faint).frame(width: 14, height: 14)
                    RoundedRectangle(cornerRadius: 3).fill(Z.raised).frame(width: [180, 140, 200][i], height: 8)
                    Spacer()
                    Text(focusTitle).font(.z(size: 10)).foregroundStyle(Z.muted)
                }
            }
        }
        .padding(16).frame(width: 380)
        .background(card, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.line))
        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 36)
    }

    private var palette: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Image(systemName: "magnifyingglass").foregroundStyle(Z.muted); Text("inbox").font(.z(size: 14)); Spacer(); Text("⌘K").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.faint) }
                .padding(.horizontal, 10).padding(.vertical, 8)
            Text("ДІЇ").font(.z(size: 10, weight: .semibold)).foregroundStyle(Z.faint).padding(.horizontal, 10)
            paletteRow("tray", "Розібрати Inbox", on: true)
            paletteRow("sparkles", "Зібрати зараз")
            Text("ФАЙЛИ БАЗИ").font(.z(size: 10, weight: .semibold)).foregroundStyle(Z.faint).padding(.horizontal, 10).padding(.top, 4)
            paletteRow("doc.text", "inbox/2026-11-20-kava.md")
        }
        .padding(8).frame(width: 400)
        .background(card, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.line))
        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 24)
    }

    private var nav: some View {
        HStack(spacing: 12) {
            ForEach(["Вкладки", "Бічна панель", "Іконки"], id: \.self) { n in
                VStack(spacing: 6) {
                    ZStack(alignment: .topLeading) {
                        RoundedRectangle(cornerRadius: 8).fill(Z.window)
                        switch n {
                        case "Вкладки": HStack(spacing: 3) { ForEach(0..<4, id: \.self) { _ in Capsule().fill(Z.raised).frame(width: 18, height: 6) } }.padding(8)
                        case "Бічна панель": VStack(alignment: .leading, spacing: 4) { ForEach(0..<5, id: \.self) { _ in Capsule().fill(Z.raised).frame(width: 26, height: 5) } }.padding(8)
                        default: VStack(spacing: 5) { ForEach(0..<5, id: \.self) { _ in Circle().fill(Z.raised).frame(width: 7, height: 7) } }.padding(8)
                        }
                    }
                    .frame(width: 110, height: 80).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.line))
                    Text(n).font(.z(size: 11)).foregroundStyle(Z.muted)
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 50)
    }

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Відгук").font(.z(size: 14, weight: .bold))
            RoundedRectangle(cornerRadius: 8).fill(Z.window).frame(height: 60)
            HStack { chip("скріншот вікна"); chip("Замазати"); Spacer(); Text("Надіслати").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.onAccent).padding(.horizontal, 12).frame(height: 26).background(Z.accent, in: Capsule()) }
        }
        .padding(14).frame(width: 380)
        .background(card, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.line))
        .frame(maxHeight: .infinity, alignment: .top).padding(.top, 36)
    }

    private func chip(_ t: String) -> some View {
        Text(t).font(.z(size: 11)).foregroundStyle(Z.muted).padding(.horizontal, 8).padding(.vertical, 2).background(Z.raised, in: RoundedRectangle(cornerRadius: 6))
    }

    private func menuItem(_ t: String, _ k: String, on: Bool = false) -> some View {
        HStack {
            Text(t).font(.z(size: 13)).foregroundStyle(on ? Z.onAccent : Z.text)
            Spacer()
            Text(k).font(.z(size: 11, design: .monospaced)).foregroundStyle(on ? Z.onAccent : Z.faint)
        }
        .padding(.horizontal, 10).frame(height: 26).background(on ? Z.accent : .clear, in: RoundedRectangle(cornerRadius: 6))
    }

    private func paletteRow(_ icon: String, _ t: String, on: Bool = false) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.z(size: 12)).foregroundStyle(on ? Z.accentText : Z.muted).frame(width: 16)
            Text(t).font(.z(size: 13))
            Spacer()
            if on { Text("↵").font(.z(size: 11)).foregroundStyle(Z.faint) }
        }
        .padding(.horizontal, 10).frame(height: 28).background(on ? Z.accent.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 7))
    }
}


/// ONB-11a: стан згоди на «Готово» — той самий ключ `analytics`, що й перемикач у Лабораторії.
@MainActor
final class ShareConsent: ObservableObject {
    @Published var on = UserDefaults.standard.bool(forKey: "analytics") {
        didSet { UserDefaults.standard.set(on, forKey: "analytics") }
    }
    @Published var sheet = false
}
