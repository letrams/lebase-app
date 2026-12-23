import Foundation
import Testing
@testable import ZvodCore

private func tempBase() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-cal-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

private func put(_ text: String, at url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try text.write(to: url, atomically: true, encoding: .utf8)
}

/// Формат `.lebase/calendar.json`.
@Suite struct CalendarFileTests {
    static let sample = """
    {"generated_at": "2026-11-01T13:30:00+02:00",
     "days": [{"date": "2026-11-01", "note": "вихідний", "events": []},
              {"date": "2026-11-02", "events": [{"time": "10:30", "title": "Shop day meeting", "project": "work"},
                                                {"title": "Весь день: реліз"}]}]}
    """

    @Test func loadsContractSample() throws {
        let base = try tempBase()
        try put(Self.sample, at: Lebase(root: base).calendarFile)
        let cal = try #require(CalendarFile.load(lebase: base))
        #expect(cal.days.map(\.date) == ["2026-11-01", "2026-11-02"])
        #expect(cal.days[0].note == "вихідний" && cal.days[0].events.isEmpty)
        #expect(cal.days[1].events[0] == .init(time: "10:30", title: "Shop day meeting", project: "work"))
        // подія без часу і сфери — валідна (весь день)
        #expect(cal.days[1].events[1].time == nil && cal.days[1].events[1].project == nil)
        // 13:30 за Києвом (+02:00) = 11:30 UTC
        #expect(cal.generatedAt == Date(timeIntervalSinceReferenceDate: 815_225_400))
    }

    @Test func missingOrBrokenFileIsNil() throws {
        let base = try tempBase()
        #expect(CalendarFile.load(lebase: base) == nil)
        try put("{\"days\": [", at: Lebase(root: base).calendarFile)
        #expect(CalendarFile.load(lebase: base) == nil)
        // days обовʼязкове
        try put("{\"generated_at\": \"2026-11-01T13:30:00+02:00\"}", at: Lebase(root: base).calendarFile)
        #expect(CalendarFile.load(lebase: base) == nil)
    }

    @Test func badGeneratedAtDoesNotBreakDays() throws {
        let base = try tempBase()
        try put("{\"generated_at\": \"вчора\", \"days\": [{\"date\": \"2026-11-02\", \"events\": []}]}",
                at: Lebase(root: base).calendarFile)
        let cal = try #require(CalendarFile.load(lebase: base))
        #expect(cal.generatedAt == nil)
        #expect(cal.days.count == 1)
    }
}

@Suite struct ZvodkaStateTests {
    @Test func loadsSkillState() throws {
        let base = try tempBase()
        try put("{\"since\": \"2026-11-07T18:00:00+02:00\", \"ran_at\": \"2026-11-08T09:00:00+02:00\", \"telegram_max_id\": 42}",
                at: Lebase(root: base).zvodkaState)
        let s = try #require(ZvodkaState.load(lebase: base))
        #expect(s.since == "2026-11-07T18:00:00+02:00")
        #expect(s.ranAt == Date(timeIntervalSinceReferenceDate: 815_814_000))   // 07:00 UTC
    }

    @Test func missingOrBrokenIsNil() throws {
        let base = try tempBase()
        #expect(ZvodkaState.load(lebase: base) == nil)
        try put("not json", at: Lebase(root: base).zvodkaState)
        #expect(ZvodkaState.load(lebase: base) == nil)
    }
}

@Suite struct SafeFileEdgeTests {
    @Test func writesWhenUnchanged() throws {
        let url = try tempBase().appendingPathComponent("tasks.md")
        try put("## Робота\n- [ ] а\n", at: url)
        let snap = try SafeFile.read(url)
        #expect(snap.text == "## Робота\n- [ ] а\n" && snap.url == url)
        try SafeFile.write("## Робота\n", replacing: snap)
        #expect(try String(contentsOf: url, encoding: .utf8) == "## Робота\n")
    }

    @Test func refusesAfterAnyChangeEvenWhitespace() throws {
        let url = try tempBase().appendingPathComponent("tasks.md")
        try put("a\n", at: url)
        let snap = try SafeFile.read(url)
        try put("a\n\n", at: url)                          // лише порожній рядок
        #expect(throws: SafeFileError.self) { try SafeFile.write("c\n", replacing: snap) }
        #expect(try String(contentsOf: url, encoding: .utf8) == "a\n\n")
    }

    @Test func staleSnapshotRefusedAfterOwnWrite() throws {
        // той самий знімок двічі: другий запис мав би затерти перший
        let url = try tempBase().appendingPathComponent("tasks.md")
        try put("a\n", at: url)
        let snap = try SafeFile.read(url)
        try SafeFile.write("b\n", replacing: snap)
        #expect(throws: SafeFileError.self) { try SafeFile.write("c\n", replacing: snap) }
        #expect(try String(contentsOf: url, encoding: .utf8) == "b\n")
    }

    @Test func deletedFileIsNotRecreated() throws {
        let url = try tempBase().appendingPathComponent("tasks.md")
        try put("a\n", at: url)
        let snap = try SafeFile.read(url)
        try FileManager.default.removeItem(at: url)
        #expect(throws: (any Error).self) { try SafeFile.write("c\n", replacing: snap) }
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func readMissingThrows() throws {
        let url = try tempBase().appendingPathComponent("nope.md")
        #expect(throws: (any Error).self) { try SafeFile.read(url) }
    }

    @Test func errorMessageNamesFile() {
        let e = SafeFileError.changedSinceRead(URL(fileURLWithPath: "/x/tasks.md"))
        #expect(e.errorDescription == "tasks.md змінився після читання — запис не зроблено")
    }

    @Test func preservesUnicode() throws {
        let url = try tempBase().appendingPathComponent("tasks.md")
        try put("- [ ] «лапки» — і \u{1F642}\n", at: url)
        let snap = try SafeFile.read(url)
        try SafeFile.write(snap.text + "- [ ] ще\n", replacing: snap)
        #expect(try String(contentsOf: url, encoding: .utf8) == "- [ ] «лапки» — і \u{1F642}\n- [ ] ще\n")
    }
}
