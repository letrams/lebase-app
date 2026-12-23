import Testing
import Foundation
@testable import ZvodCore

@Suite struct TasksEditorTests {
    let doc = TasksDocument(text: Fixtures.tasks, now: Fixtures.now)

    @Test func complete() throws {
        let item = try #require(doc.section(.project(.work, notMine: false))).items[0]
        let lines = try TasksEditor.complete(item, in: doc, at: Fixtures.now)
        let out = TasksDocument(text: lines.joined(separator: "\n"), now: Fixtures.now)
        #expect(out.section(.project(.work, notMine: false))?.openItems.count == 2)
        let closed = try #require(out.section(.closed))
        #expect(closed.items.count == 2)
        #expect(closed.items[0].rawLine == "- [x] 2026-11-01 — Завести задачу: оновити конфіг скрізь (на стенді після збірки не запустилась черга) — обіцяв Максиму в пн (30.10, Slack DM Maksym K.) (галочка в аппці 14:02)")
        #expect(closed.items[1].closedDate == "2026-10-28")
        #expect(lines.count == doc.lines.count, "рядок переїхав, кількість не змінилась")
    }

    @Test func completeStaleIndexFindsByText() throws {
        let item = try #require(doc.section(.ai)).items[0]
        let shifted = TasksDocument(text: "# новий рядок\n" + Fixtures.tasks, now: Fixtures.now)
        let lines = try TasksEditor.complete(item, in: shifted, at: Fixtures.now)
        #expect(!lines.contains(item.rawLine))
    }

    @Test func completeMissingThrows() throws {
        let item = try #require(doc.section(.ai)).items[0]
        let other = TasksDocument(text: "## AI агенту\n\n- [ ] інше\n", now: Fixtures.now)
        #expect(throws: TasksEditError.self) { try TasksEditor.complete(item, in: other, at: Fixtures.now) }
    }

    /// Галочка двічі (відкладена під час запуску агента і ще раз) — друга не помилка і нічого не міняє (10.11).
    @Test func completeTwiceIsNoop() throws {
        let item = try #require(doc.section(.project(.work, notMine: false))).items[0]
        let once = try TasksEditor.complete(item, in: doc, at: Fixtures.now)
        let again = try TasksEditor.complete(item, in: TasksDocument(text: once.joined(separator: "\n"), now: Fixtures.now), at: Fixtures.now)
        #expect(again == once)
    }

    @Test func addToExistingSection() throws {
        let lines = TasksEditor.add("Нова задача", to: .project(.work, notMine: false), in: doc, at: Fixtures.now)
        let i = try #require(lines.firstIndex(of: "- [ ] Нова задача (01.11, аппка)"))
        let h = try #require(lines.firstIndex(of: "## Work"))
        #expect(i == h + 2, "нова задача — перша в секції, після порожнього рядка за заголовком")
        #expect(lines[i + 1] == doc.lines[h + 2], "колишня перша задача посунулась на рядок нижче")
        #expect(lines.count == doc.lines.count + 1)
    }

    @Test func addCreatesSectionBeforeClosed() throws {
        let lines = TasksEditor.add("Запустити sidekick", to: .project(.sidekick, notMine: false), in: doc, at: Fixtures.now)
        let h = try #require(lines.firstIndex(of: "## sidekick"))
        #expect(lines[h - 1] == "")
        #expect(lines[h + 1] == "")
        #expect(lines[h + 2] == "- [ ] Запустити sidekick (01.11, аппка)")
        #expect(lines[h + 3] == "")
        #expect(lines[h + 4] == "## Закрито")
    }

    @Test func addToAISectionAfterParagraph() throws {
        let lines = TasksEditor.add("Підготуй план", to: .ai, source: "Quick-панель, shop", in: doc, at: Fixtures.now)
        let i = try #require(lines.firstIndex(of: "- [ ] Підготуй план (01.11, Quick-панель, shop)"))
        #expect(lines[i + 1].hasPrefix("- [ ] shop-dev"), "перед першим пунктом")
        #expect(lines[i - 1] == "", "вступний абзац секції лишився зверху")
        #expect(lines[i - 2] == "Задачі, які я віддаю Claude.")
    }

    @Test func comment() throws {
        let item = try #require(doc.section(.project(.shop, notMine: false))).items[0]
        let lines = try TasksEditor.comment("перенесли на чт", on: item, in: doc, at: Fixtures.now)
        let out = TasksDocument(text: lines.joined(separator: "\n"), now: Fixtures.now)
        let updated = try #require(out.section(.project(.shop, notMine: false))).items[0]
        #expect(updated.parts.comments == ["01.11: перенесли на чт"])
        #expect(updated.parts.source == "30.10, Telegram Acme")
    }
}

@Suite struct SingleLineTests {
    @Test func multilinePasteBecomesOneLine() {
        let pasted = """
        Я відкрив два PR. Перевірки ще йдуть.

        - backend: https://x/pull/12 (лінтер)
        - frontend: https://x/pull/13

        Що змінилось:
        - Lint і тести: додав у pull_request.
        * Docker: лише збирає образ.
        1. e2e не буде.
        """
        #expect(TasksEditor.singleLine(pasted) == "Я відкрив два PR. Перевірки ще йдуть.; backend: https://x/pull/12 (лінтер); frontend: https://x/pull/13; Що змінилось: Lint і тести: додав у pull_request.; Docker: лише збирає образ.; e2e не буде.")
        #expect(TasksEditor.singleLine("  просто рядок  ") == "просто рядок")
        #expect(TasksEditor.singleLine("а\n\n\nб") == "а; б")
    }

    @Test func addWritesOneLine() {
        let doc = TasksDocument(text: "## Work\n\n- [ ] x (01.11, аппка)\n\n## Закрито\n")
        let lines = TasksEditor.add("перший\n- другий\n- третій", to: .project(.work, notMine: false), in: doc, at: Fixtures.now)
        #expect(lines.filter { $0.hasPrefix("- ") }.count == 2)
        #expect(lines.contains("- [ ] перший; другий; третій (01.11, аппка)"))
    }
}
