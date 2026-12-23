import Foundation

/// Легкий профіль Claude для аппки (`agent.md` → «Профіль аппки»): свій `CLAUDE_CONFIG_DIR` (типово `~/.claude-lebase`),
/// у якому вимкнено плагіни, що claude.ai синхронізує з акаунта («<name>@synced»). Замір 09.11: типовий `~/.claude` —
/// 245 інструментів, 52k контексту, $0.81 і 7,2 с на перший виклик; профіль аппки без синхронізованих плагінів — 40k, $0.18, 2,6 с.
/// Конектори claude.ai лишаються (вони від акаунта, не від профілю), user-scope MCP — свої в `<dir>/.claude.json`.
public enum AppProfile {
    public static let defaultDir = "~/.claude-lebase"

    public static func expand(_ dir: String) -> String {
        let e = (dir.trimmingCharacters(in: .whitespaces) as NSString).expandingTildeInPath
        return e.hasSuffix("/") && e.count > 1 ? String(e.dropLast()) : e
    }

    /// Увійдено в профіль: після `claude auth login` у `<dir>/.claude.json` з'являється `oauthAccount`.
    /// Дешева перевірка без запуску CLI — щоб вирішити перед кожним ходом, чи можна йти цим профілем.
    public static func isLoggedIn(_ dir: String, fm: FileManager = .default) -> Bool {
        let url = URL(fileURLWithPath: expand(dir)).appendingPathComponent(".claude.json")
        guard let d = fm.contents(atPath: url.path),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return false }
        return (j["oauthAccount"] as? [String: Any])?.isEmpty == false
    }

    /// Імена синхронізованих плагінів: `<dir>/plugins/synced/<акаунт>/<плагін>/.claude-plugin/plugin.json` → `name`.
    public static func syncedPlugins(in dir: String, fm: FileManager = .default) -> [String] {
        let root = URL(fileURLWithPath: expand(dir)).appendingPathComponent("plugins/synced")
        var out: Set<String> = []
        for acc in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] {
            for p in (try? fm.contentsOfDirectory(at: acc, includingPropertiesForKeys: nil)) ?? [] {
                let m = p.appendingPathComponent(".claude-plugin/plugin.json")
                guard let d = fm.contents(atPath: m.path),
                      let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                      let n = j["name"] as? String, !n.isEmpty else { continue }
                out.insert(n)
            }
        }
        return out.sorted()
    }

    /// `settings.json` профілю з `enabledPlugins["<name>@synced"] = false` для кожного плагіна без запису.
    /// Явне `true` (людина ввімкнула сама) не чіпаємо. nil — змінювати нічого; бите JSON — теж nil (не перезаписуємо чуже).
    public static func disablingSynced(_ settings: Data?, plugins: [String]) -> Data? {
        var j: [String: Any] = [:]
        if let s = settings, !s.isEmpty {
            guard let o = try? JSONSerialization.jsonObject(with: s) as? [String: Any] else { return nil }
            j = o
        }
        var enabled = j["enabledPlugins"] as? [String: Any] ?? [:]
        var changed = false
        for p in plugins {
            let key = "\(p)@synced"
            if enabled[key] == nil { enabled[key] = false; changed = true }
        }
        guard changed else { return nil }
        j["enabledPlugins"] = enabled
        return try? JSONSerialization.data(withJSONObject: j, options: [.prettyPrinted, .sortedKeys])
    }

    /// Вимкнути нові синхронізовані плагіни профілю; повертає, які вимкнено цього разу.
    @discardableResult
    public static func ensurePluginsOff(dir: String, fm: FileManager = .default) -> [String] {
        let plugins = syncedPlugins(in: dir, fm: fm)
        guard !plugins.isEmpty else { return [] }
        let url = URL(fileURLWithPath: expand(dir)).appendingPathComponent("settings.json")
        let old = fm.contents(atPath: url.path)
        guard let new = disablingSynced(old, plugins: plugins) else { return [] }
        let before = (old.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }?["enabledPlugins"] as? [String: Any]) ?? [:]
        do { try new.write(to: url, options: .atomic) } catch { return [] }
        return plugins.filter { before["\($0)@synced"] == nil }
    }

    /// User-scope MCP-сервери профілю `source`, яких немає в `target`: ім'я і JSON опису для `claude mcp add-json`.
    /// Так свої джерела, які аппка додала в профіль аппки (Telegram, «Свій MCP-сервер»), повертаються в основний
    /// профіль, коли він знову типовий (12.11). Бите JSON з будь-якого боку — порожньо.
    public static func missingMcpServers(from source: Data?, in target: Data?) -> [(name: String, json: String)] {
        guard let s = source, let src = (try? JSONSerialization.jsonObject(with: s) as? [String: Any])?["mcpServers"] as? [String: Any] else { return [] }
        var have: Set<String> = []
        if let t = target, !t.isEmpty {
            guard let o = try? JSONSerialization.jsonObject(with: t) as? [String: Any] else { return [] }
            have = Set((o["mcpServers"] as? [String: Any] ?? [:]).keys)
        }
        return src.keys.sorted().filter { !have.contains($0) }.compactMap { name in
            guard let d = try? JSONSerialization.data(withJSONObject: src[name] as Any, options: [.sortedKeys, .withoutEscapingSlashes]),
                  let j = String(data: d, encoding: .utf8) else { return nil }
            return (name, j)
        }
    }

    /// Перенести user-scope MCP-сервери (`mcpServers` у `.claude.json`) зі старого профілю в профіль аппки — лише ті,
    /// яких там ще немає; решта файлу не змінюється. nil — нічого переносити (або бите JSON).
    public static func mergedMcpServers(from source: Data?, into target: Data?) -> (data: Data, added: [String])? {
        guard let s = source, let src = (try? JSONSerialization.jsonObject(with: s) as? [String: Any])?["mcpServers"] as? [String: Any],
              !src.isEmpty else { return nil }
        var dst: [String: Any] = [:]
        if let t = target, !t.isEmpty {
            guard let o = try? JSONSerialization.jsonObject(with: t) as? [String: Any] else { return nil }
            dst = o
        }
        var servers = dst["mcpServers"] as? [String: Any] ?? [:]
        let added = src.keys.filter { servers[$0] == nil }.sorted()
        guard !added.isEmpty else { return nil }
        for k in added { servers[k] = src[k] }
        dst["mcpServers"] = servers
        guard let d = try? JSONSerialization.data(withJSONObject: dst, options: [.prettyPrinted, .sortedKeys]) else { return nil }
        return (d, added)
    }
}

