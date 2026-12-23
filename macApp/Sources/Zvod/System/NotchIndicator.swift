import AppKit
import SwiftUI
import Combine
import QuartzCore
import ZvodCore

/// «Біля камери» (docs/specs/notch.md; Налаштування → Вигляд, SET-08). Що показати і з яким пріоритетом — `NotchLogic` у ядрі.
/// На кожному екрані своя панель: вбудований з вирізом — знак ліворуч і текст праворуч по боках камери (OUT-10),
/// інші — «пігулка» під menu bar по центру (OUT-10b). Агент питає — розгортається сам на 6 с (OUT-10a), наведення
/// розгортає знову; Esc, відведений курсор або 6 с без дії — згортають. У спокої вікон немає.
@MainActor
final class NotchIndicator {
    static let shared = NotchIndicator()
    private var panels: [CGDirectDisplayID: NotchPanel] = [:]
    let state = NotchState()
    private var bags: Set<AnyCancellable> = []
    private var hideWork: DispatchWorkItem?
    private var shrinkWork: DispatchWorkItem?
    private var flashWork: DispatchWorkItem?
    private var collapseWork: DispatchWorkItem?
    /// OUT-10e: перерахувати ширину крила, коли агент працює рівно годину.
    private var hourWork: DispatchWorkItem?
    private var keyMonitors: [Any] = []

    /// Останній спалах (готово / помилка) і що з запусків ми вже бачили.
    private var flash: NotchFlash?
    /// OUT-10g: джерела, які вже «доїхали» в цьому Зборі.
    private var zbirSeen: Set<String> = []
    private var running: [String: AgentRunRecord] = [:]
    private var ended: [String: Date] = [:]
    private var lastAskKey: String?
    /// OUT-10c: найсвіжіше питання — нове розгортає панель, навіть якщо зверху стоїть старіше.
    private var newestAskKey: String?
    /// Екрани з аппкою на весь екран.
    private var fullscreen: Set<CGDirectDisplayID> = []
    /// lebase://debug/notch?state=… — показати стан без агента.
    private var debugPhase: NotchPhase?
    /// MOD-02b: збірка модуля йшла на минулому оновленні — щоб на її кінці показати «<назва> готова».
    private var buildWasRunning = false

    var mode: NotchMode { NotchMode(stored: UserDefaults.standard.string(forKey: "notchMode")) }

