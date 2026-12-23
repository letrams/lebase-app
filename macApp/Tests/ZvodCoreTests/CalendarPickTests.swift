import Testing
import Foundation
@testable import ZvodCore

/// Блок «Календар» на «Сьогодні»: у вихідні і після останньої події — наступний робочий день.
@Suite struct CalendarPickTests {
    static func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        Calendar.local.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: m))!
    }
    static let file = try! JSONDecoder().decode(CalendarFile.self, from: Data("""
    {"days": [
      {"date": "2026-11-06", "events": [{"time": "10:30", "title": "Sync"}, {"time": "17:00", "title": "Tech talks"}]},
      {"date": "2026-11-07", "note": "вихідний", "events": []},
      {"date": "2026-11-09", "events": [{"time": "11:00", "title": "Daily"}]},
      {"date": "2026-11-10", "note": "відпустка", "events": []}
    ]}
    """.utf8))

    @Test func weekdayBeforeLastEventIsToday() {
        let p = Self.file.pick(now: Self.at(6, 16, 59))
        #expect(p.isToday && p.iso == "2026-11-06" && p.day?.events.count == 2)
    }

    @Test func afterLastEventFridayGoesToMonday() {
        let p = Self.file.pick(now: Self.at(6, 17, 0))
        #expect(!p.isToday && p.iso == "2026-11-09" && p.day?.events.first?.title == "Daily")
    }

    @Test func weekendShowsMonday() {
        #expect(Self.file.pick(now: Self.at(7, 9)).iso == "2026-11-09")
        #expect(Self.file.pick(now: Self.at(8, 23)).iso == "2026-11-09")
    }

    @Test func dayOffAndMissingDay() {
        // 10.11 — відпустка без подій: наступний робочий 11.11, якого у файлі немає.
        let p = Self.file.pick(now: Self.at(10, 9))
        #expect(p.iso == "2026-11-11" && p.day == nil)
        // Робочий день без подій у файлі — сьогодні, порожній.
        let empty = CalendarFile(generated_at: nil, days: []).pick(now: Self.at(12, 9))
        #expect(empty.isToday && empty.day == nil)
    }

    @Test func otherNoteIsNotDayOff() {
        // «у дорозі» без подій — звичайний робочий день, лишається сьогодні.
        let f = CalendarFile(generated_at: nil, days: [.init(date: "2026-11-12", note: "у дорозі", events: [])])
        #expect(f.pick(now: Self.at(12, 9)).isToday)
        #expect(CalendarFile.isDayOff(note: "Відпустка до пт") && CalendarFile.isDayOff(note: "свято") && !CalendarFile.isDayOff(note: nil))
    }
}
