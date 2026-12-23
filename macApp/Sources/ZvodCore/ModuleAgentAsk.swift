import Foundation

/// `lebase.agent(text)` з панелі чи блоку модуля: задача агенту, який працює з правами людини
/// (типово `--dangerously-skip-permissions`), тож текст від модуля в чергу йде лише після «Поставити» в аппці — MOD-21.
/// Виняток — `[синк модуля <свій id>]`: це фіксований синк з маніфесту, текст модуля в ньому не використовується.
public enum ModuleAgentAsk {
    /// Довший текст людина в підтвердженні не прочитає — відмова без діалогу.
    public static let maxText = 4000

    public enum Decision: Equatable {
        /// Свій синк — без підтвердження.
        case sync
        /// Людина дозволила «Не питати для «<назва>»» цій версії модуля (MOD-21a) — у чергу без діалогу.
        case trusted(String)
        /// Показати підтвердження з цим текстом.
        case ask(String)
        /// Не ставити; причина — відповідь мосту.
        case reject(String)
    }

    /// `pending` — інше підтвердження вже відкрите: модуль не може засипати людину діалогами.
    /// `trusted` — `isTrusted(_:state:)`; порожнє і > 4000 відхиляються й тоді.
    public static func decide(text raw: String, moduleId: String, pending: Bool, trusted: Bool = false) -> Decision {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return .reject("порожній текст") }
        if ModuleSync.moduleId(inPrompt: t) == moduleId { return .sync }
        guard t.count <= maxText else { return .reject("текст задачі довший за \(maxText) символів") }
        if trusted { return .trusted(t) }
        guard !pending else { return .reject("уже чекає підтвердження іншої задачі") }
        return .ask(t)
    }

    // MARK: - Довіра (MOD-21a, рішення 18.11)

    /// Імпортований модуль (`origin: import`, `ModulePackage`, або колись імпортований — `ModuleState.everImported`) —
    /// питаю щоразу, «Не питати» немає. Перша зміна агентом прибирає `origin: import` (MOD-11b), але не робить модуль «своїм»
    /// для довіри (рішення 19.11).
    public static func isImported(_ m: ModuleManifest, state: ModuleState? = nil) -> Bool {
        m.origin == "import" || state?.everImported == true
    }
    /// «Не питати» — лише модулям, створеним у цій базі (агентом чи з шаблону).
    public static func canTrust(_ m: ModuleManifest, state: ModuleState?) -> Bool { !isImported(m, state: state) }

    /// Довіра діє лише для тієї версії модуля, якій її дали: нова версія — знову питаю.
    public static func isTrusted(_ m: ModuleManifest, state: ModuleState?) -> Bool {
        guard canTrust(m, state: state), let t = state?.agentTrust else { return false }
        return t.version == m.version
    }

    /// Що записати в `ModuleState.agentTrust` після «Не питати»; імпортованому — nil.
    public static func trust(_ m: ModuleManifest, state: ModuleState?, now: Date = Date()) -> ModuleAgentTrust? {
        canTrust(m, state: state) ? ModuleAgentTrust(version: m.version, since: DateFormats.isoDay.string(from: now)) : nil
    }

    /// Рядок «Просить агента» в «Дозволах» налаштувань модуля: «без питань · з 18.11»; nil — довіри немає (рядка теж).
    public static func trustLine(_ m: ModuleManifest, state: ModuleState?) -> String? {
        guard isTrusted(m, state: state), let t = state?.agentTrust else { return nil }
        guard let d = DateFormats.isoDay.date(from: t.since) else { return "без питань" }
        return "без питань · з \(DateFormats.ddMM.string(from: d))"
    }

    // MARK: - Тексти діалогу (MOD-21a)

    public static let title = "Поставити агенту задачу від модуля?"
    public static let message = "Агент працює з твоїми правами: читає базу, змінює файли й ходить у підключені джерела."
    public static let confirm = "Поставити в чергу"
    /// v1.1 `lebase.tasks.propose` (21.11): та сама рамка, інший текст.
    public static let proposeTitle = "Додати задачу від модуля?"
    public static func proposeMessage(sphere: String?) -> String {
        "Модуль пропонує новий рядок у Хвостах" + (sphere.map { " — у сферу «\($0)»" } ?? "") + ". Текст — дослівно, як нижче."
    }
    public static let proposeConfirm = "Додати"
    public static func trustOption(module: String) -> String { "Не питати для «\(module)»" }
    public static let trustHint = "модуль створено в твоїй базі · скинеться з новою версією модуля"
    public static let importedNote = "Модуль імпортовано — питаю щоразу."
    public static func showAll(_ text: String) -> String { "Показати все (\(text.count) символів)" }

    /// Чи не влізе текст у три рядки діалогу (≈ 50 знаків моноширинного 11 pt на рядок) — тоді «Показати все».
    public static func isLong(_ text: String, perLine: Int = 50, lines: Int = 3) -> Bool {
        let rows = text.split(separator: "\n", omittingEmptySubsequences: false)
            .reduce(0) { $0 + max(1, ($1.count + perLine - 1) / perLine) }
        return rows > lines
    }

    /// Текст задачі в черзі — як і раніше, з назвою модуля.
    public static func task(module: String, text: String) -> String { "Модуль «\(module)»: \(text)" }
}

/// «Не питати» для задач агенту від модуля (`ModuleState.agentTrust`): версія модуля, якій дали довіру, і з якого дня.
public struct ModuleAgentTrust: Codable, Equatable, Sendable {
    public var version: Int
    /// yyyy-MM-dd.
    public var since: String
    public init(version: Int, since: String) { self.version = version; self.since = since }
}
