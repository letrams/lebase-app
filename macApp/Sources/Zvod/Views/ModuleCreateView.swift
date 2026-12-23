import SwiftUI
import ZvodCore

@MainActor
final class ModuleCreateUI: ObservableObject {
    @Published var text = ""
    /// Вибрані варіанти на питання агента: питання → вибрані варіанти (`??+` — кілька).
    @Published var answers: [String: [String]] = [:]
    /// Ключі плану, що вже лежать у Keychain («<id модуля>/<id ключа>») — читаються поза body (`loadSecrets`).
    @Published var savedSecrets: Set<String> = []

    func loadSecrets(_ p: ModuleChat.Plan) {
        guard let id = p.moduleId else { return }
        var s = savedSecrets.filter { !$0.hasPrefix(id + "/") }
        for k in p.neededSecrets where ModuleSecrets.has(module: id, id: k.id) { s.insert("\(id)/\(k.id)") }
        if s != savedSecrets { savedSecrets = s }
    }

    func secretsReady(_ p: ModuleChat.Plan) -> Bool {
        guard let id = p.moduleId else { return true }
        return p.neededSecrets.allSatisfy { savedSecrets.contains("\(id)/\($0.id)") }
    }

    /// Референси в полі (MAIN-41a): чернетка розмови, не `attachments/` бази; приватне не беремо (`ModuleRefs`).
    let attachments = AttachmentDraft()

    init() {
        attachments.forward(to: objectWillChange)
        attachments.hintText = { [weak self] in self?.text ?? "" }
        attachments.destination = { ModuleRefs.draftFolder(AppModel.shared.moduleCreation?.draftId ?? "draft") }
        attachments.privateRefusal = ModuleRefs.privateRefusal
    }
}

