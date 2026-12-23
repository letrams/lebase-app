import Foundation

// Розпитування перед планом, референси й опис модуля (`modules.md` «Розпитування», «Референси», «Опис і правила»).
// Рішення 17.11: агент не будує, поки не зʼясує логіку — чотири теми пачками по 2–4 питання, рекомендований варіант першим;
// скриншоти-референси лежать у чернетці поза git і після «Створити модуль» переїжджають у `refs/` модуля;
// зʼясоване агент записує в `brief.md` — його читає кожна наступна зміна.

extension ModuleChat {
    /// Рядок поступу розпитування: `@@ Дані || 2` — тема цієї пачки питань і скільки тем лишилось після неї.
    public struct Topic: Equatable, Sendable {
        public var title: String
        public var left: Int
        public init(title: String, left: Int) { self.title = title; self.left = left }

        /// «Дані · лишилось ще 2 теми» / «Вигляд і дії · остання тема».
        public var label: String {
            left > 0 ? "\(title) · лишилось ще \(left) \(Plural.uk(left, "тема", "теми", "тем"))" : "\(title) · остання тема"
        }

        static func parse(_ line: String) -> Topic? {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("@@") else { return nil }
            let parts = t.dropFirst(2).components(separatedBy: "||").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let title = parts.first, !title.isEmpty else { return nil }
            let digits = parts.dropFirst().first.map { $0.filter(\.isNumber) } ?? ""
            return Topic(title: title, left: min(max(Int(digits) ?? 0, 0), topics.count))
        }
    }

    /// Переказ референса (блок ```ref```): що агент побачив на зображенні, що бере в модуль і чого не бере.
    public struct RefCheck: Codable, Equatable, Sendable {
        public var see: String
        public var take: [String]
        public var skip: [String]

        public init(see: String, take: [String] = [], skip: [String] = []) { self.see = see; self.take = take; self.skip = skip }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func list(_ k: CodingKeys) -> [String] {
                let many = (try? c.decodeIfPresent([String].self, forKey: k)) ?? nil
                let one = (try? c.decodeIfPresent(String.self, forKey: k)) ?? nil
                return (many ?? one.map { [$0] } ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            }
            see = ((try? c.decodeIfPresent(String.self, forKey: .see)) ?? nil ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            take = list(.take)
            skip = list(.skip)
        }

        public var isEmpty: Bool { see.isEmpty && take.isEmpty && skip.isEmpty }
    }

    /// Теми розпитування по порядку — кожна наступна залежить від попередньої.
    public static let topics = ["Мета", "Дані", "Логіка", "Вигляд і дії"]

    /// Кнопка «Досить питань — покажи план»: решту агент домислює і позначає в плані як припущення.
    public static let enoughText = "Досить питань — покажи план"

    /// Відповіді на пачку питань одним повідомленням: одне питання — сама відповідь, кілька — «питання → відповідь» рядками.
    /// Вибране в пачці → одне повідомлення агенту. Кілька варіантів одного питання (`??+`) — через кому, у порядку варіантів.
    public static func answerText(_ questions: [Question], answers: [String: [String]]) -> String {
        let pairs = questions.compactMap { q -> (String, String)? in
            let picked = q.options.filter { (answers[q.text] ?? []).contains($0) }
            return picked.isEmpty ? nil : (q.text, picked.joined(separator: ", "))
        }
        if pairs.count == 1 { return pairs[0].1 }
        return pairs.map { "\($0.0) → \($0.1)" }.joined(separator: "\n")
    }

    /// MOD-01e: надіслані відповіді пачки — назад на пари «питання → вибір», щоб бульбашка показала питання сірим.
    /// nil — звичайне повідомлення (хоч один рядок не «питання → відповідь»).
    public static func answerPairs(_ text: String) -> [(question: String, answer: String)]? {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        guard lines.count > 1 else { return nil }
        var out: [(question: String, answer: String)] = []
        for l in lines {
            guard let r = l.range(of: " → ") else { return nil }
            let q = String(l[..<r.lowerBound]), a = String(l[r.upperBound...])
            guard !q.isEmpty, !a.isEmpty else { return nil }
            out.append((q, a))
        }
        return out
    }

