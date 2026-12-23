import Foundation

/// Розібраний рядок задачі: текст, джерело в дужках, коментарі й нотатки AI у хвості.
///
///     - [ ] <текст> (дд.мм, <джерело>) — коментар дд.мм: <текст> — AI дд.мм: <текст>
public struct TaskLineParts: Hashable, Sendable {
    public var text: String
    public var source: String?
    public var comments: [String]
    public var aiNotes: [String]

    static let suffixRE = NSRegularExpression(#"\s—\s(коментар|AI)\s(\d{1,2}\.\d{1,2}):\s"#)
    static let sourceRE = NSRegularExpression(#"\s*\((\d{1,2}\.\d{1,2}[^()]*)\)\s*$"#)

    public static func parse(_ rawBody: String) -> TaskLineParts {
        let body = strippingThread(rawBody)
        let ns = body as NSString
        let matches = suffixRE.matches(in: body, range: NSRange(location: 0, length: ns.length))
        var main = body
        var comments: [String] = []
        var ai: [String] = []
        if let first = matches.first {
            main = ns.substring(to: first.range.location)
            for (i, m) in matches.enumerated() {
                let start = m.range.location + m.range.length
                let end = i + 1 < matches.count ? matches[i + 1].range.location : ns.length
                let kind = ns.substring(with: m.range(at: 1))
                let date = ns.substring(with: m.range(at: 2))
                // MAIN-41a: лінк вкладення в коментарі — не текст, його показує скрепка рядка.
                let text = Attachments.stripping(ns.substring(with: NSRange(location: start, length: end - start)).trimmed)
                let entry = "\(date): \(text)"
                if kind == "AI" { ai.append(entry) } else { comments.append(entry) }
            }
        }
        var source: String?
        if let sm = main.firstMatch(sourceRE) {
            source = main.substring(sm.range(at: 1))
            main = (main as NSString).substring(to: sm.range.location)
        }
        return TaskLineParts(text: Attachments.stripping(main.trimmed), source: source, comments: comments, aiNotes: ai)
    }

    /// Звідки задачу приніс Збір: джерело без дати — «Telegram Acme» з «02.11, Telegram Acme».
    /// Додане в аппці (`аппка`, `аппка, міт …`), з inbox або без джерела — nil.
    public var collectedSource: String? {
        guard let s = source, let comma = s.firstIndex(of: ",") else { return nil }
        let name = String(s[s.index(after: comma)...]).trimmed
        let low = name.lowercased()
        if name.isEmpty || low.hasPrefix("аппка") || low.hasPrefix("inbox") || low.hasPrefix("quick-панель") { return nil }
        return name
    }
}

public struct TaskItem: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case open      // - [ ]
        case done      // - [x] YYYY-MM-DD — …
        case note      // - … (без чекбокса: «в циклі, не моє»)
    }

    public let lineIndex: Int
    public let rawLine: String
    /// Усе після маркера `- [ ] ` — переноситься в «Закрито» як є.
    public let body: String
    public let sectionTitle: String
    public let sectionKind: TasksSectionKind
    public let kind: Kind
    public let parts: TaskLineParts
    public let closedDate: String?
    public let deadline: DeadlineHint?

    public var id: String { "\(lineIndex)|\(rawLine)" }
    public var text: String { parts.text }
    public var project: ProjectCode? { sectionKind.project }
    public var isAI: Bool { sectionKind == .ai }
    public var isNotMine: Bool { sectionKind.isNotMine }
    public var isOpen: Bool { kind == .open }
    /// «чекає: Максим» — з тексту задачі, евристика.
    public var waitingFor: String? { WaitingDetector.detect(in: text) }

