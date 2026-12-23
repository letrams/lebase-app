import Foundation
import Testing
@testable import ZvodCore

@Suite struct ZvodkaTests {
    let doc = TasksDocument(text: Fixtures.tasks)

    @Test func newTaskGoesToProjectWithSource() throws {
        let f = ZvodkaFinding(id: "slack:1", kind: .task, project: "shop", title: "Рахунок Acme до пт", task_source: "Telegram Acme")
        let lines = try #require(try f.apply(to: doc, now: Fixtures.now))
        let i = try #require(lines.firstIndex { $0.contains("Рахунок Acme") })
        #expect(lines[i] == "- [ ] Рахунок Acme до пт (01.11, Telegram Acme)")
        let header = try #require(lines.firstIndex(of: "## Shop / PD"))
        #expect(i > header && i < header + 4)
    }

    @Test func updateFindsTaskByPrefix() throws {
        let f = ZvodkaFinding(id: "m:1", kind: .update, project: "work", title: "реліз у пт",
                              task: "Slack-бот для ідей (26.10 PM+TL)", comment: "реліз у пт, staging у чт")
        let lines = try #require(try f.apply(to: doc, now: Fixtures.now))
        #expect(lines.contains { $0.hasPrefix("- [ ] Slack-бот для ідей") && $0.hasSuffix("— коментар 01.11: реліз у пт, staging у чт") })
    }

    @Test func closeMovesToClosed() throws {
        let f = ZvodkaFinding(id: "j:1", kind: .close, title: "закрито в Jira", task: "Графік: Макс 3–4 дні з 23.11")
        let lines = try #require(try f.apply(to: doc, now: Fixtures.now))
        #expect(lines.contains { $0.hasPrefix("- [x] 2026-11-01 — Графік: Макс") })
        #expect(!lines.contains { $0.hasPrefix("- [ ] Відпустки") })
    }

    @Test func acceptingTwiceChangesNothing() throws {
        // 10.11: агент працював, прийняття стояло в черзі, другий клік — «Рядка … більше немає в tasks.md».
        func twice(_ f: ZvodkaFinding) throws -> ([String], [String]) {
            let once = try #require(try f.apply(to: doc, now: Fixtures.now))
            let again = try #require(try f.apply(to: TasksDocument(text: once.joined(separator: "\n")), now: Fixtures.now))
            return (once, again)
        }
        let close = try twice(ZvodkaFinding(id: "j:1", kind: .close, title: "закрито в Jira", task: "Графік: Макс 3–4 дні з 23.11"))
        #expect(close.0 == close.1 && close.0 != doc.lines)
        let task = try twice(ZvodkaFinding(id: "s:1", kind: .task, project: "shop", title: "Рахунок Acme до пт", task_source: "Telegram Acme"))
        #expect(task.0 == task.1 && task.1.filter { $0.contains("Рахунок Acme") }.count == 1)
        let upd = try twice(ZvodkaFinding(id: "m:1", kind: .update, project: "work", title: "реліз у пт",
                                          task: "Slack-бот для ідей (26.10 PM+TL)", comment: "реліз у пт, staging у чт"))
        #expect(upd.0 == upd.1 && upd.0 != doc.lines)
    }

    @Test func updateOfClosedTaskCommentsClosedLine() throws {
        // 18.11: «закрити» з одного збору прийнято раніше за «оновити» того ж хвоста з наступного.
        let task = "Графік: Макс 3–4 дні з 23.11"
        let closed = try #require(try ZvodkaFinding(id: "j:1", kind: .close, title: "закрито", task: task).apply(to: doc, now: Fixtures.now))
        let upd = ZvodkaFinding(id: "s:2", kind: .update, title: "ще", task: task, comment: "Макс підтвердив")
        let lines = try #require(try upd.apply(to: TasksDocument(text: closed.joined(separator: "\n")), now: Fixtures.now))
        #expect(lines.contains { $0.hasPrefix("- [x] 2026-11-01 — Графік: Макс") && $0.hasSuffix("— коментар 01.11: Макс підтвердив") })
        #expect(!lines.contains { $0.hasPrefix("- [ ] Відпустки") })
    }

    @Test func missingTargetThrows() {
        let f = ZvodkaFinding(id: "x", kind: .update, title: "t", task: "Такої задачі немає взагалі ніде")
        #expect(throws: TasksEditError.self) { try f.apply(to: doc) }
    }

    @Test func inboxAndQuestionDoNotTouchTasks() throws {
        #expect(try ZvodkaFinding(id: "a", kind: .inbox, title: "ідея").apply(to: doc) == nil)
        #expect(try ZvodkaFinding(id: "b", kind: .question, title: "питання").apply(to: doc) == nil)
    }

    @Test func summary() {
        let run = ZvodkaRun(findings: [
            .init(id: "1", kind: .task, title: "a"), .init(id: "2", kind: .task, title: "b"), .init(id: "3", kind: .update, title: "c"),
            .init(id: "4", kind: .close, title: "d"), .init(id: "5", kind: .inbox, title: "e"), .init(id: "6", kind: .note, title: "f"),
            .init(id: "7", kind: .question, title: "g"),
        ])
        #expect(run.summary == "7: 4 хвости · 2 в Inbox · 1 питання")
        #expect(ZvodkaRun().summary == "нічого нового")
    }

    @Test func roundTripAndRules() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("zvodka-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let run = ZvodkaRun(started_at: "2026-11-07T18:00:00+02:00", sources: [.init(id: "slack", title: "Slack", read: 6)],
                            findings: [.init(id: "1", kind: .task, project: "me", title: "кава")])
        let url = ZvodkaRuns.dir(root).appendingPathComponent("2026-11-07-1800.json")
        try ZvodkaRuns.save(run, to: url)
        let back = ZvodkaRuns.list(lebase: root)
        #expect(back.count == 1 && back[0].run == run)
        try ZvodkaRuns.appendRule("ігноруй #random", lebase: root)
        try ZvodkaRuns.appendRule("Андрій — завжди показувати", lebase: root)
        #expect(ZvodkaRuns.rules(lebase: root) == ["ігноруй #random", "Андрій — завжди показувати"])
    }

    @Test func sourceFromTool() {
        #expect(ZvodkaRuns.sourceId(toolSummary: "mcp__telegram__get_messages") == "telegram")
        #expect(ZvodkaRuns.sourceId(toolSummary: "Read slack-2026-11-07.md") == "slack")
        #expect(ZvodkaRuns.sourceId(toolSummary: "Read mail-2026-11-07.md") == "mail")
        #expect(ZvodkaRuns.sourceId(toolSummary: "Read tasks.md") == nil)
    }

    @Test func plural() {
        #expect(Plural.uk(1, "хвіст", "хвости", "хвостів") == "хвіст")
        #expect(Plural.uk(3, "хвіст", "хвости", "хвостів") == "хвости")
        #expect(Plural.uk(11, "хвіст", "хвости", "хвостів") == "хвостів")
        #expect(Plural.uk(22, "хвіст", "хвости", "хвостів") == "хвости")
    }
}
