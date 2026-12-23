import Testing
import Foundation
@testable import ZvodCore

private func tempDir() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct SafeFileTests {
    @Test func refusesToOverwriteChangedFile() throws {
        let url = try tempDir().appendingPathComponent("tasks.md")
        try "a\n".write(to: url, atomically: true, encoding: .utf8)
        let snap = try SafeFile.read(url)
        try "b\n".write(to: url, atomically: true, encoding: .utf8)   // хтось інший
        #expect(throws: SafeFileError.self) { try SafeFile.write("c\n", replacing: snap) }
        #expect(try String(contentsOf: url, encoding: .utf8) == "b\n")
        try SafeFile.write("c\n", replacing: try SafeFile.read(url))
        #expect(try String(contentsOf: url, encoding: .utf8) == "c\n")
    }
}

@Suite struct IndexFocusTests {
    @Test func parse() {
        let text = """
        # Index

        ## Зараз у фокусі

        <!-- 3–5 рядків -->
        - Кабінет: реліз онбордингу до 4–5.11.
        - Усе по цьому — у Slack [#…C0EXAMPLE01](https://acme.slack.com/archives/C0EXAMPLE01).
        - Мої хвости — у [tasks.md](tasks.md).

        ## Проєкти

        - не фокус
        """
        #expect(IndexFocus.parse(text) == [
            "Кабінет: реліз онбордингу до 4–5.11.",
            "Усе по цьому — у Slack [#…C0EXAMPLE01](https://acme.slack.com/archives/C0EXAMPLE01).",
            "Мої хвости — у tasks.md.",
        ])
    }
}

@Suite struct InboxTests {
    @Test func slug() {
        #expect(Slug.make("Баг кабінету demo — уже в Jira?") == "bah-kabinetu-demo-uzhe-v-jira")
        #expect(Slug.make("Їжак і Юля") == "yizhak-i-yulia")
        #expect(Slug.make("???") == "note")
        #expect(Slug.make(String(repeating: "слово ", count: 20)).count <= 40)
    }

    @Test func writeAndList() throws {
        let root = try tempDir()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("inbox"), withIntermediateDirectories: true)
        try "readme".write(to: root.appendingPathComponent("inbox/README.md"), atomically: true, encoding: .utf8)
        let url = try Inbox.write(note: "api.example.md — чекаємо доку від Олени\nдеталі", project: .shop, lebase: root, now: Fixtures.now)
        #expect(url.lastPathComponent == "2026-11-01-1402-api-example-md-chekaiemo-doku-vid-oleny.md")
        #expect(try String(contentsOf: url, encoding: .utf8) == "api.example.md — чекаємо доку від Олени\nдеталі\n\n(нотатка, shop, 01.11 14:02, аппка)\n")
        let items = Inbox.list(lebase: root)
        #expect(items.count == 1)
        #expect(items.first?.title == "api.example.md — чекаємо доку від Олени")
        #expect(items.first?.project == .shop)
        #expect(items.first?.kind == "нотатка")
        #expect(items.first?.origin == .quick)
    }

    @Test func origin() throws {
        let root = try tempDir()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("inbox"), withIntermediateDirectories: true)
        let z = try Inbox.write(note: "Acme: скинете рахунок?", project: .work, lebase: root, now: Fixtures.now, fromZvodka: true)
        #expect(try String(contentsOf: z, encoding: .utf8).hasSuffix("(нотатка, work, 01.11 14:02, аппка, збір)\n"))
        try "brief.md — чекаємо доку\n".write(to: root.appendingPathComponent("inbox/brief.md"), atomically: true, encoding: .utf8)
        let byName = Dictionary(uniqueKeysWithValues: Inbox.list(lebase: root).map { ($0.url.lastPathComponent, $0) })
        #expect(byName[z.lastPathComponent]?.origin == .zvodka)
        #expect(byName[z.lastPathComponent]?.project == .work)
        #expect(byName["brief.md"]?.origin == .file)
        #expect(byName["brief.md"]?.project == nil)
    }
}

