import Foundation
import Testing
@testable import ZvodCore

/// MOD-03b: кнопка синку в шапці модуля — текст, іконка й доступність з одного стану.
@Suite struct ModuleSyncButtonTests {
    let now = DateFormats.fileStamp.date(from: "2026-11-19-1200")!
    func at(_ s: String) -> Date { DateFormats.fileStamp.date(from: s.replacingOccurrences(of: "T", with: "-").replacingOccurrences(of: ":", with: ""))! }

    @Test func noSyncNoButton() {
        #expect(ModuleSyncButton.make(ModuleSyncState(hasSync: false)) == nil)
    }

    @Test func idleShowsTimeAndHover() throws {
        let b = try #require(ModuleSyncButton.make(ModuleSyncState(lastAt: at("2026-11-19T10:40"), ok: true), now: now))
        #expect(b.text == "оновлено 10:40" && b.hoverText == "Оновити зараз")
        #expect(b.tone == .idle && b.icon && !b.spinning && b.enabled)
        // Учора — дата замість часу; пауза — допиской.
        let old = try #require(ModuleSyncButton.make(ModuleSyncState(lastAt: at("2026-11-18T18:05"), ok: true, paused: true), now: now))
        #expect(old.text == "оновлено 18.11 · пауза")
        let never = try #require(ModuleSyncButton.make(ModuleSyncState(), now: now))
        #expect(never.text == "ще не оновлювалось" && never.enabled)
    }

    @Test func runningSpinsAndDisables() throws {
        let b = try #require(ModuleSyncButton.make(ModuleSyncState(lastAt: at("2026-11-19T10:40"), ok: true, running: true), now: now))
        #expect(b.text == "оновлюю…" && b.tone == .running && b.icon && b.spinning && !b.enabled && b.hoverText == nil)
    }

    @Test func mixedModeSteps() throws {
        let s = ModuleSyncState(running: true)
        #expect(try #require(ModuleSyncButton.make(s, mixed: true, phase: .fetch)).text == "оновлюю… 1/2")
        #expect(try #require(ModuleSyncButton.make(s, mixed: true, phase: .process)).text == "опрацьовую… 2/2")
        #expect(try #require(ModuleSyncButton.make(s, mixed: false, phase: .process)).text == "оновлюю…")
    }

    @Test func justDoneThenTime() throws {
        let s = ModuleSyncState(lastAt: at("2026-11-19T11:59"), ok: true)
        let done = try #require(ModuleSyncButton.make(s, justDone: true, now: now))
        #expect(done.text == "✓ оновлено щойно" && done.tone == .done && !done.icon && !done.enabled)
        #expect(try #require(ModuleSyncButton.make(s, justDone: false, now: now)).text == "оновлено 11:59")
        // Невдалий запуск «щойно» не показує.
        let failed = try #require(ModuleSyncButton.make(ModuleSyncState(lastAt: at("2026-11-19T11:59"), ok: false), justDone: true, now: now))
        #expect(failed.tone == .error)
    }

    @Test func errorIsRedAndRetries() throws {
        let b = try #require(ModuleSyncButton.make(ModuleSyncState(lastAt: at("2026-11-19T10:25"), ok: false, stale: true), now: now))
        #expect(b.text == "не вдалося · 10:25" && b.tone == .error && b.icon && !b.spinning && b.enabled)
        // Агента немає — кнопка неактивна.
        #expect(ModuleSyncButton.make(ModuleSyncState(lastAt: at("2026-11-19T10:25"), ok: false), available: false, now: now)?.enabled == false)
    }

    func manifest(_ commands: String, sync: Bool = true) throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data("""
        {"id": "code-review", "name": "Code Review", "version": 7, "apiVersion": 1, "reads": [], "writes": [], "placement": {"tab": true},
         "panel": "panel.html", "commands": \(commands)\(sync ? #", "sync": {"every": "1h"}"# : "")}
        """.utf8))
    }

    @Test func syncDuplicateCommandHiddenAndLinted() throws {
        let m = try manifest("""
        [{"id": "mine", "title": "Мої PR"}, {"id": "waiting", "title": "Чекають мене"},
         {"id": "refresh", "title": "Освіжити"}, {"id": "x", "title": "Оновити Code Review"},
         {"id": "y", "title": "Оновити дані"}, {"id": "goal", "title": "Оновити ціль"}, {"id": "s", "title": "Синхронізувати"}]
        """)
        #expect(ModuleSyncButton.headerCommands(m).map(\.title) == ["Мої PR", "Чекають мене", "Оновити ціль"])
        let p = ModuleLint.checkCommands(m)
        #expect(p.count == 4 && p.contains { $0.contains("«Оновити Code Review» дублює ↻") })
        // Без синку — не дубль.
        let noSync = try manifest(#"[{"id": "refresh", "title": "Оновити Code Review"}]"#, sync: false)
        #expect(ModuleSyncButton.headerCommands(noSync).count == 1 && ModuleLint.checkCommands(noSync).isEmpty)
    }
}
