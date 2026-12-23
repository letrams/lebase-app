import Foundation

/// Запуск Збору з логу `.lebase/runs/*-zvodka.jsonl`: запис (`zvod_end` — час, вартість, кроки, статус, текст помилки) і модель
/// (з `system/init` стріму).
public struct ZvodkaRunLog: Equatable, Sendable {
    public var record: AgentRunRecord
    public var model: String?
    public var url: URL?
    public init(record: AgentRunRecord, model: String? = nil, url: URL? = nil) { self.record = record; self.model = model; self.url = url }
}

public enum ZvodkaRunLogs {
    /// Логи Збору, що почались не раніше `since` (за стампом у назві файлу, потім — за записом). Новіші першими.
    public static func load(lebase: URL, since: Date) -> [ZvodkaRunLog] {
        let dir = AgentRuns.dir(lebase: lebase)
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return [] }
        let floor = since.addingTimeInterval(-86_400)   // стамп — місцевий час Mac, запас на пояс
        return names.filter { $0.hasSuffix("-zvodka.jsonl") }.sorted(by: >).compactMap { name -> ZvodkaRunLog? in
            if let d = DateFormats.fileStamp.date(from: String(name.prefix(15))), d < floor { return nil }
            let url = dir.appendingPathComponent(name)
            guard let rec = AgentRuns.load(url: url), rec.startedAt >= since else { return nil }
            return ZvodkaRunLog(record: rec, model: model(inLogAt: url), url: url)
        }
    }

    /// Те саме, що `model(inLog:)`, але з файлу шматками до першого збігу: `system/init` — на початку стріму
    /// (після хуків, ~16 КБ), а лог збору — мегабайти.
    static func model(inLogAt url: URL, chunk: Int = 64 * 1024) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let nl = UInt8(ascii: "\n")
        var buf = Data()
        var eof = false
        while !eof {
            let d = (try? h.read(upToCount: chunk)) ?? Data()
            if d.isEmpty { eof = true } else { buf.append(d) }
            var start = buf.startIndex
            while let i = buf[start...].firstIndex(of: nl) ?? (eof && start < buf.endIndex ? buf.endIndex : nil) {
                if let m = modelIn(line: buf[start..<i]) { return m }
                start = i < buf.endIndex ? i + 1 : i
            }
            buf = Data(buf[start...])
        }
        return nil
    }

    private static let initMarker = Data("\"init\"".utf8)

    private static func modelIn(line: Data) -> String? {
        guard line.range(of: initMarker) != nil,
              let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              obj["type"] as? String == "system", obj["subtype"] as? String == "init",
              let m = obj["model"] as? String, !m.isEmpty else { return nil }
        return m
    }

    /// Модель з першого `{"type":"system","subtype":"init",…,"model":"…"}`.
    public static func model(inLog text: String) -> String? {
        for line in text.split(separator: "\n") where line.contains("\"init\"") {
            if let m = modelIn(line: Data(line.utf8)) { return m }
        }
        return nil
    }
}

/// SET-04a «Збір · статистика»: скільки коштує і наскільки корисний. Рахується лише з локальних файлів —
/// логів запусків (`.lebase/runs/`), файлів збору (`.lebase/zvodka/`) і tasks.md; нікуди не надсилається.
public struct ZvodkaStats: Equatable, Sendable {
    public enum Period: String, CaseIterable, Sendable {
        case week, month
        public var days: Int { self == .week ? 7 : 30 }
        public var title: String { self == .week ? "тиждень" : "місяць" }
        public var heading: String { self == .week ? "За тиждень" : "За місяць" }

        /// Від початку дня (`days` − 1) днів тому до `now`.
        public func interval(now: Date, calendar: Calendar = .local) -> DateInterval {
            let today = calendar.startOfDay(for: now)
            let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today
            return DateInterval(start: start, end: max(start, now))
        }
    }

