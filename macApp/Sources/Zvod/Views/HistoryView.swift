import SwiftUI
import ZvodCore

/// «Історія змін» (макет MVP «15»): ручних комітів немає — аппка комітить і пушить сама, а відкотити можна звідси.
@MainActor
final class HistoryState: ObservableObject {
    @Published var commits: [GitCommit] = []
    @Published var loading = false
    @Published var confirm: GitCommit?
    @Published var busy: String?
    /// «лог» у банері «Push не пройшов» (ST-01a).
    @Published var showLog = false
    /// ST-01c: «Показати» у банері чужих незакомічених файлів — їхній список (nil — сховано).
    @Published var dirtyFiles: [String]?

    func toggleDirty(_ repo: URL) {
        if dirtyFiles != nil { dirtyFiles = nil; return }
        Task.detached(priority: .userInitiated) {
            let f = Git.dirtyFiles(repo: repo)
            await MainActor.run { self.dirtyFiles = f }
        }
    }

    /// ST-01c «закомітити»: лише на клік людини — ці файли одним комітом і push (аппка сама їх не комітить).
    func commitDirty(_ model: AppModel) {
        let repo = model.lebase.root, online = model.network.isOnline
        busy = "комічу…"
        Task.detached(priority: .userInitiated) {
            let files = Git.dirtyFiles(repo: repo)
            var sha: String?, failure: String?
            if !files.isEmpty {
                do { sha = try Git.commit(paths: files, message: SyncBanner.dirtyCommitMessage(files.count), repo: repo) }
                catch { failure = error.localizedDescription }
            }
            let r: SyncOutcome? = sha == nil ? nil : Git.sync(repo: repo, online: online)
            await MainActor.run {
                self.busy = nil; self.dirtyFiles = nil
                if let failure { model.showToast("Не вдалося зберегти: \(failure)") }
                if let r { model.handleSync(r, sha: sha) } else { model.refreshGit() }
                self.load(repo)
            }
        }
    }

    func load(_ repo: URL) {
        loading = true
        Task.detached(priority: .userInitiated) {
            // ST-01: від нового до старого (git log після rebase може перемішати час комітів).
            let c = ((try? Git.history(repo: repo, limit: 40)) ?? []).sorted { $0.date > $1.date }
            await MainActor.run { self.commits = c; self.loading = false }
        }
    }
}

