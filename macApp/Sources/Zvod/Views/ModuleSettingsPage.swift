import SwiftUI
import ZvodCore

// MOD-06, MOD-06a — налаштування модуля живуть у самій вкладці модуля: відкриваються ⚙ у шапці модуля,
// «зміни зберігаються одразу». MOD-06a: один шаблон для кожного модуля — Опис · Де видно · Група і синк · Власні поля
// (з маніфесту, одним блоком) · Версії · Дозволи · Експорт / Видалити. Бічна колонка Налаштування → Загальне → Вкладки і модулі (SET-09)
// лише описує модуль і веде сюди.

/// Куди відкрити модуль: панель чи «Налаштування». Один на аппку — ⚙ у шапці модуля, «Налаштувати» в SET-09,
/// «Налаштування модуля» з блоку на «Сьогодні» відкривають форму в головному вікні.
@MainActor
final class ModuleSettingsRoute: ObservableObject {
    static let shared = ModuleSettingsRoute()
    /// id модуля, у якого відкрито налаштування (⚙); nil — панель.
    @Published var settingsFor: String?
    /// Одразу прокрутити до «Власних полів» (`lebase://module?id=…&settings=1&fields=1`, перевірка вигляду).
    var scrollToFields = false
    /// Вибраний розділ панелі кожного модуля (`manifest.sections`), памʼятається між запусками — UserDefaults `moduleSections`.
    @Published var sections: [String: String] = UserDefaults.standard.dictionary(forKey: "moduleSections") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(sections, forKey: "moduleSections") }
    }

    /// Головне вікно → вкладка модуля → «Налаштування». Працює і для вимкненого модуля (MainWindow показує його сторінку).
    func open(_ id: String, model: AppModel) {
        settingsFor = id
        model.moduleEditing = false
        model.openModule(id)
    }

    /// З вікна Налаштувань: закрити його і відкрити форму в головному вікні.
    func openFromSettings(_ id: String, model: AppModel) {
        SettingsOpener.goToApp { self.open(id, model: model) }
    }
}

@MainActor
final class ModuleSettingsUIState: ObservableObject {
    @Published var values: [String: SettingValue] = [:]
    @Published var loadedFor: String?
    @Published var customGroup = ""
    @Published var customShown = false
    /// «Де видно» → «змінити»: розгорнути перемикачі місць.
    @Published var placesOpen = false
    /// Версії (git log папки модуля) — поза body.
    @Published var versions: [GitCommit] = []
    @Published var confirmDelete = false
    @Published var deleteData: ModuleData.Removal?
    /// «Опис і правила» (`brief.md`) і референси модуля — читаються в `load`, не в body.
    @Published var brief: String?
    @Published var refs: [String] = []
    @Published var briefOpen = false
    /// Які ключі скрипта вже є в Keychain (id) — читається в `load`, не в body.
    @Published var savedSecrets: Set<String> = []
}

