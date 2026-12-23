import Foundation
import Testing
@testable import ZvodCore

/// Скорочення онбордингу 30.11: крок «Допоможи розробці» (8) — перед «Планом», лише коли збірка має бекенд.
@Suite struct OnboardingSlimTests {
    @Test func statsStepBeforePlan() {
        #expect(OnboardingDraft.order(path: .fresh, stats: true) == [0, 1, 2, 3, 4, 5, 6, 8, 7])
        #expect(OnboardingDraft.order(path: .existing, stats: true) == [0, 1, 5, 2, 3, 4, 6, 8, 7])
        #expect(OnboardingDraft.order(path: .fresh, stats: false) == [0, 1, 2, 3, 4, 5, 6, 7])
    }

    @Test func titlesAndUnknownStep() {
        #expect(OnboardingDraft.title(8) == "Допоможи розробці")
        #expect(OnboardingDraft.title(42) == "План")
        #expect(OnboardingDraft.stepShort.count == OnboardingDraft.stepTitles.count)
    }

    @Test func noStatsStepFallsToPlan() {
        // Без кроку «Допоможи розробці» (тести — без бекенду) збережений крок 8 веде на «План», а не ламає позицію.
        var d = OnboardingDraft(); d.step = 8
        #expect(d.position == d.order.count - 1)
        d.goNext(); #expect(d.step == OnboardingDraft.planStep)
    }

    @Test func shareStatsDefaultsToNothingChosen() throws {
        let d = OnboardingDraft()
        #expect(d.shareStats == nil)
        let data = try JSONEncoder().encode(d)
        #expect(try JSONDecoder().decode(OnboardingDraft.self, from: data).shareStats == nil)
    }
}
