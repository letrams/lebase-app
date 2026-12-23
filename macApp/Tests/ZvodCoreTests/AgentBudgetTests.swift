import Foundation
import Testing
@testable import ZvodCore

@Suite struct AgentBudgetTests {
    var cal: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Kyiv")!; return c }
    var now: Date { cal.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 15))! }
    func at(_ h: Int, day: Int = 8) -> Date { cal.date(from: DateComponents(year: 2026, month: 11, day: day, hour: h))! }

    func rec(_ id: String, _ kind: AgentJobKind = .custom(prompt: "x"), at d: Date, cost: Double?, key: Bool? = nil,
             status: AgentRunStatus = .success, session: String? = nil, dir: String? = nil) -> AgentRunRecord {
        AgentRunRecord(id: id, kind: kind, startedAt: d, status: status, sessionId: session, costUSD: cost, apiKey: key, configDir: dir)
    }

    @Test func spentCountsOnlyApiKeyRunsToday() {
        let r = [rec("a", at: at(9), cost: 0.5, key: true),
                 rec("b", at: at(10), cost: 1.25, key: true),
                 rec("b", at: at(10), cost: 1.25, key: true),          // той самий запуск двічі (історія + живий)
                 rec("c", at: at(11), cost: 3, key: false),            // підписка
                 rec("d", at: at(12), cost: 2),                        // старий запис без поля
                 rec("e", at: at(9, day: 7), cost: 4, key: true)]      // учора
        #expect(abs(AgentBudget.spentToday(r, now: now, calendar: cal) - 1.75) < 0.0001)
        #expect(AgentBudget.runsToday(r, now: now, calendar: cal) == 4)
    }

    @Test func resumedTurnCostsOnlyItsShare() {
        // 11.11, розмова про модуль: CLI віддавав накопичене за сесію.
        var first = rec("a", at: at(9), cost: 0.275, key: true, session: "s1")
        first.sessionCostUSD = 0.275
        #expect(RunCost.turn(total: 0.275, sessions: ["s1", nil], earlier: []) == 0.275)
        let second = RunCost.turn(total: 0.52, sessions: ["s1", "s1"], earlier: [first])!
        #expect(abs(second - 0.245) < 0.0001)
        var b = rec("b", .reply(sessionId: "s1", text: "далі"), at: at(10), cost: second, key: true, session: "s1")
        b.sessionCostUSD = 0.52
        #expect(abs(RunCost.turn(total: 0.59, sessions: ["s1", "s1"], earlier: [first, b])! - 0.07) < 0.0001)
        // Старий запис без `sessionCostUSD`: його costUSD і є накопиченим.
        let old = rec("o", at: at(8), cost: 1.2, session: "s2")
        #expect(abs(RunCost.turn(total: 1.5, sessions: ["s2"], earlier: [old, first])! - 0.3) < 0.0001)
        // Відповідь видала нову сесію s3 — рахуємо від тієї, яку продовжували.
        #expect(abs(RunCost.turn(total: 1.5, sessions: ["s3", "s2"], earlier: [old])! - 0.3) < 0.0001)
        // Число менше за нараховане — не накопичене, беремо як є; чужа сесія не впливає.
        #expect(RunCost.turn(total: 0.4, sessions: ["s2"], earlier: [old]) == 0.4)
        #expect(RunCost.turn(total: 0.4, sessions: ["s9"], earlier: [old, first]) == 0.4)
        #expect(RunCost.turn(total: nil, sessions: ["s1"], earlier: [first]) == nil)
    }

    @Test func lostSessionIsOnlyAFailedResumeWithoutTurns() {
        let lost = "No conversation found with session ID: 598c711e-98a0-4bcf-9830-d76bdecb95c9"
        func r(_ kind: AgentJobKind, _ status: AgentRunStatus, _ text: String?, turns: Int?) -> AgentRunRecord {
            AgentRunRecord(id: "x", kind: kind, startedAt: at(9), status: status, resultText: text, turns: turns)
        }
        let resume = AgentJobKind.thread(threadId: "t", title: "т", text: "далі", prompt: "далі", sessionId: "598c")
        let fresh = AgentJobKind.thread(threadId: "t", title: "т", text: "далі", prompt: "…", sessionId: nil)
        #expect(r(resume, .error, lost, turns: 0).lostSession)
        #expect(r(resume, .error, lost, turns: nil).lostSession)
        #expect(!r(fresh, .error, lost, turns: 0).lostSession)          // нова сесія — повторювати нічого
        #expect(!r(resume, .error, "Invalid API key", turns: 0).lostSession)
        #expect(!r(resume, .success, lost, turns: 3).lostSession)       // агент просто процитував цей текст
    }

    @Test func checkUsesDollarsWithApiKey() {
        let r = [rec("a", at: at(9), cost: 3, key: true), rec("b", at: at(10), cost: 2.1, key: true)]
        #expect(AgentBudget.check(r, usesApiKey: true, runLimit: 1, usdLimit: 5, now: now, calendar: cal)
                == .dailyCost(spent: 5.1, limit: 5))
        #expect(AgentBudget.check(r, usesApiKey: true, runLimit: 1, usdLimit: 5, extraUSD: 5, now: now, calendar: cal) == nil)
        #expect(AgentBudget.check(r, usesApiKey: true, runLimit: 1, usdLimit: 0, now: now, calendar: cal) == nil)
    }

    @Test func checkUsesRunsWithSubscription() {
        let r = [rec("a", at: at(9), cost: 3), rec("b", at: at(10), cost: 2)]
        #expect(AgentBudget.check(r, usesApiKey: false, runLimit: 2, usdLimit: 1, now: now, calendar: cal) == .daily(used: 2, limit: 2))
        #expect(AgentBudget.check(r, usesApiKey: false, runLimit: 2, usdLimit: 1, extraRuns: 10, now: now, calendar: cal) == nil)
        #expect(AgentBudget.check(r, usesApiKey: false, runLimit: 0, usdLimit: 0, now: now, calendar: cal) == nil)
        #expect(AgentLimit.dailyCost(spent: 5.1, limit: 5).title == "Денний ліміт Lebase · $5.10 з $5.00")
        #expect(AgentLimit.dailyCost(spent: 1, limit: 1).isDaily && AgentLimit.daily(used: 1, limit: 1).isDaily && !AgentLimit.credits.isDaily)
    }

    @Test func estimateAveragesSameKind() {
        let task = AgentJobKind.task(text: "t", project: nil)
        var r = [rec("z", .zvodka, at: at(8), cost: 9),
                 rec("r", task, at: at(9), cost: nil, status: .running),
                 rec("x", task, at: at(7), cost: 0)]                    // нуль — не рахуємо
        for i in 0..<12 { r.append(rec("t\(i)", task, at: at(1).addingTimeInterval(Double(i) * 60), cost: i < 2 ? 100 : 0.4)) }
        // останні 10 — усі по 0.40; два найстаріші по $100 за межами вікна
        #expect(abs((AgentBudget.estimate(for: .task(text: "інше", project: "me"), in: r) ?? 0) - 0.4) < 0.0001)
        #expect(AgentBudget.estimate(for: .zvodka, in: r) == 9)
        #expect(AgentBudget.estimate(for: .inbox, in: r) == nil)
        #expect(AgentBudget.usd(0.4) == "$0.40")
    }

    @Test func profileRouteResolve() {
        let home = NSHomeDirectory()
        let origin = rec("o", .custom(prompt: "x"), at: at(9), cost: 1, session: "s1", dir: home + "/.claude-work")
        let reply = AgentJobKind.reply(sessionId: "s1", text: "ще")
        // відповідь — профілем сесії, разове перемикання не діє
        #expect(AgentProfileRoute.resolve(reply, projectDir: nil, override: .some(nil), records: [origin]) == home + "/.claude-work")
        // старий запис без поля — профіль сфери
        let old = rec("o", .custom(prompt: "x"), at: at(9), cost: 1, session: "s1")
        #expect(AgentProfileRoute.resolve(reply, projectDir: "/p", records: [old]) == "/p")
        let typical = rec("o", .custom(prompt: "x"), at: at(9), cost: 1, session: "s1", dir: "")
        #expect(AgentProfileRoute.resolve(reply, projectDir: "/p", records: [typical]) == nil)
        let job = AgentJobKind.task(text: "t", project: "work")
        #expect(AgentProfileRoute.resolve(job, projectDir: "/p") == "/p")
        #expect(AgentProfileRoute.resolve(job, projectDir: "/p", override: .some(nil)) == nil)
        #expect(AgentProfileRoute.resolve(job, projectDir: nil, override: .some("/w")) == "/w")
    }

    @Test func profileAlternatives() {
        let home = NSHomeDirectory()
        let job = AgentJobKind.task(text: "t", project: nil)
        let alts = AgentProfileRoute.alternatives(for: job, current: nil, configured: ["~/.claude-work", home + "/.claude-work/", "~/.claude-fl"])
        #expect(alts == [home + "/.claude-fl", home + "/.claude-work"])
        #expect(AgentProfileRoute.alternatives(for: job, current: "~/.claude-work", configured: ["~/.claude-work"]) == [nil])
        #expect(AgentProfileRoute.alternatives(for: job, current: nil, configured: []).isEmpty)
        #expect(AgentProfileRoute.alternatives(for: .reply(sessionId: "s", text: "x"), current: nil, configured: ["~/.claude-work"]).isEmpty)
        #expect(AgentProfileRoute.shortName("~/.claude-work") == "work")
        #expect(AgentProfileRoute.shortName(nil) == "типовий")
        #expect(AgentProfileRoute.shortName("~/.claude") == "типовий")
        #expect(AgentProfileRoute.shortName("/Volumes/x/claude-cfg") == "claude-cfg")
    }

    @Test func recordFieldsRoundTripAndOldRecords() throws {
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let r = rec("a", at: at(9), cost: 1, key: true, dir: "")
        let back = try d.decode(AgentRunRecord.self, from: e.encode(r))
        #expect(back.apiKey == true && back.configDir == "")
        let old = #"{"id":"x","kind":{"zvodka":{}},"startedAt":"2026-11-08T09:00:00Z","status":"success","changedFiles":[]}"#
        let o = try d.decode(AgentRunRecord.self, from: Data(old.utf8))
        #expect(o.apiKey == nil && o.configDir == nil)
    }
}

