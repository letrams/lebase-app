import Foundation

/// SET-06c (20.11): профілі Claude по сферах — пауза лише для сфер профілю, що не увійшов, новий профіль з аппки,
/// «той самий акаунт, що й типовий». Логіка — тут; UI — `ProfilesCard` / `NewProfileSheet`, черга — `AgentRunner.blockedProfiles`.
public enum ProfilePause {
    /// Хід упав на вході (`AgentLimit.auth`) профілем `dir`: пауза лише для нього — якщо це свій профіль сфери чи модуля
    /// (не типовий і не профіль аппки, якими йде все інше). nil — пауза всієї черги, як було.
    public static func scope(_ limit: AgentLimit, dir: String?, appDir: String?) -> String? {
        guard limit == .auth, let d = dir.map(AgentProfileRoute.normalize), !d.isEmpty else { return nil }
        if let a = appDir.map(AgentProfileRoute.normalize), a == d { return nil }
        return d
    }

    /// «Робота» на паузі — профіль ~/.claude-work не увійшов. 2 задачі чекають; Фриланс і Особисте йдуть далі.
    public static func banner(dir: String, spheres: [String], waiting: Int, others: [String], home: String = NSHomeDirectory()) -> (title: String, text: String) {
        let who = spheres.isEmpty ? "Задачі профілю" : spheres.map { "«\($0)»" }.joined(separator: ", ")
        let path = dir.replacingOccurrences(of: home, with: "~")
        var text = "профіль \(path) не увійшов."
        if waiting > 0 { text += " \(waiting) \(waiting == 1 ? "задача чекає" : waiting < 5 ? "задачі чекають" : "задач чекають");" }
        if !others.isEmpty {
            let list = others.count == 1 ? others[0] : others.dropLast().joined(separator: ", ") + " і " + others.last!
            text += " \(list) \(others.count == 1 ? "йде" : "йдуть") далі."
        }
        return ("\(who) на паузі", text)
    }
}

/// «+ Новий профіль…» (SET-06c): папка `~/.claude-<назва>`, вхід у браузері (`claude auth login` з `CLAUDE_CONFIG_DIR`).
public enum NewProfile {
    /// Назва профілю — латиниця, цифри, «-»: «work», «acme-2». Порожньо чи інше — nil.
    public static func name(_ raw: String) -> String? {
        let s = raw.trimmingCharacters(in: .whitespaces).lowercased()
        guard !s.isEmpty, s.count <= 32, s.range(of: #"^[a-z0-9][a-z0-9-]*$"#, options: .regularExpression) != nil else { return nil }
        return s
    }

    public static func dir(_ name: String, home: String = NSHomeDirectory()) -> URL {
        URL(fileURLWithPath: home).appendingPathComponent(".claude-\(name)")
    }

    /// Перше посилання входу з виводу `claude auth login` (якщо браузер сам не відкрився).
    public static func loginURL(in output: String) -> URL? {
        guard let r = output.range(of: #"https://[^\s"'<>]+"#, options: .regularExpression) else { return nil }
        return URL(string: String(output[r]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;)")))
    }
}

/// Рядки блоку «Профілі Claude»: типовий (ним іде Збір) і знайдені/вписані, зі сферами кожного.
public enum ProfileList {
    public struct Row: Equatable, Sendable {
        public var dir: String?        // nil — типовий
        public var spheres: [String]   // назви сфер
        public var zvodka: Bool        // типовий — ним іде Збір
    }

    /// `assigned` — код сфери → папка профілю; `titles` — код → назва; `found` — знайдені папки (`~/.claude-*`).
    public static func rows(found: [String], assigned: [String: String], titles: [String: String], hidden: Set<String> = []) -> [Row] {
        let norm = { (d: String) in AgentProfileRoute.normalize((d as NSString).expandingTildeInPath) }
        var dirs: [String] = []
        for d in found.map(norm) + assigned.values.map(norm) where !d.isEmpty && !dirs.contains(d) { dirs.append(d) }
        let used = Set(assigned.values.map(norm))
        dirs = dirs.filter { !hidden.contains($0) || used.contains($0) }.sorted()
        let spheresOf = { (d: String?) -> [String] in
            titles.keys.sorted().filter { code in d == nil ? assigned[code] == nil : assigned[code].map(norm) == d }.compactMap { titles[$0] }
        }
        return [Row(dir: nil, spheres: spheresOf(nil), zvodka: true)] + dirs.map { Row(dir: $0, spheres: spheresOf($0), zvodka: false) }
    }

    /// Свій профіль сфери з тим самим акаунтом, що й типовий, — сенсу в ньому немає (SET-06a «той самий акаунт»).
    public static func sameAsDefault(_ p: ProfileAuth?, default d: ProfileAuth?) -> Bool {
        guard let a = p?.account, !a.isEmpty, let b = d?.account else { return false }
        return a.lowercased() == b.lowercased()
    }
}
