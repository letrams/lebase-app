import Foundation
import Testing
@testable import ZvodCore

@Suite struct FileCacheTests {
    @Test func reparsesOnlyChangedFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-fcache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let u = dir.appendingPathComponent("a.md")
        let cache = FileCache<String>()
        var parsed = 0
        let parse: (String) -> String? = { parsed += 1; return $0.uppercased() }

        #expect(cache.value(u, parse: parse) == nil)   // файлу немає
        try "один".write(to: u, atomically: true, encoding: .utf8)
        #expect(cache.value(u, parse: parse) == "ОДИН")
        #expect(cache.value(u, parse: parse) == "ОДИН")
        #expect(parsed == 1)

        // Той самий розмір, інший час — перечитується.
        try "два!".write(to: u, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: u.path)
        #expect(cache.value(u, parse: parse) == "ДВА!")
        #expect(parsed == 2)

        try FileManager.default.removeItem(at: u)
        #expect(cache.value(u, parse: parse) == nil)
    }

    @Test func threadsAllSeesSavedChanges() throws {
        let lebase = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-fcache-th-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: lebase) }
        var t = TaskThread(id: "2026-11-09-x", task: "задача", project: "me")
        try Threads.save(t, lebase: lebase)
        #expect(Threads.all(lebase: lebase)["2026-11-09-x"]?.project == "me")
        t.project = "zvod-long-name"
        try Threads.save(t, lebase: lebase)
        #expect(Threads.all(lebase: lebase)["2026-11-09-x"]?.project == "zvod-long-name")
        try FileManager.default.removeItem(at: Threads.url(id: t.id, lebase: lebase))
        #expect(Threads.all(lebase: lebase).isEmpty)
    }

    @Test func meetingsAllSeesEdits() throws {
        let lebase = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-fcache-m-\(UUID().uuidString)")
        let dir = lebase.appendingPathComponent("meetings")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: lebase) }
        let u = dir.appendingPathComponent("2026-11-09-me-x.md")
        try "---\ndate: 2026-11-09\nproject: me\n---\n# Перший\n".write(to: u, atomically: true, encoding: .utf8)
        #expect(Meetings.all(lebase: lebase).first?.project == "me")
        try "---\ndate: 2026-11-09\nproject: zvod\n---\n# Перший\n".write(to: u, atomically: true, encoding: .utf8)
        #expect(Meetings.all(lebase: lebase).first?.project == "zvod")
    }
}
