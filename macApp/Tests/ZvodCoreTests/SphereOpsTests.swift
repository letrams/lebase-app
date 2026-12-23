import Testing
import Foundation
@testable import ZvodCore

/// Сфери: код і секція з назви, архів/повернути, перенос, видалення порожньої (`spheres.md`, SET-02/02a/02b).
@Suite struct SphereOpsTests {
    typealias Sphere = LebaseConfig.Sphere

    @Test func cyrillicTitleGivesSlugCode() {
        #expect(ProjectCode.fromTitle("Університет").code == "universytet")
        #expect(ProjectCode.fromTitle("Пет-проєкт").code == "pet-proiekt")
        #expect(ProjectCode.fromTitle("Zvod Ideas").code == "zvod-ideas")
        #expect(ProjectCode.fromTitle("home").code == "home")
        #expect(TasksSectionKind(sectionTitle: "Університет").project?.code == "universytet")
        #expect(TasksSectionKind(sectionTitle: "Університет — в циклі, не моє") == .project(ProjectCode("universytet"), notMine: true))
    }

    @Test func newCodeAndSectionTitle() {
        #expect(Sphere.newCode(title: "Університет", taken: []) == "universytet")
        #expect(Sphere.newCode(title: "Фриланс", taken: ["frylans"]) == "frylans-2")
        #expect(Sphere.newCode(title: "Фриланс", taken: ["frylans", "frylans-2"]) == "frylans-3")
        let s = Sphere(code: "universytet", title: "Університет", color: "#7AA7FF")
        #expect(s.sectionTitle == "Університет")
        let odd = Sphere(code: "bloh-pet", title: "Блог (пет)", color: "#7AA7FF")
        #expect(odd.sectionTitle == "bloh-pet", "з назви вийшов би інший код — секція кодом")
        // Секція з назви читається тим самим кодом.
        let doc = TasksDocument(text: "## \(s.sectionTitle)\n\n- [ ] а (01.11, аппка)\n")
        #expect(SphereStats.taskCount(doc, code: "universytet") == 1)
    }

    @Test func blockers() {
        let a = Sphere(code: "a", title: "A", color: "#1"), b = Sphere(code: "b", title: "B", color: "#2")
        var c = b; c.archived = "2026-11-01"
        #expect(SphereRemovalBlocker.check(code: "a", focus: "a", spheres: [a, b]) == .focus)
        #expect(SphereRemovalBlocker.check(code: "b", focus: "a", spheres: [a, b]) == nil)
        #expect(SphereRemovalBlocker.check(code: "a", focus: "x", spheres: [a, c]) == .last)
        #expect(SphereRemovalBlocker.check(code: "a", focus: "a", spheres: [a, c]) == .last, "остання важливіша за фокус")
    }

    func config() -> LebaseConfig {
        LebaseConfig(spheres: [Sphere(code: "blog", title: "Блог", color: "#1"), Sphere(code: "me", title: "Особисте", color: "#2")],
                     sources: [
                        .init(name: "claude.ai Slack", role: "chats", spheres: ["blog", "me"],
                              routes: [.init(id: "r1", match: "#blog", sphere: "blog"), .init(id: "r2", match: "#home", sphere: "me")]),
                        .init(name: "github", role: "code", spheres: ["blog"]),
                     ],
                     modules: [ModuleState(id: "blog-stats", enabled: true), ModuleState(id: "eng", enabled: true)])
    }

    @Test func boundSourcesNamed() {
        #expect(config().boundSources(to: "blog") == ["Slack", "Slack #blog", "github"])
    }

    @Test func archiveAndRestoreRoundTrip() {
        let before = config()
        var c = before
        c.archiveSphere("blog", today: "2026-11-08")
        #expect(c.spheres[0].archived == "2026-11-08")
        #expect(c.sources[0].spheres == ["me"] && c.sources[1].spheres == [])
        #expect(c.sources[0].routes?[0].sphere == nil && c.sources[0].routes?[1].sphere == "me")
        #expect(c.spheres[0].unbound == .init(sources: ["claude.ai Slack", "github"], routes: ["r1"]))
        #expect(c.modules == before.modules, "архів модулі не чіпає")
        c.restoreSphere("blog")
        #expect(c.spheres == before.spheres)
        #expect(c.sources[0].routes == before.sources[0].routes)
        #expect(Set(c.sources[0].spheres) == ["blog", "me"] && c.sources[1].spheres == ["blog"])
    }

    @Test func archiveSurvivesJSON() throws {
        var c = config()
        c.archiveSphere("blog", today: "2026-11-08")
        let back = try JSONDecoder().decode(LebaseConfig.self, from: JSONEncoder().encode(c))
        #expect(back == c)
    }

    @Test func mergeRebindsAndDisablesModules() {
        var c = config()
        c.mergeSphere("blog", into: "me", modules: ["blog-stats"])
        #expect(c.spheres.map(\.code) == ["me"])
        #expect(c.sources[0].spheres == ["me"], "без дублів")
        #expect(c.sources[1].spheres == ["me"])
        #expect(c.sources[0].routes?.map(\.sphere) == ["me", "me"])
        #expect(c.modules.map(\.enabled) == [false, true])
    }

    @Test func deleteUnbinds() {
        var c = config()
        c.deleteSphere("blog", modules: ["blog-stats"])
        #expect(c.spheres.map(\.code) == ["me"])
        #expect(c.sources[0].spheres == ["me"] && c.sources[1].spheres == [])
        #expect(c.sources[0].routes?.map(\.sphere) == [nil, "me"])
        #expect(c.modules[0].enabled == false)
    }