/// Макет «Створення — розмова з агентом, план модуля»: агент уточнює питаннями з варіантами, показує план
/// («Створити модуль» / «Змінити план»), пише модуль лише після згоди; праворуч — звідки це починається.
struct ModuleCreatePage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var agent: AgentRunner
    @StateObject private var ui = ModuleCreateUI()
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Button { model.moduleCreateShown = false } label: { Image(systemName: "chevron.left") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Назад")
                    Text("Новий модуль").font(.z(size: 16, weight: .bold))
                    Badge(text: "розмова", tint: Z.blue)
                    Spacer()
                    if !(model.moduleCreation?.turns.isEmpty ?? true) {
                        CopyConversationButton { copyAll() }
                        Button("Почати заново") { ui.attachments.discard(); model.restartModuleCreation(); ui.answers = [:] }
                    }
                }
                .padding(.horizontal, 24).frame(height: 50)
                .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("\(DateFormats.longDay.string(from: model.moduleCreation?.startedAt ?? Date())) · нова розмова")
                                .font(.z(size: 11)).foregroundStyle(Z.faint).frame(maxWidth: .infinity)
                            if model.moduleCreation?.turns.isEmpty ?? true { intro }
                            ForEach(Array((model.moduleCreation?.turns ?? []).enumerated()), id: \.offset) { i, job in turn(job, last: i == (model.moduleCreation?.turns.count ?? 0) - 1) }
                            // MOD-02: картка — лише коли агент закінчив; поки виправляє — з бейджем і без кнопок.
                            if let m = model.createdModule, [.done, .fixing].contains(model.moduleCreateStage) {
                                if let st = model.moduleState(m.id) {
                                    // Після «Увімкнути» / «Скасувати» картки вже немає — рядок з результатом і дією (MOD-13).
                                    if model.moduleCreateStage == .done {
                                        ModuleCreatedRow(manifest: m, state: st)
                                        ModuleCreatedQuestion(manifest: m)   // FB-02
                                    }
                                } else {
                                    NewModuleCard(manifest: m)
                                }
                            }
                            Color.clear.frame(height: 1).id("end")
                        }
                        .padding(EdgeInsets(top: 18, leading: 24, bottom: 18, trailing: 24))
                    }
                    .onChange(of: model.moduleCreation?.turns.count) { _, _ in withMotion(Motion.move) { proxy.scrollTo("end", anchor: .bottom) } }
                    .onChange(of: agent.history.first?.id) { _, _ in withMotion(Motion.move) { proxy.scrollTo("end", anchor: .bottom) } }
                    .onChange(of: liveCount) { _, _ in proxy.scrollTo("end", anchor: .bottom) }
                    .copyOnSelect { model.showToast("Скопійовано") }
                }
                composer
            }
            Rectangle().fill(Z.hairline).frame(width: 1)
            aside.frame(width: 300)
        }
        .onAppear {
            if model.moduleCreation == nil { model.moduleCreation = .init(existing: Set(model.modules.map(\.folder))) }
            if !model.moduleCreatePrefill.isEmpty { ui.text = model.moduleCreatePrefill; model.moduleCreatePrefill = "" }
            focused = true
        }
    }

    /// Скільки рядків кроків у ходах, що йдуть, — щоб тримати прокрутку внизу, поки агент працює.
    private var liveCount: Int {
        let turns = model.moduleCreation?.turns ?? []
        return agent.runs.filter { turns.contains($0.record.kind) }.reduce(0) { $0 + $1.live.count }
    }

    /// «Копіювати все»: уся розмова текстом (мої повідомлення і відповіді агента по порядку).
    private func copyAll() {
        let runs = (model.moduleCreation?.turns ?? []).compactMap { model.runRecord(for: $0) }
        NSPasteboard.general.clearContents()
        let msgs = AgentConversationList.messages(runs)
        NSPasteboard.general.setString(AgentConversationList.markdown(msgs, title: "Новий модуль"), forType: .string)
        model.showToast(AgentConversationList.copiedToast(AgentConversationList.messageCount(msgs)))
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Опиши, що хочеш — агент розпитає про мету, дані, правила й вигляд і покаже план. Є скриншот схожої аппки чи свій малюнок — перетягни в поле. Нічого не створюється, поки не натиснеш «Створити модуль».")
                .font(.z(size: 14)).foregroundStyle(Z.text2)
            FlowRow {
                ForEach(["Хочу вчити англійську: щодня трохи слів з повтореннями",
                         "Трекер звичок: вода, спорт, читання — галочки щодня",
                         "Блок на «Сьогодні»: скільки днів до відпустки",
                         "Підготовка до 1:1: профіль людини, останні міти і хвости"], id: \.self) { ex in
                    Chip(title: ex, selected: false) { ui.text = ex; focused = true }
                }
            }
        }
    }

    // MARK: Хід: я → агент

    /// MOD-01e: відповіді пачки однією бульбашкою — питання сірим, вибір після; інше — як написано.
    private func userText(_ s: String) -> Text {
        guard let pairs = ModuleChat.answerPairs(s) else { return Text(s) }
        return pairs.enumerated().reduce(Text("")) { acc, e in
            acc + Text((e.offset > 0 ? "\n" : "") + e.element.question + " ").foregroundColor(Z.muted) + Text(e.element.answer)
        }
    }

    @ViewBuilder private func turn(_ job: AgentJobKind, last: Bool) -> some View {
        if case .moduleCreate(let text, _, _, let build) = job {
            let refs = build ? [] : Attachments.refs(in: text)
            VStack(alignment: .trailing, spacing: 6) {
                userText(text.hasPrefix("The app checked") ? "Аппка перевірила модуль — виправ, що знайшлось" : build ? "Створити модуль" : Attachments.stripping(text)).font(.z(size: 14))
                    .padding(.horizontal, 13).padding(.vertical, 9)
                    .background(Z.accent.opacity(0.14), in: UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 4, topTrailingRadius: 16))
                    .frame(maxWidth: 460, alignment: .trailing)
                // Референси повідомлення — мініатюри, клік — повний розмір (MAIN-41a «Де видно»).
                if !refs.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(refs, id: \.path) { r in
                            Button { AttachmentPreview.open(r.path, among: refs.map(\.path)) } label: { AttachmentThumb(path: r.path) }
                                .buttonStyle(.plain).help(r.name)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            if let rec = model.runRecord(for: job) {
                if rec.status == .running, build, let b = model.moduleBuildNow(checkPassed: false) {
                    ModuleBuildSteps(build: b)   // MOD-02b: живі дії замість «агент створює модуль…»
                } else if rec.status == .running {
                    liveSteps(rec, build: build)
                } else if rec.status == .error || rec.status == .stopped {
                    Text(rec.resultText ?? "не вдалося").font(.z(size: 13)).foregroundStyle(Z.red)
                } else {
                    reply(ModuleChat.parse(rec.resultText ?? ""), at: rec.endedAt, last: last, build: build)
                }
            } else {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(agent.pauseLabel ?? "у черзі…").font(.z(size: 12)).foregroundStyle(Z.muted) }
            }
        }
    }

    /// MOD-01, хід іде: що агент робить зараз — ті самі рядки кроків, що у вкладці «Агент» (`AgentStepLine`),
    /// останні 6, щоб 60–90 с ходу не виглядали зависанням (MOD-13).
    private func liveSteps(_ rec: AgentRunRecord, build: Bool) -> some View {
        let lines = agent.transcript(rec).filter { $0.kind != .info }
        let steps = lines.filter { $0.kind == .tool || $0.kind == .toolError }.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text("\(build ? "агент створює модуль" : "агент думає") · \(agent.elapsedLabel(rec, now: ctx.date))"
                         + (steps > 0 ? " · \(steps) \(Plural.uk(steps, "крок", "кроки", "кроків"))" : "") + "…")
                }
                .font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
            }
            if !lines.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(lines.suffix(6)) { AgentStepLine(line: $0) }
                }
                .font(.z(size: 12, design: .monospaced))
                .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                .frame(maxWidth: 680, alignment: .leading)
                .surface(10)
            }
        }
    }

    @ViewBuilder private func reply(_ r: ModuleChat.Reply, at: Date?, last: Bool, build: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !r.body.isEmpty { MarkdownView(text: r.body, base: model.lebase.root, size: 14, showFrontmatter: false) }
            if let c = r.ref { refCard(c) }
            if !r.questions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    // Розпитування: тема пачки і скільки ще («Дані · лишилось ще 2 теми») — MOD-01d.
                    if let t = r.topic {
                        Text(t.label.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted)
                            .accessibilityLabel("Тема питань: \(t.label)")
                    }
                    ForEach(r.questions, id: \.text) { q in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 8) {
                                Text(q.text).font(.z(size: 14, weight: .medium))
                                // MOD-01e: синій бейдж — питання на кілька варіантів, чипи з квадратними галочками.
                                if q.multi { Badge(text: "кілька", tint: Z.blue) }
                            }
                            FlowRow {
                                ForEach(q.options, id: \.self) { o in
                                    let sel = (ui.answers[q.text] ?? []).contains(o)
                                    Button {
                                        ui.answers = ModuleChat.toggle(q, option: o, in: ui.answers)
                                        // Лише відповіді цієї пачки; з питанням на кілька варіантів — кнопкою «Відповісти».
                                        if last, ModuleChat.autoSends(r.questions),
                                           ModuleChat.answered(r.questions, answers: ui.answers) == r.questions.count { sendAnswers(r) }
                                    } label: {
                                        HStack(spacing: 6) {
                                            if q.multi { MultiCheck(on: sel) }
                                            Text(o).font(.z(size: 12, weight: sel ? .semibold : .medium)).fixedSize(horizontal: false, vertical: true)
                                                .multilineTextAlignment(.leading)
                                        }
                                            .padding(.horizontal, 12).padding(.vertical, 6)
                                            .foregroundStyle(sel ? Z.onAccent : Z.text)
                                            .background(sel ? Z.accent : Color.clear, in: RoundedRectangle(cornerRadius: 14))
                                            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(sel ? Z.accent : Z.line))
                                            .contentShape(RoundedRectangle(cornerRadius: 14))
                                    }
                                    .buttonStyle(.plain).disabled(!last)
                                }
                            }
                        }
                    }
                    let done = ModuleChat.answered(r.questions, answers: ui.answers)
                    if last, !ModuleChat.autoSends(r.questions) {
                        // MOD-01e: пачка з питанням на кілька варіантів (`??+`) сама не йде — лічильник ліворуч,
                        // «Відповісти» праворуч, неактивна, поки не відповіли на всі (своє в полі — теж відповідь).
                        HStack(spacing: 10) {
                            Text("де «кілька» — можна вибрати більше одного · відповідей: \(done) з \(r.questions.count)")
                                .font(.z(size: 11)).foregroundStyle(Z.faint)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Відповісти") { sendAnswers(r) }
                                .buttonStyle(PillButtonStyle(primary: true))
                                .disabled(done < r.questions.count || !agent.isAvailable)
                        }
                        .padding(.top, 4)
                        .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
                    } else if last, r.questions.count > 1, done > 0, done < r.questions.count {
                        Text("відповідь піде, коли вибереш на всі \(r.questions.count) — або напиши своє в полі").font(.z(size: 11)).foregroundStyle(Z.faint)
                    } else if last {
                        Text("перший варіант — порада агента · своє можна написати в полі").font(.z(size: 11)).foregroundStyle(Z.faint)
                    }
                    // «Досить питань»: решту агент вирішує сам і позначає в плані як припущення.
                    if last, ModuleChat.canSkipQuestions(r) {
                        Button(ModuleChat.enoughText) { ui.answers = [:]; model.sendModuleCreate(ModuleChat.enoughText) }
                            .buttonStyle(PillButtonStyle()).disabled(!agent.isAvailable)
                            .help("Агент більше не питатиме: решту вирішить сам і покаже в плані як припущення")
                            .padding(.top, 2)
                    }
                }
            }
            if let d = r.data { dataCard(d, keyInPlan: !(r.plan?.neededSecrets.isEmpty ?? true)) }
            if let p = r.plan { planCard(p, active: last && !build) }
            if let at { Text("агент · \(DateFormats.HHmm.string(from: at))").font(.z(size: 11)).foregroundStyle(Z.faint) }
        }
        .frame(maxWidth: 680, alignment: .leading)
    }

    // MOD-01, MOD-01c: «Де з'явиться» — плитки місць замість тексту агента; минулий план — лише показ вибору.
    private func planCard(_ p: ModuleChat.Plan, active: Bool) -> some View {
        let c = model.moduleCreation
        let accepted = !active && c?.acceptedAt != nil && model.moduleCreateReplies.last(where: { $0.plan != nil })?.plan == p
        let zones = accepted ? (c?.acceptedZones ?? []) : ModulePlanZones.resolve(p, choice: active ? c?.zones : nil)
        return VStack(alignment: .leading, spacing: 0) {
            Label("ПЛАН МОДУЛЯ", systemImage: "list.bullet.rectangle").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.accentText)
                .padding(.horizontal, 14).padding(.vertical, 10)
            VStack(spacing: 0) {
                planRow("Назва", p.name)
                planZonesRow(p, zones: zones, active: active)
                ForEach(Array(p.rows.enumerated()).filter { !ModulePlanZones.isPlacesRow($0.element.label) }, id: \.offset) { _, row in planRow(row.label, row.value) }
                if let a = p.access { accessBlock(a, active: active) }
                if !p.assumed.isEmpty { assumptionsRow(p.assumed) }
                if let mid = p.moduleId, !p.neededSecrets.isEmpty { secretsRows(p, module: mid, active: active) }
                if active {
                    // Без зразка реальних даних або доступу до джерела «Створити» недоступне;
                    // без жодного місця — теж (MOD-01c).
                    let keysReady = ui.secretsReady(p)
                    let gate = ModuleCreate.gate(model.moduleCreateReplies, secretsReady: keysReady)
                    HStack(spacing: 6) {
                        Button("Створити модуль") { model.acceptModulePlan(p) }
                            .buttonStyle(PillButtonStyle(primary: true)).disabled(gate != .ready || zones.isEmpty || !keysReady)
                        if !keysReady {
                            // Ключа ще немає — можна створити без нього і додати потім у налаштуваннях модуля.
                            LinkButton(title: "або без ключа") { model.acceptModulePlan(p, withoutData: true) }
                                .disabled(zones.isEmpty)
                        } else if case .needsAccess = gate {
                            // MOD-01b: бракує доступу — можна створити без даних і підключити джерело потім.
                            LinkButton(title: "або без даних") { model.acceptModulePlan(p, withoutData: true) }
                                .disabled(zones.isEmpty)
                        }
                        Button("Змінити план") { ui.text = "Зміни план: "; focused = true }
                        if zones.isEmpty {
                            Text(ModulePlanZones.emptyHint).font(.z(size: 11)).foregroundStyle(Z.yellow).lineLimit(2)
                        }
                    }
                    .padding(.top, 12)
                    if !keysReady {
                        Text("Спершу додай ключ вище — тоді агент перевірить модуль на справжніх даних. Або створи без ключа і додай його потім у налаштуваннях модуля.")
                            .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                    } else if case .needsAccess = gate, let d = model.moduleCreateData {
                        Text(ModuleCreate.accessHint(d)).font(.z(size: 12)).foregroundStyle(Z.muted).padding(.top, 6)
                    } else if let h = gate.hint {
                        Text(h).font(.z(size: 12)).foregroundStyle(Z.muted).padding(.top, 6)
                    }
                } else {
                    // MOD-01c «Розмова пішла далі»: план лише для читання.
                    Text(accepted ? "План прийнято \(c?.acceptedAt.map { DateFormats.HHmm.string(from: $0) } ?? "") · розмова пішла далі" : "Розмова пішла далі")
                        .font(.z(size: 11)).foregroundStyle(Z.faint).padding(.top, 10)
                }
            }
            .padding(EdgeInsets(top: 0, leading: 14, bottom: 12, trailing: 14))
        }
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.accent.opacity(0.45)))
    }

    // Ключі скрипта в плані: поле з маскою на кожен ключ; значення йде в Keychain, агент його не бачить (MOD-01d).
    private func secretsRows(_ p: ModuleChat.Plan, module: String, active: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("Ключі").font(.z(size: 13)).foregroundStyle(Z.muted).frame(width: 120, alignment: .leading).padding(.top, 5)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(p.neededSecrets) { k in
                    ModuleSecretField(secret: k, saved: ui.savedSecrets.contains("\(module)/\(k.id)"), editable: active,
                                      save: { v in try? ModuleSecrets.set(module: module, id: k.id, value: v); ui.loadSecrets(p) },
                                      remove: { ModuleSecrets.delete(module: module, id: k.id); ui.loadSecrets(p) })
                }
                Text("Ключ зберігається в Keychain цього Mac. Агент його не бачить — скрипт бере його сам під час запуску.")
                    .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
        .task(id: module) { ui.loadSecrets(p) }
    }

    // MOD-23 (1): «ДОСТУП ДО <СЕРВІС> · де» — три способи від найлегшого, вибраний — ✓ акцентом; поки план живий —
    // «У мене є service token» (агент переходить на ключ у secrets).
    private func accessBlock(_ a: ModuleChat.Plan.Access, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            (Text("ДОСТУП ДО \(a.service.uppercased())").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundColor(Z.muted)
             + Text(a.place.map { " · \($0)" } ?? "").font(.z(size: 11)).foregroundColor(Z.faint))
            ForEach(Array(ModuleChat.Plan.Access.Way.allCases.enumerated()), id: \.element) { i, w in
                let on = w == a.chosen
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(on ? "✓" : "—").font(.z(size: 13, weight: .bold)).foregroundStyle(on ? Z.accentText : Z.faint).frame(width: 14)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(i + 1). \(w.title)").font(.z(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(on ? Z.text : Z.text2)
                        if let n = a.note(w) {
                            Text(n).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(on ? Z.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 10))
                .overlay { if on { RoundedRectangle(cornerRadius: 10).strokeBorder(Z.accent.opacity(0.4)) } }
            }
            if active, a.chosen != .key {
                HStack(spacing: 8) {
                    Button("У мене є service token") { ui.answers = [:]; model.sendModuleCreate(ModuleChat.haveKeyText) }
                        .buttonStyle(PillButtonStyle()).disabled(!agent.isAvailable)
                    Text("→ поля ключа замість входу").font(.z(size: 12)).foregroundStyle(Z.faint)
                }
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    // Рядок плану «Припущення»: що агент вирішив сам — жовтим, щоб людина перевірила до «Створити». MOD-01d.
    private func assumptionsRow(_ items: [String]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("Припущення").font(.z(size: 13)).foregroundStyle(Z.muted).frame(width: 120, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                Text("агент вирішив сам — перевір").font(.z(size: 11)).foregroundStyle(Z.yellow)
                ForEach(Array(items.enumerated()), id: \.offset) { _, a in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("·").font(.z(size: 13)).foregroundStyle(Z.yellow)
                        Text(a).font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    // Переказ референса: «Бачу / Беру / Не беру» — за зразком картки «ЗРАЗОК ДАНИХ» (MOD-01b). MOD-01d.
    private func refCard(_ c: ModuleChat.RefCheck) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("РЕФЕРЕНС · ЩО АГЕНТ ПОБАЧИВ").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted)
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            VStack(alignment: .leading, spacing: 0) {
                if !c.see.isEmpty { refRow("Бачу", [c.see], first: true) }
                if !c.take.isEmpty { refRow("Беру", c.take, first: c.see.isEmpty) }
                if !c.skip.isEmpty { refRow("Не беру", c.skip, first: c.see.isEmpty && c.take.isEmpty) }
                Text("З референса береться структура й логіка. Кольори, шрифти й оформлення — від Lebase.")
                    .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
            }
            .padding(EdgeInsets(top: 0, leading: 14, bottom: 12, trailing: 14))
        }
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.line))
    }

    private func refRow(_ label: String, _ items: [String], first: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label).font(.z(size: 13)).foregroundStyle(Z.muted).frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, t in
                    Text(t).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .top) { if !first { Rectangle().fill(Z.hairline).frame(height: 1) } }
    }

    // MOD-01b, крок «дані»: «ЗРАЗОК ДАНИХ · з <джерело>» з до 3 записів, «ДАНІ · НОВІ» або «Потрібен доступ» з «Підключити…».
    /// `keyInPlan` — доступ дає ключ скрипта, поле для нього — у плані нижче (не «Підключити…» у джерелах).
    private func dataCard(_ d: ModuleChat.DataCheck, keyInPlan: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(d.isNew ? "ДАНІ · НОВІ" : "ЗРАЗОК ДАНИХ" + (d.sourceTitle.isEmpty ? "" : " · з \(d.sourceTitle)"))
                .font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted)
                .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            VStack(alignment: .leading, spacing: 0) {
                if let n = d.newNote {
                    Text(n).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true).padding(.bottom, 4)
                }
                if d.needsAccess == nil {
                    ForEach(Array(d.sample.prefix(3).enumerated()), id: \.offset) { i, line in
                        Text(line).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.text2).lineLimit(2)
                            .padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Z.hairline).frame(height: 1) } }
                    }
                }
                if let note = d.scriptNote {
                    Text(note).font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true).padding(.bottom, 2)
                }
                if let note = d.sampleNote {
                    Text(note).font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                }
                if let n = d.needsAccess {
                    HStack(spacing: 10) {
                        Text("!").font(.z(size: 12, weight: .bold)).foregroundStyle(Z.yellow)
                            .frame(width: 18, height: 18).background(Z.yellow.opacity(0.18), in: Circle())
                        Text(keyInPlan ? "Потрібен ключ: \(n) — поле для нього в плані нижче" : "Потрібен доступ: \(n)")
                            .font(.z(size: 13)).foregroundStyle(Z.text).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        if !keyInPlan { Button("Підключити…") { SettingsOpener.open(section: .sources) }.buttonStyle(PillButtonStyle()) }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Z.yellow.opacity(0.35)))
                }
            }
            .padding(EdgeInsets(top: 0, leading: 14, bottom: 12, trailing: 14))
        }
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.line))
    }

    // MOD-01c: рядок «Де з'явиться» — підпис «✦ порада агента» / «твій вибір» і чотири плитки.
    private func planZonesRow(_ p: ModuleChat.Plan, zones: Set<ModuleZone>, active: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("Де з'явиться").font(.z(size: 13)).foregroundStyle(Z.muted).frame(width: 120, alignment: .leading)
            VStack(alignment: .leading, spacing: 6) {
                if active {
                    let badge = ModulePlanZones.badge(p, choice: model.moduleCreation?.zones)
                    Text(badge).font(.z(size: 10)).foregroundStyle(badge.hasPrefix("✦") ? Z.accentText : Z.muted)
                }
                PlanZoneTiles(plan: p, selected: zones, active: active, shortcut: model.nextPinnedShortcut()) { z in
                    guard var c = model.moduleCreation else { return }
                    c.zones = ModulePlanZones.toggle(z, plan: p, choice: c.zones)
                    withMotion(Motion.appear()) { model.moduleCreation = c }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    private func planRow(_ l: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(l).font(.z(size: 13)).foregroundStyle(Z.muted).frame(width: 120, alignment: .leading)
            Text(v).font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    /// Усі питання мають відповідь — одним повідомленням: «10, о 9:00, вкладка + Сьогодні».
    private func sendAnswers(_ r: ModuleChat.Reply) {
        let text = ModuleChat.answerText(r.questions, answers: ui.answers)
        ui.answers = [:]
        submit(text)
    }

    // MARK: Поле

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ComposerChip(icon: "puzzlepiece", title: "Модуль", selected: true)
                Button {
                    if model.moduleCreation?.turns.isEmpty ?? true {
                        model.sendModuleCreate("Підкажи 3 модулі, які мені знадобляться з огляду на мою базу — коротко, по рядку, без плану.")
                    } else {
                        model.sendModuleCreate("Покажи 3 приклади схожих модулів — коротко, по рядку.")
                    }
                } label: { ComposerChip(icon: "doc.text.magnifyingglass", title: "Показати приклади") }
                    .buttonStyle(.plain).disabled(!agent.isAvailable)
                Menu {
                    ForEach(AgentRunner.models, id: \.alias) { m in
                        Button { agent.model = m.alias } label: { Text(m.alias == agent.model ? "✓ \(m.title)" : m.title) }
                    }
                } label: { ComposerChip(icon: "sparkle", title: "Модель: \(agent.modelTitle)", menu: true) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            }
            AttachmentStrip(draft: ui.attachments).padding(.leading, 8)   // MAIN-41a: референси — ті самі мініатюри, що в полі агента
            HStack(spacing: 10) {
                Button { attach() } label: { Image(systemName: "paperclip").font(.z(size: 14)) }
                    .buttonStyle(IconButtonStyle()).help("Додати референс: скриншот схожої аппки, макет або свій малюнок (або ⌘V / перетягни)")
                    .accessibilityLabel("Додати референс")
                TextField("", text: $ui.text, prompt: Text((model.moduleCreation?.turns.isEmpty ?? true) ? "Який модуль хочеш? «хочу вчити англійську…»" : "Що ще має вміти модуль?"), axis: .vertical)
                    .textFieldStyle(.plain).font(.z(size: 14)).lineLimit(1...4).focused($focused)
                    .onSubmit(send)
                Button { send() } label: { Image(systemName: "arrow.up").font(.z(size: 15, weight: .bold)) }
                    .buttonStyle(.plain).frame(width: 34, height: 34)
                    .background(canSend ? Z.accent : Z.accent.opacity(0.3), in: Circle()).foregroundStyle(Z.onAccent)
                    .disabled(!canSend).accessibilityLabel("Надіслати")
            }
            .padding(.leading, 6).padding(.trailing, 6).frame(minHeight: 46)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: 23)).overlay(RoundedRectangle(cornerRadius: 23).strokeBorder(Z.line))
            .attachmentDrop(ui.attachments)
            .onChange(of: focused) { _, on in AttachmentPaste.shared.focus(ui.attachments, on) }
        }
        .padding(EdgeInsets(top: 12, leading: 24, bottom: 16, trailing: 24))
        .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    private var canSend: Bool {
        (!ui.text.trimmed.isEmpty || !ui.attachments.readyPaths.isEmpty) && !ui.attachments.isCopying && agent.isAvailable
    }

    private func send() {
        guard canSend else { return }
        let t = ui.text.trimmed
        ui.text = ""
        submit(t)
    }

    /// Хід з референсами поля: лінки на зображення — у текст повідомлення (агент відкриває їх сам).
    private func submit(_ text: String) {
        ui.answers = [:]   // відповідь пішла (і з поля) — вибори цієї пачки не мають «доїхати» в наступну
        let images = ui.attachments.take()
        model.sendModuleCreate(Attachments.appending(images, to: text.isEmpty ? "Подивись референс" : text))
    }

    private func attach() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.allowedContentTypes = [.image]
        p.prompt = "Додати"
        guard p.runModal() == .OK else { return }
        p.urls.forEach(ui.attachments.add(file:))
        focused = true
    }

    private var aside: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ЗВІДКИ ПОЧИНАЄТЬСЯ").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
            ForEach(["⌥Space → «AI агенту» → «зроби модуль…»", "⌘K → «Новий модуль»", "Налаштування → Лабораторія → Свої модулі → «Попросити модуль»",
                     "«Сьогодні» → редагування блоків → «Новий блок»"], id: \.self) { t in
                Text(t).font(.z(size: 13)).foregroundStyle(Z.text2)
            }
            Spacer()
            Text("Агент спершу розпитує — мета, дані, правила, вигляд, — показує зразок твоїх даних і план. Нічого не пише, поки ти не натиснеш «Створити модуль» — до того він працює лише на читання.")
                .font(.z(size: 12)).foregroundStyle(Z.muted).padding(12)
                .background(Z.raised, in: RoundedRectangle(cornerRadius: 12))
        }
        .padding(18)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Z.sidebar)
    }
}

