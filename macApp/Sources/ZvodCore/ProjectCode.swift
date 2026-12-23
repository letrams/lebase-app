import Foundation

/// Код сфери (проєкту): секція `## <назва>` у tasks.md, папка `projects/<code>/`, `code` у `.lebase/config.json` → `spheres`.
/// Список не закритий і не зашитий: сфери — з конфігу бази, назви й аліаси — `SphereAliases` (20.11).
public struct ProjectCode: Hashable, Codable, Sendable, Identifiable {
    public let code: String
    public init(_ code: String) { self.code = code }
    public var id: String { code }

    // Дошки Jira, поки вони зашиті в `JiraBoard` (зникнуть з вбудованим джерелом Jira, board.md).
    public static let work = ProjectCode("work")
    public static let shop = ProjectCode("shop")
    public static let me = ProjectCode("me")

    /// Сфери для вибору (Quick-панель, нова задача, параметри агента): спершу активні сфери конфігу в його порядку,
    /// далі знайдені в базі (секції tasks.md, папки `projects/`), без дублів і без архівних.
    public static func selectable(spheres: [String], archived: Set<String> = [], found: [ProjectCode]) -> [ProjectCode] {
        var out: [ProjectCode] = []
        for c in spheres where !archived.contains(c) {
            let p = ProjectCode(c)
            if !out.contains(p) { out.append(p) }
        }
        for p in found.map(\.normalized) where !out.contains(p) && !archived.contains(p.code) { out.append(p) }
        return out
    }

    /// Типова сфера, поки людина нічого не вибрала: перша активна з конфігу, інакше `me`.
    public static var preferred: ProjectCode { SphereAliases.first.map(ProjectCode.init) ?? .me }

    /// Код із назви секції чи папки: «Zvod Ideas» → `zvod-ideas`. Кирилиця — транслітерацією `Slug` (КМУ-2010),
    /// тож секція «## Університет» і сфера з кодом `Slug.make("Університет")` = `universytet` — одна сфера.
    public static func fromTitle(_ title: String) -> ProjectCode {
        let parts = Slug.transliterate(title.trimmed.lowercased()).split(whereSeparator: { $0.isWhitespace || $0 == "/" || $0 == "_" })
        return ProjectCode(parts.joined(separator: "-"))
    }

    /// Запасна назва для людей (назву сфери бере `sphereTitle` з конфігу): код.
    public var displayName: String { code }

    /// Аліас → код сфери (`project: pd` у міті при секції «## Shop / PD» — це shop); інакше як є.
    public var normalized: ProjectCode {
        guard let c = SphereAliases.current[code.lowercased()], c != code else { return self }
        return ProjectCode(c)
    }

    /// Заголовок нової секції tasks.md, коли секції цієї сфери ще немає (наявну `TasksEditor` знаходить за розбором): код.
    public var tasksSectionTitle: String { code }
}

/// Що означає секція `## …` у tasks.md.
public enum TasksSectionKind: Hashable, Sendable {
    case project(ProjectCode, notMine: Bool)
    case ai
    case closed
    case other(String)

    public init(sectionTitle: String) {
        var t = sectionTitle.trimmed
        var notMine = false
        if let r = t.range(of: " — ") {   // "Work — в циклі, не моє"
            let tail = t[r.upperBound...].lowercased()
            notMine = tail.contains("не моє") || tail.contains("не мое")
            t = String(t[..<r.lowerBound]).trimmed
        }
        switch t.lowercased() {
        case "закрито": self = .closed
        case "ai агенту", "ai": self = .ai
        case "": self = .other(t)
        default:
            // Сфера з конфігу (назва, код, аліас з «A / B»); «A / B» без конфігу — сфера A (B — її аліас);
            // інакше нова секція = нова сфера, без правок у коді.
            let head = t.components(separatedBy: " / ").first ?? t
            let code = SphereAliases.resolve(t) ?? SphereAliases.resolve(head)
            self = .project(code.map(ProjectCode.init) ?? .fromTitle(head), notMine: notMine)
        }
    }

    public var project: ProjectCode? {
        if case .project(let p, _) = self { return p }
        return nil
    }
    public var isNotMine: Bool {
        if case .project(_, let n) = self { return n }
        return false
    }
    public var sectionTitle: String {
        switch self {
        case .project(let p, let notMine): return notMine ? "\(p.tasksSectionTitle) — в циклі, не моє" : p.tasksSectionTitle
        case .ai: return "AI агенту"
        case .closed: return "Закрито"
        case .other(let t): return t
        }
    }
}
