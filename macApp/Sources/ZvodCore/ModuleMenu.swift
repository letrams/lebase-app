import Foundation

/// Багато модулів (MOD-10 «вкладки», MOD-10a «бічна панель»): що стоїть вкладкою в шапці, що — у «Модулі ▾»,
/// секції поповера (закріплені / нещодавні / групи), групи бічної панелі, нещодавні й пропозиція сховати після 30 днів.
/// Закріплений модуль = `ModuleState.pinned` і ключ «module:<id>» у `config.tabs.order` (`MenuTabs`); лише закріплені
/// мають вкладку і ⌘N, решта модулів з вкладкою живе в «Модулі ▾» і в групах бічної панелі.
public enum ModuleMenu {
    /// У шапці — не більше трьох модулів на своїх місцях.
    public static let headerMax = 3
    /// «Нещодавні» у поповері.
    public static let recentShown = 3
    /// Скільки останніх відкритих пам'ятати (UserDefaults).
    public static let recentKept = 10
    /// Без відкриття стільки днів — пропозиція сховати з меню.
    public static let staleDays = 30

    /// Модуль у меню: id, назва, підпис (опис), група, чи закріплений.
    public struct Entry: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var hint: String?
        public var group: String?
        public var pinned: Bool
        public init(id: String, name: String, hint: String? = nil, group: String? = nil, pinned: Bool = false) {
            self.id = id; self.name = name; self.hint = hint; self.group = group; self.pinned = pinned
        }
    }

    // MARK: шапка

    /// Розкладка шапки: `tabs` — id закріплених, що стоять вкладками (до `headerMax` і в межах `budget` за шириною;
    /// вузьке вікно — жодного), `overflow` — усі інші модулі меню (їх кількість — «+N» на «Модулі ▾»).
    public struct Header: Equatable, Sendable {
        public var tabs: [String]
        public var overflow: [String]
        /// «Модулі ▾» — лише коли місця в шапці не вистачило: є модуль меню, що не стоїть вкладкою.
        /// Усі влізли вкладками — кнопки немає (модулі й так видно; керування — Налаштування → Модулі, ⌘K).
        public var showsMenu: Bool { !overflow.isEmpty }
    }

    /// `pinned` — закріплені за спільним порядком вкладок, `all` — усі модулі меню за тим самим порядком.
    public static func header(pinned: [String], all: [String], budget: Int, compact: Bool) -> Header {
        let n = compact ? 0 : max(0, min(headerMax, budget))
        let tabs = Array(pinned.filter(all.contains).prefix(n))
        return Header(tabs: tabs, overflow: all.filter { !tabs.contains($0) })
    }

    // MARK: поповер і бічна панель

    public struct Section: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case pinned, recent, group }
        public var kind: Kind
        /// Для групи — її назва («Робота»); для закріплених / нещодавніх — порожньо (заголовок дає UI).
        public var title: String
        public var ids: [String]
        public var id: String { kind.rawValue + ":" + title }
    }

    /// Назва групи без групи, коли інші групи є.
    public static let otherGroup = "Інші"

    /// Секції поповера «Модулі ▾»: «Закріплені у вкладках» (за порядком `entries`), «Нещодавні» (з `recent`, найсвіжіші першими,
    /// крім закріплених, до `recentShown`), далі «Усі · <група>» — решта за групами в порядку першої появи; без жодної групи —
    /// одна група «Усі» (порожня назва). `query` — фільтр за назвою і підписом (`PaletteMatch`); порожні секції відкидаються.
    /// `recent: nil` — без «Нещодавніх» (бічна панель).
    public static func sections(_ entries: [Entry], recent: [String]?, query: String = "") -> [Section] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let list = q.isEmpty ? entries : entries.filter { PaletteMatch.score(q, $0.name + " " + ($0.hint ?? "")) > 0 }
        let ids = Set(list.map(\.id))
        var out: [Section] = []
        let pinned = list.filter(\.pinned).map(\.id)
        if !pinned.isEmpty { out.append(Section(kind: .pinned, title: "", ids: pinned)) }
        var taken = Set(pinned)
        if let recent {
            var r: [String] = []
            for id in recent where ids.contains(id) && !taken.contains(id) && !r.contains(id) && r.count < recentShown { r.append(id) }
            if !r.isEmpty { out.append(Section(kind: .recent, title: "", ids: r)) }
            taken.formUnion(r)
        }
        let rest = list.filter { !taken.contains($0.id) }
        let hasGroups = entries.contains { ($0.group ?? "").isEmpty == false }
        var titles: [String] = []
        var byGroup: [String: [String]] = [:]
        for e in rest {
            let g = hasGroups ? (e.group.flatMap { $0.isEmpty ? nil : $0 } ?? otherGroup) : ""
            if byGroup[g] == nil { titles.append(g) }
            byGroup[g, default: []].append(e.id)
        }
        // «Інші» — завжди в кінці.
        if let i = titles.firstIndex(of: otherGroup) { titles.append(titles.remove(at: i)) }
        for t in titles { out.append(Section(kind: .group, title: t, ids: byGroup[t] ?? [])) }
        return out
    }

    /// Група модуля: задана людиною (`ModuleState.group`) → з маніфесту (`group`) → за видом сфери модуля
    /// (work/client — «Робота», personal/pet — «Особисте», study — «Навчання»). nil — без групи.
    public static func group(override: String?, manifest: String?, sphereKind: String?) -> String? {
        for g in [override, manifest] {
            if let g = g?.trimmingCharacters(in: .whitespaces), !g.isEmpty { return g.capitalizedFirst }
        }
        switch sphereKind {
        case "work", "client": return "Робота"
        case "personal", "pet": return "Особисте"
        case "study": return "Навчання"
        default: return nil
        }
    }

    // MARK: закріпити / відкріпити

    /// Порядок вкладок після закріплення (`on`) чи відкріплення модуля `id`. Закріплений стає одразу після останнього
    /// закріпленого модуля (або в кінці), відкріплений — зникає з `order` (`MenuTabs.ordered` допише його в кінець як незакріплений).
    public static func pinning(_ id: String, _ on: Bool, order: [String], pinned: [String]) -> [String] {
        let key = MenuTabs.moduleKey(id)
        var o = order.filter { $0 != key }
        guard on else { return o }
        let last = o.lastIndex { k in MenuTabs.moduleId(k).map { pinned.contains($0) && $0 != id } ?? false }
        o.insert(key, at: last.map { $0 + 1 } ?? o.count)
        return o
    }

    // MARK: сортування в Налаштування → Модулі (SET-09b)

    /// Текст відмови понад `headerMax` закріплених (SET-09b).
    public static let pinRefusal = "Закріпити можна до \(headerMax) вкладок — спершу прибери одну вниз"

    /// Список SET-09b: над межею — вбудовані й закріплені модулі (вкладки), під межею «У «Модулі ▾»» — решта модулів.
    /// Ключі — як у `MenuTabs` («tails», «module:<id>»); «Сьогодні» в списку немає (вона завжди перша і не рухається).
    public struct Layout: Equatable, Sendable {
        public var above: [String]
        public var below: [String]
        public init(above: [String], below: [String]) { self.above = above; self.below = below }
        public var rows: [String] { above + below }
        /// Закріплених модулів над межею (лічильник «закріплені 2 з 3»).
        public var pinnedCount: Int { above.filter { MenuTabs.moduleId($0) != nil }.count }
    }

    /// Розкласти `rows` (показані рядки за спільним порядком) на «над / під межею»: модуль над межею — якщо закріплений.
    public static func layout(rows: [String], pinned: Set<String>) -> Layout {
        var l = Layout(above: [], below: [])
        for k in rows where k != MenuTabs.today {
            if let id = MenuTabs.moduleId(k), !pinned.contains(id) { l.below.append(k) } else { l.above.append(k) }
        }
        return l
    }

    /// Що вийшло з перетягування / клавіш: новий повний порядок і, якщо модуль перейшов межу, нове `pinned`.
    public enum Outcome: Equatable, Sendable {
        case none
        /// Понад `headerMax` закріплених — рядок повертається на місце.
        case refused
        case moved(order: [String], pin: Bool?)
    }

    /// Відпустити `key` перед рядком `slot` зони (`pinned` — над межею, індекс у межах зони, без самого рядка не рахуючи).
    /// `slot` — позиція лінії вставки серед рядків зони як вони показані (0 — над першим, count — під останнім).
    /// Вбудований під межу не йде — стає останнім над нею. Решта ключів `order` (вимкнені, без рядка) лишаються на своїх місцях.
    public static func drop(_ key: String, slot: Int, pinned: Bool, layout l: Layout, order: [String]) -> Outcome {
        let isModule = MenuTabs.moduleId(key) != nil
        let wasPinned = l.above.contains(key)
        guard wasPinned || l.below.contains(key) else { return .none }
        var toPinned = pinned
        var zone = pinned ? l.above : l.below
        var idx = max(0, min(slot, zone.count))
        if !isModule && !pinned { toPinned = true; zone = l.above; idx = l.above.count }
        if isModule, toPinned, !wasPinned, l.pinnedCount >= headerMax { return .refused }
        var above = l.above, below = l.below
        if toPinned == wasPinned, let r = zone.firstIndex(of: key), r < idx { idx -= 1 }
        above.removeAll { $0 == key }; below.removeAll { $0 == key }
        if toPinned { above.insert(key, at: min(idx, above.count)) } else { below.insert(key, at: min(idx, below.count)) }
        let rows = above + below
        guard rows != l.rows || toPinned != wasPinned else { return .none }
        // Показані рядки — у новому порядку на місцях показаних; решта ключів не рухається.
        let shown = Set(rows)
        var it = rows.makeIterator()
        var out = order.map { k in shown.contains(k) ? (it.next() ?? k) : k }
        for k in rows where !out.contains(k) { out.append(k) }
        return .moved(order: out, pin: isModule && toPinned != wasPinned ? toPinned : nil)
    }

    /// ⌥⌘↑ / ⌥⌘↓ (кнопки ↑↓): на одну позицію. Через межу — закріпити / відкріпити (понад 3 — відмова).
    public static func step(_ key: String, by d: Int, layout l: Layout, order: [String]) -> Outcome {
        if let i = l.above.firstIndex(of: key) {
            if d < 0 { return i == 0 ? .none : drop(key, slot: i - 1, pinned: true, layout: l, order: order) }
            if i < l.above.count - 1 { return drop(key, slot: i + 2, pinned: true, layout: l, order: order) }
            return MenuTabs.moduleId(key) == nil ? .none : drop(key, slot: 0, pinned: false, layout: l, order: order)
        }
        guard let i = l.below.firstIndex(of: key) else { return .none }
        if d < 0 { return i == 0 ? drop(key, slot: l.above.count, pinned: true, layout: l, order: order) : drop(key, slot: i - 1, pinned: false, layout: l, order: order) }
        return i < l.below.count - 1 ? drop(key, slot: i + 2, pinned: false, layout: l, order: order) : .none
    }

    /// ⌥⌘P: закріпити (останнім над межею) / відкріпити (першим під межею). Вбудовані — ніколи.
    public static func togglePin(_ key: String, layout l: Layout, order: [String]) -> Outcome {
        guard MenuTabs.moduleId(key) != nil else { return .none }
        return l.above.contains(key)
            ? drop(key, slot: 0, pinned: false, layout: l, order: order)
            : drop(key, slot: l.above.count, pinned: true, layout: l, order: order)
    }

    /// VoiceOver SET-09b: «Англійська, позиція 4 з 7, у Модулі ▾» («Сьогодні» — позиція 1).
    public static func positionLabel(_ name: String, key: String, layout l: Layout) -> String {
        guard let i = l.rows.firstIndex(of: key) else { return name }
        return "\(name), позиція \(i + 2) з \(l.rows.count + 1), " + (l.above.contains(key) ? "у вкладках" : "у Модулі ▾")
    }

    /// Чи можна закріпити ще один (крім уже закріплених `pinned`).
    public static func canPin(_ id: String, pinned: [String]) -> Bool {
        pinned.contains(id) || pinned.count < headerMax
    }

    // MARK: нещодавні й «не відкривали 30 днів»

    /// Список нещодавніх після відкриття `id`: на голову, без повторів, не довший за `limit`.
    public static func touching(_ id: String, in recent: [String], limit: Int = recentKept) -> [String] {
        Array(([id] + recent.filter { $0 != id }).prefix(limit))
    }

    /// Дати останнього відкриття з відліком для нових: модуль, якого ще немає в словнику, отримує `now`
    /// (30 днів рахуються від першої появи в меню, а не від 1970-го). Зниклі модулі прибираються.
    public static func seeded(_ lastOpened: [String: Date], ids: [String], now: Date) -> [String: Date] {
        var out: [String: Date] = [:]
        for id in ids { out[id] = lastOpened[id] ?? now }
        return out
    }

    /// Модулі меню, яких не відкривали `days` днів — кандидати «сховати з меню» (у порядку `ids`).
    public static func stale(ids: [String], lastOpened: [String: Date], now: Date, days: Int = staleDays) -> [String] {
        let limit = TimeInterval(days) * 86_400
        return ids.filter { id in lastOpened[id].map { now.timeIntervalSince($0) >= limit } ?? false }
    }
}
