import SwiftUI
import ZvodCore

@MainActor
final class TodayUI: ObservableObject { @Published var blockSettings: String? }

struct TodayView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var ui = TodayUI()
    @StateObject private var focusHelp = Flag()
    @Environment(\.compactLayout) private var compact

    var body: some View {
        if model.todayEditing {
            TodayEditor()
        } else {
            // MOD-07a: зміна блоку модуля з «Сьогодні» — тред модуля праворуч (як у вкладці модуля), блок — на місці.
            HStack(spacing: 0) {
                content
                if let id = model.todayModuleThread, !compact, let m = model.modules.first(where: { $0.manifest?.id == id })?.manifest {
                    Rectangle().fill(Z.hairline).frame(width: 1)
                    ModuleThreadPanel(manifest: m, onClose: { model.todayModuleThread = nil }).frame(width: 400)
                        .transition(Motion.slide(.trailing))
                }
            }
            .animation(Motion.appear(), value: model.todayModuleThread)
        }
    }

    private var content: some View {
        let dense = model.todayLayout.compact
        let firstDay = model.isFirstDay && model.loadError == nil
        return ScrollView {
            VStack(alignment: .leading, spacing: dense ? 12 : 18) {
                if !firstDay { HStack(alignment: .bottom) {
                    if model.todayLayout.greeting {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(DateFormats.longDay.string(from: Date())).font(.z(size: 13)).foregroundStyle(Z.muted)
                            Text("Що робимо сьогодні?").font(.z(size: dense ? 22 : 28, weight: .bold))
                        }
                    }
                    Spacer()
                    // MAIN-11: нова версія — у шапці праворуч від заголовка (не блок «Сьогодні»); у компакті — рядком нижче.
                    if !compact { UpdateBlock() }
                    Button {
                        if !model.todayEditing { model.todayEditKind = model.todayLayout.active(focusOn: model.onlyFocus) }
                        withMotion { model.todayEditing.toggle() }
                    } label: { Image(systemName: model.todayEditing ? "checkmark" : "slider.horizontal.3") }
                        .buttonStyle(IconButtonStyle(active: model.todayEditing)).help(model.todayEditing ? "Готово" : "Редагувати блоки «Сьогодні»")
                        .accessibilityLabel("Редагувати блоки")
                } }
                if compact || firstDay { UpdateBlock() }
                // MAIN-01a: чипи сфер — фільтр лише «Сьогодні»; з фокусом ⌘⇧S замість них смуга фокусу.
                if model.onlyFocus { focusStrip } else if model.tasks != nil { projectChips }
                HealthBanner()
                PauseBanner(agent: model.agent, showReadOnly: false)
                ZvodkaStrip(agent: model.agent)
                if model.todayLayout.composer && !firstDay {
                    AgentComposer(state: model.todayComposer, placeholder: "Дай агенту задачу або запиши хвіст…", large: !dense,
                                  tail: model.tailsOff ? nil : { text, project in model.addTask(text, project: project) }) { text, project in
                        model.addAITask(text, project: project, from: .today)
                    }
                }
                if let err = model.loadError {
                    missing(err)
                } else if firstDay {
                    // MAIN-01d: поки не було жодного збору — пояснення замість порожніх блоків (не редагується).
                    FirstDayView()
                } else {
                    // MAIN-01e: «Вітаю знову» (база з історією на новому Mac) — один раз.
                    if model.firstRun.welcomeBack { WelcomeBackLine() }
                    // MAIN-01g: нагадування про імпорт після першого тижня — там, де був чекліст; і стани імпорту, що йде.
                    ImportRemindLine(agent: model.agent)
                    ForEach(model.newModules.filter { !ModuleCreate.isBlockDraft($0) }) { m in NewModuleCard(manifest: m) }
                    if let id = model.widgetPreview, let p = model.moduleProposals[id], let m = model.modules.first(where: { $0.manifest?.id == id })?.manifest {
                        PreviewStrip(moduleId: id, proposal: p, what: "Превʼю блоку «\(m.name)»", actions: true)
                    }
                    ForEach(model.moduleProposals.values.filter { p in !p.isTrialActive() && p.moduleId != model.widgetPreview && model.modules.contains { $0.manifest?.id == p.moduleId } }.sorted { $0.createdAt > $1.createdAt }) { p in ProposalNotice(proposal: p) }
                    Group {
                        // Блоки з .lebase/today.json: L — широка колонка, S/M — права; вузьке вікно — усе в одну.
                        let kind = model.todayLayout.active(focusOn: model.onlyFocus)
                        // SET-09 (21.11): вимкнена вбудована вкладка ховає і свій блок на «Сьогодні» (Хвости, Агент, Міти, Борда).
                        let off = Set(model.hiddenTabs.map(\.key))
                        let blocks = model.todayLayout.resolved(widgets: model.widgetModules.map(\.id), kind: kind).filter { !$0.hidden && !off.contains($0.id) }
                        let gap: CGFloat = dense ? 10 : 16
                        if compact {
                            VStack(spacing: gap) { blockDrafts; FeedbackMomentCard(); weekCards; ForEach(blocks) { b in block(b); if b.id == "agent" { LabInviteCard() } } }
                        } else {
                            // today_rules (21.11): сітка з 3 колонок, S/M/L = 1/2/3 клітинки, рядами в порядку макета.
                            // Чернетки нових блоків, момент відгуку й чекліст тижня — першими, по одній клітинці.
                            TodayGrid(spacing: gap) {
                                blockDrafts.todaySpan("S")
                                FeedbackMomentCard().todaySpan("S")
                                weekCards.todaySpan("S")
                                ForEach(blocks) { b in
                                    block(b).frame(maxWidth: .infinity, alignment: .topLeading).todaySpan(b.size)
                                    // MAIN-01j: запрошення спробувати експеримент — клітинка S одразу після «Агента».
                                    if b.id == "agent" { LabInviteCard().todaySpan("S") }
                                }
                            }
                        }
                    }
                }
            }
            .padding(dense ? EdgeInsets(top: 16, leading: 20, bottom: 20, trailing: 20) : EdgeInsets(top: 26, leading: 28, bottom: 28, trailing: 28))
            // today-layout.md «Вхід»: правий клік по порожньому місцю → «Редагувати» (меню рядків і блоків — їхні власні).
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(Color.clear.contentShape(Rectangle()).contextMenu {
                Button("Редагувати блоки «Сьогодні»") {
                    model.todayEditKind = model.todayLayout.active(focusOn: model.onlyFocus)
                    withMotion { model.todayEditing = true }
                }
            })
        }
        .onAppear { if model.onlyFocus { model.todayComposer.project = model.focusProject } }
    }

    /// MOD-04: нові модулі-блоки — чернеткою вгорі правої колонки.
    @ViewBuilder private var blockDrafts: some View {
        ForEach(model.newModules.filter(ModuleCreate.isBlockDraft)) { m in NewBlockDraftCard(manifest: m) }
    }

    /// MAIN-01e / FB-03 (1): перший тиждень — чекліст; рядок про ранню версію — поки видно чекліст.
    @ViewBuilder private var weekCards: some View {
        if FirstRun.weekVisible(model.firstRun) {
            WeekChecklistCard()
            EarlyVersionCard()
        }
    }

    @ViewBuilder private func block(_ b: TodayLayout.Block) -> some View {
        switch b.id {
        case "focus": focusCard
        case "tails": tailsCard
        case "agent":
            agentCard
            TidyCard()   // MAIN-01h «Порядок» — під «Агентом», лише коли є що запропонувати
        case "calendar": calendarCard
        case "inbox": inboxCard
        case "meetings": meetingsCard
        case "board": BoardShortCard()
        default:
            if let id = b.moduleId, let m = model.widgetModules.first(where: { $0.id == id }) { ModuleWidget(manifest: m, size: b.size) }
        }
    }

    // MARK: Фільтри

    private var projectChips: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Chip(title: "Усі", selected: model.projectFilter == nil) { model.projectFilter = nil }
                    ForEach(model.projectsPresent) { p in
                        Chip(title: model.sphereTitle(p), selected: model.projectFilter == p, dot: model.sphereColor(p)) {
                            model.projectFilter = model.projectFilter == p ? nil : p
                        }
                        .help("Лише «Сьогодні»; відкритих: \(model.openCount(for: p))")
                    }
                }
            }
            Spacer(minLength: 0)
            Text("⌘⇧S — фокус").font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize()
        }
    }

    /// MAIN-01a, «Коли ввімкнено фокус»: смуга замість чипів.
    private var focusStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(model.sphereColor(model.focusProject)).frame(width: 8, height: 8)
                Text("Фокус: \(model.sphereTitle(model.focusProject))").font(.z(size: 13, weight: .semibold))
                Spacer()
                LinkButton(title: "Зняти ⌘⇧S") { model.onlyFocus = false }
            }
            Text("уся аппка показує лише цю сферу").font(.z(size: 12)).foregroundStyle(Z.muted)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: Z.r, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Z.r, style: .continuous).strokeBorder(Z.accent.opacity(0.45)))
    }

    private func missing(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(message).font(.z(size: 14))
            Button("Вибрати папку lebase…") { SettingsView.chooseLebase(model) }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard).strokeBorder(Z.yellow.opacity(0.6)))
    }

    // MARK: Ліва колонка

    private var focusCard: some View {
        Card("Фокус · index.md", trailing: {
            HStack(spacing: 8) {
                // MAIN-01i (3): «?» — порада і «Попросити агента стиснути index.md»; сам файл не чіпаємо.
                Button { focusHelp.on.toggle() } label: { Image(systemName: "questionmark.circle").font(.z(size: 12)) }
                    .buttonStyle(.plain).foregroundStyle(Z.faint).help("Як вести фокус")
                    .popover(isPresented: $focusHelp.on, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Порада").font(.z(size: 12, weight: .semibold))
                            Text(IndexFocus.advice).font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                            LinkButton(title: "Попросити агента стиснути index.md") {
                                focusHelp.on = false
                                model.runCustom(IndexFocus.compressPrompt, from: .today)
                                model.tab = .agent
                            }
                            .fixedSize().disabled(!model.agent.isAvailable)
                            Text("Агент лише запропонує — файл зміниться після твого «так».").font(.z(size: 11)).foregroundStyle(Z.faint)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(14).frame(width: 300)
                    }
                LinkButton(title: "відкрити файл") { DocViewerController.shared.open(model.lebase.index) }
            }
        }) {
            if model.focus.isEmpty {
                Text("У index.md немає блоку «Зараз у фокусі»").font(.z(size: 13)).foregroundStyle(Z.muted)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(model.focus.enumerated()), id: \.offset) { _, line in
                        let it = IndexFocus.item(line)
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Circle().fill(Z.faint).frame(width: 4, height: 4).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 5 }
                            VStack(alignment: .leading, spacing: 2) {
                                if let l = it.label {
                                    Text(l).font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.accentText)
                                }
                                FocusLineText(text: it.text, key: line)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    /// «Зараз» без поради агента (колишнє «Горить») за налаштуваннями блоку (⚙): дедлайн на 2 дні, агент питає, «чекає» понад 3 дні, задачі AI — `BurnRule` у ядрі.
    /// Одним списком: секції в порядку файлу, всередині — за дедлайном, ліміт — через усі секції.
    private var burning: [TaskItem] {
        let rule = BurnRule(options: model.todayBlock("tails")?.options)
        let groups = model.visibleSections(todayOnly: false).compactMap { g -> [TaskItem]? in
            if rule.focusOnly, g.section.kind.project?.normalized != model.focusProject.normalized { return nil }
            return g.items
        }
        return rule.select(groups, asking: { model.threadState(model.thread(for: $0)) == .asks })
    }

    // MAIN-01f: «Зараз» — 3–5 хвостів за порадою агента (той самий список, що секція «Зараз» у Хвостах); причина — у рядку,
    // «✦ Можу» — чипи. Поради ще немає — давній «Горить» (дедлайни, питання) під тією ж назвою.
    private var tailsCard: some View {
        let picks = model.nowPicks
        let items = picks.isEmpty ? burning : picks.map(\.item)
        return Card(picks.isEmpty ? "Зараз" : "Зараз · \(picks.count) · порада агента", trailing: {
            HStack(spacing: 10) {
                if !picks.isEmpty { WhyNowButton(picks: picks) }
                LinkButton(title: "усі хвости · \(model.openCount)") { model.tab = .tails }
                    .help("Тут — за налаштуваннями блоку (⚙); решта у вкладці «Хвости»")
                Button { ui.blockSettings = "tails" } label: { Image(systemName: "gearshape").font(.z(size: 12)) }
                    .buttonStyle(.plain).foregroundStyle(Z.muted).help("Налаштування блоку")
                    .popover(isPresented: Binding(get: { ui.blockSettings == "tails" }, set: { if !$0 { ui.blockSettings = nil } })) {
                        BurnSettings().environmentObject(model)
                    }
            }
        }) {
            if items.isEmpty {
                Text("Нічого гарячого. Усі \(model.openCount) — у вкладці «Хвости».").font(.z(size: 13)).foregroundStyle(Z.muted)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    if picks.isEmpty {
                        ForEach(items) { item in BurnRow(item: item) }
                    } else {
                        ForEach(picks, id: \.item.id) { p in BurnRow(item: p.item, why: p.why, can: p.can) }
                    }
                    if model.reviewDue { ReviewDueLine() }
                }
                .onAppear { RowKeyboard.shared.setOrder(.today, items.map(\.rawLine)) }
                .onChange(of: items.map(\.rawLine)) { _, o in RowKeyboard.shared.setOrder(.today, o) }
            }
        }
    }

    // MARK: Права колонка

    // MAIN-01: блок календаря — один день: сьогодні, а у вихідні й після останньої події — наступний робочий («Понеділок, 9.11»).
    private var calendarCard: some View {
        let pick = model.calendar?.pick()
        return Card(pick.map(dayLabel) ?? "Календар", trailing: {
            // MAIN-01b: події з Календаря macOS — «з Календаря · щойно» (живий знімок EventKit, давність не рахуємо);
            // з calendar.json Збору — коли востаннє оновлено, старше доби — жовтим.
            if model.macCalendarFile != nil {
                Text("з Календаря · щойно").font(.z(size: 12)).foregroundStyle(Z.faint)
            } else if let d = model.calendar?.generatedAt {
                let stale = TodayAgent.calendarStale(d)
                Text("зі збору \(DateFormats.HHmm.string(from: d))").font(.z(size: 12))
                    .foregroundStyle(stale ? Z.yellow : Z.faint)
                    .help(stale ? "Календар оновлено \(TodayAgent.dayTime(d)) — понад добу тому" : "Календар зі збору \(TodayAgent.dayTime(d))")
            }
        }) {
            if let pick {
                VStack(alignment: .leading, spacing: 3) {
                    if let day = pick.day {
                        let events = day.events.filter { model.passesProjectFilter($0.project) }
                        if events.isEmpty {
                            Text(day.events.isEmpty ? "Подій немає." : "по цьому проєкту нічого · ще \(day.events.count)")
                                .font(.z(size: 13)).foregroundStyle(Z.muted)
                        }
                        ForEach(Array(events.enumerated()), id: \.offset) { _, e in
                            HStack(alignment: .top, spacing: 12) {
                                Text(e.time ?? "").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).frame(width: 40, alignment: .leading).padding(.top, 2)
                                Text(e.title).font(.z(size: 13))
                            }
                            .padding(.vertical, 3)
                        }
                    } else {
                        // MAIN-01b: потрібного дня немає — у calendar.json Збір пише лише сьогодні і завтра.
                        Text(model.macCalendarFile != nil ? "Подій на цей день немає." : "Розкладу на цей день ще немає — з’явиться після ранкового Збору.")
                            .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                // Без дозволу Календаря і без файлу Збору: дозвіл — найкоротший шлях (зустрічі одразу), або принесе Збір.
                VStack(alignment: .leading, spacing: 6) {
                    Text("Зустрічей ще немає. Дозволь Календар macOS — і вони будуть тут одразу; або їх принесе Збір.")
                        .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    if MacCalendarStore.shared.access == .notAsked {
                        LinkButton(title: "Дозволити Календар") { MacCalendarStore.shared.request() }.fixedSize()
                    }
                }
            }
        }
    }

    private static let weekdayDay: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.timeZone = Calendar.local.timeZone
        f.dateFormat = "EEEE, d.MM"
        return f
    }()

    /// «Сьогодні» або «Понеділок, 9.11»; примітка дня — через двокрапку.
    private func dayLabel(_ pick: CalendarPick) -> String {
        var label = "Сьогодні"
        if !pick.isToday {
            let s = Self.weekdayDay.string(from: pick.date)
            label = s.prefix(1).uppercased() + s.dropFirst()
        }
        if let n = pick.day?.note, !n.isEmpty { label += ": \(n)" }
        return label
    }

    /// Рядок блоку «Агент» (MAIN-01b): крапка, заголовок, підпис; клік — тред або вкладка «Агент».
    private struct AgentLine: Identifiable {
        let id: String
        let dot: Color
        let title: String
        let action: (() -> Void)?
        /// `nil` — живий підпис запуску (таймер), інакше — текст.
        var sub: String?
        var run: AgentRunner.ActiveRun?
        /// MAIN-01c: «×» на наведенні.
        var dismiss: (() -> Void)?
    }

    // MAIN-01b: порядок питає → працює → чекає коміту → (офлайн, ST-10) → черга → Збір; понад 4 рядки — «ще N».
    private var agentCard: some View {
        let agent = model.agent
        let working = agent.runs.filter { !$0.record.kind.isZvodka }
        let asking = model.threads.values
            .filter { t in t.pendingQuestion != nil && agent.run(forThread: t.id) == nil && !agent.queue.contains { $0.threadId == t.id } }
            .sorted { ($0.messages.last?.at ?? .distantPast) > ($1.messages.last?.at ?? .distantPast) }
        // ST-10: офлайн розмови в черзі — окремими рядками «на паузі — чекає мережу», решта — «У черзі: N».
        let paused = model.network.isOnline ? [] : agent.queue.filter { !$0.isZvodka && $0.threadId != nil }
        let queuedJobs = agent.queue.filter { j in !j.isZvodka && !paused.contains { $0.threadId == j.threadId && j.threadId != nil } }
        var lines: [AgentLine] = []
        for t in asking {
            lines.append(AgentLine(id: "ask-" + t.id, dot: Z.accent, title: "тред: " + Self.short(t.file ?? t.task),
                                   action: { model.openThread(id: t.id) }, sub: "питає: \(t.pendingQuestion?.text ?? "")"))
        }
        for run in working {
            let r = run.record
            // MAIN-01f: фонова підготовка — «готую… · N з M на сьогодні».
            if let tid = r.kind.threadId, model.prepPending.contains(tid) {
                let n = TailsPrep.today(model.prepState, now: Date(), calendar: .local).count
                lines.append(AgentLine(id: "run-" + r.id, dot: Z.green, title: "тред: " + Self.short(r.label), action: { model.openThread(id: tid) },
                                       sub: "готую… · \(n) з \(model.prepSettings.limit) на сьогодні"))
                continue
            }
            lines.append(AgentLine(id: "run-" + r.id, dot: Z.green, title: r.label, action: { openRun(r) }, sub: nil, run: run))
        }
        if let p = agent.pending {
            let title = p.run.kind.threadId.flatMap { model.threads[$0] }.map { $0.file ?? $0.task }
            lines.append(AgentLine(id: "pending", dot: Z.yellow, title: "Зміни чекають збереження", action: { model.tab = .agent },
                                   sub: TodayAgent.pendingSubtitle(threadTitle: title, label: p.run.label, files: p.changes.files.count)))
        }
        for (i, job) in paused.enumerated() {
            let t = job.threadId.flatMap { model.threads[$0] }
            lines.append(AgentLine(id: "paused-\(i)", dot: Z.yellow, title: t.map { "тред: " + Self.short($0.file ?? $0.task) } ?? job.label,
                                   action: { if let id = job.threadId { model.openThread(id: id) } else { model.tab = .agent } },
                                   sub: "на паузі — чекає мережу"))
        }
        let zvodkaBusy = agent.runs.contains { $0.record.kind.isZvodka } || agent.queue.contains(where: \.isZvodka)
        let slot = zvodkaBusy ? nil : nextZvodkaSlot
        if !queuedJobs.isEmpty {
            let labels = queuedJobs.map { j in j.threadId.flatMap { model.threads[$0] }.map { $0.file ?? $0.task } ?? j.label }
            let q = TodayAgent.queue(labels: labels, origins: queuedJobs.map { agent.origin(of: $0)?.label }, zvodkaSlot: slot)
            lines.append(AgentLine(id: "queue", dot: Z.faint, title: q.title, action: { model.tab = .agent }, sub: q.subtitle))
        }
        // MAIN-01c: щойно закінчена задача з поля — «готово · 12:53 · <відповідь>» (зелена), «не вдалося · причина» (червона);
        // клік — її розмова, і рядок зникає; × на наведенні — прибрати, не відкриваючи.
        let live = Set(agent.runs.map(\.id))
        for r in TodayAgent.recentDone(agent.history.filter { !live.contains($0.id) }, seen: model.todayDoneSeen) {
            lines.append(AgentLine(id: "done-" + r.id, dot: r.status == .success ? Z.green : r.status == .error ? Z.red : Z.faint,
                                   title: AgentConversations.title(for: r), action: { model.openAgentRun(r.id) },
                                   sub: TodayAgent.doneSubtitle(r), dismiss: { model.markDoneSeen(r.id) }))
        }
        let capped = TodayAgent.cap(lines)
        let prepared = TailsPrep.unseen(model.prepState).count
        return Card("Агент", trailing: {
            LinkButton(title: "відкрити") { model.tab = .agent }
        }) {
            VStack(alignment: .leading, spacing: 0) {
                // MAIN-01f: фонова підготовка — перший рядок, доки не переглянув.
                if prepared > 0 {
                    HStack(spacing: 10) {
                        Text("✦").foregroundStyle(Z.accentText)
                        Text("Підготував \(prepared) \(Plural.uk(prepared, "хвіст", "хвости", "хвостів"))" + (model.prepSettings.when == .meetings ? ", поки ти був на зустрічі" : ""))
                            .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        LinkButton(title: "переглянути") { model.tab = .tails }.fixedSize()
                    }
                    .padding(.horizontal, 11).padding(.vertical, 9)
                    .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .padding(.vertical, 4)
                }
                ForEach(capped.shown) { line in
                    HoverDismiss(dismiss: line.dismiss) { hovered in
                    agentRow(dot: line.dot, title: line.title, action: line.action, trailing: {
                        if hovered, let d = line.dismiss {
                            Button(action: d) { Image(systemName: "xmark").font(.z(size: 11)) }
                                .buttonStyle(IconButtonStyle()).help("Прибрати").accessibilityLabel("Прибрати")
                        }
                    }) {
                        if let run = line.run {
                            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                                Text((["працює", agent.elapsedLabel(run.record, now: ctx.date)]
                                      + [run.live.last(where: { $0.kind == .text || $0.kind == .tool })?.text].compactMap { $0 })
                                    .joined(separator: " · "))
                            }
                        } else if let s = line.sub, !s.isEmpty {
                            Text(s)
                        }
                    }
                    }
                }
                if capped.more > 0 {
                    LinkButton(title: "ще \(capped.more)") { model.tab = .agent }
                        .padding(.vertical, 6)
                }
                zvodkaRow(slotInQueue: !queuedJobs.isEmpty)
                // MAIN-01c «Після перегляду»: усе закінчене за ці години вже переглянуто.
                if TodayAgent.allDoneSeen(agent.history.filter { !live.contains($0.id) }, seen: model.todayDoneSeen) {
                    Text("✓ Усе зроблене переглянуто").font(.z(size: 12)).foregroundStyle(Z.green).padding(.top, 6)
                }
                // ST-01c: «немає Claude Code» — короткий варіант MAIN-04b у самому блоці. «Артефакт відстає» прибрано за MAIN-01a.
                if model.claudePath == nil { ClaudeMissingBanner(compact: true).padding(.top, 8) }
            }
        }
    }

    /// Наступний Збір за розкладом: «18:00», «завтра 09:00».
    private var nextZvodkaSlot: String? {
        let now = Date()
        return model.agent.schedule.nextSlot(after: now, calendar: .local).map { Self.slotLabel($0, now: now) }
    }

    /// «Збір · працює / у черзі · за розкладом 18:00»; не запущено — «Збір не запущено · останній: сьогодні 13:00 · нічого нового»
    /// і під ним «зібрати зараз» (MAIN-01b). Наступний слот — у рядку черги, якщо він є, інакше — тут.
    private func zvodkaRow(slotInQueue: Bool) -> some View {
        let agent = model.agent
        let run = agent.runs.first { $0.record.kind.isZvodka }
        let queued = agent.queue.contains(where: \.isZvodka)
        let slot = nextZvodkaSlot.map { "за розкладом " + $0 }
        let idle = run == nil && !queued
        let open: (() -> Void)? = run == nil ? nil : { model.tab = .agent }
        let summary = model.latestZvodka.flatMap { e -> String? in
            guard let ran = model.zvodka?.ranAt, let at = e.run.finishedAt ?? e.run.startedAt, abs(at.timeIntervalSince(ran)) < 6 * 3600 else { return nil }
            return e.run.summary
        }
        return VStack(alignment: .leading, spacing: 0) {
            agentRow(dot: run != nil ? Z.green : Z.faint, title: idle ? "Збір не запущено" : "Збір", action: open) {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    if idle {
                        Text(([TodayAgent.zvodkaIdleSubtitle(lastRun: model.zvodka?.ranAt, summary: summary)]
                              + (slotInQueue ? [] : [slot].compactMap { $0 })).joined(separator: " · "))
                    } else if let run {
                        Text((["працює · " + agent.elapsedLabel(run.record, now: ctx.date)] + [slot].compactMap { $0 }).joined(separator: " · "))
                    } else {
                        // MAIN-04c: звідки прийшов Збір у черзі («за розкладом 18:00», «вручну»).
                        Text(TodayAgent.zvodkaQueued(origin: agent.queue.first(where: \.isZvodka).flatMap { agent.origin(of: $0)?.label },
                                                     nextSlot: nextZvodkaSlot))
                    }
                }
            }
            if idle && agent.isAvailable {
                LinkButton(title: "зібрати зараз") { model.runZvodka() }
                    .padding(.leading, 17).padding(.bottom, 4)
            }
        }
    }

    private func agentRow<Sub: View>(dot: Color, title: String, action: (() -> Void)?, @ViewBuilder sub: () -> Sub) -> some View {
        agentRow(dot: dot, title: title, action: action, trailing: { EmptyView() }, sub: sub)
    }

    private func agentRow<Sub: View, Trail: View>(dot: Color, title: String, action: (() -> Void)?,
                                                  @ViewBuilder trailing: () -> Trail,
                                                  @ViewBuilder sub: () -> Sub) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(dot).frame(width: 7, height: 7).padding(.top, 6)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.z(size: 13, weight: .semibold)).lineLimit(1)
                sub().font(.z(size: 13)).foregroundStyle(Z.muted).lineLimit(2)
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
        .contentShape(Rectangle())
        .onTapGesture { action?() }
    }

    /// Тред — відкрити його, решта — вкладка «Агент».
    private func openRun(_ r: AgentRunRecord) {
        if let id = r.kind.threadId { model.openThread(id: id) } else { model.tab = .agent }
    }

    static func short(_ s: String) -> String { s.count > 54 ? String(s.prefix(54)) + "…" : s }

    /// MAIN-01c: рядок з «×» на наведенні — стан наведення в `Flag` (`@State` у CLT не компілюється).
    private struct HoverDismiss<Content: View>: View {
        let dismiss: (() -> Void)?
        @ViewBuilder let content: (Bool) -> Content
        @StateObject private var hover = Flag()
        var body: some View {
            content(hover.on && dismiss != nil)
                .background(hover.on && dismiss != nil ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 8))
                .onHover { hover.on = $0 }
        }
    }

    /// «18:00» сьогодні, «завтра 09:00», далі — «пн 9.11 09:00».
    static func slotLabel(_ d: Date, now: Date) -> String {
        let t = DateFormats.HHmm.string(from: d)
        if Calendar.local.isDate(d, inSameDayAs: now) { return t }
        if Calendar.local.isDateInTomorrow(d) { return "завтра \(t)" }
        return "\(DateFormats.weekdayDM.string(from: d)) \(t)"
    }

    private var inboxCard: some View {
        // Відкладені «до завтра» (Z у розборі) тут не показуються і не рахуються.
        Card(model.inboxVisible.isEmpty ? "Inbox" : "Inbox · \(model.inboxVisible.count)", trailing: {
            Button("Розібрати") { model.showInbox() }.buttonStyle(.link).disabled(model.inboxVisible.isEmpty).help("Розбір по одному: J/K, T хвіст, N нотатка, A агенту")
        }) {
            if model.visibleInbox.isEmpty {
                Text(model.inboxVisible.isEmpty ? "Порожньо — так і має бути." : "По цьому проєкту порожньо.").font(.z(size: 13)).foregroundStyle(Z.muted)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(model.visibleInbox.prefix(6)) { item in
                        Button { DocViewerController.shared.open(item.url) } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.title).font(.z(size: 13)).lineLimit(2)
                                Text([item.kind, item.project.map(model.sphereTitle), relative(item.modified)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.z(size: 12)).foregroundStyle(Z.muted)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                    if model.visibleInbox.count > 6 { Text("ще \(model.visibleInbox.count - 6)").font(.z(size: 12)).foregroundStyle(Z.muted) }
                }
            }
        }
    }

    private var meetingsCard: some View {
        Card("Останні міти", trailing: {
            LinkButton(title: "усі") { model.tab = .meetings }
        }) {
            if model.visibleMeetings.isEmpty {
                Text(model.meetings.isEmpty ? "Немає файлів у meetings/" : "Немає мітів по цьому проєкту").font(.z(size: 13)).foregroundStyle(Z.muted)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.visibleMeetings) { m in
                        Button { model.meetingsState.selectedId = m.url.path; model.tab = .meetings } label: {
                            HStack(spacing: 10) {
                                Text(shortDate(m.date)).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).frame(width: 40, alignment: .leading)
                                Text(m.title).font(.z(size: 13)).lineLimit(1)
                                Spacer()
                                if let p = m.project.map({ ProjectCode($0).normalized }) {
                                    HStack(spacing: 5) {
                                        Circle().fill(model.sphereColor(p)).frame(width: 6, height: 6)
                                        Text(model.sphereTitle(p)).font(.z(size: 11)).foregroundStyle(Z.muted).lineLimit(1)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func shortDate(_ iso: String) -> String {
        DateFormats.isoDay.date(from: iso).map(DateFormats.ddMM.string) ?? iso
    }

    private func relative(_ d: Date) -> String {
        if Calendar.local.isDateInToday(d) { return DateFormats.HHmm.string(from: d) }
        if Calendar.local.isDateInYesterday(d) { return "вчора" }
        return DateFormats.ddMM.string(from: d)
    }
}


/// Макет «Налаштування блоку»: «Зараз» (колишнє «Горить») — що показувати, максимум рядків, проєкти.
struct BurnSettings: View {
    @EnvironmentObject var model: AppModel
    /// Макет, який редагується (у режимі редагування — вибраний там); nil — активний.
    var kind: TodayLayout.Kind? = nil

    var body: some View {
        let b = model.todayBlock("tails", kind: kind)
        VStack(alignment: .leading, spacing: 12) {
            Text("Блок «Зараз»").font(.z(size: 14, weight: .bold))
            Text("ЩО ПОКАЗУВАТИ").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted)
            ForEach([("deadline", "з дедлайном на 2 дні вперед", "1"), ("asks", "агент питає / чекає на мене", "1"),
                     ("waiting", "«чекає: хто» понад 3 дні", "1"), ("ai", "задачі AI агенту", "1")], id: \.0) { key, title, d in
                SSwitch(title, isOn: Binding(get: { b?.option(key, default: d) == "1" }, set: { model.setTodayBlockOption("tails", key, $0 ? "1" : "0", kind: kind) }))
            }
            HStack(spacing: 10) {
                Text("Максимум рядків").font(.z(size: 13))
                Spacer()
                let n = BurnRule(options: b?.options).max
                Button("−") { model.setTodayBlockOption("tails", "max", "\(max(1, n - 1))", kind: kind) }
                Text("\(n)").font(.z(size: 13, weight: .semibold)).frame(minWidth: 22)
                Button("+") { model.setTodayBlockOption("tails", "max", "\(min(30, n + 1))", kind: kind) }
            }
            HStack(spacing: 10) {
                Text("Проєкти").font(.z(size: 13))
                Spacer()
                SSegmented(options: [("all", "усі"), ("focus", "фокус")], selection: Binding(
                    get: { b?.option("projects", default: "all") ?? "all" }, set: { model.setTodayBlockOption("tails", "projects", $0, kind: kind) }))
            }
            Rectangle().fill(Z.hairline).frame(height: 1)
            BlockOtherwise(title: "Зараз")
        }
        .padding(16).frame(width: 340)
    }
}

// MAIN-01f: рядок «Зараз» — галочка (600 мс на «передумав», як `TaskRow`), текст в один рядок, під ним «сфера · джерело»,
// праворуч кількість повідомлень треда, далі «працює / у черзі / агент питає» або дедлайн, «чекає: хто», AI.
// Клік — тред задачі. ST-01c: коментар — кнопка при наведенні, як у «Хвостах»; клік — поле коментаря під рядком
// (і з контекстного меню).
struct BurnRow: View {
    @EnvironmentObject var model: AppModel
    let item: TaskItem
    /// MAIN-01f: причина з поради агента — у підрядку після джерела.
    var why: String? = nil
    /// MAIN-01f «✦ Можу» — на рядку, де агент може допомогти.
    var can: [TailsAssist] = []
    @StateObject private var row = RowState()
    @StateObject private var hover = Flag()
    @FocusState private var commentFocused: Bool
    @ObservedObject private var kb = RowKeyboard.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                Button { toggleDone() } label: {
                    Image(systemName: row.pressed ? "checkmark.square.fill" : "square")
                        .font(.z(size: 16, weight: .light))
                        .foregroundStyle(row.pressed ? Z.accent : Z.faint)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                .help(row.pressed ? "Передумав — клікни ще раз" : "Закрити — рядок у «Закрито» з датою, збережу за хвилину")
                .accessibilityLabel(row.pressed ? "Скасувати: \(item.text)" : "Позначити виконаною: \(item.text)")

                VStack(alignment: .leading, spacing: 1) {
                    RichText(text: item.text, size: 14)
                        .lineLimit(1)
                        .strikethrough(row.pressed, color: Z.muted)
                        .opacity(row.pressed ? 0.55 : 1)
                    HStack(spacing: 5) {
                        if let p = item.project {
                            Circle().fill(model.sphereColor(p)).frame(width: 6, height: 6)
                            Text(model.sphereTitle(p))
                        } else if item.isAI {
                            Text("AI агенту")
                        }
                        if let s = item.sourceLabel {
                            Text("·")
                            Text(s).lineLimit(1)
                        }
                        if let why, !why.isEmpty {
                            Text("·")
                            Text(why).lineLimit(1)
                        }
                    }
                    .font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                .contentShape(Rectangle())
                .onTapGesture { model.openThread(for: item) }
                .help("Відкрити тред задачі з агентом")
                Spacer(minLength: 8)
                let refs = item.attachments
                if !refs.isEmpty { AttachmentBadge(refs: refs).padding(.top, 2) }   // MAIN-41a: як у рядку Хвостів
                if hover.on || row.commenting {
                    Button { row.commenting.toggle(); focusComment() } label: {
                        Image(systemName: "text.bubble").font(.z(size: 12)).foregroundStyle(row.commenting ? Z.accent : Z.muted)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 3)
                    .help("Коментар: допишеться « — коментар дд.мм: …» у кінець рядка")
                    .accessibilityLabel("Коментар до задачі")
                    .transition(.opacity)
                }
                trailing.padding(.top, 2)
            }
            if !can.isEmpty, !row.commenting { AssistChips(item: item, can: can).padding(.leading, 28) }
            if row.commenting {
                // MAIN-41a (21.11): мініатюри 72 × 48 над полем коментаря, ⌘V і перетягування — як у рядку Хвостів.
                VStack(alignment: .leading, spacing: 6) {
                    AttachmentStrip(draft: row.attachments)
                    HStack(spacing: 8) {
                        TextField("Коментар… (↵ — дописати, ⌘V — зображення)", text: $row.comment)
                            .textFieldStyle(ZFieldStyle())
                            .focused($commentFocused)
                            .onSubmit(submitComment)
                            .onExitCommand { row.commenting = false; row.comment = "" }
                        Button("Дописати") { submitComment() }.buttonStyle(PillButtonStyle())
                            .disabled((row.comment.trimmed.isEmpty && row.attachments.readyPaths.isEmpty) || row.attachments.isCopying)
                    }
                }
                .padding(.leading, 28)
                .attachmentDrop(row.attachments)
                .onChange(of: commentFocused) { _, on in AttachmentPaste.shared.focus(row.attachments, on) }
                .onAppear { row.attachments.hintText = { [item] in item.text } }
                .onDisappear { row.attachments.discard() }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        .background(highlighted ? Z.accent.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: Z.r, style: .continuous))
        .opacity(row.pressed ? 0.5 : 1)
        .onHover { h in withMotion(h ? Motion.appear(0.12) : Motion.disappear()) { hover.on = h } }
        // ST-21: курсор ↑↓, Space — галочка, ↵ — тред.
        .zFocusRing(RoundedRectangle(cornerRadius: Z.r, style: .continuous), on: kb.isCursor(item.rawLine, in: .today) && model.tab == .today)
        .onReceive(kb.$fired) { f in
            guard let f, f.key == item.rawLine, model.tab == .today else { return }
            if f.action == .toggle { toggleDone() } else { model.openThread(for: item) }
        }
        .contextMenu {
            Button("Коментар…") { row.commenting = true; focusComment() }
            Button("Розмова з агентом") { model.openThread(for: item) }
        }
    }

    private var highlighted: Bool { [.running, .queued].contains(model.threadState(model.thread(for: item))) }

    @ViewBuilder private var trailing: some View {
        let t = model.thread(for: item)
        let state = model.threadState(t)
        HStack(spacing: 6) {
            // MAIN-01: кількість повідомлень треда, далі — стан треда, що потребує уваги, інакше дедлайн («сьогодні», «пн»).
            if let t {
                Label("\(t.messages.count)", systemImage: "bubble.left").labelStyle(.titleAndIcon).font(.z(size: 12)).foregroundStyle(Z.muted)
            }
            if state == .running {
                Badge(text: "працює", tint: Z.blue)
            } else if state == .queued {
                Badge(text: "у черзі", tint: Z.muted)
            } else if state == .asks {
                Badge(text: "агент питає", tint: Z.accent).accessibilityLabel("Агент чекає твоєї відповіді")
            } else if model.prepRunning(item) {
                Text("готую…").font(.z(size: 11)).foregroundStyle(Z.faint)   // MAIN-01f: як у Хвостах (MAIN-02i)
            } else if let d = item.deadline {
                // MAIN-01f: «✦ підготував» до перегляду — поруч із дедлайном, як у «Зараз» у Хвостах (MAIN-02h).
                if model.prepUnseen(item) { Badge(text: "✦ підготував", tint: Z.accent) }
                Badge(text: d.label, tint: d.isOverdue ? Z.red : Z.yellow)
            } else if model.prepUnseen(item) {
                Badge(text: "✦ підготував", tint: Z.accent)
            } else if let w = item.waitingLong() {
                Badge(text: "чекає: \(w)", tint: Z.blue)
            } else if item.isAI {
                Badge(text: "AI", tint: Z.accent)
            }
        }
    }

    private func toggleDone() {
        if let w = row.pendingDone {
            w.cancel(); row.pendingDone = nil
            row.pressed = false
            return
        }
        row.pressed = true
        let it = item, m = model
        let w = DispatchWorkItem { [row] in
            row.pendingDone = nil
            withMotion(Motion.disappear(0.25)) { m.complete(it) }
        }
        row.pendingDone = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    /// Поле зʼявляється в наступному кадрі — фокус після нього.
    private func focusComment() {
        guard row.commenting else { return }
        DispatchQueue.main.async { commentFocused = true }
    }

    private func submitComment() {
        let t = row.comment.trimmed
        let images = row.attachments.readyPaths
        guard !t.isEmpty || !images.isEmpty, !row.attachments.isCopying else { return }
        model.addComment(t.isEmpty ? "зображення" : t, to: item, attachments: row.attachments.take())
        row.comment = ""
        row.commenting = false
    }
}


// MAIN-08 «Борда коротко»: мої задачі в роботі (In Progress) з усіх дошок Jira — до 5, клік — задача в Jira.
struct BoardShortCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var board = AppModel.shared.board

    var body: some View {
        let mine = board.myInProgress
        Card("Борда коротко", trailing: { LinkButton(title: "борда") { model.tab = .board } }) {
            if !board.isConnected {
                Text("Jira не підключена — Налаштування → Сфери і джерела → Jira.").font(.z(size: 13)).foregroundStyle(Z.muted)
            } else if mine.isEmpty {
                Text(board.whoami.isEmpty ? "Дізнаюсь, хто ти в Jira…" : "Немає твоїх задач у роботі.").font(.z(size: 13)).foregroundStyle(Z.muted)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(mine.prefix(5)) { i in
                        Button { if let u = URL(string: i.url) { NSWorkspace.shared.open(u) } } label: {
                            HStack(spacing: 10) {
                                Text(i.key).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).frame(width: 74, alignment: .leading)
                                Text(i.summary).font(.z(size: 13)).lineLimit(1)
                                Spacer()
                                Text(i.status).font(.z(size: 11)).foregroundStyle(Z.muted).lineLimit(1)
                            }
                            .padding(.vertical, 4).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if mine.count > 5 { Text("ще \(mine.count - 5)").font(.z(size: 12)).foregroundStyle(Z.faint) }
                }
            }
        }
        .onAppear { board.loadIfNeeded() }
    }
}

// MARK: - Сітка «Сьогодні» (today_rules, 21.11)

/// Сітка з 3 колонок: розмір блоку = скільки клітинок він займає (S/M/L = 1/2/3, `.todaySpan`). Блоки йдуть рядами в
/// порядку макета; що не влазить у ряд — з нового ряду; висота ряду — за найвищим. Той самий розклад — «Сьогодні» і редактор.
struct TodayGrid: Layout {
    var spacing: CGFloat = 16
    static let columns = 3

    private struct Placed { let index: Int; let x: CGFloat; let y: CGFloat; let width: CGFloat; let height: CGFloat }

    /// Щільне розкладання: блок стає в перший ряд, де вистачає вільних клітинок (S поруч із M заповнює діру), інакше — новий ряд.
    private func arrange(width: CGFloat, _ subviews: Subviews) -> (items: [Placed], height: CGFloat) {
        let cols = CGFloat(Self.columns)
        let cell = max(0, (width - spacing * (cols - 1)) / cols)
        var rows: [[(index: Int, span: Int, w: CGFloat, h: CGFloat)]] = []
        var hidden: [Int] = []
        for (i, v) in subviews.enumerated() {
            // Порожня картка (момент відгуку чи чекліст, коли їх не показуємо) клітинки не займає.
            let ideal = v.sizeThatFits(.unspecified)
            if ideal.width <= 0.5 && ideal.height <= 0.5 { hidden.append(i); continue }
            let span = min(max(v[TodaySpan.self], 1), Self.columns)
            let w = cell * CGFloat(span) + spacing * CGFloat(span - 1)
            let h = v.sizeThatFits(ProposedViewSize(width: w, height: nil)).height
            if let r = rows.firstIndex(where: { $0.reduce(0) { $0 + $1.span } + span <= Self.columns }) {
                rows[r].append((i, span, w, h))
            } else {
                rows.append([(i, span, w, h)])
            }
        }
        var out = hidden.map { Placed(index: $0, x: 0, y: 0, width: 0, height: 0) }
        var y: CGFloat = 0
        for row in rows {
            var x: CGFloat = 0
            for r in row { out.append(Placed(index: r.index, x: x, y: y, width: r.w, height: r.h)); x += r.w + spacing }
            y += (row.map(\.h).max() ?? 0) + spacing
        }
        return (out, max(0, y - spacing))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 900
        return CGSize(width: w, height: arrange(width: w, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for p in arrange(width: bounds.width, subviews).items {
            subviews[p.index].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), anchor: .topLeading,
                                    proposal: ProposedViewSize(width: p.width, height: p.height))
        }
    }
}

private struct TodaySpan: LayoutValueKey { static let defaultValue = 1 }

extension View {
    /// Скільки клітинок `TodayGrid` займає блок: S — 1, M — 2, L — 3.
    func todaySpan(_ size: String) -> some View { layoutValue(key: TodaySpan.self, value: size == "L" ? 3 : size == "M" ? 2 : 1) }
}


// MAIN-01i: пункт «Фокусу» — до 3 рядків з розмиттям і «ще N рядків ›»; розгорнуто — до 8, довше — «відкрити файл».
// Розгорнуте памʼятається, поки аппка працює (`FocusExpanded`), сам index.md не чіпаємо.
@MainActor
final class FocusExpanded: ObservableObject {
    static let shared = FocusExpanded()
    @Published var keys: Set<String> = []
}

@MainActor
final class FocusLineMetrics: ObservableObject {
    @Published var full: CGFloat = 0
    @Published var line: CGFloat = 0
}

struct FocusLineText: View {
    @EnvironmentObject var model: AppModel
    let text: String
    let key: String
    @ObservedObject private var expanded = FocusExpanded.shared
    @StateObject private var m = FocusLineMetrics()
    static let collapsed = 3, max = 8

    private var lines: Int { m.line > 0 ? Int((m.full / m.line).rounded()) : 0 }

    var body: some View {
        let open = expanded.keys.contains(key)
        let long = lines > Self.collapsed
        VStack(alignment: .leading, spacing: 4) {
            RichText(text: text, size: 14, color: Z.text2)
                .lineLimit(open ? Self.max : Self.collapsed)
                .mask {
                    if long && !open {
                        LinearGradient(stops: [.init(color: .black, location: 0.55), .init(color: .black.opacity(0.15), location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    } else { Color.black }
                }
                .background(alignment: .topLeading) {
                    // Повна висота й висота рядка — щоб порахувати «ще N рядків».
                    ZStack(alignment: .topLeading) {
                        RichText(text: text, size: 14, color: .clear).fixedSize(horizontal: false, vertical: true)
                            .background(GeometryReader { g in Color.clear.preference(key: FocusFullH.self, value: g.size.height) })
                        RichText(text: "X", size: 14, color: .clear).lineLimit(1)
                            .background(GeometryReader { g in Color.clear.preference(key: FocusLineH.self, value: g.size.height) })
                    }
                    .hidden().accessibilityHidden(true)
                }
                .onPreferenceChange(FocusFullH.self) { m.full = $0 }
                .onPreferenceChange(FocusLineH.self) { m.line = $0 }
            if long {
                HStack(spacing: 8) {
                    LinkButton(title: open ? "згорнути" : "ще \(lines - Self.collapsed) \(Plural.uk(lines - Self.collapsed, "рядок", "рядки", "рядків")) ›") {
                        withMotion(Motion.move) { if open { expanded.keys.remove(key) } else { expanded.keys.insert(key) } }
                    }
                    .fixedSize()
                    if open && lines > Self.max {
                        Text("розгорнуто до \(Self.max) рядків; довше — «відкрити файл»").font(.z(size: 11)).foregroundStyle(Z.faint)
                    }
                }
            }
        }
    }
}

private struct FocusFullH: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

private struct FocusLineH: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
