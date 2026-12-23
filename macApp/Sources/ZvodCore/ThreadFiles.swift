import Foundation

/// MAIN-02k (25.11): під відповіддю агента в треді — «ЗМІНИВ ЦЕЙ ХІД», файли цього ходу.
/// Відповідь треда (`TaskThread.Message`, час — хвилина кінця ходу) ↔ запис запуску (`AgentRunRecord` з `threadId`
/// і `endedAt` у тій самій хвилині): звідти `changedFiles` і `committed`. Що сталося з файлом і +N −M — з коміту ходу
/// (`git show --name-status` / `--numstat`); без коміту (автозбереження вимкнено) — за наявністю файла на диску.
public enum ThreadFiles {
    public enum Change: String, Equatable, Sendable {
        case created, modified, deleted, writing

        public var label: String {
            switch self {
            case .created: return "створено"
            case .modified: return "змінено"
            case .deleted: return "видалено"
            case .writing: return "пишу…"
            }
        }
    }

    public struct Entry: Equatable, Sendable, Identifiable {
        public var path: String
        public var change: Change
        public var added: Int?
        public var removed: Int?
        public var id: String { path }
        public var name: String { (path as NSString).lastPathComponent }
        /// Тека зі скісною рискою в кінці: «projects/crm/»; корінь бази — «».
        public var folder: String {
            let d = (path as NSString).deletingLastPathComponent
            return d.isEmpty ? "" : d + "/"
        }
        public init(path: String, change: Change, added: Int? = nil, removed: Int? = nil) {
            self.path = path; self.change = change; self.added = added; self.removed = removed
        }
    }

    /// До стількох рядків, далі «ще N файлів ›».
    public static let visibleLimit = 4

    /// Що показувати: файли бази без службового `.lebase/` (файл самого треда, черга, стенограми).
    public static func visible(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        return paths.filter { !$0.hasPrefix(".lebase/") && !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Відповідь → запуск, що її дав: той самий тред, кінець ходу — у хвилині відповіді. Кілька відповідей в одній
    /// хвилині (короткі ходи підряд) — по черзі за часом кінця: кожен запуск дістається лише одній відповіді.
    public static func match(_ messages: [TaskThread.Message], thread id: String, runs: [AgentRunRecord]) -> [Int: AgentRunRecord] {
        let mine = runs.filter { $0.kind.threadId == id && $0.endedAt != nil }.sorted { $0.endedAt! < $1.endedAt! }
        var used = Set<String>(), out: [Int: AgentRunRecord] = [:]
        for (i, m) in messages.enumerated() where m.author != .me {
            let start = m.at, end = m.at.addingTimeInterval(60)
            if let r = mine.first(where: { !used.contains($0.id) && $0.endedAt! >= start && $0.endedAt! < end }) {
                used.insert(r.id); out[i] = r
            }
        }
        return out
    }

    /// Імена файлів запусків тредів (`<yyyy-MM-dd-HHmm>-thread.jsonl`), що могли закінчитись у [from, to]:
    /// старт не пізніше `to` і не раніше ніж за 6 год до `from` (хід довшим не буває).
    public static func candidateRunNames(_ names: [String], from: Date, to: Date) -> [String] {
        let lo = DateFormats.fileStamp.string(from: from.addingTimeInterval(-6 * 3600))
        let hi = DateFormats.fileStamp.string(from: to)
        return names.filter { n in
            guard n.hasSuffix("-thread.jsonl") else { return false }
            let stamp = String(n.prefix(15))
            return stamp >= lo && stamp <= hi
        }.sorted()
    }

    /// Розбір `git show --format= --no-renames --name-status <sha> -- <paths>` і `--numstat` того самого.
    public static func parse(nameStatus: String, numstat: String, order: [String]) -> [Entry] {
        var change: [String: Change] = [:]
        for line in nameStatus.split(separator: "\n") {
            let p = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard p.count == 2 else { continue }
            switch p[0].first {
            case "A": change[p[1]] = .created
            case "D": change[p[1]] = .deleted
            default: change[p[1]] = .modified
            }
        }
        var counts: [String: (Int?, Int?)] = [:]
        for line in numstat.split(separator: "\n") {
            let p = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard p.count == 3 else { continue }
            counts[p[2]] = (Int(p[0]), Int(p[1]))   // «-» у бінарних — без чисел
        }
        return order.compactMap { path in
            guard let c = change[path] else { return nil }
            let n = counts[path]
            return Entry(path: path, change: c, added: c == .modified ? n?.0 : nil, removed: c == .modified ? n?.1 : nil)
        }
    }

    /// Без коміту (автозбереження вимкнено, коміт не вдався): лише «змінено» / «видалено» за наявністю на диску.
    public static func uncommitted(_ paths: [String], exists: (String) -> Bool) -> [Entry] {
        paths.map { Entry(path: $0, change: exists($0) ? .modified : .deleted) }
    }

    /// Хід ще йде (MAIN-02k «ПИШЕ ЗАРАЗ»): файли бази, які агент уже записав (Edit / Write, відносні шляхи), — «пишу…».
    public static func live(_ written: [String]) -> [Entry] {
        visible(written.filter { !$0.hasPrefix("/") }).map { Entry(path: $0, change: .writing) }
    }

    /// Схема посилання на файл бази з треда: `lebase-file:<шлях>?thread=<id>&index=N` — відкриває аппка сама (`LinkRouter`).
    public static let linkScheme = "lebase-file"

    /// Markdown відповіді: `шлях` у коді → `[`шлях`](<url>)`, якщо `link` дав адресу. Код у ``` блоках, уже посилання
    /// (`[`x`](…)`) і подвійні бектики не чіпаємо.
    public static func linkify(_ markdown: String, link: (String) -> String?) -> String {
        var fenced = false
        let re = try! NSRegularExpression(pattern: #"(?<![\[`])`([^`\n]+)`(?![`\]])"#)
        return markdown.components(separatedBy: "\n").map { line -> String in
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { fenced.toggle(); return line }
            guard !fenced, line.contains("`") else { return line }
            var out = line
            for m in re.matches(in: line, range: NSRange(line.startIndex..., in: line)).reversed() {
                guard let inner = Range(m.range(at: 1), in: line), let url = link(String(line[inner])),
                      let target = Range(m.range, in: out) else { continue }
                out.replaceSubrange(target, with: "[`\(line[inner])`](\(url))")
            }
            return out
        }.joined(separator: "\n")
    }

    /// Шлях у `коді` з тексту відповіді — посилання, якщо такий файл є в базі (MAIN-02k, 5). Поза базою (`~/…`, `/…`, `..`),
    /// з пробілами чи без розширення — ні.
    public static func linkablePath(_ code: String, exists: (String) -> Bool) -> String? {
        var s = code.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("./") { s.removeFirst(2) }
        guard !s.isEmpty, !s.hasPrefix("/"), !s.hasPrefix("~"), !s.contains(" "), !s.contains("://"),
              !s.split(separator: "/").contains(".."), (s as NSString).pathExtension.count >= 1,
              !s.hasPrefix(".lebase/") else { return nil }
        return exists(s) ? s : nil
    }
}
