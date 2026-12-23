import Testing
import Foundation
@testable import ZvodCore

@Suite struct AgentConversationListTests {
    func rec(_ id: String, _ kind: AgentJobKind, at: Date, session: String? = nil, status: AgentRunStatus = .success,
             result: String? = nil) -> AgentRunRecord {
        AgentRunRecord(id: id, kind: kind, startedAt: at, endedAt: at.addingTimeInterval(10), status: status, sessionId: session, resultText: result)
    }

    let now = Calendar.local.date(from: DateComponents(year: 2026, month: 11, day: 9, hour: 14))!
    func ago(days: Int, hours: Int = 0) -> Date { now.addingTimeInterval(-Double(days) * 86400 - Double(hours) * 3600) }

    @Test func kindsAndFilters() {
        let rs = [
            rec("z", .zvodka, at: ago(days: 0, hours: 1)),
            rec("t", .thread(threadId: "t1", title: "Сайт Acme", text: "Зроби", prompt: "…", sessionId: nil), at: ago(days: 0, hours: 2)),
            rec("f", .thread(threadId: "f1", title: "README", text: "Що змінилось?", prompt: "…", sessionId: nil), at: ago(days: 0, hours: 3)),
            rec("m", .moduleCreate(text: "Англійська", prompt: "…", sessionId: nil, build: false), at: ago(days: 0, hours: 4)),
            rec("c", .moduleChange(moduleId: "sprint", worktree: "/w", prompt: "Зміни модуль «Спринт»"), at: ago(days: 0, hours: 5)),
            rec("r", .custom(prompt: "Підготуй 1:1"), at: ago(days: 1)),
        ]
        let cs = AgentConversations.group(rs)
        let kind: (AgentConversation) -> AgentConversationKind = { $0.kind(isFileThread: { $0 == "f1" }) }
        #expect(cs.map(kind) == [.zvodka, .tail, .file, .moduleCreate, .moduleChange, .run])
        #expect(cs.map { kind($0).title } == ["Збір", "хвіст", "файл", "новий модуль", "зміна модуля", "запуск"])
        let counts = AgentConversationList.counts(cs, query: "", kind: kind)
        #expect(counts[.all] == 6 && counts[.tails] == 1 && counts[.modules] == 2 && counts[.zvodka] == 1 && counts[.other] == 2)
        #expect(AgentConversationList.filter(cs, query: "", filter: .modules, kind: kind).map(\.id) == ["m", "module:sprint"])
    }

    @Test func sectionsByDay() {
        let rs = [
            rec("a", .custom(prompt: "працює"), at: ago(days: 3), status: .running),
            rec("b", .custom(prompt: "сьогодні"), at: ago(days: 0, hours: 2)),
            rec("c", .custom(prompt: "вчора"), at: ago(days: 1)),
            rec("d", .custom(prompt: "тиждень"), at: ago(days: 4)),
            rec("e", .custom(prompt: "давно"), at: ago(days: 20)),
        ]
        let cs = AgentConversations.group(rs)
        let s = AgentConversationList.sections(cs, now: now, isNow: \.isRunning)
        #expect(s.map(\.day) == [.now, .today, .yesterday, .week, .earlier])
        #expect(s.map { $0.conversations.map(\.id) } == [["a"], ["b"], ["c"], ["d"], ["e"]])
        #expect(s.map(\.title) == ["Зараз", "Сьогодні", "Вчора", "Цей тиждень", "Раніше"])
        #expect(s.filter(\.showsCount).map(\.day) == [.yesterday, .week, .earlier])
    }

    @Test func searchTitlesAndTurnText() {
        let rs = [
            rec("1", .custom(prompt: "Сайт Acme — ACME-214"), at: ago(days: 0), session: "s1",
                result: "Додав редірект. Правило Cloudflare вже додано? Якщо так — закрию."),
            rec("2", .custom(prompt: "DNS для demo"), at: ago(days: 1), result: "Зробив через cloudflare API"),
            rec("3", .custom(prompt: "Інше"), at: ago(days: 2), result: "нічого"),
        ]
        let cs = AgentConversations.group(rs)
        let found = AgentConversationList.filter(cs, query: "CLOUDFLARE", filter: .all, kind: { $0.kind() })
        #expect(found.map(\.id) == ["1", "2"])
        guard case .text(let s)? = AgentConversationList.match(cs[0], query: "cloudflare") else { Issue.record("немає збігу"); return }
        #expect(s.match == "Cloudflare")
        #expect(s.before.hasSuffix("Правило "))
        #expect(s.after.hasPrefix(" вже додано?"))
        #expect(AgentConversationList.match(cs[0], query: "acme") == .title)
        #expect(AgentConversationList.match(cs[2], query: "cloudflare") == nil)
        #expect(AgentConversationList.counts(cs, query: "cloudflare", kind: { $0.kind() })[.all] == 2)
    }

