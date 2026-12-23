import SwiftUI
import ZvodCore

/// Меню menu bar за дизайном v2: картка стану агента і синхронізації, поле агента, дії, «Агент питає»,
/// найближче сьогодні, хвости з дедлайном. `MenuBarExtra(.window)` — тож рядки малюємо самі й закриваємо панель після дії.
struct MenuBarMenu: View {
    @EnvironmentObject var model: AppModel
    /// Власне вікно панелі — щоб сховати саме його після дії.
    @StateObject private var host = WindowHolder()
    /// Дозвіл «Універсальний доступ» — перечитується щоразу, як меню відкривається.
    @StateObject private var ax: Flag = { let f = Flag(); f.on = Permissions.accessibilityGranted; return f }()
    @ObservedObject private var usage = ClaudeUsageState.shared
    @ObservedObject private var accounts = ClaudeAccountState.shared
    @ObservedObject private var badges = ModuleBadgeState.shared
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // MAIN-11c: критичне оновлення — першим рядком, акцентом, замість звичайного «Оновити до …».
            if let c = updater.critical {
                Button { let w = menuWindow(); w?.orderOut(nil); updater.installCritical() } label: {
                    (Text("! ").foregroundColor(Z.red).bold() + Text("Потрібне оновлення \(c.version)").foregroundColor(Z.accentText).bold()
                     + Text(" — оновити…").foregroundColor(Z.muted))
                        .font(.z(size: 13))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MenuRowStyle())
                sep
            }
            // MAIN-04b: немає Claude Code — перший рядок меню, червона крапка, «Вказати шлях… · Встановити».
            if !model.agent.isAvailable {
                noClaudeRow
                sep
            }
            // ST-11: поки немає «Універсального доступу» — пункт угорі меню (правий ⌘ не працює, діє ⌥⇧L).
            if !ax.on {
                Button { let w = menuWindow(); Permissions.openAccessibilitySettings(); w?.orderOut(nil) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("! Правий ⌘ не працює").font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.yellow)
                        Text("дозволь «Універсальний доступ» →").font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(MenuRowStyle())
                .accessibilityLabel("Правий ⌘ не працює. Дозволити «Універсальний доступ»")
                sep
            }
            statusCard
                .onAppear { Tour.did("menubar"); opened() }
            localModelRow
            limitBlock
            // Пауза — впритул під карткою стану, з тими ж краями (раніше 8 pt зайвого відступу з боків).
            // Ліміт підписки — уже в рядку стану («На паузі до 15:00 — ліміт 5 год», OUT-02b), окремого банера немає.
            if !model.agent.isUsagePause {
                PauseBanner(agent: model.agent, compact: true).padding(.horizontal, 2).padding(.top, 4)
            }
            AgentComposer(state: model.menuComposer, placeholder: model.agent.isAvailable ? "Дати агенту…" : "Агент недоступний — напиши, і задача стане в чергу", showProject: false, showChips: false) { text, _ in
                let w = menuWindow()
                model.addAITask(text, project: model.onlyFocus ? model.focusProject : model.menuComposer.project, from: .menuBar)
                w?.orderOut(nil)
            }
            .padding(EdgeInsets(top: 8, leading: 6, bottom: 4, trailing: 6))
            sep
            // OUT-02a / MAIN-04b: «Додати… ⌥Space» — Quick-панель.
            row("Додати…", hint: HotKeys.shared.combo(1).label.replacingOccurrences(of: " ", with: "")) { QuickPanelController.shared.show() }
            if !model.agent.isRunning {
                row("Зібрати зараз") { model.runZvodka() }.disabled(!model.agent.isAvailable)
            }
            if model.agent.pending != nil {
                row("Зміни агента чекають збереження…", accent: true) { open(.agent) }
            }
            // Синк бази не налаштувався на збірці — чекає тут, поки не підключиш (onboarding-base.md).
            if model.baseSyncIssue != nil {
                row("Синк бази не налаштовано — підключити…", accent: true) { SettingsOpener.open(section: .base) }
            }
            // ONB-13: налаштування відкладено «Пізніше» — рядок, поки не завершиш.
            if let d = OnboardingController.pending {
                row("Продовжити налаштування · крок \(d.position + 1) з 8", accent: true) { OnboardingController.shared.show() }
            }
            row("Відкрити Lebase", hint: MenuBarItems.openWindowHint(accessibility: ax.on, trigger: WindowKey.trigger)) { UsageTracker.shared.hint(.menuBar); MainWindowController.shared.show() }
            row("\(model.onlyFocus ? "✓ " : "")Тільки \(model.sphereTitle(model.focusProject))", hint: "⌘⇧S", keepOpen: true) { model.onlyFocus.toggle() }

