import Foundation

/// Звіти про падіння (Налаштування → Загальне → «Звіти про помилки», feedback.md): macOS кладе звіт падіння в
/// `~/Library/Logs/DiagnosticReports/<процес>-<час>.ips`. При наступному запуску аппка бере нові звіти своїх процесів
/// і з увімкненим перемикачем шле їх розробнику через ту саму чергу, що й відгук (`source: crash`). Шляхи в звіті
/// замінюються: домашня папка → «~», корінь бази → «<база>», приватні шляхи → «‹приватне›».
public enum CrashReports {
    /// Процеси Lebase: сама аппка і помічники в бандлі.
    public static let processes = ["Lebase", "lebase-mcp", "lebase-script"]
    /// Більше — обрізається (бекенд приймає технічні дані до 200 000 символів).
    public static let maxChars = 150_000

    public struct Report: Equatable, Sendable {
        public var url: URL
        public var modified: Date
    }

    /// Нові звіти процесів Lebase, старші за `since` не беруться; новіші — останніми.
    public static func find(in dir: URL, since: Date) -> [Report] {
        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.compactMap { u -> Report? in
            guard u.pathExtension == "ips", isOurs(u.lastPathComponent),
                  let d = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, d > since else { return nil }
            return Report(url: u, modified: d)
        }
        .sorted { $0.modified < $1.modified }
    }

    /// «Lebase-2026-11-17-230133.ips» — так; «LebaseHelper-…», «ServiceExtension-…» — ні.
    static func isOurs(_ name: String) -> Bool {
        processes.contains { name.hasPrefix($0 + "-") && name.dropFirst($0.count + 1).first?.isNumber == true }
    }

    /// Рядок для відгуку: «Lebase впала · EXC_BREAKPOINT (SIGTRAP)»; помічник — «lebase-mcp впав · …».
    public static func title(_ text: String, file: String) -> String {
        let proc = processes.first { file.hasPrefix($0 + "-") } ?? "Lebase"
        let verb = proc == "Lebase" ? "впала" : "впав"
        var kind = ""
        if let r = text.range(of: #""exception"\s*:\s*\{[^}]*\}"#, options: .regularExpression) {
            let ex = String(text[r])
            let type = capture(#""type"\s*:\s*"([A-Z_]+)""#, in: ex)
            let sig = capture(#""signal"\s*:\s*"([A-Z]+)""#, in: ex)
            kind = [type, sig.map { "(\($0))" }].compactMap { $0 }.joined(separator: " ")
        }
        return kind.isEmpty ? "\(proc) \(verb)" : "\(proc) \(verb) · \(kind)"
    }

    static func capture(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)), m.numberOfRanges > 1,
              let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    /// Шляхи людини в звіті — без імені й бази; приватне — не назвою.
    public static func sanitize(_ text: String, home: String, lebase: String, privatePaths: [String]) -> String {
        var s = text
        for p in privatePaths where !p.isEmpty {
            s = s.replacingOccurrences(of: (lebase as NSString).appendingPathComponent(p), with: "‹приватне›")
        }
        if !lebase.isEmpty { s = s.replacingOccurrences(of: lebase, with: "<база>") }
        if !home.isEmpty { s = s.replacingOccurrences(of: home, with: "~") }
        let user = (home as NSString).lastPathComponent
        if user.count > 2 { s = s.replacingOccurrences(of: "/Users/\(user)", with: "~") }
        if s.count > maxChars { s = String(s.prefix(maxChars)) + "\n… (обрізано)" }
        return s
    }
}