    @Test func snippetTrimsLongText() {
        let text = String(repeating: "слово ", count: 20) + "ключ " + String(repeating: "далі ", count: 30)
        let s = AgentConversationList.snippet(text, query: "ключ")!
        #expect(s.before.hasPrefix("…"))
        #expect(s.before.count <= 26)
        #expect(s.after.hasSuffix("…"))
    }

    @Test func messagesAndMarkdown() {
        let t0 = ago(days: 0, hours: 1)
        let rs = [
            rec("1", .custom(prompt: "Додай віджет"), at: t0, session: "s1", result: "Додаю блок «Сьогодні»."),
            rec("2", .reply(sessionId: "s1", text: "Перенеси в GitLab"), at: t0.addingTimeInterval(60), session: "s1", status: .error,
                result: "немає доступу (403)"),
            rec("3", .reply(sessionId: "s1", text: "А стрік?"), at: t0.addingTimeInterval(120), status: .running),
        ]
        let msgs = AgentConversationList.messages(rs) { $0.id == "1" ? ["Read english/words.md", "Write panel.html"] : [] }
        #expect(msgs.map(\.role) == [.me, .steps, .agent, .me, .error, .me])
        #expect(msgs.map(\.turn) == [1, 1, 1, 2, 2, 3])
        let md = AgentConversationList.markdown(Array(msgs.prefix(5)), title: "Розмова", timeZone: Calendar.local.timeZone)
        #expect(md.hasPrefix("# Розмова\n\n**Ти** · 09.11 13:00\n\nДодай віджет"))
        #expect(md.contains("**Хід 1 · 2 кроки**\n\n- `Read english/words.md`\n- `Write panel.html`"))
        #expect(md.contains("**Агент** · 09.11 13:00\n\nДодаю блок «Сьогодні»."))
        #expect(md.contains("хід 2 обірвався\n\nнемає доступу (403)"))
        #expect(AgentConversationList.range(from: msgs[4].id, to: msgs[1].id, in: msgs.map(\.id)) == msgs[1...4].map(\.id))
    }

    @Test func retryGoesIntoSameSession() {
        let t0 = ago(days: 0)
        let first = rec("1", .custom(prompt: "Перенеси репо"), at: t0, session: "s1", status: .error, result: "403")
        let c = AgentConversations.group([first])[0]
        #expect(AgentConversationList.retryJob(for: first, in: c) == .reply(sessionId: "s1", text: "Перенеси репо"))
        let noSession = rec("2", .task(text: "Задача", project: nil), at: t0, status: .error)
        #expect(AgentConversationList.retryJob(for: noSession, in: AgentConversations.group([noSession])[0]) == noSession.kind)
        let th = rec("3", .thread(threadId: "t", title: "x", text: "y", prompt: "p", sessionId: nil), at: t0, session: "s3", status: .error)
        #expect(AgentConversationList.retryJob(for: th, in: AgentConversations.group([th])[0]) == th.kind)
    }

    @Test func pausedOnlyWhenHeadOfQueue() {
        let r = rec("1", .custom(prompt: "x"), at: ago(days: 0), status: .error, result: "usage limit")
        let c = AgentConversations.group([r])[0]
        #expect(c.isPaused(limited: true, queueHead: r.kind))
        #expect(!c.isPaused(limited: false, queueHead: r.kind))
        #expect(!c.isPaused(limited: true, queueHead: .zvodka))
        #expect(c.turnNumber(of: "1") == 1)
    }

    @Test func moduleCreateSteps() {
        let s = ModuleCreate.steps(planned: true, data: true, written: false, checked: false, enabled: false)
        #expect(s.map(\.title) == ["план", "дані", "код", "перевірка", "увімкнути"])
        #expect(s.map(\.state) == [.done, .done, .current, .todo, .todo])
        let all = ModuleCreate.steps(planned: true, data: false, written: true, checked: true, enabled: true)
        #expect(all.allSatisfy { $0.state == .done })
        #expect(ModuleCreate.steps(planned: false, data: false, written: false, checked: false, enabled: false).first?.state == .current)
    }
}
