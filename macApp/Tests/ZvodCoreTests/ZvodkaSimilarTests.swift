import Foundation
import Testing
@testable import ZvodCore

/// Збір пропонує нову задачу, хоча такий хвіст уже є іншими словами.
@Suite struct ZvodkaSimilarTests {
    let doc = TasksDocument(text: Fixtures.tasks)

    @Test func skillNamedSimilarWins() throws {
        let f = ZvodkaFinding(id: "g:1", kind: .task, project: "work", title: "Запустити бота для ідей у Slack",
                              similar: "Slack-бот для ідей (26.10 PM+TL)")
        let t = try #require(f.similarTail(in: doc))
        #expect(t.text.hasPrefix("Slack-бот для ідей"))
    }

    @Test func fallsBackToWordMatch() throws {
        let f = ZvodkaFinding(id: "g:2", kind: .task, project: "work", title: "Slack-бот для ідей — показати на демо")
        #expect(f.similarTail(in: doc)?.text.hasPrefix("Slack-бот для ідей") == true)
    }

    @Test func staleSimilarFallsBackAndUnrelatedIsNil() {
        let f = ZvodkaFinding(id: "g:3", kind: .task, title: "Купити квитки до Львова", similar: "Такого хвоста немає зовсім")
        #expect(f.similarTail(in: doc) == nil)
    }

    @Test func onlyProposedTasks() {
        var f = ZvodkaFinding(id: "g:4", kind: .task, title: "Slack-бот для ідей — показати на демо")
        f.status = .accepted
        #expect(f.similarTail(in: doc) == nil)
        let u = ZvodkaFinding(id: "g:5", kind: .update, title: "Slack-бот для ідей", task: "Slack-бот для ідей (26.10 PM+TL)")
        #expect(u.similarTail(in: doc) == nil)
    }

    @Test func mergeBecomesCommentOnThatTail() throws {
        let f = ZvodkaFinding(id: "g:6", kind: .task, project: "work", title: "Показати бота для ідей на демо в пт",
                              task_source: "міт 2026-11-24-work-sync", similar: "Slack-бот для ідей (26.10 PM+TL)")
        let tail = try #require(f.similarTail(in: doc))
        let m = f.mergingInto(tail)
        #expect(m.kind == .update && m.id == f.id && m.isMerged && m.similar == tail.text)
        let lines = try #require(try m.apply(to: doc, now: Fixtures.now))
        #expect(lines.contains { $0.hasPrefix("- [ ] Slack-бот для ідей") && $0.hasSuffix("— коментар 01.11: Показати бота для ідей на демо в пт (міт 2026-11-24-work-sync)") })
        #expect(lines.count == doc.lines.count)   // нового рядка немає
        // «Скасувати» прибирає рівно цей коментар.
        let comment = try #require(m.comment)
        let undone = try #require(TasksEditor.uncomment(comment, in: TasksDocument(text: lines.joined(separator: "\n"))))
        #expect(undone == doc.lines)
        #expect(TasksEditor.uncomment("такого коментаря немає", in: doc) == nil)
    }

    @Test func oldFilesWithoutFieldDecode() throws {
        let json = #"{"id":"s:1","kind":"task","title":"x","status":"proposed"}"#
        let f = try JSONDecoder().decode(ZvodkaFinding.self, from: Data(json.utf8))
        #expect(f.similar == nil)
    }
}

/// 24.11: з увімкненими Хвостами прийняті task / update йшли в Inbox (`where` діяв лише на `.close`).
@Suite struct ZvodkaDestinationTests {
    @Test func tailsOnGoToTasks() {
        for k: ZvodkaFinding.Kind in [.task, .update, .close] {
            #expect(ZvodkaFinding(id: "x", kind: k, title: "t").destination(tailsOff: false) == .tasks)
            #expect(ZvodkaFinding(id: "x", kind: k, title: "t").destination(tailsOff: true) == .inbox)
        }
    }

    @Test func otherKinds() {
        for off in [false, true] {
            #expect(ZvodkaFinding(id: "x", kind: .inbox, title: "t").destination(tailsOff: off) == .inbox)
            #expect(ZvodkaFinding(id: "x", kind: .note, title: "t").destination(tailsOff: off) == .inbox)
            #expect(ZvodkaFinding(id: "x", kind: .question, title: "t").destination(tailsOff: off) == .question)
        }
    }
}

@Suite struct ZvodkaUnmergeTests {
    @Test func unmergeRestoresProposedTask() throws {
        let doc = TasksDocument(text: Fixtures.tasks)
        let f = ZvodkaFinding(id: "g:1", kind: .task, title: "Показати бота", similar: "Slack-бот для ідей (26.10 PM+TL)")
        let tail = try #require(f.similarTail(in: doc))
        var m = f.mergingInto(tail); m.status = .accepted
        let back = m.unmerged()
        #expect(back.kind == .task && back.status == .proposed && back.task == nil && back.comment == nil && back.similar == tail.text)
        #expect(back.similarTail(in: doc)?.text == tail.text)
        #expect(f.unmerged() == f)
    }

    @Test func deadlineUpdateIsSeparateProposal() throws {
        let doc = TasksDocument(text: Fixtures.tasks, now: Fixtures.now)
        let f = ZvodkaFinding(id: "g:7", kind: .task, project: "work", title: "Показати бота для ідей на демо до 28.11",
                              similar: "Slack-бот для ідей (26.10 PM+TL)")
        let tail = try #require(f.similarTail(in: doc))
        let d = try #require(f.deadlineUpdate(for: tail, now: Fixtures.now))
        // Злиття дедлайну не ставить — лише окремою дією.
        let merged = TasksDocument(text: try #require(try f.mergingInto(tail).apply(to: doc, now: Fixtures.now)).joined(separator: "\n"))
        let t2 = try #require(merged.sections.flatMap(\.items).first { $0.text.hasPrefix("Slack-бот для ідей") })
        #expect(t2.deadline == nil)
        let lines = try #require(try TasksEditor.setDeadline(d, on: t2, in: merged))
        let after = TasksDocument(text: lines.joined(separator: "\n"), now: Fixtures.now)
        let t3 = try #require(after.sections.flatMap(\.items).first { $0.text.hasPrefix("Slack-бот для ідей") })
        #expect(t3.deadline != nil && t3.text.contains("— до 28.11"))
        #expect(f.deadlineUpdate(for: t3, now: Fixtures.now) == nil)   // уже є — більше не пропонуємо
        #expect(ZvodkaFinding(id: "g:8", kind: .task, title: "Без дати").deadlineUpdate(for: tail) == nil)
    }
}
