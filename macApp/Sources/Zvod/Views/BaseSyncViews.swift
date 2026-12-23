import SwiftUI
import AppKit
import ZvodCore

/// Синк бази в Налаштування → База (SET-05 / SET-05a): «Куди» змінюється тут, без майстра. iCloud — перенос папки бази
/// з підтвердженням (`FileManager.moveItem`, той самий диск — миттєво); GitHub — вхід `gh auth login --web` кодом у
/// браузері, приватний репозиторій (створити або вибрати наявний), перший push; «Лише цей Mac» — remote прибирається,
/// нічого не видаляється. Логіка — `BaseSync` у ядрі.
@MainActor
final class BaseSyncModel: ObservableObject {
    enum GitHubStep: Equatable { case idle, checking, code(String), choose, connecting(String), different(String), done(String), error(String) }

    @Published var remote: String?
    @Published var confirm: BaseSyncMode?
    @Published var moving = false
    /// SET-05a (2): перенос між дисками — «840 з 1 240 файлів», «Скасувати» (копія прибирається).
    @Published var moveProgress: (done: Int, total: Int)?
    @Published var movingToICloud = true
    private let cancelMove = MoveCancel()
    final class MoveCancel: @unchecked Sendable { var on = false }
    @Published var moveError: String?
    @Published var github: GitHubStep = .idle
    @Published var githubOpen = false
    @Published var repos: [String] = []
    @Published var login = ""
    @Published var createName = ""
    @Published var pickExisting: String?
    @Published var useExisting = false
    /// SET-05a (6): у «Змінити репозиторій» вибрали «Створити новий приватний…» — форма створення.
    @Published var changeCreate = false
    @Published var confirmReplace = false
    private var loginProcess: Process?

    var root: URL { AppModel.shared.lebase.root }
    var iCloud: URL { BaseSync.iCloudRoot() }
    var mode: BaseSyncMode { BaseSync.mode(base: root, remote: remote, iCloudRoot: iCloud) }
    var repo: String? { BaseSync.githubRepo(remote: remote) }

    /// ST-01d: скільки версій в історії і що з копіями Time Machine.
    @Published var versions: Int?
    @Published var timeMachine: TimeMachineStatus?

    func refresh() {
        let r = root
        Task.detached {
            let out = (try? Shell.run(["git", "remote", "get-url", "origin"], cwd: r)).flatMap { $0.ok ? $0.stdout.trimmed : nil }
            let n = (try? Shell.run(["git", "rev-list", "--count", "HEAD"], cwd: r)).flatMap { Int($0.stdout.trimmed) }
            let dest = (try? Shell.run(["/usr/bin/tmutil", "destinationinfo"])).map { $0.stdout + $0.stderr } ?? ""
            let last = (try? Shell.run(["/usr/bin/tmutil", "latestbackup"])).map { $0.stdout } ?? ""
            let tm = TimeMachineStatus.parse(destinations: dest, latestbackup: last)
            await MainActor.run { self.remote = out?.isEmpty == true ? nil : out; self.versions = n; self.timeMachine = tm }
        }
    }

    // MARK: iCloud

    private var privateFiles: Int { BaseSync.privateFileCount(root: root, paths: PrivatePaths.current) }
    private var busy: Bool { AppModel.shared.agent.isRunning }

    func moveBlocker(toICloud: Bool) -> String? {
        BaseSync.moveBlocker(toICloud: toICloud, iCloudOn: BaseSync.iCloudAvailable(root: iCloud), privateFiles: privateFiles, busy: busy)
    }

    /// Перенести базу (в iCloud — `iCloud Drive/Lebase`; назад — `~/Documents/Lebase`). Спершу відкладений коміт.
    func move(toICloud: Bool) {
        if let b = moveBlocker(toICloud: toICloud) { moveError = b; return }
        let m = AppModel.shared
        m.flushCommit()
        let from = root
        let to = toICloud ? BaseSync.iCloudTarget(root: iCloud) : BaseSync.localTarget()
        moving = true; moveError = nil; moveProgress = nil; movingToICloud = toICloud
        let cancel = cancelMove
        cancel.on = false
        Task.detached {
            var err: String?
            var cancelled = false
            do {
                // ST-01d: історія змін в iCloud не їде — спершу винести `.git` на цей Mac, потім переносити папку;
                // назад — спершу перенести, потім повернути історію в базу.
                if toICloud { try BaseHistory.externalize(from) }
                try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                if BaseMove.sameVolume(from, to) {
                    try FileManager.default.moveItem(at: from, to: to)
                } else {
                    // Інший диск — копіюємо по файлу з прогресом; скасовано — копію прибрано, історію повертаємо в базу.
                    let done = try BaseMove.copy(from: from, to: to) { d, t in
                        Task { @MainActor in self.moveProgress = (d, t) }
                        return !cancel.on
                    }
                    if done { try FileManager.default.removeItem(at: from) } else {
                        cancelled = true
                        if toICloud { try? BaseHistory.internalize(from) }
                    }
                }
                if !cancelled, !toICloud { try BaseHistory.internalize(to) }
            } catch { err = error.localizedDescription }
            let wasCancelled = cancelled
            await MainActor.run {
                self.moving = false
                self.moveProgress = nil
                if wasCancelled { AppModel.shared.showToast("Перенос скасовано — база лишилась на місці"); return }
                if let err { self.moveError = "Не вдалося перенести: \(err). База лишилась на місці."; return }
                // Пісочниця (`--lebase`) — шлях лише на цей запуск, у спільні налаштування не пишемо.
                m.setLebase(to, persist: !CommandLine.arguments.contains("--lebase"))
                if toICloud { m.baseSyncIssue = nil }
                m.showToast(toICloud ? "Базу перенесено в iCloud Drive — \(to.lastPathComponent). Історія змін лишилась на цьому Mac"
                                     : "Базу повернуто на цей Mac — \(to.path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))")
                self.refresh()
            }
        }
    }

