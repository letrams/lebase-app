import SwiftUI
import ZvodCore

// MARK: - Сфери

extension Notification.Name {
    /// ⌘K «Нова сфера» — відкрити форму в Налаштування → Сфери.
    static let newSphereRequested = Notification.Name("lebase.newSphereRequested")
}

@MainActor
final class SpheresUIState: ObservableObject {
    /// ⌘K «Нова сфера» до того, як вікно налаштувань створено: форма відкриється в `onAppear`.
    static var requestAdd = false

    @Published var editing: String?
    @Published var title = ""
    @Published var about = ""
    @Published var kind = "work"
    @Published var color = LebaseConfig.palette[0]

    // «Нова сфера» (ONB-04a / 04b).
    @Published var adding = false
    @Published var wordsMode = false
    @Published var newTitle = ""
    @Published var newKind = "work"
    @Published var newColor: String?
    @Published var newAbout = ""
    @Published var newSources: Set<String> = []
    /// ONB-04b: канали / папки всередині джерел з «Описати словами» (джерело → що саме); знятий чип джерела — без них.
    @Published var newRoutes: [String: [String]] = [:]
    @Published var newFocus = false
    @Published var words = ""
    @Published var wordsBusy = false
    @Published var wordsError: String?
    @Published var wordsFilled: String?

    // SET-02a / 02b.
    @Published var removal: Removal?
    @Published var blocked: Blocked?

    enum Choice: Hashable { case archive, move, delete }

    struct Removal: Identifiable {
        let code: String
        var choice: Choice
        var target: String?
        var id: String { code }
    }

    struct Blocked: Identifiable {
        let code: String
        let reason: SphereRemovalBlocker
        let then: Choice
        var id: String { code }
    }

    func resetNew() {
        adding = false; wordsMode = false; newTitle = ""; newKind = "work"; newColor = nil; newAbout = ""
        newSources = []; newRoutes = [:]; newFocus = false; words = ""; wordsBusy = false; wordsError = nil; wordsFilled = nil
    }
}