    @Test func filePlanSuffixes() {
        let plan = SphereFiles.plan(moving: ["notes.md", "a/b.tar.gz", "README.md", ".env", "x"],
                                    into: ["notes.md", "a/b.tar.gz", "README.md", "README-2.md", ".env", "x"])
        #expect(plan.map(\.to) == ["notes-2.md", "a/b-2.tar.gz", "README-3.md", ".env-2", "x-2"])
        #expect(SphereFiles.plan(moving: ["new.md"], into: ["old.md"]).map(\.to) == ["new.md"])
    }

    @Test func listFilesRecursively() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sphere-files-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub/deep"), withIntermediateDirectories: true)
        try "a".write(to: dir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try "b".write(to: dir.appendingPathComponent("sub/deep/n.md"), atomically: true, encoding: .utf8)
        try "c".write(to: dir.appendingPathComponent(".hidden"), atomically: true, encoding: .utf8)
        #expect(SphereFiles.list(dir) == [".hidden", "README.md", "sub/deep/n.md"])
        #expect(SphereFiles.list(dir.appendingPathComponent("nope")) == [])
    }

    static let tasks = """
    # Задачі

    ## Блог

    - [ ] Пост про git (01.11, аппка)
      підрядок
    - [ ] Обкладинка (02.11, аппка) — коментар 03.11: світла

    ## Особисте

    Дім і подорожі.

    - [ ] Квитки (01.11, аппка)

    ## Блог — в циклі, не моє

    - Олена пише гайд

    ## AI агенту

    - [ ] Звести статистику (01.11, аппка)

    ## Закрито

    - [x] 2026-11-01 — Стара (30.10, аппка)
    """

    let blog = ProjectCode.fromTitle("Блог"), me = ProjectCode.fromTitle("Особисте")

    @Test func moveSectionToTopOfTarget() {
        let doc = TasksDocument(text: Self.tasks)
        let out = TasksEditor.moveSection(from: blog, to: me, toTitle: "Особисте", in: doc)
        let text = out.joined(separator: "\n")
        #expect(text == """
        # Задачі

        ## Особисте

        Дім і подорожі.

        - [ ] Пост про git (01.11, аппка)
          підрядок
        - [ ] Обкладинка (02.11, аппка) — коментар 03.11: світла
        - [ ] Квитки (01.11, аппка)

        ## Особисте — в циклі, не моє

        - Олена пише гайд

        ## AI агенту

        - [ ] Звести статистику (01.11, аппка)

        ## Закрито

        - [x] 2026-11-01 — Стара (30.10, аппка)
        """)
        let d = TasksDocument(text: text)
        #expect(SphereStats.taskCount(d, code: blog.code) == 0)
        #expect(d.section(.project(me, notMine: false))?.openItems.count == 3)
    }

    @Test func moveSectionIntoExistingNotMineAndEmptyTarget() {
        let text = "## A\n\n- [ ] x (01.11, аппка)\n\n## B\n\n## Закрито\n"
        let out = TasksEditor.moveSection(from: ProjectCode("a"), to: ProjectCode("b"), toTitle: "B", in: TasksDocument(text: text))
        #expect(out.joined(separator: "\n") == "## B\n\n- [ ] x (01.11, аппка)\n\n## Закрито\n")
    }

    @Test func removeEmptySections() {
        let text = "## A\n\n## B\n\n- [ ] y (01.11, аппка)\n\n## A — в циклі, не моє\n\n## Закрито\n"
        let out = TasksEditor.removeSections(of: ProjectCode("a"), in: TasksDocument(text: text))
        #expect(out.joined(separator: "\n") == "## B\n\n- [ ] y (01.11, аппка)\n\n## Закрито\n")
    }

    @Test func sphereFromWords() {
        let reply = #"Ось: {"spheres": [{"title": "Університет", "kind": "study", "about": "лекції і здачі"}], "sources": ["telegram", "nope"]}"#
        let s = SphereFromWords.parse(reply, known: ["telegram", "claude.ai Google Calendar"])
        #expect(s == SphereFromWords(title: "Університет", kind: "study", about: "лекції і здачі", sources: ["telegram"]))
        #expect(SphereFromWords.parse("не знаю", known: []) == nil)
        #expect(AgentSetupSuggestion.spherePrompt(description: "пари", sources: ["telegram"]).contains("telegram"))
    }

    @Test func renamedTitleShownEverywhere() {
        OwnerSpheres.install()
        // Як у справжній базі: сфера zvod перейменована на «Lebase-app», секція лишилась `## zvod`.
        let spheres = [Sphere(code: "zvod", title: "Lebase-app", color: "#4ADE80"),
                       Sphere(code: "shop", title: "Крамниця", color: "#4ADE80")]
        #expect(spheres.sphereTitle(.zvod) == "Lebase-app")
        #expect(spheres.sphereTitle(.pd) == "Крамниця", "pd = shop")
        #expect(spheres.sphereTitle(.sidekick) == "sidekick", "сфери немає — displayName")
        #expect(spheres.sectionLabel("zvod") == "Lebase-app")
        #expect(spheres.sectionLabel("zvod — в циклі, не моє") == "Lebase-app — в циклі, не моє")
        #expect(spheres.sectionLabel("Shop / PD") == "Крамниця")
        #expect(spheres.sectionLabel("AI агенту") == "AI агенту")
        #expect(spheres.sectionLabel("Закрито") == "Закрито")
        // Перейменування не міняє код: секція `## zvod` і далі читається сферою zvod.
        let doc = TasksDocument(text: "## zvod\n\n- [ ] а (01.11, аппка)\n")
        #expect(SphereStats.taskCount(doc, code: "zvod") == 1)
    }
}
