import Testing
import Foundation
@testable import ZvodCore

/// «Горить» на «Сьогодні» (today.md, MAIN-01): відбір і «чекає» понад 3 дні.
@Suite struct BurningTests {
    /// Неділя 8 листопада 2026, 12:00 Київ.
    static let now = Calendar.local.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 12))!

    func items(_ body: String) -> [TaskItem] {
        TasksDocument(text: "## Робота\n\n" + body + "\n", now: Self.now).sections.flatMap(\.items)
    }

    @Test func waitingNeedsMoreThanThreeDays() {
        let it = items("""
        - [ ] Максим чекає відповідь по релізу (03.11, Slack DM Максим)
        - [ ] Олег чекає доступи (06.11, Slack)
        - [ ] Марта чекає доку (01.11, Telegram) — коментар 07.11: написав ще раз
        - [ ] Ігор чекає без дати
        """)
        #expect(it[0].waitingLong(now: Self.now) == "Максим")   // 5 днів
        #expect(it[1].waitingLong(now: Self.now) == nil)       // 2 дні
        #expect(it[2].waitingLong(now: Self.now) == nil)       // коментар 07.11 — рахуємо від нього
        #expect(it[2].waitingDays(now: Self.now) == 1)
        #expect(it[3].waitingLong(now: Self.now) == nil)       // дати немає
    }

    @Test func exactlyThreeDaysIsNotYet() {
        let it = items("- [ ] Максим чекає (05.11, DM)")
        #expect(it[0].waitingDays(now: Self.now) == 3)
        #expect(it[0].waitingLong(now: Self.now) == nil)
    }

    @Test func lastTouchedAcrossYear() {
        let jan = Calendar.local.date(from: DateComponents(year: 2027, month: 1, day: 3, hour: 9))!
        let it = TasksDocument(text: "## Робота\n\n- [ ] Максим чекає (28.12, DM)\n", now: jan).sections[0].items[0]
        #expect(it.waitingDays(now: jan) == 6)
    }

    @Test func sourceLabelWithoutDate() {
        let it = items("""
        - [ ] Перша (30.10, Slack DM Olena K.)
        - [ ] Друга (30.10)
        - [ ] Третя
        """)
        #expect(it.map(\.sourceLabel) == ["Slack DM Olena K.", nil, nil])
    }

    @Test func defaultsAndOptions() {
        #expect(BurnRule(options: nil) == BurnRule(deadline: true, asks: true, waiting: true, ai: true, max: 5, focusOnly: false))
        let r = BurnRule(options: ["waiting": "0", "max": "3", "projects": "focus"])
        #expect(!r.waiting && r.deadline && r.max == 3 && r.focusOnly)
        #expect(BurnRule(options: ["max": "0"]).max == 1)
    }

    @Test func selectOneListAcrossSections() {
        let doc = TasksDocument(text: """
        ## Робота

        - [ ] Звичайна задача (07.11, DM)
        - [ ] Звіт до 20.11 (07.11, DM)
        - [ ] Відповісти завтра (07.11, DM)
        - [ ] Олег чекає доступи (01.11, Slack)
        - [ ] Олег чекає свіже (07.11, Slack)
        - [ ] Протерміновано до 2.11 (01.11, DM)

        ## AI агенту

        - [ ] Зробити swap (07.11, аппка)
        - [ ] Ще одна для агента (07.11, аппка)
        """, now: Self.now)
        let groups = doc.sections.map(\.items)
        let all = BurnRule(options: nil).select(groups, asking: { $0.text.hasPrefix("Звичайна") }, now: Self.now)
        // Робота: за дедлайном (протерміноване, завтра), далі без дедлайну в порядку файлу; потім AI. Ліміт 5.
        #expect(all.map(\.text) == ["Протерміновано до 2.11", "Відповісти завтра", "Звичайна задача", "Олег чекає доступи", "Зробити swap"])

        let noAI = BurnRule(options: ["ai": "0", "asks": "0", "max": "10"]).select(groups, asking: { _ in true }, now: Self.now)
        #expect(noAI.map(\.text) == ["Протерміновано до 2.11", "Відповісти завтра", "Олег чекає доступи"])
    }
}

@Suite struct ScheduleNextSlotTests {
    @Test func nextSlot() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let s = ZvodkaSchedule(enabled: true, times: ["09:00", "13:30", "18:00"], weekdaysOnly: true)
        let mon14 = cal.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 14))!
        #expect(s.nextSlot(after: mon14, calendar: cal) == cal.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 18)))
        let fri19 = cal.date(from: DateComponents(year: 2026, month: 11, day: 6, hour: 19))!
        #expect(s.nextSlot(after: fri19, calendar: cal) == cal.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 9)))
        #expect(ZvodkaSchedule(enabled: false, times: ["09:00"], weekdaysOnly: false).nextSlot(after: mon14, calendar: cal) == nil)
    }
}
