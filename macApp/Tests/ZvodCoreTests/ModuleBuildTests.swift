import Foundation
import Testing
@testable import ZvodCore

@Suite struct ModuleReorderTests {
    // Хвости, Агент, Англійська (закріплена) над межею; Спринт, Міти-модуль під нею.
    private let order = ["tails", "agent", "module:english", "meetings", "module:sprint", "module:home", "base", "board"]
    private var layout: ModuleMenu.Layout {
        ModuleMenu.layout(rows: ["tails", "agent", "module:english", "meetings", "module:sprint", "module:home"], pinned: ["english"])
    }

    @Test func layoutSplitsByPinned() {
        let l = layout
        #expect(l.above == ["tails", "agent", "module:english", "meetings"])
        #expect(l.below == ["module:sprint", "module:home"])
        #expect(l.pinnedCount == 1)
        #expect(ModuleMenu.positionLabel("Спринт", key: "module:sprint", layout: l) == "Спринт, позиція 6 з 7, у Модулі ▾")
    }

    @Test func dropInsideZoneKeepsHiddenKeys() {
        // Англійську — між Хвостами й Агентом.
        let r = ModuleMenu.drop("module:english", slot: 1, pinned: true, layout: layout, order: order)
        #expect(r == .moved(order: ["tails", "module:english", "agent", "meetings", "module:sprint", "module:home", "base", "board"], pin: nil))
        // Униз на своє ж місце — нічого.
        #expect(ModuleMenu.drop("module:english", slot: 3, pinned: true, layout: layout, order: order) == .none)
    }

    @Test func crossingBoundaryPinsAndUnpins() {
        let up = ModuleMenu.drop("module:sprint", slot: 1, pinned: true, layout: layout, order: order)
        #expect(up == .moved(order: ["tails", "module:sprint", "agent", "module:english", "meetings", "module:home", "base", "board"], pin: true))
        let down = ModuleMenu.drop("module:english", slot: 1, pinned: false, layout: layout, order: order)
        #expect(down == .moved(order: ["tails", "agent", "meetings", "module:sprint", "module:english", "module:home", "base", "board"], pin: false))
    }

    @Test func refusesFourthPinned() {
        let l = ModuleMenu.layout(rows: ["tails", "module:a", "module:b", "module:c", "module:d"], pinned: ["a", "b", "c"])
        let o = ["tails", "module:a", "module:b", "module:c", "module:d"]
        #expect(ModuleMenu.drop("module:d", slot: 0, pinned: true, layout: l, order: o) == .refused)
        #expect(ModuleMenu.step("module:d", by: -1, layout: l, order: o) == .refused)
        #expect(ModuleMenu.togglePin("module:d", layout: l, order: o) == .refused)
        // Усередині закріплених — можна.
        #expect(ModuleMenu.drop("module:c", slot: 0, pinned: true, layout: l, order: o) != .refused)
        #expect(!ModuleMenu.canPin("d", pinned: ["a", "b", "c"]) && ModuleMenu.canPin("a", pinned: ["a", "b", "c"]))
    }

    @Test func builtinNeverGoesBelow() {
        let r = ModuleMenu.drop("tails", slot: 0, pinned: false, layout: layout, order: order)
        #expect(r == .moved(order: ["agent", "module:english", "meetings", "tails", "module:sprint", "module:home", "base", "board"], pin: nil))
        #expect(ModuleMenu.step("meetings", by: 1, layout: layout, order: order) == .none)
        #expect(ModuleMenu.togglePin("tails", layout: layout, order: order) == .none)
    }

    @Test func keyboardSteps() {
        let l = layout
        #expect(ModuleMenu.step("tails", by: -1, layout: l, order: order) == .none)
        #expect(ModuleMenu.step("tails", by: 1, layout: l, order: order)
                == .moved(order: ["agent", "tails", "module:english", "meetings", "module:sprint", "module:home", "base", "board"], pin: nil))
        // Перший під межею вгору — закріпити останнім над нею.
        #expect(ModuleMenu.step("module:sprint", by: -1, layout: l, order: order)
                == .moved(order: ["tails", "agent", "module:english", "meetings", "module:sprint", "module:home", "base", "board"], pin: true))
        #expect(ModuleMenu.step("module:home", by: 1, layout: l, order: order) == .none)
        #expect(ModuleMenu.step("module:sprint", by: 1, layout: l, order: order)
                == .moved(order: ["tails", "agent", "module:english", "meetings", "module:home", "module:sprint", "base", "board"], pin: nil))
        // Останній закріплений модуль униз — відкріпити першим під межею.
        let l2 = ModuleMenu.layout(rows: ["tails", "module:english", "module:sprint"], pinned: ["english"])
        #expect(ModuleMenu.step("module:english", by: 1, layout: l2, order: ["tails", "module:english", "module:sprint"])
                == .moved(order: ["tails", "module:english", "module:sprint"], pin: false))
        #expect(ModuleMenu.togglePin("module:sprint", layout: l, order: order)
                == .moved(order: ["tails", "agent", "module:english", "meetings", "module:sprint", "module:home", "base", "board"], pin: true))
    }
}

