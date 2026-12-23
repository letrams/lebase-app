import Foundation
import Testing
@testable import ZvodCore

struct MacCalendarTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Kyiv")!; return c }
    func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: m))! }

    let work = MacCalendar.CalendarInfo(title: "Робочий", account: "olena@acme.com", kind: .regular)
    let holidays = MacCalendar.CalendarInfo(title: "Свята в Україні", account: "підписка", kind: .subscription)
    let birthdays = MacCalendar.CalendarInfo(title: "Дні народження", account: "Контакти", kind: .birthdays)

    func ev(_ uid: String, _ title: String, _ s: Date, _ e: Date, allDay: Bool = false, cal: MacCalendar.CalendarInfo? = nil,
            mine: Bool = true, attendees: Bool = false, declined: Bool = false) -> MacCalendar.Event {
        .init(uid: uid, title: title, start: s, end: e, allDay: allDay, calendarKey: (cal ?? work).key, mine: mine, hasAttendees: attendees, declined: declined)
    }

    @Test func buildsDaysWithTimesNotesAndSpheres() {
        var cfg = MacCalendar.Config(); cfg.days = 2; cfg.allDayAsNote = true
        cfg.calendars = [.init(key: work.key, enabled: true, sphere: "robota")]
        let events = [
            ev("a", "Daily", at(20, 11), at(20, 11, 15)),
            ev("a", "Daily (дубль з іншого акаунта)", at(20, 11), at(20, 11, 15)),
            ev("b", "Acme sync", at(20, 10, 30), at(20, 11)),
            ev("c", "Відпустка Марти", at(20, 0), at(21, 0), allDay: true),
            ev("d", "Чужий міт", at(20, 15), at(20, 16), mine: false, attendees: true),
            ev("e", "Відхилив", at(20, 16), at(20, 17), attendees: true, declined: true),
            ev("f", "День Гідності", at(21, 0), at(22, 0), allDay: true, cal: holidays),
            ev("g", "Завтра", at(21, 9), at(21, 10)),
        ]
        let f = MacCalendar.file(events: events, calendars: [work, holidays, birthdays], config: cfg, now: at(20, 8), calendar: cal)
        #expect(f.days.map(\.date) == ["2026-11-20", "2026-11-21"])
        #expect(f.days[0].events.map(\.title) == ["Acme sync", "Daily"])
        #expect(f.days[0].events.map(\.time) == ["10:30", "11:00"])
        #expect(f.days[0].events.first?.project == "robota")
        #expect(f.days[0].note == "Відпустка Марти")
        #expect(f.days[1].events.map(\.title) == ["Завтра"])
        #expect(f.days[1].note == nil)   // підписка «Свята» — типово не беремо
        #expect(MacCalendar.count(f) == 3)
    }

    @Test func notOnlyMineAndAllDayAsEvent() {
        var cfg = MacCalendar.Config(); cfg.days = 1; cfg.onlyMine = false; cfg.allDayAsNote = false
        let f = MacCalendar.file(events: [ev("d", "Чужий міт", at(20, 15), at(20, 16), mine: false, attendees: true),
                                          ev("c", "Відпустка", at(20, 0), at(21, 0), allDay: true)],
                                 calendars: [work], config: cfg, now: at(20, 8), calendar: cal)
        #expect(f.days[0].events.map(\.title) == ["Відпустка", "Чужий міт"])
        #expect(f.days[0].events.first?.time == nil)
    }

    @Test func defaultsAndExplicitChoice() {
        var cfg = MacCalendar.Config()
        #expect(cfg.takes(work) && !cfg.takes(holidays) && !cfg.takes(birthdays))
        cfg.calendars = [.init(key: holidays.key, enabled: true), .init(key: work.key, enabled: false)]
        #expect(cfg.takes(holidays) && !cfg.takes(work))
    }

    @Test func configDecodesDefaultsFromOldFile() throws {
        let c = try JSONDecoder().decode(LebaseConfig.self, from: Data(#"{"spheres": [], "sources": [], "modules": [], "calendar": {"days": 14}}"#.utf8))
        #expect(c.calendar?.days == 14 && c.calendar?.enabled == true && c.calendar?.onlyMine == true)
        let none = try JSONDecoder().decode(LebaseConfig.self, from: Data(#"{"spheres": [], "sources": [], "modules": []}"#.utf8))
        #expect(none.calendar == nil)
    }

    @Test func todayAndMeetingMatch() throws {
        var cfg = MacCalendar.Config(); cfg.days = 2
        let f = MacCalendar.file(events: [ev("a", "Acme sync", at(20, 10), at(20, 11)), ev("b", "Завтра", at(21, 9), at(21, 10))],
                                 calendars: [work], config: cfg, now: at(20, 8), calendar: cal)
        let today = MacCalendar.today(f, now: at(20, 8))
        #expect(today.map(\.title) == ["Acme sync"])
        #expect(MacCalendar.matches(today[0], meetingTitle: "acme sync — висновки", meetingDate: "2026-11-20", day: "2026-11-20"))
        #expect(!MacCalendar.matches(today[0], meetingTitle: "Acme sync", meetingDate: "2026-11-19", day: "2026-11-20"))
        #expect(MacCalendar.today(nil).isEmpty)
    }

    @Test func zvodkaSkillReadsMacCalendar() {
        #expect(ZvodkaSkill.text.contains(MacCalendar.zvodkaPath))
        #expect(ZvodkaSkill.version >= 4)
    }
}
