import SwiftUI
import ZvodCore

// MARK: - Вкладка модуля

@MainActor
final class ModulePageState: ObservableObject {
    @Published var request = ""
    @Published var versions: [GitCommit] = []
    /// Відповіді на уточнення агента перед зміною: питання → вибраний варіант.
    @Published var answers: [String: String] = [:]

    func loadVersions(_ id: String, repo: URL) {
        Task.detached {
            let v = AppModel.moduleVersions(id, repo: repo)
            await MainActor.run { self.versions = v }
        }
    }
}

/// «Модуль як вкладка» (MOD-03, рішення 17.11): шапка — назва, сегмент лише з власними розділами модуля (`sections`, «Повторення /
/// Слова»; вибраний іде панелі — `lebase.section()`; без розділів сегмента немає), версія («v3 · пробна v4»), стан синку, команди
/// модуля одразу після назви; праворуч лише ✎ і ⚙ іконками, що розкриваються на наведенні (MOD-03a, `ExpandingIconButton`).
/// Панель на всю висоту в пунктирній рамці з підписом «пісочниця»; «Змінити» — тред модуля праворуч.
/// Налаштування модуля (MOD-06) — лише через ⚙ (і входи SET-09, блок «Сьогодні», `lebase://module?…&settings=1`): «Назва ·
/// налаштування», праворуч розкрита ⚙ з рамкою — клік або Esc повертають до панелі; ✎ і команд там немає.
// MOD-03, MOD-06
struct ModulePage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var route = ModuleSettingsRoute.shared
    @StateObject private var panelData = ModulePanelData()
    /// MOD-03a: перші 3 відкриття вкладки модуля ✎ і ⚙ 3 с стоять розкритими.
    @StateObject private var hint = Flag()
    /// MOD-23: вхід у сервіс — смуга над панеллю і приглушені старі дані.
    @ObservedObject private var logins = ModuleLogins.shared
    let manifest: ModuleManifest

    init(manifest: ModuleManifest) { self.manifest = manifest }

    /// MOD-06: налаштування відкрито (⚙, «Налаштувати» в SET-09) — або в модуля немає панелі, лише налаштування.
    private var hasPanel: Bool { manifest.panel != nil && model.moduleState(manifest.id)?.enabled != false }
    private var settingsMode: Bool { route.settingsFor == manifest.id || !hasPanel }

    var body: some View {
        let src = model.modulePreviewSource(manifest)
        let proposal = model.moduleProposals[manifest.id]
        let pending = proposal.map { !$0.isTrialActive() && !$0.trialEnded() } ?? false
        let settings = settingsMode
        let section = src.manifest.resolveSection(route.sections[manifest.id])
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: manifest.icon ?? "puzzlepiece").font(.z(size: 18)).foregroundStyle(Z.accentText)
                    Text(manifest.name).font(.z(size: 22, weight: .bold))
                    if settings {
                        // MOD-06: «Назва · налаштування»; праворуч — розкрита ⚙ з рамкою: клік або Esc — назад до панелі.
                        Text("· налаштування").font(.z(size: 16)).foregroundStyle(Z.muted)
                        Spacer()
                        Text("модуль · v\(manifest.version) · \(originLabel) · зміни зберігаються одразу").font(.z(size: 12)).foregroundStyle(Z.faint)
                        ExpandingIconButton(icon: "gearshape", title: "Налаштування модуля", active: true,
                                            accessibility: "Налаштування модуля — закрити, назад до панелі") { closeSettings() }
                            .disabled(!hasPanel)
                    } else {
                        // MOD-03 (17.11): сегмент — лише власні розділи модуля; без розділів сегмента немає.
                        // Розділи — з того, що показано (превʼю «стане» / пробна), як і команди нижче: інакше шапка лишається «було».
                        let panelTabs = src.manifest.panelSections.map { ($0.id, $0.title) }
                        if !panelTabs.isEmpty {
                            SSegmented(options: panelTabs, selection: Binding(
                                get: { section ?? panelTabs[0].0 },
                                set: { route.sections[manifest.id] = $0 }))
                                .padding(.leading, 10)
                        }
                        Badge(text: versionLabel(proposal), tint: Z.blue)
                        // Команди модуля — одразу після назви, щоб олівцю було куди розкриватись.
                        // MOD-03b: команда, що дублює синк («Оновити Code Review»), у шапці не показується — є кнопка синку.
                        ForEach(ModuleSyncButton.headerCommands(src.manifest)) { c in
                            Button(c.title) { model.runModuleCommand(manifest.id, c.id) }
                        }
                        Spacer()
                        // MOD-03b: синк — одна кнопка праворуч перед ✎ і ⚙ (модуль без синку — кнопки немає).
                        ModuleAccountDot(manifest: manifest)
                        if manifest.sync != nil { ModuleSyncStatus(manifest: manifest) }
                        // MOD-03a: праворуч лише ✎ і ⚙ модуля іконками; розкриваються вліво на наведенні.
                        HStack(spacing: 2) {
                            ExpandingIconButton(icon: "pencil", title: model.moduleEditing ? "Змінюю" : "Змінити", shortcut: "⌘E",
                                                tone: .accent, active: model.moduleEditing, hint: hint.on,
                                                accessibility: "Змінити модуль, ⌘E") { model.moduleEditing.toggle() }
                            ExpandingIconButton(icon: "gearshape", title: "Налаштування модуля", hint: hint.on,
                                                accessibility: "Налаштування модуля") { route.open(manifest.id, model: model) }
                        }
                    }
                }
                if settings {
                    ModuleSettingsPage(manifest: manifest)
                } else {
                    // MOD-06a: стани панелі — один шаблон; порожньо — замість панелі, помилка / застаріло — над нею.
                    let panelState = panelData.hasData.flatMap { ModulePanelState.resolve(model.syncStatus(for: manifest), hasData: $0,
                                                                                                manual: manifest.sync?.every == "manual") }
                    let _ = logins.tick
                    let needsLogin = logins.needsLogin(manifest)
                    // MOD-23 (5): вхід скінчився — жовта смуга замість «не оновилось», старі дані приглушено.
                    if needsLogin { ModuleLoginStrip(manifest: manifest) }
                    if let ps = panelState, ps != .empty, !needsLogin { ModulePanelStateView(manifest: manifest, state: ps) }
                    if let p = proposal, p.isTrialActive() || p.trialEnded() { TrialBanner(proposal: p) }
                    if let p = proposal, pending, !p.isWidgetOnly { PreviewStrip(moduleId: manifest.id, proposal: p, what: "Превʼю v\(p.toVersion)") }
                    if panelState == .empty, proposal == nil {
                        ModulePanelStateView(manifest: manifest, state: .empty)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                            .frame(maxHeight: .infinity)
                    } else {
                    ZStack(alignment: .topLeading) {
                        ModuleWebView(manifest: src.manifest, file: src.manifest.panel ?? "panel.html", lebase: model.lebase.root,
                                      command: model.moduleCommand, folder: src.folder,
                                      section: src.manifest.resolveSection(route.sections[manifest.id]),
                                      onWeb: pending && proposal?.isWidgetOnly == false ? { [id = manifest.id] web in
                                          // MOD-07c: позначки змін на видимій панелі «Стане» / «Було».
                                          ModuleDiffController.shared.attach(web, moduleId: id, old: model.modulePreviewOld.contains(id))
                                      } : nil)
                            .id(manifest.id + "\(src.manifest.version)" + src.folder.path)
                            .padding(.top, 26).padding(.horizontal, 2).padding(.bottom, 2)
                        Text("інтерактивна панель модуля · пісочниця").font(.z(size: 11)).foregroundStyle(Z.faint)
                            .padding(.leading, 14).padding(.top, 9)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(src.preview != nil ? Z.accent : .clear, lineWidth: 2))
                    .opacity(needsLogin ? 0.55 : 1)
                    .frame(maxHeight: .infinity)
                    }
                }
            }
            .padding(EdgeInsets(top: 22, leading: 28, bottom: 22, trailing: 28))
            if model.moduleEditing && !settings {
                Rectangle().fill(Z.hairline).frame(width: 1)
                ModuleThreadPanel(manifest: manifest).frame(width: 440)
                    .transition(Motion.slide(.trailing))
            }
        }
        .animation(Motion.appear(), value: model.moduleEditing)
        .onAppear { if pending && !settings { model.moduleEditing = true } }
        .onAppear { loadPanelData() }
        .onAppear { showHeaderHint() }
        .onExitCommand { if settings && hasPanel { closeSettings() } }
        .onChange(of: model.moduleSyncLog[manifest.id]?.first?.at) { _, _ in loadPanelData() }
        .onChange(of: manifest.id) { _, _ in loadPanelData() }
        // ⌘E у «Налаштуваннях» — назад до панелі з тредом; інший модуль — знов панель.
        .onChange(of: model.moduleEditing) { _, on in if on, route.settingsFor == manifest.id { route.settingsFor = nil } }
        .onChange(of: manifest.id) { old, _ in if route.settingsFor == old { route.settingsFor = nil } }
        .onDisappear { if route.settingsFor == manifest.id { route.settingsFor = nil } }
    }
    /// MOD-06: назад до панелі (⚙ з рамкою або Esc).
    private func closeSettings() { route.settingsFor = nil }

    private func showHeaderHint() {
        let n = UserDefaults.standard.integer(forKey: "moduleHeaderHints")
        guard n < 3 else { return }
        UserDefaults.standard.set(n + 1, forKey: "moduleHeaderHints")
        withAnimation(Motion.expand) { hint.on = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { withAnimation(Motion.collapse) { hint.on = false } }
    }

    private func loadPanelData() {
        guard manifest.sync != nil else { return }
        let stamp = model.moduleSyncLog[manifest.id]?.first.map { "\($0.at.timeIntervalSince1970)" } ?? "-"
        panelData.load(manifest, lebase: model.lebase.root, stamp: stamp)
    }

    private var originLabel: String {
        switch manifest.origin {
        case "template": return "з шаблону"
        case "import": return "імпорт"
        default: return "написав агент"
        }
    }

    private func versionLabel(_ p: ModuleProposal?) -> String {
        guard let p, p.isTrialActive() || p.trialEnded() else { return "модуль · v\(manifest.version)" }
        return "v\(manifest.version) · пробна v\(p.toVersion)"
    }
}

