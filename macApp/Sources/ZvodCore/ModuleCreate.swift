import Foundation

// Цикл створення модуля (MOD-01 → MOD-02, `modules.md` «Цикл створення»): крок «дані» перед планом, умова «можна створити»,
// стадії розмови і ✓-список «Агент перевірив» на картці підключення. Чисті функції — UI лише показує.

extension ModuleChat {
    /// Крок «дані» (блок ```data``` у відповіді агента): звідки модуль братиме дані і що агент там реально побачив.
    public struct DataCheck: Codable, Equatable, Sendable {
        /// «english/words.md», «mcp:gsheets «Розклад салону»», «нові».
        public var source: String
        /// base — файли бази, external — підключене джерело чи мережа, new — модуль заводить дані сам.
        public var kind: String
        /// 1–3 записи з джерела, як є.
        public var sample: [String]
        /// Чого бракує для доступу (підключити джерело, дозволити мережу). Порожньо — доступ є.
        public var need: String?
        /// Скільки записів у джерелі всього, якщо агент знає («3 з 40»).
        public var total: Int?

        public init(source: String, kind: String, sample: [String], need: String? = nil, total: Int? = nil) {
            self.source = source; self.kind = kind; self.sample = sample; self.need = need; self.total = total
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? ""
            kind = ((try? c.decodeIfPresent(String.self, forKey: .kind)) ?? "base").lowercased()
            sample = ((try? c.decodeIfPresent([String].self, forKey: .sample)) ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            need = try? c.decodeIfPresent(String.self, forKey: .need)
            total = (try? c.decodeIfPresent(Int.self, forKey: .total)) ?? nil
        }

        /// Назва джерела для людини: «mcp:grafana» → «Grafana», «english/words.md» — як є.
        public var sourceTitle: String {
            let t = source.trimmingCharacters(in: .whitespaces)
            guard t.lowercased().hasPrefix("mcp:") else { return t }
            let n = t.dropFirst(4).trimmingCharacters(in: .whitespaces)
            return n.prefix(1).uppercased() + n.dropFirst()
        }

        /// MOD-01b: підпис під зразком — «Агент прочитав 3 з 40 записів, щоб показати, як виглядатимуть рядки. Усі — після «Створити модуль».»
        public var sampleNote: String? {
            guard !isNew, needsAccess == nil, !sample.isEmpty else { return nil }
            let n = sample.count
            let read: String
            if let t = total, t > n { read = "\(n) з \(t) \(Plural.uk(t, "запису", "записів", "записів"))" }
            else { read = "\(n) \(Plural.uk(n, "запис", "записи", "записів"))" }
            return "Агент прочитав \(read), щоб показати, як виглядатимуть рядки. Усі — після «Створити модуль»."
        }

        /// MOD-01b, дані нові: «Модуль сам заведе файл english/words.md і почне з порожнього списку.»
        public var newNote: String? {
            guard isNew else { return nil }
            let t = source.trimmingCharacters(in: .whitespaces)
            let file = t.isEmpty || t.lowercased() == "нові" ? nil : t
            return "Модуль сам заведе \(file.map { "файл \($0)" } ?? "свій файл") і почне з порожнього списку."
        }

        /// Зразка немає, доступу не бракує і дані не нові — агент не зміг прочитати джерело в розмові; дані перевірить скрипт.
        public var scriptNote: String? {
            guard !isNew, needsAccess == nil, sample.isEmpty else { return nil }
            return "Зразка немає: у розмові агент не ходить у мережу. Справжні дані перевірить перший запуск скрипта під час створення — не прийдуть, модуль не ввімкнеться."
        }

        public var isNew: Bool { kind == "new" }
        public var needsAccess: String? {
            let n = need?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return n.isEmpty ? nil : n
        }
        /// Є що будувати: доступ є і агент показав реальні записи (або дані нові).
        public var ready: Bool { needsAccess == nil && (isNew || !sample.isEmpty) }
    }
}

public enum ModuleCreate {
    /// MOD-04: новий модуль — лише блок на «Сьогодні» (віджет є, вкладки немає) → на «Сьогодні» картка
    /// «Новий блок · чернетка» з живим блоком і «Додати / Змінити / Не треба» замість великої картки підключення.
    public static func isBlockDraft(_ m: ModuleManifest) -> Bool {
        m.placement.today == true && m.widget != nil && (m.placement.tab != true || m.panel == nil)
    }

