import Foundation
import Testing
@testable import ZvodCore

@Suite struct MenuTabsTests {
    @Test func orderMergesBuiltinsAndModules() {
        // Без налаштувань — типовий порядок, модулі з вкладкою в кінці.
        #expect(MenuTabs.ordered(nil, modules: ["english"]) == ["tails", "agent", "meetings", "base", "board", "module:english"])
        // Збережений порядок: невідомі ключі й «Сьогодні» відкидаються, нові вбудовані й модулі — у кінець.
        let t = LebaseConfig.Tabs(order: ["agent", "module:english", "today", "tails", "module:gone", "agent"])
        #expect(MenuTabs.ordered(t, modules: ["english", "sprint"]) ==
                ["agent", "module:english", "tails", "meetings", "base", "board", "module:sprint"])
    }

    @Test func visibleAndShortcutsWithoutGaps() {
        let order = ["tails", "agent", "module:english", "meetings", "base", "module:sprint", "board", "module:off"]
        let hidden = MenuTabs.hidden(nil, hasTracker: false, hasMeetings: true)
        #expect(hidden == ["board"])
        let v = MenuTabs.visible(order: order, hidden: hidden, shownModules: ["english", "sprint"])
        #expect(v == ["today", "tails", "agent", "module:english", "meetings", "base", "module:sprint"])
        #expect(MenuTabs.shortcut("today", visible: v) == 1)
        #expect(MenuTabs.shortcut("module:english", visible: v) == 4)
        #expect(MenuTabs.shortcut("module:sprint", visible: v) == 7)
        #expect(MenuTabs.shortcut("board", visible: v) == nil)
        // Вимкнули Агента — номери зсуваються без пропусків.
        let v2 = MenuTabs.visible(order: order, hidden: ["agent"], shownModules: ["english"])
        #expect(MenuTabs.shortcut("module:english", visible: v2) == 3)
        #expect(MenuTabs.shortcut("meetings", visible: v2) == 4)
        // Понад дев'ять — без номера.
        let many = (1...12).map { "module:m\($0)" }
        let v3 = MenuTabs.visible(order: many, hidden: [], shownModules: Set((1...12).map { "m\($0)" }))
        #expect(MenuTabs.shortcut("module:m8", visible: v3) == 9)
        #expect(MenuTabs.shortcut("module:m9", visible: v3) == nil)
    }

    @Test func defaultHiddenFollowsFactsUntilSet() {
        #expect(MenuTabs.hidden(nil, hasTracker: false, hasMeetings: false) == ["board", "meetings"])
        #expect(MenuTabs.hidden(nil, hasTracker: true, hasMeetings: true).isEmpty)
        // Явний список (навіть порожній) важить більше за типовий — крім Мітів: вони лише за джерелом (скорочення 30.11).
        #expect(MenuTabs.hidden(.init(order: [], hidden: []), hasTracker: false, hasMeetings: false) == ["meetings"])
        #expect(MenuTabs.hidden(.init(order: [], hidden: ["meetings", "board"]), hasTracker: false, hasMeetings: true) == ["board"])
        let order = MenuTabs.ordered(nil, modules: [])
        let on = MenuTabs.settingHidden("board", false, tabs: nil, current: ["board", "meetings"], order: order)
        #expect(on.hidden == ["meetings"])
        #expect(on.order == order)
        let off = MenuTabs.settingHidden("agent", true, tabs: on, current: ["meetings"], order: order)
        #expect(off.hidden == ["agent", "meetings"])
        // «Сьогодні» не вимикається.
        #expect(MenuTabs.settingHidden("today", true, tabs: off, current: ["agent", "meetings"], order: order) == off)
    }

    @Test func moveKeepsTodayFirst() {
        let o = ["tails", "agent", "module:english", "meetings"]
        #expect(MenuTabs.moving("module:english", before: "tails", in: o) == ["module:english", "tails", "agent", "meetings"])
        #expect(MenuTabs.moving("tails", before: "meetings", in: o) == ["agent", "module:english", "tails", "meetings"])
        #expect(MenuTabs.moving("today", before: "tails", in: o) == o)
        #expect(MenuTabs.moving("meetings", before: "today", in: o) == ["meetings", "tails", "agent", "module:english"])
    }

    @Test func shiftLeftRightAmongVisible() {
        let order = ["tails", "agent", "meetings", "base", "module:daily"]
        let visible = ["today", "tails", "agent", "base", "module:daily"]   // Міти сховані
        // Праворуч: міняється з наступною видимою, сховані між ними не заважають.
        #expect(MenuTabs.shifting("agent", by: 1, visible: visible, order: order) == ["tails", "base", "agent", "meetings", "module:daily"])
        #expect(MenuTabs.shifting("module:daily", by: -1, visible: visible, order: order) == ["tails", "agent", "meetings", "module:daily", "base"])
        // Перша після «Сьогодні» ліворуч не йде; остання — праворуч; «Сьогодні» не рухається.
        #expect(MenuTabs.shifting("tails", by: -1, visible: visible, order: order) == order)
        #expect(MenuTabs.shifting("module:daily", by: 1, visible: visible, order: order) == order)
        #expect(MenuTabs.shifting("today", by: 1, visible: visible, order: order) == order)
        #expect(MenuTabs.movingToEnd("tails", in: order) == ["agent", "meetings", "base", "module:daily", "tails"])
    }

    @Test func migrationFromUserDefaults() {
        #expect(MenuTabs.migrated(legacyOrder: nil, legacyHidden: nil) == nil)
        let m = MenuTabs.migrated(legacyOrder: ["today", "tails", "board", "agent", "meetings", "base"], legacyHidden: ["board", "today"])
        #expect(m == .init(order: ["tails", "board", "agent", "meetings", "base"], hidden: ["board"]))
        // Лише порядок — вимкнені лишаються типовими.
        #expect(MenuTabs.migrated(legacyOrder: ["base"], legacyHidden: nil)?.hidden == nil)
    }

    @Test func configRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tabs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var c = LebaseConfig()
        c.tabs = .init(order: ["agent", "module:english", "tails"], hidden: ["board"])
        c.formatVersion = LebaseFormat.current   // save пише поточний формат
        try c.save(lebase: root)
        #expect(LebaseConfig.load(lebase: root) == c)
        let text = try String(contentsOf: LebaseConfig.url(root), encoding: .utf8)
        #expect(text.contains("\"tabs\""))
        // Зіпсований tabs і старий конфіг без нього не ламають решту.
        try "{\"spheres\": [], \"tabs\": 5}".write(to: LebaseConfig.url(root), atomically: true, encoding: .utf8)
        #expect(LebaseConfig.load(lebase: root).tabs == nil)
        try "{\"spheres\": []}".write(to: LebaseConfig.url(root), atomically: true, encoding: .utf8)
        #expect(LebaseConfig.load(lebase: root).tabs == nil)
    }
}