/// SET-02 «Налаштування → Сфери»: список з кольором, описом, лічильниками і «⋯» (SET-02b); фокус ⌘⇧S; архів з «Повернути».
struct SpheresSettings: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var ui = SpheresUIState()

    static let kinds: [(String, String)] = [("work", "робота"), ("client", "клієнт"), ("pet", "пет"), ("study", "навчання"),
                                            ("personal", "особисте"), ("other", "інше")]
    /// Типи у формі ONB-04a — повними назвами.
    static let kindsLong: [(String, String)] = [("work", "Робота"), ("client", "Клієнт / консалтинг"), ("pet", "Пет-проєкт"),
                                                ("study", "Навчання"), ("personal", "Особисте"), ("other", "Інше")]

    var body: some View {
        let all = model.spheres
        VStack(spacing: 14) {
            SCard("Сфери") {
                ForEach(all.filter { !$0.isArchived }) { sp in
                    if ui.editing == sp.code { editor(sp) } else { row(sp) }
                }
                if ui.adding {
                    newSphereForm.padding(16)
                } else {
                    HStack {
                        LinkButton(title: "+ Додати сферу") { ui.adding = true }
                        Spacer()
                        SHint("сфера = секція «## Назва» у tasks.md, папка projects/<код>/, колір і фільтр")
                    }
                    .padding(16)
                }
            }
            SCard("Фокус · ⌘⇧S") {
                SRow("Сфера фокусу") {
                    VStack(alignment: .leading, spacing: 4) {
                        Menu {
                            ForEach(all.filter { !$0.isArchived }) { sp in Button(sp.title) { model.focusProject = ProjectCode(sp.code) } }
                        } label: {
                            HStack(spacing: 8) {
                                Circle().fill(model.sphereColor(model.focusProject)).frame(width: 8, height: 8)
                                Text(model.sphereTitle(model.focusProject)).font(.z(size: 13))
                                Image(systemName: "chevron.down").font(.z(size: 10)).foregroundStyle(Z.faint)
                            }
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
                        }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        SHint("лише вона у вкладках, борді, календарі й мітах")
                    }
                }
                SRow("Сповіщення інших сфер") {
                    VStack(alignment: .leading, spacing: 4) {
                        SSwitch("глушити, поки фокус увімкнено", isOn: Binding(get: { UserDefaults.standard.bool(forKey: "muteOtherSpheres") },
                                                                             set: { UserDefaults.standard.set($0, forKey: "muteOtherSpheres"); model.objectWillChange.send() }))
                        SHint("питання й відповіді агента в тредах інших сфер не спливатимуть; видно в menu bar і на «Агенті»")
                    }
                }
                SRow("Вмикати автоматично", last: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        SSwitch("у робочі години: Пн–Пт, 9:00–18:00", isOn: Binding(get: { UserDefaults.standard.bool(forKey: "focusAuto") },
                                                                                  set: { UserDefaults.standard.set($0, forKey: "focusAuto"); model.objectWillChange.send(); model.tickFocusAuto() }))
                        SHint("о 9:00 фокус вмикається, о 18:00 вимикається; вручну ⌘⇧S перемикає як завжди")
                    }
                }
            }
            let archived = all.filter(\.isArchived)
            if !archived.isEmpty {
                SCard("Архів") {
                    ForEach(archived) { sp in
                        HStack(spacing: 10) {
                            Circle().fill(color(sp)).frame(width: 8, height: 8)
                            Text(sp.title).font(.z(size: 13))
                            Text(archivedLine(sp)).font(.z(size: 12)).foregroundStyle(Z.muted)
                            Spacer()
                            LinkButton(title: "Повернути") { model.restoreSphere(sp.code) }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 10)
                    }
                }
            }
        }
        .sheet(item: $ui.removal) { r in
            SphereRemovalSheet(removal: r) { ui.removal = nil }.environmentObject(model)
        }
        .sheet(item: $ui.blocked) { b in blockedSheet(b) }
        .onAppear {
            if SpheresUIState.requestAdd { SpheresUIState.requestAdd = false; ui.adding = true; ui.editing = nil }
        }
        .onReceive(NotificationCenter.default.publisher(for: .newSphereRequested)) { _ in
            SpheresUIState.requestAdd = false; ui.adding = true; ui.editing = nil
        }
    }

    private func color(_ sp: LebaseConfig.Sphere) -> Color {
        UInt32(sp.color.dropFirst(), radix: 16).map { Color(hex: $0) } ?? Z.faint
    }

    private func counts(_ sp: LebaseConfig.Sphere) -> String {
        let p = ProjectCode(sp.code)
        let tasks = model.openCount(for: p)
        let src = model.config.sources.filter { $0.spheres.contains(sp.code) }.count
        // SET-03c → SET-02 (21.11): сфера без жодного джерела (напр. відʼєднали єдине) — «без джерел»: Збір у неї нічого не покладе.
        return "\(tasks) \(Plural.uk(tasks, "задача", "задачі", "задач"))" + (src > 0 ? " · \(src) \(Plural.uk(src, "джерело", "джерела", "джерел"))" : sp.isArchived ? "" : " · без джерел")
    }

    static let monthsShort = ["січ.", "лют.", "бер.", "квіт.", "трав.", "черв.", "лип.", "серп.", "вер.", "жовт.", "лист.", "груд."]

    /// «заархівовано 2 лист. · 23 задачі, 41 файл».
    private func archivedLine(_ sp: LebaseConfig.Sphere) -> String {
        var date = sp.archived ?? ""
        if let d = sp.archived.flatMap({ DateFormats.isoDay.date(from: $0) }) {
            let c = Calendar.current.dateComponents([.day, .month], from: d)
            date = "\(c.day ?? 0) \(Self.monthsShort[max(0, min(11, (c.month ?? 1) - 1))])"
        }
        let t = model.sphereTaskCount(sp.code), f = model.sphereFileCount(sp.code)
        return "заархівовано \(date) · \(t) \(Plural.uk(t, "задача", "задачі", "задач")), \(f) \(Plural.uk(f, "файл", "файли", "файлів"))"
    }

    // SET-02b: рядок сфери з «⋯».
    private func row(_ sp: LebaseConfig.Sphere) -> some View {
        let isFocus = model.focusProject.normalized.code == sp.code
        let empty = model.sphereTaskCount(sp.code) == 0 && model.sphereFileCount(sp.code) == 0
        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                Circle().fill(color(sp)).frame(width: 10, height: 10)
                Text(sp.title).font(.z(size: 13, weight: .semibold)).frame(width: 120, alignment: .leading)
                Text(sp.about ?? Self.kinds.first { $0.0 == sp.kind }?.1 ?? "").font(.z(size: 13)).foregroundStyle(Z.muted).lineLimit(1)
                    .frame(width: 150, alignment: .leading)
                Text(counts(sp)).font(.z(size: 12)).foregroundStyle(Z.faint)
                Spacer()
                if isFocus {
                    Badge(text: "фокус", tint: Z.accent)
                } else {
                    LinkButton(title: "зробити фокусом") { model.focusProject = ProjectCode(sp.code) }
                }
                Menu {
                    Button("Змінити…") { startEdit(sp) }
                    Button("Зробити фокусом ⌘⇧S") { model.focusProject = ProjectCode(sp.code) }.disabled(isFocus)
                    Divider()
                    Button("Перенести задачі в…") { startRemoval(sp, .move) }
                    Button("Архівувати…") { startRemoval(sp, .archive) }
                    Button("Видалити — лише порожню") { startRemoval(sp, .delete) }.disabled(!empty)
                } label: {
                    Image(systemName: "ellipsis").font(.z(size: 13)).foregroundStyle(Z.muted)
                        .frame(width: 26, height: 26).contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Дії зі сферою \(sp.title)")
            }
            .padding(.leading, 16).padding(.trailing, 8).padding(.vertical, 7)
            Rectangle().fill(Z.hairline).frame(height: 1)
        }
    }

    /// Перед SET-02a — перевірка SET-02b: фокус і остання сфера.
    private func startRemoval(_ sp: LebaseConfig.Sphere, _ choice: SpheresUIState.Choice) {
        if let b = SphereRemovalBlocker.check(code: sp.code, focus: model.focusProject.normalized.code, spheres: model.spheres) {
            ui.blocked = .init(code: sp.code, reason: b, then: choice)
        } else {
            ui.removal = .init(code: sp.code, choice: choice)
        }
    }

    // SET-02b: «Сфера у фокусі» / «Остання сфера».
    private func blockedSheet(_ b: SpheresUIState.Blocked) -> some View {
        let title = model.sphereTitle(ProjectCode(b.code))
        return VStack(alignment: .leading, spacing: 12) {
            Text("Налаштування → Сфери").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.muted)
            switch b.reason {
            case .focus:
                Text("Сфера «\(title)» зараз у фокусі").font(.z(size: 17, weight: .bold))
                Text("Архівувати сферу у фокусі не можна: усі вкладки показують лише її. Спершу зніми фокус або переключи на іншу сферу.")
                    .font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            case .last:
                Text("Це остання сфера").font(.z(size: 17, weight: .bold))
                Text("Без сфер нікуди класти задачі зі Збору. Додай іншу сферу — тоді «\(title)» можна буде архівувати.")
                    .font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Скасувати") { ui.blocked = nil }.keyboardShortcut(.cancelAction)
                switch b.reason {
                case .focus:
                    Button("Зняти фокус і продовжити") {
                        model.onlyFocus = false
                        if let other = model.spheres.first(where: { !$0.isArchived && $0.code != b.code }) { model.focusProject = ProjectCode(other.code) }
                        ui.blocked = nil
                        DispatchQueue.main.async { ui.removal = .init(code: b.code, choice: b.then) }
                    }
                    .buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                case .last:
                    Button("Додати сферу…") { ui.blocked = nil; ui.adding = true }
                        .buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22).frame(width: 460).background(Z.window)
    }

    private func editor(_ sp: LebaseConfig.Sphere) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("", text: $ui.title, prompt: Text("Назва")).textFieldStyle(ZFieldStyle()).frame(width: 180)
                TextField("", text: $ui.about, prompt: Text("Коротко: команда, продукт…")).textFieldStyle(ZFieldStyle())
            }
            HStack(spacing: 12) {
                SSegmented(options: Self.kinds, selection: $ui.kind)
                palette(selected: ui.color) { ui.color = $0 }
            }
            HStack(spacing: 8) {
                Text("код: \(sp.code) · секція tasks.md і projects/\(sp.code)/ не перейменовуються").font(.z(size: 11)).foregroundStyle(Z.faint)
                Spacer()
                Button("Скасувати") { ui.editing = nil }
                Button("Зберегти") { save(sp) }.buttonStyle(PillButtonStyle(primary: true))
            }
        }
        .padding(16)
        .background(Z.raised.opacity(0.5))
    }

    private func palette(selected: String, pick: @escaping (String) -> Void) -> some View {
        SpherePaletteRow(selected: selected, pick: pick)
    }

    private func startEdit(_ sp: LebaseConfig.Sphere) {
        ui.title = sp.title; ui.about = sp.about ?? ""; ui.kind = sp.kind ?? "work"; ui.color = sp.color
        ui.editing = sp.code
    }

    private func save(_ sp: LebaseConfig.Sphere) {
        var n = sp
        n.title = ui.title.trimmed.isEmpty ? sp.title : ui.title.trimmed
        n.about = ui.about.trimmed.isEmpty ? nil : ui.about.trimmed
        n.kind = ui.kind; n.color = ui.color
        model.updateConfig { $0.upsert(n) }
        ui.editing = nil
    }

    // MARK: Нова сфера (ONB-04a форма / ONB-04b словами) — спільна форма `NewSphereForm`

    private var defaultColor: String { LebaseConfig.palette[model.spheres.count % LebaseConfig.palette.count] }

    private var newSphereForm: some View {
        // SET-12: у Налаштуваннях — лише підключені джерела; нового тут не підключаємо.
        NewSphereForm(ui: ui, taken: Set(model.spheres.map(\.code)),
                      sources: LebaseConfig.SourceBinding.connected(model.config.sources, servers: model.mcpServers), defaultColor: defaultColor,
                      claudePath: model.agent.claudePath, cwd: model.lebase.root, privateRoot: model.lebase.root.path,
                      noSourcesHint: "Підключених джерел ще немає — підключиш у розділі «Джерела», там же прив'яжеш до сфери.",
                      connectedOnly: { SettingsOpener.open(section: .sources) },
                      onAddSource: { SourcesSettings.openAdd = true; SettingsOpener.open(section: .sources) }) { addSphere() }
    }

    private func addSphere() {
        guard !ui.newTitle.trimmed.isEmpty else { return }
        model.addSphere(title: ui.newTitle, kind: ui.newKind, color: ui.newColor ?? defaultColor,
                        about: ui.newAbout, sources: Array(ui.newSources), focus: ui.newFocus, routes: ui.newRoutes)
        ui.resetNew()
    }
}