    /// Чи можна натиснути «Створити модуль» (критерій приймання: недоступно без зразка або доступу).
    public enum Gate: Equatable, Sendable {
        case ready
        /// Плану ще немає — кнопки немає взагалі.
        case noPlan
        /// План є, а зразка реальних даних — ні.
        case noSample
        /// Агент не має доступу до джерела: що підключити чи дозволити.
        case needsAccess(String)

        /// Підпис під вимкненою кнопкою.
        public var hint: String? {
            switch self {
            case .ready, .noPlan: return nil
            case .noSample: return "Спершу агент має показати зразок твоїх даних — інакше модуль вийде порожнім"
            case .needsAccess(let n): return "Потрібен доступ: \(n)"
            }
        }
    }

    /// MOD-01b: підпис під вимкненою «Створити модуль», коли бракує доступу.
    public static func accessHint(_ d: ModuleChat.DataCheck) -> String {
        let name = d.sourceTitle.isEmpty ? (d.needsAccess ?? "джерела") : d.sourceTitle
        return "Спершу дай доступ до \(name) — або створи без даних і підключи потім"
    }

    /// MOD-02a: скільки разів агент сам виправляє новий модуль після перевірки аппки, поки не здасться.
    public static let maxFixAttempts = 2

    /// Чи запускати ще один автоматичний хід «виправ»: перевірка не пройдена і спроби не вичерпано.
    public static func shouldAutoFix(attempts: Int, canEnable: Bool) -> Bool {
        !canEnable && attempts < maxFixAttempts
    }

    /// Відповіді розмови по порядку. Зразок береться з останньої відповіді, де він є; план — з останньої.
    /// `secretsReady` — усі ключі з плану вже в Keychain: тоді «потрібен доступ» знято — справжні дані перевірить
    /// запуск скрипта під час збірки (агент зразка показати не може: ключа в нього немає).
    public static func gate(_ replies: [ModuleChat.Reply], secretsReady: Bool = false) -> Gate {
        guard let plan = replies.last?.plan else { return .noPlan }
        let wantsSecrets = !plan.neededSecrets.isEmpty
        // Скрипт сам перевірить дані запуском: без ключів — одразу, з ключами — коли вони в Keychain.
        let scriptCovers = wantsSecrets ? secretsReady : plan.byScript
        guard let data = replies.last(where: { $0.data != nil })?.data else { return scriptCovers ? .ready : .noSample }
        if let n = data.needsAccess { return scriptCovers ? .ready : .needsAccess(n) }
        if data.ready { return .ready }
        return scriptCovers ? .ready : .noSample
    }

    /// Рядок ходу «Створити модуль» про id і ключі: id з плану обовʼязковий (під ним лежать ключі).
    public static func secretsLine(_ plan: ModuleChat.Plan, missing: [String]) -> String? {
        guard let id = plan.moduleId else { return nil }
        var out = "id модуля — рівно «\(id)» (папка .lebase/modules/\(id)/)."
        let need = plan.neededSecrets
        guard !need.isEmpty else { return out }
        let have = need.map(\.id).filter { !missing.contains($0) }
        if !have.isEmpty { out += " Ключі вже в Keychain: \(have.joined(separator: ", ")) — скрипт бере їх через lebase.secret, перевір запуском." }
        if !missing.isEmpty {
            out += " Ключів ще немає: \(missing.joined(separator: ", ")) — скрипт має кинути зрозумілу помилку «Додай … у налаштуваннях модуля», панель — показати порожній стан з тим самим проханням; запуск на реальних даних пропусти."
        }
        return out
    }

    /// Стадія розмови «Новий модуль»: від неї залежить, чи видно картку підключення і з якими кнопками.
    public enum Stage: Equatable, Sendable {
        /// Уточнення, дані, план — модуля ще немає.
        case talking
        /// Агент пише модуль — картки немає.
        case building
        /// Аппка перевірила, агент виправляє — картка з бейджем «агент виправляє…», без кнопок увімкнення.
        case fixing
        /// Агент закінчив — картка з перевіркою.
        case done
    }

