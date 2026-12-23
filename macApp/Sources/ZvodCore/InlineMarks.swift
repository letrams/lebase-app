import Foundation

/// Що підсвічувати в тексті md поверх markdown: `<!-- уточнити: … -->` — жовта плашка, решта HTML-коментарів
/// (`<!-- t:… -->`) — геть; ключі Jira (APP-101, WEB-202, PD-12) — лінки на свою борду.
public enum InlineMarks {
    public static let clarifyOpen: Character = "\u{27E6}"   // ⟦
    public static let clarifyClose: Character = "\u{27E7}"  // ⟧

    static let clarifyRE = NSRegularExpression(#"<!--\s*уточнити\s*:?\s*(.*?)\s*-->"#)
    static let commentRE = NSRegularExpression(#"\s*<!--.*?-->"#)

    /// `<!-- уточнити: X -->` → `⟦уточнити: X⟧`, інші коментарі прибрано.
    public static func prepare(_ text: String) -> String {
        guard text.contains("<!--") else { return text }
        var out = ""
        var last = text.startIndex
        for m in clarifyRE.matches(in: text, range: text.nsRange) {
            guard let r = Range(m.range, in: text) else { continue }
            out += text[last..<r.lowerBound]
            let note = text.substring(m.range(at: 1))?.trimmed ?? ""
            out += "\(clarifyOpen)уточнити\(note.isEmpty ? "" : ": " + note)\(clarifyClose)"
            last = r.upperBound
        }
        out += text[last...]
        return out.replacing(commentRE, with: "")
    }

    static let jiraRE = NSRegularExpression(#"(?<![\w/-])([A-Z][A-Z0-9]{1,6})-(\d{1,6})(?![\w-])"#)

    /// Префікс ключа Jira → сайт. Не зашитий (20.11): аппка бере з дампів Борди в базі (`JiraSites.scan`), тож
    /// `WEB-12` стає лінком лише в того, чия Jira має проєкт WEB.
    private static let sitesLock = NSLock()
    nonisolated(unsafe) private static var storedSites: [String: String] = [:]
    public static var jiraSites: [String: String] {
        get { sitesLock.lock(); defer { sitesLock.unlock() }; return storedSites }
        set { sitesLock.lock(); storedSites = newValue; sitesLock.unlock() }
    }

    /// Ключі Jira з відомих борд: діапазон у тексті і лінк.
    public static func jiraKeys(in text: String) -> [(range: Range<String.Index>, url: URL)] {
        let sites = jiraSites
        guard !sites.isEmpty else { return [] }
        return jiraRE.matches(in: text, range: text.nsRange).compactMap { m in
            guard let r = Range(m.range, in: text), let prefix = text.substring(m.range(at: 1)),
                  let site = sites[prefix], let url = URL(string: "https://\(site)/browse/\(text[r])") else { return nil }
            return (r, url)
        }
    }
}