/// Які MCP-сервери бачить хід (`agent.md` → «Конектори за задачею»). Кожен сервер — десятки інструментів у контексті
/// кожного виклику; `--disallowedTools mcp__<сервер>` прибирає їх повністю (замір 09.11: 40k → 26k контексту).
public enum AgentConnectors {
    public enum Scope: Equatable, Sendable {
        /// Підключені сервери; ті, що чекають входу / зламані / не налаштовані, — ні (вони лише додають інструмент «authenticate»).
        case connected
        /// Лише ці сервери (імена як у `claude mcp list`).
        case only(Set<String>)
        /// Без MCP.
        case none
    }

    /// Префікс інструментів сервера: «claude.ai Google Calendar» → `mcp__claude_ai_Google_Calendar`,
    /// «plugin:design:figma» → `mcp__plugin_design_figma`, «telegram» → `mcp__telegram`.
    public static func toolPrefix(_ server: String) -> String {
        let s = server.unicodeScalars.map { c -> String in
            CharacterSet.alphanumerics.contains(c) && c.isASCII || c == "_" || c == "-" ? String(c) : "_"
        }.joined()
        return "mcp__" + s
    }

    /// Чого не давати: сервери поза `scope`. Сервер, якого `claude mcp list` не знає, не згадуємо.
    public static func disallowed(_ servers: [McpServer], scope: Scope) -> [String] {
        servers.filter { s in
            switch scope {
            case .none: return true
            case .connected: return s.status != .connected
            case .only(let names): return !names.contains(s.name) || s.status != .connected
            }
        }.map { toolPrefix($0.name) }.uniqued()
    }