@MainActor
final class SecretDraft: ObservableObject {
    @Published var text = ""
    @Published var editing = false
}

/// Поле ключа модуля (план нового модуля і «Власні поля» в налаштуваннях): маска, «Зберегти»; збережений — «•••• збережено»
/// зі «Змінити / Прибрати»; підказка, де взяти ключ. Значення — лише в Keychain (MOD-06b).
struct ModuleSecretField: View {
    let secret: ModuleManifest.Secret
    let saved: Bool
    var editable = true
    let save: (String) -> Void
    let remove: () -> Void
    @StateObject private var draft = SecretDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(secret.title).font(.z(size: 13, weight: .medium))
            if saved && !draft.editing {
                HStack(spacing: 10) {
                    Label("збережено в Keychain", systemImage: "checkmark").font(.z(size: 12)).foregroundStyle(Z.green)
                    if editable {
                        LinkButton(title: "Змінити") { draft.editing = true }
                        LinkButton(title: "Прибрати") { remove() }
                    }
                }
            } else if editable {
                HStack(spacing: 8) {
                    SecureField("", text: $draft.text, prompt: Text("вставити ключ"))
                        .textFieldStyle(ZFieldStyle()).font(.z(size: 12, design: .monospaced)).frame(maxWidth: 320)
                        .onSubmit(commit)
                        .accessibilityLabel(secret.title)
                    Button("Зберегти") { commit() }.buttonStyle(PillButtonStyle())
                        .disabled(draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if saved { LinkButton(title: "Скасувати") { draft.text = ""; draft.editing = false } }
                }
            } else {
                Text("ключа немає").font(.z(size: 12)).foregroundStyle(Z.yellow)
            }
            if let h = secret.hint, !h.isEmpty, !(saved && !draft.editing) {
                Text(h).font(.z(size: 11)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func commit() {
        let v = draft.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        draft.text = ""
        draft.editing = false
        save(v)
    }
}

/// Після картки MOD-02: модуль уже має стан у config (увімкнули або «Скасувати»). Увімкнений — що де з'явилось і «Відкрити»;
/// вимкнений — «Увімкнути» (вмикає місця з маніфесту і закріплює вкладку) і «Спершу подивитись».
/// MOD-01e: квадратна галочка 12 × 12 у чипі питання на кілька варіантів — видно, що це не «один з».
private struct MultiCheck: View {
    let on: Bool
    var body: some View {
        ZStack {
            if on {
                RoundedRectangle(cornerRadius: 3).fill(Z.onAccent)
                Image(systemName: "checkmark").font(.z(size: 8, weight: .heavy)).foregroundStyle(Z.accent)
            } else {
                RoundedRectangle(cornerRadius: 3).strokeBorder(Z.faint, lineWidth: 1.5)
            }
        }
        .frame(width: 12, height: 12)
        .accessibilityHidden(true)
    }
}

/// MOD-13 (рядок після MOD-02).
struct ModuleCreatedRow: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    let state: ModuleState

    var body: some View {
        let zones = Set(ModuleZones.visible(manifest))
        HStack(spacing: 12) {
            Image(systemName: manifest.icon ?? "puzzlepiece").font(.z(size: 15)).foregroundStyle(Z.accentText)
                .frame(width: 34, height: 34).background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(state.enabled ? "«\(manifest.name)» увімкнено" : "«\(manifest.name)» створено, але вимкнено")
                    .font(.z(size: 14, weight: .semibold))
                Text(state.enabled ? places(zones) : "Папка лишилась у .lebase/modules/\(manifest.id)/ — увімкнути можна будь-коли")
                    .font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(2)
            }
            Spacer(minLength: 8)
            if state.enabled {
                if manifest.panel != nil, zones.contains(.tab) {
                    Button("Відкрити") { model.openModule(manifest.id) }.buttonStyle(PillButtonStyle(primary: true))
                }
            } else {
                if manifest.panel != nil {
                    Button("Спершу подивитись") { model.openModule(manifest.id) }.buttonStyle(PillButtonStyle())
                }
                Button("Увімкнути") { model.enableCreatedModule(manifest) }.buttonStyle(PillButtonStyle(primary: true))
            }
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
        .surface()
    }

    private func places(_ zones: Set<ModuleZone>) -> String {
        var out: [String] = []
        if zones.contains(.tab), state.tab { out.append(state.pinned ? "вкладка в меню" : "у «Модулі ▾»") }
        if zones.contains(.today), state.today { out.append("блок на «Сьогодні»") }
        if zones.contains(.commands), state.commands { out.append("команди в ⌘K") }
        if zones.contains(.menubar), state.showsMenubar { out.append("рядок у menu bar") }
        return out.isEmpty ? "лише налаштування" : out.joined(separator: " · ")
    }
}

// FB-02: одне питання після створення модуля — раз на модуль; «Не зовсім» — відгук з описом модуля (brief.md) і планом.
struct ModuleCreatedQuestion: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    @StateObject private var done = Flag()
    private static let key = "feedbackModuleAsked"

    var body: some View {
        let asked = UserDefaults.standard.stringArray(forKey: Self.key) ?? []
        if !done.on, !asked.contains(manifest.id) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Агент зрозумів, що ти хотів?").font(.z(size: 13, weight: .semibold))
                    Text("модуль «\(manifest.name)» створено").font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                Spacer(minLength: 8)
                Button { answer(good: true) } label: { Label("Так", systemImage: "hand.thumbsup") }.buttonStyle(PillButtonStyle())
                Button { answer(good: false) } label: { Label("Не зовсім", systemImage: "hand.thumbsdown") }.buttonStyle(PillButtonStyle())
                    .help("Відкриє відгук з описом модуля")
            }
            .padding(EdgeInsets(top: 10, leading: 14, bottom: 10, trailing: 14))
            .surface()
        }
    }

    private func answer(good: Bool) {
        UserDefaults.standard.set((UserDefaults.standard.stringArray(forKey: Self.key) ?? []) + [manifest.id], forKey: Self.key)
        done.on = true
        if DevSender.shared.configured {
            DevSender.shared.sendFeedback(kind: good ? .idea : .friction, text: "", source: "moment",
                                          moment: .init(question: "moduleCreated", answer: good ? "так" : "не зовсім"),
                                          diagnostics: nil, png: nil, redacted: 0, toast: good)
        }
        guard !good else { return }
        let brief = (try? String(contentsOf: ModuleAPI.dir(model.lebase.root).appendingPathComponent(manifest.id).appendingPathComponent("brief.md"), encoding: .utf8)) ?? ""
        FeedbackWindow.show(prefill: "Модуль «\(manifest.name)» — агент зрозумів не зовсім: \n\n" + (brief.isEmpty ? "" : "Опис модуля (brief.md):\n" + String(brief.prefix(3000))), kind: .friction)
    }
}