    func start() {
        AppModel.shared.objectWillChange.receive(on: RunLoop.main).sink { [weak self] _ in
            DispatchQueue.main.async { self?.update() }
        }.store(in: &bags)
        state.$expanded.dropFirst().removeDuplicates().sink { [weak self] on in
            DispatchQueue.main.async { self?.expandedChanged(on) }
        }.store(in: &bags)
        state.$hovered.dropFirst().removeDuplicates().sink { [weak self] on in
            DispatchQueue.main.async { self?.hoverChanged(on) }
        }.store(in: &bags)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layout() }
        }
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                if n.name == NSWorkspace.didLaunchApplicationNotification || n.name == NSWorkspace.didTerminateApplicationNotification {
                    MainActor.assumeIsolated { self?.otherAppCache = nil }
                }
                // Після перемикання Space вікна аппки на весь екран зʼявляються не одразу.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    MainActor.assumeIsolated { self?.refreshFullscreen(force: true); self?.update() }
                }
            }
        }
        update()
    }

    // MARK: - Debug

    /// lebase://debug/notch?state=asks|external|working|long|zvodka|nosources|done|quiet|summary|error|off&expand=1|0
    func debug(state name: String?, expand: Bool?) {
        let now = Date()
        state.others = []; NotchState.askCount = 0
        switch name {
        case "asks", "external":
            debugPhase = .asks
            state.ask = name == "external"
                ? .init(thread: nil, title: "сайт Acme — анонс", since: now.addingTimeInterval(-134), question: nil,
                        action: ExternalAction(service: "Slack", target: "#releases", text: "Реліз 2.4 на проді, дякую всім!", verb: "надіслати"),
                        actionKey: nil)
                : .init(thread: nil, title: "acme-infra — прод-деплой", since: now.addingTimeInterval(-134),
                        question: ThreadQuestion(text: "Збільшив ліміт памʼяті до 2 Gi. Перезапустити деплой на проді?", options: ["Так, перезапусти", "Ні"]),
                        action: nil, actionKey: nil)
        case "multi":   // OUT-10c: три треди питають
            debugPhase = .asks
            state.ask = .init(thread: "d1", title: "сайт Acme", since: now.addingTimeInterval(-134),
                              question: ThreadQuestion(text: "Правило Cloudflare вже додано? Якщо так — закрию ACME-214.", options: ["Так", "Ні"]),
                              action: nil, actionKey: nil)
            state.others = [.init(thread: "d2", title: "acme-infra", since: now.addingTimeInterval(-300),
                                  question: ThreadQuestion(text: "Можна перезапустити под api-7 на staging?", options: []), action: nil, actionKey: nil),
                            .init(thread: "d3", title: "звіт за жовтень", since: now.addingTimeInterval(-540),
                                  question: ThreadQuestion(text: "Брати години з Jira чи з календаря?", options: []), action: nil, actionKey: nil)]
            NotchState.askCount = 3
        case "remind":   // MOD-32: нагадування «Зустрічей»
            var f = NotchFlash.reminder(module: "meetings-prep", text: "за 10 хв · Weekly Acme", at: now)
            f.until = .distantFuture
            debugPhase = .done(f)
        case "working": debugPhase = .working(since: now.addingTimeInterval(-134))
        case "long": debugPhase = .working(since: now.addingTimeInterval(-3725))   // OUT-10e: понад годину
        case "zvodka": debugPhase = .zvodka(done: 4, total: 7); NotchState.zbirSource = "Telegram"   // OUT-10g
        case "building": debugPhase = .building(NotchBuild(name: "Англійська", done: 3, tools: 9, since: now.addingTimeInterval(-134)))   // MOD-02b
        case "ready":   // MOD-02b: «Англійська готова · Увімкнути» при наведенні
            let new = AppModel.shared.newModules.first
            var f = NotchFlash.moduleReady(id: new?.id ?? "english", name: new?.name ?? "Англійська", endedAt: now)
            f.until = .distantFuture
            debugPhase = .done(f)
        case "nosources": debugPhase = .zvodka(done: 0, total: nil)   // OUT-10e: Збір без джерел у конфігу
        case "done", "summary", "quiet":
            let z = name != "done"
            let f = NotchLogic.flash(status: .success, isZvodka: z, newFindings: name == "summary" ? 4 : (z ? 0 : nil), endedAt: now)!
            debugPhase = .done(NotchFlash(kind: f.kind, text: f.text, zvodka: f.zvodka, findings: f.findings, until: .distantFuture))
            if name == "summary" {
                state.summary = [.init(sphere: "Робота", color: Z.blue, text: "Марта: дока до пʼятниці"),
                                 .init(sphere: "Фриланс", color: Z.green, text: "Acme: правки до лендингу"),
                                 .init(sphere: "Блог", color: Z.yellow, text: "Коментар під постом")]
            }
        case "error":
            debugPhase = .error(NotchFlash(kind: .error, text: "агент: помилка", until: .distantFuture))
        case "off": debugPhase = nil
        default: break
        }
        update(force: true)
        if let expand {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                withAnimation(NotchState.motion) { self.state.expanded = expand && self.state.phase.map(NotchLogic.canExpand) == true }
            }
        }
    }

    func debugExpand(_ on: Bool) { debug(state: nil, expand: on) }

    /// MOD-32: нагадування модуля біля камери на хвилину; клік — модуль.
    func remind(module: String, text: String) {
        let f = NotchFlash.reminder(module: module, text: text, at: Date())
        flash = f
        scheduleFlashEnd(f)
        update(force: true)
    }

    // MARK: - Стан

    /// OUT-10c: усі треди, що чекають на людину (питання `??` або зовнішня дія), від найстарішого.
    private func askingAll() -> [NotchState.Ask] {
        let m = AppModel.shared
        return m.threads.values.compactMap { t -> NotchState.Ask? in
            let st = m.threadState(t)
            guard let last = t.messages.last, last.author == .agent else { return nil }
            let ext = st == .done && t.pendingExternal != nil && !ExternalHandled.contains("\(t.id)#\(t.messages.count - 1)")
            guard st == .asks || ext else { return nil }
            return ask(t, at: last.at)
        }.sorted { $0.since < $1.since }
    }

    private func ask(_ t: TaskThread, at: Date) -> NotchState.Ask {
        let text = t.messages.last?.text ?? ""
        if let a = t.pendingExternal, !ExternalHandled.contains("\(t.id)#\(t.messages.count - 1)") {
            return .init(thread: t.id, title: t.file ?? t.task, since: at, question: nil, action: a, actionKey: "\(t.id)#\(t.messages.count - 1)")
        }
        let parsed = ThreadQuestion.parse(ExternalAction.split(text).body)
        let q = parsed.question ?? ThreadQuestion(text: String(parsed.body.split(separator: "\n").last ?? "").trimmed, options: [])
        return .init(thread: t.id, title: t.file ?? t.task, since: at, question: q.text.isEmpty ? nil : q, action: nil, actionKey: nil)
    }

    /// Запуски, що закінчились з минулого разу, → спалах. Збір чекає, поки аппка перечитає його файл (до 5 с).
    private func trackRuns(now: Date) {
        let m = AppModel.shared
        let current = Dictionary(m.agent.runs.map { ($0.id, $0.record) }, uniquingKeysWith: { a, _ in a })
        for id in running.keys where current[id] == nil { ended[id] = ended[id] ?? now }
        var waiting = false
        for (id, since) in ended {
            guard let rec = m.agent.history.first(where: { $0.id == id }) ?? running[id].flatMap({ r in now.timeIntervalSince(since) > 5 ? r : nil }) else {
                if now.timeIntervalSince(since) > 10 { ended[id] = nil } else { waiting = true }
                continue
            }
            var findings: Int?
            if rec.kind.isZvodka, rec.status == .success {
                let fresh = m.latestZvodka.map { e in (e.run.finishedAt ?? e.run.startedAt ?? .distantPast) >= rec.startedAt.addingTimeInterval(-60) } ?? false
                if !fresh, now.timeIntervalSince(since) < 5 { waiting = true; continue }
                findings = fresh ? m.latestZvodka?.run.open.count : 0
            }
            ended[id] = nil
            guard let f = NotchLogic.flash(status: rec.status, isZvodka: rec.kind.isZvodka, newFindings: findings, endedAt: now) else { continue }
            flash = f
            if f.hasSummary, let e = m.latestZvodka {
                state.summary = e.run.open.prefix(3).map { x in
                    let p = x.project.map { ProjectCode($0) }
                    return .init(sphere: p.map(m.sphereTitle) ?? "без сфери", color: m.sphereColor(p), text: x.title)
                }
            }
            scheduleFlashEnd(f)
        }
        for (id, rec) in current { running[id] = rec }
        running = running.filter { current[$0.key] != nil || ended[$0.key] != nil }
        if waiting { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.update() } }
    }

    private func scheduleFlashEnd(_ f: NotchFlash) {
        flashWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            // Навели на підсумок — тримаємо, поки курсор там.
            if self.state.hovered || self.state.expanded, var g = self.flash {
                g.until = Date().addingTimeInterval(NotchLogic.idleCollapse); self.flash = g; self.scheduleFlashEnd(g); return
            }
            self.update()
        }
        flashWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.05, f.until.timeIntervalSinceNow + 0.05), execute: w)
    }

    /// MOD-02b: збірка (хід агента + перевірка аппки) закінчилась і модуль пройшов перевірку — спалах «готова».
    private func trackBuild(_ b: AppModel.ModuleBuildNow?, now: Date) {
        let running = b?.running == true
        defer { buildWasRunning = running }
        guard buildWasRunning, !running, let done = AppModel.shared.moduleBuildNow(), done.facts.passed, let id = done.moduleId,
              AppModel.shared.moduleState(id) == nil else { return }
        let f = NotchFlash.moduleReady(id: id, name: done.name, endedAt: now)
        flash = f
        scheduleFlashEnd(f)
    }

    private func phase(now: Date) -> NotchPhase? {
        if let d = debugPhase { return d }
        let m = AppModel.shared
        // OUT-10c: зверху — вибране кліком (`pinned`), інакше найстаріше; решта — рядками під ним.
        let all = debugPhase == nil ? askingAll() : []
        let ask = all.first { $0.key == state.pinned } ?? all.first
        if let ask, ask != state.ask { state.ask = ask }
        if debugPhase == nil {
            let others = all.filter { $0.key != ask?.key }
            if others != state.others { state.others = others }
            NotchState.askCount = all.count
        }
        newestAskKey = all.max { $0.since < $1.since }.map { "\($0.key)#\($0.since.timeIntervalSince1970)" }
        var zvodka: (done: Int, total: Int?)?
        if let z = m.agent.runs.first(where: { $0.record.kind.isZvodka }) {
            let sources = m.zvodkaSourceNames   // ті самі, що «з N джерел» на «Сьогодні»
            let done = NotchLogic.zvodkaDone(tools: z.live.filter { $0.kind == .tool }.map(\.text), sources: sources, read: Array(z.zvodkaRead.keys))
            zvodka = (sources.isEmpty ? done : min(done, sources.count), sources.isEmpty ? nil : sources.count)
            // OUT-10g: нове прочитане джерело — назва праворуч, пінг на знаку, «+N», якщо дало нове.
            for name in z.zvodkaRead.keys.sorted() where !zbirSeen.contains(name) {
                zbirSeen.insert(name)
                NotchState.zbirSource = ZvodkaRuns.title(sourceId: ZvodkaRuns.chipId(name))
                state.zbirPing += 1
                if let n = z.zvodkaRead[name], n > 0 { state.zbirPlus = n; state.zbirPlusTick += 1 }
            }
        } else if !zbirSeen.isEmpty {
            zbirSeen = []; NotchState.zbirSource = nil
        }
        let build = m.moduleBuildNow(checkPassed: false)
        trackBuild(build, now: now)
        let building = build.flatMap { b in
            b.running ? NotchBuild(name: b.name, done: ModuleBuild.done(b.facts), tools: b.facts.tools.count, since: b.since) : nil
        }
        let working = m.agent.runs.filter { !$0.record.kind.isZvodka }.map(\.record.startedAt).min()
        return NotchLogic.phase(mode: mode, asking: ask != nil, flash: flash, zvodka: zvodka, building: building, workingSince: working, now: now)
    }

    func update(force: Bool = false) {
        let now = Date()
        trackRuns(now: now)
        refreshFullscreen()
        let p = phase(now: now)
        scheduleHourMark(p, now: now)
        // Нове питання — розгорнути саме (якщо ніде немає аппки на весь екран).
        let askKey = p == .asks ? (newestAskKey ?? state.ask.map { "\($0.thread ?? "debug")#\($0.since.timeIntervalSince1970)" }) : nil
        let newAsk = askKey != nil && askKey != lastAskKey
        lastAskKey = askKey
        guard force || p != state.phase || newAsk || (p != nil) != state.shown else { layout(); return }
        if let p {
            hideWork?.cancel(); hideWork = nil
            if !state.shown {
                state.phase = p
                layout()
                for panel in panels.values where panel.wanted { panel.orderFrontRegardless() }
                DispatchQueue.main.async { withAnimation(NotchState.motion) { self.state.shown = true } }
            } else {
                withAnimation(NotchState.motion) {
                    state.phase = p
                    if !NotchLogic.canExpand(p) { state.expanded = false }
                }
                layout()
            }
            // notch.md (21.11): і під час дзвінка (камера чи мікрофон працюють) — не розгортатись самому.
            if newAsk, NotchLogic.autoExpands(p, fullscreen: !fullscreen.isEmpty || MediaInUse.inCall()) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                    withAnimation(NotchState.motion) { self.state.expanded = true }
                }
            }
        } else {
            guard state.shown else {
                if hideWork == nil { panels.values.forEach { $0.orderOut(nil) } }   // інакше ще згасає
                return
            }
            withAnimation(NotchState.motion) { state.shown = false; state.expanded = false }
            let w = DispatchWorkItem { [weak self] in
                guard let self, !self.state.shown else { return }
                self.panels.values.forEach { $0.orderOut(nil) }
                self.state.phase = nil
                self.hideWork = nil
            }
            hideWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.62, execute: w)   // згортання OUT-10f — 0,56 с
        }
    }

    /// OUT-10e: від години час — h:mm:ss, крило ширшає один раз; до того — оновити розкладку рівно на годині.
    private func scheduleHourMark(_ p: NotchPhase?, now: Date) {
        hourWork?.cancel(); hourWork = nil
        guard case .working(let since) = p else { return }
        let left = since.addingTimeInterval(3600).timeIntervalSince(now)
        guard left > 0 else { return }
        let w = DispatchWorkItem { [weak self] in self?.update() }
        hourWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + left + 0.5, execute: w)
    }

    /// Пізніше / відповідь / Esc: згорнути; спалах-підсумок — прибрати зовсім.
    func collapse(dismissFlash: Bool = false) {
        withAnimation(NotchState.motion) { state.expanded = false }
        if dismissFlash { flash = nil; if case .done = debugPhase { debugPhase = nil }; update() }
    }

    // MARK: - Розгортання, Esc, бездіяльність

    private func expandedChanged(_ on: Bool) {
        shrinkWork?.cancel()
        if on {
            layout()
            installKeyMonitors()
            scheduleIdleCollapse()
        } else {
            removeKeyMonitors()
            collapseWork?.cancel()
            let w = DispatchWorkItem { [weak self] in
                guard let self, !self.state.expanded else { return }
                self.layout()
            }
            shrinkWork = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: w)
        }
    }

    private func hoverChanged(_ on: Bool) {
        guard let p = state.phase, state.shown else { return }
        if on {
            collapseWork?.cancel()
            if NotchLogic.canExpand(p) { withAnimation(NotchState.motion) { state.expanded = true } }
        } else if state.expanded {
            withAnimation(NotchState.motion) { state.expanded = false }
        }
    }

    /// 6 с без наведення — згорнути (розгорнуте само, коли агент спитав).
    private func scheduleIdleCollapse() {
        collapseWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.state.expanded else { return }
            if self.state.hovered { self.scheduleIdleCollapse(); return }
            withAnimation(NotchState.motion) { self.state.expanded = false }
        }
        collapseWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + NotchLogic.idleCollapse, execute: w)
    }

    /// Esc згортає. Панель не стає ключовою, тож слухаємо глобально (той самий «Універсальний доступ», що й для правого ⌘).
    private func installKeyMonitors() {
        guard keyMonitors.isEmpty else { return }
        let esc: (NSEvent) -> Bool = { e in e.keyCode == 53 }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard esc(e) else { return }
            MainActor.assumeIsolated { self?.collapse() }
        }) { keyMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] e in
            guard esc(e), MainActor.assumeIsolated({ self?.state.expanded == true }) else { return e }
            MainActor.assumeIsolated { self?.collapse() }
            return nil
        }) { keyMonitors.append(l) }
    }

    private func removeKeyMonitors() {
        keyMonitors.forEach(NSEvent.removeMonitor)
        keyMonitors = []
    }

    // MARK: - Екрани

    /// Екрани, де активна аппка займає весь екран (вікно шару 0 розміром з екран).
    private var fullscreenCheckedAt = Date.distantPast
    private func refreshFullscreen(force: Bool = false) {
        // AppModel змінюється багато разів на секунду, поки агент пише, — список вікон не частіше раз на секунду.
        guard force || Date().timeIntervalSince(fullscreenCheckedAt) > 1 else { return }
        fullscreenCheckedAt = Date()
        guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != getpid(),
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            fullscreen = []; return
        }
        let pid = front.processIdentifier
        let primaryH = NSScreen.screens.first?.frame.height ?? 0
        var out: Set<CGDirectDisplayID> = []
        for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == pid && (w[kCGWindowLayer as String] as? Int) == 0 {
            guard let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            for s in NSScreen.screens {
                let f = s.frame
                let cg = CGRect(x: f.minX, y: primaryH - f.maxY, width: f.width, height: f.height)
                if abs(r.minX - cg.minX) < 1, abs(r.minY - cg.minY) < 1, abs(r.width - cg.width) < 1, abs(r.height - cg.height) < 1 {
                    out.insert(s.displayID)
                }
            }
        }
        fullscreen = out
    }

    /// Інша аппка біля вирізу (NotchNook…): перелік запущених аппок дорогий, а `layout()` іде на кожну зміну AppModel —
    /// тож рахуємо раз і скидаємо, лише коли аппку запустили чи закрили (продуктивність, 20.11).
    private var otherAppCache: Bool?

    private func otherNotchApp() -> Bool {
        if let c = otherAppCache { return c }
        let v = NotchLogic.otherNotchApp(runningNames: NSWorkspace.shared.runningApplications.compactMap(\.localizedName))
        otherAppCache = v
        return v
    }

    private func layout() {
        let otherApp = otherNotchApp()
        var seen: Set<CGDirectDisplayID> = []
        for screen in NSScreen.screens {
            let id = screen.displayID
            seen.insert(id)
            let hasNotch = screen.safeAreaInsets.top > 0 && screen.auxiliaryTopLeftArea != nil
            let surface = NotchLogic.surface(hasNotch: hasNotch, otherNotchApp: otherApp)
            var notch: CGFloat = 0
            if let l = screen.auxiliaryTopLeftArea, let r = screen.auxiliaryTopRightArea { notch = max(0, screen.frame.width - l.width - r.width) }
            let geo = NotchGeometry(surface: surface, top: hasNotch ? screen.safeAreaInsets.top : NSStatusBar.system.thickness, notch: notch)
            let panel = panels[id] ?? makePanel(geo)
            panels[id] = panel
            panel.geo.value = geo
            let visible = surface != .none && state.phase.map { NotchLogic.visible($0, fullscreen: fullscreen.contains(id)) } == true
            panel.wanted = visible
            let size = geo.panelSize(phase: state.phase, expanded: state.expanded)
            let frame = NSRect(x: screen.frame.midX - size.width / 2, y: screen.frame.maxY - size.height, width: size.width, height: size.height)
            if panel.frame != frame { panel.setFrame(frame, display: true) }
            if visible, state.phase != nil { if !panel.isVisible { panel.orderFrontRegardless() } } else if panel.isVisible { panel.orderOut(nil) }
        }
        for (id, p) in panels where !seen.contains(id) { p.orderOut(nil); panels[id] = nil }
    }

    private func makePanel(_ geo: NotchGeometry) -> NotchPanel {
        let p = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)   // над menu bar, щоб злитись з вирізом
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        p.appearance = NSAppearance(named: .darkAqua)   // біля камери завжди чорне: токени Z — у темному варіанті
        p.geo.value = geo
        p.contentView = FirstClickHostingView(rootView: NotchView(state: state, geo: p.geo))
        return p
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID { (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0 }
}

