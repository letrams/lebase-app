import Foundation
import Testing
@testable import ZvodCore

// MAIN-41a
@Suite struct AttachmentsTests {
    let day = DateFormats.isoDay.date(from: "2026-11-09")!

    @Test func failureTexts() {
        #expect(Attachments.sourceFailure(exists: false, isDirectory: false)?.text == "Файл уже зник — встав ще раз")
        #expect(Attachments.sourceFailure(exists: true, isDirectory: true)?.text == "Папку не прикріпити")
        #expect(Attachments.sourceFailure(exists: true, isDirectory: false) == nil)
        #expect(Attachments.Failure.compress.text == "Не вдалося стиснути до 10 МБ")
        #expect(Attachments.failure(copyError: NSError(domain: NSCocoaErrorDomain, code: NSFileReadNoSuchFileError)) == .vanished)
        #expect(Attachments.failure(copyError: NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))) == .vanished)
        if case .other = Attachments.failure(copyError: NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)) {} else { Issue.record("очікував .other") }
    }

    @Test func checkImageAndSize() {
        #expect(Attachments.check(name: "a.png", bytes: 1_000) == .ok)
        #expect(Attachments.check(name: "a.PNG", bytes: Attachments.maxBytes) == .ok)
        #expect(Attachments.check(name: "a.jpg", bytes: 38 * 1_048_576) == .tooBig(bytes: 38 * 1_048_576))
        #expect(Attachments.check(name: "звіт.pdf", bytes: 1_000) == .notImage)
        #expect(Attachments.check(name: "звіт.pdf", bytes: 1_000, asFile: true) == .ok)
        #expect(Attachments.check(name: "звіт.pdf", bytes: 11 * 1_048_576, asFile: true) == .tooBig(bytes: 11 * 1_048_576))
        #expect(Attachments.sizeLabel(38 * 1_048_576) == "38 МБ")
        #expect(Attachments.sizeLabel(2_516_582) == "2,4 МБ")
        #expect(Attachments.sizeLabel(655_360) == "640 КБ")
    }

    @Test func folderPublicPrivateAndSymlinkedZone() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("att-\(UUID().uuidString)")
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent("arch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(at: archive) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("me"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: archive, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("me/med"), withDestinationURL: archive)

        // Скріншот з мініатюри, Finder, буфер — у публічну attachments/.
        let shot = URL(fileURLWithPath: "/var/folders/xy/T/NSIRD_screencaptureui_abc/Screenshot 2026-11-09 at 10.31.22.png")
        #expect(Attachments.folder(forSource: shot, root: root, privatePaths: ["me/med"]) == "attachments")
        #expect(Attachments.folder(forSource: nil, root: root, privatePaths: ["me/med"]) == "attachments")
        #expect(Attachments.isEphemeral(shot))
        #expect(!Attachments.isEphemeral(URL(fileURLWithPath: "/Users/x/Desktop/a.png")))
        // З приватної зони — за шляхом у базі і за справжнім шляхом симлінка.
        #expect(Attachments.folder(forSource: root.appendingPathComponent("me/med/scan.png"), root: root, privatePaths: ["me/med"]) == "me/med/attachments")
        #expect(Attachments.folder(forSource: archive.appendingPathComponent("2026/scan.png"), root: root, privatePaths: ["me/med"]) == "me/med/attachments")
        // Інший шлях у me/ — не приватний; порожній список — типовий me/med.
        #expect(Attachments.folder(forSource: root.appendingPathComponent("me/notes/a.png"), root: root, privatePaths: []) == "attachments")
        #expect(Attachments.folder(forSource: root.appendingPathComponent("me/a.png"), root: root, privatePaths: ["me"]) == "me/attachments")
        #expect(Attachments.isPrivate("me/med/attachments/x.png", privatePaths: ["me/med"]))
        #expect(!Attachments.isPrivate("attachments/x.png", privatePaths: ["me/med"]))
    }

    @Test func naming() {
        #expect(Attachments.hint(sourceName: "Screenshot 2026-11-09 at 10.31.22.png", text: "Баг: кнопка «Зберегти» зʼїжджає на iPad") == "bah-knopka-zberehty")
        #expect(Attachments.hint(sourceName: "Знімок екрана 2026-11-09 о 10.31.22.png", text: "") == "znimok")
        #expect(Attachments.hint(sourceName: "Макет лендингу.png", text: "щось") == "maket-lendynhu")
        #expect(Attachments.hint(sourceName: nil, text: "#робота логотип Acme") == "lohotyp-acme")
        var taken: Set<String> = ["2026-11-09-ipad-1.png"]
        let n = Attachments.fileName(hint: "ipad", ext: "PNG", date: day) { taken.contains($0) }
        #expect(n == "2026-11-09-ipad-2.png")
        taken.insert(n)
        #expect(Attachments.fileName(hint: "ipad", ext: "", date: day) { _ in false } == "2026-11-09-ipad-1.png")
    }

    @Test func linksAndRelativePaths() {
        #expect(Attachments.link("attachments/2026-11-09-ipad-1.png") == "![](attachments/2026-11-09-ipad-1.png)")
        #expect(Attachments.link("attachments/2026-11-09-ipad-1.png", from: "inbox") == "![](../attachments/2026-11-09-ipad-1.png)")
        #expect(Attachments.link("attachments/2026-11-09-zvit-1.pdf", from: "projects/acme") == "[2026-11-09-zvit-1.pdf](../../attachments/2026-11-09-zvit-1.pdf)")
        #expect(Attachments.link("me/med/attachments/x.png", from: "me/med") == "![](attachments/x.png)")
        #expect(Attachments.appending(["attachments/a.png", "attachments/b.png"], to: "Баг на iPad ")
                == "Баг на iPad ![](attachments/a.png) ![](attachments/b.png)")
        #expect(Attachments.appending(["attachments/a.png"], to: "") == "![](attachments/a.png)")
    }

    @Test func refsStripAndRebase() {
        let t = "Баг ![](../attachments/a.png) і [звіт](../attachments/z.pdf), [сайт](https://x.ua), ![](https://x.ua/p.png) [міт](../meetings/m.md)"
        let refs = Attachments.refs(in: t, from: "inbox")
        #expect(refs.map(\.path) == ["attachments/a.png", "attachments/z.pdf"])
        #expect(refs.map(\.isImage) == [true, false])
        #expect(Attachments.stripping(t, from: "inbox") == "Баг і , [сайт](https://x.ua), ![](https://x.ua/p.png) [міт](../meetings/m.md)")
        let moved = Attachments.rebase(t, from: "inbox", to: "")
        #expect(moved.contains("![](attachments/a.png)") && moved.contains("[звіт](attachments/z.pdf)") && moved.contains("[міт](../meetings/m.md)"))
        #expect(Attachments.rebase(moved, from: "", to: "projects/acme").contains("![](../../attachments/a.png)"))
    }

    /// Рядок tasks.md лишається одним рядком: лінки — перед джерелом; текст і коментарі — без них, вкладення — окремо.
    @Test func taskLineWithImages() throws {
        let doc = TasksDocument(text: "## Work\n\n- [ ] Цей рядок\n")
        let text = Attachments.appending(["attachments/2026-11-09-ipad-1.png", "attachments/2026-11-09-ipad-2.png"],
                                         to: "Баг: кнопка «Зберегти» зʼїжджає на iPad")
        let lines = TasksEditor.add(text, to: .project(.work, notMine: false), source: "аппка", in: doc, at: day)
        let line = try #require(lines.first { $0.contains("iPad") })
        #expect(line == "- [ ] Баг: кнопка «Зберегти» зʼїжджає на iPad ![](attachments/2026-11-09-ipad-1.png) ![](attachments/2026-11-09-ipad-2.png) (09.11, аппка)")
        var parsed = TasksDocument(text: lines.joined(separator: "\n"))
        var item = try #require(parsed.items.first { $0.text.hasPrefix("Баг") })
        #expect(item.text == "Баг: кнопка «Зберегти» зʼїжджає на iPad")
        #expect(item.parts.source == "09.11, аппка")
        #expect(item.attachments.map(\.path) == ["attachments/2026-11-09-ipad-1.png", "attachments/2026-11-09-ipad-2.png"])

        // Коментар з зображенням: текст коментаря без лінка, зображення — у вкладеннях рядка.
        let commented = try TasksEditor.comment(Attachments.appending(["attachments/2026-11-09-ipad-3.png"], to: "ось як зараз"), on: item, in: parsed, at: day)
        parsed = TasksDocument(text: commented.joined(separator: "\n"))
        item = try #require(parsed.items.first { $0.text.hasPrefix("Баг") })
        #expect(item.parts.comments == ["09.11: ось як зараз"])
        #expect(item.attachments.count == 3)
        // Галочка переносить рядок як є — разом з лінками.
        let closed = try TasksEditor.complete(item, in: parsed, at: day)
        #expect(closed.contains { $0.hasPrefix("- [x] 2026-11-09 — Баг") && $0.contains("![](attachments/2026-11-09-ipad-3.png)") })
    }

    /// Нотатка Inbox: лінки від inbox/; розбір у хвіст — від кореня, у README проєкту — від його папки.
    @Test func inboxNoteWithImages() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("att-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try Inbox.write(note: "Логотип для Acme", project: ProjectCode("freelance"), lebase: root, now: day,
                                  attachments: ["attachments/2026-11-09-lohotyp-1.png"])
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("Логотип для Acme\n\n![](../attachments/2026-11-09-lohotyp-1.png)\n"))
        let body = Attachments.rebase(Inbox.body(text), from: "inbox", to: "")
        #expect(Attachments.refs(in: body).map(\.path) == ["attachments/2026-11-09-lohotyp-1.png"])
        // T — у tasks.md одним рядком: «Логотип для Acme; ![](…)», показ — без «;» і лінка.
        let lines = TasksEditor.add(body, to: .project(ProjectCode("freelance"), notMine: false), source: "inbox", in: TasksDocument(text: ""), at: day)
        let item = try #require(TasksDocument(text: lines.joined(separator: "\n")).items.first)
        #expect(item.text == "Логотип для Acme")
        #expect(item.attachments.map(\.path) == ["attachments/2026-11-09-lohotyp-1.png"])
        // N — у projects/freelance/README.md: лінк від папки проєкту.
        let readme = Inbox.appendNote(Attachments.rebase(body, from: "", to: "projects/freelance"), project: ProjectCode("freelance"), readme: nil, now: day)
        #expect(readme.contains("![](../../attachments/2026-11-09-lohotyp-1.png)"))
        // Лише зображення — перший рядок «Зображення».
        let only = try Inbox.write(note: "", project: .work, lebase: root, now: day, attachments: ["attachments/a.png", "attachments/b.png"])
        #expect(try String(contentsOf: only, encoding: .utf8).hasPrefix("Зображення (2)\n\n![](../attachments/a.png) ![](../attachments/b.png)"))
    }

    /// Зразок tasks.md у реальному форматі (Fixtures): рядок із зображенням у тексті й коментарі.
    @Test func fixtureLine() throws {
        let doc = TasksDocument(text: Fixtures.tasksWithImages, now: Fixtures.now)
        let item = try #require(doc.items.first { $0.text.hasPrefix("Банер") })
        #expect(item.text == "Банер зʼїжджає на iPad")
        #expect(item.parts.source == "01.11, аппка")
        #expect(item.parts.comments == ["01.11: ось ще"])
        #expect(item.attachments.map(\.name) == ["2026-11-01-ipad-1.png", "2026-11-01-ipad-2.png"])
    }

    /// Папка лише з картинками не з'являється в дереві «Бази» (там лише md).
    @Test func baseIndexIgnoresAttachmentsFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("att-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("attachments"), withIntermediateDirectories: true)
        try Data([0x89, 0x50]).write(to: root.appendingPathComponent("attachments/2026-11-09-a-1.png"))
        try "# t".write(to: root.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        let idx = BaseIndex.scan(root: root, privatePaths: ["me/med"])
        #expect(idx.files.map(\.path) == ["tasks.md"])
        #expect(!idx.nodes.contains { $0.path == "attachments" })
    }

    /// Вкладення комітяться разом з правкою; ігноровані (*.pdf, приватна зона) — пропускаються, а не валять коміт.
    @Test func commitSkipsIgnoredAttachments() throws {
        let repo = FileManager.default.temporaryDirectory.appendingPathComponent("git-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: repo) }
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("attachments"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: repo.appendingPathComponent("me/med/attachments"), withIntermediateDirectories: true)
        for a in [["init", "-q"], ["config", "user.email", "t@t"], ["config", "user.name", "t"]] { _ = try Shell.run(["git"] + a, cwd: repo) }
        try "*.pdf\nme/med\n".write(to: repo.appendingPathComponent(".gitignore"), atomically: true, encoding: .utf8)
        try "- [ ] a ![](attachments/a.png)".write(to: repo.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        try Data([1]).write(to: repo.appendingPathComponent("attachments/a.png"))
        try Data([1]).write(to: repo.appendingPathComponent("attachments/z.pdf"))
        try Data([1]).write(to: repo.appendingPathComponent("me/med/attachments/m.png"))
        try Git.commit(paths: ["tasks.md", "attachments/a.png", "attachments/z.pdf", "me/med/attachments/m.png"], message: "хвости: +1", repo: repo)
        let files = try Shell.run(["git", "ls-files"], cwd: repo).stdout.split(separator: "\n").map(String.init)
        #expect(files.sorted() == ["attachments/a.png", "tasks.md"])
    }
}