    /// Модулі, які написала розмова (папки `.lebase/modules/<id>/` у змінених файлах ходів), у порядку появи.
    /// Потрібно, щоб відкрити розмову з вкладки «Агент» і знати, який модуль «новий» (картка MOD-02).
    public static func createdModules(_ runs: [AgentRunRecord]) -> [String] {
        var out: [String] = []
        for f in runs.flatMap(\.changedFiles) {
            let parts = f.split(separator: "/", omittingEmptySubsequences: true)
            guard parts.count >= 3, parts[0] == ".lebase", parts[1] == "modules" else { continue }
            let id = String(parts[2])
            if !out.contains(id) { out.append(id) }
        }
        return out
    }

    /// `buildStarted` — «Створити модуль» уже натиснуто; `running` — є незавершений хід (у черзі чи працює);
    /// `fixing` — останній хід — виправлення після автоперевірки; `moduleExists` — папка модуля з'явилась.
    public static func stage(buildStarted: Bool, running: Bool, fixing: Bool, moduleExists: Bool) -> Stage {
        guard buildStarted else { return moduleExists && !running ? .done : .talking }
        if running { return fixing && moduleExists ? .fixing : .building }
        return moduleExists ? .done : .talking
    }
}

/// ✓-список «Агент перевірив» на картці підключення (MOD-02) і вердикт «можна вмикати».
/// Модуль з налаштованим джерелом і порожніми даними перевірку не проходить.
public enum ModuleInstallCheck {
    public struct Item: Equatable, Sendable {
        public var ok: Bool
        public var text: String
        public init(ok: Bool, text: String) { self.ok = ok; self.text = text }
    }

    public struct Report: Equatable, Sendable {
        public var items: [Item]
        /// Усі пункти пройдено — є «Увімкнути».
        public var canEnable: Bool { !items.isEmpty && items.allSatisfy(\.ok) }
        /// Перший провалений пункт — одне речення на картці.
        public var blocker: String? { items.first { !$0.ok }?.text }
        /// Проваленi пункти — для ходу «виправ».
        public var failures: [String] { items.filter { !$0.ok }.map(\.text) }
    }

    /// Файл даних модуля: шлях відносно бази і скільки в ньому записів.
    public struct DataFile: Equatable, Sendable {
        public var path: String
        public var records: Int
        public init(path: String, records: Int) { self.path = path; self.records = records }
    }

    /// Чи модуль мусить мати дані з першої версії: є джерело синку або в розмові агент показав зразок з наявного джерела.
    public static func expectsData(_ m: ModuleManifest, data: ModuleChat.DataCheck?) -> Bool {
        if let s = m.sync?.source?.trimmingCharacters(in: .whitespaces), !s.isEmpty { return true }
        if let d = data, !d.isNew, !d.sample.isEmpty { return true }
        return false
    }

    /// Записи у файлі: непорожні рядки без заголовків, frontmatter, розділювачів таблиць і дужок JSON.
    public static func records(_ text: String) -> Int {
        var n = 0, inFront = false
        for (i, raw) in text.components(separatedBy: "\n").enumerated() {
            let t = raw.trimmingCharacters(in: .whitespaces)
            if t == "---" { if i == 0 { inFront = true } else if inFront { inFront = false }; continue }
            if inFront || t.isEmpty || t.hasPrefix("#") || t.hasPrefix("<!--") { continue }
            if t.allSatisfy({ "{}[],|-: ".contains($0) }) { continue }
            n += 1
        }
        return n
    }