/// Геометрія одного екрана: виріз чи пігулка, висота вирізу / menu bar, ширина камери.
struct NotchGeometry: Equatable {
    var surface: NotchSurface = .pill
    var top: CGFloat = 24
    var notch: CGFloat = 0

    /// Компакт біля вирізу: «крило» з кожного боку камери, однакове, щоб виріз лишався по центру.
    func wing(_ phase: NotchPhase?) -> CGFloat {
        var text = NotchView.rightText(phase)
        // MOD-02b: ліворуч — назва модуля (або «Збираю модуль»), крило однакове з обох боків.
        if case .building(let b) = phase, NotchView.buildLeftText(b).count > text.count { text = NotchView.buildLeftText(b) }
        return max(56, 30 + CGFloat(min(text.count, 22)) * 6.6)
    }

    /// MOD-02b: під вирізом — смужка з кубиками (без «Зменшити рух» і не в пігулці).
    static let buildStrip: CGFloat = 18
    func extra(_ phase: NotchPhase?) -> CGFloat {
        if case .building = phase, surface != .pill, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return Self.buildStrip }
        return 0
    }

    static let expandedWidth: CGFloat = 440
    static let expandedHeight: CGFloat = 320
    /// Поле навколо для світіння.
    static let margin: CGFloat = 10

    func panelSize(phase: NotchPhase?, expanded: Bool) -> NSSize {
        let m = Self.margin
        if expanded { return NSSize(width: Self.expandedWidth + 2 * m, height: (surface == .pill ? top + 8 : 0) + Self.expandedHeight + m) }
        switch surface {
        case .notch, .none: return NSSize(width: notch + 2 * wing(phase) + 2 * m, height: top + extra(phase) + m)
        case .pill:
            var carts: CGFloat = 0
            if case .building = phase, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { carts = 70 }
            return NSSize(width: 60 + carts + CGFloat(NotchView.pillText(phase).count) * 7.4 + 2 * m, height: top + 8 + 34 + m)
        }
    }
}