    /// Скільки питань саме цієї пачки вже мають відповідь — старі вибори інших пачок не рахуються (інакше:
    /// 2 вибори з минулої пачки + 2 нові давали «4 з 4», і пачка пішла недовибраною).
    public static func answered(_ questions: [Question], answers: [String: [String]]) -> Int {
        questions.filter { !(answers[$0.text] ?? []).isEmpty }.count
    }

    /// Пачка йде сама, щойно на всі питання є відповідь, — лише коли в ній немає питань з кількома варіантами;
    /// з ними — кнопка «Відповісти», щоб людина встигла вибрати все.
    public static func autoSends(_ questions: [Question]) -> Bool { !questions.contains(where: \.multi) }

    /// Клік по варіанту: звичайне питання — заміна, `??+` — увімкнути / вимкнути.
    public static func toggle(_ q: Question, option: String, in answers: [String: [String]]) -> [String: [String]] {
        var a = answers
        if q.multi {
            var cur = a[q.text] ?? []
            if let i = cur.firstIndex(of: option) { cur.remove(at: i) } else { cur.append(option) }
            a[q.text] = cur.isEmpty ? nil : cur
        } else {
            a[q.text] = [option]
        }
        return a
    }

    /// Чи показувати «Досить питань»: агент ще питає, плану немає.
    public static func canSkipQuestions(_ r: Reply) -> Bool { !r.questions.isEmpty && r.plan == nil }

    /// Як агент розпитує — частина першого промпту (`askPrompt`).
    static let grillRule = """
    СПЕРШУ РОЗПИТАЙ, ПОТІМ ПЛАН. Мета: ти знаєш усю логіку модуля до того, як писати, і людина нічого не переробляє.
    Теми — по порядку, кожна наступна залежить від попередньої:
    1. «Мета» — для чого модуль, що людина робить з ним у звичайний день, за чим видно, що він корисний.
    2. «Дані» — звідки беруться, що є в одному записі, хто і як часто їх змінює, чи треба писати назад.
       У цій темі справді прочитай джерело і покажи зразок блоком data (нижче).
    3. «Логіка» — що рахується і як, статуси й переходи, що вважається «зроблено»; крайні випадки: порожньо,
       джерело недоступне, записів дуже багато, запис без обовʼязкового поля.
    4. «Вигляд і дії» — розкладка, які кнопки й команди потрібні, що з них працює кодом, а що ходом агента.
    Правила:
    - Одна відповідь — одна тема: одне коротке речення і 2–4 питання цієї теми, кожне окремим рядком
      ?? Питання || варіант || варіант || варіант
      Питання — до 10 слів, варіанти — 1–5 слів. ПЕРШИЙ варіант — той, який радиш ти. Людина може відповісти й своїм текстом.
      Де доречно вибрати КІЛЬКА варіантів одразу (що показувати, на що дивитись, які джерела) — пиши `??+` замість `??`:
      ??+ На що дивитись агенту? || назва і статус || опис і коментарі || код у репо
      Відповідь на таке питання прийде переліком через кому.
    - Першим рядком відповіді з питаннями: @@ <назва теми> || <скільки тем лишиться після цієї>
      (наприклад «@@ Дані || 2»). Назви тем — рівно як у списку.
    - Не питай очевидного: тему, яка зрозуміла із запиту, відповідей чи зображення, пропусти (і не рахуй у «лишиться»).
    - Відповідь відкрила нову гілку — ще одна пачка в тій самій темі, але не більше однієї; далі наступна тема.
    - Малий запит (один блок чи одне число на «Сьогодні») — щонайбільше одна пачка питань, далі дані й план.
    - Людина пише «\(enoughText)» — більше не питай: решту виріши сам, прочитай дані (блок data) і покажи план;
      усе, що вирішив без неї, перелічи в "assumptions" плану.
    - ПЕРША ВІДПОВІДЬ — швидка: не читай базу і джерела, не запускай інструментів (крім Read для зображень з повідомлення).
      Лише перша незакрита тема і одне речення: «Є скриншот схожої аппки чи свій малюнок — перетягни в поле, візьму структуру».
    """

