import Foundation
import Testing
@testable import ZvodCore

@Suite struct OnboardingBatch2Tests {
    @Test func instructionParse() {
        let t = "Ось:\n{\"instruction\": [\"Рахунки клієнтам — у «Фриланс».\", \"  \", \"#random — ігнорувати\\nі розсилки\"]}"
        let l = ZvodkaInstructionSuggestion.parse(t)
        #expect(l?.count == 2)
        #expect(l?.first == "Рахунки клієнтам — у «Фриланс».")
        #expect(l?.last?.contains("\n") == false)
        #expect(ZvodkaInstructionSuggestion.parse("нема json") == nil)
        #expect(ZvodkaInstructionSuggestion.parse("{\"instruction\": []}") == nil)
    }

    @Test func instructionPromptHasContext() {
        let p = ZvodkaInstructionSuggestion.prompt(role: "Тімлід", about: "веду команду", spheres: ["Робота"], sources: ["slack"])
        #expect(p.contains("Тімлід") && p.contains("веду команду") && p.contains("Робота") && p.contains("slack"))
    }

    @Test func attachmentRoundTrip() {
        let m = OnboardingChat.withAttachment("Ось нотатки", name: "todo.md", content: "- задача")
        #expect(m.contains("- задача"))
        let d = OnboardingChat.display(m)
        #expect(d.text == "Ось нотатки")
        #expect(d.attachment == "todo.md")
        #expect(OnboardingChat.display("просто текст").attachment == nil)
    }

    @Test func attachmentTrimmed() {
        let big = String(repeating: "а", count: OnboardingChat.attachmentLimit + 50)
        let m = OnboardingChat.withAttachment("x", name: "f.txt", content: big)
        #expect(m.hasSuffix("…(обрізано)"))
    }
}

@Suite struct SourceRoleIconTests {
    @Test func icons() {
        #expect(SourceRole.icon("calendar") == "calendar")
        #expect(SourceRole.icon("meetings") == "sparkles")
        #expect(SourceRole.icon("невідома") == "circle.grid.2x2")
    }
}

@Suite struct OnboardingBatch3Tests {
    @Test func routingParse() {
        let sp = [LebaseConfig.Sphere(code: "work", title: "Робота", color: ""), LebaseConfig.Sphere(code: "me", title: "Особисте", color: "")]
        let t = #"{"routes": [{"source": "slack", "sphere": "робота"}, {"source": "granola", "sphere": null}, {"source": "x", "sphere": "Робота"}, {"source": "gmail", "sphere": "Вигадана"}]}"#
        let m = SourceRoutingSuggestion.parse(t, sources: ["slack", "granola", "gmail"], spheres: sp)
        #expect(m?["slack"] == .some("work"))
        #expect(m?["granola"] == .some(nil))
        #expect(m?["x"] == nil)
        #expect(m?["gmail"] == nil)
        #expect(SourceRoutingSuggestion.parse("нема", sources: ["slack"], spheres: sp) == nil)
    }

    @Test func importCount() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("imp-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        for f in ["a.md", "sub/b.md", "c.png", ".hidden.md", "d.txt"] { try "x".write(to: dir.appendingPathComponent(f), atomically: true, encoding: .utf8) }
        #expect(ImportCount.notes(at: dir.path) == 3)
        #expect(ImportCount.notes(at: dir.appendingPathComponent("a.md").path) == 1)
        #expect(ImportCount.notes(at: dir.appendingPathComponent("нема").path) == nil)
        try? FileManager.default.removeItem(at: dir)
    }
}

@Suite struct ExternalWaitingTests {
    @Test func label() {
        #expect(ExternalAction(service: "Slack", text: "x").waitingLabel == "чекає тебе: надіслати в Slack")
        #expect(ExternalAction(service: "Jira", text: "x", verb: "створи").waitingLabel == "чекає тебе: створити в Jira")
    }
}

@Suite struct BoardShortTests {
    @Test func layoutBoardHidden() {
        let l = TodayLayout()
        #expect(l.blocks.first { $0.id == "board" }?.hidden == true)
        let old = TodayLayout(blocks: [.init(id: "focus")])
        #expect(old.resolved(widgets: []).first { $0.id == "board" }?.hidden == true)
        #expect(old.resolved(widgets: []).first { $0.id == "inbox" }?.hidden == false)
    }
}

@Suite struct SettingsBatchTests {
    @Test func probeParse() {
        let ok = #"{"jsonrpc":"2.0","id":1,"result":{"serverInfo":{"name":"crm","version":"1"}}}"#
        #expect(McpProbe.parse("noise\n" + ok) == .ok(name: "crm"))
        #expect(McpProbe.parse("event: message\ndata: " + ok) == .ok(name: "crm"))
        #expect(McpProbe.parse(#"{"jsonrpc":"2.0","id":1,"error":{"message":"bad"}}"#) == .failed("bad"))
        #expect(McpProbe.parse("nothing") == nil)
    }

    @Test func probeArgv() {
        let a = McpProbe.argv("API_KEY=abc npx -y @acme/crm --flag=x")
        #expect(a.env == ["API_KEY": "abc"])
        #expect(a.args == ["npx", "-y", "@acme/crm", "--flag=x"])
    }

    @Test func onlyRoundTrip() throws {
        var b = LebaseConfig.SourceBinding(name: "slack", role: "chats")
        b.only = "#team-dev, особисті"
        let d = try JSONEncoder().encode(b)
        #expect(try JSONDecoder().decode(LebaseConfig.SourceBinding.self, from: d).only == "#team-dev, особисті")
        #expect(ZvodkaSkill.text.contains("`only`"))
    }
}

@Suite struct SettingsBatch2Tests {
    @Test func folderFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ff-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("sub"), withIntermediateDirectories: true)
        for f in ["a.md", "b.md", "sub/c.vtt", ".h.md"] { try "x".write(to: dir.appendingPathComponent(f), atomically: true, encoding: .utf8) }
        let f = try #require(FolderFiles.scan(dir.path))
        #expect(f.count == 3 && f.subfolders && f.exts == ["md", "vtt"])
        #expect(f.label == ".md .vtt · 3 файли · підпапки теж")
        #expect(FolderFiles(count: 1, exts: [], subfolders: false, partial: false).label == "1 файл")
        #expect(FolderFiles.scan(dir.appendingPathComponent("нема").path) == nil)
        try? FileManager.default.removeItem(at: dir)
    }

    @Test func dockBadge() {
        #expect(UpdatePhase.available(version: "0.9", modules: 0, adapt: 0).dockBadge(hidden: nil))
        #expect(!UpdatePhase.available(version: "0.9", modules: 0, adapt: 0).dockBadge(hidden: "0.9"))
        #expect(!UpdatePhase.current.dockBadge(hidden: nil))
        #expect(UpdatePhase.readyToRelaunch(version: "0.9").dockBadge(hidden: nil))
    }
}

@Suite struct ModuleQuickTests {
    private func m(_ id: String, mode: String) -> ModuleManifest {
        var x = try! JSONDecoder().decode(ModuleManifest.self, from: Data("""
        {"id": "\(id)", "name": "\(id)", "version": 1, "apiVersion": 1, "reads": [], "writes": [], "placement": {"quick": true}, "panel": "panel.html"}
        """.utf8))
        x.quick = .init(mode: mode)
        return x
    }

