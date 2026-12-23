import Foundation
import CoreGraphics

/// Шляхи всередині папки lebase. Аппка не має своєї БД — усе тут.
public struct Lebase: Hashable, Sendable {
    public let root: URL
    public init(root: URL) { self.root = root }

    public var tasks: URL { root.appendingPathComponent("tasks.md") }
    public var index: URL { root.appendingPathComponent("index.md") }
    public var inbox: URL { root.appendingPathComponent("inbox") }
    public var meetings: URL { root.appendingPathComponent("meetings") }
    /// Службова папка аппки всередині lebase: runs/, calendar.json, пізніше modules/.
    public var dotDir: URL { root.appendingPathComponent(".lebase") }
    public var calendarFile: URL { dotDir.appendingPathComponent("calendar.json") }
    /// Порада агента, в якому порядку робити хвости (`PriorityFile`).
    public var priorityFile: URL { dotDir.appendingPathComponent("priority.json") }
    /// Стан Збору (`since`): вбудований скіл пише `.lebase/zvodka/state.json`; свій скіл у базі — ще й поруч із собою.
    public var zvodkaState: URL {
        let new = root.appendingPathComponent(ZvodkaSkill.statePath)
        let old = root.appendingPathComponent(".claude/skills/zvodka/state.json")
        guard FileManager.default.fileExists(atPath: old.path) else { return new }
        guard FileManager.default.fileExists(atPath: new.path) else { return old }
        let m: (URL) -> Date = { ((try? FileManager.default.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date) ?? .distantPast }
        return m(new) >= m(old) ? new : old
    }

    public static let defaultRoot = URL(fileURLWithPath: NSHomeDirectory() + "/Projects/lebase")

    public var looksValid: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: tasks.path) && fm.fileExists(atPath: index.path)
    }
}

public enum ClaudeCLI {
    public static func locate() -> URL? {
        let home = NSHomeDirectory()
        // «Вказати шлях…» з банера «Claude Code не знайдено» — свій шлях першим.
        if let custom = UserDefaults.standard.string(forKey: "claudePathCustom"), FileManager.default.isExecutableFile(atPath: custom) {
            return URL(fileURLWithPath: custom)
        }
        return candidates(home: home, path: ProcessInfo.processInfo.environment["PATH"])
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// Де шукати `claude`: звичні місця інсталяторів, потім кожна тека з `PATH` (аппка з Finder отримує короткий PATH,
    /// із термінала — повний; nvm / volta / asdf ставлять `claude` саме туди). Без повторів, порядок — пріоритет.
    public static func candidates(home: String, path: String?) -> [URL] {
        var out: [String] = [
            "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
            home + "/.local/bin/claude", home + "/.claude/local/claude",
        ]
        for dir in (path ?? "").split(separator: ":") where !dir.isEmpty {
            let d = (String(dir) as NSString).expandingTildeInPath
            let c = (d as NSString).appendingPathComponent("claude")
            if !out.contains(c) { out.append(c) }
        }
        return out.map { URL(fileURLWithPath: $0) }
    }
}

/// ST-20 (20.11): поріг ширини з гістерезисом ±20 pt (смуга 40 pt) — вигляд вікна не скаче, коли тягнеш край біля порогу.
/// ST-20 (26.11): розмір і положення головного вікна — окремо для кожного набору екранів (ноутбук сам / з монітором вдома /
/// з іншим в офісі). Ключ — з рамок екранів (порядок не важить), стабільний між запусками (FNV-1a, не `Hasher`).
public enum ScreenSetKey {
    public static let base = "ZvodMain"

    public static func name(frames: [CGRect]) -> String {
        guard !frames.isEmpty else { return base }
        let desc = frames.map { "\(Int($0.minX)),\(Int($0.minY)),\(Int($0.width))x\(Int($0.height))" }.sorted().joined(separator: ";")
        var h: UInt64 = 0xcbf29ce484222325
        for b in desc.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return base + "-" + String(h, radix: 36)
    }
}

public enum WidthHysteresis {
    /// `below` — зараз «нижче порогу» (nil — ще не визначено, тоді звичайне порівняння).
    public static func below(_ width: Double, threshold: Double, current: Bool?, margin: Double = 20) -> Bool {
        guard let current else { return width < threshold }
        return current ? width < threshold + margin : width < threshold - margin
    }
}