/// MOD-06a: форма модуля — одна колонка в однаковому для всіх модулів порядку.
// MOD-06, MOD-06a
struct ModuleSettingsPage: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    @StateObject private var ui = ModuleSettingsUIState()

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(spacing: 14) {
                if let d = manifest.description, !d.isEmpty {
                    ModuleFormCard("Опис") {
                        Text(d).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                            .padding(EdgeInsets(top: 6, leading: 16, bottom: 12, trailing: 16))
                    }
                }
                briefCard
                placesCard
                groupSyncCard
                ModuleAgentAccountCard(manifest: manifest)
                ModuleDataSettings(manifest: manifest, openThread: openThread)
                // MOD-23 (3): «ВХІД» — окрема картка замість поля «вставте токен», одразу після «Дані» (синк).
                if manifest.login != nil {
                    ModuleFormCard("Вхід") { ModuleLoginSection(manifest: manifest) }
                }
                customFieldsCard.id("fields")
                versionsCard
                permissionsCard
                HStack(spacing: 8) {
                    Button("Експортувати…") { model.exportModule(manifest.id) }.buttonStyle(PillButtonStyle())
                        .help(".lebasemodule: маніфест, код і README — без даних, твоїх налаштувань і секретів")
                    // MOD-11d: свій модуль — розробникам, з переглядом «що піде».
                    if ModuleShare.isOwn(manifest, builtinIds: Set(BuiltinModules.all.map(\.id))) {
                        Button("Поділитися з розробниками…") { ModuleShareWindow.show(module: manifest.id) }.buttonStyle(PillButtonStyle())
                    }
                    Spacer()
                    Button("Видалити модуль…") {
                        ui.deleteData = ModuleData.removal(manifest, lebase: model.lebase.root)
                        ui.confirmDelete = true
                    }
                    .buttonStyle(PillButtonStyle(danger: true))
                }
                .padding(.horizontal, 2)
            }
            .frame(maxWidth: 760, alignment: .top)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(.bottom, 8)
        }
        .scrollIndicators(.automatic)
        .onAppear {
            load()
            if ModuleSettingsRoute.shared.scrollToFields {
                ModuleSettingsRoute.shared.scrollToFields = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { proxy.scrollTo("fields", anchor: .top) }
            }
        }
        .onChange(of: manifest.id) { _, _ in load() }
        .onChange(of: manifest.version) { _, _ in loadVersions(); loadBrief() }
        // ST-22: як у SET-09 — «і дані модуля» опцією.
        .sheet(isPresented: $ui.confirmDelete) {
            let data = ui.deleteData
            let folders = data.map { $0.folders.map { "\($0)/" }.joined(separator: ", ") }
            ConfirmDialog(
                title: "Видалити модуль «\(manifest.name)»?",
                message: "Папка модуля і його скіл зникнуть з бази."
                    + (folders.map { " Дані в \($0) лишаться — їх можна видалити окремо." } ?? " Дані модуля (його файли в базі) лишаться.")
                    + " Відновити — з історії змін.",
                option: data.map { "видалити і дані модуля (\($0.summary))" },
                confirm: "Видалити",
                cancel: { ui.confirmDelete = false }
            ) { withData in
                ui.confirmDelete = false
                ModuleSettingsRoute.shared.settingsFor = nil
                model.deleteModule(manifest.id, dataFiles: withData ? (data?.files ?? []) : [])
            }
        }
        }
    }

    private func load() {
        guard ui.loadedFor != manifest.id else { return }
        ui.loadedFor = manifest.id
        ui.values = ModuleAPI.settings(manifest, lebase: model.lebase.root)
        ui.customShown = false
        ui.customGroup = ""
        ui.placesOpen = false
        ui.briefOpen = false
        loadBrief()
        loadSecrets()
        loadVersions()
    }

    private func loadSecrets() {
        ui.savedSecrets = Set(manifest.declaredSecrets.map(\.id).filter { ModuleSecrets.has(module: manifest.id, id: $0) })
    }

    private func loadBrief() {
        ui.brief = ModuleBrief.read(moduleId: manifest.id, root: model.lebase.root)
        ui.refs = ModuleRefs.list(moduleId: manifest.id, root: model.lebase.root)
    }

    // «Опис і правила» — brief.md: що зʼясували в розпитуванні; агент читає його перед кожною зміною. MOD-06b.
    @ViewBuilder private var briefCard: some View {
        if let b = ui.brief {
            ModuleFormCard("Опис і правила") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("Мета, дані, правила й припущення модуля. Агент читає це перед кожною зміною і оновлює, якщо логіка змінилась.")
                            .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        LinkButton(title: ui.briefOpen ? "Згорнути" : "Показати") { withMotion(Motion.appear()) { ui.briefOpen.toggle() } }
                    }
                    if ModuleBrief.isDerived(b) {
                        Text("Складено з коду, а не з розмови — перевір, чи правила такі").font(.z(size: 12)).foregroundStyle(Z.yellow)
                    }
                    if ui.briefOpen {
                        MarkdownView(text: ModuleBrief.display(b), base: model.lebase.root, size: 13, showFrontmatter: false)
                        if !ui.refs.isEmpty {
                            AttachmentGallery(refs: Attachments.refs(in: ui.refs.map { "![](\($0))" }.joined(separator: " ")))
                        }
                    }
                }
                .padding(EdgeInsets(top: 6, leading: 16, bottom: 12, trailing: 16))
            }
        }
    }

    private func loadVersions() {
        let id = manifest.id, repo = model.lebase.root
        let state = ui
        Task.detached {
            let v = AppModel.moduleVersions(id, repo: repo)
            await MainActor.run { if state.loadedFor == id { state.versions = v } }
        }
    }

    // MARK: Власні поля — з маніфесту, одним блоком

    @ViewBuilder private var customFieldsCard: some View {
        let sections = ModuleSettingsForm.sections(manifest.settings ?? [])
        ModuleFormCard("Власні поля модуля") {
            if sections.isEmpty {
                Text("У модуля поки немає власних полів. Попроси агента нижче — він додасть потрібне сюди.")
                    .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(EdgeInsets(top: 6, leading: 16, bottom: 10, trailing: 16))
            }
            ForEach(Array(sections.enumerated()), id: \.element.title) { si, s in
                if sections.count > 1 {
                    Text(s.title).font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                        .padding(EdgeInsets(top: si == 0 ? 6 : 12, leading: 16, bottom: 0, trailing: 16))
                }
                ForEach(Array(s.settings.enumerated()), id: \.element.key) { i, setting in
                    ModuleFormRow(setting.title, hint: setting.hint, divider: i > 0) { control(setting) }
                }
            }
            // Ключі скрипта синку (module-scripts.md): значення — лише в Keychain (MOD-06b).
            if !manifest.declaredSecrets.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Ключі").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                    ForEach(manifest.declaredSecrets) { k in
                        ModuleSecretField(secret: k, saved: ui.savedSecrets.contains(k.id),
                                          save: { v in try? ModuleSecrets.set(module: manifest.id, id: k.id, value: v); loadSecrets()
                                                  model.setModule(manifest.id) { $0.syncPaused = false }; model.syncModule(manifest) },
                                          remove: { ModuleSecrets.delete(module: manifest.id, id: k.id); loadSecrets() })
                    }
                    if ui.savedSecrets.count < manifest.declaredSecrets.count {
                        Text("Без ключа дані не оновлюватимуться.").font(.z(size: 12)).foregroundStyle(Z.yellow)
                    }
                    Text("Ключ зберігається в Keychain цього Mac і не потрапляє в базу, git, експорт модуля чи до агента.")
                        .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
                }
                .padding(EdgeInsets(top: 11, leading: 16, bottom: 12, trailing: 16))
                .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Немає потрібного?").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                ModuleAskAgent(manifest: manifest, onSent: openThread)
            }
            .padding(EdgeInsets(top: 11, leading: 16, bottom: 14, trailing: 16))
            .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
        }
    }

    // MARK: Версії і дозволи

    private var versionsCard: some View {
        let entries = ModuleVersions.group(ui.versions.map { ($0.sha, $0.subject) }, current: manifest.version)
        return ModuleFormCard("Версії") {
            if entries.isEmpty {
                ModuleFormRow("v\(manifest.version)", divider: false) {
                    Text("ще не збережено").font(.z(size: 13)).foregroundStyle(Z.muted).padding(.top, 4)
                }
            }
            ForEach(Array(entries.prefix(3).enumerated()), id: \.element.sha) { i, e in
                ModuleFormRow("v\(e.version)", divider: i > 0) {
                    HStack(spacing: 8) {
                        Text(e.title).font(.z(size: 13)).lineLimit(1).help(e.title)
                        if i == 0 { Text("поточна").font(.z(size: 12)).foregroundStyle(Z.green) }
                    }
                    .padding(.top, 4)
                }
            }
            if let prev = entries.dropFirst().first {
                HStack {
                    LinkButton(title: "Відкотити до v\(prev.version)") { model.revertModule(manifest.id, to: prev.sha) }
                        .help("Нова версія з кодом v\(prev.version); теперішня лишається в історії")
                    Spacer()
                }
                .padding(EdgeInsets(top: 4, leading: 16, bottom: 12, trailing: 16))
            }
        }
    }

    private var permissionsCard: some View {
        func dirs(_ p: [String]) -> String {
            p.isEmpty ? "нічого" : p.map { $0.replacingOccurrences(of: "/**", with: "/").replacingOccurrences(of: "**", with: "уся база") }.joined(separator: ", ")
        }
        return ModuleFormCard("Дозволи") {
            ModuleFormRow("Читає", divider: false) { mono(dirs(manifest.reads)) }
            ModuleFormRow("Пише") { mono(dirs(manifest.writes)) }
            ModuleFormRow("Мережа", hint: "приватне і .git — ніколи") {
                Text(manifest.net.isOn ? manifest.net.label : "немає").font(.z(size: 13)).padding(.top, 4)
            }
            // MOD-11e: «Через аппку» — словами; з мережею — те саме жовте попередження, що в картці імпорту.
            let via = ModuleBaseAPI.describe(manifest)
            if !via.isEmpty {
                ModuleFormRow("Через аппку", hint: "приватне — ніколи") {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(via.joined(separator: "; ")).font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
                        if let w = ModuleImportReview.rightsWarnings(manifest).first(where: { $0.contains("має мережу") }) {
                            Text("! " + w).font(.z(size: 12)).foregroundStyle(Z.yellow).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.top, 4)
                }
            }
            // MOD-11f: локальна модель — стата підказок модуля; вимкнена в Лабораторії — жовта причина з переходом;
            // назавжди недоступна — приглушено. Модуль працює і без неї.
            if ModuleAI.wants(manifest) {
                ModuleFormRow("Модель") {
                    let on = UserDefaults.standard.bool(forKey: LocalModel.enabledKey), st = LocalModel.status
                    VStack(alignment: .leading, spacing: 3) {
                        Text("локальна · \(ModuleAI.rightDetail)" + (on ? "" : " · модель вимкнена в Лабораторії"))
                            .font(.z(size: 13)).foregroundStyle(st.isPermanent ? Z.muted : on ? Z.text : Z.yellow)
                        if st.isPermanent {
                            Text("недоступна на цьому Mac — потрібна macOS 26 і Apple Intelligence · модуль працює і без неї").font(.z(size: 12)).foregroundStyle(Z.faint)
                        } else if !on {
                            HStack(spacing: 4) {
                                LinkButton(title: "Увімкнути в Лабораторії") { SettingsOpener.open(section: .lab) }.fixedSize()
                                Text("· модуль працює і без неї").font(.z(size: 12)).foregroundStyle(Z.faint)
                            }
                        } else if let line = ModuleAI.statsLine(LocalModelStats.load(lebase: model.lebase.root).kinds[ModuleAI.statKind(manifest.id)]) {
                            HStack(spacing: 4) {
                                Text(line + " ·").font(.z(size: 12)).foregroundStyle(Z.muted)
                                // MOD-11f: «що це?» — Лабораторія, рядок «Локальна модель» (там і «Що робила»).
                                LinkButton(title: "що це?") { SettingsOpener.open(section: .lab) }.fixedSize()
                            }
                        }
                    }
                    .padding(.top, 4)
                }
            }
            // MOD-21a: «Не питати» для задач агенту від модуля; рядка немає, поки довіри немає (в імпортованого — ніколи).
            if let trust = ModuleAgentAsk.trustLine(manifest, state: model.moduleState(manifest.id)) {
                ModuleFormRow("Просить агента") {
                    HStack(spacing: 10) {
                        Text(trust).font(.z(size: 13))
                        Spacer()
                        LinkButton(title: "Питати знову") { model.setModule(manifest.id) { $0.agentTrust = nil } }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    private func mono(_ t: String) -> some View {
        Text(t).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.text).padding(.top, 5).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private func control(_ s: ModuleManifest.Setting) -> some View {
        switch s.type {
        case "bool":
            Toggle("", isOn: Binding(get: { if case .bool(let b) = ui.values[s.key] { return b }; return false },
                                     set: { set(s.key, .bool($0)) }))
                .toggleStyle(.switch).labelsHidden().controlSize(.small)
        case "number":
            let v: Double = { if case .number(let d) = ui.values[s.key] { return d }; return s.min ?? 0 }()
            HStack(spacing: 0) {
                stepButton("−", label: "Менше") { set(s.key, .number(max(s.min ?? -1e9, v - 1))) }
                Text(v.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(v))" : "\(v)")
                    .font(.z(size: 13, weight: .semibold)).frame(minWidth: 40, minHeight: 28)
                stepButton("+", label: "Більше") { set(s.key, .number(min(s.max ?? 1e9, v + 1))) }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Z.line))
        case "choice":
            SSegmented(options: (s.options ?? []).map { ($0, $0) }, selection: Binding(
                get: { if case .string(let x) = ui.values[s.key] { return x }; return s.options?.first ?? "" },
                set: { set(s.key, .string($0)) }))
        case "multi":
            // MOD-06: кілька варіантів — чипи з ✓.
            let on: [String] = { if case .list(let l) = ui.values[s.key] { return l }; return [] }()
            FlowRow {
                ForEach(s.options ?? [], id: \.self) { o in
                    let sel = on.contains(o)
                    Button {
                        let next = sel ? on.filter { $0 != o } : (s.options ?? []).filter { on.contains($0) || $0 == o }
                        set(s.key, .list(next))
                    } label: {
                        Text((sel ? "✓ " : "") + o).font(.z(size: 12, weight: sel ? .semibold : .regular))
                            .foregroundStyle(sel ? Z.accentText : Z.text2)
                            .padding(.horizontal, 10).frame(height: 26).fixedSize()
                            .background(sel ? Z.accent.opacity(0.14) : Z.raised, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(sel ? Z.accent.opacity(0.5) : Z.line))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(sel ? .isSelected : [])
                }
            }
        case "time":
            // MOD-06: «Коли» — час і дні.
            let tv = ui.values[s.key]?.timeValue ?? s.default?.timeValue ?? ("09:00", "weekdays")
            HStack(spacing: 10) {
                ModuleTimeField(value: tv.time) { t in set(s.key, .dict(["time": t, "days": tv.days])) }
                SSegmented(options: [("weekdays", "Пн–Пт"), ("daily", "щодня")], selection: Binding(
                    get: { tv.days }, set: { d in set(s.key, .dict(["time": tv.time, "days": d])) }))
            }
        default:
            TextField("", text: Binding(get: { if case .string(let x) = ui.values[s.key] { return x }; return "" },
                                        set: { set(s.key, .string($0)) }))
                .textFieldStyle(ZFieldStyle()).frame(maxWidth: 280)
        }
    }

    private func stepButton(_ t: String, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.z(size: 14)).frame(width: 30, height: 28).background(Z.raised).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(label)
    }

    /// Зміна — одразу в `settings.json`, без агента і без нової версії; пакетний коміт як для даних модуля.
    private func set(_ key: String, _ v: SettingValue) {
        ui.values[key] = v
        try? ModuleAPI.saveSettings(ui.values, module: manifest.id, lebase: model.lebase.root)
        var settingsOnly = manifest
        settingsOnly.writes = [".lebase/modules/\(manifest.id)/settings.json"]
        model.moduleWrote(settingsOnly)
    }

    // MARK: Де видно; група і синк

    /// Чипи місць: «вкладка ⌘4» / «у «Модулі ▾»», «блок «Сьогодні»», «⌘K».
    private var placeChips: [String] {
        let m = manifest
        let st = model.moduleState(m.id) ?? ModuleState(id: m.id)
        var out: [String] = []
        if m.placement.tab == true, m.panel != nil, st.tab {
            out.append(st.pinned ? model.shortcutNumber(module: m.id).map { "вкладка ⌘\($0)" } ?? "вкладка" : "у «Модулі ▾»")
        }
        if m.placement.today == true, m.widget != nil, st.today { out.append("блок «Сьогодні»") }
        if !(m.commands ?? []).isEmpty, st.commands { out.append("⌘K") }
        if ModuleZones.visible(m).contains(.menubar), st.showsMenubar { out.append("menu bar") }
        if ModuleZones.visible(m).contains(.quick), st.quick ?? true { out.append("⌥Space") }
        return out
    }

    private var placesCard: some View {
        let chips = placeChips
        return ModuleFormCard("Де видно") {
            FlowRow {
                ForEach(chips, id: \.self) { p in
                    Text(p).font(.z(size: 11)).foregroundStyle(Z.accentText).fixedSize().padding(.horizontal, 7).frame(height: 20)
                        .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                }
                if chips.isEmpty { Text("ніде — лише налаштування").font(.z(size: 12)).foregroundStyle(Z.muted).frame(height: 20) }
                LinkButton(title: ui.placesOpen ? "готово" : "змінити") { withMotion(Motion.appear()) { ui.placesOpen.toggle() } }
                    .frame(height: 20)
            }
            .padding(EdgeInsets(top: 6, leading: 16, bottom: ui.placesOpen ? 6 : 12, trailing: 16))
            if ui.placesOpen { placeToggles.transition(Motion.rise()) }
        }
    }

    /// «Група і синк»: група в «Модулі ▾» (MOD-10b) і коротко про оновлення; подробиці синку — картка «Дані» нижче.
    @ViewBuilder private var groupSyncCard: some View {
        let m = manifest
        let st = model.moduleState(m.id) ?? ModuleState(id: m.id)
        let menu = m.placement.tab == true && m.panel != nil
        if menu || m.sync != nil {
            ModuleFormCard("Група і синк") {
                if menu { groupRow(m, st, divider: false) }
                ModuleFormRow("Оновлення", divider: menu) {
                    Text(syncSummary).font(.z(size: 13)).foregroundStyle(Z.text).padding(.top, 4)
                }
            }
        }
    }

    /// «15 хв · агент · ост. 09:00 ✓», «вручну · агент · ще не оновлювалось», «без синку — дані пише сам модуль».
    private var syncSummary: String {
        guard let sync = manifest.sync else { return "без синку — дані пише сам модуль" }
        let every = model.syncEvery(manifest) ?? sync.every
        let s = model.syncStatus(for: manifest)
        var parts = [ModuleSync.choices.first { $0.0 == every }?.1 ?? every ?? "вручну", ModuleSync.whoLabel(manifest)]
        if s.paused { parts.append("на паузі") }
        if let at = s.lastAt {
            let t = Calendar.current.isDateInToday(at) ? DateFormats.HHmm.string(from: at) : DateFormats.ddMM.string(from: at)
            parts.append("ост. \(t) " + (s.ok == true ? "✓" : "✗"))
        } else { parts.append("ще не оновлювалось") }
        return parts.joined(separator: " · ")
    }

    private var placeToggles: some View {
        let m = manifest
        let st = model.moduleState(m.id) ?? ModuleState(id: m.id)
        let menu = m.placement.tab == true && m.panel != nil
        var rows: [AnyView] = []
        if menu {
            let n = model.shortcutNumber(module: m.id)
            rows.append(AnyView(ModuleFormRow("Вкладка в меню", hint: st.tab ? (n.map { "⌘\($0) · порядок — перетягни вкладку" } ?? "порядок — перетягни вкладку") : "лише ⌘K і бічна панель", divider: false) {
                Toggle("", isOn: Binding(get: { st.tab }, set: { v in model.setModule(m.id) { $0.tab = v } })).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }))
            if st.tab {
                rows.append(AnyView(ModuleFormRow("Закріплено у вкладках", hint: st.pinned ? nil : "лише в «Модулі ▾», без ⌘N", divider: true) {
                    Toggle("", isOn: Binding(get: { st.pinned }, set: { v in model.setModulePinned(m.id, v) })).toggleStyle(.switch).labelsHidden().controlSize(.small)
                }))
            }
        }
        if m.placement.today == true, m.widget != nil {
            rows.append(AnyView(ModuleFormRow("Віджет на «Сьогодні»", divider: !rows.isEmpty) {
                Toggle("", isOn: Binding(get: { st.today }, set: { v in model.setModule(m.id) { $0.today = v } })).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }))
        }
        if !(m.commands ?? []).isEmpty {
            rows.append(AnyView(ModuleFormRow("Команди в ⌘K", hint: (m.commands ?? []).map { "«\($0.title)»" }.joined(separator: ", "), divider: !rows.isEmpty) {
                Toggle("", isOn: Binding(get: { st.commands }, set: { v in model.setModule(m.id) { $0.commands = v } })).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }))
        }
        // MOD-12a: режим у ⌥Space.
        if ModuleZones.visible(m).contains(.quick) {
            rows.append(AnyView(ModuleFormRow("Режим у ⌥Space", hint: "«\(m.quick?.mode ?? "")» поруч із «Задача / Нотатка» · Tab або «/»", divider: !rows.isEmpty) {
                Toggle("", isOn: Binding(get: { st.quick ?? true }, set: { v in model.setModule(m.id) { $0.quick = v } })).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }))
        }
        // MOD-06a «Де видно», OUT-02c: рядок у блоці «МОДУЛІ» menu bar.
        if ModuleZones.visible(m).contains(.menubar) {
            rows.append(AnyView(ModuleFormRow("Рядок у menu bar", hint: "у блоці «МОДУЛІ» · до 3 модулів за порядком вкладок", divider: !rows.isEmpty) {
                Toggle("", isOn: Binding(get: { st.showsMenubar }, set: { v in model.setModule(m.id) { $0.menubar = v } })).toggleStyle(.switch).labelsHidden().controlSize(.small)
            }))
        } else if !rows.isEmpty {
            // MOD-06a: модуль не пише рядок для menu bar — перемикач видно, але вимкнений, з причиною.
            rows.append(AnyView(ModuleFormRow("Рядок у menu bar", hint: "модулю нема що показати в menu bar", divider: true) {
                Toggle("", isOn: .constant(false)).toggleStyle(.switch).labelsHidden().controlSize(.small).disabled(true)
            }.opacity(0.55)))
        }
        return VStack(spacing: 0) {
            if rows.isEmpty {
                Text("Модуль не просить жодного місця — лише налаштування").font(.z(size: 13)).foregroundStyle(Z.muted)
                    .padding(EdgeInsets(top: 4, leading: 16, bottom: 12, trailing: 16))
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in r }
        }
        .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    /// MOD-10b: група модуля в «Модулі ▾» і бічній панелі. З маніфесту чи сфери — лише початкова, людина міняє тут.
    private func groupRow(_ m: ModuleManifest, _ st: ModuleState, divider: Bool) -> some View {
        let kind = m.sphere.flatMap { c in model.spheres.first { $0.code == ProjectCode(c).normalized.code }?.kind }
        let derived = ModuleMenu.group(override: nil, manifest: m.group, sphereKind: kind)
        let current = ModuleMenu.group(override: st.group, manifest: m.group, sphereKind: kind)
        let choice = ui.customShown ? .custom : ModuleSettingsForm.groupChoice(current)
        return ModuleFormRow("Група", hint: "видно в «Модулі ▾» і в бічній панелі", divider: divider) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 2) {
                    ForEach(ModuleSettingsForm.GroupChoice.allCases, id: \.self) { c in
                        let sel = c == choice
                        Button {
                            switch c {
                            case .work, .personal:
                                ui.customShown = false
                                setGroup(m, c.title, derived: derived)
                            case .custom:
                                ui.customGroup = choice == .custom ? (current ?? "") : ""
                                ui.customShown = true
                            }
                        } label: {
                            Text(c == .custom && choice == .custom && !ui.customShown ? (current ?? c.title) : c.title)
                                .font(.z(size: 12, weight: sel ? .semibold : .regular)).foregroundStyle(sel ? Z.text : Z.muted)
                                .padding(.horizontal, 10).frame(height: 24)
                                .background(sel ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 7))
                                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(sel ? Z.accent : .clear, lineWidth: 2))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Z.sidebar, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.hairline))
                .fixedSize()
                if ui.customShown {
                    HStack(spacing: 8) {
                        TextField("Назва групи", text: $ui.customGroup).textFieldStyle(ZFieldStyle()).frame(maxWidth: 200)
                            .onSubmit { saveCustom(m, derived: derived) }
                        Button("Готово") { saveCustom(m, derived: derived) }.buttonStyle(PillButtonStyle())
                            .disabled(ui.customGroup.trimmed.isEmpty)
                    }
                }
            }
        }
    }

    private func saveCustom(_ m: ModuleManifest, derived: String?) {
        guard !ui.customGroup.trimmed.isEmpty else { return }
        setGroup(m, ui.customGroup, derived: derived)
        ui.customShown = false
    }

    private func setGroup(_ m: ModuleManifest, _ value: String, derived: String?) {
        let g = ModuleSettingsForm.groupOverride(value, derived: derived)
        model.setModule(m.id) { $0.group = g }
    }

    /// «Змінити словами» / «Немає потрібного?» — тред модуля праворуч на панелі.
    private func openThread() {
        if model.moduleState(manifest.id)?.enabled == false { model.setModule(manifest.id) { $0.enabled = true } }
        ModuleSettingsRoute.shared.settingsFor = nil
        model.moduleEditing = true
    }
}

