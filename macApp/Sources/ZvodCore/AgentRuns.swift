import Foundation

/// Що саме запускаємо. Промпт збирається тут, щоб UI і launchd давали однаковий текст.
public enum AgentJobKind: Codable, Equatable, Sendable {
    case zvodka
    case inbox
    /// «Попросити агента» у «Хвостах»: переписати `.lebase/priority.json`.
    case priority
    case task(text: String, project: String?)
    case custom(prompt: String)
    case reply(sessionId: String, text: String)
    /// Повідомлення в тред задачі: `prompt` — що піде в claude (перше — з контекстом задачі), `text` — що написав я.
    case thread(threadId: String, title: String, text: String, prompt: String, sessionId: String?)
    /// Зміна модуля в окремому git worktree (поза базою): агент пише туди, людина дивиться «було → стане».
    case moduleChange(moduleId: String, worktree: String, prompt: String)
    /// Розмова «Новий модуль»: `text` — що написав я, `build` — після «Створити модуль» (до того — лише читати).
    case moduleCreate(text: String, prompt: String, sessionId: String?, build: Bool)

    public var label: String {
        switch self {
        case .zvodka: return "Збір"
        case .inbox: return "розібрати inbox"
        case .priority: return "порядок хвостів"
        case .task(let t, _): return t.count > 60 ? String(t.prefix(60)) + "…" : t
        case .custom(let p): return AgentConversations.customTitle(p) ?? (p.count > 60 ? String(p.prefix(60)) + "…" : p)
        case .reply(_, let t): return "відповідь: " + (t.count > 50 ? String(t.prefix(50)) + "…" : t)
        case .thread(_, let title, _, _, _): return "тред: " + (title.count > 54 ? String(title.prefix(54)) + "…" : title)
        case .moduleChange(let id, _, _): return "зміна модуля \(id)"
        case .moduleCreate(let t, _, _, let build): return build ? "створення модуля" : "новий модуль: " + String(t.prefix(50))
        }
    }

    public var threadId: String? { if case .thread(let id, _, _, _, _) = self { return id } else { return nil } }

    public var fileTag: String {
        switch self {
        case .zvodka: return "zvodka"
        case .inbox: return "inbox"
        case .priority: return "priority"
        case .task: return "task"
        case .custom: return "custom"
        case .reply: return "reply"
        case .thread: return "thread"
        case .moduleChange: return "module"
        case .moduleCreate: return "module-new"
        }
    }

    /// Сфера задачі, якщо вона в самому завданні (`task(project:)`); для стану агента в модулях.
    public var projectHint: String? { if case .task(_, let p) = self { return p } else { return nil } }
    public var isZvodka: Bool { if case .zvodka = self { return true } else { return false } }

    /// Треди можуть іти паралельно між собою; /zvodka, inbox, завдання — лише самі (синк модуля — див. `AgentConcurrency`).
    public var canRunInParallel: Bool { threadId != nil }

    /// Синк модуля (`ModuleSync.prompt`): пише лише в writes свого модуля.
    /// Модуль, над яким працює запуск: зміна, синк, скидання прогресу (створення — ще без модуля). За ним запуск бере
    /// профіль Claude сфери модуля (`manifest.sphere`, `agent-profiles.md`, 19.11).
    public var workModuleId: String? {
        switch self {
        case .moduleChange(let id, _, _): return id
        case .custom(let p): return ModuleSync.moduleId(inPrompt: p) ?? AppPrompts.moduleResetId(inPrompt: p)
        default: return nil
        }
    }

    public var syncModuleId: String? { if case .custom(let p) = self { return ModuleSync.moduleId(inPrompt: p) } else { return nil } }

    public var prompt: String {
        switch self {
        case .zvodka:
            return "/zvodka"
        case .inbox:
            return """
            Розбери файли в inbox/: задачі — у tasks.md у секцію проєкту з джерелом (дд.мм, inbox), \
            нотатки по проєкту — у projects/<code>/README.md, решта — куди кладе CLAUDE.md бази. Розібраний файл видали. \
            У кінці: що куди пішло.
            """
        case .priority:
            return Self.priorityPrompt
        case .task(let text, let project):
            let p = project.map { "Проєкт: \($0). " } ?? ""
            return """
            \(p)Задача від мене: \(text)

            Зроби її в базі. Якщо задача вже є в tasks.md — допиши до її рядка \
            « — AI дд.мм: <що зроблено, що блокує>», інакше додай рядок у секцію проєкту з джерелом (дд.мм, аппка) \
            і такою ж позначкою AI.
            """
        case .custom(let prompt):
            return prompt
        case .reply(_, let text):
            return text
        case .thread(_, _, _, let prompt, _):
            return prompt
        case .moduleChange(_, _, let prompt):
            return prompt
        case .moduleCreate(_, let prompt, _, _):
            return prompt
        }
    }