@Suite struct ClaudeEngineTests {
    // `claude auth status` (Claude Code 2.1.319) — зразки виводу.
    static let max = """
    {
      "loggedIn": true,
      "authMethod": "claude.ai",
      "apiProvider": "firstParty",
      "configDirectory": "/Users/o/.claude",
      "loginExpiresAt": "2026-12-03T22:56:34.743Z",
      "email": "olena@example.com",
      "orgName": "olena@example.com's Organization",
      "subscriptionType": "max",
      "storedClaudeAiLogin": true,
      "planTier": "max_5x"
    }
    """
    static let out = #"{"loggedIn": false, "authMethod": "none", "apiProvider": "firstParty", "loginExpiresAt": null}"#
    static let key = #"{"loggedIn": true, "authMethod": "api_key", "apiProvider": "firstParty", "loginExpiresAt": null, "apiKeySource": "ANTHROPIC_API_KEY"}"#

    @Test func parseAuthStatus() {
        let m = ProfileAuth.parseFull(Self.max)
        #expect(m.loggedIn == true && m.account == "olena@example.com" && m.plan == "Max")
        let o = ProfileAuth.parseFull(Self.out)
        #expect(o.loggedIn == false && o.account == nil && o.plan == nil)
        #expect(ProfileAuth.parseFull(Self.key).plan == "API-ключ")
        #expect(ProfileAuth.parseFull(#"{"loggedIn":true,"subscriptionType":"pro"}"#).plan == "Pro")
        #expect(ProfileAuth.parseFull("Not logged in").loggedIn == nil)
        var p = ProfileAuth(account: "olena@example.com"); p.plan = "Max"
        #expect(p.accountLabel == "olena@example.com · Max")
        #expect(ProfileAuth(loggedIn: false).accountLabel == nil)
    }