    /// Блок переказу референса — однаково в промпті й у розборі (`RefCheck`).
    static let refRule = """
    ЗОБРАЖЕННЯ. У повідомленні людини може бути ![](шлях) — це референс: скриншот схожої аппки, макет або малюнок від руки.
    Відкрий кожен (Read) перед відповіддю. Бери СТРУКТУРУ І ЛОГІКУ: що показано (колонки, поля, групування), як розкладено
    (таблиця, канбан, календар, картки), які є дії. НЕ бери вигляд: кольори, шрифти й оформлення — лише від Lebase.
    Одразу перекажи, що зрозумів, блоком і спитай підтвердження:
    ```ref
    {"see": "<що на зображенні — одне-два речення>", "take": ["<що беру в модуль>", "…"], "skip": ["<чого не беру і чому>", "…"]}
    ```
    ?? Правильно зрозумів референс? || так || поправлю
    Малюнок від руки чи схема — частіше перепитуй про неясні місця. Чого не розібрав — так і скажи, не вгадуй.
    """

    /// Рядки плану про логіку і спосіб оновлення даних — частина першого промпту.
    static let planLogicRule = """
    У "rows" плану обовʼязково: «Логіка» (правила й крайні випадки, 1–3 речення) і «Як працює» — що робить код, а що хід агента:
    рахувати, фільтрувати, сортувати, відмічати — кодом у панелі (миттєво й безкоштовно); хід агента — лише там, де треба подумати.
    "assumptions" — масив коротких речень: що ти вирішив сам, бо людина не відповіла чи сказала «досить питань».
    Немає припущень — порожній масив.

    ХТО ОНОВЛЮЄ ДАНІ із зовнішнього джерела — три способи, вибирай у темі «Дані» і радь першим варіантом питання:
    1. Скрипт (sync.js у модулі, без агента): за секунди, безкоштовно, не в денний ліміт. Радь його ЗАВЖДИ, коли в сервісу є
       API (відкритий або з ключем) і дані треба лише забрати й перекласти у файли — навіть якщо це джерело вже підключене
       до Claude як конектор. Скрипт ходить лише по https на домени з "network" і бачить лише свій модуль.
    2. Агент за розкладом: коли API немає (лише конектор Claude), або без судження даних не отримати.
    3. Скрипт + агент: скрипт забирає сирі дані, агент на СВОЄМУ рідшому розкладі опрацьовує вже готові файли (підсумок,
       «що зависло», класифікація) і в джерело не ходить. Спитай, як часто переосмислювати:
       «?? Як часто переосмислювати? || раз на день || після кожного оновлення || лише коли натисну».
    Питання про спосіб — з ціною кожного, наприклад: «?? Як оновлювати беклог з Jira? || скриптом — за секунди, без ліміту,
    потрібен API-токен || агентом через підключену Jira — без токена, але в денний ліміт».
    Скрипту потрібен ключ — у плані "secrets": [{"id", "title", "hint"}] ("hint" — де його взяти, кроками) і "id" —
    майбутній id модуля латинкою. Сам ключ НЕ проси в розмові й не приймай у повідомленні: людина введе його в картці плану,
    він піде в Keychain, ти його не побачиш. Немає ключів — "secrets" не пиши, "id" — усе одно пиши.
    ДОСТУП: джерело вимагає входу — спершу найлегший спосіб: ключ надовго (API-токен, service token) у "secrets" → готовий
    конектор Claude / MCP → лише потім вхід через браузер ("login" у маніфесті). Команд для термінала — ніколи. У плані тоді
    "access": {"service": "<назва>", "where": "<домен і чим закрито>", "chosen": "key|connector|login",
    "key": "<одне речення: чому так / чому ні>", "connector": "<…>", "login": "<…>"}.
    ДЕ ЛЕЖАТЬ ДАНІ: сирий знімок джерела (те, що скрипт просто забрав) — у .lebase/modules/<id>/data/, поза git, тягнеться
    заново; те, що має цінність як запис (опрацьоване агентом, те, що править людина, прогрес) — у файлах бази за "writes".
    У «Як працює» скажи прямо: «дані оновлює скрипт щогодини, без агента» / «скрипт щогодини забирає задачі, агент раз на день
    пише, що зависло» / «дані оновлює агент раз на день» — і що куди лягає.
    """
}

/// Референси модуля: зображення, які людина дала в розмові створення.
/// Поки розмова йде — чернетка в `.lebase/runs/drafts/<id>/refs/` (`.lebase/runs/` не в git); після «Створити модуль»
/// аппка переносить їх у `.lebase/modules/<id>/refs/`, і вони йдуть комітом модуля. В експорт не потрапляють.
public enum ModuleRefs {
    /// Папка референсів у папці модуля.
    public static let folder = "refs"
    /// Чернетки розмов — у службовій папці запусків (gitignored, `HealthCheck`).
    public static let draftRoot = ".lebase/runs/drafts"
    /// Скільки живе покинута чернетка.
    public static let draftTTL: TimeInterval = 7 * 24 * 3600

