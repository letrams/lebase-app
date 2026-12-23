import Foundation
import Testing
@testable import ZvodCore

@Suite struct DevOutboxTests {
    @Test func backendNeedsHttpsAndKey() {
        #expect(DevBackend(url: "https://lebase.example.workers.dev", key: "k") != nil)
        #expect(DevBackend(url: "http://lebase.example", key: "k") == nil)
        #expect(DevBackend(url: "https://lebase.example", key: " ") == nil)
        #expect(DevBackend(url: nil, key: "k") == nil)
    }

    @Test func requestHeadersAndPath() throws {
        let b = try #require(DevBackend(url: "https://api.example", key: "secret"))
        let item = OutboxItem(id: "a", kind: .feedback, body: Data("{}".utf8))
        let r = b.request(item, install: "inst")
        #expect(r.url?.absoluteString == "https://api.example/v1/feedback")
        #expect(r.value(forHTTPHeaderField: "X-Lebase-Key") == "secret" && r.value(forHTTPHeaderField: "X-Lebase-Install") == "inst")
        #expect(r.httpMethod == "POST")
        #expect(b.request(OutboxItem(id: "s", kind: .stats, body: Data()), install: "i").url?.path == "/v1/stats")
    }

    @Test func payloadMatchesBackendContract() throws {
        let p = FeedbackPayload(id: "id1", kind: .bug, text: "впало", source: "error", diagnostics: "Lebase 0.4",
                                png: Data([0x89, 0x50]), redacted: 2, appVersion: "0.4.0", build: "7")
        let obj = try #require(try JSONSerialization.jsonObject(with: p.encoded()) as? [String: Any])
        #expect(obj["kind"] as? String == "bug" && obj["source"] as? String == "error" && obj["build"] as? String == "7")
        let shot = try #require(obj["screenshot"] as? [String: Any])
        #expect(shot["png_base64"] as? String == "iVA=" && shot["redacted"] as? Int == 2)
        #expect((obj["created_at"] as? String)?.isEmpty == false)
        let none = FeedbackPayload(kind: .idea, text: "x", source: "window", diagnostics: nil, png: nil, redacted: 0, appVersion: "0.4.0", build: "7")
        #expect(none.screenshot == nil && none.id.count == 36)
    }

    @Test func outcomes() {
        #expect(Outbox.outcome(status: 200, retryAfter: nil, attempts: 0) == .done)
        #expect(Outbox.outcome(status: 409, retryAfter: nil, attempts: 0) == .done)
        #expect(Outbox.outcome(status: 413, retryAfter: nil, attempts: 0) == .drop)
        #expect(Outbox.outcome(status: 429, retryAfter: "120", attempts: 0) == .retry(after: 120))
        #expect(Outbox.outcome(status: nil, retryAfter: nil, attempts: 0) == .retry(after: 60))
        #expect(Outbox.outcome(status: 503, retryAfter: nil, attempts: 2) == .retry(after: 240))
        #expect(Outbox.backoff(20) == 3600)
    }

    @Test func queueOnDisk() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("outbox-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let old = OutboxItem(id: "old", kind: .feedback, body: Data("1".utf8), createdAt: Date(timeIntervalSinceNow: -20 * 86_400))
        var next = OutboxItem(id: "new", kind: .stats, body: Data("2".utf8))
        next.nextAttempt = Date(timeIntervalSinceNow: 600)
        try Outbox.save(old, dir: dir); try Outbox.save(next, dir: dir)
        let items = Outbox.load(dir: dir)
        #expect(items.map(\.id) == ["old", "new"])
        #expect(Outbox.expired(items[0], now: Date()) && !Outbox.expired(items[1], now: Date()))
        #expect(!Outbox.due(items[1], now: Date()) && Outbox.due(items[1], now: Date(timeIntervalSinceNow: 700)))
        Outbox.remove("old", dir: dir)
        #expect(Outbox.load(dir: dir).map(\.id) == ["new"])
    }

    @Test func weeklyStatsOncePerWeek() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        // Вт 17.11.2026 → минулий тиждень з пн 9.11.
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 17, hour: 10))!
        let w = StatsShare.dueWeek(now: now, lastSent: nil, calendar: cal)
        #expect(w.map { UsageStats.dayKey($0, calendar: cal) } == "2026-11-09")
        #expect(StatsShare.dueWeek(now: now, lastSent: "2026-11-09", calendar: cal) == nil)
    }

    @Test func contactOnlyWhenGiven() throws {
        // FB-01 «Як відповісти» (19.11): необовʼязкове; порожнє — у JSON немає (анонімно), довге — до 200, один рядок.
        let anon = FeedbackPayload(kind: .idea, text: "t", source: "window", diagnostics: nil, contact: "   ", png: nil, redacted: 0, appVersion: "0.4.5", build: "1")
        #expect(anon.contact == nil)
        #expect(!(String(data: anon.encoded(), encoding: .utf8) ?? "").contains("\"contact\""))
        let named = FeedbackPayload(kind: .idea, text: "t", source: "window", diagnostics: nil, contact: "  @olena\n ", png: nil, redacted: 0, appVersion: "0.4.5", build: "1")
        #expect(named.contact == "@olena")
        #expect(FeedbackPayload.contact(String(repeating: "x", count: 250))?.count == 200)
    }

    @Test func contactKindAndThanks() {
        // FB-01c: жовта підказка лише для «не пошта і не @нік»; тост — куди відповімо.
        #expect(FeedbackPayload.contactKind("  ") == .none)
        #expect(FeedbackPayload.contactKind("@olena_k") == .telegram)
        #expect(FeedbackPayload.contactKind("t.me/olena_k") == .telegram)
        #expect(FeedbackPayload.contactKind("olena@acme.com") == .email)
        #expect(FeedbackPayload.contactKind("olena.acme") == .other)
        #expect(FeedbackPayload.contactKind("@ab") == .other)
        #expect(FeedbackPayload.thanks(contact: nil) == "Дякую! Надіслано анонімно")
        #expect(FeedbackPayload.thanks(contact: "@olena_k") == "Дякую! Відповімо в Telegram — @olena_k")
        #expect(FeedbackPayload.thanks(contact: "https://t.me/olena_k") == "Дякую! Відповімо в Telegram — @olena_k")
        #expect(FeedbackPayload.thanks(contact: "olena@acme.com") == "Дякую! Відповімо на пошту — olena@acme.com")
        #expect(FeedbackPayload.thanks(contact: "olena.acme") == "Дякую! Відповімо — olena.acme")
    }
}
