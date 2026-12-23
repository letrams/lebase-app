import Foundation

/// Шляхи приватної зони (Налаштування → Лабораторія → Розширене → «Приватна зона», раніше База, SET-05; `.lebase/config.json` → `private_paths`).
/// Одне джерело для всіх споживачів: дерево й пошук (`BaseIndex.isPrivate` / `searchable`), ⌘K, згадки,
/// модулі (`ModuleAPI.allowed`, `ModuleLint`), заборона агенту (`AgentPrivacy.denyArgs`), відгук (`FeedbackDiagnostics`).
/// Безпека: порожній, битий чи підозрілий список ніколи не відкриває приватне — тоді діє типовий `me/med`.
public enum PrivatePaths {
    public static let defaultPaths = ["me/med"]

    /// Відносний шлях від кореня бази без «/» по краях; nil — порожній, з «..», «.» чи прихованим першим сегментом.
    public static func normalize(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: CharacterSet(charactersIn: "/ \t\n"))
        let parts = s.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard !parts.isEmpty, !parts.contains(where: { $0 == ".." || $0 == "." }) else { return nil }
        return parts.joined(separator: "/")
    }

    /// Список з конфіга → робочий: нормалізовані, без дублікатів; нічого валідного (nil, [], сміття) — `defaultPaths`.
    public static func resolve(_ configured: [String]?) -> [String] {
        var out: [String] = []
        for p in configured ?? [] { if let n = normalize(p), !out.contains(n) { out.append(n) } }
        return out.isEmpty ? defaultPaths : out
    }

    /// Чи `path` (відносний) у зоні `paths`. Без регістру й з NFC (APFS типово не розрізняє «Me/Med» і «me/med»),
    /// «./», «//» і «/» на початку не обходять перевірку.
    public static func contains(_ path: String, in paths: [String]) -> Bool {
        let p = fold(path)
        return paths.contains { z in
            let zz = fold(z)
            return !zz.isEmpty && (p == zz || p.hasPrefix(zz + "/"))
        }
    }

    static func fold(_ s: String) -> String {
        s.split(separator: "/", omittingEmptySubsequences: true).filter { $0 != "." }.joined(separator: "/")
            .precomposedStringWithCanonicalMapping.lowercased()
    }

    /// Папка з вибору у Finder → шлях зони відносно кореня бази; nil — поза базою, сама база, прихована (`.git`, `.lebase`…).
    public static func relative(_ url: URL, root: URL) -> String? {
        let r = root.standardizedFileURL.resolvingSymlinksInPath().path
        let p = url.standardizedFileURL.resolvingSymlinksInPath().path
        let base = r.hasSuffix("/") ? r : r + "/"
        guard p.hasPrefix(base), let rel = normalize(String(p.dropFirst(base.count))),
              !rel.split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { return nil }
        return rel
    }

    // MARK: Поточний список (процес)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var stored = defaultPaths

    /// Поточні шляхи для цієї бази. Аппка ставить їх з конфіга при кожному `reload()` і зміні в Налаштуваннях.
    public static var current: [String] {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = resolve(newValue); lock.unlock() }
    }

    /// Для заборони агенту: поточні + типовий `me/med` (зайве deny-правило нічого не ламає, а стара зона після
    /// перейменування не відкривається агенту випадково).
    public static var agentDeny: [String] {
        var out = current
        for d in defaultPaths where !out.contains(d) { out.append(d) }
        return out
    }

    /// Як перелічити в промпті: «me/med» або «me/med, me/health».
    public static var promptList: String { current.joined(separator: ", ") }

    // MARK: Git

    public enum GitState: Equatable, Sendable {
        /// У `.gitignore` і жодного файлу в git — як на макеті «не в git».
        case ignored
        /// Не ігнорується: нові файли підуть у коміт.
        case notIgnored
        /// Уже є `count` файлів у git (ігнор їх не прибирає); `ignored` — чи нові вже ігноруються.
        case tracked(count: Int, ignored: Bool)
        /// Папка бази не git-репо — нічого не комітиться.
        case noRepo

        /// Нові файли зони підуть у коміт — пропонуємо «Додати в .gitignore».
        public var needsIgnore: Bool {
            switch self {
            case .notIgnored: return true
            case .tracked(_, let ignored): return !ignored
            case .ignored, .noRepo: return false
            }
        }

        /// Скільки файлів зони вже в історії git (0 — жодного).
        public var trackedCount: Int {
            if case .tracked(let n, _) = self { return n }
            return 0
        }
    }

    /// Чи шлях зони поза git: `git check-ignore` на пробний файл усередині (ловить і `me/med`, і `me/med/`),
    /// плюс `git ls-files` — скільки закомічено раніше.
    public static func gitState(_ path: String, root: URL) -> GitState {
        guard let rel = normalize(path) else { return .notIgnored }
        guard (try? Shell.run(["git", "rev-parse", "--is-inside-work-tree"], cwd: root))?.stdout.trimmed == "true" else { return .noRepo }
        let ignored = (try? Shell.run(["git", "check-ignore", "-q", rel + "/.lebase-probe.md"], cwd: root))?.ok ?? false
        if let tracked = try? Shell.run(["git", "ls-files", "--", rel], cwd: root) {
            let n = tracked.stdout.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.count
            if n > 0 { return .tracked(count: n, ignored: ignored) }
        }
        return ignored ? .ignored : .notIgnored
    }

    /// «Додати в .gitignore» (SET-05, MAIN-06a): дописати `<зона>/` у кінець, нічого іншого не чіпаючи; уже є
    /// (`me/med`, `me/med/`, `/me/med/`) — файл як був. Без коміту — як автовиправлення `.lebase/runs/`.
    public static func ignoring(_ path: String, in gitignore: String) -> String {
        guard let rel = normalize(path) else { return gitignore }
        let have = Set(gitignore.split(separator: "\n").map { line -> String in
            var l = line.trimmingCharacters(in: .whitespaces)
            if l.hasPrefix("/") { l.removeFirst() }
            while l.hasSuffix("/") { l.removeLast() }
            return l
        })
        if have.contains(rel) { return gitignore }
        let base = gitignore.isEmpty || gitignore.hasSuffix("\n") ? gitignore : gitignore + "\n"
        return base + rel + "/\n"
    }
}

