import Foundation
import Testing
@testable import ZvodCore

struct OnboardingBatchTests {
    @Test func reminderOncePerDayAfterLater() {
        let cal = Calendar.local
        let morning = cal.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 9))!
        let noon = cal.date(from: DateComponents(year: 2026, month: 11, day: 20, hour: 12))!
        #expect(!OnboardingReminder.due(later: true, done: false, hasDraft: true, lastDay: nil, now: morning, calendar: cal))
        #expect(OnboardingReminder.due(later: true, done: false, hasDraft: true, lastDay: "2026-11-19", now: noon, calendar: cal))
        #expect(!OnboardingReminder.due(later: true, done: false, hasDraft: true, lastDay: "2026-11-20", now: noon, calendar: cal))
        #expect(!OnboardingReminder.due(later: false, done: false, hasDraft: true, lastDay: nil, now: noon, calendar: cal))
        #expect(!OnboardingReminder.due(later: true, done: true, hasDraft: true, lastDay: nil, now: noon, calendar: cal))
        var d = OnboardingDraft(); d.step = 4
        #expect(OnboardingReminder.body(d) == "Ти зупинився на «Джерела» — лишилось ~3 хвилини.")
    }

    @Test func askedModulePrompt() {
        let p = AppPrompts.moduleFromWords("трекер звичок\nз серіями")
        #expect(p.contains("«трекер звичок; з серіями»") && p.contains(AgentPlugin.moduleSkillRef))
    }
}
