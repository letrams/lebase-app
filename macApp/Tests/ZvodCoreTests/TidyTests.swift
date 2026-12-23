import Foundation
import Testing
@testable import ZvodCore

/// MAIN-01h «Порядок»: кандидати, сховище, «злити», «Скасувати».
@Suite struct TidyTests {
    let doc = TasksDocument(text: """
    ## Фриланс

    - [ ] Рахунок Acme за жовтень (20.11, Gmail)
    - [ ] Скинути Acme рахунок за жовтень (21.11, аппка)
    - [ ] Почитати про Postgres 17 (10.09, нотатка)
    - [ ] Купити квитки до Львова — до 30.12 (01.09, аппка)

    ## Робота

    - [ ] Рахунок Acme за жовтень у бухгалтерію (22.11, аппка)

    ## AI агенту

    - [ ] Старе завдання агенту (01.08, аппка)
    """)
    var now: Date { Calendar.local.date(from: DateComponents(year: 2026, month: 11, day: 24, hour: 12))! }

    @Test func mergePairsSameSphereOnly() {
        let pairs = Tidy.mergeCandidates(doc)
        #expect(pairs.count == 1)
        #expect(pairs.first.map { [$0.0.text, $0.1.text].sorted() } == ["Рахунок Acme за жовтень", "Скинути Acme рахунок за жовтень"])
        #expect(Tidy.mergeId("a b c", "x y z") == Tidy.mergeId("x y z", "a b c"))
    }

    @Test func staleSkipsAIAndFutureDeadline() {
        let s = Tidy.staleCandidates(doc, now: now)
        #expect(s.map(\.task) == ["Почитати про Postgres 17"])
        #expect(s.first?.why == "75 днів без руху")
        #expect(s.first?.project != nil && s.first?.project == Tidy.item("Почитати про Postgres 17", in: doc)?.project?.code)
    }

    @Test func sphereCandidatesFreshAndUnchecked() {
        let c = Tidy.sphereCandidates(doc, checked: [], now: now)
        #expect(c.map(\.text) == ["Рахунок Acme за жовтень", "Скинути Acme рахунок за жовтень", "Рахунок Acme за жовтень у бухгалтерію"])
        let checked: Set<String> = [Tidy.sphereId("Рахунок Acme за жовтень")]
        #expect(!Tidy.sphereCandidates(doc, checked: checked, now: now).contains { $0.text == "Рахунок Acme за жовтень" })
        let item = Tidy.item("Скинути Acme рахунок за жовтень", in: doc)!
        let s = TidySuggestion(id: Tidy.sphereId(item.text), kind: .sphere, project: item.project?.code, task: item.text, target: "робота")
        #expect(Tidy.alive(s, in: doc))
        var moved = s; moved.project = "робота"   // уже в іншій сфері — пропозиція не актуальна
        #expect(!Tidy.alive(moved, in: doc))
        var st = TidyState(); st.markSphereChecked(["a", "b"]); st.markSphereChecked(["b", "c"])
        #expect(st.sphereChecked == ["a", "b", "c"])
    }

    @Test func mergeMakesCommentAndRemovesLine() throws {
        let keep = try #require(Tidy.item("Рахунок Acme за жовтень", in: doc))
        let drop = try #require(Tidy.item("Скинути Acme рахунок за жовтень", in: doc))
        let after = try Tidy.merge(keep: keep, drop: drop, in: doc, at: now)
        #expect(after.count == doc.lines.count - 1)
        #expect(after.contains { $0.hasPrefix("- [ ] Рахунок Acme за жовтень (20.11, Gmail) — коментар 24.11: злито: Скинути Acme рахунок за жовтень") })
        #expect(!after.contains { $0.contains("- [ ] Скинути Acme") })
        #expect(Tidy.undo(before: doc.lines, after: after, current: after) == doc.lines)
        #expect(Tidy.undo(before: doc.lines, after: after, current: after + ["змінили руками"]) == nil)
    }

    @Test func stateMergeDismissPendingAndLine() {
        var st = TidyState()
        #expect(st.lastWorkLine() == "чекаю змін у базі")
        let a = TidySuggestion(id: "stale:x", kind: .stale, project: "фриланс", task: "Почитати про Postgres 17")
        let b = TidySuggestion(id: "stale:gone", kind: .stale, task: "Такого хвоста немає")
        st.merge([a, b]) { Tidy.alive($0, in: doc) }
        #expect(st.suggestions.map(\.id) == ["stale:x"])
        #expect(st.pending(focus: "робота").isEmpty)
        #expect(st.pending(focus: nil).count == 1)
        st.dismiss("stale:x")
        st.merge([a]) { _ in true }
        #expect(st.suggestions.isEmpty)   // «Не треба» — більше не приходить
        st.undismiss(a)                   // «Скасувати ⌘Z» після «Не треба»
        #expect(st.pending(focus: nil).map(\.id) == ["stale:x"])
        #expect(!st.dismissed.contains("stale:x"))
        st.dismiss("stale:x")
        st.lastRun = now; st.scannedTails = 62; st.scannedMeetings = 3; st.proposed = 4
        #expect(st.lastWorkLine() == "остання робота 12:00 · переглянула 62 хвости і 3 міти · 4 пропозиції"
                || st.lastWorkLine().hasSuffix("переглянула 62 хвости і 3 міти · 4 пропозиції"))
    }

    @Test func roundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tidy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var st = TidyState(); st.dismissed = ["a"]; st.lastRun = Date(timeIntervalSince1970: 1_800_000_000)
        st.suggestions = [TidySuggestion(id: "m", kind: .meeting, task: "Weekly sync", other: "meetings/x.md", target: "acme",
                                         createdAt: Date(timeIntervalSince1970: 1_800_000_000))]
        TidyState.save(st, lebase: dir)
        #expect(TidyState.load(lebase: dir) == st)
    }
}
