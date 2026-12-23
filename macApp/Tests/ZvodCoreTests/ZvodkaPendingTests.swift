import Foundation
import Testing
@testable import ZvodCore

/// Смуга Збору (18.12): нерозібране з кількох прогонів — порожній новий збір не ховає знахідки попереднього.
@Suite struct ZvodkaPendingTests {
    func run(_ started: String, _ findings: [(String, ZvodkaFinding.Status)]) throws -> ZvodkaRun {
        let fs = findings.map { #"{"id": "\#($0.0)", "kind": "task", "title": "t \#($0.0)", "status": "\#($0.1.rawValue)"}"# }
        return try JSONDecoder().decode(ZvodkaRun.self, from: Data("""
        {"started_at": "\(started)", "sources": [], "findings": [\(fs.joined(separator: ","))]}
        """.utf8))
    }

    @Test func collectsAcrossRuns() throws {
        let now = DateFormats.iso8601.date(from: "2026-12-18T16:50:00+02:00")!
        let runs = [
            (id: "1644", run: try run("2026-12-18T16:44:00+02:00", [])),
            (id: "1631", run: try run("2026-12-18T16:31:00+02:00", [("a", .proposed), ("b", .accepted), ("c", .proposed)])),
            (id: "old", run: try run("2026-12-10T09:00:00+02:00", [("z", .proposed)])),
        ]
        let items = ZvodkaPending.collect(runs, superseded: ["c": "x"], now: now)
        #expect(items.map(\.finding.id) == ["a"])
        #expect(items.first?.entryId == "1631")
        #expect(ZvodkaPending.collect(runs, superseded: [:], now: now).map(\.finding.id) == ["a", "c"])
    }
}