// MARK: - Тред модуля

/// Макет «Зміна модуля через агента» (V2ModEdit): тред модуля праворуч — мої запити, кроки агента, «було → стане»
/// з рішенням, «Відкотити до vN» і «Історія версій»; поле — що змінити.
struct ModuleThreadPanel: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    /// Закрити: у вкладці модуля — `moduleEditing = false`; на «Сьогодні» (MOD-07a) — `todayModuleThread = nil`.
    var onClose: (() -> Void)? = nil
    @StateObject private var ui = ModulePageState()
    @StateObject private var versionsOpen = Flag()
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Змінити модуль").font(.z(size: 14, weight: .bold))
                    Text("тред модуля «\(manifest.name)»").font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                Spacer()
                Button { if let onClose { onClose() } else { model.moduleEditing = false } } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle()).accessibilityLabel("Закрити тред")
            }
            .padding(.horizontal, 16).frame(height: 56)
            .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let history = model.moduleChangeRuns(manifest.id)
                    if history.isEmpty && !model.moduleChanging.contains(manifest.id) && model.moduleProposals[manifest.id] == nil {
                        Text("Напиши, що змінити: «додай вимову», «показуй спершу робочі слова». Агент зробить нову версію в окремій копії — покажу «було → стане», а ти вирішиш.")
                            .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(history, id: \.id) { rec in run(rec, last: rec.id == history.last?.id) }
                    if model.moduleChanging.contains(manifest.id), !history.contains(where: { $0.status == .running }) {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text(model.agent.pauseLabel ?? "у черзі…").font(.z(size: 12)).foregroundStyle(Z.muted) }
                    }
                    if let p = model.moduleProposals[manifest.id], !p.isTrialActive(), !p.trialEnded() {
                        ChangeCard(manifest: manifest, proposal: p)
                    }
                    versions
                }
                .padding(16)
            }
            composer
        }
        .background(Z.window)
        .onAppear { focused = true; ui.loadVersions(manifest.id, repo: model.lebase.root) }
        .onChange(of: model.modules) { _, _ in ui.loadVersions(manifest.id, repo: model.lebase.root) }
    }

    /// Питання агента в останньому ході, що нічого не змінив: зміна суперечить `brief.md` або неоднозначна.
    private func openQuestions(_ rec: AgentRunRecord) -> [ModuleChat.Question] {
        guard rec.status != .running, rec.status != .error, model.moduleProposals[manifest.id] == nil,
              !model.moduleChanging.contains(manifest.id) else { return [] }
        return ModuleProposal.questions(in: rec.resultText)
    }

    /// Відповідь на уточнення — нове прохання з питанням і відповіддю, щоб новий хід мав контекст (`ModuleProposal.clarified`).
    private func answer(_ rec: AgentRunRecord, _ answers: [(question: String, answer: String)]) {
        let request = ModuleProposal.request(fromPrompt: rec.kind.prompt) ?? ""
        ui.answers = [:]
        model.changeModule(manifest, request: ModuleProposal.clarified(request: request, answers: answers))
    }

    @ViewBuilder private func run(_ rec: AgentRunRecord, last: Bool = false) -> some View {
        let request = ModuleProposal.request(fromPrompt: rec.kind.prompt) ?? ""
        VStack(alignment: .trailing, spacing: 3) {
            Text(request).font(.z(size: 13))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Z.accent.opacity(0.14), in: UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14, bottomTrailingRadius: 4, topTrailingRadius: 14))
            Text(DateFormats.HHmm.string(from: rec.startedAt)).font(.z(size: 11)).foregroundStyle(Z.faint)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        if rec.status == .running {
            let live = model.agent.runs.first { $0.id == rec.id }?.live.filter { $0.kind == .tool }
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("\(live?.count ?? 0) кроків · \(model.agent.elapsedLabel(rec))\(live?.last.map { " · \($0.text)" } ?? "")").font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
            }
        } else if rec.status == .error {
            Text(rec.resultText ?? "не вдалося").font(.z(size: 12)).foregroundStyle(Z.red)
        } else if let t = rec.resultText, model.moduleProposals[manifest.id]?.createdAt ?? .distantPast < (rec.endedAt ?? .distantPast) || model.moduleProposals[manifest.id] == nil {
            let qs = last ? openQuestions(rec) : []
            MarkdownView(text: qs.isEmpty ? (t.components(separatedBy: "```change").first ?? t) : ModuleChat.parse(t).body, size: 13, showFrontmatter: false)
            // Уточнення перед зміною — кнопками, як у розмові створення (MOD-01); відповів на всі — іде нове прохання.
            ForEach(qs, id: \.text) { q in
                VStack(alignment: .leading, spacing: 6) {
                    Text(q.text).font(.z(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                    FlowRow {
                        ForEach(q.options, id: \.self) { o in
                            Chip(title: o, selected: ui.answers[q.text] == o) {
                                ui.answers[q.text] = o
                                if ui.answers.count == qs.count { answer(rec, qs.compactMap { q in ui.answers[q.text].map { (q.text, $0) } }) }
                            }
                        }
                    }
                }
            }
        }
    }

    private var versions: some View {
        let list = ModuleVersions.group(ui.versions.map { ($0.sha, $0.subject) }, current: manifest.version)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 14) {
                if list.count > 1 {
                    LinkButton(title: "Відкотити до v\(list[1].version)") { model.revertModule(manifest.id, to: list[1].sha) }
                }
                LinkButton(title: versionsOpen.on ? "Сховати історію" : "Історія версій") { versionsOpen.on.toggle() }
            }
            if versionsOpen.on {
                ForEach(Array(list.prefix(8).enumerated()), id: \.element.sha) { i, c in
                    HStack(spacing: 8) {
                        Text("v\(c.version)").font(.z(size: 12)).foregroundStyle(Z.faint).frame(width: 28, alignment: .leading)
                        Text(c.title).font(.z(size: 12)).lineLimit(1)
                        Spacer()
                        if i == 0 { Text("поточна").font(.z(size: 11)).foregroundStyle(Z.green) }
                        else { LinkButton(title: "відкотити") { model.revertModule(manifest.id, to: c.sha) } }
                    }
                }
                if list.isEmpty { Text("ще не збережено").font(.z(size: 12)).foregroundStyle(Z.muted) }
            }
        }
        .padding(.top, 4)
    }

    private var composer: some View {
        HStack(spacing: 10) {
            TextField("", text: $ui.request, prompt: Text(model.moduleProposals[manifest.id].map { !$0.isTrialActive() } ?? false ? "Ще щось змінити…" : "Що змінити в модулі…"), axis: .vertical)
                .textFieldStyle(.plain).font(.z(size: 14)).lineLimit(1...4).focused($focused).onSubmit(send)
            Button { send() } label: { Image(systemName: "arrow.up").font(.z(size: 14, weight: .bold)) }
                .buttonStyle(.plain).frame(width: 32, height: 32)
                .background(ui.request.trimmed.isEmpty ? Z.accent.opacity(0.3) : Z.accent, in: Circle()).foregroundStyle(Z.onAccent)
                .disabled(ui.request.trimmed.isEmpty || model.moduleChanging.contains(manifest.id)).accessibilityLabel("Надіслати агенту")
        }
        .padding(.leading, 16).padding(.trailing, 6).frame(minHeight: 44)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 22)).overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Z.line))
        .padding(12)
        .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    private func send() {
        let t = ui.request.trimmed
        guard !t.isEmpty else { return }
        ui.request = ""
        // Агент питав — текст у полі це відповідь на його питання, не нове прохання.
        if let rec = model.moduleChangeRuns(manifest.id).last, case let qs = openQuestions(rec), !qs.isEmpty {
            answer(rec, [(qs.map(\.text).joined(separator: " "), t)])
            return
        }
        model.changeModule(manifest, request: t)
    }
}