    @Test func quickModesAndSlash() {
        let a = m("english", mode: "Слово"), b = m("rates", mode: "Курс")
        let st = [ModuleState(id: "english", enabled: true), ModuleState(id: "rates", enabled: false)]
        #expect(ModuleZones.quickModes([a, b], states: st).map(\.id) == ["english"])
        #expect(ModuleZones.slashMode("/сл", in: [a, b])?.id == "english")
        #expect(ModuleZones.slashMode("/к", in: [a, b])?.id == "rates")
        #expect(ModuleZones.slashMode("/", in: [a]) == nil)
        #expect(ModuleZones.slashMode("слово", in: [a]) == nil)
    }

    @Test func quietCommand() throws {
        let c = try JSONDecoder().decode(ModuleManifest.Command.self, from: Data(#"{"id": "later", "title": "Відкласти", "run": "quiet"}"#.utf8))
        #expect(c.isQuiet)
        #expect(!ModuleManifest.Command(id: "x", title: "y").isQuiet)
    }
}

@Suite struct ModuleShareTests {
    @Test func hitsAndScrub() {
        let f = [ModuleShare.File(path: "brief.md", text: "Дошка Acme Portal. Від Андрій Петренко, у #team-dev; колір #fff; пиши olena@acme.com", isData: false)]
        let h = ModuleShare.hits(f, people: ["Андрій Петренко", "Андрій"], spheres: ["Acme Portal", "Робота"], sites: [])
        let names = Set(h.map(\.original))
        #expect(names.contains("Андрій Петренко") && names.contains("#team-dev") && names.contains("olena@acme.com") && names.contains("Acme Portal"))
        #expect(!names.contains("#fff") && !names.contains("Робота"))
        let s = ModuleShare.scrub(f[0].text, h)
        #expect(s.contains("Колега,") && !s.contains("Петренко") && s.contains("#канал") && s.contains("name@example.com") && s.contains("Компанія"))
    }

    @Test func bundleAndFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ms-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("data"), withIntermediateDirectories: true)
        try "{}".write(to: dir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try "x".write(to: dir.appendingPathComponent("data/d.json"), atomically: true, encoding: .utf8)
        try "{}".write(to: dir.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        try "token sk-ant-abcdefghijklmnopqrstuvwxyz123".write(to: dir.appendingPathComponent("leak.md"), atomically: true, encoding: .utf8)
        let files = try ModuleShare.files(folder: dir)
        #expect(files.map(\.path).sorted() == ["data/d.json", "manifest.json"])
        #expect(files.first { $0.path == "data/d.json" }?.isData == true)
        try? FileManager.default.removeItem(at: dir)
    }
}

@Suite struct SmallBatchTests {
    @Test func weekMoment() {
        let start = DateFormats.isoDay.date(from: "2026-11-01")!
        let d6 = DateFormats.isoDay.date(from: "2026-11-06")!, d7 = DateFormats.isoDay.date(from: "2026-11-07")!
        var seen = FeedbackMoment.Seen(hidden: ["firstZvodka"])
        #expect(FeedbackMoment.due(now: d6, zvodkaRuns: 0, seen: seen, weekStart: start) == nil)
        #expect(FeedbackMoment.due(now: d7, zvodkaRuns: 0, seen: seen, weekStart: start) == .week)
        seen.later = ["week": FeedbackMoment.day(d7)]
        #expect(FeedbackMoment.due(now: d7, zvodkaRuns: 0, seen: seen, weekStart: start) == nil)
        let d8 = DateFormats.isoDay.date(from: "2026-11-08")!
        seen.shownOn["week"] = FeedbackMoment.day(d7)
        #expect(FeedbackMoment.due(now: d8, zvodkaRuns: 0, seen: seen, weekStart: start) == .week)
        #expect(FeedbackMoment.weekText(["так", "", "Спринт"]) == "1. Що було зручно щодня?\nтак\n\n3. Який модуль ти попросив би першим?\nСпринт")
    }

    @Test func nearbyKeys() {
        let space = KeyChord(keyCode: 49, mods: KeyChord.option)
        let n = KeyConflicts.nearby(space) { $0.mods != (KeyChord.option | KeyChord.shift) }
        #expect(n.count == 2 && !n.contains(KeyChord(keyCode: 49, mods: KeyChord.option | KeyChord.shift)))
        #expect(n.allSatisfy { $0.keyCode == 49 && $0.hasCommandModifier })
    }

    @Test func hysteresis() {
        #expect(WidthHysteresis.below(1090, threshold: 1100, current: nil))
        #expect(WidthHysteresis.below(1110, threshold: 1100, current: true))
        #expect(!WidthHysteresis.below(1125, threshold: 1100, current: true))
        #expect(!WidthHysteresis.below(1090, threshold: 1100, current: false))
        #expect(WidthHysteresis.below(1075, threshold: 1100, current: false))
    }

    @Test func splashLine() {
        #expect(SplashPlan.disabledLine([]) == nil)
        #expect(SplashPlan.disabledLine(["Спринт", "Курс"]) == "«Спринт» і ще 1 вимкнено до перевірки — деталі в Оновленнях")
    }
}

@Suite struct MainSmallTests {
    private func manifest(_ extra: String) throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id":"sprint","name":"Спринт","version":1,"apiVersion":1,"description":"Завантаження команди.","placement":{"tab":true},"reads":[],"writes":[]\#(extra)}"#.utf8))
    }

    @Test func moduleIntroOnlyForTemplateAndImport() throws {
        #expect(SectionIntro.module(try manifest("")) == nil)
        let m = try manifest(#","origin":"import","intro":["а","  ","б","в","г"],"sync":{"by":"script","every":"1h"}"#)
        let i = try #require(SectionIntro.module(m))
        #expect(i.id == "sprint" && i.title == "Спринт — модуль" && i.what == "Завантаження команди.")
        #expect(i.hints == ["а", "б", "в"])
        #expect(i.from.contains("скриптом") && i.from.contains("щогодини"))
        let manual = try #require(SectionIntro.module(try manifest(#","origin":"template","sync":{"every":"manual"}"#)))
        #expect(manual.from.contains("«Оновити»"))
        #expect(SectionIntro.tails.explainPrompt.contains("«Хвости»"))
    }

    @Test func builtinsHaveIntro() throws {
        for b in BuiltinModules.all {
            let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(try #require(b.files["manifest.json"]).utf8))
            #expect(!(m.intro ?? []).isEmpty, "\(b.id)")
            #expect(SectionIntro.module(m) != nil)
        }
    }

    @Test func boardStatusMode() throws {
        var c = LebaseConfig()
        c.boards = [.init(project: "acme", hiddenStatuses: ["Backlog"])]
        #expect(c.statusMode(board: "acme") == .active && c.hiddenStatuses(board: "acme") == ["Backlog"])
        c.boards![0].statuses = .all
        #expect(c.hiddenStatuses(board: "acme").isEmpty)
        c.boards![0].statuses = LebaseConfig.StatusMode.none
        #expect(c.statusMode(board: "acme") == .none && c.hiddenStatuses(board: "acme") == ["Backlog"])
        let json = String(decoding: try JSONEncoder().encode(c.boards![0]), as: UTF8.self)
        #expect(json.contains(#""statuses":"none""#))
    }

    @Test func lowScreenDeadlines() {
        #expect(MenuBarDeadlines.limitFor(visibleHeight: 760) == 2)
        #expect(MenuBarDeadlines.limitFor(visibleHeight: 860) == 3)
        #expect(MenuBarDeadlines.limitFor(visibleHeight: nil) == 3)
    }
}

@Suite struct PanelNextTests {
    @Test func humanNext() {
        #expect(ModulePanelState.next(every: "1d") == "за добу")
        #expect(ModulePanelState.next(every: "3h") == "за 3 год")
        #expect(ModulePanelState.next(every: "15m") == "за 15 хв")
        #expect(ModulePanelState.next(every: "manual") == nil)
    }
}

@Suite struct WindowKeyTests {
    let t0 = Date(timeIntervalSince1970: 1_000)
    func at(_ s: Double) -> Date { t0.addingTimeInterval(s) }

    @Test func rightOptionTap() {
        var r = RightCommandTap(trigger: .rightOption)
        #expect(r.flagsChanged(keyCode: 61, mods: [.option], at: at(0)) == nil)
        #expect(r.flagsChanged(keyCode: 61, mods: [], at: at(0.1)) == .window)
        // правий ⌘ сам у цьому режимі вікна не відкриває
        _ = r.flagsChanged(keyCode: 54, mods: [.command], at: at(1))
        #expect(r.flagsChanged(keyCode: 54, mods: [], at: at(1.1)) == nil)
        // ⌥ + літера — не натиск
        _ = r.flagsChanged(keyCode: 61, mods: [.option], at: at(2)); r.keyDown()
        #expect(r.flagsChanged(keyCode: 61, mods: [], at: at(2.1)) == nil)
        // правий ⌘ + ⌥ — меню, як і раніше
        _ = r.flagsChanged(keyCode: 54, mods: [.command], at: at(3))
        _ = r.flagsChanged(keyCode: 61, mods: [.command, .option], at: at(3.05))
        #expect(r.flagsChanged(keyCode: 54, mods: [.option], at: at(3.2)) == .menu)
    }

    @Test func doubleCommand() {
        var r = RightCommandTap(trigger: .doubleCommand)
        _ = r.flagsChanged(keyCode: 55, mods: [.command], at: at(0))
        #expect(r.flagsChanged(keyCode: 55, mods: [], at: at(0.1)) == nil)
        _ = r.flagsChanged(keyCode: 54, mods: [.command], at: at(0.2))
        #expect(r.flagsChanged(keyCode: 54, mods: [], at: at(0.3)) == .window)
        // надто повільно
        _ = r.flagsChanged(keyCode: 55, mods: [.command], at: at(2))
        _ = r.flagsChanged(keyCode: 55, mods: [], at: at(2.1))
        _ = r.flagsChanged(keyCode: 55, mods: [.command], at: at(2.8))
        #expect(r.flagsChanged(keyCode: 55, mods: [], at: at(2.9)) == nil)
        // ⌘C між натисками скидає
        var c = RightCommandTap(trigger: .doubleCommand)
        _ = c.flagsChanged(keyCode: 55, mods: [.command], at: at(0)); _ = c.flagsChanged(keyCode: 55, mods: [], at: at(0.1))
        c.keyDown()
        _ = c.flagsChanged(keyCode: 55, mods: [.command], at: at(0.2))
        #expect(c.flagsChanged(keyCode: 55, mods: [], at: at(0.3)) == nil)
    }

    @Test func defaultStaysRightCommand() {
        var r = RightCommandTap()
        _ = r.flagsChanged(keyCode: 54, mods: [.command], at: at(0))
        #expect(r.flagsChanged(keyCode: 54, mods: [], at: at(0.1)) == .window)
        _ = r.flagsChanged(keyCode: 55, mods: [.command], at: at(1))
        #expect(r.flagsChanged(keyCode: 55, mods: [], at: at(1.1)) == nil)
        #expect(RightCommandTap.Trigger(stored: "nope") == .rightCommand)
    }
}

@Suite struct SourceSetupBatchTests {
    @Test func toolsList() {
        let out = #"{"jsonrpc":"2.0","id":1,"result":{}}"# + "\n" +
            #"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"list_deals","description":"List deals. Paged."},{"name":"create_deal","description":"Create a deal"},{"name":""}]}}"#
        let t = McpProbe.parseTools(out)
        #expect(t?.map(\.name) == ["list_deals", "create_deal"])
        #expect(t?.first?.summary == "List deals" && t?.first?.writes == false && t?.last?.writes == true)
        #expect(McpProbe.toolsLine(t ?? []) == "2 інструменти · 1 пише назовні — Збір його не викликає")
        #expect(McpProbe.parseTools(#"{"jsonrpc":"2.0","id":1,"result":{}}"#) == nil)
    }

    @Test func channels() throws {
        let p = SourceChannels.prompt(server: "claude.ai Slack", title: "Slack", role: "chats", path: ".lebase/sources/x.json")
        #expect(SourceChannels.server(inPrompt: p) == "claude.ai Slack")
        #expect(AgentConversations.customTitle(p) == "Канали «Slack»")
        #expect(AgentConnectors.scope(for: .custom(prompt: p), collect: [], moduleSources: nil) == .only(["claude.ai Slack"]))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("ch-\(UUID().uuidString)")
        let f = SourceChannels.file(lebase: root, server: "claude.ai Slack")
        #expect(f.lastPathComponent == "claude-ai-slack.channels.json")
        try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(##"{"server":"claude.ai Slack","items":[{"name":"#a","kind":"channel"},{"name":"#A","kind":"channel"},{"name":"#b"},{"name":"особисті повідомлення","kind":"dm"}]}"##.utf8).write(to: f)
        let s = try #require(SourceChannels.load(lebase: root, server: "claude.ai Slack"))
        #expect(s.items.count == 3 && s.channelCount == 2 && s.hasDirect)
        #expect(SourceChannels.summary(only: nil, snapshot: s, role: "chats") == "усі, де я є (2) · особисті повідомлення")
        #expect(SourceChannels.summary(only: "#a, #b, #c, #d", snapshot: s, role: "chats") == "#a, #b і ще 2")
        #expect(SourceChannels.only([" ", ""]) == nil && SourceChannels.only(["#a", "#b"]) == "#a, #b")
        try? FileManager.default.removeItem(at: root)
    }
}

@Suite struct BoxModulesTests {
    func date(_ s: String) -> Date { DateFormats.isoMinute.date(from: s)! }

    @Test func meetingReminder() {
        let f = CalendarFile(generated_at: nil, days: [.init(date: "2026-11-20", note: nil, events: [
            .init(time: "10:00", title: "Daily", project: nil), .init(time: "11:00", title: "Weekly Acme", project: nil, people: ["Марта"])])])
        let s: [String: SettingValue] = ["lead": .string("10 хв")]
        #expect(BuiltinReminders.meeting(now: date("2026-11-20T10:45"), calendar: f, settings: s, told: []) == nil)
        let r = BuiltinReminders.meeting(now: date("2026-11-20T10:51"), calendar: f, settings: s, told: [])
        #expect(r?.title == "Weekly Acme" && r?.minutes == 9 && r?.notifyTitle == "через 9 хв: Weekly Acme")
        #expect(BuiltinReminders.meeting(now: date("2026-11-20T10:51"), calendar: f, settings: s, told: [r!.key]) == nil)
        // дейлік — у «Не готувати» за замовчуванням
        #expect(BuiltinReminders.meeting(now: date("2026-11-20T09:55"), calendar: f, settings: s, told: []) == nil)
        #expect(BuiltinReminders.meeting(now: date("2026-11-20T10:55"), calendar: f, settings: ["notify": .bool(false)], told: []) == nil)
    }

    @Test func weekReminder() {
        let fri = date("2026-11-20T16:05"), early = date("2026-11-20T15:00")
        #expect(BuiltinReminders.week(now: early, settings: [:], last: nil, draftExists: { _ in false }) == nil)
        #expect(BuiltinReminders.week(now: fri, settings: [:], last: nil, draftExists: { _ in false }) == "2026-W47")
        #expect(BuiltinReminders.week(now: fri, settings: [:], last: "2026-W47", draftExists: { _ in false }) == nil)
        #expect(BuiltinReminders.week(now: fri, settings: [:], last: nil, draftExists: { _ in true }) == nil)
        #expect(BuiltinReminders.week(now: date("2026-11-23T09:10"), settings: ["day": .string("пн 9:00")], last: nil, draftExists: { _ in false }) == "2026-W47")
    }

    @Test func upgradePristineOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bm-\(UUID().uuidString)")
        let dir = root.appendingPathComponent(".lebase/modules/week")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let b = try #require(BuiltinModules.of("week"))
        // 0.8.0 без штампа, версія 1 — оновлюємо; settings.json лишається
        try #"{"id":"week","name":"Тиждень","version":1,"apiVersion":1,"origin":"template","placement":{"tab":true},"reads":[],"writes":[]}"#.write(to: dir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        try #"{"tone":"для звіту"}"#.write(to: dir.appendingPathComponent("settings.json"), atomically: true, encoding: .utf8)
        #expect(try b.upgradeIfPristine(lebase: root) == 1)
        #expect(try String(contentsOf: dir.appendingPathComponent("settings.json"), encoding: .utf8).contains("для звіту"))
        #expect(try String(contentsOf: dir.appendingPathComponent(".builtin"), encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) == "\(b.version)")
        #expect(try b.upgradeIfPristine(lebase: root) == nil)   // уже свіжий
        // агент змінив (версія піднялась, штамп старий) — не чіпаємо
        try "1\n".write(to: dir.appendingPathComponent(".builtin"), atomically: true, encoding: .utf8)
        try #"{"id":"week","name":"Тиждень","version":1,"apiVersion":1,"origin":"template","placement":{"tab":true},"reads":[],"writes":[]}"#.replacingOccurrences(of: "\"version\":1", with: "\"version\":0").write(to: dir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        #expect(try b.upgradeIfPristine(lebase: root) == nil)
        try? FileManager.default.removeItem(at: root)
    }

    @Test func jiraFailedAndPeople() throws {
        let d = JiraSnapshot.data(site: "x", jql: "q", rows: [["key": "A-1"]], now: date("2026-11-20T09:00"))
        let m = try #require(JiraSnapshot.markFailed(d, error: "HTTP 502", now: date("2026-11-20T10:00")))
        let o = try #require(JSONSerialization.jsonObject(with: m) as? [String: Any])
        #expect(o["failed_at"] as? String == "2026-11-20T10:00" && o["fetched_at"] as? String == "2026-11-20T09:00" && (o["issues"] as? [Any])?.count == 1)
        #expect(MacCalendar.person(name: "Марта Л.", url: "mailto:m@x.com", isRoom: false) == "Марта Л.")
        #expect(MacCalendar.person(name: nil, url: "mailto:igor@acme.com", isRoom: false) == "igor@acme.com")
        #expect(MacCalendar.person(name: "Room 5", url: nil, isRoom: true) == nil)
        let j = ModuleCalendar.json(CalendarFile(generated_at: nil, days: [.init(date: "2026-11-20", note: nil, events: [.init(time: "11:00", title: "A", project: nil, people: ["Марта"])])]))
        let ev = ((j["days"] as? [[String: Any]])?.first?["events"] as? [[String: Any]])?.first
        #expect(ev?["people"] as? [String] == ["Марта"])
    }
}

@Suite struct SkillDraftTests {
    @Test func textDiff() {
        let old = (1...20).map { "рядок \($0)" }.joined(separator: "\n")
        var lines = (1...20).map { "рядок \($0)" }
        lines[9] = "рядок 10 — змінено"; lines.insert("новий", at: 15)
        let d = TextDiff.make(old: old, new: lines.joined(separator: "\n"))
        #expect(d.added == 2 && d.removed == 1 && d.stat == "+2 −1")
        #expect(d.text.contains("-рядок 10") && d.text.contains("+рядок 10 — змінено") && d.text.contains("+новий"))
        #expect(d.text.hasPrefix("@@ …") && d.text.contains("без змін"))
        #expect(TextDiff.make(old: "a", new: "a").isEmpty)
    }

    @Test func draftPrompts() {
        let e = ZvodkaSkillPrompts.editDraft("Slack до 19:00")
        #expect(e.hasPrefix(ZvodkaSkillPrompts.marker) && e.contains(ZvodkaSkill.draftPath) && e.contains("Slack до 19:00"))
        #expect(AgentConnectors.scope(for: .custom(prompt: e), collect: [], moduleSources: nil) == .none)
        #expect(ZvodkaSkillPrompts.adaptDraft().contains("based_on: \(ZvodkaSkill.version)"))
        #expect(ZvodkaSkill.draftPath.hasPrefix(".lebase/runs/"))   // поза git — без автокоміту
    }
}

@Suite struct DrawnSettingsTests {
    @Test func toolAnnotations() {
        #expect(McpProbe.writes(name: "create_x", readOnly: true, destructive: nil) == false)
        #expect(McpProbe.writes(name: "list_x", readOnly: nil, destructive: true) == true)
        #expect(McpProbe.writes(name: "list_x", readOnly: false, destructive: nil) == true)
        #expect(McpProbe.writes(name: "list_x", readOnly: nil, destructive: nil) == false)
        #expect(McpProbe.writes(name: "frobnicate", readOnly: nil, destructive: nil) == true)   // сумнівне — «пише»
        let out = #"{"jsonrpc":"2.0","id":2,"result":{"tools":[{"name":"wipe","annotations":{"readOnlyHint":true}},{"name":"list_deals"},{"name":"search"}]}}"#
        let t = McpProbe.parseTools(out) ?? []
        #expect(t.first?.writes == false)
        #expect(t.filter(McpProbe.defaultTake).map(\.name) == ["wipe", "list_deals"])
    }

    @Test func skipToolsConfig() throws {
        var b = LebaseConfig.SourceBinding(name: "my-crm", role: "tasks", custom: true)
        b.skipTools = ["search"]
        let json = String(decoding: try JSONEncoder().encode(b), as: UTF8.self)
        #expect(json.contains("\"skip_tools\":[\"search\"]"))
        #expect(AgentConnectors.skippedTools([b]) == ["mcp__my-crm__search"])
        let back = try JSONDecoder().decode(LebaseConfig.SourceBinding.self, from: Data(json.utf8))
        #expect(back == b)
    }

    @Test func doubleInterval() {
        var r = RightCommandTap(trigger: .doubleCommand)
        r.doubleWindow = RightCommandTap.Interval.fast.seconds
        let t0 = Date(timeIntervalSince1970: 0)
        _ = r.flagsChanged(keyCode: 55, mods: [.command], at: t0)
        _ = r.flagsChanged(keyCode: 55, mods: [], at: t0.addingTimeInterval(0.05))
        _ = r.flagsChanged(keyCode: 55, mods: [.command], at: t0.addingTimeInterval(0.2))
        #expect(r.flagsChanged(keyCode: 55, mods: [], at: t0.addingTimeInterval(0.25)) == nil)   // 0,25 > 0,2
        #expect(RightCommandTap.Interval(stored: nil) == .normal)
    }
}

@Suite struct BaseMoveTests {
    func tree() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("bm-\(UUID().uuidString)")
        for i in 0..<120 {
            let u = root.appendingPathComponent("notes/\(i % 3)/n\(i).md")
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "x\(i)".write(to: u, atomically: true, encoding: .utf8)
        }
        try "h".write(to: root.appendingPathComponent(".hidden"), atomically: true, encoding: .utf8)
        return root
    }

    @Test func copyAndCancel() throws {
        let src = try tree()
        let dst = src.deletingLastPathComponent().appendingPathComponent("bm-dst-\(UUID().uuidString)")
        var seen = 0
        #expect(try BaseMove.copy(from: src, to: dst) { d, t in seen = t; return true })
        #expect(seen == 121 && BaseMove.files(in: dst).count == 121)
        let dst2 = src.deletingLastPathComponent().appendingPathComponent("bm-dst2-\(UUID().uuidString)")
        #expect(try BaseMove.copy(from: src, to: dst2) { d, _ in d < 30 } == false)
        #expect(!FileManager.default.fileExists(atPath: dst2.path))   // скасовано — копію прибрано
        #expect(BaseMove.files(in: src).count == 121)                    // оригінал цілий
        #expect(BaseMove.sameVolume(src, dst))
        var counts: [Int] = []
        _ = BaseIndex.scan(root: src, privatePaths: [], progress: { counts.append($0) })
        #expect(counts == [50, 100])
        for u in [src, dst] { try? FileManager.default.removeItem(at: u) }
    }
}

@Suite struct ZvodkaModelTests {
    @Test func zvodkaModelRoute() {
        #expect(AgentModelRoute.model(for: .zvodka, setting: "", lightJobs: true) == "opus")
        #expect(AgentModelRoute.model(for: .zvodka, setting: "fable", lightJobs: true, zvodka: "agent") == "fable")
        #expect(AgentModelRoute.model(for: .zvodka, setting: "", lightJobs: true, zvodka: "sonnet") == "sonnet")
        #expect(AgentModelRoute.model(for: .priority, setting: "fable", lightJobs: true, zvodka: "sonnet") == "sonnet")   // легка — як було
        #expect(AgentModelRoute.model(for: .custom(prompt: "x"), setting: "fable", lightJobs: true) == "fable")
    }
}

@Suite struct CalendarExtrasTests {
    @Test func callLinkAndAbout() {
        #expect(MacCalendar.callLink(url: "https://meet.google.com/abc-defg-hij", location: nil, notes: nil) == "https://meet.google.com/abc-defg-hij")
        #expect(MacCalendar.callLink(url: nil, location: "Zoom: https://acme.zoom.us/j/123?pwd=x", notes: nil) == "https://acme.zoom.us/j/123?pwd=x")
        #expect(MacCalendar.callLink(url: nil, location: "Офіс, 3 поверх", notes: "Порядок: https://docs.example.com/x") == nil)
        #expect(MacCalendar.about("Обговорити реліз 2.4\n\nhttps://meet.google.com/abc\n") == "Обговорити реліз 2.4")
        #expect(MacCalendar.about("  \n") == nil)
        let j = ModuleCalendar.json(CalendarFile(generated_at: nil, days: [.init(date: "2026-11-21", note: nil, events: [
            .init(time: "11:00", title: "A", project: nil, link: "https://zoom.us/j/1", about: "реліз")])]))
        let ev = ((j["days"] as? [[String: Any]])?.first?["events"] as? [[String: Any]])?.first
        #expect(ev?["link"] as? String == "https://zoom.us/j/1" && ev?["about"] as? String == "реліз")
    }
}

@Suite struct CalendarDetailsTests {
    @Test func detailsOff() {
        let cal = MacCalendar.CalendarInfo(title: "Робота", account: "x", kind: .regular)
        var e = MacCalendar.Event(uid: "1", title: "Sync", start: Date(), end: Date().addingTimeInterval(3600), allDay: false,
                                  calendarKey: cal.key, mine: true, hasAttendees: true, people: ["Марта"])
        e.link = "https://zoom.us/j/1"; e.about = "реліз"
        var cfg = MacCalendar.Config()
        let on = MacCalendar.file(events: [e], calendars: [cal], config: cfg, now: Date()).days.first?.events.first
        #expect(on?.people == ["Марта"] && on?.link != nil && on?.about == "реліз")
        cfg.details = false
        let off = MacCalendar.file(events: [e], calendars: [cal], config: cfg, now: Date()).days.first?.events.first
        #expect(off?.people == nil && off?.link == nil && off?.about == nil && off?.title == "Sync")
    }
}

@Suite struct ClosedTailsMetricTests {
    @Test func closedWithAgent() {
        let doc = TasksDocument(text: """
        ## Робота

        - [ ] Відкрите (20.11, аппка)

        ## Закрито

        - [x] 2026-11-18 — Відповісти Андрію (17.11, Slack) <!-- t:2026-11-17-andrii --> (галочка в аппці 10:00)
        - [x] 2026-11-19 — Рахунок (15.11, Gmail) — AI 18.11: чернетка готова (галочка в аппці 11:00)
        - [x] 2026-11-20 — Сам зробив (16.11, аппка) (галочка в аппці 12:00)
        - [x] 2026-11-10 — Старе <!-- t:x --> (галочка в аппці 12:00)
        """)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let monday = cal.date(from: DateComponents(year: 2026, month: 11, day: 16))!
        let c = UsageShare.closedTails(doc, weekStart: monday, calendar: cal)
        #expect(c.all == 3 && c.withAgent == 2)
    }
}

@Suite struct BaseSnapshotTests {
    @Test func readsBaseOffMain() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("snap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("projects/acme"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".lebase"), withIntermediateDirectories: true)
        try "## Acme / AC\n\n- [ ] Рахунок (20.11, аппка)\n".write(to: root.appendingPathComponent("tasks.md"), atomically: true, encoding: .utf8)
        try "## Зараз у фокусі\n\n- Реліз\n".write(to: root.appendingPathComponent("index.md"), atomically: true, encoding: .utf8)
        try #"{"spheres": [{"code": "acme", "title": "Acme"}]}"#.write(to: root.appendingPathComponent(".lebase/config.json"), atomically: true, encoding: .utf8)
        let base = Lebase(root: root)
        let s = await Task.detached { BaseSnapshot.read(base) }.value
        #expect(s.tasks?.openItems.count == 1 && s.tasksError == nil)
        #expect(s.focus == ["Реліз"])
        #expect(s.projectDirs == [ProjectCode("acme")] && !s.hasJiraDump)
        try? FileManager.default.removeItem(at: root)
        let missing = BaseSnapshot.read(Lebase(root: root))
        #expect(missing.tasks == nil && missing.tasksError != nil)
    }
}

@Suite struct SphereRetagTests {
    @Test func retagFrontmatterOnly() {
        let m = "---\ndate: 2026-11-20\nproject: PD\npeople: [Ігор]\n---\n\n## Суть\nproject: pd лишається в тексті\n"
        let r = SphereRetag.retag(m, from: ["pd", "Shop"], to: "shop")
        #expect(r == "---\ndate: 2026-11-20\nproject: shop\npeople: [Ігор]\n---\n\n## Суть\nproject: pd лишається в тексті\n")
        #expect(SphereRetag.retag("---\nproject: \"Shop\"\n---\n", from: ["pd", "Shop"], to: "shop") == "---\nproject: shop\n---\n")
        #expect(SphereRetag.retag("---\nproject: work\n---\n", from: ["pd"], to: "shop") == nil)
        #expect(SphereRetag.retag("без frontmatter\nproject: pd\n", from: ["pd"], to: "shop") == nil)
    }
}

@Suite(.serialized) struct LebaseFormatTests {
    @Test func newerBaseIsReadOnly() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("fmt-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        // Старий конфіг без поля — при збереженні отримує поточний формат.
        try LebaseConfig().save(lebase: root)
        #expect(LebaseConfig.load(lebase: root).formatVersion == LebaseFormat.current)
        #expect(!LebaseFormat.isNewer(nil) && !LebaseFormat.isNewer(1) && LebaseFormat.isNewer(2))
        // Новіша база: блокер у перевірці, запис відмовляє.
        var f = HealthFacts(); f.formatVersion = 2
        #expect(HealthCheck.evaluate(f).contains { $0.id == "format" && $0.level == .error && $0.fix == .updateApp })
        // Глобальний прапорець тут не вмикаємо — тести йдуть паралельно; перевірка запису — з явним прапорцем.
        #expect(throws: LebaseFormatError.self) { try LebaseFormat.guardWritable(true) }
        #expect(throws: Never.self) { try LebaseFormat.guardWritable(false) }
    }
}

@Suite struct TodayGridMigrationTests {
    @Test func oldTwoColumnLayoutMigrates() throws {
        let old = #"{"blocks":[{"id":"tails","size":"L","hidden":false},{"id":"focus","size":"L","hidden":false},{"id":"agent","size":"M","hidden":false},{"id":"calendar","size":"S","hidden":false}],"greeting":true,"composer":true}"#
        let l = try JSONDecoder().decode(TodayLayout.self, from: Data(old.utf8))
        #expect(l.grid == TodayLayout.gridVersion)
        #expect(l.blocks.map(\.size) == ["M", "M", "S", "S"])
        // Нова — без міграції (розміри вже в клітинках).
        var n = TodayLayout(); n.blocks[0].size = "L"
        let again = try JSONDecoder().decode(TodayLayout.self, from: JSONEncoder().encode(n))
        #expect(again.blocks[0].size == "L" && again.grid == TodayLayout.gridVersion)
        #expect(TodayLayout().blocks.first { $0.id == "tails" }?.size == "M" && TodayLayout().blocks.first { $0.id == "agent" }?.size == "S")
    }
}

@Suite struct ExternalIrreversibleTests {
    @Test func irreversibleByVerb() {
        #expect(ExternalAction(service: "Slack", text: "x").irreversible)
        #expect(ExternalAction(service: "Jira", text: "x", verb: "змінити").irreversible)
        #expect(!ExternalAction(service: "Пошта", text: "x", verb: "створити чернетку").irreversible)
        #expect(!ExternalAction(service: "Slack", text: "\u{1F44D}", verb: "поставити реакцію").irreversible)
    }
}

@Suite struct JiraHistoryTests {
    @Test func statusSinceFromChangelog() throws {
        let issue: [String: Any] = ["key": "WEB-1", "fields": ["summary": "x", "status": ["name": "Review"], "created": "2026-11-01T10:00:00.000+0200"],
            "changelog": ["histories": [
                ["created": "2026-11-05T09:00:00.000+0200", "items": [["field": "status", "fromString": "To Do", "toString": "In Progress"]]],
                ["created": "2026-11-12T09:00:00.000+0200", "items": [["field": "assignee"], ["field": "status", "fromString": "In Progress", "toString": "Review"]]],
            ]]]
        let r = JiraClient.flatten(issue, site: "a.atlassian.net", comments: false, history: true)
        #expect(r["status_since"] as? String == "2026-11-12")
        #expect((r["transitions"] as? [[String: String]])?.count == 2)
        let d = try JSONSerialization.data(withJSONObject: r)
        var i = try JSONDecoder().decode(JiraIssue.self, from: d)
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 21, hour: 12))!
        #expect(i.daysInStatus(now: now, calendar: cal) == 9)
        i.statusSince = ""
        #expect(i.daysInStatus(now: now, calendar: cal) == nil)
        #expect(JiraClient.flatten(issue, site: "a", comments: false)["status_since"] == nil)   // без опції — як було
    }
}