    public var resumeSessionId: String? {
        switch self {
        case .reply(let sid, _): return sid
        case .thread(_, _, _, _, let sid): return sid
        case .moduleCreate(_, _, let sid, _): return sid
        default: return nil
        }
    }

    /// Що і в якому форматі писати в `.lebase/priority.json` — спільне для `priorityPrompt` і вбудованого скіла Збору
    /// (`ZvodkaSkill.text`), тож текст один.
    public static let priorityCore = """
    Склади пораду, в якому порядку мені робити відкриті хвости з tasks.md, і запиши її в .lebase/priority.json \
    (папку створити, якщо немає). Врахуй: дедлайни в тексті задач (і де ще база тримає дати — за CLAUDE.md), хто чекає на мене і як давно, \
    «Зараз у фокусі» в index.md, мітинги сьогодні й завтра (.lebase/calendar.json), стан у projects/<code>/README.md \
    і дампах Jira, треди .lebase/threads/ (що вже зроблено). Секції «AI агенту» і «… — в циклі, не моє» не ранжуй.

    Формат (UTF-8, без коментарів):
    {"generated_at": "<ISO з поясом>", "items": [{"task": "<текст задачі як у tasks.md, до дужки з джерелом>", \
    "project": "<код проєкту>", "why": "<до 8 слів: чому саме тут>", "can": ["draft"]}]}

    items — 8–15 задач у порядку, в якому робити: перші 3–5 — «зараз» (людина бачить їх згори), дедлайни й прострочене — \
    причина в why, а не окремий список. Текст задачі копіюй дослівно, без «- [ ]» і без « (дд.мм, …)». \
    can — 0–3 дії, які ти справді можеш зробити для цієї задачі всередині бази, з набору: \
    \(TailsAssist.all.map { "\"\($0.id)\" — \($0.title)" }.joined(separator: ", ")); нічого корисного — порожній масив.
    """

    /// Окремий запуск «Перерахувати» в «Хвостах»: ядро + «більше нічого не змінюй» і відповідь.
    public static let priorityPrompt = priorityCore + " Більше нічого в базі не змінюй. У відповіді — топ-3 одним рядком кожна."

    /// Перше повідомлення треда про файл бази («Запитати агента про цей файл» у вкладці «База»).
    public static func fileThreadPrompt(file: String, project: String?, threadPath: String, message: String) -> String {
        let p = project.map { "Проєкт: \($0). " } ?? ""
        return """
        \(p)Питання про файл бази lebase: \(file) — прочитай його спершу; згадки про нього шукай у meetings/, tasks.md, people/.

        Історія розмови — у \(threadPath) (її веде аппка, цей файл не редагуй). Файл правиш, лише якщо я прошу щось оновити.

        Моє повідомлення: \(message)
        """
    }

    /// Перше повідомлення треда: контекст задачі + правила відповіді. Далі в ту ж сесію йде лише текст.
    public static func threadPrompt(task: String, project: String?, threadPath: String, message: String) -> String {
        let p = project.map { "Проєкт: \($0). " } ?? ""
        return """
        \(p)Ми розмовляємо про хвіст із tasks.md:
        «\(task)»

        Історія розмови — у \(threadPath) (її веде аппка, цей файл не редагуй). \
        Рядок задачі в tasks.md не чіпай, поки я не попрошу «підсумуй у рядок задачі».

        Моє повідомлення: \(message)
        """
    }
}

public enum AgentRunStatus: String, Codable, Sendable {
    case running, success, question, error, stopped
    public var title: String {
        switch self {
        case .running: return "працює"
        case .success: return "готово"
        case .question: return "питання"
        case .error: return "впало"
        case .stopped: return "зупинено"
        }
    }
}