            let asking = Array(model.askingThreads.prefix(4))
            if !asking.isEmpty {
                sep
                header("Агент питає", accent: true)
                ForEach(asking, id: \.id) { t in
                    item(title: t.task, detail: t.pendingQuestion?.text) { model.openThread(id: t.id) }
                }
            }
            // «Меню: коротке» — без розкладу й дедлайнів.
            let full = !(UserDefaults.standard.bool(forKey: "menuShort"))
            // OUT-02a: до 3 подій до кінця дня з calendar.json; немає — блоку немає.
            let events = full ? Array(model.upcomingEvents().prefix(MenuBarItems.upcomingLimit)) : []
            if !events.isEmpty {
                sep
                header(model.projectFilterLabel.map { "Далі сьогодні · \($0)" } ?? "Далі сьогодні")
                ForEach(Array(events.enumerated()), id: \.offset) { _, e in
                    item(title: e.title, detail: MenuBarItems.startsIn(e.time, now: Date()), lead: e.time ?? "—", inline: true) { UsageTracker.shared.hint(.menuBar); MainWindowController.shared.show() }
                }
            }
            // OUT-02c: до 3 рядків, однакові задачі — одним, «ще N — у Хвостах»; прострочене — червона дата, сьогодні/завтра — жовта.
            let deadlines = full ? MenuBarDeadlines.make(model.deadlineTasks,
                                                                     limit: MenuBarDeadlines.limitFor(visibleHeight: (NSScreen.main ?? NSScreen.screens.first).map { Double($0.visibleFrame.height) })) : MenuBarDeadlines.Result(rows: [], more: 0)
            if !deadlines.rows.isEmpty {
                sep
                header(model.projectFilterLabel.map { "З дедлайном · \($0)" } ?? "З дедлайном")
                ForEach(deadlines.rows, id: \.task.id) { d in deadlineRow(d) }
                if let more = deadlines.moreLabel {
                    LinkButton(title: more) { let w = menuWindow(); open(.tails); w?.orderOut(nil) }
                        .font(.z(size: 12)).padding(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                }
            }
            // OUT-02c / MOD-12 зона 7: «МОДУЛІ» — до 3 модулів з рядком у menu bar; немає — блоку немає.
            let moduleRows = model.menuBarModuleRows(badges.badges)
            if !moduleRows.isEmpty {
                sep
                header("Модулі")
                ForEach(moduleRows) { r in moduleRow(r) }
            }
            sep
            if model.pendingCommitLabel != nil { row("Синхронізувати зараз") { model.flushCommit() } }
            row("Історія змін…") { HistoryController.show() }
            // OUT-02a: Налаштування → Загальне → «Стан аппки» (ST-41).
            row("Перевірка й онбординг…") { SettingsOpener.open(section: .general) }
            // SET-10a: «Оновити до 0.5…» — пункт меню, без окремої крапки.
            if updater.critical == nil, let t = UpdateLabels.menuItem(updater.phase) { row(t, accent: true) { SettingsOpener.open(section: .updates) } }   // OUT-02d: акцентом — «зроби щось»
            row("Надіслати відгук…", hint: "⌘⇧/") { FeedbackWindow.show() }
            row("Налаштування…", hint: "⌘,") { SettingsOpener.open() }
            row("Вийти", hint: "⌘Q") { NSApp.terminate(nil) }
        }
        .padding(6)
        .frame(width: 340)
        // Висота — рівно за вмістом (перенесені рядки банера паузи не стискаються), вміст притиснутий догори,
        // фон — на все вікно: якщо панель виявиться вищою за вміст, порожнеча буде знизу, а не смугою під menu bar.
        .fixedSize(horizontal: false, vertical: true)
        // MenuBarExtra(.window) не стискає панель, коли вміст коротшає (зник рядок черги, банер паузи) — порожнеча знизу.
        // Підганяємо вікно під виміряну висоту, верхній край лишається під menu bar.
        .background(GeometryReader { g in
            Color.clear
                .onAppear { fitWindow(g.size.height) }
                .onChange(of: g.size.height) { _, h in fitWindow(h) }
        })
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Z.popover)
        .background(WindowReader(holder: host))
        .foregroundStyle(Z.text)
        .tint(Z.accent)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { n in
            if let w = n.object as? NSWindow, w === host.window { opened() }
        }
    }

    private func fitWindow(_ height: CGFloat) {
        DispatchQueue.main.async {
            guard let w = host.window ?? menuWindow(), height > 40 else { return }
            let chrome = w.frame.height - w.contentLayoutRect.height
            let target = (height + chrome).rounded()
            guard abs(w.frame.height - target) > 1 else { return }
            var f = w.frame
            f.origin.y += f.height - target
            f.size.height = target
            w.setFrame(f, display: true)
        }
    }

    /// Меню відкрилось: перечитати дозвіл; ⌥-клік по іконці (BR-04) — замість меню одразу Quick-панель.
    /// Відкрили правим ⌘ + ⌥ — ⌥ ще затиснутий, але це меню, не ⌥-клік.
    private func opened() {
        ax.on = Permissions.accessibilityGranted
        badges.refresh(model)
        let a = model.agent
        usage.refresh(lebase: a.lebase, apiKey: a.useApiKey && Secrets.exists(source: "anthropic"))
        // Акаунт і підписка профілів — для заголовків блоку ліміту (кеш на хвилину, у фоні).
        accounts.refresh(claude: a.claudePath, dirs: a.configDirs.values.map { ($0 as NSString).expandingTildeInPath })
        if NSEvent.modifierFlags.contains(.option), !MenuBarOpener.openedByKey {
            let w = menuWindow()
            DispatchQueue.main.async {
                w?.orderOut(nil)
                QuickPanelController.shared.show()
            }
        }
    }

    private var statusCard: some View {
        let a = model.agent
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(a.isRunning ? Z.green : a.isUsagePause ? Z.yellow : (a.pending != nil || !model.askingThreads.isEmpty ? Z.accent : Z.faint)).frame(width: 7, height: 7)
                if let c = a.current {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(a.runs.count > 1 ? "\(a.runs.count) запуски працюють" : "\(truncate(c.label, 30)) · \(a.elapsedLabel(c, now: ctx.date))")
                    }
                } else if case .usage(let d)? = a.limit {
                    // OUT-02b «Вичерпано»: «На паузі до 15:00 — ліміт 5 год» замість окремого банера.
                    Text(ClaudeUsage.pauseLine(resetsAt: d, usage: usage.items.first { $0.isExhausted() })).lineLimit(1)
                } else {
                    Text(a.menuBarLine).lineLimit(1)
                }
                Spacer(minLength: 6)
                Text(model.syncShortLabel()).font(.z(size: 11)).foregroundStyle(model.syncOK ? Z.faint : Z.yellow)
            }
            .font(.z(size: 13, weight: .semibold))
            // ST-10a: офлайн — «Офлайн з 10:42» (крапка в іконці вже жовта; окремих сповіщень немає).
            if !model.network.isOnline {
                Text(MenuBarItems.offlineLine(since: model.offlineSince)).font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.yellow)
            }
            if a.isRunning, let last = a.live.last(where: { $0.kind == .tool }) {
                Text(last.text).font(Z.mono).foregroundStyle(Z.muted).lineLimit(1)
            } else if let l = model.lastZvodkaLabel {
                Text(l).font(.z(size: 11)).foregroundStyle(Z.muted)
            }
            if a.isRunning {
                HStack(spacing: 8) {
                    Button("Відкрити") {
                        let w = menuWindow()
                        if let id = a.current?.kind.threadId { model.openThread(id: id) } else { open(.agent) }
                        w?.orderOut(nil)
                    }
                    Button("Зупинити") { a.stop() }
                }
                .buttonStyle(PillButtonStyle()).padding(.top, 4)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(12)
        .padding(2)
    }

    // OUT-02b · Ліміт Claude: з підпискою — на кожен профіль заголовок («Ліміт Claude · Max» / «olena@acme.dev · Max · Робота»,
    // праворуч «скинеться о 18:00») і смужки «5 год» / «тиждень» (жовті від 80 %, червоні — вичерпано), з останнього
    // rate_limit_event профілю, не старшого за 5 год; вичерпано — «Інший профіль…». З API-ключем — долари: сьогодні з денного
    // ліміту і цей місяць (costUSD ходів через ключ). Даних немає — блоку немає.
    @ViewBuilder private var limitBlock: some View {
        let a = model.agent
        if a.useApiKey && Secrets.exists(source: "anthropic") {
            apiKeyLimit(a).padding(EdgeInsets(top: 6, leading: 10, bottom: 2, trailing: 10))
        } else {
            let list = Array(usage.visible(usesApiKey: false).prefix(3))
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(list, id: \.configDir) { u in profileLimit(u, several: list.count > 1) }
                    if a.isUsagePause || list.contains(where: { $0.isExhausted() }) { otherProfile(a) }
                }
                .padding(EdgeInsets(top: 6, leading: 10, bottom: 2, trailing: 10))
            }
        }
    }

    private func profileLimit(_ u: ClaudeUsage, several: Bool) -> some View {
        let dir: String? = u.configDir.isEmpty ? nil : u.configDir
        let p = accounts.profile(dir)
        let spheres = model.spheres.filter { sp in
            guard let d = model.agent.configDirs[sp.code] else { return false }
            return dir.map { Self.sameDir($0, d) } ?? false
        }.map(\.title)
        let title = ClaudeUsage.header(several: several, profileName: AgentProfileRoute.shortName(dir),
                                       account: p?.account, plan: p?.plan, spheres: spheres)
        return VStack(alignment: .leading, spacing: 4) {
            limitHeader(title, right: u.resetLabel())
            if let f = u.fiveHour { limitBar("5 год", fraction: f.fraction, level: f.level, value: f.percent) }
            if let w = u.week() { limitBar("тиждень", fraction: w.fraction, level: w.level, value: w.percent) }
        }
        .accessibilityElement(children: .combine)
    }

    private func apiKeyLimit(_ a: AgentRunner) -> some View {
        let spent = a.spentToday
        let suffix = ApiKeySuffix.current
        return VStack(alignment: .leading, spacing: 4) {
            limitHeader("API-ключ" + (suffix.map { " · " + AnthropicKey.short(suffix: $0) } ?? ""), right: AgentBudget.limitLabel(a.dailyLimitUSD))
            if let f = AgentBudget.fraction(spent: spent, limit: a.dailyLimitUSD) {
                limitBar("сьогодні", fraction: f, level: LimitLevel(fraction: spent / a.dailyLimitUSD), value: AgentBudget.usd(spent))
            } else {
                HStack(spacing: 8) {
                    Text("сьогодні").font(.z(size: 12)).foregroundStyle(Z.muted)
                    Spacer()
                    Text(AgentBudget.usd(spent)).font(.z(size: 12)).monospacedDigit()
                }
            }
            if let m = usage.spentThisMonth {
                Text("цей місяць · \(AgentBudget.usd(m))").font(.z(size: 11)).foregroundStyle(Z.muted)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func limitHeader(_ title: String, right: String?) -> some View {
        HStack(spacing: 8) {
            Text(title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            if let right { Text(right).lineLimit(1).fixedSize() }
        }
        .font(.z(size: 11)).foregroundStyle(Z.muted)
    }

    private func limitBar(_ label: String, fraction: Double, level: LimitLevel, value: String) -> some View {
        let tint: Color = level == .exhausted ? Z.red : level == .near ? Z.yellow : Z.green
        return HStack(spacing: 8) {
            Text(label).font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 56, alignment: .leading)
            Capsule().fill(Z.raised).frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { g in Capsule().fill(tint).frame(width: max(0, g.size.width * fraction)) }
                }
            Text(value).font(.z(size: 12)).monospacedDigit().frame(minWidth: 36, alignment: .trailing)
        }
    }

    // OUT-02b «Інший профіль…»: задачу з голови черги — іншим профілем (як «Інший акаунт» у ST-04); немає куди — профілі в Налаштуваннях.
    @ViewBuilder private func otherProfile(_ a: AgentRunner) -> some View {
        let alts = a.queue.isEmpty ? [] : a.headProfileAlternatives
        if alts.isEmpty {
            LinkButton(title: "Інший профіль…") { let w = menuWindow(); w?.orderOut(nil); SettingsOpener.open(section: .agent, anchor: "agentMore") }
        } else {
            Menu {
                ForEach(Array(alts.enumerated()), id: \.offset) { _, dir in
                    Button("Профіль \(AgentProfileRoute.shortName(dir))") { a.runHead(onProfile: dir) }
                }
                Divider()
                Button("Профілі в налаштуваннях…") { SettingsOpener.open(section: .agent, anchor: "agentMore") }
            } label: {
                Text("Інший профіль…").font(.z(size: 12)).foregroundStyle(Z.accentText)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
    }

    private static func sameDir(_ a: String, _ b: String) -> Bool {
        func n(_ s: String) -> String {
            let e = (s.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
            return e.hasSuffix("/") && e.count > 1 ? String(e.dropLast()) : e
        }
        return n(a) == n(b)
    }

    // SET-14c (4): рядок стану локальної моделі під агентом і Збором — без анімації і без значка на іконці menu bar.
    // Вимкнена в Лабораторії — рядка немає; не готова — причина коротко.
    @ViewBuilder private var localModelRow: some View {
        if UserDefaults.standard.bool(forKey: LocalModel.enabledKey) {
            let st = LocalModel.status
            let tail: String = {
                switch st {
                case .available: return "готова" + (TidyRunner.shared.state.lastRun.map { " · " + DateFormats.HHmm.string(from: $0) } ?? "")
                case .notEnabled: return "увімкни Apple Intelligence"
                case .notReady: return "завантажується"
                default: return "недоступна"
                }
            }()
            // SET-14d: клік — Налаштування на історії «Що робила локальна модель».
            Button { let w = menuWindow(); w?.orderOut(nil); LabRoute.openHistory() } label: {
                HStack(spacing: 4) {
                    Text("Локальна модель · \(tail)").font(.z(size: 12)).foregroundStyle(Z.muted)
                    Spacer(minLength: 4)
                    Text("›").font(.z(size: 12)).foregroundStyle(Z.faint)
                }
                .padding(EdgeInsets(top: 2, leading: 10, bottom: 2, trailing: 10))
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Що робила локальна модель")
        }
    }

    // MAIN-04b
    private var noClaudeRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            (Text("● ").foregroundColor(Z.red) + Text("Агент не працює — Claude Code не знайдено"))
                .font(.z(size: 13, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 5)
            HStack(spacing: 6) {
                LinkButton(title: "Вказати шлях…") { let w = menuWindow(); w?.orderOut(nil); ClaudeMissingBanner.choose() }
                Text("·").foregroundStyle(Z.faint)
                LinkButton(title: "Встановити") { let w = menuWindow(); w?.orderOut(nil); ClaudeMissingBanner.install() }
            }
            .font(.z(size: 12))
            .padding(EdgeInsets(top: 0, leading: 26, bottom: 4, trailing: 10))
        }
        .accessibilityElement(children: .contain)
    }

    private var sep: some View { Rectangle().fill(Z.hairline).frame(height: 1).padding(.vertical, 6).padding(.horizontal, 4) }

    private func header(_ t: String, accent: Bool = false) -> some View {
        Text(t.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.66)
            .foregroundStyle(accent ? Z.accentText : Z.faint)
            .padding(EdgeInsets(top: 4, leading: 10, bottom: 3, trailing: 10))
    }

    private func row(_ title: String, hint: String? = nil, accent: Bool = false, keepOpen: Bool = false, action: @escaping () -> Void) -> some View {
        Button { let w = menuWindow(); action(); if !keepOpen { w?.orderOut(nil) } } label: {
            HStack {
                Text(title).foregroundStyle(accent ? Z.accentText : Z.text)
                Spacer()
                if let hint { Text(hint).font(Z.mono).foregroundStyle(Z.faint) }
            }
            .font(.z(size: 13))
            .padding(.horizontal, 10).frame(height: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
    }

    private func item(title: String, detail: String? = nil, lead: String? = nil, inline: Bool = false, action: @escaping () -> Void) -> some View {
        Button { let w = menuWindow(); action(); w?.orderOut(nil) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let lead { Text(lead).font(Z.mono).foregroundStyle(Z.muted).frame(width: 40, alignment: .leading) }
                if inline {
                    (Text(truncate(title, 30)) + Text(detail.map { " · \($0)" } ?? "").foregroundColor(Z.muted)).lineLimit(1)
                } else {
                    (Text(truncate(title, 34)) + Text(detail.map { " — \(truncate($0, 60))" } ?? "").foregroundColor(Z.muted)).lineLimit(2)
                }
                Spacer(minLength: 0)
            }
            .font(.z(size: 13))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
    }

    // OUT-02c: задача ліворуч, дата праворуч — прострочена червоним, сьогодні/завтра жовтим.
    private func deadlineRow(_ d: MenuBarDeadlines.Row) -> some View {
        Button {
            let w = menuWindow()
            model.openThread(for: d.task); UsageTracker.shared.hint(.menuBar); MainWindowController.shared.show()
            w?.orderOut(nil)
        } label: {
            HStack(spacing: 8) {
                Text(d.task.text).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 6)
                Text(d.label).font(.z(size: 12)).lineLimit(1).fixedSize()
                    .foregroundStyle(d.tone == .overdue ? Z.red : d.tone == .soon ? Z.yellow : Z.faint)
            }
            .font(.z(size: 13))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
    }

    // OUT-02c: іконка, назва, лічильник праворуч; помилка — червоним замість лічильника. Клік — вкладка модуля.
    private func moduleRow(_ r: ModuleMenuBar.Row) -> some View {
        Button {
            let w = menuWindow()
            UsageTracker.shared.hint(.menuBar); model.openModule(r.id)
            w?.orderOut(nil)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: r.icon ?? "puzzlepiece").font(.z(size: 12)).foregroundStyle(Z.accentText).frame(width: 16)
                Text(r.name).lineLimit(1)
                Spacer(minLength: 6)
                if let t = r.detail {
                    Text(t).font(.z(size: 12)).lineLimit(1).fixedSize().foregroundStyle(r.isError ? Z.red : Z.muted)
                }
            }
            .font(.z(size: 13))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(MenuRowStyle())
        .accessibilityLabel(r.name + (r.detail.map { ", \($0)" } ?? ""))
    }

    private func open(_ tab: MainTab) { model.tab = tab; UsageTracker.shared.hint(.menuBar); MainWindowController.shared.show() }

    /// Панель menu bar — вікно, в якому намальовано це меню (у `.window`-стилі вона не ховається сама після дії).
    private func menuWindow() -> NSWindow? { host.window }

    private func truncate(_ s: String, _ n: Int = 44) -> String {
        s.count > n ? String(s.prefix(n)).trimmingCharacters(in: .whitespaces) + "…" : s
    }
}

/// Рядок меню: підсвітка під курсором, як у системному меню, але в токенах v2.
struct MenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { MenuRow(configuration: configuration) }

    private struct MenuRow: View {
        let configuration: ButtonStyle.Configuration
        @Environment(\.isEnabled) private var enabled
        @StateObject private var hover = Flag()
        var body: some View {
            configuration.label
                .opacity(enabled ? 1 : 0.4)
                .background(hover.on || configuration.isPressed ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 8))
                .onHover { hover.on = $0 }
        }
    }
}


/// Слабке посилання на вікно, в якому живе view.
final class WindowHolder: ObservableObject {
    weak var window: NSWindow?
}

/// Невидимий NSView, що віддає своє вікно в `WindowHolder`.
struct WindowReader: NSViewRepresentable {
    let holder: WindowHolder
    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { holder.window = v.window }
        return v
    }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async { if let w = v.window { holder.window = w } }
    }
}
