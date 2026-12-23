import Foundation

/// Зв'язок action items міту з tasks.md: задача з міту має джерело «аппка, міт <ім'я файлу без .md>»,
/// а «чи вже в хвостах» шукаємо за нормалізованим текстом (ловить і старі рядки «— з міту …», і дописані руками).
public enum MeetingTasks {
    /// «**Я:** зробити X» → «зробити X»; «**Олег:** …» лишається з іменем.
    public static func cleanAction(_ t: String) -> String {
        let clean = t.replacingOccurrences(of: "**", with: "")
        return clean.replacingOccurrences(of: #"^Я[:\s—]+"#, with: "", options: .regularExpression).trimmed
    }

    public static func source(for meeting: MeetingFile) -> String {
        "аппка, міт \(meeting.stem)"
    }

    /// Ім'я файлу міту з джерела задачі: «02.11, аппка, міт 2026-11-02-x» → «2026-11-02-x».
    public static func meetingStem(inSource s: String) -> String? {
        guard let r = s.range(of: #"міт (\d{4}-\d{2}-\d{2}-[\p{L}\p{N}_-]+)"#, options: .regularExpression) else { return nil }
        return String(s[r].dropFirst(4))
    }

    /// Ключ для порівняння: лише літери й цифри в нижньому регістрі, перші 60 символів.
    public static func key(_ s: String) -> String {
        let scalars = cleanAction(s).lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        let words = String(scalars).split(separator: " ")
        return String(words.joined(separator: " ").prefix(60))
    }

    /// Задача (відкрита чи закрита), що вже відповідає цьому action item.
    /// `meeting` — ім'я файлу міту: тоді й задача з того самого міту, сформульована інакше (її записав Збір), —
    /// за спільними основами слів (`similar`), щоб «В Хвости» не дублювало хвіст.
    public static func existing(_ action: String, in doc: TasksDocument, meeting: String? = nil) -> TaskItem? {
        let k = key(action)
        guard k.count >= 8 else { return nil }
        let all = doc.sections.flatMap(\.items)
        if let t = all.first(where: { $0.isOpen && key($0.text).contains(k) }) ?? all.first(where: { key($0.text).contains(k) }) { return t }
        guard let meeting else { return nil }
        let same = all.filter { $0.parts.source.flatMap(meetingStem(inSource:)) == meeting }
        return same.first { $0.isOpen && similar(action, $0.text) } ?? same.first { similar(action, $0.text) }
    }

    /// Слова, що нічого не кажуть про суть пункту.
    static let stopwords: Set<String> = ["цього", "тижня", "після", "перед", "через", "треба", "можна", "також", "тільки", "лише", "окремо", "щоб"]

    /// Основи значущих слів: від 4 літер, перші 5 символів (грубо знімає відмінки: «інструкція» = «інструкцію»).
    static func stems(_ s: String) -> Set<String> {
        let scalars = cleanAction(s).lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return Set(String(scalars).split(separator: " ").map(String.init)
            .filter { $0.count >= 4 && !stopwords.contains($0) }
            .map { String($0.prefix(5)) })
    }

    /// Той самий пункт іншими словами: щонайменше 2 спільні основи і ≥ 60 % коротшого з двох.
    public static func similar(_ a: String, _ b: String) -> Bool {
        let x = stems(a), y = stems(b)
        let common = x.intersection(y).count
        guard common >= 2, let m = [x.count, y.count].min(), m > 0 else { return false }
        return Double(common) / Double(m) >= 0.6
    }
}

public extension MeetingFile {
    var stem: String { url.deletingPathExtension().lastPathComponent }
}

/// Галочка на action item прямо у файлі міту: `- [ ]` ↔ `- [x]`; пункт без чекбокса отримує `[x]`.
public enum MeetingEditor {
    /// `ordinal` — номер пункту (рядка `- ` / `* ` з початку) у секції «## Action items», з нуля.
    public static func setAction(_ ordinal: Int, done: Bool, in lines: [String]) -> [String]? {
        guard let header = lines.firstIndex(where: { $0.hasPrefix("## ") && String($0.dropFirst(3)).trimmed.lowercased().hasPrefix("action") }) else { return nil }
        var n = -1
        var i = header + 1
        while i < lines.count, !lines[i].hasPrefix("## "), !lines[i].hasPrefix("# ") {
            let l = lines[i]
            if l.hasPrefix("- ") || l.hasPrefix("* ") {
                n += 1
                if n == ordinal {
                    let marker = String(l.prefix(2))
                    var body = String(l.dropFirst(2))
                    if body.hasPrefix("[ ] ") || body.lowercased().hasPrefix("[x] ") { body = String(body.dropFirst(4)) }
                    var out = lines
                    out[i] = marker + (done ? "[x] " : "[ ] ") + body
                    return out
                }
            }
            i += 1
        }
        return nil
    }

    /// MAIN-05c, «для всіх пунктів цього міту»: `project: <code>` у frontmatter міту (заголовок `# …` може стояти перед ним).
    /// Є рядок `project:` — замінюється; є frontmatter без нього — дописується в кінець; немає — створюється. Решта файлу та сама.
    public static func setProject(_ code: String, in lines: [String]) -> [String] {
        var out = lines
        var start = 0
        if out.first?.hasPrefix("# ") == true {
            start = 1
            while start < out.count, out[start].trimmed.isEmpty { start += 1 }
        }
        if start < out.count, out[start].trimmed == "---",
           let end = out[(start + 1)...].firstIndex(where: { $0.trimmed == "---" }) {
            if let i = out[(start + 1)..<end].firstIndex(where: { $0.hasPrefix("project:") }) {
                out[i] = "project: \(code)"
            } else {
                out.insert("project: \(code)", at: end)
            }
            return out
        }
        // Без frontmatter: на самий верх (парсер `MeetingFile` читає і заголовок до frontmatter, і після).
        return ["---", "project: \(code)", "---"] + out
    }
}