/// Один запуск. Файл `.lebase/runs/<yyyy-MM-dd-HHmm>-<tag>.jsonl`: перший рядок — заголовок `{"type":"zvod_run",…}`,
/// далі сирі рядки stream-json, останній — `{"type":"zvod_end",…}`.
public struct AgentRunRecord: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var kind: AgentJobKind
    public var startedAt: Date
    public var endedAt: Date?
    public var status: AgentRunStatus
    public var sessionId: String?
    public var resultText: String?
    public var costUSD: Double?
    /// `total_cost_usd` як його віддав CLI: з `--resume` це сума за всю сесію, а не за хід. `costUSD` — уже вартість
    /// самого ходу (`RunCost.turn`). Старі записи без поля: їхній `costUSD` і є тим накопиченим числом.
    public var sessionCostUSD: Double?
    public var turns: Int?
    public var changedFiles: [String]
    public var committed: String?   // sha, якщо аппка закомітила
    /// Хід ішов через API-ключ Anthropic (оплата за використання) — рахується в денний ліміт у доларах (`AgentBudget`).
    /// Старі записи без поля — підписка.
    public var apiKey: Bool?
    /// `CLAUDE_CONFIG_DIR`, з яким пішов хід (nil — типовий профіль). Відповідь у цю сесію — тим самим профілем,
    /// навіть якщо хід перемкнули на «Інший акаунт» лише для цієї задачі (ST-04).
    public var configDir: String?
    /// Збір: хто запустив — «вручну» / «розклад» (MAIN-10 «за розкладом», SET-04a).
    public var trigger: ZvodkaTrigger?
    /// Збір без агента: перевірка «чи є нове» сказала, що нового немає (`ZvodkaPrecheck`), — $0, процес не запускали.
    public var skipped: Bool?

    public init(id: String, kind: AgentJobKind, startedAt: Date, endedAt: Date? = nil, status: AgentRunStatus = .running,
                sessionId: String? = nil, resultText: String? = nil, costUSD: Double? = nil, turns: Int? = nil,
                changedFiles: [String] = [], committed: String? = nil, apiKey: Bool? = nil, configDir: String? = nil) {
        self.id = id; self.kind = kind; self.startedAt = startedAt; self.endedAt = endedAt; self.status = status
        self.sessionId = sessionId; self.resultText = resultText; self.costUSD = costUSD; self.turns = turns
        self.changedFiles = changedFiles; self.committed = committed; self.apiKey = apiKey; self.configDir = configDir
    }

    public var label: String { kind.label }
    public var duration: TimeInterval? { endedAt.map { $0.timeIntervalSince(startedAt) } }
    public var durationLabel: String? {
        guard let d = duration else { return nil }
        let s = Int(d)
        return s < 60 ? "\(s) с" : "\(s / 60) хв \(s % 60) с"
    }
    /// `--resume` у сесію, якої CLI не знайшов («No conversation found with session ID»): сесія лежить в іншому профілі
    /// Claude (старі записи без `configDir`, змінений профіль сфери) або її стерто. Агент не зробив жодного ходу, тож
    /// те саме повідомлення можна без втрат повторити новою сесією з історії треда.
    public var lostSession: Bool {
        status == .error && (turns ?? 0) == 0 && kind.resumeSessionId != nil
            && resultText?.contains("No conversation found") == true
    }
    public var isOpen: Bool { status == .running }
    public var canReply: Bool { sessionId != nil && status != .running && status != .stopped }
}

public enum AgentRuns {
    public static func dir(lebase: URL) -> URL { Lebase(root: lebase).dotDir.appendingPathComponent("runs") }

    public static func fileURL(for record: AgentRunRecord, lebase: URL) -> URL {
        dir(lebase: lebase).appendingPathComponent("\(record.id).jsonl")
    }

    public static func makeId(kind: AgentJobKind, now: Date = Date()) -> String {
        "\(DateFormats.fileStamp.string(from: now))-\(kind.fileTag)"
    }