    /// Файли бази за `reads` + `writes` модуля (без самої папки модуля, приватного і .git), до `limit` штук.
    public static func dataFiles(_ m: ModuleManifest, lebase: URL, limit: Int = 200) -> [DataFile] {
        let patterns = Array(Set(m.reads + m.writes))
        let own = ".lebase/modules/\(m.id)/"
        var roots = Set<String>()
        if m.isScriptSync { roots.insert(m.dataFolder) }   // сирі дані скрипта — теж дані модуля
        for p in patterns {
            let prefix = p.split(separator: "*", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? p
            let dir = prefix.contains("/") ? String(prefix[..<(prefix.lastIndex(of: "/") ?? prefix.startIndex)]) : ""
            roots.insert(prefix == p && !p.contains("*") ? p : dir)
        }
        var out: [DataFile] = []
        var seen = Set<String>()
        let fm = FileManager.default
        func consider(_ rel: String) {
            let local = ModuleScriptPolicy.isLocalData(rel, manifest: m)
            guard out.count < limit, local || !rel.hasPrefix(own), !seen.contains(rel), local || ModuleAPI.allowed(rel, patterns: patterns) else { return }
            seen.insert(rel)
            let text = (try? String(contentsOf: lebase.appendingPathComponent(rel), encoding: .utf8)) ?? ""
            out.append(DataFile(path: rel, records: records(text)))
        }
        var visited = 0   // база велика, а картка рахує це в body — обходимо обмежено
        for root in roots.sorted() {
            let url = root.isEmpty ? lebase : lebase.appendingPathComponent(root)
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if !isDir.boolValue { consider(root); continue }
            guard let en = fm.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) else { continue }
            for case let f as URL in en {
                visited += 1
                guard out.count < limit, visited < limit * 20 else { break }
                guard (try? f.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
                let rel = String(f.standardizedFileURL.path.dropFirst(lebase.standardizedFileURL.path.count + 1))
                consider(rel)
            }
        }
        return out.sorted { $0.path < $1.path }
    }

    /// Звести результати автоперевірки (`ModuleLint.check`), знімків (`ModuleSnapshot`, nil — ще не рендерили) і даних у ✓-список.
    /// `brief` — чи є `brief.md` (опис і правила); nil — не перевіряти (модуль не з розмови створення).
    /// `script` — підсумок запуску скрипта синку аппкою (nil — скрипта немає або ще не запускали).
    /// `readsData` (21.11): панель з даними і в стані «даних ще немає» виглядає по-різному — nil, якщо не порівнювали.
    public static func report(manifest m: ModuleManifest, issues: [String], shots: Int?, data: [DataFile], expectsData: Bool,
                              source: String? = nil, brief: Bool? = nil, script: ModuleSyncEntry? = nil, readsData: Bool? = nil) -> Report {
        var items: [Item] = []
        let files = [m.panel, m.widget].compactMap { $0 }
        func fileIssues(_ f: String) -> [String] { issues.filter { $0.hasPrefix(f + ":") } }
        let manifestIssues = issues.filter { i in !files.contains { i.hasPrefix($0 + ":") } }
        items.append(manifestIssues.isEmpty ? Item(ok: true, text: "маніфест валідний") : Item(ok: false, text: "маніфест: \(manifestIssues[0])"))

        let filled = data.filter { $0.records > 0 }
        let total = filled.reduce(0) { $0 + $1.records }
        if let first = filled.first {
            let more = filled.count > 1 ? " і ще \(filled.count - 1)" : ""
            items.append(Item(ok: true, text: "дані: \(first.path)\(more) — \(total) \(plural(total))"))
            // «Порожня панель» за рендером: дані є, а панель з ними така сама, як без них, — вона їх не читає.
            if readsData == false {
                items.append(Item(ok: false, text: "панель не показує даних: з ними і без них виглядає однаково — вона їх не читає"))
            }
        } else if expectsData, script?.reason != "secret", script?.reason != "offline" {
            let from = source.map { " — у джерелі «\($0)» вони є" } ?? ""
            items.append(Item(ok: false, text: "дані порожні\(from): модуль покаже порожній екран"))
        } else {
            items.append(Item(ok: true, text: "даних ще немає — модуль почне з першого запису"))
        }

        if let p = m.panel {
            let i = fileIssues(p)
            items.append(i.isEmpty ? Item(ok: true, text: "панель: стилі й іконки аппки") : Item(ok: false, text: i[0]))
        }
        if let w = m.widget {
            let i = fileIssues(w)
            items.append(i.isEmpty ? Item(ok: true, text: "блок на «Сьогодні»: стилі й іконки аппки") : Item(ok: false, text: i[0]))
        }
        if let n = shots, !files.isEmpty {
            items.append(n > 0 ? Item(ok: true, text: "рендериться: \(n) \(n == 1 ? "знімок" : n < 5 ? "знімки" : "знімків") (темна, світла, 360 px)")
                               : Item(ok: false, text: "панель не рендериться"))
        }
        if let s = script {
            if s.ok { items.append(Item(ok: true, text: "скрипт оновив дані: \(s.note)")) }
            else if s.reason == "secret" { items.append(Item(ok: true, text: "скрипт чекає ключа — додай його в налаштуваннях модуля")) }
            else if s.reason == "offline" { items.append(Item(ok: true, text: "скрипт не перевірено — немає мережі")) }
            else { items.append(Item(ok: false, text: "скрипт синку впав: \(s.note)")) }
        }
        if let brief {
            items.append(brief ? Item(ok: true, text: "опис і правила записано") : Item(ok: false, text: "немає \(ModuleBrief.file) — опису і правил модуля"))
        }
        return Report(items: items)
    }

    static func plural(_ n: Int) -> String {
        let d = n % 10, h = n % 100
        if d == 1 && h != 11 { return "запис" }
        if (2...4).contains(d) && !(12...14).contains(h) { return "записи" }
        return "записів"
    }
}

/// Швидка зміна блоку з «Сьогодні» (MOD-08): 3–4 чипи частих правок. Чип з налаштування маніфесту застосовується одразу,
/// решта — прохання агенту (`changeModule`, картка «було → стане»).
public enum ModuleQuickEdit {
    public enum Action: Equatable, Sendable {
        case setting(key: String, value: SettingValue)
        case agent(String)
    }

