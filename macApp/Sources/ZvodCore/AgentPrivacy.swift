import Foundation

/// Жорстка заборона приватної зони (`PrivatePaths.agentDeny`: шляхи з налаштувань + типовий `me/med`) для кожного запуску `claude` (і `--resume`):
/// правила `permissions.deny` Claude Code, які діють і з `--dangerously-skip-permissions`.
/// За документацією Claude Code (permissions, permission-modes): deny діє в кожному режимі, зокрема bypassPermissions;
/// Read(...) закриває Read, Edit, Write і файлові команди Bash, які CLI розпізнає (`cat`, `head`, `tail`, `sed`, `tee`,
/// перенаправлення), а Grep і Glob — «best-effort»; Edit(...) — усі інструменти правки, зокрема NotebookEdit.
/// Bash цим надійно НЕ закривається: `python3 -c`, `grep -r .`, будь-який підпроцес читає повз правила;
/// `Bash(*<шлях>*)` ловить лише команди з буквальним шляхом. Тому з 21.11 — ще й sandbox Claude Code
/// (Seatbelt): `sandbox.filesystem.denyRead` на приватні зони для будь-якого підпроцесу Bash, `allowUnsandboxedCommands: false`
/// (інакше з `--dangerously-skip-permissions` заблокована команда повторюється поза sandbox без питань), `git fetch/pull/push`
/// — поза sandbox (по SSH на macOS у ньому падають; комітить і пушить усе одно аппка). Мережа: з bypassPermissions хости
/// поза списком дозволені — python, curl, API працюють. Див. docs/specs/base.md «Агент і приватне».
public enum AgentPrivacy {
    /// Правила deny. `root` — корінь бази (cwd запуску): крім відносних `./шлях`, ставимо абсолютні `//шлях`,
    /// щоб заборона не залежала від того, як агент запише шлях.
    public static func denyRules(privatePaths: [String] = PrivatePaths.agentDeny, root: String? = nil) -> [String] {
        var out: [String] = []
        for raw in privatePaths {
            let rel = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
            // `..` — лише як окремий сегмент (вихід за межі): «me/med..old» — звичайна назва зони, і їй теж потрібні правила.
            guard !rel.isEmpty, !rel.split(separator: "/").contains("..") else { continue }
            var patterns = ["./\(rel)", "./\(rel)/**"]
            if let root, !root.isEmpty {
                let abs = (root.hasSuffix("/") ? String(root.dropLast()) : root) + "/" + rel
                patterns += ["/\(abs)", "/\(abs)/**"]   // «//…» — абсолютний шлях від кореня ФС
            }
            for tool in ["Read", "Edit"] {   // Grep(…)/Write(…) зі шляхом не збігаються — шлях-правила лише Read/Edit
                out += patterns.map { "\(tool)(\($0))" }
            }
            out.append("Bash(*\(rel)*)")
        }
        return out
    }

    /// Файли налаштувань Claude Code у базі (cwd запуску), які підхоплює кожен наступний `claude -p`: дозволи, хуки, env,
    /// MCP-сервери, `disableAllHooks`. Агент їх не пише: інакше один хід, підштовхнутий чужим текстом, лишив би
    /// собі більше прав на всі наступні й міг би вимкнути хуки аппки. `.claude/skills/` не закриваємо — скіл Збору пише там свій стан.
    public static let agentConfigFiles = [".claude/settings.json", ".claude/settings.local.json", ".claude/hooks", ".mcp.json"]

    /// Службове аппки, яке агент не пише: `config.json` (`about` іде в системний промпт кожного запуску, `sources` —
    /// звідки читає Збір) і `queue.json` (черга стартує сама після запуску аппки) пише лише аппка; агент і скіл їх тільки читають.
    public static let appOwnedFiles = [".lebase/config.json", ".lebase/queue.json"]

    public static func configDenyRules(root: String? = nil) -> [String] {
        var out: [String] = []
        for rel in agentConfigFiles + appOwnedFiles {
            var patterns = ["./\(rel)", "./\(rel)/**"]
            if let root, !root.isEmpty {
                let abs = (root.hasSuffix("/") ? String(root.dropLast()) : root) + "/" + rel
                patterns += ["/\(abs)", "/\(abs)/**"]
            }
            out += patterns.map { "Edit(\($0))" }
            out.append("Bash(*\(rel)*)")
        }
        return out
    }

