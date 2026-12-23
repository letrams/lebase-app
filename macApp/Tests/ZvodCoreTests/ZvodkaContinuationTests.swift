import Foundation
import Testing
@testable import ZvodCore

/// «в один збір треба було зробити 1, у другий — продовження 1, а в підсумку нема логічного продовження».
@Suite struct ZvodkaContinuationTests {
    func f(_ id: String, continues: String? = nil, _ status: ZvodkaFinding.Status = .proposed) -> ZvodkaFinding {
        ZvodkaFinding(id: id, kind: .task, title: id, status: status, continues: continues)
    }
    // Новіші першими, як AppModel.zvodkaRuns.
    func runs(_ r: [ZvodkaFinding]...) -> [ZvodkaRun] { r.map { ZvodkaRun(findings: $0) } }

    @Test func pendingContinuationHidesOld() {
        let rs = runs([f("b", continues: "a")], [f("a"), f("x")])
        #expect(ZvodkaContinuations.superseded(rs) == ["a": "b"])
    }

    @Test func chainPointsToTip() {
        let rs = runs([f("c", continues: "b")], [f("b", continues: "a")], [f("a")])
        #expect(ZvodkaContinuations.superseded(rs) == ["a": "c", "b": "c"])
    }

    @Test func decidedOldOrDecidedContinuationHidesNothing() {
        #expect(ZvodkaContinuations.superseded(runs([f("b", continues: "a")], [f("a", .accepted)])).isEmpty)
        #expect(ZvodkaContinuations.superseded(runs([f("b", continues: "a", .rejected)], [f("a")])).isEmpty)
    }

    @Test func branchGoesToNewest() {
        let rs = runs([f("c", continues: "a")], [f("b", continues: "a")], [f("a")])
        #expect(ZvodkaContinuations.superseded(rs) == ["a": "c"])
    }

    @Test func cycleAndMissingDoNotHang() {
        #expect(ZvodkaContinuations.superseded(runs([f("a", continues: "b"), f("b", continues: "a")])).isEmpty)
        #expect(ZvodkaContinuations.superseded(runs([f("b", continues: "нема")])).isEmpty)
        var cyc = f("a", continues: "b"); cyc.status = .accepted
        #expect(ZvodkaContinuations.decide(cyc, in: runs([f("b", continues: "a")], [cyc])) == [.init(run: 0, finding: "b")])
    }

    @Test func decideClosesWholeChain() {
        var tip = f("c", continues: "b"); tip.status = .accepted
        let rs = runs([tip], [f("b", continues: "a")], [f("a"), f("x")])
        let refs = ZvodkaContinuations.decide(tip, in: rs)
        #expect(refs == [.init(run: 1, finding: "b"), .init(run: 2, finding: "a")])
        let closed = ZvodkaContinuations.closing(f("a"), as: .accepted, into: "c")
        #expect(closed.status == .accepted && closed.merged_into == "c")
    }

    @Test func decideSkipsAlreadyDecidedAndProposed() {
        var tip = f("b", continues: "a"); tip.status = .rejected
        #expect(ZvodkaContinuations.decide(tip, in: runs([tip], [f("a", .accepted)])).isEmpty)
        #expect(ZvodkaContinuations.decide(f("b", continues: "a"), in: runs([f("b", continues: "a")], [f("a")])).isEmpty)
    }

    @Test func statsCountMergedOnce() {
        var old = f("a", .accepted); old.merged_into = "b"
        let run = ZvodkaRun(started_at: "2026-11-24T10:00:00+01:00", findings: [old, f("b", continues: "a", .accepted)])
        let now = DateFormats.iso8601.date(from: "2026-11-24T12:00:00+01:00")!
        let s = ZvodkaStats.compute(logs: [], zvodka: [(id: "2026-11-24-1000", run: run)], tasks: nil, period: .week, now: now)
        #expect(s.findings == 1 && s.accepted == 1)
    }

    @Test func fieldsRoundTripAndOldFilesDecode() throws {
        var a = f("a"); a.merged_into = "b"
        let back = try JSONDecoder().decode(ZvodkaFinding.self, from: JSONEncoder().encode(a))
        #expect(back.merged_into == "b")
        let old = try JSONDecoder().decode(ZvodkaFinding.self, from: Data(#"{"id":"s","kind":"task","title":"x","status":"proposed"}"#.utf8))
        #expect(old.continues == nil && old.merged_into == nil)
    }
}
