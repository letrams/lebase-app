import SwiftUI
import AppKit
import ZvodCore

/// Вхід у профіль Claude з аппки (SET-06c): `claude auth login` з `CLAUDE_CONFIG_DIR` профілю — браузер відкриває CLI
/// (або ми — посиланням з його виводу), далі кожні 3 с `auth status`, до 3 хв. CLI впав без термінала — «Відкрити в Терміналі».
@MainActor
final class ProfileLogin: ObservableObject {
    enum State: Equatable { case idle, waiting, done(account: String?, plan: String?), failed(String) }
    @Published var state: State = .idle
    private var process: Process?
    private var poll: Timer?
    private(set) var dir: String = ""

    func start(dir: String, claude: URL?) {
        cancel()
        self.dir = dir
        guard let claude else { state = .failed("Claude Code не знайдено"); return }
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        state = .waiting
        let p = Process()
        p.executableURL = claude
        p.arguments = ["auth", "login"]
        var env = ProcessInfo.processInfo.environment
        env["CLAUDE_CONFIG_DIR"] = dir
        env.removeValue(forKey: "CLAUDECODE")
        p.environment = env
        let out = Pipe()
        p.standardOutput = out; p.standardError = out; p.standardInput = FileHandle.nullDevice
        var opened = false
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let s = String(decoding: h.availableData, as: UTF8.self)
            guard !s.isEmpty, let url = NewProfile.loginURL(in: s) else { return }
            DispatchQueue.main.async {
                guard self?.state == .waiting, !opened else { return }
                opened = true
                NSWorkspace.shared.open(url)
            }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async {
                guard let self, self.state == .waiting else { return }
                // CLI закінчився: або вхід є, або без термінала не вийшло — перевіримо і скажемо.
                self.check(claude: claude, final: proc.terminationStatus != 0)
            }
        }
        do { try p.run(); process = p } catch { state = .failed("не вдалося запустити claude: \(error.localizedDescription)"); return }
        let started = Date()
        poll = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.state == .waiting else { return }
                if Date().timeIntervalSince(started) > 180 { self.cancel(); self.state = .failed("Вхід не завершився за 3 хв"); return }
                self.check(claude: claude, final: false)
            }
        }
    }

    private func check(claude: URL, final: Bool) {
        let d = dir
        Task.detached(priority: .userInitiated) {
            let a = ProfileAuth.check(claude: claude, dir: d, spheres: [])
            await MainActor.run {
                guard self.state == .waiting, self.dir == d else { return }
                if a.loggedIn == true {
                    self.finish()
                    self.state = .done(account: a.account, plan: a.plan)
                    ProfileAuthCache.shared.set(a)
                    AppModel.shared.agent.unblockProfile(d)
                } else if final {
                    self.finish()
                    self.state = .failed("Вхід без термінала не вдався")
                }
            }
        }
    }

    private func finish() { poll?.invalidate(); poll = nil; if process?.isRunning == true { process?.terminate() }; process = nil }

    func cancel() { finish(); if state == .waiting { state = .idle } }

    /// Запасний шлях — той самий вхід у Терміналі.
    func openTerminal() {
        PauseBanner.openLoginCommand("CLAUDE_CONFIG_DIR=\(ShellQuote.sh(dir)) claude auth login")
    }
}

/// «Увійти…» для профілю: аркуш входу з кроками (той самий, що для нового профілю, без кроку назви).
struct ProfileLoginSheet: View {
    @EnvironmentObject var model: AppModel
    let dir: String
    /// Новий профіль — створюємо папку; наявний — лише входимо.
    var isNew = false
    let close: () -> Void
    @StateObject private var login = ProfileLogin()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isNew ? "Новий профіль Claude" : "Увійти в профіль").font(.z(size: 17, weight: .bold))
            (Text("Папка: ") + Text(dir.replacingOccurrences(of: NSHomeDirectory(), with: "~")).font(.z(size: 12, design: .monospaced))
             + Text(" — свої налаштування, пам’ять і акаунт"))
                .font(.z(size: 12)).foregroundStyle(Z.muted)
            ProfileLoginSteps(login: login, isNew: isNew)
            HStack(spacing: 10) {
                if case .failed = login.state { Button("Відкрити в Терміналі") { login.openTerminal() }.buttonStyle(PillButtonStyle()) }
                Spacer()
                Button("Скасувати") { login.cancel(); close() }.buttonStyle(PillButtonStyle())
                Button("Готово") { close() }.buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
                    .disabled({ if case .done = login.state { return false }; return true }())
            }
        }
        .padding(22).frame(width: 420)
        .onAppear { login.start(dir: dir, claude: model.agent.claudePath) }
        .onDisappear { login.cancel() }
    }
}

