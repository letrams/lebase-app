import Foundation
import Testing
@testable import ZvodCore

@Suite struct UpdatesTests {
    func manifest(api: Int) throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id":"ha","name":"Home Assistant","version":3,"apiVersion":\#(api),"placement":{"tab":true},"reads":[],"writes":[],"panel":"panel.html"}"#.utf8))
    }

    let release = UpdateRelease(version: "0.5.0", build: "320", moduleApi: 2,
                                breaking: [.init(api: "lebase.notify", replacement: "lebase.alert"), .init(api: "sync.every")])

    @Test func releaseJSON() throws {
        let json = #"{"version":"0.5.0","build":"320","released":"2026-11-20","summary":"Оновлення з аппки","module_api":2,"breaking":[{"api":"lebase.notify","replacement":"lebase.alert"}],"notes":[{"icon":"sparkles","title":"Оновлення","line":"сама"}]}"#
        let r = try #require(UpdateRelease.decode(Data(json.utf8)))
        #expect(r.moduleApi == 2 && r.breaking.count == 1 && r.notes.first?.icon == "sparkles" && r.fixed.isEmpty)
        #expect(UpdateRelease.decode(Data("{}".utf8)) == nil)
        let feed = URL(string: "https://letrams.github.io/lebase-app/releases/appcast.xml")!
        #expect(UpdateRelease.url(feed: feed, build: "320").absoluteString == "https://letrams.github.io/lebase-app/releases/release-320.json")
    }

    @Test func sameApiIsCompatible() throws {
        #expect(UpdateCompat.check(manifest: try manifest(api: 2), code: "lebase.notify('x')", release: release) == .compatible)
    }

    @Test func breakingUseNeedsAdapt() throws {
        let r = UpdateCompat.check(manifest: try manifest(api: 1), code: "await lebase.notify({title})", release: release)
        #expect(r == .adapt(reason: "`lebase.notify` перейменовано на `lebase.alert`"))
        let removed = UpdateCompat.check(manifest: try manifest(api: 1), code: #""sync": {"every": "1h"}, sync.every"#, release: release)
        #expect(removed == .adapt(reason: "`sync.every` прибрано"))
    }

    @Test func similarNamesDoNotMatch() throws {
        let m = try manifest(api: 1)
        #expect(UpdateCompat.check(manifest: m, code: "lebase.notifyAll(); mylebase.notify()", release: release) == .compatible)
    }

    @Test func newerModuleThanRelease() throws {
        let r = UpdateCompat.check(manifest: try manifest(api: 3), code: "", release: release)
        #expect(!r.isCompatible)
    }

    @Test func compatSummary() {
        #expect(UpdateCompat.summary([.compatible, .compatible, .compatible, .compatible, .adapt(reason: "x")]) == "4 сумісні · 1 треба адаптувати")
        #expect(UpdateCompat.summary([.compatible, .compatible]) == "усі 2 модулі сумісні")
        #expect(UpdateCompat.summary([.compatible, .adapt(reason: "x")]) == "1 сумісний · 1 треба адаптувати")
        #expect(UpdateCompat.summary([]) == "модулів немає")
    }

    @Test func nightSchedule() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let morning = cal.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 9))!
        let late = cal.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 23, minute: 30))!
        #expect(cal.component(.day, from: UpdateSchedule.nextNight(after: morning, calendar: cal)) == 17)
        #expect(cal.component(.day, from: UpdateSchedule.nextNight(after: late, calendar: cal)) == 18)
        let due = UpdateSchedule.nextNight(after: morning, calendar: cal)
        #expect(UpdateSchedule.canInstallNow(mode: .auto, agentIdle: true, allCompatible: true, now: late, due: due))
        #expect(!UpdateSchedule.canInstallNow(mode: .auto, agentIdle: false, allCompatible: true, now: late, due: due))
        #expect(!UpdateSchedule.canInstallNow(mode: .auto, agentIdle: true, allCompatible: false, now: late, due: due))
        #expect(!UpdateSchedule.canInstallNow(mode: .ask, agentIdle: true, allCompatible: true, now: late, due: due))
        #expect(!UpdateSchedule.canInstallNow(mode: .auto, agentIdle: true, allCompatible: true, now: morning, due: due))
    }

    @Test func sidebarStates() {
        #expect(UpdateLabels.sidebar(.current, current: "0.4.0").text == "Lebase 0.4.0 · актуальна")
        let checking = UpdateLabels.sidebar(.checkingModules(version: "0.5.0", done: 3, total: 5), current: "0.4.0")
        #expect(checking.text == "Перевіряю модулі · 3 з 5" && checking.progress == 0.6)
        let ok = UpdateLabels.sidebar(.available(version: "0.5.0", modules: 5, adapt: 0), current: "0.4.0")
        #expect(ok.text == "Lebase 0.5.0 доступна" && ok.link == "Оновити…" && ok.tone == .accent)
        let bad = UpdateLabels.sidebar(.available(version: "0.5.0", modules: 5, adapt: 1), current: "0.4.0")
        #expect(bad.text == "0.5.0 · 1 модуль треба адаптувати" && bad.link == "Подивитись" && bad.tone == .warn)
        #expect(UpdateLabels.sidebar(.readyToRelaunch(version: "0.5.0"), current: "0.4.0").link == "Перезапустити")
    }

    @Test func bannerStates() {
        let first = UpdateLabels.banner(.checkingModules(version: "0.5.0", done: 3, total: 5), modules: 5)
        #expect(first?.subtitle == "перевіряю модулі… 3 з 5" && first?.primaryEnabled == false)
        #expect(UpdateLabels.banner(.available(version: "0.5.0", modules: 5, adapt: 0), modules: 5)?.subtitle == "✓ усі 5 модулів сумісні")
        #expect(UpdateLabels.banner(.available(version: "0.5.0", modules: 5, adapt: 1), modules: 5)?.buttons == ["Подивитись"])
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 9))!
        let at = UpdateSchedule.nextNight(after: now, calendar: cal)
        #expect(UpdateLabels.banner(.scheduled(version: "0.5.0", at: at), modules: 5, now: now, calendar: cal)?.title == "Встановиться сьогодні о 23:00")
        #expect(UpdateLabels.banner(.current, modules: 5) == nil)
        #expect(UpdateLabels.updated(to: "0.5.0").buttons == ["Показати"])
    }

    @Test func menuAndHide() {
        #expect(UpdateLabels.menuItem(.available(version: "0.5.0", modules: 1, adapt: 0)) == "Оновити до 0.5.0…")
        #expect(UpdateLabels.menuItem(.checkingModules(version: "0.5.0", done: 0, total: 1)) == nil)
        let p = UpdatePhase.available(version: "0.5.0", modules: 1, adapt: 0)
        #expect(UpdateLabels.hidden(p, hiddenVersion: "0.5.0"))
        #expect(!UpdateLabels.hidden(.available(version: "0.6.0", modules: 1, adapt: 0), hiddenVersion: "0.5.0"))
        #expect(p.canInstall)
        #expect(!UpdatePhase.checkingModules(version: "0.5.0", done: 1, total: 2).canInstall)
    }

    @Test func lastCheckAndSize() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 12))!
        let morning = cal.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 9, minute: 12))!
        #expect(UpdateLabels.lastCheck(morning, now: now, calendar: cal) == "сьогодні 09:12")
        #expect(UpdateLabels.lastCheck(nil) == "ще не було")
        #expect(UpdateLabels.size(12 * 1_048_576) == "12 МБ")
        #expect(UpdateLabels.size(0) == nil)
    }

    @Test func eligibility() {
        #expect(!UpdateEligibility.enabled(bundlePath: "/Users/x/zvod/.build/Lebase.app", feedURL: "https://a/appcast.xml", publicKey: "k", sandbox: false))
        #expect(!UpdateEligibility.enabled(bundlePath: "/Applications/Lebase.app", feedURL: nil, publicKey: "k", sandbox: false))
        #expect(!UpdateEligibility.enabled(bundlePath: "/Applications/Lebase.app", feedURL: "https://a/appcast.xml", publicKey: "k", sandbox: true))
        #expect(UpdateEligibility.enabled(bundlePath: "/Applications/Lebase.app", feedURL: "https://a/appcast.xml", publicKey: "k", sandbox: false))
    }
}

@Suite struct ChangelogEntryTests {
    @Test func decodeFromScript() throws {
        let json = #"{"version":"0.4.0","released":"2026-11-17","summary":"s","notes":[{"icon":"paperplane","title":"Відгук","line":"одразу"}],"fixed":["a"],"changed":[],"breaking":[],"try":{"title":"Відкрити","url":"lebase://settings/updates"}}"#
        let e = try #require(ChangelogEntry.decode(Data(json.utf8)))
        #expect(e.notes.first?.title == "Відгук" && e.fixed == ["a"] && e.try?.url == "lebase://settings/updates")
        let bare = try #require(ChangelogEntry.decode(Data(#"{"version":"0.1.0","released":null,"summary":null,"notes":[],"fixed":[],"try":null}"#.utf8)))
        #expect(bare.try == nil && bare.released == nil)
    }

    @Test func minorOnly() {
        #expect(AppVersion.minorChanged(from: "0.3.1", to: "0.4.0"))
        #expect(!AppVersion.minorChanged(from: "0.4.0", to: "0.4.1"))
        #expect(AppVersion.minorChanged(from: "0.9.3", to: "1.0.0"))
    }
}