    func cancelMoving() { cancelMove.on = true }

    // MARK: GitHub

    func disableGitHub() {
        let r = root
        Task.detached {
            _ = try? Shell.run(["git", "remote", "remove", "origin"], cwd: r)
            await MainActor.run { self.refresh(); AppModel.shared.refreshGit(); AppModel.shared.showToast("Синк з GitHub вимкнено — репозиторій лишився на GitHub") }
        }
    }

    /// «Приватний GitHub» / «Змінити репозиторій…»: вхід (якщо треба) → вибір репозиторію.
    func startGitHub() {
        githubOpen = true
        changeCreate = false
        // Без `gh` — вхід кодом через OAuth App Lebase (є client_id): токен уже є — одразу репозиторії.
        if GitHubLogin.preferred {
            if GitHubLogin.hasToken { loadRepos(nil) } else { deviceLogin() }
            return
        }
        guard let gh = Shell.find("gh") else { github = .error("Потрібен GitHub CLI: brew install gh — і спробуй ще раз."); return }
        github = .checking
        Task.detached {
            let ok = (try? Shell.run([gh, "auth", "status", "--hostname", "github.com"]))?.ok ?? false
            await MainActor.run { if ok { self.loadRepos(gh) } else { self.runLogin(gh) } }
        }
    }

