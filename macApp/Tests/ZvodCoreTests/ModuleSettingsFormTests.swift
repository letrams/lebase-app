import Foundation
import Testing
@testable import ZvodCore

@Suite struct ModuleSettingsFormTests {
    func manifest(_ json: String) throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8))
    }

    @Test func sectionsInOrderOfFirstAppearance() throws {
        let m = try manifest(#"""
        {"id":"english","name":"Англійська","version":3,"apiVersion":1,"placement":{"tab":true},"reads":[],"writes":[],
         "settings":[{"key":"perDay","title":"Слів на день","type":"number","section":"Навчання"},
                     {"key":"when","title":"Коли","type":"text","section":"Нагадування"},
                     {"key":"dir","title":"Напрям","type":"choice","options":["EN → UA","UA → EN"],"section":"Навчання"},
                     {"key":"misc","title":"Інше","type":"bool"}]}
        """#)
        let s = ModuleSettingsForm.sections(m.settings ?? [])
        #expect(s.map(\.title) == ["Навчання", "Нагадування", "Налаштування"])
        #expect(s[0].settings.map(\.key) == ["perDay", "dir"])
        #expect(ModuleSettingsForm.sections([]).isEmpty)
    }

    @Test func groupChoiceAndOverride() {
        #expect(ModuleSettingsForm.groupChoice("Робота") == .work)
        #expect(ModuleSettingsForm.groupChoice("особисте") == .personal)
        #expect(ModuleSettingsForm.groupChoice("Навчання") == .custom)
        #expect(ModuleSettingsForm.groupChoice(nil) == nil)
        // Та сама, що з маніфесту чи сфери, — не записується, лишається початковою.
        #expect(ModuleSettingsForm.groupOverride("Робота", derived: "Робота") == nil)
        #expect(ModuleSettingsForm.groupOverride("особисте", derived: "Робота") == "Особисте")
        #expect(ModuleSettingsForm.groupOverride("  ", derived: nil) == nil)
    }

    func entry(_ s: ModuleSyncEntry.Status, _ minutesAgo: Double) -> ModuleSyncEntry {
        ModuleSyncEntry(at: Date().addingTimeInterval(-minutesAgo * 60), status: s, note: "x")
    }

    @Test func pauseAfterFailures() {
        let e = entry(.error, 0)
        let three = [e, entry(.retry, 1), entry(.retry, 2), entry(.ok, 20)]
        #expect(ModuleSync.shouldPause(after: e, log: three, policy: .init(retries: 3), scheduled: true))
        // «не повторювати» — пауза з першої помилки; вручну — ніколи.
        #expect(ModuleSync.shouldPause(after: e, log: [e, entry(.ok, 20)], policy: .init(retries: 0), scheduled: true))
        #expect(!ModuleSync.shouldPause(after: e, log: [e, entry(.ok, 20)], policy: .init(retries: 3), scheduled: true))
        #expect(!ModuleSync.shouldPause(after: e, log: three, policy: .init(retries: 3), scheduled: false))
        let r = entry(.retry, 0)
        #expect(!ModuleSync.shouldPause(after: r, log: [r], policy: .init(retries: 0), scheduled: true))

        #expect(ModuleSync.pauseText(log: three) == "Оновлення на паузі після 3 помилок поспіль")
        #expect(ModuleSync.pauseText(log: [e, entry(.ok, 20)]) == "Оновлення на паузі після помилки")
        #expect(ModuleSync.pauseText(log: [entry(.ok, 20)]) == "Оновлення на паузі")
        #expect(ModuleSync.retryLabel == "повторити за 1 хв")
    }

    @Test func transcriptOfRun() {
        let lines = ModuleSync.transcript([
            .started(sessionId: "s"), .text("Читаю Grafana"), .toolUse(name: "Bash", summary: "curl"), .toolResult(isError: true),
            .result(AgentResult(success: false, subtype: "error_during_execution", text: "Grafana 401"))])
        #expect(lines == ["Читаю Grafana", "→ Bash curl", "  ✗ інструмент повернув помилку", "✗ error_during_execution", "Grafana 401"])
    }

    @Test func dataStepTexts() throws {
        let d = ModuleChat.DataCheck(source: "mcp:jira", kind: "external", sample: ["a", "b", "c"], total: 40)
        #expect(d.sourceTitle == "Jira")
        #expect(d.sampleNote == "Агент прочитав 3 з 40 записів, щоб показати, як виглядатимуть рядки. Усі — після «Створити модуль».")
        #expect(ModuleChat.DataCheck(source: "x.md", kind: "base", sample: ["a"]).sampleNote?.hasPrefix("Агент прочитав 1 запис,") == true)
        let new = ModuleChat.DataCheck(source: "english/words.md", kind: "new", sample: [])
        #expect(new.newNote == "Модуль сам заведе файл english/words.md і почне з порожнього списку.")
        #expect(new.sampleNote == nil)
        let grafana = ModuleChat.DataCheck(source: "mcp:grafana", kind: "external", sample: [], need: "Grafana (дашборд «сервіси»)")
        #expect(ModuleCreate.accessHint(grafana) == "Спершу дай доступ до Grafana — або створи без даних і підключи потім")
        let parsed = ModuleChat.parse(#"```data\n{"source": "mcp:jira", "kind": "external", "sample": ["a"], "total": 40}\n```"#)
        #expect(parsed.data?.total == 40)
    }

    @Test func autoFixAttempts() {
        #expect(ModuleCreate.shouldAutoFix(attempts: 0, canEnable: false))
        #expect(ModuleCreate.shouldAutoFix(attempts: 1, canEnable: false))
        #expect(!ModuleCreate.shouldAutoFix(attempts: 2, canEnable: false))
        #expect(!ModuleCreate.shouldAutoFix(attempts: 0, canEnable: true))
    }

    @Test func keptRightsOnReplace() throws {
        let old = try manifest(#"{"id":"english","name":"А","version":3,"apiVersion":1,"placement":{},"reads":["english/**"],"writes":["english/**"]}"#)
        var new = old
        new.network = true
        #expect(ModuleImportReview.keptRights(from: old, to: new) == ["Читає і пише лише english/ (як було)"])
        #expect(ModuleImportReview.keptRights(from: old, to: old) == ["Читає і пише лише english/ (як було)", "Мережі не просить (як було)"])
    }

    @Test func importOriginClearedAfterAgentChange() throws {
        let fm = FileManager.default
        let d = fm.temporaryDirectory.appendingPathComponent("modorigin-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: d) }
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
        let u = d.appendingPathComponent("manifest.json")
        try #"{"id":"x","name":"X","version":4,"apiVersion":1,"origin":"import","placement":{},"reads":[],"writes":[]}"#
            .write(to: u, atomically: true, encoding: .utf8)
        #expect(try ModulePackage.clearImportOrigin(folder: d))
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(contentsOf: u))
        #expect(m.origin == nil && m.version == 4)
        #expect(try !ModulePackage.clearImportOrigin(folder: d))
    }

    @Test func newerApiRejected() throws {
        let fm = FileManager.default
        let d = fm.temporaryDirectory.appendingPathComponent("modform-\(UUID().uuidString)")
        defer { try? fm.removeItem(at: d) }
        try fm.createDirectory(at: d, withIntermediateDirectories: true)
        try #"{"id":"x","name":"X","version":1,"apiVersion":99,"placement":{},"reads":[],"writes":[]}"#
            .write(to: d.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        #expect(throws: ModulePackage.PackError.newerAPI(99)) { try ModulePackage.stage(folder: d) }
        #expect(ModulePackage.PackError.newerAPI(99).errorDescription == "Версія модуля новіша за аппку — онови Lebase")
        #expect(ModulePackage.PackError.noManifest.errorDescription == "Це не модуль Lebase: у корені немає manifest.json")
    }
}
