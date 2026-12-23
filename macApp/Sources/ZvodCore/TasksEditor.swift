import Foundation

public enum TasksEditError: Error, LocalizedError {
    case itemNotFound(String)
    public var errorDescription: String? {
        switch self {
        // Довгий рядок задачі в картці помилки — до 80 символів (10.11: картка на пів екрана).
        case .itemNotFound(let t): return "Рядка «\(t.count > 80 ? String(t.prefix(80)).trimmingCharacters(in: .whitespaces) + "…" : t)» більше немає в tasks.md"
        }
    }
}

/// Правки tasks.md як чисті функції над рядками. Запис — через SafeFile.
public enum TasksEditor {
    /// Задача в tasks.md — завжди один рядок. Вставлений багаторядковий текст: порожні рядки геть,
    /// маркери списку «- » / «* » прибрати, абзаци й пункти з'єднати через «; ».
    public static func singleLine(_ text: String) -> String {
        let parts = text.components(separatedBy: .newlines)
            .map { $0.trimmed }
            .filter { !$0.isEmpty }
            .map { line -> String in
                var l = line
                if let r = l.range(of: #"^(?:[-*•]\s+|\d+[.)]\s+)"#, options: .regularExpression) { l.removeSubrange(r) }
                return l.trimmed
            }
        var out = ""
        for p in parts {
            if out.isEmpty { out = p; continue }
            out += (out.hasSuffix(":") || out.hasSuffix(";") || out.hasSuffix(",") ? " " : "; ") + p
        }
        return out
    }

    /// У «Закрито» вже є цей рядок: `- [x] YYYY-MM-DD — <рядок як був> …`.
    public static func isClosed(_ item: TaskItem, in lines: [String]) -> Bool {
        let body = item.body
        guard !body.isEmpty else { return false }
        return lines.contains { $0.hasPrefix("- [x] ") && $0.contains(" — " + body) }
    }

    /// Рядок за індексом, якщо він не зсунувся; інакше шукаємо той самий текст.
    public static func locate(_ item: TaskItem, in lines: [String]) -> Int? {
        if item.lineIndex < lines.count, lines[item.lineIndex] == item.rawLine { return item.lineIndex }
        return lines.firstIndex(of: item.rawLine)
    }

    /// Галочка: рядок → у «Закрито» з датою, як робив артефакт.
    /// Вже закрита (галочка двічі: відкладена під час запуску агента і ще раз; тред і рядок) — без змін, не помилка.
    public static func complete(_ item: TaskItem, in doc: TasksDocument, at now: Date = Date()) throws -> [String] {
        var lines = doc.lines
        guard let idx = locate(item, in: lines) else {
            if isClosed(item, in: lines) { return lines }
            throw TasksEditError.itemNotFound(item.text)
        }
        lines.remove(at: idx)
        let newLine = "- [x] \(DateFormats.isoDay.string(from: now)) — \(item.body) (галочка в аппці \(DateFormats.HHmm.string(from: now)))"
        if let header = lines.firstIndex(where: { $0.hasPrefix("## ") && TasksSectionKind(sectionTitle: String($0.dropFirst(3))) == .closed }) {
            var at = header + 1
            if at < lines.count, lines[at].trimmed.isEmpty {
                at += 1
            } else {
                lines.insert("", at: at); at += 1
            }
            lines.insert(newLine, at: at)
        } else {
            if !(lines.last ?? "").trimmed.isEmpty { lines.append("") }
            lines.append(contentsOf: ["## Закрито", "", newLine, ""])
        }
        return lines
    }

    /// Нова задача — на початок секції (у файлі новіші зверху), перед першим пунктом, після вступного абзацу, якщо він є;
    /// секції немає — створити перед «Закрито».
    public static func add(_ text: String, to kind: TasksSectionKind, source: String = "аппка",
                           in doc: TasksDocument, at now: Date = Date()) -> [String] {
        insert(text, to: kind, source: source, in: doc, at: now).lines
    }

    /// Що саме вставив `add`: рядок задачі і весь блок (з порожніми рядками чи новим заголовком секції) — для «Скасувати».
    /// Джерело в дужках рядка задачі — один рядок без «)» і « — »: його приносить знахідка Збору (`task_source`)
    /// чи ім'я файлу міту, і перенос рядка чи «)» дописали б у tasks.md зайві рядки або зламали б розбір хвоста.
    public static func sourceTag(_ source: String) -> String {
        let s = singleLine(source).replacingOccurrences(of: ")", with: "").replacingOccurrences(of: "(", with: "")
            .replacingOccurrences(of: " — ", with: " - ").trimmed
        return s.isEmpty ? "аппка" : String(s.prefix(120))
    }

    public struct Insertion: Equatable, Sendable {
        public let line: String
        public let block: [String]
    }

    /// Те саме, що `add`, плюс запис вставки для `undoAdd`.
    public static func insert(_ text: String, to kind: TasksSectionKind, source: String = "аппка",
                              in doc: TasksDocument, at now: Date = Date()) -> (lines: [String], insertion: Insertion) {
        var lines = doc.lines
        let line = "- [ ] \(singleLine(text)) (\(DateFormats.ddMM.string(from: now)), \(sourceTag(source)))"
        let block: [String]
        let at: Int
        if let sec = doc.section(kind) {
            let range = (sec.headerLine + 1)..<max(sec.headerLine + 1, sec.endLine)
            if let first = range.first(where: { lines[$0].hasPrefix("- ") }) {
                block = [line]; at = first
            } else {
                var last = sec.headerLine
                for i in range where !lines[i].trimmed.isEmpty { last = i }
                block = last == sec.headerLine ? ["", line] : [line, ""]; at = last + 1
            }
        } else {
            let section = ["## \(kind.sectionTitle)", "", line, ""]
            if let closed = doc.section(.closed) {
                block = section; at = closed.headerLine
            } else {
                block = (lines.last ?? "").trimmed.isEmpty ? section : [""] + section; at = lines.count
            }
        }
        lines.insert(contentsOf: block, at: at)
        return (lines, Insertion(line: line, block: block))
    }

    /// «Скасувати ⌘Z»: прибрати щойно доданий блок; решта файлу лишається як є. Якщо блок уже розірвали
    /// (дописали коментар, переставили) — прибрати лише сам рядок; рядка немає — помилка.
    public static func undoAdd(_ ins: Insertion, in doc: TasksDocument) throws -> [String] {
        var lines = doc.lines
        let n = ins.block.count
        if n > 0, lines.count >= n,
           let start = (0...(lines.count - n)).first(where: { Array(lines[$0..<($0 + n)]) == ins.block }) {
            lines.removeSubrange(start..<(start + n))
            return lines
        }
        guard let i = lines.firstIndex(of: ins.line) else {
            throw TasksEditError.itemNotFound(TaskLineParts.parse(String(ins.line.dropFirst(6))).text)
        }
        lines.remove(at: i)
        return lines
    }

    /// Перенести відкриту задачу в іншу сферу (`task-sphere-move.md`): рядок разом з підрядками (відступлені
    /// продовження, коментарі) і позначкою треда `<!-- t:… -->` — у кінець відкритої частини секції `kind`
    /// (перед наступним заголовком, тобто й перед «Закрито»). Секції немає — створюється, як у `add`.
    /// Задача вже в цій секції або закрита — рядки без змін. Решта файлу не чіпається.
    public static func move(_ item: TaskItem, to kind: TasksSectionKind, in doc: TasksDocument) throws -> [String] {
        var lines = doc.lines
        guard let idx = locate(item, in: lines) else { throw TasksEditError.itemNotFound(item.text) }
        guard lines[idx].hasPrefix("- [ ] ") else { return lines }
        if let sec = doc.section(kind), idx > sec.headerLine, idx < sec.endLine { return lines }
        var end = idx + 1
        while end < lines.count, let f = lines[end].first, f == " " || f == "\t", !lines[end].trimmed.isEmpty { end += 1 }
        let block = Array(lines[idx..<end])
        lines.removeSubrange(idx..<end)
        // Секція спорожніла — не лишати двох порожніх рядків поспіль.
        if idx > 0, idx < lines.count, lines[idx - 1].trimmed.isEmpty, lines[idx].trimmed.isEmpty { lines.remove(at: idx) }
        let rest = TasksDocument(text: lines.joined(separator: "\n"))
        if let sec = rest.section(kind) {
            var last = sec.headerLine
            for i in (sec.headerLine + 1)..<max(sec.headerLine + 1, sec.endLine) where !lines[i].trimmed.isEmpty { last = i }
            let l = lines[last]
            let inList = last != sec.headerLine && (l.hasPrefix("- ") || l.first == " " || l.first == "\t")
            var ins = inList ? block : [""] + block
            if last + 1 < lines.count, !lines[last + 1].trimmed.isEmpty { ins.append("") }
            lines.insert(contentsOf: ins, at: last + 1)
        } else {
            let section = ["## \(kind.sectionTitle)", ""] + block + [""]
            if let closed = rest.section(.closed) {
                lines.insert(contentsOf: section, at: closed.headerLine)
            } else {
                if !(lines.last ?? "").trimmed.isEmpty { lines.append("") }
                lines.append(contentsOf: section)
            }
        }
        return lines
    }

    /// Масовий перенос (вибрані в «Хвостах» → «Перенести в…»): одна правка для всіх, у порядку файлу —
    /// у новій секції вони стоять так само, як стояли. Ті, що вже в цій секції, і закриті — без змін.
    public static func move(_ items: [TaskItem], to kind: TasksSectionKind, in doc: TasksDocument) throws -> [String] {
        try batch(items, in: doc) { try move($0, to: kind, in: $1) }
    }

    /// Масове «Закрити»: кожна — у «Закрито», як галочкою.
    public static func complete(_ items: [TaskItem], in doc: TasksDocument, at now: Date = Date()) throws -> [String] {
        try batch(items, in: doc) { try complete($0, in: $1, at: now) }
    }

    /// Застосувати правку по черзі, щоразу на свіжому розборі (номери рядків зсуваються).
    private static func batch(_ items: [TaskItem], in doc: TasksDocument,
                              _ edit: (TaskItem, TasksDocument) throws -> [String]) throws -> [String] {
        var lines = doc.lines
        let sorted = items.sorted { (locate($0, in: doc.lines) ?? $0.lineIndex) < (locate($1, in: doc.lines) ?? $1.lineIndex) }
        for item in sorted {
            let cur = TasksDocument(text: lines.joined(separator: "\n"))
            guard let fresh = cur.items.first(where: { $0.rawLine == item.rawLine }) else {
                throw TasksEditError.itemNotFound(item.text)
            }
            lines = try edit(fresh, cur)
        }
        return lines
    }

    /// «Скасувати» коментаря (MAIN-10d): прибирає останній « — коментар дд.мм: <text>» з кінця рядка, де він є.
    /// Немає такого рядка (вже змінили руками) — nil, нічого не чіпаємо.
    public static func uncomment(_ text: String, in doc: TasksDocument) -> [String]? {
        let tail = ": " + singleLine(text)
        var lines = doc.lines
        guard let idx = lines.lastIndex(where: { $0.hasSuffix(tail) }),
              let r = lines[idx].range(of: " — коментар ", options: .backwards) else { return nil }
        let rest = lines[idx][r.upperBound...]
        guard rest.count == 5 + tail.count, rest.hasSuffix(tail) else { return nil }   // «дд.мм» + «: text»
        lines[idx] = String(lines[idx][..<r.lowerBound])
        return lines
    }

    /// MAIN-10d «Оновити дедлайн?»: дописати « — до дд.мм» одразу після тексту задачі (перед вкладеннями й джерелом),
    /// де його бачить `DeadlineDetector`. Текст задачі в рядку не знайдено — nil.
    public static func setDeadline(_ date: Date, on item: TaskItem, in doc: TasksDocument) throws -> [String]? {
        var lines = doc.lines
        guard let idx = locate(item, in: lines), let r = lines[idx].range(of: item.text) else { return nil }
        lines[idx].insert(contentsOf: " — до \(DateFormats.ddMM.string(from: date))", at: r.upperBound)
        return lines
    }

    /// Коментар дописується в кінець рядка.
    public static func comment(_ text: String, on item: TaskItem, in doc: TasksDocument, at now: Date = Date()) throws -> [String] {
        var lines = doc.lines
        guard let idx = locate(item, in: lines) else { throw TasksEditError.itemNotFound(item.text) }
        lines[idx] += " — коментар \(DateFormats.ddMM.string(from: now)): \(singleLine(text))"
        return lines
    }
}
