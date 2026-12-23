import Foundation
import Testing
@testable import ZvodCore

struct FirstRunTests {
    private func tmpBase() -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("firstrun-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    @Test func newBaseStartsFirstDayAndWeek() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let s = FirstRun.initial(hasHistory: false, now: now)
        #expect(FirstRun.isFirstDay(s, zvodkaRuns: 0))
        #expect(!FirstRun.isFirstDay(s, zvodkaRuns: 1))
        #expect(FirstRun.weekVisible(s, now: now.addingTimeInterval(86400)))
        #expect(!FirstRun.weekVisible(s, now: now.addingTimeInterval(8 * 86400)))
        #expect(!s.welcomeBack)
    }

    @Test func baseWithHistoryWelcomesBackWithoutExplanations() {
        let s = FirstRun.initial(hasHistory: true)
        #expect(!FirstRun.isFirstDay(s, zvodkaRuns: 0))
        #expect(!FirstRun.weekVisible(s))
        #expect(s.welcomeBack)
        #expect(!FirstRun.showsFirstDataHint(s, section: "tails", hasData: true))
    }

    @Test func weekHidesWhenAllDoneOrDismissed() {
        var s = FirstRun.initial(hasHistory: false)
        s.week.done = FirstRun.Step.allCases.map(\.rawValue)
        #expect(!FirstRun.weekVisible(s))
        s.week.done = []; s.week.dismissed = true
        #expect(!FirstRun.weekVisible(s))
    }

    @Test func firstDataHintOnceAfterIntro() {
        var s = FirstRun.initial(hasHistory: false)
        #expect(!FirstRun.showsFirstDataHint(s, section: "tails", hasData: true))   // пояснення ще не бачили
        s.seenIntro = ["tails"]
        #expect(FirstRun.showsFirstDataHint(s, section: "tails", hasData: true))
        #expect(!FirstRun.showsFirstDataHint(s, section: "tails", hasData: false))
        s.firstDataHint = ["tails"]
        #expect(!FirstRun.showsFirstDataHint(s, section: "tails", hasData: true))
        let r = FirstRun.resetIntro(s)
        #expect(r.seenIntro.isEmpty && r.firstDataHint.isEmpty)
    }

    @Test func historyIgnoresRulesFromOnboarding() throws {
        let b = tmpBase()
        let z = b.appendingPathComponent(".lebase/zvodka")
        try FileManager.default.createDirectory(at: z, withIntermediateDirectories: true)
        try "- правило".write(to: z.appendingPathComponent("rules.md"), atomically: true, encoding: .utf8)
        try "{}".write(to: z.appendingPathComponent("state.json"), atomically: true, encoding: .utf8)
        #expect(!FirstRun.hasHistory(lebase: b))
        try "{}".write(to: z.appendingPathComponent("2026-11-20-0900.json"), atomically: true, encoding: .utf8)
        #expect(FirstRun.hasHistory(lebase: b))
    }

    @Test func saveKeepsOtherKeysAndRoundTrips() throws {
        let b = tmpBase()
        let url = b.appendingPathComponent(FirstRun.relativePath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #"{"other": 1}"#.write(to: url, atomically: true, encoding: .utf8)
        var s = FirstRun.initial(hasHistory: false, now: Date(timeIntervalSince1970: 1_800_000_000))
        s.week.done = ["quick"]
        FirstRun.save(s, lebase: b)
        #expect(FirstRun.load(lebase: b) == s)
        let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        #expect(obj?["other"] as? Int == 1)
    }

    @Test func saveSkipsMissingBase() {
        let b = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString)")
        FirstRun.save(FirstRunState(), lebase: b)
        #expect(!FileManager.default.fileExists(atPath: b.path))
    }

    @Test func sectionTextsHaveAllParts() {
        for i in SectionIntro.all {
            #expect(!i.what.isEmpty && !i.from.isEmpty && (1...3).contains(i.hints.count), "\(i.id)")
        }
    }

    @Test func firstZbirEstimate() {
        #expect(FirstZbir.estimate(sources: 4, days: 7, apiKey: true) == "≈ 5–7 хв · близько $0.30 з API-ключа")
        #expect(FirstZbir.estimate(sources: 4, days: 7, apiKey: false).hasSuffix("частина ліміту підписки"))
        #expect(FirstZbir.estimate(sources: 0, days: 3, apiKey: false).hasPrefix("≈ 2–"))
    }

    @Test func whyModes() {
        #expect(FirstZbir.showsWhy(mode: "auto", shown: 9))
        #expect(!FirstZbir.showsWhy(mode: "auto", shown: 10))
        #expect(FirstZbir.showsWhy(mode: "always", shown: 99))
        #expect(!FirstZbir.showsWhy(mode: "never", shown: 0))
    }

