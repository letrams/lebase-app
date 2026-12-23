import Foundation

/// SET-14a (3–4, 26.11): життя експерименту Лабораторії. Експеримент живе там кілька версій — потім або переїжджає у
/// свій розділ, або зникає. За версію до зникнення — мітка «зникне в 0.N» і «Мені треба»;
/// переїхав — одну версію на місці рядок-вказівник «переїхало в …» з «Відкрити ›».
public enum LabLifecycle {
    public enum State: Equatable, Sendable {
        case experimental
        /// Зникне у версії `version` («0.10»).
        case retiring(version: String)
        /// Переїхало в `to` («База» → «Структура»); `section` — розділ Налаштувань для «Відкрити ›» (rawValue);
        /// вказівник видно до версії `until` (не включно).
        case moved(to: String, section: String?, until: String)
    }

    /// Справжні стани фіч за назвою рядка Лабораторії. Порожньо — усі експерименти; дописувати, коли вирішимо
    /// прибрати чи перенести фічу (разом з рядком у «Що нового»).
    public static let declared: [String: State] = [:]

    /// Перевірка вигляду (`lebase://debug/lab?state=retiring|moved`, лише dev): підмінює стан двох рядків, справжні не чіпає.
    public static func debugStates(_ mode: String?) -> [String: State] {
        switch mode {
        case "retiring": return ["Експорт налаштувань": .retiring(version: "0.10")]
        case "moved": return ["Перезібрати базу під формат": .moved(to: "«База» → «Структура»", section: "base", until: "99.0")]
        default: return [:]
        }
    }

    /// Стан фічі в цій версії аппки: вказівник «переїхало» після `until` — уже нічого (nil — рядка немає взагалі).
    public static func state(_ title: String, version: String, debug: String? = nil) -> State? {
        let s = debugStates(debug)[title] ?? declared[title] ?? .experimental
        if case .moved(_, _, let until) = s, !SemVer.isNewer(until, than: version) { return nil }
        return s
    }

    public static func tag(_ s: State) -> String? {
        if case .retiring(let v) = s { return "зникне в \(v)" }
        return nil
    }

    public static func retiringNote(_ version: String) -> String {
        "Майже ніхто не користується. Якщо тобі треба — скажи до \(version)."
    }

    /// «Мені треба» → відгук FB-01 з назвою фічі і позначкою.
    public static func needIt(_ title: String, version: String) -> String {
        "Лабораторія · \(title): Користуюсь — мені треба (зникне в \(version))"
    }

    public static func movedLine(_ to: String) -> String { "переїхало в \(to)" }
    public static let movedNote = "дякуємо, що пробували · рядок зникне в наступній версії"

    /// Заголовок картки «Як вам?» (SET-14a, 2).
    public static func askTitle(_ title: String) -> String { "Як вам «\(title)»?" }
}
