import Foundation
import Testing
@testable import ZvodCore

/// MOD-01c плитки «Де з'явиться», MOD-02c, OUT-02c блок «МОДУЛІ» і «З дедлайном» у menu bar.
@Suite struct ModulePlacesTests {
    private func plan(_ json: String) throws -> ModuleChat.Plan {
        try #require(ModuleChat.parse("План:\n```plan\n\(json)\n```").plan)
    }

    @Test func zonesFromPlanJSON() throws {
        let p = try plan(#"{"name": "Англійська", "zones": ["tab", "today", "menubar", "quick", "x"], "rows": [{"label": "Де з'явиться", "value": "вкладка"}]}"#)
        #expect(ModulePlanZones.advised(p) == [.tab, .today, .menubar])   // ⌥Space і невідоме — ні
        #expect(ModulePlanZones.resolve(p, choice: nil) == [.tab, .today, .menubar])
        #expect(ModulePlanZones.badge(p, choice: nil) == "✦ порада агента")
    }

    @Test func zonesDerivedFromText() throws {
        let p = try plan(#"{"name": "Звички", "rows": [{"label": "Де з’явиться", "value": "вкладка + блок на «Сьогодні», команда «Відмітити» в ⌘K"}]}"#)
        #expect(ModulePlanZones.advised(p) == [.tab, .today, .commands])
        #expect(ModulePlanZones.derive("лише блок на «Сьогодні», без вкладки; число в menu bar") == [.today, .menubar])
        #expect(ModulePlanZones.derive("налаштування і сповіщення") == [])
        #expect(ModulePlanZones.isPlacesRow("Де з'явиться") && ModulePlanZones.isPlacesRow("Де з’явиться") && !ModulePlanZones.isPlacesRow("Дані"))
    }

    @Test func unavailableTilesAndToggle() throws {
        let p = try plan(#"{"name": "Відпустка", "zones": ["today", "menubar"], "unavailable": {"tab": "", "menubar": "нема числа"}, "rows": []}"#)
        #expect(ModulePlanZones.unavailable(p) == [.tab: "модулю без панелі вкладка не потрібна", .menubar: "нема числа"])
        #expect(ModulePlanZones.advised(p) == [.today])
        // Недоступну не ввімкнути; вибір людини — «твій вибір».
        #expect(ModulePlanZones.toggle(.tab, plan: p, choice: nil) == [.today])
        let c = ModulePlanZones.toggle(.commands, plan: p, choice: nil)
        #expect(c == [.today, .commands] && ModulePlanZones.badge(p, choice: c) == "твій вибір")
        let none = ModulePlanZones.toggle(.today, plan: p, choice: ModulePlanZones.toggle(.commands, plan: p, choice: c))
        #expect(none.isEmpty)
        // Вибір людини переживає новий план («Змінити план»), але недоступне з нього вирізається.
        let p2 = try plan(#"{"name": "Відпустка", "zones": ["tab"], "unavailable": {"commands": ""}, "rows": []}"#)
        #expect(ModulePlanZones.resolve(p2, choice: c) == [.today])
        // ←→ лише між доступними, по колу.
        #expect(ModulePlanZones.step(from: nil, by: 1, plan: p) == .today)
        #expect(ModulePlanZones.step(from: .today, by: 1, plan: p) == .commands)
        #expect(ModulePlanZones.step(from: .commands, by: 1, plan: p) == .today)
        #expect(ModulePlanZones.step(from: .today, by: -1, plan: p) == .commands)
    }

    @Test func buildLineFollowsChoice() {
        let l = ModulePlanZones.buildLine([.tab, .menubar])
        #expect(l.contains("widget.html не пиши") && !l.contains("panel.html не пиши"))
        #expect(l.contains("\"menubar\": true") && l.contains("\"menubar\" — шлях"))
        #expect(ModulePlanZones.buildLine([.today]).contains("panel.html не пиши"))
        #expect(ModulePlanZones.tile(.tab, shortcut: 7).hint == "повна панель · ⌘7")
    }

    @Test func promptAsksForZones() {
        let p = ModuleChat.askPrompt("англійська")
        #expect(p.contains(#""zones": ["tab", "today", "commands", "menubar"]"#) && p.contains("одне число"))
        #expect(ModuleChat.workingZones.contains("рядок у menu bar") && ModuleChat.workingZones.contains("⌥Space"))
    }

    private func manifest(_ extra: String = "", id: String = "english", name: String = "Англійська") throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data("""
        {"id": "\(id)", "name": "\(name)", "version": 1, "apiVersion": 1, "reads": ["english/**"], "writes": ["english/**"],
         "placement": {"tab": true, "menubar": true}, "panel": "panel.html"\(extra)}
        """.utf8))
    }

    @Test func menubarZoneNeedsFile() throws {
        #expect(ModuleZones.visible(try manifest()) == [.tab])
        let m = try manifest(#", "menubar": "english/menubar.json""#)
        #expect(ModuleZones.visible(m) == [.tab, .menubar])
        #expect(m.problems(folder: "english").isEmpty)
        #expect(try manifest(#", "menubar": "tasks.md""#).problems(folder: "english").contains("файл menu bar «tasks.md» не в writes"))
        #expect(ModuleSync.prompt(m).contains("english/menubar.json"))
    }

    @Test func badgeParse() throws {
        #expect(ModuleBadge.parse(Data(#"{"text": " 10 слів ", "state": "ok"}"#.utf8)) == ModuleBadge(text: "10 слів", state: "ok"))
        #expect(ModuleBadge.parse(Data(#"{"text": ""}"#.utf8)) == nil)
        #expect(ModuleBadge.parse(Data("не json".utf8)) == nil)
        #expect(ModuleBadge.parse(Data(#"{"state": "error"}"#.utf8))?.isError == true)

        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("badge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("english"), withIntermediateDirectories: true)
        try #"{"text": "3 слова"}"#.write(to: dir.appendingPathComponent("english/menubar.json"), atomically: true, encoding: .utf8)
        #expect(ModuleBadge.load(try manifest(#", "menubar": "english/menubar.json""#), lebase: dir)?.text == "3 слова")
        #expect(ModuleBadge.load(try manifest(), lebase: dir) == nil)
    }

    @Test func menuBarRows() throws {
        let file = #", "menubar": "english/menubar.json""#
        let en = try manifest(file), sprint = try manifest(file, id: "sprint", name: "Спринт")
        let infra = try manifest(file, id: "infra", name: "Інфра"), extra = try manifest(file, id: "extra", name: "Ще")
        let off = try manifest(file, id: "off", name: "Вимкнено"), hidden = try manifest(file, id: "hidden", name: "Сховано")
        func st(_ id: String, _ on: Bool = true) -> ModuleState { ModuleState(id: id, enabled: on) }
        var h = st("hidden"); h.menubar = false
        let rows = ModuleMenuBar.rows([
            .init(manifest: extra, state: st("extra"), badge: ModuleBadge(text: "1")),
            .init(manifest: off, state: st("off", false), badge: nil),
            .init(manifest: hidden, state: h, badge: nil),
            .init(manifest: infra, state: st("infra"), badge: ModuleBadge(text: "2 алерти"), syncFailed: true),
            .init(manifest: sprint, state: st("sprint"), badge: ModuleBadge(text: "3 дні")),
            .init(manifest: en, state: st("english"), badge: ModuleBadge(text: "10 слів дуже довгий текст")),
        ], order: ["tails", "module:english", "module:sprint", "module:infra"])
        #expect(rows.map(\.id) == ["english", "sprint", "infra"])   // за порядком вкладок, до 3, без «ще»
        #expect(rows[0].detail == "10 слів дуже до…")
        #expect(rows[2].isError && rows[2].detail == "не оновилось")
        #expect(ModuleMenuBar.rows([], order: []).isEmpty)
        // MOD-23: без входу — «увійти» замість числа і замість «не оновилось».
        let login = ModuleMenuBar.rows([.init(manifest: infra, state: st("infra"), badge: ModuleBadge(text: "2"), syncFailed: true, needsLogin: true)], order: [])
        #expect(login.first?.detail == "увійти" && login.first?.isError == false)
    }

    @Test func deadlinesMergeAndLimit() {
        let now = DateFormats.isoDay.date(from: "2026-11-10")!.addingTimeInterval(10 * 3600)
        let doc = TasksDocument(text: """
        ## Work

        - [ ] на Daily вт 3.11 сказати команді про реліз (01.11, аппка)
        - [ ] на Daily  вт 3.11 сказати команді про реліз (02.11, slack)
        - [ ] Сесія з AI-інструментів до 4.11 (01.11, аппка)
        - [ ] Уточнити статус до 12.11 (01.11, аппка)
        - [ ] Демо до 20.11 (01.11, аппка)
        - [ ] Ретро до 25.11 (01.11, аппка)
        """, now: now)
        let r = MenuBarDeadlines.make(doc.items.filter { $0.deadline != nil }, now: now)
        #expect(r.rows.count == 3 && r.more == 2 && r.moreLabel == "ще 2 — у Хвостах", "\(r.rows.map(\.task.text)) \(r.more) \(doc.items.map { $0.deadline?.label ?? "-" })")
        #expect(r.rows.filter { $0.task.text.hasPrefix("на Daily") }.count == 1)
        #expect(MenuBarDeadlines.make([], now: now).moreLabel == nil)

        let cal = Calendar.local
        let today = cal.startOfDay(for: now)
        #expect(MenuBarDeadlines.tone(DeadlineHint(label: "3.11", date: today.addingTimeInterval(-86400), isOverdue: true), now: now) == .overdue)
        #expect(MenuBarDeadlines.tone(DeadlineHint(label: "сьогодні", date: today, isOverdue: false), now: now) == .soon)
        #expect(MenuBarDeadlines.tone(DeadlineHint(label: "завтра", date: today.addingTimeInterval(86400), isOverdue: false), now: now) == .soon)
        #expect(MenuBarDeadlines.tone(DeadlineHint(label: "пт", date: today.addingTimeInterval(4 * 86400), isOverdue: false), now: now) == .normal)
    }
}
