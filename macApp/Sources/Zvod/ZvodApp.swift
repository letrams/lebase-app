import SwiftUI
import ZvodCore

@main
struct ZvodApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel.shared

    var body: some Scene {
        MenuBarExtra(isInserted: $model.showMenuBarIcon) {
            MenuBarMenu().environmentObject(model)
        } label: {
            MenuBarLabel().environmentObject(model)
        }
        .menuBarExtraStyle(.window)   // дизайн v2: власна панель замість системного меню
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// «Дочекатись і вийти»: вийти, коли агент закінчить усі запуски.
    var quitWhenIdle = false
    /// Запуск при вході в систему — вікно не відкриваємо (`LaunchWindow`).
    private var launchedAsLoginItem = false
    /// Аппку розбудив URL (launchd «Збір за розкладом», Shortcuts, debug) — вікно не відкриваємо.
    private var openedByURL = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        // 21.11: запис у канал процесу, що вже завершився (помічник скрипта модуля після тайм-ауту, MCP-сервер, gh),
        // за замовчуванням убиває всю аппку сигналом SIGPIPE без звіту. Ігноруємо — запис дає помилку EPIPE, її ловимо.
        signal(SIGPIPE, SIG_IGN)
        AppIPCToken.ensure(bundlePath: Bundle.main.bundlePath)   // для lebase-mcp: module/sync, debug/check
        if let e = NSAppleEventManager.shared().currentAppleEvent, e.eventID == kAEOpenApplication,
           e.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem {
            launchedAsLoginItem = true
        }
    }

    /// Після стартового екрана (або одразу, якщо його немає): відкрити «Сьогодні», якщо аппку запустила людина чи оновлення.
    @MainActor private func openWindowAfterLaunch(firstRun: Bool) {
        guard LaunchWindow.shouldOpen(firstRun: firstRun, loginItem: launchedAsLoginItem, openedByURL: openedByURL,
                                      windowArg: CommandLine.arguments.contains("--window")) else { return }
        MainWindowController.shared.show()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        BrandMigration.run()
        ZFonts.register()
        AppTheme.apply()
        AppModel.shared.start()
        // SET-14c: з увімкненою локальною моделлю — прогріти, щоб перша підказка не чекала ~8 с (через 5 с після старту).
        if UserDefaults.standard.bool(forKey: LocalModel.enabledKey) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { LocalModel.prewarm() }
        }
        PowerGuard.shared.agentBusy = { AppModel.shared.agent.isRunning }
        PowerGuard.shared.start()
        NotchIndicator.shared.start()
        UsageTracker.shared.start()
        // Оновлення (updates.md): Sparkle зі своїм UI; у dev-збірці й пісочниці не перевіряє нічого.
        GitHubLogin.install()   // вхід у GitHub кодом — токен для git аппки, коли немає gh
        Updater.shared.start()
        // Відгук і статистика розробнику — черга на диску, бекенд з Info.plist (DevSender).
        DevSender.shared.start()
        // «Збір при відкритті Mac, якщо пропущено»: після сну і при запуску (через 20 с — мережа, агент).
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { MainActor.assumeIsolated { AppModel.shared.catchUpZvodka() } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { MainActor.assumeIsolated { AppModel.shared.catchUpZvodka() } }
        HotKeys.shared.onQuickPanel = { QuickPanelController.shared.toggle() }
        HotKeys.shared.onMainWindow = { MainWindowController.shared.toggle() }
        HotKeys.shared.onMenuBar = { MainActor.assumeIsolated { MenuBarOpener.open() } }
        HotKeys.shared.install()
        DockPolicy.apply()
        HotKeyWarning.showIfNeeded()
        // `open .build/Lebase.app --args --window` — одразу показати вікно (розробка); `--zvodka` — запустити зводку.
        if CommandLine.arguments.contains("--window") { MainWindowController.shared.show() }
        if CommandLine.arguments.contains("--zvodka") { AppModel.shared.runZvodka(trigger: .schedule) }
        let firstRun = !OnboardingController.shared.isDone
        if CommandLine.arguments.contains("--splash") { SplashController.show(status: "Збираю базу…") }
        else {
            let previous = UserDefaults.standard.string(forKey: "lastLaunchedVersion")
            let splash = SplashController.showIfNeeded(firstRun: firstRun) { [weak self] in
                if CommandLine.arguments.contains("--onboarding") { OnboardingController.shared.show() }
                else { OnboardingController.shared.showIfNeeded() }
                // Зі стартовим екраном — одразу після нього (URL за цей час уже прийшов би).
                if SplashController.wasShown { self?.openWindowAfterLaunch(firstRun: firstRun) }
                // Після оновлення (не на першому запуску) — один раз «Що нового».
                // MAIN-11b — лише при зміні MINOR (PATCH — виправлення, без вікна; versioning.md) і якщо є що показати.
                if !firstRun, let previous, AppVersion.minorChanged(from: previous, to: SplashController.currentVersion), !WhatsNew.notes.isEmpty {
                    WhatsNewController.show(from: previous)
                }
            }
            // Без стартового екрана — трохи почекати: URL, що розбудив аппку, приходить після didFinishLaunching.
            if !splash { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in MainActor.assumeIsolated { self?.openWindowAfterLaunch(firstRun: firstRun) } } }
        }
    }

    /// Dev-збірка з `.build/` або `--lebase` (пісочниця) — там ззовні відкриваються всі маршрути, зокрема `debug/*`.
    static var devBuild: Bool {
        URLRoutePolicy.isDevBuild(bundlePath: Bundle.main.bundlePath, arguments: CommandLine.arguments)
    }

    /// lebase://run/zvodka — з LaunchAgent; lebase://open — показати вікно. Стара схема zvod:// теж працює.
    func application(_ application: NSApplication, open urls: [URL]) {
        openedByURL = true
        let dev = Self.devBuild
        for raw in urls where raw.scheme == "lebase" || raw.scheme == "zvod" {
            let path = [raw.host, raw.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "/")
            // Ззовні в релізі — лише безпечні маршрути (URLRoutePolicy): посилання може дати будь-яка сторінка чи лист.
            var url = raw
            switch URLRoutePolicy.decide(path: path, devBuild: dev) {
            case .deny:
                NSLog("Lebase: URL %@ відхилено — лише в dev-збірці", path); continue
            case .allowWithout(let names):
                if var c = URLComponents(url: raw, resolvingAgainstBaseURL: false) {
                    c.queryItems = c.queryItems?.filter { !names.contains($0.name) }
                    url = c.url ?? raw
                }
            case .allow: break
            }
            if !dev, URLRoutePolicy.tokenRoutes.contains(path) {
                let given = URLComponents(url: raw, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == AppIPCToken.queryName }?.value
                guard AppIPCToken.matches(given, expected: AppIPCToken.read(bundlePath: Bundle.main.bundlePath)) else {
                    NSLog("Lebase: URL %@ відхилено — без токена lebase-mcp", path); continue
                }
            }
            switch path {
            case "run/zvodka": AppModel.shared.runZvodkaFromLink(dev: dev)   // LaunchAgent; з посилання — раз на слот
            case "run/inbox": AppModel.shared.runInbox(from: .url)
            case "run/custom":   // zvod://run/custom?prompt=… — для Shortcuts і тестів
                if let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "prompt" })?.value {
                    AppModel.shared.runCustom(q, from: .url)
                }
            case "open": MainWindowController.shared.show()
            case let p where p.hasPrefix("open/"):   // zvod://open/today|tails|board|agent|meetings|base
                let names: [String: MainTab] = ["today": .today, "tails": .tails, "board": .board, "agent": .agent, "meetings": .meetings, "base": .base]
                if let t = names[String(p.dropFirst(5))] { AppModel.shared.tab = t }
                MainWindowController.shared.show()
            case "add":   // ?module=<id> — одразу режим модуля в ⌥Space (MOD-12a, перевірка)
                QuickPanelController.shared.show()
                if let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "module" })?.value {
                    QuickPanelController.shared.state.moduleMode = id
                }
            case "onboarding": OnboardingController.shared.show()
            case let p where p.hasPrefix("onboarding/"):   // lebase://onboarding/3 — крок; /intro, /tour, /build, /done — екрани (перевірка)
                let c = OnboardingController.shared
                c.show()
                switch String(p.dropFirst(11)) {
                case "intro": c.model.screen = .intro
                case "tour":   // ?i=0…6 — відкрити на фішці (перевірка превʼю ONB-10)
                    c.showTour()
                    if let i = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "i" })?.value.flatMap(Int.init),
                       TourView.tricks.indices.contains(i) { c.model.tourIndex = i }
                case "done": c.model.screen = .done
                case "chat": c.model.screen = .chat
                case "resume": c.model.screen = .resume
                case "build": c.model.debugBuild(errors: URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "errors" })?.value == "1")
                case let n: if let i = Int(n) { c.model.draft.step = max(0, min(OnboardingDraft.stepTitles.count - 1, i)); c.model.screen = .steps }   // 8 — «Допоможи розробці»
                }
                // ?base=new — крок «База» з «Новою з шаблону» (ONB-06), ?path=fresh|existing — шлях зі «Старту» (перевірка вигляду)
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if let pth = q.first(where: { $0.name == "path" })?.value, let v = OnboardingDraft.Path(rawValue: pth) { c.model.draft.path = v }
                if q.first(where: { $0.name == "base" })?.value == "new" {
                    c.model.draft.baseExists = false; c.model.draft.basePath = "~/lebase"; c.model.draft.sync = .mac; c.model.draft.syncChosen = nil
                }
                // ?update=offer|download|installing|failed|resumed — картка ONB-00c без справжнього оновлення (стани `Updater.debug`)
                if let st = q.first(where: { $0.name == "update" })?.value {
                    let m = c.model, u = Updater.shared
                    m.updateDeclined = false; m.updateStarted = false; m.updateRetry = false; m.resumedVersion = nil
                    switch st {
                    case "offer": u.debug("ok")
                    case "download": u.debug("download"); m.updateStarted = true
                    case "installing": u.debug("ready"); m.updateStarted = true
                    case "failed": u.debug("off"); m.updateStarted = true; m.lastUpdateVersion = "0.5.0"; m.updateFailBase = u.failures - 1
                    case "resumed": u.debug("off"); m.resumedVersion = SplashController.currentVersion
                    default: break
                    }
                }
                // ?folder=<абсолютний шлях> — «Моя папка» з цією папкою і розбором (перевірка ONB-06a/f без вибору в діалозі)
                if let f = q.first(where: { $0.name == "folder" })?.value, !f.isEmpty {
                    c.model.draft.syncChosen = nil; c.model.useExistingFolder(f)
                }
                // ?about=ask|reading|filled — стани «Про тебе» від агента без запуску агента (перевірка вигляду)
                if let a = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "about" })?.value {
                    let m = c.model
                    m.loadAboutContext()
                    switch a {
                    case "reading": m.aboutPhase = .reading; m.aboutShownSources = 9
                    case "filled": m.draft.about.text = "Перевірка вигляду: чернетка агента."; m.aboutPhase = .filled
                    default: m.draft.about.text = nil; m.aboutPhase = .idle
                    }
                }
            case "debug/calendar":   // lebase://debug/calendar?state=fake|off — вигадані зустрічі сьогодні (без дозволу TCC)
                AppModel.shared.debugCalendar(fake: URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "state" })?.value != "off")
            case "debug/deadline":   // lebase://debug/deadline — сповіщення «Сьогодні дедлайн» зараз, без «уже казали» (MAIN-40)
                AppModel.shared.deadlineTick(force: true)
            case "debug/builtin":   // lebase://debug/builtin?id=week|daily|meetings-prep — поставити модуль з коробки (MOD-30–32)
                if let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value {
                    AppModel.shared.installBuiltinModule(id)
                }
            case "debug/review":   // lebase://debug/review?state=due|evidence|off — картка розбору тижня / агент шукає докази / скинути
                AppModel.shared.debugReview(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "state" })?.value)
            case "debug/prep":   // lebase://debug/prep?state=fake|run|off — фонова підготовка: вигадана відповідь у першому «Зараз» / один хід по-справжньому / прибрати
                let m = AppModel.shared
                switch URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "state" })?.value {
                case "run": m.prepTick(force: true)
                case "off": m.debugPrep(fake: false)
                default: m.debugPrep(fake: true)
                }
            case "debug/readonly":   // lebase://debug/readonly?on=1|0 — ST-41b: база «від новішої Lebase» без зміни файлів
                AppModel.shared.debugReadOnly(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "on" }?.value != "0")
            case "debug/study":   // lebase://debug/study?out=/abs/file — «Вивчити агентом» на поточній базі; результат у файл
                // ?path=<папка> — лише вибрати її на кроці «База» (без запуску); &sync=mac|github; &new=1 — «Нова з шаблону»; &run=1 — вивчити
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let v = { (n: String) in q.first { $0.name == n }?.value }
                DebugFlows.study(out: v("out"), path: v("path"), sync: v("sync"), fresh: v("new") == "1", run: v("run") != "0")
            case "debug/github":   // lebase://debug/github?step=start|connect&name=…&out=/abs/file — вхід кодом і підключення без кліків
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                DebugFlows.github(step: q.first { $0.name == "step" }?.value ?? "start", name: q.first { $0.name == "name" }?.value,
                                  out: q.first { $0.name == "out" }?.value)
            case "debug/health":   // lebase://debug/health?bad=1 — показати картку перевірки з вигаданими проблемами; bad=0 — справжня перевірка
                let m = AppModel.shared
                m.healthSnooze = nil
                if URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "bad" })?.value == "0" { m.runHealthCheck(force: true) }
                else {
                    var f = HealthFacts(); f.basePath = m.lebase.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
                    f.gitIdentity = false; f.identityPrefill = .init(name: "Олена Коваль", email: "olena@work.example", source: "акаунта GitHub")
                    f.runsAutoFixedAt = Date(); f.scheduleEnabled = true; f.scheduleInstalled = false
                    f.profiles = [ProfileAuth(spheres: ["Особисте"], account: "olena@example.com"),
                                  ProfileAuth(dir: NSHomeDirectory() + "/.claude-work", spheres: ["Робота"], loggedIn: false)]
                    // ST-40a: попередження про версію — у «Пізніше» є «Не нагадувати про цю версію» (лише в памʼяті).
                    f.claudeVersion = "1.0.8"; f.claudeLatest = "1.1.2"; f.claudeInstall = .homebrewCask("claude-code@latest")
                    m.health = HealthCheck.evaluate(f)
                }
            case "debug/error":   // lebase://debug/error?kind=push|conflict|file|io|git&fails=2 — картка помилки ST-02a; fails — невдалі push для чипа/банера ST-01a; kind=off — прибрати
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                let m = AppModel.shared
                if let n = q?.first(where: { $0.name == "fails" })?.value.flatMap(Int.init) {
                    m.pushFailures = n; m.pushProblem = n > 0 ? "! [rejected] main -> main (fetch first)\nerror: failed to push some refs" : nil
                    m.pushConflict = false
                    // kind=conflict з fails — як `SyncOutcome.conflict`: текст без «conflict», ознака — з результату синку.
                    if n > 0, q?.first(where: { $0.name == "kind" })?.value == "conflict" { m.pushConflict = true; m.pushProblem = "remote змінився ще раз під час rebase" }
                }
                switch q?.first(where: { $0.name == "kind" })?.value ?? "push" {
                case "off": m.error = nil
                case "file": m.error = .fileChanged("tasks.md")
                case "io": m.error = .io("Перевірка вигляду: не вдалося записати inbox/2026-11-08-1012-ideia.md")
                case "git": m.error = .git("Перевірка вигляду: git commit завершився з помилкою")
                case "conflict": m.error = .push(ahead: 2, conflict: true, log: "CONFLICT (content): Merge conflict in tasks.md")
                default: m.error = .push(ahead: 2, conflict: false, log: "! [rejected] main -> main (fetch first)")
                }
                MainWindowController.shared.show()
            case "debug/sync":   // lebase://debug/sync?id=english&state=stale|ok|off — вигаданий журнал синку модуля (лише в памʼяті), MOD-09
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                let id = q?.first(where: { $0.name == "id" })?.value ?? "english"
                AppModel.shared.debugModuleSync(id, state: q?.first(where: { $0.name == "state" })?.value ?? "stale")
            case "debug/feedback-moment":   // lebase://debug/feedback-moment — скинути «питання в моменті» (FB-02a): знову на «Сьогодні», якщо є Збір
                FeedbackMoments.shared.reset()
                MainWindowController.shared.show()
            case "debug/offline":   // lebase://debug/offline?on=1 — імітувати офлайн; on=0 — повернути
                let on = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "on" })?.value != "0"
                AppModel.shared.network.simulate(online: !on)
            case "debug/limit":   // lebase://debug/limit?kind=usage|credits|auth|key|daily|dailyusd — показати паузу агента
                let k = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "kind" })?.value
                let a = AppModel.shared.agent
                switch k {
                case "credits": a.setLimit(.credits)
                case "auth": a.setLimit(.auth)
                case "profile":   // SET-06c: пауза лише профілю — ?kind=profile&dir=/abs/.claude-x (off — зняти)
                    if let d = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "dir" })?.value {
                        a.blockProfile(AgentProfileRoute.normalize(d))
                    }
                case "key": a.setLimit(.apiKey)
                case "daily": a.setLimit(.daily(used: 20, limit: 20))
                case "dailyusd": a.setLimit(.dailyCost(spent: 5.12, limit: 5))
                case "off": a.resumeNow(); for d in a.blockedProfiles { a.unblockProfile(d) }
                default: a.setLimit(.usage(resetsAt: Date().addingTimeInterval(2 * 3600 + 14 * 60)))
                }
            case "debug/inbox":   // lebase://debug/inbox?state=looking|off — Inbox у стані «Агент дивиться…» (MAIN-07b)
                AppModel.shared.debugInbox(looking: URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "state" })?.value != "off")
                MainWindowController.shared.show()
            case "debug/update":   // lebase://debug/update?state=checking|ok|adapt|night|download|ready|updated|off — стани оновлення (SET-10, MAIN-11a)
                Updater.shared.debug(URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "state" })?.value ?? "ok")
            case "debug/palette":   // lebase://debug/palette?q=… — відкрити ⌘K з запитом
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "q" })?.value ?? ""
                let m = AppModel.shared
                m.base.loadIfNeeded(root: m.lebase.root)
                m.palette.shown = true; m.palette.query = q
                MainWindowController.shared.show()
            case "debug/modules":   // lebase://debug/modules[?stale=<id>] — поповер «Модулі ▾» (MOD-10); stale — «не відкривали 30 днів»
                if let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "stale" })?.value {
                    ModuleUsage.shared.debugAge(id)
                }
                MainWindowController.shared.show()
                NotificationCenter.default.post(name: .openModulesMenu, object: nil)
            case "debug/base-move":   // lebase://debug/base-move?root=<тека замість iCloud>&to=icloud|local — перенос бази (SET-05a) без кліків
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                // Лише з підставною текою: без `root` маршрут цілився б у справжній iCloud Drive.
                guard let r = q.first(where: { $0.name == "root" })?.value, !r.isEmpty else { NSLog("Lebase debug/base-move: потрібен root="); break }
                setenv("LEBASE_ICLOUD_ROOT", r, 1)
                let sync = BaseSyncModel()
                sync.move(toICloud: q.first(where: { $0.name == "to" })?.value != "local")
                if let e = sync.moveError { NSLog("Lebase debug/base-move: \(e)"); AppModel.shared.showToast(e) }
            case "debug/size":   // lebase://debug/size?w=900&h=640 — розмір головного вікна
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if let w = q.first(where: { $0.name == "w" })?.value.flatMap(Double.init), let h = q.first(where: { $0.name == "h" })?.value.flatMap(Double.init) {
                    MainWindowController.shared.resize(to: NSSize(width: w, height: h))
                }
            case "debug/motion":   // lebase://debug/motion?slow=10 — рух вікон у N разів повільніше (перевірка ST-30 знімками); slow=1 — як є
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                WindowMotion.slow = max(1, q.first(where: { $0.name == "slow" })?.value.flatMap(Double.init) ?? 1)
            case "debug/thread-file":   // lebase://debug/thread-file?thread=<id>&index=N&path=… — те саме, що клік по файлу в «ЗМІНИВ ЦЕЙ ХІД» (MAIN-02k)
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if let id = q.first(where: { $0.name == "thread" })?.value, let t = Threads.load(id: id, lebase: AppModel.shared.lebase.root),
                   let p = q.first(where: { $0.name == "path" })?.value {
                    ThreadReturn.shared.open(p, thread: t, index: Int(q.first(where: { $0.name == "index" })?.value ?? "") ?? 0, model: AppModel.shared)
                    MainWindowController.shared.show()
                }
            case "debug/lab":   // lebase://debug/lab?state=retiring|moved|off — Лабораторія з міткою «зникне» / вказівником «переїхало» (SET-14a)
                LabUI.debugState = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "state" })?.value
                if LabUI.debugState == "off" { LabUI.debugState = nil }
                SettingsOpener.open(section: .lab)
            case "debug/lm-history":   // lebase://debug/lm-history — Лабораторія → «Що робила локальна модель» (SET-14d)
                LabRoute.openHistory()
            case "debug/toggle":   // lebase://debug/toggle — те саме, що клавіша вікна (правий ⌘): показати / сховати
                MainWindowController.shared.toggle()
            case "debug/quick":   // lebase://debug/quick?text=… — Quick-панель з текстом (SET-14c: підказка сфери)
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                QuickPanelController.shared.show()
                QuickPanelController.shared.state.text = q.first { $0.name == "text" }?.value ?? ""
            case "debug/quick-fly":   // lebase://debug/quick-fly — Quick-панель, через 0,8 с «запис»: летить у menu bar (без запису в базу)
                QuickPanelController.shared.show()
                QuickPanelController.shared.state.status = "Збережено · перевірка руху"
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { MainActor.assumeIsolated { QuickPanelController.shared.close(fly: true) } }
            case "debug/fullscreen":   // lebase://debug/fullscreen?on=1|0[&settings=1] — повний екран головного вікна; settings — і відкрити налаштування поверх
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let on = q.first(where: { $0.name == "on" })?.value != "0"
                if on != MainWindowController.shared.isFullScreen { MainWindowController.shared.toggleFullScreen() }
                if q.first(where: { $0.name == "settings" })?.value == "1" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { SettingsOpener.open() }
                }
            case "debug/tails-select":   // lebase://debug/tails-select?n=2[&pick=1] — «Хвости»: вибрати перші n задач, pick=1 — поповер «Перенести в…» (MAIN-02c)
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let n = q.first(where: { $0.name == "n" })?.value.flatMap(Int.init) ?? 2
                let m = AppModel.shared
                m.tab = .tails
                MainWindowController.shared.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    m.tails.selection.clear()
                    for k in m.tails.order.prefix(n) { m.tails.selection.click(k, .toggle, order: m.tails.order) }
                    if q.contains(where: { $0.name == "pick" && $0.value == "1" }) { m.tails.picking = true }
                }
            case "debug/tails-toast":   // lebase://debug/tails-toast?kind=bulk|one|drop — MAIN-02f: тост переносу (без запису) або підсвітка заголовка сфери
                let kind = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "kind" })?.value ?? "bulk"
                let m = AppModel.shared
                m.tab = .tails
                MainWindowController.shared.show()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    let open = m.tasks?.openItems.filter { $0.project != nil } ?? []
                    guard let to = m.selectableProjects.last, let first = open.first else { return }
                    switch kind {
                    case "one":
                        m.tails.show(TailsMove(text: first.text, from: first.project, to: to, before: "", after: "",
                                               threadId: nil, oldThreadProject: nil, ruleSource: nil))
                    case "drop":
                        m.tails.dropTarget = m.tasks?.sections.first(where: { $0.kind.project != nil && !$0.kind.isNotMine })?.title
                    default:
                        m.tails.show(TailsBulkMove(items: open.prefix(3).map { .init(text: $0.text, from: $0.project, threadId: nil, oldThreadProject: nil) },
                                                   to: to, before: "", after: ""))
                    }
                }
            case "today":   // lebase://today[?edit=1] — «Сьогодні», з edit=1 — режим редагування блоків
                let m = AppModel.shared
                m.tab = .today
                if url.query?.contains("edit=1") == true { m.todayEditKind = m.todayLayout.active(focusOn: m.onlyFocus); m.todayEditing = true }
                MainWindowController.shared.show()
            case "inbox": AppModel.shared.showInbox()   // lebase://inbox — розбір Inbox
            case "module/new":   // lebase://module/new[?idea=…] — розмова «Новий модуль»
                let idea = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "idea" })?.value ?? ""
                AppModel.shared.createModule(idea)
            case "module/sync":   // lebase://module/sync?id=<id>[&out=/abs/файл.json] — запустити скрипт синку модуля; out — підсумок для агента
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if let id = q.first(where: { $0.name == "id" })?.value {
                    AppModel.shared.runModuleScriptForAgent(id, out: URLRoutePolicy.safeOut(q.first(where: { $0.name == "out" })?.value,
                                                                                            temp: FileManager.default.temporaryDirectory, devBuild: dev),
                                                            worktree: q.first(where: { $0.name == "worktree" })?.value)   // worktree — пробний запуск з копії зміни
                }
            case "debug/module-say":   // lebase://debug/module-say?text=… — хід у поточній розмові «Новий модуль» (перевірка без кліків); out=/abs/x.json — стан розмови
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let m = AppModel.shared
                if let t = q.first(where: { $0.name == "text" })?.value, !t.isEmpty {
                    // ref=/abs/знімок.png — референс, як із поля: копія в чернетку розмови і лінк у повідомленні.
                    var text = t
                    if let r = q.first(where: { $0.name == "ref" })?.value {
                        if m.moduleCreation == nil { m.createModule() }
                        let folder = ModuleRefs.draftFolder(m.moduleCreation?.draftId ?? "draft")
                        if let p = try? AttachmentStore.save(from: URL(fileURLWithPath: r), ext: (r as NSString).pathExtension, folder: folder,
                                                             hint: Attachments.hint(sourceName: (r as NSString).lastPathComponent, text: t), root: m.lebase.root) {
                            text = Attachments.appending([p], to: t)
                        }
                    }
                    if m.moduleCreation == nil || !m.moduleCreateShown { m.createModule(text) } else { m.sendModuleCreate(text) }
                }
                if q.contains(where: { $0.name == "accept" }), let p = m.moduleCreateReplies.last?.plan {   // accept=1 — «Створити модуль» за останнім планом
                    m.acceptModulePlan(p, withoutData: q.first(where: { $0.name == "accept" })?.value == "nodata")
                }
                if let o = q.first(where: { $0.name == "out" })?.value {
                    let last = m.moduleCreation?.turns.last.flatMap { m.runRecord(for: $0) }
                    let d: [String: Any] = ["turns": m.moduleCreation?.turns.count ?? 0, "status": last.map { "\($0.status)" } ?? "queued",
                                            "reply": last?.resultText ?? "", "stage": "\(m.moduleCreateStage)", "module": m.createdModule?.id ?? "",
                                            "checking": m.moduleCreateChecking,
                                            "report": m.createdModule.map { m.moduleInstallReport($0).items.map { ($0.ok ? "✓ " : "× ") + $0.text } } ?? []]
                    try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: o))
                }
            case "debug/module-state":   // lebase://debug/module-state?id=<id>&out=/abs/x.json — журнал синку, пауза, зміна агентом, пропозиція (перевірка без кліків)
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let m = AppModel.shared
                if let id = q.first(where: { $0.name == "id" })?.value, let o = q.first(where: { $0.name == "out" })?.value {
                    let log = (m.moduleSyncLog[id] ?? []).prefix(12).map { e in
                        "\(DateFormats.HHmm.string(from: e.at)) \(e.status.symbol) \(e.by) files=\(e.files) \(e.reason ?? "") \(e.note)"
                    }
                    let st = m.moduleState(id)
                    let p = m.moduleProposals[id]
                    let d: [String: Any] = ["log": Array(log), "paused": st?.syncPaused == true, "enabled": st?.enabled == true,
                                            "changing": m.moduleChanging.contains(id), "syncQueued": m.syncQueued(id),
                                            "proposal": p.map { "v\($0.fromVersion) → v\($0.toVersion): \($0.summary ?? "")" } ?? "",
                                            "agentRunning": m.agent.isRunning, "queue": m.agent.queue.count]
                    try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys]).write(to: URL(fileURLWithPath: o))
                }
            case "debug/panel-text":   // lebase://debug/panel-text?id=<модуль>&out=/abs/x.txt — видимий текст живої панелі модуля
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if let id = q.first(where: { $0.name == "id" })?.value, let o = q.first(where: { $0.name == "out" })?.value {
                    ModuleViewCache.shared.debugTexts(module: id) { t in
                        try? t.joined(separator: "\n=====\n").write(to: URL(fileURLWithPath: o), atomically: true, encoding: .utf8)
                    }
                }
            case "debug/module-grill":   // lebase://debug/module-grill?state=questions|ref|plan|keys — розпитування «Новий модуль» без агента
                let st = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "state" })?.value ?? "questions"
                AppModel.shared.debugModuleGrill(st)
            case "module/import":   // lebase://module/import[?path=/abs/x.lebasemodule|папка][&git=url] — картка імпорту (MOD-11)
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                SettingsOpener.open(section: .modules)
                let flow = ModuleImportFlow.shared
                if let p = q.first(where: { $0.name == "path" })?.value { flow.load(file: URL(fileURLWithPath: p)) }
                else if let g = q.first(where: { $0.name == "git" })?.value {
                    // Лише підставити адресу: клонує людина кнопкою «Завантажити» (посилання не ходить у мережу само).
                    flow.open(); flow.gitURL = g; flow.gitShown = true
                }
                else { flow.open() }
            case "module/oauth":   // MOD-23: повернення з OAuth у браузері (лише до відкритого входу з тим самим state)
                ModuleOAuth.complete(url)
            case "module":   // lebase://module?id=english[&command=review][&enable=1] — вкладка модуля
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if let id = q.first(where: { $0.name == "id" })?.value {
                    if q.contains(where: { $0.name == "enable" }) { AppModel.shared.setModule(id) { $0.enabled = true } }
                    if let c = q.first(where: { $0.name == "command" })?.value { AppModel.shared.runModuleCommand(id, c) } else { AppModel.shared.openModule(id) }
                    if q.contains(where: { $0.name == "edit" }) { AppModel.shared.moduleEditing = true }
                    if q.contains(where: { $0.name == "settings" }) {   // MOD-06; &fields=1 — одразу до «Власних полів»
                        ModuleSettingsRoute.shared.scrollToFields = q.contains(where: { $0.name == "fields" })
                        ModuleSettingsRoute.shared.open(id, model: AppModel.shared)
                    }
                }
            case "debug/tidy":   // MAIN-01h: прогін «Порядку» зараз, без паузи (лише dev / пісочниця)
                TidyRunner.shared.runNow(model: AppModel.shared)
            case "zvodka":   // lebase://zvodka — екран останнього збору; ?id=<файл прогону, напр. 2026-11-23-1800.json>
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                AppModel.shared.showZvodka(q.first { $0.name == "id" }?.value)
            case "debug/proposal":
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if let id = q.first(where: { $0.name == "id" })?.value {
                    switch q.first(where: { $0.name == "action" })?.value {   // ?action=trial|discard|apply — рішення без кліку
                    case "trial": AppModel.shared.trialProposal(id)
                    case "discard": AppModel.shared.discardProposal(id)
                    case "apply": AppModel.shared.applyProposal(id)
                    default:
                        // &widget=1 — зміна лише блоку: превʼю на «Сьогодні» і тред модуля поруч (MOD-07a)
                        let w = q.contains(where: { $0.name == "widget" })
                        if w { AppModel.shared.tab = .today }
                        AppModel.shared.debugProposal(id, widget: w)
                        if w { return }
                    }
                    AppModel.shared.openModule(id)
                }
            case "debug/check":   // lebase://debug/check?id=<модуль>&out=/abs/dir — автоперевірка і знімки станів без агента
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let m = AppModel.shared
                if let id = q.first(where: { $0.name == "id" })?.value, ModulePackage.isValidID(id),
                   let man = m.modules.first(where: { $0.folder == id })?.manifest {
                    // Рендер панелі з її reads і мережею — лише ввімкненому модулю або тому, що зараз будує агент.
                    guard dev || m.moduleState(id)?.enabled == true || m.createdModule?.id == id else {
                        m.showToast(ModuleScriptGate.moduleOffNote); return
                    }
                    let folder = ModuleAPI.dir(m.lebase.root).appendingPathComponent(id)
                    let out = URLRoutePolicy.safeOut(q.first(where: { $0.name == "out" })?.value, temp: FileManager.default.temporaryDirectory, devBuild: dev)
                        ?? m.lebase.root.appendingPathComponent(".lebase/runs/checks/\(id)")
                    Task { @MainActor in
                        let issues = ModuleLint.check(folder: folder, manifest: man)
                        let shots = await ModuleSnapshot.renderAll(manifest: man, folder: folder, lebase: m.lebase.root, out: out)
                        try? (issues.joined(separator: "\n")).write(to: out.appendingPathComponent("issues.txt"), atomically: true, encoding: .utf8)
                        m.showToast("Перевірка «\(man.name)»: \(shots.count) знімків, зауважень \(issues.count)")
                    }
                }
            case "debug/whatsnew": WhatsNewController.show(from: "0.1.0")
            case "debug/module-share":   // MOD-11d: ?id=<модуль> — одразу «що піде»
                ModuleShareWindow.show(module: URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "id" }?.value)
            case "debug/module-call":   // MOD-12: ?id=&cmd= — команда модуля (тиха — тостом); ?id=&text= — режим ⌥Space
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let v = { (k: String) in q.first { $0.name == k }?.value }
                if let id = v("id"), let cmd = v("cmd") { AppModel.shared.runModuleCommand(id, cmd) }
                else if let id = v("id"), let text = v("text") {
                    QuickPanelController.shared.show()
                    QuickPanelController.shared.state.moduleMode = id
                    QuickPanelController.shared.state.text = text
                    QuickPanelController.shared.submit()
                }
            case "debug/notch":   // lebase://debug/notch?state=asks|external|working|zvodka|done|summary|error|off&expand=1|0 — «Біля камери» без агента
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
                let expand = q?.first(where: { $0.name == "expand" })?.value.map { $0 == "1" }
                NotchIndicator.shared.debug(state: q?.first(where: { $0.name == "state" })?.value, expand: expand)
            case "debug/splash": SplashController.show(status: "Збираю базу…")
            case "debug/snapshot":
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if let v = q.first(where: { $0.name == "view" })?.value, let o = q.first(where: { $0.name == "out" })?.value {
                    DebugSnapshot.render(v, to: URL(fileURLWithPath: o), dark: q.first(where: { $0.name == "theme" })?.value != "light")
                }
            case "settings": SettingsOpener.open()
            case "settings/usage": UsageSettings.open()   // SET-01b
            case "debug/usage":   // lebase://debug/usage?demo=1|0 — SET-01b з вигаданим тижнем (на диск не пишеться)
                let demo = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "demo" })?.value != "0"
                UsageTracker.shared.debugDemo(demo)
                UsageSettings.open()
            case "settings/zvodka-stats":   // SET-04a «Збір · статистика»
                SettingsOpener.requestedZvodkaStats = true
                SettingsOpener.open(section: .zvodka)
            case let p where p.hasPrefix("settings/"):   // lebase://settings/spheres — відкрити розділ
                // ?add=1 — у «Джерелах» одразу каталог «Додати джерело»
                if URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "add" }) == true { SourcesSettings.openAdd = true }
                // ?more=1 — розгорнути «Більше налаштувань» розділу (в «Агенті» — ще й «Додатково» з профілями)
                let more = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.contains(where: { $0.name == "more" }) == true
                let sec = SettingsSection(rawValue: String(p.dropFirst(9)))
                if more, sec == .agent { SettingsOpener.requestedAgentMore = true }
                // ?source=<ім'я з sources[]> — сторінка джерела (SET-03j/k): «claude.ai Slack», «folder:~/x», «module:rates»
                if let src = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "source" })?.value {
                    SourcesSettings.openDetail = src
                    NotificationCenter.default.post(name: .sourcesOpenDetail, object: src)
                }
                SettingsOpener.open(section: sec, anchor: more && sec != .agent ? sec.map { "more-" + $0.home.rawValue } : nil)
            case "history": HistoryController.show()
            case "feedback":   // lebase://feedback[?kind=bug|idea|friction&text=…] — FB-01 поверх ключового вікна
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                FeedbackWindow.show(prefill: q.first(where: { $0.name == "text" })?.value ?? "",
                                    kind: q.first(where: { $0.name == "kind" })?.value.flatMap(FeedbackKind.init(rawValue:)),
                                    screenshot: q.isEmpty)   // з текстом ззовні — без автознімка
            case "debug/hotkey-conflict":   // lebase://debug/hotkey-conflict — картка ST-11 «⌥Space не спрацює»
                HotKeyWarning.show(["⌥Space"])
            case "debug/notify":   // lebase://debug/notify?kind=ask|done|zvodka|push — сповіщення OUT-03 з діями (без коміту «Відкотити» відкриє історію)
                let kind = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "kind" })?.value ?? "ask"
                let t = AppModel.shared.threads.keys.sorted().last
                switch NoticeCategory(rawValue: kind) ?? .ask {
                case .ask: Notifier.shared.notify(title: "Агент питає · тест", body: "Правило кешу на Cloudflare вже додано?", threadId: t, category: .ask)
                case .done: Notifier.shared.notify(title: "Агент закінчив · тест", body: "План готовий. Синхронізовано.", threadId: t, category: .done)
                case .zvodka: Notifier.shared.notify(title: "Збір готовий", body: "Знайшла 2 хвости. Синхронізовано.", category: .zvodka)
                case .push: Notifier.shared.notifyPushFailed(body: "Зміни збережено на цьому Mac: на GitHub є новіші.")
                case .importRemind:
                    let n = FirstRun.importNotice([.keep])
                    Notifier.shared.notifyImport(title: n.title, body: n.body)
                }
            case "menu": MenuBarOpener.open()   // lebase://menu — як правий ⌘ + ⌥: меню menu bar (за вирізом — панеллю під menu bar)
            case "debug/menu":   // меню menu bar у звичайному вікні — для скріншотів (іконка часто за вирізом)
                let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 352, height: 600), styleMask: [.titled, .closable], backing: .buffered, defer: false)
                w.title = "Lebase — меню"
                w.isReleasedWhenClosed = false
                let host = NSHostingController(rootView: MenuBarMenu().environmentObject(AppModel.shared))
                host.sizingOptions = [.preferredContentSize]
                w.contentViewController = host
                w.center(); NSApp.activate(ignoringOtherApps: true); w.makeKeyAndOrderFront(nil)
            case "thread":   // zvod://thread?id=2026-11-02-… або ?task=<початок тексту задачі> — відкрити тред задачі
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if let id = q.first(where: { $0.name == "id" })?.value {
                    AppModel.shared.openThread(id: id)
                } else if let t = q.first(where: { $0.name == "task" })?.value?.lowercased(),
                          let item = AppModel.shared.tasks?.sections.flatMap(\.items).first(where: { $0.isOpen && $0.text.lowercased().hasPrefix(t) }) {
                    AppModel.shared.openThread(for: item)
                    MainWindowController.shared.show()
                }
            case "base":   // zvod://base?path=people/x.md — вкладка «База» з файлом; zvod://base?search=… — пошук по тексту
                let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let m = AppModel.shared
                m.base.loadIfNeeded(root: m.lebase.root)
                if let p = q.first(where: { $0.name == "path" })?.value { m.openBase(p) } else { m.tab = .base }
                if let s = q.first(where: { $0.name == "search" })?.value { m.base.searchQuery = s; m.base.showSearch() }
                MainWindowController.shared.show()
            case "doc":   // zvod://doc?path=people/x.md — перегляд md з lebase
                if let p = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "path" })?.value {
                    // Лише файл з бази: посилання ззовні не відкриває в довіреному вікні що завгодно з диска.
                    let target = AppModel.shared.lebase.root.appendingPathComponent(p).standardizedFileURL
                    if let rel = BasePath.relative(target, root: AppModel.shared.lebase.root), !rel.isEmpty {
                        DocViewerController.shared.open(target)
                    } else {
                        AppModel.shared.showToast("Відкриваю лише файли з бази")
                    }
                }
            default: break
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainWindowController.shared.show()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let agent = AppModel.shared.agent
        if quitWhenIdle { return .terminateNow }
        if agent.isRunning {
            // Макет «Підтвердження незворотних дій»: Enter / Esc — безпечна дія (скасувати).
            let n = agent.runs.count
            let alert = NSAlert()
            alert.messageText = "Вийти з Lebase?"
            // ST-22: обірвані ходи й черга — у .lebase/queue.json, після запуску підуть знову (AgentRunner.prepareForQuit).
            alert.informativeText = "Агент зараз працює (\(n == 1 ? "1 розмова" : "\(n) розмови")). Вони продовжаться після наступного запуску — нічого не загубиться."
            alert.addButton(withTitle: "Скасувати")
            alert.addButton(withTitle: "Дочекатись і вийти")
            alert.addButton(withTitle: "Вийти зараз")
            NSApp.activate(ignoringOtherApps: true)
            switch alert.runModal() {
            case .alertSecondButtonReturn:
                quitWhenIdle = true
                AppModel.shared.showToast("Вийду, щойно агент закінчить")
                return .terminateCancel
            case .alertThirdButtonReturn:
                AgentRunnerTerminator.stopNow()
                return .terminateNow
            default:
                return .terminateCancel
            }
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Галочки, що чекають на пакетний коміт, не губимо.
        AppModel.shared.flushCommit()
    }
}