// MARK: - Перевірка без агента

extension AppModel {
    /// `lebase://debug/module-grill?state=questions|ref|plan|keys` — розмова «Новий модуль» з вигаданими відповідями агента:
    /// пачка питань з поступом і «Досить питань», картка референса, план з припущеннями. Нічого не запускає і не комітить.
    func debugModuleGrill(_ state: String) {
        var c = ModuleCreation(existing: Set(modules.map(\.folder)))
        c.draftId = "debug"
        var runs: [AgentRunRecord] = []
        var at = Date().addingTimeInterval(-600)
        func turn(_ text: String, _ reply: String) {
            let job = AgentJobKind.moduleCreate(text: text, prompt: text, sessionId: "debug-grill", build: false)
            c.turns.append(job)
            runs.append(AgentRunRecord(id: "debug-grill-\(runs.count)", kind: job, startedAt: at, endedAt: at.addingTimeInterval(40),
                                       status: .success, sessionId: "debug-grill", resultText: reply))
            at = at.addingTimeInterval(120)
        }
        var first = "Хочу канбан для домашніх справ: що зробити, роблю, готово"
        if state == "ref" {
            let rel = ModuleRefs.draftFolder(c.draftId) + "/kanban-1.png"
            let url = lebase.root.appendingPathComponent(rel)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let img = NSImage(size: NSSize(width: 480, height: 300), flipped: true) { r in
                NSColor(white: 0.16, alpha: 1).setFill(); r.fill()
                for col in 0..<3 {
                    let x = 16 + CGFloat(col) * 154
                    NSColor(white: 0.24, alpha: 1).setFill()
                    NSBezierPath(roundedRect: NSRect(x: x, y: 16, width: 140, height: 268), xRadius: 8, yRadius: 8).fill()
                    NSColor(white: 0.42, alpha: 1).setFill()
                    for row in 0..<(3 - col) {
                        NSBezierPath(roundedRect: NSRect(x: x + 10, y: 46 + CGFloat(row) * 58, width: 120, height: 46), xRadius: 6, yRadius: 6).fill()
                    }
                }
                return true
            }
            if let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) { try? png.write(to: url) }
            first = Attachments.appending([rel], to: first)
        }
        switch state {
        case "ref":
            turn(first, """
            Подивився скриншот.
            ```ref
            {"see": "Канбан з трьома колонками; у колонці — картки з назвою, що йдуть згори вниз.",
             "take": ["три колонки за статусом: зробити, роблю, готово", "картка = одна справа, перетягується між колонками"],
             "skip": ["кольори й тіні карток — оформлення буде від Lebase", "лічильник угорі колонки — не видно, що він рахує"]}
            ```
            ?? Правильно зрозумів референс? || так || поправлю
            """)
        case "plan":
            turn(first, "@@ Мета || 3\nСпершу про те, навіщо він тобі.\n?? Хто веде справи? || лише я || я і родина")
            turn(ModuleChat.enoughText, """
            Гаразд, решту вирішив сам — припущення внизу плану.
            ```data
            {"source": "home/chores.md", "kind": "new", "sample": ["- [ ] Полити квіти — зробити"]}
            ```
            ```plan
            {"name": "Домашні справи", "zones": ["tab", "today"], "unavailable": {"menubar": "модулю нема що показати в menu bar"},
             "rows": [{"label": "Дані", "value": "новий файл home/chores.md — по рядку на справу"},
                      {"label": "Логіка", "value": "справа має один статус; «готово» старші за 7 днів ховаються; порожня колонка показує підказку"},
                      {"label": "Інтерфейс", "value": "три колонки, картки перетягуються"},
                      {"label": "Як працює", "value": "кодом: перетягування, фільтр, лічильники; агентом: нічого"},
                      {"label": "Розклад", "value": "не потрібен"}, {"label": "Мережа", "value": "ні"}, {"label": "Запис назовні", "value": "ні"}],
             "assumptions": ["справи веде одна людина — без виконавців", "«готово» ховається через 7 днів, а не видаляється", "нагадувань немає"]}
            ```
            """)
        case "keys":
            // План модуля зі скриптом і ключем: поле ключа в картці, «Створити» чекає ключа (module-scripts.md).
            turn("Хочу бачити, хто з команди у відпустці, з PeopleForce", """
            Дані забиратиме скрипт: за секунди і без денного ліміту. Для цього потрібен ключ — додай його в плані нижче.
            ```data
            {"source": "PeopleForce API", "kind": "external", "sample": [], "need": "API-ключ PeopleForce"}
            ```
            ```plan
            {"name": "Відпустки", "id": "debug-vacations", "zones": ["tab", "today"],
             "rows": [{"label": "Дані", "value": "відпустки з PeopleForce — сирий список поза git, підсумок у people/vacations.md"},
                      {"label": "Логіка", "value": "показую погоджені відпустки на 30 днів уперед; сьогоднішні — зверху"},
                      {"label": "Як працює", "value": "дані оновлює скрипт щогодини, без агента; фільтр і сортування — кодом"},
                      {"label": "Мережа", "value": "api.peopleforce.io — за згодою"}, {"label": "Запис назовні", "value": "ні"}],
             "assumptions": [],
             "secrets": [{"id": "token", "title": "API-ключ PeopleForce", "hint": "PeopleForce → Settings → API → Create key (права: лише читання відпусток)"}]}
            ```
            """)
        case "access":
            // MOD-23 (1): джерело за Cloudflare Access — агент вибрав вхід через браузер і пояснив, чому не легший.
            turn("Релізи з GitLab нашої команди", """
            Сервіс пускає лише через браузер — тому вхід кнопкою, команд у терміналі не буде.
            ```plan
            {"name": "Релізи", "id": "debug-releases", "zones": ["tab"],
             "rows": [{"label": "Дані", "value": "теги й пайплайни з gitlab.acme.dev — сирий список поза git"},
                      {"label": "Логіка", "value": "останній реліз кожного сервісу і де він зараз: staging / review / prod"},
                      {"label": "Як працює", "value": "дані оновлює скрипт раз на 30 хв, без агента"},
                      {"label": "Мережа", "value": "gitlab.acme.dev — за згодою"}],
             "assumptions": [],
             "access": {"service": "GitLab", "where": "gitlab.acme.dev за Cloudflare Access", "chosen": "login",
                        "key": "Service token Cloudflare Access видає адмін — у тебе його немає. Попросиш — перейду на нього, браузер не знадобиться.",
                        "connector": "Конектора GitLab за Cloudflare Access немає.",
                        "login": "Сервіс пускає лише так. Увійдеш один раз — Lebase сам попросить знову, коли сесія скінчиться (≈ 24 год)."}}
            ```
            """)
        default:
            turn(first, "@@ Мета || 3\nСпершу про те, навіщо він тобі.\n?? Хто веде справи? || лише я || я і родина")
            turn("лише я", """
            @@ Логіка || 1
            Дані нові, тож одразу про правила.
            ?? Що робити з готовими справами? || ховати через 7 днів || лишати назавжди || видаляти одразу
            ?? Чи потрібен дедлайн у справи? || ні, лише статус || так, дата || так, дата і нагадування
            ?? Скільки справ може бути в «роблю»? || без ліміту || до 3
            ??+ Що показувати в картці справи? || назва і статус || дедлайн || хто веде || нотатки
            """)
        }
        debugRuns = runs
        moduleCreation = c
        zvodkaShown = nil; inboxShown = false; moduleShown = nil
        moduleCreateShown = true
        MainWindowController.shared.show()
    }
}