/// Кроки входу: папка ✓ · вхід у браузері — чекаю… · акаунт і підписка.
struct ProfileLoginSteps: View {
    @ObservedObject var login: ProfileLogin
    var isNew: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isNew { step(.ok, "Створити папку профілю") }
            switch login.state {
            case .idle: step(.wait, "Вхід у браузері")
            case .waiting: step(.spin, "Вхід у браузері — чекаю…")
            case .done: step(.ok, "Вхід у браузері")
            case .failed(let why): step(.fail, why)
            }
            if case .done(let a, let p) = login.state {
                let acc = [a, p].compactMap { $0 }.joined(separator: " · ")
                step(.ok, acc.isEmpty ? "Акаунт і підписка" : acc)
            } else { step(.wait, "Акаунт і підписка") }
            Text(hint).font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hint: String {
        switch login.state {
        case .failed: return "Можна увійти в Терміналі тією самою командою — Lebase побачить вхід сам."
        case .done: return "Готово — профіль можна вибрати для сфери."
        default: return "Відкрив сторінку входу Claude у браузері. Увійди потрібним акаунтом і повернись — Lebase побачить сам."
        }
    }

    private enum Mark { case ok, spin, wait, fail }
    private func step(_ m: Mark, _ t: String) -> some View {
        HStack(spacing: 8) {
            Group {
                switch m {
                case .ok: Image(systemName: "checkmark.circle.fill").foregroundStyle(Z.green)
                case .spin: ProgressView().controlSize(.mini)
                case .wait: Image(systemName: "circle").foregroundStyle(Z.faint)
                case .fail: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Z.red)
                }
            }
            .font(.z(size: 13)).frame(width: 16)
            Text(t).font(.z(size: 12)).foregroundStyle(m == .wait ? Z.muted : Z.text)
        }
    }
}

@MainActor
final class NewProfileUI: ObservableObject {
    @Published var name = ""
    @Published var started: String?
}

/// «+ Новий профіль…»: назва → папка `~/.claude-<назва>` → вхід. `assign` — після входу вибрати його для сфери.
struct NewProfileSheet: View {
    @EnvironmentObject var model: AppModel
    var assign: ((String) -> Void)? = nil
    let close: () -> Void
    @StateObject private var ui = NewProfileUI()

    var body: some View {
        if let dir = ui.started {
            ProfileLoginSheet(dir: dir, isNew: true) { assign?(dir); close() }
        } else {
            let name = NewProfile.name(ui.name)
            let taken = name.map { FileManager.default.fileExists(atPath: NewProfile.dir($0).path) } ?? false
            VStack(alignment: .leading, spacing: 12) {
                Text("Новий профіль Claude").font(.z(size: 17, weight: .bold))
                HStack(spacing: 10) {
                    Text("Назва").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 60, alignment: .leading)
                    TextField("", text: $ui.name, prompt: Text("work")).textFieldStyle(ZFieldStyle())
                }
                Text(name.map { taken ? "Папка ~/.claude-\($0) уже є — вибери іншу назву" : "Папка: ~/.claude-\($0) — свої налаштування, пам’ять і акаунт" }
                     ?? "Латиницею: літери, цифри, «-»")
                    .font(.z(size: 11)).foregroundStyle(taken ? Z.yellow : Z.faint)
                HStack(spacing: 10) {
                    Spacer()
                    Button("Скасувати") { close() }.buttonStyle(PillButtonStyle())
                    Button("Створити і увійти") { if let n = name { ui.started = NewProfile.dir(n).path } }
                        .buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction).disabled(name == nil || taken)
                }
            }
            .padding(22).frame(width: 420)
        }
    }
}
