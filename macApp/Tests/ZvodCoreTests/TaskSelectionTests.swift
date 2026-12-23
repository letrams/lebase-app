import Testing
import Foundation
@testable import ZvodCore

/// Вибір кількох задач у «Хвостах» і масові дії (`task-sphere-move.md`, MAIN-02c).
@Suite struct TaskSelectionTests {
    let order = ["a", "b", "c", "d", "e"]

    @Test func commandClickToggles() {
        var s = TaskSelection()
        s.click("b", .toggle, order: order)
        s.click("d", .toggle, order: order)
        #expect(s.ordered(order) == ["b", "d"])
        s.click("b", .toggle, order: order)
        #expect(s.ordered(order) == ["d"])
        #expect(s.anchor == "b", "якір — останній ⌘-клік, навіть якщо зняв")
    }

    @Test func shiftClickSelectsRangeFromAnchor() {
        var s = TaskSelection()
        s.click("b", .toggle, order: order)
        s.click("d", .extend, order: order)
        #expect(s.ordered(order) == ["b", "c", "d"])
        s.click("a", .extend, order: order)
        #expect(s.ordered(order) == ["a", "b", "c", "d"], "діапазон угору від того ж якоря, додається")
    }

    @Test func shiftWithoutAnchorSelectsOne() {
        var s = TaskSelection()
        s.click("c", .extend, order: order)
        #expect(s.ordered(order) == ["c"])
        s.click("e", .extend, order: order)
        #expect(s.ordered(order) == ["c", "d", "e"])
    }

    @Test func clearAndPrune() {
        var s = TaskSelection()
        s.click("a", .toggle, order: order)
        s.click("c", .extend, order: order)
        s.prune(to: ["b", "c", "x"])
        #expect(s.ordered(["b", "c", "x"]) == ["b", "c"])
        #expect(s.anchor == nil, "якір зник зі списку")
        s.clear()
        #expect(s.isEmpty && s.count == 0)
    }

    @Test func sphereSearch() {
        let all = [("Робота", "work"), ("Фриланс", "freelance"), ("Блог", "blog"), ("Особисте", "me")]
        func f(_ q: String) -> [String] { SphereSearch.filter(all, query: q, title: \.0, code: \.1).map(\.0) }
        #expect(f("") == ["Робота", "Фриланс", "Блог", "Особисте"])
        #expect(f("фр") == ["Фриланс"])
        #expect(f("ФРИ") == ["Фриланс"], "без регістру")
        #expect(f("blog") == ["Блог"], "за кодом")
        #expect(f("о") == ["Особисте", "Робота", "Блог"], "спершу з початку слова, далі всередині")
        #expect(f("zzz").isEmpty)
    }

    // MARK: Масові правки

    let doc = TasksDocument(text: Fixtures.tasks, now: Fixtures.now)
    let work = TasksSectionKind.project(.work, notMine: false)
    let shop = TasksSectionKind.project(.shop, notMine: false)

    @Test func bulkMoveKeepsFileOrder() throws {
        let src = try #require(doc.section(work))
        // Вибрано знизу вгору — у новій секції все одно в порядку файлу.
        let lines = try TasksEditor.move([src.items[2], src.items[0]], to: shop, in: doc)
        let out = TasksDocument(text: lines.joined(separator: "\n"), now: Fixtures.now)
        #expect(out.section(work)?.openItems.map(\.rawLine) == [src.items[1].rawLine])
        #expect(out.section(shop)?.openItems.suffix(2).map(\.rawLine) == [src.items[0].rawLine, src.items[2].rawLine])
        #expect(lines.count == doc.lines.count, "решта файлу не змінилась")
    }

    @Test func bulkMoveSkipsAlreadyThere() throws {
        let a = try #require(doc.section(work)).items[0]
        let shopItems = try #require(doc.section(shop)).items
        let lines = try TasksEditor.move([a, shopItems[0]], to: shop, in: doc)
        let out = TasksDocument(text: lines.joined(separator: "\n"), now: Fixtures.now)
        #expect(out.section(shop)?.openItems.map(\.rawLine) == [shopItems[0].rawLine, shopItems[1].rawLine, a.rawLine])
    }

    @Test func bulkMoveCarriesSubLines() throws {
        let text = """
        ## Work

        - [ ] Перша (01.11, Slack) <!-- t:t1 -->
          - коментар 02.11: ще
        - [ ] Друга (01.11, аппка)
        - [ ] Третя (01.11, аппка)

        ## Shop / PD

        - [ ] Магазин (30.10, Telegram)
        """
        let d = TasksDocument(text: text, now: Fixtures.now)
        let s = try #require(d.section(work))
        let lines = try TasksEditor.move([s.items[0], s.items[2]], to: shop, in: d)
        #expect(lines == """
        ## Work

        - [ ] Друга (01.11, аппка)

        ## Shop / PD

        - [ ] Магазин (30.10, Telegram)
        - [ ] Перша (01.11, Slack) <!-- t:t1 -->
          - коментар 02.11: ще
        - [ ] Третя (01.11, аппка)
        """.components(separatedBy: "\n"))
    }

    @Test func bulkMoveMissingItemThrows() throws {
        let a = try #require(doc.section(work)).items[0]
        let other = TasksDocument(text: "## Work\n\n- [ ] Інша (01.11, аппка)\n", now: Fixtures.now)
        #expect(throws: (any Error).self) { try TasksEditor.move([a], to: shop, in: other) }
    }

    @Test func bulkComplete() throws {
        let s = try #require(doc.section(work))
        let lines = try TasksEditor.complete([s.items[0], s.items[2]], in: doc, at: Fixtures.now)
        let out = TasksDocument(text: lines.joined(separator: "\n"), now: Fixtures.now)
        #expect(out.section(work)?.openItems.map(\.rawLine) == [s.items[1].rawLine])
        let closed = try #require(out.section(.closed)).items
        #expect(closed.count == 3)
        #expect(closed.contains { $0.rawLine.contains("Slack-бот для ідей") })
        #expect(closed.contains { $0.rawLine.contains("Завести задачу") })
    }
}
