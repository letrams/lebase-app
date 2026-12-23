import SwiftUI
import ZvodCore
import UniformTypeIdentifiers

// MARK: - Стан синку: крапка

/// Крапка стану синку (MOD-09): на вкладці модуля і в Налаштування → Модулі. Немає синку або ще не було — нічого.
struct ModuleSyncDot: View {
    @EnvironmentObject var model: AppModel
    let id: String

    var body: some View {
        let s = model.syncStatus(for: id)
        if let d = s.dot {
            Circle().fill(d == .ok ? Z.green : d == .running ? Z.blue : Z.yellow).frame(width: 6, height: 6)
                .help(d == .ok ? "Дані оновлено" : d == .running ? "Оновлюю дані…" : "Дані застаріли" + (s.note.map { ": \($0)" } ?? ""))
                .accessibilityLabel(d == .ok ? "дані оновлено" : d == .running ? "оновлюю дані" : "дані застаріли")
        }
    }
}

/// MOD-09c (21.11): крапка синку в бічній панелі — тихо, коли все гаразд; оновлює — акцент з пульсом (кільцем), помилка — червона,
/// давно не оновлювався — жовта. Наведення — назва і стан.
struct SidebarSyncDot: View {
    @EnvironmentObject var model: AppModel
    let id: String
    let name: String
    @StateObject private var pulse = Flag()

    var body: some View {
        let s = model.syncStatus(for: id)
        if let d = s.sidebarDot {
            let color = d == .running ? Z.accent : d == .error ? Z.red : Z.yellow
            let text = d == .running ? "оновлюю дані" : d == .error ? "помилка синку" + (s.lastAt.map { " " + DateFormats.HHmm.string(from: $0) } ?? "") : "давно не оновлювався"
            Circle().fill(color).frame(width: 7, height: 7)
                .background(Circle().fill(color.opacity(d == .running && pulse.on ? 0.2 : 0)).frame(width: 15, height: 15))
                .onAppear { if d == .running, let a = Motion.breathe { withAnimation(a) { pulse.on = true } } }
                .help("\(name) · \(text)")
                .accessibilityLabel("\(name): \(text)")
        }
    }
}

// MARK: - Стани панелі (MOD-06a): порожньо, помилка, застаріло

/// Чи є в модуля дані (файли в межах writes) — поза body, перечитується після кожного синку.
@MainActor
final class ModulePanelData: ObservableObject {
    @Published var hasData: Bool?
    private var key = ""

    func load(_ m: ModuleManifest, lebase: URL, stamp: String) {
        let k = m.id + "#" + stamp
        guard k != key else { return }
        key = k
        Task.detached {
            let has = !ModuleData.files(m, lebase: lebase).isEmpty
            await MainActor.run { if self.key == k { self.hasData = has } }
        }
    }
}