    public struct Chip: Equatable, Sendable, Identifiable {
        public var title: String
        public var action: Action
        public var id: String { title }
    }

    /// Загальні правки блоку, коли налаштувань мало.
    public static let generic = ["компактніше", "більші цифри", "більше деталей"]

    public static func chips(_ m: ModuleManifest, values: [String: SettingValue], limit: Int = 4) -> [Chip] {
        var out: [Chip] = []
        for s in m.settings ?? [] where out.count < min(3, limit) {
            let cur = values[s.key] ?? s.default
            switch s.type {
            case "bool":
                let on: Bool = { if case .bool(let b)? = cur { return b }; return false }()
                out.append(Chip(title: boolTitle(s.title, on: on), action: .setting(key: s.key, value: .bool(!on))))
            case "choice":
                let curS: String? = { if case .string(let x)? = cur { return x }; return nil }()
                if let o = (s.options ?? []).first(where: { $0 != curS }) {
                    out.append(Chip(title: "\(lowerFirst(s.title)): \(o)", action: .setting(key: s.key, value: .string(o))))
                }
            case "number":
                guard case .number(let v)? = cur, v != 0 else { continue }
                let half = (v / 2).rounded(), double = v * 2
                let next: Double? = half >= (s.min ?? 1) && half != v ? half : (s.max.map { double <= $0 } ?? true) ? double : nil
                if let n = next {
                    out.append(Chip(title: "\(lowerFirst(s.title)): \(fmt(n)) замість \(fmt(v))", action: .setting(key: s.key, value: .number(n))))
                }
            default: continue
            }
        }
        for g in generic where out.count < limit { out.append(Chip(title: g, action: .agent(g))) }
        return out
    }

    /// Прохання агенту: зміна саме блоку на «Сьогодні», щоб превʼю відкрилось там (`ModuleProposal.isWidgetOnly`).
    public static func request(_ text: String, manifest m: ModuleManifest) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let w = m.widget else { return t }
        return "Блок на «Сьогодні» (\(w)): \(t)"
    }

    static func boolTitle(_ title: String, on: Bool) -> String {
        let t = lowerFirst(title)
        if t.hasPrefix("показувати ") { return (on ? "сховати " : "показувати ") + t.dropFirst("показувати ".count) }
        return (on ? "вимкнути: " : "увімкнути: ") + t
    }

    static func lowerFirst(_ s: String) -> String { s.prefix(1).lowercased() + s.dropFirst() }

    static func fmt(_ d: Double) -> String { d == d.rounded() ? String(Int(d)) : String(d) }
}
