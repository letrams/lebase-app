import Foundation
import Testing
@testable import ZvodCore

@Suite struct ThreadsTests {
    @Test func roundTrip() {
        let at = TaskThread.stamp.date(from: "2026-11-03 10:12")!
        var t = TaskThread(id: "2026-11-02-shop-new-site", task: "Глянути сайт\nдругий рядок", project: "shop", session: "7a2c")
        t.messages = [
            .init(author: .me, at: at, text: "Зроби цю задачу"),
            .init(author: .agent, at: at, meta: "1:12 · $0.22", text: "## Розібрав\n- раз\n- два\n\n?? Ставити в Jira? || Так || Ні"),
        ]
        let back = TaskThread.parse(t.serialized())
        #expect(back.id == t.id)
        #expect(back.task == "Глянути сайт; другий рядок")
        #expect(back.session == "7a2c")
        #expect(back.messages.count == 2)
        #expect(back.messages[1].meta == "1:12 · $0.22")
        #expect(back.messages[1].text.hasPrefix("### Розібрав"))
        #expect(back.pendingQuestion == ThreadQuestion(text: "Ставити в Jira?", options: ["Так", "Ні"]))
    }

    @Test func questionFallback() {
        let (body, q) = ThreadQuestion.parse("Зробив X.\nЗакрити хвіст чи лишити?")
        #expect(body.hasPrefix("Зробив"))
        #expect(q?.text == "Закрити хвіст чи лишити?")
        #expect(ThreadQuestion.parse("Готово.").question == nil)
    }

    @Test func markerOnTaskLine() throws {
        let doc = TasksDocument(text: "# Хвости\n\n## Shop / PD\n\n- [ ] Глянути сайт (02.11, Telegram) — коментар 02.11: кеш\n")
        let item = try #require(doc.items.first)
        #expect(item.threadId == nil)
        let lines = try TasksEditor.attachThread("2026-11-02-hlianuty-sait", to: item, in: doc)
        let doc2 = TasksDocument(text: lines.joined(separator: "\n"))
        let it2 = try #require(doc2.items.first)
        #expect(it2.threadId == "2026-11-02-hlianuty-sait")
        #expect(it2.text == "Глянути сайт")
        #expect(it2.parts.source == "02.11, Telegram")
        #expect(it2.parts.comments == ["02.11: кеш"])
        #expect(!it2.displayBody.contains("<!--"))
        // коментар після позначки не ламає ні позначку, ні розбір
        let lines3 = try TasksEditor.comment("ок", on: it2, in: doc2)
        let it3 = try #require(TasksDocument(text: lines3.joined(separator: "\n")).items.first)
        #expect(it3.threadId == "2026-11-02-hlianuty-sait")
        #expect(it3.parts.comments.count == 2)
    }
}

@Suite struct GitHistoryTests {
    @Test func parseLog() {
        let sep = Git.logSep
        let out = "@@aaa\(sep)a1\(sep)1793690000\(sep)тред «сайт»: відповідь агента\n\ntasks.md\n.lebase/threads/x.md\n@@bbb\(sep)b2\(sep)1793680000\(sep)зводка 03.11: телеграм\n\ntasks.md\n@@ccc\(sep)c3\(sep)1793670000\(sep)хвости: закрито 2\n\ntasks.md\n"
        let c = Git.parseLog(out)
        #expect(c.count == 3)
        #expect(c[0].files == ["tasks.md", ".lebase/threads/x.md"])
        #expect(c[0].origin == .agent)
        #expect(c[1].origin == .schedule)
        #expect(c[2].origin == .me)
        #expect(c[2].short == "c3")
    }
}