/// Палітра кольорів сфери (кружечки з обведенням вибраного).
struct SpherePaletteRow: View {
    let selected: String
    let pick: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(LebaseConfig.palette, id: \.self) { hex in
                Button { pick(hex) } label: {
                    Circle().fill(Color(hex: UInt32(hex.dropFirst(), radix: 16) ?? 0)).frame(width: 18, height: 18)
                        .overlay(Circle().strokeBorder(Z.text, lineWidth: selected == hex ? 2 : 0).padding(-3))
                }
                .buttonStyle(.plain).accessibilityLabel("Колір \(hex)")
            }
        }
    }
}

// ONB-04a / ONB-04b
/// «Нова сфера»: вкладки «Форма | Описати словами». Одна форма для Налаштування → Сфери (пише в базу) і майстра
/// (пише в чернетку): що робити із заповненим — вирішує `onAdd`, форма лише тримає поля в `ui`.
struct NewSphereForm: View {
    @ObservedObject var ui: SpheresUIState
    let taken: Set<String>
    let sources: [LebaseConfig.SourceBinding]
    let defaultColor: String
    let claudePath: URL?
    /// cwd запиту агенту «Описати словами» і корінь бази, приватне якої заборонене (`AgentPrivacy.denyArgs`).
    let cwd: URL
    let privateRoot: String
    var sourcesHint = ""
    var noSourcesHint = ""
    /// SET-12 (Налаштування): чипи лише з підключених — назва джерела і «✓» на вибраному, під ними
    /// «Лише з підключених. Нового тут не підключаємо — Джерела →». nil — як у майстрі (з роллю).
    var connectedOnly: (() -> Void)? = nil
    /// ONB-04a / SET-12: «+ Додати джерело» праворуч від «Джерела цієї сфери» (майстер — на крок «Джерела», форма лишається).
    var onAddSource: (() -> Void)? = nil
    let onAdd: () -> Void

