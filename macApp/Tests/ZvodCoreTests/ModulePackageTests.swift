import Foundation
import Testing
@testable import ZvodCore

@Suite struct ModulePackageTests {
    let fm = FileManager.default

    func tmp(_ tag: String) -> URL {
        let u = fm.temporaryDirectory.appendingPathComponent("modpkg-\(tag)-\(UUID().uuidString)")
        try? fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func write(_ text: String, _ rel: String, in dir: URL) throws {
        let u = dir.appendingPathComponent(rel)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
    }

    let manifest = """
    {"id": "sprint", "name": "Спринт", "version": 5, "apiVersion": 1, "author": "Марта", "description": "Спринт команди",
     "placement": {"tab": true, "today": true}, "reads": ["sprint/**"], "writes": ["sprint/**"], "panel": "panel.html",
     "settings": [{"key": "team", "title": "Команда", "type": "text", "default": ""}],
     "sync": {"source": "mcp:jira", "every": "1d"}}
    """
    let panel = "<html><head><meta charset=\"utf-8\"></head><body><div class=\"lb-empty\">Порожньо</div></body></html>"

    /// Папка модуля, як у базі автора: з даними, налаштуваннями і службовим.
    func authorModule() throws -> URL {
        let d = tmp("src").appendingPathComponent("sprint")
        try write(manifest, "manifest.json", in: d)
        try write(panel, "panel.html", in: d)
        try write("{\"team\": \"Марта, Олег\"}", "settings.json", in: d)
        try write("[1,2,3]", "data/cache.json", in: d)
        try write("x", ".DS_Store", in: d)
        try write("let k = 'sk-ant-abcdefghijklmnopqrstuvwxyz0123'", "secret-config.js", in: d)
        try write("x", "jira.token", in: d)
        return d
    }

    @Test func excludedRules() {
        #expect(ModulePackage.excluded("data/x.json") == "дані модуля")
        #expect(ModulePackage.excluded("settings.json") == "налаштування")
        #expect(ModulePackage.excluded("lib/settings.json") == nil)
        #expect(ModulePackage.excluded(".DS_Store") == "службовий файл")
        #expect(ModulePackage.excluded("__MACOSX/a") == "службовий файл")
        #expect(ModulePackage.excluded("keys/server.pem") == "схоже на секрет")
        #expect(ModulePackage.excluded("credentials.json") == "схоже на секрет")
        #expect(ModulePackage.excluded("tokens.css") == nil)
        #expect(ModulePackage.excluded("panel.html") == nil)
    }

    @Test func secretHits() {
        #expect(ModulePackage.secretHits("ghp_abcdefghijklmnopqrstuvwxyz0123456789") == 1)
        #expect(ModulePackage.secretHits("const t = 'xoxb-1234567890-abc'") == 1)
        #expect(ModulePackage.secretHits("var(--lb-accent); token: 12") == 0)
    }

    @Test func exportPlanSkipsDataSettingsSecrets() throws {
        let d = try authorModule()
        defer { try? fm.removeItem(at: d.deletingLastPathComponent()) }
        let plan = try ModulePackage.exportPlan(folder: d)
        #expect(plan.include == ["manifest.json", "panel.html"])
        #expect(Set(plan.skipped.map(\.path)) == ["settings.json", "data/cache.json", ".DS_Store", "secret-config.js", "jira.token"])
        #expect(plan.skipped.first { $0.path == "secret-config.js" }?.reason == "схоже на токен у тексті")
        #expect(plan.needsReadme)
    }

    @Test func readmeFromManifest() throws {
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(manifest.utf8))
        let r = ModulePackage.readme(m)
        #expect(r.hasPrefix("# Спринт\n\nСпринт команди"))
        #expect(r.contains("- Читає: `sprint/**`"))
        #expect(r.contains("- Мережа: ні"))
        #expect(r.contains("- Де: вкладка · блок на «Сьогодні»"))
        #expect(r.contains("- Синк: раз на день · mcp:jira"))
        #expect(r.contains("Команда (типово порожньо)"))
    }

