import Foundation
import Testing
@testable import ZvodCore

/// ONB-06f / ONB-06g (23.11): що радимо в синхронізації, підрахунок експорту, нагадування першого тижня.
@Suite struct ImportSourceTests {
    @Test func recommendedBySituation() {
        #expect(BaseSync.recommended(own: false, iCloudOn: true, remote: nil) == .icloud)
        #expect(BaseSync.recommended(own: false, iCloudOn: false, remote: nil) == nil)
        #expect(BaseSync.recommended(own: true, iCloudOn: true, remote: nil) == nil, "своя папка — перенос не радимо")
        #expect(BaseSync.recommended(own: true, iCloudOn: true, remote: "git@github.com:olena/notes.git") == .github)
        #expect(BaseSync.recommended(own: true, iCloudOn: true, remote: "ssh://git@my.server/notes.git") == nil, "чужий remote — без мітки")
    }

    @Test func countsInsideExport() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString)")
        let keep = root.appendingPathComponent("Takeout/Keep"), tasks = root.appendingPathComponent("Takeout/Tasks")
        try fm.createDirectory(at: keep, withIntermediateDirectories: true)
        try fm.createDirectory(at: tasks, withIntermediateDirectories: true)
        for i in 0..<3 {
            try "{}".write(to: keep.appendingPathComponent("n\(i).json"), atomically: true, encoding: .utf8)
            try "<p/>".write(to: keep.appendingPathComponent("n\(i).html"), atomically: true, encoding: .utf8)
        }
        try #"{"items":[{"kind":"tasks#taskList","items":[{"kind": "tasks#task"},{"kind":"tasks#task"}]}]}"#
            .replacingOccurrences(of: "\"kind\": \"tasks#task\"", with: "\"kind\":\"tasks#task\"")
            .write(to: tasks.appendingPathComponent("Tasks.json"), atomically: true, encoding: .utf8)
        #expect(ImportCount.count(at: keep.path, kind: .keep) == 3)
        #expect(ImportCount.count(at: root.path, kind: .googleTasks) == 2)
        #expect(ImportCount.count(at: root.appendingPathComponent("немає").path, kind: .keep) == nil)

        // zip читається без розпакування
        let zip = root.appendingPathComponent("takeout.zip")
        _ = try Shell.run(["/usr/bin/zip", "-qr", zip.path, "Takeout"], cwd: root)
        #expect(ImportCount.count(at: zip.path, kind: .keep) == 3)
        #expect(ImportCount.count(at: zip.path, kind: .googleTasks) == 2)
    }

    @Test func labels() {
        #expect(ImportKind.keep.countLabel(214) == "214 нотаток")
        #expect(ImportKind.folder.countLabel(38) == "38 файлів")
        #expect(ImportKind.folder.chipTitle(path: "/Users/x/F") == "Папка F")
        #expect(ImportKind.keep.chipTitle(path: "/x/takeout.zip") == "Google Keep")
        #expect(!ImportKind.folder.needsExport && ImportKind.notion.needsExport)
    }

    @Test func weekRemindersKeepChecklist() throws {
        var s = FirstRun.initial(hasHistory: false)
        s.week.done = FirstRun.Step.allCases.map(\.rawValue)
        #expect(!FirstRun.weekVisible(s))
        s.week.importReminders = ["keep"]
        #expect(FirstRun.weekVisible(s), "нагадування про імпорт тримає чекліст")
        // старий файл без ключа читається
        let old = try JSONDecoder().decode(FirstRunState.Week.self, from: Data(#"{"dismissed":false,"done":["zbir"]}"#.utf8))
        #expect(old.importReminders.isEmpty && old.done == ["zbir"])
    }
}