/// MOD-06a «Стани панелі — один шаблон для всіх модулів»: малює аппка навколо панелі (модулю нічого робити не треба).
/// `.empty` — замість панелі, по центру; `.error` / `.stale` — смугою над панеллю, поки показуються збережені дані.
// MOD-06a
struct ModulePanelStateView: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    let state: ModulePanelState

    var body: some View {
        let s = model.syncStatus(for: manifest)
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let c = copy(s, now: ctx.date)
            if state == .empty, let intro = SectionIntro.module(manifest) {
                // ST-03a: модуль з шаблону / імпорту — порожній стан з поясненням (`description` + `intro`), як у вбудованих розділах.
                IntroEmptyState(intro: intro, icon: manifest.icon ?? "puzzlepiece",
                                sources: [.init(state: .idle, text: c.text)]) {
                    Button(c.action) {
                        if c.resumes { model.setModule(manifest.id) { $0.syncPaused = false } }
                        model.syncModule(manifest)
                    }
                    .buttonStyle(PillButtonStyle(primary: true))
                    .disabled(!manifest.isScriptSync && !model.agent.isAvailable)
                    if !(manifest.settings ?? []).isEmpty {
                        Button("⚙ Що він показує") { ModuleSettingsRoute.shared.open(manifest.id, model: model) }.buttonStyle(PillButtonStyle())
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if state == .empty {
                VStack(spacing: 8) {
                    icon.font(.z(size: 20))
                    Text(c.title).font(.z(size: 14, weight: .bold))
                    Text(c.text).font(.z(size: 12)).foregroundStyle(Z.muted).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
                    button(c).padding(.top, 2)
                }
                .padding(24)
                .frame(maxWidth: 360)
                .surface()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 12) {
                    icon.font(.z(size: 15)).frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.title).font(.z(size: 13, weight: .bold))
                        Text(c.text).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    if state == .error, model.moduleSyncLog[manifest.id]?.first?.runId != nil {
                        LinkButton(title: "лог") { openLog() }
                    }
                    // Збій скрипта: немає ключа — «Додай ключ»; зламаний скрипт чи джерело — «Полагодити з агентом»; немає мережі — чекаємо.
                    switch ModuleScriptFix.action(for: model.moduleSyncLog[manifest.id]?.first) {
                    case .addSecret:
                        Button("Додай ключ") { ModuleSettingsRoute.shared.open(manifest.id, model: model) }.buttonStyle(PillButtonStyle(primary: true))
                    case .agent(let request):
                        Button("Полагодити з агентом") { model.fixModuleScript(manifest, request: request) }.buttonStyle(PillButtonStyle())
                            .disabled(!model.agent.isAvailable || model.moduleChanging.contains(manifest.id))
                            .help("Агент виправить скрипт оновлення і покаже «було → стане»")
                    case .wait, nil:
                        EmptyView()
                    }
                    button(c)
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
                .surface()
            }
        }
    }

    @ViewBuilder private var icon: some View {
        switch state {
        case .empty: Image(systemName: manifest.icon ?? "tray").foregroundStyle(Z.muted)
        case .error: Image(systemName: "xmark").foregroundStyle(Z.red)
        case .stale: Image(systemName: "arrow.clockwise").foregroundStyle(Z.yellow)
        }
    }

    private func button(_ c: ModulePanelState.Copy) -> some View {
        Button(c.action) {
            if c.resumes { model.setModule(manifest.id) { $0.syncPaused = false } }
            model.syncModule(manifest)
        }
        .buttonStyle(PillButtonStyle())
        .disabled(!manifest.isScriptSync && !model.agent.isAvailable)
        .help(manifest.isScriptSync ? "Скриптом модуля — без агента і ліміту" : "Агентом, рахується в денний ліміт")
    }

    private func copy(_ s: ModuleSyncState, now: Date) -> ModulePanelState.Copy {
        func time(_ d: Date?) -> String? {
            d.map { Calendar.current.isDateInToday($0) ? DateFormats.HHmm.string(from: $0) : "\(DateFormats.ddMM.string(from: $0)) \(DateFormats.HHmm.string(from: $0))" }
        }
        return state.copy(s, next: ModulePanelState.next(every: model.syncEvery(manifest)),
                          ago: s.lastOkAt.map { ModuleSyncStatus.ago($0, now: now) }, failedAt: time(s.lastAt), okAt: time(s.lastOkAt))
    }

    /// «лог» — повний вивід останнього запуску синку.
    private func openLog() {
        guard let id = model.moduleSyncLog[manifest.id]?.first?.runId else { return }
        let u = AgentRuns.dir(lebase: model.lebase.root).appendingPathComponent("\(id).jsonl")
        if FileManager.default.fileExists(atPath: u.path) { NSWorkspace.shared.open(u) } else { model.showToast("Запису запуску вже немає") }
    }
}

// MARK: - Налаштування модуля → Дані (MOD-06 + MOD-09, MOD-09a)

@MainActor
final class ModuleDataUIState: ObservableObject {
    @Published var files: [String] = []
    @Published var csv: (name: String, csv: String)?
    @Published var confirmReset = false
    /// MOD-06c: аркуш «Увімкнути синк агентом?».
    @Published var confirmSync = false
    @Published var loadedFor: String?
    /// MOD-09a: розгорнутий «лог» рядка журналу — runId і повний вивід запуску.
    @Published var openRun: String?
    @Published var runLines: [String] = []

