import Foundation
import Testing
@testable import ZvodCore

@Suite struct FeedbackTests {
    let home = "/Users/olena"
    let lebase = "/Users/olena/Projects/lebase"

    @Test func fullText() {
        let now = Date()
        let d = FeedbackDiagnostics(appVersion: "0.5", build: "128", macOS: "15.2", macModel: "Mac15,3", chip: "Apple M3",
                                    claudeCode: "2.1.4", modules: [.init(id: "english", version: 3), .init(id: "norway", version: 2)],
                                    nav: "tabs", lastError: .init(source: "Збір", text: "telegram MCP: timeout", date: now))
        let lines = d.text(home: home, lebase: lebase, privatePaths: ["me/med"], now: now).split(separator: "\n").map(String.init)
        #expect(lines[0] == "Lebase 0.5 (128) · macOS 15.2 · Mac15,3 Apple M3")
        #expect(lines[1] == "агент: Claude Code 2.1.4 · модулі 2: english v3, norway v2 · навігація: tabs")
        #expect(lines[2].hasPrefix("остання помилка: Збір · telegram MCP: timeout · "))
        #expect(lines.last == FeedbackDiagnostics.footer)
    }

    @Test func minimalText() {
        let d = FeedbackDiagnostics(appVersion: "0.5", build: "0.5", macOS: "27.0", nav: "sidebar")
        let t = d.text(home: home, lebase: lebase, privatePaths: [])
        #expect(t.hasPrefix("Lebase 0.5 · macOS 27.0\nагент: Claude Code не знайдено · модулі немає · навігація: sidebar\n"))
        #expect(!t.contains("остання помилка"))
    }

    @Test func sanitizeHidesPrivateAndShortensPaths() {
        let s = FeedbackDiagnostics.sanitize("не вдалося прочитати \(lebase)/me/med/2026-аналізи.md\nі ще me/med; лог у \(home)/Library/x.log, файл \(lebase)/tasks.md",
                                             home: home, lebase: lebase, privatePaths: ["me/med"])
        #expect(!s.contains("med"))
        #expect(!s.contains("аналізи"))
        #expect(s.contains("‹приватне›"))
        #expect(s.contains("~/Library/x.log"))
        #expect(s.contains("<база>/tasks.md"))
        #expect(!s.contains("\n"))
    }

    @Test func sanitizeKeepsTail() {
        let long = String(repeating: "а", count: 500) + " КІНЕЦЬ"
        let s = FeedbackDiagnostics.sanitize(long, home: home, lebase: lebase, privatePaths: [])
        #expect(s.hasPrefix("…") && s.hasSuffix("КІНЕЦЬ"))
        #expect(s.count == FeedbackDiagnostics.errorTail + 1)
    }

    @Test func issueTitleAndBody() {
        #expect(FeedbackIssue.title(kind: .friction, text: "Після Збору не зрозумів\nдеталі") == "[Незручно] Після Збору не зрозумів")
        let b = FeedbackIssue.body(kind: .bug, text: " текст \n", diagnostics: "Lebase 0.5", screenshot: 2)
        #expect(b == "текст\n\n_Скріншот вікна — у вкладенні (замазано 2)._\n\n---\nLebase 0.5")
        #expect(FeedbackIssue.body(kind: .idea, text: "x", diagnostics: nil, screenshot: nil) == "x")
    }

    @Test func runFailurePrefill() {
        let p = FeedbackIssue.runFailure(label: "Збір", logPath: ".lebase/runs/2026-11-08-1015-zvodka.jsonl", text: String(repeating: "x", count: 300) + "END")
        #expect(p.hasPrefix("Запуск агента впав: Збір\nлог: .lebase/runs/2026-11-08-1015-zvodka.jsonl\n…"))
        #expect(p.hasSuffix("END"))
    }
}

@Suite struct FeedbackMomentTests {
    let mon = Date(timeIntervalSince1970: 1_793_260_800) // 30.10.2026, ранок за Києвом
    var tue: Date { mon.addingTimeInterval(86_400) }

    @Test func firstZvodkaAfterRun() {
        #expect(FeedbackMoment.due(now: mon, zvodkaRuns: 0, seen: .init()) == nil)
        #expect(FeedbackMoment.due(now: mon, zvodkaRuns: 1, seen: .init()) == .firstZvodka)
    }

    @Test func hiddenForever() {
        let s = FeedbackMoment.Seen(hidden: ["firstZvodka"])
        #expect(FeedbackMoment.due(now: mon, zvodkaRuns: 3, seen: s) == nil)
    }

    @Test func onlyOnFirstShownDay() {
        let s = FeedbackMoment.Seen(shownOn: ["firstZvodka": FeedbackMoment.day(mon)])
        #expect(FeedbackMoment.due(now: mon, zvodkaRuns: 1, seen: s) == .firstZvodka)
        #expect(FeedbackMoment.due(now: tue, zvodkaRuns: 1, seen: s) == nil)
    }

    @Test func onePerDay() {
        let s = FeedbackMoment.Seen(shownOn: ["other": FeedbackMoment.day(mon)])
        #expect(FeedbackMoment.due(now: mon, zvodkaRuns: 1, seen: s) == nil)
        #expect(FeedbackMoment.due(now: tue, zvodkaRuns: 1, seen: s) == .firstZvodka)
    }

    @Test func answersWithoutBot() {
        let a = FeedbackMoment.firstZvodka.answers
        #expect(a.map(\.title) == ["корисно", "так собі", "багато зайвого"])
        #expect(a.filter(\.good).count == 1 && a.filter { !$0.good }.allSatisfy { !$0.prefill.isEmpty })
        #expect(FeedbackKind.bug.placeholder == "Що сталось і що ти робив перед цим?")
        #expect(FeedbackKind.idea.placeholder == "Що сталось або що змінити в аппці?")
    }
}