// MARK: - MOD-02b: збірка модуля — живі дії і біля камери

extension AppModel {
    /// Збірка, що йде або щойно закінчилась: факти для `ModuleBuild.steps`, назва, відколи, скільки викликів.
    struct ModuleBuildNow {
        var facts: ModuleBuild.Facts
        var name: String
        var since: Date
        var endedAt: Date?
        var moduleId: String?
        var running: Bool
    }

    /// nil — у розмові «Новий модуль» ще не натискали «Створити модуль».
    /// `checkPassed: false` — не рахувати ✓-список (він читає файли модуля; біля камери під час збірки не потрібен).
    func moduleBuildNow(checkPassed: Bool = true) -> ModuleBuildNow? {
        guard let c = moduleCreation else { return nil }
        let builds = c.turns.filter { if case .moduleCreate(_, _, _, true) = $0 { return true }; return false }
        guard !builds.isEmpty else { return nil }
        let recs = builds.compactMap(runRecord(for:))
        let runningRuns = agent.runs.filter { r in builds.contains(r.record.kind) }
        let queued = builds.contains { runRecord(for: $0) == nil }
        let running = !runningRuns.isEmpty || queued || moduleCreateChecking
        var tools = runningRuns.flatMap { $0.live.filter { $0.kind == .tool }.map(\.text) }
        let m = createdModule
        // Стенограма наживо обрізається (400 рядків) — маніфест на диску означає, що крок «manifest.json» пройдено.
        if m != nil, !tools.contains(where: { $0.hasSuffix("manifest.json") }) { tools.insert("Write manifest.json", at: 0) }
        let data = moduleCreateData
        let source = data.flatMap { $0.isNew || $0.sourceTitle.isEmpty ? nil : $0.sourceTitle }
        let finished = !running && moduleCreateStage == .done
        let passed = finished && checkPassed && m.map { moduleInstallReport($0).canEnable } == true
        let name = m?.name ?? moduleCreateReplies.last { $0.plan != nil }?.plan?.name ?? "Модуль"
        let facts = ModuleBuild.Facts(tools: tools, source: source, checking: moduleCreateChecking,
                                      fixing: moduleCreateFixing && !runningRuns.isEmpty, attempt: m.flatMap { moduleCreateAttempts[$0.id] } ?? 0,
                                      finished: finished, passed: passed)
        return ModuleBuildNow(facts: facts, name: name, since: recs.map(\.startedAt).min() ?? Date(),
                              endedAt: running ? nil : recs.compactMap(\.endedAt).max(), moduleId: m?.id, running: running)
    }

