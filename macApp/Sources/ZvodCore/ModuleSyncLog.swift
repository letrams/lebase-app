import Foundation

/// Синк даних модуля (макет MOD-09): що робити з помилкою, скільки зберігати, журнал і стан «дані застаріли».
extension ModuleSync {
    /// «Якщо помилка»: повторити ×N (через `retryDelay`), потім — сказати (сповіщення) або мовчки (лише смуга в панелі).
    /// Рядок: `retry3` (типово — повторити ×3 і сказати), `retry3-silent`, `silent`, `notify`, `retry0`.
    public struct ErrorPolicy: Equatable, Sendable {
        public var retries: Int
        public var notify: Bool
        public init(retries: Int = 3, notify: Bool = true) { self.retries = retries; self.notify = notify }

        public static func parse(_ raw: String?) -> ErrorPolicy {
            guard let r = raw?.trimmingCharacters(in: .whitespaces).lowercased(), !r.isEmpty else { return ErrorPolicy() }
            var p = ErrorPolicy()
            if r.contains("silent") || r.contains("quiet") { p.notify = false }
            if let m = r.range(of: #"retry(\d+)"#, options: .regularExpression) {
                p.retries = min(Int(r[m].dropFirst(5)) ?? 3, 5)
            } else if r == "silent" || r == "notify" || r == "tell" {
                p.retries = 0
            }
            return p
        }

        public var raw: String {
            if retries == 0 { return notify ? "notify" : "silent" }
            return "retry\(retries)" + (notify ? "" : "-silent")
        }
    }

    /// Допуск на крок розкладу (таймер раз на 60 с).
    public static let tickSlack: TimeInterval = 20

    /// Пауза перед повтором після помилки.
    public static let retryDelay: TimeInterval = 60

    /// «Зберігати»: скільки днів даних агент лишає у файлах writes.
    public static let keepChoices: [(String, String)] = [("7d", "7 днів"), ("30d", "30 днів"), ("90d", "90 днів"), ("all", "усе")]

    /// «30d» → 30; «all», nil, нерозібране → nil (не обмежувати).
    public static func keepDays(_ keep: String?) -> Int? {
        guard let k = keep?.trimmingCharacters(in: .whitespaces).lowercased(), k.hasSuffix("d"), let n = Int(k.dropLast()), n > 0 else { return nil }
        return n
    }

    /// Варіанти частоти для перемикача: `choices` і, якщо в маніфесті інше значення («3h»), — воно теж, щоб було видно вибране.
    public static func options(current: String?) -> [(String, String)] {
        guard let c = current, !choices.contains(where: { $0.0 == c }), let i = interval(c) else { return choices }
        let label = i >= 86_400 ? "\(Int(i / 86_400)) д" : i >= 3600 ? "\(Int(i / 3600)) год" : "\(Int(i / 60)) хв"
        var out = choices
        out.insert((c, label), at: out.count - 1)
        return out
    }

    /// Чи пора запускати синк: вручну — ніколи; після помилки, яку ще повторюємо, — через `retryDelay`; інакше — за інтервалом.
    public static func isDue(every: String?, log: [ModuleSyncEntry], now: Date = Date()) -> Bool {
        guard let i = interval(every) else { return false }
        guard let last = log.first else { return true }
        let wait = last.status == .retry ? retryDelay : i
        // Розклад перевіряється раз на хвилину, а запис журналу — на секунду-дві пізніше за запуск: без допуску
        // «кожні 5 хв» ставало шістьма (перевірка 17.11).
        return now.timeIntervalSince(last.at) >= wait - tickSlack
    }

    /// Скільки помилок поспіль від останнього успіху.
    public static func failuresInRow(_ log: [ModuleSyncEntry]) -> Int {
        log.prefix { $0.status != .ok }.count
    }
}

/// Рядок журналу синку: час · ✓/↻/✗ · тривалість · обсяг (файли з writes, які змінив запуск), ✦ — запуск агентом.
public struct ModuleSyncEntry: Codable, Equatable, Sendable {
    public enum Status: String, Codable, Sendable {
        /// ✓ оновлено (або «без змін»).
        case ok
        /// ↻ не вдалося — повторю через `retryDelay`.
        case retry
        /// ✗ не вдалося, повтори вичерпано — чекаю наступного разу за розкладом.
        case error
        public var symbol: String { switch self { case .ok: return "✓"; case .retry: return "↻"; case .error: return "✗" } }
    }