extension Notification.Name {
    static let settingsSection = Notification.Name("lebase.settingsSection")
}

enum AgentRunnerTerminator {
    @MainActor static func stopNow() {
        AppModel.shared.agent.prepareForQuit()   // спершу записати, що йшло, — потім зупиняти
        AppModel.shared.agent.stopAll()
    }
}

/// Налаштування — власне вікно: `showSettingsWindow:` / SwiftUI `Settings` в accessory-аппці на macOS 27 мовчки не відкривається.
@MainActor
enum SettingsOpener {
    private static var window: NSWindow?

    static var requested: SettingsSection?
    /// `lebase://settings/zvodka-stats` — SET-04a.
    static var requestedZvodkaStats = false
    /// `lebase://settings/agent?more=1` — одразу з розгорнутим «Додатково» (SET-06a/06c, перевірка вигляду).
    static var requestedAgentMore = false

    /// SET-06b: помилка запуску «API-ключ не підходить» → Налаштування → Агент, поле ключа у фокусі.
    static var requestedApiKey = false
    static func openApiKey() {
        requestedApiKey = true
        open(section: .agent)
    }

    /// Дія з налаштувань веде в головне вікно (агент, модуль, база) — налаштування ховаємо, щоб не лишались поверх.
    static func close() { window?.orderOut(nil) }

