import Foundation
import Testing
@testable import ZvodCore

struct TaskFromHumanTests {
    @Test func taskBlockFromThread() {
        let r = TaskProposal.split("Ось що вийшло.\n\n```task\n- [ ] Скинути Андрію рахунок до пт #фриланс\n```\n")
        #expect(r.body == "Ось що вийшло." && r.tasks == ["Скинути Андрію рахунок до пт #фриланс"])
        #expect(TaskProposal.split("без блоку").tasks.isEmpty)
        #expect(TaskProposal.split("```task\nперше\nдруге\n```").tasks == ["перше", "друге"])
        #expect(TaskProposal.split("```task\n1\n2\n3\n4\n5\n6\n```").tasks.count == TaskProposal.maxTasks)
        #expect(TaskProposal.split("```task\n\n```").tasks.isEmpty)
    }

    func doc(_ lines: [String], now: Date) -> TasksDocument {
        TasksDocument(text: (["## Робота"] + lines).joined(separator: "\n"), now: now)
    }

    @Test func freshTasksAreThoseAdviceHasNotSeen() {
        let cal = Calendar.local
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12))!
        let d = doc(["- [ ] Стара оцінена задача з поради (10.11, аппка)", "- [ ] Нова сьогоднішня задача (20.11, аппка)", "- [ ] Давня неоцінена (01.11, slack)"], now: now)
        let pr = PriorityFile(generated_at: "2026-11-19T09:00:00+02:00", items: [.init(task: "Стара оцінена задача з поради", project: "work")])
        let ranks = pr.ranks(for: d.items)
        let fresh = pr.fresh(d.items, ranks: ranks, now: now, calendar: cal)
        #expect(fresh.count == 1 && d.items.first { fresh.contains($0.id) }?.text == "Нова сьогоднішня задача")
    }

    @Test func deadlineDayNotice() {
        let cal = Calendar.local
        let morning = cal.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 8))!
        let noon = cal.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12))!
        let d = doc(["- [ ] Здати звіт до 20.11 (18.11, аппка)", "- [ ] Інше до 25.11 (18.11, аппка)"], now: noon)
        #expect(DeadlineNotice.due(d.items, sent: [:], now: morning, calendar: cal).isEmpty, "до 9:00 — мовчимо")
        let due = DeadlineNotice.due(d.items, sent: [:], now: noon, calendar: cal)
        #expect(due.map(\.text) == ["Здати звіт до 20.11"])
        let sent = DeadlineNotice.mark(due, in: ["стара": "2026-11-01"], now: noon)
        #expect(DeadlineNotice.due(d.items, sent: sent, now: noon, calendar: cal).isEmpty && sent["стара"] == nil)
        #expect(DeadlineNotice.text(due).title == "Сьогодні дедлайн")
    }
}
