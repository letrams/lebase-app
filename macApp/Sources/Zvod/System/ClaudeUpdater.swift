import AppKit
import ZvodCore

/// Нова версія Claude Code (health-check.md, ST-40a): найновіша — з реєстру npm (`ClaudeLatest`), раз на добу,
/// кеш у UserDefaults (`claudeLatest`), офлайн чи помилка — мовчки; таймаут 5 с, у фоні, запуск не чекає.
/// Оновлення — командою за способом встановлення (`ClaudeInstall`), лише коли агент не працює; вивід — у лог.
@MainActor
enum ClaudeUpdater {
    private static let key = "claudeLatest"
    private static var inFlight = false
    /// Невдала спроба (офлайн) — не частіше раз на годину, щоб кожна перевірка не стукала в мережу.
    private static var lastAttempt: Date?

    static var cached: ClaudeLatest? {
        UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(ClaudeLatest.self, from: $0) }
    }

    nonisolated static var logURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Lebase/claude-update.log")
    }

    /// Якщо минула доба — спитати реєстр; `changed` — коли версія змінилась (тоді варто перерахувати перевірку).
    static func refreshIfDue(force: Bool = false, changed: @escaping @MainActor () -> Void) {
        guard !inFlight, force || ClaudeLatest.isDue(cached) else { return }
        if !force, let a = lastAttempt, Date().timeIntervalSince(a) < 3600 { return }
        inFlight = true
        lastAttempt = Date()
        let before = cached?.version
        Task.detached {
            var req = URLRequest(url: ClaudeLatest.registryURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 5)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 5
            cfg.timeoutIntervalForResource = 8
            let v: String?
            if let (data, resp) = try? await URLSession(configuration: cfg).data(for: req),
               (resp as? HTTPURLResponse)?.statusCode == 200 { v = ClaudeLatest.parseRegistry(data) } else { v = nil }
            await MainActor.run {
                inFlight = false
                guard let v else { return }
                let rec = ClaudeLatest(version: v, checkedAt: Date())
                UserDefaults.standard.set(try? JSONEncoder().encode(rec), forKey: key)
                if v != before { changed() }
            }
        }
    }

    /// `claude --version` + як встановлено (за `claudePath` і симлінками). Синхронно — лише з фону.
    nonisolated static func localFacts(claude: URL) -> (version: String?, install: ClaudeInstall) {
        let v = (try? Shell.run([claude.path, "--version"])).flatMap { $0.ok ? ClaudeEngine.parseVersion($0.stdout) : nil }
        let resolved = claude.resolvingSymlinksInPath().path
        return (v, ClaudeInstall.detect(path: claude.path, resolved: resolved))
    }

    nonisolated static func appendLog(_ text: String) {
        let u = logURL
        try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line = Data(text.utf8)
        if let h = try? FileHandle(forWritingTo: u) {
            h.seekToEndOfFile(); h.write(line); try? h.close()
        } else {
            try? line.write(to: u)
        }
    }
}

extension AppModel {
    /// «Оновити» в рядку «Claude Code X — є Y» (ST-41) — після підтвердження в `HealthRow`.
    func updateClaude() {
        guard let claude = agent.claudePath ?? ClaudeCLI.locate() else { return }
        guard !agent.isRunning else {
            showToast("Агент працює — онови Claude Code, коли він закінчить")
            return
        }
        guard !claudeUpdating else { return }
        claudeUpdating = true
        agent.holdForUpdate = true   // черга чекає, поки оновлюється (запуск за розкладом посеред brew upgrade впав би)
        let target = ClaudeUpdater.cached?.version
        let logURL = ClaudeUpdater.logURL
        Task.detached {
            let before = ClaudeUpdater.localFacts(claude: claude)
            let args = before.install.updateCommand(claude: claude.path)
            // npm і claude з тієї ж теки, що знайдений claude (nvm, ~/.local/bin).
            let env = ["PATH": claude.deletingLastPathComponent().path + ":" + Shell.path + ":" + (ProcessInfo.processInfo.environment["PATH"] ?? ""),
                       "HOMEBREW_NO_ENV_HINTS": "1"]
            let stamp = ISO8601DateFormatter().string(from: Date())
            ClaudeUpdater.appendLog("\n=== \(stamp) · \(args.joined(separator: " ")) · було \(before.version ?? "?")\n")
            let r = try? Shell.run(args, env: env)
            ClaudeUpdater.appendLog((r?.stdout ?? "") + (r?.stderr ?? "") + "\n→ код \(r.map { String($0.status) } ?? "не запустилось")\n")
            let after = ClaudeUpdater.localFacts(claude: claude).version
            NSLog("Lebase: оновлення Claude Code — \(args.joined(separator: " ")) → \(r?.status ?? -1), \(before.version ?? "?") → \(after ?? "?")")
            await MainActor.run {
                self.claudeUpdating = false
                self.agent.holdForUpdate = false
                let showLog = ToastAction(title: "Показати лог", shortcut: nil) { NSWorkspace.shared.open(logURL) }
                if r?.ok == true, SemVer.isNewer(after, than: before.version) {
                    self.showToast("Claude Code оновлено до \(after ?? "")")
                } else if r?.ok == true, !SemVer.isNewer(target, than: after) {
                    self.showToast("Claude Code уже найновіший — \(after ?? "")")
                } else if r?.ok == true {
                    self.showToast("\(before.install.label) ще не має \(target ?? "нової версії") — спробую пізніше", action: showLog)
                } else {
                    self.showToast("Не вдалося оновити Claude Code", action: showLog)
                }
                ClaudeAccountState.shared.refresh(claude: claude, dirs: [], force: true)
                self.runHealthCheck()
            }
        }
    }
}
