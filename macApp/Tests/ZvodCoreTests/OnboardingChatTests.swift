import Foundation
import Testing
@testable import ZvodCore

@Suite struct OnboardingChatTests {
    @Test func parseAndApply() {
        let r = OnboardingChat.parse("""
        Зрозумів, виділив 4 сфери. Ще два питання:
        ?? Obsidian || підлаштуйся || перенеси під формат
        ?? Коли збирати порядок денний? || ранок і вечір || тричі на день
        ```setup
        {"role": "Тімлід", "spheres": [{"title": "Робота", "kind": "work", "about": "команда"}, {"title": "Фриланс", "kind": "client"}],
         "focus": "Робота", "sources": ["Jira", "Slack"], "existing": "Obsidian", "times": null}
        ```
        """)
        #expect(r.body == "Зрозумів, виділив 4 сфери. Ще два питання:")
        #expect(r.questions.count == 2 && r.questions[0].options == ["підлаштуйся", "перенеси під формат"])
        #expect(r.setup?.sources == ["Jira", "Slack"] && r.setup?.existing == "Obsidian")
        var d = OnboardingDraft()
        d.path = .chat
        OnboardingChat.apply(r.setup!, to: &d)
        #expect(d.about.role == "Тімлід" && d.spheres.map(\.title) == ["Робота", "Фриланс"] && d.focus == d.spheres[0].code)
        #expect(d.times == ["09:00", "18:00"] && d.existingMode == "adapt")
        #expect(OnboardingChat.parse("просто текст").setup == nil)
    }

    @Test func existingNotes() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ex-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        for d in [".obsidian", "people", "projects/acme", "meetings", "me/med"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
        func put(_ p: String, _ t: String) throws { try t.write(to: root.appendingPathComponent(p), atomically: true, encoding: .utf8) }
        try put("todo.md", "- [ ] раз\n- [x] два\n- [ ] три")
        try put("people/marta.md", "# Марта")
        try put("meetings/2026-11-01-sync.md", "# Sync")
        try put("projects/acme/README.md", "# Acme")
        try put("wifi.md", "мережа дома")
        try put("servers.md", "prod: password: hunter2hunter")
        try put("me/med/password.md", "x")
        try put("index.md", "ключ: ghp_abcdefghijklmnopqrstuvwxyz0123456789")
        let a = ExistingNotes.analyze(root)
        #expect(a.kind == "Obsidian" && a.notes == 8 && a.tasks == 2 && a.people == 1 && a.meetings == 1 && a.projects == 1)
        #expect(Set(a.secrets) == ["wifi.md", "servers.md"])
    }

    @Test func existingNotesCountsOpenTasksApartFromMeetingsAndArchive() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ex-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        for d in ["meetings", "archive/2025", "templates"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
        func put(_ p: String, _ t: String) throws { try t.write(to: root.appendingPathComponent(p), atomically: true, encoding: .utf8) }
        try put("todo.md", "- [ ] раз\n- [ ] два")
        try put("meetings/2026-11-01-sync.md", "- [ ] з міту\n- [ ] ще")
        try put("archive/2025/old.md", "- [ ] старе")
        try put("templates/meeting.md", "- [ ] шаблон")
        try put(".env", "TOKEN=x")
        let a = ExistingNotes.analyze(root)
        #expect(a.kind == "Markdown" && a.tasks == 2 && a.checkboxes == 6)
        #expect(a.summary.hasPrefix("4 нотатки · 2 відкриті задачі (усього 6)"))
        #expect(a.secrets == [".env"], "приховані файли — лише як можливі секрети (21.11)")
    }

    @Test func existingLebaseBase() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ex-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let fm = FileManager.default
        for d in [".lebase/zvodka", "meetings"] { try fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true) }
        func put(_ p: String, _ t: String) throws { try t.write(to: root.appendingPathComponent(p), atomically: true, encoding: .utf8) }
        try put("tasks.md", "## Робота\n- [ ] а (10.11, аппка) — токен ghp_abcdefghijklmnopqrstuvwxyz0123456789\n")
        try put("meetings/m.md", "- [ ] з міту")
        try put("meetings/db.md", "prod: password: hunter2hunter")
        try put(".lebase/zvodka/rules.md", "- правило")
        let cfg = LebaseConfig(spheres: [.init(code: "work", title: "Робота", kind: "work", color: "blue"),
                                         .init(code: "me", title: "Особисте", kind: "personal", color: "green")])
        try JSONEncoder().encode(cfg).write(to: root.appendingPathComponent(".lebase/config.json"))
        let a = ExistingNotes.analyze(root)
        #expect(a.isLebase && a.kindTitle == "база Lebase" && a.tasks == 1 && a.checkboxes == 2)
        #expect(a.settings?.spheres == 2 && a.settings?.rules == true)
        #expect(a.settingsSummary == "2 сфери · 0 джерел · 0 модулів")
        #expect(a.secrets.isEmpty, "готова база Lebase — нічого не переносимо в приватну зону (23.11: tasks.md опинився в me/med)")
        #expect(ExistingNotes.cloud(of: URL(fileURLWithPath: "/Users/x/Library/Mobile Documents/com~apple~CloudDocs/notes")) == "iCloud")
    }

    @Test func existingPathPutsBaseAfterAgent() {
        var d = OnboardingDraft()
        d.path = .existing
        d.step = 1; d.goNext()
        #expect(d.step == 5 && d.position == 2)
        d.goNext(); #expect(d.step == 2)
        d.goBack(); d.goBack(); #expect(d.step == 1)
        d.step = 2
        #expect(d.isDone(5) && !d.isDone(3))
        #expect(d.nextStepsSummary == "сфери, джерела, ритм, план")
        #expect(d.resumeLines(agent: nil).map(\.step) == [1, 5, 2])
        var f = OnboardingDraft(); f.step = 4; f.goNext(); #expect(f.step == 5)
        let home = "/Users/x"
        #expect(OnboardingDraft.folderProblem("/", home: home) != nil && OnboardingDraft.folderProblem(home, home: home) != nil)
        #expect(OnboardingDraft.folderProblem("/System/Library", home: home) != nil)
        #expect(OnboardingDraft.folderProblem(home + "/Library/Caches/x", home: home) != nil)
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("rp-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: repo.appendingPathComponent("notes"), withIntermediateDirectories: true)
        #expect(OnboardingDraft.folderProblem(repo.appendingPathComponent("notes").path, home: home)?.contains("git") == true)
        #expect(OnboardingDraft.folderProblem(repo.path, home: home) == nil)
        #expect(OnboardingDraft.folderHasNotes(repo.path) && !OnboardingDraft.folderHasNotes(repo.path + "/notes"))
        #expect(OnboardingDraft.freeSibling(repo.path + "/notes") == repo.path + "/notes-2")
        try? FileManager.default.removeItem(at: repo)
        #expect(OnboardingDraft.shortPath(OnboardingDraft.icloudBase) == "iCloud Drive/lebase")
        var s = OnboardingDraft(); s.secretDecisions = ["a.md": "keep"]
        #expect(s.secretAction("a.md") == "keep" && s.secretAction("b.md") == "private")
    }
}
