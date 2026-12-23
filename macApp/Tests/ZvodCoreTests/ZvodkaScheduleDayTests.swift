import Foundation
import Testing
@testable import ZvodCore

@Suite struct ZvodkaScheduleDayTests {
    let cal: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Kyiv")!; return c }()
    func at(_ h: Int, _ m: Int, day: Int = 9) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h, minute: m))! }   // 9.11.2026 — понеділок
    let s = ZvodkaSchedule(enabled: true, times: ["09:00", "13:00", "18:00"], weekdaysOnly: true)

    @Test func macketLines() {
        let lines = ZvodkaScheduleDay.lines(s, runs: [(at(9, 1), 3), (at(13, 2), 0)], now: at(16, 0), calendar: cal)
        #expect(lines.map(\.time) == ["09:00", "13:00", "18:00"])
        #expect(lines.map(\.name) == ["Ранковий", "Обідній", "Вечірній"])
        #expect(lines.map(\.status) == ["✓ 3 знахідки", "✓ нічого нового", "через 2 год"])
    }

    @Test func missedAndMinutes() {
        let lines = ZvodkaScheduleDay.lines(s, runs: [], now: at(17, 40), calendar: cal)
        #expect(lines[0].state == .missed)
        #expect(lines[0].status == "пропущено")
        #expect(lines[2].status == "через 20 хв")
    }

    @Test func manualRunBeforeSlotCounts() {
        // ручний збір о 8:40 рахується ранковому слоту; учорашній — ні
        let lines = ZvodkaScheduleDay.lines(s, runs: [(at(8, 40), 1), (at(18, 5, day: 8), 5)], now: at(10, 0), calendar: cal)
        #expect(lines[0].status == "✓ 1 знахідка")
    }

    @Test func offOrWeekend() {
        var off = s; off.enabled = false
        #expect(ZvodkaScheduleDay.lines(off, runs: [], now: at(10, 0), calendar: cal).isEmpty)
        #expect(ZvodkaScheduleDay.lines(s, runs: [], now: at(10, 0, day: 8), calendar: cal).isEmpty)   // неділя
        var daily = s; daily.weekdaysOnly = false
        #expect(ZvodkaScheduleDay.lines(daily, runs: [], now: at(10, 0, day: 8), calendar: cal).count == 3)
    }
}
