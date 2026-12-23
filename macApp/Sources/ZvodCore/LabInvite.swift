import Foundation

/// MAIN-01j (24.11, макет `LabInvite`): експерименти з Лабораторії не чекають, поки людина зайде в Налаштування, —
/// «Сьогодні» раз пропонує спробувати. Одна картка за раз, лише коли експеримент справді запрацює на цьому Mac і ще
/// вимкнений. «Не зараз» — повернеться через `snooze`; «×» або «Увімкнути» — більше ніколи (`local-model.md`).
/// Експеримент новий у цій версії — рядок у «Що нового» замість картки (`whatsNew`).
public enum LabInvite: String, CaseIterable, Codable, Sendable {
    /// Порядок — від старіших до новіших: показуємо найновіший доступний.
    case localModel = "local-model"

    public var title: String {
        switch self {
        case .localModel: return "Спробуй локальну модель"
        }
    }

    /// Що дасть — тон поради, не реклами.
    public var text: String {
        switch self {
        case .localModel:
            return "Працює на цьому Mac, без мережі і без ліміту Claude: сама підкаже сферу для записів з ⌥Space і порядок у хвостах — злити схожі, закрити застарілі."
        }
    }

    /// Рядок «Що нового»: «Новий експеримент: <name>».
    public var name: String {
        switch self {
        case .localModel: return "локальна модель"
        }
    }

    /// Іконка SF Symbols (як у рядку Лабораторії).
    public var icon: String {
        switch self {
        case .localModel: return "cpu"
        }
    }

    /// Версія, в якій експеримент з'явився — для рядка в «Що нового».
    public var addedIn: String {
        switch self {
        case .localModel: return "0.9.7"
        }
    }

    public static let note = "Лише пропонує — нічого не змінює без тебе."
    /// Скільки чекати після «Не зараз» і після рядка в «Що нового».
    public static let snooze: TimeInterval = 14 * 24 * 3600
    /// Наступне запрошення — не раніше ніж за стільки після відповіді на попереднє.
    public static let gap: TimeInterval = 7 * 24 * 3600

    /// Що відомо про Mac і людину на цей момент.
    public struct Facts: Sendable {
        public var localModelOn: Bool
        public var localModelAvailable: Bool
        /// Скільки зборів уже було: до першого — пояснення, не експерименти.
        public var zvodkaRuns: Int
        /// Іншу картку-питання (момент відгуку, тиждень) показано сьогодні або вона на екрані — не того ж дня.
        public var otherCardToday: Bool

        public init(localModelOn: Bool, localModelAvailable: Bool, zvodkaRuns: Int, otherCardToday: Bool) {
            self.localModelOn = localModelOn
            self.localModelAvailable = localModelAvailable
            self.zvodkaRuns = zvodkaRuns
            self.otherCardToday = otherCardToday
        }

        func ready(_ i: LabInvite) -> Bool {
            switch i {
            case .localModel: return localModelAvailable && !localModelOn
            }
        }
    }

    /// Стан запрошень (UserDefaults `labInvites`, на цей Mac).
    public struct State: Codable, Equatable, Sendable {
        public var closed: Set<LabInvite> = []
        public var snoozedUntil: [String: Date] = [:]
        /// Коли людина востаннє відповіла на будь-яке запрошення — наступне не раніше `gap`.
        public var answeredAt: Date?

        public init() {}

        /// «×» або «Увімкнути».
        public mutating func close(_ i: LabInvite, now: Date) { closed.insert(i); snoozedUntil[i.rawValue] = nil; answeredAt = now }
        /// «Не зараз» або рядок у «Що нового».
        public mutating func later(_ i: LabInvite, now: Date) { snoozedUntil[i.rawValue] = now.addingTimeInterval(LabInvite.snooze); answeredAt = now }
        /// «Скасувати» в тості після «Увімкнути» — картка як була.
        public mutating func reopen(_ i: LabInvite) { closed.remove(i); answeredAt = nil }

        func open(_ i: LabInvite, now: Date) -> Bool {
            if closed.contains(i) { return false }
            if let until = snoozedUntil[i.rawValue], until > now { return false }
            return true
        }
    }

    /// Яке запрошення показати на «Сьогодні» (не більше одного, найновіше).
    public static func due(_ f: Facts, state: State, now: Date) -> LabInvite? {
        guard f.zvodkaRuns >= 1, !f.otherCardToday else { return nil }
        // Щойно відповіли — наступне почекає `gap`; те саме після «Не зараз» і так стоїть за snooze.
        if let a = state.answeredAt, now.timeIntervalSince(a) < gap { return nil }
        return allCases.reversed().first { state.open($0, now: now) && f.ready($0) }
    }

    /// Рядок у «Що нового»: експеримент з'явився між `previous` і `current` і ще вимкнений (найновіший).
    public static func whatsNew(previous: String, current: String, facts f: Facts, state: State, now: Date) -> LabInvite? {
        guard let p = SemVer(previous), let c = SemVer(current) else { return nil }
        return allCases.reversed().first { i in
            guard let a = SemVer(i.addedIn), p < a, a <= c else { return false }
            return state.open(i, now: now) && f.ready(i)
        }
    }
}
