import Foundation

/// Блок «Розклад Збору» у правій колонці вкладки «Агент» (MAIN-04c): слоти сьогодні з підсумком кожного.
/// «09:00 Ранковий ✓ 3 знахідки», «13:00 Обідній ✓ нічого нового», «18:00 Вечірній через 2 год».
public struct ZvodkaSlotLine: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        /// Збір цього слоту відбувся: стільки знахідок.
        case done(findings: Int)
        /// Час минув, збору не було.
        case missed
        /// Ще попереду.
        case upcoming
    }
    public var time: String
    public var name: String
    public var state: State
    /// «✓ 3 знахідки», «✓ нічого нового», «через 2 год», «пропущено».
    public var status: String
}

public enum ZvodkaScheduleDay {
    /// Назва слоту за годиною: до 12 — ранковий, до 17 — обідній, далі — вечірній.
    public static func name(hour: Int) -> String {
        hour < 12 ? "Ранковий" : hour < 17 ? "Обідній" : "Вечірній"
    }

    /// Слоти сьогодні. `runs` — збори (час старту, знахідок); збір належить слоту, якщо почався не раніше ніж за 30 хв до нього
    /// і до наступного слоту. Розклад вимкнено або сьогодні вихідний (Пн–Пт) — порожньо.
    public static func lines(_ s: ZvodkaSchedule, runs: [(startedAt: Date, findings: Int)], now: Date,
                             calendar: Calendar = .local) -> [ZvodkaSlotLine] {
        guard s.enabled else { return [] }
        let wd = calendar.component(.weekday, from: now)
        if s.weekdaysOnly, wd == 1 || wd == 7 { return [] }
        let day = calendar.startOfDay(for: now)
        let slots: [(String, Int, Date)] = s.times.compactMap { t in
            let p = t.split(separator: ":").compactMap { Int($0) }
            guard p.count == 2, let d = calendar.date(bySettingHour: p[0], minute: p[1], second: 0, of: day) else { return nil }
            return (t, p[0], d)
        }.sorted { $0.2 < $1.2 }
        return slots.enumerated().map { i, slot in
            let (time, hour, at) = slot
            let end = i + 1 < slots.count ? slots[i + 1].2.addingTimeInterval(-30 * 60) : calendar.date(byAdding: .day, value: 1, to: day)!
            let state: ZvodkaSlotLine.State
            if at > now {
                state = .upcoming
            } else if let r = runs.filter({ $0.startedAt >= at.addingTimeInterval(-30 * 60) && $0.startedAt < end }).max(by: { $0.startedAt < $1.startedAt }) {
                state = .done(findings: r.findings)
            } else {
                state = .missed
            }
            return ZvodkaSlotLine(time: time, name: name(hour: hour), state: state, status: status(state, at: at, now: now))
        }
    }

    static func status(_ st: ZvodkaSlotLine.State, at: Date, now: Date) -> String {
        switch st {
        case .done(let n): return n > 0 ? "✓ \(n) \(Plural.uk(n, "знахідка", "знахідки", "знахідок"))" : "✓ нічого нового"
        case .missed: return "пропущено"
        case .upcoming:
            let m = Int((at.timeIntervalSince(now) / 60).rounded(.up))
            if m < 60 { return "через \(max(1, m)) хв" }
            return "через \(Int((Double(m) / 60).rounded())) год"
        }
    }
}
