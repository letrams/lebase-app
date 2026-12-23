import Foundation
import Testing
@testable import ZvodCore

@Suite struct TodayAgentTests {
    let now = DateFormats.iso8601.date(from: "2026-11-08T15:00:00+02:00")!

    @Test func capKeepsFourAndCountsRest() {
        let a = TodayAgent.cap([1, 2, 3])
        #expect(a.shown == [1, 2, 3] && a.more == 0)
        let b = TodayAgent.cap([1, 2, 3, 4, 5, 6])
        #expect(b.shown == [1, 2, 3, 4] && b.more == 2)
    }

    @Test func dayTime() {
        #expect(TodayAgent.dayTime(DateFormats.iso8601.date(from: "2026-11-08T13:00:00+02:00")!, now: now) == "сьогодні 13:00")
        #expect(TodayAgent.dayTime(DateFormats.iso8601.date(from: "2026-11-07T18:00:00+02:00")!, now: now) == "вчора 18:00")
        #expect(TodayAgent.dayTime(DateFormats.iso8601.date(from: "2026-11-05T09:00:00+02:00")!, now: now) == "05.11 09:00")
    }

    @Test func pendingSubtitle() {
        #expect(TodayAgent.pendingSubtitle(threadTitle: "сайт Acme", label: "тред: сайт Acme", files: 3) == "тред «сайт Acme» · 3 файли")
        #expect(TodayAgent.pendingSubtitle(threadTitle: nil, label: "порядок хвостів", files: 1) == "порядок хвостів · 1 файл")
        #expect(TodayAgent.pendingSubtitle(threadTitle: nil, label: "x", files: 5) == "x · 5 файлів")
    }

    @Test func queueWithScheduledZvodka() {
        let q = TodayAgent.queue(labels: ["ревʼю PR"], zvodkaSlot: "18:00")
        #expect(q.title == "У черзі: 2")
        #expect(q.subtitle == "ревʼю PR · Збір 18:00")
        #expect(TodayAgent.queue(labels: ["a", "b"], zvodkaSlot: nil).title == "У черзі: 2")
    }

    @Test func zvodkaIdle() {
        let d = DateFormats.iso8601.date(from: "2026-11-08T13:00:00+02:00")!
        #expect(TodayAgent.zvodkaIdleSubtitle(lastRun: d, summary: "нічого нового", now: now) == "останній: сьогодні 13:00 · нічого нового")
        #expect(TodayAgent.zvodkaIdleSubtitle(lastRun: nil, summary: nil, now: now) == "ще не запускався")
    }

    @Test func calendarStaleAfterDay() {
        #expect(!TodayAgent.calendarStale(now.addingTimeInterval(-3600 * 23), now: now))
        #expect(TodayAgent.calendarStale(now.addingTimeInterval(-3600 * 25), now: now))
    }

    @Test func recentDoneShowsOwnFinishedRuns() {
        func rec(_ id: String, _ kind: AgentJobKind, minsAgo: Double, _ status: AgentRunStatus = .success, result: String? = nil) -> AgentRunRecord {
            var r = AgentRunRecord(id: id, kind: kind, startedAt: now.addingTimeInterval(-minsAgo * 60 - 60),
                                   endedAt: now.addingTimeInterval(-minsAgo * 60), status: status)
            r.resultText = result
            return r
        }
        let recs = [
            rec("old", .task(text: "давнє", project: nil), minsAgo: 200),
            rec("task", .task(text: "чекліст з Олегом", project: "work"), minsAgo: 5, result: "**Зробив чекліст**\nдеталі"),
            rec("custom", .custom(prompt: "склади план"), minsAgo: 10, .error, result: "впало"),
            rec("zv", .zvodka, minsAgo: 1),
            rec("sync", .custom(prompt: "[синк модуля code-review] Онови дані модуля Lebase «Code Review»"), minsAgo: 2),
            rec("run", .task(text: "ще йде", project: nil), minsAgo: 0, .running),
        ]
        let done = TodayAgent.recentDone(recs, now: now)
        #expect(done.map(\.id) == ["task", "custom"])
        #expect(TodayAgent.doneSubtitle(done[0]).hasPrefix("готово · ") && TodayAgent.doneSubtitle(done[0]).hasSuffix(" · Зробив чекліст"))
        #expect(TodayAgent.doneSubtitle(done[1]).hasPrefix("не вдалося · "))
        // MAIN-01c: переглянуте зникає; коли переглянуто все — «✓ Усе зроблене переглянуто».
        #expect(TodayAgent.recentDone(recs, seen: ["task"], now: now).map(\.id) == ["custom"])
        #expect(!TodayAgent.allDoneSeen(recs, seen: ["task"], now: now))
        #expect(TodayAgent.allDoneSeen(recs, seen: ["task", "custom"], now: now))
        #expect(TodayAgent.pruneSeen(["task", "old", "zv"], records: recs, now: now) == ["task"])
    }
}

@Suite struct MeetingProjectTests {
    @Test func replacesExisting() {
        let l = ["---", "date: 2026-11-07", "project: sync", "---", "", "# Міт"]
        #expect(MeetingEditor.setProject("freelance", in: l) == ["---", "date: 2026-11-07", "project: freelance", "---", "", "# Міт"])
    }

    @Test func appendsToFrontmatterAfterTitle() {
        let l = ["# Міт", "", "---", "date: 2026-11-07", "---", "## Суть"]
        #expect(MeetingEditor.setProject("work", in: l) == ["# Міт", "", "---", "date: 2026-11-07", "project: work", "---", "## Суть"])
    }

    @Test func createsFrontmatter() {
        let l = ["# Міт", "## Action items", "- **Я:** x"]
        let out = MeetingEditor.setProject("work", in: l)
        #expect(out == ["---", "project: work", "---", "# Міт", "## Action items", "- **Я:** x"])
        let m = MeetingFile.parse(url: URL(fileURLWithPath: "/m/2026-11-07-sync.md"), text: out.joined(separator: "\n"))
        #expect(m.project == "work")
        #expect(m.title == "Міт")
    }
}
