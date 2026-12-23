import Testing
import Foundation
@testable import ZvodCore

private func makeBase() throws -> URL {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-base-\(UUID().uuidString)")
    let fm = FileManager.default
    func write(_ rel: String, _ text: String) throws {
        let u = root.appendingPathComponent(rel)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
    }
    try write("index.md", "# Index\n")
    try write("tasks.md", "## Work\n\n- [ ] Тріаж задач з Микитою (16.10, міт)\n- [ ] Інше (01.11, аппка)\n")
    try write("README.md", "# lebase\n")
    try write("people/mykyta-bondar.md", "---\nproject: work\nrole: frontend\n---\n# Mykyta Bondar (Микита)\n\nФронтенд <!-- уточнити -->\n")
    try write("people/oleh.md", "# Олег\n")
    try write("meetings/2026-10-16-work-1-1-mykyta.md", "# 1:1 Микита\n---\ndate: 2026-10-16\npeople: [mykyta-bondar]\n---\n")
    try write("meetings/2026-11-02-work-daily.md", "# Daily\n\n- [Микита](../people/mykyta-bondar.md) бере тестування\n- кеш на Cloudflare\n")
    try write("meetings/2026-11-03-other.md", "# Інше\n\nМикола\n")
    try write("me/med/analizy.md", "# Аналізи Микита\n")
    try write("projects/zvod/README.md", "# Zvod\n")
    try write(".lebase/threads/2026-11-02-shop.md", "---\nid: 2026-11-02-shop\ntask: Сайт магазину\n---\n\n## агент · 2026-11-02 10:00\nдля Cloudflare: мову в ключ\n")
    try write(".idea/x.md", "x")
    try fm.createDirectory(at: root.appendingPathComponent("empty"), withIntermediateDirectories: true)
    try fm.createDirectory(at: root.appendingPathComponent("code"), withIntermediateDirectories: true)
    try fm.createSymbolicLink(at: root.appendingPathComponent("projects/zvod/repo"), withDestinationURL: root.appendingPathComponent("code"))
    try write("code/CLAUDE.md", "# code\n")
    return root
}

@Suite struct BaseIndexTests {
    @Test func treeOrderHiddenAndPrivate() throws {
        let root = try makeBase()
        let idx = BaseIndex.scan(root: root)
        #expect(idx.nodes.map(\.name) == ["index.md", "tasks.md", "meetings", "people", "projects", "me", "code", "README.md"])
        let meetings = try #require(idx.nodes.first { $0.name == "meetings" })
        #expect(meetings.mdCount == 3)
        #expect(idx.nodes.first { $0.name == "me" }?.mdCount == 0)   // лише приватне всередині
        #expect(meetings.children.first?.name == "2026-11-03-other.md")   // файли з датою — новіші зверху
        // .idea, .lebase, порожні папки і симлінк repo — не в дереві; me/med — у дереві, але приватне.
        #expect(!idx.files.contains { $0.path.hasPrefix(".") || $0.path.contains("/repo/") })
        #expect(idx.files.first { $0.path == "me/med/analizy.md" }?.isPrivate == true)
        #expect(!idx.searchable.contains("me/med/analizy.md"))
        #expect(idx.searchable.contains(".lebase/threads/2026-11-02-shop.md"))
        #expect(BaseIndex.ancestors(of: "people/x/y.md") == ["people", "people/x"])
    }

    @Test func matchingByName() throws {
        let idx = BaseIndex.scan(root: try makeBase())
        #expect(idx.matching("myk").first?.path == "people/mykyta-bondar.md")
        #expect(idx.matching("meet daily").map(\.path) == ["meetings/2026-11-02-work-daily.md"])
        #expect(idx.matching("  ").isEmpty)
    }
}

@Suite struct BaseSearchTests {
    @Test func searchGroupsAndSnippets() throws {
        let root = try makeBase()
        let idx = BaseIndex.scan(root: root)
        let hits = BaseSearch.search("cloudflare", root: root, paths: idx.searchable)
        #expect(Set(hits.map(\.group)) == ["meetings", "треди"])
        let m = try #require(hits.first { $0.group == "meetings" })
        #expect(m.line == 4)
        #expect(m.snippet == "кеш на Cloudflare")
        #expect(BaseSearch.search("Аналізи", root: root, paths: idx.searchable).isEmpty)   // приватне не шукається
        #expect(BaseSearch.group(of: "tasks.md") == "tasks.md")
        #expect(BaseSearch.group(of: "index.md") == "корінь")
    }

    @Test func snippetTrims() {
        let line = String(repeating: "а", count: 100) + " Cloudflare " + String(repeating: "б", count: 100)
        let r = line.range(of: "Cloudflare")!
        let s = BaseSearch.snippet(line, match: r)
        #expect(s.hasPrefix("…") && s.hasSuffix("…") && s.contains("Cloudflare"))
    }
}

@Suite struct BaseLinksTests {
    @Test func aliasesForPeople() {
        let al = BaseLinks.aliases(path: "people/mykyta-bondar.md", text: "# Mykyta Bondar (Микита)\n")
        #expect(al == ["mykyta-bondar", "Mykyta Bondar", "Микита", "Микит"])
        #expect(BaseLinks.aliases(path: "meetings/x.md", text: "# X\n") == ["x"])
    }

