import Foundation
import Testing
@testable import ZvodCore

/// MOD-21: `lebase.agent()` — лише з підтвердженням, крім свого синку.
@Suite struct ModuleAgentAskTests {
    @Test func freeTextNeedsConfirmation() {
        #expect(ModuleAgentAsk.decide(text: "  Поясни пропозиції  ", moduleId: "sprint-plan", pending: false) == .ask("Поясни пропозиції"))
    }

    @Test func ownSyncGoesWithoutDialog() {
        #expect(ModuleAgentAsk.decide(text: "[синк модуля code-review] Онови дані", moduleId: "code-review", pending: false) == .sync)
        #expect(ModuleAgentAsk.decide(text: "[синк модуля code-review] Онови дані", moduleId: "code-review", pending: true) == .sync)
    }

    @Test func otherModuleSyncMarkerIsJustText() {
        #expect(ModuleAgentAsk.decide(text: "[синк модуля english] x", moduleId: "evil", pending: false) == .ask("[синк модуля english] x"))
    }

    @Test func rejectsEmptyHugeAndFlood() {
        #expect(ModuleAgentAsk.decide(text: "   ", moduleId: "m", pending: false) == .reject("порожній текст"))
        if case .reject = ModuleAgentAsk.decide(text: String(repeating: "а", count: ModuleAgentAsk.maxText + 1), moduleId: "m", pending: false) {} else {
            Issue.record("задовгий текст пройшов")
        }
        if case .reject = ModuleAgentAsk.decide(text: "ще одна", moduleId: "m", pending: true) {} else { Issue.record("другий діалог поверх першого") }
    }

    @Test func taskKeepsModuleName() {
        #expect(ModuleAgentAsk.task(module: "Спринт", text: "x") == "Модуль «Спринт»: x")
    }

    // MARK: MOD-21a — «Не питати»

    private func manifest(version: Int = 2, origin: String? = nil) throws -> ModuleManifest {
        let o = origin.map { #","origin":"\#($0)""# } ?? ""
        return try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id":"code-review","name":"Code Review","version":\#(version),"apiVersion":1,"placement":{"tab":true},"reads":[],"writes":[]\#(o)}"#.utf8))
    }

    @Test func trustedGoesWithoutDialogButLimitsStay() {
        #expect(ModuleAgentAsk.decide(text: " x ", moduleId: "m", pending: true, trusted: true) == .trusted("x"))
        #expect(ModuleAgentAsk.decide(text: " ", moduleId: "m", pending: false, trusted: true) == .reject("порожній текст"))
        if case .reject = ModuleAgentAsk.decide(text: String(repeating: "а", count: ModuleAgentAsk.maxText + 1), moduleId: "m", pending: false, trusted: true) {} else {
            Issue.record("задовгий текст пройшов з довірою")
        }
    }

    @Test func trustOnlyForOwnModuleAndSameVersion() throws {
        let own = try manifest(version: 2)
        let day = try #require(DateFormats.isoDay.date(from: "2026-11-18"))
        var st = ModuleState(id: own.id)
        #expect(!ModuleAgentAsk.isTrusted(own, state: st))
        #expect(ModuleAgentAsk.trustLine(own, state: st) == nil)
        st.agentTrust = ModuleAgentAsk.trust(own, state: st, now: day)
        #expect(st.agentTrust == ModuleAgentTrust(version: 2, since: "2026-11-18"))
        #expect(ModuleAgentAsk.isTrusted(own, state: st))
        #expect(ModuleAgentAsk.trustLine(own, state: st) == "без питань · з 18.11")
        // Нова версія модуля — довіра скидається, рядка в «Дозволах» немає.
        let next = try manifest(version: 3)
        #expect(!ModuleAgentAsk.isTrusted(next, state: st))
        #expect(ModuleAgentAsk.trustLine(next, state: st) == nil)
        // З шаблону — теж свій.
        #expect(ModuleAgentAsk.canTrust(try manifest(origin: "template"), state: nil))
    }

    @Test func importedNeverTrusted() throws {
        let imp = try manifest(version: 2, origin: "import")
        #expect(ModuleAgentAsk.isImported(imp))
        #expect(ModuleAgentAsk.trust(imp, state: nil) == nil)
        var st = ModuleState(id: imp.id)
        st.agentTrust = ModuleAgentTrust(version: 2, since: "2026-11-18")
        #expect(!ModuleAgentAsk.isTrusted(imp, state: st))
        // Імпорт поверх свого модуля тієї ж версії — довіра знімається.
        ModuleScriptGate.afterImport(imp, &st)
        #expect(st.agentTrust == nil)
        // 19.11: перша зміна агентом прибрала `origin: import` (MOD-11b) — для довіри модуль однаково імпортований.
        let changed = try manifest(version: 3)
        #expect(st.everImported == true)
        #expect(ModuleAgentAsk.isImported(changed, state: st))
        #expect(!ModuleAgentAsk.canTrust(changed, state: st))
        #expect(ModuleAgentAsk.trust(changed, state: st) == nil)
        st.agentTrust = ModuleAgentTrust(version: 3, since: "2026-11-19")
        #expect(!ModuleAgentAsk.isTrusted(changed, state: st))
    }

    @Test func longTextGetsShowAll() {
        #expect(!ModuleAgentAsk.isLong("коротко"))
        #expect(!ModuleAgentAsk.isLong("1\n2\n3"))
        #expect(ModuleAgentAsk.isLong("1\n2\n3\n4"))
        #expect(ModuleAgentAsk.isLong(String(repeating: "а", count: 151)))
        #expect(ModuleAgentAsk.showAll(String(repeating: "а", count: 412)) == "Показати все (412 символів)")
    }
}