    public static func draftFolder(_ id: String) -> String { "\(draftRoot)/\(id)/\(folder)" }

    /// Референси розмови: зображення з чернетки в текстах моїх повідомлень, у порядку появи, без повторів.
    public static func draftPaths(in texts: [String]) -> [String] {
        var out: [String] = []
        for t in texts {
            for r in Attachments.refs(in: t) where r.path.hasPrefix(draftRoot + "/") && !r.path.contains("..") && !out.contains(r.path) {
                out.append(r.path)
            }
        }
        return out
    }

    /// Чи файл з приватної зони — у референси не беремо: агент його не побачить, а копія винесла б його з зони.
    public static func isPrivateSource(_ url: URL, root: URL, privatePaths: [String]) -> Bool {
        Attachments.folder(forSource: url, root: root, privatePaths: privatePaths) != Attachments.folder
    }

    public static let privateRefusal = "З приватної зони референс не беру — агент його не побачить"

    /// Рядок для ходу «Створити модуль»: де референси зараз і де будуть.
    public static func buildNote(_ paths: [String]) -> String? {
        guard !paths.isEmpty else { return nil }
        let names = paths.map { ($0 as NSString).lastPathComponent }
        return """
        Референси людини: \(paths.joined(separator: ", ")). Сам їх не копіюй і не переноси: після створення аппка покладе їх \
        у папку модуля як \(names.map { "\(folder)/\($0)" }.joined(separator: ", ")) — у brief.md посилайся саме так.
        """
    }

    /// Перенести референси чернетки в `.lebase/modules/<id>/refs/`. Повертає нові шляхи від кореня бази.
    /// Чого вже немає на диску — пропускає; порожні папки чернетки прибирає.
    @discardableResult
    public static func adopt(_ paths: [String], moduleId: String, root: URL) -> [String] {
        let fm = FileManager.default
        let rel = ".lebase/modules/\(moduleId)/\(folder)"
        let dest = root.appendingPathComponent(rel)
        var out: [String] = []
        for p in paths where p.hasPrefix(draftRoot + "/") && !p.contains("..") {
            let src = root.appendingPathComponent(p)
            guard fm.fileExists(atPath: src.path) else { continue }
            guard (try? fm.createDirectory(at: dest, withIntermediateDirectories: true)) != nil else { continue }
            let name = (p as NSString).lastPathComponent
            let to = dest.appendingPathComponent(name)
            if fm.fileExists(atPath: to.path) { try? fm.removeItem(at: to) }
            guard (try? fm.moveItem(at: src, to: to)) != nil else { continue }
            out.append("\(rel)/\(name)")
            // refs/ і папка чернетки — якщо спорожніли.
            var dir = src.deletingLastPathComponent()
            for _ in 0..<2 {
                guard (try? fm.contentsOfDirectory(atPath: dir.path))?.isEmpty == true else { break }
                try? fm.removeItem(at: dir)
                dir = dir.deletingLastPathComponent()
            }
        }
        return out
    }

