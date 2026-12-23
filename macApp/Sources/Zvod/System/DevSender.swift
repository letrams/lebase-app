import AppKit
import Combine
import ZvodCore

/// Доставка розробнику (feedback.md → «Доставка», settings.md → «Розробникам»): відгук із вікна, відповіді на питання в моменті
/// і тижнева статистика (лише за згодою `analytics`) → бекенд Lebase (`backend/`). Спершу файл у черзі
/// `~/Library/Application Support/Lebase/outbox/` (не база, не git), далі — відправка, коли є мережа; повтори з паузою,
/// 14 днів без успіху — відкидається. Анонімний id Mac — UserDefaults `installId`. Вміст бази сюди не потрапляє ніколи.
@MainActor
final class DevSender: ObservableObject {
    static let shared = DevSender()

    let backend = DevBackend(url: Bundle.main.object(forInfoDictionaryKey: "LebaseBackendURL") as? String,
                             key: Bundle.main.object(forInfoDictionaryKey: "LebaseIngestKey") as? String)
    var configured: Bool { backend != nil }
    /// Скільки чекає відправки — для підказки «відправлю, коли буде мережа».
    @Published private(set) var pending = 0

    private let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Lebase/outbox", isDirectory: true)
    private var flushing = false
    private var timer: Timer?
    private var online: AnyCancellable?

    var install: String {
        if let s = UserDefaults.standard.string(forKey: "installId") { return s }
        let s = UUID().uuidString.lowercased()
        UserDefaults.standard.set(s, forKey: "installId")
        return s
    }

    func start() {
        guard configured else { return }
        pending = Outbox.load(dir: dir).count
        online = AppModel.shared.network.$isOnline.removeDuplicates().sink { [weak self] on in
            if on { DispatchQueue.main.async { self?.flush() } }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.queueWeeklyStats(); self?.flush() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.queueCrashReports(); self?.queueWeeklyStats(); self?.flush() }
    }

    // MARK: Падіння

    /// «Звіти про помилки» (UserDefaults `crashReports`): нові звіти macOS про падіння процесів Lebase — у чергу як «баг · падіння»
    /// з технічними даними і звітом без шляхів людини (`CrashReports`). Звіти, що були до ввімкнення, не шлються.
    func queueCrashReports() {
        let d = UserDefaults.standard
        guard configured, d.bool(forKey: "crashReports") else { d.removeObject(forKey: "crashSentAt"); return }
        guard let since = d.object(forKey: "crashSentAt") as? Date else { d.set(Date(), forKey: "crashSentAt"); return }
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/DiagnosticReports")
        let reports = CrashReports.find(in: dir, since: since)
        guard !reports.isEmpty else { return }
        let model = AppModel.shared
        let diag = FeedbackWindow.diagnostics().text(home: NSHomeDirectory(), lebase: model.lebase.root.path, privatePaths: BaseIndex.privatePaths)
        for r in reports {
            guard let raw = try? String(contentsOf: r.url, encoding: .utf8) else { continue }
            let body = CrashReports.sanitize(raw, home: NSHomeDirectory(), lebase: model.lebase.root.path, privatePaths: BaseIndex.privatePaths)
            sendFeedback(kind: .bug, text: CrashReports.title(raw, file: r.url.lastPathComponent), source: "crash",
                         diagnostics: diag + "\n\n" + body, png: nil, redacted: 0, toast: false)
        }
        d.set(reports.last?.modified ?? Date(), forKey: "crashSentAt")
    }

    // MARK: Відгук

    func sendFeedback(kind: FeedbackKind, text: String, source: String, moment: FeedbackPayload.Moment? = nil,
                      diagnostics: String?, contact: String? = nil, png: Data?, redacted: Int, toast: Bool = true) {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
        let p = FeedbackPayload(kind: kind, text: text, source: source, moment: moment, diagnostics: diagnostics,
                                contact: contact, png: png, redacted: redacted, appVersion: SplashController.currentVersion, build: build)
        enqueue(OutboxItem(id: p.id, kind: .feedback, body: p.encoded()))
        guard toast else { return }
        // FB-01c: з мережею — куди відповімо («Дякую! Відповімо в Telegram — @нік» / «Надіслано анонімно»);
        // без мережі (FB-01a) — чесно, що піде пізніше.
        AppModel.shared.showToast(AppModel.shared.network.isOnline ? FeedbackPayload.thanks(contact: contact) : "Відгук збережено — відправлю, коли буде мережа")
    }

    // MARK: Статистика

    /// Раз на тиждень, за минулий повний тиждень, лише з перемикачем «Ділитися цифрами з розробниками».
    func queueWeeklyStats() {
        guard configured, UserDefaults.standard.bool(forKey: "analytics") else { return }
        let last = UserDefaults.standard.string(forKey: "statsSentWeek")
        guard let start = StatsShare.dueWeek(now: Date(), lastSent: last) else { return }
        let model = AppModel.shared
        let endOfWeek = start.addingTimeInterval(7 * 86_400 - 1)
        let week = UsageWeek.make(UsageTracker.shared.stats, now: endOfWeek)
        let findings = model.zvodkaRuns.filter { r in
            let d = r.run.startedAt ?? .distantPast
            return d >= start && d <= endOfWeek
        }.flatMap { $0.run.findings.map(\.status) }
        let share = UsageShare.make(week: week, version: SplashController.currentVersion, records: model.agent.history, findings: findings,
                                    modules: UserDefaults.standard.bool(forKey: "analyticsModules"), tasks: model.tasks,
                                    localModel: UserDefaults.standard.bool(forKey: LocalModel.enabledKey) ? LocalModelStats.load(lebase: model.lebase.root) : nil)
        let key = UsageStats.dayKey(start)
        // Тиждень без жодного відкриття не шлемо — це не «0 хвилин», а «не користувався».
        if week.activeDays > 0 { enqueue(OutboxItem(id: "stats-\(key)", kind: .stats, body: Data(share.json().utf8))) }
        UserDefaults.standard.set(key, forKey: "statsSentWeek")
    }

    // MARK: Черга

    private func enqueue(_ item: OutboxItem) {
        try? Outbox.save(item, dir: dir)
        pending = Outbox.load(dir: dir).count
        flush()
    }

    func flush() {
        guard let backend, !flushing, AppModel.shared.network.isOnline else { return }
        let now = Date()
        let items = Outbox.load(dir: dir)
        for i in items where Outbox.expired(i, now: now) { Outbox.remove(i.id, dir: dir) }
        let due = items.filter { !Outbox.expired($0, now: now) && Outbox.due($0, now: now) }
        pending = items.count - items.filter { Outbox.expired($0, now: now) }.count
        guard !due.isEmpty else { return }
        flushing = true
        let dir = dir, install = install
        Task {
            for var item in due {
                let req = backend.request(item, install: install)
                let resp = try? await URLSession.shared.data(for: req).1 as? HTTPURLResponse
                switch Outbox.outcome(status: resp?.statusCode, retryAfter: resp?.value(forHTTPHeaderField: "Retry-After"), attempts: item.attempts) {
                case .done, .drop: Outbox.remove(item.id, dir: dir)
                case .retry(let after):
                    item.attempts += 1
                    item.nextAttempt = Date().addingTimeInterval(after)
                    try? Outbox.save(item, dir: dir)
                }
            }
            self.flushing = false
            self.pending = Outbox.load(dir: dir).count
        }
    }
}