    /// «2–8 лист.», «9 жовт. – 7 лист.».
    public static func label(_ i: DateInterval, calendar: Calendar = .local) -> String {
        let end = i.end
        let sameMonth = calendar.component(.month, from: i.start) == calendar.component(.month, from: end)
        if sameMonth { return "\(calendar.component(.day, from: i.start))–\(dayMonth.string(from: end))" }
        return "\(dayMonth.string(from: i.start)) – \(dayMonth.string(from: end))"
    }
    static let dayMonth: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA"); f.timeZone = Calendar.local.timeZone; f.dateFormat = "d MMM"
        return f
    }()

    public enum Outcome: String, Sendable { case ok, skipped, error, stopped, running }

    /// Рядок «Останні прогони».
    public struct RunRow: Equatable, Sendable, Identifiable {
        public var id: String
        public var startedAt: Date
        public var outcome: Outcome
        /// «знайшла 3: 2 хвости · 1 питання», «нового немає — агента не запускали», «Вхід протерміновано».
        public var text: String
        public var duration: TimeInterval?
        public var cost: Double?
        public var turns: Int?
        public var model: String?
        public var trigger: ZvodkaTrigger?
        public var failure: AgentFailure?
        /// Агент закінчив, а файлу збору немає — «обірвався без результату».
        public var noResult: Bool
        public var logURL: URL?

        /// Дія з макета: «Увійти знову», «Вказати шлях…», інакше для помилок — «Відкрити лог».
        public var action: String? {
            guard outcome == .error else { return nil }
            if noResult { return "Відкрити лог" }
            return failure?.action ?? "Відкрити лог"
        }
    }

    /// «найшумніше: 18 відхилено з #releases».
    public struct Noise: Equatable, Sendable {
        public var channel: String
        public var rejected: Int
    }

    public struct Quality: Equatable, Sendable, Identifiable {
        public var id: String
        public var total = 0
        public var accepted = 0
        public var rejected = 0
        public var edited = 0
        public var noise: Noise?
        public init(id: String) { self.id = id }
        public var decided: Int { accepted + rejected }
        /// Частка прийнятих серед розібраних; nil — ще нічого не розібрано.
        public var share: Double? { decided > 0 ? Double(accepted) / Double(decided) : nil }
        /// Жовтим: прийнято менше за `lowShare`.
        public var isLow: Bool { (share ?? 1) < ZvodkaStats.lowShare }
    }

    public static let lowShare = 0.6
    /// Канал показуємо «найшумнішим», коли з нього відхилено стільки або більше.
    public static let noiseMin = 3
    public static let recentLimit = 8

    public var interval: DateInterval
    public var runs = 0, ok = 0, skipped = 0, errors = 0
    public var cost = 0.0
    /// Середнє на запуск з агентом (без пропущених): $ і хвилини.
    public var avgCost: Double?
    public var avgMinutes: Double?
    /// Знахідки за період (усі статуси) і розібрані з них.
    public var findings = 0
    public var accepted = 0, rejected = 0, edited = 0
    public var missed = 0
    public var sources: [Quality] = []
    public var kinds: [Quality] = []
    public var recent: [RunRow] = []

    public var decided: Int { accepted + rejected }
    public var acceptedShare: Double? { decided > 0 ? Double(accepted) / Double(decided) : nil }

    /// `zvodka` — файли збору (`id` — ім'я файлу: з нього дата, якщо в JSON немає `started_at`).
    public static func compute(logs: [ZvodkaRunLog], zvodka: [(id: String, run: ZvodkaRun)], tasks: TasksDocument?,
                               period: Period, now: Date = Date()) -> ZvodkaStats {
        let i = period.interval(now: now)
        var s = ZvodkaStats(interval: i)
        let files: [(date: Date, run: ZvodkaRun)] = zvodka.compactMap { e in
            guard let d = e.run.startedAt ?? DateFormats.fileStamp.date(from: String(e.id.prefix(15))) else { return nil }
            return (d, e.run)
        }

        // Прогони
        var paidCost = 0.0, paidWithCost = 0, minutes = 0.0, timed = 0
        let rows: [RunRow] = logs.filter { i.contains($0.record.startedAt) }.sorted { $0.record.startedAt > $1.record.startedAt }.map { log in
            let r = log.record
            var row = RunRow(id: r.id, startedAt: r.startedAt, outcome: .ok, text: "", duration: r.duration, cost: r.costUSD,
                             turns: r.turns, model: log.model, trigger: r.trigger, failure: nil, noResult: false, logURL: log.url)
            if r.skipped == true {
                row.outcome = .skipped
                row.text = r.resultText ?? skippedText
                row.cost = 0
                return row
            }
            switch r.status {
            case .running:
                row.outcome = .running; row.text = "працює…"
            case .stopped:
                row.outcome = .stopped; row.text = "зупинено"
            case .error:
                let f = AgentFailure.classify(r.resultText ?? "")
                row.outcome = .error; row.failure = f; row.text = f.reason.capitalizedFirstLetter
            case .success, .question:
                let end = (r.endedAt ?? r.startedAt).addingTimeInterval(120)
                if let file = files.first(where: { $0.date >= r.startedAt.addingTimeInterval(-180) && $0.date <= end }) {
                    row.text = file.run.findings.isEmpty ? "нічого нового" : "знайшов " + file.run.summary
                } else {
                    row.outcome = .error; row.noResult = true; row.text = "обірвався без результату"
                }
            }
            return row
        }
        for row in rows {
            switch row.outcome {
            case .ok: s.ok += 1
            case .skipped: s.skipped += 1
            case .error: s.errors += 1
            case .stopped, .running: break
            }
            if row.outcome != .running { s.runs += 1 }
            guard row.outcome != .skipped else { continue }
            if let c = row.cost { s.cost += c; paidCost += c; paidWithCost += 1 }
            if row.outcome == .ok, let d = row.duration { minutes += d / 60; timed += 1 }
        }
        s.avgCost = paidWithCost > 0 ? paidCost / Double(paidWithCost) : nil
        s.avgMinutes = timed > 0 ? minutes / Double(timed) : nil
        s.recent = Array(rows.prefix(recentLimit))

        // Якість знахідок
        let inPeriod = files.filter { i.contains($0.date) }
        var bySource: [String: Quality] = [:], sourceOrder: [String] = []
        var byKind: [String: Quality] = [:], kindOrder: [String] = []
        var rejectedByChannel: [String: [String: Int]] = [:]
        for (_, run) in inPeriod {
            for f in run.findings where f.merged_into == nil {   // закрита продовженням — рахується раз, продовженням
                let src = sourceId(finding: f)
                if bySource[src] == nil { sourceOrder.append(src); bySource[src] = Quality(id: src) }
                if byKind[f.kind.rawValue] == nil { kindOrder.append(f.kind.rawValue); byKind[f.kind.rawValue] = Quality(id: f.kind.rawValue) }
                s.findings += 1
                bySource[src]!.total += 1; byKind[f.kind.rawValue]!.total += 1
                switch f.status {
                case .accepted, .applied:
                    s.accepted += 1; bySource[src]!.accepted += 1; byKind[f.kind.rawValue]!.accepted += 1
                case .rejected:
                    s.rejected += 1; bySource[src]!.rejected += 1; byKind[f.kind.rawValue]!.rejected += 1
                    if let ch = channel(of: f) { rejectedByChannel[src, default: [:]][ch, default: 0] += 1 }
                case .proposed: break
                }
                if f.edited == true { s.edited += 1; bySource[src]!.edited += 1; byKind[f.kind.rawValue]!.edited += 1 }
            }
        }
        for (src, chans) in rejectedByChannel {
            guard let top = chans.max(by: { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }),
                  top.value >= noiseMin, bySource[src]?.isLow == true else { continue }
            bySource[src]!.noise = Noise(channel: top.key, rejected: top.value)
        }
        s.sources = sourceOrder.compactMap { bySource[$0] }.sorted { $0.total > $1.total }
        s.kinds = kindOrder.compactMap { byKind[$0] }

        // Пропущено: хвости за період з джерелом, яке Збір читав, додані не Збором і не схожі на жодну знахідку.
        if let doc = tasks {
            var read = Set(inPeriod.flatMap { $0.run.sources.map(\.id) })
            read.formUnion(sourceOrder)
            let seen = Set(files.flatMap { $0.run.findings.map { PriorityFile.normalize($0.title) } })
            for it in doc.sections.flatMap(\.items) where it.kind != .note {
                guard let src = it.parts.source, let d = it.sourceDate(now: now), i.contains(d) || Calendar.local.isDate(d, inSameDayAs: i.start) else { continue }
                let origin = src.split(separator: ",", maxSplits: 1).dropFirst().first.map { String($0).trimmed } ?? ""
                let low = origin.lowercased()
                guard !origin.isEmpty, !["аппка", "збір", "inbox"].contains(where: low.contains),
                      let sid = ZvodkaRuns.sourceId(toolSummary: origin), read.contains(sid),
                      !seen.contains(PriorityFile.normalize(it.text)) else { continue }
                s.missed += 1
            }
        }
        return s
    }

    public static let skippedText = "нового немає — агента не запускали"

    /// Джерело знахідки: telegram / slack / mail / meetings / calendar / jira / … — з `id` («telegram:-100…:5678») і `source`.
    public static func sourceId(finding f: ZvodkaFinding) -> String {
        let prefix = f.id.split(separator: ":").first.map { String($0).lowercased() } ?? ""
        let src = f.source ?? ""
        if let s = ZvodkaRuns.sourceId(toolSummary: prefix + " " + src) { return s }
        let low = src.lowercased()
        if low.hasPrefix("міт") || prefix.hasPrefix("meeting") { return "meetings" }
        if low.hasPrefix("календар") { return "calendar" }
        if prefix.isEmpty || prefix == f.id.lowercased() {
            let first = low.components(separatedBy: " · ").first?.trimmed ?? ""
            return first.isEmpty ? "інше" : first
        }
        return prefix
    }

    /// Канал / чат зі `source`: «Slack · #releases · 16:42» → «#releases». Без каналу — nil.
    public static func channel(of f: ZvodkaFinding) -> String? {
        let parts = (f.source ?? "").components(separatedBy: " · ").map(\.trimmed)
        guard parts.count >= 2 else { return nil }
        let c = parts[1]
        if c.isEmpty || c.range(of: #"^\d{1,2}:\d{2}$"#, options: .regularExpression) != nil { return nil }
        return c
    }

    /// «Додати правило» з рядка найшумнішого джерела → рядок у rules.md.
    public static func noiseRule(channel: String, sourceTitle: String) -> String {
        "З «\(ZvodkaRuns.ruleFragment(channel))» (\(ZvodkaRuns.ruleFragment(sourceTitle))) пропонувати лише явні задачі й питання до мене — решту там часто відхиляю"
    }
}

