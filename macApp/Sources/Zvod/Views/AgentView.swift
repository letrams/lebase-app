import SwiftUI
import ZvodCore

@MainActor
final class AgentViewState: ObservableObject {
    /// Вибрана розмова; nil — автоматично (та, що працює, або найсвіжіша).
    @Published var selected: String?
    /// Поле внизу починає нову розмову.
    @Published var newConversation = false
    @Published var expandedSteps: Set<String> = []
    /// MAIN-04c: список відкладених правок розгорнуто.
    @Published var showDeferred = false
    @Published var expandedReplies: Set<String> = []
    @Published var showAllTurns: Set<String> = []
    /// ST-10a «змінити»: який рядок черги редагується і чернетка тексту.
    @Published var editingQueue: Int?
    @Published var queueDraft = ""
    /// MAIN-04e: пошук і фільтр списку, скільки рядків показано (решта — при прокрутці).
    @Published var query = ""
    @Published var filter: AgentConversationFilter = .all
    @Published var listLimit = AgentViewState.page
    /// MAIN-04e «Вибрано 3 повідомлення»: id повідомлень (`AgentConversationMessage.id`).
    @Published var picked: Set<String> = []
    @Published var showFiles = false
    /// Звідки тягнеться ⇧-клік / перетягування.
    var anchor: String?
    var dragAnchor: String?
    var dragBase: Set<String> = []
    /// Рамки повідомлень у просторі «agentTurns» — для перетягування по них.
    var frames: [String: CGRect] = [:]
    let composer = ComposerState()

    static let page = 50
    var selecting: Bool { !picked.isEmpty }
}

private struct MessageFrameKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue()) { $1 } }
}