    /// Задача → набір. `collect` — сервери, увімкнені в «Джерелах» для збору; `moduleSources` — сервери, згадані
    /// в модулі: для синку — `sync.source` («mcp:grafana»), назва, опис (порожньо — усі підключені, джерело невідоме);
    /// для зміни і створення модуля — ще й запит / розмова (порожньо — без MCP: це робота з кодом модуля, 19.11:
    /// з усіма підключеними зміна модуля стартувала з 220–290 інструментами).
    public static func scope(for job: AgentJobKind, collect: Set<String>, moduleSources: Set<String>?) -> Scope {
        switch job {
        case .zvodka: return .only(collect)
        case .priority, .inbox: return .none
        case .moduleChange, .moduleCreate:
            let m = moduleSources ?? []
            return m.isEmpty ? .none : .only(m)
        case .custom(let p):
            if p.hasPrefix(AppPrompts.moduleResetMarker) { return .none }
            if p.hasPrefix(ZvodkaSkillPrompts.marker) { return .none }   // правка скіла Збору — файл бази, без джерел
            if let m = moduleSources { return m.isEmpty ? .connected : .only(m) }
            if p.hasPrefix(InboxSuggestion.marker) { return .none }
            // SET-03f: пошук нового джерела — без MCP (список підключених — у промпті); проба — лише новий сервер.
            if p.hasPrefix(SourceQuick.marker) { return .none }
            if let s = SourceQuick.probeServer(inPrompt: p) { return .only([s]) }
            if let s = SourceChannels.server(inPrompt: p) { return .only([s]) }   // SET-03j: канали — лише цей сервер
            return .connected
        default: return .connected
        }
    }

    /// SET-03r: інструменти, які людина зняла з «брати в збір», — `mcp__<сервер>__<інструмент>` для `--disallowedTools` Збору.
    public static func skippedTools(_ sources: [LebaseConfig.SourceBinding]) -> [String] {
        sources.flatMap { s in (s.skipTools ?? []).map { toolPrefix(s.name) + "__" + $0 } }
    }

    /// Сервери, згадані в тексті (`mcp:grafana`, «GitLab», «Slack») — за назвою для людей, без регістру.
    public static func mentioned(in text: String, servers: [McpServer]) -> Set<String> {
        let t = text.lowercased()
        return Set(servers.filter { s in
            let title = s.title.lowercased()
            return title.count >= 3 && t.contains(title)
        }.map(\.name))
    }
}

/// Обрізання на запуск (`agent.md` → «Обрізання на запуск», 12.11): агент іде основним профілем Claude Code, а зайве
/// вимикається аргументами лише цього ходу — у налаштування людини нічого не пишемо. Замір 12.11 у cwd бази на Haiku:
/// типовий профіль як є — 270 інструментів, 51k контексту; окремий профіль аппки — 252 і 43,6k; типовий з обрізанням —
/// 24 і 31,7k.
public enum AgentTrim {
    /// Плагіни, які вимкнути на цей хід (`enabledPlugins` у `--settings`): увімкнені в `settings.json` профілю
    /// («name@marketplace») і синхронізовані з claude.ai («name@synced»). Плагін, чий MCP-сервер потрібен задачі
    /// («plugin:<плагін>:<сервер>» серед `keepServers`), лишається. Бите JSON — лише синхронізовані.
    public static func pluginsOff(settings: Data?, synced: [String], keepServers: Set<String>) -> [String] {
        let keep = Set(keepServers.compactMap { n -> String? in
            let p = n.split(separator: ":")
            return p.count >= 3 && p[0] == "plugin" ? String(p[1]) : nil
        })
        var keys: [String] = []
        if let s = settings, let j = try? JSONSerialization.jsonObject(with: s) as? [String: Any],
           let enabled = j["enabledPlugins"] as? [String: Any] {
            keys += enabled.filter { ($0.value as? Bool) != false }.map(\.key)
        }
        keys += synced.map { "\($0)@synced" }
        return keys.filter { k in !keep.contains(String(k.split(separator: "@").first ?? "")) }.uniqued().sorted()
    }

    /// Сервери, які задача може використати: від них залежить, які плагіни лишити. `.connected` — усі підключені.
    public static func neededServers(_ servers: [McpServer], scope: AgentConnectors.Scope) -> Set<String> {
        switch scope {
        case .none: return []
        case .connected: return Set(servers.filter { $0.status == .connected }.map(\.name))
        case .only(let names): return Set(servers.filter { names.contains($0.name) && $0.status == .connected }.map(\.name))
        }
    }