/// «Чи є нове» перед Збором (zvodka.md, оптимізація, крок 1): не запускати агента впусту.
/// В аппці немає MCP-клієнта, тож нове в Telegram, Slack, пошті, Granola, календарі тощо без агента не перевірити —
/// будь-яке таке джерело означає «запускати». Без агента вирішуємо лише, коли всі джерела локальні (папки `folder:<шлях>`)
/// і ніде нічого не змінилось після `since` зі `state.json` скіла.
public enum ZvodkaPrecheck {
    public enum Verdict: Equatable, Sendable {
        /// Запускати агента; причина — для логу.
        case run(String)
        case nothingNew
    }

    /// - Parameters:
    ///   - mcp: MCP-сервери, які Збір прочитав би (увімкнені / типові ролі, підключені); nil — список невідомий.
    ///   - folders: увімкнені джерела «папка з файлами» (`folder:<шлях>` з config.sources).
    ///   - since: з якого моменту скіл читатиме нове (`state.json` → `since`, інакше `ran_at`).
    public static func verdict(lebase: URL, mcp: [String]?, folders: [String], since: Date?) -> Verdict {
        guard let since else { return .run("перший збір — немає state.json") }
        guard let mcp else { return .run("невідомо, які джерела підключені") }
        if let m = mcp.first { return .run("джерело «\(m)» без агента не перевірити") }
        if pendingMeetings(lebase: lebase) { return .run("є міти, що чекали транскрипту") }
        for f in folders {
            let raw = f.hasPrefix("folder:") ? String(f.dropFirst(7)) : f
            let path = (raw as NSString).expandingTildeInPath
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : lebase.appendingPathComponent(path)
            if changed(in: url, since: since) { return .run("нове в папці \(raw)") }
        }
        for d in ["inbox", "meetings"] where changed(in: lebase.appendingPathComponent(d), since: since) {
            return .run("нове в \(d)/")
        }
        let tasks = (try? String(contentsOf: Lebase(root: lebase).tasks, encoding: .utf8)).map { TasksDocument(text: $0) }
        if let doc = tasks, doc.sections.contains(where: { $0.kind == .ai && $0.items.contains(where: \.isOpen) }) {
            return .run("є задачі в «AI агенту»")
        }
        return .nothingNew
    }

    /// Файл (не прихований) у папці, змінений після `since`. Папки немає — нічого нового.
    static func changed(in dir: URL, since: Date) -> Bool {
        guard let e = FileManager.default.enumerator(at: dir, includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                                                     options: [.skipsHiddenFiles]) else { return false }
        for case let u as URL in e {
            guard let v = try? u.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]), v.isRegularFile == true else { continue }
            if (v.contentModificationDate ?? .distantPast) > since { return true }
        }
        return false
    }

    static func pendingMeetings(lebase: URL) -> Bool {
        guard let data = try? Data(contentsOf: Lebase(root: lebase).zvodkaState),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let p = obj["pending_meetings"] as? [Any] else { return false }
        return !p.isEmpty
    }

    /// `since` зі state.json скіла (з якого моменту читати наступного разу), інакше `ran_at`.
    public static func since(lebase: URL) -> Date? {
        guard let s = ZvodkaState.load(lebase: lebase) else { return nil }
        return s.since.flatMap { DateFormats.iso8601.date(from: $0) } ?? s.ranAt
    }
}