    /// «Увімкнути» нового модуля (картка MOD-02 і біля камери MOD-02b): вибрані місця, «закріпити у вкладках» — якщо є місце
    /// (до `ModuleMenu.headerMax`, інакше модуль іде в «Модулі ▾»); з вкладкою — одразу відкрити.
    /// Не передане місце — як у плані (MOD-02c, `planChoice`), без плану — так.
    func enableNewModule(_ m: ModuleManifest, tab: Bool? = nil, today: Bool? = nil, commands: Bool? = nil, menubar: Bool? = nil, pin: Bool = true) {
        let zones = Set(ModuleZones.visible(m))
        let plan = planChoice(for: m)?.zones
        func want(_ v: Bool?, _ z: ModuleZone) -> Bool { (v ?? plan.map { $0.contains(z) } ?? true) && zones.contains(z) }
        let withTab = want(tab, .tab)
        let pinned = withTab && pin && ModuleMenu.canPin(m.id, pinned: pinnedModuleTabs.map(\.id))
        setModule(m.id) {
            $0.enabled = true; $0.tab = withTab; $0.today = want(today, .today); $0.commands = want(commands, .commands)
            $0.menubar = want(menubar, .menubar)
            $0.pinned = pinned
        }
        if pinned { setModulePinned(m.id, true) }
        if withTab { openModule(m.id) }
    }