    static let kindsLong = SpheresSettings.kindsLong

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Нова сфера").font(.z(size: 15, weight: .bold))
                Spacer()
                SSegmented(options: [(false, "Форма"), (true, "Описати словами")], selection: $ui.wordsMode)
            }
            if ui.wordsMode { wordsPane } else { formPane }
        }
        .padding(16)
        .background(Z.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
    }

    private var formPane: some View {
        let title = ui.newTitle.trimmed
        let code = LebaseConfig.Sphere.newCode(title: title.isEmpty ? "sfera" : title, taken: taken)
        let section = LebaseConfig.Sphere(code: code, title: title.isEmpty ? "Назва" : title, color: "").sectionTitle
        return VStack(alignment: .leading, spacing: 12) {
            field("Назва") {
                TextField("", text: $ui.newTitle, prompt: Text("Університет")).textFieldStyle(ZFieldStyle()).frame(width: 260)
                    .onSubmit(add)
            }
            field("Колір") { SpherePaletteRow(selected: ui.newColor ?? defaultColor) { ui.newColor = $0 } }
            field("Що це") {
                FlowRow {
                    ForEach(Self.kindsLong, id: \.0) { k in Chip(title: k.1, selected: ui.newKind == k.0) { ui.newKind = k.0 } }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Джерела цієї сфери").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.muted)
                    Spacer()
                    if let add = onAddSource { LinkButton(title: "+ Додати джерело", action: add).fixedSize() }
                }
                VStack(alignment: .leading, spacing: 6) {
                    if sources.isEmpty {
                        SHint(noSourcesHint)
                    } else {
                        FlowRow {
                            ForEach(sources) { s in
                                let on = ui.newSources.contains(s.name)
                                Chip(title: connectedOnly != nil ? McpServer.title(of: s.name) + (on ? " ✓" : "")
                                                                 : "\(McpServer.title(of: s.name)) · \(SourceRole.title(s.role).lowercased())",
                                     selected: on) {
                                    if on { ui.newSources.remove(s.name) } else { ui.newSources.insert(s.name) }
                                }
                            }
                        }
                        if let open = connectedOnly {
                            HStack(spacing: 4) {
                                SHint("Лише з підключених. Нового тут не підключаємо —")
                                LinkButton(title: "Джерела →", action: open).fixedSize()
                            }
                        } else {
                            SHint("Усе, що прийде звідси, збір віднесе до «\(title.isEmpty ? "нової сфери" : title)». \(sourcesHint)")
                        }
                    }
                }
            }
            (Text("Що створю: секцію ") + Text("## \(section)").font(.z(size: 12, design: .monospaced))
             + Text(" у задачах, фільтр і колір на всю аппку; папку ") + Text("projects/\(code)/").font(.z(size: 12, design: .monospaced))
             + Text(" — з першою нотаткою. Збір почне брати нове з вибраних джерел."))
                .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                SSwitch("зробити фокусом", isOn: $ui.newFocus)
                Spacer()
                Button("Скасувати") { ui.resetNew() }
                Button("Додати сферу") { add() }.buttonStyle(PillButtonStyle(primary: true)).disabled(title.isEmpty)
            }
        }
    }

    private func field<C: View>(_ label: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.muted)
            content()
        }
    }

    private var wordsPane: some View {
        VStack(alignment: .leading, spacing: 10) {
            field("Повідомлення агенту") {
                TextField("", text: $ui.words, prompt: Text("Університет: дедлайни здач, розклад лекцій з календаря, усе з Telegram-папки «Навчання»"),
                          axis: .vertical)
                    .lineLimit(3...6).textFieldStyle(ZFieldStyle())
            }
            if let f = ui.wordsFilled {
                VStack(alignment: .leading, spacing: 4) {
                    Text("АГЕНТ ЗАПОВНИВ ФОРМУ").font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.accentText)
                    Text(f + " Перевір у вкладці «Форма» і додай.").font(.z(size: 12)).foregroundStyle(Z.text2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(Z.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            if let e = ui.wordsError { Text(e).font(.z(size: 12)).foregroundStyle(Z.yellow) }
            if claudePath == nil { SHint("Агента не підключено — заповни форму вручну.") }
            HStack(spacing: 8) {
                if ui.wordsBusy { ProgressView().controlSize(.small); SHint("агент думає…") }
                Spacer()
                Button("Скасувати") { ui.resetNew() }
                if ui.wordsFilled != nil {
                    Button("Перевірити форму") { ui.wordsMode = false }
                    Button("Додати сферу") { add() }.buttonStyle(PillButtonStyle(primary: true)).disabled(ui.newTitle.trimmed.isEmpty)
                } else {
                    Button("Заповнити форму") { fillFromWords() }.buttonStyle(PillButtonStyle(primary: true))
                        .disabled(ui.words.trimmed.isEmpty || ui.wordsBusy || claudePath == nil)
                }
            }
        }
    }

    private func add() {
        guard !ui.newTitle.trimmed.isEmpty else { return }
        onAdd()
    }

    /// ONB-04b: `claude -p` (режим plan, без приватного) → одна сфера з джерелами; заповнює форму, нічого не пише.
    private func fillFromWords() {
        guard let claude = claudePath else { return }
        let known = sources.map(\.name)
        let prompt = AgentSetupSuggestion.spherePrompt(description: ui.words.trimmed, sources: known)
        let cwd = cwd, privateRoot = privateRoot
        ui.wordsBusy = true; ui.wordsError = nil; ui.wordsFilled = nil
        let ui = self.ui
        let env = AppModel.shared.agent.cliEnv   // той самий профіль Claude, що в агента
        Task.detached {
            let r = try? Shell.run([claude.path, "-p", prompt, "--output-format", "text"] + AgentAccess.textOnlyArgs(root: privateRoot), cwd: cwd, env: env)
            let s = SphereFromWords.parse(r?.stdout ?? "", known: known)
            let login = r.map { AgentLimit.needsLogin(stdout: $0.stdout, stderr: $0.stderr) } ?? false
            await MainActor.run {
                ui.wordsBusy = false
                if login { ui.wordsError = "Claude не увійшов — увійди в розділі «Агент» або заповни форму вручну"; return }
                guard let s else { ui.wordsError = "Агент не відповів як треба — заповни форму вручну або спробуй ще раз"; return }
                ui.newTitle = s.title
                if let k = s.kind, Self.kindsLong.contains(where: { $0.0 == k }) { ui.newKind = k }
                ui.newAbout = s.about ?? ""
                ui.newSources = Set(s.sources)
                ui.newRoutes = s.routes
                let kind = Self.kindsLong.first { $0.0 == ui.newKind }?.1 ?? ui.newKind
                let src = s.sources.map { n in McpServer.title(of: n) + (s.routes[n].map { " (" + $0.joined(separator: ", ") + ")" } ?? "") }
                ui.wordsFilled = "Назва «\(s.title)» · тип «\(kind)»" + (src.isEmpty ? "." : " · джерела: \(src.joined(separator: ", ")).")
            }
        }
    }
}

/// SET-02a: що зробити зі сферою — заархівувати (типово), перенести в іншу, видалити (лише порожню); наслідки для джерел
/// і модулів; одним комітом.
struct SphereRemovalSheet: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var st: Holder
    let close: () -> Void

    @MainActor final class Holder: ObservableObject {
        @Published var choice: SpheresUIState.Choice
        @Published var target: String?
        init(_ r: SpheresUIState.Removal) { choice = r.choice; target = r.target }
    }

    private let code: String

    init(removal: SpheresUIState.Removal, close: @escaping () -> Void) {
        code = removal.code
        _st = StateObject(wrappedValue: Holder(removal))
        self.close = close
    }

    var body: some View {
        let p = ProjectCode(code)
        let title = model.sphereTitle(p)
        let tasks = model.sphereTaskCount(code), files = model.sphereFileCount(code)
        let sources = model.config.boundSources(to: code)
        let mods = model.sphereModules(code)
        let empty = tasks == 0 && files == 0
        let others = model.spheres.filter { !$0.isArchived && $0.code != code }
        let target = st.target ?? others.first?.code
        let targetTitle = target.map { model.sphereTitle(ProjectCode($0)) } ?? ""
        VStack(alignment: .leading, spacing: 14) {
            Text("Налаштування → Сфери").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.muted)
            Text("Видалити сферу «\(title)»?").font(.z(size: 17, weight: .bold))
            Text(summary(tasks: tasks, files: files, sources: sources.count, mods: mods)).font(.z(size: 13)).foregroundStyle(Z.text2)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 8) {
                option(.archive, "Заархівувати",
                       "Сфера йде в архів: задачі й файли лишаються на місці, сфера зникає з вкладок і фільтрів. Повернеш одним кліком.")
                option(.move, "Перенести в іншу сферу", "Задачі, файли і джерела переїдуть разом.", disabled: others.isEmpty) {
                    if let target {
                        SpherePicker(project: ProjectCode(target), title: "Куди перенести") { picked in
                            if picked.normalized.code != code { st.target = picked.normalized.code; st.choice = .move }
                        }
                    }
                }
                option(.delete, "Видалити",
                       empty ? "Сфера порожня: зникне її секція в tasks.md і запис у налаштуваннях. Відновити можна лише з історії git."
                             : "Лише порожню: тут є задачі або файли — заархівуй або перенеси.",
                       disabled: !empty)
            }
            VStack(alignment: .leading, spacing: 4) {
                if !sources.isEmpty {
                    let names = Self.join(sources)
                    Text(st.choice == .move ? "Джерела: \(names) переприв'яжу до «\(targetTitle)»."
                                            : "Джерела: \(names) відв'яжу — нове звідти піде в Inbox без сфери.")
                }
                if !mods.isEmpty, st.choice != .archive {
                    Text("\(mods.count == 1 ? "Модуль" : "Модулі") \(Self.join(mods.map { "«\($0.name)»" })) вимкну, але не видалю.")
                }
                if st.choice == .move, files > 0 {
                    Text("Файли з однаковими назвами отримають суфікс «-2».")
                }
            }
            .font(.z(size: 12)).foregroundStyle(Z.text2)
            HStack {
                SHint("Зміни збережуться однією версією")
                Spacer()
                Button("Скасувати") { close() }.keyboardShortcut(.cancelAction)
                Button(actionTitle) { apply(target: target) }
                    .buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled((st.choice == .delete && !empty) || (st.choice == .move && target == nil))
            }
        }
        .padding(22).frame(width: 540).background(Z.window)
    }

    private var actionTitle: String {
        switch st.choice { case .archive: return "Заархівувати"; case .move: return "Перенести"; case .delete: return "Видалити" }
    }

    private func apply(target: String?) {
        switch st.choice {
        case .archive: model.archiveSphere(code)
        case .move: if let target { model.mergeSphere(code, into: target) }
        case .delete: model.deleteSphere(code)
        }
        close()
    }

    /// «У ній 23 задачі, 41 файл у projects/blog/, 2 джерела і модуль «Статистика блогу». Що з ними зробити?»
    private func summary(tasks: Int, files: Int, sources: Int, mods: [AppModel.SphereModule]) -> String {
        var parts: [String] = []
        if tasks > 0 { parts.append("\(tasks) \(Plural.uk(tasks, "задача", "задачі", "задач"))") }
        if files > 0 { parts.append("\(files) \(Plural.uk(files, "файл", "файли", "файлів")) у projects/\(code)/") }
        if sources > 0 { parts.append("\(sources) \(Plural.uk(sources, "джерело", "джерела", "джерел"))") }
        if !mods.isEmpty { parts.append((mods.count == 1 ? "модуль " : "модулі ") + mods.map { "«\($0.name)»" }.joined(separator: ", ")) }
        guard !parts.isEmpty else { return "Сфера порожня: задач, файлів, джерел і модулів немає. Що з нею зробити?" }
        return "У ній \(Self.join(parts)). Що з ними зробити?"
    }

    static func join(_ xs: [String]) -> String {
        xs.count <= 1 ? xs.joined() : xs.dropLast().joined(separator: ", ") + " і " + xs.last!
    }

    private func option(_ c: SpheresUIState.Choice, _ title: String, _ text: String, disabled: Bool = false) -> some View {
        option(c, title, text, disabled: disabled) { EmptyView() }
    }

    private func option<X: View>(_ c: SpheresUIState.Choice, _ title: String, _ text: String, disabled: Bool = false,
                                 @ViewBuilder extra: () -> X) -> some View {
        let sel = st.choice == c
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: sel ? "largecircle.fill.circle" : "circle").font(.z(size: 14)).foregroundStyle(sel ? Z.accentText : Z.faint)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.z(size: 13, weight: .semibold)).foregroundStyle(c == .delete && !disabled ? Z.red : Z.text)
                Text(text).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            extra()
        }
        .padding(12)
        .background(sel ? Z.accent.opacity(0.08) : Z.raised, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(sel ? Z.accent : Z.hairline, lineWidth: sel ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture { if !disabled { st.choice = c } }
        .opacity(disabled ? 0.5 : 1)
    }
}

