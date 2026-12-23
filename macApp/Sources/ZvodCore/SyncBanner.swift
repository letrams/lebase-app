import Foundation

/// Стан синку для банера «Історії змін» і чипа в шапці (ST-01a): один банер над списком комітів,
/// той самий стан коротко — чипом. «Коміт за хвилину» (ST-01b) — окремий рядок, сюди не входить.
public enum SyncBanner: Equatable, Sendable {
    case unknown
    /// Усе гаразд: «Усе синхронізовано · main = origin/main · push 10:45».
    case ok(branch: String, lastPush: Date?)
    /// Синхронізовано, але в робочій копії є чужі незакомічені файли (не з аппки).
    case dirty(Int)
    /// Remote новіший: «↓ На GitHub новіші зміни (3)…» → «Підтягнути».
    case behind(Int)
    /// «↑ Не запушено 2 коміти · автосинк спробує о 10:47» → «Push зараз».
    case ahead(Int, retryAt: Date?)
    /// «! Гілка без upstream — нікуди пушити» → «Налаштувати…».
    case noUpstream
    /// «● Push не пройшов — коміти лежать локально (2)» → «Pull і push», «лог».
    case pushFailed(Int)
    /// «● Офлайн — 4 коміти локально, підуть, коли буде мережа».
    case offline(Int)
    /// ST-01d: без GitHub — «● Усе збережено на цьому Mac · 14:02» / «● iCloud: усе оновлено · 14:02».
    case local(lastSave: Date?, iCloud: Bool)
    /// ST-01d iCloud: «↑ Вивантажую в iCloud 3 файли…».
    case iCloudUploading(Int)
    /// ST-01d iCloud: «⇄ iCloud створив копію «tasks 2.md»…» → «Об’єднати з агентом».
    case iCloudConflict(String)
    /// ST-01d iCloud: «! iCloud Drive вимкнено або немає місця — зберігаю лише на цьому Mac».
    case iCloudOff
    /// ST-01d iCloud: «○ Офлайн — iCloud довантажить, коли буде мережа».
    case iCloudOffline

    public enum Tone: Equatable, Sendable { case ok, accent, warning, error, neutral }

    /// `pushFailures` — невдалі спроби push поспіль, коли мережа є (скидаються першим вдалим).
    public static func resolve(_ s: GitSyncState?, branch: String, online: Bool, pushFailures: Int, retryAt: Date? = nil,
                               iCloud: Bool = false, cloud: ICloudSync? = nil) -> SyncBanner {
        guard let s else { return .unknown }
        if iCloud, let c = cloud {
            if c.off { return .iCloudOff }
            if let copy = c.conflictCopies.first { return .iCloudConflict(copy) }
            if !online { return .iCloudOffline }
            if c.uploading > 0 { return .iCloudUploading(c.uploading) }
        }
        if !s.hasRemote { return s.dirty > 0 ? .dirty(s.dirty) : .local(lastSave: s.lastCommit, iCloud: iCloud) }
        if !s.hasUpstream { return .noUpstream }
        if !online, s.ahead > 0 { return .offline(s.ahead) }
        if pushFailures > 0 { return .pushFailed(s.ahead) }
        if s.behind > 0 { return .behind(s.behind) }
        if s.ahead > 0 { return .ahead(s.ahead, retryAt: retryAt) }
        if s.dirty > 0 { return .dirty(s.dirty) }
        return .ok(branch: branch, lastPush: s.lastPush)
    }

    static func commits(_ n: Int) -> String { "\(n) \(Plural.uk(n, "збереження", "збереження", "збережень"))" }

    /// Значок перед текстом банера.
    public var mark: String {
        switch self {
        case .behind: return "↓"
        case .ahead, .iCloudUploading: return "↑"
        case .iCloudConflict: return "⇄"
        case .iCloudOffline: return "○"
        case .noUpstream, .dirty, .iCloudOff: return "!"
        default: return "●"
        }
    }

    public var tone: Tone {
        switch self {
        case .ok: return .ok
        case .behind: return .accent
        case .ahead, .noUpstream, .dirty: return .warning
        case .pushFailed: return .error
        case .local: return .ok
        case .iCloudUploading, .iCloudOffline: return .neutral
        case .iCloudConflict: return .accent
        case .iCloudOff: return .warning
        case .offline, .unknown: return .neutral
        }
    }