    @Test func exportThenImportRoundTrip() throws {
        let d = try authorModule()
        defer { try? fm.removeItem(at: d.deletingLastPathComponent()) }
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(manifest.utf8))
        let out = tmp("out").appendingPathComponent("спринт.lebasemodule")
        defer { try? fm.removeItem(at: out.deletingLastPathComponent()) }
        try ModulePackage.export(folder: d, manifest: m, to: out)

        let entries = try ModulePackage.zipEntries(Data(contentsOf: out))
        let names = Set(entries.filter { !$0.isDirectory }.map(\.name))
        #expect(names == ["sprint/manifest.json", "sprint/panel.html", "sprint/README.md"])

        let s = try ModulePackage.stage(archive: out)
        defer { ModulePackage.discard(s) }
        #expect(s.manifest.id == "sprint")
        #expect(s.author == "Марта")
        #expect(s.source == "спринт.lebasemodule")
        #expect(s.files == ["README.md", "manifest.json", "panel.html"])

        // Встановлення в базу; заміна зберігає свої налаштування й дані.
        let base = tmp("base")
        defer { try? fm.removeItem(at: base) }
        let rel = try ModulePackage.install(s, lebase: base, sphere: "work")
        #expect(rel == ".lebase/modules/sprint")
        let dest = ModuleAPI.dir(base).appendingPathComponent("sprint")
        let installed = try JSONDecoder().decode(ModuleManifest.self, from: Data(contentsOf: dest.appendingPathComponent("manifest.json")))
        #expect(installed.sphere == "work")
        #expect(installed.origin == "import")
        try write("{\"team\": \"я\"}", "settings.json", in: dest)
        try write("мої", "data/mine.md", in: dest)
        try ModulePackage.install(s, lebase: base, sphere: nil)
        #expect(fm.fileExists(atPath: dest.appendingPathComponent("settings.json").path))
        #expect(fm.fileExists(atPath: dest.appendingPathComponent("data/mine.md").path))
        #expect(ModuleAPI.list(lebase: base).map(\.folder) == ["sprint"])   // тимчасова .sprint.import-* прибрана
    }

    @Test func zipSlipAndSymlinksRejected() throws {
        #expect(ModulePackage.safePath("sprint/panel.html"))
        #expect(ModulePackage.safePath("sprint/"))
        #expect(!ModulePackage.safePath("../evil"))
        #expect(!ModulePackage.safePath("sprint/../../evil"))
        #expect(!ModulePackage.safePath("/etc/passwd"))
        #expect(!ModulePackage.safePath("a\\..\\b"))
        #expect(!ModulePackage.safePath("a//b"))
        #expect(throws: ModulePackage.PackError.unsafePath("../x")) {
            try ModulePackage.validate([.init(name: "../x", size: 1, isDirectory: false, isSymlink: false)])
        }
        #expect(throws: ModulePackage.PackError.symlink("m/l")) {
            try ModulePackage.validate([.init(name: "m/l", size: 1, isDirectory: false, isSymlink: true)])
        }
        #expect(throws: ModulePackage.PackError.tooBig) {
            try ModulePackage.validate([.init(name: "m/a", size: UInt64(ModulePackage.maxBytes) + 1, isDirectory: false, isSymlink: false)])
        }

        // Справжній zip з посиланням (zip -y зберігає symlink) — відмова до розпакування.
        let d = tmp("ln")
        defer { try? fm.removeItem(at: d) }
        try write(manifest, "m/manifest.json", in: d)
        try fm.createSymbolicLink(atPath: d.appendingPathComponent("m/link").path, withDestinationPath: "/etc/passwd")
        let r = try Shell.run(["zip", "-q", "-r", "-y", "pkg.zip", "m"], cwd: d)
        #expect(r.ok)
        let entries = try ModulePackage.zipEntries(Data(contentsOf: d.appendingPathComponent("pkg.zip")))
        #expect(entries.first { $0.name == "m/link" }?.isSymlink == true)
        #expect(throws: ModulePackage.PackError.symlink("m/link")) { try ModulePackage.stage(archive: d.appendingPathComponent("pkg.zip")) }
        // Папка з посиланням — теж.
        #expect(throws: ModulePackage.PackError.symlink("link")) { try ModulePackage.stage(folder: d.appendingPathComponent("m")) }
        #expect(throws: ModulePackage.PackError.notZip) { try ModulePackage.zipEntries(Data("not a zip at all, definitely".utf8)) }
    }

    @Test func stageFolderFindsManifestAndBadId() throws {
        let d = tmp("f")
        defer { try? fm.removeItem(at: d) }
        try write(manifest, "repo/sprint/manifest.json", in: d)
        try write(panel, "repo/sprint/panel.html", in: d)
        let s = try ModulePackage.stage(folder: d.appendingPathComponent("repo"))
        defer { ModulePackage.discard(s) }
        #expect(s.root.lastPathComponent == "sprint")
        #expect(s.files == ["manifest.json", "panel.html"])

        try write(manifest.replacingOccurrences(of: "\"sprint\"", with: "\"../x\""), "bad/manifest.json", in: d)
        #expect(throws: ModulePackage.PackError.badId("../x")) { try ModulePackage.stage(folder: d.appendingPathComponent("bad")) }
        try fm.createDirectory(at: d.appendingPathComponent("empty"), withIntermediateDirectories: true)
        #expect(throws: ModulePackage.PackError.noManifest) { try ModulePackage.stage(folder: d.appendingPathComponent("empty")) }
    }

    @Test func gitURLs() {
        #expect(ModulePackage.gitURLAllowed("https://github.com/marta/sprint.git"))
        #expect(ModulePackage.gitURLAllowed("git@github.com:marta/sprint.git"))
        #expect(!ModulePackage.gitURLAllowed("--upload-pack=touch /tmp/x"))
        #expect(!ModulePackage.gitURLAllowed("ext::sh -c touch% /tmp/x"))
        #expect(!ModulePackage.gitURLAllowed("file:///etc"))
        #expect(!ModulePackage.gitURLAllowed("https://x.com/a b"))
    }

    @Test func review() throws {
        let d = try authorModule()
        defer { try? fm.removeItem(at: d.deletingLastPathComponent()) }
        let base = tmp("rbase")
        defer { try? fm.removeItem(at: base) }
        var m = try JSONDecoder().decode(ModuleManifest.self, from: Data(manifest.utf8))
        let files = try ModulePackage.files(in: d)
        let r = ModuleImportReview.make(manifest: m, folder: d, files: files, lebase: base, existing: nil)
        #expect(r.canInstall)
        #expect(r.replaces == nil)
        #expect(r.asks.map(\.kind) == ["reads", "writes", "network", "sync", "places"])
        #expect(r.asks[0].note == "такої папки в базі ще немає")
        #expect(r.asks[3].value == "раз на день · агент")
        #expect(r.asks[3].note == "mcp:jira")
        #expect(r.asks[3].task == "Спринт команди")   // без sync.prompt агент бере опис модуля
        #expect(r.secretsReset == nil)
        #expect(r.checks.contains(.init(.ok, "мережі не просить, адрес у коді немає")))
        #expect(r.checks.contains(.init(.warn, "є дані чи налаштування автора — не встановлю їх")))
        #expect(r.checks.contains { $0.level == .warn && $0.text.hasPrefix("схоже на чужий токен") })

        // Заміна з ширшими правами: нові права окремо; мережа й адреси — жовтим; запис у приватне — блок.
        var wider = m
        wider.network = .domains(["api.dictionaryapi.dev"])
        wider.writes = ["sprint/**", "tasks.md"]
        try write("<meta charset=\"utf-8\"><script>fetch('https://acme.atlassian.net/rest')</script>", "panel.html", in: d)
        let r2 = ModuleImportReview.make(manifest: wider, folder: d, files: files, lebase: base, existing: m)
        #expect(r2.replaces == 5)
        #expect(r2.newRights == ["писатиме ще: tasks.md", "мережа: api.dictionaryapi.dev"])
        #expect(r2.asks[2].value == "api.dictionaryapi.dev")
        #expect(r2.checks.contains(.init(.ok, "мережа лише до: api.dictionaryapi.dev")))
        #expect(r2.checks.contains { $0.level == .warn && $0.text.contains("acme.atlassian.net") })
        #expect(r2.checks.contains(.init(.warn, "пише ширше за свою папку: tasks.md")))
        m.writes = ["me/med/x.md"]
        #expect(!ModuleImportReview.make(manifest: m, folder: d, files: files, lebase: base, existing: nil).canInstall)
    }
}
