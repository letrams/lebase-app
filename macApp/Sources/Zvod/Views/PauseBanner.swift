import SwiftUI
import AppKit
import ZvodCore

/// Банер «агент на паузі» (макети «Агент: ліміти» і «Сьогодні без мережі»): що сталося, що з чергою, що робити.
/// Ніколи не модальний; решта аппки працює.
struct PauseBanner: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var agent: AgentRunner
    var compact = false
    @StateObject private var ui = PauseUI()

    /// На «Сьогодні» блокер «новіша база» вже стоїть у HealthBanner — тут не повторюємо.
    var showReadOnly = true

    var body: some View {
        if model.baseReadOnly {
            // ST-41b: агент і Збір чекають оновлення аппки.
            if showReadOnly {
                HStack(spacing: 10) {
                    Image(systemName: "lock").font(.z(size: 12)).foregroundStyle(Z.muted)
                    Text(LebaseFormat.waitingLine).font(.z(size: compact ? 12 : 13)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if !compact { LinkButton(title: "Оновити") { Updater.shared.checkNow() }.fixedSize() }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .surface()
            }
        } else if agent.limit == .apiKey {
            apiKeyCard
        } else if case .dailyCost(let spent, let lim)? = agent.limit {
            dailyCostCard(spent: spent, limit: lim)
        } else if case .usage(let d)? = agent.limit, !agent.headProfileAlternatives.isEmpty {
            profilesCard(d)
        } else if let limit = agent.limit {
            box(tint(limit)) {
                VStack(alignment: .leading, spacing: 8) {
                    headline(limit)
                    if !compact { actions(limit) }
                }
            }
        } else if !model.network.isOnline {
            box(Z.yellow) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(offlineText).font(.z(size: 13))
                    if !compact {
                        HStack(spacing: 8) {
                            Text("База, задачі, пошук і ⌥Space працюють; зміни зберігаються на цьому Mac, на GitHub — коли повернеться мережа.")
                                .font(.z(size: 12)).foregroundStyle(Z.muted)
                            Button("що працює офлайн") { ui.showOffline.toggle() }.buttonStyle(.plain).font(.z(size: 12)).foregroundStyle(Z.accentText)
                                .popover(isPresented: $ui.showOffline) { OfflineHelp().padding(16).frame(width: 420) }
                        }
                    }
                }
            }
        } else if !agent.blockedProfiles.isEmpty {
            // SET-06c: пауза лише для сфер профілю, що не увійшов, — решта черги йде.
            VStack(spacing: 8) {
                ForEach(agent.blockedProfiles.sorted(), id: \.self) { d in profilePause(d) }
            }
            .sheet(isPresented: Binding(get: { ui.loginDir != nil }, set: { if !$0 { ui.loginDir = nil } })) {
                ProfileLoginSheet(dir: ui.loginDir ?? "") { ui.loginDir = nil }.environmentObject(model)
            }
        } else if let s = agent.sessionSwitch {
            // ST-04a: рядок у банері — «Агент працює на work до 14:00 — ліміт основного акаунта · Повернути».
            HStack(spacing: 10) {
                Circle().fill(Z.accentText).frame(width: 7, height: 7)
                Text("Агент працює " + s.chip(time: DateFormats.HHmm.string(from:)) + " — ліміт основного акаунта").font(.z(size: 12))
                Spacer(minLength: 0)
                LinkButton(title: "Повернути") { agent.endSessionSwitch() }.fixedSize()
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .surface()
        }
    }

    private func profilePause(_ dir: String) -> some View {
        let mine = model.spheres.filter { s in agent.configDirs[s.code].map { AgentProfileRoute.normalize(($0 as NSString).expandingTildeInPath) } == dir }
        let others = model.spheres.filter { s in !s.isArchived && !mine.contains(where: { $0.code == s.code }) }.map(\.title)
        let b = ProfilePause.banner(dir: dir, spheres: mine.map(\.title), waiting: agent.waiting(onProfile: dir), others: Array(others.prefix(3)))
        return box(Z.yellow) {
            HStack(alignment: .center, spacing: 10) {
                (Text(b.title).bold() + Text(" — " + b.text)).font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if !compact { Button("Увійти…") { ui.loginDir = dir }.buttonStyle(PillButtonStyle(height: 28)) }
            }
        }
    }

    private var offlineText: AttributedString {
        let since = model.network.offlineSince.map { " з \(DateFormats.HHmm.string(from: $0))" } ?? ""
        var s = AttributedString("Немає мережі\(since). ")
        s.font = .z(size: 13, weight: .semibold)
        let q = agent.queue.count
        s += AttributedString(q > 0 ? "Агент і збір чекають — \(q) у черзі, відправлю, щойно мережа повернеться."
                                    : "Агент і збір чекають мережу.")
        return s
    }

    private func tint(_ l: AgentLimit) -> Color {
        switch l {
        case .usage: return Z.yellow
        case .daily, .dailyCost: return Z.blue
        case .credits, .auth, .apiKey: return Z.red
        }
    }

    @ViewBuilder private func headline(_ l: AgentLimit) -> some View {
        let q = agent.queue.count
        let queued = q > 0 ? " У черзі \(q) — не загублю." : " Задачу не загублю."
        switch l {
        case .usage(let d):
            if let d {
                TimelineView(.periodic(from: .now, by: 60)) { ctx in
                    (Text("Ліміт підписки Claude вичерпано — відновиться о \(DateFormats.HHmm.string(from: d))").font(.z(size: 13, weight: .semibold))
                     + Text(" (\(Self.left(d, now: ctx.date))).\(queued)").font(.z(size: 13)).foregroundColor(Z.muted))
                }
            } else {
                Text("Ліміт підписки Claude вичерпано.").font(.z(size: 13, weight: .semibold)) + Text(queued).font(.z(size: 13)).foregroundColor(Z.muted)
            }
        case .daily(let used, let limit):
            Text("Денний ліміт Lebase · \(used) з \(limit).").font(.z(size: 13, weight: .semibold))
                + Text(" Ліміт, який ти поставив у налаштуваннях; завтра о 00:00 — знову.\(queued)").font(.z(size: 13)).foregroundColor(Z.muted)
        case .dailyCost(let spent, let limit):
            Text("Денний ліміт Lebase · \(AgentBudget.usd(spent)) з \(AgentBudget.usd(limit)).").font(.z(size: 13, weight: .semibold))
                + Text(" Стільки сьогодні пішло через API-ключ; завтра о 00:00 — знову.\(queued)").font(.z(size: 13)).foregroundColor(Z.muted)
        case .credits:
            Text("На API-ключі закінчились кошти.").font(.z(size: 13, weight: .semibold))
                + Text(" Anthropic відхилив запит; Lebase сам не платить.\(queued)").font(.z(size: 13)).foregroundColor(Z.muted)
        case .apiKey:
            EmptyView()   // окрема картка — `apiKeyCard`
        case .auth:
            Text("Claude Code не авторизований.").font(.z(size: 13, weight: .semibold))
                + Text(" Підписка закінчилась або вийшов з акаунта. До входу агент і збір на паузі.\(queued)").font(.z(size: 13)).foregroundColor(Z.muted)
        }
    }

    @ViewBuilder private func actions(_ l: AgentLimit) -> some View {
        HStack(spacing: 6) {
            switch l {
            case .usage(let d):
                if let d { Button("✓ Запустити о \(DateFormats.HHmm.string(from: d))") {}.buttonStyle(PillButtonStyle(primary: true)).allowsHitTesting(false) }
                if Secrets.exists(source: "anthropic") {
                    // ST-04 «Зараз через API-ключ · ~$0.40» — середнє costUSD останніх ходів такого виду.
                    Button("Зараз через API-ключ" + (agent.headEstimate.map { " · ~" + AgentBudget.usd($0) } ?? "")) {
                        agent.useApiKey = true; agent.resumeNow()
                    }.buttonStyle(PillButtonStyle())
                        .help("Той самий Claude Code з ключем з Keychain — оплата за використання")
                }
                // ST-04: інших профілів немає — шлях у налаштування профілів (з ними — `profilesCard`).
                Button("Інший профіль…") { SettingsOpener.open(section: .agent, anchor: "agentMore") }.buttonStyle(PillButtonStyle())
                    .help("Профіль Claude по сферах — Налаштування → Агент")
                Button("Спробувати зараз") { agent.resumeNow() }.buttonStyle(PillButtonStyle())
            case .daily:
                Button("+10 на сьогодні") { agent.addDaily(10) }.buttonStyle(PillButtonStyle(primary: true))
                Button("Змінити ліміт") { SettingsOpener.open() }.buttonStyle(PillButtonStyle())
            case .dailyCost:
                Button("+$5 на сьогодні") { agent.addDailyUSD(5) }.buttonStyle(PillButtonStyle(primary: true))
                Button("Змінити ліміт") { SettingsOpener.open(section: .agent, anchor: "agentLimits") }.buttonStyle(PillButtonStyle())
            case .credits:
                Button("Поповнити в Console ↗") { NSWorkspace.shared.open(URL(string: "https://console.anthropic.com/settings/billing")!) }
                    .buttonStyle(PillButtonStyle(primary: true))
                if agent.useApiKey { Button("Повернутись на підписку") { agent.useApiKey = false; agent.resumeNow() }.buttonStyle(PillButtonStyle()) }
                Button("Перевірити ще раз") { agent.resumeNow() }.buttonStyle(PillButtonStyle())
            case .apiKey:
                EmptyView()
            case .auth:
                Button("Увійти знову") { Self.openLogin() }.buttonStyle(PillButtonStyle(primary: true))
                Button("Вставити API-ключ") { SettingsOpener.open(section: .agent) }.buttonStyle(PillButtonStyle())
                Button("Перевірити ще раз") { agent.resumeNow() }.buttonStyle(PillButtonStyle())
            }
            if !agent.queue.isEmpty {
                Button("Очистити чергу") { while !agent.queue.isEmpty { agent.removeFromQueue(at: 0) } }.buttonStyle(PillButtonStyle())
            }
        }
    }

    // MAIN-04f «Ліміти»: одна жовта смуга «! Денний ліміт Lebase · $5.12 з $5.00 — нові ходи на паузі до завтра»,
    // «+$5 на сьогодні» і посилання «Змінити ліміт». Компактно (menu bar) — лише рядок.
    private func dailyCostCard(spent: Double, limit: Double) -> some View {
        HStack(spacing: 10) {
            Text("!").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.yellow)
            Text("Денний ліміт Lebase · \(AgentBudget.usd(spent)) з \(AgentBudget.usd(limit)) — нові ходи на паузі до завтра")
                .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if !compact {
                Button("+$5 на сьогодні") { agent.addDailyUSD(5) }.buttonStyle(PillButtonStyle())
                LinkButton(title: "Змінити ліміт") { SettingsOpener.open(section: .agent, anchor: "agentLimits") }.fixedSize()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.yellow.opacity(0.35)))
        .accessibilityElement(children: .contain)
    }

    // ST-04 кілька профілів (MAIN-04f) + ST-04a: «Ліміт підписки на olena@example.com вичерпано — відновиться о 14:00»,
    // три виходи: чекати / «Лише цю задачу — на work» / «Перейти на work до кінця сесії»; інші профілі — меню «Інший профіль…».
    private func profilesCard(_ until: Date?) -> some View {
        let cur = agent.headProfile.map { ($0 as NSString).expandingTildeInPath }
        let account = ClaudeAccountState.shared.profile(cur)?.account
        let alts = agent.headProfileAlternatives
        let first = alts.first ?? nil
        let who = account.flatMap { $0.isEmpty ? nil : $0 } ?? AgentProfileRoute.shortName(cur)
        let time = until.map { DateFormats.HHmm.string(from: $0) }
        return VStack(alignment: .leading, spacing: 8) {
            (Text("Ліміт підписки на \(who) вичерпано" + (time.map { " — відновиться о \($0)" } ?? "")).font(.z(size: 13, weight: .semibold))
             + Text(". Задачу не загублю.").font(.z(size: 13)).foregroundColor(Z.muted))
                .fixedSize(horizontal: false, vertical: true)
            if !compact {
                FlowRow {
                    if let time { Button("✓ Запустити о \(time)") {}.buttonStyle(PillButtonStyle(primary: true)).allowsHitTesting(false) }
                    Button("Лише цю задачу — на \(profileName(first))") { agent.runHead(onProfile: first) }
                        .buttonStyle(PillButtonStyle())
                    Button("Перейти на \(profileName(first)) до кінця сесії") { agent.switchForSession(to: first) }
                        .buttonStyle(PillButtonStyle())
                    if alts.count > 1 {
                        Menu {
                            ForEach(Array(alts.dropFirst().enumerated()), id: \.offset) { _, dir in
                                Button("Лише цю задачу — на \(profileName(dir))") { agent.runHead(onProfile: dir) }
                                Button("Перейти на \(profileName(dir)) до кінця сесії") { agent.switchForSession(to: dir) }
                            }
                            Divider()
                            Button("Профілі в налаштуваннях…") { SettingsOpener.open(section: .agent, anchor: "agentMore") }
                        } label: { Text("Інший профіль…") }
                        .menuStyle(.button).buttonStyle(PillButtonStyle()).menuIndicator(.hidden).fixedSize()
                    }
                }
                Text("розпочаті розмови лишаються на \(who) · нові запуски підуть \(profileName(first)), доки не перезапустиш аппку або ліміт не скинеться")
                    .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.yellow.opacity(0.35)))
        .accessibilityElement(children: .contain)
    }

    /// «Робота» / «Pro» — сфера, що йде цим профілем, інакше коротка назва папки профілю.
    private func profileName(_ dir: String?) -> String {
        if let dir {
            let norm = (dir as NSString).expandingTildeInPath
            if let code = agent.configDirs.first(where: { ($0.value as NSString).expandingTildeInPath == norm })?.key,
               let sp = model.spheres.first(where: { $0.code == code }) { return sp.title }
        }
        return AgentProfileRoute.shortName(dir)
    }

    // SET-06b «Помилка запуску»: хід через API-ключ отримав 401 — замість «увійти знову через Claude Code» одна червона
    // смуга з прямою дорогою в Налаштування → Агент, поле ключа у фокусі. Черга стоїть до нового ключа.
    private var apiKeyCard: some View {
        HStack(spacing: 10) {
            Text("●").font(.z(size: 11)).foregroundStyle(Z.red)
            Text("Агент не запустився: API-ключ не підходить (401)").font(.z(size: 13))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Відкрити налаштування") { SettingsOpener.openApiKey() }.buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Z.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.red.opacity(0.35)))
        .accessibilityElement(children: .contain)
    }

    private func box<C: View>(_ tint: Color, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("!").font(.z(size: 13, weight: .bold)).foregroundStyle(tint).frame(width: 14)
            // Перенесені рядки — на повну висоту: інакше в menu bar панель міряється з іншою висотою, ніж малюється.
            content().fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tint.opacity(0.35)))
        .accessibilityElement(children: .contain)
    }

    static func left(_ d: Date, now: Date) -> String {
        let m = max(0, Int(d.timeIntervalSince(now) / 60))
        return m >= 60 ? "через \(m / 60) год \(m % 60) хв" : "через \(m) хв"
    }

    /// `claude` сам веде вхід у браузері — відкриваємо Terminal з `claude /login`.
    static func openLogin() { openLoginCommand("claude /login") }

    static func openLoginCommand(_ cmd: String) {
        let script = "tell application \"Terminal\" to do script \(ShellQuote.appleScript(cmd))\ntell application \"Terminal\" to activate"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", script]
        try? p.run()
    }
}

