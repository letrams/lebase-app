import Testing
import Foundation
@testable import ZvodCore

@Suite struct ConversationsTests {
    func rec(_ id: String, _ kind: AgentJobKind, at: TimeInterval, session: String? = nil, status: AgentRunStatus = .success,
             cost: Double? = nil, files: [String] = []) -> AgentRunRecord {
        AgentRunRecord(id: id, kind: kind, startedAt: Date(timeIntervalSince1970: at), endedAt: Date(timeIntervalSince1970: at + 10),
                       status: status, sessionId: session, costUSD: cost, changedFiles: files)
    }

    @Test func groupsSessionsThreadsAndZvodka() {
        let rs = [
            rec("1", .custom(prompt: "Глянь, чому падає деплой\nдеталі"), at: 100, session: "s1", cost: 0.2, files: ["a.md"]),
            rec("2", .zvodka, at: 150, session: "z1"),
            rec("3", .reply(sessionId: "s1", text: "Додай змінну"), at: 200, session: "s2", cost: 0.3, files: ["a.md", "b.md"]),
            rec("4", .reply(sessionId: "s2", text: "Продовжуй"), at: 300, session: "s2", status: .question),
            rec("5", .thread(threadId: "t1", title: "Сайт магазину", text: "Зроби задачу", prompt: "…", sessionId: nil), at: 120, session: "t-s"),
            rec("6", .thread(threadId: "t1", title: "Сайт магазину", text: "Мультивалютність?", prompt: "…", sessionId: "t-s"), at: 250, session: "t-s"),
            rec("7", .zvodka, at: 400, session: "z2"),
            rec("8", .inbox, at: 50),
        ]
        let cs = AgentConversations.group(rs.shuffled())
        #expect(cs.map(\.id) == ["zvodka", "1", "thread:t1", "8"])
        let deploy = cs[1]
        #expect(deploy.title == "Глянь, чому падає деплой")
        #expect(deploy.runs.map(\.id) == ["1", "3", "4"])
        #expect(deploy.session == "s2")
        #expect(deploy.asks)
        #expect(abs(deploy.cost - 0.5) < 0.001)
        #expect(deploy.changedFiles == ["a.md", "b.md"])
        #expect(cs[0].runs.count == 2 && cs[0].title == "Збір")
        #expect(cs[2].threadId == "t1" && cs[2].runs.count == 2)
    }

    /// 9 ходів «Новий модуль» в одній сесії — одна розмова, що веде на екран створення.
    @Test func moduleCreateTurnsAreOneConversation() {
        let rs = [
            rec("m1", .moduleCreate(text: "Модуль Code Review", prompt: "…", sessionId: nil, build: false), at: 100, session: "s1"),
            rec("m2", .moduleCreate(text: "так", prompt: "так", sessionId: "s1", build: false), at: 200, session: "s1"),
            rec("m3", .moduleCreate(text: "Так, створюй", prompt: "…", sessionId: "s1", build: true), at: 300, session: "s1",
                files: [".lebase/modules/code-review/manifest.json", ".lebase/modules/code-review/panel.html", "projects/x/code-review.md"]),
            rec("n1", .moduleCreate(text: "Інший модуль", prompt: "…", sessionId: nil, build: false), at: 400, session: "s9"),
            rec("c1", .moduleChange(moduleId: "code-review", worktree: "/w", prompt: "Зміни модуль Lebase «Code Review» (зараз version 1): реліз"), at: 500),
            rec("c2", .moduleChange(moduleId: "code-review", worktree: "/w", prompt: "Допрацюй зміну модуля Lebase «Code Review»"), at: 600),
            rec("t", .custom(prompt: "Просто питання"), at: 700, session: "s5"),
        ]
        let cs = AgentConversations.group(rs.shuffled())
        #expect(cs.count == 4)
        let create = cs.first { $0.runs.first?.id == "m1" }
        #expect(create?.runs.map(\.id) == ["m1", "m2", "m3"])
        #expect(create?.route == .moduleCreate)
        #expect(create?.title == "Новий модуль: Модуль Code Review")
        #expect(ModuleCreate.createdModules(create?.runs ?? []) == ["code-review"])
        let change = cs.first { $0.id == "module:code-review" }
        #expect(change?.runs.count == 2 && change?.route == .moduleChange("code-review"))
        #expect(cs.first { $0.id == "t" }?.route == .chat)
    }

    @Test func plainTextHasAllTurns() {
        let utc = TimeZone(identifier: "UTC")!
        let rs = [
            rec("1", .custom(prompt: "Перше"), at: 0, session: "s1"),
            rec("2", .reply(sessionId: "s1", text: "Друге"), at: 60, session: "s1", status: .error),
        ]
        var withText = rs
        withText[0].resultText = "Відповідь один"
        withText[1].resultText = "ліміт"
        let c = AgentConversations.group(withText)[0]
        let t = c.plainText(timeZone: utc)
        #expect(t == "Перше\n\nти · 01.01 00:00\nПерше\n\nагент · 01.01 00:00\nВідповідь один\n\nти · 01.01 00:01\nДруге\n\nагент · 01.01 00:01 · впало\nліміт")
        var th = TaskThread(id: "x", task: "Задача", project: nil)
        th.messages = [.init(author: .me, at: Date(timeIntervalSince1970: 0), text: "привіт"), .init(author: .agent, at: Date(timeIntervalSince1970: 0), text: "ок ")]
        #expect(th.plainText.hasPrefix("Задача\n\nти · ") && th.plainText.hasSuffix("\nок"))
    }

    @Test func myText() {
        #expect(AgentConversations.myText(.thread(threadId: "x", title: "T", text: "моє", prompt: "довгий промпт", sessionId: nil)) == "моє")
        #expect(AgentConversations.myText(.zvodka) == "Збір")
    }

    @Test func sessionOriginFollowsReplies() {
        let rs = [
            rec("t", .task(text: "що за папки", project: "work"), at: 100, session: "s1", status: .question),
            rec("r1", .reply(sessionId: "s1", text: "Та ні."), at: 200, session: "s1"),
            rec("r2", .reply(sessionId: "s1", text: "далі"), at: 300, session: "s2"),
            rec("z", .zvodka, at: 50, session: "z1"),
        ]
        #expect(AgentConversations.sessionOrigin("s1", in: rs)?.id == "t")
        #expect(AgentConversations.sessionOrigin("s2", in: rs)?.id == "t")
        #expect(AgentConversations.sessionOrigin("z1", in: rs)?.id == "z")
        #expect(AgentConversations.sessionOrigin("nope", in: rs) == nil)
    }

    @Test func serviceTitles() {
        func rec(_ k: AgentJobKind) -> AgentRunRecord { AgentRunRecord(id: UUID().uuidString, kind: k, startedAt: Date()) }
        #expect(AgentConversations.title(for: rec(.custom(prompt: "[синк модуля norway] Онови дані модуля Lebase «Норвегія»: …"))) == "Синк модуля «Норвегія»")
        #expect(AgentConversations.title(for: rec(.custom(prompt: InboxSuggestion.marker + " Подивись"))) == "Пропозиції для Inbox")
        #expect(AgentConversations.title(for: rec(.task(text: "Ревʼю PR (02.11, аппка) — коментар", project: "me"))) == "Ревʼю PR")
    }
}