    @Test func resolveAndMentions() {
        #expect(BaseLinks.resolve("../people/x.md", from: "meetings") == "people/x.md")
        #expect(BaseLinks.resolve("people/x.md", from: "") == "people/x.md")
        let al = ["mykyta-bondar", "Микит"]
        #expect(BaseLinks.mentions("[н](../people/mykyta-bondar.md)", from: "meetings/a.md", target: "people/mykyta-bondar.md", aliases: []))
        #expect(BaseLinks.mentions("з Микитою", from: "tasks.md", target: "people/mykyta-bondar.md", aliases: al))
        #expect(!BaseLinks.mentions("Микола", from: "tasks.md", target: "people/mykyta-bondar.md", aliases: al))
        #expect(!BaseLinks.mentions("ПоМикиті", from: "tasks.md", target: "people/mykyta-bondar.md", aliases: al))
    }

    @Test func findMentions() throws {
        let root = try makeBase()
        let idx = BaseIndex.scan(root: root)
        let found = BaseLinks.find(target: "people/mykyta-bondar.md", root: root, paths: idx.searchable)
        #expect(found.map(\.path) == ["meetings/2026-11-02-work-daily.md", "meetings/2026-10-16-work-1-1-mykyta.md", "tasks.md"])
        #expect(found.first?.title == "Daily")
        #expect(found.first?.meta == "meetings · 02.11")
        // Скасований пошук (новий вибір файлу) нічого не віддає.
        #expect(BaseLinks.find(target: "people/mykyta-bondar.md", root: root, paths: idx.searchable, cancelled: { true }).isEmpty)
    }

    @Test func caseFoldedWordMatch() {
        #expect(BaseLinks.containsWord("Зустріч з МИКИТОЮ", "Микит"))
        #expect(BaseLinks.containsWord("MYKYTA said", "mykyta"))
        #expect(!BaseLinks.containsWord("ПоМикиті", "Микит"))
        #expect(BaseLinks.containsWord("ПоМикиті, Микиті", "Микит"))
        #expect(!BaseLinks.containsWord("abc", ""))
    }

    @Test func projectOfFile() {
        #expect(BaseLinks.project(path: "projects/zvod/README.md", text: "") == "zvod")
        #expect(BaseLinks.project(path: "people/x.md", text: "---\nproject: Work\n---\n# X") == "work")
        #expect(BaseLinks.project(path: "index.md", text: "# I") == nil)
    }
}

@Suite struct InlineMarksTests {
    @Test func clarifyAndComments() {
        #expect(InlineMarks.prepare("Фронт (ліда нема — <!-- уточнити -->): ок") == "Фронт (ліда нема — ⟦уточнити⟧): ок")
        #expect(InlineMarks.prepare("Дата <!-- уточнити: з якого числа -->.") == "Дата ⟦уточнити: з якого числа⟧.")
        #expect(InlineMarks.prepare("Задача <!-- t:2026-11-03-x -->") == "Задача")
        #expect(InlineMarks.prepare("без коментарів") == "без коментарів")
    }

    /// 20.11: сайти — з дампів Борди (`JiraSites`), не зашиті; тест ставить ту саму карту, що й справжні дампи.
    @Test func jiraKeys() {
        let dump = #"{"site": "acme.atlassian.net", "jql": "", "issues": [{"key": "WEB-1"}, {"key": "APP-2"}]}"#
        let shop = #"{"site": "shop.atlassian.net", "jql": "", "issues": [{"key": "PD-3"}]}"#
        let sites = JiraSites.sites(in: Data(dump.utf8)).merging(JiraSites.sites(in: Data(shop.utf8))) { a, _ in a }
        #expect(sites == ["WEB": "acme.atlassian.net", "APP": "acme.atlassian.net", "PD": "shop.atlassian.net"])
        InlineMarks.jiraSites = sites
        let t = "APP-101/102, WEB-202 і FOO-1, а ще browse/APP-1 та PD-12."
        let keys = InlineMarks.jiraKeys(in: t).map { String(t[$0.range]) }
        #expect(keys == ["APP-101", "WEB-202", "PD-12"])
        #expect(InlineMarks.jiraKeys(in: "WEB-1").first?.url.absoluteString == "https://acme.atlassian.net/browse/WEB-1")
    }
}

@Suite struct FileThreadTests {
    @Test func fileFieldRoundTrip() {
        let t = TaskThread(id: "2026-11-05-fail-mykyta", task: "Файл: people/mykyta-bondar.md", project: "work", file: "people/mykyta-bondar.md")
        let back = TaskThread.parse(t.serialized())
        #expect(back.file == "people/mykyta-bondar.md")
        #expect(back.project == "work")
        #expect(AgentJobKind.fileThreadPrompt(file: "people/x.md", project: nil, threadPath: ".lebase/threads/t.md", message: "що нового?").contains("people/x.md"))
    }
}
