import Foundation
import Testing
@testable import ZvodCore

@Suite struct LocalModelTests {
    @Test func labels() {
        let all: [LocalModel.Status] = [.available, .notEnabled, .notEligible, .notReady, .unsupported, .other("x")]
        #expect(all.allSatisfy { !$0.label.isEmpty })
        #expect(Set(all.map(\.label)).count == all.count)
        #expect(LocalModel.Status.available.isAvailable)
        #expect(!LocalModel.Status.notEnabled.isAvailable)
    }

    @Test func permanent() {
        #expect(LocalModel.Status.unsupported.isPermanent)
        #expect(LocalModel.Status.notEligible.isPermanent)
        #expect(!LocalModel.Status.notEnabled.isPermanent)   // людина може ввімкнути сама
        #expect(!LocalModel.Status.notReady.isPermanent)
        #expect(!LocalModel.Status.available.isPermanent)
    }

    /// Стан читається без падіння на будь-якому Mac (без Apple Intelligence — не `.available`, але й не краш).
    @Test func statusReadable() {
        _ = LocalModel.status.label
        _ = LocalModel.ukrainianOfficial
    }

    @Test func statsRates() {
        var s = LocalModelStats()
        #expect(s.summary == nil)
        s.record("sphere", .accepted); s.record("sphere", .accepted); s.record("sphere", .edited)
        s.record("sphere", .rejected); s.record("sphere", .ignored); s.record("sphere", .failed)
        let k = s.kinds["sphere"]!
        #expect(k.decided == 4 && k.total == 6)
        #expect(k.useful == nil)                       // < 5 рішень — рано судити
        #expect(s.summary == "прийнято 3 з 4 · рано судити")
        s.record("duplicate", .rejected)
        #expect(s.overall.decided == 5)
        #expect(s.overall.useful == 0.6)
        #expect(s.overall.exact == 0.4)
        #expect(s.summary == "прийнято 3 з 5 · 60 %")
    }

    @Test func statsTiming() {
        var s = LocalModelStats()
        #expect(s.overall.avgMs == nil)
        s.timing("sphere", ms: 1000); s.timing("sphere", ms: 1400); s.timing("sphere", ms: -5)
        #expect(s.kinds["sphere"]?.avgMs == 800)
    }

    @Test func statsFileRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(LocalModelStats.load(lebase: dir) == LocalModelStats())
        var s = LocalModelStats()
        s.record("sphere", .accepted, at: Date(timeIntervalSince1970: 1_800_000_000))
        s.timing("sphere", ms: 900)
        LocalModelStats.save(s, lebase: dir)
        LocalFile.update(lebase: dir) { $0["firstRun"] = ["x": 1] }   // сусідні ключі local.json не губляться
        #expect(LocalModelStats.load(lebase: dir) == s)
    }
}

/// SET-14e: стата локальної моделі по видах.
@Suite struct LocalModelKindsTests {
    func stats() -> LocalModelStats {
        var s = LocalModelStats()
        let since = Date(timeIntervalSince1970: 1_795_000_000)   // 18.11.2026
        for _ in 0..<12 { s.record("sphere", .accepted, at: since) }
        for _ in 0..<3 { s.record("sphere", .rejected) }
        s.timing("sphere", ms: 600); s.timing("sphere", ms: 620)
        for _ in 0..<2 { s.record("tidy-meeting", .accepted) }
        for _ in 0..<5 { s.record("module:habits", .accepted) }
        for _ in 0..<7 { s.record("module:habits", .rejected) }
        s.record("module:english", .edited); for _ in 0..<4 { s.record("module:english", .accepted) }
        s.record("tidy-merge", .ignored); s.record("tidy-merge", .failed)
        return s
    }

    @Test func rowsOrderTitlesAndTone() {
        let r = stats().rows { $0 == "habits" ? "Звички" : $0 == "english" ? "Англійська" : nil }
        #expect(r.map(\.title) == ["Сфера в ⌥Space", "Порядок · сфера міту", "Модуль «Англійська»", "Модуль «Звички»"])
        #expect(r[0].useful == "80 %" && r[0].exact == "80 %" && r[0].time == "0,6 с" && r[0].tone == .good)
        #expect(r[1].few && r[1].useful == "мало рішень" && r[1].exact == "—" && r[1].time == "—")
        #expect(r[2].useful == "100 %" && r[2].exact == "80 %")
        #expect(r[3].useful == "42 %" && r[3].tone == .low)
        #expect(LocalModelStats.seconds(2400) == "2,4 с" && LocalModelStats.seconds(30) == "0,1 с")
    }

    @Test func footerAndShare() {
        let s = stats()
        #expect(s.footer(calendar: { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Europe/Kyiv")!; return c }())
                == "з 18 листопада · без рішення 1 · збоїв 1")
        let on = s.share(modules: true, builtin: ["daily"])
        #expect(on["module:own"] == LocalModelShare(decided: 17, useful: 10, exact: 9, ms: 0))
        #expect(on["sphere"]?.ms == 610 && on["tidy-merge"] == nil)
        let off = s.share(modules: false, builtin: [])
        #expect(off["modules"]?.decided == 17 && off["module:own"] == nil)
    }
}

/// ST-20: ключ набору екранів.
@Suite struct ScreenSetKeyTests {
    @Test func stableAndOrderFree() {
        let a = CGRect(x: 0, y: 0, width: 1512, height: 982), b = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        #expect(ScreenSetKey.name(frames: [a, b]) == ScreenSetKey.name(frames: [b, a]))
        #expect(ScreenSetKey.name(frames: [a]) != ScreenSetKey.name(frames: [a, b]))
        #expect(ScreenSetKey.name(frames: [a]).hasPrefix("ZvodMain-"))
        #expect(ScreenSetKey.name(frames: []) == "ZvodMain")
        #expect(ScreenSetKey.name(frames: [a]) == ScreenSetKey.name(frames: [CGRect(x: 0, y: 0, width: 1512, height: 982)]))
    }
}
