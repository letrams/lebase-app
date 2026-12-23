import Foundation

/// Звідки прийшла задача в черзі агента (MAIN-04c: під назвою в рядку черги — «з Хвостів», «за розкладом 18:00»).
/// Ставиться при `enqueue`, зберігається в `.lebase/queue.json` ключем `"from"` поруч із задачею (рядком: `"tails"`,
/// `"schedule:18:00"`, `"module:Англійська"`). Старі файли без ключа читаються — джерела просто немає.
public enum AgentJobOrigin: Equatable, Sendable, Codable {
    case tails, today, agentTab, quickPanel, menuBar, palette, inbox, zvodka, base, meetings, settings, onboarding
    case notification, notch, url, retry
    /// Фонова підготовка хвоста (MAIN-02h).
    case prep
    /// Ручний Збір (кнопка, ⌘K, «зібрати зараз»).
    case manual
    /// Збір за розкладом (launchd); слот — «18:00».
    case schedule(String?)
    /// «При відкритті Mac, якщо пропущено»: слот, який пропустили.
    case catchUp(String?)
    /// Модуль — назва з маніфесту, якщо відома.
    case module(String?)
    /// Записала новіша версія аппки — зберігаємо як було, без підпису.
    case other(String)

    /// Підпис під назвою в рядку черги; nil — показати місце в черзі.
    public var label: String? {
        switch self {
        case .tails: return "з Хвостів"
        case .today: return "із «Сьогодні»"
        case .agentTab: return "з вкладки «Агент»"
        case .quickPanel: return "з ⌥Space"
        case .menuBar: return "з menu bar"
        case .palette: return "з ⌘K"
        case .inbox: return "з Inbox"
        case .zvodka: return "зі Збору"
        case .base: return "з Бази"
        case .meetings: return "з Мітів"
        case .settings: return "з Налаштувань"
        case .onboarding: return "з онбордингу"
        case .notification: return "зі сповіщення"
        case .notch: return "біля камери"
        case .url: return "за посиланням"
        case .retry: return "перезапуск"
        case .prep: return "підготовка хвоста"
        case .manual: return "вручну"
        case .schedule(let s): return s.map { "за розкладом \($0)" } ?? "за розкладом"
        case .catchUp(let s): return s.map { "пропущений о \($0)" } ?? "пропущений за розкладом"
        case .module(let n): return n.map { "з модуля «\($0)»" } ?? "з модуля"
        case .other: return nil
        }
    }

    // MARK: - Рядок у queue.json

    private static let plain: [String: AgentJobOrigin] = [
        "tails": .tails, "today": .today, "agent": .agentTab, "quick": .quickPanel, "menubar": .menuBar,
        "palette": .palette, "inbox": .inbox, "zvodka": .zvodka, "base": .base, "meetings": .meetings,
        "settings": .settings, "onboarding": .onboarding, "notification": .notification, "notch": .notch,
        "url": .url, "retry": .retry, "manual": .manual, "prep": .prep,
    ]

    public var rawValue: String {
        switch self {
        case .schedule(let s): return "schedule" + (s.map { ":" + $0 } ?? "")
        case .catchUp(let s): return "catchup" + (s.map { ":" + $0 } ?? "")
        case .module(let n): return "module" + (n.map { ":" + $0 } ?? "")
        case .other(let s): return s
        default: return Self.plain.first { $0.value == self }!.key
        }
    }

    public init(rawValue raw: String) {
        if let p = Self.plain[raw] { self = p; return }
        let head = raw.split(separator: ":", maxSplits: 1).first.map(String.init) ?? raw
        let rest = raw.count > head.count ? String(raw.dropFirst(head.count + 1)) : nil
        let arg = rest.flatMap { $0.isEmpty ? nil : $0 }
        switch head {
        case "schedule": self = .schedule(arg)
        case "catchup": self = .catchUp(arg)
        case "module": self = .module(arg)
        default: self = .other(raw)
        }
    }

    public init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }

    /// Підпис рядка черги на вкладці «Агент»: джерело, а без нього — місце («наступний», «2-й»).
    public static func queueSubtitle(_ origin: AgentJobOrigin?, index: Int) -> String {
        origin?.label ?? (index == 0 ? "наступний" : "\(index + 1)-й")
    }
}

/// Задача в черзі і звідки вона прийшла. Черга в `AgentRunner` — `[AgentJobKind]`; джерела — окремий список пар,
/// за рівністю задачі (дві однакові задачі в черзі — одне джерело, першої).
public struct AgentQueueEntry: Equatable, Sendable {
    public var job: AgentJobKind
    public var origin: AgentJobOrigin

    public init(_ job: AgentJobKind, _ origin: AgentJobOrigin) { self.job = job; self.origin = origin }

    public static func origin(of job: AgentJobKind, in entries: [AgentQueueEntry]) -> AgentJobOrigin? {
        entries.first { $0.job == job }?.origin
    }

    /// Лишити джерела лише тих задач, що ще в черзі чи працюють (`keep`), без повторів.
    public static func pruned(_ entries: [AgentQueueEntry], keep: [AgentJobKind]) -> [AgentQueueEntry] {
        var out: [AgentQueueEntry] = []
        for e in entries where keep.contains(e.job) && !out.contains(where: { $0.job == e.job }) { out.append(e) }
        return out
    }

    /// Поставити / замінити джерело задачі (нове — першим, щоб `origin(of:)` бачило саме його).
    public static func set(_ origin: AgentJobOrigin, for job: AgentJobKind, in entries: [AgentQueueEntry]) -> [AgentQueueEntry] {
        [AgentQueueEntry(job, origin)] + entries.filter { $0.job != job }
    }
}