/// MOD-03b: синк у шапці модуля — одна кнопка «оновлено 10:40 ↻» праворуч перед ✎ і ⚙. Наведення — «Оновити зараз»;
/// оновлюю — той самий ↻ крутиться (`Motion.spin`; «Зменшити рух» — не крутиться, напівпрозорий), кнопка неактивна; щойно —
/// 2 с «✓ оновлено щойно»; помилка — червоне «не вдалося · 10:25 ↻», клік — повторити (деталі — смуга MOD-09b над панеллю);
/// змішаний режим — «оновлюю… 1/2» → «опрацьовую… 2/2». Усе — з `ModuleSyncButton.make` (один стан синку).
// MOD-03b
struct ModuleSyncStatus: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    @StateObject private var hover = Flag()
    @StateObject private var justDone = Flag()

    var body: some View {
        let s = model.syncStatus(for: manifest)
        let mixed = manifest.isScriptSync && manifest.sync?.then != nil
        let phase: ModuleSyncButton.Phase? = !s.running ? nil : (model.scriptRunning.contains(manifest.id) ? .fetch : .process)
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            if let b = ModuleSyncButton.make(s, mixed: mixed, phase: phase, justDone: justDone.on,
                                             available: manifest.isScriptSync || model.agent.isAvailable, now: ctx.date) {
                button(b, note: s.note)
            }
        }
        .onChange(of: s.running) { was, now in
            guard was, !now, model.syncStatus(for: manifest).ok == true else { return }
            justDone.on = true
            DispatchQueue.main.asyncAfter(deadline: .now() + ModuleSyncButton.doneSeconds) { withMotion { justDone.on = false } }
        }
    }

    private func button(_ b: ModuleSyncButton, note: String?) -> some View {
        let hovered = hover.on && b.enabled
        let text = hovered ? (b.hoverText ?? b.text) : b.text
        let c = colors(b.tone, hovered: hovered)
        return Button { model.syncModule(manifest) } label: {
            HStack(spacing: 6) {
                Text(text).font(.z(size: 12, weight: .medium)).lineLimit(1).fixedSize()
                if b.icon {
                    if b.spinning {
                        TimelineView(.animation) { ctx in
                            Image(systemName: "arrow.clockwise").font(.z(size: 12))
                                .rotationEffect(Motion.spin(ctx.date))
                        }
                        .opacity(Motion.reduce ? 0.5 : 1)
                    } else {
                        Image(systemName: "arrow.clockwise").font(.z(size: 12))
                    }
                }
            }
            .foregroundStyle(c.fg)
            .padding(.leading, 10).padding(.trailing, b.icon ? 7 : 10)
            .frame(height: 28)
            .background(c.bg, in: Capsule())
            .overlay(Capsule().strokeBorder(c.border, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .allowsHitTesting(b.enabled)
        .disabled(!b.enabled)
        .onHover { hover.on = $0 }
        .help(b.tone == .error ? (note.map { "\($0) — клік: повторити" } ?? "Повторити") : (b.enabled ? helpText : ""))
        .accessibilityLabel(b.enabled ? "\(b.text). Оновити дані модуля" : b.text)
    }

    private var helpText: String {
        manifest.isScriptSync ? "Оновити дані зараз" : "Оновити дані зараз — агентом, рахується в денний ліміт"
    }

    /// Кольори з дошки MOD-03b: спокій — сіре без рамки; наведення — raised з рамкою; оновлюю — акцент; щойно — зелене; помилка — червоне.
    private func colors(_ t: ModuleSyncButton.Tone, hovered: Bool) -> (fg: Color, bg: Color, border: Color) {
        switch t {
        case .idle: return hovered ? (Z.text, Z.raised, Z.line) : (Z.muted, .clear, .clear)
        case .running: return (Z.accentText, Z.accent.opacity(0.14), Z.accent.opacity(0.35))
        case .done: return (Z.green, Z.green.opacity(0.10), Z.green.opacity(0.3))
        case .error: return (Z.red, Z.red.opacity(hovered ? 0.16 : 0.10), Z.red.opacity(0.4))
        }
    }

    static func ago(_ d: Date, now: Date) -> String {
        let m = Int(now.timeIntervalSince(d) / 60)
        if m < 1 { return "щойно" }
        if m < 60 { return "\(m) хв тому" }
        if m < 60 * 24 { return "\(m / 60) год тому" }
        return DateFormats.ddMM.string(from: d)
    }
}

// MARK: - «Було → стане»

/// Макет «Зміна через агента»: дві панелі поруч (стане — лише читання), що сказав агент, як змінились права, рішення.
struct ProposalView: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    let proposal: ModuleProposal
    /// У треді модуля: мініатюри «було / стане» поруч, кнопки під ними.
    var compact = false

    var body: some View {
        let new = model.proposedManifest(manifest.id)
        let rights = new.map { ModuleProposal.rightsChanges(from: manifest, to: $0) } ?? []
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text("ЗМІНА МОДУЛЯ · v\(proposal.fromVersion) → v\(proposal.toVersion)").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.accentText)
                if !proposal.request.isEmpty { Text("«\(proposal.request)»").font(.z(size: 13)).foregroundStyle(Z.text2).lineLimit(1) }
                Spacer()
            }
            HStack(spacing: 12) {
                pane("було", ModuleWebView(manifest: manifest, file: manifest.panel ?? "panel.html", lebase: model.lebase.root, readOnly: true, zoom: compact ? 0.5 : 1)
                        .id("old-" + manifest.id + "\(manifest.version)\(compact)"))
                if let n = new {
                    pane("стане", ModuleWebView(manifest: ModuleScriptGate.preview(n, approved: manifest), file: n.panel ?? "panel.html", lebase: model.lebase.root, folder: proposal.moduleFolder, readOnly: true, zoom: compact ? 0.5 : 1)
                            .id("new-" + proposal.worktree + "\(n.version)\(compact)"), accent: true)
                }
            }
            if let s = proposal.fullSummary {
                if compact {
                    MarkdownView(text: s, size: 13, showFrontmatter: false).textSelection(.enabled)
                } else {
                    ScrollView { Text(s).font(.z(size: 13)).foregroundStyle(Z.text2).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 90)
                }
            }
            let rightsLabel = Group {
                if rights.isEmpty {
                    Label("Права не змінились", systemImage: "checkmark.shield").font(.z(size: 12)).foregroundStyle(Z.green)
                } else {
                    Label("Нові права: " + rights.joined(separator: "; "), systemImage: "exclamationmark.shield").font(.z(size: 12)).foregroundStyle(Z.yellow)
                }
            }
            let buttons = Group {
                Button("Застосувати v\(proposal.toVersion)") { model.applyProposal(manifest.id) }.buttonStyle(PillButtonStyle(primary: true))
                Button("Спробувати день") { model.trialProposal(manifest.id) }.disabled(!rights.isEmpty)
                    .help(rights.isEmpty ? "v\(proposal.toVersion) працює до завтра, потім спитаю «лишити?»" : "Нові права — спершу явно застосуй")
                Button("Відхилити") { model.discardProposal(manifest.id) }
            }
            if compact {
                rightsLabel
                HStack(spacing: 6) { buttons }
            } else {
                HStack(spacing: 8) { rightsLabel; Spacer(); buttons }
            }
            Text("«Спробувати день» — нова версія працює до завтра на справжніх даних, потім спитаю. «Відхилити» — модуль не змінюється.")
                .font(.z(size: 11)).foregroundStyle(Z.faint)
        }
    }

    private func pane<V: View>(_ title: String, _ v: V, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.z(size: 11, weight: .semibold)).foregroundStyle(accent ? Z.accentText : Z.muted)
            v.frame(height: compact ? 220 : nil).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(accent ? Z.accent.opacity(0.5) : Z.hairline))
        }
    }
}

