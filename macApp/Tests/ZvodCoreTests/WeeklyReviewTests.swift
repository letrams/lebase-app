import Foundation
import Testing
@testable import ZvodCore

struct WeeklyReviewTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Kyiv")!; return c }
    func at(_ d: Int, _ h: Int, _ m: Int = 0) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h, minute: m))! }

    // 20.11.2026 — пʼятниця.
    @Test func slotAndDue() {
        let s = WeeklyReview.Settings()
        #expect(WeeklyReview.slot(s, now: at(18, 9), calendar: cal) == at(20, 16))
        #expect(!WeeklyReview.due(s, state: .init(), now: at(20, 15), calendar: cal))
        #expect(WeeklyReview.due(s, state: .init(), now: at(20, 16, 5), calendar: cal))
        #expect(WeeklyReview.due(s, state: .init(), now: at(22, 10), calendar: cal))   // неділя — ще той самий тиждень
        var st = WeeklyReview.State(); st.lastDone = at(20, 17)
        #expect(!WeeklyReview.due(s, state: st, now: at(21, 10), calendar: cal))
        #expect(!WeeklyReview.due(s, state: st, now: at(23, 10), calendar: cal))       // новий тиждень, ще не пт
        st.laterUntil = at(20, 19); st.lastDone = nil
        #expect(!WeeklyReview.due(s, state: st, now: at(20, 18), calendar: cal))
        #expect(WeeklyReview.due(s, state: st, now: at(20, 20), calendar: cal))
    }

    @Test func evidenceTwoHoursBeforeOnce() {
        let s = WeeklyReview.Settings()
        #expect(!WeeklyReview.evidenceDue(s, state: .init(), now: at(20, 13), calendar: cal))
        #expect(WeeklyReview.evidenceDue(s, state: .init(), now: at(20, 14, 10), calendar: cal))
        var st = WeeklyReview.State(); st.evidenceAskedAt = at(20, 14, 10)
        #expect(!WeeklyReview.evidenceDue(s, state: st, now: at(20, 15), calendar: cal))
    }

    @Test func buildsDoneWithEvidenceAndStale() throws {
        let doc = TasksDocument(text: """
        # Задачі

        ## Робота

        - [ ] Оновити доступи для нового дизайнера DES-41 (01.11, Slack)
        - [ ] Відповісти клієнту про логотип (02.11, Telegram)
        - [ ] Скласти план навчання для джуна (01.11, аппка)
        - [ ] Свіжа задача (19.11, аппка)
        - [ ] Стара, але з коментарем (01.11, аппка) — коментар 18.11: рухаю

        ## AI агенту

        - [ ] Стара задача агенту (01.11, аппка)

        ## Закрито
        """, now: at(20, 16))
        let jira = try JSONDecoder().decode(JiraDump.self, from: Data(#"""
        {"site": "x", "jql": "", "issues": [{"key": "DES-41", "status": "Done", "status_cat": "Done", "resolved": "2026-11-14"}]}
        """#.utf8)).issues
        let ev = WeeklyReview.EvidenceFile(done: [.init(task: "Відповісти клієнту про логотип", evidence: "ти відповів у Telegram 12.11")])
        var st = WeeklyReview.State()
        let r = WeeklyReview.build(items: doc.sections.flatMap(\.items), jira: Dictionary(uniqueKeysWithValues: jira.map { ($0.key, $0) }),
                                   evidence: ev, state: st, now: at(20, 16), calendar: cal)
        #expect(r.done.map(\.evidence) == ["Jira DES-41 — Done 14.11", "ти відповів у Telegram 12.11"])
        #expect(r.stale.map(\.item.text) == ["Скласти план навчання для джуна"])
        #expect(r.stale.first?.days == 19)
        st.snoozed[PriorityFile.normalize("Скласти план навчання для джуна")] = at(30, 0)
        let snoozed = WeeklyReview.build(items: doc.sections.flatMap(\.items), jira: [:], evidence: nil, state: st, now: at(20, 16), calendar: cal)
        #expect(snoozed.done.isEmpty && snoozed.stale.count == 2)   // без доказів обидві — «без руху»; відкладена зникла
        #expect(!snoozed.stale.contains { $0.item.text.hasPrefix("Скласти план") })
    }

    @Test func jiraKeys() {
        #expect(WeeklyReview.jiraKeys(in: "Глянути WEB-2041 і SHOP-512, не abc-1") == ["WEB-2041", "SHOP-512"])
    }

    @Test func saveDropsOldSnoozes() {
        let b = FileManager.default.temporaryDirectory.appendingPathComponent("review-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)
        var s = WeeklyReview.State()
        s.snoozed = ["a": Date(timeIntervalSince1970: 100), "b": Date(timeIntervalSince1970: 10_000)]
        s.lastDone = Date(timeIntervalSince1970: 50)
        WeeklyReview.save(s, lebase: b, now: Date(timeIntervalSince1970: 1000))
        let r = WeeklyReview.load(lebase: b)
        #expect(Array(r.snoozed.keys) == ["b"])
        #expect(r.lastDone == Date(timeIntervalSince1970: 50))
    }

    @Test func promptReadOnly() {
        let p = WeeklyReview.evidencePrompt(tasks: ["Задача"])
        #expect(p.contains(WeeklyReview.evidencePath) && p.contains("нічого не змінюй"))
    }

    @Test func applyClosesHandsOffAndGivesToAgentInOneEdit() throws {
        let doc = TasksDocument(text: """
        # Задачі

        ## Робота

        - [ ] Перша (01.11, аппка)
        - [ ] Друга (02.11, аппка)
        - [ ] Третя (03.11, аппка)
        - [ ] Четверта (04.11, аппка)

        ## AI агенту

        ## Закрито
        """, now: at(20, 16))
        let items = doc.sections.flatMap(\.items).filter(\.isOpen)
        let lines = try WeeklyReview.apply([(items[0], .close), (items[1], .handOff), (items[2], .agent), (items[3], .snooze)],
                                           to: doc, now: at(20, 16))
        let out = TasksDocument(text: lines.joined(separator: "\n"), now: at(20, 16))
        let open = out.sections.flatMap(\.items).filter(\.isOpen)
        #expect(open.first { $0.text == "Четверта" }?.project != nil)                     // відкладена лишилась на місці
        #expect(open.first { $0.text == "Третя" }?.isAI == true)
        #expect(open.first { $0.text == "Друга" }?.isNotMine == true)
        #expect(!open.contains { $0.text == "Перша" })
        #expect(lines.contains { $0.hasPrefix("- [x] 2026-11-20") && $0.contains("Перша") })
    }
}