/// Вкладка «Агент» (MAIN-04d, стани — MAIN-04e): зліва розмови (одна сесія claude = рядок з типом, пошук і фільтр),
/// по центру хронологія з живим ходом, вибором повідомлень і «Копіювати все», справа черга, ліміт і «У цій розмові».
struct AgentView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var agent: AgentRunner
    @ObservedObject private var usage = ClaudeUsageState.shared
    @StateObject private var ui = AgentViewState()
    @FocusState private var searchFocused: Bool

    // MAIN-04d
    var body: some View {
        let convs = agent.conversations
        let conv = shown(convs)
        HStack(spacing: 0) {
            sidebar(convs, selected: conv?.id).frame(width: 290)
            Rectangle().fill(Z.hairline).frame(width: 1)
            center(conv, empty: convs.isEmpty && agent.queue.isEmpty).frame(maxWidth: .infinity)
            Rectangle().fill(Z.hairline).frame(width: 1)
            rightPanel(conv).frame(width: agent.pending != nil ? 330 : 260)
        }
        .onChange(of: model.newConversationTick) { _, _ in ui.newConversation = true; ui.selected = nil }
        .onChange(of: model.agentOpenRunId) { _, _ in takeOpenRequest() }
        .onAppear { takeOpenRequest() }
        .onChange(of: conv?.id) { _, _ in ui.picked = []; ui.anchor = nil; ui.showFiles = false }
        .onChange(of: agent.runs.count) { _, _ in usage.refresh(lebase: model.lebase.root) }
        .onAppear { usage.refresh(lebase: model.lebase.root) }
    }

    /// «Готово» на «Сьогодні» → розмова з цим ходом.
    private func takeOpenRequest() {
        guard let id = model.agentOpenRunId else { return }
        model.agentOpenRunId = nil
        guard let c = agent.conversations.first(where: { $0.runs.contains { $0.id == id } }) else { return }
        ui.newConversation = false; ui.query = ""; ui.filter = .all; ui.selected = c.id
    }

    private func shown(_ convs: [AgentConversation]) -> AgentConversation? {
        if ui.newConversation { return nil }
        if let id = ui.selected, let c = convs.first(where: { $0.id == id }) { return c }
        return convs.first(where: \.isRunning) ?? convs.first
    }

    // MARK: Тип, назва, стан розмови

    private func kind(_ c: AgentConversation) -> AgentConversationKind {
        c.kind { model.threads[$0]?.file != nil }
    }

    private func isPaused(_ c: AgentConversation) -> Bool {
        c.isPaused(limited: agent.limit != nil, queueHead: agent.queue.first)
    }

    private func isNow(_ c: AgentConversation) -> Bool {
        c.isRunning || isPaused(c) || (c.asks && Calendar.local.isDateInToday(c.updatedAt))
    }

    /// Модуль, який написала розмова «Новий модуль» (папка в змінених файлах ходів).
    private func createdManifest(_ c: AgentConversation) -> ModuleManifest? {
        guard c.route == .moduleCreate, let id = ModuleCreate.createdModules(c.runs).first else { return nil }
        return model.modules.compactMap(\.manifest).first { $0.id == id }
    }

    private func displayTitle(_ c: AgentConversation) -> String {
        if let m = createdManifest(c) { return "Модуль «\(m.name)»" }
        return c.title
    }

    private func dotColor(_ c: AgentConversation) -> Color {
        if c.isRunning { return Z.green }
        if isPaused(c) { return Z.yellow }
        if c.asks { return Z.accent }
        if c.last?.status == .error { return Z.red }
        return Z.faint
    }

    // MARK: Ліва колонка — розмови

    private func sidebar(_ convs: [AgentConversation], selected: String?) -> some View {
        let filtered = AgentConversationList.filter(convs, query: ui.query, filter: ui.filter, kind: kind)
        let searching = !ui.query.trimmed.isEmpty
        let counts = searching ? AgentConversationList.counts(convs, query: ui.query, kind: kind) : [:]
        let sections = AgentConversationList.sections(filtered, isNow: isNow)
        // Решта вантажиться при прокрутці (MAIN-04e «50+ розмов»): показуємо перші `listLimit` рядків через усі групи.
        var budget = ui.listLimit
        let visible: [(AgentConversationSection, [AgentConversation])] = sections.compactMap { s in
            guard budget > 0 else { return nil }
            let rows = Array(s.conversations.prefix(budget))
            budget -= rows.count
            return (s, rows)
        }
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                // ST-03b (1): перші розмови після пояснення — один рядок, один раз.
                if FirstRun.showsFirstDataHint(model.firstRun, section: "agent", hasData: !agent.history.isEmpty) {
                    FirstDataHintLine(section: "agent", text: "Розмова = одна сесія агента: пиши в неї далі — він памʼятає контекст. «?» у рядку — агент чекає відповіді.")
                }
                HStack {
                    Text("Розмови").font(.z(size: 16, weight: .bold))
                    Spacer()
                    if let s = agent.sessionSwitch {
                        // ST-04a: «на work до 14:00 · Повернути» — поки нові запуски йдуть іншим акаунтом.
                        HStack(spacing: 6) {
                            Text(s.chip(time: DateFormats.HHmm.string(from:))).font(.z(size: 12)).foregroundStyle(Z.accentText)
                            Button("Повернути") { agent.endSessionSwitch() }.buttonStyle(.plain).font(.z(size: 12))
                                .padding(.horizontal, 8).padding(.vertical, 1).background(Z.raised, in: Capsule())
                        }
                        .padding(.leading, 10).padding(.trailing, 4).frame(height: 24)
                        .background(Z.accent.opacity(0.14), in: Capsule())
                        .help("Нові запуски йдуть іншим акаунтом, поки не скинеться ліміт основного; розпочаті розмови — на своєму")
                    }
                    Button { startNew() } label: { Text("+ Нова") }
                        .buttonStyle(PillButtonStyle(primary: ui.newConversation))
                        .disabled(!agent.isAvailable)
                        .help("Нова розмова — нова сесія claude у lebase")
                }
                searchField
                filterChips(counts: counts, searching: searching)
            }
            .padding(EdgeInsets(top: 12, leading: 12, bottom: 6, trailing: 12))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(visible, id: \.0.day) { s, rows in
                        group(s.showsCount ? "\(s.title) · \(s.conversations.count)" : s.title)
                        ForEach(rows) { convRow($0, selected: selected) }
                    }
                    // MAIN-04f «ще 38…»: посилання по центру; прокрутка до нього теж підвантажує.
                    if filtered.count > ui.listLimit {
                        LinkButton(title: "ще \(filtered.count - ui.listLimit)…") { ui.listLimit += AgentViewState.page }
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .onAppear { ui.listLimit += AgentViewState.page }
                    }
                    if filtered.isEmpty {
                        if convs.isEmpty {
                            Text("Розмов ще немає").font(.z(size: 12)).foregroundStyle(Z.muted).padding(10)
                        } else {
                            // MAIN-04f «Нічого не знайдено»: картка по центру і «Скинути пошук і фільтр».
                            VStack(spacing: 8) {
                                Text(searching ? "Нічого не знайдено за «\(ui.query.trimmed)»" : "Тут розмов немає")
                                    .font(.z(size: 13)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                                Button("Скинути пошук і фільтр") { resetSearch() }.buttonStyle(PillButtonStyle())
                            }
                            .padding(14).frame(maxWidth: .infinity)
                            .background(Z.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .padding(6)
                        }
                    }
                }
                .padding(.horizontal, 6).padding(.bottom, 8)
            }
            Rectangle().fill(Z.hairline).frame(height: 1)
            Text("Розмова = одна сесія Claude (--resume). Нові ходи — у ту саму розмову.")
                .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
                .padding(EdgeInsets(top: 8, leading: 12, bottom: 10, trailing: 12))
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Z.sidebar)
        .onChange(of: ui.query) { _, _ in ui.listLimit = AgentViewState.page }
        .onChange(of: ui.filter) { _, _ in ui.listLimit = AgentViewState.page }
    }

    // MAIN-04e «Багато розмов · пошук і фільтр»
    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.z(size: 12)).foregroundStyle(Z.faint)
            TextField("Пошук у розмовах", text: $ui.query)
                .textFieldStyle(.plain).font(.z(size: 12))
                .focused($searchFocused)
                .onExitCommand { resetSearch() }
                .accessibilityLabel("Пошук у розмовах: назви і текст ходів")
            if !ui.query.isEmpty {
                Button { ui.query = "" } label: { Image(systemName: "xmark.circle.fill").font(.z(size: 11)).foregroundStyle(Z.faint) }
                    .buttonStyle(.plain).help("Очистити пошук")
            }
        }
        .padding(.horizontal, 10).frame(height: 30)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(searchFocused ? Z.accent : Z.hairline))
    }

    private func filterChips(counts: [AgentConversationFilter: Int], searching: Bool) -> some View {
        FlowRow {
            ForEach(AgentConversationFilter.allCases, id: \.self) { f in
                let on = ui.filter == f
                let n = counts[f] ?? 0
                Button { ui.filter = f } label: {
                    Text(searching && n > 0 ? "\(f.title) · \(n)" : f.title)
                        .font(.z(size: 11))
                        .foregroundStyle(on ? Z.accentText : Z.muted)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(on ? Z.accent.opacity(0.14) : .clear, in: Capsule())
                        .overlay(Capsule().strokeBorder(on ? .clear : Z.hairline))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func resetSearch() { ui.query = ""; ui.filter = .all; searchFocused = false }

    private func startNew() {
        ui.newConversation = true; ui.selected = nil
    }

    private func group(_ title: String) -> some View {
        Text(title.uppercased()).font(.z(size: 10, weight: .bold)).tracking(0.8).foregroundStyle(Z.faint)
            .padding(EdgeInsets(top: 10, leading: 10, bottom: 2, trailing: 10))
    }

    private func convRow(_ c: AgentConversation, selected: String?) -> some View {
        let sel = c.id == selected
        let k = kind(c)
        return Button {
            ui.newConversation = false; ui.selected = c.id
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(dotColor(c)).frame(width: 7, height: 7)
                    Text(displayTitle(c)).font(.z(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    if c.isRunning, let r = c.runs.last(where: { $0.status == .running }) {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text(agent.elapsedLabel(r, now: ctx.date)).font(.z(size: 11)).foregroundStyle(Z.faint)
                        }
                    } else {
                        Text(time(c.updatedAt)).font(.z(size: 11)).foregroundStyle(Z.faint)
                    }
                }
                HStack(spacing: 6) {
                    ConversationKindBadge(kind: k)
                    secondLine(c).font(.z(size: 11)).foregroundStyle((c.asks || waitsExternal(c)) && !c.isRunning ? Z.accentText : Z.muted).lineLimit(1)
                }
                .padding(.leading, 13)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(sel ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: Z.r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Z.r, style: .continuous).strokeBorder(sel ? Z.accent : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if c.route != .chat { Button(c.route == .moduleCreate ? "Екран створення" : "Вкладка модуля") { model.openConversation(c) } }
            Button("Копіювати всю розмову") { copyAll(c) }
        }
    }

    /// Другий рядок: збіг пошуку жирним або стан — «пишу panel.html · хід 4», «питає: …», «на паузі: …», «помилка: …».
    private func secondLine(_ c: AgentConversation) -> Text {
        if case .text(let s)? = AgentConversationList.match(c, query: ui.query), !ui.query.trimmed.isEmpty {
            return Text(s.before) + Text(s.match).bold().foregroundColor(Z.text) + Text(s.after)
        }
        return Text(statusText(c))
    }

    /// MAIN-04a: остання відповідь з карткою дії назовні, яку ще не вирішили.
    private func waitsExternal(_ c: AgentConversation) -> Bool {
        guard let l = c.last, l.status == .success else { return false }
        return ExternalAction.split(l.resultText ?? "").action != nil && !ExternalHandled.contains(l.id)
    }

    private func statusText(_ c: AgentConversation) -> String {
        if c.isRunning, let r = c.runs.last(where: { $0.status == .running }) {
            let n = c.turnNumber(of: r.id) ?? c.runs.count
            let tool = agent.transcript(r).last(where: { $0.kind == .tool })?.text
            return "\(tool ?? "працює") · хід \(n)"
        }
        if isPaused(c) { return "на паузі: \(pauseShort)" }
        if c.asks, let t = c.last?.resultText, let q = ThreadQuestion.parse(t).question { return "питає: \(q.text)" }
        // MAIN-04a: остання відповідь чекає «Надіслати» в картці дії назовні.
        if waitsExternal(c), let a = ExternalAction.split(c.last?.resultText ?? "").action { return a.waitingLabel }
        if let l = c.last, l.status == .error { return "помилка: \(firstLine(l.resultText ?? "запуск упав"))" }
        if c.isZvodka, let z = model.latestZvodka?.run {
            let n = z.findings.count
            let ok = z.findings.filter { $0.status == .accepted || $0.status == .applied }.count
            if n == 0 { return "нічого нового" }
            return "\(n) \(plural(n, "знахідка", "знахідки", "знахідок"))\(ok > 0 ? " · прийнято \(ok)" : "")"
        }
        var parts: [String] = []
        if let l = c.last {
            if agent.pending?.run.id == l.id { parts.append("чекає збереження") }
            else if l.status == .success {
                let head = firstLine(ThreadQuestion.parse(ExternalAction.split(l.resultText ?? "").body).body)
                parts.append(head.isEmpty ? (c.changedFiles.isEmpty ? "готово · без змін" : "готово") : head)
            } else { parts.append(l.status.title) }
        }
        if c.runs.count > 1 { parts.append(turnsLabel(c.runs.count)) }
        return parts.joined(separator: " · ")
    }

    /// «ліміт до 15:00», «денний ліміт Lebase».
    private var pauseShort: String {
        guard let l = agent.limit else { return "" }
        if let d = l.resumesAt { return "ліміт до \(DateFormats.HHmm.string(from: d))" }
        return l.title.lowercased()
    }

    private func firstLine(_ s: String) -> String {
        let line = s.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        return line.trimmingCharacters(in: CharacterSet(charactersIn: "#*->`_ "))
    }

    // ST-04 «Порядок можна змінити»: рядок черги перетягується на інший рядок черги.
    // ST-10a офлайн: «у черзі · 1 з 2 · відправлю, коли буде мережа» і «змінити» (текст задачі) / «скасувати».
    @ViewBuilder private func queueRow(_ job: AgentJobKind, index i: Int) -> some View {
        if model.network.isOnline { onlineQueueRow(job, index: i) } else { offlineQueueRow(job, index: i) }
    }

    private func onlineQueueRow(_ job: AgentJobKind, index i: Int) -> some View {
        HStack(spacing: 10) {
            dragHandle
            VStack(alignment: .leading, spacing: 2) {
                Text(job.label).font(.z(size: 13)).lineLimit(1)
                Text(AgentJobOrigin.queueSubtitle(agent.origin(of: job), index: i)).font(.z(size: 11)).foregroundStyle(Z.muted)
            }
            Spacer(minLength: 4)
            Text("у черзі").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.faint)
            Button { agent.removeFromQueue(at: i) } label: { Image(systemName: "xmark").font(.z(size: 11)) }
                .buttonStyle(IconButtonStyle()).help("Прибрати з черги")
        }
        .queueRowChrome(index: i, agent: agent)
    }

    /// Рядок того, що працює, у черзі (MAIN-04c): не тягнеться.
    private func runningQueueRow(_ r: AgentRunner.ActiveRun) -> some View {
        HStack(spacing: 10) {
            dragHandle.opacity(0.35)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.record.label).font(.z(size: 13)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text("працює · \(agent.elapsedLabel(r.record, now: ctx.date))").font(.z(size: 11)).foregroundStyle(Z.muted)
                }
            }
            Spacer(minLength: 4)
            Text("працює").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.accentText)
        }
        .padding(.horizontal, 10).padding(.vertical, 9)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Z.hairline))
        .contentShape(Rectangle())
        .onTapGesture {
            ui.newConversation = false; agent.focusedRunId = r.id
            ui.selected = agent.conversations.first(where: { $0.runs.contains { $0.id == r.id } })?.id
        }
    }

    private var dragHandle: some View {
        Text("⋮⋮").font(.z(size: 12)).tracking(-2).foregroundStyle(Z.faint).accessibilityHidden(true)
    }

    /// MAIN-04c: «ЧЕРГА · N» згори правої колонки — що працює, потім черга (перетягування, ST-04).
    @ViewBuilder private var queueBox: some View {
        let total = agent.runs.count + agent.queue.count
        if total > 0 {
            side("Черга · \(total)") {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(agent.runs) { runningQueueRow($0) }
                    ForEach(Array(agent.queue.enumerated()), id: \.offset) { i, job in queueRow(job, index: i) }
                }
                if agent.queue.count > 1 || (!agent.runs.isEmpty && !agent.queue.isEmpty) {
                    Text("Перетягни рядок — зміниться порядок. Той, що працює, не тягнеться.")
                        .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// MAIN-04c: «↻ Поки агент працює, N твої правки чекають — застосую після його ходу».
    @ViewBuilder private var deferredRow: some View {
        let n = model.deferredCount
        if n > 0 {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .top, spacing: 10) {
                    Text("↻").font(.z(size: 11)).foregroundStyle(Z.yellow)
                    Text("Поки агент працює, \(n) \(plural(n, "твоя правка чекає", "твої правки чекають", "твоїх правок чекають")) — застосую після його ходу")
                        .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    // MAIN-04c (21.11): «показати» — які саме правки чекають.
                    LinkButton(title: ui.showDeferred ? "сховати" : "показати") { withMotion { ui.showDeferred.toggle() } }.fixedSize()
                }
                if ui.showDeferred {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(Array(model.deferredLabels.enumerated()), id: \.offset) { _, l in
                            Text("· " + l).font(.z(size: 12)).foregroundStyle(Z.text2).lineLimit(1)
                        }
                    }
                    .padding(.leading, 21)
                    .transition(Motion.rise())
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.yellow.opacity(0.35)))
        }
    }

    private func offlineQueueRow(_ job: AgentJobKind, index i: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if ui.editingQueue == i {
                // ST-10b: поле на місці назви, ↵ зберігає, Esc скасовує; задача лишається на своєму місці в черзі.
                HStack(spacing: 10) {
                    TextField("Текст задачі", text: $ui.queueDraft)
                        .textFieldStyle(ZFieldStyle())
                        .onSubmit { saveQueueEdit(i) }
                        .onExitCommand { ui.editingQueue = nil }
                    LinkButton(title: "зберегти ↵") { saveQueueEdit(i) }.fixedSize()
                    Button("скасувати Esc") { ui.editingQueue = nil }.buttonStyle(.plain).font(.z(size: 12)).foregroundStyle(Z.faint).fixedSize()
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Z.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Z.accent, lineWidth: 2))
            } else {
                Text(job.label).font(.z(size: 13, weight: .semibold)).lineLimit(2)
                HStack(spacing: 10) {
                    Text("у черзі · \(i + 1) з \(agent.queue.count) · відправлю, коли буде мережа")
                        .font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    if let text = job.editableText {
                        LinkButton(title: "змінити") { ui.queueDraft = text; ui.editingQueue = i }
                    }
                    Button("скасувати") { agent.removeFromQueue(at: i) }
                        .buttonStyle(.plain).font(.z(size: 12)).foregroundStyle(Z.muted).help("Прибрати з черги")
                }
            }
        }
        .queueRowChrome(index: i, agent: agent)
    }

    private func saveQueueEdit(_ i: Int) {
        agent.replaceInQueue(at: i, text: ui.queueDraft)
        ui.editingQueue = nil
    }

    fileprivate static let queueDragPrefix = "lebase-queue:"

    // MARK: Центр — хронологія

    private func center(_ conv: AgentConversation?, empty: Bool) -> some View {
        VStack(spacing: 0) {
            centerHeader(conv)
            Rectangle().fill(Z.hairline).frame(height: 1)
            if let e = agent.lastError { errorBox(e).padding(.horizontal, 16).padding(.top, 8) }
            if !agent.isAvailable {
                ClaudeMissingBanner().padding(.horizontal, 16).padding(.top, 8)
            }
            if let c = conv, c.route != .chat { moduleCard(c).padding(EdgeInsets(top: 12, leading: 16, bottom: 0, trailing: 16)) }
            if let c = conv, ui.selecting { selectionBar(c).padding(EdgeInsets(top: 8, leading: 16, bottom: 0, trailing: 16)) }
            if conv == nil, empty, !ui.newConversation {
                emptyState.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                turns(conv)
            }
            VStack(spacing: 8) {
                if let c = conv, c.asks, !c.isRunning, let t = c.last?.resultText, let q = ThreadQuestion.parse(t).question {
                    questionCard(q, conv: c)
                }
                PauseBanner(agent: agent)
                composer(conv)
            }
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 14, trailing: 16))
        }
    }

    // MAIN-04e «Порожньо»
    // ST-03a: розмов ще не було — пояснення, стан агента і чипи-підказки.
    private var emptyState: some View {
        AgentIntroEmpty(newConversation: { startNew() }).padding(20)
    }

    private func centerHeader(_ conv: AgentConversation?) -> some View {
        HStack(spacing: 8) {
            Text(conv.map(displayTitle) ?? "Нова розмова").font(.z(size: 15, weight: .bold)).lineLimit(1)
            if let c = conv { ConversationKindBadge(kind: kind(c)) }
            if let tid = conv?.threadId {
                LinkButton(title: model.threads[tid]?.file != nil ? "файл ↗" : "хвіст ↗") { model.openThread(id: tid) }
                    .help("Та сама розмова — у треді хвоста")
            }
            Spacer()
            if let c = conv { CopyConversationButton { copyAll(c) } }
            if let c = conv, c.isRunning, let r = c.runs.last(where: { $0.status == .running }) {
                Button("Зупинити") { agent.stop(r.id) }.buttonStyle(PillButtonStyle())
            } else if conv?.isZvodka == true || conv == nil {
                Button("Зібрати зараз") { model.runZvodka() }.buttonStyle(PillButtonStyle()).disabled(!agent.isAvailable)
                if conv == nil, !model.inbox.isEmpty {
                    Button("Розібрати inbox") { model.runInbox() }.buttonStyle(PillButtonStyle()).disabled(!agent.isAvailable)
                }
            }
        }
        .padding(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))
    }

    /// MAIN-04d: розмова «Новий модуль» — кроки створення і «Екран створення»; зміна модуля — шлях у вкладку модуля.
    @ViewBuilder private func moduleCard(_ c: AgentConversation) -> some View {
        let created = createdManifest(c)
        let isCreate = c.route == .moduleCreate
        HStack(spacing: 12) {
            Image(systemName: "square.grid.2x2").font(.z(size: 15)).foregroundStyle(Z.accentText)
                .frame(width: 34, height: 34)
                .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                if isCreate {
                    Text(created.map { "Новий модуль «\($0.name)»" } ?? c.title).font(.z(size: 13, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 4) {
                        ForEach(moduleSteps(c, created: created), id: \.title) { stepChip($0) }
                    }
                } else {
                    // MAIN-04f «Зміна модуля «Спринт» · v5 → v6» і один рядок, що змінилось.
                    let change = changeCard(c)
                    Text(change.title).font(.z(size: 13, weight: .semibold)).lineLimit(1)
                    if let line = change.line { Text(line).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1) }
                }
            }
            Spacer(minLength: 8)
            Button(isCreate ? "Екран створення" : "Відкрити модуль") { model.openConversation(c) }
                .buttonStyle(PillButtonStyle())
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.hairline))
    }

    private func changeCard(_ c: AgentConversation) -> (title: String, line: String?) {
        guard case .moduleChange(let id) = c.route else { return (c.title, nil) }
        let manifest = model.modules.first { $0.folder == id }?.manifest
        let proposal = model.moduleProposals[id]
        let name = manifest?.name ?? c.title.replacingOccurrences(of: "Зміна модуля ", with: "").trimmingCharacters(in: CharacterSet(charactersIn: "«»"))
        let lastReply = c.runs.last(where: { $0.status == .success || $0.status == .question })?.resultText
        let request = c.runs.first.map { AgentConversations.myText($0.kind) }
        return (ModuleChangeCard.title(name: name, proposal: proposal, version: manifest?.version),
                ModuleChangeCard.line(proposal: proposal, lastReply: lastReply, request: request))
    }

    private func moduleSteps(_ c: AgentConversation, created: ModuleManifest?) -> [ModuleCreate.Step] {
        let written = !ModuleCreate.createdModules(c.runs).isEmpty
        let data = c.runs.contains { ModuleChat.parse($0.resultText ?? "").data != nil }
        return ModuleCreate.steps(planned: c.runs.contains { $0.status == .success || $0.status == .question },
                                  data: data, written: written, checked: written && !c.isRunning,
                                  enabled: created.flatMap { model.moduleState($0.id)?.enabled } == true)
    }

    private func stepChip(_ s: ModuleCreate.Step) -> some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return Text(s.state == .done ? "\(s.title) ✓" : s.title)
            .font(.z(size: 10))
            .foregroundStyle(s.state == .done ? Z.green : s.state == .current ? Z.accentText : Z.faint)
            .padding(.horizontal, 6).padding(.vertical, 1)
            .background(s.state == .done ? Z.green.opacity(0.12) : s.state == .current ? Z.accent.opacity(0.14) : .clear, in: shape)
            .overlay(shape.strokeBorder(s.state == .todo ? Z.hairline : .clear))
    }

    private func turns(_ conv: AgentConversation?) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let c = conv {
                        let all = c.runs
                        let showAll = ui.showAllTurns.contains(c.id) || all.count <= 3
                        let visible = showAll ? all : Array(all.suffix(2))
                        let order = AgentConversationList.messages(visible, steps: stepTexts).map(\.id)
                        if !showAll {
                            Button { ui.showAllTurns.insert(c.id) } label: {
                                Text("раніше: \(turnsLabel(all.count - visible.count)) · ").foregroundStyle(Z.faint)
                                    + Text("показати").foregroundStyle(Z.accentText)
                            }
                            .buttonStyle(.plain).font(.z(size: 11))
                            .frame(maxWidth: .infinity)
                        }
                        ForEach(visible) { r in turn(r, conv: c, order: order).id(r.id) }
                        Color.clear.frame(height: 1).id("end")
                    } else {
                        Text("Опиши завдання внизу — агент працює в lebase (cwd \(model.lebase.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))). Зміни — однією версією в історії після ходу.")
                            .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(EdgeInsets(top: 14, leading: 16, bottom: 16, trailing: 16))
                .coordinateSpace(name: "agentTurns")
                .onPreferenceChange(MessageFrameKey.self) { ui.frames = $0 }
                .overlay { if ui.selecting, let c = conv { dragCatcher(conv: c) } }
            }
            .copyOnSelect { model.showToast("Скопійовано") }
            .contextMenu { if let c = conv { Button("Копіювати всю розмову") { copyAll(c) } } }
            .onAppear { proxy.scrollTo("end", anchor: .bottom) }
            .onChange(of: conv?.id) { _, _ in DispatchQueue.main.async { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: conv?.runs.count) { _, _ in DispatchQueue.main.async { proxy.scrollTo("end", anchor: .bottom) } }
            .onChange(of: conv.flatMap { c in c.isRunning ? agent.transcript(c.runs.last!).count : nil }) { _, _ in
                proxy.scrollTo("end", anchor: .bottom)
            }
        }
    }

    /// Кроки ходу текстом — для повідомлення «Хід N · M кроків» при виборі і «Копіювати все».
    private func stepTexts(_ r: AgentRunRecord) -> [String] {
        agent.transcript(r).filter { $0.kind == .tool || $0.kind == .toolError }.map(\.text)
    }

    @ViewBuilder private func turn(_ r: AgentRunRecord, conv: AgentConversation, order: [String]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            selectable(r.id + ":me", order: order, conv: conv) { myBubble(AgentConversations.myText(r.kind), at: r.startedAt) }
            // ST-30 (6): наприкінці живі кроки згортаються в «▸ N кроків» (висота анімується), відповідь зʼявляється.
            if r.status == .running {
                liveTurn(r, conv: conv, order: order).transition(.opacity)
            } else {
                selectable(r.id + ":steps", order: order, conv: conv) { steps(r) }.transition(Motion.rise())
                reply(r, conv: conv, order: order).transition(Motion.rise())
            }
        }
        .animation(Motion.move, value: r.status == .running)
    }

    // MARK: Вибір повідомлень (MAIN-04e «Виділення і копіювання»)

    /// Повідомлення, яке можна вибрати: ⇧-клік або «Вибрати повідомлення» в меню — вибір; у режимі вибору — прапорець зліва.
    @ViewBuilder private func selectable<V: View>(_ id: String, order: [String], conv: AgentConversation,
                                                   @ViewBuilder _ content: () -> V) -> some View {
        if order.contains(id) {
            let on = ui.picked.contains(id)
            HStack(alignment: .top, spacing: 8) {
                if ui.selecting {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(on ? Z.blue : .clear)
                        .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(on ? .clear : Z.faint, lineWidth: 1.5))
                        .overlay { if on { Image(systemName: "checkmark").font(.z(size: 8, weight: .bold)).foregroundStyle(Z.window) } }
                        .frame(width: 14, height: 14).padding(.top, 2)
                        .accessibilityLabel(on ? "Вибрано" : "Не вибрано")
                }
                content()
            }
            .padding(ui.selecting ? 6 : 0)
            .background(on ? Z.blue.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .background(GeometryReader { g in
                Color.clear.preference(key: MessageFrameKey.self, value: [id: g.frame(in: .named("agentTurns"))])
            })
            .simultaneousGesture(TapGesture().modifiers(.shift).onEnded { pick(id, extend: true, order: order) })
            .contextMenu {
                Button(on ? "Зняти вибір" : "Вибрати повідомлення") { pick(id, extend: false, order: order) }
                Button("Копіювати повідомлення") { copyMessages([id], conv: conv) }
                Button("Копіювати всю розмову") { copyAll(conv) }
            }
        } else {
            content()
        }
    }

    private func pick(_ id: String, extend: Bool, order: [String]) {
        if extend, let a = ui.anchor, ui.selecting {
            ui.picked.formUnion(AgentConversationList.range(from: a, to: id, in: order))
        } else if ui.picked.contains(id) {
            ui.picked.remove(id)
        } else {
            ui.picked.insert(id)
        }
        ui.anchor = id
    }

    private func hit(_ p: CGPoint) -> String? {
        ui.frames.first { p.y >= $0.value.minY && p.y <= $0.value.maxY }?.key
    }

    /// У режимі вибору клік — вибрати/зняти, ⇧-клік — діапазон, перетягування по повідомленнях — діапазон від першого.
    private func dragCatcher(conv: AgentConversation) -> some View {
        let order = AgentConversationList.messages(conv.runs, steps: stepTexts).map(\.id)
        return Color.clear.contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("agentTurns"))
                .onChanged { v in
                    guard hypot(v.translation.width, v.translation.height) > 4 else { return }
                    if ui.dragAnchor == nil { ui.dragAnchor = hit(v.startLocation); ui.dragBase = ui.picked }
                    guard let a = ui.dragAnchor, let b = hit(v.location) else { return }
                    ui.picked = ui.dragBase.union(AgentConversationList.range(from: a, to: b, in: order))
                    ui.anchor = b
                }
                .onEnded { v in
                    defer { ui.dragAnchor = nil }
                    guard hypot(v.translation.width, v.translation.height) <= 4, let id = hit(v.location) else { return }
                    pick(id, extend: NSEvent.modifierFlags.contains(.shift), order: order)
                })
    }

    private func selectionBar(_ c: AgentConversation) -> some View {
        let n = ui.picked.count
        return HStack(spacing: 8) {
            Text("Вибрано \(n) \(plural(n, "повідомлення", "повідомлення", "повідомлень"))").font(.z(size: 12, weight: .bold))
            Spacer()
            Button("Копіювати") { copyMessages(ui.picked, conv: c) }
                .buttonStyle(PillButtonStyle(primary: true))
                .keyboardShortcut("c", modifiers: .command)
                .help("Вибране — Markdown у буфер (⌘C)")
            Button("Скасувати") { ui.picked = []; ui.anchor = nil }
                .buttonStyle(.plain).font(.z(size: 12)).foregroundStyle(Z.accentText)
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .transition(Motion.rise())
    }

    private func copyMessages(_ ids: Set<String>, conv c: AgentConversation) {
        let msgs = AgentConversationList.messages(c.runs, steps: stepTexts).filter { ids.contains($0.id) }
        guard !msgs.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(AgentConversationList.markdown(msgs), forType: .string)
        model.showToast(msgs.count == 1 ? "Повідомлення скопійовано" : "Скопійовано \(msgs.count) \(plural(msgs.count, "повідомлення", "повідомлення", "повідомлень"))")
        ui.picked = []; ui.anchor = nil
    }

    // MARK: Хід

    private func myBubble(_ text: String, at: Date) -> some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 4, topTrailingRadius: 16)
        // MAIN-41a (21.11): зображення повідомлення — мініатюри 120 px у бульбашці, як у треді; клік — повний розмір.
        let refs = Attachments.refs(in: text)
        let body = refs.isEmpty ? text : Attachments.stripping(text)
        return VStack(alignment: .trailing, spacing: 3) {
            VStack(alignment: .leading, spacing: 6) {
                RichText(text: body.count > 600 ? String(body.prefix(600)) + "…" : body, size: 13, color: Z.text)
                if !refs.isEmpty { AttachmentGallery(refs: refs) }
            }
                .padding(EdgeInsets(top: 9, leading: 13, bottom: 9, trailing: 13))
                .background(Z.raised, in: shape)
                .overlay(shape.strokeBorder(Z.line))
            Text(time(at)).font(.z(size: 11)).foregroundStyle(Z.faint)
        }
        .frame(maxWidth: 520, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
    }

    /// MAIN-04d «Хід 4 · 0:38 · зараз робить · 3 кроки · Зупинити»: що агент пише зараз, і кроки — ✓ зроблені, коло — поточний.
    @ViewBuilder private func liveTurn(_ r: AgentRunRecord, conv: AgentConversation, order: [String]) -> some View {
        let lines = agent.transcript(r)
        let toolLines = lines.filter { $0.kind == .tool || $0.kind == .toolError || $0.kind == .error }
        let currentId = lines.last(where: { $0.kind == .tool })?.id
        let n = conv.turnNumber(of: r.id) ?? conv.runs.count
        if let t = lines.last(where: { $0.kind == .text })?.text {
            Text(t).font(.z(size: 13)).foregroundStyle(Z.text2).lineLimit(6).fixedSize(horizontal: false, vertical: true)
        }
        selectable(r.id + ":steps", order: order, conv: conv) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3, style: .continuous).fill(Z.green).frame(width: 7, height: 7)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("Хід \(n) · \(agent.elapsedLabel(r, now: ctx.date))").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.text)
                    }
                    Text("зараз робить")
                    Spacer(minLength: 4)
                    Text(stepsLabel(toolLines.filter { $0.kind == .tool }.count))
                    LinkButton(title: "Зупинити") { agent.stop(r.id) }
                }
                .font(.z(size: 11)).foregroundStyle(Z.muted)
                if toolLines.isEmpty {
                    Text("агент починає…").font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.faint)
                }
                // ST-30 (6): кроки зʼявляються по одному — opacity + зсув 4 pt.
                ForEach(toolLines.suffix(12)) { line in
                    Group {
                        if line.id == currentId {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                ProgressView().controlSize(.mini).frame(width: 11, height: 11)
                                Text(line.text).foregroundStyle(Z.text).lineLimit(2)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        } else {
                            AgentStepLine(line: line)
                        }
                    }
                    .transition(Motion.rise())
                }
                .font(.z(size: 12, design: .monospaced))
            }
            .animation(Motion.appear(), value: toolLines.count)
            .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Z.well, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.hairline))
        }
    }

    /// Завершений хід: «▸ N кроків · час», розгортається.
    @ViewBuilder private func steps(_ r: AgentRunRecord) -> some View {
        let lines = agent.transcript(r).filter { $0.kind != .text }
        let tools = lines.filter { $0.kind == .tool || $0.kind == .toolError }.count
        let open = ui.expandedSteps.contains(r.id)
        if tools > 0 {
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    withMotion(Motion.move) { if open { ui.expandedSteps.remove(r.id) } else { ui.expandedSteps.insert(r.id) } }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.z(size: 9, weight: .bold))
                        Text("\(stepsLabel(tools))\(r.durationLabel.map { " · \($0)" } ?? "")")
                    }
                    .font(.z(size: 12)).foregroundStyle(Z.muted)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if open {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(lines.suffix(200)) { AgentStepLine(line: $0) }
                    }
                    .font(.z(size: 12, design: .monospaced))
                    .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Z.well, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Z.hairline))
                    .transition(Motion.rise())
                }
            }
        }
    }

    @ViewBuilder private func reply(_ r: AgentRunRecord, conv: AgentConversation, order: [String]) -> some View {
        let text = r.resultText?.trimmed ?? ""
        let isLast = conv.runs.last?.id == r.id
        if r.status == .error || r.status == .stopped {
            selectable(r.id + ":error", order: order, conv: conv) {
                if r.status == .error, isLast, isPaused(conv) {
                    pauseRow
                } else if r.status == .error {
                    errorRow(r, text: text, conv: conv, isLast: isLast)
                } else {
                    Text(text.isEmpty ? "Зупинено." : text)
                        .font(.z(size: 13)).foregroundStyle(Z.muted)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .padding(EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Z.muted.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                if !text.isEmpty {
                    selectable(r.id + ":agent", order: order, conv: conv) { replyBody(r, text: text) }
                    let ext = ExternalAction.split(text)
                    if let a = ext.action, !ExternalHandled.contains(r.id), isLast {
                        ExternalActionCard(action: a,
                                           onSend: { ExternalTouchID.confirm(a) { ExternalHandled.insert(r.id); AppModel.shared.agent.approve(a); send(a.confirmPrompt, conv: conv) } },
                                           onEdit: { ExternalHandled.insert(r.id); ui.composer.text = a.draft },
                                           onCancel: { ExternalHandled.insert(r.id) })
                    }
                    // MAIN-40: «зроби хвостом» — та сама картка, що в треді.
                    let proposed = TaskProposal.split(ext.body).tasks
                    if !proposed.isEmpty {
                        TaskProposalCard(key: "task:" + r.id, tasks: proposed,
                                         project: { if case .task(_, let p?) = r.kind { return ProjectCode(p) }; return model.focusProject }(),
                                         thread: conv.id, threadTitle: conv.title, active: isLast)
                    }
                }
                Text(replyMeta(r)).font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            .frame(maxWidth: 640, alignment: .leading)
        }
    }

    @ViewBuilder private func replyBody(_ r: AgentRunRecord, text: String) -> some View {
        let ext = ExternalAction.split(text)
        let body = ThreadQuestion.parse(TaskProposal.split(ext.body).body).body
        let doc = MarkdownDoc.parse(body)
        let split = ReplySummary.split(doc)
        let long = doc.blocks.count > 4 || body.count > 700
        let open = ui.expandedReplies.contains(r.id)
        VStack(alignment: .leading, spacing: 6) {
            if split.hasLead {
                summaryBlock(split.lead)
                if !split.rest.isEmpty, open || !long {
                    MarkdownView(doc: MarkdownDoc(frontmatter: [], blocks: split.rest), base: model.lebase.root, size: 13)
                }
                if !split.leftover.isEmpty {
                    MarkdownView(doc: MarkdownDoc(frontmatter: [], blocks: split.leftover), base: model.lebase.root, size: 13)
                        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
            } else {
                MarkdownView(doc: doc, base: model.lebase.root, size: 13)
            }
            if long, !(split.hasLead && split.rest.isEmpty) {
                Button(open ? "згорнути" : "розгорнути повністю") {
                    if open { ui.expandedReplies.remove(r.id) } else { ui.expandedReplies.insert(r.id) }
                }
                .buttonStyle(.plain).foregroundStyle(Z.accentText).font(.z(size: 12))
            }
        }
    }

    // MAIN-04e «Помилка»: у самій розмові, останнім повідомленням; наступний хід — у ту саму сесію.
    private func errorRow(_ r: AgentRunRecord, text: String, conv: AgentConversation, isLast: Bool) -> some View {
        let n = conv.turnNumber(of: r.id) ?? 1
        let first = firstLine(text)
        return HStack(spacing: 10) {
            Text("●").font(.z(size: 11)).foregroundStyle(Z.red)
            VStack(alignment: .leading, spacing: 2) {
                Text("Хід \(n) обірвався\(first.isEmpty ? "" : ": \(first)")")
                    .font(.z(size: 13)).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    .help(text)
                // ST-02: хід упав, а файли вже змінив — сказати прямо, поруч «Відкинути зміни».
                if isLast, agent.pending != nil {
                    Text("Змінені файли лишились незбереженими.").font(.z(size: 12)).foregroundStyle(Z.muted)
                }
            }
            Spacer(minLength: 4)
            Button("Повторити") { agent.enqueue(AgentConversationList.retryJob(for: r, in: conv), from: .retry) }
                .buttonStyle(PillButtonStyle())
                .disabled(conv.isRunning)
                .help("Той самий хід ще раз — у ту саму сесію")
            if isLast, agent.pending != nil {
                Button("Відкинути зміни") { agent.discardPending() }.buttonStyle(PillButtonStyle())
            }
            LinkButton(title: "лог") { NSWorkspace.shared.open(AgentRuns.fileURL(for: r, lebase: model.lebase.root)) }
            // ST-02: «Надіслати розробнику» — остання дія, не лише в контекстному меню.
            LinkButton(title: "надіслати розробнику") {
                FeedbackWindow.show(prefill: FeedbackIssue.runFailure(label: r.label, logPath: ".lebase/runs/\(r.id).jsonl", text: text), kind: .bug)
            }
        }
        .padding(EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.red.opacity(0.35)))
        .contextMenu {
            Button("Копіювати текст помилки") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string) }
            Button("Надіслати розробнику") {
                FeedbackWindow.show(prefill: FeedbackIssue.runFailure(label: r.label, logPath: ".lebase/runs/\(r.id).jsonl", text: text), kind: .bug)
            }
        }
    }

    // MAIN-04e «Ліміт · пауза»: те саме, що PauseBanner, коротко — у розмові, чий хід стоїть на голові черги.
    private var pauseRow: some View {
        let auto = agent.limit?.resumesAt != nil
        let alts = agent.headProfileAlternatives
        return HStack(spacing: 10) {
            Text("⏸").font(.z(size: 11)).foregroundStyle(Z.yellow)
            Text("На паузі: \(pauseShort.isEmpty ? "агент чекає" : pauseShort).\(auto ? " Хід продовжиться сам." : "")")
                .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if case .usage? = agent.limit {
                if alts.isEmpty {
                    LinkButton(title: "Інший профіль…") { SettingsOpener.open(section: .agent, anchor: "agentMore") }
                } else {
                    Menu {
                        ForEach(Array(alts.prefix(3).enumerated()), id: \.offset) { _, dir in
                            Button(AgentProfileRoute.shortName(dir)) { agent.runHead(onProfile: dir) }
                        }
                        Divider()
                        Button("Профілі — Налаштування → Агент") { SettingsOpener.open(section: .agent, anchor: "agentMore") }
                    } label: { Text("Інший профіль…").font(.z(size: 12)).foregroundStyle(Z.accentText) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                }
            }
        }
        .padding(EdgeInsets(top: 9, leading: 12, bottom: 9, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.yellow.opacity(0.35)))
    }

    private func summaryBlock(_ blocks: [MarkdownDoc.Block]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ПІДСУМОК").font(.z(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(Z.accentText)
            MarkdownView(doc: MarkdownDoc(frontmatter: [], blocks: blocks), base: model.lebase.root, size: 13)
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.accent.opacity(0.45)))
    }

    private func replyMeta(_ r: AgentRunRecord) -> String {
        var parts = ["агент · \(time(r.endedAt ?? r.startedAt))"]
        if let c = r.costUSD { parts.append(String(format: "$%.2f", c)) }
        if agent.pending?.run.id == r.id { parts.append("чекає збереження") }
        else if let sha = r.committed { parts.append("синхр. \(r.changedFiles.count) \(filesWord(r.changedFiles.count)) · \(sha)") }
        else if r.status == .success, r.changedFiles.isEmpty { parts.append("без змін") }
        return parts.joined(separator: " · ")
    }

    // MAIN-04e «Чекає відповіді»
    private func questionCard(_ q: ThreadQuestion, conv: AgentConversation) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(q.text).font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
            if !q.options.isEmpty {
                FlowRow {
                    ForEach(Array(q.options.enumerated()), id: \.offset) { i, o in
                        Button(o) { send(o, conv: conv) }.buttonStyle(PillButtonStyle(primary: i == 0))
                    }
                }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.accent.opacity(0.4)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Агент питає: \(q.text)")
    }

    private func composer(_ conv: AgentConversation?) -> some View {
        var actions: [ComposerAction] = []
        if let c = conv, c.session != nil {
            actions.append(ComposerAction(title: "Продовжуй", icon: "arrow.right", text: "Продовжуй"))
            actions.append(ComposerAction(title: "Що вже готово?", icon: "checklist", text: "Що вже готово? Коротко: що зроблено і що лишилось."))
            if let tid = c.threadId, model.threads[tid]?.file == nil {
                actions.append(ComposerAction(title: "Підсумуй у хвіст", icon: "text.append",
                    text: "Підсумуй у рядок задачі: допиши до цього рядка в tasks.md « — AI \(DateFormats.ddMM.string(from: Date())): <що зроблено, що блокує>» одним рядком; позначку <!-- t:… --> не прибирай."))
            }
        }
        // Тред і зміна модуля не приймають другого повідомлення, поки агент відповідає; решта — стає в чергу.
        let blocked: Bool = {
            guard let c = conv, c.isRunning else { return false }
            if c.threadId != nil { return true }
            if case .moduleChange = c.route { return true }
            return false
        }()
        let placeholder: String = {
            // MAIN-04b: без Claude Code поле лишається — задача стане в чергу.
            if !agent.isAvailable { return "Агент недоступний — напиши, і задача стане в чергу" }
            guard let c = conv else { return agent.isRunning ? "Нова розмова — стане в чергу…" : "Дай агенту задачу…" }
            if c.isRunning { return blocked ? "Агент відповідає — дочекайся кінця ходу" : "Поки агент працює, повідомлення стане в чергу — ↵" }
            if c.asks { return "Відповідь агенту — та сама сесія…" }
            if c.isZvodka { return "Спитай про збір — та сама сесія…" }
            return c.session != nil ? "Напиши агенту — та сама сесія…" : "Дай агенту задачу…"
        }()
        let highlight = conv.map { $0.asks && !$0.isRunning } ?? false
        return AgentComposer(state: ui.composer, placeholder: placeholder, showProject: false, actions: actions,
                             busy: blocked) { text, _ in
            send(text, conv: conv)
        }
        // MAIN-04e «Чекає відповіді»: поле внизу підсвічене.
        .overlay(alignment: .bottom) {
            if highlight {
                Capsule().strokeBorder(Z.accent.opacity(0.7), lineWidth: 1.5).frame(height: 46).allowsHitTesting(false)
            }
        }
    }

    private func send(_ text: String, conv: AgentConversation?) {
        let t = text.trimmed
        guard !t.isEmpty else { return }
        if let c = conv, let tid = c.threadId {
            model.sendToThread(id: tid, text: t, from: .agentTab)
        } else if let c = conv, c.route == .moduleCreate, model.restoreModuleCreation(c) {
            model.sendModuleCreate(t)
        } else if let c = conv, case .moduleChange(let id) = c.route,
                  let m = model.modules.compactMap(\.manifest).first(where: { $0.id == id }) {
            model.changeModule(m, request: t)
        } else if let c = conv, let r = c.runs.last(where: { $0.sessionId != nil }) {
            agent.reply(t, to: r)
        } else {
            model.runCustom(t, from: .agentTab)
            ui.newConversation = false
            ui.selected = nil
        }
        ui.composer.text = ""
    }

    /// «Копіювати все» (MAIN-04d): уся розмова з кроками ходів — Markdown у буфер.
    private func copyAll(_ c: AgentConversation) {
        NSPasteboard.general.clearContents()
        let msgs = AgentConversationList.messages(c.runs, steps: stepTexts)
        NSPasteboard.general.setString(AgentConversationList.markdown(msgs, title: displayTitle(c)), forType: .string)
        model.showToast(AgentConversationList.copiedToast(AgentConversationList.messageCount(msgs)))
    }

    private func errorBox(_ text: String) -> some View {
        HStack(alignment: .top) {
            Text(text).font(.z(size: 13)).foregroundStyle(Z.red).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if text.contains("push") {
                Button("Підтягнути і відправити") { model.pullRebaseAndPush(); agent.lastError = nil }.buttonStyle(PillButtonStyle())
            }
            Button { agent.lastError = nil } label: { Image(systemName: "xmark") }.buttonStyle(IconButtonStyle())
        }
        .padding(12)
        .background(Z.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: Права колонка — черга, ліміт, у цій розмові

    private func rightPanel(_ conv: AgentConversation?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                queueBox
                deferredRow
                if let p = agent.pending {
                    pendingPanel(p)
                }
                limitBox
                if let tid = conv?.threadId, let t = model.threads[tid] {
                    side(t.file != nil ? "Файл" : "Хвіст") {
                        Button { model.openThread(id: tid) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                RichText(text: t.file ?? t.task, size: 13)
                                Text([t.project.map { model.sphereTitle(ProjectCode($0)) }, t.messages.first.map { "з " + DateFormats.ddMM.string(from: $0.at) }].compactMap { $0 }.joined(separator: " · "))
                                    .font(.z(size: 12)).foregroundStyle(Z.muted)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let c = conv { conversationBox(c) }
                if conv == nil || conv?.isZvodka == true { scheduleBox }
            }
            .padding(EdgeInsets(top: 14, leading: 12, bottom: 20, trailing: 12))
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    // MAIN-04d «ЛІМІТ CLAUDE · 5 год · 21% · скинеться о 18:00» — з останнього rate_limit_event (лише підписка).
    @ViewBuilder private var limitBox: some View {
        if agent.useApiKey {
            side("Ліміт Claude") {
                let spent = AgentBudget.usd(agent.spentToday)
                Text("через API-ключ · сьогодні \(spent)\(agent.dailyLimitUSD > 0 ? " з \(AgentBudget.usd(agent.dailyLimitUSD))" : "")")
                    .font(.z(size: 12)).foregroundStyle(Z.muted)
                if agent.dailyLimitUSD > 0 { usageBar(agent.spentToday / agent.dailyLimitUSD) }
            }
        } else if let u = usage.visible(usesApiKey: false).first, let f = u.fiveHour {
            side("Ліміт Claude") {
                Text("5 год · \(f.percent)\(f.resetsAt.map { " · скинеться \(resetLabel($0))" } ?? "")")
                    .font(.z(size: 12)).foregroundStyle(u.isNearLimit ? Z.yellow : Z.muted)
                usageBar(f.utilization)
                if let w = u.sevenDay, (w.resetsAt ?? .distantFuture) > Date() {
                    Text("тиждень · \(w.percent)").font(.z(size: 11)).foregroundStyle(Z.faint)
                }
            }
        }
    }

    private func resetLabel(_ d: Date) -> String {
        Calendar.local.isDateInToday(d) ? "о \(DateFormats.HHmm.string(from: d))" : "\(DateFormats.ddMM.string(from: d)) о \(DateFormats.HHmm.string(from: d))"
    }

    private func usageBar(_ value: Double) -> some View {
        let v = min(max(value, 0), 1)
        return GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Z.raised)
                Capsule().fill(v >= 0.8 ? Z.yellow : Z.green).frame(width: g.size.width * v)
            }
        }
        .frame(height: 4)
        .accessibilityLabel("Використано \(Int((v * 100).rounded()))%")
    }

    // MAIN-04d «У ЦІЙ РОЗМОВІ · 4 ходи · $0.84 · сесія 7f2c · змінено 3 файли»
    private func conversationBox(_ c: AgentConversation) -> some View {
        side("У цій розмові") {
            Text([turnsLabel(c.runs.count), c.cost > 0 ? String(format: "$%.2f", c.cost) : nil, c.session.map { "сесія \($0.prefix(4))" }]
                    .compactMap { $0 }.joined(separator: " · "))
                .font(.z(size: 12)).foregroundStyle(Z.muted)
            let files = c.changedFiles
            if files.isEmpty {
                Text("без змін у файлах").font(.z(size: 12)).foregroundStyle(Z.muted)
            } else {
                Button { ui.showFiles.toggle() } label: {
                    HStack(spacing: 4) {
                        Text("змінено \(files.count) \(filesWord(files.count))")
                        Image(systemName: ui.showFiles ? "chevron.down" : "chevron.right").font(.z(size: 8, weight: .bold))
                    }
                    .font(.z(size: 12)).foregroundStyle(Z.muted).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if ui.showFiles {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(files, id: \.self) { f in
                            Button { open(f) } label: {
                                Text(f).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.text2)
                                    .lineLimit(1).truncationMode(.middle)
                                    .padding(.vertical, 2).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Text(agent.agentAutocommit ? "Кожен хід — одна версія в історії після завершення." : "Автозбереження вимкнено: зміни ходу чекають «Зберегти».")
                .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
            LinkButton(title: "історія змін") { HistoryController.show() }
        }
    }

    private func side<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.z(size: 11, weight: .bold)).tracking(0.66).foregroundStyle(Z.muted)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MAIN-04c: слоти сьогодні з підсумком; вимкнено або вихідний — як раніше, рядком.
    private var scheduleBox: some View {
        let runs = model.zvodkaRuns.compactMap { e in e.run.startedAt.map { (startedAt: $0, findings: e.run.findings.count) } }
        let lines = ZvodkaScheduleDay.lines(agent.schedule, runs: runs, now: Date())
        return side("Розклад Збору") {
            if lines.isEmpty {
                Group {
                    if agent.schedule.enabled {
                        Text("\(agent.schedule.timesLabel)\(agent.schedule.weekdaysOnly ? " · Пн–Пт" : " · щодня")")
                    } else {
                        Text("вимкнено")
                    }
                    if let l = model.lastZvodkaLabel { Text(l) }
                }
                .font(.z(size: 12)).foregroundStyle(Z.muted)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lines, id: \.time) { l in
                        HStack(spacing: 10) {
                            Text(l.time).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.faint).frame(width: 44, alignment: .leading)
                            Text(l.name).font(.z(size: 13))
                            Spacer(minLength: 4)
                            Text(l.status).font(.z(size: 11)).foregroundStyle(slotColor(l.state))
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            if agent.schedule.enabled, !LaunchAgent.isInstalled {
                Text("LaunchAgent не знайдено — перезастосуй у налаштуваннях").font(.z(size: 12)).foregroundStyle(Z.yellow)
            }
            HStack(spacing: 8) {
                Button("Зібрати зараз") { model.runZvodka() }.buttonStyle(PillButtonStyle()).disabled(!agent.isAvailable || agent.isRunning)
                LinkButton(title: "Налаштування Збору") { SettingsOpener.open(section: .zvodka) }
            }
        }
    }

    private func slotColor(_ s: ZvodkaSlotLine.State) -> Color {
        switch s {
        case .done: return Z.green
        case .missed: return Z.yellow
        case .upcoming: return Z.faint
        }
    }

    private func pendingPanel(_ p: AgentRunner.Pending) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // MAIN-04c: «тред: сайт Acme — 3 файли змінено · чекає коміту».
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                let n = p.changes.files.count
                Text("\(p.run.label) — \(n) \(filesWord(n)) змінено").font(.z(size: 13)).lineLimit(2)
                Spacer(minLength: 4)
                Text("чекає збереження").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.yellow).fixedSize()
            }
            VStack(alignment: .leading, spacing: 2) {
                ForEach(p.changes.modified.map { ($0, "M") } + p.changes.added.map { ($0, "A") }, id: \.0) { f in
                    Button { open(f.0) } label: {
                        HStack {
                            Text(f.0).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(f.1).foregroundStyle(Z.green)
                        }
                        .font(.z(size: 12, design: .monospaced)).padding(.vertical, 3).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            TextField("Підпис версії", text: $agent.draftCommitMessage).textFieldStyle(ZFieldStyle())
            HStack(spacing: 8) {
                Button("Зберегти") { agent.commitPending(message: agent.draftCommitMessage) }
                    .buttonStyle(PillButtonStyle(primary: true))
                    .keyboardShortcut(.return, modifiers: [.command, .shift])
                    .disabled(agent.busyLabel != nil)
                Button("Відкинути") { agent.discardPending() }.buttonStyle(PillButtonStyle()).disabled(agent.busyLabel != nil)
            }
            Text("«Відкинути» — повернути змінені файли й видалити нові файли запуску. Поки не вирішено, черга\(agent.queue.isEmpty ? "" : " (\(agent.queue.count))") стоїть.")
                .font(.z(size: 11)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Z.accent.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.accent.opacity(0.35)))
    }

    // MARK: Допоміжне

    /// Змінений агентом файл — тим самим `LinkRouter` / `LinkOpenPolicy`, що й посилання: файл, що запускається
    /// (.command, .terminal, .webloc…), лише показується у Finder, незнайомий — з підтвердженням.
    private func open(_ rel: String) {
        _ = LinkRouter.open(model.lebase.root.appendingPathComponent(rel), base: model.lebase.root)
    }

    private func time(_ d: Date) -> String {
        Calendar.local.isDateInToday(d) ? DateFormats.HHmm.string(from: d) : DateFormats.ddMM.string(from: d)
    }

    private func turnsLabel(_ n: Int) -> String { "\(n) \(plural(n, "хід", "ходи", "ходів"))" }
    private func stepsLabel(_ n: Int) -> String { "\(n) \(plural(n, "крок", "кроки", "кроків"))" }
    private func filesWord(_ n: Int) -> String { plural(n, "файл", "файли", "файлів") }

    private func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let m10 = n % 10, m100 = n % 100
        if m10 == 1 && m100 != 11 { return one }
        if (2...4).contains(m10) && !(12...14).contains(m100) { return few }
        return many
    }
}

/// Бейдж типу розмови (MAIN-04d): «хвіст» синім, «новий модуль» / «зміна модуля» акцентом, «Збір» зеленим,
/// «файл» сірим, «запуск» фіолетовим.
struct ConversationKindBadge: View {
    let kind: AgentConversationKind

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.z(size: 9, weight: .semibold))
            Text(kind.title)
        }
        .font(.z(size: 10, weight: .semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 6).padding(.vertical, 1)
        .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .fixedSize()
        .accessibilityLabel("тип: \(kind.title)")
    }

    private var color: Color {
        switch kind {
        case .tail: return Z.blue
        case .file: return Z.muted
        case .moduleCreate, .moduleChange: return Z.accentText
        case .zvodka: return Z.green
        case .run: return Z.purple
        }
    }

    private var icon: String {
        switch kind {
        case .tail: return "checklist"
        case .file: return "doc.text"
        case .moduleCreate: return "square.grid.2x2"
        case .moduleChange: return "slider.horizontal.3"
        case .zvodka: return "tray.and.arrow.down"
        case .run: return "bolt"
        }
    }
}

private extension View {
    /// Рядок черги: відступи і перетягування на інший рядок (ST-04).
    func queueRowChrome(index i: Int, agent: AgentRunner) -> some View {
        let prefix = AgentView.queueDragPrefix
        return self
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(Z.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Z.hairline))
            .contentShape(Rectangle())
            .help("Перетягни, щоб змінити порядок")
            .draggable(prefix + String(i))
            .dropDestination(for: String.self) { items, _ in
                guard let s = items.first, s.hasPrefix(prefix), let from = Int(s.dropFirst(prefix.count)) else { return false }
                agent.moveInQueue(from: from, to: i)
                return true
            }
    }
}