    private static func encoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        e.outputFormatting = [.withoutEscapingSlashes]
        return e
    }
    private static func decoder() -> JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }

    /// Створює файл із заголовком. Далі `append`.
    public static func begin(_ record: AgentRunRecord, lebase: URL) throws -> URL {
        let url = fileURL(for: record, lebase: lebase)
        try FileManager.default.createDirectory(at: dir(lebase: lebase), withIntermediateDirectories: true)
        let header = try encoder().encode(Envelope(type: "zvod_run", run: record))
        try (String(decoding: header, as: UTF8.self) + "\n").write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    public static func append(line: String, to url: URL) {
        guard let h = try? FileHandle(forWritingTo: url) else { return }
        defer { try? h.close() }
        h.seekToEndOfFile()
        h.write((line.hasSuffix("\n") ? line : line + "\n").data(using: .utf8)!)
    }

    public static func end(_ record: AgentRunRecord, lebase: URL) throws {
        let url = fileURL(for: record, lebase: lebase)
        let footer = try encoder().encode(Envelope(type: "zvod_end", run: record))
        append(line: String(decoding: footer, as: UTF8.self), to: url)
    }

    /// Історія: останні записи за іменем файлу (у назві є час). Стан — з останнього рядка, якщо він `zvod_end`,
    /// інакше з заголовка (запуск обірвався разом з аппкою → `stopped`).
    public static func list(lebase: URL, limit: Int = 50) -> [AgentRunRecord] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: dir(lebase: lebase).path) else { return [] }
        return names.filter { $0.hasSuffix(".jsonl") }.sorted(by: >).prefix(limit).compactMap { name in
            load(url: dir(lebase: lebase).appendingPathComponent(name))
        }
    }

    /// Лише перший і останній рядки файлу — без читання всього стріму (логи модулів і збору — мегабайти;
    /// історія з 120 записів читалась секундами на головному потоці).
    public static func load(url: URL) -> AgentRunRecord? {
        guard let ends = edgeLines(url: url), let header = decode(ends.first), header.type == "zvod_run" else { return nil }
        if let last = ends.last, let footer = decode(last), footer.type == "zvod_end" {
            return footer.run
        }
        var r = header.run
        if r.status == .running { r.status = .stopped }
        return r
    }

    /// Перший і останній непорожні рядки файлу (`last` — nil, якщо рядок один). Читає з початку до першого `\n`
    /// і з кінця до попереднього `\n`, шматками; файл не мусить бути валідним UTF-8 посередині.
    static func edgeLines(url: URL, chunk: Int = 64 * 1024) -> (first: String, last: String?)? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let size = try? h.seekToEnd(), size > 0 else { return nil }
        let nl = UInt8(ascii: "\n")

        // Перший непорожній рядок.
        var head = Data()
        var headEnd: UInt64?   // зміщення `\n` після першого непорожнього рядка (або кінець файлу)
        var headStart: Int = 0
        try? h.seek(toOffset: 0)
        while headEnd == nil {
            guard let d = try? h.read(upToCount: chunk), !d.isEmpty else { break }
            head.append(d)
            while headStart < head.count, head[head.startIndex + headStart] == nl { headStart += 1 }
            if let i = head[(head.startIndex + headStart)...].firstIndex(of: nl) { headEnd = UInt64(i - head.startIndex) }
        }
        let firstEnd = headEnd ?? UInt64(head.count)
        guard firstEnd > UInt64(headStart) else { return nil }
        let first = String(decoding: head[(head.startIndex + headStart)..<(head.startIndex + Int(firstEnd))], as: UTF8.self)
        if firstEnd >= size { return (first, nil) }

        // Останній непорожній рядок — з кінця, не заходячи в перший.
        var tail = Data()
        var pos = size
        var lastText: String?
        while pos > firstEnd {
            let n = min(UInt64(chunk), pos - firstEnd)
            pos -= n
            try? h.seek(toOffset: pos)
            guard let d = try? h.read(upToCount: Int(n)) else { break }
            tail = d + tail
            var end = tail.endIndex
            while end > tail.startIndex, tail[end - 1] == nl { end -= 1 }
            guard end > tail.startIndex else { continue }   // лише переноси — читаємо далі назад
            if let i = tail[..<end].lastIndex(of: nl) {
                lastText = String(decoding: tail[(i + 1)..<end], as: UTF8.self)
                break
            }
            if pos == firstEnd { lastText = String(decoding: tail[..<end], as: UTF8.self) }   // до першого рядка — рядок цілий
        }
        guard let lastText, !lastText.isEmpty else { return (first, nil) }
        return (first, lastText)
    }

    /// Події запуску для перегляду стенограми.
    public static func events(url: URL) -> [AgentEvent] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { line in
            guard let e = AgentEvent.parse(line: String(line)) else { return nil }
            if case .other(let t) = e, t.hasPrefix("zvod_") { return nil }   // власні заголовок і футер
            return e
        }
    }

    private static func decode(_ line: String) -> Envelope? {
        guard let data = line.data(using: .utf8) else { return nil }
        return try? decoder().decode(Envelope.self, from: data)
    }

    private struct Envelope: Codable {
        var type: String
        var run: AgentRunRecord
    }
}

/// Хто може стартувати поруч з тими, що вже працюють (межа — «N треди» в Налаштування → Агент).
/// Треди — між собою; синк модуля пише лише у свої writes, тож іде поруч з будь-чим, навіть зі Збором
/// (крім синку того самого модуля); решта (Збір, inbox, задачі) — лише без інших, синки їм не заважають.
public enum AgentConcurrency {
    public static func canStart(_ job: AgentJobKind, running: [AgentJobKind], limit: Int) -> Bool {
        if running.isEmpty { return true }
        guard running.count < max(1, limit) else { return false }
        if let id = job.syncModuleId { return !running.contains { $0.syncModuleId == id } }
        let others = running.filter { $0.syncModuleId == nil }
        if job.canRunInParallel {
            return others.allSatisfy(\.canRunInParallel) && !others.contains { $0.threadId == job.threadId }
        }
        return others.isEmpty
    }

    /// Чи може задача з черги стати поперед того, хто стоїть на голові і чекає: лише синк модуля.
    /// Треди не обганяють виключний запуск (FIFO), синки — так: вони не заважають йому стартувати.
    public static func mayPass(_ job: AgentJobKind) -> Bool { job.syncModuleId != nil }
}
