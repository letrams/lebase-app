import Foundation
import Testing
@testable import ZvodCore

@Suite struct AccessibilityTests {
    @Test func rowCursorSteps() {
        let o = ["a", "b", "c"]
        #expect(RowCursor.step(nil, in: o, by: 1) == "a")
        #expect(RowCursor.step(nil, in: o, by: -1) == "c")
        #expect(RowCursor.step("a", in: o, by: 1) == "b")
        #expect(RowCursor.step("c", in: o, by: 1) == "c")
        #expect(RowCursor.step("a", in: o, by: -1) == "a")
        #expect(RowCursor.step("gone", in: o, by: 1) == "a")
        #expect(RowCursor.step("a", in: [], by: 1) == nil)
        #expect(RowCursor.prune("b", to: o) == "b")
        #expect(RowCursor.prune("x", to: o) == nil)
    }

    @Test func spokenAgo() {
        let now = Date(timeIntervalSince1970: 1_794_000_000)
        #expect(SpokenAgo.phrase(now.addingTimeInterval(-20), now: now) == "щойно")
        #expect(SpokenAgo.phrase(now.addingTimeInterval(-70), now: now) == "хвилину тому")
        #expect(SpokenAgo.phrase(now.addingTimeInterval(-3 * 60), now: now) == "3 хвилини тому")
        #expect(SpokenAgo.phrase(now.addingTimeInterval(-25 * 60), now: now) == "25 хвилин тому")
        #expect(SpokenAgo.phrase(now.addingTimeInterval(-90 * 60), now: now) == "годину тому")
    }

    @Test func menuSpoken() {
        #expect(MenuDot.running.spoken(queue: 2) == "Lebase. Агент працює, 2 задачі в черзі")
        #expect(MenuDot.idle.spoken(queue: 0) == "Lebase")
        #expect(MenuDot.idle.spoken(queue: 5) == "Lebase. 5 задач в черзі")
        #expect(MenuDot.attention.spoken(queue: 1) == "Lebase. Агент чекає твоєї відповіді, 1 задача в черзі")
    }

    @Test func offlineLine() {
        var c = DateComponents(); c.year = 2026; c.month = 11; c.day = 8; c.hour = 10; c.minute = 42
        let since = Calendar.local.date(from: c)!
        #expect(MenuBarItems.offlineLine(since: since, now: since.addingTimeInterval(600)) == "Офлайн з 10:42")
        #expect(MenuBarItems.offlineLine(since: since, now: since.addingTimeInterval(86_400)) == "Офлайн з 8.11 10:42")
        #expect(MenuBarItems.offlineLine(since: nil) == "Офлайн")
    }

    @Test func moduleDataRemoval() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("md-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        for d in ["english", "projects/x", "me/med"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
        try "- apple — яблуко\n- pear — груша\n".write(to: root.appendingPathComponent("english/words.md"), atomically: true, encoding: .utf8)
        try "- [ ] x (1.11, аппка)\n".write(to: root.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        try "x\n".write(to: root.appendingPathComponent("projects/x/README.md"), atomically: true, encoding: .utf8)
        try "x\n".write(to: root.appendingPathComponent("me/med/a.md"), atomically: true, encoding: .utf8)
        let json = #"{"id":"english","name":"Англійська","version":1,"apiVersion":1,"placement":{"tab":true},"reads":["english/**","tasks.md"],"writes":["english/**","tasks.md","projects/**","me/**","**/*.md"],"panel":"panel.html"}"#
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8))
        #expect(ModuleData.removableFolders(m) == ["english"])
        let r = try #require(ModuleData.removal(m, lebase: root))
        #expect(r.files == ["english/words.md"])
        #expect(r.summary == "english/, 2 записи")

        let none = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id":"t","name":"T","version":1,"apiVersion":1,"placement":{"tab":true},"reads":[],"writes":["tasks.md"],"panel":"panel.html"}"#.utf8))
        #expect(ModuleData.removal(none, lebase: root) == nil)
    }

    @Test func whatsNewLines() {
        #expect(WhatsNewLines.fixed(6) == "Виправлено: 6 помилок")
        #expect(WhatsNewLines.fixed(2) == "Виправлено: 2 помилки")
        #expect(WhatsNewLines.fixed(0) == nil)
        #expect(WhatsNewLines.modules(total: 5, broken: 0) == "Модулі: усі 5 працюють")
        #expect(WhatsNewLines.modules(total: 5, broken: 1) == "Модулі: 4 з 5 працюють")
        #expect(WhatsNewLines.modules(total: 0, broken: 0) == nil)
    }
}
