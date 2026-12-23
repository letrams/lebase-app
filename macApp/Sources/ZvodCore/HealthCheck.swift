import Foundation

/// Профіль Claude Code (`CLAUDE_CONFIG_DIR`), яким іде агент хоча б однієї сфери, і чи він увійшов.
public struct ProfileAuth: Equatable, Sendable {
    /// nil — типовий профіль (без `CLAUDE_CONFIG_DIR`); ним же завжди йде Збір.
    public var dir: String?
    /// Назви сфер, що йдуть цим профілем.
    public var spheres: [String]
    /// nil — невідомо (CLI не відповів) — тоді не тривожимо.
    public var loggedIn: Bool?
    public var account: String?
    /// Папки профілю немає (шлях вписано вручну).
    public var dirMissing = false
    /// «Max» / «Pro» / «API-ключ» — з `subscriptionType` / `authMethod` (SET-06 «підписка Max»).
    public var plan: String?
    /// Коли перевіряли (SET-06a «перевірено о …»).
    public var checkedAt: Date?

    public init(dir: String? = nil, spheres: [String] = [], loggedIn: Bool? = true, account: String? = nil, dirMissing: Bool = false) {
        self.dir = dir; self.spheres = spheres; self.loggedIn = loggedIn; self.account = account; self.dirMissing = dirMissing
    }

    public var isDefault: Bool { dir == nil }
    /// «~/.claude-work» / «типовий профіль».
    public var label: String { dir.map { $0.replacingOccurrences(of: NSHomeDirectory(), with: "~") } ?? "типовий профіль" }