    /// JSON для `--settings`: `{"permissions":{"deny":[…]}}`. `extra` — інші deny-правила того ж запуску
    /// (інструменти запису в «лише читати», `AgentAccess.denyRules`) — в тому ж JSON, щоб `--settings` був один.
    /// `pluginsOff` — плагіни, вимкнені на цей хід (`AgentTrim.pluginsOff`): `enabledPlugins: {"<ключ>": false}`.
    /// `extraRoots` — інші папки запуску (`--add-dir`, копія бази для зміни модуля): ті самі заборони і для них.
    public static func settingsJSON(privatePaths: [String] = PrivatePaths.agentDeny, root: String? = nil, extra: [String] = [],
                                    pluginsOff: [String] = [], hooks: [String: Any]? = nil, extraRoots: [String] = []) -> String {
        var deny = extra + denyRules(privatePaths: privatePaths, root: root) + configDenyRules(root: root)
        for r in extraRoots {
            deny += denyRules(privatePaths: privatePaths, root: r).filter { $0.contains("(//") } + configDenyRules(root: r).filter { $0.contains("(//") }
        }
        var obj: [String: Any] = ["permissions": ["deny": deny]]
        if let s = sandbox(privatePaths: privatePaths, roots: ([root].compactMap { $0 } + extraRoots).filter { !$0.isEmpty }) { obj["sandbox"] = s }
        if let hooks { obj["hooks"] = hooks }
        if !pluginsOff.isEmpty { obj["enabledPlugins"] = Dictionary(uniqueKeysWithValues: pluginsOff.uniqued().map { ($0, false) }) }
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: d, encoding: .utf8) else { return "{}" }
        return s
    }

    /// Sandbox Bash (21.11): заборона читати приватні зони і писати службове аппки — для будь-якої команди Bash; nil — без кореня.
    public static func sandbox(privatePaths: [String] = PrivatePaths.agentDeny, roots: [String]) -> [String: Any]? {
        guard !roots.isEmpty else { return nil }
        func abs(_ root: String, _ rel: String) -> String { (root.hasSuffix("/") ? String(root.dropLast()) : root) + "/" + rel }
        let zones = privatePaths.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "/ ")) }
            .filter { !$0.isEmpty && !$0.split(separator: "/").contains("..") }
        var denyRead: [String] = [], denyWrite: [String] = []
        for r in roots {
            denyRead += zones.map { abs(r, $0) }
            denyWrite += zones.map { abs(r, $0) } + appOwnedFiles.map { abs(r, $0) }
        }
        return ["enabled": true,
                "autoAllowBashIfSandboxed": true,
                "allowUnsandboxedCommands": false,
                "excludedCommands": ["git fetch *", "git pull *", "git push *"],
                "filesystem": ["denyRead": denyRead, "denyWrite": denyWrite]]
    }

    /// Аргументи CLI: додаються до кожного `claude -p` (і `--resume`).
    public static func denyArgs(privatePaths: [String] = PrivatePaths.agentDeny, root: String? = nil, extra: [String] = [],
                                pluginsOff: [String] = [], hooks: [String: Any]? = nil, extraRoots: [String] = []) -> [String] {
        ["--settings", settingsJSON(privatePaths: privatePaths, root: root, extra: extra, pluginsOff: pluginsOff, hooks: hooks, extraRoots: extraRoots)]
    }
}

/// Що чесно казати людині про приватну зону й агента: deny-правила закривають Read/Edit і буквальний шлях
/// у Bash, але не команду, що складе шлях сама. У режимі «усе, без питань» Bash іде без підтверджень — тоді це заборона,
/// а не замок; в інших режимах Bash без allow-правил відхиляється.
public enum PrivacyCopy {
    /// Коротко — чип зони, рядок у Налаштуваннях.
    public static func agentShort(_ access: AgentAccess) -> String {
        access == .all ? "агенту заборонено, але не закрито" : "агенту заборонено"
    }

    /// Повністю — підказка в Налаштування → База і в зоні.
    public static func agentLong(_ access: AgentAccess) -> String {
        access == .all
            ? "Агенту заборонено читати й змінювати ці файли. У режимі «усе, без питань» це правило, а не замок: команда оболонки може до них дістатися — найчутливіше тримай поза базою або вибери інший режим агента."
            : "Агенту заборонено читати й змінювати ці файли; команди оболонки без дозволу в Claude Code він не запускає."
    }

    /// Токени в Keychain: у розмову не потрапляють, але «Дозволити завжди» для `security` відкриває їх і командам агента.
    public static let secrets = "у розмову з агентом не потрапляють"
}
