import Foundation

/// Розклад /zvodka: LaunchAgent, який просто відкриває `lebase://run/zvodka` у бандлі аппки.
/// Аппка підхоплює URL (запущена — через делегат, ні — launchd її стартує), запуск іде через звичайну чергу.
public struct ZvodkaSchedule: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var times: [String]        // "HH:mm"
    public var weekdaysOnly: Bool

    /// `lebase://run/zvodka` приходить від LaunchAgent, але відкрити його може будь-яке посилання. Тож з
    /// посилання — щонайбільше один Збір на слот розкладу: слот уже настав (до 12 год тому), після нього збору ще не було
    /// і посилання для цього слота ще не приймали. Інакше — ні (кнопка «Зібрати» в аппці — як завжди).
    public func linkTriggerAllowed(now: Date, lastRun: Date?, lastLinkSlot: Date?, calendar: Calendar = .current) -> Bool {
        guard let slot = lastSlot(before: now.addingTimeInterval(60), calendar: calendar),
              now.timeIntervalSince(slot) < 12 * 3600 else { return false }
        if let lastLinkSlot, lastLinkSlot >= slot { return false }
        if let lastRun, lastRun >= slot { return false }
        return true
    }

    /// Останній запланований момент до `now` (сьогодні або раніше, з урахуванням Пн–Пт) — для «при відкритті Mac, якщо пропущено».
    public func lastSlot(before now: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        for back in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: -back, to: calendar.startOfDay(for: now)) else { continue }
            let wd = calendar.component(.weekday, from: day)
            if weekdaysOnly, wd == 1 || wd == 7 { continue }
            let slots = times.compactMap { t -> Date? in
                let p = t.split(separator: ":").compactMap { Int($0) }
                guard p.count == 2 else { return nil }
                return calendar.date(bySettingHour: p[0], minute: p[1], second: 0, of: day)
            }.filter { $0 <= now }
            if let last = slots.max() { return last }
        }
        return nil
    }

    /// Наступний запланований момент після `now` (до тижня вперед, з урахуванням Пн–Пт) — «Збір · за розкладом 18:00» на «Сьогодні».
    public func nextSlot(after now: Date, calendar: Calendar = .current) -> Date? {
        guard enabled else { return nil }
        for ahead in 0..<8 {
            guard let day = calendar.date(byAdding: .day, value: ahead, to: calendar.startOfDay(for: now)) else { continue }
            let wd = calendar.component(.weekday, from: day)
            if weekdaysOnly, wd == 1 || wd == 7 { continue }
            let slots = times.compactMap { t -> Date? in
                let p = t.split(separator: ":").compactMap { Int($0) }
                guard p.count == 2 else { return nil }
                return calendar.date(bySettingHour: p[0], minute: p[1], second: 0, of: day)
            }.filter { $0 > now }
            if let first = slots.min() { return first }
        }
        return nil
    }

    public static let `default` = ZvodkaSchedule(enabled: false, times: ["09:00", "13:30", "18:00"], weekdaysOnly: true)
    public init(enabled: Bool, times: [String], weekdaysOnly: Bool) { self.enabled = enabled; self.times = times; self.weekdaysOnly = weekdaysOnly }

    /// «9:00, 13:30, 18» → ["09:00","13:30","18:00"]; сміття відкидається.
    public static func parseTimes(_ text: String) -> [String] {
        text.split(whereSeparator: { ",; ".contains($0) }).compactMap { raw -> String? in
            let parts = raw.split(separator: ":").map { Int($0) }
            guard let h = parts.first ?? nil, (0...23).contains(h) else { return nil }
            let m = parts.count > 1 ? (parts[1] ?? -1) : 0
            guard (0...59).contains(m) else { return nil }
            return String(format: "%02d:%02d", h, m)
        }
    }

    public var timesLabel: String { times.joined(separator: ", ") }
}

public enum LaunchAgent {
    public static let label = "dev.letrams.lebase.zvodka"
    /// До перейменування в Lebase — прибирається міграцією.
    public static let legacyLabel = "dev.letrams.zvod.zvodka"
    public static var plistURL: URL {
        URL(fileURLWithPath: NSHomeDirectory() + "/Library/LaunchAgents/\(label).plist")
    }

    /// Текст plist. `appBundle` — шлях до .app, щоб `open -a` знаходив саме цей бандл, а не стару реєстрацію схеми.
    public static func plist(schedule: ZvodkaSchedule, appBundle: URL, url: String = "lebase://run/zvodka") -> String {
        var intervals = ""
        let days = schedule.weekdaysOnly ? [1, 2, 3, 4, 5] : [0, 1, 2, 3, 4, 5, 6]
        for t in schedule.times {
            let hm = t.split(separator: ":").map { Int($0) ?? 0 }
            guard hm.count == 2 else { continue }
            for d in days {
                intervals += """
                        <dict>
                            <key>Hour</key><integer>\(hm[0])</integer>
                            <key>Minute</key><integer>\(hm[1])</integer>
                            <key>Weekday</key><integer>\(d)</integer>
                        </dict>

                """
            }
        }
        return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key><string>\(label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>/usr/bin/open</string>
                <string>-g</string>
                <string>-a</string>
                <string>\(xml(appBundle.path))</string>
                <string>\(xml(url))</string>
            </array>
            <key>StartCalendarInterval</key>
            <array>
        \(intervals)    </array>
            <key>RunAtLoad</key><false/>
        </dict>
        </plist>

        """
    }

    private static func xml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
    }

    private static var domain: String { "gui/\(getuid())" }

    public static var isInstalled: Bool { FileManager.default.fileExists(atPath: plistURL.path) }

    public static func install(schedule: ZvodkaSchedule, appBundle: URL) throws {
        try FileManager.default.createDirectory(at: plistURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try plist(schedule: schedule, appBundle: appBundle).write(to: plistURL, atomically: true, encoding: .utf8)
        _ = try? Shell.run(["launchctl", "bootout", "\(domain)/\(label)"])
        let r = try Shell.run(["launchctl", "bootstrap", domain, plistURL.path])
        guard r.ok else { throw GitError.failed("launchctl bootstrap", r.stderr.isEmpty ? r.stdout : r.stderr) }
    }

    /// Прибрати LaunchAgent зі старою назвою (Zvod). Повертає, чи був він.
    @discardableResult
    public static func removeLegacy() -> Bool {
        let url = URL(fileURLWithPath: NSHomeDirectory() + "/Library/LaunchAgents/\(legacyLabel).plist")
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        _ = try? Shell.run(["launchctl", "bootout", "\(domain)/\(legacyLabel)"])
        try? FileManager.default.removeItem(at: url)
        return true
    }

    public static func uninstall() throws {
        _ = try? Shell.run(["launchctl", "bootout", "\(domain)/\(label)"])
        if isInstalled { try FileManager.default.removeItem(at: plistURL) }
    }
}
