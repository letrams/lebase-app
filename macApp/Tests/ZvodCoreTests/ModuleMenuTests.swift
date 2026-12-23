import Foundation
import Testing
@testable import ZvodCore

@Suite struct ModuleMenuTests {
    @Test func headerShowsUpToThreePinned() {
        let all = ["english", "vac", "home", "pr", "blog"]
        let h = ModuleMenu.header(pinned: ["english", "vac", "home", "pr"], all: all, budget: 5, compact: false)
        #expect(h.tabs == ["english", "vac", "home"])
        #expect(h.overflow == ["pr", "blog"])
        // Вузько за шириною — менше вкладок, решта в «Модулі ▾».
        #expect(ModuleMenu.header(pinned: ["english", "vac"], all: all, budget: 1, compact: false).tabs == ["english"])
        // Компакт — модулі лише в «Модулі ▾».
        let c = ModuleMenu.header(pinned: ["english"], all: all, budget: 3, compact: true)
        #expect(c.tabs.isEmpty && c.overflow == all)
        // Закріплений, якого немає в меню (вимкнений), не з'являється.
        #expect(ModuleMenu.header(pinned: ["gone", "english"], all: all, budget: 3, compact: false).tabs == ["english"])
    }

    @Test func modulesMenuOnlyWhenSomethingDoesNotFit() {
        // Усі модулі меню стоять вкладками — «Модулі ▾» не потрібен.
        #expect(!ModuleMenu.header(pinned: ["english", "vac"], all: ["english", "vac"], budget: 3, compact: false).showsMenu)
        #expect(!ModuleMenu.header(pinned: [], all: [], budget: 3, compact: false).showsMenu)
        // Не влазить за шириною — з'являється.
        #expect(ModuleMenu.header(pinned: ["english", "vac"], all: ["english", "vac"], budget: 1, compact: false).showsMenu)
        // Більше трьох закріплених, незакріплений або компакт — теж.
        #expect(ModuleMenu.header(pinned: ["a", "b", "c", "d"], all: ["a", "b", "c", "d"], budget: 5, compact: false).showsMenu)
        #expect(ModuleMenu.header(pinned: ["english"], all: ["english", "pr"], budget: 3, compact: false).showsMenu)
        #expect(ModuleMenu.header(pinned: ["english"], all: ["english"], budget: 3, compact: true).showsMenu)
    }

    private let entries: [ModuleMenu.Entry] = [
        .init(id: "english", name: "Англійська", hint: "10 слів", group: "Особисте", pinned: true),
        .init(id: "pr", name: "PR на ревʼю", group: "Робота"),
        .init(id: "blog", name: "блог", group: "Робота"),
        .init(id: "one", name: "Підготовка 1:1", group: "Робота"),
        .init(id: "move", name: "Переїзд сайту", group: nil),
        .init(id: "read", name: "Читання", group: "Особисте"),
    ]

    @Test func popoverSections() {
        let s = ModuleMenu.sections(entries, recent: ["pr", "english", "blog", "pr"])
        #expect(s.map(\.kind) == [.pinned, .recent, .group, .group, .group])
        #expect(s[0].ids == ["english"])
        // Закріплений не дублюється в нещодавніх; нещодавні не повторюються в групах.
        #expect(s[1].ids == ["pr", "blog"])
        #expect(s[2].title == "Робота" && s[2].ids == ["one"])
        #expect(s[3].title == "Особисте" && s[3].ids == ["read"])
        // Без групи — «Інші», завжди в кінці.
        #expect(s[4].title == ModuleMenu.otherGroup && s[4].ids == ["move"])
    }

    @Test func sidebarAndNoGroups() {
        // Бічна панель: без нещодавніх.
        let s = ModuleMenu.sections(entries, recent: nil)
        #expect(s.map(\.kind) == [.pinned, .group, .group, .group])
        #expect(s[1].ids == ["pr", "blog", "one"])
        // Жодної групи — одна секція «Усі» з порожньою назвою.
        let flat = ModuleMenu.sections([.init(id: "a", name: "A"), .init(id: "b", name: "B")], recent: [])
        #expect(flat.count == 1 && flat[0].title == "" && flat[0].ids == ["a", "b"])
        #expect(ModuleMenu.sections([], recent: []).isEmpty)
    }