@Suite struct MeetingsTests {
    @Test func recent() throws {
        let root = try tempDir()
        let dir = root.appendingPathComponent("meetings")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try "# Daily\n---\ndate: 2026-10-30\nproject: work\n---\n".write(to: dir.appendingPathComponent("2026-10-30-work-daily.md"), atomically: true, encoding: .utf8)
        try "# Інвентар\n---\nproject: [home, me]\n---\n".write(to: dir.appendingPathComponent("2026-10-31-home-inventory.md"), atomically: true, encoding: .utf8)
        try "notes".write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let m = Meetings.recent(lebase: root)
        #expect(m.map(\.title) == ["Інвентар", "Daily"])
        #expect(m.map(\.project) == ["home", "work"])
        #expect(m[1].date == "2026-10-30")
    }
}

@Suite struct MeetingFileTests {
    @Test func parsesTitleBeforeFrontmatterAndSections() {
        let text = """
        # Синк: каталог

        ---
        date: 2026-11-02
        project: shop
        people: [olena-koval, ihor-bondar]
        source: https://notes.granola.ai/d/66c2
        ---

        10:33 Київ, щоденний синк.

        ## Суть
        Олег перевірив каталог.
        Знайшов баги.

        ## Рішення
        - Олег робить список недоробок.

        ## Action items
        - [ ] **Олег:** закрити дві задачі,
          що лишились.
        - [ ] **Я:** описати задачі.
        """
        let m = MeetingFile.parse(url: URL(fileURLWithPath: "/x/meetings/2026-11-02-shop-catalog-sync.md"), text: text)
        #expect(m.title == "Синк: каталог")
        #expect(m.date == "2026-11-02")
        #expect(m.project == "shop")
        #expect(m.people == ["olena-koval", "ihor-bondar"])
        #expect(m.source == "https://notes.granola.ai/d/66c2")
        #expect(m.intro == "10:33 Київ, щоденний синк.")
        #expect(m.when == "10:33 Київ, щоденний синк")
        #expect(m.introRest.isEmpty)
        #expect(m.gist == "Олег перевірив каталог. Знайшов баги.")
        #expect(m.decisions == ["Олег робить список недоробок."])
        #expect(m.actionItems.count == 2)
        #expect(m.actionItems[0] == "[ ] **Олег:** закрити дві задачі, що лишились.")
        #expect(m.myActionItems == ["[ ] **Я:** описати задачі."])
        #expect(m.hasDecisions)
        #expect(!m.isOneOnOne)
    }

    @Test func frontmatterFirstAndOneOnOne() {
        let text = "---\ndate: 2026-10-28\nproject: work\npeople: []\n---\n\n# 1:1 Ігор Левчук\n\n## Суть\nОк.\n"
        let m = MeetingFile.parse(url: URL(fileURLWithPath: "/x/meetings/2026-10-28-work-1-1-levchuk.md"), text: text)
        #expect(m.title == "1:1 Ігор Левчук")
        #expect(m.people.isEmpty)
        #expect(m.isOneOnOne)
        #expect(m.gist == "Ок.")
        #expect(m.when == nil)
    }

    @Test func whenFromFrontmatterOrIntro() {
        let fm = "---\ndate: 2026-11-02\nproject: work\ntime: 11:30–12:10\nplace: Google Meet\n---\n# Release Sync\n\n11:00 інше\n\n## Суть\nОк.\n"
        let a = MeetingFile.parse(url: URL(fileURLWithPath: "/x/meetings/2026-11-02-work-ms.md"), text: fm)
        #expect(a.when == "11:30–12:10, Google Meet")
        #expect(a.introRest == "11:00 інше")

        let intro = "# Sync\n\n**11:30–12:10**, Google Meet.\nБули: Олег, Ігор.\n\n## Суть\nОк.\n"
        let b = MeetingFile.parse(url: URL(fileURLWithPath: "/x/meetings/2026-11-02-design-sync.md"), text: intro)
        #expect(b.when == "11:30–12:10, Google Meet")
        #expect(b.introRest == "Були: Олег, Ігор.")

        let none = MeetingFile.parse(url: URL(fileURLWithPath: "/x/meetings/2026-11-02-x-y.md"), text: "# Y\nБули всі. О 10:00 почали.\n## Суть\nОк.\n")
        #expect(none.when == nil)
        #expect(none.introRest == "Були всі. О 10:00 почали.")
        #expect(!none.isOneOnOne)
        let pair = MeetingFile.parse(url: URL(fileURLWithPath: "/x/meetings/2026-11-03-design-marta.md"), text: "---\npeople: [marta]\n---\n# Олена ↔ Марта\n")
        #expect(pair.isOneOnOne)
    }
}
