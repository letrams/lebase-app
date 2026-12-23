import AppKit
import CoreGraphics
import ZvodCore

/// Локальна статистика використання (SET-01b): час у вікні по розділах, відкриття і звідки, ⌥Space.
/// Рахує лише на цьому Mac у `.lebase/stats.json` (`UsageStats`); нікуди не надсилає.
/// Пише файл, лише коли git бази його ігнорує (або бази без git) — інакше цифри живуть у памʼяті, а «Стан аппки»
/// пропонує дописати рядок у .gitignore.
@MainActor
final class UsageTracker: ObservableObject {
    static let shared = UsageTracker()

    @Published private(set) var stats = UsageStats()
    private var root: URL?
    private var canWrite = false
    private var dirty = false
    private var lastTick = Date()
    private var lastSave = Date()
    private var timer: Timer?
    private var hintSource: (UsageStats.OpenSource, Date)?
    private var quickOpenedAt: Date?
    /// `lebase://debug/usage` — вигадані цифри для знімка; на диск не пишуться.
    private var demo = false
    private static let tick: TimeInterval = 15

    func start() {
        guard timer == nil else { return }
        ensureLoaded()
        lastTick = Date()
        timer = Timer.scheduledTimer(withTimeInterval: Self.tick, repeats: true) { _ in
            MainActor.assumeIsolated { UsageTracker.shared.onTick() }
        }
        let nc = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSApplication.willTerminateNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { UsageTracker.shared.onTick(); UsageTracker.shared.flush() }
            }
        }
    }

    /// Звідки зараз відкриють вікно (правий ⌘, menu bar, сповіщення…). Діє 3 с, споживає `windowShown`.
    func hint(_ source: UsageStats.OpenSource) { hintSource = (source, Date()) }

    /// `MainWindowController.show()`: вікно стало перед очима. Уже було спереду — не відкриття.
    func windowShown(wasFront: Bool) {
        let src = hintSource.flatMap { Date().timeIntervalSince($0.1) < 3 ? $0.0 : nil } ?? .other
        hintSource = nil
        guard !wasFront else { return }
        ensureLoaded()
        stats.addOpen(src, at: Date())
        dirty = true
    }

    func quickShown() { quickOpenedAt = Date() }

    func quickClosed() {
        guard let t = quickOpenedAt else { return }
        quickOpenedAt = nil
        ensureLoaded()
        stats.addQuick(seconds: Date().timeIntervalSince(t), at: Date())
        dirty = true
    }

    /// «Скинути статистику» — чистить `.lebase/stats.json`.
    func reset() {
        stats = UsageStats(); dirty = false; demo = false
        if let root { try? FileManager.default.removeItem(at: UsageStats.url(lebase: root)) }
    }

    /// Вигаданий тиждень для `lebase://debug/usage` (знімок SET-01b); `off` — повернути справжні цифри.
    func debugDemo(_ on: Bool) {
        guard on else { demo = false; root = nil; ensureLoaded(); return }
        demo = true
        var s = UsageStats()
        var cal = Calendar.current; cal.firstWeekday = 2   // тиждень з понеділка, як в UsageWeek
        let now = Date()
        let start = cal.dateInterval(of: .weekOfYear, for: now)?.start ?? now
        let minutes = [42, 55, 38, 61, 47, 12, 0]
        for (i, m) in minutes.enumerated() where m > 0 {
            guard let d = cal.date(byAdding: .day, value: i, to: start), d <= now else { continue }
            let sec = Double(m * 60)
            for (k, share) in [("today", 0.41), ("tails", 0.22), ("agent", 0.18), ("module:english", 0.04), ("module:sprint", 0.03),
                               ("meetings", 0.02), ("base", 0.01)] where i < 6 || k == "today" {
                s.addActive(sec * share, section: k, at: d)
            }
            for (src, n) in [(UsageStats.OpenSource.rightCommand, 6), (.menuBar, 2), (.notification, 1)] {
                for _ in 0..<n { s.addOpen(src, at: d) }
            }
            for _ in 0..<14 { s.addQuick(seconds: 1.5, at: d) }
        }
        stats = s
    }

    private func onTick() {
        let now = Date()
        let dt = now.timeIntervalSince(lastTick)
        lastTick = now
        guard !demo, NSApp.isActive, MainWindowController.shared.isKey else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0) ?? .mouseMoved)
        let m = AppModel.shared
        ensureLoaded()
        stats.addActive(min(dt, Self.tick * 2), section: m.moduleShown.map { "module:\($0)" } ?? m.tab.key, idle: idle, at: now)
        dirty = true
        if now.timeIntervalSince(lastSave) > 120 { flush() }
    }

    /// База змінилась (пісочниця, інша папка) — дописати стару і прочитати нову.
    private func ensureLoaded() {
        let r = AppModel.shared.lebase.root
        guard !demo, r != root else { return }
        flush()
        root = r; canWrite = false
        stats = Lebase(root: r).looksValid ? UsageStats.load(lebase: r) : UsageStats()
        Task.detached {
            // Пишемо лише в ігнорований git файл: у коміти й на GitHub статистика не піде.
            let git = (try? Shell.run(["git", "rev-parse", "--is-inside-work-tree"], cwd: r))?.stdout.trimmed == "true"
            let ok = !git || ((try? Shell.run(["git", "check-ignore", "-q", UsageStats.relativePath], cwd: r))?.ok ?? false)
            await MainActor.run { if UsageTracker.shared.root == r { UsageTracker.shared.canWrite = ok && Lebase(root: r).looksValid } }
        }
    }

    func flush() {
        guard !demo, dirty, canWrite, let root else { return }
        stats.prune(now: Date())
        let s = stats
        dirty = false; lastSave = Date()
        DispatchQueue.global(qos: .utility).async { try? s.save(lebase: root) }
    }
}