/// Пробна версія: «до завтра», після — «лишити?».
struct TrialBanner: View {
    @EnvironmentObject var model: AppModel
    let proposal: ModuleProposal

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "flask").foregroundStyle(Z.blue)
            Text(proposal.trialEnded() ? "Пробна v\(proposal.toVersion) — день минув. Лишити?" : "Пробна v\(proposal.toVersion) до завтра")
                .font(.z(size: 13, weight: .semibold))
            if !proposal.request.isEmpty { Text("«\(proposal.request)»").font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1) }
            Spacer()
            Button("Повернути v\(proposal.fromVersion)") { model.discardProposal(proposal.moduleId) }
            Button("Лишити") { model.applyProposal(proposal.moduleId) }.buttonStyle(PillButtonStyle(primary: true))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Z.blue.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.blue.opacity(0.35)))
    }
}

/// На «Сьогодні»: готова зміна модуля або пробна, що вже відпрацювала день.
struct ProposalNotice: View {
    @EnvironmentObject var model: AppModel
    let proposal: ModuleProposal

    var body: some View {
        let name = model.modules.first { $0.folder == proposal.moduleId }?.manifest?.name ?? proposal.moduleId
        HStack(spacing: 10) {
            Image(systemName: proposal.trialEnded() ? "flask" : "sparkles").foregroundStyle(Z.accentText)
            Text(proposal.trialEnded() ? "Пробна версія «\(name)» відпрацювала день — лишити?" : "Зміна модуля «\(name)» готова: v\(proposal.fromVersion) → v\(proposal.toVersion)")
                .font(.z(size: 13))
            Spacer()
            Button(proposal.trialEnded() ? "Вирішити" : "Подивитись") { model.openModule(proposal.moduleId) }.buttonStyle(PillButtonStyle(primary: true))
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.accent.opacity(0.35)))
    }
}

// MARK: - Віджет на «Сьогодні»

@MainActor
final class WidgetHeights: ObservableObject {
    @Published var old: CGFloat?
    @Published var new: CGFloat?
}

struct ModuleWidget: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    let size: String
    @StateObject private var heights = WidgetHeights()
    @StateObject private var quick = Flag()

    private func preview(_ id: String) -> Bool { model.widgetPreview == id }
    static let maxHeight: CGFloat = 420

    /// MOD-30: віджет сам сховав блок (`lebase.hide`) — згортаємо до нуля, але сторінку не знімаємо, щоб вона могла показатись.
    private var collapsed: Bool { model.widgetHidden.contains(manifest.id) && !model.todayEditing && model.widgetPreview != manifest.id }

    var body: some View {
        if collapsed {
            card.frame(height: 0).opacity(0).clipped().allowsHitTesting(false).accessibilityHidden(true)
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(manifest.name.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted)
                Spacer()
                if model.widgetHidden.contains(manifest.id) && model.todayEditing {
                    Text("зараз сховано — зʼявиться, коли модулю буде що показати").font(.z(size: 11)).foregroundStyle(Z.faint)
                }
                Text("МОДУЛЬ").font(.z(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
            }
            let preview = model.widgetPreview == manifest.id
            let s = model.modulePreviewSource(manifest)
            let base = model.moduleSource(manifest)
            let src = preview ? (s.manifest, s.folder) : (base.manifest, base.folder)
            // Розмір — мінімальна висота; вміст вищий — блок росте до `ModuleWidget.maxHeight`, далі скрол усередині
            // (23.11: «Тиждень» у S обрізався і скролився з першого показу).
            let minH: CGFloat = size == "S" ? 90 : size == "L" ? 260 : 160
            let h: CGFloat = preview ? minH : min(max(minH, model.widgetContentHeight[manifest.id] ?? minH), Self.maxHeight)
            ModuleWebView(manifest: src.0, file: src.0.widget ?? "widget.html", lebase: model.lebase.root, folder: src.1,
                          onContentHeight: preview ? { v in heights.new = v } : nil)
                .id(manifest.id + "\(src.0.version)" + src.1.path)
                .frame(height: h)
                .background(alignment: .top) {
                    // «Було» — та сама ширина, невидимо: лише щоб поміряти висоту вмісту.
                    if preview, s.folder != base.folder {
                        ModuleWebView(manifest: base.manifest, file: base.manifest.widget ?? "widget.html", lebase: model.lebase.root, folder: base.folder,
                                      readOnly: true, onContentHeight: { v in heights.old = v })
                            .id("old-" + manifest.id + base.folder.path)
                            .frame(height: 600).opacity(0).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if preview, let o = heights.old, let n = heights.new, abs(o - n) > 4, o < h + 200 {
                        Rectangle().stroke(Z.muted, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                            .frame(height: min(o, h)).allowsHitTesting(false)
                    }
                }
                .clipped()
            if preview, let o = heights.old, let n = heights.new, abs(o - n) > 4 {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.and.down").font(.z(size: 10))
                    Text("висота вмісту: було \(Int(o)) → стане \(Int(n)) px").font(.z(size: 11, design: .monospaced))
                    if n > h { Text("· не влазить у \(size), спробуй більший розмір").font(.z(size: 11)).foregroundStyle(Z.yellow) }
                }
                .foregroundStyle(Z.muted)
            }
        }
        .onChange(of: preview(manifest.id)) { _, _ in heights.old = nil; heights.new = nil }
        .padding(16)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(model.widgetPreview == manifest.id ? Z.accent : .clear, lineWidth: 2))
        .contextMenu {
            if model.tabModules.contains(where: { $0.id == manifest.id }) { Button("Відкрити") { model.openModule(manifest.id) } }
            Button("Змінити…") { quick.on = true }
            Button("Налаштування модуля") { ModuleSettingsRoute.shared.open(manifest.id, model: model) }
            Button("Прибрати з «Сьогодні»") { model.setModule(manifest.id) { $0.today = false } }
        }
        .popover(isPresented: $quick.on, arrowEdge: .trailing) {
            ModuleQuickEditPopover(manifest: manifest) { quick.on = false }.environmentObject(model)
        }
    }
}

