import Foundation

/// Блок «Агент» і календар на «Сьогодні» (MAIN-01b, `today.md`): тексти рядків і обмеження, без UI.
public enum TodayAgent {
    /// Рядків до «ще N» (без рядка «Збір», він завжди внизу).
    public static let maxRows = 4

    /// Перші `max` рядків і скільки лишилось на «ще N».
    public static func cap<T>(_ rows: [T], max: Int = maxRows) -> (shown: [T], more: Int) {
        rows.count <= max ? (rows, 0) : (Array(rows.prefix(max)), rows.count - max)
    }

    /// «сьогодні 13:00», «вчора 18:00», далі «06.11 18:00».
    public static func dayTime(_ d: Date, now: Date = Date(), calendar: Calendar = .local) -> String {
        let t = DateFormats.HHmm.string(from: d)
        if calendar.isDate(d, inSameDayAs: now) { return "сьогодні \(t)" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(d, inSameDayAs: y) { return "вчора \(t)" }
        return "\(DateFormats.ddMM.string(from: d)) \(t)"
    }

    /// «Зміни чекають коміту»: «тред «сайт Acme» · 3 файли».
    public static func pendingSubtitle(threadTitle: String?, label: String, files: Int) -> String {
        let what = threadTitle.map { "тред «\(short($0, 40))»" } ?? short(label, 40)
        guard files > 0 else { return what }
        return "\(what) · \(files) \(Plural.uk(files, "файл", "файли", "файлів"))"
    }

    /// «У черзі: 2» / «ревʼю PR · Збір 18:00»: назви ходів у черзі, далі — наступний Збір за розкладом.
    /// Один хід — ще й звідки прийшов (MAIN-04c): «ревʼю PR · з Хвостів · Збір 18:00». `origins` — паралельно `labels`.
    public static func queue(labels: [String], origins: [String?] = [], zvodkaSlot: String?) -> (title: String, subtitle: String) {
        let origin = labels.count == 1 ? origins.first.flatMap { $0 } : nil
        let parts = labels.map { short($0, 28) } + [origin].compactMap { $0 } + (zvodkaSlot.map { ["Збір \($0)"] } ?? [])
        return ("У черзі: \(labels.count + (zvodkaSlot == nil ? 0 : 1))", parts.joined(separator: " · "))
    }

    /// Збір у черзі: «у черзі · за розкладом 18:00» / «у черзі · вручну»; джерела немає — наступний слот розкладу.
    public static func zvodkaQueued(origin: String?, nextSlot: String?) -> String {
        (["у черзі"] + [origin ?? nextSlot.map { "за розкладом " + $0 }].compactMap { $0 }).joined(separator: " · ")
    }

    /// «Збір не запущено» · «останній: сьогодні 13:00 · нічого нового»; без жодного — «ще не запускався».
    public static func zvodkaIdleSubtitle(lastRun: Date?, summary: String?, now: Date = Date(), calendar: Calendar = .local) -> String {
        guard let lastRun else { return "ще не запускався" }
        return (["останній: " + dayTime(lastRun, now: now, calendar: calendar)] + [summary].compactMap { $0 }).joined(separator: " · ")
    }

    /// «зі збору HH:MM» жовтим, коли calendar.json оновлено понад добу тому.
    public static func calendarStale(_ generatedAt: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(generatedAt) > 24 * 3600
    }

    /// «Готово»: що людина сама дала агенту (задача з поля, відповідь у тій самій сесії) і що вже закінчилось — сьогодні,
    /// не давніше за `window`, новіші першими, не більше `max`. Без Збору (свій рядок), тредів (видно в «Зараз» і в треді),
    /// модулів і службових ходів з маркером (синк модуля, пропозиції Inbox, проба джерела). Раніше задача з «Сьогодні»
    /// закінчувалась і зникала з блоку — результату не було видно.
    /// MAIN-01c: `seen` — переглянуті (клік) і прибрані «×» ходи — не показуються.
    public static func recentDone(_ records: [AgentRunRecord], seen: Set<String> = [], now: Date = Date(), window: TimeInterval = 3 * 3600,
                                  max: Int = 2, calendar: Calendar = .local) -> [AgentRunRecord] {
        finished(records, now: now, window: window, calendar: calendar).filter { !seen.contains($0.id) }.prefix(max).map { $0 }
    }

    /// «✓ Усе зроблене переглянуто» (MAIN-01c): за ті самі години щось закінчилось, і все це вже переглянуто.
    public static func allDoneSeen(_ records: [AgentRunRecord], seen: Set<String>, now: Date = Date(),
                                   window: TimeInterval = 3 * 3600, calendar: Calendar = .local) -> Bool {
        let f = finished(records, now: now, window: window, calendar: calendar)
        return !f.isEmpty && f.allSatisfy { seen.contains($0.id) }
    }

    /// Переглянуті id, які ще можуть показатись (решту з UserDefaults можна викинути).
    public static func pruneSeen(_ seen: Set<String>, records: [AgentRunRecord], now: Date = Date(),
                                 window: TimeInterval = 3 * 3600, calendar: Calendar = .local) -> Set<String> {
        seen.intersection(finished(records, now: now, window: window, calendar: calendar).map(\.id))
    }

    static func finished(_ records: [AgentRunRecord], now: Date, window: TimeInterval, calendar: Calendar) -> [AgentRunRecord] {
        records.filter { r in
            guard r.status != .running, let end = r.endedAt, calendar.isDate(end, inSameDayAs: now),
                  now.timeIntervalSince(end) <= window, now >= end else { return false }
            switch r.kind {
            case .task, .reply: return true
            case .custom(let p): return AgentConversations.customTitle(p) == nil
            default: return false
            }
        }
        .sorted { ($0.endedAt ?? .distantPast) > ($1.endedAt ?? .distantPast) }
    }

    /// Підпис рядка «готово»: «готово · 12:53 · <перший рядок відповіді>»; помилка — «не вдалося · 12:53 · …».
    public static func doneSubtitle(_ r: AgentRunRecord) -> String {
        let head: String
        switch r.status {
        case .success: head = "готово"
        case .question: head = "питає"
        case .stopped: head = "зупинено"
        case .error, .running: head = "не вдалося"
        }
        // «не вдалося» — причина людською мовою (`AgentFailure`), не перший рядок stderr.
        let first = r.status == .error
            ? Optional(short(AgentFailure.classify(r.resultText ?? "").reason, 120)).flatMap { $0.isEmpty ? nil : $0 }
            : (r.resultText ?? "").split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }.map { short($0.replacingOccurrences(of: "**", with: ""), 120) }
        return ([head] + [r.endedAt.map { DateFormats.HHmm.string(from: $0) }, first].compactMap { $0 }).joined(separator: " · ")
    }

    static func short(_ s: String, _ n: Int) -> String { s.count > n ? String(s.prefix(n)) + "…" : s }
}
