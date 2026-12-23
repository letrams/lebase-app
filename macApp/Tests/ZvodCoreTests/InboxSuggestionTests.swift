import Foundation
import Testing
@testable import ZvodCore

@Suite struct InboxSuggestionTests {
    @Test func loadAndLabel() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("inb-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".lebase"), withIntermediateDirectories: true)
        try #"{"generated_at": "2026-11-08T09:00", "items": [{"file": "a.md", "action": "task", "project": "work", "why": "схожої задачі немає"}]}"#
            .write(to: InboxSuggestion.url(root), atomically: true, encoding: .utf8)
        let s = InboxSuggestion.load(lebase: root)
        #expect(s["a.md"]?.label { $0 == "work" ? "Робота" : $0 } == "хвіст у «Робота»")
        #expect(s["a.md"]?.shortLabel == "задача")
        #expect(InboxSuggestion(file: "b.md", action: "note", why: "").shortLabel == "нотатка")
        #expect(InboxSuggestion.load(lebase: root.appendingPathComponent("nope")).isEmpty)
        #expect(InboxSuggestion.prompt(files: ["a.md"], spheres: [("me", "Особисте")]).hasPrefix(InboxSuggestion.marker))
    }
}
