import Testing
import Foundation
@testable import ZvodCore

@Suite struct TasksParserTests {
    let doc = TasksDocument(text: Fixtures.tasks, now: Fixtures.now)

    @Test func sections() {
        #expect(doc.sections.map(\.title) == ["Work", "Work — в циклі, не моє", "Shop / PD", "AI агенту", "Закрито"])
        #expect(doc.sections.map(\.kind) == [
            .project(.work, notMine: false), .project(.work, notMine: true),
            .project(.shop, notMine: false), .ai, .closed,
        ])
    }

    @Test func roundTrip() {
        #expect(doc.text == Fixtures.tasks)
    }

    @Test func openItemsAndParts() throws {
        let sc = try #require(doc.section(.project(.work, notMine: false)))
        #expect(sc.openItems.count == 3)
        let item = sc.items[1]
        #expect(item.text == "WEB-101: оновити сторінку профілю — на мені, досі To Do; Остап: «блокує реліз»")
        #expect(item.parts.source == "13.10, DM Остап")
        #expect(item.parts.comments == ["01.11: чекаю доступи від Олега"])
        #expect(item.parts.aiNotes.isEmpty)
        #expect(sc.items[2].parts.source == "26.10 PM+TL")
        #expect(sc.items[2].parts.comments == ["28.10: погодили"])
    }

    @Test func notMineIsNote() throws {
        let s = try #require(doc.section(.project(.work, notMine: true)))
        #expect(s.items.count == 1)
        #expect(s.items[0].kind == .note)
        #expect(s.items[0].isNotMine)
        #expect(s.items[0].deadline == nil)
        #expect(doc.myOpenItems.count == 6)
    }

    @Test func aiSection() throws {
        let ai = try #require(doc.section(.ai))
        #expect(ai.openItems.count == 1)
        #expect(ai.items[0].isAI)
        #expect(ai.items[0].parts.source == "01.11, Quick-панель")
        #expect(ai.items[0].parts.aiNotes == ["01.11: чернетка готова"])
        #expect(ai.items[0].text == "shop-dev: оновити залежності")
    }

    @Test func closed() throws {
        let c = try #require(doc.section(.closed))
        #expect(c.items[0].kind == .done)
        #expect(c.items[0].closedDate == "2026-10-28")
        #expect(c.items[0].text == "Стара задача (галочка в артефакті 11:38)")
        #expect(c.items[0].parts.source == nil)
    }

    @Test func deadlines() throws {
        let sc = try #require(doc.section(.project(.work, notMine: false)))
        #expect(sc.items[0].deadline?.label == "пн")
        let monday = try #require(sc.items[0].deadline?.date)
        #expect(Calendar.local.component(.weekday, from: monday) == 2)
        #expect(DateFormats.isoDay.string(from: monday) == "2026-11-02")
        #expect(sc.items[1].deadline == nil)
        let shop = try #require(doc.section(.project(.shop, notMine: false)))
        #expect(shop.items[0].deadline?.label == "3.11")
        #expect(shop.items[0].deadline?.date.map(DateFormats.isoDay.string) == "2026-11-03")
        #expect(shop.items[1].deadline == nil, "«з 23.11» — не дедлайн")
    }
}

@Suite struct DeadlineDetectorTests {
    func d(_ s: String) -> DeadlineHint? { DeadlineDetector.detect(in: s, now: Fixtures.now) }

    @Test func phrases() {
        #expect(d("Новий Atlas для Олі — до кінця року")?.label == "до кінця року")
        #expect(d("Новий Atlas для Олі — до кінця року")?.date.map(DateFormats.isoDay.string) == "2026-12-31")
        #expect(d("залити, обіцяв протягом години")?.label == "сьогодні")
        #expect(d("відповісти завтра")?.label == "завтра")
        #expect(d("до 31.10 зробити")?.label == "31.10")
        #expect(d("до 31.10 зробити")?.isOverdue == true)
        #expect(d("до пт")?.label == "пт")
    }

    @Test func noFalsePositives() {
        #expect(d("Ігор у відпустці 22–24.10, з пн 27.10") == nil)
        #expect(d("Відповісти Olena K: заводити задачу на звіт") == nil)
        #expect(d("версія від 23.10") == nil)
    }

    @Test func dateYearRollover() {
        #expect(d("до 15.01")?.date.map(DateFormats.isoDay.string) == "2027-01-15")
    }
}

@Suite struct SourceDateTests {
    @Test func parsesSourceDateWithYearRollover() {
        let doc = TasksDocument(text: "## Work\n\n- [ ] а (30.10, Slack DM Максим)\n- [ ] б (15.12, Daily)\n- [ ] в (без дати)\n", now: Fixtures.now)
        let items = doc.openItems
        let f = DateFormats.isoDay
        #expect(items[0].sourceDate(now: Fixtures.now).map(f.string) == "2026-10-30")
        #expect(items[1].sourceDate(now: Fixtures.now).map(f.string) == "2025-12-15")   // 15.12 ще не настало → торік
        #expect(items[2].sourceDate(now: Fixtures.now) == nil)
    }
}

@Suite struct WaitingDetectorTests {
    @Test func cases() {
        #expect(WaitingDetector.detect(in: "Чекнути по звіту — Максим нагадав у DM") == "Максим")
        #expect(WaitingDetector.detect(in: "оновити конфіг — обіцяв Максиму Коваленку в пн") == "Максим")
        #expect(WaitingDetector.detect(in: "api.example.md - чекаємо документацію від Олени") == "Олена")
        #expect(WaitingDetector.detect(in: "Відповісти Левчуку в #infra") == "Левчук")
        #expect(WaitingDetector.detect(in: "Маші надіслати задачі — SHOP-120") == "Маша")
        #expect(WaitingDetector.detect(in: "Сходити до Олі (HR), позакривати питання") == nil)
    }
}