    /// Задачі без джерел (порядок хвостів, Inbox, пошук нового джерела) — без жодного MCP з конфігів: сервери навіть
    /// не стартують. Вибірково так не можна: конектори claude.ai в `--mcp-config` не описати, тож решта задач
    /// ховає зайве через `--disallowedTools` (`AgentConnectors.disallowed`).
    public static func mcpArgs(scope: AgentConnectors.Scope) -> [String] {
        scope == .none ? ["--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#] : []
    }

    /// Папка основного профілю Claude Code: `CLAUDE_CONFIG_DIR` оточення аппки або `~/.claude`.
    /// Лабораторія «Без моїх плагінів у Зборі й фонових» (21.11): Збір і легкі задачі, крім тредів (там людині можуть
    /// знадобитись її скіли).
    public static func isLean(_ job: AgentJobKind) -> Bool {
        if job.isZvodka { return true }
        if case .thread = job { return false }
        return AgentModelRoute.isLight(job)
    }

    /// Встановлені плагіни профілю з власними MCP-серверами («name@marketplace»): `plugins/installed_plugins.json` →
    /// `installPath` з `.mcp.json` або `mcpServers` у `.claude-plugin/plugin.json`. Їх не вимикаємо наосліп — серед них джерела.
    public static func pluginsWithMcp(in dir: String, fm: FileManager = .default) -> Set<String> {
        let u = URL(fileURLWithPath: AppProfile.expand(dir)).appendingPathComponent("plugins/installed_plugins.json")
        guard let d = fm.contents(atPath: u.path), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let plugins = j["plugins"] as? [String: Any] else { return [] }
        var out = Set<String>()
        for (key, v) in plugins {
            let entries = (v as? [[String: Any]]) ?? ((v as? [String: Any]).map { [$0] } ?? [])
            for e in entries {
                guard let path = e["installPath"] as? String else { continue }
                let base = URL(fileURLWithPath: path)
                if fm.fileExists(atPath: base.appendingPathComponent(".mcp.json").path) { out.insert(key); break }
                if let pd = fm.contents(atPath: base.appendingPathComponent(".claude-plugin/plugin.json").path),
                   let pj = try? JSONSerialization.jsonObject(with: pd) as? [String: Any], pj["mcpServers"] != nil { out.insert(key); break }
            }
        }
        return out
    }

    /// Список серверів ще не відомий (перший запуск після старту аппки — зокрема Збір за розкладом): вимкнути плагіни
    /// профілю без MCP і синхронізовані; плагіни з MCP лишаються.
    public static func pluginsOffLean(settings: Data?, synced: [String], withMcp: Set<String>) -> [String] {
        var keys: [String] = []
        if let s = settings, let j = try? JSONSerialization.jsonObject(with: s) as? [String: Any],
           let enabled = j["enabledPlugins"] as? [String: Any] {
            keys += enabled.filter { ($0.value as? Bool) != false }.map(\.key)
        }
        keys += synced.map { "\($0)@synced" }
        return keys.filter { !withMcp.contains($0) }.uniqued().sorted()
    }

    public static func defaultProfileDir(env: [String: String], home: String) -> String {
        if let d = env["CLAUDE_CONFIG_DIR"], !d.trimmingCharacters(in: .whitespaces).isEmpty { return AppProfile.expand(d) }
        return home + "/.claude"
    }
}

/// Модель ходу (`agent.md` → «Модель за задачею»): легкі задачі — Sonnet, решта — як у налаштуваннях.
public enum AgentModelRoute {
    public static let light = "sonnet"

    /// Легкі: треди, порядок хвостів, пропозиції Inbox, синк модуля. Збір, збірка і зміна модуля, «агенту:», довільний запуск — ні.
    public static func isLight(_ job: AgentJobKind) -> Bool {
        switch job {
        case .thread, .priority: return true
        case .custom(let p): return ModuleSync.moduleId(inPrompt: p) != nil || p.hasPrefix(InboxSuggestion.marker)
            || p.hasPrefix(SourceQuick.marker) || p.hasPrefix(SourceQuick.probeMarker)
        default: return false
        }
    }

    /// «Модель Збору» (21.11): типово Opus — за прогонами 19–20.11 Збір на Fable коштував $3–4,2, на Opus — ≈ $2 на тому ж обсязі.
    /// `agent` — як «Модель» агента.
    public static let zvodkaDefault = "opus"
    public static let zvodkaAsAgent = "agent"

    /// `setting` — «Модель» з налаштувань ("" — як у профілі). `lightJobs` — перемикач «Легкі задачі — Sonnet».
    /// `zvodka` — «Модель Збору» (nil — типова `zvodkaDefault`, `agent` — як `setting`).
    public static func model(for job: AgentJobKind, setting: String, lightJobs: Bool, zvodka: String? = nil) -> String {
        if job.isZvodka {
            let z = zvodka ?? zvodkaDefault
            return z == zvodkaAsAgent ? setting : z
        }
        return lightJobs && isLight(job) ? light : setting
    }
}

extension Array where Element: Hashable {
    func uniqued() -> [Element] { var seen: Set<Element> = []; return filter { seen.insert($0).inserted } }
}
