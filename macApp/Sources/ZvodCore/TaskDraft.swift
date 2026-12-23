import Foundation

/// Що аппка зрозуміла з тексту нової задачі до ↵ (task-create.md, MAIN-41): сфера з `#назви`, дедлайн і «чекаю» зі слів,
/// «агенту:» на початку. У файл іде текст як написано, крім `#сфери` і префікса «агенту:».
public struct TaskDraft: Equatable, Sendable {
    /// Звідки взялась сфера — підпис у чипі «Фриланс · з #фриланс» / «· фокус».
    public enum SphereReason: Equatable, Sendable {
        case tag(String)
        case focus
        case current
    }

    /// Текст для рядка tasks.md (ще не склеєний у один рядок — це робить `TasksEditor.add`).
    public let text: String
    public let project: ProjectCode
    public let reason: SphereReason
    public let deadline: DeadlineHint?
    /// «чекаю: акт» (я чекаю) або «чекає: Андрій» (з `WaitingDetector`).
    public let waiting: String?
    /// «агенту:» на початку — у секцію «AI агенту».
    public let toAgent: Bool
    /// Кілька рядків — підказка «Задача — один рядок…».
    public let isMultiline: Bool

    public var isEmpty: Bool { text.trimmed.isEmpty }

    /// Куди лягає рядок.
    public func section(agent: Bool = false) -> TasksSectionKind {
        toAgent || agent ? .ai : .project(project, notMine: false)
    }

    static let tagRE = NSRegularExpression(#"(?:^|(?<=[\s(]))#([\p{L}\p{N}_-]+)"#)
    static let agentRE = NSRegularExpression(#"(?i)^\s*(?:агенту|AI агенту|агент)\s*:\s*"#)
    static let waitRE = NSRegularExpression(#"(?:^|[\s(,;])[Чч]екаю(?:\s*:\s*|\s+)([^,.;—#()\n]+)"#)

    /// `focus` — фокус-проєкт, якщо увімкнено ⌘⇧S; `current` — секція, в якій відкрито поле, або остання вибрана.
    public static func parse(text raw: String, spheres: [LebaseConfig.Sphere], focus: ProjectCode?, current: ProjectCode,
                             now: Date = Date(), calendar: Calendar = .local) -> TaskDraft {
        var text = raw
        var toAgent = false
        if let m = text.firstMatch(agentRE), let r = Range(m.range, in: text) {
            text.removeSubrange(r)
            toAgent = true
        }

        var project: ProjectCode?
        var reason = SphereReason.current
        for m in text.matches(tagRE) {
            guard let tag = text.substring(m.range(at: 1)), let p = sphere(forTag: tag, in: spheres),
                  let r = Range(m.range, in: text) else { continue }
            project = p
            reason = .tag(tag)
            text = removing(r, from: text)
            break
        }
        if project == nil, let focus { project = focus; reason = .focus }

        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return TaskDraft(text: text.trimmed, project: project ?? current, reason: reason,
                         deadline: DeadlineDetector.detect(in: flat, now: now, calendar: calendar),
                         waiting: waiting(in: flat), toAgent: toAgent,
                         isMultiline: text.trimmed.contains("\n"))
    }

    /// `#фриланс`, `#Freelance`, `#home` → сфера за назвою або кодом, без регістру. Архівні не вибираються.
    public static func sphere(forTag tag: String, in spheres: [LebaseConfig.Sphere]) -> ProjectCode? {
        let t = tag.lowercased()
        func squash(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
        let active = spheres.filter { !$0.isArchived }
        if let s = active.first(where: { $0.code.lowercased() == t || $0.title.lowercased() == t }) { return ProjectCode(s.code) }
        if let s = active.first(where: { squash($0.title) == squash(t) || squash($0.code) == squash(t)
            || ProjectCode.fromTitle($0.title).code == t }) { return ProjectCode(s.code) }
        return nil
    }

    /// «чекаю акт» / «чекаю: Андрій» → «чекаю: акт»; інакше «чекає: Максим» за евристикою `WaitingDetector`.
    static func waiting(in text: String) -> String? {
        if let m = text.firstMatch(waitRE), let what = text.substring(m.range(at: 1))?.trimmed, !what.isEmpty {
            let short = what.count > 32 ? String(what.prefix(32)).trimmed + "…" : what
            return "чекаю: \(short)"
        }
        return WaitingDetector.detect(in: text).map { "чекає: \($0)" }
    }

    /// Прибрати `#тег` разом із зайвим пробілом.
    static func removing(_ r: Range<String.Index>, from s: String) -> String {
        var out = s
        out.removeSubrange(r)
        while out.contains("  ") { out = out.replacingOccurrences(of: "  ", with: " ") }
        out = out.replacingOccurrences(of: " ,", with: ",").replacingOccurrences(of: " .", with: ".")
        return out
    }

    /// Підпис дедлайну в чипі: «пт 13.11»; без дати — слова як є.
    public static func deadlineLabel(_ h: DeadlineHint, calendar: Calendar = .local) -> String {
        guard let d = h.date else { return h.label }
        let wd = ["нд", "пн", "вт", "ср", "чт", "пт", "сб"][calendar.component(.weekday, from: d) - 1]
        return "\(wd) \(calendar.component(.day, from: d)).\(String(format: "%02d", calendar.component(.month, from: d)))"
    }
}

/// Схожа відкрита задача — щоб замість мовчазного дубля запропонувати коментар (MAIN-41).
public enum SimilarTask {
    /// Той самий нормалізований початок (ключ `MeetingTasks.key`) або висока схожість слів.
    public static func find(_ text: String, in doc: TasksDocument) -> TaskItem? {
        let k = MeetingTasks.key(text)
        guard k.count >= 8 else { return nil }
        let open = doc.openItems
        if let t = open.first(where: { let o = MeetingTasks.key($0.text); return o.hasPrefix(k) || (o.count >= 8 && k.hasPrefix(o)) }) {
            return t
        }
        let mine = stems(text)
        guard mine.count >= 2 else { return nil }
        var best: (TaskItem, Double)?
        for t in open {
            let s = score(mine, stems(t.text))
            if s >= 0.7, s > (best?.1 ?? 0) { best = (t, s) }
        }
        return best?.0
    }

    /// Частка спільних основ від меншого набору; щонайменше 3 спільні (або всі, якщо в коротшому 2).
    static func score(_ a: Set<String>, _ b: Set<String>) -> Double {
        let small = min(a.count, b.count)
        guard small >= 2 else { return 0 }
        let common = a.intersection(b).count
        guard common >= min(3, small) else { return 0 }
        return Double(common) / Double(small)
    }

    static let stop: Set<String> = ["для", "щоб", "або", "та", "про", "що", "як", "все", "вже", "ще", "the", "and"]

    /// Слова від 3 літер, без службових; основа — перші 5 літер (рахунок/рахунку → «рахун»).
    static func stems(_ s: String) -> Set<String> {
        Set(MeetingTasks.key(s).split(separator: " ").map(String.init)
            .filter { $0.count >= 3 && !stop.contains($0) && !$0.allSatisfy(\.isNumber) }
            .map { String($0.prefix(5)) })
    }
}

extension String {
    func matches(_ re: NSRegularExpression) -> [NSTextCheckingResult] {
        re.matches(in: self, range: NSRange(startIndex..., in: self))
    }
}