final class GeoBox: ObservableObject { @Published var value = NotchGeometry() }

@MainActor
final class NotchState: ObservableObject {
    struct Ask: Equatable {
        let thread: String?
        let title: String
        let since: Date
        let question: ThreadQuestion?
        let action: ExternalAction?
        /// Ключ `ExternalHandled` (тред#повідомлення).
        let actionKey: String?
        var key: String { thread ?? actionKey ?? title }
    }
    /// OUT-10c: інші треди, що питають (під першим), і вибраний кліком.
    @Published var others: [Ask] = []
    var pinned: String?
    /// Скільки тредів питає — для ширини крила («питає 3»).
    static var askCount = 0
    /// OUT-10g: останнє прочитане джерело Збору («Telegram») — праворуч «Telegram 3/8»; nil — «Збір 3/8».
    static var zbirSource: String?
    /// OUT-10g: пінг на знаку, коли джерело готове, і «+N», коли воно дало нове (лічильники — тригери анімації).
    @Published var zbirPing = 0
    @Published var zbirPlus = 0
    @Published var zbirPlusTick = 0
    struct SummaryItem: Equatable {
        let sphere: String
        let color: Color
        let text: String
    }
    @Published var phase: NotchPhase?
    @Published var ask: Ask?
    @Published var summary: [SummaryItem] = []
    /// false — сховано у виріз (стан до і після анімації).
    @Published var shown = false
    @Published var expanded = false { didSet { if expanded && !oldValue { expandedAt = Date() } } }
    @Published var hovered = false
    /// Коли панель розгорнулась: кнопки приймають клік лише через `clickGuard` після цього — щоб панель, що виїхала
    /// під курсор у момент кліку, не надіслала агенту відповідь, якої людина не давала (20.11: «Підсумуй зараз» сам).
    var expandedAt = Date.distantPast
    static let clickGuard: TimeInterval = 0.6
    var acceptsClicks: Bool { Date().timeIntervalSince(expandedAt) >= Self.clickGuard }

    /// Пружина як у системних шторок; «Зменшити рух» — просте згасання.
    static var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.42, dampingFraction: 0.8)
    }
    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
}

/// Безрамкова панель не може стояти вище menu bar без цього: AppKit зсуває її під нього.
final class NotchPanel: NSPanel {
    let geo = GeoBox()
    /// Чи має бути видно на цьому екрані (повноекранна аппка, інша notch-аппка).
    var wanted = false
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override var canBecomeKey: Bool { false }
}

/// Клік по неактивній аппці має спрацювати з першого разу.
final class FirstClickHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

// MARK: - Вигляд

/// Чорне біля камери завжди чорне — тому біле з прозорістю, а не токени теми.
enum NotchInk {
    static let text = Color.white.opacity(0.93)
    static let dim = Color.white.opacity(0.78)
    static let faint = Color.white.opacity(0.6)
    static let chip = Color.white.opacity(0.1)
    static let code = Color.white.opacity(0.06)
}

// OUT-10, OUT-10a, OUT-10b, MOD-02b
struct NotchView: View {
    @ObservedObject var state: NotchState
    @ObservedObject var geo: GeoBox
    @StateObject private var pulse = PulseClock()
    @StateObject private var grow = NotchGrow()

    /// Чи має бути розгорнуто зараз — від цього `grow` веде кроки OUT-10f.
    private var wantExpanded: Bool {
        state.expanded && (state.shown || NotchState.reduceMotion) && state.phase.map(NotchLogic.canExpand) == true
    }

    static func rightText(_ p: NotchPhase?) -> String {
        switch p {
        case .asks: return NotchState.askCount > 1 ? "питає 00" : "питає"
        case .working(let since): return NotchLogic.clockTemplate(Date().timeIntervalSince(since))
        case .zvodka(let d, let t):
            // OUT-10g: «Telegram 3/8» — назва поточного джерела; «Зменшити рух» — «Збір 3/8».
            let name = NotchState.reduceMotion ? "Збір" : (NotchState.zbirSource ?? "Збір")
            return t.map { "\(name) \(d)/\($0)" } ?? "Збір"
        case .building(let b): return NotchState.reduceMotion ? "\(b.done)/\(b.total) ▬▬▬" : NotchLogic.clockTemplate(Date().timeIntervalSince(b.since))
        case .done(let f), .error(let f): return f.text
        case nil: return ""
        }
    }

    /// MOD-02b: ліве крило збірки — назва модуля; «Зменшити рух» — крапка і «Збираю модуль».
    static func buildLeftText(_ b: NotchBuild) -> String { NotchState.reduceMotion ? "● Збираю модуль" : b.name }

    static func pillText(_ p: NotchPhase?) -> String {
        switch p {
        case .working: return "агент · 0:00:00"
        case .building(let b): return NotchState.reduceMotion ? "Збираю модуль · \(b.done)/\(b.total) ▬▬▬▬" : "\(b.name) · 00:00"
        default: return rightText(p)
        }
    }