// MOD-08 «Швидка зміна блоку з «Сьогодні»»: чипи частих правок + своїми словами. Чип з налаштування — одразу,
// решта — агенту (`changeModule`, превʼю «було → стане» на «Сьогодні»).
struct ModuleQuickEditPopover: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    let close: () -> Void
    @StateObject private var composer = ComposerState()

    var body: some View {
        let values = ModuleAPI.settings(manifest, lebase: model.lebase.root)
        VStack(alignment: .leading, spacing: 10) {
            Text("Змінити блок «\(manifest.name)»").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.muted)
            FlowRow {
                ForEach(ModuleQuickEdit.chips(manifest, values: values)) { c in
                    Button { apply(c.action, title: c.title, values: values) } label: {
                        Text(c.title).font(.z(size: 12, weight: .medium)).foregroundStyle(Z.text2)
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(Z.surface, in: Capsule()).overlay(Capsule().strokeBorder(Z.line))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(isAgent(c.action) && !canAsk)
                }
            }
            AgentComposer(state: composer, placeholder: "Або опиши своїми словами…", showChips: false, busy: !canAsk) { text, _ in
                ask(text)
            }
            HStack {
                Button("Налаштування модуля") { close(); ModuleSettingsRoute.shared.open(manifest.id, model: model) }
                    .buttonStyle(.plain).foregroundStyle(Z.accentText)
                Spacer()
                Button("Прибрати з «Сьогодні»") { close(); model.setModule(manifest.id) { $0.today = false } }
                    .buttonStyle(.plain).foregroundStyle(Z.muted)
            }
            .font(.z(size: 12))
            Text("Чип, що збігається з налаштуванням, застосовується одразу. Решта — через агента, з карткою «було → стане».")
                .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(width: 380)
    }

    /// Поки агент змінює цей модуль, нове прохання не приймаємо (`changeModule` його й так відкине).
    private var canAsk: Bool { model.agent.isAvailable && !model.moduleChanging.contains(manifest.id) }

    private func isAgent(_ a: ModuleQuickEdit.Action) -> Bool { if case .agent = a { return true }; return false }

    private func apply(_ a: ModuleQuickEdit.Action, title: String, values: [String: SettingValue]) {
        switch a {
        case .setting(let key, let v):
            var all = values
            all[key] = v
            try? ModuleAPI.saveSettings(all, module: manifest.id, lebase: model.lebase.root)
            var settingsOnly = manifest
            settingsOnly.writes = [".lebase/modules/\(manifest.id)/settings.json"]
            model.moduleWrote(settingsOnly)
            model.showToast("«\(manifest.name)»: \(title)")
            close()
        case .agent(let text):
            ask(text)
        }
    }

    private func ask(_ text: String) {
        close()
        model.changeModule(manifest, request: ModuleQuickEdit.request(text, manifest: manifest))
        if model.tab == .today { model.todayModuleThread = manifest.id }   // MOD-07a: тред поруч з блоком
    }
}

// MARK: - Картка підключення нового модуля

@MainActor
final class InstallState: ObservableObject {
    @Published var open = false
    @Published var tab = true
    @Published var today = true
    @Published var commands = true
    @Published var menubar = true
    /// MOD-02b: «закріпити у вкладках (⌘4)».
    @Published var pin = true
    /// MOD-02c: перемикачі вже взяли вибір з плану (один раз).
    var seeded = false
}