    /// Номер ⌘ нової вкладки, якщо закріпити її зараз («закріпити у вкладках (⌘4)»), nil — немає місця або далі ⌘9.
    func nextPinnedShortcut() -> Int? {
        guard pinnedModuleTabs.count < ModuleMenu.headerMax else { return nil }
        let lastPinned = menuTabs.lastIndex { MenuTabs.moduleId($0) != nil } ?? (menuTabs.count - 1)
        let n = lastPinned + 2
        return n <= 9 ? n : nil
    }
}

/// MOD-02b «Екран створення — живі дії»: пʼять рядків людською мовою з подій агента, поруч таймер «2:14 · зазвичай 3–6 хв».
// MOD-02b
struct ModuleBuildSteps: View {
    let build: AppModel.ModuleBuildNow

    var body: some View {
        let steps = ModuleBuild.steps(build.facts)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("ЗБИРАЮ МОДУЛЬ").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted)
                Spacer(minLength: 8)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text("\(NotchLogic.clock(ctx.date.timeIntervalSince(build.since))) · \(ModuleBuild.usual)")
                        .font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.faint)
                }
            }
            ForEach(Array(steps.enumerated()), id: \.offset) { _, s in
                HStack(spacing: 8) {
                    marker(s.state).frame(width: 14)
                    Text(s.text).font(.z(size: 12)).foregroundStyle(s.state == .pending ? Z.faint : Z.text).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel((s.state == .done ? "готово: " : s.state == .active ? "зараз: " : "далі: ") + s.text)
            }
            Text("Можна закрити вікно — прогрес видно біля камери.").font(.z(size: 11)).foregroundStyle(Z.faint)
        }
        .padding(14)
        .frame(maxWidth: 460, alignment: .leading)
        .surface()
        .animation(Motion.appear(), value: steps.map(\.state))
    }

    @ViewBuilder private func marker(_ s: ModuleBuild.Step.State) -> some View {
        switch s {
        case .done: Image(systemName: "checkmark").font(.z(size: 10, weight: .bold)).foregroundStyle(Z.green)
        case .active: ProgressView().controlSize(.mini)
        case .pending: Text("·").font(.z(size: 12)).foregroundStyle(Z.faint)
        }
    }
}