    /// `gh auth login --web`: у виводі — одноразовий код; «Скопіювати і відкрити GitHub», далі чекаємо, поки gh завершиться.
    private func runLogin(_ gh: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: gh)
        p.arguments = ["auth", "login", "--hostname", "github.com", "--git-protocol", "https", "--web", "--skip-ssh-key"]
        var env = ProcessInfo.processInfo.environment
        env["GH_BROWSER"] = "true"   // браузер відкриваємо самі — кнопкою, після копіювання коду
        p.environment = env
        let out = Pipe(), inp = Pipe()
        p.standardOutput = out; p.standardError = out; p.standardInput = inp
        Shell.noSigPipe(inp)
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let s = String(data: h.availableData, encoding: .utf8) ?? ""
            if let code = BaseSync.deviceCode(in: s) {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.github = .code(code) } }
            }
            if s.lowercased().contains("press enter") { try? inp.fileHandleForWriting.write(contentsOf: Data("\n".utf8)) }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if proc.terminationStatus == 0 { self.loadRepos(gh) } else if self.githubOpen { self.github = .error("Вхід у GitHub не вдався або скасовано.") }
                }
            }
        }
        do { try p.run(); loginProcess = p } catch { github = .error("gh не запустився: \(error.localizedDescription)") }
    }

    private var deviceTask: Task<Void, Never>?

    /// Вхід кодом без `gh`: код → «Скопіювати і відкрити GitHub» → чекаю підтвердження → репозиторії.
    private func deviceLogin() {
        github = .checking
        deviceTask?.cancel()
        deviceTask = Task { [weak self] in
            do {
                let c = try await GitHubLogin.requestCode()
                await MainActor.run { self?.github = .code(c.userCode) }
                try await GitHubLogin.poll(c)
                await MainActor.run { if self?.githubOpen == true { self?.loadRepos(nil) } }
            } catch is CancellationError {
            } catch {
                await MainActor.run { if self?.githubOpen == true { self?.github = .error(error.localizedDescription) } }
            }
        }
    }

    func copyCodeAndOpen(_ code: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(code, forType: .string)
        NSWorkspace.shared.open(URL(string: "https://github.com/login/device")!)
    }

    /// `gh` nil — через REST з токеном входу кодом.
    private func loadRepos(_ gh: String?) {
        github = .checking
        let base = root
        Task.detached {
            let user: String, list: [String]
            if let gh {
                user = (try? Shell.run([gh, "api", "user", "-q", ".login"]))?.stdout.trimmed ?? ""
                list = (try? Shell.run([gh, "repo", "list", "--visibility", "private", "--json", "nameWithOwner", "--limit", "200",
                                        "-q", ".[].nameWithOwner"]))?.stdout.split(separator: "\n").map(String.init) ?? []
            } else {
                guard let u = await GitHubLogin.login() else {
                    // Токен відкликали чи протух — забути і ввійти кодом заново.
                    GitHubLogin.forget()
                    await MainActor.run { self.deviceLogin() }
                    return
                }
                user = u
                list = await GitHubLogin.repos()
            }
            await MainActor.run {
                self.login = user
                self.repos = list.sorted()
                self.createName = BaseSync.repoName(for: base)
                // Репозиторій з такою назвою вже твій — одразу пропонуємо його, а не «створити» з помилкою.
                let same = "\(user)/\(self.createName)"
                self.useExisting = list.contains(same)
                self.pickExisting = list.contains(same) ? same : nil
                self.createError = nil
                self.github = .choose
            }
        }
    }

    func cancelGitHub() {
        loginProcess?.terminate(); loginProcess = nil
        deviceTask?.cancel(); deviceTask = nil
        if case .different = github {
            let base = root
            Task.detached { _ = try? Shell.run(["git", "remote", "remove", Self.candidate], cwd: base) }   // origin лишається як був
        }
        githubOpen = false; github = .idle; createError = nil
    }

    /// Тимчасовий remote: `origin` не чіпаємо, доки не ясно, що підключаємо (20.11: «Скасувати» після «іншої історії»
    /// лишав origin на чужому репозиторії, а невдале «Створити» — базу без remote).
    static let candidate = "lebase-candidate"
    @Published var createError: String?

    /// «Підключити»: новий приватний — `gh repo create` у тимчасовий remote, потім він стає `origin`; наявний — порівняти історію.
    func connect() {
        // Вхід кодом — і створення через REST з тим самим токеном (з `gh` поруч він створював би своїм протоколом, напр. SSH).
        let gh = GitHubLogin.preferred ? nil : Shell.find("gh")
        guard gh != nil || GitHubLogin.preferred else { return }
        let base = root
        let cand = Self.candidate
        AppModel.shared.flushCommit()
        createError = nil
        if !useExisting {
            let name = createName.trimmed
            guard !name.isEmpty else { return }
            if repos.contains("\(login)/\(name)") {
                createError = "Репозиторій \(login)/\(name) уже є — вибери його в «Вибрати наявний» або дай іншу назву."
                return
            }
            github = .connecting("\(login)/\(name)")
            guard let gh else {
                // Без `gh`: REST створює порожній приватний, далі — той самий перший push, що й для наявного.
                Task {
                    do {
                        let repo = try await GitHubLogin.create(name)
                        _ = await Task.detached { () -> Bool in
                            _ = try? Shell.run(["git", "remote", "remove", cand], cwd: base)
                            return (try? Shell.run(["git", "remote", "add", cand, GitHubDevice.remoteURL(repo)], cwd: base))?.ok ?? false
                        }.value
                        self.pushFirst(repo, rebase: false)
                    } catch {
                        self.createError = error.localizedDescription
                        self.github = .choose
                    }
                }
                return
            }
            Task.detached {
                _ = try? Shell.run(["git", "remote", "remove", cand], cwd: base)
                let r = try? Shell.run([gh, "repo", "create", name, "--private", "--source", base.path, "--remote", cand, "--push"], cwd: base)
                let ok = r?.ok == true
                if ok { Self.promote(cand, base: base) } else { _ = try? Shell.run(["git", "remote", "remove", cand], cwd: base) }
                await MainActor.run {
                    if ok { self.finish("\(self.login)/\(name)") }
                    else {
                        let err = (r?.stderr ?? "").lowercased()
                        self.createError = err.contains("already exists") ? "Репозиторій з такою назвою вже є — вибери його в «Вибрати наявний» або дай іншу назву."
                            : "Не вдалося створити репозиторій: " + ((r?.stderr.trimmed).map { String($0.suffix(160)) } ?? "gh не відповів")
                        self.github = .choose
                    }
                }
            }
            return
        }
        guard let repo = pickExisting else { return }
        github = .connecting(repo)
        Task.detached {
            let url = "https://github.com/\(repo).git"
            _ = try? Shell.run(["git", "remote", "remove", cand], cwd: base)
            _ = try? Shell.run(["git", "remote", "add", cand, url], cwd: base)
            let fetch = try? Shell.run(["git", "fetch", cand], cwd: base)
            let local = (try? Shell.run(["git", "rev-list", "--max-parents=0", "HEAD"], cwd: base))?.stdout.split(separator: "\n").map(String.init) ?? []
            let remote = fetch?.ok == true
                ? ((try? Shell.run(["git", "rev-list", "--max-parents=0", "--remotes=\(cand)"], cwd: base))?.stdout.split(separator: "\n").map(String.init) ?? [])
                : []
            let rel = BaseSync.relation(localRoots: local, remoteRoots: remote)
            await MainActor.run {
                switch rel {
                case .different: self.github = .different(repo)
                case .empty, .same: self.pushFirst(repo, rebase: rel == .same)
                }
            }
        }
    }

    /// Тимчасовий remote стає `origin` (старий origin — прибрати), гілка відстежує його.
    nonisolated static func promote(_ cand: String, base: URL) {
        _ = try? Shell.run(["git", "remote", "remove", "origin"], cwd: base)
        _ = try? Shell.run(["git", "remote", "rename", cand, "origin"], cwd: base)
        let branch = (try? Shell.run(["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd: base))?.stdout.trimmed ?? "main"
        _ = try? Shell.run(["git", "fetch", "origin"], cwd: base)
        _ = try? Shell.run(["git", "branch", "--set-upstream-to=origin/\(branch)"], cwd: base)
    }

    /// Перший push у тимчасовий remote: та сама історія — спершу `pull --rebase`; удалося — він стає `origin`.
    private func pushFirst(_ repo: String, rebase: Bool, force: Bool = false) {
        let base = root
        let cand = Self.candidate
        github = .connecting(repo)
        Task.detached {
            let branch = (try? Shell.run(["git", "rev-parse", "--abbrev-ref", "HEAD"], cwd: base))?.stdout.trimmed ?? "main"
            if rebase { _ = try? Shell.run(["git", "pull", "--rebase", cand, branch], cwd: base) }
            let r = try? Shell.run(["git", "push"] + (force ? ["--force-with-lease"] : []) + [cand, "HEAD:\(branch)"], cwd: base)
            if r?.ok == true { Self.promote(cand, base: base) } else { _ = try? Shell.run(["git", "remote", "remove", cand], cwd: base) }
            await MainActor.run {
                if r?.ok == true { self.finish(repo) }
                else { self.github = .error("Не вдалося відправити на GitHub: " + ((r?.stderr.trimmed).map { String($0.suffix(200)) } ?? "git не відповів") + " Синк лишився як був.") }
            }
        }
    }

    /// Інша історія → «Замінити вмістом бази» (з підтвердженням) або «Злити з агентом…».
    func replaceRemote(_ repo: String) { pushFirst(repo, rebase: false, force: true) }

    func mergeWithAgent(_ repo: String) {
        AppModel.shared.runCustom("""
        [синк бази] Хочу підключити базу до репозиторію GitHub \(repo) (тимчасовий remote \(Self.candidate), уже забрано git fetch), \
        а в ньому вже є файли з іншою історією. Склади план «було → стане» у .lebase/sync-merge-plan.md: що є лише в базі, що лише в \
        репозиторії, що збігається, що конфліктує, і як злити, нічого не втративши. Нічого не зливай, не пушь і не міняй origin, доки я не скажу «так».
        """, from: .settings)
        githubOpen = false; github = .idle
        refresh()
        AppModel.shared.showToast("Агент готує план злиття — відповідь у вкладці «Агент»")
    }

    private func finish(_ repo: String) {
        AppModel.shared.baseSyncIssue = nil
        github = .done(repo)
        refresh()
        AppModel.shared.refreshGit()
    }
}

// SET-05 «Синхронізація» + SET-05a
/// SET-05a (2): «Переношу базу в iCloud Drive… · 840 з 1 240 файлів · Скасувати»; на тому самому диску — миттєво, без смужки.
struct BaseMoveProgress: View {
    @ObservedObject var st: BaseSyncModel
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(st.movingToICloud ? "Переношу базу в iCloud Drive…" : "Повертаю базу на цей Mac…").font(.z(size: 13, weight: .semibold))
            if let p = st.moveProgress {
                GeometryReader { g in
                    Capsule().fill(Z.raised).overlay(alignment: .leading) {
                        Capsule().fill(Z.accent).frame(width: g.size.width * min(1, Double(p.done) / Double(max(p.total, 1))))
                    }
                }
                .frame(height: 6)
                HStack {
                    Text("\(p.done) з \(p.total) \(Plural.uk(p.total, "файлу", "файлів", "файлів"))").font(.z(size: 12)).foregroundStyle(Z.muted)
                    Spacer()
                    LinkButton(title: "Скасувати") { st.cancelMoving() }.fixedSize()
                }
            } else {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("переношу…").font(.z(size: 12)).foregroundStyle(Z.muted) }
            }
        }
        .frame(maxWidth: 420, alignment: .leading)
    }
}