/// MOD-02 «Підключення — де з'явиться, що може, перевірка»: агент написав модуль, людина вирішує, вмикати чи ні.
/// Картка — лише коли агент закінчив (`ModuleCreate.stage`); поки виправляє — бейдж «агент виправляє…» без кнопок.
/// «Увімкнути» — лише якщо пройдено весь ✓-список (`ModuleInstallCheck`): порожні дані при джерелі чи немає файлу — без неї.
// MOD-02, MOD-02a, MOD-02b
struct NewModuleCard: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    @StateObject private var ui = InstallState()

    private var fromChat: Bool { model.createdModule?.id == manifest.id }

    var body: some View {
        let stage: ModuleCreate.Stage = fromChat ? model.moduleCreateStage : .done
        if stage == .done || stage == .fixing {
            card(fixing: stage == .fixing).onAppear(perform: seedFromPlan)
        }
    }

    /// MOD-02c: перемикачі «як у плані» — що людина вибрала плитками MOD-01c.
    private func seedFromPlan() {
        guard !ui.seeded else { return }
        ui.seeded = true
        guard let c = model.planChoice(for: manifest) else { return }
        ui.tab = c.zones.contains(.tab); ui.today = c.zones.contains(.today)
        ui.commands = c.zones.contains(.commands); ui.menubar = c.zones.contains(.menubar)
    }

    private func card(fixing: Bool) -> some View {
        let report = model.moduleInstallReport(manifest)
        // Зони зі статусом «працює» (module-zones.md): ⌥Space і menu bar — ні.
        let zones = Set(ModuleZones.visible(manifest))
        let ready = !fixing && report.canEnable
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                if ready {
                    // MOD-02b «Фінал»: зелена галочка, «Модуль «…» готовий», «перевірку пройдено · 5:42».
                    Image(systemName: "checkmark").font(.z(size: 16, weight: .heavy)).foregroundStyle(Z.green)
                        .frame(width: 44, height: 44).background(Z.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                } else {
                    Image(systemName: manifest.icon ?? "puzzlepiece").font(.z(size: 18)).foregroundStyle(Z.accentText)
                        .frame(width: 44, height: 44).background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.accent.opacity(0.45)))
                }
                VStack(alignment: .leading, spacing: 2) {
                    if ready {
                        Text("Модуль «\(manifest.name)» готовий").font(.z(size: 20, weight: .bold))
                        Text(["перевірку пройдено", buildTime].compactMap { $0 }.joined(separator: " · ") + " · версія \(manifest.version) · \(manifest.origin == "template" ? "з шаблону, написав агент" : "написав агент")")
                            .font(.z(size: 12)).foregroundStyle(Z.muted)
                    } else {
                        Text("Новий модуль · версія \(manifest.version) · \(manifest.origin == "template" ? "з шаблону, написав агент" : "написав агент")")
                            .font(.z(size: 12)).foregroundStyle(Z.muted)
                        Text(manifest.name).font(.z(size: 22, weight: .bold))
                    }
                }
                Spacer()
                if fixing {
                    // MOD-02a: «перевіряю…» / «агент виправляє · спроба 1 з 2».
                    Badge(text: model.moduleCreateChecking ? "перевіряю…"
                          : "агент виправляє · спроба \(max(1, attempts)) з \(ModuleCreate.maxFixAttempts)", tint: Z.blue)
                } else if !report.canEnable {
                    Badge(text: "не пройшов перевірку", tint: Z.yellow)
                }
            }
            .padding(EdgeInsets(top: 18, leading: 20, bottom: 16, trailing: 20))
            .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }

            HStack(alignment: .top, spacing: 0) {
                // MOD-02c: перемикачі — як у плані (MOD-01c); місце, якого модуль не має, — з причиною, вимкнене.
                VStack(alignment: .leading, spacing: 8) {
                    let plan = model.planChoice(for: manifest)
                    HStack(alignment: .firstTextBaseline) {
                        section("Де з'явиться")
                        Spacer(minLength: 8)
                        if let plan { Text("як у плані · \(DateFormats.HHmm.string(from: plan.at))").font(.z(size: 11)).foregroundStyle(Z.faint) }
                    }
                    place("Вкладка в меню", tabHint, icon: "rectangle.topthird.inset.filled", isOn: $ui.tab,
                          reason: zones.contains(.tab) ? nil : ModulePlanZones.defaultReason(.tab))
                    place("Віджет на «Сьогодні»", manifest.description ?? "блок «МОДУЛЬ · \(manifest.name)»", icon: "square.grid.2x2", isOn: $ui.today,
                          reason: zones.contains(.today) ? nil : ModulePlanZones.defaultReason(.today))
                    place("Команда в ⌘K", (manifest.commands ?? []).map { "«\($0.title)»" }.joined(separator: ", "), icon: "command", isOn: $ui.commands,
                          reason: zones.contains(.commands) ? nil : ModulePlanZones.defaultReason(.commands))
                    place("Рядок у menu bar", menubarHint, icon: "menubar.rectangle", isOn: $ui.menubar,
                          reason: zones.contains(.menubar) ? nil : ModulePlanZones.defaultReason(.menubar))
                    if plan != nil {
                        Text("Те, що вибрано в плані, стоїть увімкненим; змінити можна тут же.").font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                }
                .padding(EdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20))
                .frame(maxWidth: .infinity, alignment: .leading)
                Rectangle().fill(Z.hairline).frame(width: 1)
                VStack(alignment: .leading, spacing: 4) {
                    section("Що може")
                    can("folder", rightsLine)
                    if let s = manifest.skill { can("sparkles", "Інструкція для агента: \(s)") }
                    if let sync = manifest.sync { can("arrow.triangle.2.circlepath", "Оновлення даних: \(ModuleSync.choices.first { $0.0 == sync.every }?.1 ?? sync.every ?? "вручну")") }
                    can("lock.shield", "Мережа: \(manifest.net.label) · shell: ні · інші папки: ні")
                    section(fixing ? "Агент перевіряє" : "Агент перевірив").padding(.top, 12)
                    ForEach(Array(report.items.enumerated()), id: \.offset) { _, item in checkRow(item) }
                    if fixing && model.moduleCreateChecking {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.mini).frame(width: 16)
                            Text("панель рендериться, знімки в обох темах…").font(.z(size: 12)).foregroundStyle(Z.muted)
                        }
                    }
                }
                .padding(EdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20))
                .frame(width: 320, alignment: .leading)
            }

            HStack(spacing: 10) {
                if fixing {
                    ProgressView().controlSize(.small)
                    Text(model.moduleCreateChecking ? "Аппка перевіряє модуль: знімки в обох темах і дані"
                         : "Агент сам виправляє і перевіряє знову, до \(ModuleCreate.maxFixAttempts) спроб. Можна чекати або закрити — прийде сповіщення.")
                        .font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(2)
                    Spacer(minLength: 8)
                    Button("Скасувати") { model.setModule(manifest.id) { $0.enabled = false } }.buttonStyle(PillButtonStyle())
                    Button("Увімкнути") {}.buttonStyle(PillButtonStyle(primary: true)).disabled(true)
                } else {
                    if report.blocker != nil, fromChat, attempts >= ModuleCreate.maxFixAttempts {
                        // MOD-02a «Не пройшов»: «2 спроби виправити не допомогли · лог».
                        HStack(spacing: 6) {
                            Text("\(attempts) \(Plural.uk(attempts, "спроба", "спроби", "спроб")) виправити не допомогли").font(.z(size: 12)).foregroundStyle(Z.muted)
                            Text("·").foregroundStyle(Z.faint)
                            LinkButton(title: "лог") { openLastRun() }
                        }
                    } else if let b = report.blocker {
                        Text(b).font(.z(size: 12)).foregroundStyle(Z.yellow).lineLimit(2)
                    } else {
                        (Text("Усе лежить у ") + Text(".lebase/modules/\(manifest.id)/").font(.z(size: 12, design: .monospaced)) + Text(" — у git, відкочується з історії змін"))
                            .font(.z(size: 12)).foregroundStyle(Z.faint).lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Button("Скасувати") { model.setModule(manifest.id) { $0.enabled = false } }.buttonStyle(PillButtonStyle())
                    if manifest.panel != nil {
                        Button("Спершу подивитись") { model.openModule(manifest.id) }.buttonStyle(PillButtonStyle())
                            .help("Відкрити панель модуля, нічого не вмикаючи")
                    }
                    if report.canEnable {
                        if zones.contains(.tab), ui.tab {
                            // MOD-02b: «закріпити у вкладках (⌘4)»; три вже закріплені — модуль піде в «Модулі ▾».
                            let n = model.nextPinnedShortcut()
                            Toggle(isOn: $ui.pin) {
                                Text(n.map { "закріпити у вкладках (⌘\($0))" } ?? (model.pinnedModuleTabs.count >= ModuleMenu.headerMax ? "закріплено вже \(ModuleMenu.headerMax) — буде в «Модулі ▾»" : "закріпити у вкладках"))
                                    .font(.z(size: 12))
                            }
                            .toggleStyle(.checkbox)
                            .disabled(model.pinnedModuleTabs.count >= ModuleMenu.headerMax)
                        }
                        Button("Увімкнути") {
                            model.enableNewModule(manifest, tab: ui.tab, today: ui.today, commands: ui.commands, menubar: ui.menubar, pin: ui.pin)
                        }
                        .buttonStyle(PillButtonStyle(primary: true))
                    } else if fromChat {
                        // MOD-02a: «Доробити з агентом» — розмова MOD-01 з першим проваленим пунктом.
                        Button("Доробити з агентом") {
                            model.fixCreatedModule(manifest, failures: report.failures)
                            model.createModule()
                        }
                        .buttonStyle(PillButtonStyle(primary: true)).disabled(!model.agent.isAvailable)
                    }
                }
            }
            .padding(EdgeInsets(top: 14, leading: 20, bottom: 14, trailing: 20))
            .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
        }
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.accent.opacity(0.45)))
    }

    /// «5:42» — скільки йшла збірка (від «Створити модуль» до кінця перевірки), лише для модуля з цієї розмови.
    private var buildTime: String? {
        guard fromChat, let b = model.moduleBuildNow(checkPassed: false), let end = b.endedAt else { return nil }
        return NotchLogic.clock(end.timeIntervalSince(b.since))
    }

    /// «після «База» · ⌘7» — де стане вкладка за спільним порядком (SET-09).
    private var tabHint: String {
        let tabs = model.menuTabs
        let last = tabs.last.map { key in
            MainTab(key: key)?.title ?? model.modules.compactMap(\.manifest).first { MenuTabs.moduleKey($0.id) == key }?.name ?? key
        }
        let n = tabs.count + 1
        return [last.map { "після «\($0)»" }, n <= 9 ? "⌘\(n)" : nil].compactMap { $0 }.joined(separator: " · ")
    }

    /// «Читає і пише лише english/» — або окремо, якщо різне.
    private var rightsLine: String {
        func dirs(_ p: [String]) -> String {
            p.map { $0.replacingOccurrences(of: "/**", with: "/").replacingOccurrences(of: "**", with: "уся база") }.joined(separator: ", ")
        }
        if manifest.reads.isEmpty && manifest.writes.isEmpty { return "Не читає і не пише файлів бази" }
        if Set(manifest.reads) == Set(manifest.writes) { return "Читає і пише лише \(dirs(manifest.reads))" }
        return "Читає: \(manifest.reads.isEmpty ? "нічого" : dirs(manifest.reads)) · пише: \(manifest.writes.isEmpty ? "нічого" : dirs(manifest.writes))"
    }

    private func section(_ t: String) -> some View {
        Text(t.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted).padding(.bottom, 4)
    }

    /// Перемикач місця; `reason` — місця в модуля немає (MOD-02c): вимкнено, замість підпису — чому.
    private func place(_ title: String, _ hint: String, icon: String, isOn: Binding<Bool>, reason: String? = nil) -> some View {
        let on = reason == nil && isOn.wrappedValue
        return HStack(spacing: 12) {
            Image(systemName: icon).font(.z(size: 14)).foregroundStyle(on ? Z.accentText : Z.muted).frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.z(size: 13, weight: .semibold))
                let sub = reason ?? hint
                if !sub.isEmpty { Text(sub).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(2) }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: reason == nil ? isOn : .constant(false)).toggleStyle(.switch).labelsHidden().controlSize(.small)
                .disabled(reason != nil)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(on ? Z.raised : Z.surface, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(on ? Z.accent : Z.hairline, lineWidth: on ? 2 : 1))
        .opacity(reason == nil ? 1 : 0.55)
    }

    /// «Англійська · 10 слів» у блоці «МОДУЛІ» — з файлу рядка, якщо він уже є.
    private var menubarHint: String {
        let t = ModuleBadge.load(manifest, lebase: model.lebase.root)?.text
        return "«\(manifest.name)\(t.map { " · \($0)" } ?? "")» у блоці «МОДУЛІ»"
    }

    private func can(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 16)
            Text(text).font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 5)
    }

    /// Скільки автоматичних ходів «виправ» уже було (MOD-02a).
    private var attempts: Int { model.moduleCreateAttempts[manifest.id] ?? 0 }

    /// «лог» — запис останнього ходу розмови створення.
    private func openLastRun() {
        guard let job = model.moduleCreation?.turns.last, let rec = model.runRecord(for: job) else { return }
        let u = AgentRuns.fileURL(for: rec, lebase: model.lebase.root)
        if FileManager.default.fileExists(atPath: u.path) { NSWorkspace.shared.open(u) } else { model.showToast("Запису запуску вже немає") }
    }

    private func checkRow(_ item: ModuleInstallCheck.Item) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: item.ok ? "checkmark" : "xmark").font(.z(size: 9, weight: .bold))
                .foregroundStyle(item.ok ? Z.green : Z.red)
                .frame(width: 16, height: 16).background((item.ok ? Z.green : Z.red).opacity(0.16), in: Circle())
            Text(item.text).font(.z(size: 12)).foregroundStyle(item.ok ? Z.text2 : Z.text).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Превʼю зміни на місці