@Suite struct TailsOffTests {
    @Test func findingsBecomeInboxNotes() throws {
        let json = #"{"id":"m1","kind":"update","title":"Новина по релізу","task":"Реліз 2.4","comment":"дата — пт","quote":"реліз у пт","source":"Slack #releases","status":"proposed"}"#
        let f = try JSONDecoder().decode(ZvodkaFinding.self, from: Data(json.utf8))
        #expect(f.inboxNoteWhenTailsOff.hasPrefix("До «Реліз 2.4»: дата — пт"))
        #expect(f.inboxNoteWhenTailsOff.contains("«реліз у пт»"))
    }

    @Test func zvodkaArgAndConstitution() {
        #expect(ZvodkaSkill.command(ownSkill: false, mode: "auto", trigger: "розклад", tailsOff: true).hasSuffix(" хвости=вимкнено"))
        #expect(!ZvodkaSkill.command(ownSkill: false, mode: "auto", trigger: "розклад").contains("хвости"))
        #expect(ZvodkaSkill.text.contains("хвости=вимкнено"))
        let on = AgentConstitution.text(for: .custom(prompt: "x"), privatePaths: [], tailsOff: false)
        let off = AgentConstitution.text(for: .custom(prompt: "x"), privatePaths: [], tailsOff: true)
        #expect(on.contains("```task") && !off.contains("```task") && off.contains("Хвости вимкнено"))
    }
}

