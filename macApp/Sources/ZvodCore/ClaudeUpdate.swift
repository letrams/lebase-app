import Foundation

/// Версія у стилі semver: «2.1.319», «v1.0.8», «1.1.0-beta.2», «2.0.0+build». Порівняння — за semver 2.0:
/// числа по черзі (бракуючі — 0), версія з суфіксом (`-beta`) старша за попередню і молодша за без суфікса,
/// частини суфікса — числові порівнюються як числа і молодші за текстові; `+build` не враховується.
public struct SemVer: Comparable, Hashable, Sendable, CustomStringConvertible {
    public var numbers: [Int]
    public var prerelease: [String]

    public init?(_ s: String) {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("v") || t.hasPrefix("V") { t.removeFirst() }
        if let plus = t.firstIndex(of: "+") { t = String(t[..<plus]) }
        var pre: [String] = []
        if let dash = t.firstIndex(of: "-") {
            pre = t[t.index(after: dash)...].split(separator: ".", omittingEmptySubsequences: false).map(String.init)
            t = String(t[..<dash])
            if pre.contains(where: \.isEmpty) { return nil }
        }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty, parts.count <= 4 else { return nil }
        var nums: [Int] = []
        for p in parts {
            guard !p.isEmpty, p.allSatisfy(\.isASCII), let n = Int(p), n >= 0 else { return nil }
            nums.append(n)
        }
        numbers = nums
        prerelease = pre
    }

    public var description: String {
        numbers.map(String.init).joined(separator: ".") + (prerelease.isEmpty ? "" : "-" + prerelease.joined(separator: "."))
    }

    public static func < (a: SemVer, b: SemVer) -> Bool {
        let n = max(a.numbers.count, b.numbers.count)
        for i in 0..<n {
            let x = i < a.numbers.count ? a.numbers[i] : 0
            let y = i < b.numbers.count ? b.numbers[i] : 0
            if x != y { return x < y }
        }
        // Рівні числа: без суфікса — старша.
        if a.prerelease.isEmpty != b.prerelease.isEmpty { return !a.prerelease.isEmpty }
        for (x, y) in zip(a.prerelease, b.prerelease) where x != y {
            switch (Int(x), Int(y)) {
            case let (i?, j?): return i < j
            case (_?, nil): return true
            case (nil, _?): return false
            default: return x < y
            }
        }
        return a.prerelease.count < b.prerelease.count
    }

    public static func == (a: SemVer, b: SemVer) -> Bool { !(a < b) && !(b < a) }
    public func hash(into h: inout Hasher) {
        var n = numbers; while n.last == 0 && n.count > 1 { n.removeLast() }
        h.combine(n); h.combine(prerelease)
    }

    /// `latest` новіша за `current`; нерозбірні — ні (не тривожимо).
    public static func isNewer(_ latest: String?, than current: String?) -> Bool {
        guard let l = latest.flatMap(SemVer.init), let c = current.flatMap(SemVer.init) else { return false }
        return c < l
    }
}

/// Звідки встановлено Claude Code — від цього залежить, чим оновлювати.
public enum ClaudeInstall: Equatable, Sendable {
    /// Homebrew cask (`claude-code`, `claude-code@latest`).
    case homebrewCask(String)
    /// Homebrew formula.
    case homebrewFormula(String)
    /// `npm install -g @anthropic-ai/claude-code`.
    case npm
    /// Нативний інсталятор (`~/.local/bin/claude`, `~/.claude/local`) — оновлює сам `claude update`.
    case native
    case unknown

    /// `path` — як знайшла аппка (`claudePath`), `resolved` — після симлінків.
    public static func detect(path: String, resolved: String) -> ClaudeInstall {
        for p in [resolved, path] {
            if let name = component(after: "/Caskroom/", in: p) { return .homebrewCask(name) }
            if let name = component(after: "/Cellar/", in: p) { return .homebrewFormula(name) }
        }
        let both = path + "\n" + resolved
        if both.contains("/.claude/local/") || both.contains("/.local/share/claude/") || both.contains("/.local/bin/claude") { return .native }
        if both.contains("/node_modules/@anthropic-ai/claude-code") { return .npm }
        return .unknown
    }

    private static func component(after marker: String, in p: String) -> String? {
        guard let r = p.range(of: marker) else { return nil }
        let name = p[r.upperBound...].split(separator: "/").first.map(String.init) ?? ""
        return name.isEmpty ? nil : name
    }

    /// Команда оновлення (через `/usr/bin/env`, `PATH` — з теки `claude` спереду).
    public func updateCommand(claude: String) -> [String] {
        switch self {
        case .homebrewCask(let n): return ["brew", "upgrade", "--cask", n]
        case .homebrewFormula(let n): return ["brew", "upgrade", n]
        case .npm: return ["npm", "install", "-g", "@anthropic-ai/claude-code@latest"]
        case .native, .unknown: return [claude, "update"]
        }
    }

    /// «через Homebrew», «через npm» — для опису попередження.
    public var label: String {
        switch self {
        case .homebrewCask, .homebrewFormula: return "Homebrew"
        case .npm: return "npm"
        case .native: return "інсталятор Claude Code"
        case .unknown: return "claude update"
        }
    }
}

/// Найновіша версія Claude Code з реєстру npm (`/@anthropic-ai/claude-code/latest`, поле `version`) — без агента.
/// Кеш у UserDefaults, перевірка раз на добу; офлайн — мовчки пропускається.
public struct ClaudeLatest: Codable, Equatable, Sendable {
    public var version: String
    public var checkedAt: Date

    public init(version: String, checkedAt: Date) { self.version = version; self.checkedAt = checkedAt }

    public static let registryURL = URL(string: "https://registry.npmjs.org/@anthropic-ai/claude-code/latest")!
    public static let interval: TimeInterval = 86400

    /// Чи час перевіряти знову (немає кешу — так).
    public static func isDue(_ cached: ClaudeLatest?, now: Date = Date()) -> Bool {
        guard let c = cached else { return true }
        return now.timeIntervalSince(c.checkedAt) >= interval || now < c.checkedAt
    }

    /// Відповідь реєстру → версія; не JSON, без `version` чи нерозбірна — nil.
    public static func parseRegistry(_ data: Data) -> String? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let v = o["version"] as? String, SemVer(v) != nil else { return nil }
        return v
    }
}
