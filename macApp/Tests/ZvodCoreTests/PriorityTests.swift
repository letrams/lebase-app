import Testing
import Foundation
@testable import ZvodCore

/// `.lebase/priority.json` — порада агента, в якому порядку робити хвости.
@Suite struct PriorityTests {
    let doc = TasksDocument(text: """
    # Задачі

    ## Work

    - [ ] Відповісти Максиму про **дизайн** листів (30.10, Slack DM Максим) — коментар 01.11: чекаю логи
    - [ ] Рев'ю PR по міграції пошуку (31.10, GitHub)
    - [ ] Звіт (01.11, аппка)

    ## zvod

    - [ ] Сортування порада агента в хвостах (07.11, аппка)

    ## Закрито
    """)

    var open: [TaskItem] { doc.sections.flatMap(\.items).filter(\.isOpen) }

    @Test func matchesAcrossSectionsInOrder() throws {
        let json = """
        {"generated_at": "2026-11-07T09:05:00+02:00", "items": [
          {"task": "Сортування порада агента в хвостах", "project": "zvod", "why": "сьогодні"},
          {"task": "- [ ] Відповісти Максиму про дизайн листів (30.10, Slack DM Максим)", "why": "чекає 8 днів"},
          {"task": "Рев’ю PR по міграції", "why": "  "},
          {"task": "неіснуюча задача про щось"}
        ]}
        """
        let p = try JSONDecoder().decode(PriorityFile.self, from: Data(json.utf8))
        #expect(p.generatedAt != nil)
        let r = p.ranks(for: open)
        let byText = Dictionary(uniqueKeysWithValues: open.map { ($0.text, r[$0.id]) })
        #expect(byText["Сортування порада агента в хвостах"]??.rank == 0)
        #expect(byText.first { $0.key.hasPrefix("Відповісти") }?.value?.rank == 1)
        #expect(byText.first { $0.key.hasPrefix("Відповісти") }?.value?.why == "чекає 8 днів")
        #expect(byText.first { $0.key.hasPrefix("Рев") }?.value?.rank == 2)
        #expect(byText.first { $0.key.hasPrefix("Рев") }?.value?.why == nil)
        #expect(r.count == 3)
    }

    @Test func shortPrefixDoesNotMatch() {
        let p = PriorityFile(items: [.init(task: "Звіт про щось велике і довге"), .init(task: "Рев")])
        #expect(p.ranks(for: open).isEmpty)
        #expect(PriorityFile(items: [.init(task: "звіт")]).ranks(for: open).count == 1)   // точний збіг — так
    }

    @Test func nowTakesTopFiveInOrderWithKnownChips() throws {
        let json = """
        {"items": [
          {"task": "Сортування порада агента в хвостах", "why": "сьогодні", "can": ["draft", "steps", "draft", "dance", "context", "estimate"]},
          {"task": "неіснуюча задача про щось", "can": ["draft"]},
          {"task": "Звіт", "why": "пт"},
          {"task": "Рев'ю PR по міграції пошуку", "can": ["CONTEXT"]}
        ]}
        """
        let p = try JSONDecoder().decode(PriorityFile.self, from: Data(json.utf8))
        let now = p.now(for: open)
        #expect(now.map(\.item.text) == ["Сортування порада агента в хвостах", "Звіт", "Рев'ю PR по міграції пошуку"])
        #expect(now[0].can.map(\.id) == ["draft", "steps", "context"])   // без повторів і невідомих, до трьох
        #expect(now[1].can.isEmpty)
        #expect(now[2].can.map(\.id) == ["context"])
        #expect(p.now(for: open, limit: 2).count == 2)
    }

    @Test func oldFileWithoutCanStillDecodes() throws {
        let p = try JSONDecoder().decode(PriorityFile.self, from: Data(#"{"items": [{"task": "Звіт"}]}"#.utf8))
        #expect(p.now(for: open).first?.can == [])
    }

    @Test func promptListsAssistIds() {
        for a in TailsAssist.all { #expect(AgentJobKind.priorityCore.contains("\"\(a.id)\"")) }
        #expect(ZvodkaSkill.text.contains("\"can\""))
    }

    @Test func assistsForAnyRankedItem() throws {
        let p = try JSONDecoder().decode(PriorityFile.self, from: Data(#"{"items": [{"task": "Звіт", "can": ["steps"]}, {"task": "Сортування порада агента в хвостах"}]}"#.utf8))
        let byText = Dictionary(uniqueKeysWithValues: open.map { ($0.text, $0) })
        #expect(p.assists(for: byText["Звіт"]!).map(\.id) == ["steps"])
        #expect(p.assists(for: byText["Сортування порада агента в хвостах"]!).isEmpty)
        #expect(p.assists(for: open.first { $0.text.hasPrefix("Рев") }!).isEmpty)   // не в пораді
    }
}