    /// «olena@example.com · Max» / «Max» / nil.
    public var accountLabel: String? {
        let parts = [account, plan].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// `claude auth status` (JSON, типово; CLI 2.1): {"loggedIn": true, "email": "…", …}. Не JSON — невідомо.
    public static func parseStatus(_ stdout: String) -> (loggedIn: Bool?, account: String?) {
        let s = parseFull(stdout)
        return (s.loggedIn, s.account)
    }

    /// Те саме плюс тип підписки: `subscriptionType` (max / pro / team / enterprise) або `authMethod` = api_key → «API-ключ».
    /// Вихід CLI 2.1: `{"loggedIn":true,"authMethod":"claude.ai","email":"…","subscriptionType":"max","planTier":"max_5x",…}`;
    /// не увійдено — `{"loggedIn":false,"authMethod":"none",…}` (код виходу 1).
    public static func parseFull(_ stdout: String) -> (loggedIn: Bool?, account: String?, plan: String?) {
        guard let o = try? JSONSerialization.jsonObject(with: Data(stdout.utf8)) as? [String: Any] else { return (nil, nil, nil) }
        let logged = o["loggedIn"] as? Bool
        let email = (o["email"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        var plan: String?
        if logged == true {
            if let sub = (o["subscriptionType"] as? String)?.trimmingCharacters(in: .whitespaces), !sub.isEmpty {
                plan = sub.prefix(1).uppercased() + sub.dropFirst().lowercased()
            } else if (o["authMethod"] as? String) == "api_key" {
                plan = "API-ключ"
            }
        }
        return (logged, email, plan)
    }

    /// Те саме, що побачить агент: той самий бінар і той самий `CLAUDE_CONFIG_DIR`, що в `AgentRunner`.
    public static func check(claude: URL, dir: String?, spheres: [String]) -> ProfileAuth {
        var p = ProfileAuth(dir: dir, spheres: spheres, loggedIn: nil)
        p.checkedAt = Date()
        if let dir, !FileManager.default.fileExists(atPath: dir) { p.loggedIn = false; p.dirMissing = true; return p }
        let r = try? Shell.run([claude.path, "auth", "status"], env: dir.map { ["CLAUDE_CONFIG_DIR": $0] } ?? [:])
        let s = parseFull(r?.stdout ?? "")
        p.loggedIn = s.loggedIn; p.account = s.account; p.plan = s.plan
        return p
    }
}

/// Перевірка профілю — не частіше раз на хвилину на кожен (`auth status` повільний).
public final class ProfileAuthCache: @unchecked Sendable {
    public static let shared = ProfileAuthCache()
    private let lock = NSLock()
    private var items: [String: (Date, ProfileAuth)] = [:]

    public init() {}

    public func get(_ dir: String?, now: Date = Date(), maxAge: TimeInterval = 60) -> ProfileAuth? {
        lock.lock(); defer { lock.unlock() }
        guard let (d, p) = items[dir ?? ""], now.timeIntervalSince(d) < maxAge else { return nil }
        return p
    }

    public func set(_ p: ProfileAuth, now: Date = Date()) {
        lock.lock(); items[p.dir ?? ""] = (now, p); lock.unlock()
    }

    /// Після «Вийти…» / «Увійти…» — перевірити наново.
    public func clear() { lock.lock(); items = [:]; lock.unlock() }
}

/// Що підставити в поля «Імʼя / Пошта» git: з GitHub (`gh api user`), інакше імʼя користувача Mac.
public struct GitIdentityPrefill: Equatable, Sendable {
    public var name: String
    public var email: String
    /// «акаунта GitHub» / «користувача Mac» / "".
    public var source: String

    public init(name: String = "", email: String = "", source: String = "") {
        self.name = name; self.email = email; self.source = source
    }

    /// `gh api user` → імʼя (або логін) і пошта; публічної пошти немає — основна з `user/emails`, інакше noreply GitHub.
    public static func parseGitHubUser(_ json: String, emails: String = "") -> GitIdentityPrefill? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              let login = o["login"] as? String, !login.isEmpty else { return nil }
        let name = (o["name"] as? String).flatMap { $0.trimmed.isEmpty ? nil : $0.trimmed } ?? login
        var email = (o["email"] as? String)?.trimmed ?? ""
        if email.isEmpty, let list = try? JSONSerialization.jsonObject(with: Data(emails.utf8)) as? [[String: Any]] {
            email = (list.first { $0["primary"] as? Bool == true }?["email"] as? String) ?? ""
        }
        if email.isEmpty, let id = o["id"] as? Int { email = "\(id)+\(login)@users.noreply.github.com" }
        return .init(name: name, email: email, source: "акаунта GitHub")
    }

    /// `gh` є і увійдено — з GitHub; інакше повне імʼя Mac без пошти.
    public static func suggest(current name: String, email: String) -> GitIdentityPrefill {
        if let u = try? Shell.run(["gh", "api", "user"]), u.ok {
            let emails = (try? Shell.run(["gh", "api", "user/emails"]))?.stdout ?? ""
            if var g = parseGitHubUser(u.stdout, emails: emails) {
                if !name.isEmpty { g.name = name }
                if !email.isEmpty { g.email = email }
                return g
            }
        }
        let mac = NSFullUserName()
        return .init(name: name.isEmpty ? mac : name, email: email, source: name.isEmpty && !mac.isEmpty ? "користувача Mac" : "")
    }
}

/// Перевірка при запуску: чи вистачає аппці всього, щоб працювати (база, git, агент, скіли, розклад, дозволи).
/// Факти збирає `HealthFacts.gather` (файли, git, python) плюс аппка (Claude Code і профілі, дозволи, розклад);
/// `HealthCheck.evaluate` — чиста функція фактів → пункти. Виправлення — кнопкою; єдиний виняток —
/// `.lebase/runs/` у `.gitignore`: аппка дописує сама і показує в «Виправлено автоматично» з «Відкотити».
public struct HealthFacts: Equatable, Sendable {
    public var basePath = ""
    /// `formatVersion` з `config.json` (nil — ще не записано, = 1).
    public var formatVersion: Int?
    public var baseExists = true
    public var baseValid = true
    public var baseWritable = true
    public var isGitRepo = true
    /// Той самий git, що комітить (`git var GIT_COMMITTER_IDENT` у cwd бази), знає автора.
    public var gitIdentity = true
    /// Що вже задано (`git config --get` у базі) — для підстановки в поля.
    public var gitName = ""
    public var gitEmail = ""
    public var identityPrefill: GitIdentityPrefill?
    public var runsIgnored = true
    /// Коли аппка сама дописала `.lebase/runs/` у `.gitignore` (nil — не дописувала або вже відкотили).
    public var runsAutoFixedAt: Date?
    /// Файли налаштувань Claude Code у базі (`AgentPrivacy.agentConfigFiles`), що є на диску.
    public var agentConfig: [String] = []
    /// Ті самі файли з датою зміни і хто змінив (ST-41a); порожньо — рядок без переліку.
    public var agentConfigFiles: [AgentConfigFile] = []
    /// Свій скіл Збору в базі (інакше — вбудований, SET-04d), на основі якої версії вбудованого і чи пише формат аппки.
    public var zvodkaSkill = false
    public var zvodkaBasedOn: Int?
    public var zvodkaWritesRuns = true
    /// Є jira-dump.py або дампи — тоді потрібен python3.
    public var needsPython = false
    public var pythonFound = true
    public var claudeFound = true
    /// `claude --version` і найновіша з реєстру npm (`ClaudeLatest`, кеш на добу); nil — невідомо, не тривожимо.
    public var claudeVersion: String?
    public var claudeLatest: String?
    public var claudeInstall: ClaudeInstall = .unknown
    /// Профілі, якими реально йде агент (типовий + `configDirs` активних сфер); порожньо — не перевіряли.
    public var profiles: [ProfileAuth] = []
    public var usesApiKey = false
    public var scheduleEnabled = false
    /// SET-04e (21.11): жодне джерело не в зборі; nil — список джерел ще не знаємо.
    public var zvodkaSourcesEmpty: Bool?
    /// false у dev-збірці (`.build/`) і пісочниці: там розклад свідомо відкриває іншу копію — не тривожимо.
    public var scheduleApplies = true
    /// Розклад установлено і він відкриває саме цю копію аппки.
    public var scheduleInstalled = true
    public var accessibility = true
    /// Збірка з `.build/` (ad-hoc підпис змінюється з кожною збіркою — macOS питає доступ знову; людям цього не кажемо).
    public var devBuild = false

    public init() {}

    /// Те, що видно з диска й git; решту аппка дописує сама.
    public static func gather(root: URL) -> HealthFacts {
        let fm = FileManager.default
        var f = HealthFacts()
        f.basePath = root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        var dir: ObjCBool = false
        f.baseExists = fm.fileExists(atPath: root.path, isDirectory: &dir) && dir.boolValue
        guard f.baseExists else { f.baseValid = false; f.isGitRepo = false; return f }
        f.baseValid = Lebase(root: root).looksValid
        f.formatVersion = LebaseConfig.load(lebase: root).formatVersion
        f.baseWritable = fm.isWritableFile(atPath: root.path)
        f.isGitRepo = (try? Shell.run(["git", "rev-parse", "--is-inside-work-tree"], cwd: root))?.stdout.trimmed == "true"
        if f.isGitRepo {
            // Те саме середовище й cwd, що в `Git.commit`: includeIf, XDG, GIT_* — усе як побачить коміт.
            f.gitIdentity = (try? Shell.run(["git", "var", "GIT_COMMITTER_IDENT"], cwd: root))?.ok ?? false
            f.gitName = (try? Shell.run(["git", "config", "--get", "user.name"], cwd: root))?.stdout.trimmed ?? ""
            f.gitEmail = (try? Shell.run(["git", "config", "--get", "user.email"], cwd: root))?.stdout.trimmed ?? ""
            // Логи запусків, черга агента і статистика — лише локально; усі мають бути в .gitignore.
            f.runsIgnored = [".lebase/runs/probe.jsonl", AgentQueueFile.relativePath, UsageStats.relativePath, FirstRun.relativePath, MacCalendar.zvodkaPath].allSatisfy {
                (try? Shell.run(["git", "check-ignore", "-q", $0], cwd: root))?.ok ?? true
            }
        }
        f.agentConfigFiles = AgentConfigFile.gather(root: root, git: f.isGitRepo)
        f.agentConfig = f.agentConfigFiles.map(\.path)
        let own = root.appendingPathComponent(ZvodkaSkill.basePath)
        if let t = try? String(contentsOf: own, encoding: .utf8) {
            f.zvodkaSkill = true
            f.zvodkaBasedOn = ZvodkaSkill.basedOn(t)
            f.zvodkaWritesRuns = t.contains(".lebase/zvodka/")
        }
        // Борда з 20.11 Python не потребує (знімок Jira робить аппка); python3 — лише коли свій скіл Збору має .py-скрипти.
        let skillDir = root.appendingPathComponent(".claude/skills/zvodka")
        f.needsPython = ((try? fm.contentsOfDirectory(atPath: skillDir.path)) ?? []).contains { $0.hasSuffix(".py") }
        if f.needsPython { f.pythonFound = (try? Shell.run(["/usr/bin/env", "python3", "--version"]))?.ok ?? false }
        return f
    }
}

public struct HealthItem: Identifiable, Equatable, Sendable {
    public enum Level: Int, Sendable, Comparable {
        case ok, warning, error
        public static func < (a: Level, b: Level) -> Bool { a.rawValue < b.rawValue }
    }
    public enum Fix: String, Sendable {
        case chooseBase, onboarding, gitInit, gitIdentity, ignoreRuns, revertIgnoreRuns, installClaude, updateClaude, login, reinstallSchedule, accessibility, adaptZvodka, updateApp, zvodkaSources
        /// SET-04d (6): «Відкрити «Збір»» — Налаштування → Збір.
        case openZvodka
    }
    public var id: String
    public var level: Level
    /// Назва перевірки, коли все гаразд («База на місці»).
    public var title: String
    /// Що не так і чим це загрожує; для `ok` — порожньо.
    public var detail: String
    public var fix: Fix?
    public var fixTitle: String?
    /// Один рядок для смуги на «Сьогодні» (ST-40); типово — назва.
    public var summary: String
    /// Аппка виправила сама (група «Виправлено автоматично»).
    public var autoFixed = false
    /// Для `.login` — у який профіль входити (nil — типовий).
    public var profileDir: String?
    /// Для `.gitIdentity` — що підставити в поля.
    public var prefill: GitIdentityPrefill?
    /// Технічний факт для «Надіслати розробнику».
    public var fact = ""
    /// Для попереджень про версію (Claude Code, аппка) — «Не нагадувати про цю версію» (ST-40a).
    public var version: String?
    /// ST-41a: файли налаштувань Claude Code у базі — перелік у рядку і «Показати у Finder».
    public var configFiles: [AgentConfigFile] = []
    /// Додаток до відбитка «Пізніше»: змінився — відкладення не діє (ST-41a: mtime файлів).
    public var snoozeKey = ""

    public init(id: String, level: Level, title: String, detail: String = "", fix: Fix? = nil, fixTitle: String? = nil, summary: String? = nil) {
        self.id = id; self.level = level; self.title = title; self.detail = detail; self.fix = fix; self.fixTitle = fixTitle
        self.summary = summary ?? title
    }
}

public enum HealthCheck {
    /// Усі перевірки в сталому порядку (важливіші раніше); ті, що не мають сенсу (git без бази), пропускаються.
    public static func evaluate(_ f: HealthFacts, now: Date = Date()) -> [HealthItem] {
        var out: [HealthItem] = []
        if !f.baseExists {
            out.append(.init(id: "base", level: .error, title: "Базу не знайдено",
                             detail: "Папки \(f.basePath) немає. Без бази аппці нема що показувати.", fix: .chooseBase, fixTitle: "Вибрати базу…",
                             summary: "Базу не знайдено — папки \(f.basePath) немає."))
            return out + agentItems(f) + systemItems(f)
        }
        if !f.baseValid {
            out.append(.init(id: "base", level: .error, title: "Це не схоже на базу Lebase",
                             detail: "У \(f.basePath) немає tasks.md і index.md. Вибери іншу папку або налаштуй її майстром.", fix: .onboarding, fixTitle: "Налаштувати…",
                             summary: "\(f.basePath) не схоже на базу Lebase — немає tasks.md і index.md."))
        } else {
            out.append(.init(id: "base", level: .ok, title: "база \(f.basePath)"))
        }
        if LebaseFormat.isNewer(f.formatVersion) {
            out.append(.init(id: "format", level: .error, title: "Формат бази новіший за аппку",
                             detail: "Базу відкривала новіша Lebase (формат \(f.formatVersion ?? LebaseFormat.current), ця версія знає до \(LebaseFormat.current)). Читати можна; правки, агент і Збір — після оновлення. Нічого не зламано і не загублено.",
                             fix: .updateApp, fixTitle: "Перевірити оновлення",
                             summary: LebaseFormat.readOnlyLine))
        }
        if !f.baseWritable {
            out.append(.init(id: "writable", level: .error, title: "Немає права писати в базу",
                             detail: "Галочки, нотатки й агент не зможуть зберегти зміни. Перевір права на папку \(f.basePath).", fix: .chooseBase, fixTitle: "Вибрати базу…",
                             summary: "Немає права писати в \(f.basePath) — правки не збережуться."))
        }
        if !f.isGitRepo {
            out.append(.init(id: "git", level: .error, title: "База не в git",
                             detail: "Без git правки не зберігаються в історію, немає «Відкотити». git init нічого в базі не змінить.", fix: .gitInit, fixTitle: "git init",
                             summary: "База не в git — правки не зберігаються в історію і не відкочуються."))
        } else {
            if f.gitIdentity {
                out.append(.init(id: "identity", level: .ok, title: "історія змін"))
            } else {
                var i = HealthItem(id: "identity", level: .error, title: "Історія змін не знає, хто ти",
                                   detail: "Твої правки й робота агента не збережуться в історії і не підуть на GitHub.", fix: .gitIdentity, fixTitle: "Задати імʼя",
                                   summary: "історія змін не знає, хто ти — зміни не зберігаються")
                i.prefill = f.identityPrefill ?? .init(name: f.gitName, email: f.gitEmail)
                i.fact = "git var GIT_COMMITTER_IDENT failed · user.name=\(f.gitName.isEmpty ? "—" : "задано") · user.email=\(f.gitEmail.isEmpty ? "—" : "задано")"
                out.append(i)
            }
            if f.runsIgnored, let at = f.runsAutoFixedAt {
                var i = HealthItem(id: "runs", level: .ok, title: ".lebase/runs/, queue.json і stats.json додано в .gitignore",
                                   detail: "Логи розмов, черга агента і статистика не потраплять у git і на GitHub. Лише дописав рядок у .gitignore. \(when(at, now: now)).",
                                   fix: .revertIgnoreRuns, fixTitle: "Відкотити")
                i.autoFixed = true
                out.append(i)
            } else if f.runsIgnored {
                out.append(.init(id: "runs", level: .ok, title: "логи агента поза git"))
            } else {
                out.append(.init(id: "runs", level: .warning, title: ".lebase/runs/, queue.json і stats.json не в .gitignore",
                                 detail: "Сирі логи запусків (текст розмов), черга агента і статистика потраплятимуть в історію змін і на GitHub.", fix: .ignoreRuns, fixTitle: "Додати в .gitignore"))
            }
        }
        if !f.agentConfig.isEmpty {
            // ST-41a: перелік файлів (дата, хто змінив) — окремими рядками, `configFiles`; «Пізніше» — до зміни файлів.
            let files = f.agentConfigFiles.isEmpty ? f.agentConfig.map { AgentConfigFile(path: $0) } : f.agentConfigFiles
            var i = HealthItem(id: "agent-config", level: .warning, title: "У базі є налаштування Claude Code",
                               detail: "Їх підхоплює кожен запуск агента: вони можуть дати йому більше дозволів, додати хуки чи сервери і вимкнути захист Lebase. Якщо їх створював не ти — переглянь і видали.",
                               summary: "У базі є налаштування Claude Code (\(f.agentConfig.joined(separator: ", "))) — їх підхоплює кожен запуск агента.")
            i.configFiles = files
            i.snoozeKey = files.map(\.stamp).joined(separator: ",")
            i.fact = files.map { $0.label + ($0.note.isEmpty ? "" : " (\($0.note))") }.joined(separator: ", ")
            out.append(i)
        }
        // SET-04d (6): вбудований скіл є завжди — блокера «немає скіла» більше немає; свій — до відома і, якщо не пише формат, попередження.
        if f.zvodkaSkill {
            if !f.zvodkaWritesRuns {
                out.append(.init(id: "zvodka-format", level: .warning, title: "Твій скіл збору не пише новий формат",
                                 detail: "Немає .lebase/zvodka/*.json — «Сьогодні» і статистика збору лишаться порожніми.", fix: .adaptZvodka,
                                 fixTitle: "Адаптувати з агентом"))
            }
            out.append(.init(id: "zvodka", level: .ok, title: "Збір іде за твоїм скілом",
                             detail: ".claude/skills/zvodka" + (f.zvodkaBasedOn.map { " · на основі v\($0)" } ?? ""),
                             fix: .openZvodka, fixTitle: "Відкрити «Збір»"))
        } else {
            out.append(.init(id: "zvodka", level: .ok, title: "скіл Збору — вбудований v\(ZvodkaSkill.version)"))
        }
        if f.needsPython {
            out.append(f.pythonFound
                       ? .init(id: "python", level: .ok, title: "python3")
                       : .init(id: "python", level: .warning, title: "Немає python3",
                               detail: "Твій скіл Збору запускає Python-скрипти — без python3 вони не спрацюють. Постав Command Line Tools: xcode-select --install."))
        }
        return out + agentItems(f) + systemItems(f)
    }

    private static func agentItems(_ f: HealthFacts) -> [HealthItem] {
        if !f.claudeFound {
            return [.init(id: "claude", level: .error, title: "Claude Code не знайдено",
                          detail: "Шукали в PATH, /opt/homebrew/bin, ~/.local/bin. Агент і розклад вимкнені, решта аппки працює.", fix: .installClaude, fixTitle: "Встановити…",
                          summary: "Claude Code не знайдено — агент і Збір не запустяться.")]
        }
        var out: [HealthItem] = [.init(id: "claude", level: .ok, title: "Claude Code")]
        // ST-40a: «Варто: Claude Code 1.0.8 — є 1.1.2» з «Оновити»; «Пізніше» → «Не нагадувати про цю версію».
        if let cur = f.claudeVersion, let new = f.claudeLatest, SemVer.isNewer(new, than: cur) {
            var i = HealthItem(id: "claude-version", level: .warning, title: "Claude Code \(cur) — є \(new)",
                               detail: "Нова версія Claude Code. Оновлю через \(f.claudeInstall.label), коли агент не працює.",
                               fix: .updateClaude, fixTitle: "Оновити")
            i.version = new
            i.fact = "claude --version: \(cur) · npm latest: \(new) · встановлено: \(f.claudeInstall)"
            out.append(i)
        }
        if f.usesApiKey { return out }
        let others = f.profiles.count > 1
        let healthyDefault = f.profiles.first { $0.isDefault && $0.loggedIn != false }
        for p in f.profiles {
            let id = p.isDefault ? "profile" : "profile:\(p.label)"
            guard p.loggedIn == false else {
                out.append(.init(id: id, level: .ok, title: p.isDefault ? "типовий профіль" : "профіль \(p.label)"))
                continue
            }
            let names = p.spheres.map { "«\($0)»" } + (p.isDefault ? ["Збору"] : [])
            let who = list(names)
            var i: HealthItem
            if p.isDefault, !others {
                i = HealthItem(id: id, level: .error, title: "Claude Code не увійшов",
                               detail: "Агент і Збір не запустяться, поки не увійдеш у Claude Code або не додаси API-ключ.",
                               fix: .login, fixTitle: "Увійти",
                               summary: "Агент і Збір не запустяться — Claude Code не увійшов.")
            } else if p.isDefault {
                i = HealthItem(id: id, level: .error, title: "Типовий профіль Claude не увійшов",
                               detail: "Агент не запуститься для \(who). Сфери з окремим профілем працюють.",
                               fix: .login, fixTitle: "Увійти",
                               summary: "Агент не запуститься для \(who) — типовий профіль не увійшов. Інші сфери працюють.")
            } else {
                let rest = healthyDefault.map { d in " Типовий профіль" + (d.account.map { " (\($0))" } ?? "") + " працює — решта сфер ок." } ?? ""
                let exists = !p.dirMissing
                i = HealthItem(id: id, level: .error, title: exists ? "Профіль \(p.label) не увійшов" : "Профілю \(p.label) немає",
                               detail: (p.spheres.count == 1 ? "Задачі сфери \(who) не запустяться." : "Задачі сфер \(who) не запустяться.") + rest,
                               fix: .login, fixTitle: "Увійти",
                               summary: "Агент не запуститься для \(who) — профіль \(p.label) \(exists ? "не увійшов" : "не знайдено")."
                                   + (healthyDefault != nil ? " Інші сфери працюють." : ""))
            }
            i.profileDir = p.dir
            i.fact = "claude auth status: loggedIn=false · CLAUDE_CONFIG_DIR=\(p.dir ?? "—")"
            out.append(i)
        }
        return out
    }

    private static func systemItems(_ f: HealthFacts) -> [HealthItem] {
        var out: [HealthItem] = []
        if f.scheduleEnabled, f.scheduleApplies {
            out.append(f.scheduleInstalled
                       ? .init(id: "schedule", level: .ok, title: "розклад Збору")
                       : .init(id: "schedule", level: .warning, title: "Розклад збору відкриває іншу копію аппки",
                               detail: "Розклад увімкнено, але launchd його не має або він відкриває не цю збірку — збір за розкладом не запуститься звідси.", fix: .reinstallSchedule, fixTitle: "Перевстановити"))
        }
        // SET-04e: розклад крутиться вхолосту — лише коли розклад увімкнено; не блокер.
        if f.scheduleEnabled, f.zvodkaSourcesEmpty == true {
            out.append(.init(id: "zvodka-sources", level: .warning, title: "Збору нема що читати",
                             detail: "Розклад увімкнено, а джерел у зборі немає.", fix: .zvodkaSources, fixTitle: "Додати джерело"))
        }
        out.append(f.accessibility
                   ? .init(id: "accessibility", level: .ok, title: "Універсальний доступ")
                   : .init(id: "accessibility", level: .warning, title: "Правий ⌘ не працює",
                           detail: f.devBuild ? "Потрібен «Універсальний доступ». Після кожної перезбірки macOS може питати знову."
                                              : "Потрібен дозвіл «Універсальний доступ» для Lebase.",
                           fix: .accessibility, fixTitle: "Дати доступ…"))
        return out
    }

    private static func list(_ parts: [String]) -> String {
        guard parts.count > 1 else { return parts.first ?? "" }
        return parts.dropLast().joined(separator: ", ") + " і " + parts.last!
    }

    private static func when(_ d: Date, now: Date) -> String {
        Calendar.local.isDate(d, inSameDayAs: now) ? "Сьогодні \(DateFormats.HHmm.string(from: d))" : DateFormats.ddMMHHmm.string(from: d)
    }

    /// Блокери — для смуги на «Сьогодні» (ST-40), у порядку важливості.
    public static func blockers(_ items: [HealthItem]) -> [HealthItem] { items.filter { $0.level == .error } }

    /// Попередження, які видно в чипі шапки: «Пізніше» (ST-40a) ховає кожне окремо — до дня, на тиждень або до нової версії.
    public static func visibleWarnings(_ items: [HealthItem], snooze: HealthSnooze?, today: String) -> [HealthItem] {
        items.filter { $0.level == .warning && !(snooze?.hides($0, today: today) ?? false) }
    }

    /// «ще 1 проблема» / «ще 2 проблеми» / «ще 5 проблем».
    public static func moreLabel(_ n: Int) -> String {
        let m10 = n % 10, m100 = n % 100
        let w = m10 == 1 && m100 != 11 ? "проблема" : (2...4).contains(m10) && !(12...14).contains(m100) ? "проблеми" : "проблем"
        return "ще \(n) \(w)"
    }

    static let runsComment = "# Логи запусків і черга агента Lebase — лише локально"
    static let ignoredLines = [".lebase/runs/", AgentQueueFile.relativePath, UsageStats.relativePath, FirstRun.relativePath, MacCalendar.zvodkaPath]

    /// Рядки .gitignore для логів і черги агента; бракуючі дописуються в кінець, нічого іншого не чіпаємо.
    public static func ignoringRuns(_ gitignore: String) -> String {
        let have = Set(gitignore.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
        let missing = ignoredLines.filter { !have.contains($0) }
        if missing.isEmpty { return gitignore }
        let base = gitignore.isEmpty || gitignore.hasSuffix("\n") ? gitignore : gitignore + "\n"
        return base + "\n" + runsComment + "\n" + missing.joined(separator: "\n") + "\n"
    }

    /// «Відкотити» автоматичне виправлення: прибрати те, що дописав `ignoringRuns`, решту файлу не чіпати.
    public static func unignoringRuns(_ gitignore: String) -> String {
        // Будь-яка підмножина рядків у їхньому порядку (дописувались лише бракуючі) — від найдовшої.
        let tails = (1..<(1 << ignoredLines.count)).map { m in ignoredLines.enumerated().filter { m & (1 << $0.offset) != 0 }.map(\.element) }
            .sorted { $0.count > $1.count }
        for tail in tails {
            let block = "\n" + runsComment + "\n" + tail.joined(separator: "\n") + "\n"
            if let r = gitignore.range(of: block, options: .backwards) {
                var s = gitignore; s.removeSubrange(r)
                return s
            }
        }
        var lines = gitignore.components(separatedBy: "\n")
        lines.removeAll { $0 == runsComment || ignoredLines.contains($0.trimmingCharacters(in: .whitespaces)) }
        return lines.joined(separator: "\n")
    }
}

/// «Пізніше» для попереджень (ST-40a): кожне попередження відкладається окремо — «Нагадати завтра», «через тиждень»
/// або «Не нагадувати про цю версію» (лише попередження з `version`; нова версія показує знову).
/// Нова проблема того самого виду (інший текст) відкладення скасовує; блокери не відкладаються.
public struct HealthSnooze: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case tomorrow, week, version }

    public struct Entry: Codable, Equatable, Sendable {
        public var id: String
        /// Назва + деталі попередження, коли відкладали: інший текст — уже нова проблема.
        public var fingerprint: String
        /// `yyyy-MM-dd` (пояс Mac): з цього дня знову видно; nil — до нової версії.
        public var until: String?
        public var version: String?
    }

    public var entries: [Entry]
    public init(entries: [Entry] = []) { self.entries = entries }

    static func fingerprint(_ i: HealthItem) -> String { i.title + "\n" + i.detail + (i.snoozeKey.isEmpty ? "" : "\n" + i.snoozeKey) }

    /// Варіанти меню «Пізніше» для пункту: блокер — жодного; «про цю версію» — лише з `version`.
    public static func options(for item: HealthItem) -> [Kind] {
        guard item.level == .warning else { return [] }
        return item.version == nil ? [.tomorrow, .week] : [.tomorrow, .week, .version]
    }

    public static func title(_ k: Kind) -> String {
        switch k {
        case .tomorrow: return "Нагадати завтра"
        case .week: return "Нагадати через тиждень"
        case .version: return "Не нагадувати про цю версію"
        }
    }

    /// Відкласти пункт; повторне відкладення того самого id замінює попереднє.
    public func snoozing(_ item: HealthItem, _ kind: Kind, now: Date = Date()) -> HealthSnooze {
        guard Self.options(for: item).contains(kind) else { return self }
        var e = Entry(id: item.id, fingerprint: Self.fingerprint(item))
        switch kind {
        case .tomorrow: e.until = Self.day(now, plus: 1)
        case .week: e.until = Self.day(now, plus: 7)
        case .version: e.version = item.version
        }
        var out = self
        out.entries.removeAll { $0.id == item.id }
        out.entries.append(e)
        return out
    }

    /// «Нагадувати знову».
    public func unsnoozing(_ id: String) -> HealthSnooze {
        var out = self
        out.entries.removeAll { $0.id == id }
        return out
    }

    public func entry(for item: HealthItem) -> Entry? { entries.first { $0.id == item.id } }

    public func hides(_ item: HealthItem, today: String) -> Bool {
        guard item.level == .warning, let e = entry(for: item), e.fingerprint == Self.fingerprint(item) else { return false }
        if let v = e.version { return v == item.version }
        if let u = e.until { return today < u }
        return false
    }

    /// Після перевірки: забути відкладення, що вже не діють (минув строк, проблема зникла або змінилась), —
    /// щоб повернення тієї самої проблеми теж було «новою».
    public func pruned(for items: [HealthItem], today: String) -> HealthSnooze {
        var out = self
        out.entries.removeAll { e in
            guard let i = items.first(where: { $0.id == e.id }) else { return true }
            return !hides(i, today: today)
        }
        return out
    }

    /// «до 10.11» / «до нової версії» — підпис відкладеного рядка замість «Пізніше».
    public func label(for item: HealthItem) -> String? {
        guard let e = entry(for: item) else { return nil }
        if e.version != nil { return "до нової версії" }
        guard let u = e.until, let d = DateFormats.isoDay.date(from: u) else { return nil }
        return "до " + DateFormats.ddMM.string(from: d)
    }

    static func day(_ now: Date, plus days: Int) -> String {
        DateFormats.isoDay.string(from: Calendar.local.date(byAdding: .day, value: days, to: now) ?? now)
    }
}
