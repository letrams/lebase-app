import SwiftUI
import ZvodCore

/// Текст рядка з tasks.md: markdown-лінки `[текст](url)`, голі URL і `код` — клікабельно/моноширинно.
struct RichText: View {
    let text: String
    var size: CGFloat = 14
    var color: Color = .primary
    /// Папка, від якої рахуються відносні лінки (`../meetings/x.md`); nil — корінь lebase.
    var base: URL? = nil

    var body: some View {
        Text(Self.attributed(text))
            .font(.z(size: size))
            .foregroundStyle(color)
            .tint(Z.accent)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { url in LinkRouter.open(url, base: base) })
    }

    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// Продуктивність (20.11): розбір markdown + детектор лінків + ключі Jira — десятки мс на список «Хвостів»,
    /// і кожен перемальований кадр (наведення, фільтр) робив це заново. Кеш за текстом; хвилина — щоб нові сайти Jira
    /// з дампів Борди підхоплювались.
    @MainActor private static var cache: [String: (at: Date, value: AttributedString)] = [:]

    @MainActor static func attributed(_ raw: String) -> AttributedString {
        let now = Date()
        if let c = cache[raw], now.timeIntervalSince(c.at) < 60 { return c.value }
        let v = build(raw)
        if cache.count > 3000 { cache.removeAll(keepingCapacity: true) }
        cache[raw] = (now, v)
        return v
    }

    private static func build(_ raw: String) -> AttributedString {
        let s = InlineMarks.prepare(raw)
        var a = (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                                   failurePolicy: .returnPartiallyParsedIfPossible)))
            ?? AttributedString(s)
        // Голі URL (https://…, www.…) — теж лінки, якщо markdown їх ще не позначив.
        markJira(&a)
        markClarify(&a)
        markFileLinks(&a)
        let plain = String(a.characters)
        guard let det = detector else { return a }
        for m in det.matches(in: plain, range: NSRange(plain.startIndex..., in: plain)) {
            guard let url = m.url, let r = Range(m.range, in: plain) else { continue }
            let matched = plain[r].lowercased()
            // Лише явні URL: «chart.example.cloud» чи «tasks.md» детектор теж вважає лінком — це зайве.
            guard matched.hasPrefix("http://") || matched.hasPrefix("https://") || matched.hasPrefix("www.") || matched.hasPrefix("mailto:") else { continue }
            let lo = a.characters.index(a.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: r.lowerBound))
            let hi = a.characters.index(lo, offsetBy: plain.distance(from: r.lowerBound, to: r.upperBound))
            if a[lo..<hi].runs.allSatisfy({ $0.link == nil }) {
                a[lo..<hi].link = url
            }
        }
        return a
    }

    /// APP-101, WEB-202 — лінк на борду, якщо markdown ще не зробив з нього лінк.
    private static func markJira(_ a: inout AttributedString) {
        let plain = String(a.characters)
        for k in InlineMarks.jiraKeys(in: plain) {
            let lo = a.characters.index(a.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: k.range.lowerBound))
            let hi = a.characters.index(lo, offsetBy: plain.distance(from: k.range.lowerBound, to: k.range.upperBound))
            if a[lo..<hi].runs.allSatisfy({ $0.link == nil }) { a[lo..<hi].link = k.url }
        }
    }

    /// MAIN-02k (5): шлях у коді, що веде на файл бази (`lebase-file:`), — акцентом і пунктиром знизу.
    private static func markFileLinks(_ a: inout AttributedString) {
        for run in a.runs where run.link?.scheme == ThreadFiles.linkScheme {
            a[run.range].foregroundColor = Z.accentText
            a[run.range].inlinePresentationIntent = .code   // шлях — кодом, як був
            a[run.range].underlineStyle = Text.LineStyle(pattern: .dot, color: Z.accentText)
        }
    }

    /// `⟦уточнити: …⟧` (з `<!-- уточнити -->`) — жовта плашка без дужок.
    private static func markClarify(_ a: inout AttributedString) {
        while let open = a.characters.firstIndex(of: InlineMarks.clarifyOpen),
              let close = a.characters[open...].firstIndex(of: InlineMarks.clarifyClose) {
            let inner = a.characters.index(after: open)..<close
            a[inner].backgroundColor = Color.yellow.opacity(0.28)
            a[inner].foregroundColor = Color(nsColor: .systemBrown)
            a.characters.remove(at: close)
            a.characters.remove(at: open)
        }
    }
}
