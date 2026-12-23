import Foundation
import Testing
@testable import ZvodCore

struct BuiltinModulesTests {
    @Test(arguments: BuiltinModules.all)
    func installsCleanModule(_ b: BuiltinModule) throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("bm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let dir = try b.install(lebase: base)
        let list = ModuleAPI.list(lebase: base)
        #expect(list.count == 1)
        let m = try #require(list.first?.manifest, "маніфест не розібрався: \(list.first?.error ?? "")")
        #expect(m.id == b.id && m.name == b.name)
        #expect(m.problems(folder: b.id).isEmpty, "\(m.problems(folder: b.id))")
        #expect(ModuleLint.check(folder: dir, manifest: m).isEmpty, "\(ModuleLint.check(folder: dir, manifest: m))")
        // Удруге не перезаписує (людина могла правити).
        try "змінено".write(to: dir.appendingPathComponent("widget.html"), atomically: true, encoding: .utf8)
        try b.install(lebase: base)
        #expect(try String(contentsOf: dir.appendingPathComponent("widget.html"), encoding: .utf8) == "змінено")
    }

    @Test func weekPromptKeepsSpheresApart() throws {
        let m = try JSONSerialization.jsonObject(with: Data(BuiltinModules.weekManifest.utf8)) as? [String: Any]
        let p = ((m?["sync"] as? [String: Any])?["prompt"] as? String) ?? ""
        #expect(p.contains("нічого з інших сфер") && p.contains("Нічого не надсилай"))
    }
}

struct BuiltinModulesCalendarTests {
    func file(_ titles: [String?: String]) -> CalendarFile {
        CalendarFile(generated_at: nil, days: [.init(date: "2026-11-20", note: nil,
            events: titles.map { CalendarFile.Event(time: $0.key, title: $0.value, project: nil) })])
    }

    @Test func detectsDailyAndMeetings() {
        #expect(BuiltinModules.hasDaily(file(["10:30": "Shop Daily"])))
        #expect(!BuiltinModules.hasMeetings(file(["10:30": "Shop Daily"])))
        #expect(BuiltinModules.hasMeetings(file(["14:00": "Acme demo"])))
        #expect(!BuiltinModules.hasDaily(file([nil: "Daily на весь день"])))
        #expect(!BuiltinModules.hasDaily(nil) && !BuiltinModules.hasMeetings(nil))
    }

    @Test func onboardingDefaults() {
        #expect(BuiltinModules.defaults(nil) == ["week"])
        #expect(BuiltinModules.defaults(file(["10:30": "Daily", "14:00": "Acme demo"])) == ["week", "daily", "meetings-prep"])
        #expect(BuiltinModules.defaults(file(["14:00": "Acme demo"])) == ["week", "meetings-prep"])
    }

    @Test func calendarJSONForModules() {
        let j = ModuleCalendar.json(CalendarFile(generated_at: "x", days: [.init(date: "2026-11-20", note: "вихідний",
            events: [.init(time: nil, title: "ДН", project: "me")])]))
        let day = (j["days"] as? [[String: Any]])?.first
        #expect(day?["date"] as? String == "2026-11-20" && day?["note"] as? String == "вихідний")
        let e = (day?["events"] as? [[String: Any]])?.first
        #expect(e?["time"] is NSNull && e?["sphere"] as? String == "me")
        #expect((ModuleCalendar.json(nil)["days"] as? [Any])?.isEmpty == true)
    }
}

struct BlockDraftTests {
    func manifest(_ json: String) throws -> ModuleManifest { try JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8)) }

    @Test func blockOnlyModuleIsDraft() throws {
        let block = try manifest(#"{"id":"v","name":"Відпустка","version":1,"apiVersion":1,"placement":{"today":true},"reads":[],"writes":[],"widget":"widget.html"}"#)
        let tab = try manifest(#"{"id":"e","name":"Англ","version":1,"apiVersion":1,"placement":{"tab":true,"today":true},"reads":[],"writes":[],"panel":"panel.html","widget":"widget.html"}"#)
        let cmd = try manifest(#"{"id":"c","name":"К","version":1,"apiVersion":1,"placement":{"commands":true},"reads":[],"writes":[]}"#)
        #expect(ModuleCreate.isBlockDraft(block))
        #expect(!ModuleCreate.isBlockDraft(tab) && !ModuleCreate.isBlockDraft(cmd))
    }
}

struct SettingValueTypesTests {
    @Test func multiAndTimeRoundTrip() throws {
        let json = #"{"from": ["мітів", "вручну"], "remind": {"time": "09:00", "days": "daily"}, "n": 5, "on": true, "s": "x"}"#
        let v = try JSONDecoder().decode([String: SettingValue].self, from: Data(json.utf8))
        #expect(v["from"] == .list(["мітів", "вручну"]))
        #expect(v["remind"]?.timeValue?.time == "09:00" && v["remind"]?.timeValue?.days == "daily")
        #expect(v["n"] == .number(5) && v["on"] == .bool(true) && v["s"] == .string("x"))
        let back = try JSONDecoder().decode([String: SettingValue].self, from: JSONEncoder().encode(v))
        #expect(back == v)
        #expect(SettingValue.string("08:30").timeValue?.days == "weekdays")
    }

    @Test func timeValidation() {
        #expect(SettingValue.normalizedTime("9:05") == "09:05" && SettingValue.normalizedTime("23:59") == "23:59")
        #expect(SettingValue.normalizedTime("24:00") == nil && SettingValue.normalizedTime("9:5") == nil && SettingValue.normalizedTime("9") == nil)
    }
}
