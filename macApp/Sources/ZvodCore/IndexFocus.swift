import Foundation

/// Блок «## Зараз у фокусі» з index.md. Решту файлу не парсимо.
public enum IndexFocus {
    /// MAIN-01i (3): порада в «?» блоку «Фокус».
    public static let advice = "Фокус — 3–5 пунктів по рядку: що зараз головне. Подробиці — у нотатках проєкту."
    /// «Попросити агента стиснути index.md»: лише пропозиція — сам файл агент змінює після «так».
    public static let compressPrompt = """
    Стисни блок «## Зараз у фокусі» в index.md: 3–5 пунктів, кожен — один рядок «Мітка: що зараз головне».     Подробиці не викидай — запропонуй, у яку нотатку проєкту (projects/<сфера>/README.md, розділ «## Нотатки») їх перенести.     НІЧОГО НЕ ЗМІНЮЙ зараз: покажи, як стане блок, і що куди переїде, і закінчи питанням     «?? Застосувати? || так || ні». Решту index.md не чіпай.
    """

    /// Відносні лінки ([tasks.md](tasks.md)) — лише текст; абсолютні (https://…) лишаються як markdown, UI робить їх клікабельними.
    static let relativeLinkRE = NSRegularExpression(#"\[([^\]]+)\]\((?![a-z][a-z0-9+.-]*:)[^)]*\)"#)
    static let commentRE = NSRegularExpression(#"<!--.*?-->"#)

    public static func parse(_ text: String) -> [String] {
        var inFocus = false
        var out: [String] = []
        for raw in text.components(separatedBy: "\n") {
            if raw.hasPrefix("## ") {
                inFocus = raw.lowercased().contains("у фокусі")
                continue
            }
            guard inFocus, raw.hasPrefix("- ") else { continue }
            let s = String(raw.dropFirst(2)).replacing(commentRE, with: "").replacing(relativeLinkRE, with: "$1").trimmed
            if !s.isEmpty { out.append(s) }
        }
        return out
    }
}

public extension IndexFocus {
    /// Пункт фокусу з міткою: «Кабінет: реліз…» → («Кабінет», «реліз…»). Мітка — коротка (до 32 символів),
    /// без лінків і крапок; інакше весь рядок — текст.
    struct Item: Hashable, Sendable {
        public let label: String?
        public let text: String
    }

    static func item(_ line: String) -> Item {
        var l = line
        if l.hasPrefix("**"), let end = l.dropFirst(2).range(of: "**") {   // «**Кабінет:** …» або «**Кабінет**: …»
            let inner = String(l[l.index(l.startIndex, offsetBy: 2)..<end.lowerBound])
            l = inner + String(l[end.upperBound...])
        }
        guard let r = l.range(of: ":") else { return Item(label: nil, text: line) }
        let label = String(l[..<r.lowerBound]).trimmed
        guard !label.isEmpty, label.count <= 32, !label.contains("["), !label.contains("."), !label.contains("("),
              !label.contains("://") else { return Item(label: nil, text: line) }
        let text = String(l[r.upperBound...]).trimmed
        return text.isEmpty ? Item(label: nil, text: line) : Item(label: label, text: text)
    }
}
