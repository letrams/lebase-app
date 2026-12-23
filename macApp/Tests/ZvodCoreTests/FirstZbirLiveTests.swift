import Foundation
import Testing
@testable import ZvodCore

struct FirstZbirLiveTests {
    @Test func progressWithReadCount() {
        let line = "Bash echo '[джерело прочитано] claude.ai Slack · прочитав: 214 повідомлень · нових: 4'"
        let p = ZvodkaRuns.progress(text: line)
        #expect(p.count == 1 && p[0].source == "claude.ai Slack" && p[0].new == 4)
        #expect(ZvodkaRuns.progressRead(text: line) == ["claude.ai Slack": "214 повідомлень"])
        // Старий рядок без «прочитав:» — як був.
        let old = ZvodkaRuns.progress(text: "[джерело прочитано] telegram · нових: 2")
        #expect(old.first?.source == "telegram" && old.first?.new == 2)
        #expect(ZvodkaRuns.progressRead(text: "[джерело прочитано] telegram · нових: 2").isEmpty)
    }

    @Test func partialRunDecodes() throws {
        let r = try JSONDecoder().decode(ZvodkaRun.self, from: Data(#"{"started_at":"2026-11-20T09:00:00+01:00","partial":true,"sources":[],"findings":[]}"#.utf8))
        #expect(r.isPartial && r.finishedAt == nil)
        let done = try JSONDecoder().decode(ZvodkaRun.self, from: Data(#"{"sources":[],"findings":[]}"#.utf8))
        #expect(!done.isPartial)
    }

    @Test func notMineRule() {
        let r = ZvodkaRuns.notMineRule(title: "Розсилка «Дайджест»", source: "Gmail · newsletter", origin: "з тосту",
                                       now: Calendar.local.date(from: DateComponents(year: 2026, month: 11, day: 20))!)
        #expect(r == "Не брати з «Gmail · newsletter»: «Розсилка Дайджест» — не моє <!-- 20.11 · з тосту -->")
        #expect(ZvodkaSkill.version >= 5 && ZvodkaSkill.text.contains("\"partial\": true") && ZvodkaSkill.text.contains("прочитав:"))
    }
}