struct HistoryView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var agent: AgentRunner
    @ObservedObject var state: HistoryState

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                // ST-01d: «Лише цей Mac» / iCloud — історія своя на кожному Mac, так і пишемо.
                Text(model.sync?.hasRemote == false ? "Історія змін на цьому Mac" : "Історія змін").font(.z(size: 20, weight: .bold))
                Text("останні 40 версій").font(.z(size: 12)).foregroundStyle(Z.muted)
                Spacer()
                // ST-01d «Повернути версію…»: вибрати версію зі списку — та сама «Відкотити» з підтвердженням.
                Menu("Повернути версію…") {
                    ForEach(state.commits.prefix(15)) { c in
                        Button("\(ShortAge.commitLabel(c.date)) · \(c.title.prefix(60))") { state.confirm = c }
                    }
                }
                .menuStyle(.button).fixedSize().disabled(state.commits.isEmpty || state.busy != nil)
                // ST-01b: «Синхронізувати зараз» — pull + push без чекання автосинку; «Pull і push» — лише після помилки push.
                if model.sync?.hasRemote != false {   // ST-01d: без GitHub синхронізувати нема з чим
                    Button("Синхронізувати зараз") { model.syncNow() }.disabled(state.busy != nil)
                }
                if model.pushFailures > 0 { Button("Підтягнути і відправити") { model.pullRebaseAndPush() } }
                Button { state.load(model.lebase.root); model.refreshGit() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(IconButtonStyle()).help("Оновити")
            }
            if let p = model.pendingCommitLabel { pendingRow(p) }
            syncBanner
            // ST-01d: «Лише цей Mac» без копії — нагадування про Time Machine, раз; «Пізніше» — 30 днів.
            if let tm = model.timeMachineReminder {
                HStack(spacing: 10) {
                    Text("!").font(.z(size: 11)).foregroundStyle(Z.yellow)
                    Text(tm).font(.z(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                    Button(model.timeMachine == .off ? "Як увімкнути" : "Відкрити") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension")!)
                    }.buttonStyle(PillButtonStyle()).fixedSize()
                    LinkButton(title: "Пізніше") { model.timeMachineLater() }.fixedSize()
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.yellow.opacity(0.38)))
            }
            if state.commits.isEmpty {
                Text(state.loading ? "Читаю історію…" : "Версій ще немає.").font(.z(size: 13)).foregroundStyle(Z.muted)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(state.commits) { c in row(c); Divider() }
                    }
                }
            }
            Divider()
            // ST-01b «Перемикачі»: ті самі, що в Налаштування → База.
            VStack(alignment: .leading, spacing: 10) {
                Text("ЯК ЗБЕРІГАТИ").font(.z(size: 11, weight: .bold)).tracking(0.66).foregroundStyle(Z.muted)
                toggle("Хід агента — одним рядком в історії", "усі правки треду за хід — один рядок в історії", $agent.agentAutocommit)
                toggle("Збір — зберегти, що лишив", "якщо скіл Збору лишив незбережене — аппка збереже", $agent.zvodkaAutocommit)
                Text("Автосинк: галочки, коментарі, нові задачі й повідомлення в тредах — збережу через \(Int(model.commitDelay)) с після останньої зміни. Підпис версії пише аппка. «Відкотити» — нова версія, що скасовує зміну; історія не переписується.")
                    .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(EdgeInsets(top: 24, leading: 28, bottom: 20, trailing: 28))
        .frame(minWidth: 640, minHeight: 480)
        .buttonStyle(PillButtonStyle())
        .background(Z.window)
        .foregroundStyle(Z.text)
        .onAppear { state.load(model.lebase.root); model.refreshGit() }
        // ST-22: незворотне — ConfirmDialog (раніше системний confirmationDialog).
        .sheet(isPresented: Binding(get: { state.confirm != nil }, set: { if !$0 { state.confirm = nil } })) {
            if let c = state.confirm {
                ConfirmDialog(title: "Відкотити «\(c.title.prefix(50))»?",
                              message: "Буде нова версія, що скасовує \(c.short) (\(c.files.prefix(3).joined(separator: ", "))), і push. Саму історію не переписую — відкат теж можна відкотити.",
                              confirm: "Відкотити", cancel: { state.confirm = nil }) { _ in
                    state.confirm = nil
                    revert(c)
                }
            }
        }
    }

    private func toggle(_ title: String, _ hint: String, _ on: Binding<Bool>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: on).toggleStyle(.switch).labelsHidden().controlSize(.small)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.z(size: 13))
                Text(hint).font(.z(size: 12)).foregroundStyle(Z.muted)
            }
        }
    }

    // ST-01b «↻ Коміт за хвилину: tasks.md, inbox/… · зараз»
    private func pendingRow(_ files: String) -> some View {
        HStack(spacing: 10) {
            Text("↻").font(.z(size: 11)).foregroundStyle(Z.accentText)
            Text("Збережу за хвилину: \(files)").font(.z(size: 13)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            LinkButton(title: "зараз") { model.flushCommit() }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.accent.opacity(0.4)))
    }

    // ST-01a: один банер над списком комітів — 6 станів; шостий — «чужі незакомічені файли» (ST-01c): «Показати» — список,
    // «закомітити» — посиланням, лише на клік (поки агент працює чи чекає відкладений коміт — неактивне).
    private var syncBanner: some View {
        let b = model.syncBanner
        let tint = color(b.tone)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Text(b.mark).font(.z(size: 11)).foregroundStyle(b.tone == .neutral ? Z.muted : tint)
                Text(b.text).font(.z(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                if let busy = state.busy { ProgressView().controlSize(.small); Text(busy).font(.z(size: 12)).foregroundStyle(Z.muted) }
                if let a = b.action {
                    Button(a) { act(b) }.buttonStyle(PillButtonStyle(primary: b.actionPrimary)).disabled(state.busy != nil).fixedSize()
                }
                if case .pushFailed = b, model.pushProblem != nil {
                    LinkButton(title: "лог") { state.showLog.toggle() }
                }
                if let l = b.link {
                    LinkButton(title: l) { state.commitDirty(model) }
                        .disabled(state.busy != nil || model.agent.isRunning || model.pendingCommitLabel != nil)
                        .help(model.agent.isRunning ? "Агент працює — збережу після нього" : "Зберегти ці файли однією версією")
                }
            }
            if case .dirty = b, let files = state.dirtyFiles {
                Text(files.isEmpty ? "Уже немає — робоча копія чиста" : files.joined(separator: "\n"))
                    .font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .pushFailed = b, state.showLog, let log = model.pushProblem {
                Text(log).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(b.tone == .neutral ? Z.surface : tint.opacity(b.tone == .accent ? 0.14 : 0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(b.tone == .neutral ? Z.hairline : tint.opacity(b.tone == .ok ? 0.3 : 0.38)))
    }

    private func color(_ t: SyncBanner.Tone) -> Color {
        switch t {
        case .ok: return Z.green
        case .accent: return Z.accent
        case .warning: return Z.yellow
        case .error: return Z.red
        case .neutral: return Z.muted
        }
    }

    private func act(_ b: SyncBanner) {
        switch b {
        case .behind, .pushFailed: model.pullRebaseAndPush()
        case .ahead: model.pushIfAhead()
        case .noUpstream: SettingsOpener.open(section: .base)
        case .dirty: state.toggleDirty(model.lebase.root)
        case .iCloudConflict(let f): model.mergeICloudCopy(f)
        case .iCloudOff: NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preferences.AppleIDPrefPane")!)
        default: break
        }
    }

    private func row(_ c: GitCommit) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(when(c.date)).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).frame(width: 74, alignment: .leading).padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                Text(c.title).font(.z(size: 13, weight: .semibold)).lineLimit(2).help(c.subject)
                Text(files(c)).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 8)
            Text(c.origin.rawValue).font(.z(size: 11)).foregroundStyle(Z.muted).padding(.top, 2)
            Text(c.short).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.faint).padding(.top, 2)
            Button("Відкотити") { state.confirm = c }.disabled(state.busy != nil)
        }
        .padding(.vertical, 10)
    }

    private func files(_ c: GitCommit) -> String {
        let shown = c.files.prefix(2).joined(separator: " · ")
        return c.files.count > 2 ? shown + " · +\(c.files.count - 2)" : shown
    }

    private func when(_ d: Date) -> String {
        if Calendar.local.isDateInToday(d) { return DateFormats.HHmm.string(from: d) }
        return DateFormats.ddMM.string(from: d) + " " + DateFormats.HHmm.string(from: d)
    }

    private func revert(_ c: GitCommit) {
        let repo = model.lebase.root
        state.busy = "відкат \(c.short)…"
        model.flushCommit()
        Task.detached(priority: .userInitiated) {
            let online = await MainActor.run { model.network.isOnline }
            let res: Result<String, Error> = Result { try Git.revert(sha: c.sha, repo: repo) }
            let sync = (try? res.get()) != nil ? Git.sync(repo: repo, online: online) : nil
            await MainActor.run {
                state.busy = nil
                switch res {
                case .success(let sha):
                    if let sync, !sync.ok, sync != .local { model.handleSync(sync, sha: sha) }
                    else { model.showToast("Відкочено \(c.short) → \(sha)" + (sync == .local ? "" : ", відправлено на GitHub")) }
                case .failure(let e): model.showToast("Відкат не вдався: \(e.localizedDescription)")
                }
                state.load(repo)
                model.reload()
            }
        }
    }
}

@MainActor
enum HistoryController {
    private static var window: NSWindow?
    private static let state = HistoryState()

    /// MAIN-06d (21.11): з «Зміни» файлу в «Базі» — одразу підтвердження відкату цієї версії.
    static func show(revert c: GitCommit) {
        show()
        state.confirm = c
    }

    static func show() {
        let w = window ?? {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 640),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            w.title = "Lebase — історія змін"
            w.isReleasedWhenClosed = false
            // Поверх повноекранного головного вікна — на тому ж робочому столі, а не на іншому Space.
            w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
            w.setFrameAutosaveName("ZvodHistory")
            w.contentView = NSHostingView(rootView: HistoryView(agent: AppModel.shared.agent, state: state).environmentObject(AppModel.shared))
            if w.frame.origin == .zero { w.center() }
            window = w
            return w
        }()
        state.load(AppModel.shared.lebase.root)
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }
}