    /// Дата з джерела «(30.10, Slack DM Максим)» як Date (рік — найближчий у минулому).
    public func sourceDate(now: Date = Date()) -> Date? {
        guard let src = parts.source, let m = src.firstMatch(TaskItem.sourceDateRE),
              let d = Int(src.substring(m.range(at: 1)) ?? ""), let mo = Int(src.substring(m.range(at: 2)) ?? "") else { return nil }
        let cal = Calendar.local
        let year = cal.component(.year, from: now)
        guard let date = cal.date(from: DateComponents(year: year, month: mo, day: d)) else { return nil }
        return date > now ? cal.date(byAdding: .year, value: -1, to: date) : date
    }
    static let sourceDateRE = NSRegularExpression(#"^(\d{1,2})\.(\d{1,2})"#)

    /// «дд.мм» → Date у минулому (рік — найближчий, не з майбутнього).
    static func pastDate(_ s: String, now: Date) -> Date? {
        guard let m = s.firstMatch(sourceDateRE), let d = Int(s.substring(m.range(at: 1)) ?? ""),
              let mo = Int(s.substring(m.range(at: 2)) ?? "") else { return nil }
        let cal = Calendar.local
        guard let date = cal.date(from: DateComponents(year: cal.component(.year, from: now), month: mo, day: d)) else { return nil }
        return date > now ? cal.date(byAdding: .year, value: -1, to: date) : date
    }

    /// Хвіст без руху (MAIN-02e, смужка «N хвостів старші за 30 днів без руху»): відкритий, джерело старше `days`
    /// і жодного коментаря / AI-нотатки за цей час. Без дати джерела — не рахується.
    public func isStale(now: Date = Date(), days: Int = 30) -> Bool {
        guard isOpen, !isNotMine, let born = sourceDate(now: now),
              let edge = Calendar.local.date(byAdding: .day, value: -days, to: now), born < edge else { return false }
        let touched = (parts.comments + parts.aiNotes).compactMap { TaskItem.pastDate($0, now: now) }
        return !touched.contains { $0 >= edge }
    }
}

public struct TasksSection: Hashable, Sendable {
    public let title: String
    public let kind: TasksSectionKind
    public let headerLine: Int
    /// Індекс наступного заголовка або кінець файлу (не включно).
    public var endLine: Int
    public var items: [TaskItem]

    public var openItems: [TaskItem] { items.filter(\.isOpen) }
}

/// tasks.md цілком: рядки для round-trip і розібрані секції.
public struct TasksDocument: Sendable {
    public let lines: [String]
    public let sections: [TasksSection]

    static let closedRE = NSRegularExpression(#"^(\d{4}-\d{2}-\d{2})\s+—\s+(.*)$"#)

    public init(text: String, now: Date = Date()) {
        let lines = text.components(separatedBy: "\n")
        var sections: [TasksSection] = []
        var current: TasksSection?

        func flush(end: Int) {
            if var s = current { s.endLine = end; sections.append(s) }
            current = nil
        }

        for (i, line) in lines.enumerated() {
            if line.hasPrefix("## ") {
                flush(end: i)
                let title = String(line.dropFirst(3)).trimmed
                current = TasksSection(title: title, kind: TasksSectionKind(sectionTitle: title), headerLine: i, endLine: lines.count, items: [])
                continue
            }
            guard var sec = current else { continue }
            var kind: TaskItem.Kind
            var body: String
            var closedDate: String?
            if line.hasPrefix("- [ ] ") {
                kind = .open; body = String(line.dropFirst(6))
            } else if line.hasPrefix("- [x] ") || line.hasPrefix("- [X] ") {
                kind = .done; body = String(line.dropFirst(6))
                if let m = body.firstMatch(Self.closedRE), let d = body.substring(m.range(at: 1)), let rest = body.substring(m.range(at: 2)) {
                    closedDate = d; body = rest
                }
            } else if line.hasPrefix("- "), sec.kind != .closed {
                kind = .note; body = String(line.dropFirst(2))
            } else {
                continue
            }
            let parts = TaskLineParts.parse(body)
            let deadline = (kind == .open && !sec.kind.isNotMine) ? DeadlineDetector.detect(in: parts.text, now: now) : nil
            sec.items.append(TaskItem(lineIndex: i, rawLine: line, body: body, sectionTitle: sec.title, sectionKind: sec.kind,
                                      kind: kind, parts: parts, closedDate: closedDate, deadline: deadline))
            current = sec
        }
        flush(end: lines.count)
        self.lines = lines
        self.sections = sections
    }

    public var text: String { lines.joined(separator: "\n") }
    public var items: [TaskItem] { sections.flatMap(\.items) }
    public var openItems: [TaskItem] { items.filter(\.isOpen) }
    /// Мої відкриті: без «в циклі, не моє».
    public var myOpenItems: [TaskItem] { openItems.filter { !$0.isNotMine } }

    public func section(_ kind: TasksSectionKind) -> TasksSection? {
        sections.first { $0.kind == kind }
    }
}
