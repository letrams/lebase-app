import Foundation
import Testing
@testable import ZvodCore

/// MOD-07c: «нове / змінено / прибрано» між «Було» і «Стане».
@Suite struct ModuleDiffTests {
    func b(_ p: String, _ t: String) -> ModuleDiff.Block { .init(path: p, text: t) }

    @Test func sameIsEmpty() {
        let a = [b("0", "rollout"), b("1", "4 з 10")]
        #expect(ModuleDiff.compare(old: a, new: a) == .empty)
    }

    @Test func addedChangedRemoved() {
        // Макет MOD-07c: зʼявились «з міту» і вимова, переклад змінився, «Важко» прибрано.
        let old = [b("0", "4 з 10"), b("1", "rollout"), b("2", "викочування релізу"), b("3", "Важко"), b("4", "Знаю")]
        let new = [b("0", "4 з 10"), b("1", "робоче · з міту «Acme sync»"), b("2", "rollout"), b("3", "/ˈrəʊl.aʊt/ ▶"),
                   b("4", "поступове викочування релізу"), b("5", "Знаю")]
        let r = ModuleDiff.compare(old: old, new: new)
        #expect(r.new.map(\.kind) == [.added, .added, .changed])
        #expect(r.new.map(\.path) == ["1", "3", "4"])
        #expect(r.old == [.init(path: "3", kind: .removed)])
    }

    @Test func movedTextIsNotAChange() {
        let r = ModuleDiff.compare(old: [b("0", "A"), b("1", "B")], new: [b("0", "B"), b("1", "A")])
        #expect(r == .empty)
    }

    @Test func childOfMarkedBlockCollapses() {
        let r = ModuleDiff.compare(old: [b("0", "x")], new: [b("0", "x"), b("1", "Нова картка"), b("1/0", "рядок у ній"), b("1/1", "ще рядок")])
        #expect(r.new == [.init(path: "1", kind: .added)])
    }

    @Test func manyMarksAreCapped() {
        let new = (0..<100).map { b(String($0), "новий \($0)") }
        #expect(ModuleDiff.compare(old: [], new: new).new.count == ModuleDiff.maxMarks)
    }

    @Test func parseAndJSON() {
        #expect(ModuleDiff.parse(#"[{"path":"0/1","text":"x"}]"#) == [b("0/1", "x")])
        #expect(ModuleDiff.parse("bad").isEmpty)
        #expect(ModuleDiff.json([.init(path: "1", kind: .added)]) == #"[{"kind":"added","path":"1"}]"#)
        #expect(ModuleDiff.markJS(marksJSON: "[]").contains("data-lbd"))
    }
}

/// MOD-07c: рядок картки агента → своя ділянка.
@Suite struct ModuleDiffFocusTests {
    @Test func lineFindsItsMark() {
        let blocks = [ModuleDiff.Block(path: "a", text: "rollout"), ModuleDiff.Block(path: "b", text: "/ˈrəʊl.aʊt/ ▶ вимова"),
                      ModuleDiff.Block(path: "c", text: "поступове викочування релізу")]
        let marks = [ModuleDiff.Mark(path: "b", kind: .added), ModuleDiff.Mark(path: "c", kind: .changed)]
        #expect(ModuleDiff.bestMark(for: "вимова і ▶ біля слова", marks: marks, blocks: blocks) == 0)
        #expect(ModuleDiff.bestMark(for: "переклад: поступове викочування", marks: marks, blocks: blocks) == 1)
        #expect(ModuleDiff.bestMark(for: "темна тема", marks: marks, blocks: blocks) == nil)
        #expect(ModuleDiff.bestMark(for: "і на", marks: marks, blocks: blocks) == nil)
    }
}
