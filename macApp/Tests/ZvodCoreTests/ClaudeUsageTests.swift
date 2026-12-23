import Foundation
import Testing
@testable import ZvodCore

@Suite struct ClaudeUsageTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Kyiv")!; return c }
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 14, minute: 0))! }

    func line(five: Double, fiveReset: Date, week: Double, weekReset: Date, status: String = "allowed") -> String {
        let f = Int(fiveReset.timeIntervalSince1970), w = Int(weekReset.timeIntervalSince1970)
        return #"{"type":"rate_limit_event","rate_limit_info":{"status":"\#(status)","resetsAt":\#(f),"rateLimitType":"five_hour","overageStatus":"rejected","isUsingOverage":false,"unifiedWindows":{"five_hour":{"utilization":\#(five),"resetsAt":\#(f),"status":"allowed"},"seven_day":{"utilization":\#(week),"resetsAt":\#(w),"status":"allowed"}}},"uuid":"u","session_id":"s"}"#
    }

    @Test func parseUnified() throws {
        let r5 = now.addingTimeInterval(2 * 3600 + 40 * 60)   // 16:40
        let r7 = cal.date(from: DateComponents(year: 2026, month: 11, day: 13, hour: 9, minute: 0))!   // пт
        let u = try #require(ClaudeUsage.parse(line: line(five: 0.21, fiveReset: r5, week: 0.65, weekReset: r7), observedAt: now))
        #expect(u.fiveHour?.percent == "21%")
        #expect(u.sevenDay?.percent == "65%")
        #expect(u.title(now: now) == "Ліміт Claude · 5 год 21% · тиждень 65%")
        #expect(u.title(profile: "work", now: now) == "Ліміт Claude · work · 5 год 21% · тиждень 65%")
        #expect(u.resets(now: now, calendar: cal) == "5 год — до 16:40 · тиждень — до пт 09:00")
        #expect(!u.isNearLimit)
        #expect(u.isFresh(now: now))
    }

    @Test func legacyAndJunk() {
        let old = #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed_warning","resetsAt":1794000000,"rateLimitType":"seven_day","utilization":0.9}}"#
        let u = ClaudeUsage.parse(line: old, observedAt: now)
        #expect(u?.fiveHour == nil && u?.sevenDay?.percent == "90%")
        #expect(u?.isNearLimit == true)
        #expect(ClaudeUsage.parse(line: #"{"type":"rate_limit_event","rate_limit_info":{"status":"allowed"}}"#, observedAt: now) == nil)
        #expect(ClaudeUsage.parse(line: #"{"type":"assistant","message":"rate_limit_event"}"#, observedAt: now) == nil)
        #expect(ClaudeUsage.parse(line: "not json rate_limit_event", observedAt: now) == nil)
    }

    @Test func freshness() throws {
        let r5 = now.addingTimeInterval(3600)
        let r7 = now.addingTimeInterval(3 * 86400)
        let u = try #require(ClaudeUsage.parse(line: line(five: 0.5, fiveReset: r5, week: 0.1, weekReset: r7), observedAt: now))
        #expect(u.isFresh(now: now.addingTimeInterval(1800)))
        #expect(!u.isFresh(now: r5.addingTimeInterval(1)))   // вікно 5 год скинулось
        var stale = u
        stale.observedAt = now.addingTimeInterval(-5 * 3600 - 1)
        #expect(!stale.isFresh(now: now))
        #expect(ClaudeUsage.when(now.addingTimeInterval(86400), now: now, calendar: cal) == "завтра 14:00")
    }

    @Test func latestPerProfileSkipsApiKey() {
        func rec(_ dir: String?, apiKey: Bool?) -> AgentRunRecord {
            AgentRunRecord(id: UUID().uuidString, kind: .custom(prompt: "x"), startedAt: now, status: .success,
                           changedFiles: [], committed: nil, apiKey: apiKey, configDir: dir)
        }
        let r5 = now.addingTimeInterval(3600), r7 = now.addingTimeInterval(86400)
        let older = line(five: 0.1, fiveReset: r5, week: 0.2, weekReset: r7)
        let newer = line(five: 0.3, fiveReset: r5, week: 0.4, weekReset: r7)
        let files: [(text: String, modified: Date, record: AgentRunRecord?)] = [
            ("{\"type\":\"zvod_run\"}\n\(older)\n\(newer)", now.addingTimeInterval(-60), rec("", apiKey: false)),
            (older, now.addingTimeInterval(-600), rec("", apiKey: false)),
            (line(five: 0.99, fiveReset: r5, week: 0.99, weekReset: r7), now, rec("", apiKey: true)),   // через ключ — ні
            (older, now.addingTimeInterval(-30), rec("/Users/x/.claude-work", apiKey: nil)),
            ("без подій", now, rec("/Users/x/.claude-y", apiKey: false)),
        ]
        let out = ClaudeUsage.latest(files, now: now)
        #expect(out.count == 2)
        #expect(out.first?.configDir == "/Users/x/.claude-work")
        #expect(out.first { $0.configDir == "" }?.fiveHour?.percent == "30%")
    }

    // OUT-02b
    @Test func menuBlock() throws {
        let r5 = cal.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 18, minute: 0))!
        let r7 = cal.date(from: DateComponents(year: 2026, month: 11, day: 13, hour: 9, minute: 0))!   // пт
        let u = try #require(ClaudeUsage.parse(line: line(five: 0.21, fiveReset: r5, week: 0.65, weekReset: r7), observedAt: now))
        #expect(u.resetLabel(now: now, calendar: cal) == "скинеться о 18:00")
        #expect(u.fiveHour?.level == .ok && !u.isExhausted(now: now))
        #expect(LimitLevel(fraction: 0.88) == .near && LimitLevel(fraction: 0.79) == .ok && LimitLevel(fraction: 1) == .exhausted)

        #expect(ClaudeUsage.header(several: false, profileName: "типовий", account: "o@x.dev", plan: "Max", spheres: []) == "Ліміт Claude · Max")
        #expect(ClaudeUsage.header(several: false, profileName: "типовий", account: nil, plan: nil, spheres: []) == "Ліміт Claude")
        #expect(ClaudeUsage.header(several: true, profileName: "work", account: "olena@acme.dev", plan: "Max", spheres: ["Робота"]) == "olena@acme.dev · Max · Робота")
        #expect(ClaudeUsage.header(several: true, profileName: "work", account: nil, plan: "Pro", spheres: []) == "work · Pro")

        // Вичерпано 5 год — пауза «до 18:00 — ліміт 5 год».
        let full = try #require(ClaudeUsage.parse(line: line(five: 1.0, fiveReset: r5, week: 0.92, weekReset: r7, status: "rejected"), observedAt: now))
        #expect(full.isExhausted(now: now))
        #expect(full.fiveHour?.level == .exhausted && full.sevenDay?.level == .near)
        #expect(ClaudeUsage.pauseLine(resetsAt: r5, usage: full, now: now, calendar: cal) == "На паузі до 18:00 — ліміт 5 год")
        #expect(ClaudeUsage.pauseLine(resetsAt: nil, usage: nil, now: now, calendar: cal) == "На паузі — ліміт підписки")

        // Вичерпано тиждень — час скидання тижня.
        let week = try #require(ClaudeUsage.parse(line: line(five: 0.3, fiveReset: r5, week: 1.0, weekReset: r7), observedAt: now))
        #expect(week.resetLabel(now: now, calendar: cal) == "скинеться пт 09:00")
        #expect(ClaudeUsage.pauseLine(resetsAt: r7, usage: week, now: now, calendar: cal) == "На паузі до пт 09:00 — ліміт тижня")
    }

    @Test func apiKeyDollars() {
        func rec(_ id: String, day: Int, month: Int = 11, cost: Double, key: Bool?) -> AgentRunRecord {
            AgentRunRecord(id: id, kind: .custom(prompt: "x"), startedAt: cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: 10))!,
                           status: .success, costUSD: cost, apiKey: key)
        }
        let r = [rec("a", day: 9, cost: 6.2, key: true), rec("a", day: 9, cost: 6.2, key: true), rec("b", day: 2, cost: 77.9, key: true),
                 rec("c", day: 3, cost: 50, key: false), rec("d", day: 30, month: 10, cost: 9, key: true)]
        #expect(abs(AgentBudget.spentThisMonth(r, now: now, calendar: cal) - 84.1) < 0.0001)
        #expect(AgentBudget.monthPrefix(now, calendar: cal) == "2026-11-")
        #expect(AgentBudget.fraction(spent: 6.2, limit: 20).map { abs($0 - 0.31) < 0.0001 } == true)
        #expect(AgentBudget.fraction(spent: 30, limit: 20) == 1)
        #expect(AgentBudget.fraction(spent: 3, limit: 0) == nil)
        #expect(AgentBudget.limitLabel(20) == "ліміт $20 / день")
        #expect(AgentBudget.limitLabel(7.5) == "ліміт $7.50 / день")
        #expect(AgentBudget.limitLabel(0) == "без ліміту")
    }
}