// MARK: - Паролі й токени

/// SET-01a «Загальне → Приватність → Паролі й токени»: записи Lebase у Keychain, без значень.
final class KeychainSheetState: ObservableObject {
    @Published var tick = 0
    @Published var deleting: Secrets.Item?
    @Published var deletingAll = false
    @Published var query = ""
    @Published var howOpen = false
    @Published var collapsed: Set<String> = []
    @Published var openModules: Set<String> = []
}

// SET-01a
struct KeychainSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var st = KeychainSheetState()

    private static let date: DateFormatter = {
        let f = DateFormatter(); f.locale = Locale(identifier: "uk_UA"); f.dateFormat = "d MMM"; return f
    }()

    var body: some View {
        let items = Secrets.list()
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "lock").font(.z(size: 17)).foregroundStyle(Z.accentText)
                    .frame(width: 36, height: 36).background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Паролі й токени Lebase").font(.z(size: 16, weight: .bold))
                    Text("Зберігаються в Keychain цього Mac. Значень тут не видно і скопіювати їх не можна.").font(.z(size: 12)).foregroundStyle(Z.muted)
                }
            }
            .padding(EdgeInsets(top: 18, leading: 20, bottom: 6, trailing: 20))
            // SET-01f: групи «Агент / Джерела / Модулі», пошук від 8 записів, список прокручується всередині аркуша.
            if items.count >= 8 {
                TextField("Пошук серед \(items.count) \(Plural.uk(items.count, "запису", "записів", "записів"))", text: $st.query)
                    .textFieldStyle(ZFieldStyle()).padding(.horizontal, 20).padding(.top, 8)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if items.isEmpty { Text("Записів ще немає — з'являться, коли додаси джерело з токеном.").font(.z(size: 13)).foregroundStyle(Z.muted).padding(14) }
                    let shown = filtered(items)
                    group("Агент", shown.filter { $0.source == "anthropic" })
                    group("Джерела", shown.filter { $0.source != "anthropic" && !$0.service.hasPrefix(Self.modulePrefix) })
                    modulesGroup(shown.filter { $0.service.hasPrefix(Self.modulePrefix) })
                }
            }
            .frame(maxHeight: st.howOpen ? 220 : 340)
            .surface(12)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.hairline))
            .padding(.horizontal, 20).padding(.vertical, 10)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Лише в Keychain цього Mac. Не в базі, не в git, не в розмові з агентом.").font(.z(size: 12)).foregroundStyle(Z.muted)
                    Spacer()
                    LinkButton(title: st.howOpen ? "Як це захищено ▴" : "Як це захищено ▾") { withMotion { st.howOpen.toggle() } }.fixedSize()
                }
                if st.howOpen {
                    point("Лише в Keychain цього Mac", "паролі, токени й ключі не лежать у базі, .lebase/ чи git і не потрапляють на GitHub")
                    point("Не в розмові з агентом", "Lebase передає токен напряму джерелу чи скрипту — у промпт, файли бази й журнали запусків він не потрапляє")
                    point("Інші аппки не прочитають", "без запиту запис читає лише Lebase; без синхронізації через iCloud")
                    point("Забрати доступ — в один клік", "видали джерело або запис тут")
                    point("Вхід у Claude", "його веде сам Claude Code у своєму записі — Lebase його не чіпає", mark: false)
                }
            }
            .padding(.horizontal, 20).padding(.top, 4)
            Rectangle().fill(Z.hairline).frame(height: 1).padding(.top, 14)
            HStack(spacing: 8) {
                LinkButton(title: "Відкрити «Зв’язку ключів»") { NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Utilities/Keychain Access.app")) }
                Spacer()
                Button("Видалити всі…") { st.deletingAll = true }.disabled(items.isEmpty)
                Button("Готово") { dismiss() }.buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20).padding(.vertical, 16)
        }
        .frame(width: 640)
        .background(Z.window)
        .id(st.tick)
        // ST-22: червона кнопка — лише видалення; Esc і Enter — «Скасувати».
        .alert("Видалити «\(st.deleting.map { Self.title($0.source) } ?? "")» з Keychain?", isPresented: Binding(get: { st.deleting != nil }, set: { if !$0 { st.deleting = nil } })) {
            Button("Скасувати", role: .cancel) { st.deleting = nil }
            Button("Видалити", role: .destructive) {
                if let it = st.deleting {
                    // SET-01a → SET-03c (21.11): токен підключеного джерела — через «Відʼєднати» (свій MCP знімається з Claude Code,
                    // запис у `sources[]` і прив'язки сфер — геть), а не лише запис Keychain.
                    if let d = Self.disconnectPlan(it) { AppModel.shared.disconnectSource(d) { _ in } } else { Secrets.delete(it) }
                }
                st.deleting = nil; st.tick += 1
            }
        } message: {
            Text(st.deleting.flatMap(Self.disconnectPlan) != nil
                 ? "Джерело «\(st.deleting.map { Self.title($0.source) } ?? "")» буде відʼєднано: Збір перестане його читати, прив’язки сфер зникнуть. Дані в базі лишаються."
                 : "Lebase більше не зможе читати це джерело, поки не введеш токен знову. Дані в базі лишаються.")
        }
        .alert("Видалити всі паролі й токени Lebase?", isPresented: $st.deletingAll) {
            Button("Скасувати", role: .cancel) {}
            Button("Видалити всі", role: .destructive) { Secrets.deleteAll(); st.tick += 1 }
        } message: {
            Text("\(items.count) \(Plural.uk(items.count, "запис", "записи", "записів")) зникне з Keychain цього Mac. Джерела з токенами перестануть читатись, поки не введеш їх знову. Файли бази не зміняться.")
        }
    }

    static let modulePrefix = Secrets.prefix + "module."

    /// Запис Keychain підключеного джерела (сервер у `claude mcp list` чи запис у `sources[]`) — план «Відʼєднати»; інакше nil.
    @MainActor static func disconnectPlan(_ it: Secrets.Item) -> SourceDisconnect? {
        let m = AppModel.shared
        let server = (m.mcpServers ?? []).first { $0.name == it.source }
        let binding = m.config.sources.first { $0.name == it.source }
        guard server != nil || binding != nil else { return nil }
        return SourceDisconnect.plan(name: it.source, server: server, binding: binding, hasSecret: true)
    }

    private func filtered(_ items: [Secrets.Item]) -> [Secrets.Item] {
        let q = st.query.trimmed.lowercased()
        guard !q.isEmpty else { return items }
        return items.filter { [$0.service, $0.account, $0.label ?? "", Self.title($0.source)].joined(separator: " ").lowercased().contains(q) }
    }

    private func header(_ title: String, _ count: String) -> some View {
        let open = !st.collapsed.contains(title)
        return Button { if open { st.collapsed.insert(title) } else { st.collapsed.remove(title) } } label: {
            HStack(spacing: 6) {
                Text(open ? "▾" : "▸").font(.z(size: 10)).foregroundStyle(Z.muted)
                Text(title.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted)
                Text(count).font(.z(size: 11)).foregroundStyle(Z.faint)
                Spacer()
            }
            .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func group(_ title: String, _ list: [Secrets.Item]) -> some View {
        if !list.isEmpty {
            header(title, "\(list.count)")
            if !st.collapsed.contains(title) { ForEach(list) { it in row(it, title: Self.title(it.source), sub: Self.kind(it)) } }
        }
    }

    /// Модуль — один рядок «N ключів», розгортається в назви ключів (account — ім'я ключа, напр. GITHUB_TOKEN).
    @ViewBuilder private func modulesGroup(_ list: [Secrets.Item]) -> some View {
        if !list.isEmpty {
            let byModule = Dictionary(grouping: list) { String($0.service.dropFirst(Self.modulePrefix.count)) }
            header("Модулі", "\(byModule.count) \(Plural.uk(byModule.count, "модуль", "модулі", "модулів")) · \(list.count) \(Plural.uk(list.count, "ключ", "ключі", "ключів"))")
            if !st.collapsed.contains("Модулі") {
                ForEach(byModule.keys.sorted(), id: \.self) { m in
                    let keys = byModule[m] ?? []
                    let open = st.openModules.contains(m)
                    HStack(spacing: 10) {
                        Image(systemName: "puzzlepiece.extension").font(.z(size: 13)).foregroundStyle(Z.muted)
                            .frame(width: 28, height: 28).background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(m.capitalizedFirst).font(.z(size: 13, weight: .semibold))
                            Button { if open { st.openModules.remove(m) } else { st.openModules.insert(m) } } label: {
                                // 24.11: один ключ — рядком нижче, у заголовку без повтору.
                                Text(keys.count == 1 ? "1 ключ" : "\(keys.count) \(Plural.uk(keys.count, "ключ", "ключі", "ключів")) · " + (open ? "згорнути ▴" : "показати ▾"))
                                    .font(.z(size: 12)).foregroundStyle(Z.muted)
                            }.buttonStyle(.plain)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text(keys.compactMap(\.modified).max().map { Self.date.string(from: $0) } ?? "").font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    if open || keys.count == 1 {
                        ForEach(keys) { it in row(it, title: it.account, sub: it.service, indent: true) }
                    }
                }
            }
        }
    }

    private func row(_ it: Secrets.Item, title: String, sub: String, indent: Bool = false) -> some View {
        HStack(spacing: 10) {
            if !indent {
                Image(systemName: Self.icon(it.source)).font(.z(size: 13)).foregroundStyle(Z.muted)
                    .frame(width: 28, height: 28).background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(indent ? .z(size: 12, weight: .semibold, design: .monospaced) : .z(size: 13, weight: .semibold))   // ключ модуля — моно
                Text(sub + (indent ? "" : " · " + it.service)).font(.z(size: 11)).foregroundStyle(Z.faint).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(it.modified.map { Self.date.string(from: $0) } ?? "").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 70, alignment: .leading)
            Button("Видалити") { st.deleting = it }.buttonStyle(.plain).font(.z(size: 12)).foregroundStyle(Z.red).frame(width: 64, alignment: .trailing)
        }
        .padding(.leading, indent ? 54 : 16).padding(.trailing, 16).padding(.vertical, 7)
    }

    private func point(_ title: String, _ text: String, mark: Bool = true) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(mark ? "✓" : "·").font(.z(size: 12, weight: .semibold)).foregroundStyle(mark ? Z.green : Z.faint).frame(width: 12)
            (Text(title).font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text)
             + Text(" — \(text)").font(.z(size: 12)).foregroundStyle(Z.muted))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    static func title(_ source: String) -> String {
        switch source.lowercased() {
        case "anthropic": return "Anthropic"
        case "gmail": return "Gmail"
        case "github": return "GitHub"
        case "telegram-api": return "Telegram · API"
        default: return source.capitalizedFirst
        }
    }

    /// Що за доступ: з запису (`kSecAttrDescription`), інакше — за джерелом.
    static func kind(_ it: Secrets.Item) -> String {
        if let k = it.kind, !k.isEmpty { return k }
        switch it.source.lowercased() {
        case "anthropic": return "API-ключ — запуск агента"
        case "telegram": return "сесія Telegram — лише читання вибраних чатів"
        case "telegram-api": return "API ID і hash Telegram"
        case "jira": return "API-токен"
        default: return "токен MCP"
        }
    }

    static func icon(_ source: String) -> String {
        switch source.lowercased() {
        case "telegram", "telegram-api": return "paperplane"
        case "slack": return "bubble.left"
        case "gmail", "mail": return "envelope"
        case "jira", "linear": return "checklist"
        case "granola", "notion": return "doc.text"
        case "anthropic": return "sparkle"
        case "github": return "chevron.left.forwardslash.chevron.right"
        default: return "key"
        }
    }
}