@Suite struct ModuleBuildTests {
    @Test func stepsFollowTools() {
        var f = ModuleBuild.Facts(tools: [], source: "GitLab")
        var s = ModuleBuild.steps(f)
        #expect(s.count == ModuleBuild.total)
        #expect(s[0] == .init("перевіряю доступ до GitLab…", .active))
        #expect(s[1].state == .pending)
        f.tools = ["mcp__gitlab__list_projects", "Write manifest.json", "Write panel.html"]
        s = ModuleBuild.steps(f)
        #expect(s.map(\.state) == [.done, .done, .active, .pending, .pending])
        #expect(s[0].text == "перевірив доступ до GitLab" && s[2].text == "пишу panel.html…")
        #expect(ModuleBuild.done(f) == 2)
        f.checking = true
        #expect(ModuleBuild.steps(f).map(\.state) == [.done, .done, .done, .active, .pending])
        f.checking = false; f.fixing = true; f.attempt = 1
        #expect(ModuleBuild.steps(f)[3].text == "агент виправляє · спроба 1 з 2…")
        f.fixing = false; f.finished = true; f.passed = true
        #expect(ModuleBuild.done(f) == 5)
        // Без джерела — читає базу.
        #expect(ModuleBuild.steps(.init(tools: ["Read tasks.md"]))[0].text == "читаю базу і план…")
    }

    @Test func barsGrowWithTools() {
        #expect(ModuleBuild.barHeights(tools: 0) == [5, 5, 5, 5, 5])
        #expect(ModuleBuild.barHeights(tools: 7) == [13, 13, 9, 9, 9])
        #expect(ModuleBuild.barHeights(tools: 100).allSatisfy { $0 == 21 })
    }

    @Test func notchBuildingPriority() {
        let now = Date()
        let b = NotchBuild(name: "Англійська", done: 2, tools: 6, since: now.addingTimeInterval(-60))
        #expect(NotchLogic.phase(mode: .all, asking: false, flash: nil, zvodka: nil, building: b, workingSince: now, now: now) == .building(b))
        #expect(NotchLogic.phase(mode: .all, asking: false, flash: nil, zvodka: (1, 3), building: b, workingSince: now, now: now) == .zvodka(done: 1, total: 3))
        #expect(NotchLogic.phase(mode: .asks, asking: false, flash: nil, zvodka: nil, building: b, workingSince: now, now: now) == nil)
        let ready = NotchFlash.moduleReady(id: "english", name: "Англійська", endedAt: now)
        #expect(ready.text == "Англійська готова" && NotchLogic.canExpand(.done(ready)))
    }
}

@Suite struct ModulePanelStateTests {
    private let now = Date()

    @Test func resolve() {
        #expect(ModulePanelState.resolve(.init(hasSync: false), hasData: false) == nil)
        #expect(ModulePanelState.resolve(.init(), hasData: false) == .empty)
        #expect(ModulePanelState.resolve(.init(running: true), hasData: false) == nil)
        #expect(ModulePanelState.resolve(.init(), hasData: true) == nil)
        let failed = ModuleSyncState(lastAt: now, lastOkAt: now.addingTimeInterval(-900), ok: false, stale: true, note: "Grafana 401")
        #expect(ModulePanelState.resolve(failed, hasData: true) == .error)
        let old = ModuleSyncState(lastAt: now.addingTimeInterval(-3 * 86_400), lastOkAt: now.addingTimeInterval(-3 * 86_400), ok: true, paused: true)
        #expect(ModulePanelState.resolve(old, hasData: true, now: now) == .stale)
        let fresh = ModuleSyncState(lastAt: now, lastOkAt: now, ok: true, paused: true)
        #expect(ModulePanelState.resolve(fresh, hasData: true, now: now) == nil)
    }

    @Test func copy() {
        let failed = ModuleSyncState(lastAt: now, lastOkAt: now, ok: false, note: "Grafana 401.")
        let c = ModulePanelState.error.copy(failed, next: nil, ago: nil, failedAt: "10:25", okAt: "10:10")
        #expect(c.title == "Не вдалося оновити" && c.text == "Grafana 401 · 10:25. Показую дані з 10:10." && c.action == "Повторити")
        let e = ModulePanelState.empty.copy(.init(), next: "о 9:00", ago: nil, failedAt: nil, okAt: nil)
        #expect(e.text == "Перший запуск — о 9:00. Можна раніше." && e.action == "Оновити зараз" && !e.resumes)
        let s = ModulePanelState.stale.copy(.init(paused: true), next: nil, ago: "3 дні тому", failedAt: nil, okAt: nil)
        #expect(s.text == "Останнє оновлення — 3 дні тому; синк на паузі." && s.action == "Продовжити" && s.resumes)
        #expect(ModulePanelState.next(every: "15m") == "за 15 хв" && ModulePanelState.next(every: "1h") == "за годину")
        #expect(ModulePanelState.next(every: "manual") == nil && ModulePanelState.next(every: nil) == nil)
    }
}