    @Test func zvodkaCommandDepthOnlyWhenGiven() {
        #expect(ZvodkaSkill.command(ownSkill: false, mode: "propose", trigger: "вручну", depth: 3) == "/lebase:zvodka режим=propose запуск=вручну глибина=3")
        #expect(!ZvodkaSkill.command(ownSkill: true, mode: "auto", trigger: "розклад").contains("глибина"))
        #expect(ZvodkaSkill.text.contains("\"why\"") && ZvodkaSkill.text.contains("глибина"))
    }

    @Test func findingWhyDecodesAndIsOptional() throws {
        let f = try JSONDecoder().decode(ZvodkaFinding.self, from: Data(#"{"id": "a", "kind": "task", "title": "T", "status": "proposed", "why": "бо так"}"#.utf8))
        #expect(f.why == "бо так")
        let g = try JSONDecoder().decode(ZvodkaFinding.self, from: Data(#"{"id": "a", "kind": "task", "title": "T", "status": "proposed"}"#.utf8))
        #expect(g.why == nil)
    }

    @Test func sourceBindingsDedupeKeepsFirst() {
        let a = LebaseConfig.SourceBinding(name: "module:rates", role: "other", enabled: true)
        var b = a; b.enabled = false
        let c = LebaseConfig.SourceBinding(name: "slack", role: "chats", enabled: true)
        let out = SourcesBoard.dedupedBindings([a, c, b, a])
        #expect(out.map(\.name) == ["module:rates", "slack"])
        #expect(out[0].enabled)
    }
}

/// MAIN-01g: нагадування про імпорт після першого тижня.
@Suite struct ImportRemindTests {
    let start = Calendar.local.date(from: DateComponents(year: 2026, month: 11, day: 16, hour: 9))!   // пн
    func state(_ kinds: [ImportKind], dismissed: Bool = false) -> FirstRunState {
        var s = FirstRunState()
        s.week = .init(startedAt: start, dismissed: dismissed, done: FirstRun.Step.allCases.map(\.rawValue), importReminders: kinds.map(\.rawValue))
        return s
    }
    func at(day: Int, hour: Int) -> Date { Calendar.local.date(byAdding: .day, value: day, to: start)!.addingTimeInterval(Double(hour - 9) * 3600) }

    @Test func lineAfterChecklistHiddenUntil30Days() {
        // Чекліст ще видно (усе зроблено, але нагадування є — він тримається) — рядка немає.
        #expect(!FirstRun.importLineVisible(state([.keep]), now: at(day: 1, hour: 12)))
        // × на чеклісті — рядок одразу; 8-й день — теж; 31-й — ні.
        #expect(FirstRun.importLineVisible(state([.keep], dismissed: true), now: at(day: 1, hour: 12)))
        #expect(FirstRun.importLineVisible(state([.keep]), now: at(day: 8, hour: 12)))
        #expect(!FirstRun.importLineVisible(state([.keep]), now: at(day: 31, hour: 12)))
        #expect(!FirstRun.importLineVisible(state([], dismissed: true), now: at(day: 8, hour: 12)))
    }

    @Test func notifyOnceOnDay3WorkHours() {
        let s = state([.keep])
        #expect(!FirstRun.importNotifyDue(s, now: at(day: 2, hour: 12)))
        #expect(!FirstRun.importNotifyDue(s, now: at(day: 3, hour: 9)))   // до 10:00
        #expect(FirstRun.importNotifyDue(s, now: at(day: 3, hour: 10)))   // чт 10:00
        #expect(!FirstRun.importNotifyDue(s, now: at(day: 5, hour: 12)))  // сб
        var sent = s; sent.week.importNotifiedAt = at(day: 3, hour: 10)
        #expect(!FirstRun.importNotifyDue(sent, now: at(day: 4, hour: 12)))
    }

    @Test func texts() {
        #expect(FirstRun.importLine([.keep]) == ("Архів Google Takeout прийшов?", "Перенеси Google Keep у Lebase"))
        #expect(FirstRun.importLine([.keep, .notion]) == ("Чекаю експорти:", "Google Keep, Notion"))
        #expect(FirstRun.importNotice([.keep]) == ("Архів Google Takeout уже мав прийти", "Перенести Google Keep у Lebase?"))
        #expect(FirstRun.importNotice([.keep, .notion]).title == "Експорти вже мали прийти")
        #expect(FirstRun.importNotice([.keep, .notion]).body == "Перенести Google Keep і Notion у Lebase?")
        #expect(NoticeCategory.response(category: "importRemind", action: "later", thread: nil, commit: nil, text: nil) == .none)
        #expect(NoticeCategory.response(category: "importRemind", action: "x", thread: nil, commit: nil, text: nil) == .pickImport)
    }
}