/// Затиснутий Space (не в полі вводу) — тимчасово «було».
@MainActor
final class SpaceHold: ObservableObject {
    private var monitor: Any?
    func start(_ onChange: @escaping (Bool) -> Void) {
        stop()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .keyUp]) { e in
            guard e.keyCode == 49, !(NSApp.keyWindow?.firstResponder is NSTextView) else { return e }
            if e.type == .keyDown { if !e.isARepeat { onChange(true) } } else { onChange(false) }
            return nil
        }
    }
    func stop() { if let m = monitor { NSEvent.removeMonitor(m) }; monitor = nil }
}

/// Макет V2ModEdit: смуга над превʼю — «Превʼю v4 · що змінилось», «затисни Space — побачити «було»», «Було / Стане».
struct PreviewStrip: View {
    @EnvironmentObject var model: AppModel
    let moduleId: String
    let proposal: ModuleProposal
    let what: String
    /// На «Сьогодні» треда поруч немає — рішення прямо в смузі.
    var actions = false
    @StateObject private var hold = SpaceHold()
    @ObservedObject private var diff = ModuleDiffController.shared

    var body: some View {
        let old = model.modulePreviewOld.contains(moduleId)
        HStack(spacing: 10) {
            Image(systemName: "eye").foregroundStyle(Z.accentText)
            (Text(what).font(.z(size: 13, weight: .semibold))
             + Text(proposal.combinedCard.map { " · " + $0.title } ?? "").font(.z(size: 13)).foregroundColor(Z.text2))
                .lineLimit(1)
            Spacer(minLength: 8)
            // MOD-07c: «зміни: ‹ 1 з N ›» у «Стане», «прибрано: N» у «Було».
            if old {
                let n = diff.count(moduleId, old: true)
                if n > 0 { Text("прибрано: \(n)").font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize() }
            } else if let s = diff.states[moduleId], !s.result.new.isEmpty {
                HStack(spacing: 4) {
                    Text("зміни:").foregroundStyle(Z.muted)
                    Button { diff.step(moduleId, -1) } label: { Image(systemName: "chevron.left") }
                        .buttonStyle(IconButtonStyle()).keyboardShortcut(.upArrow, modifiers: .option).help("Попередня зміна (⌥↑)")
                    Text("\(s.index + 1) з \(s.result.new.count)").font(.z(size: 12, weight: .semibold)).monospacedDigit()
                    Button { diff.step(moduleId, 1) } label: { Image(systemName: "chevron.right") }
                        .buttonStyle(IconButtonStyle()).keyboardShortcut(.downArrow, modifiers: .option).help("Наступна зміна (⌥↓)")
                }
                .font(.z(size: 12)).fixedSize()
            }
            HStack(spacing: 4) {
                Text("затисни").foregroundStyle(Z.muted)
                Text("Space").font(.z(size: 11, design: .monospaced)).padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Z.raised, in: RoundedRectangle(cornerRadius: 4))
                Text("— побачити «було»").foregroundStyle(Z.muted)
            }
            .font(.z(size: 12)).fixedSize()
            SSegmented(options: [("old", "Було"), ("new", "Стане")], selection: Binding(
                get: { old ? "old" : "new" },
                set: { v in if v == "old" { model.modulePreviewOld.insert(moduleId) } else { model.modulePreviewOld.remove(moduleId) } }))
                .fixedSize()
            if actions {
                Button("Застосувати") { model.applyProposal(moduleId) }.buttonStyle(PillButtonStyle(primary: true))
                Button("Відхилити") { model.discardProposal(moduleId) }
                Button { model.widgetPreview = nil } label: { Image(systemName: "xmark") }.buttonStyle(IconButtonStyle()).help("Сховати превʼю")
            }
        }
        .padding(.horizontal, 14).frame(height: 44)
        .background(Z.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.accent.opacity(0.45)))
        .onAppear {
            if !proposal.isWidgetOnly, let m = model.modules.first(where: { $0.manifest?.id == moduleId })?.manifest {
                diff.ensure(m, proposal: proposal, model: model)
            }
            hold.start { down in
                if down { model.modulePreviewOld.insert(moduleId) } else { model.modulePreviewOld.remove(moduleId) }
            }
        }
        .onDisappear { hold.stop(); model.modulePreviewOld.remove(moduleId) }
    }
}

@MainActor
final class CardUI: ObservableObject { @Published var details = false }

