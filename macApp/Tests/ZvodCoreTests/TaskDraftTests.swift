import Testing
import Foundation
@testable import ZvodCore

@Suite struct TaskDraftTests {
    let spheres = [
        LebaseConfig.Sphere(code: "freelance", title: "Фриланс", color: "#4ADE80"),
        LebaseConfig.Sphere(code: "work", title: "Work", color: "#7AA7FF"),
        LebaseConfig.Sphere(code: "home-lab", title: "Home Lab", color: "#FBBF24"),
        LebaseConfig.Sphere(code: "old", title: "Стара", color: "#FBBF24", archived: "2026-10-01"),
    ]

    func parse(_ t: String, focus: ProjectCode? = nil, current: ProjectCode = .work) -> TaskDraft {
        TaskDraft.parse(text: t, spheres: spheres, focus: focus, current: current, now: Fixtures.now)
    }

    @Test func tagByTitleIsRemovedFromText() {
        let d = parse("Скинути Андрію рахунок до пт, чекаю акт #фриланс")
        #expect(d.project == ProjectCode("freelance"))
        #expect(d.reason == .tag("фриланс"))
        #expect(d.text == "Скинути Андрію рахунок до пт, чекаю акт")
        #expect(d.waiting == "чекаю: акт")
        #expect(d.deadline.map { TaskDraft.deadlineLabel($0) } == "пт 6.11")
        #expect(!d.toAgent)
    }

    @Test func tagByCodeCaseInsensitiveAndInMiddle() {
        let d = parse("Полагодити #Home-Lab роутер")
        #expect(d.project == ProjectCode("home-lab"))
        #expect(d.text == "Полагодити роутер")
        #expect(parse("Оновити #homelab сервер").project == ProjectCode("home-lab"), "назва без пробілів теж")
    }

    @Test func unknownTagStaysInText() {
        let d = parse("Пост у #team-dev про відпустки", focus: .shop)
        #expect(d.text == "Пост у #team-dev про відпустки")
        #expect(d.project == .shop)
        #expect(d.reason == .focus)
    }

    @Test func archivedSphereNotChosen() {
        #expect(parse("Щось #стара").project == .work)
    }

    @Test func fallbackFocusThenCurrent() {
        #expect(parse("Рахунок Acme за жовтень — нагадати", focus: ProjectCode("freelance")).reason == .focus)
        let d = parse("Рахунок Acme за жовтень", current: .me)
        #expect(d.project == .me)
        #expect(d.reason == .current)
    }

    @Test func agentPrefix() {
        let d = parse("агенту: зібрати статус по CRM #work")
        #expect(d.toAgent)
        #expect(d.text == "зібрати статус по CRM")
        #expect(d.section() == .ai)
        #expect(parse("Агенту: перевірити").toAgent)
        #expect(parse("Написати агенту листа").toAgent == false)
        #expect(parse("Звичайна").section(agent: true) == .ai, "кнопка ✦")
    }

    @Test func deadlinesFromWords() {
        #expect(parse("Здати звіт до 10.11").deadline?.label == "10.11")
        #expect(parse("Відпустка з 23.11").deadline == nil, "дата без «до» — не дедлайн")
        #expect(parse("Навчання вт 3.11 15:00").deadline.map { TaskDraft.deadlineLabel($0) } == "вт 3.11")
        #expect(parse("Закрити акти до кінця року").deadline != nil)
        #expect(parse("Просто задача").deadline == nil)
    }

    @Test func waitingFromWords() {
        #expect(parse("Мерж релізу, чекаю: Андрій").waiting == "чекаю: Андрій")
        #expect(parse("Максим чекає звіт").waiting == "чекає: Максим")
        #expect(parse("Купити хліб").waiting == nil)
    }

    @Test func multiline() {
        #expect(parse("перше\nдруге").isMultiline)
        #expect(!parse("одне").isMultiline)
    }
}

@Suite struct SimilarTaskTests {
    let doc = TasksDocument(text: """
    ## Фриланс

    - [ ] Скинути клієнту Acme рахунок за жовтень (02.11, пошта)
    - [ ] Правки до лендингу студії (01.11, пошта)

    ## Закрито

    - [x] 2026-10-28 — Оновити договір з Acme на листопад (галочка в аппці 11:38)

    """, now: Fixtures.now)

    @Test func similarWords() {
        let t = SimilarTask.find("Рахунок Acme за жовтень — нагадати", in: doc)
        #expect(t?.text == "Скинути клієнту Acme рахунок за жовтень")
    }

    @Test func samePrefix() {
        #expect(SimilarTask.find("правки до лендингу", in: doc)?.text == "Правки до лендингу студії")
    }

    @Test func differentIsNil() {
        #expect(SimilarTask.find("Купити квитки до Львова", in: doc) == nil)
        #expect(SimilarTask.find("Acme", in: doc) == nil, "коротке не порівнюємо")
    }

    @Test func closedNotOffered() {
        #expect(SimilarTask.find("Оновити договір з Acme на листопад", in: doc) == nil)
    }
}

@Suite struct TasksEditorUndoTests {
    let doc = TasksDocument(text: Fixtures.tasks, now: Fixtures.now)

    func roundTrip(_ kind: TasksSectionKind, in d: TasksDocument) throws {
        let (lines, ins) = TasksEditor.insert("Нова задача", to: kind, source: "Quick-панель", in: d, at: Fixtures.now)
        #expect(lines.contains("- [ ] Нова задача (01.11, Quick-панель)"))
        #expect(lines == TasksEditor.add("Нова задача", to: kind, source: "Quick-панель", in: d, at: Fixtures.now))
        let back = try TasksEditor.undoAdd(ins, in: TasksDocument(text: lines.joined(separator: "\n"), now: Fixtures.now))
        #expect(back == d.lines, "скасування повертає файл байт у байт")
    }

    @Test func undoExistingSection() throws { try roundTrip(.project(.work, notMine: false), in: doc) }
    @Test func undoSectionWithIntroOnly() throws {
        try roundTrip(.ai, in: TasksDocument(text: "## AI агенту\n\nВступ.\n\n## Закрито\n", now: Fixtures.now))
    }
    @Test func undoEmptySection() throws {
        try roundTrip(.ai, in: TasksDocument(text: "## AI агенту\n## Закрито\n", now: Fixtures.now))
    }
    @Test func undoNewSectionBeforeClosed() throws { try roundTrip(.project(.me, notMine: false), in: doc) }
    @Test func undoNewSectionAtEnd() throws {
        try roundTrip(.project(.me, notMine: false), in: TasksDocument(text: "## Work\n\n- [ ] x (01.11, a)", now: Fixtures.now))
    }

    @Test func undoAfterOtherEditsKeepsThem() throws {
        let (lines, ins) = TasksEditor.insert("Нова задача", to: .project(.work, notMine: false), in: doc, at: Fixtures.now)
        var changed = lines
        changed.insert("- [ ] Дописав руками (01.11, руки)", at: 0)
        let back = try TasksEditor.undoAdd(ins, in: TasksDocument(text: changed.joined(separator: "\n"), now: Fixtures.now))
        #expect(back == ["- [ ] Дописав руками (01.11, руки)"] + doc.lines)
    }

    @Test func undoMissingThrows() throws {
        let (_, ins) = TasksEditor.insert("Нова задача", to: .ai, in: doc, at: Fixtures.now)
        #expect(throws: TasksEditError.self) { try TasksEditor.undoAdd(ins, in: doc) }
    }
}