    @Test func queryFilters() {
        let s = ModuleMenu.sections(entries, recent: ["pr"], query: "сайт")
        #expect(s.count == 1 && s[0].ids == ["move"])
        // Пошук і за підписом.
        #expect(ModuleMenu.sections(entries, recent: [], query: "слів").first?.ids == ["english"])
        #expect(ModuleMenu.sections(entries, recent: [], query: "zzz").isEmpty)
    }

    @Test func groupFallbacks() {
        #expect(ModuleMenu.group(override: "  дім ", manifest: "Робота", sphereKind: "work") == "Дім")
        #expect(ModuleMenu.group(override: "", manifest: "Робота", sphereKind: "personal") == "Робота")
        #expect(ModuleMenu.group(override: nil, manifest: nil, sphereKind: "client") == "Робота")
        #expect(ModuleMenu.group(override: nil, manifest: nil, sphereKind: "pet") == "Особисте")
        #expect(ModuleMenu.group(override: nil, manifest: nil, sphereKind: nil) == nil)
    }

    @Test func pinningMovesKeyInOrder() {
        let order = ["tails", "module:english", "agent", "module:vac", "base", "module:pr"]
        // Закріпити — одразу після останнього закріпленого модуля.
        #expect(ModuleMenu.pinning("pr", true, order: order, pinned: ["english", "vac"]) ==
                ["tails", "module:english", "agent", "module:vac", "module:pr", "base"])
        // Жодного закріпленого — у кінець.
        #expect(ModuleMenu.pinning("pr", true, order: ["tails", "module:pr", "agent"], pinned: []) == ["tails", "agent", "module:pr"])
        // Відкріпити — ключ зникає з order.
        #expect(ModuleMenu.pinning("vac", false, order: order, pinned: ["english", "vac"]) ==
                ["tails", "module:english", "agent", "base", "module:pr"])
    }

    @Test func recentAndStale() {
        #expect(ModuleMenu.touching("b", in: ["a", "b", "c"]) == ["b", "a", "c"])
        #expect(ModuleMenu.touching("x", in: ["a", "b", "c"], limit: 2) == ["x", "a"])
        let now = Date(timeIntervalSince1970: 100 * 86_400)
        let old = now.addingTimeInterval(-31 * 86_400), fresh = now.addingTimeInterval(-3 * 86_400)
        // Новий модуль отримує «зараз», зниклий прибирається.
        let seeded = ModuleMenu.seeded(["a": old, "gone": old], ids: ["a", "b"], now: now)
        #expect(seeded == ["a": old, "b": now])
        #expect(ModuleMenu.stale(ids: ["a", "b", "c"], lastOpened: ["a": old, "b": fresh], now: now) == ["a"])
        #expect(ModuleMenu.stale(ids: ["a"], lastOpened: ["a": now.addingTimeInterval(-30 * 86_400)], now: now) == ["a"])
    }

    @Test func manifestGroupIsOptional() throws {
        let old = #"{"id":"x","name":"X","version":1,"apiVersion":1,"placement":{"tab":true},"reads":[],"writes":[]}"#
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(old.utf8))
        #expect(m.group == nil)
        let new = #"{"id":"x","name":"X","version":1,"apiVersion":1,"group":"Робота","placement":{"tab":true},"reads":[],"writes":[]}"#
        #expect(try JSONDecoder().decode(ModuleManifest.self, from: Data(new.utf8)).group == "Робота")
        let st = try JSONDecoder().decode(ModuleState.self, from: Data(#"{"id":"x","enabled":true,"tab":true,"today":true,"commands":true,"pinned":true}"#.utf8))
        #expect(st.group == nil)
    }
}
