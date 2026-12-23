import Foundation

/// `docs/modules-api.md` — єдине джерело правди про модулі. Текст документа вшито в ядро (`ModuleAPIDocText.swift`,
/// генерує `scripts/gen-module-api.py`, `make module-api`); тут — розбір його блоків для агента:
/// `<!-- agent:spec -->` → `ModuleAPI.spec`, `agent:spec` + `agent:skill` у порядку документа → тіло скіла `lebase-module`,
/// `agent:description` → `description` скіла. Приклад «Норвегія» — блоки коду після `<!-- example:<файл> -->`.
public enum ModuleAPIDoc {
    /// Блоки з цими тегами, у порядку документа, без рядків-маркерів прикладів.
    public static func blocks(_ tags: Set<String>, in md: String = markdown) -> [String] {
        var out: [String] = []
        var cur: [String]?
        for line in md.components(separatedBy: "\n") {
            let t = line.trimmingCharacters(in: .whitespaces)
            if cur == nil, t.hasPrefix("<!-- agent:"), t.hasSuffix("-->") {
                let tag = t.dropFirst("<!-- agent:".count).dropLast(3).trimmingCharacters(in: .whitespaces)
                if tags.contains(tag) { cur = [] }
            } else if t == "<!-- /agent -->" {
                if let c = cur { out.append(c.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)) }
                cur = nil
            } else if cur != nil, !(t.hasPrefix("<!-- example:") && t.hasSuffix("-->")) {
                cur?.append(line)
            }
        }
        return out
    }

    /// Специфікація для промптів агента («Новий модуль», «Змінити модуль», самоперевірка).
    public static var spec: String { blocks(["spec"]).joined(separator: "\n\n") }

    /// Тіло скіла: що робити агенту + специфікація + версії, приклад, самоперевірка.
    public static var skillBody: String { blocks(["spec", "skill"]).joined(separator: "\n\n") }

    public static var skillDescription: String {
        blocks(["description"]).first?.replacingOccurrences(of: "\n", with: " ") ?? ""
    }

    /// Файл з прикладу («Норвегія»): перший блок коду після `<!-- example:<name> -->`.
    public static func example(_ name: String, in md: String = markdown) -> String? {
        guard let r = md.range(of: "<!-- example:\(name) -->"),
              let open = md.range(of: "```", range: r.upperBound..<md.endIndex),
              let nl = md.range(of: "\n", range: open.upperBound..<md.endIndex),
              let close = md.range(of: "\n```", range: nl.upperBound..<md.endIndex) else { return nil }
        return String(md[nl.upperBound..<close.lowerBound]) + "\n"
    }
}