struct BaseSyncCard: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var st = BaseSyncModel()
    @StateObject private var every = SyncEveryState()

    var body: some View {
        let mode = st.mode
        SCard("Синхронізація") {
            if let issue = model.baseSyncIssue {
                // Збірка онбордингу не підключила синк — та сама причина, що й на екрані збірки; вибери «Куди» ще раз.
                HStack(alignment: .top, spacing: 10) {
                    Text("!").font(.z(size: 12, weight: .bold)).foregroundStyle(Z.yellow)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Синк не налаштувався під час налаштування").font(.z(size: 13, weight: .semibold))
                        Text(issue).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    LinkButton(title: "Сховати") { model.baseSyncIssue = nil }.fixedSize()
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Z.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.yellow.opacity(0.3)))
                .padding(.horizontal, 16).padding(.top, 10)
            }
            SRow("Куди") {
                VStack(alignment: .leading, spacing: 6) {
                    SSegmented(options: BaseSyncMode.allCases.map { ($0, $0.title) },
                               selection: Binding(get: { mode }, set: { v in if v != mode { pick(v, from: mode) } }))
                    if st.moving { BaseMoveProgress(st: st) }
                    if let e = st.moveError { Text(e).font(.z(size: 12)).foregroundStyle(Z.yellow).fixedSize(horizontal: false, vertical: true) }
                    if !BaseSync.iCloudAvailable(root: st.iCloud) && mode != .icloud {
                        HStack(spacing: 8) {
                            Text("iCloud Drive вимкнено на цьому Mac").font(.z(size: 12)).foregroundStyle(Z.muted)
                            LinkButton(title: "Відкрити Системні параметри") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preferences.AppleIDPrefPane")!)
                            }.fixedSize()
                        }
                    }
                    if mode == .github, let repo = st.repo {
                        HStack(spacing: 8) {
                            Text(repo).font(.z(size: 12, design: .monospaced))
                            Badge(text: "приватний", tint: Z.muted)
                            Spacer()
                            LinkButton(title: "Змінити репозиторій…") { st.startGitHub() }.fixedSize()
                        }
                    } else if mode == .mac, let r = st.remote {
                        Text("свій git: \(r)").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.faint).lineLimit(1).truncationMode(.middle)
                    }
                    if mode != .mac || st.remote != nil { SyncStatusLine() }
                    SHint("змінюється тут, без майстра; iCloud — переносить папку бази з підтвердженням, GitHub — вхід кодом у браузері")
                }
            }
            if mode == .github { SRow("Як часто") {
                VStack(alignment: .leading, spacing: 4) {
                    SSegmented(options: BaseSyncEvery.allCases.map { ($0, $0.title) }, selection: $every.value)
                    SHint(every.value == .each ? "після кожної зміни — зберігаю і відправляю через \(Int(model.commitDelay)) с тиші; не вдалося — «Повторити» тут і банер історії"
                          : every.value == .hour ? "зберігаю як завжди, на GitHub — раз на годину" : "зберігаю як завжди, на GitHub — лише по «Синхронізувати зараз»")
                }
            } }
            // ST-01d: стан iCloud — коли оновлено і скільки вільно.
            if mode == .icloud {
                SRow("Стан") {
                    let c = model.iCloudSync
                    Text([model.sync?.lastCommit.map { "оновлено " + DateFormats.HHmm.string(from: $0) },
                          c?.freeBytes.map { "у iCloud вільно " + ICloudSync.size($0) }].compactMap { $0 }.joined(separator: " · "))
                        .font(.z(size: 13))
                }
            }
            // ST-01d: де історія і скільки версій — тими самими словами, що в таблиці онбордингу.
            SRow("Історія змін", last: mode == .github) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 10) {
                        Text((mode == .github ? "спільна, на GitHub" : "на цьому Mac") + (st.versions.map { " · \($0) \(Plural.uk($0, "версія", "версії", "версій"))" } ?? ""))
                            .font(.z(size: 13))
                        Spacer()
                        Button("Відкрити історію") { HistoryController.show() }
                    }
                    SHint(mode == .icloud ? "в iCloud не переїжджає — інакше iCloud ламає її між Mac; на іншому Mac — своя"
                          : "кожну зміну — свою чи агента — можна відкотити")
                }
            }
            if mode != .github {
                SRow("Копії", last: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(st.timeMachine?.label() ?? "…").font(.z(size: 13))
                            .foregroundStyle(st.timeMachine == .off && mode == .mac ? Z.yellow : Z.text)
                        if st.timeMachine == .off, mode == .mac {
                            LinkButton(title: "Як увімкнути") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Time-Machine-Settings.extension")!)
                            }.fixedSize()
                        }
                    }
                }
            }
        }
        .onAppear { st.refresh() }
        .onChange(of: model.lebase.root) { _, _ in st.refresh() }   // базу перенесли — remote і статус наново
        .sheet(item: Binding(get: { st.confirm.map(ModeBox.init) }, set: { if $0 == nil { st.confirm = nil } })) { box in confirmSheet(box.mode, from: mode) }
        .sheet(isPresented: $st.githubOpen) { GitHubConnectSheet(st: st) }
    }

    private struct ModeBox: Identifiable { let mode: BaseSyncMode; var id: String { mode.rawValue } }

    private func pick(_ to: BaseSyncMode, from: BaseSyncMode) {
        st.moveError = nil
        if to == .github { st.startGitHub(); return }
        st.confirm = to
    }

    @ViewBuilder private func confirmSheet(_ to: BaseSyncMode, from: BaseSyncMode) -> some View {
        let path = st.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        switch (to, from) {
        case (.icloud, _):
            let blocker = st.moveBlocker(toICloud: true)
            ConfirmDialog(title: "Перенести базу в iCloud Drive?",
                          message: "\(path) → iCloud Drive/\(BaseSync.iCloudTarget(root: st.iCloud).lastPathComponent). Lebase закриє базу на мить, перенесе файли і відкриє знову. Історія змін лишається на цьому Mac."
                            + (from == .github ? " Синк з GitHub лишається." : ""),
                          note: blocker ?? "Приватна зона в iCloud не йде.",
                          confirm: "Перенести", danger: false, cancel: { st.confirm = nil }) { _ in
                st.confirm = nil
                if blocker == nil { st.move(toICloud: true) } else { st.moveError = blocker }
            }
        case (.mac, .icloud):
            ConfirmDialog(title: "Повернути базу з iCloud Drive у ~/Documents/\(BaseSync.localTarget().lastPathComponent)?",
                          message: "Папку бази буде перенесено з iCloud Drive на цей Mac; копія в iCloud прибирається разом з переносом. Історія змін переїде теж.",
                          confirm: "Повернути", danger: false, cancel: { st.confirm = nil }) { _ in
                st.confirm = nil
                st.move(toICloud: false)
            }
        case (.mac, _):
            ConfirmDialog(title: "Вимкнути синк з GitHub?",
                          message: "Репозиторій \(st.repo ?? st.remote ?? "") лишиться на GitHub — нічого не видаляю. Історія змін лишається на цьому Mac.",
                          confirm: "Вимкнути", danger: false, cancel: { st.confirm = nil }) { _ in
                st.confirm = nil
                st.disableGitHub()
            }
        default:
            EmptyView()
        }
    }
}

