import Foundation
import Testing
@testable import ZvodCore

struct SettingsExportTests {
    @Test func datesAndDataDoNotCrash() throws {
        // Дати в UserDefaults (у т. ч. вкладені) валили JSONSerialization винятком — аппка падала.
        let d = Date(timeIntervalSince1970: 1_795_000_000)
        let defaults: [String: Any] = [
            "crashSentAt": d,
            "SULastCheckTime": d,
            "nested": ["fixme": d, "list": [d, Data([1, 2]), 3]],
            "blob": Data([0xFF]),
            "flag": true,
            "count": 3,
            "NSWindow Frame main": "0 0 100 100",
        ]
        let data = try #require(SettingsExport.data(defaults: defaults, config: ["spheres": []]))
        let obj = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(obj["NSWindow Frame main"] == nil)
        #expect((obj["crashSentAt"] as? String)?.hasPrefix("2026-") == true)
        #expect(obj["blob"] as? String == "/w==")
        #expect(obj["flag"] as? Bool == true)
        #expect(obj["lebaseConfig"] != nil)
        let nested = try #require(obj["nested"] as? [String: Any])
        #expect(nested["fixme"] is String)
        #expect((nested["list"] as? [Any])?.count == 3)
    }

    @Test func nonFiniteNumbersBecomeStrings() {
        #expect(SettingsExport.jsonSafe(Double.nan) is String)
        #expect(SettingsExport.data(defaults: ["x": Double.infinity], config: nil) != nil)
    }
}
