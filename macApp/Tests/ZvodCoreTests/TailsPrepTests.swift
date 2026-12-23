import Foundation
import Testing
@testable import ZvodCore

struct TailsPrepTests {
    let doc = TasksDocument(text: """
    # Задачі

    ## Робота

    - [ ] Відповісти Андрію про дату релізу 2.4 (19.11, Slack)
    - [ ] Рахунок Acme за жовтень (18.11, Gmail)
    - [ ] Оцінка PORT-214: кеш каталогу (17.11, Jira)

    ## Закрито
    """)
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Kyiv")!; return c }
    func at(_ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: h, minute: m))! }

    var picks: [TailsNow.Pick] {
        let p = PriorityFile(items: [
            .init(task: "Відповісти Андрію про дату релізу 2.4", can: ["draft"]),
            .init(task: "Рахунок Acme за жовтень", can: []),
            .init(task: "Оцінка PORT-214: кеш каталогу", can: ["estimate"]),
        ])
        return p.now(for: doc.sections.flatMap(\.items))
    }

    @Test func windows() {
        let starts = [at(10, 30)]
        #expect(TailsPrep.inWindow(.meetings, now: at(10, 45), meetingStarts: starts, calendar: cal))
        #expect(!TailsPrep.inWindow(.meetings, now: at(11, 30), meetingStarts: starts, calendar: cal))
        #expect(TailsPrep.inWindow(.night, now: at(3), meetingStarts: [], calendar: cal))
        #expect(!TailsPrep.inWindow(.night, now: at(9), meetingStarts: [], calendar: cal))
        #expect(TailsPrep.inWindow(.any, now: at(15), meetingStarts: [], calendar: cal))
    }

    @Test func meetingStartsFromCalendar() throws {
        let json = #"{"days": [{"date": "2026-11-20", "events": [{"time": "10:30", "title": "Acme"}, {"title": "без часу"}]}]}"#
        let f = try JSONDecoder().decode(CalendarFile.self, from: Data(json.utf8))
        #expect(TailsPrep.meetingStarts(f, now: at(9), calendar: cal) == [at(10, 30)])
    }

    @Test func limitAndBudget() {
        var s = TailsPrep.State()
        var set = TailsPrep.Settings(); set.limit = 3; set.when = .any
        #expect(TailsPrep.allowed(set, state: s, apiKey: true, now: at(12), meetingStarts: [], calendar: cal))
        s.entries = (0..<3).map { .init(thread: "t\($0)", task: "x", at: at(9), costUSD: 0.1) }
        #expect(!TailsPrep.allowed(set, state: s, apiKey: false, now: at(12), meetingStarts: [], calendar: cal))   // 3 на день
        s.entries = [.init(thread: "t", task: "x", at: at(9), costUSD: 1.2)]
        #expect(!TailsPrep.allowed(set, state: s, apiKey: true, now: at(12), meetingStarts: [], calendar: cal))    // бюджет
        #expect(TailsPrep.allowed(set, state: s, apiKey: false, now: at(12), meetingStarts: [], calendar: cal))    // підписка — без бюджету
        set.limit = 0
        #expect(!TailsPrep.allowed(set, state: TailsPrep.State(), apiKey: false, now: at(12), meetingStarts: [], calendar: cal))
    }

    @Test func nextSkipsBusyMineDismissedAndRecent() {
        let first = picks[0].item
        var s = TailsPrep.State()
        #expect(TailsPrep.next(picks: picks, state: s, info: { _ in .init() }, now: at(12))?.item.text == first.text)
        // без can — пропускаємо; тред зайнятий чи людина пише — теж
        #expect(TailsPrep.next(picks: picks, state: s, info: { $0.text == first.text ? .init(busy: true) : .init() }, now: at(12))?.item.text.hasPrefix("Оцінка") == true)
        #expect(TailsPrep.next(picks: picks, state: s, info: { $0.text == first.text ? .init(mineRecently: true) : .init() }, now: at(12))?.assist.id == "estimate")
        s.dismissed[PriorityFile.normalize(first.text)] = first.rawLine
        #expect(TailsPrep.next(picks: picks, state: s, info: { _ in .init() }, now: at(12))?.item.text.hasPrefix("Оцінка") == true)
        s.dismissed = [:]
        s.entries = [.init(thread: "t", task: first.text, at: at(9))]
        #expect(TailsPrep.next(picks: picks, state: s, info: { _ in .init() }, now: at(12))?.item.text.hasPrefix("Оцінка") == true)
    }

    @Test func saveKeepsFirstRunAndRoundTrips() {
        let b = FileManager.default.temporaryDirectory.appendingPathComponent("prep-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)
        let fr = FirstRun.initial(hasHistory: false, now: Date(timeIntervalSince1970: 1_800_000_000))
        FirstRun.save(fr, lebase: b)
        var s = TailsPrep.State()
        s.entries = [.init(thread: "t", task: "x", at: Date(timeIntervalSince1970: 1_800_000_000 + 10))]
        TailsPrep.save(s, lebase: b, now: Date(timeIntervalSince1970: 1_800_000_000 + 20))
        #expect(TailsPrep.load(lebase: b) == s)
        #expect(FirstRun.load(lebase: b) == fr)
        TailsPrep.save(s, lebase: b, now: Date(timeIntervalSince1970: 1_800_000_000 + 15 * 86400))
        #expect(TailsPrep.load(lebase: b).entries.isEmpty)   // старші 14 днів — геть
    }

    @Test func promptAsksForSummaryAndNoExternal() {
        let p = TailsPrep.prompt(.draft)
        #expect(p.contains("Що зробив і на що спирався"))
        #expect(p.contains("external"))
    }
}
