import Foundation
import Testing
@testable import ZvodCore

@Suite struct SyncBannerTests {
    func st(ahead: Int = 0, behind: Int = 0, dirty: Int = 0, upstream: Bool = true) -> GitSyncState {
        GitSyncState(ahead: ahead, behind: behind, dirty: dirty, lastCommit: nil, hasUpstream: upstream)
    }

    @Test func sixStates() {
        #expect(SyncBanner.resolve(st(), branch: "main", online: true, pushFailures: 0) == .ok(branch: "main", lastPush: nil))
        #expect(SyncBanner.resolve(st(), branch: "main", online: true, pushFailures: 0).text == "На GitHub · синхронізовано")
        let behind = SyncBanner.resolve(st(behind: 3), branch: "main", online: true, pushFailures: 0)
        #expect(behind.text == "На GitHub новіші зміни (3) — з іншого Mac або телефона" && behind.action == "Підтягнути" && behind.tone == .accent)
        let ahead = SyncBanner.resolve(st(ahead: 2), branch: "main", online: true, pushFailures: 0)
        #expect(ahead.text == "2 збереження ще не на GitHub" && ahead.action == "Відправити" && ahead.mark == "↑")
        let noUp = SyncBanner.resolve(st(ahead: 2, upstream: false), branch: "main", online: true, pushFailures: 0)
        #expect(noUp.text == "GitHub підключено не до кінця — нікуди відправляти" && noUp.action == "Налаштувати…")
        let failed = SyncBanner.resolve(st(ahead: 2), branch: "main", online: true, pushFailures: 1)
        #expect(failed.text == "Не вдалося відправити на GitHub — зміни лежать на цьому Mac (2)" && failed.action == "Підтягнути і відправити" && failed.tone == .error)
        let off = SyncBanner.resolve(st(ahead: 4), branch: "main", online: false, pushFailures: 1)
        #expect(off.text == "Офлайн — 4 збереження на цьому Mac, відправлю, коли буде мережа" && off.action == nil && off.tone == .neutral)
        #expect(SyncBanner.resolve(nil, branch: "main", online: true, pushFailures: 0) == .unknown)
    }

    @Test func retryTimeAndPlural() {
        let at = DateFormats.HHmm.date(from: "10:47")!
        #expect(SyncBanner.ahead(1, retryAt: at).text == "1 збереження ще не на GitHub · спробую о 10:47")
        #expect(SyncBanner.offline(5).text.hasPrefix("Офлайн — 5 збережень"))
    }

    /// ST-01c: шостий варіант банера — чужі незакомічені файли; аппка їх не комітить сама, лише «закомітити».
    @Test func dirtyBanner() {
        let b = SyncBanner.resolve(st(dirty: 2), branch: "main", online: true, pushFailures: 0)
        #expect(b == .dirty(2))
        #expect(b.text == "Є 2 файли не з Lebase — ще не в історії змін")
        #expect(b.mark == "!" && b.tone == .warning)
        #expect(b.action == "Показати" && b.link == "зберегти" && !b.actionPrimary)
        #expect(SyncBanner.dirty(1).text.contains("1 файл не з Lebase"))
        #expect(SyncBanner.dirty(5).text.contains("5 файлів"))
        #expect(SyncBanner.dirtyCommitMessage(2) == "робоча копія: 2 файли не з аппки")
        #expect(SyncBanner.ok(branch: "main", lastPush: nil).link == nil)
    }

    @Test func chipRedAfterTwoFailuresOrWithoutUpstream() {
        #expect(SyncBanner.chip(st(), pushFailures: 0) == nil)
        #expect(SyncBanner.chip(st(behind: 3), pushFailures: 0)! == ("↓ 3 нових", .accent))
        #expect(SyncBanner.chip(st(behind: 1), pushFailures: 0)!.label == "↓ 1 новий")
        #expect(SyncBanner.chip(st(ahead: 2), pushFailures: 0)! == ("↑ 2 не відправлено", .warning))
        // Перша невдала спроба — ще жовтий «не запушено», друга — червоний.
        #expect(SyncBanner.chip(st(ahead: 2), pushFailures: 1)!.label == "↑ 2 не відправлено")
        #expect(SyncBanner.chip(st(ahead: 2), pushFailures: 2)! == ("не відправляється", .error))
        #expect(SyncBanner.chip(st(upstream: false), pushFailures: 0)! == ("не відправляється", .error))
    }
}

