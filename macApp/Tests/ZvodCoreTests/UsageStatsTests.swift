import Foundation
import Testing
@testable import ZvodCore

@Suite struct UsageStatsTests {
    let cal = Calendar.local
    func day(_ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h))! }

    @Test func recordsOnlySafeSectionKeys() {
        var s = UsageStats()
        s.addActive(60, section: "today", at: day(2), calendar: cal)
        s.addActive(30, section: "module:english", at: day(2), calendar: cal)
        s.addActive(30, section: "me/med/аналізи.md", at: day(2), calendar: cal)   // шлях — ніколи
        s.addActive(30, section: "Module:X Y", at: day(2), calendar: cal)
        let d = s.days["2026-11-02"]!
        #expect(d.active == 150)
        #expect(Set(d.sections.keys) == ["today", "module:english"])
        #expect(UsageStats.sectionKey("module:../x") == nil && UsageStats.sectionKey("tails") == "tails")
        let json = String(decoding: try! s.encoded(), as: UTF8.self)
        #expect(!json.contains("med") && json.contains("\"active_seconds\":150"))
    }

    @Test func idleAndJunkIntervalsAreSkipped() {
        var s = UsageStats()
        s.addActive(15, section: "today", idle: 130, at: day(3), calendar: cal)
        s.addActive(7200, section: "today", at: day(3), calendar: cal)
        s.addActive(-5, section: "today", at: day(3), calendar: cal)
        #expect(s.days.isEmpty)
        s.addQuick(seconds: 2, at: day(3), calendar: cal)
        s.addQuick(seconds: 3600, at: day(3), calendar: cal)   // забута панель — лише раз
        #expect(s.days["2026-11-03"]?.quick == 2 && s.days["2026-11-03"]?.quickSeconds == 2)
    }

    @Test func roundTripsAndPrunes() throws {
        var s = UsageStats()
        s.addOpen(.rightCommand, at: day(1), calendar: cal)
        s.addOpen(.menuBar, at: cal.date(byAdding: .day, value: -200, to: day(1))!, calendar: cal)
        s.prune(now: day(8), calendar: cal)
        #expect(Array(s.days.keys) == ["2026-11-01"])
        let back = try JSONDecoder().decode(UsageStats.self, from: s.encoded())
        #expect(back == s)
        let old = try JSONDecoder().decode(UsageStats.self, from: Data(#"{"days":{"2026-11-01":{"opens":{"menu_bar":2}}}}"#.utf8))
        #expect(old.days["2026-11-01"]?.openCount == 2 && old.version == 1)
    }

    @Test func savesUnderLebaseDir() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("usage-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)   // пише лише в наявну базу (20.11)
        defer { try? FileManager.default.removeItem(at: root) }
        var s = UsageStats(); s.addQuick(seconds: 1, at: day(4), calendar: cal)
        try s.save(lebase: root)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent(".lebase/stats.json").path))
        #expect(UsageStats.load(lebase: root) == s)
        #expect(UsageStats.load(lebase: root.appendingPathComponent("nope")).days.isEmpty)
    }

    func sampleWeek() -> UsageStats {
        var s = UsageStats()
        // пн–сб, неділя пропущена; «сьогодні» — нд 08.11.
        for (i, m) in [42, 55, 38, 61, 47, 12].enumerated() {
            let d = day(2 + i)
            let sec = Double(m * 60)
            s.addActive(sec * 0.6, section: "today", at: d, calendar: cal)
            if i < 5 { s.addActive(sec * 0.25, section: "tails", at: d, calendar: cal) }
            s.addActive(sec * 0.1, section: "agent", at: d, calendar: cal)
            if i == 0 { s.addActive(sec * 0.05, section: "module:english", at: d, calendar: cal) }
            if i == 1 { s.addActive(30, section: "meetings", at: d, calendar: cal); s.addActive(30, section: "base", at: d, calendar: cal) }
            for _ in 0..<6 { s.addOpen(.rightCommand, at: d, calendar: cal) }
            for _ in 0..<2 { s.addOpen(.menuBar, at: d, calendar: cal) }
            s.addOpen(.notification, at: d, calendar: cal)
            for _ in 0..<14 { s.addQuick(seconds: 1.5, at: d, calendar: cal) }
        }
        return s
    }

    @Test func weekSummary() {
        let w = UsageWeek.make(sampleWeek(), now: day(8, 20), calendar: cal)
        #expect(w.elapsed == 7 && w.activeDays == 6 && w.missed.isEmpty)   // сьогоднішня неділя — не «пропущено»
        #expect(w.bars.map(\.label) == ["пн", "вт", "ср", "чт", "пт", "сб", "нд"])
        // пн: 0.6+0.25+0.1+0.05 від 42 хв; вт: 0.95 від 55 хв + 1 хв мітів і бази; нд — порожньо.
        #expect(w.bars[0].minutes == 42 && w.bars[1].minutes == 53 && w.bars[6].minutes == 0 && !w.bars[6].future)
        #expect(w.opensPerDay == 9)
        #expect(w.opensBySource.map(\.source) == [.rightCommand, .menuBar, .notification] && w.opensBySource.map(\.perDay) == [6, 2, 1])
        #expect(w.quickPerDay == 14 && abs(w.quickAvgSeconds - 1.5) < 0.001)
        #expect(w.sections.first?.key == "today")

        let midweek = UsageWeek.make(sampleWeek(), now: day(4, 9), calendar: cal)
        #expect(midweek.elapsed == 3 && midweek.bars.filter(\.future).count == 4)

        var gap = sampleWeek(); gap.days["2026-11-03"] = nil
        #expect(UsageWeek.make(gap, now: day(8), calendar: cal).missed == ["вт"])
    }

    @Test func rowsGroupModulesAndSmallSections() {
        let w = UsageWeek.make(sampleWeek(), now: day(8, 20), calendar: cal)
        let titles = ["today": "Сьогодні", "tails": "Хвости", "agent": "Агент", "meetings": "Міти", "base": "База"]
        let rows = w.rows(conversations: 9, title: { titles[$0] ?? $0 }, moduleTitle: { $0 == "english" ? "Англійська" : $0 })
        #expect(rows.map(\.title) == ["Сьогодні", "Хвости", "Агент", "⌥Space", "Модулі", "База, Міти"])
        #expect(rows[0].detail.hasSuffix("% часу · щодня"))
        #expect(rows[1].detail.hasSuffix("· 5 днів"))
        #expect(rows[2].detail.hasSuffix("· 9 розмов"))
        #expect(rows[3].detail == "14 разів на день · ≈ 2 с")
        #expect(rows[4].detail.hasPrefix("Англійська · "))
        #expect(rows[5].detail.hasPrefix("разом "))
        #expect(UsageWeek.make(UsageStats(), now: day(8), calendar: cal).rows(conversations: 0, title: { $0 }, moduleTitle: { $0 }).isEmpty)
    }

    @Test func sharePayloadHasOnlyNumbersAndCodes() {
        let w = UsageWeek.make(sampleWeek(), now: day(8, 20), calendar: cal)
        let records = [
            AgentRunRecord(id: "a", kind: .zvodka, startedAt: day(3), status: .success, costUSD: 0.4),
            AgentRunRecord(id: "b", kind: .custom(prompt: "секрет про me/med"), startedAt: day(4), status: .error,
                           resultText: "API Error: Connection error.", costUSD: 0.111),
            AgentRunRecord(id: "c", kind: .zvodka, startedAt: day(1), status: .error, resultText: "x"),   // минулий тиждень
        ]
        let share = UsageShare.make(week: w, version: "0.4", records: records, findings: [.accepted, .applied, .rejected, .proposed], calendar: cal)
        #expect(share.zvodka_runs == 1 && share.cost_usd == 0.51 && share.error_codes == ["network": 1])
        #expect(share.accepted_share == 0.67)
        #expect(share.minutes_by_section["modules"] != nil && share.minutes_by_section.keys.allSatisfy { !$0.contains(":") })
        let json = share.json()
        #expect(!json.contains("english") && !json.contains("секрет") && !json.contains("med") && json.contains("\"app_version\" : \"0.4\""))
        #expect(UsageShare.errorCode("Claude AI usage limit reached|1762628400") == "limit_usage")
        #expect(UsageShare.errorCode("OAuth session expired") == "login")
    }

    @Test func shareModulesOptIn() {
        var w = UsageWeek.make(sampleWeek(), now: day(8, 20), calendar: cal)
        w.sections.append(.init(key: "module:meetings-prep", seconds: 600, days: 1))
        let s = UsageShare.make(week: w, version: "0.9", records: [], findings: [], modules: true, calendar: cal)
        #expect(s.minutes_by_section["module:meetings_prep"] == 10 && s.minutes_by_section["module:own"] != nil)
        #expect(!s.json().contains("english") && s.minutes_by_section["modules"] == nil)
        #expect(s.minutes_by_section.keys.allSatisfy { $0.range(of: "^[a-z_:]{1,40}$", options: .regularExpression) != nil })
    }
}
