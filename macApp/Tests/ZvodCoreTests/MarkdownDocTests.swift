import Testing
@testable import ZvodCore

@Suite struct MarkdownDocTests {
    @Test func personFile() {
        let d = MarkdownDoc.parse("""
        ---
        project: work
        telegram:            # немає в діалогах
        email: [a@x.com, b@y.com]
        ---

        # Backend Developer

        Бекенд PHP,
        у кабінеті клієнта.

        ## Сильне
        - Перше
          продовження
          - вкладене
        1. Раз
        - [x] Зроблено
        - [ ] Ні

        | Дата | Що |
        |------|----|
        | 16.10 | [1:1](../meetings/a.md) |

        ```bash
        ls -la
        ```
        > цитата
        ---
        """)
        #expect(d.frontmatter.map(\.key) == ["project", "telegram", "email"])
        #expect(d.frontmatter[1].value == "")
        #expect(d.frontmatter[2].value == "a@x.com, b@y.com")
        #expect(d.title == "Backend Developer")
        #expect(d.blocks[1] == .paragraph("Бекенд PHP, у кабінеті клієнта."))
        #expect(d.blocks[2] == .heading(2, "Сильне"))
        guard case .list(let items) = d.blocks[3] else { Issue.record("not a list"); return }
        #expect(items.count == 5)
        #expect(items[0].text == "Перше продовження")
        #expect(items[1].level == 1)
        #expect(items[2].marker == .number(1))
        #expect(items[3].marker == .task(true))
        #expect(items[4].marker == .task(false))
        #expect(d.blocks[4] == .table(["Дата", "Що"], [["16.10", "[1:1](../meetings/a.md)"]]))
        #expect(d.blocks[5] == .code("bash", "ls -la"))
        #expect(d.blocks[6] == .quote("цитата"))
        #expect(d.blocks[7] == .rule)
    }

    @Test func titleBeforeFrontmatter() {
        let d = MarkdownDoc.parse("# Міт\n\n---\ndate: 2026-11-02\n---\n\n## Суть\nтекст")
        #expect(d.title == "Міт")
        #expect(d.frontmatter.first?.value == "2026-11-02")
        #expect(d.blocks.count == 3)
    }

    @Test func escapedPipeInTable() {
        #expect(MarkdownDoc.cells("| a \\| b | c |") == ["a | b", "c"])
    }
}
