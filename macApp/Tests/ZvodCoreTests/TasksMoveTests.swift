import Testing
import Foundation
@testable import ZvodCore

/// Перенести задачу в іншу сферу (`task-sphere-move.md`, MAIN-02b/02c).
@Suite struct TasksMoveTests {
    let doc = TasksDocument(text: Fixtures.tasks, now: Fixtures.now)
    let work = TasksSectionKind.project(.work, notMine: false)
    let shop = TasksSectionKind.project(.shop, notMine: false)

    @Test func movesToEndOfOpenPart() throws {
        let src = try #require(doc.section(work))
        let item = src.items[1]
        let lines = try TasksEditor.move(item, to: shop, in: doc)
        let out = TasksDocument(text: lines.joined(separator: "\n"), now: Fixtures.now)
        #expect(out.section(work)?.openItems.map(\.rawLine) == [src.items[0].rawLine, src.items[2].rawLine])
        let shop = try #require(out.section(shop))
        #expect(shop.openItems.last?.rawLine == item.rawLine, "у кінець секції, джерело і коментар — як були")
        #expect(shop.openItems.count == 3)
        #expect(lines.count == doc.lines.count)
        let h = try #require(lines.firstIndex(of: "## AI агенту"))
        #expect(lines[h - 1] == "" && lines[h - 2] == item.rawLine, "порожній рядок перед наступною секцією лишився")
    }

    @Test func carriesSubLinesAndThreadMark() throws {
        let text = """
        ## Work

        - [ ] Перша (01.11, Slack) <!-- t:2026-11-01-persha -->
          продовження першої
          - коментар 02.11: ще
        - [ ] Друга (01.11, аппка)

        ## Shop / PD

        - [ ] Магазин (30.10, Telegram)

        ## Закрито

        - [x] 2026-10-28 — Стара
        """
        let d = TasksDocument(text: text, now: Fixtures.now)
        let item = try #require(d.section(work)).items[0]
        let lines = try TasksEditor.move(item, to: shop, in: d)
        #expect(lines == """
        ## Work

        - [ ] Друга (01.11, аппка)

        ## Shop / PD

        - [ ] Магазин (30.10, Telegram)
        - [ ] Перша (01.11, Slack) <!-- t:2026-11-01-persha -->
          продовження першої
          - коментар 02.11: ще

        ## Закрито

        - [x] 2026-10-28 — Стара
        """.components(separatedBy: "\n"))
        let out = TasksDocument(text: lines.joined(separator: "\n"), now: Fixtures.now)
        #expect(out.section(shop)?.openItems.last?.threadId == "2026-11-01-persha")
    }

    @Test func intoLastSectionBeforeClosed() throws {
        let item = try #require(doc.section(work)).items[0]
        let lines = try TasksEditor.move(item, to: .ai, in: doc)
        let c = try #require(lines.firstIndex(of: "## Закрито"))
        #expect(lines[c - 2] == item.rawLine && lines[c - 1] == "", "перед «Закрито», не в ньому")
        let out = TasksDocument(text: lines.joined(separator: "\n"), now: Fixtures.now)
        #expect(out.section(.closed)?.items.count == 1)
    }

    @Test func missingSectionIsCreatedBeforeClosed() throws {
        let item = try #require(doc.section(shop)).items[1]
        let lines = try TasksEditor.move(item, to: .project(.sidekick, notMine: false), in: doc)
        let h = try #require(lines.firstIndex(of: "## sidekick"))
        #expect(lines[h + 1] == "" && lines[h + 2] == item.rawLine && lines[h + 3] == "" && lines[h + 4] == "## Закрито")
        #expect(!lines[..<h].contains(item.rawLine))
    }

    @Test func emptiedSectionKeepsSingleBlank() throws {
        let text = "## Work\n\n- [ ] Одна (01.11, аппка)\n\n## AI агенту\n\n- [ ] AI (01.11, аппка)\n"
        let d = TasksDocument(text: text, now: Fixtures.now)
        let item = try #require(d.section(work)).items[0]
        let lines = try TasksEditor.move(item, to: .ai, in: d)
        #expect(lines.joined(separator: "\n") == "## Work\n\n## AI агенту\n\n- [ ] AI (01.11, аппка)\n- [ ] Одна (01.11, аппка)\n")
    }

    @Test func sameSectionAndClosedAreNoOp() throws {
        let item = try #require(doc.section(work)).items[0]
        #expect(try TasksEditor.move(item, to: work, in: doc) == doc.lines)
        let done = try #require(doc.section(.closed)).items[0]
        #expect(try TasksEditor.move(done, to: work, in: doc) == doc.lines)
    }

    @Test func roundTripRestoresFile() throws {
        let item = try #require(doc.section(shop)).items[1]
        let moved = try TasksEditor.move(item, to: work, in: doc)
        let d2 = TasksDocument(text: moved.joined(separator: "\n"), now: Fixtures.now)
        let back = try #require(d2.section(work)?.items.last)
        let again = try TasksEditor.move(back, to: shop, in: d2)
        #expect(again == doc.lines, "остання в секції туди й назад — файл байт у байт")
    }

    @Test func zvodkaSourceAndRule() {
        #expect(TaskLineParts.parse("Рахунок (02.11, Telegram Acme)").collectedSource == "Telegram Acme")
        #expect(TaskLineParts.parse("Нова (02.11, аппка)").collectedSource == nil)
        #expect(TaskLineParts.parse("З міту (02.11, аппка, міт 2026-11-02-x)").collectedSource == nil)
        #expect(TaskLineParts.parse("Нотатка (02.11, inbox)").collectedSource == nil)
        #expect(TaskLineParts.parse("Без джерела").collectedSource == nil)
        let rule = ZvodkaRuns.sphereRule(source: "Telegram Acme", sphereTitle: "Фриланс", code: "freelance")
        #expect(rule == "Нове з «Telegram Acme» класти у сферу «Фриланс» (freelance)")
        #expect(ZvodkaRuns.hasSphereRule(source: "Telegram Acme", in: [rule]))
        #expect(!ZvodkaRuns.hasSphereRule(source: "Slack", in: [rule]))
    }

    @Test func staleTails() {
        // Fixtures.now — 01.11.2026
        let d = TasksDocument(text: """
        ## Work

        - [ ] Стара (20.09, Slack)
        - [ ] Стара, але з рухом (20.09, Slack) — коментар 25.10: ще чекаю
        - [ ] Свіжа (20.10, Slack)
        - [ ] Без дати (Slack)
        - [ ] Минулого року (15.12, Slack)
        """, now: Fixtures.now)
        #expect(d.openItems.map { $0.isStale(now: Fixtures.now) } == [true, false, false, false, true])
    }

    @Test func threadProjectFollowsTask() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("move-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try Threads.save(TaskThread(id: "t1", task: "Задача", project: "work", session: "s"), lebase: root)
        #expect(try Threads.setProject("shop", id: "t1", lebase: root))
        #expect(Threads.load(id: "t1", lebase: root)?.project == "shop")
        #expect(Threads.load(id: "t1", lebase: root)?.session == "s")
        #expect(try !Threads.setProject("shop", id: "t1", lebase: root), "та сама сфера — без запису")
        #expect(try !Threads.setProject("x", id: "немає", lebase: root))
    }
}
