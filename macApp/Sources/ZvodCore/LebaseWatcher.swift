import Foundation
import CoreServices

/// FSEvents на корінь lebase. Свої записи ігноруються (kFSEventStreamCreateFlagIgnoreSelf) —
/// після власного запису аппка перечитує сама.
public final class LebaseWatcher {
    private var stream: FSEventStreamRef?
    private let root: URL
    private let latency: TimeInterval
    private let queue = DispatchQueue(label: "zvod.fsevents")
    public var onChange: (([String]) -> Void)?

    public init(root: URL, latency: TimeInterval = 0.4) {
        self.root = root
        self.latency = latency
    }

    deinit { stop() }

    /// Події, на які не треба перечитувати базу: лише .git/, журнали запусків .lebase/runs/, черга .lebase/queue.json
    /// і статистика .lebase/stats.json.
    public static func onlyNoise(_ paths: [String]) -> Bool {
        !paths.isEmpty && paths.allSatisfy { $0.contains("/.git/") || $0.hasSuffix("/.git") || $0.contains("/.lebase/runs/") || $0.contains("/" + AgentQueueFile.relativePath) || $0.hasSuffix("/" + UsageStats.relativePath) || $0.hasSuffix("/" + FirstRun.relativePath) || $0.hasSuffix("/" + MacCalendar.zvodkaPath) }
    }

    /// ST-41a: змінились налаштування Claude Code у базі (`AgentPrivacy.agentConfigFiles`: `.claude/settings*.json`,
    /// `.claude/hooks/…`, `.mcp.json`) — перевірку стану аппки треба перезапустити одразу, не чекати перезапуску (19.11).
    public static func touchesAgentConfig(_ paths: [String], root: URL) -> Bool {
        let base = root.standardizedFileURL.path + "/"
        return paths.contains { p in
            guard p.hasPrefix(base) else { return false }
            let rel = String(p.dropFirst(base.count))
            return AgentPrivacy.agentConfigFiles.contains { rel == $0 || rel.hasPrefix($0 + "/") }
        }
    }

    public func start() {
        guard stream == nil else { return }
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info, count > 0 else { return }
            let me = Unmanaged<LebaseWatcher>.fromOpaque(info).takeUnretainedValue()
            let arr = unsafeBitCast(paths, to: CFArray.self) as? [String] ?? []
            me.onChange?(arr)
        }
        var ctx = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagIgnoreSelf)
        guard let s = FSEventStreamCreate(nil, callback, &ctx, [root.path] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }
}