@MainActor
final class SyncEveryState: ObservableObject {
    @Published var value = BaseSyncEvery(rawValue: UserDefaults.standard.string(forKey: "syncEvery") ?? "") ?? .each {
        didSet { UserDefaults.standard.set(value.rawValue, forKey: "syncEvery"); Git.pushEvery = value }
    }
}

/// Статус у рядку «Куди» (SET-05a (7)): синхронізовано · синхронізую · немає мережі · на GitHub новіше · push не пройшов · конфлікт.
struct SyncStatusLine: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var details = Flag()

    var body: some View {
        let s = model.sync
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                if let p = model.pushProblem {
                    let conflict = model.pushConflict || p.lowercased().contains("conflict")   // 24.11: з результату Git.sync, не з тексту
                    dot(Z.red)
                    Text(conflict ? "конфлікт з тим, що на GitHub" : "не вдалося відправити").font(.z(size: 12))
                    Spacer()
                    if conflict {
                        Button("Розібрати з агентом") {
                            model.runCustom("[синк бази] git pull --rebase дав конфлікт з remote. Розбери конфлікт у базі: подивись, які файли розійшлись, злий без втрат, нічого не видаляючи; якщо не певен — спитай мене.", from: .settings)
                        }
                    } else {
                        Button("Повторити") { model.pullRebaseAndPush() }
                        LinkButton(title: "Деталі") { details.on.toggle() }.fixedSize()
                    }
                } else if !model.network.isOnline {
                    dot(Z.faint); Text("немає мережі — відправлю, щойно зʼявиться").font(.z(size: 12))
                } else if let s, s.behind > 0 {
                    dot(Z.yellow); Text("на GitHub є новіше — з іншого Mac").font(.z(size: 12))
                    Spacer()
                    Button("Підтягнути") { model.pullRebaseAndPush() }
                } else if let s, s.ahead > 0 {
                    dot(Z.accentText)
                    Text(Git.pushEvery == .each ? "синхронізую… \(s.ahead) \(Plural.uk(s.ahead, "зміна", "зміни", "змін"))"
                                                : "\(s.ahead) \(Plural.uk(s.ahead, "зміна чекає", "зміни чекають", "змін чекають")) відправки").font(.z(size: 12))
                    Spacer()
                    if Git.pushEvery != .each { Button("Синхронізувати зараз") { model.syncNow() } }
                } else if let s, s.hasUpstream {
                    dot(Z.green)
                    Text("синхронізовано" + (s.lastPush.map { " " + Self.ago($0) } ?? "")).font(.z(size: 12))
                }
            }
            if details.on, let p = model.pushProblem {
                Text(p).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).textSelection(.enabled).lineLimit(6)
            }
        }
    }

    private func dot(_ c: Color) -> some View { Circle().fill(c).frame(width: 7, height: 7) }

    static func ago(_ d: Date, now: Date = Date()) -> String {
        let m = Int(now.timeIntervalSince(d) / 60)
        if m < 1 { return "щойно" }
        if m < 60 { return "\(m) хв тому" }
        if Calendar.local.isDateInToday(d) { return "о " + DateFormats.HHmm.string(from: d) }
        return DateFormats.ddMM.string(from: d)
    }
}

