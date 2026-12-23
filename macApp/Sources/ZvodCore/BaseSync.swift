import Foundation

/// Синк бази (SET-05 / SET-05a, 20.11): «Куди» — лише цей Mac / iCloud Drive / приватний GitHub; «Як часто» — після кожної
/// зміни / раз на годину / вручну. Логіка без UI: де лежить база, куди переносити, хто remote, що в remote, код входу gh.
public enum BaseSyncMode: String, CaseIterable, Sendable {
    case mac, icloud, github
    public var title: String {
        switch self { case .mac: return "Лише цей Mac"; case .icloud: return "iCloud Drive"; case .github: return "Приватний GitHub" }
    }
}

/// Як часто відправляти коміти (`UserDefaults` `syncEvery`). Коміт — завжди після 60 с тиші; змінюється лише push.
public enum BaseSyncEvery: String, CaseIterable, Sendable {
    case each, hour, manual
    public var title: String {
        switch self { case .each: return "після кожної зміни"; case .hour: return "раз на годину"; case .manual: return "вручну" }
    }
}

public enum BaseSync {
    /// Корінь iCloud Drive. `LEBASE_ICLOUD_ROOT` — підміна для перевірки в пісочниці (dev-збірка), щоб не чіпати справжній iCloud.
    public static func iCloudRoot(env: [String: String] = ProcessInfo.processInfo.environment, home: String = NSHomeDirectory()) -> URL {
        if let o = env["LEBASE_ICLOUD_ROOT"], !o.isEmpty { return URL(fileURLWithPath: (o as NSString).expandingTildeInPath) }
        return URL(fileURLWithPath: home + "/Library/Mobile Documents/com~apple~CloudDocs")
    }

