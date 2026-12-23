import Foundation

/// Курсор клавіатури по рядках списку (`ST-21`: ↑↓ — рядки, Space — галочка, ↵ — тред). Ключ рядка — `rawLine`.
public enum RowCursor {
    /// Наступний рядок від `current` на `delta` (±1). Без курсора: ↓ — перший, ↑ — останній; краї не прокручуються по колу.
    /// Курсор на рядку, якого вже немає (закрили, відфільтрували), — починаємо як без курсора.
    public static func step(_ current: String?, in order: [String], by delta: Int) -> String? {
        guard !order.isEmpty else { return nil }
        guard let c = current, let i = order.firstIndex(of: c) else { return delta >= 0 ? order.first : order.last }
        return order[max(0, min(order.count - 1, i + delta))]
    }

    /// Після перечитування: курсор лишається, лише якщо рядок ще видно.
    public static func prune(_ current: String?, to order: [String]) -> String? {
        guard let c = current, order.contains(c) else { return nil }
        return c
    }
}

/// «хвилину тому», «5 хвилин тому», «годину тому», «о 09:10», «8.11 о 09:10» — для підписів VoiceOver (`ST-21`).
public enum SpokenAgo {
    public static func phrase(_ date: Date, now: Date = Date(), calendar: Calendar = .local) -> String {
        let s = max(0, now.timeIntervalSince(date))
        let m = Int(s / 60)
        switch m {
        case ..<1: return "щойно"
        case 1: return "хвилину тому"
        case ..<60: return "\(m) \(Plural.uk(m, "хвилину", "хвилини", "хвилин")) тому"
        case ..<120: return "годину тому"
        default: break
        }
        let f = DateFormatter()
        f.calendar = calendar; f.timeZone = calendar.timeZone; f.locale = Locale(identifier: "uk_UA")
        f.dateFormat = "HH:mm"
        if calendar.isDate(date, inSameDayAs: now) { return "о \(f.string(from: date))" }
        let d = calendar.dateComponents([.day, .month], from: date)
        return "\(d.day ?? 0).\(d.month ?? 0) о \(f.string(from: date))"
    }
}

extension MenuDot {
    /// Підпис іконки menu bar для VoiceOver: «Lebase. Агент працює, 2 задачі в черзі» (`ST-21`).
    public func spoken(queue: Int) -> String {
        let state: String?
        switch self {
        case .idle: state = nil
        case .running: state = "Агент працює"
        case .attention: state = "Агент чекає твоєї відповіді"
        case .error: state = "Помилка"
        case .focus: state = "Фокус"
        case .offline: state = "Немає мережі"
        case .noAgent: state = "Claude Code не знайдено"
        case .paused: state = "Агент на паузі"
        case .criticalUpdate: state = "Потрібне оновлення"
        }
        let q = queue > 0 ? "\(queue) \(Plural.uk(queue, "задача", "задачі", "задач")) в черзі" : nil
        let tail = [state, q].compactMap { $0 }
        return tail.isEmpty ? "Lebase" : "Lebase. " + tail.joined(separator: ", ")
    }
}

extension MenuBarItems {
    /// Рядок меню офлайн (`ST-10a`): «Офлайн з 10:42»; з учора — «Офлайн з 7.11 10:42».
    public static func offlineLine(since: Date?, now: Date = Date(), calendar: Calendar = .local) -> String {
        guard let since else { return "Офлайн" }
        let c = calendar.dateComponents([.day, .month, .hour, .minute], from: since)
        let hm = String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
        return calendar.isDate(since, inSameDayAs: now) ? "Офлайн з \(hm)" : "Офлайн з \(c.day ?? 0).\(c.month ?? 0) \(hm)"
    }
}

/// Дані модуля, які можна видалити разом з ним (`ST-22` «видалити і дані модуля»).
/// Лише файли за `writes` у власних папках модуля: шлях-шаблон має починатись з папки (`english/**`),
/// не службової (`.lebase`, `.git`…) і не спільної для бази (`projects`, `meetings`, `inbox`, `me`, `knowledge`).
/// Файли в корені бази (`tasks.md`, `index.md`) і приватне не видаляються ніколи.
extension ModuleData {
    public static let sharedFolders: Set<String> = ["projects", "meetings", "inbox", "me", "knowledge", "sources", "docs"]

    /// Папки даних модуля, з яких можна видаляти: перший сегмент кожного придатного шаблону `writes`.
    public static func removableFolders(_ m: ModuleManifest) -> [String] {
        var out: [String] = []
        for p in m.writes {
            let parts = p.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count >= 2, let first = parts.first.map(String.init), !first.isEmpty,
                  !first.hasPrefix("."), !first.contains("*"), !first.contains("?"),
                  !sharedFolders.contains(first.lowercased()) else { continue }
            if !out.contains(first) { out.append(first) }
        }
        return out
    }

    public struct Removal: Equatable, Sendable {
        public var folders: [String]
        public var files: [String]
        public var records: Int
        /// «english/, 184 записи».
        public var summary: String {
            let f = folders.map { "\($0)/" }.joined(separator: ", ")
            if records > 0 { return "\(f), \(records) \(Plural.uk(records, "запис", "записи", "записів"))" }
            return "\(f), \(files.count) \(Plural.uk(files.count, "файл", "файли", "файлів"))"
        }
    }

    /// Що видалить «і дані модуля»; nil — видаляти нічого (немає власних папок або файлів).
    public static func removal(_ m: ModuleManifest, lebase: URL) -> Removal? {
        let dirs = removableFolders(m)
        guard !dirs.isEmpty else { return nil }
        let found = files(m, lebase: lebase).filter { f in
            f.split(separator: "/").first.map(String.init).map(dirs.contains) == true
        }
        guard !found.isEmpty else { return nil }
        let records = found.reduce(0) { n, f in
            n + ModuleInstallCheck.records((try? String(contentsOf: lebase.appendingPathComponent(f), encoding: .utf8)) ?? "")
        }
        return Removal(folders: dirs, files: found, records: records)
    }
}

/// «Що нового» (`MAIN-11b`): рядки під пунктами.
public enum WhatsNewLines {
    /// «Виправлено: 6 помилок»; 0 — рядка немає.
    public static func fixed(_ n: Int) -> String? {
        n > 0 ? "Виправлено: \(n) \(Plural.uk(n, "помилку", "помилки", "помилок"))" : nil
    }

    /// «Модулі: усі 5 працюють» / «Модулі: 4 з 5 працюють»; модулів немає — рядка немає.
    public static func modules(total: Int, broken: Int) -> String? {
        guard total > 0 else { return nil }
        if broken == 0 { return total == 1 ? "Модулі: 1 працює" : "Модулі: усі \(total) працюють" }
        return "Модулі: \(total - broken) з \(total) працюють"
    }
}
