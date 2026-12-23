import Foundation

/// Чи файл у базі і який у нього шлях відносно кореня — після розв'язання симлінків, без огляду на регістр (APFS
/// регістронезалежний) і з урахуванням `/System/Volumes/Data` (фірмлінк на той самий том). Інакше абсолютне посилання
/// з іншим регістром, через симлінк чи фірмлінк на базу проходило б повз перевірку приватного.
public enum BasePath {
    static let dataVolume = "/System/Volumes/Data"

    static func real(_ url: URL) -> String {
        var p = url.standardizedFileURL.resolvingSymlinksInPath().path.precomposedStringWithCanonicalMapping
        if p.hasPrefix(dataVolume + "/") { p.removeFirst(dataVolume.count) }
        while p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// Шлях відносно бази з чужого рядка (посилання `lebase://base?path=`, поле `file` треду): `..`, `.`, симлінки й регістр
    /// розвʼязуються так само, як у `relative`, — інакше `projects/../me/med/x.md` чи симлінк на зону проходили б повз
    /// перевірку приватного. nil — поза базою або сам корінь.
    public static func normalize(_ rel: String, root: URL) -> String? {
        guard !rel.isEmpty else { return nil }
        let u = rel.hasPrefix("/") ? URL(fileURLWithPath: rel) : root.appendingPathComponent(rel)
        guard let r = relative(u.standardizedFileURL, root: root), !r.isEmpty else { return nil }
        return r
    }

    /// Файл можна показати без замка: він у базі і не в приватній зоні — після симлінків і регістру. Для читачів
    /// зі сталими папками (міти, inbox), які не йдуть через `BaseIndex`: зона могла бути призначена й на них.
    public static func isPublic(_ url: URL, root: URL) -> Bool {
        guard let rel = relative(url, root: root), !rel.isEmpty else { return false }
        return !BaseIndex.isPrivate(rel)
    }

    /// Запасний шлях для посилання агента з зайвими `../` на початку: агент працює в корені бази, але інколи пише шлях
    /// від папки треда («../projects/x.md»), і лінк вів у «Немає файлу». Прибирає лише початкові `../` і `./`;
    /// nil — нічого прибирати або нічого не лишилось. Чи файл існує і чи він у базі — вирішує той, хто відкриває.
    public static func withoutLeadingUps(_ rel: String) -> String? {
        var s = Substring(rel), stripped = false
        while true {
            if s.hasPrefix("../") { s = s.dropFirst(3); stripped = true }
            else if s.hasPrefix("./") { s = s.dropFirst(2); stripped = true }
            else { break }
        }
        return stripped && !s.isEmpty && !s.hasPrefix("/") ? String(s) : nil
    }

    /// Відносний шлях («» — сам корінь); nil — поза базою.
    public static func relative(_ url: URL, root: URL) -> String? {
        let r = real(root), p = real(url)
        if p.compare(r, options: .caseInsensitive) == .orderedSame { return "" }
        guard let range = p.range(of: r + "/", options: [.anchored, .caseInsensitive]) else { return nil }
        return String(p[range.upperBound...])
    }
}