    var body: some View {
        let g = geo.value
        VStack(spacing: 0) {
            if let p = state.phase {
                content(p, g)
                    .padding(.horizontal, NotchGeometry.margin)
                    .padding(.top, g.surface == .pill ? g.top + 8 : 0)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { syncPulse(); grow.set(wantExpanded, reduce: NotchState.reduceMotion) }
        .onChange(of: state.phase) { _, _ in syncPulse() }
        .onChange(of: wantExpanded) { _, on in grow.set(on, reduce: NotchState.reduceMotion) }
    }

    private func syncPulse() {
        let live: Bool
        switch state.phase { case .asks, .working: live = true; default: live = false }
        pulse.set(running: live && !NotchState.reduceMotion)
    }

    @ViewBuilder private func content(_ p: NotchPhase, _ g: NotchGeometry) -> some View {
        let reduce = NotchState.reduceMotion
        let open = state.shown || reduce
        // OUT-10f: форма росте з вирізу — спершу ширина (stage 1), потім висота (2), потім вміст.
        let wide = grow.stage >= 1 && NotchLogic.canExpand(p)
        let expanded = grow.stage >= 2 && NotchLogic.canExpand(p)
        let pill = g.surface == .pill
        let radius: CGFloat = expanded ? 26 : pill ? 17 : 12
        let shape: AnyShape = pill
            ? AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            : AnyShape(UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius))
        let wing = g.wing(p)
        let width: CGFloat = wide ? NotchGeometry.expandedWidth : (open ? g.notch + 2 * wing : g.notch)

        Group {
            if expanded {
                expandedBody(p, g)
            } else if wide {
                // Ширина вже виросла, висота ще ні: компактний вміст згас, розгорнутий ще не зʼявився.
                Color.clear.frame(height: pill ? 34 : g.top)
            } else if pill {
                pillBody(p).fixedSize()
            } else {
                compactBody(p, g, wing: wing)
            }
        }
        .frame(width: pill && !wide ? nil : width, alignment: .top)
        .frame(height: expanded || (pill && !wide) ? nil : (pill ? 34 : g.top + (wide ? 0 : g.extra(p))), alignment: .top)
        .background(Color.black.opacity(pill && !wide ? 0.88 : 1), in: shape)
        .clipShape(shape)
        .overlay {
            if case .zvodka(let d, let t) = p, let t, t > 0, !pill, !expanded, state.shown {
                // OUT-10g (1, 2): лінія «доїжджає» пружиною 350 мс, коли джерело прочитано; на кінці — світла голова.
                let f = CGFloat(d) / CGFloat(t)
                ZbirLine(radius: radius, fraction: f, reduce: reduce)
                    .animation(reduce ? nil : .spring(response: 0.35, dampingFraction: 0.78), value: f)
                    .allowsHitTesting(false)
            } else if case .done(let fl) = p, fl.zvodka, !fl.quiet, !pill, !expanded, state.shown, !reduce {
                // OUT-10g (6): фінал — контур замкнено і світиться 1 с, праворуч «✓ N нових».
                ZbirFinale(radius: radius).allowsHitTesting(false)
            }
        }
        .overlay {
            // OUT-10f: пульс світіння контуру перед розгортанням.
            if grow.flare > 0, !reduce {
                shape.stroke(Z.accent.opacity(grow.flare), lineWidth: 1.5)
                    .shadow(color: Z.accent.opacity(0.8 * grow.flare), radius: 6)
                    .allowsHitTesting(false)
            }
        }
        .background {
            if p.isAsks, state.shown, !pill {
                NotchGlow(radius: radius, margin: NotchGeometry.margin)
                    .padding(.horizontal, -NotchGeometry.margin).padding(.bottom, -NotchGeometry.margin)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .shadow(color: .black.opacity(pill ? 0.4 : 0), radius: 15, y: 10)
        .opacity(state.shown ? 1 : 0)
        .blur(radius: state.shown || reduce ? 0 : 6)
        .onHover { v in state.hovered = v }
    }

    // OUT-10: знак ліворуч, текст праворуч, камера посередині.
    private func compactBody(_ p: NotchPhase, _ g: NotchGeometry, wing: CGFloat) -> some View {
        Button { open(p) } label: {
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    HStack { leftIcon(p, size: 18); Spacer(minLength: 0) }.padding(.leading, 12).frame(width: wing)
                    Color.clear.frame(width: g.notch)
                    HStack { Spacer(minLength: 0); rightLabel(p) }.padding(.trailing, 12).frame(width: wing)
                }
                .frame(height: g.top)
                // MOD-02b: під камерою дві помаранчеві крапки возять кубики в стовпчики.
                if case .building(let b) = p, g.extra(p) > 0 {
                    NotchBuildCarts(tools: b.tools).frame(width: 140, height: NotchGeometry.buildStrip)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(helpText(p))
    }

    // OUT-10b: пігулка під menu bar.
    private func pillBody(_ p: NotchPhase) -> some View {
        Button { open(p) } label: {
            HStack(spacing: 10) {
                leftIcon(p, size: 16)
                if case .working(let since) = p {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("агент · " + NotchLogic.clock(ctx.date.timeIntervalSince(since)))
                            .font(.z(size: 12, design: .monospaced)).foregroundStyle(NotchInk.dim)
                    }
                } else if case .building(let b) = p {
                    // MOD-02b у пігулці: кубики поруч з назвою і часом; «Зменшити рух» — «Збираю модуль · 3/5» і смужка.
                    if NotchState.reduceMotion {
                        HStack(spacing: 8) {
                            Text("Збираю модуль · \(b.done)/\(b.total)").font(.z(size: 12)).foregroundStyle(NotchInk.text).lineLimit(1)
                            buildBar(b)
                        }
                    } else {
                        NotchBuildCarts(tools: b.tools).frame(width: 70, height: 24)
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text("\(b.name) · " + NotchLogic.clock(ctx.date.timeIntervalSince(b.since)))
                                .font(.z(size: 12, design: .monospaced)).foregroundStyle(NotchInk.dim).lineLimit(1)
                        }
                    }
                } else {
                    rightLabel(p)
                }
            }
            .padding(.horizontal, 14).frame(height: 34)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(helpText(p))
    }

    @ViewBuilder private func leftIcon(_ p: NotchPhase, size: CGFloat) -> some View {
        switch p {
        case .done(let f) where f.quiet:   // OUT-10e: «Збір · нового немає» — сірий рядок, без галочки
            LebaseMark(size: size, ink: NotchInk.text, dot: Z.faint)
        case .done:
            Circle().fill(Z.green).frame(width: 18, height: 18)
                .overlay(Image(systemName: "checkmark").font(.z(size: 9, weight: .heavy)).foregroundStyle(Color.black.opacity(0.8)))
        case .error:
            Circle().fill(Z.red).frame(width: 18, height: 18)
                .overlay(Text("!").font(.z(size: 12, weight: .heavy)).foregroundStyle(Color.black.opacity(0.85)))
        case .asks, .working:
            LebaseMark(size: size, ink: NotchInk.text, dot: Z.accent.opacity(0.35 + 0.65 * pulse.value))
        case .zvodka:
            // OUT-10g (4): крапка ледь «дихає», пінг-кільце від знака, коли джерело готове.
            LebaseMark(size: size, ink: NotchInk.text, dot: Z.accent.opacity(NotchState.reduceMotion ? 1 : 0.75 + 0.25 * pulse.value))
                .overlay { if !NotchState.reduceMotion { ZbirPing(tick: state.zbirPing) } }
        case .building(let b):
            if NotchState.reduceMotion {
                HStack(spacing: 6) {
                    Circle().fill(Z.accent).frame(width: 7, height: 7)
                    if size >= 18 { Text("Збираю модуль").font(.z(size: 12)).foregroundStyle(NotchInk.text).lineLimit(1) }
                }
            } else if size >= 18 {
                Text(b.name).font(.z(size: 12)).foregroundStyle(NotchInk.text).lineLimit(1)
            }
        }
    }

    /// MOD-02b «Зменшити рух»: смужка прогресу N/5, без руху.
    private func buildBar(_ b: NotchBuild) -> some View {
        Capsule().fill(NotchInk.chip).frame(width: 40, height: 3)
            .overlay(alignment: .leading) {
                Capsule().fill(Z.accent).frame(width: 40 * CGFloat(b.done) / CGFloat(max(1, b.total)), height: 3)
            }
    }

    @ViewBuilder private func rightLabel(_ p: NotchPhase) -> some View {
        switch p {
        case .asks:
            HStack(spacing: 6) {
                Text("питає").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.accentText)
                if state.others.count > 0 { countBadge(state.others.count + 1) }   // OUT-10c
            }
        case .working(let since):
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text(NotchLogic.clock(ctx.date.timeIntervalSince(since))).font(.z(size: 12, design: .monospaced)).foregroundStyle(NotchInk.dim)
            }
        case .building(let b):
            if NotchState.reduceMotion {
                HStack(spacing: 6) {
                    Text("\(b.done)/\(b.total)").font(.z(size: 12, design: .monospaced)).foregroundStyle(NotchInk.dim)
                    buildBar(b)
                }
            } else {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(NotchLogic.clock(ctx.date.timeIntervalSince(b.since))).font(.z(size: 12, design: .monospaced)).foregroundStyle(NotchInk.dim)
                }
            }
        case .zvodka where !NotchState.reduceMotion:
            // OUT-10g (3, 5): назва джерела і N/M прокручуються вгору; «+N» знахідок спливає й гасне.
            HStack(spacing: 6) {
                ZbirPlus(n: state.zbirPlus, tick: state.zbirPlusTick)
                Text(Self.rightText(p)).font(.z(size: 12)).foregroundStyle(NotchInk.dim).lineLimit(1)
                    .id(Self.rightText(p))
                    .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .move(edge: .top).combined(with: .opacity)))
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.8), value: Self.rightText(p))
            .clipped()
        default:
            Text(Self.rightText(p)).font(.z(size: 12)).foregroundStyle(NotchInk.dim).lineLimit(1)
        }
    }

    // OUT-10a
    @ViewBuilder private func expandedBody(_ p: NotchPhase, _ g: NotchGeometry) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                LebaseMark(size: 18, ink: NotchInk.text, dot: p.isAsks ? Z.accent.opacity(0.35 + 0.65 * pulse.value) : Z.green)
                Spacer()
                if p.isAsks, !state.others.isEmpty {
                    // OUT-10c: «Питають 3 треди» і номери — клік робить тред першим.
                    let all = [state.ask].compactMap { $0 } + state.others
                    Text("Питають \(all.count) \(Plural.uk(all.count, "тред", "треди", "тредів"))").font(.z(size: 12)).foregroundStyle(NotchInk.dim)
                    HStack(spacing: 4) {
                        ForEach(Array(all.sorted { $0.since < $1.since }.prefix(3).enumerated()), id: \.offset) { i, a in
                            Button { pick(a) } label: {
                                Text("\(i + 1)").font(.z(size: 11, design: .monospaced))
                                    .foregroundStyle(a.key == state.ask?.key ? Z.onAccent : NotchInk.text)
                                    .padding(.horizontal, 7).frame(height: 20)
                                    .background(a.key == state.ask?.key ? Z.accent : NotchInk.chip, in: RoundedRectangle(cornerRadius: 6))
                            }.buttonStyle(.plain).help(a.title)
                        }
                    }
                } else if p.isAsks {
                    Text("питає").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.accentText)
                } else {
                    Text(Self.rightText(p)).font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.green)
                }
            }
            .frame(height: g.surface == .pill ? 18 : max(18, g.top - 8))
            .modifier(NotchRise(on: grow.content, index: 0))
            Group {
                if p.isAsks, let a = state.ask {
                    VStack(alignment: .leading, spacing: 8) {
                        askBody(a)
                        ForEach(state.others.prefix(2), id: \.key) { o in otherAskRow(o) }
                        zbirAskRow()
                    }
                }
                else if let id = p.flash?.module { moduleReadyBody(id) }
                else { summaryBody() }
            }
                .modifier(NotchRise(on: grow.content, index: 1))
        }
        .padding(EdgeInsets(top: 8, leading: 18, bottom: 16, trailing: 18))
        .frame(width: NotchGeometry.expandedWidth, alignment: .leading)
        .transition(.opacity)
    }

    private func askBody(_ a: NotchState.Ask) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text("\(a.title) · \(NotchLogic.clock(ctx.date.timeIntervalSince(a.since)))")
                    .font(.z(size: 12)).foregroundStyle(NotchInk.faint).lineLimit(1)
            }
            if let x = a.action {
                Text("Агент хоче \(x.verb ?? "надіслати") в \(x.service)\(x.target.map { " · \($0)" } ?? "")")
                    .font(.z(size: 15)).foregroundStyle(NotchInk.text).fixedSize(horizontal: false, vertical: true)
                Text(x.text).font(.z(size: 11, design: .monospaced)).foregroundStyle(NotchInk.faint).lineLimit(4)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(NotchInk.code, in: RoundedRectangle(cornerRadius: 8))
                HStack(spacing: 8) {
                    chip("Ні") { if let k = a.actionKey { ExternalHandled.insert(k) }; NotchIndicator.shared.collapse() }
                    chip("Відкрити") { openThread(a) }
                    Spacer(minLength: 0)
                    chip("Так, \(x.verb ?? "надіслати")", primary: true) {
                        // Незворотне — Touch ID (21.11); «Не надсилати» в системному вікні — картка лишається.
                        ExternalTouchID.confirm(x) {
                            if let k = a.actionKey { ExternalHandled.insert(k) }
                            AppModel.shared.agent.approve(x)   // один дозвіл саме на цю дію
                            send(x.confirmPrompt, a)
                        }
                    }
                }
            } else if let q = a.question {
                Text(q.text).font(.z(size: 15)).foregroundStyle(NotchInk.text).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    ForEach(Array(q.options.dropFirst().prefix(2).enumerated()), id: \.offset) { i, o in chip(o) { send(o, a) }.help("⌥\(i + 2)") }
                    chip(q.options.isEmpty ? "Відповісти…" : "Відкрити") { openThread(a) }
                    Spacer(minLength: 0)
                    if let first = q.options.first { chip(first, primary: true) { send(first, a) }.help("⌥1") }
                }
                .modifier(NotchRise(on: grow.content, index: 2))   // OUT-10f: кнопки — третім рядком, на 60 мс пізніше
                // OUT-10c (21.11): ⌥1…⌥3 — варіанти по порядку (⌥1 — перший, акцентом), лише поки це питання на екрані.
                .onAppear {
                    let opts = Array(q.options.prefix(3))
                    HotKeys.shared.onOptionKey = { n in if n <= opts.count { send(opts[n - 1], a) } }
                    HotKeys.shared.setOptionKeys(opts.count)
                }
                .onDisappear { HotKeys.shared.setOptionKeys(0); HotKeys.shared.onOptionKey = nil }
            }
        }
    }

    /// MOD-02b: «Англійська готова» при наведенні — «Спершу подивитись» / «Увімкнути».
    private func moduleReadyBody(_ id: String) -> some View {
        let m = AppModel.shared.newModules.first { $0.id == id }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Модуль «\(m?.name ?? id)» зібрано, перевірку пройдено.").font(.z(size: 15)).foregroundStyle(NotchInk.text)
                .fixedSize(horizontal: false, vertical: true)
            if let d = m?.description, !d.isEmpty {
                Text(d).font(.z(size: 12)).foregroundStyle(NotchInk.faint).lineLimit(2)
            }
            HStack(spacing: 8) {
                chip("Пізніше") { NotchIndicator.shared.collapse(dismissFlash: true) }
                Spacer(minLength: 0)
                if m?.panel != nil {
                    chip("Спершу подивитись") {
                        NotchIndicator.shared.collapse(dismissFlash: true)
                        NSApp.activate(ignoringOtherApps: true)
                        AppModel.shared.openModule(id)
                    }
                }
                chip("Увімкнути", primary: true) {
                    NotchIndicator.shared.collapse(dismissFlash: true)
                    NSApp.activate(ignoringOtherApps: true)
                    if let m { AppModel.shared.enableNewModule(m) } else { AppModel.shared.createModule() }
                }
            }
            .padding(.top, 4)
        }
    }

    private func summaryBody() -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(state.summary.prefix(3).enumerated()), id: \.offset) { _, s in
                HStack(spacing: 8) {
                    Text(s.sphere).font(.z(size: 10)).foregroundStyle(s.color)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(s.color.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                    Text(s.text).font(.z(size: 13)).foregroundStyle(NotchInk.text).lineLimit(1)
                }
            }
            HStack(spacing: 8) {
                chip("Пізніше") { NotchIndicator.shared.collapse(dismissFlash: true) }
                Spacer(minLength: 0)
                chip("Переглянути", primary: true) {
                    NotchIndicator.shared.collapse(dismissFlash: true)
                    NSApp.activate(ignoringOtherApps: true)
                    AppModel.shared.tab = .today
                    MainWindowController.shared.show()
                }
            }
            .padding(.top, 4)
        }
    }

    /// OUT-10c: питання Збору — знахідки без сфери в останньому зборі: «Збір · 9 хв / 2 знахідки без сфери — куди?»;
    /// клік — сторінка Збору.
    @ViewBuilder private func zbirAskRow() -> some View {
        let m = AppModel.shared
        // Панель фіксованої висоти — рядок Збору лише коли під першим питанням ще є місце (до двох рядків разом).
        if state.others.count < 2, let e = m.latestZvodka {
            let n = m.openFindings(e).filter { ($0.project ?? "").isEmpty && $0.kind != .question }.count
            if n > 0 {
                Button {
                    guard NotchIndicator.shared.state.acceptsClicks else { return }
                    m.showZvodka(); MainWindowController.shared.show()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        TimelineView(.periodic(from: .now, by: 30)) { ctx in
                            Text("Збір · \(NotchLogic.clock(ctx.date.timeIntervalSince(e.run.finishedAt ?? e.run.startedAt ?? ctx.date)))")
                                .font(.z(size: 11)).foregroundStyle(Z.accentText).lineLimit(1)
                        }
                        Text("\(n) \(Plural.uk(n, "знахідка", "знахідки", "знахідок")) без сфери — куди?").font(.z(size: 13)).foregroundStyle(NotchInk.text).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// OUT-10c: інший тред, що питає, — рядком; клік робить його першим.
    private func otherAskRow(_ a: NotchState.Ask) -> some View {
        Button { pick(a) } label: {
            VStack(alignment: .leading, spacing: 2) {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    Text("\(a.title) · \(NotchLogic.clock(ctx.date.timeIntervalSince(a.since)))").font(.z(size: 11)).foregroundStyle(Z.accentText).lineLimit(1)
                }
                Text(a.action.map { "Агент хоче \($0.verb ?? "надіслати") в \($0.service)" } ?? a.question?.text ?? "")
                    .font(.z(size: 13)).foregroundStyle(NotchInk.text).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func pick(_ a: NotchState.Ask) {
        guard NotchIndicator.shared.state.acceptsClicks else { return }
        state.pinned = a.key
        NotchIndicator.shared.update(force: true)
    }

    private func countBadge(_ n: Int) -> some View {
        Text("\(n)").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.onAccent)
            .padding(.horizontal, 6).frame(height: 16).background(Z.accent, in: Capsule())
    }

    private func chip(_ title: String, primary: Bool = false, action: @escaping () -> Void) -> some View {
        Button { if NotchIndicator.shared.state.acceptsClicks { action() } } label: {
            Text(title).font(.z(size: 12, weight: .semibold)).lineLimit(1)
                .foregroundStyle(primary ? Z.onAccent : NotchInk.text)
                .padding(.horizontal, 14).frame(height: 28)
                .background(primary ? Z.accent : NotchInk.chip, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func helpText(_ p: NotchPhase) -> String {
        switch p {
        case .asks: return "Відкрити тред"
        case .done(let f) where f.zvodka: return "Відкрити «Сьогодні»"
        case .building: return "Відкрити розмову «Новий модуль»"
        case .done(let f) where f.module != nil: return "Новий модуль готовий — наведи, щоб увімкнути"
        default: return "Відкрити Lebase"
        }
    }

    private func send(_ text: String, _ a: NotchState.Ask) {
        NotchIndicator.shared.collapse()
        if let id = a.thread { AppModel.shared.sendToThread(id: id, text: text, from: .notch) }
    }

    private func openThread(_ a: NotchState.Ask) {
        NotchIndicator.shared.collapse()
        NSApp.activate(ignoringOtherApps: true)
        if let id = a.thread { AppModel.shared.openThread(id: id) } else { MainWindowController.shared.show() }
    }

    /// Клік по компакту: тред, якщо питає; результат Збору — «Сьогодні»; помилка й робота — «Агент».
    private func open(_ p: NotchPhase) {
        NSApp.activate(ignoringOtherApps: true)
        let m = AppModel.shared
        switch p {
        case .asks:
            if let id = state.ask?.thread { m.openThread(id: id); return }
        case .zvodka(_, nil) where m.zvodkaSourcesEmpty == true:
            // SET-04e: Збір без джерел — клік веде туди, де «Звідки» і «Додати джерело».
            SettingsOpener.open(section: .zvodka); return
        case .done(let f) where f.zvodka:
            m.tab = .today
        case .building:
            m.createModule(); return
        case .done(let f) where f.module != nil:
            m.createModule(); return
        case .done(let f) where f.reminder != nil:
            m.openModule(f.reminder!); return
        case .error, .working, .zvodka:
            m.tab = .agent
        default: break
        }
        MainWindowController.shared.show()
    }
}

/// Контур вирізу без верхнього краю: ліво → низ із заокругленнями → право (прогрес Збору).
struct NotchContour: Shape {
    var radius: CGFloat
    func path(in b: CGRect) -> Path {
        let r = min(radius, b.width / 2, b.height)
        var p = Path()
        p.move(to: CGPoint(x: b.minX, y: b.minY))
        p.addLine(to: CGPoint(x: b.minX, y: b.maxY - r))
        p.addArc(tangent1End: CGPoint(x: b.minX, y: b.maxY), tangent2End: CGPoint(x: b.minX + r, y: b.maxY), radius: r)
        p.addLine(to: CGPoint(x: b.maxX - r, y: b.maxY))
        p.addArc(tangent1End: CGPoint(x: b.maxX, y: b.maxY), tangent2End: CGPoint(x: b.maxX, y: b.maxY - r), radius: r)
        p.addLine(to: CGPoint(x: b.maxX, y: b.minY))
        return p
    }
}

/// Світіння, що біжить навколо вирізу, поки агент питає (OUT-10d). Core Animation (обертання конічного градієнта в render server),
/// а не SwiftUI-анімація: та перемальовує view кожен кадр і тримає ~12% CPU.
struct NotchGlow: NSViewRepresentable {
    let radius: CGFloat
    let margin: CGFloat

    func makeNSView(context: Context) -> GlowView { GlowView() }
    func updateNSView(_ v: GlowView, context: Context) {
        v.radius = radius; v.margin = margin
        v.reduce = NotchState.reduceMotion
        v.needsLayout = true
    }

    final class GlowView: NSView {
        var radius: CGFloat = 14
        var margin: CGFloat = 10
        var reduce = false
        private let gradient = CAGradientLayer()
        private let mask = CAShapeLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            let accent = NSColor(srgbRed: 1, green: 0.478, blue: 0.27, alpha: 1)   // Z.accent #FF7A45
            gradient.type = .conic
            gradient.startPoint = CGPoint(x: 0.5, y: 0.5)
            gradient.endPoint = CGPoint(x: 0.5, y: 0)
            gradient.colors = [accent.withAlphaComponent(0).cgColor, accent.cgColor, NSColor(srgbRed: 1, green: 0.75, blue: 0.55, alpha: 1).cgColor,
                               accent.withAlphaComponent(0).cgColor, accent.withAlphaComponent(0).cgColor]
            gradient.locations = [0, 0.18, 0.28, 0.45, 1]
            mask.fillColor = nil
            mask.strokeColor = NSColor.black.cgColor
            mask.lineWidth = 1.5
            mask.shadowColor = NSColor.black.cgColor
            mask.shadowOpacity = 1
            mask.shadowRadius = 4
            mask.shadowOffset = .zero
            layer?.addSublayer(gradient)
            layer?.mask = mask
        }
        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let b = bounds
            let side = hypot(b.width, b.height)
            gradient.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            gradient.position = CGPoint(x: b.midX, y: b.midY)
            mask.frame = b
            // Контур без верхнього краю (він — край екрана): ліво → низ із заокругленнями → право.
            let r = min(radius, (b.width - 2 * margin) / 2)
            let left = margin, right = b.width - margin, bottom = margin, top = b.height + 2
            let p = CGMutablePath()
            p.move(to: CGPoint(x: left, y: top))
            p.addLine(to: CGPoint(x: left, y: bottom + r))
            p.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left + r, y: bottom), radius: r)
            p.addLine(to: CGPoint(x: right - r, y: bottom))
            p.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: bottom + r), radius: r)
            p.addLine(to: CGPoint(x: right, y: top))
            mask.path = p
            CATransaction.commit()
            if reduce {
                gradient.removeAnimation(forKey: "spin")
                gradient.type = .axial
            } else if gradient.animation(forKey: "spin") == nil {
                let a = CABasicAnimation(keyPath: "transform.rotation.z")
                a.fromValue = 0; a.toValue = -2 * Double.pi
                a.duration = 2.4
                a.repeatCount = .infinity
                a.isRemovedOnCompletion = false
                gradient.add(a, forKey: "spin")
            }
        }
    }
}

/// OUT-10f: розгортання по кроках. Ширина — пружина з невеликим перельотом; через 0,25 с висота — пружина без відскоку;
/// вміст — коли висота пройшла ~70 % (рядки з кроком 60 мс, `NotchRise`). Згортання — вміст (120 мс), висота, ширина, `.easeIn(0.22)`.
/// «Зменшити рух» — без зміни розміру на очах: розмір одразу, вміст — зміною прозорості 150 мс.
final class NotchGrow: ObservableObject {
    @Published var stage = 0      // 0 — компакт, 1 — на всю ширину, 2 — на всю висоту
    @Published var content = false
    /// OUT-10f: два пульси світіння контуру перед відкриттям (щоб око знайшло виріз), 0…1.
    @Published var flare: Double = 0
    private var work: [DispatchWorkItem] = []

    private func after(_ t: Double, _ f: @escaping () -> Void) {
        let w = DispatchWorkItem(block: f)
        work.append(w)
        DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: w)
    }

    private func instantly(_ f: () -> Void) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t, f)
    }

    func set(_ on: Bool, reduce: Bool) {
        work.forEach { $0.cancel() }
        work = []
        if reduce {
            if on {
                instantly { stage = 2 }
                withAnimation(.easeInOut(duration: 0.15)) { content = true }
            } else {
                withAnimation(.easeInOut(duration: 0.15)) { content = false }
                after(0.15) { [weak self] in self?.instantly { self?.stage = 0 } }
            }
            return
        }
        if on {
            guard !(stage == 2 && content) else { return }
            // OUT-10f: з компакта — спершу 2 пульси світіння (2 × 0,24 с), далі ширина → висота → вміст.
            let d = stage == 0 ? 0.48 : 0
            if d > 0 {
                for (i, v) in [1.0, 0.0, 1.0, 0.0].enumerated() {
                    after(Double(i) * 0.12) { [weak self] in withAnimation(.easeInOut(duration: 0.12)) { self?.flare = v } }
                }
            }
            after(d) { [weak self] in withAnimation(.spring(response: 0.42, dampingFraction: 0.78)) { self?.stage = max(self?.stage ?? 0, 1) } }
            after(d + 0.25) { [weak self] in withAnimation(.spring(response: 0.42, dampingFraction: 1)) { self?.stage = 2 } }
            after(d + 0.55) { [weak self] in self?.content = true }
        } else {
            flare = 0
            guard stage > 0 || content else { return }
            content = false
            after(0.12) { [weak self] in withAnimation(.easeIn(duration: 0.22)) { self?.stage = min(self?.stage ?? 0, 1) } }
            after(0.34) { [weak self] in withAnimation(.easeIn(duration: 0.22)) { self?.stage = 0 } }
        }
    }
}