    public var at: Date
    public var status: Status
    public var duration: TimeInterval?
    /// Змінені файли в межах writes і їхній сумарний розмір.
    public var files: Int
    public var bytes: Int
    public var note: String
    /// Запис запуску агента — `.lebase/runs/<runId>.jsonl` («Відкрити лог»).
    public var runId: String?
    /// `agent` — хід агента, `script` — `sync.js` без агента (`ModuleScriptRunner`).
    public var by: String
    /// Збій скрипта: `secret` / `offline` / `timeout` / `script` / `helper` (`ModuleScriptOutcome.Reason`) — від цього залежить, що запропонувати.
    public var reason: String?
    /// Кінець журналу запуску скрипта (`lebase.log`, без ключів) — «лог» у журналі синку і прохання «Полагодити».
    public var log: [String]?

    public init(at: Date, status: Status, duration: TimeInterval? = nil, files: Int = 0, bytes: Int = 0, note: String = "",
                runId: String? = nil, by: String = "agent") {
        self.at = at; self.status = status; self.duration = duration; self.files = files; self.bytes = bytes
        self.note = note; self.runId = runId; self.by = by
    }

    public var ok: Bool { status == .ok }

    /// «1.2 с», «2 хв 05 с».
    public var durationLabel: String? {
        guard let d = duration else { return nil }
        if d < 60 { return String(format: "%.1f с", d).replacingOccurrences(of: ".", with: ",") }
        return String(format: "%d хв %02d с", Int(d) / 60, Int(d) % 60)
    }

    /// «2 файли · 18 КБ»; нічого не змінилось — nil.
    public var volumeLabel: String? {
        guard files > 0 else { return nil }
        let size = bytes < 1024 ? "\(bytes) Б" : bytes < 1024 * 1024 ? "\(bytes / 1024) КБ" : String(format: "%.1f МБ", Double(bytes) / 1_048_576)
        return "\(files) \(Plural.uk(files, "файл", "файли", "файлів")) · \(size)"
    }
}

/// Журнал синку модуля — файл `.lebase/runs/module-sync/<id>.jsonl` (у `.lebase/runs/`, тож gitignored і не рахується
/// в зміни запуску), рядок — `ModuleSyncEntry`, новіші в кінці; зберігається 7 днів.
public enum ModuleSyncLog {
    public static let keepDays = 7

    public static func url(_ id: String, lebase: URL) -> URL {
        AgentRuns.dir(lebase: lebase).appendingPathComponent("module-sync").appendingPathComponent("\(id).jsonl")
    }

    private static var decoder: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
    private static var encoder: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.sortedKeys]; return e }

    /// Записи, новіші — першими; старші за 7 днів — відкидаються.
    public static func load(_ id: String, lebase: URL, now: Date = Date()) -> [ModuleSyncEntry] {
        guard let text = try? String(contentsOf: url(id, lebase: lebase), encoding: .utf8) else { return [] }
        return parse(text, now: now)
    }

    public static func parse(_ text: String, now: Date = Date()) -> [ModuleSyncEntry] {
        let cutoff = now.addingTimeInterval(-Double(keepDays) * 86_400)
        return text.split(separator: "\n").compactMap { try? decoder.decode(ModuleSyncEntry.self, from: Data($0.utf8)) }
            .filter { $0.at >= cutoff }
            .sorted { $0.at > $1.at }
    }

    /// Дописати запис і прибрати старші за 7 днів. Повертає журнал після запису (новіші першими).
    @discardableResult
    public static func append(_ e: ModuleSyncEntry, module id: String, lebase: URL, now: Date = Date()) throws -> [ModuleSyncEntry] {
        let all = [e] + load(id, lebase: lebase, now: now)
        let u = url(id, lebase: lebase)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        let lines = all.reversed().compactMap { (try? encoder.encode($0)).flatMap { String(data: $0, encoding: .utf8) } }
        try (lines.joined(separator: "\n") + "\n").write(to: u, atomically: true, encoding: .utf8)
        return all
    }

    /// Запис із завершеного запуску агента: статус за політикою помилок, обсяг — змінені файли в межах writes.
    public static func entry(from rec: AgentRunRecord, manifest m: ModuleManifest, log: [ModuleSyncEntry], policy: ModuleSync.ErrorPolicy,
                             scheduled: Bool, lebase: URL) -> ModuleSyncEntry {
        let ok = rec.status == .success || rec.status == .question
        let status: ModuleSyncEntry.Status
        if ok { status = .ok }
        else { status = scheduled && ModuleSync.failuresInRow(log) < policy.retries ? .retry : .error }
        let changed = rec.changedFiles.filter { ModuleAPI.allowed($0, patterns: m.writes) }
        let bytes = changed.reduce(0) { sum, p in
            sum + ((try? FileManager.default.attributesOfItem(atPath: lebase.appendingPathComponent(p).path)[.size] as? Int) ?? 0)
        }
        let first = rec.resultText?.split(separator: "\n").first.map(String.init)?.trimmingCharacters(in: .whitespaces)
        return ModuleSyncEntry(at: rec.endedAt ?? Date(), status: status, duration: rec.duration, files: changed.count, bytes: bytes,
                               note: String((first?.isEmpty == false ? first! : rec.status.title).prefix(160)), runId: rec.id)
    }
}