    func load(_ m: ModuleManifest, lebase: URL) {
        loadedFor = m.id
        Task.detached {
            let f = ModuleData.files(m, lebase: lebase), c = ModuleData.csvExport(m, lebase: lebase)
            await MainActor.run { self.files = f; self.csv = c }
        }
    }

    /// Журнал запуску скрипта — уже в рядку журналу синку.
    func toggleScript(_ id: String, lines: [String]) {
        if openRun == id { openRun = nil; return }
        openRun = id
        runLines = lines.isEmpty ? ["скрипт нічого не вивів"] : lines
    }

    /// Повний вивід запуску — з `.lebase/runs/<runId>.jsonl`, поза body.
    func toggleRun(_ id: String, lebase: URL) {
        if openRun == id { openRun = nil; return }
        openRun = id
        runLines = []
        let u = AgentRuns.dir(lebase: lebase).appendingPathComponent("\(id).jsonl")
        Task.detached {
            let exists = FileManager.default.fileExists(atPath: u.path)
            let lines = exists ? ModuleSync.transcript(AgentRuns.events(url: u)) : []
            await MainActor.run {
                guard self.openRun == id else { return }
                self.runLines = exists ? (lines.isEmpty ? ["запуск нічого не вивів"] : lines) : ["Запису запуску вже немає"]
            }
        }
    }
}