// SET-05a (3–4, 6): вхід у GitHub кодом, «Куди класти» (новий приватний / наявний приватний), перший push, інша історія.
struct GitHubConnectSheet: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var st: BaseSyncModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(st.repo == nil ? "Приватний GitHub" : "Змінити репозиторій").font(.z(size: 16, weight: .bold))
            switch st.github {
            case .idle, .checking:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("перевіряю вхід у GitHub…").font(.z(size: 12)).foregroundStyle(Z.muted) }
            case .code(let code):
                Text("Вхід у GitHub").font(.z(size: 13, weight: .semibold))
                HStack(spacing: 10) {
                    Text(code).font(.z(size: 20, design: .monospaced)).tracking(3).textSelection(.enabled)
                    Spacer()
                    Button("Скопіювати і відкрити GitHub") { st.copyCodeAndOpen(code) }.buttonStyle(PillButtonStyle(primary: true))
                }
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("чекаю підтвердження в браузері… · github.com/login/device").font(.z(size: 12)).foregroundStyle(Z.muted) }
            case .choose where st.repo != nil && !st.changeCreate:
                // SET-05a (6) «Змінити репозиторій»: «Зараз» і «Новий ▾» — наявні приватні або «Створити новий…».
                if let cur = st.repo { HStack { Text("Зараз").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 60, alignment: .leading); Text(cur).font(.z(size: 12, design: .monospaced)) } }
                HStack {
                    Text("Новий").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 60, alignment: .leading)
                    Menu((st.pickExisting ?? "вибрати") + " ▾") {
                        ForEach(st.repos.filter { $0 != st.repo }, id: \.self) { r in Button(r) { st.pickExisting = r; st.useExisting = true } }
                        Divider()
                        Button("Створити новий приватний…") { st.useExisting = false; st.changeCreate = true }
                    }
                    .menuStyle(.button).fixedSize()
                }
                if let e = st.createError { Text(e).font(.z(size: 12)).foregroundStyle(Z.yellow).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Text("порожній або з тією ж історією — просто перемикаю").font(.z(size: 11)).foregroundStyle(Z.faint)
                    Spacer()
                    Button("Перемкнути") { st.connect() }.buttonStyle(PillButtonStyle(primary: true)).disabled(st.pickExisting == nil)
                }
            case .choose:
                Text("Куди класти").font(.z(size: 13, weight: .semibold))
                if let cur = st.repo { HStack { Text("Зараз").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 60, alignment: .leading); Text(cur).font(.z(size: 12, design: .monospaced)) } }
                Button { st.useExisting = false } label: {
                    HStack(spacing: 8) {
                        Text(st.useExisting ? "○" : "●").foregroundStyle(Z.accentText)
                        Text("Створити приватний").font(.z(size: 12))
                        Text("\(st.login)/").font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.muted)
                        TextField("", text: $st.createName).textFieldStyle(ZFieldStyle()).frame(width: 160).disabled(st.useExisting)
                    }
                }.buttonStyle(.plain)
                Button { st.useExisting = true } label: {
                    HStack(spacing: 8) {
                        Text(st.useExisting ? "●" : "○").foregroundStyle(Z.accentText)
                        Text("Вибрати наявний приватний").font(.z(size: 12))
                        Menu(st.pickExisting ?? "вибрати ▾") {
                            ForEach(st.repos, id: \.self) { r in Button(r) { st.pickExisting = r; st.useExisting = true } }
                        }
                        .menuStyle(.button).buttonStyle(PillButtonStyle()).fixedSize().disabled(st.repos.isEmpty)
                    }
                }.buttonStyle(.plain)
                if let e = st.createError { Text(e).font(.z(size: 12)).foregroundStyle(Z.yellow).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    Text("публічні репозиторії не пропоную").font(.z(size: 11)).foregroundStyle(Z.faint)
                    Spacer()
                    Button("Підключити") { st.connect() }.buttonStyle(PillButtonStyle(primary: true))
                        .disabled(st.useExisting ? st.pickExisting == nil : st.createName.trimmed.isEmpty)
                }
            case .connecting(let repo):
                Text("Відправляю базу в \(repo)").font(.z(size: 13, weight: .semibold))
                ProgressView().progressViewStyle(.linear)
                Text("можна закрити налаштування — далі за «Як часто»").font(.z(size: 12)).foregroundStyle(Z.muted)
            case .different(let repo):
                Text("У \(repo) вже є файли з іншою історією.").font(.z(size: 12)).foregroundStyle(Z.yellow)
                    .padding(10).background(Z.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
                HStack {
                    Spacer()
                    Button("Злити з агентом…") { st.mergeWithAgent(repo) }
                    Button("Замінити вмістом бази") { st.confirmReplace = true }.buttonStyle(PillButtonStyle(danger: true))
                }
            case .done(let repo):
                HStack(spacing: 8) {
                    Circle().fill(Z.green).frame(width: 7, height: 7)
                    Text("синхронізовано щойно").font(.z(size: 12))
                    Spacer()
                    LinkButton(title: "Відкрити на GitHub") { NSWorkspace.shared.open(URL(string: "https://github.com/\(repo)")!) }.fixedSize()
                }
            case .error(let e):
                Text(e).font(.z(size: 12)).foregroundStyle(Z.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(isDone ? "Готово" : "Скасувати") { st.cancelGitHub() }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(20).frame(width: 480)
        .sheet(isPresented: $st.confirmReplace) {
            ConfirmDialog(title: "Замінити вміст репозиторію вмістом бази?",
                          message: "Історію в репозиторії буде перезаписано історією бази. Те, що є лише в репозиторії, зникне з нього.",
                          confirm: "Замінити", cancel: { st.confirmReplace = false }) { _ in
                st.confirmReplace = false
                if case .different(let repo) = st.github { st.replaceRemote(repo) }
            }
        }
    }

    private var isDone: Bool { if case .done = st.github { return true }; return false }
}


