import Foundation

public extension Calendar {
    /// Час аппки і бази — системний пояс Mac (17.11: раніше був зашитий Київ, а в іншому поясі час був хибний).
    /// Пояс береться щоразу заново: перелетів — аппка одразу показує й пише місцевий час.
    static var local: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        c.locale = Locale(identifier: "uk_UA")
        c.firstWeekday = 2
        return c
    }
}

public enum DateFormats {
    private static func make(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.timeZone = Calendar.local.timeZone
        f.dateFormat = format
        return f
    }
    /// "01.11" — як джерело в tasks.md
    public static let ddMM = make("dd.MM")
    public static let HHmm = make("HH:mm")
    public static let ddMMHHmm = make("dd.MM HH:mm")
    /// "2026-11-01" — як у «Закрито»
    public static let isoDay = make("yyyy-MM-dd")
    /// "неділя, 1 листопада"
    public static let longDay = make("EEEE, d MMMM")
    /// "3.11" — бейдж дедлайну
    public static let shortDM = make("d.MM")
    /// "пн 2.11"
    public static let weekdayDM = make("EEEEEE d.MM")
    public static let fileStamp = make("yyyy-MM-dd-HHmm")
    public static let iso8601: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()
}

extension NSRegularExpression {
    convenience init(_ pattern: String) {
        try! self.init(pattern: pattern, options: [])
    }
}

extension String {
    var nsRange: NSRange { NSRange(startIndex..., in: self) }
    func firstMatch(_ re: NSRegularExpression) -> NSTextCheckingResult? {
        re.firstMatch(in: self, range: nsRange)
    }
    func substring(_ r: NSRange) -> String? {
        guard r.location != NSNotFound, let range = Range(r, in: self) else { return nil }
        return String(self[range])
    }
    func replacing(_ re: NSRegularExpression, with template: String) -> String {
        re.stringByReplacingMatches(in: self, range: nsRange, withTemplate: template)
    }
    public var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
