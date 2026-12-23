import Testing
import Foundation
@testable import ZvodCore

/// Пакет ідей 03.11: гнучкі проєкти, паралельні треди, підсумок у треді, фокус, action items.
@Suite struct FlexibleProjectsTests {
    @Test func unknownSectionBecomesProject() {
        OwnerSpheres.install()
        #expect(TasksSectionKind(sectionTitle: "zvod") == .project(.zvod, notMine: false))
        #expect(TasksSectionKind(sectionTitle: "Zvod Ideas") == .project(ProjectCode("zvod-ideas"), notMine: false))
        #expect(TasksSectionKind(sectionTitle: "zvod — в циклі, не моє") == .project(.zvod, notMine: true))
        #expect(TasksSectionKind(sectionTitle: "Shop / PD") == .project(.shop, notMine: false))
        #expect(TasksSectionKind(sectionTitle: "AI агенту") == .ai)
        #expect(TasksSectionKind(sectionTitle: "Закрито") == .closed)
    }

    @Test func newProjectSectionIsUsedForAdds() {
        let doc = TasksDocument(text: "# Задачі\n\n## zvod\n\n- [ ] стара (01.11, аппка)\n\n## Закрито\n")
        let lines = TasksEditor.add("нова", to: .project(.zvod, notMine: false), in: doc)
        let i = lines.firstIndex(of: "## zvod")!
        #expect(lines[i + 2].hasPrefix("- [ ] нова"))
        #expect(lines.filter { $0.hasPrefix("## zvod") }.count == 1)
    }

    /// 20.11: зашитих сфер немає — спершу сфери конфігу, далі знайдені в базі, без архівних і дублів.
    @Test func selectableAddsFoundWithoutDuplicates() {
        let all = ProjectCode.selectable(spheres: ["work", "home", "old"], archived: ["old"],
                                         found: [ProjectCode("garden"), ProjectCode("garden"), ProjectCode("work"), ProjectCode("old")])
        #expect(all.map(\.code) == ["work", "home", "garden"])
        #expect(!all.contains(.shop))
    }

    @Test func pdNormalizesToShop() {
        OwnerSpheres.install()
        #expect(ProjectCode.pd.normalized == .shop)
        #expect(ProjectCode.zvod.normalized == .zvod)
        #expect(ProjectCode("garden").normalized == ProjectCode("garden"))
        #expect(ProjectCode.shop.displayName == "shop", "назва — з конфігу через sphereTitle")
    }
}

@Suite struct ParallelRunsTests {
    @Test func writtenPathsFromEditAndWrite() {
        let edit = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Edit","input":{"file_path":"/l/tasks.md","old_string":"a","new_string":"b"}}]}}"#
        #expect(AgentEvent.writtenPaths(line: edit) == ["/l/tasks.md"])
        let read = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/l/tasks.md"}}]}}"#
        #expect(AgentEvent.writtenPaths(line: read).isEmpty)
        #expect(AgentEvent.writtenPaths(line: #"{"type":"result"}"#).isEmpty)
    }

    @Test func relativeToRoot() {
        let root = URL(fileURLWithPath: "/tmp/lb")
        #expect(RunChanges.relative("/tmp/lb/people/x.md", root: root) == "people/x.md")
        #expect(RunChanges.relative("people/x.md", root: root) == "people/x.md")
        #expect(RunChanges.relative("/etc/hosts", root: root) == nil)
    }

    @Test func attributionOnlyWhileOthersActive() {
        let c = RunChanges(modified: ["tasks.md", "people/a.md"], added: [".lebase/threads/t1.md"], diffStat: " tasks.md | 2 +-\n people/a.md | 1 +")
        let mine = c.attributed(to: ["tasks.md", ".lebase/threads/t1.md"], othersActive: true)
        #expect(mine.files == [".lebase/threads/t1.md", "tasks.md"])
        #expect(!mine.diffStat.contains("people"))
        #expect(c.attributed(to: [], othersActive: false) == c)
    }

    @Test func onlyThreadsRunInParallel() {
        #expect(AgentJobKind.thread(threadId: "t", title: "x", text: "y", prompt: "z", sessionId: nil).canRunInParallel)
        #expect(!AgentJobKind.zvodka.canRunInParallel)
        #expect(!AgentJobKind.custom(prompt: "p").canRunInParallel)
    }
}

@Suite struct ReplySummaryTests {
    @Test func leadRestAndLeftover() {
        let text = """
        Розділив: тепер `lebase` — це база, а `zvod` — аппка.

        - **Ідеї тепер пишемо в projects/zvod.**
        - Код аппки не чіпав.

        Що лишилось:
        1. Додати `zvod` у ProjectCode.swift.
        2. Перепублікувати артефакт.
        """
        let s = ReplySummary.split(MarkdownDoc.parse(text))
        #expect(s.hasLead)
        #expect(s.rest.count == 1)
        #expect(s.leftover.count == 2)
    }

    @Test func noLeadWhenStartsWithList() {
        let s = ReplySummary.split(MarkdownDoc.parse("- один\n- два"))
        #expect(!s.hasLead)
        #expect(s.leftover.isEmpty)
    }
}

@Suite struct FocusItemTests {
    @Test func labelBeforeColon() {
        let it = IndexFocus.item("Кабінет: демо у Львові 2–5.11, код-фриз")
        #expect(it.label == "Кабінет")
        #expect(it.text == "демо у Львові 2–5.11, код-фриз")
        #expect(IndexFocus.item("**Main:** реліз").label == "Main")
    }

    @Test func noLabelForSentences() {
        #expect(IndexFocus.item("Мої хвости — у tasks.md. Нове 25.10: sidekick").label == nil)
        #expect(IndexFocus.item("Моя пропозиція (не рішення, 13.10): довести").label == nil)
        #expect(IndexFocus.item("Просто текст без двокрапки").label == nil)
    }
}

@Suite struct MeetingEditorTests {
    let lines = ["# Міт", "", "## Суть", "- не action", "", "## Action items", "- [ ] **Остап:** колонка", "  продовження",
                 "- **Я:** без чекбокса", "- [x] **Я:** готово", "", "## Нотатки", "- [ ] не чіпати"]

    @Test func checksAndUnchecks() {
        let a = MeetingEditor.setAction(0, done: true, in: lines)!
        #expect(a[6] == "- [x] **Остап:** колонка")
        #expect(a[7] == "  продовження")
        let b = MeetingEditor.setAction(2, done: false, in: lines)!
        #expect(b[9] == "- [ ] **Я:** готово")
        #expect(b[12] == "- [ ] не чіпати")
    }

    @Test func addsCheckboxToPlainBullet() {
        #expect(MeetingEditor.setAction(1, done: true, in: lines)![8] == "- [x] **Я:** без чекбокса")
    }

    @Test func outOfRangeIsNil() {
        #expect(MeetingEditor.setAction(5, done: true, in: lines) == nil)
        #expect(MeetingEditor.setAction(0, done: true, in: ["# без секції"]) == nil)
    }
}