/// Картка форми модуля: заголовок великими літерами і рядки «підпис — поле».
struct ModuleFormCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) { self.title = title; self.content = content }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.muted)
                .padding(EdgeInsets(top: 12, leading: 16, bottom: 2, trailing: 16))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
    }
}

/// Рядок форми MOD-06: підпис 180 pt ліворуч, поле справа, сірий підпис під полем; риска над рядком, крім першого.
struct ModuleFormRow<Content: View>: View {
    let label: String
    var hint: String?
    var divider: Bool
    @ViewBuilder var content: () -> Content

    init(_ label: String, hint: String? = nil, divider: Bool = true, @ViewBuilder content: @escaping () -> Content) {
        self.label = label; self.hint = hint; self.divider = divider; self.content = content
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Text(label).font(.z(size: 13)).foregroundStyle(Z.text2).frame(width: 180, alignment: .leading).padding(.top, 5)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                content()
                if let hint, !hint.isEmpty {
                    Text(hint).font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 1)
        }
        .padding(.horizontal, 16).padding(.vertical, 11)
        .overlay(alignment: .top) { if divider { Rectangle().fill(Z.hairline).frame(height: 1) } }
    }
}


// MOD-06d
/// «Акаунт агента»: яким профілем Claude ідуть задачі модуля. Лише коли профілів 2+ (з одним аппка просто бере його).
/// Типово — як у сфери модуля; вибраний без входу — червоний рядок «Увійти / Вибрати інший».
struct ModuleAgentAccountCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var accounts = ClaudeAccountState.shared
    let manifest: ModuleManifest

    var body: some View {
        let profiles = model.agent.knownProfiles
        if profiles.count >= 2 {
            let st = model.moduleState(manifest.id)
            let chosen = st?.agentProfile
            let sphereDir = model.agent.configDir(for: manifest.sphere)
            let sphereName = manifest.sphere.map { model.sphereTitle(ProjectCode($0)) }
            ModuleFormCard("Агент") {
                // MOD-06d: «Сфера» модуля над акаунтом — звідки «як у сфери».
                ModuleFormRow("Сфера", divider: false) {
                    HStack(spacing: 5) {
                        if let sp = manifest.sphere {
                            Circle().fill(model.sphereColor(ProjectCode(sp))).frame(width: 7, height: 7)
                            Text(model.sphereTitle(ProjectCode(sp))).font(.z(size: 12)).foregroundStyle(Z.text2)
                        } else {
                            Text("без сфери — типовий акаунт").font(.z(size: 12)).foregroundStyle(Z.muted)
                        }
                    }
                    .padding(.top, 5)
                }
                ModuleFormRow("Акаунт агента", hint: chosen == nil ? sphereName.map { "задачі модуля йдуть акаунтом сфери «\($0)»" } : nil) {
                    Menu {
                        Button { model.setModule(manifest.id) { $0.agentProfile = nil } } label: {
                            Text("Як у сфери · " + label(sphereDir))
                        }
                        Divider()
                        ForEach(Array(profiles.enumerated()), id: \.offset) { _, dir in
                            Button { model.setModule(manifest.id) { $0.agentProfile = dir ?? "" } } label: {
                                Text(AgentProfileRoute.shortName(dir).capitalizedFirst + " · " + label(dir) + (loggedOut(dir) ? " · не увійшов" : ""))
                            }
                        }
                        Divider()
                        Button("Профілі Claude…") { SettingsOpener.open(section: .agent, anchor: "agentMore") }
                    } label: {
                        Text(current(chosen, sphereDir: sphereDir)).font(.z(size: 12))
                    }
                    .menuStyle(.button).buttonStyle(PillButtonStyle()).fixedSize()
                    if let c = chosen, loggedOut(c.isEmpty ? nil : c) {
                        HStack(spacing: 10) {
                            Text("Профіль не увійшов — задачі модуля не запустяться").font(.z(size: 12)).foregroundStyle(Z.red)
                            Spacer(minLength: 0)
                            Button("Увійти") { login(c.isEmpty ? nil : c) }.buttonStyle(PillButtonStyle(primary: true))
                            LinkButton(title: "Вибрати інший") { model.setModule(manifest.id) { $0.agentProfile = nil } }.fixedSize()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .background(Z.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    }
                }
            }
            .onAppear { accounts.refresh(claude: model.agent.claudePath, dirs: profiles) }
        }
    }

    private func label(_ dir: String?) -> String {
        let t = accounts.profile(dir).map { [$0.account, $0.plan].compactMap { $0 }.joined(separator: " · ") } ?? ""
        return t.isEmpty ? AgentProfileRoute.shortName(dir) : t
    }

    private func current(_ chosen: String?, sphereDir: String?) -> String {
        guard let c = chosen else { return "Як у сфери · " + label(sphereDir) }
        let dir = c.isEmpty ? nil : c
        return AgentProfileRoute.shortName(dir).capitalizedFirst + " · " + label(dir)
    }

    private func loggedOut(_ dir: String?) -> Bool { accounts.profile(dir)?.loggedIn == false }

    private func login(_ dir: String?) {
        if let dir { PauseBanner.openLoginCommand("CLAUDE_CONFIG_DIR=\(ShellQuote.sh(dir)) claude auth login") }
        else { PauseBanner.openLoginCommand("claude auth login") }
    }
}


/// Поле часу «09:00»: правиться як текст, зберігається лише правильний час (`SettingValue.normalizedTime`), інакше — повертається.
private struct ModuleTimeField: View {
    let value: String
    let commit: (String) -> Void
    @StateObject private var text = TextBox()

    var body: some View {
        TextField("", text: $text.text, prompt: Text("09:00"))
            .textFieldStyle(ZFieldStyle()).font(.z(size: 13, design: .monospaced)).frame(width: 72)
            .onAppear { text.text = value }
            .onChange(of: value) { _, v in text.text = v }
            .onSubmit(save)
            .onChange(of: text.text) { _, v in if let t = SettingValue.normalizedTime(v), v.count >= 4, t != value { commit(t) } }
            .accessibilityLabel("Час")
    }

    private func save() {
        if let t = SettingValue.normalizedTime(text.text) { commit(t); text.text = t } else { text.text = value }
    }
}