    /// Сховати налаштування і виконати дію в головному вікні.
    static func goToApp(_ action: () -> Void) {
        close()
        action()
        MainWindowController.shared.show()
    }

    /// Ширина фіксована (бічна панель 210 + контент ~770), висота — від 520, тягнеться (settings.md, «Каркас вікна»).
    static let width: CGFloat = 980
    private static let delegate = SettingsWindowDelegate()

    /// Блок усередині «Більше налаштувань» розділу (скорочення 30.11): розгорнути і прокрутити до нього.
    static var requestedAnchor: String?
    static func takeAnchor() -> String? { defer { requestedAnchor = nil }; return requestedAnchor }

    static func open(section: SettingsSection? = nil, anchor: String? = nil) {
        requestedAnchor = anchor
        if let section { requested = section; NotificationCenter.default.post(name: .settingsSection, object: section) }
        let w = window ?? {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 760),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Налаштування"
            w.isReleasedWhenClosed = false
            // Поверх повноекранного головного вікна — на тому ж робочому столі, а не на іншому Space. `.fullScreenNone`
            // сюди не можна: він виключає `.fullScreenAuxiliary`, і вікно на повноекранному Space не показувалось.
            // Свого повного екрана немає й так: допоміжне вікно його не отримує, «zoom» вимкнено.
            w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            w.contentMinSize = NSSize(width: width, height: 520)
            // 980 pt — мінімум; ширше можна (19.11, нотатка «вікно налаштувань 980 pt»).
            w.backgroundColor = NSColor(Z.window)
            w.contentView = NSHostingView(rootView: SettingsView(agent: AppModel.shared.agent).environmentObject(AppModel.shared))
            w.standardWindowButton(.zoomButton)?.isEnabled = false
            w.delegate = delegate
            // Лише положення: розмір щоразу типовий (setFrameAutosaveName зберіг би й ширину).
            if let p = SettingsWindowDelegate.savedTopLeft, NSScreen.screens.contains(where: { $0.visibleFrame.insetBy(dx: -40, dy: -40).contains(p) }) {
                w.setFrameTopLeftPoint(p)
            } else {
                w.center()
            }
            window = w
            return w
        }()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}

/// Подвійний клік по заголовку не розтягує вікно налаштувань; положення — в UserDefaults.
final class SettingsWindowDelegate: NSObject, NSWindowDelegate {
    private static let key = "settingsWindowTopLeft"
    static var savedTopLeft: NSPoint? {
        (UserDefaults.standard.string(forKey: key)).map { NSPointFromString($0) }
    }
    func windowShouldZoom(_ window: NSWindow, toFrame newFrame: NSRect) -> Bool { false }
    /// Тост аппки — у вікні, де людина зараз: Налаштування активні — тут, інакше в головному (SET-03c «Після», 21.11).
    func windowDidBecomeKey(_ n: Notification) { if !AppModel.shared.settingsKey { AppModel.shared.settingsKey = true } }
    func windowDidResignKey(_ n: Notification) { if AppModel.shared.settingsKey { AppModel.shared.settingsKey = false } }
    func windowWillClose(_ n: Notification) { AppModel.shared.settingsKey = false }
    func windowDidMove(_ n: Notification) {
        guard let w = n.object as? NSWindow else { return }
        UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: w.frame.minX, y: w.frame.maxY)), forKey: Self.key)
    }
}