/// Картки «Дані» і «Журнал синку» у формі модуля: папка, синк (звідки, як часто, коли, хто, зберігати, якщо помилка, пауза),
/// журнал з «лог» на кожному рядку, CSV, «Скинути прогрес».
struct ModuleDataSettings: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    var openThread: () -> Void
    @StateObject private var ui = ModuleDataUIState()

    var body: some View {
        let m = manifest
        VStack(spacing: 14) {
            ModuleFormCard("Дані") {
                ModuleFormRow("Папка", divider: false) {
                    HStack(spacing: 6) {
                        Text(ModuleData.folderLabel(m)).font(.z(size: 12, design: .monospaced))
                        Text("· \(ui.files.count) \(Plural.uk(ui.files.count, "файл", "файли", "файлів"))").font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                    .padding(.top, 4)
                }
                if let sync = m.sync { syncRows(m, sync) }
                HStack(spacing: 8) {
                    if let c = ui.csv {
                        Button("Експортувати CSV") { export(c) }.buttonStyle(PillButtonStyle())
                            .help("Таблиця з даних модуля → .csv")
                    }
                    Button("Скинути прогрес") { ui.confirmReset = true }.buttonStyle(PillButtonStyle())
                        .disabled(!model.agent.isAvailable && !(m.commands ?? []).contains { $0.id == "reset-progress" || $0.id == "reset" })
                    Spacer()
                }
                .padding(EdgeInsets(top: 11, leading: 16, bottom: 14, trailing: 16))
                .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
            }
            if m.sync != nil { journal(m) }
        }
        .onAppear { if ui.loadedFor != m.id { ui.load(m, lebase: model.lebase.root) } }
        .onChange(of: m.id) { _, _ in ui.load(m, lebase: model.lebase.root) }
        // ST-22: незворотне — ConfirmDialog, «Скасувати» типова.
        .sheet(isPresented: $ui.confirmReset) {
            ConfirmDialog(title: "Скинути прогрес «\(m.name)»?",
                          message: "Лічильники і повторення почнуться з нуля. Самі записи лишаться. Відновити — з історії змін.",
                          confirm: "Скинути", cancel: { ui.confirmReset = false }) { _ in
                ui.confirmReset = false
                model.resetModuleProgress(m)
            }
        }
        .sheet(isPresented: $ui.confirmSync) {
            EnableAgentSyncDialog(module: m.name, icon: m.icon, task: ModuleScriptGate.agentTask(m) ?? "", every: model.syncEvery(m),
                                  cancel: { ui.confirmSync = false }) {
                ui.confirmSync = false
                model.setModule(m.id) { $0.scriptEnabled = true }
                if m.isScriptSync { model.syncModule(m) }   // змішаний режим: як і перемикач без завдання — одразу перший запуск
            }
        }
    }

    @ViewBuilder private func syncRows(_ m: ModuleManifest, _ sync: ModuleManifest.Sync) -> some View {
        let st = model.moduleState(m.id)
        let s = model.syncStatus(for: m)
        ModuleFormRow("Звідки") {
            HStack(spacing: 6) {
                Text(sync.source ?? "на розсуд агента").font(.z(size: 12, design: .monospaced))
                if let status = mcpStatus(sync.source) {
                    Text(status ? "підключено" : "не підключено").font(.z(size: 12)).foregroundStyle(status ? Z.green : Z.yellow)
                }
            }
            .padding(.top, 4)
        }
        ModuleFormRow("Як часто") {
            SSegmented(options: ModuleSync.options(current: model.syncEvery(m)), selection: Binding(
                get: { model.syncEvery(m) ?? "manual" },
                set: { v in model.setModule(m.id) { $0.syncEvery = v == m.sync?.every ? nil : v } }))
        }
        ModuleFormRow("Коли") {
            Text(m.isScriptSync ? (m.net.isOn ? "Mac не спить, є мережа" : "Mac не спить") : "Mac не спить, є мережа, агент не на паузі")
                .font(.z(size: 12)).foregroundStyle(Z.text2).padding(.top, 4)
        }
        // MOD-09a: сегмент «агент / скрипт» — хто оновлює, вирішено в модулі (скрипт пише агент; перевести — «Змінити словами…»).
        let script = m.isScriptSync
        ModuleFormRow("Хто оновлює", hint: script ? "скрипт — без агента, не в денний ліміт" : "агент — рахується в денний ліміт") {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 2) {
                    whoSegment("агент", selected: !script).opacity(script ? 0.45 : 1)
                    whoSegment("скрипт", selected: script).opacity(script ? 1 : 0.45)
                }
                .padding(3)
                .background(Z.sidebar, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.hairline))
                .fixedSize()
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Оновлює \(script ? "скрипт" : "агент")")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("i").font(.z(size: 10, weight: .bold)).foregroundStyle(Z.blue)
                        .frame(width: 15, height: 15).background(Z.blue.opacity(0.16), in: Circle())
                    Text(whoNote(m))
                        .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if !script, st?.scriptEnabled != nil {
            // MOD-06c: синк агентом імпортованого модуля (його `sync.prompt` написав автор) вмикає людина —
            // під перемикачем завдання автора дослівно, увімкнення — через аркуш «Увімкнути синк агентом?».
            let task = ModuleScriptGate.agentTask(m)
            ModuleFormRow("Синк увімкнено") {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 6) {
                        if st?.scriptEnabled == false {
                            Text("модуль імпортовано — агент не синхронізує його за розкладом, доки не ввімкнеш")
                                .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
                        }
                        if let task {
                            ModuleTaskText(text: task, footer: "завдання від автора модуля · \(ModulePackage.syncLabel(model.syncEvery(m)))")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Toggle("", isOn: Binding(get: { st?.scriptEnabled != false },
                                             set: { v in
                                                 if v, task != nil { ui.confirmSync = true }
                                                 else { model.setModule(m.id) { $0.scriptEnabled = v } }
                                             }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                        .accessibilityLabel("Синк увімкнено")
                }
            }
        }
        if script {
            // module-scripts.md, MOD-06a: чужий скрипт вмикає людина; «Лагодити агентом» — автолагодження раз на добу. MOD-06b, MOD-09b.
            if st?.scriptEnabled != nil {
                // Змішаний режим (`sync.then`): той самий перемикач вмикає і завдання агенту, яке написав автор, —
                // показуємо його дослівно, а вмикаємо через аркуш «Увімкнути синк агентом?», як MOD-06c.
                let task = ModuleScriptGate.agentTask(m)
                ModuleFormRow("Скрипт увімкнено", hint: st?.scriptEnabled == false
                              ? (task == nil ? "модуль імпортовано — скрипт не запускається, доки не ввімкнеш"
                                             : "модуль імпортовано — ні скрипт, ні завдання агенту не запускаються, доки не ввімкнеш")
                              : nil) {
                    HStack(alignment: .top, spacing: 10) {
                        if let task {
                            ModuleTaskText(text: task, footer: "потім агент · завдання від автора модуля")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        } else {
                            Spacer(minLength: 0)
                        }
                        Toggle("", isOn: Binding(get: { st?.scriptEnabled != false },
                                                 set: { v in
                                                     if v, task != nil { ui.confirmSync = true }
                                                     else { model.setModule(m.id) { $0.scriptEnabled = v }; if v { model.syncModule(m) } }
                                                 }))
                            .toggleStyle(.switch).labelsHidden().controlSize(.small)
                            .accessibilityLabel("Скрипт увімкнено")
                    }
                }
            }
            ModuleFormRow("Лагодити агентом", hint: "скрипт упав і повтори не допомогли — агент раз на добу пропонує виправлення («було → стане»), у денний ліміт") {
                Toggle("", isOn: Binding(get: { st?.fixByAgent != false }, set: { v in model.setModule(m.id) { $0.fixByAgent = v ? nil : false } }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    .accessibilityLabel("Лагодити агентом")
            }
        }
        ModuleFormRow("Зберігати") {
            SSegmented(options: ModuleSync.keepChoices, selection: Binding(
                get: { model.syncKeep(m) ?? "all" },
                set: { v in model.setModule(m.id) { $0.syncKeep = v == (m.sync?.keep ?? "all") ? nil : v } }))
        }
        let policy = model.syncOnError(m)
        ModuleFormRow("Якщо помилка", hint: policy.retries == 0 ? "«не повторювати» — модуль стає на паузу до ручного запуску" : nil) {
            VStack(alignment: .leading, spacing: 6) {
                SSegmented(options: [(3, ModuleSync.retryLabel), (0, "не повторювати")], selection: Binding(
                    get: { policy.retries > 0 ? 3 : 0 },
                    set: { v in setPolicy(m, .init(retries: v, notify: policy.notify)) }))
                SSegmented(options: [(true, "сказати"), (false, "мовчки")], selection: Binding(
                    get: { policy.notify },
                    set: { v in setPolicy(m, .init(retries: policy.retries, notify: v)) }))
            }
        }
        if st?.syncPaused == true {
            // MOD-09a «НА ПАУЗІ»: ⏸ причина · «Продовжити».
            ModuleFormRow("На паузі") {
                HStack(spacing: 10) {
                    Image(systemName: "pause.fill").font(.z(size: 10)).foregroundStyle(Z.yellow)
                    Text(ModuleSync.pauseText(log: model.moduleSyncLog[m.id] ?? [])).font(.z(size: 12)).foregroundStyle(Z.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 6)
                    Button("Продовжити") { model.setModule(m.id) { $0.syncPaused = false } }.buttonStyle(PillButtonStyle(primary: true))
                }
            }
        }
        HStack(spacing: 8) {
            Button(s.running ? "Оновлюю…" : "Оновити зараз") { model.syncModule(m) }.buttonStyle(PillButtonStyle(primary: st?.syncPaused != true))
                .disabled(s.running || (!m.isScriptSync && !model.agent.isAvailable))
                .help(m.isScriptSync ? "Скриптом модуля — без агента і ліміту" : "Агентом, рахується в денний ліміт")
            if st?.syncPaused != true {
                Button("Пауза") { model.setModule(m.id) { $0.syncPaused = true } }.buttonStyle(PillButtonStyle())
            }
            Button("Змінити словами…") { openThread() }.buttonStyle(PillButtonStyle())
            Spacer()
        }
        .padding(EdgeInsets(top: 11, leading: 16, bottom: 11, trailing: 16))
        .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    /// Пояснення під сегментом «агент / скрипт».
    private func whoNote(_ m: ModuleManifest) -> String {
        guard m.isScriptSync else { return "Оновлює агент. Якщо в джерела є API, його можна перевести на скрипт — попроси в «Змінити словами…»." }
        if model.moduleState(m.id)?.scriptEnabled == false {
            return "Скрипт вимкнено: модуль не з твоєї бази. Він ходитиме" + (m.net.isOn ? " лише на \(m.net.label)" : " лише у свої файли") + " — увімкни, якщо довіряєш."
        }
        var t = "Скрипт модуля ходить у джерело сам" + (m.net.isOn ? " (\(m.net.label))" : "") + " — за секунди, без агента."
        if let then = m.sync?.then {
            let every = (then.every ?? "1d").lowercased()
            let when = every == "each" ? "після кожного оновлення з новим" : every == "manual" ? "лише за «Оновити зараз»"
                : (ModuleSync.interval(every).map { $0 >= 86_400 ? "раз на \(Int($0 / 86_400) == 1 ? "день" : "\(Int($0 / 86_400)) дн.")" : "раз на \(Int($0 / 3600)) год" } ?? "раз на день")
            t += " Агент опрацьовує забране \(when) — лише якщо є нове."
        }
        return t
    }

    private func whoSegment(_ t: String, selected sel: Bool) -> some View {
        Text(t).font(.z(size: 12, weight: sel ? .semibold : .regular)).foregroundStyle(sel ? Z.text : Z.muted)
            .padding(.horizontal, 10).frame(height: 24)
            .background(sel ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(sel ? Z.accent : .clear, lineWidth: 2))
    }

    @ViewBuilder private func journal(_ m: ModuleManifest) -> some View {
        let log = model.moduleSyncLog[m.id] ?? []
        ModuleFormCard("Журнал синку") {
            VStack(alignment: .leading, spacing: 6) {
                if log.isEmpty { Text("ще не оновлювалось").font(.z(size: 12)).foregroundStyle(Z.muted) }
                ForEach(Array(log.prefix(8).enumerated()), id: \.offset) { _, e in
                    HStack(spacing: 8) {
                        Text(Calendar.current.isDateInToday(e.at) ? DateFormats.HHmm.string(from: e.at)
                             : "\(DateFormats.ddMM.string(from: e.at)) \(DateFormats.HHmm.string(from: e.at))")
                            .font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.faint)
                        Text(e.status.symbol).font(.z(size: 12, weight: .semibold))
                            .foregroundStyle(e.status == .ok ? Z.green : e.status == .retry ? Z.yellow : Z.red).frame(width: 12)
                        Text(line(e)).font(.z(size: 12)).foregroundStyle(Z.text2).lineLimit(1).help(e.note)
                        Spacer(minLength: 4)
                        if let id = e.runId {
                            LinkButton(title: ui.openRun == id ? "сховати" : "лог") { ui.toggleRun(id, lebase: model.lebase.root) }
                        } else if e.by == "script", !(e.log ?? []).isEmpty || !e.ok {
                            // Запуск скрипта: журнал `lebase.log` лежить у самому рядку (без ключів).
                            let id = "script-\(e.at.timeIntervalSince1970)"
                            LinkButton(title: ui.openRun == id ? "сховати" : "лог") { ui.toggleScript(id, lines: (e.log ?? []) + (e.ok ? [] : ["✗ " + e.note])) }
                        }
                    }
                    if let id = e.runId, ui.openRun == id { runOutput(m, e) }
                    else if e.by == "script", ui.openRun == "script-\(e.at.timeIntervalSince1970)" { runOutput(m, e) }
                }
                HStack(spacing: 8) {
                    LinkButton(title: "Відкрити лог") { openLog(m) }
                    SHint("зберігаю 7 днів")
                }
                .padding(.top, 2)
            }
            .padding(EdgeInsets(top: 8, leading: 16, bottom: 14, trailing: 16))
        }
    }

    /// MOD-09a: повний вивід запуску в тому ж вікні; для помилки — ще «Надіслати розробнику».
    private func runOutput(_ m: ModuleManifest, _ e: ModuleSyncEntry) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView {
                Text(ui.runLines.isEmpty ? "читаю…" : ui.runLines.joined(separator: "\n"))
                    .font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.text2).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 180)
            if e.status != .ok {
                Button("Надіслати розробнику") {
                    FeedbackWindow.show(prefill: "Синк модуля «\(m.name)» не вдався \(DateFormats.HHmm.string(from: e.at)): \(e.note)", kind: .bug)
                }
                .buttonStyle(PillButtonStyle())
            }
        }
        .padding(10)
        .background(Z.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
    }

    /// «✦ агент: оновлено 4 метрики · 1,2 с · 2 файли · 18 КБ»; ↻ — «повтор через 1 хв».
    private func line(_ e: ModuleSyncEntry) -> String {
        // ✦ — хід агента; запуск скрипта — «скрипт».
        var parts = [(e.by == "script" ? "скрипт · " : "✦ ") + e.note]
        if e.status == .retry { parts.append("повтор через \(Int(ModuleSync.retryDelay / 60)) хв") }
        if let d = e.durationLabel { parts.append(d) }
        if let v = e.volumeLabel { parts.append(v) }
        return parts.joined(separator: " · ")
    }

    private func setPolicy(_ m: ModuleManifest, _ p: ModuleSync.ErrorPolicy) {
        let raw = p.raw
        model.setModule(m.id) { $0.syncOnError = raw == ModuleSync.ErrorPolicy.parse(m.sync?.onError).raw ? nil : raw }
    }

    /// «mcp:grafana» → підключено / ні; не MCP або список ще не завантажено — nil.
    private func mcpStatus(_ source: String?) -> Bool? {
        guard let s = source, s.hasPrefix("mcp:"), let servers = model.mcpServers else { return nil }
        let name = s.dropFirst(4).lowercased()
        let match = servers.filter { $0.name.lowercased().contains(name) || $0.title.lowercased() == name }
        return match.contains { $0.status == .connected }
    }

    /// Запис останнього запуску синку; немає — сам журнал синку.
    private func openLog(_ m: ModuleManifest) {
        if let e = model.moduleSyncLog[m.id]?.first, let id = e.runId {
            let u = AgentRuns.dir(lebase: model.lebase.root).appendingPathComponent("\(id).jsonl")
            if FileManager.default.fileExists(atPath: u.path) { NSWorkspace.shared.open(u); return }
        }
        let u = ModuleSyncLog.url(m.id, lebase: model.lebase.root)
        if FileManager.default.fileExists(atPath: u.path) { NSWorkspace.shared.open(u) } else { model.showToast("Журнал синку ще порожній") }
    }

    private func export(_ c: (name: String, csv: String)) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = c.name
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let out = panel.url else { return }
        do { try c.csv.write(to: out, atomically: true, encoding: .utf8); model.showToast("Експортовано: \(out.lastPathComponent)") }
        catch { model.showToast("Не вдалося експортувати") }
    }
}

/// MOD-06: «Немає потрібного? Попроси агента — він змінить модуль і, якщо треба, додасть сюди нове налаштування.» → `changeModule`.
struct ModuleAskAgent: View {
    @EnvironmentObject var model: AppModel
    let manifest: ModuleManifest
    var onSent: () -> Void = {}
    @StateObject private var composer = ComposerState()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Попроси агента — він змінить модуль і, якщо треба, додасть сюди нове налаштування.")
                .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            AgentComposer(state: composer, placeholder: "Напр.: «додай режим тесту з 4 варіантами»", showProject: false, showChips: false,
                          busy: model.moduleChanging.contains(manifest.id)) { text, _ in send(text) }
                .accessibilityLabel("Повідомлення агенту")
        }
    }

    private func send(_ text: String) {
        let t = text.trimmed
        guard !t.isEmpty else { return }
        composer.text = ""
        model.changeModule(manifest, request: t)
        onSent()
    }
}