// ONB-06c — різниця способів синку: 3 стовпчики × 5 рядків, вибраний підсвічено, клік по стовпчику = вибір.
// Ті самі слова, що в Налаштування → База і банері історії («на цьому Mac» / «своя на кожному Mac» / «спільна, на GitHub»).
struct SyncCompareTable: View {
    let selection: OnboardingDraft.Sync
    let iCloudOn: Bool
    /// ONB-06f: «РАДИМО» за ситуацією (`BaseSync.recommended`); nil — без мітки.
    var recommended: OnboardingDraft.Sync? = nil
    let pick: (OnboardingDraft.Sync) -> Void

    private static let rows: [(String, [String])] = [
        ("Де файли", ["на цьому Mac", "iCloud Drive/lebase", "на Mac + приватний репозиторій"]),
        ("Інші Mac", ["—", "так, синкає iCloud", "так, підтягує Lebase"]),
        ("Історія змін", ["на цьому Mac", "своя на кожному Mac", "спільна, на GitHub"]),
        ("Якщо Mac зламається", ["лише з Time Machine", "файли в iCloud", "усе на GitHub"]),
        ("Що треба", ["нічого", "увімкнений iCloud Drive", "акаунт GitHub, вхід кодом"]),
    ]
    private static let cols: [(OnboardingDraft.Sync, String)] = [(.mac, "Лише цей Mac"), (.icloud, "iCloud Drive"), (.github, "Приватний GitHub")]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("змінити можна будь-коли — Налаштування → База").font(.z(size: 11)).foregroundStyle(Z.faint)
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(" ").font(.z(size: 12, weight: .semibold)).padding(.vertical, 7)
                    ForEach(Self.rows, id: \.0) { r in
                        Text(r.0).font(.z(size: 12)).foregroundStyle(Z.muted).frame(height: 36, alignment: .leading)
                    }
                }
                .frame(width: 130, alignment: .leading)
                ForEach(Array(Self.cols.enumerated()), id: \.offset) { i, c in
                    let on = selection == c.0
                    let dim = c.0 == .icloud && !iCloudOn
                    Button { if !dim { pick(c.0) } } label: {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 6) {
                                Text(c.1).font(.z(size: 12, weight: .semibold))
                                if c.0 == recommended && !dim { Text("РАДИМО").font(.z(size: 9, weight: .bold)).foregroundStyle(Z.accentText) }
                            }
                            .padding(.vertical, 7)
                            ForEach(Self.rows, id: \.0) { r in
                                Text(r.1[i]).font(.z(size: 12)).foregroundStyle(on ? Z.text : Z.text2).lineLimit(2)
                                    .fixedSize(horizontal: false, vertical: true).frame(height: 36, alignment: .leading)
                            }
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(on ? Z.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(on ? Z.accent.opacity(0.6) : .clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                        .opacity(dim ? 0.4 : 1)
                    }
                    .buttonStyle(.plain)
                    .help(dim ? "iCloud Drive вимкнено на цьому Mac" : "Вибрати «\(c.1)»")
                }
            }
            if !iCloudOn {
                HStack(spacing: 8) {
                    Text("iCloud Drive вимкнено на цьому Mac — стовпчик неактивний.").font(.z(size: 12)).foregroundStyle(Z.muted)
                    LinkButton(title: "Відкрити Системні параметри") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preferences.AppleIDPrefPane")!)
                    }.fixedSize()
                }
            }
        }
    }
}
