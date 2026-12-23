import Foundation

/// Режим дозволів CLI для запуску агента (поповер «Параметри» → «Доступ», Налаштування → Агент; `agent.md`).
/// «Лише читати» — НЕ `--permission-mode plan`: plan вмикає plan mode Claude Code, і агент замість відповіді
/// пише й правит `~/.claude/plans/*.md` (розбір 09.11, створення модуля). Тому — звичайний режим (`default`, у CLI ще «manual»)
/// і заборона інструментів запису: `--disallowedTools` прибирає їх з контексту, deny-правила в `--settings` — страховка.
/// Bash і MCP, що потребують дозволу, у `claude -p` без хоста відхиляються самі.
public enum AgentAccess: String, CaseIterable, Identifiable, Sendable {
    case all, edit, readOnly
    public var id: String { rawValue }

    /// Інструменти запису, заборонені в «лише читати».
    public static let writeTools = ["Edit", "Write", "NotebookEdit", "MultiEdit"]

    public var title: String {
        switch self {
        case .all: return "усе, без питань"
        case .edit: return "читати і писати базу"
        case .readOnly: return "лише читати"
        }
    }

    public var help: String {
        switch self {
        case .all: return "--dangerously-skip-permissions: правки, Bash, MCP без підтверджень"
        case .edit: return "--permission-mode acceptEdits: правки файлів так; Bash і MCP без allow-правил відхиляться"
        case .readOnly: return "--permission-mode default без Edit і Write: нічого не змінює, лише читає й відповідає"
        }
    }

    /// Аргументи режиму (без `--settings`). `disallow` — що ще прибрати з контексту (MCP-сервери поза задачею,
    /// `AgentConnectors`): один `--disallowedTools` разом з інструментами запису «лише читати».
    public func modeArgs(disallow: [String] = []) -> [String] {
        let tools = (self == .readOnly ? Self.writeTools : []) + disallow
        let off = tools.isEmpty ? [] : ["--disallowedTools", tools.joined(separator: ",")]
        switch self {
        case .all: return ["--dangerously-skip-permissions"] + off
        case .edit: return ["--permission-mode", "acceptEdits"] + off
        case .readOnly: return ["--permission-mode", "default"] + off
        }
    }

    public var modeArgs: [String] { modeArgs() }

    /// Додаткові deny-правила режиму (зливаються з приватною зоною в один `--settings`).
    public var denyRules: [String] { self == .readOnly ? Self.writeTools : [] }

    /// Усі аргументи доступу для `claude -p` (і `--resume`): режим + один `--settings` з deny приватної зони
    /// (`AgentPrivacy`) і, для «лише читати», інструментів запису. Один — щоб не залежати від того, як CLI зливає кілька.
    /// Службовий хід, що лише повертає текст (онбординг, «Сфери словами»): «лише читати», без жодного MCP-сервера і без
    /// налаштувань проєкту з cwd — ні джерела, ні хуки чи дозволи з бази йому не потрібні.
    public static func textOnlyArgs(root: String?) -> [String] {
        AgentAccess.readOnly.cliArgs(root: root) + ["--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#, "--setting-sources", "user"]
    }

    /// `extraDeny` — заборони цього запуску понад режим (вимкнені Хвости: `Edit(./tasks.md)`).
    public func cliArgs(privatePaths: [String] = PrivatePaths.agentDeny, root: String? = nil, disallow: [String] = [],
                        pluginsOff: [String] = [], hooks: [String: Any]? = nil, extraRoots: [String] = [], extraDeny: [String] = []) -> [String] {
        modeArgs(disallow: disallow) + AgentPrivacy.denyArgs(privatePaths: privatePaths, root: root, extra: denyRules + extraDeny, pluginsOff: pluginsOff,
                                                             hooks: hooks, extraRoots: extraRoots)
    }
}
