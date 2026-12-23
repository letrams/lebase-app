import Foundation

/// Людські назви рядків «Історії змін» (`ST-01`) з повідомлень комітів, які пише аппка:
/// `хвости: закрито 2, +1` → «2 галочки, 1 нова задача». Повідомлення комітів не міняються — це лише відображення.
public enum CommitTitle {
    public static func human(_ subject: String, files: [String] = []) -> String {
        let s = subject.trimmed
        let low = s.lowercased()

        if low.hasPrefix("revert \""), s.hasSuffix("\"") {
            let inner = String(s.dropFirst(8).dropLast())
            return "Відкат: " + human(inner)
        }
        if low.hasPrefix("зводка") { return zvodka(files, manual: GitCommit.isManualZvodka(low)) }
        if low.hasPrefix("хвости:") {
            let parts = s.dropFirst("хвости:".count).split(separator: ",").map { tailsPart(String($0).trimmed) }
            return capitalized(parts.joined(separator: ", "))
        }
        if low.hasPrefix("хвости "), low.contains("порядок від агента") { return "Порада агента: порядок хвостів" }
        if let n = count(after: "міти: action items", in: low) { return "Міти: \(plural(n, "action item", "action items", "action items"))" }
        if let n = count(after: "inbox: розібрано", in: low) { return "Inbox: розібрано \(plural(n, "нотатку", "нотатки", "нотаток"))" }
        if low.hasPrefix("inbox "), low.contains("розібрано агентом") { return "Inbox розібрав агент" }
        if let n = count(after: "збір: розібрано", in: low) { return "Збір: розібрано \(plural(n, "знахідку", "знахідки", "знахідок"))" }
        if low.hasPrefix("тред «"), let r = s.range(of: "»: "), low.hasSuffix(" повідомл."),
           let n = Int(String(s[r.upperBound...].dropLast(" повідомл.".count)).trimmed) {
            return "Тред " + s[s.index(s.startIndex, offsetBy: 5)..<r.upperBound] + plural(n, "повідомлення", "повідомлення", "повідомлень")
        }
        if low.hasPrefix("агент ") || low.hasPrefix("агент:") { return "Агент: " + afterDatePrefix(s) }
        return capitalized(s)
    }

    /// Збір — що він зачепив, з файлів коміту: «Збір: хвости, 2 міти, календар».
    static func zvodka(_ files: [String], manual: Bool = false) -> String {
        var parts: [String] = []
        if files.contains("tasks.md") { parts.append("хвости") }
        let meetings = files.filter { $0.hasPrefix("meetings/") }.count
        if meetings > 0 { parts.append(plural(meetings, "міт", "міти", "мітів")) }
        let inbox = files.filter { $0.hasPrefix("inbox/") }.count
        if inbox > 0 { parts.append(plural(inbox, "нотатка", "нотатки", "нотаток")) }
        if files.contains(".lebase/calendar.json") { parts.append("календар") }
        if files.contains(".lebase/priority.json") { parts.append("порада агента") }
        if files.contains(where: { $0.hasPrefix("projects/") }) { parts.append("проєкти") }
        let head = manual ? "Збір вручну" : "Збір"
        return parts.isEmpty ? head : head + ": " + parts.joined(separator: ", ")
    }

    static func tailsPart(_ p: String) -> String {
        let l = p.lowercased()
        func n(_ prefix: String) -> Int? { l.hasPrefix(prefix) ? Int(String(l.dropFirst(prefix.count)).trimmed) : nil }
        if let k = n("закрито") { return plural(k, "галочка", "галочки", "галочок") }
        if let k = n("ai агенту +") { return plural(k, "задача агенту", "задачі агенту", "задач агенту") }
        if let k = n("inbox +") { return plural(k, "нотатка", "нотатки", "нотаток") }
        if let k = n("action items") { return plural(k, "action item", "action items", "action items") + " у мітах" }
        if let k = n("збір") { return plural(k, "знахідка збору", "знахідки збору", "знахідок збору") }
        if let k = n("треди +") { return plural(k, "повідомлення", "повідомлення", "повідомлень") + " у тредах" }
        if let k = n("+") { return plural(k, "нова задача", "нові задачі", "нових задач") }
        return p
    }

    private static func count(after prefix: String, in low: String) -> Int? {
        guard low.hasPrefix(prefix) else { return nil }
        return Int(String(low.dropFirst(prefix.count)).trimmed)
    }

    /// «агент 08.11: зроби X» → «зроби X».
    private static func afterDatePrefix(_ s: String) -> String {
        guard let c = s.firstIndex(of: ":") else { return s }
        return String(s[s.index(after: c)...]).trimmed
    }

    private static func capitalized(_ s: String) -> String {
        guard let f = s.first else { return s }
        return f.uppercased() + s.dropFirst()
    }

    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        AboutContext.plural(n, one, few, many)
    }
}