    public var text: String {
        switch self {
        case .unknown: return "Стан синхронізації невідомий"
        case .ok(_, let at):
            return "На GitHub · синхронізовано" + (at.map { " " + Self.when($0) } ?? "")
        case .local(let at, let iCloud):
            return (iCloud ? "iCloud: усе оновлено" : "Усе збережено на цьому Mac") + (at.map { " · " + Self.when($0) } ?? "")
        case .dirty(let n): return "Є \(Self.uncommitted(n)) не з Lebase — ще не в історії змін"
        case .iCloudUploading(let n): return "Вивантажую в iCloud \(n) \(Plural.uk(n, "файл", "файли", "файлів"))…"
        case .iCloudConflict(let f): return "iCloud створив копію «\((f as NSString).lastPathComponent)» — файл змінили на двох Mac одночасно"
        case .iCloudOff: return "iCloud Drive вимкнено або немає місця — зберігаю лише на цьому Mac"
        case .iCloudOffline: return "Офлайн — iCloud довантажить, коли буде мережа"
        case .behind(let n): return "На GitHub новіші зміни (\(n)) — з іншого Mac або телефона"
        case .ahead(let n, let at):
            return "\(Self.commits(n)) ще не на GitHub" + (at.map { " · спробую о \(DateFormats.HHmm.string(from: $0))" } ?? "")
        case .noUpstream: return "GitHub підключено не до кінця — нікуди відправляти"
        case .pushFailed(let n): return "Не вдалося відправити на GitHub — зміни лежать на цьому Mac (\(n))"
        case .offline(let n): return "Офлайн — \(Self.commits(n)) на цьому Mac, відправлю, коли буде мережа"
        }
    }

    /// Кнопка банера; nil — без дії.
    public var action: String? {
        switch self {
        case .behind: return "Підтягнути"
        case .ahead: return "Відправити"
        case .noUpstream: return "Налаштувати…"
        case .pushFailed: return "Підтягнути і відправити"
        case .dirty: return "Показати"
        case .iCloudConflict: return "Об’єднати з агентом"
        case .iCloudOff: return "Налаштування iCloud"
        default: return nil
        }
    }

    /// Друга дія посиланням поруч із кнопкою: «закомітити» чужі файли — лише на клік людини, сама аппка їх не комітить.
    public var link: String? {
        if case .dirty = self { return "зберегти" }
        return nil
    }

    /// «1 файл» / «2 файли» / «5 файлів» — зміни не з Lebase, ще не в історії.
    static func uncommitted(_ n: Int) -> String {
        "\(n) \(Plural.uk(n, "файл", "файли", "файлів"))"
    }

    /// Повідомлення коміту, коли людина сама натиснула «закомітити» на банері чужих файлів.
    public static func dirtyCommitMessage(_ n: Int) -> String {
        "робоча копія: \(n) \(Plural.uk(n, "файл", "файли", "файлів")) не з аппки"
    }

    /// Головна (акцентна) кнопка лише там, де без неї дані не зійдуться.
    public var actionPrimary: Bool {
        switch self { case .behind, .pushFailed: return true; default: return false }
    }

    /// Чип у шапці: «↓ 3 нових», «↑ 2 не запушено», «git: не пушиться» (червоний — після 2 невдалих спроб або без upstream;
    /// тримається, поки push не пройде). nil — звичайна мітка часу («1 хв»).
    public static func chip(_ s: GitSyncState?, pushFailures: Int) -> (label: String, tone: Tone)? {
        guard let s else { return nil }
        if !s.hasRemote { return nil }   // ST-01d: без GitHub — «збережено …», не тривога
        if !s.hasUpstream || pushFailures >= 2 { return ("не відправляється", .error) }
        if s.behind > 0 { return ("↓ \(s.behind) \(Plural.uk(s.behind, "новий", "нових", "нових"))", .accent) }
        if s.ahead > 0 { return ("↑ \(s.ahead) не відправлено", .warning) }
        return nil
    }

    static func when(_ d: Date) -> String {
        Calendar.local.isDateInToday(d) ? DateFormats.HHmm.string(from: d) : DateFormats.ddMM.string(from: d) + " " + DateFormats.HHmm.string(from: d)
    }
}

/// Неблокуючі картки помилок під шапкою головного вікна (ST-02a): одна картка, решта — «ще N помилок».
/// Нова важливіша (червона — дані не дійшли) — зверху; та сама помилка (`key`) замінює стару.
public struct NoticeStack<Value> {
    public struct Entry: Identifiable {
        public let id: Int
        public let key: String
        /// Червона: дані не дійшли (push, коміт, запис). Жовта — дію не виконано, але все ціле.
        public let severe: Bool
        public let at: Date
        public let value: Value
    }

    public private(set) var entries: [Entry] = []
    public private(set) var lastId = 0

    public init() {}

    public mutating func push(_ value: Value, key: String, severe: Bool, at: Date = Date()) {
        entries.removeAll { $0.key == key }
        lastId += 1
        entries.append(Entry(id: lastId, key: key, severe: severe, at: at, value: value))
    }

    public mutating func remove(id: Int) { entries.removeAll { $0.id == id } }
    public mutating func removeAll(where f: (Entry) -> Bool) { entries.removeAll(where: f) }

    /// Червоні раніше за жовті, у межах кольору — новіші раніше.
    public var ordered: [Entry] {
        entries.sorted { a, b in a.severe != b.severe ? a.severe : a.id > b.id }
    }

    /// Найновіша, незалежно від кольору (Quick-панель перевіряє, чи її дія щойно впала).
    public func newest(after id: Int) -> Entry? { entries.filter { $0.id > id }.max { $0.id < $1.id } }

    /// «ще 1 помилка» / «ще 2 помилки» / «ще 5 помилок».
    public static func moreLabel(_ n: Int) -> String { "ще \(n) \(Plural.uk(n, "помилка", "помилки", "помилок"))" }
}