@Suite struct ModuleRenderChecksTests {
    func manifest() throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id": "words", "name": "Слова", "version": 1, "apiVersion": 1, "placement": {"tab": true}, "panel": "panel.html", "reads": ["words/**"], "writes": ["words/**"]}"#.utf8))
    }

    @Test func panelThatIgnoresDataFails() throws {
        let m = try manifest()
        let data = [ModuleInstallCheck.DataFile(path: "words/list.md", records: 12)]
        let bad = ModuleInstallCheck.report(manifest: m, issues: [], shots: 5, data: data, expectsData: true, readsData: false)
        #expect(bad.failures.contains { $0.contains("не показує даних") })
        let ok = ModuleInstallCheck.report(manifest: m, issues: [], shots: 5, data: data, expectsData: true, readsData: true)
        #expect(!ok.failures.contains { $0.contains("не показує даних") })
        // Даних немає — порівняння нічого не каже.
        let empty = ModuleInstallCheck.report(manifest: m, issues: [], shots: 5, data: [], expectsData: false, readsData: false)
        #expect(!empty.failures.contains { $0.contains("не показує даних") })
    }

    @Test func importRenderLine() {
        #expect(ModuleImportReview.renderLine(shots: nil, planned: 1).text == ModuleImportReview.renderPending)
        #expect(ModuleImportReview.renderLine(shots: 0, planned: 2).level == .warn)
        #expect(ModuleImportReview.renderLine(shots: 3, planned: 2).level == .ok)
        #expect(ModuleImportReview.renderLine(shots: 0, planned: 0).level == .ok)
    }
}

@Suite struct FileVersionDiffTests {
    @Test func parsesHunksOnly() {
        let out = """
        diff --git a/tasks.md b/tasks.md
        index 1..2 100644
        --- a/tasks.md
        +++ b/tasks.md
        @@ -3,3 +3,3 @@ ## Фриланс
         ## Фриланс
        -- [ ] Рахунок Acme
        +- [ ] Рахунок Acme — договір № 118
         - [ ] Правки
        """
        let r = FileVersionDiff.parse(out)
        #expect(r.added == 1 && r.removed == 1)
        #expect(r.lines.map(\.kind) == [.context, .removed, .added, .context])
        #expect(r.lines[2].text == "- [ ] Рахунок Acme — договір № 118")
    }
}

@Suite struct ZvodkaNoSourcesHealthTests {
    @Test func warnsOnlyWithSchedule() {
        var f = HealthFacts()
        f.zvodkaSourcesEmpty = true
        #expect(!HealthCheck.evaluate(f).contains { $0.id == "zvodka-sources" })
        f.scheduleEnabled = true
        let it = HealthCheck.evaluate(f).first { $0.id == "zvodka-sources" }
        #expect(it?.level == .warning && it?.fix == .zvodkaSources)
        f.zvodkaSourcesEmpty = nil
        #expect(!HealthCheck.evaluate(f).contains { $0.id == "zvodka-sources" })
    }

    @Test func meetingNowIndex() {
        let ev = ["09:30", "11:00", "14:00"].map { CalendarFile.Event(time: $0, title: $0, project: nil) }
        var c = DateComponents(); c.year = 2026; c.month = 11; c.day = 21; c.hour = 11; c.minute = 20
        let at = Calendar.local.date(from: c)!
        #expect(MacCalendar.nowIndex(ev, at: at) == 1)
        #expect(MacCalendar.isPast(ev[0], at: at))
        c.hour = 12; c.minute = 30
        #expect(MacCalendar.nowIndex(ev, at: Calendar.local.date(from: c)!) == nil)
    }

    @Test func sidebarDotQuietWhenOk() {
        #expect(ModuleSyncState(ok: true).sidebarDot == nil)
        #expect(ModuleSyncState(ok: false).sidebarDot == .error)
        #expect(ModuleSyncState(ok: true, stale: true).sidebarDot == .stale)
        #expect(ModuleSyncState(running: true).sidebarDot == .running)
    }
}

@Suite struct SixFixesTests {
    @Test func moduleSphereTag() {
        #expect(ModuleChat.sphereTag("курс валют #Work, щодня", spheres: ["work", "home"]) == "work")
        #expect(ModuleChat.sphereTag("курс валют #нема", spheres: ["work"]) == nil)
        #expect(ModuleChat.sphereTag("без тегу", spheres: ["work"]) == nil)
    }

    @Test func sphereFromWordsRoutes() {
        let text = ##"{"spheres": [{"title": "Університет", "kind": "study", "about": "КПІ"}], "sources": ["gmail"], "routes": {"slack": ["#kpi-dev", " "], "чужий": ["x"]}}"##
        let s = SphereFromWords.parse(text, known: ["gmail", "slack"])
        #expect(s?.routes == ["slack": ["#kpi-dev"]])
        #expect(s?.sources == ["gmail", "slack"])
    }

    @Test func draftAddSphereWritesRoutes() {
        var d = OnboardingDraft()
        d.sources = [.init(name: "slack", role: "чати")]
        let code = d.addSphere(title: "Університет", kind: "study", color: "#fff", about: nil, sources: ["slack"], focus: false,
                               routes: ["slack": ["#kpi-dev"]])
        #expect(d.sources[0].routes?.first?.match == "#kpi-dev")
        #expect(d.sources[0].routes?.first?.sphere == code)
        d.sources[0].addRoutes(["#KPI-dev"], sphere: "x")
        #expect(d.sources[0].routes?.count == 1)
    }
}

@Suite struct LeanPluginsTests {
    @Test func keepsMcpPluginsOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lean-\(UUID().uuidString)")
        let a = dir.appendingPathComponent("cache/a"), b = dir.appendingPathComponent("cache/b")
        try FileManager.default.createDirectory(at: a.appendingPathComponent(".claude-plugin"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: b, withIntermediateDirectories: true)
        try Data(#"{"name":"a","mcpServers":{"x":{}}}"#.utf8).write(to: a.appendingPathComponent(".claude-plugin/plugin.json"))
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("plugins"), withIntermediateDirectories: true)
        let inst = #"{"plugins":{"a@m":[{"installPath":"\#(a.path)"}],"b@m":[{"installPath":"\#(b.path)"}]}}"#
        try Data(inst.utf8).write(to: dir.appendingPathComponent("plugins/installed_plugins.json"))
        let mcp = AgentTrim.pluginsWithMcp(in: dir.path)
        #expect(mcp == ["a@m"])
        let off = AgentTrim.pluginsOffLean(settings: Data(#"{"enabledPlugins":{"a@m":true,"b@m":true,"c@m":false}}"#.utf8), synced: ["s"], withMcp: mcp)
        #expect(off == ["b@m", "s@synced"])
        #expect(AgentTrim.isLean(.zvodka))
        #expect(!AgentTrim.isLean(.custom(prompt: "будь-що")) && AgentTrim.isLean(.priority))
    }
}

@Suite struct ExistingStudyTests {
    @Test func parseAndDeny() {
        let out = "Ось що бачу:\nЗадачі: todo.md, 38 відкритих; ще 214 чекбоксів у мітах\nЛюди: people/\nПорада: лишити як є\n"
        #expect(ExistingStudy.parse(out) == "Задачі: todo.md, 38 відкритих; ще 214 чекбоксів у мітах\nЛюди: people/\nПорада: лишити як є")
        #expect(ExistingStudy.parse("  \n") == nil)
        let deny = ExistingStudy.denyRules(secrets: ["a/.env", "b.txt"], root: "/Users/x/notes") { $0 == "b.txt" ? "keep" : "private" }
        #expect(deny == ["Read(//Users/x/notes/a/.env)"])
        #expect(ExistingStudy.note(nil).isEmpty)
    }
}

@Suite struct GitHubDeviceTests {
    @Test func parsesFlow() {
        let c = GitHubDevice.parseCode(Data(#"{"device_code":"d","user_code":"AB12-CD34","verification_uri":"https://github.com/login/device","expires_in":899,"interval":5}"#.utf8))
        #expect(c?.userCode == "AB12-CD34" && c?.interval == 5)
        #expect(GitHubDevice.parsePoll(Data(#"{"error":"authorization_pending"}"#.utf8)) == .pending)
        #expect(GitHubDevice.parsePoll(Data(#"{"error":"slow_down","interval":10}"#.utf8)) == .slowDown(10))
        #expect(GitHubDevice.parsePoll(Data(#"{"access_token":"gho_x","token_type":"bearer"}"#.utf8)) == .token("gho_x"))
        #expect(GitHubDevice.parsePoll(Data(#"{"error":"access_denied"}"#.utf8)) == .denied)
        let created = GitHubDevice.parseCreated(Data(#"{"message":"Repository creation failed.","errors":[{"message":"name already exists on this account"}]}"#.utf8))
        #expect(created.repo == nil && created.error?.contains("already exists") == true)
        #expect(GitHubDevice.parseRepos(Data(#"[{"full_name":"me/notes"}]"#.utf8)) == ["me/notes"])
        let body = String(data: GitHubDevice.codeRequest(clientId: "abc").httpBody ?? Data(), encoding: .utf8)
        #expect(body == "client_id=abc&scope=repo")
    }

    @Test func gitEnvOnlyWithToken() {
        #expect(GitHubAuth.env(token: nil).isEmpty)
        let e = GitHubAuth.env(token: "t")
        #expect(e["GIT_CONFIG_COUNT"] == "2" && e["GIT_CONFIG_VALUE_0"] == "" && e["LEBASE_GITHUB_TOKEN"] == "t")
        #expect(e["GIT_CONFIG_VALUE_1"]?.contains("t") == true && e["GIT_CONFIG_VALUE_1"]?.contains("$LEBASE_GITHUB_TOKEN") == true)
    }

    @Test func helperAnswersGitCredentialGet() throws {
        // Справжній git: helper з оточення віддає токен для github.com і не лишає нічого в конфігу.
        let e = GitHubAuth.env(token: "tok123")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        p.arguments = ["git", "credential", "fill"]
        p.environment = ProcessInfo.processInfo.environment.merging(e) { $1 }.merging(["GIT_TERMINAL_PROMPT": "0"]) { $1 }
        let inp = Pipe(), out = Pipe()
        p.standardInput = inp; p.standardOutput = out; p.standardError = Pipe()
        try p.run()
        inp.fileHandleForWriting.write(Data("protocol=https\nhost=github.com\n\n".utf8)); try inp.fileHandleForWriting.close()
        let o = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        p.waitUntilExit()
        #expect(o.contains("password=tok123") && o.contains("username=x-access-token"))
    }
}

@Suite struct ModuleBaseAPITests {
    func manifest(_ extra: String) throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id":"m","name":"M","version":1,"apiVersion":1,"placement":{"tab":true},"panel":"panel.html","reads":[],"writes":[]\#(extra)}"#.utf8))
    }

    @Test func rightsAndProblems() throws {
        let m = try manifest(#","base":["tasks:read","tasks:write"],"agentState":true"#)
        #expect(ModuleBaseAPI.allows(m, "tasks:read") && !ModuleBaseAPI.allows(m, "search"))
        #expect(m.problems(folder: "m").contains { $0.contains("tasks:write") })
        #expect(ModuleBaseAPI.describe(m) == ["читає задачі", "бачить, що робить агент і Збір (без змісту розмов)"])
        #expect(ModuleBaseAPI.describe(try manifest("")).isEmpty)
    }

    @Test func tasksFilter() {
        let doc = TasksDocument(text: Fixtures.tasks)
        let open = ModuleBaseAPI.tasks(doc, sphere: nil, status: nil, due: nil)
        #expect(!open.isEmpty && open.allSatisfy { ($0["done"] as? Bool) == false })
        let closed = ModuleBaseAPI.tasks(doc, sphere: nil, status: "closed", due: nil)
        #expect(closed.allSatisfy { ($0["done"] as? Bool) == true })
        #expect(ModuleBaseAPI.tasks(nil, sphere: nil, status: nil, due: nil).isEmpty)
    }

    @Test func proposalAndSteps() {
        #expect(ModuleBaseAPI.proposal(["text": "  купити\nхліб ", "sphere": "home"])?.text == "купити хліб")
        #expect(ModuleBaseAPI.proposal(["text": ""]) == nil)
        #expect(ModuleBaseAPI.proposal(["text": String(repeating: "а", count: 301)]) == nil)
        #expect(ModuleBaseAPI.stepName("⏺ Read tasks.md") == "Read")
        #expect(ModuleBaseAPI.state(.question) == "asks")
    }

    @Test func searchSkipsPrivateAndFilters() {
        let hits = [BaseSearchHit(path: "tasks.md", line: 1, snippet: "a", group: ""), BaseSearchHit(path: "me/med/x.md", line: 1, snippet: "b", group: ""),
                    BaseSearchHit(path: "projects/home/n.md", line: 2, snippet: "c", group: "")]
        #expect(ModuleBaseAPI.search(hits, type: nil, sphere: nil).count == 2)
        #expect(ModuleBaseAPI.search(hits, type: "tasks", sphere: nil).count == 1)
        #expect(ModuleBaseAPI.search(hits, type: nil, sphere: "home").count == 1)
    }
}

@Suite struct ExistingHiddenSecretsTests {
    @Test func dotEnvIsSecretGitIgnored() throws {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("hid-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d.appendingPathComponent(".git"), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: d.appendingPathComponent(".git/password.txt"))
        try Data("A=1".utf8).write(to: d.appendingPathComponent(".env"))
        try Data("x".utf8).write(to: d.appendingPathComponent(".DS_Store"))
        try Data("# n\n".utf8).write(to: d.appendingPathComponent("a.md"))
        let r = ExistingNotes.analyze(d)
        #expect(r.secrets == [".env"])
        #expect(r.notes == 1)
    }
}

@Suite struct SecretEntropyTests {
    @Test func catchesRandomKeysNotHashes() {
        #expect(ExistingNotes.highEntropy("staging: q8Zr3kLp9WvX2mNb7Tc4Yh6Jd1Fs5Ga0Qe"))
        #expect(!ExistingNotes.highEntropy("коміт 3e81c0a9f2b4d6e8a1c3e5f7b9d1f3a5c7e9b1d3 зроблено"))   // hex-хеш
        #expect(!ExistingNotes.highEntropy("див. https://example.com/aB3dE5fG7hJ9kL1mN3pQ5rS7tU9vW1xY3z"))
        #expect(!ExistingNotes.highEntropy("Звичайний текст нотатки без ключів, навіть довгий-довгий-рядок"))
        #expect(!ExistingNotes.highEntropy("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaA1"))
    }

    @Test func githubTokenWithUnderscore() {
        let t = "мій токен ghp_" + "abcdEFGHijklMNOPqrstUVWX12"
        #expect(ExistingNotes.secretContent.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil)
    }

    @Test func protectedFolders() {
        #expect(OnboardingDraft.protectedFolder("/Users/x/Documents/notes", home: "/Users/x") == "Документи")
        #expect(OnboardingDraft.protectedFolder("/Users/x/lebase", home: "/Users/x") == nil)
        #expect(OnboardingDraft.protectedFolder("/Users/x/Desktop", home: "/Users/x") == "Робочий стіл")
    }
}