@MainActor
final class PauseUI: ObservableObject {
    @Published var showOffline = false
    /// SET-06c: «Увійти…» з рядка паузи профілю.
    @Published var loginDir: String?
}

/// Макет «Офлайн: що працює, що чекає».
struct OfflineHelp: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Що працює офлайн").font(.z(size: 14, weight: .bold))
            ForEach([("checkmark", "База, задачі, хвости — читаються і пишуться локально; зберігаються на цьому Mac"),
                     ("checkmark", "⌥Space, нотатки, пошук — повністю офлайн"),
                     ("checkmark", "Модулі — панелі працюють; синк модуля чекає"),
                     ("pause", "Агент — нові задачі в чергу, поточна розмова продовжиться з того ж місця"),
                     ("pause", "Збір — пропускається; після мережі запускається один раз"),
                     ("pause", "відправка на GitHub — накопичується, одним разом"),
                     ("minus", "Нові джерела, вхід в акаунти — недоступні")], id: \.1) { icon, t in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: icon).foregroundStyle(icon == "checkmark" ? Z.green : icon == "pause" ? Z.yellow : Z.faint).frame(width: 14)
                    Text(t).font(.z(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}


// MAIN-04b
/// Claude Code не знайдено: червоний банер з «Встановити / Вказати шлях… / Перевірити ще раз» (вкладка «Агент»).
/// `compact` — ST-01c, короткий варіант у самому блоці «Агент» на «Сьогодні»: один рядок і «Вказати шлях…».
struct ClaudeMissingBanner: View {
    @EnvironmentObject var model: AppModel
    var compact = false

    var body: some View {
        if compact { short } else { full }
    }

    private var short: some View {
        HStack(spacing: 8) {
            Circle().fill(Z.red).frame(width: 7, height: 7)
            Text("Claude Code не знайдено — агент не працює").font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.red)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Вказати шлях…") { Self.choose() }.buttonStyle(PillButtonStyle(height: 26)).fixedSize()
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.red.opacity(0.35)))
        .help("Шукав у PATH, /opt/homebrew/bin, ~/.local/bin, ~/.claude/local. Встановити — у вкладці «Агент»")
    }

    private var full: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle().fill(Z.red).frame(width: 8, height: 8)
                Text("Claude Code не знайдено — агент не працює").font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.red)
            }
            let q = model.agent.queue.count
            Text("Шукав у PATH, /opt/homebrew/bin, ~/.local/bin, ~/.claude/local. Збір і треди стоять"
                 + (q > 0 ? ", задачі чекають у черзі (\(q))." : "."))
                .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("Встановити") { Self.install() }
                    .buttonStyle(PillButtonStyle(primary: true))
                Button("Вказати шлях…") { Self.choose() }.buttonStyle(PillButtonStyle())
                Button("Перевірити ще раз") { Self.recheck() }.buttonStyle(PillButtonStyle())
                // ST-02: остання дія кожної помилки — «Надіслати розробнику».
                Button("Надіслати розробнику") {
                    FeedbackWindow.show(prefill: "Claude Code не знайдено — агент не працює. Шукав у PATH, /opt/homebrew/bin, ~/.local/bin, ~/.claude/local.",
                                        kind: .bug)
                }
                .buttonStyle(PillButtonStyle())
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.red.opacity(0.35)))
    }

    /// Шукає `claude` знову (після встановлення) — без перезапуску аппки.
    @MainActor static func recheck() {
        if let u = ClaudeCLI.locate() {
            AppModel.shared.agent.claudePath = u
            announceVersion(u)
        } else {
            AppModel.shared.showToast("Claude Code досі не знайдено")
        }
    }

    /// Після вибору чи знахідки — `claude --version` і версія в тості (MAIN-04b).
    @MainActor static func announceVersion(_ u: URL) {
        // `claudePath` не @Published — перемалювати вкладки, що питають `agent.isAvailable`.
        AppModel.shared.agent.objectWillChange.send(); AppModel.shared.objectWillChange.send()
        Task.detached {
            let v = (try? Shell.run([u.path, "--version"])).flatMap { $0.ok ? ClaudeEngine.parseVersion($0.stdout) : nil }
            await MainActor.run {
                AppModel.shared.showToast(v.map { "Claude Code \($0) · \(u.path)" } ?? "\(u.path) не запускається")
            }
        }
    }

    /// Інструкція встановлення Claude Code (банер MAIN-04b і рядок menu bar).
    static func install() { NSWorkspace.shared.open(URL(string: "https://docs.anthropic.com/en/docs/claude-code/setup")!) }

    @MainActor static func choose() {
        let p = NSOpenPanel()
        p.canChooseFiles = true; p.canChooseDirectories = false; p.prompt = "Вибрати"
        p.message = "Файл claude (виконуваний), напр. ~/.npm-global/bin/claude"
        p.showsHiddenFiles = true
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url, FileManager.default.isExecutableFile(atPath: u.path) else { return }
        UserDefaults.standard.set(u.path, forKey: "claudePathCustom")
        AppModel.shared.agent.claudePath = u
        announceVersion(u)
    }
}
