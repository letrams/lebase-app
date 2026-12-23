import Foundation
import Testing
@testable import ZvodCore

@Suite struct LabInviteTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func facts(on: Bool = false, available: Bool = true, runs: Int = 3, other: Bool = false) -> LabInvite.Facts {
        .init(localModelOn: on, localModelAvailable: available, zvodkaRuns: runs, otherCardToday: other)
    }
    func days(_ n: Double) -> Date { now.addingTimeInterval(n * 86400) }

    @Test func showsWhenAvailableAndOff() {
        #expect(LabInvite.due(facts(), state: .init(), now: now) == .localModel)
    }

    @Test func hiddenWhenOnUnavailableFirstDayOrOtherCardToday() {
        #expect(LabInvite.due(facts(on: true), state: .init(), now: now) == nil)
        #expect(LabInvite.due(facts(available: false), state: .init(), now: now) == nil)
        #expect(LabInvite.due(facts(runs: 0), state: .init(), now: now) == nil)
        #expect(LabInvite.due(facts(other: true), state: .init(), now: now) == nil)
    }

    @Test func closedNeverReturns() {
        var s = LabInvite.State(); s.close(.localModel, now: now)
        #expect(LabInvite.due(facts(), state: s, now: days(365)) == nil)
    }

    @Test func laterReturnsAfterSnooze() throws {
        var s = LabInvite.State(); s.later(.localModel, now: now)
        #expect(LabInvite.due(facts(), state: s, now: days(13)) == nil)
        #expect(LabInvite.due(facts(), state: s, now: days(15)) == .localModel)
        let back = try JSONDecoder().decode(LabInvite.State.self, from: JSONEncoder().encode(s))
        #expect(back == s)
    }

    @Test func undoReopens() {
        var s = LabInvite.State(); s.close(.localModel, now: now); s.reopen(.localModel)
        #expect(LabInvite.due(facts(), state: s, now: now) == .localModel)
    }

    @Test func whatsNewOnlyWhenAddedInThisUpdate() {
        #expect(LabInvite.whatsNew(previous: "0.9.6", current: "0.9.7", facts: facts(), state: .init(), now: now) == .localModel)
        #expect(LabInvite.whatsNew(previous: "0.9.7", current: "0.9.8", facts: facts(), state: .init(), now: now) == nil)
        #expect(LabInvite.whatsNew(previous: "0.9.6", current: "0.9.7", facts: facts(on: true), state: .init(), now: now) == nil)
        // Рядок у «Що нового» = «Не зараз»: картки на «Сьогодні» 14 днів немає.
        var s = LabInvite.State(); s.later(.localModel, now: now)
        #expect(LabInvite.due(facts(), state: s, now: days(1)) == nil)
    }
}