    /// «Почати заново»: чернетка розмови більше не потрібна.
    public static func discard(draftId: String, root: URL) {
        guard !draftId.isEmpty, !draftId.contains("/"), !draftId.contains("..") else { return }
        try? FileManager.default.removeItem(at: root.appendingPathComponent("\(draftRoot)/\(draftId)"))
    }

    /// Покинуті чернетки, старші за `draftTTL`, — прибрати (при запуску аппки).
    public static func sweep(root: URL, now: Date = Date()) {
        let fm = FileManager.default
        let dir = root.appendingPathComponent(draftRoot)
        guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for u in items {
            let m = (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? now
            if now.timeIntervalSince(m) > draftTTL { try? fm.removeItem(at: u) }
        }
    }

    /// Референси вже створеного модуля (шляхи від кореня бази) — для «Опис і правила».
    public static func list(moduleId: String, root: URL) -> [String] {
        let rel = ".lebase/modules/\(moduleId)/\(folder)"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(rel).path)) ?? []
        return names.filter { !$0.hasPrefix(".") && Attachments.isImage($0) }.sorted().map { "\(rel)/\($0)" }
    }
}

/// Опис і правила модуля — `brief.md` у папці модуля: памʼять про те, що зʼясували в розпитуванні.
/// Пише агент разом з модулем, читає й оновлює при кожній зміні; людина бачить у налаштуваннях модуля.
public enum ModuleBrief {
    public static let file = "brief.md"
    /// Перший рядок опису, який агент склав сам зі старого модуля без `brief.md`.
    public static let derivedMark = "> складено з коду, перевір"

    public static func url(moduleId: String, root: URL) -> URL {
        ModuleAPI.dir(root).appendingPathComponent(moduleId).appendingPathComponent(file)
    }

    public static func read(moduleId: String, root: URL) -> String? {
        guard let t = try? String(contentsOf: url(moduleId: moduleId, root: root), encoding: .utf8) else { return nil }
        let s = t.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    /// Опис склав агент з коду (старий модуль) — у налаштуваннях жовте «складено з коду, перевір».
    public static func isDerived(_ text: String) -> Bool {
        text.split(separator: "\n", omittingEmptySubsequences: true).first
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased().hasPrefix("> складено з коду") } ?? false
    }

