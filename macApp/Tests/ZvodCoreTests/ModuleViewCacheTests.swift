import Foundation
import Testing
@testable import ZvodCore

@Suite struct ModuleViewCacheTests {
    func tmp() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("mvc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    func write(_ root: URL, _ path: String, _ text: String) throws {
        let u = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
    }

    func bump(_ root: URL, _ path: String) throws {
        // Той самий розмір, інший час зміни.
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(120)], ofItemAtPath: root.appendingPathComponent(path).path)
    }

    @Test func lruEvictsOldestNotBusy() {
        var o = LRUOrder<String>()
        for k in ["a", "b", "c", "d"] { o.touch(k) }
        o.touch("a")
        #expect(o.keys == ["b", "c", "d", "a"])
        #expect(o.evict(capacity: 2, busy: ["b"]) == ["c", "d"])
        #expect(o.keys == ["b", "a"])
        #expect(o.evict(capacity: 2).isEmpty)
        o.remove("b")
        #expect(o.keys == ["a"])
        // Усе зайняте — нічого не викидаємо, навіть понад місткість.
        o.touch("x"); o.touch("y")
        #expect(o.evict(capacity: 1, busy: ["a", "x", "y"]).isEmpty)
    }

    @Test func keyPerZone() {
        let p = ModuleViewKey(id: "english", zone: .tab), w = ModuleViewKey(id: "english", zone: .today)
        #expect(p != w)
        #expect(Set([p, w, ModuleViewKey(id: "english", zone: .tab)]).count == 2)
        #expect(p.description == "english/tab")
    }

    @Test func signatureChangesWithFiles() throws {
        let root = try tmp(), folder = root.appendingPathComponent(".lebase/modules/english")
        try write(folder, "panel.html", "<p>1</p>")
        try write(folder, "manifest.json", "{}")
        let a = ModuleViewSignature.make(root: root, folder: folder, file: "panel.html", version: 1, css: "x", network: "off")
        #expect(a == ModuleViewSignature.make(root: root, folder: folder, file: "panel.html", version: 1, css: "x", network: "off"))
        #expect(a != ModuleViewSignature.make(root: root, folder: folder, file: "panel.html", version: 2, css: "x", network: "off"))
        #expect(a != ModuleViewSignature.make(root: root, folder: folder, file: "panel.html", version: 1, css: "y", network: "off"))
        #expect(a != ModuleViewSignature.make(root: root, folder: root.appendingPathComponent("wt"), file: "panel.html", version: 1, css: "x", network: "off"))
        #expect(a != ModuleViewSignature.make(root: root.appendingPathComponent("other"), folder: folder, file: "panel.html", version: 1, css: "x", network: "off"))
        try bump(folder, "panel.html")
        #expect(a != ModuleViewSignature.make(root: root, folder: folder, file: "panel.html", version: 1, css: "x", network: "off"))
        let b = ModuleViewSignature.make(root: root, folder: folder, file: "panel.html", version: 1, css: "x", network: "off")
        try write(folder, "manifest.json", "{\"v\":2}")
        #expect(b != ModuleViewSignature.make(root: root, folder: folder, file: "panel.html", version: 1, css: "x", network: "off"))
        #expect(ModuleViewSignature.hash("abc") == ModuleViewSignature.hash("abc"))
    }

    @Test func scanRoot() {
        #expect(ModuleDataStamp.scanRoot("english/**") == ("english", false))
        #expect(ModuleDataStamp.scanRoot("data/english/*.json") == ("data/english", false))
        #expect(ModuleDataStamp.scanRoot("**/*.md") == ("", false))
        #expect(ModuleDataStamp.scanRoot("tasks.md") == ("tasks.md", true))
        #expect(ModuleDataStamp.scanRoot("./a/b.md") == ("a/b.md", true))
    }

    @Test func stampSeesChangesOnlyInReads() throws {
        let root = try tmp()
        try write(root, "english/words.json", "[]")
        try write(root, "english/deep/log.md", "x")
        try write(root, "tasks.md", "# t")
        try write(root, "other/x.md", "x")
        try write(root, ".git/HEAD", "ref")
        let patterns = ["english/**", "tasks.md"]
        let s0 = ModuleDataStamp.scan(lebase: root, patterns: patterns)
        #expect(Set(s0.files.keys) == ["english/words.json", "english/deep/log.md", "tasks.md"])
        #expect(!s0.truncated)
        #expect(ModuleDataStamp.scan(lebase: root, patterns: patterns).changed(since: s0).isEmpty)

        // Чужі файли — не зміна для модуля.
        try write(root, "other/x.md", "changed")
        #expect(ModuleDataStamp.scan(lebase: root, patterns: patterns).changed(since: s0).isEmpty)

        try write(root, "english/words.json", "[1]")
        try write(root, "english/new.json", "{}")
        try FileManager.default.removeItem(at: root.appendingPathComponent("english/deep/log.md"))
        try bump(root, "tasks.md")
        let s1 = ModuleDataStamp.scan(lebase: root, patterns: patterns)
        #expect(s1.changed(since: s0) == ["english/deep/log.md", "english/new.json", "english/words.json", "tasks.md"])
    }

    @Test func ownWriteIsNotAChange() throws {
        let root = try tmp()
        try write(root, "english/words.json", "[]")
        var s = ModuleDataStamp.scan(lebase: root, patterns: ["english/*.json"])
        try write(root, "english/words.json", "[1, 2]")
        s.note("english/words.json", stamp: FileStamp.of(root.appendingPathComponent("english/words.json")))
        #expect(ModuleDataStamp.scan(lebase: root, patterns: ["english/*.json"]).changed(since: s).isEmpty)
    }

    @Test func nestedPatternsScanOnce() throws {
        let root = try tmp()
        try write(root, "data/a/x.json", "1")
        let s = ModuleDataStamp.scan(lebase: root, patterns: ["data/**", "data/a/*.json", "data/a"])
        #expect(Set(s.files.keys) == ["data/a/x.json"])
    }

    @Test func truncatesHugeTrees() throws {
        let root = try tmp()
        for i in 0..<6 { try write(root, "notes/\(i).md", "x") }
        let s = ModuleDataStamp.scan(lebase: root, patterns: ["**"], limit: 3)
        #expect(s.truncated)
        #expect(s.files.count <= 3)
    }

    @Test func refreshDecision() {
        #expect(ModuleViewRefresh.decide(changed: [], followsChanges: true, onScreen: true) == .none)
        #expect(ModuleViewRefresh.decide(changed: ["a"], followsChanges: true, onScreen: false) == .notify(["a"]))
        #expect(ModuleViewRefresh.decide(changed: ["a"], followsChanges: false, onScreen: false) == .reloadOnShow)
        #expect(ModuleViewRefresh.decide(changed: ["a"], followsChanges: false, onScreen: true) == .staleOnScreen)
    }
}