    /// iCloud Drive увімкнено на цьому Mac — є папка CloudDocs.
    public static func iCloudAvailable(root: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: root.path, isDirectory: &dir) && dir.boolValue
    }

    public static func isInICloud(_ base: URL, root: URL) -> Bool {
        let b = base.standardizedFileURL.path, r = root.standardizedFileURL.path
        return b == r || b.hasPrefix(r + "/")
    }

    /// `git@github.com:olena/notes.git` / `https://github.com/olena/notes(.git)` → «olena/notes»; не GitHub — nil.
    public static func githubRepo(remote: String?) -> String? {
        guard var r = remote?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty else { return nil }
        for p in ["git@github.com:", "ssh://git@github.com/", "https://github.com/", "http://github.com/"] where r.hasPrefix(p) {
            r = String(r.dropFirst(p.count))
            if r.hasSuffix(".git") { r = String(r.dropLast(4)) }
            if r.hasSuffix("/") { r = String(r.dropLast()) }
            let parts = r.split(separator: "/")
            return parts.count == 2 ? r : nil
        }
        return nil
    }

    /// Режим за тим, де лежить база і хто її remote. Remote не GitHub (свій сервер, локальний bare) — «Лише цей Mac» + `otherRemote`.
    public static func mode(base: URL, remote: String?, iCloudRoot: URL) -> BaseSyncMode {
        if isInICloud(base, root: iCloudRoot) { return .icloud }
        return githubRepo(remote: remote) != nil ? .github : .mac
    }

    /// ONB-06f (23.11): що радимо в «Копії і синхронізації» — за ситуацією; nil — без мітки, нічого не підсвічуємо.
    /// Нова база: iCloud, якщо увімкнений. Своя папка: лише наявний remote на GitHub (підхоплюємо його); поза хмарою
    /// перенос не радимо — шлях зміниться для Obsidian і скриптів; уже в iCloud / Dropbox — вибору немає.
    public static func recommended(own: Bool, iCloudOn: Bool, remote: String?) -> BaseSyncMode? {
        if own { return githubRepo(remote: remote) != nil ? .github : nil }
        return iCloudOn ? .icloud : nil
    }

    /// Вільне імʼя поруч: «Lebase», «Lebase 2»…
    public static func freeName(_ name: String, in dir: URL) -> URL {
        let fm = FileManager.default
        var u = dir.appendingPathComponent(name), n = 2
        while fm.fileExists(atPath: u.path) { u = dir.appendingPathComponent("\(name) \(n)"); n += 1 }
        return u
    }

    /// Куди переносити: в iCloud — `iCloud Drive/Lebase`; назад — `~/Documents/Lebase`.
    public static func iCloudTarget(root: URL) -> URL { freeName("Lebase", in: root) }
    public static func localTarget(home: String = NSHomeDirectory()) -> URL {
        freeName("Lebase", in: URL(fileURLWithPath: home).appendingPathComponent("Documents"))
    }

    /// Чому перенести не можна (nil — можна). Приватна зона не має йти в iCloud; агент чи синк посеред роботи — зачекати.
    public static func moveBlocker(toICloud: Bool, iCloudOn: Bool, privateFiles: Int, busy: Bool) -> String? {
        if busy { return "Агент працює — перенесу, коли закінчить." }
        if toICloud && !iCloudOn { return "iCloud Drive вимкнено на цьому Mac." }
        if toICloud && privateFiles > 0 {
            return "В iCloud приватної зони немає — iCloud синхронізує всю теку. У приватній зоні \(privateFiles) \(Plural.uk(privateFiles, "файл", "файли", "файлів")): винеси їх поза базу або вибери приватний GitHub (там приватна зона не йде в git)."
        }
        return nil
    }

    /// Скільки файлів у приватній зоні — з диска, не з індексу «Бази» (його може ще не бути: 20.11 у пісочниці
    /// перенос в «iCloud» пройшов з `me/med`, бо індекс давав 0).
    public static func privateFileCount(root: URL, paths: [String]) -> Int {
        let fm = FileManager.default
        var n = 0
        for p in paths {
            let dir = root.appendingPathComponent(p)
            guard let e = fm.enumerator(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            for case let u as URL in e where (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true { n += 1 }
        }
        return n
    }

    /// Код входу з виводу `gh auth login --web`: «! First copy your one-time code: 4F2A-91BC».
    public static func deviceCode(in output: String) -> String? {
        guard let r = output.range(of: #"\b[A-Z0-9]{4}-[A-Z0-9]{4}\b"#, options: .regularExpression) else { return nil }
        return String(output[r])
    }

    /// Що вже є в repo, куди підключаємось: порожній; та сама історія (спільний корінь — просто перемикаємо); інша — злити чи замінити.
    public enum RemoteHistory: Equatable, Sendable { case empty, same, different }

    /// `localRoots` / `remoteRoots` — корені історій (`git rev-list --max-parents=0`).
    public static func relation(localRoots: [String], remoteRoots: [String]) -> RemoteHistory {
        if remoteRoots.isEmpty { return .empty }
        return Set(localRoots).isDisjoint(with: remoteRoots) ? .different : .same
    }

    /// Імʼя нового репозиторію з назви папки: «Notes» → «notes», латиниця через «-».
    public static func repoName(for base: URL) -> String {
        let s = Slug.make(base.lastPathComponent, maxLength: 40)
        return s.isEmpty ? "lebase" : s
    }

    /// Пора відправити за розкладом «раз на годину»: є невідправлене і з минулого push минула година.
    public static func hourlyDue(ahead: Int, lastPush: Date?, now: Date = Date()) -> Bool {
        guard ahead > 0 else { return false }
        guard let lastPush else { return true }
        return now.timeIntervalSince(lastPush) >= 3600
    }
}

public extension Git {
    private static let everyLock = NSLock()
    nonisolated(unsafe) private static var storedEvery: BaseSyncEvery = .each

    /// «Як часто» (SET-05): не `each` — `sync` без `force` нічого не відправляє (коміти лишаються локально, як офлайн).
    static var pushEvery: BaseSyncEvery {
        get { everyLock.lock(); defer { everyLock.unlock() }; return storedEvery }
        set { everyLock.lock(); storedEvery = newValue; everyLock.unlock() }
    }
}
