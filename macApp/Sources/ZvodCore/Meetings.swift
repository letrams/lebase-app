import Foundation

public struct MeetingSummary: Identifiable, Hashable, Sendable {
    public let url: URL
    public let date: String
    public let title: String
    public let project: String?
    public var id: String { url.path }
}

/// meetings/YYYY-MM-DD-<project>-<slug>.md — лише читання для списку «Останні міти».
public enum Meetings {
    static let nameRE = NSRegularExpression(#"^(\d{4}-\d{2}-\d{2})-(.+)\.md$"#)
    static let projectRE = NSRegularExpression(#"(?m)^project:\s*\[?([a-z-]+)"#)

    public static func recent(lebase: URL, limit: Int = 6) -> [MeetingSummary] {
        let dir = lebase.appendingPathComponent("meetings")
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        let dated = names.compactMap { name -> (String, String, String)? in
            guard let m = name.firstMatch(nameRE), let d = name.substring(m.range(at: 1)), let rest = name.substring(m.range(at: 2)) else { return nil }
            return (d, rest, name)
        }.sorted { $0.0 > $1.0 || ($0.0 == $1.0 && $0.2 > $1.2) }
        return dated.prefix(limit).compactMap { date, rest, name in
            let url = dir.appendingPathComponent(name)
            guard BasePath.isPublic(url, root: lebase), let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
            let title = text.components(separatedBy: "\n").first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)).trimmed }
            let project = text.firstMatch(projectRE).flatMap { text.substring($0.range(at: 1)) } ?? rest.split(separator: "-").first.map(String.init)
            return MeetingSummary(url: url, date: date, title: title ?? rest, project: project)
        }
    }
}