/// Стан синку модуля — для шапки модуля, крапки на вкладці, Налаштування → Модулі і мосту `lebase.syncState()`.
public struct ModuleSyncState: Equatable, Sendable {
    /// Остання спроба (будь-яка) і останній успіх.
    public var lastAt: Date?
    public var lastOkAt: Date?
    /// Остання спроба вдалася; nil — ще не було.
    public var ok: Bool?
    public var running: Bool
    public var paused: Bool
    /// «Дані застаріли»: остання спроба впала без повторів або успіх давніший за 2 інтервали.
    public var stale: Bool
    /// Що сказав останній запуск.
    public var note: String?
    public var failures: Int
    /// Є синк у маніфесті.
    public var hasSync: Bool

    public init(lastAt: Date? = nil, lastOkAt: Date? = nil, ok: Bool? = nil, running: Bool = false, paused: Bool = false,
                stale: Bool = false, note: String? = nil, failures: Int = 0, hasSync: Bool = true) {
        self.lastAt = lastAt; self.lastOkAt = lastOkAt; self.ok = ok; self.running = running; self.paused = paused
        self.stale = stale; self.note = note; self.failures = failures; self.hasSync = hasSync
    }

    public static func make(log: [ModuleSyncEntry], every: String?, paused: Bool, running: Bool, hasSync: Bool = true,
                            now: Date = Date()) -> ModuleSyncState {
        let last = log.first, lastOk = log.first { $0.ok }
        var stale = false
        if hasSync, !running, !paused {
            if last?.status == .error { stale = true }
            else if let i = ModuleSync.interval(every), let ok = lastOk?.at, now.timeIntervalSince(ok) > 2 * i + ModuleSync.retryDelay * 3 { stale = true }
        }
        return ModuleSyncState(lastAt: last?.at, lastOkAt: lastOk?.at, ok: last.map(\.ok), running: running, paused: paused,
                               stale: stale, note: last?.note, failures: ModuleSync.failuresInRow(log), hasSync: hasSync)
    }

    /// Крапка стану: працює → синій; застаріло / помилка → жовтий; гаразд → зелений; ще не було / без синку — nil.
    public enum Dot: String, Sendable { case running, stale, ok }
    public var dot: Dot? {
        guard hasSync else { return nil }
        if running { return .running }
        if stale || ok == false { return .stale }
        return ok == true ? .ok : nil
    }

    /// MOD-09c (21.11): крапка в бічній панелі — лише коли не гаразд: оновлює, помилка (остання спроба впала), давно не оновлювався.
    public enum SidebarDot: String, Sendable { case running, error, stale }
    public var sidebarDot: SidebarDot? {
        guard hasSync else { return nil }
        if running { return .running }
        if ok == false { return .error }
        return stale ? .stale : nil
    }

    /// Для мосту `lebase.syncState()`: {last, lastOk, ok, running, paused, stale, note} (дати — ISO 8601).
    public var json: [String: Any] {
        let f = ISO8601DateFormatter()
        var o: [String: Any] = ["running": running, "paused": paused, "stale": stale, "failures": failures]
        if let d = lastAt { o["last"] = f.string(from: d) }
        if let d = lastOkAt { o["lastOk"] = f.string(from: d) }
        if let ok { o["ok"] = ok }
        if let note { o["note"] = note }
        return o
    }
}

