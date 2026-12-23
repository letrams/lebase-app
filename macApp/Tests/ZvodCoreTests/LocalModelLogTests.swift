import Foundation
import Testing
@testable import ZvodCore

/// SET-14d: історія того, що робила локальна модель.
@Suite struct LocalModelLogTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func proposeDecideExpire() {
        var l = LocalModelLog()
        l.proposed(id: "m1", kind: "tidy-merge", what: "злити «a» і «b»", at: now)
        l.proposed(id: "m1", kind: "tidy-merge", what: "злити «a» і «b»", at: now)   // повтор — один запис
        l.proposed(id: "s1", kind: "tidy-stale", what: "закрити «c»", at: now)
        #expect(l.entries.count == 2 && l.entries.allSatisfy { $0.outcome == nil })
        l.decide(id: "m1", kind: "tidy-merge", what: "x", .accepted, at: now.addingTimeInterval(60))
        #expect(l.entries[0].outcome == .accepted && l.entries[0].decidedAt != nil)
        l.expire(alive: [], kinds: ["tidy-stale"], at: now)
        #expect(l.entries[1].outcome == .ignored)
        // Рішення без пропозиції — новий запис уже з рішенням.
        l.decide(id: "z", kind: "tidy-stale", what: "закрити «d»", .rejected, at: now)
        #expect(l.entries.last?.outcome == .rejected)
    }

    @Test func moduleFeedbackAndPrune() {
        var l = LocalModelLog()
        l.add(kind: "module:en", what: "підказка для модуля «Англійська»", nil, at: now)
        l.decideLatest(kind: "module:en", .edited, at: now)
        #expect(l.entries.first?.outcome == .edited)
        l.add(kind: "sphere", what: String(repeating: "я", count: 400), .accepted, at: now)
        #expect(l.entries.last!.what.count == LocalModelLog.maxWhat)
        // 30 днів і до 500 записів.
        l.add(kind: "sphere", what: "нове", .accepted, at: now.addingTimeInterval(31 * 86400))
        #expect(l.entries.count == 1)
        for i in 0..<510 { l.add(kind: "sphere", what: "\(i)", .accepted, at: now.addingTimeInterval(31 * 86400)) }
        #expect(l.entries.count == LocalModelLog.maxEntries)
        #expect(l.byDay().count == 1)
    }

    @Test func roundTripAndLines() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lml-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".lebase"), withIntermediateDirectories: true)
        LocalModelLog.update(lebase: dir) { $0.add(kind: "sphere", what: "сфера «Shop» для «x»", .accepted, at: now) }
        #expect(LocalModelLog.load(lebase: dir).entries.count == 1)
        let s = TidySuggestion(id: "1", kind: .merge, task: "a", other: "b")
        #expect(s.logLine == "злити «a» і «b»")
        #expect(TidySuggestion(id: "2", kind: .stale, task: "c", why: "34 дні без руху").logLine == "закрити «c» — 34 дні без руху")
    }

    @Test func labelsAndSummary() {
        var l = LocalModelLog()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        l.proposed(id: "p", kind: "tidy-merge", what: "злити", ref: "a", at: now)
        l.add(kind: "sphere", what: "сфера", .accepted, at: now)
        l.add(kind: "module:en", what: "модуль", nil, at: now)
        l.add(kind: "tidy-stale", what: "збій", reason: "модель не відповіла", .failed, at: now)
        #expect(l.entries.map(\.tag) == ["злити", "сфера", "модуль", "збій"])
        #expect(l.entries.map(\.outcomeLabel) == ["чекає ›", "прийнято", nil, "збій"])
        #expect(l.summary == "прийнято 1 · збоїв 1")
        #expect(l.failuresInARow == 1)
        #expect(LocalModelLog.Group.tidy.matches(l.entries[0]) && LocalModelLog.Group.modules.matches(l.entries[2]))
        let day = DateFormats.isoDay.string(from: now)
        #expect(LocalModelLog.dayTitle(day, now: now) == "СЬОГОДНІ")
        #expect(LocalModelLog.dayTitle(day, now: now.addingTimeInterval(86400)) == "ВЧОРА")
        l.expire(alive: [], kinds: ["tidy-merge"], at: now.addingTimeInterval(2 * 86400))
        #expect(l.entries[0].reason == "зникла через 2 дні — задачу закрито чи змінено")
        l.clear()
        #expect(l.entries.isEmpty)
    }
}
