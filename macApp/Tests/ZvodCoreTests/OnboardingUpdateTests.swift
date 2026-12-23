import Testing
@testable import ZvodCore

/// ONB-00c (23.11): картка оновлення в майстрі.
@Suite struct OnboardingUpdateTests {
    typealias C = OnboardingUpdate.Card

    @Test func offerOnlyAfterModulesChecked() {
        let card = { (p: UpdatePhase) in OnboardingUpdate.card(phase: p, started: false, failed: false, declined: false, lastVersion: nil) }
        #expect(card(.current) == nil)
        #expect(card(.checking) == nil)
        #expect(card(.checkingModules(version: "0.9.5", done: 1, total: 3)) == nil, "перевірка модулів ще йде — чекаємо")
        #expect(card(.available(version: "0.9.5", modules: 2, adapt: 0)) == .offer(version: "0.9.5"))
        #expect(card(.readyToRelaunch(version: "0.9.5")) == .offer(version: "0.9.5"))
        #expect(OnboardingUpdate.card(phase: .available(version: "0.9.5", modules: 0, adapt: 0), started: false, failed: false, declined: true, lastVersion: nil) == nil)
        #expect(C.offer(version: "1").blocksStep && !C.downloading(version: "1", fraction: nil).blocksStep)
    }

    @Test func installFlow() {
        let card = { (p: UpdatePhase, failed: Bool) in OnboardingUpdate.card(phase: p, started: true, failed: failed, declined: false, lastVersion: "0.9.5") }
        #expect(card(.downloading(version: "0.9.5", fraction: 0.5), false) == .downloading(version: "0.9.5", fraction: 0.5))
        #expect(card(.installing(version: "0.9.5"), false) == .installing(version: "0.9.5"))
        #expect(card(.readyToRelaunch(version: "0.9.5"), false) == .installing(version: "0.9.5"))
        #expect(card(.current, true) == .failed(version: "0.9.5"), "Sparkle повернув помилку — картка лишається з «Ще раз»")
        #expect(card(.current, false) == .downloading(version: "0.9.5", fraction: nil))
    }

    @Test func texts() {
        #expect(OnboardingUpdate.progress(received: 11 * 1_048_576, expected: 18 * 1_048_576) == "11 з 18 МБ")
        #expect(OnboardingUpdate.progress(received: 5, expected: 0) == nil)
        #expect(OnboardingUpdate.resumedLine(version: "0.9.4", step: "Джерела") == "Lebase 0.9.4 — продовжуємо з кроку «Джерела». Усе вибране на місці.")
    }
}