// MARK: - Приватний файл: опис і значення (MAIN-06a)

public enum PrivateFile {
    /// Короткий опис для списку відкритої зони («IP, доступи»): `description`/`опис` з frontmatter,
    /// інакше перший рядок тексту після заголовка; без значень — лише підпис, до `limit` символів.
    public static func summary(_ text: String, limit: Int = 48) -> String {
        let doc = MarkdownDoc.parse(text)
        if let d = doc.frontmatter.first(where: { ["description", "опис"].contains($0.key.lowercased()) })?.value.trimmed, !d.isEmpty {
            return clip(d, limit)
        }
        var body = text
        if body.hasPrefix("---"), let end = body.range(of: "\n---", range: body.index(body.startIndex, offsetBy: 3)..<body.endIndex) {
            body = String(body[end.upperBound...])
        }
        for raw in body.components(separatedBy: "\n") {
            let l = raw.trimmed
            if l.isEmpty || l.hasPrefix("#") || l.hasPrefix("<!--") || l.hasPrefix("```") { continue }
            let plain = l.replacingOccurrences(of: #"^([-*+]|\d+[.)])\s+"#, with: "", options: .regularExpression)
            // Рядок «ключ: значення» — показуємо лише ключ: значення в списку не світимо.
            if let v = value(in: plain) { return clip(v.label, limit) }
            return clip(plain.replacingOccurrences(of: "`", with: ""), limit)
        }
        return ""
    }

    public struct Value: Hashable, Sendable {
        public let label: String
        public let value: String
        public init(label: String, value: String) { self.label = label; self.value = value }
    }

    /// Значення для копіювання кліком: рядки «ключ: значення» (з маркером списку чи без, `**ключ**:` теж)
    /// і `інлайн-код` без ключа. Порядок — як у файлі, без дублікатів.
    public static func values(_ text: String) -> [Value] {
        var out: [Value] = []
        var inFence = false
        var body = text
        if body.hasPrefix("---"), let end = body.range(of: "\n---", range: body.index(body.startIndex, offsetBy: 3)..<body.endIndex) {
            body = String(body[end.upperBound...])
        }
        for raw in body.components(separatedBy: "\n") {
            let l = raw.trimmed
            if l.hasPrefix("```") { inFence.toggle(); continue }
            if inFence || l.isEmpty || l.hasPrefix("#") || l.hasPrefix("<!--") { continue }
            let plain = l.replacingOccurrences(of: #"^([-*+]|\d+[.)])\s+"#, with: "", options: .regularExpression)
            var v = value(in: plain)
            if v == nil, let m = plain.firstMatch(codeRE), let code = plain.substring(m.range(at: 1)) {
                v = Value(label: clip(plain.replacingOccurrences(of: "`" + code + "`", with: "").trimmed, 40), value: code)
            }
            if let v, !out.contains(v) { out.append(v) }
        }
        return out
    }

    static let codeRE = NSRegularExpression(#"`([^`]+)`"#)

    /// Значення на екрані — маскою (MAIN-06a: «UA•• •••• 4412», «••••7Kq2», «••••••••»): видно лише останні 4
    /// знаки, щоб упізнати; повне — лише в буфері по «копіювати». Літерний префікс перед цифрами (IBAN «UA»)
    /// лишаємо. До 8 знаків — уся маска.
    public static func mask(_ value: String) -> String {
        let chars = Array(value.trimmed)
        let visible = chars.filter { !$0.isWhitespace }.count
        guard visible > 8 else { return String(repeating: "•", count: 8) }
        var head = 0
        while head < min(2, chars.count), chars[head].isLetter, chars[head].isUppercase { head += 1 }
        if head > 0, !(chars.count > head && chars[head].isNumber) { head = 0 }
        guard chars.contains(where: \.isWhitespace) else {
            return String(chars.prefix(head)) + String(repeating: "•", count: 4) + String(chars.suffix(4))
        }
        // З пробілами (IBAN, картка) — форма груп: префікс з маскою, одна група-маска, остання група.
        let groups = String(chars).split(whereSeparator: \.isWhitespace).map(String.init)
        let last = groups.last ?? ""
        let lastShown = last.count > 4 ? String(repeating: "•", count: last.count - 4) + String(last.suffix(4)) : last
        let first = String(groups[0].prefix(head)) + String(repeating: "•", count: max(0, groups[0].count - head))
        return groups.count > 2 ? [first, "••••", lastShown].joined(separator: " ") : [first, lastShown].joined(separator: " ")
    }

    /// «ключ: значення» — ключ до 40 символів без «://» (щоб URL не різався навпіл), значення не порожнє.
    static func value(in line: String) -> Value? {
        guard let r = line.range(of: ": ") ?? (line.hasSuffix(":") ? nil : line.range(of: ":")) else { return nil }
        let key = String(line[..<r.lowerBound]).replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "`", with: "").trimmed
        var val = String(line[r.upperBound...]).trimmed
        guard !key.isEmpty, key.count <= 40, !key.contains("://"), !key.contains("http"), !val.isEmpty else { return nil }
        if val.hasPrefix("`"), val.hasSuffix("`"), val.count > 2 { val = String(val.dropFirst().dropLast()) }
        return Value(label: key, value: val)
    }

    static func clip(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n - 1)) + "…" : s }
}