/// Рядок кроку агента («✓ Bash: glab auth status», «! інструмент повернув помилку») — у вкладці «Агент» під спойлером
/// і наживо в розмові «Новий модуль» (MOD-01). Шрифт задає контейнер (моноширинний 12).
struct AgentStepLine: View {
    let line: AgentRunner.LiveLine

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            switch line.kind {
            case .tool:
                Text("✓").foregroundStyle(Z.green)
                Text(line.text).foregroundStyle(Z.text2).lineLimit(2)
            case .toolError:
                Text("!").foregroundStyle(Z.yellow)
                Text(line.text).foregroundStyle(Z.yellow)
            case .text:
                Text("→").foregroundStyle(Z.faint)
                Text(line.text).foregroundStyle(Z.muted).lineLimit(3)
            case .info:
                Text(line.text).foregroundStyle(Z.faint)
            case .error:
                Text(line.text).foregroundStyle(Z.red).textSelection(.enabled)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}


// MAIN-04f «Копіювати всю розмову» — однаково в треді хвоста, у «Новому модулі» і на MAIN-04d.
struct CopyConversationButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "doc.on.doc").font(.z(size: 11))
                Text("Копіювати всю розмову")
            }
            .font(.z(size: 12)).foregroundStyle(Z.muted).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Уся розмова — Markdown у буфер")
    }
}