    @Test func version() {
        #expect(ClaudeEngine.parseVersion("2.1.319 (Claude Code)\n") == "2.1.319")
        #expect(ClaudeEngine.parseVersion("command not found") == nil)
        #expect(ClaudeEngine.shortVersion("2.1.319") == "2.1")
    }

    @Test func subtitleAndBadge() {
        var p = ProfileAuth(); p.plan = "Max"
        #expect(ClaudeEngine.subtitle(found: true, version: "2.1.319", profile: p) == "Claude Code 2.1, підписка Max")
        #expect(ClaudeEngine.subtitle(found: true, version: nil, profile: nil) == "Claude Code")
        #expect(ClaudeEngine.subtitle(found: false, version: nil, profile: nil) == "Claude Code не знайдено на цьому Mac")
        #expect(ClaudeEngine.badge(found: true, profile: p, checking: false) == .loggedIn)
        #expect(ClaudeEngine.badge(found: true, profile: ProfileAuth(loggedIn: false), checking: false) == .loggedOut)
        #expect(ClaudeEngine.badge(found: true, profile: nil, checking: true) == .checking)
        #expect(ClaudeEngine.badge(found: false, profile: p, checking: false) == .missing)
        #expect(ClaudeEngine.Badge.loggedIn.title == "увійдено")
    }
}
