import Foundation
import Testing
@testable import ZvodCore

@Suite struct CommitTitleTests {
    private func c(_ subject: String, _ files: [String] = []) -> GitCommit {
        GitCommit(sha: "abc", short: "abc", date: Date(), subject: subject, files: files)
    }

    @Test func tails() {
        #expect(c("хвости: закрито 2, +1").title == "2 галочки, 1 нова задача")
        #expect(c("хвости: закрито 1").title == "1 галочка")
        #expect(c("хвости: +5").title == "5 нових задач")
        #expect(c("хвости: треди +2, закрито 1, AI агенту +1, inbox +3").title == "2 повідомлення у тредах, 1 галочка, 1 задача агенту, 3 нотатки")
        #expect(c("хвости 08.11: порядок від агента").title == "Порада агента: порядок хвостів")
    }

    @Test func otherAppMessages() {
        #expect(c("міти: action items 3").title == "Міти: 3 action items")
        #expect(c("inbox: розібрано 4").title == "Inbox: розібрано 4 нотатки")
        #expect(c("inbox 08.11: розібрано агентом").title == "Inbox розібрав агент")
        #expect(c("збір: розібрано 5").title == "Збір: розібрано 5 знахідок")
        #expect(c("тред «сайт Acme»: 2 повідомл.").title == "Тред «сайт Acme»: 2 повідомлення")
        #expect(c("тред «сайт Acme»: відповідь агента").title == "Тред «сайт Acme»: відповідь агента")
        #expect(c("агент 08.11: перевір CI").title == "Агент: перевір CI")
        #expect(c("налаштування: сфери і джерела").title == "Налаштування: сфери і джерела")
        #expect(c("Revert \"хвости: закрито 2\"").title == "Відкат: 2 галочки")
    }

    @Test func zvodkaFromFiles() {
        #expect(c("зводка 08.11 (аппка)", ["tasks.md", "meetings/2026-11-08-a.md", "meetings/2026-11-08-b.md", ".lebase/calendar.json"]).title
                == "Збір: хвости, 2 міти, календар")
        #expect(c("зводка 08.11").title == "Збір")
        #expect(c("зводка 08.11 (аппка, вручну)", ["tasks.md"]).title == "Збір вручну: хвости")
        #expect(c("зводка 08.11 вручну: 2 хвости").title == "Збір вручну")
        #expect(c("зводка 08.11 (аппка, розклад)", ["tasks.md"]).title == "Збір: хвости")
        // «вручну» в описі після двокрапки — не про запуск
        #expect(c("зводка 08.11: додано вручну кинуте").origin == .schedule)
    }

    @Test func zvodkaTrigger() {
        let d = ISO8601DateFormatter().date(from: "2026-11-08T08:00:00Z")!
        #expect(GitCommit.zvodkaMessage(date: d, trigger: .manual) == "зводка 08.11 (аппка, вручну)")
        #expect(c(GitCommit.zvodkaMessage(date: d, trigger: .manual)).origin == .me)
        #expect(c(GitCommit.zvodkaMessage(date: d, trigger: .schedule)).origin == .schedule)
    }

    @Test func origin() {
        #expect(c("зводка 08.11").origin == .schedule)
        #expect(GitCommit.Origin.schedule.rawValue == "розклад")
        #expect(c("агент 08.11: x").origin == .agent)
        #expect(c("тред «x»: відповідь агента").origin == .agent)
        #expect(c("inbox 08.11: розібрано агентом").origin == .agent)
        #expect(c("модуль x: зміна від агента").origin == .agent)
        #expect(c("inbox: розібрано 4").origin == .me)
        #expect(c("хвости: закрито 2, +1").origin == .me)
        #expect(c("Revert \"агент 08.11: x\"").origin == .me)
    }
}