/// Рядок розгорнутого вмісту: прозорість + зсув 6 px, крок 60 мс; зникає разом за 120 мс.
struct NotchRise: ViewModifier {
    let on: Bool
    let index: Int
    func body(content: Content) -> some View {
        let reduce = NotchState.reduceMotion
        content
            .opacity(on ? 1 : 0)
            .offset(y: on || reduce ? 0 : 6)
            .animation(on ? .easeOut(duration: reduce ? 0.15 : 0.2).delay(reduce ? 0 : Double(index) * 0.06) : .easeIn(duration: 0.12), value: on)
    }
}

/// MOD-02b «везуть кубики»: дві помаранчеві крапки (з нашого знака) по черзі привозять кольоровий кубик до стовпчиків
/// і скидають його; цикл 4 с. Стовпчики (5 кольорів) ростуть з кожною дією агента (`ModuleBuild.barHeights`).
/// «Зменшити рух» сюди не потрапляє — там «Збираю модуль · 3/5» без руху (`NotchGeometry.extra`).
// MOD-02b
struct NotchBuildCarts: View {
    let tools: Int
    private static let colors: [Color] = [Z.blue, Z.accentText, Z.green, Z.purple, Z.yellow]   // MOD-02b: пʼятий — фіолетовий, як на макеті
    private static let cycle: Double = 4

