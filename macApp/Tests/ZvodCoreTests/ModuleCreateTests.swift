import Foundation
import Testing
@testable import ZvodCore

@Suite struct ModuleCreateTests {
    func manifest(_ json: String) throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8))
    }

    let plan = """
    ```plan
    {"name": "Салон", "rows": [{"label": "Дані", "value": "salon/"}]}
    ```
    """

    @Test func parseDataBlock() {
        let r = ModuleChat.parse("""
        Бачу таблицю по тижнях:
        ```data
        {"source": "mcp:gsheets «Розклад»", "kind": "external", "sample": ["пн 10:00 Лара — стрижка", " ", "вт 12:00 Оля — фарбування"]}
        ```
        Так?
        """)
        #expect(r.data?.kind == "external" && r.data?.sample.count == 2 && r.data?.ready == true)
        #expect(r.body == "Бачу таблицю по тижнях:\n\nТак?")
    }

    @Test func gateNeedsSampleOrAccess() {
        let planOnly = ModuleChat.parse(plan)
        #expect(ModuleCreate.gate([planOnly]) == .noSample)
        #expect(ModuleCreate.gate([ModuleChat.parse("Питання?")]) == .noPlan)

        let noAccess = ModuleChat.parse(#"```data\n{"source": "Google Таблиця", "kind": "external", "sample": [], "need": "підключити Google Таблиці"}\n```"#)
        #expect(ModuleCreate.gate([noAccess, planOnly]) == .needsAccess("підключити Google Таблиці"))
        #expect(ModuleCreate.gate([noAccess, planOnly]).hint == "Потрібен доступ: підключити Google Таблиці")

        let sample = ModuleChat.parse(#"```data\n{"source": "english/words.md", "kind": "base", "sample": ["apple — яблуко"]}\n```"#)
        #expect(ModuleCreate.gate([noAccess, sample, planOnly]) == .ready)
        // Порожній зразок без «need» — усе одно немає кнопки.
        let empty = ModuleChat.parse(#"```data\n{"source": "english/words.md", "kind": "base", "sample": []}\n```"#)
        #expect(ModuleCreate.gate([empty, planOnly]) == .noSample)
        // Нові дані: зразка з джерела не треба.
        let new = ModuleChat.parse(#"```data\n{"source": "нові", "kind": "new"}\n```"#)
        #expect(ModuleCreate.gate([new, planOnly]) == .ready)
        // План має бути в останній відповіді.
        #expect(ModuleCreate.gate([sample, planOnly, ModuleChat.parse("ок")]) == .noPlan)
    }

    @Test func stages() {
        #expect(ModuleCreate.stage(buildStarted: false, running: true, fixing: false, moduleExists: false) == .talking)
        #expect(ModuleCreate.stage(buildStarted: true, running: true, fixing: false, moduleExists: true) == .building)
        #expect(ModuleCreate.stage(buildStarted: true, running: true, fixing: true, moduleExists: true) == .fixing)
        #expect(ModuleCreate.stage(buildStarted: true, running: false, fixing: false, moduleExists: true) == .done)
        #expect(ModuleCreate.stage(buildStarted: true, running: false, fixing: false, moduleExists: false) == .talking)
    }

    @Test func promptsAskForDataAndLimit() {
        let p = ModuleChat.askPrompt("салон")
        #expect(p.contains("```data") && p.contains("ПЕРЕД планом") && p.contains("Мережа") && p.contains("Запис назовні"))
        #expect(!p.contains("menu bar»") && p.contains(ModuleChat.workingZones))
        #expect(ModuleChat.buildPrompt.contains("~10 хвилин") && ModuleChat.buildPrompt.contains("провал"))
    }

    @Test func records() {
        #expect(ModuleInstallCheck.records("---\ntitle: x\n---\n# Слова\n\n| a | b |\n|---|---|\n| apple | яблуко |\n- pear — груша\n") == 3)
        #expect(ModuleInstallCheck.records("[\n]\n") == 0)
    }

    @Test func dataFilesAndReport() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        try fm.createDirectory(at: root.appendingPathComponent("salon"), withIntermediateDirectories: true)
        try fm.createDirectory(at: root.appendingPathComponent(".lebase/modules/salon"), withIntermediateDirectories: true)
        try "# Бронь\n".write(to: root.appendingPathComponent("salon/bookings.md"), atomically: true, encoding: .utf8)
        try "x".write(to: root.appendingPathComponent(".lebase/modules/salon/panel.html"), atomically: true, encoding: .utf8)
        let m = try manifest(#"{"id":"salon","name":"Салон","version":1,"apiVersion":1,"placement":{"tab":true},"reads":["salon/**"],"writes":["salon/**"],"panel":"panel.html","sync":{"source":"mcp:gsheets"}}"#)

        var data = ModuleInstallCheck.dataFiles(m, lebase: root)
        #expect(data == [.init(path: "salon/bookings.md", records: 0)])
        #expect(ModuleInstallCheck.expectsData(m, data: nil))

        // Порожньо при налаштованому джерелі — провал, без «Увімкнути».
        var r = ModuleInstallCheck.report(manifest: m, issues: [], shots: 3, data: data, expectsData: true, source: "mcp:gsheets")
        #expect(!r.canEnable && r.blocker?.hasPrefix("дані порожні") == true)

        try "# Бронь\n- пн 10:00 Лара\n- вт 12:00 Оля\n".write(to: root.appendingPathComponent("salon/bookings.md"), atomically: true, encoding: .utf8)
        data = ModuleInstallCheck.dataFiles(m, lebase: root)
        r = ModuleInstallCheck.report(manifest: m, issues: [], shots: 3, data: data, expectsData: true)
        #expect(r.canEnable)
        #expect(r.items.map(\.text) == ["маніфест валідний", "дані: salon/bookings.md — 2 записи", "панель: стилі й іконки аппки",
                                         "рендериться: 3 знімки (темна, світла, 360 px)"])

        // Немає файлу панелі — без «Увімкнути».
        r = ModuleInstallCheck.report(manifest: m, issues: ["panel.html: файлу немає"], shots: nil, data: data, expectsData: true)
        #expect(!r.canEnable && r.blocker == "panel.html: файлу немає" && r.failures == ["panel.html: файлу немає"])

        // Без джерела порожньо — нормально: перший запуск.
        let habits = try manifest(#"{"id":"habits","name":"Звички","version":1,"apiVersion":1,"placement":{"today":true},"reads":["habits/**"],"writes":["habits/**"],"widget":"widget.html"}"#)
        let fresh = ModuleChat.DataCheck(source: "нові", kind: "new", sample: ["вода ✓"])
        let existing = ModuleChat.DataCheck(source: "habits.md", kind: "base", sample: ["вода"])
        #expect(ModuleInstallCheck.expectsData(habits, data: fresh) == false)
        #expect(ModuleInstallCheck.expectsData(habits, data: existing))
        r = ModuleInstallCheck.report(manifest: habits, issues: ["id «x» не збігається з папкою «habits»"], shots: nil, data: [], expectsData: false)
        #expect(r.items.first == .init(ok: false, text: "маніфест: id «x» не збігається з папкою «habits»"))
        #expect(r.items[1].ok)
    }

    @Test func quickEditChips() throws {
        let m = try manifest(#"""
        {"id":"english","name":"Англійська","version":2,"apiVersion":1,"placement":{"today":true},"reads":[],"writes":[],"widget":"widget.html",
         "settings":[{"key":"perDay","title":"Слів на день","type":"number","min":1,"max":50,"default":10},
                     {"key":"streak","title":"Показувати стрік","type":"bool","default":true},
                     {"key":"remind","title":"Нагадування","type":"choice","options":["9:00","13:30"],"default":"9:00"}]}
        """#)
        let c = ModuleQuickEdit.chips(m, values: [:])
        #expect(c.map(\.title) == ["слів на день: 5 замість 10", "сховати стрік", "нагадування: 13:30", "компактніше"])
        #expect(c[0].action == .setting(key: "perDay", value: .number(5)))
        #expect(c[1].action == .setting(key: "streak", value: .bool(false)))
        #expect(c[3].action == .agent("компактніше"))
        let off = ModuleQuickEdit.chips(m, values: ["streak": .bool(false), "perDay": .number(1)])
        #expect(off[0].title == "слів на день: 2 замість 1" && off[1].title == "показувати стрік")
        #expect(ModuleQuickEdit.request(" компактніше ", manifest: m) == "Блок на «Сьогодні» (widget.html): компактніше")
    }
}
