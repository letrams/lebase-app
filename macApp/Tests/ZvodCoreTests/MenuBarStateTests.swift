import Foundation
import Testing
@testable import ZvodCore

@Suite struct MenuBarStateTests {
    @Test func priorityOrder() {
        let all = MenuDot.Facts(error: true, attention: true, limited: true, running: true, online: false, agentAvailable: false, focus: true)
        #expect(MenuDot.resolve(all) == .error)
        var f = all; f.error = false
        // MAIN-04b: без Claude Code — червона крапка, вище за «питає».
        #expect(MenuDot.resolve(f) == .noAgent)
        f.agentAvailable = true
        #expect(MenuDot.resolve(f) == .attention)
        f.attention = false
        #expect(MenuDot.resolve(f) == .paused)
        f.limited = false
        #expect(MenuDot.resolve(f) == .running)
        f.running = false
        #expect(MenuDot.resolve(f) == .offline)
        f.online = true
        #expect(MenuDot.resolve(f) == .focus)
        f.focus = false
        #expect(MenuDot.resolve(f) == .idle)
    }

    @Test func offlineIsRingNotPause() {
        let d = MenuDot.resolve(.init(online: false))
        #expect(d == .offline)
        #expect(d.isRing)
        #expect(!MenuDot.noAgent.isRing)
        #expect(MenuDot.noAgent.isError)
        #expect(!MenuDot.paused.isRing)
    }

    @Test func pausedTooltip() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 12, minute: 10))!
        let at15 = cal.date(from: DateComponents(year: 2026, month: 11, day: 8, hour: 15, minute: 0))!
        #expect(MenuBarItems.pausedTooltip(.usage(resetsAt: at15), now: now, calendar: cal) == "Агент на паузі до 15:00")
        #expect(MenuBarItems.pausedTooltip(.usage(resetsAt: nil), now: now, calendar: cal) == "Агент на паузі")
        #expect(MenuBarItems.pausedTooltip(.daily(used: 20, limit: 20), now: now, calendar: cal) == "Агент на паузі до завтра")
        let tomorrow = cal.date(byAdding: .day, value: 1, to: at15)!
        #expect(MenuBarItems.pausedTooltip(.usage(resetsAt: tomorrow), now: now, calendar: cal) == "Агент на паузі до завтра, 15:00")
    }

    @Test func inboxBadge() {
        #expect(MenuBarItems.inboxBadge(enabled: false, count: 3) == nil)
        #expect(MenuBarItems.inboxBadge(enabled: true, count: 0) == nil)
        #expect(MenuBarItems.inboxBadge(enabled: true, count: 3) == "3")
        #expect(MenuBarItems.inboxBadge(enabled: true, count: 140) == "99+")
    }

    @Test func openHint() {
        #expect(MenuBarItems.openWindowHint(accessibility: true) == "правий ⌘")
        #expect(MenuBarItems.openWindowHint(accessibility: false) == "⌥⇧L")
    }

    @Test func startsIn() {
        var c = DateComponents(); c.year = 2026; c.month = 11; c.day = 9; c.hour = 10; c.minute = 40
        let now = Calendar.local.date(from: c)!
        #expect(MenuBarItems.startsIn("11:00", now: now) == "за 20 хв")
        #expect(MenuBarItems.startsIn("10:40", now: now) == "зараз")
        #expect(MenuBarItems.startsIn("9:30", now: now) == nil)
        #expect(MenuBarItems.startsIn("13:00", now: now) == nil)
        #expect(MenuBarItems.startsIn(nil, now: now) == nil)
    }

    @Test func noticeCategories() {
        #expect(NoticeCategory.forThread(question: true, committed: nil) == .ask)
        #expect(NoticeCategory.forThread(question: false, committed: "abc123") == .done)
        #expect(NoticeCategory.forThread(question: false, committed: nil) == nil)
        #expect(NoticeCategory.forZvodka(committed: "abc") == .zvodka)
        #expect(NoticeCategory.forZvodka(committed: nil) == nil)
        #expect(NoticeCategory.ask.actions.first?.textInput == true)
        #expect(NoticeCategory.done.actions.map(\.title) == ["Відкрити тред", "Відкотити"])
        #expect(NoticeCategory.zvodka.actions.map(\.title) == ["Відкрити", "Відкотити"])
        #expect(NoticeCategory.push.actions.map(\.id) == ["pull", "open"])
    }

    @Test func noticeResponses() {
        #expect(NoticeCategory.response(category: "ask", action: "reply", thread: "t1", commit: nil, text: "  так ") == .reply(thread: "t1", text: "так"))
        #expect(NoticeCategory.response(category: "ask", action: "reply", thread: "t1", commit: nil, text: "  ") == .openThread("t1"))
        #expect(NoticeCategory.response(category: "done", action: "revert", thread: "t1", commit: "abc", text: nil) == .revert(sha: "abc"))
        #expect(NoticeCategory.response(category: "zvodka", action: "open", thread: nil, commit: "abc", text: nil) == .openDefault)
        #expect(NoticeCategory.response(category: "push", action: "pull", thread: nil, commit: nil, text: nil) == .pull)
        #expect(NoticeCategory.response(category: "push", action: "open", thread: nil, commit: nil, text: nil) == .openHistory)
        // Клік по самому сповіщенню (default action) — тред, якщо є.
        #expect(NoticeCategory.response(category: "", action: "com.apple.UNNotificationDefaultActionIdentifier", thread: "t2", commit: nil, text: nil) == .openThread("t2"))
    }

    @Test func launchWindow() {
        #expect(LaunchWindow.shouldOpen(firstRun: false, loginItem: false, openedByURL: false, windowArg: false))
        #expect(!LaunchWindow.shouldOpen(firstRun: false, loginItem: true, openedByURL: false, windowArg: false))
        #expect(!LaunchWindow.shouldOpen(firstRun: false, loginItem: false, openedByURL: true, windowArg: false))
        #expect(!LaunchWindow.shouldOpen(firstRun: true, loginItem: false, openedByURL: false, windowArg: false))
        #expect(!LaunchWindow.shouldOpen(firstRun: false, loginItem: false, openedByURL: false, windowArg: true))
    }

    @Test func splash() {
        // Готовий знак зі словом стоїть щонайменше секунду, уся вистава — до 3.5 с.
        #expect(SplashPlan.fadeOutAt - (SplashPlan.wordAt + SplashPlan.wordDuration) >= 1)
        #expect(SplashPlan.total <= 3.5)
        #expect(SplashPlan.status(firstRun: true, previous: nil, current: "0.5").0 == "Налаштуємо все за ~5 хвилин")
        let u = SplashPlan.status(firstRun: false, previous: "0.4", current: "0.5")
        #expect(u.0 == "Оновлено до 0.5" && u.1 == "було 0.4")
        #expect(SplashPlan.status(firstRun: false, previous: "0.5", current: "0.5").0 == "Відкриваю базу…")
    }
}