    var body: some View {
        let heights = ModuleBuild.barHeights(tools: tools)
        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
            let now = ctx.date.timeIntervalSinceReferenceDate
            let t = now.truncatingRemainder(dividingBy: Self.cycle) / Self.cycle
            let hop = CGFloat(abs(sin(now * .pi / 0.35))) * 2
            Canvas { g, size in
                let base = size.height - 1
                let mid = size.width / 2
                let barW: CGFloat = 6, gap: CGFloat = 2
                let total = CGFloat(heights.count) * barW + CGFloat(heights.count - 1) * gap
                let scale = min(1, (size.height - 2) / 21)
                for (i, h) in heights.enumerated() {
                    let x = mid - total / 2 + CGFloat(i) * (barW + gap)
                    let hh = CGFloat(h) * scale
                    g.fill(Path(roundedRect: CGRect(x: x, y: base - hh, width: barW, height: hh), cornerRadius: 1.5),
                           with: .color(Self.colors[i % Self.colors.count]))
                }
                                // `cube`: nil — їде порожня (чекає своєї черги), 0 — везе, 0…1 — скидає в стовпчик.
                func cart(side: CGFloat, progress p: Double, cube: Double?, color: Color, hop: CGFloat) {
                    let edge = mid + side * (total / 2 + 6)
                    let x = edge + side * 40 * CGFloat(1 - p)
                    let y = base - 4 - hop
                    g.fill(Path(ellipseIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)), with: .color(Z.accent))
                    guard let cube else { return }
                    let d = CGFloat(cube)
                    var layer = g
                    layer.opacity = Double(1 - d)
                    layer.fill(Path(roundedRect: CGRect(x: x - 3 - side * 9 * d, y: y - 11 - 3 * d, width: 7, height: 6), cornerRadius: 1.5),
                               with: .color(color))
                }
                let c1 = Self.colors[(tools / 2) % Self.colors.count]
                let c2 = Self.colors[(tools / 2 + 2) % Self.colors.count]
                // Перша: 0–40 % їде, 40–50 % скидає, далі чекає ліворуч порожня. Друга: чекає праворуч до 50 %, їде до 90 %, скидає.
                cart(side: -1, progress: t < 0.4 ? t / 0.4 : (t < 0.5 ? 1 : 0), cube: t < 0.4 ? 0 : (t < 0.5 ? (t - 0.4) / 0.1 : nil),
                     color: c1, hop: t < 0.4 ? hop : 0)
                cart(side: 1, progress: t < 0.5 ? 0 : (t < 0.9 ? (t - 0.5) / 0.4 : 1), cube: t < 0.5 ? nil : (t < 0.9 ? 0 : (t - 0.9) / 0.1),
                     color: c2, hop: t >= 0.5 && t < 0.9 ? hop : 0)
            }
        }
        .accessibilityLabel("Збираю модуль")
    }
}