@Suite struct NoticeStackTests {
    @Test func severeFirstThenNewestAndDedup() {
        var s = NoticeStack<String>()
        s.push("файл", key: "f", severe: false)
        s.push("push", key: "p", severe: true)
        s.push("файл 2", key: "f2", severe: false)
        #expect(s.ordered.map(\.value) == ["push", "файл 2", "файл"])
        s.push("push знову", key: "p", severe: true)
        #expect(s.entries.count == 3 && s.ordered.first?.value == "push знову")
        let mark = s.lastId
        #expect(s.newest(after: mark) == nil)
        s.push("нова", key: "n", severe: false)
        #expect(s.newest(after: mark)?.value == "нова")
        s.remove(id: s.lastId)
        s.removeAll { $0.key == "p" }
        #expect(s.ordered.map(\.value) == ["файл 2", "файл"])
        #expect(NoticeStack<String>.moreLabel(1) == "ще 1 помилка" && NoticeStack<String>.moreLabel(2) == "ще 2 помилки"
                && NoticeStack<String>.moreLabel(5) == "ще 5 помилок")
    }
}

@Suite struct SourceForeignTests {
    @Test func foreignConnectorConfirmTexts() {
        let n = SourceDisconnect.plan(name: "claude.ai Notion", binding: nil, hasSecret: false)
        #expect(n.origin == "з claude.ai" && n.confirmButton == "Не читати в Lebase")
        #expect(n.foreignLead == "Цей конектор підключено в Claude (claude.ai), не в Lebase.")
        #expect(SourceDisconnect.plan(name: "plugin:productivity:linear", binding: nil, hasSecret: false).origin == "з плагіна")
        let own = SourceDisconnect.plan(name: "linear", binding: .init(name: "linear", role: "tasks", custom: true), hasSecret: false)
        #expect(own.origin == nil && own.confirmButton == "Відʼєднати")
        #expect(own.manualRemoveCommand == "claude mcp remove linear")
        #expect(own.removeFailedTitle == "Не вдалося прибрати «linear» з Claude Code: claude mcp remove завершився з помилкою")
    }
}

@Suite struct AboutMergeTests {
    @Test func humanTextIsKept() {
        let h = "Тімлід бекенду в продуктовій компанії; веду фриланс-клієнтів."
        let a = "Тімлід бекенду в продуктовій компанії; веду фриланс-клієнтів (Acme, сайт і інфра). Пишу українською, листи клієнтам — англійською."
        #expect(AboutSuggestion.merge(human: h, agent: a) == a)
        #expect(AboutSuggestion.merge(human: "", agent: a) == a)
        #expect(AboutSuggestion.merge(human: h, agent: "") == h)
        #expect(AboutSuggestion.merge(human: "Веду блог", agent: "Пишу українською.") == "Веду блог. Пишу українською.")
        #expect(AboutSuggestion.merge(human: h, agent: "тімлід бекенду") == h)
        var c = AboutContext(); c.claudeMd = ["x"]
        #expect(AboutSuggestion.prompt(c, roles: [], existing: h).contains("Не затирай"))
        #expect(!AboutSuggestion.prompt(c, roles: []).contains("Не затирай"))
    }

    /// ST-01d: без GitHub (немає remote) — спокійне «збережено на цьому Mac» / «iCloud: усе оновлено», чипа-тривоги немає.
    @Test func localWithoutRemote() {
        var l = GitSyncState(ahead: 0, behind: 0, dirty: 0, lastCommit: nil, hasUpstream: false); l.hasRemote = false
        let b = SyncBanner.resolve(l, branch: "main", online: true, pushFailures: 0)
        #expect(b == SyncBanner.local(lastSave: nil, iCloud: false))
        #expect(b.text == "Усе збережено на цьому Mac")
        #expect(b.tone == SyncBanner.Tone.ok)
        #expect(b.action == nil)
        #expect(SyncBanner.resolve(l, branch: "main", online: true, pushFailures: 0, iCloud: true).text == "iCloud: усе оновлено")
        #expect(SyncBanner.chip(l, pushFailures: 3) == nil)
        l.dirty = 2
        #expect(SyncBanner.resolve(l, branch: "main", online: true, pushFailures: 0) == .dirty(2))
    }
}