/// Блок «Дані» в налаштуваннях модуля (MOD-06): які файли бази — дані модуля, папка, експорт CSV.
public enum ModuleData {
    /// Файли бази (відносні шляхи) у межах writes; приватне і службове — ніколи (`ModuleAPI.allowed`).
    public static func files(_ m: ModuleManifest, lebase: URL) -> [String] {
        var out = Set<String>()
        let fm = FileManager.default
        for w in m.writes {
            let base = staticPrefix(w)
            let start = base.isEmpty ? lebase : lebase.appendingPathComponent(base)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: start.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue {
                if ModuleAPI.allowed(base, patterns: m.writes) { out.insert(base) }
                continue
            }
            guard let en = fm.enumerator(at: start, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            for case let u as URL in en {
                guard (try? u.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
                let sp = start.resolvingSymlinksInPath().path, up = u.resolvingSymlinksInPath().path
                guard up.hasPrefix(sp + "/") else { continue }
                let sub = String(up.dropFirst(sp.count + 1))
                let rel = base.isEmpty ? sub : base + "/" + sub
                if ModuleAPI.allowed(rel, patterns: m.writes) { out.insert(rel) }
            }
        }
        return out.sorted()
    }

    /// Частина glob до першого `*`/`?`, по межі папки: «english/**» → «english», «a/b.md» → «a/b.md».
    public static func staticPrefix(_ glob: String) -> String {
        guard let i = glob.firstIndex(where: { $0 == "*" || $0 == "?" }) else { return glob }
        let head = glob[..<i]
        guard let slash = head.lastIndex(of: "/") else { return "" }
        return String(head[..<slash])
    }

    /// «english/» — спільна папка даних для підпису «Папка».
    public static func folderLabel(_ m: ModuleManifest) -> String {
        let prefixes = m.writes.map(staticPrefix).filter { !$0.isEmpty }
        guard var common = prefixes.first?.split(separator: "/").map(String.init) else { return "—" }
        for p in prefixes.dropFirst() {
            let parts = p.split(separator: "/").map(String.init)
            common = Array(zip(common, parts).prefix { $0.0 == $0.1 }.map(\.0))
        }
        return common.isEmpty ? "—" : common.joined(separator: "/") + "/"
    }

    /// Рядки таблиці з тексту файлу: `.csv` — як є; `.md` — перша таблиця Markdown або список «- a — b — c» (≥ 2 поля, ≥ 2 рядки);
    /// `.json` — масив обʼєктів зі скалярними полями. Нетабличне — nil.
    public static func table(path: String, text: String) -> [[String]]? {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "csv": return csvRows(text)
        case "json": return jsonRows(text)
        case "md", "markdown", "txt": return markdownTable(text) ?? dashList(text)
        default: return nil
        }
    }

    /// Найбільша таблиця серед файлів модуля → CSV (назва файлу, текст). Нетабличних даних — nil (кнопки «Експортувати CSV» немає).
    public static func csvExport(_ m: ModuleManifest, lebase: URL) -> (name: String, csv: String)? {
        var best: (String, [[String]])?
        for f in files(m, lebase: lebase) {
            guard let text = try? String(contentsOf: lebase.appendingPathComponent(f), encoding: .utf8),
                  let rows = table(path: f, text: text) else { continue }
            if rows.count > (best?.1.count ?? 0) { best = (f, rows) }
        }
        guard let (f, rows) = best else { return nil }
        let name = "\(m.id)-\(((f as NSString).lastPathComponent as NSString).deletingPathExtension).csv"
        return (name, csv(rows))
    }

    public static func csv(_ rows: [[String]]) -> String {
        rows.map { r in
            r.map { c in c.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" }) ? "\"" + c.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : c }
                .joined(separator: ",")
        }.joined(separator: "\n") + "\n"
    }

    static func markdownTable(_ text: String) -> [[String]]? {
        var rows: [[String]] = []
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("|") {
                var cells = t.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                if cells.first == "" { cells.removeFirst() }
                if cells.last == "" { cells.removeLast() }
                if cells.allSatisfy({ !$0.isEmpty && $0.allSatisfy { "-:".contains($0) } }) { continue }   // |---|---|
                rows.append(cells)
            } else if !rows.isEmpty { break }
        }
        return rows.count >= 2 ? rows : nil
    }

    static func dashList(_ text: String) -> [[String]]? {
        let items = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("- ") || $0.hasPrefix("* ") }
            .map { $0.dropFirst(2).components(separatedBy: " — ").map { $0.trimmingCharacters(in: .whitespaces) } }
        let multi = items.filter { $0.count >= 2 }
        guard multi.count >= 2, multi.count * 2 >= items.count else { return nil }
        return multi
    }

    static func csvRows(_ text: String) -> [[String]]? {
        let lines = text.split(separator: "\n").map(String.init)
        return lines.isEmpty ? nil : lines.map { $0.components(separatedBy: ",") }
    }

    static func jsonRows(_ text: String) -> [[String]]? {
        guard let arr = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [[String: Any]], !arr.isEmpty else { return nil }
        var keys: [String] = []
        for o in arr { for k in o.keys.sorted() where !keys.contains(k) { keys.append(k) } }
        var rows = [keys]
        for o in arr {
            var r: [String] = []
            for k in keys {
                switch o[k] {
                case let s as String: r.append(s)
                case let n as NSNumber: r.append(n.stringValue)
                case nil, is NSNull: r.append("")
                default: return nil   // вкладені обʼєкти — не таблиця
                }
            }
            rows.append(r)
        }
        return rows
    }
}