/// Коротка картка зміни в треді модуля (V2ModEdit): v3 → v4, рядок, «+», кнопки одразу під ними,
/// «Деталі» згорнуті (файли, права, повний підсумок), зауваження поза запитом — жовтим рядком з «Виправити».
struct ChangeCard: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    let proposal: ModuleProposal
    @StateObject private var ui = CardUI()

    private var fixingAll: Bool { model.moduleChanging.contains(manifest.id) && model.moduleFixAll[manifest.id] != nil }

    var body: some View {
        let card = proposal.combinedCard
        let new = model.proposedManifest(manifest.id)
        let rights = new.map { ModuleProposal.rightsChanges(from: manifest, to: $0) } ?? []
        let files = proposal.files ?? []
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("\(proposal.isWidgetOnly ? "блок · " : "")v\(proposal.fromVersion) → v\(proposal.toVersion)")
                    .font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.accentText)
                Spacer()
                Text("агент · \(DateFormats.HHmm.string(from: proposal.createdAt))").font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            if let card {
                Text(card.title).font(.z(size: 14, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                ForEach(card.added, id: \.self) { a in
                    // MOD-07c: клік по рядку — перескок до своєї ділянки в превʼю «Стане».
                    Button {
                        model.modulePreviewOld.remove(manifest.id)
                        if !ModuleDiffController.shared.focus(manifest.id, line: a) { model.showToast("Цю зміну на панелі не видно — вона в логіці модуля") }
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("+").font(.z(size: 13, weight: .bold)).foregroundStyle(Z.green)
                            Text(a).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Показати в превʼю")
                }
            }
            if let ch = proposal.check {
                if ch.issues.isEmpty {
                    Label("Перевірено: \(ch.states) \(ch.states == 1 ? "стан" : ch.states < 5 ? "стани" : "станів") ✓", systemImage: "checkmark.seal")
                        .font(.z(size: 12)).foregroundStyle(Z.green)
                } else {
                    Label("Перевірено \(ch.states) станів · лишилось: \(ch.issues.count)", systemImage: "exclamationmark.triangle")
                        .font(.z(size: 12)).foregroundStyle(Z.yellow).help(ch.issues.joined(separator: "\n"))
                }
            }
            // MOD-07b: після «Виправити все» — «✓ Виправлено N зауважень» і що агент вибрав (підсумок останнього ходу).
            if let n = proposal.fixedAll, !fixingAll {
                Text("✓ Виправлено \(n) \(Plural.uk(n, "зауваження", "зауваження", "зауважень"))").font(.z(size: 12)).foregroundStyle(Z.green)
                if let chose = ModuleProposal.card(from: proposal.summaries?.last ?? proposal.summary)?.title, chose != card?.title {
                    Text(chose).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 6) {
                Button("Застосувати") { model.applyProposal(manifest.id) }.buttonStyle(PillButtonStyle(primary: true))
                Button("Спробувати день") { model.trialProposal(manifest.id) }.disabled(!rights.isEmpty)
                    .help(rights.isEmpty ? "Нова версія працює до завтра, потім спитаю «лишити?»" : "Нові права — спершу явно застосуй")
                Button("Відхилити") { model.discardProposal(manifest.id) }
            }
            .disabled(fixingAll)   // MOD-07b: поки виправляє все — кнопки картки неактивні
            if fixingAll, let n = model.moduleFixAll[manifest.id] {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini).tint(Z.accentText)
                    Text("Виправляю \(n) \(Plural.uk(n, "зауваження", "зауваження", "зауважень")) одним ходом…").font(.z(size: 12)).foregroundStyle(Z.accentText)
                }
            }
            if proposal.isWidgetOnly, model.widgetPreview != manifest.id || model.tab != .today || model.moduleShown != nil {
                LinkButton(title: "Показати на «Сьогодні»") { model.widgetPreview = manifest.id; model.moduleShown = nil; model.tab = .today }
            }
            Button { ui.details.toggle() } label: {
                HStack(spacing: 4) {
                    Image(systemName: ui.details ? "chevron.down" : "chevron.right").font(.z(size: 10))
                    Text("Деталі").font(.z(size: 12, weight: .medium))
                    Text("· \(files.count) \(files.count == 1 ? "файл" : files.count < 5 ? "файли" : "файлів"), \(rights.isEmpty ? "права не змінились" : "нові права")")
                        .font(.z(size: 12)).foregroundStyle(rights.isEmpty ? Z.muted : Z.yellow)
                }
                .foregroundStyle(Z.text2).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if ui.details {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(files, id: \.self) { f in Text(f).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.text2) }
                    if !rights.isEmpty { Text("Нові права: " + rights.joined(separator: "; ")).font(.z(size: 12)).foregroundStyle(Z.yellow) }
                    if let ch = proposal.check {
                        ForEach(ch.issues, id: \.self) { i in Text("· " + i).font(.z(size: 12)).foregroundStyle(Z.yellow).fixedSize(horizontal: false, vertical: true) }
                        if !ch.shots.isEmpty {
                            ScrollView(.horizontal) {
                                HStack(spacing: 8) {
                                    ForEach(ch.shots, id: \.self) { path in
                                        if let img = NSImage(contentsOfFile: path) {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(height: 90)
                                                    .clipShape(RoundedRectangle(cornerRadius: 6)).overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Z.line))
                                                Text(URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent).font(.z(size: 10)).foregroundStyle(Z.faint)
                                            }
                                            .onTapGesture { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                    if let s = proposal.fullSummary {
                        MarkdownView(text: s.components(separatedBy: "```change").first ?? s, size: 12, showFrontmatter: false)
                    }
                }
                .padding(10).background(Z.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            }
            // MOD-07b: від двох зауважень — «ЗАУВАЖЕННЯ · N» і «Виправити все» одним ходом, у рядках своїх «Виправити» немає;
            // поки виправляє — зауваження сховані (рядок «Виправляю…» під кнопками).
            let notes = fixingAll ? [] : (card?.notes ?? [])
            if notes.count > 1 {
                HStack(spacing: 8) {
                    Text("ЗАУВАЖЕННЯ · \(notes.count)").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted)
                    Spacer()
                    Button("Виправити все") { model.fixAllNotes(manifest, notes: notes) }
                        .disabled(model.moduleChanging.contains(manifest.id))
                }
                .padding(.top, 4)
            }
            ForEach(notes, id: \.self) { n in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("!").font(.z(size: 12, weight: .bold)).foregroundStyle(Z.yellow)
                    Text(n).font(.z(size: 12)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    if notes.count == 1 {
                        Button("Виправити") { model.changeModule(manifest, request: n) }.disabled(model.moduleChanging.contains(manifest.id))
                    }
                }
                .padding(10)
                .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.yellow.opacity(0.35)))
            }
        }
        .padding(14)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.accent.opacity(0.45)))
    }
}


// MOD-06d
/// Жовта крапка в шапці модуля, коли вибраний для нього акаунт агента не увійшов: дані показуються, задачі агента — ні.
struct ModuleAccountDot: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var accounts = ClaudeAccountState.shared
    let manifest: ModuleManifest

    var body: some View {
        if let c = model.moduleState(manifest.id)?.agentProfile, accounts.profile(c.isEmpty ? nil : c)?.loggedIn == false {
            Circle().fill(Z.yellow).frame(width: 7, height: 7)
                .help("Акаунт агента модуля не увійшов — задачі модуля не запустяться. Налаштування модуля → «Акаунт агента».")
                .accessibilityLabel("Акаунт агента модуля не увійшов")
        }
    }
}

// MARK: - MOD-04 «Новий блок · чернетка»

@MainActor
final class BlockDraftState: ObservableObject {
    @Published var editing = false
    @Published var request = ""
    @Published var confirmDrop = false
    /// Висота вмісту блоку (90–260, як у віджета); nil — ще не поміряно.
    @Published var height: CGFloat?
}

/// MOD-04: агент написав модуль-блок (лише «Сьогодні») — на «Сьогодні» пунктирна картка з живим блоком і
/// «Додати» (увімкнути блок) / «Змінити» (запит агенту — зміна модуля, «було → стане») / «Не треба» (видалити модуль).
// MOD-04
struct NewBlockDraftCard: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    @StateObject private var ui = BlockDraftState()

    var body: some View {
        let fromChat = model.createdModule?.id == manifest.id
        let stage: ModuleCreate.Stage = fromChat ? model.moduleCreateStage : .done
        if stage == .done || stage == .fixing { card(fixing: stage == .fixing) }
    }

    private func card(fixing: Bool) -> some View {
        let report = model.moduleInstallReport(manifest)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("НОВИЙ БЛОК · ЧЕРНЕТКА").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.accentText)
                Spacer()
                if fixing { Badge(text: model.moduleCreateChecking ? "перевіряю…" : "агент виправляє", tint: Z.blue) }
            }
            ModuleWebView(manifest: manifest, file: manifest.widget ?? "widget.html", lebase: model.lebase.root,
                          folder: model.moduleSource(manifest).folder, readOnly: true,
                          onContentHeight: { v in ui.height = min(260, max(56, v)) })
                .id("draft-" + manifest.id + "\(manifest.version)")
                .frame(height: ui.height ?? 90)
                .allowsHitTesting(false)
            if let d = manifest.description, !d.isEmpty {
                Text(d).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            }
            if let b = report.blocker, !fixing {
                Text(b).font(.z(size: 12)).foregroundStyle(Z.yellow).fixedSize(horizontal: false, vertical: true)
            }
            if ui.editing {
                HStack(spacing: 6) {
                    TextField("", text: $ui.request, prompt: Text("Що змінити? «більші цифри», «рахувати робочі дні»"))
                        .textFieldStyle(ZFieldStyle()).onSubmit(send)
                    Button("Попросити") { send() }.buttonStyle(PillButtonStyle(primary: true, height: 28))
                        .disabled(ui.request.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            HStack(spacing: 6) {
                Button("Додати") {
                    model.enableNewModule(manifest, tab: false, today: true, commands: !(manifest.commands ?? []).isEmpty, menubar: false, pin: false)
                }
                .buttonStyle(PillButtonStyle(primary: true, height: 28)).disabled(fixing || !report.canEnable)
                Button("Змінити") { ui.editing.toggle() }.buttonStyle(PillButtonStyle(height: 28)).disabled(fixing)
                Button("Не треба") { ui.confirmDrop = true }.buttonStyle(PillButtonStyle(height: 28))
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .sheet(isPresented: $ui.confirmDrop) {
            ConfirmDialog(title: "Прибрати блок «\(manifest.name)»?",
                          message: "Модуль ще не увімкнений — видалю його папку з бази. Повернути можна з історії змін.",
                          confirm: "Прибрати", cancel: { ui.confirmDrop = false }) { _ in
                ui.confirmDrop = false
                model.deleteModule(manifest.id)
            }
        }
    }

    private func send() {
        let t = ui.request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        ui.request = ""; ui.editing = false
        model.changeModule(manifest, request: ModuleQuickEdit.request(t, manifest: manifest))
        model.todayModuleThread = manifest.id   // MOD-07a
        model.showToast("Агент змінює блок «\(manifest.name)» — покажу «було → стане»")
    }
}
