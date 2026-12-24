import Foundation
import Testing
@testable import ZvodCore

@Suite struct AgentJobOriginTests {
    static let all: [AgentJobOrigin] = [
        .tails, .today, .agentTab, .quickPanel, .menuBar, .palette, .inbox, .zvodka, .base, .meetings, .settings,
        .onboarding, .notification, .notch, .url, .retry, .manual,
        .schedule("18:00"), .schedule(nil), .catchUp("13:30"), .catchUp(nil), .module("Англійська"), .module(nil),
    ]

    @Test func rawValueRoundTrip() {
        for o in Self.all { #expect(AgentJobOrigin(rawValue: o.rawValue) == o, "\(o)") }
        #expect(AgentJobOrigin.schedule("18:00").rawValue == "schedule:18:00")
        #expect(AgentJobOrigin(rawValue: "module:a:b") == .module("a:b"))   // двокрапка в назві — лишається
        #expect(AgentJobOrigin(rawValue: "telegram") == .other("telegram"))
        #expect(AgentJobOrigin.other("telegram").rawValue == "telegram")
        #expect(AgentJobOrigin.other("x").label == nil)
    }

    @Test func labelsByMockup() {
        // MAIN-04c: «з Хвостів», «за розкладом 18:00».
        #expect(AgentJobOrigin.tails.label == "з Хвостів")
        #expect(AgentJobOrigin.schedule("18:00").label == "за розкладом 18:00")
        #expect(AgentJobOrigin.manual.label == "вручну")
        #expect(AgentJobOrigin.module("Англійська").label == "з модуля «Англійська»")
        #expect(AgentJobOrigin.quickPanel.label == "з ⌥Space")
        for o in Self.all { #expect(o.label?.isEmpty == false) }
    }

    @Test func queueSubtitleFallsBackToPlace() {
        #expect(AgentJobOrigin.queueSubtitle(.tails, index: 3) == "з Хвостів")
        #expect(AgentJobOrigin.queueSubtitle(nil, index: 0) == "наступний")
        #expect(AgentJobOrigin.queueSubtitle(nil, index: 1) == "2-й")
        #expect(AgentJobOrigin.queueSubtitle(.other("new"), index: 2) == "3-й")
    }

    @Test func entriesSetPruneLookup() {
        let a = AgentJobKind.task(text: "a", project: nil), b = AgentJobKind.zvodka
        var e = AgentQueueEntry.set(.tails, for: a, in: [])
        e = AgentQueueEntry.set(.manual, for: b, in: e)
        e = AgentQueueEntry.set(.today, for: a, in: e)   // заміна — нове джерело
        #expect(AgentQueueEntry.origin(of: a, in: e) == .today)
        #expect(e.count == 2)
        let p = AgentQueueEntry.pruned(e, keep: [b])
        #expect(p == [AgentQueueEntry(b, .manual)])
        #expect(AgentQueueEntry.origin(of: a, in: p) == nil)
    }

    // MARK: - queue.json

    @Test func queueFileRoundTripWithOrigins() throws {
        let t = AgentJobKind.task(text: "Ревʼю PR web-backend #128", project: "work")
        let th = AgentJobKind.thread(threadId: "2026-11-09-x", title: "acme-infra", text: "?", prompt: "p", sessionId: nil)
        let f = AgentQueueFile(running: [th], queue: [t, .zvodka, .inbox], savedAt: Date(timeIntervalSince1970: 1_800_000_000),
                               origins: [AgentQueueEntry(t, .tails), AgentQueueEntry(.zvodka, .schedule("18:00")),
                                         AgentQueueEntry(th, .notification), AgentQueueEntry(.priority, .palette)])
        #expect(f.origins.count == 3)   // .priority не в черзі — відкинуто
        let data = try f.encoded()
        let json = String(decoding: data, as: UTF8.self)
        #expect(json.contains("\"from\" : \"schedule:18:00\""))
        #expect(json.contains("\"from\" : \"tails\""))
        let r = AgentQueueFile.decode(data)
        #expect(r.error == nil && r.skipped == 0)
        #expect(r.file == f)
        #expect(r.file.origin(of: t) == .tails)
        #expect(r.file.origin(of: .zvodka) == .schedule("18:00"))
        #expect(r.file.origin(of: th) == .notification)
        #expect(r.file.origin(of: .inbox) == nil)
    }

    @Test func oldFormatWithoutFromStillReads() {
        let old = """
        {"version": 1, "saved_at": "2026-11-08T10:42:00Z",
         "running": [{"thread": {"threadId": "t1", "title": "Тред", "text": "?", "prompt": "p"}}],
         "queue": [{"zvodka": {}}, {"task": {"text": "x", "project": "zvod"}}]}
        """
        let r = AgentQueueFile.decode(Data(old.utf8))
        #expect(r.error == nil && r.skipped == 0)
        #expect(r.file.queue == [.zvodka, .task(text: "x", project: "zvod")])
        #expect(r.file.running.count == 1)
        #expect(r.file.origins.isEmpty)
    }

    @Test func unknownOriginAndBadFromKeepJob() {
        let s = """
        {"version": 1, "queue": [{"zvodka": {}, "from": "telegram:bot"}, {"inbox": {}, "from": 42}, {"nope": {}, "from": "tails"}]}
        """
        let r = AgentQueueFile.decode(Data(s.utf8))
        #expect(r.file.queue == [.zvodka, .inbox])
        #expect(r.skipped == 1)
        #expect(r.file.origin(of: .zvodka) == .other("telegram:bot"))
        #expect(r.file.origin(of: .inbox) == nil)   // зіпсоване джерело — задача лишається без нього
    }

    @Test func todayQueueSubtitle() {
        let one = TodayAgent.queue(labels: ["ревʼю PR"], origins: ["з Хвостів"], zvodkaSlot: "18:00")
        #expect(one.title == "У черзі: 2")
        #expect(one.subtitle == "ревʼю PR · з Хвостів · Збір 18:00")
        let two = TodayAgent.queue(labels: ["a", "b"], origins: ["з Хвостів", nil], zvodkaSlot: nil)
        #expect(two.subtitle == "a · b")   // кілька — без джерел, інакше задовго
        #expect(TodayAgent.queue(labels: ["a"], origins: [nil], zvodkaSlot: nil).subtitle == "a")
        #expect(TodayAgent.zvodkaQueued(origin: "за розкладом 18:00", nextSlot: "завтра 09:00") == "у черзі · за розкладом 18:00")
        #expect(TodayAgent.zvodkaQueued(origin: "вручну", nextSlot: "18:00") == "у черзі · вручну")
        #expect(TodayAgent.zvodkaQueued(origin: nil, nextSlot: "18:00") == "у черзі · за розкладом 18:00")
        #expect(TodayAgent.zvodkaQueued(origin: nil, nextSlot: nil) == "у черзі")
    }
}
