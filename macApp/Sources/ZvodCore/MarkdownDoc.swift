import Foundation

/// Блочний розбір md-файлу lebase для перегляду в аппці: frontmatter, заголовки, абзаци, списки
/// (вкладені, нумеровані, чекбокси), таблиці, код, цитати, лінії. Інлайн (`**`, лінки, `код`) — справа `RichText`.
public struct MarkdownDoc: Sendable {
    public struct Field: Hashable, Sendable { public let key: String; public let value: String }

    public enum Marker: Hashable, Sendable { case bullet, number(Int), task(Bool) }

    public struct ListItem: Hashable, Sendable {
        public let level: Int
        public let marker: Marker
        public var text: String
    }

    public enum Block: Hashable, Sendable {
        case heading(Int, String)
        case paragraph(String)
        case list([ListItem])
        case code(String?, String)
        case quote(String)
        case table([String], [[String]])
        case rule
    }

    public let frontmatter: [Field]
    public let blocks: [Block]

    public init(frontmatter: [Field], blocks: [Block]) {
        self.frontmatter = frontmatter
        self.blocks = blocks
    }

    public var title: String? {
        if case .heading(1, let t)? = blocks.first { return t }
        return nil
    }

    static let headingRE = NSRegularExpression(#"^(#{1,6})\s+(.*?)\s*#*\s*$"#)
    static let listRE = NSRegularExpression(#"^(\s*)([-*+]|\d{1,3}[.)])\s+(?:\[([ xX])\]\s+)?(.*)$"#)
    static let fmRE = NSRegularExpression(#"^([A-Za-z_][\w-]*):\s*(.*?)\s*$"#)
    static let tableSepRE = NSRegularExpression(#"^\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$"#)

    public static func parse(_ text: String) -> MarkdownDoc {
        var lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var head: [Block] = []
        var fm: [Field] = []
        // Заголовок може стояти перед frontmatter (так пишуться міти).
        if let first = lines.first, first.hasPrefix("# "), lines.dropFirst().first(where: { !$0.trimmed.isEmpty })?.trimmed == "---" {
            head.append(.heading(1, String(first.dropFirst(2)).trimmed))
            lines.removeFirst()
            while lines.first?.trimmed.isEmpty == true { lines.removeFirst() }
        }
        if lines.first?.trimmed == "---", let end = lines.dropFirst().firstIndex(where: { $0.trimmed == "---" }) {
            for l in lines[1..<end] {
                guard let m = l.firstMatch(fmRE), let k = l.substring(m.range(at: 1)), let v = l.substring(m.range(at: 2)) else { continue }
                let clean = v.replacingOccurrences(of: #"(^|\s+)#.*$"#, with: "", options: .regularExpression)
                fm.append(Field(key: k, value: clean.trimmingCharacters(in: CharacterSet(charactersIn: "[]\"' "))))
            }
            lines = Array(lines[(end + 1)...])
        }
        return MarkdownDoc(frontmatter: fm, blocks: head + blocks(lines))
    }

    static func blocks(_ lines: [String]) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var list: [ListItem] = []
        var i = 0
        func flushPara() { if !para.isEmpty { out.append(.paragraph(para.joined(separator: " "))); para = [] } }
        func flushList() { if !list.isEmpty { out.append(.list(list)); list = [] } }
        func flush() { flushPara(); flushList() }

        while i < lines.count {
            let raw = lines[i]
            let t = raw.trimmed
            if t.isEmpty { flush(); i += 1; continue }

            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                flush()
                let fence = String(t.prefix(3))
                let lang = String(t.dropFirst(3)).trimmed
                var body: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmed.hasPrefix(fence) { body.append(lines[i]); i += 1 }
                out.append(.code(lang.isEmpty ? nil : lang, body.joined(separator: "\n")))
                i += 1
                continue
            }
            if let m = raw.firstMatch(headingRE), let hashes = raw.substring(m.range(at: 1)), let h = raw.substring(m.range(at: 2)) {
                flush(); out.append(.heading(hashes.count, h)); i += 1; continue
            }
            if t == "---" || t == "***" || t == "___" { flush(); out.append(.rule); i += 1; continue }
            if t.hasPrefix(">") {
                flush()
                var q: [String] = []
                while i < lines.count, lines[i].trimmed.hasPrefix(">") {
                    q.append(String(lines[i].trimmed.dropFirst()).trimmed); i += 1
                }
                out.append(.quote(q.joined(separator: " ")))
                continue
            }
            if t.hasPrefix("|") {
                flush()
                var rows: [[String]] = []
                while i < lines.count, lines[i].trimmed.hasPrefix("|") {
                    let r = lines[i].trimmed
                    if r.firstMatch(tableSepRE) == nil { rows.append(cells(r)) }
                    i += 1
                }
                if let header = rows.first { out.append(.table(header, Array(rows.dropFirst()))) }
                continue
            }
            if let m = raw.firstMatch(listRE), let ind = raw.substring(m.range(at: 1)), let mk = raw.substring(m.range(at: 2)),
               let body = raw.substring(m.range(at: 4)) {
                flushPara()
                let level = ind.replacingOccurrences(of: "\t", with: "    ").count / 2
                let marker: Marker
                if let box = raw.substring(m.range(at: 3)) { marker = .task(box != " ") }
                else if let n = Int(mk.dropLast()) { marker = .number(n) }
                else { marker = .bullet }
                list.append(ListItem(level: min(level, 4), marker: marker, text: body))
                i += 1
                continue
            }
            // Продовження пункту списку (рядок з відступом) або абзацу.
            if !list.isEmpty, raw.hasPrefix(" ") || raw.hasPrefix("\t") {
                list[list.count - 1].text += " " + t
            } else {
                flushList()
                para.append(t)
            }
            i += 1
        }
        flush()
        return out
    }

    static func cells(_ row: String) -> [String] {
        var r = row
        if r.hasPrefix("|") { r.removeFirst() }
        if r.hasSuffix("|") { r.removeLast() }
        // `\|` усередині клітинки — не роздільник.
        let parts = r.replacingOccurrences(of: "\\|", with: "\u{1}").components(separatedBy: "|")
        return parts.map { $0.replacingOccurrences(of: "\u{1}", with: "|").trimmed }
    }
}
