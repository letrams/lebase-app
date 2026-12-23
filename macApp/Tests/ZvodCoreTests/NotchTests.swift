import Foundation
import Testing
@testable import ZvodCore

@Suite struct NotchTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func modeDefaultsToAsks() {
        #expect(NotchMode(stored: nil) == .asks)
        #expect(NotchMode(stored: "дурня") == .asks)
        #expect(NotchMode(stored: "off") == .off)
        #expect(NotchMode(stored: "all") == .all)
    }

    @Test func priority() {
        let err = NotchFlash(kind: .error, text: "агент: помилка", until: now.addingTimeInterval(2))
        let done = NotchFlash(kind: .done, text: "агент · готово", until: now.addingTimeInterval(2))
        let since = now.addingTimeInterval(-60)
        // питає — над усім
        #expect(NotchLogic.phase(mode: .all, asking: true, flash: err, zvodka: (1, 3), workingSince: since, now: now) == .asks)
        // помилка — над Збором і роботою
        #expect(NotchLogic.phase(mode: .all, asking: false, flash: err, zvodka: (1, 3), workingSince: since, now: now) == .error(err))
        // Збір — над роботою
        #expect(NotchLogic.phase(mode: .all, asking: false, flash: done, zvodka: (1, 3), workingSince: since, now: now) == .zvodka(done: 1, total: 3))
        // робота — над «готово»
        #expect(NotchLogic.phase(mode: .all, asking: false, flash: done, zvodka: nil, workingSince: since, now: now) == .working(since: since))
        #expect(NotchLogic.phase(mode: .all, asking: false, flash: done, zvodka: nil, workingSince: nil, now: now) == .done(done))
        #expect(NotchLogic.phase(mode: .all, asking: false, flash: nil, zvodka: nil, workingSince: nil, now: now) == nil)
    }

    @Test func modes() {
        let since = now.addingTimeInterval(-60)
        #expect(NotchLogic.phase(mode: .off, asking: true, flash: nil, zvodka: nil, workingSince: nil, now: now) == nil)
        #expect(NotchLogic.phase(mode: .asks, asking: true, flash: nil, zvodka: nil, workingSince: nil, now: now) == .asks)
        #expect(NotchLogic.phase(mode: .asks, asking: false, flash: nil, zvodka: (0, 2), workingSince: since, now: now) == nil)
    }

    @Test func expiredFlashIsIgnored() {
        let old = NotchFlash(kind: .error, text: "агент: помилка", until: now.addingTimeInterval(-0.1))
        #expect(NotchLogic.phase(mode: .all, asking: false, flash: old, zvodka: nil, workingSince: nil, now: now) == nil)
    }

    @Test func fullscreenShowsOnlyAsks() {
        #expect(NotchLogic.visible(.asks, fullscreen: true))
        #expect(!NotchLogic.visible(.working(since: now), fullscreen: true))
        #expect(!NotchLogic.visible(.zvodka(done: 1, total: 2), fullscreen: true))
        #expect(NotchLogic.visible(.working(since: now), fullscreen: false))
        #expect(NotchLogic.autoExpands(.asks, fullscreen: false))
        #expect(!NotchLogic.autoExpands(.asks, fullscreen: true))
        #expect(!NotchLogic.autoExpands(.working(since: now), fullscreen: false))
    }

    @Test func flashes() {
        let e = NotchLogic.flash(status: .error, isZvodka: false, newFindings: nil, endedAt: now)
        #expect(e?.kind == .error)
        #expect(e?.text == "агент: помилка")
        #expect(e?.until == now.addingTimeInterval(NotchLogic.flashDuration))

        let z = NotchLogic.flash(status: .success, isZvodka: true, newFindings: 4, endedAt: now)
        #expect(z?.text == "Збір · 4 нових")
        #expect(z?.hasSummary == true)
        #expect(z?.until == now.addingTimeInterval(NotchLogic.summaryDuration))
        #expect(NotchLogic.canExpand(.done(z!)))

        let z0 = NotchLogic.flash(status: .success, isZvodka: true, newFindings: 0, endedAt: now)
        #expect(z0?.hasSummary == false)
        #expect(z0?.until == now.addingTimeInterval(NotchLogic.quietDuration))
        #expect(z0?.text == "Збір · нового немає")
        #expect(z0?.quiet == true)
        #expect(z?.quiet == false)
        #expect(e?.quiet == false)
        #expect(!NotchLogic.canExpand(.done(z0!)))

        #expect(NotchLogic.flash(status: .success, isZvodka: true, newFindings: 1, endedAt: now)?.text == "Збір · 1 нова")
        #expect(NotchLogic.flash(status: .success, isZvodka: true, newFindings: 11, endedAt: now)?.text == "Збір · 11 нових")
        #expect(NotchLogic.flash(status: .stopped, isZvodka: false, newFindings: nil, endedAt: now) == nil)
        #expect(NotchLogic.flash(status: .question, isZvodka: false, newFindings: nil, endedAt: now) == nil)
        #expect(!NotchLogic.canExpand(.working(since: now)))
    }

    @Test func surfaces() {
        #expect(NotchLogic.surface(hasNotch: true, otherNotchApp: false) == .notch)
        #expect(NotchLogic.surface(hasNotch: false, otherNotchApp: false) == .pill)
        #expect(NotchLogic.surface(hasNotch: false, otherNotchApp: true) == .pill)
        #expect(NotchLogic.surface(hasNotch: true, otherNotchApp: true) == .none)
        #expect(NotchLogic.otherNotchApp(runningNames: ["Finder", "NotchNook"]))
        #expect(NotchLogic.otherNotchApp(runningNames: ["Alcove"]))
        #expect(!NotchLogic.otherNotchApp(runningNames: ["Finder", "Lebase"]))
    }

    @Test func clock() {
        #expect(NotchLogic.clock(134) == "2:14")
        #expect(NotchLogic.clock(5) == "0:05")
        #expect(NotchLogic.clock(3725) == "1:02:05")
        #expect(NotchLogic.clock(-3) == "0:00")
        // OUT-10e: крило ширшає раз на годині, не щосекунди.
        #expect(NotchLogic.clockTemplate(3599) == "00:00")
        #expect(NotchLogic.clockTemplate(3600) == "0:00:00")
        #expect(NotchLogic.clockTemplate(3600).count >= NotchLogic.clock(3725).count)
    }

    @Test func zvodkaProgress() {
        let tools = ["mcp__claude_ai_Slack__slack_search_public query from:me", "Read tasks.md",
                     "mcp__granola__list_meetings", "mcp__claude_ai_Slack__slack_read_thread", "Bash ls"]
        #expect(NotchLogic.zvodkaDone(tools: tools, sources: ["claude.ai Slack", "granola", "gmail"]) == 2)
        #expect(NotchLogic.zvodkaDone(tools: tools, sources: ["plugin:slack:slack"]) == 0)
        #expect(NotchLogic.zvodkaDone(tools: ["mcp__plugin_slack_slack__search"], sources: ["plugin:slack:slack"]) == 1)
        #expect(NotchLogic.zvodkaDone(tools: [], sources: ["granola"]) == 0)
        // Папка пройдена, коли агент звернувся до файлу в ній (Read/Grep/Bash), з «~» чи повним шляхом.
        let folders = ["folder:~/Docs/Робота", "folder:/Volumes/Share/notes/"]
        #expect(NotchLogic.zvodkaDone(tools: ["Read /Users/me/Docs/Робота/2026-11.csv"], sources: folders, home: "/Users/me") == 1)
        #expect(NotchLogic.zvodkaDone(tools: ["Grep TODO ~/Docs/Робота/", "Bash ls /Volumes/Share/notes"], sources: folders, home: "/Users/me") == 2)
        #expect(NotchLogic.zvodkaDone(tools: ["Read /Users/me/Docs/Робота-2/x.md"], sources: folders, home: "/Users/me") == 0)
        // Сервер і папка разом; повтор сервера не рахується двічі.
        #expect(NotchLogic.zvodkaDone(tools: ["mcp__granola__list", "mcp__granola__get", "Read /Volumes/Share/notes/a.md"],
                                      sources: ["granola", "gmail"] + folders, home: "/Users/me") == 2)
    }

    @Test func pendingExternal() {
        var t = TaskThread(id: "x", task: "t", project: nil)
        t.messages = [.init(author: .agent, at: now, text: "Готово.\n```external\n{\"service\": \"Slack\", \"target\": \"#dev\", \"text\": \"привіт\"}\n```")]
        #expect(t.pendingExternal?.service == "Slack")
        t.messages.append(.init(author: .me, at: now, text: "Підтверджую"))
        #expect(t.pendingExternal == nil)
    }
}