// MARK: OUT-10g — Збір біля камери

/// Лінія по контуру до частки `fraction` і світла голова на її кінці (анімується разом з часткою).
struct ZbirLine: View, Animatable {
    let radius: CGFloat
    var fraction: CGFloat
    let reduce: Bool
    var animatableData: CGFloat { get { fraction } set { fraction = newValue } }

    var body: some View {
        GeometryReader { g in
            let path = NotchContour(radius: radius).path(in: CGRect(origin: .zero, size: g.size))
            let part = path.trimmedPath(from: 0, to: max(0.001, fraction))
            ZStack(alignment: .topLeading) {
                part.stroke(Z.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                if !reduce, let p = part.currentPoint {
                    Circle().fill(Color.white).frame(width: 5, height: 5)
                        .shadow(color: Z.accent, radius: 4).shadow(color: Z.accent.opacity(0.6), radius: 8)
                        .position(p)
                }
            }
        }
    }
}

/// Пінг-кільце від крапки знака, коли `tick` змінився (0,6 с).
struct ZbirPing: View {
    let tick: Int
    @StateObject private var a = ZbirAnim()
    var body: some View {
        Circle().strokeBorder(Z.accent, lineWidth: 1.5)
            .scaleEffect(a.on ? 2.2 : 0.6).opacity(a.on ? 0 : (a.started ? 0.8 : 0))
            .frame(width: 10, height: 10)
            .offset(x: 6, y: 5)
            .onChange(of: tick) { _, _ in a.fire(duration: 0.6) }
            .allowsHitTesting(false)
    }
}

/// «+N» знахідок джерела — спливає і гасне (0,8 с).
struct ZbirPlus: View {
    let n: Int
    let tick: Int
    @StateObject private var a = ZbirAnim()
    var body: some View {
        Text("+\(n)").font(.z(size: 11, weight: .semibold, design: .monospaced)).foregroundStyle(Z.green)
            .offset(y: a.on ? -6 : 2).opacity(a.on ? 0 : (a.started ? 1 : 0))
            .onChange(of: tick) { _, _ in a.fire(duration: 0.8) }
            .fixedSize()
    }
}

/// Фінал Збору: повний контур світиться і за 1 с гасне.
struct ZbirFinale: View {
    let radius: CGFloat
    @StateObject private var a = ZbirAnim()
    var body: some View {
        NotchContour(radius: radius).stroke(Z.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .shadow(color: Z.accent.opacity(0.8), radius: 6)
            .opacity(a.on ? 0 : 1)
            .onAppear { a.fire(duration: 1.0) }
    }
}

@MainActor
final class ZbirAnim: ObservableObject {
    @Published var on = false
    @Published var started = false
    func fire(duration: Double) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { on = false; started = true }
        DispatchQueue.main.async { withAnimation(.easeOut(duration: duration)) { self.on = true } }
    }
}