    /// Текст для показу: без заголовка першого рівня і без позначки «складено з коду» (її показує аппка).
    public static func display(_ text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        while let f = lines.first {
            let t = f.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("# ") || t.lowercased().hasPrefix("> складено з коду") { lines.removeFirst() } else { break }
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Що писати в brief.md — частина ходу «Створити модуль».
    static let writeRule = """
    Разом з модулем напиши .lebase/modules/<id>/\(file) — опис і правила простими словами, без технічних термінів
    (його читає людина в налаштуваннях і ти сам перед кожною зміною). Розділи другого рівня, рівно такі:
    ## Мета — для чого модуль і головний сценарій дня.
    ## Дані — звідки, що в одному записі, хто і як часто змінює, чи пишемо назад.
    ## Правила — що і як рахується, статуси, що вважається «зроблено», крайні випадки.
    ## Як працює — що робить код, а що хід агента; як і коли оновлюються дані.
    ## Припущення — що ти вирішив сам без відповіді людини (немає — «немає»).
    ## Референси — файли refs/<імʼя> і що з кожного взято (не було — розділ не пиши).
    Лише те, про що домовились у розмові, і твої позначені припущення — нічого не вигадуй.
    """

    /// Як писати й перевіряти скрипт синку — частина ходу «Створити модуль».
    static let scriptRule = """
    Якщо в плані дані оновлює скрипт: у manifest.json — "sync": {"by": "script", "script": "sync.js", "every": "<як у плані>"},
    "network": [<лише потрібні домени>], "secrets" — як у плані; змішаний режим — ще "then": {"prompt": "<що агенту зробити
    з готовими даними>", "every": "1d" | "each" | "manual"}. Напиши sync.js за розділом «Скрипт синку» специфікації.
    Перевір його САМ інструментом lebase_module_sync_run (id модуля): він запускає скрипт у справжній аппці й повертає
    підсумок і журнал. «Готово» — лише після вдалого запуску, коли файли даних не порожні й панель їх показує.
    Ключ у код, маніфест, журнал і відповідь не пиши ніколи — лише lebase.secret("<id>").
    """

    /// Зміна модуля: спершу опис, потім код; опис лишається живим (`ModuleProposal.prompt`).
    static func changeRule(_ m: ModuleManifest, folder: String) -> String {
        """
        ОПИС І ПРАВИЛА. Спершу прочитай \(folder)/\(file) (і зображення в \(folder)/\(ModuleRefs.folder)/, якщо є) — там мета, дані, правила
        й припущення модуля. Зміна міняє логіку, дані чи те, що працює кодом / агентом — онови \(file) у тій самій копії.
        Файлу немає (модуль старий) — склади його з коду й даних за тими самими розділами (Мета, Дані, Правила, Як працює,
        Припущення), першим рядком постав «\(derivedMark)».
        Прохання суперечить правилам з \(file) або його можна зрозуміти по-різному — НІЧОГО не пиши і закінчи відповідь
        питаннями (1–3, перший варіант — той, що радиш): ?? Питання || варіант || варіант
        Дрібну й однозначну зміну роби одразу, без питань.
        Міняєш sync.js (скрипт синку) — перевір його пробним запуском: інструмент lebase_module_sync_run з id «\(m.id)» і
        worktree — шляхом цієї копії бази (той, що перед «/.lebase/modules/»). Скрипт візьметься з копії, з ключами людини й
        мережею, але нічого не запише — побачиш підсумок, журнал і що він записав би. Без worktree інструмент запускає стару
        версію з основної бази — для перевірки зміни це не годиться.
        """
    }
}

extension ModuleChat.Plan {
    /// id модуля з плану, якщо він придатний як назва папки.
    public var moduleId: String? {
        guard let i = id?.trimmingCharacters(in: .whitespaces).lowercased(), i.range(of: #"^[a-z0-9][a-z0-9-]{0,39}$"#, options: .regularExpression) != nil else { return nil }
        return i
    }

    /// Дані забиратиме скрипт: зразка в розмові може не бути (агент там без мережі й ключа) — їх перевірить запуск під час створення.
    public var byScript: Bool { (sync ?? "").lowercased().contains("script") }

    /// Ключі плану з правильними id, без повторів; без id модуля їх нема куди покласти — порожньо.
    public var neededSecrets: [ModuleManifest.Secret] {
        guard moduleId != nil else { return [] }
        var seen = Set<String>()
        return (secrets ?? []).filter { ModuleScriptPolicy.validSecretId($0.id) && seen.insert($0.id).inserted }
    }
}

extension ModuleProposal {
    /// Відповідь на уточнення агента — нове прохання одним рядком, щоб новий хід мав увесь контекст:
    /// «додай колонку — уточнення: Де показати? → у таблиці; Сортувати? → так».
    public static func clarified(request: String, answers: [(question: String, answer: String)]) -> String {
        let base = request.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        let tail = answers.map { "\($0.question) → \($0.answer.replacingOccurrences(of: "\n", with: " "))" }.joined(separator: "; ")
        return tail.isEmpty ? base : "\(base) — уточнення: \(tail)"
    }

    /// Питання агента в ході зміни, який нічого не змінив: відповідь іде наступним проханням (`clarified`).
    public static func questions(in resultText: String?) -> [ModuleChat.Question] {
        ModuleChat.parse(resultText ?? "").questions
    }
}
