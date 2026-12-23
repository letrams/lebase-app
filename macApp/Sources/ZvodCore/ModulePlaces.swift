import Foundation

/// «Де з'явиться» у «ПЛАН МОДУЛЯ» (MOD-01c): чотири плитки — вкладка, блок на «Сьогодні», команди в ⌘K, рядок у menu bar.
/// Агент радить зони в плані (`"zones"`), людина перемикає плитки; вибір іде в «Створити модуль» і на картку MOD-02c.
public enum ModulePlanZones {
    /// Плитки по порядку. ⌥Space зона працює з 20.11, але плиткою в плані не пропонується — її дає `quick.mode` + `panel.html`
    /// модуля, вимикається в «Де видно» налаштувань модуля (`module-zones.md`).
    public static let offered: [ModuleZone] = [.tab, .today, .commands, .menubar]

    public struct Tile: Equatable, Sendable {
        public var title: String
        public var hint: String
    }

    /// «Вкладка · повна панель · ⌘7», «Блок на «Сьогодні» · коротка картка»… `shortcut` — ⌘N, якщо закріпити зараз.
    public static func tile(_ z: ModuleZone, shortcut: Int? = nil) -> Tile {
        switch z {
        case .tab: return Tile(title: "Вкладка", hint: "повна панель" + (shortcut.map { " · ⌘\($0)" } ?? ""))
        case .today: return Tile(title: "Блок на «Сьогодні»", hint: "коротка картка")
        case .commands: return Tile(title: "Команди в ⌘K", hint: "дії звідусіль")
        case .menubar: return Tile(title: "Рядок у menu bar", hint: "число без відкриття аппки")
        case .quick: return Tile(title: "⌥Space", hint: "режим швидкого запису")
        }
    }

    /// Чому плитка недоступна, коли агент не пояснив сам.
    public static func defaultReason(_ z: ModuleZone) -> String {
        switch z {
        case .tab: return "модулю без панелі вкладка не потрібна"
        case .today: return "модуль без блоку — попроси агента додати"
        case .commands: return "у модуля немає команд"
        case .menubar: return "модулю нема що показати в menu bar"
        case .quick: return "модулю потрібен режим ⌥Space (quick.mode) і панель"
        }
    }

    /// Що порадив агент: `"zones"` з плану; немає — з тексту рядка «Де з'явиться» (старі плани).
    public static func advised(_ p: ModuleChat.Plan) -> Set<ModuleZone> {
        if let z = p.zones {
            return Set(z.compactMap { ModuleZone(rawValue: $0.trimmingCharacters(in: .whitespaces).lowercased()) }.filter(offered.contains))
                .subtracting(unavailable(p).keys)
        }
        return derive(p.rows.first { isPlacesRow($0.label) }?.value ?? "").subtracting(unavailable(p).keys)
    }

    /// Рядок плану «Де з'явиться» — замість нього плитки.
    public static func isPlacesRow(_ label: String) -> Bool {
        let l = label.lowercased().replacingOccurrences(of: "’", with: "'")
        return l.hasPrefix("де з'яв") || l.hasPrefix("де зʼяв") || l.hasPrefix("де показ") || l.hasPrefix("місця")
    }

    /// Зони з тексту: «вкладка + блок на «Сьогодні», команда в ⌘K» → tab, today, commands. Заперечення («без вкладки») — ні.
    public static func derive(_ text: String) -> Set<ModuleZone> {
        let t = text.lowercased()
        func has(_ words: [String]) -> Bool {
            words.contains { w in
                var from = t.startIndex
                while let r = t.range(of: w, range: from..<t.endIndex) {
                    let before = t[..<r.lowerBound].suffix(5)
                    if !before.hasSuffix("без ") && !before.hasSuffix("не ") { return true }
                    from = r.upperBound
                }
                return false
            }
        }
        var out: Set<ModuleZone> = []
        if has(["вкладк", "панел"]) { out.insert(.tab) }
        if has(["сьогодні", "віджет", "блок"]) { out.insert(.today) }
        if has(["⌘k", "cmd+k", "команд"]) { out.insert(.commands) }
        if has(["menu bar", "menubar", "меню-бар", "менюбар", "рядок у меню"]) { out.insert(.menubar) }
        return out
    }

    /// Недоступні плитки з причиною: `"unavailable": {"menubar": "…"}` з плану (порожня причина — типова).
    public static func unavailable(_ p: ModuleChat.Plan) -> [ModuleZone: String] {
        var out: [ModuleZone: String] = [:]
        for (k, v) in p.unavailable ?? [:] {
            guard let z = ModuleZone(rawValue: k.trimmingCharacters(in: .whitespaces).lowercased()), offered.contains(z) else { continue }
            let r = v.trimmingCharacters(in: .whitespacesAndNewlines)
            out[z] = r.isEmpty ? defaultReason(z) : r
        }
        return out
    }

    /// Що зараз вибрано: вибір людини (переживає «Змінити план») або порада агента; недоступне — ніколи.
    public static func resolve(_ p: ModuleChat.Plan, choice: Set<ModuleZone>?) -> Set<ModuleZone> {
        (choice ?? advised(p)).intersection(offered).subtracting(unavailable(p).keys)
    }

    /// Перемкнути плитку (недоступну — ні). Повертає новий вибір людини.
    public static func toggle(_ z: ModuleZone, plan p: ModuleChat.Plan, choice: Set<ModuleZone>?) -> Set<ModuleZone> {
        var cur = resolve(p, choice: choice)
        guard unavailable(p)[z] == nil, offered.contains(z) else { return cur }
        if cur.contains(z) { cur.remove(z) } else { cur.insert(z) }
        return cur
    }

    /// Підпис над плитками: «✦ порада агента» — поки людина не змінила вибір, далі «твій вибір».
    public static func badge(_ p: ModuleChat.Plan, choice: Set<ModuleZone>?) -> String {
        guard let c = choice, c.intersection(offered) != advised(p) else { return "✦ порада агента" }
        return "твій вибір"
    }

    /// Підказка під «Створити модуль», коли нічого не вибрано.
    public static let emptyHint = "Вибери хоча б одне місце — інакше модуль ніде не буде видно"

    /// ←→ між доступними плитками по колу.
    public static func step(from z: ModuleZone?, by d: Int, plan p: ModuleChat.Plan) -> ModuleZone? {
        let list = offered.filter { unavailable(p)[$0] == nil }
        guard !list.isEmpty else { return nil }
        guard let z, let i = list.firstIndex(of: z) else { return d >= 0 ? list.first : list.last }
        return list[(i + d % list.count + list.count) % list.count]
    }

    /// Рядок у хід «Створити модуль»: що саме робити, щоб агент не писав зайвого (без блоку — без widget.html).
    public static func buildLine(_ zones: Set<ModuleZone>) -> String {
        let on = offered.filter(zones.contains)
        let names = on.map { tile($0).title.lowercased() }
        var out = ["Місця модуля (вибрала людина): \(names.isEmpty ? "жодного" : names.joined(separator: ", "))."]
        var p: [String] = []
        p.append("\"tab\": \(zones.contains(.tab))"); p.append("\"today\": \(zones.contains(.today))")
        p.append("\"commands\": \(zones.contains(.commands))")
        if zones.contains(.menubar) { p.append("\"menubar\": true") }
        out.append("У manifest.json — \"placement\": {\(p.joined(separator: ", "))}.")
        if !zones.contains(.tab) { out.append("Вкладки немає — panel.html не пиши.") }
        if !zones.contains(.today) { out.append("Блоку на «Сьогодні» немає — widget.html не пиши.") }
        if !zones.contains(.commands) { out.append("Команд у ⌘K не треба — \"commands\" не додавай.") }
        if zones.contains(.menubar) {
            out.append("Рядок у menu bar: поле \"menubar\" — шлях до JSON у межах \"writes\" (напр. \"english/menubar.json\") з "
                       + "{\"text\": \"10 слів\", \"state\": \"ok\"}; онови його з реальних даних зараз, а панель і синк — щоразу, як число змінюється.")
        }
        return out.joined(separator: " ")
    }
}

/// Рядок модуля в menu bar (OUT-02c): файл `manifest.menubar` у межах `writes` — `{"text": "10 слів", "state": "ok|error"}`.
public struct ModuleBadge: Codable, Equatable, Sendable {
    public var text: String?
    public var state: String?
    public init(text: String?, state: String? = nil) { self.text = text; self.state = state }

    /// До 16 символів лічильника — меню вузьке.
    public static let maxText = 16

    public var isError: Bool { state?.lowercased() == "error" }

    /// Розібрати файл; битий або порожній — nil (рядок без лічильника).
    public static func parse(_ data: Data) -> ModuleBadge? {
        guard let b = try? JSONDecoder().decode(ModuleBadge.self, from: data) else { return nil }
        let t = b.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if t.isEmpty && !b.isError { return nil }
        return ModuleBadge(text: t.isEmpty ? nil : t, state: b.state)
    }

    /// Прочитати з бази за маніфестом (лише в межах `writes`, приватне — ніколи).
    public static func load(_ m: ModuleManifest, lebase: URL) -> ModuleBadge? {
        guard let f = m.menubar?.trimmingCharacters(in: .whitespaces), !f.isEmpty, ModuleAPI.allowed(f, patterns: m.writes),
              let d = try? Data(contentsOf: lebase.appendingPathComponent(f)), d.count < 4096 else { return nil }
        return parse(d)
    }
}

/// Блок «МОДУЛІ» в menu bar (OUT-02c): до 3 рядків за порядком вкладок; помилка — червоним замість лічильника.
public enum ModuleMenuBar {
    public static let limit = 3
    public static let errorText = "не оновилось"
    /// MOD-23: вхід у сервіс скінчився чи його ще не було — замість числа.
    public static let loginText = "увійти"

    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String
        public var name: String
        public var icon: String?
        public var detail: String?
        public var isError: Bool
    }

    public struct Candidate: Sendable {
        public var manifest: ModuleManifest
        public var state: ModuleState?
        public var badge: ModuleBadge?
        /// Остання спроба синку впала (`ModuleSyncState.ok == false`).
        public var syncFailed: Bool
        /// MOD-23: модуль із `login` без живої сесії.
        public var needsLogin: Bool
        public init(manifest: ModuleManifest, state: ModuleState?, badge: ModuleBadge?, syncFailed: Bool = false, needsLogin: Bool = false) {
            self.manifest = manifest; self.state = state; self.badge = badge; self.syncFailed = syncFailed; self.needsLogin = needsLogin
        }
    }

    /// `order` — ключі вкладок за спільним порядком («module:<id>»); модулі поза ним — у порядку кандидатів, після.
    public static func rows(_ items: [Candidate], order: [String]) -> [Row] {
        let shown = items.enumerated().filter { _, c in
            c.state?.enabled == true && c.state?.showsMenubar != false && ModuleZones.visible(c.manifest).contains(.menubar)
        }
        let sorted = shown.sorted { a, b in
            let ia = order.firstIndex(of: MenuTabs.moduleKey(a.element.manifest.id)) ?? Int.max
            let ib = order.firstIndex(of: MenuTabs.moduleKey(b.element.manifest.id)) ?? Int.max
            return ia != ib ? ia < ib : a.offset < b.offset
        }
        return sorted.prefix(limit).map { _, c in
            if c.needsLogin { return Row(id: c.manifest.id, name: c.manifest.name, icon: c.manifest.icon, detail: loginText, isError: false) }
            let err = c.badge?.isError == true || c.syncFailed
            let text = c.badge?.text.map { $0.count > ModuleBadge.maxText ? String($0.prefix(ModuleBadge.maxText - 1)) + "…" : $0 }
            return Row(id: c.manifest.id, name: c.manifest.name, icon: c.manifest.icon,
                       detail: err ? (c.badge?.isError == true ? text ?? errorText : errorText) : text, isError: err)
        }
    }
}

/// «З дедлайном» у menu bar (OUT-02c): до 3 рядків, однакові задачі — одним рядком, «ще N — у Хвостах»;
/// прострочене — червоною датою, сьогодні / завтра — жовтою.
public enum MenuBarDeadlines {
    public static let limit = 3

    /// OUT-02c «Висота»: повне меню (3 дедлайни, 3 модулі) — ~690 pt; на екрані, нижчому за 800 pt під menu bar
    /// (менше, ніж у 13" MacBook), спершу згортаємо дедлайни до 2.
    public static func limitFor(visibleHeight: Double?) -> Int {
        guard let h = visibleHeight, h > 0 else { return limit }
        return h < 800 ? 2 : limit
    }

    public enum Tone: Equatable, Sendable { case overdue, soon, normal }

    public struct Row: Equatable, Sendable {
        public var task: TaskItem
        public var label: String
        public var tone: Tone
    }

    public struct Result: Equatable, Sendable {
        public var rows: [Row]
        public var more: Int
        public init(rows: [Row], more: Int) { self.rows = rows; self.more = more }
        public var moreLabel: String? { more > 0 ? "ще \(more) — у Хвостах" : nil }
    }

    /// `items` — уже відсортовані за датою.
    public static func make(_ items: [TaskItem], now: Date = Date(), calendar: Calendar = .local, limit: Int = limit) -> Result {
        var seen = Set<String>()
        var unique: [TaskItem] = []
        for t in items where t.deadline != nil {
            if seen.insert(key(t.text)).inserted { unique.append(t) }
        }
        let rows = unique.prefix(limit).map { t in Row(task: t, label: t.deadline?.label ?? "", tone: tone(t.deadline, now: now, calendar: calendar)) }
        return Result(rows: Array(rows), more: max(0, unique.count - limit))
    }

    static func key(_ s: String) -> String {
        s.lowercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    public static func tone(_ d: DeadlineHint?, now: Date, calendar: Calendar = .local) -> Tone {
        guard let d else { return .normal }
        if d.isOverdue { return .overdue }
        guard let date = d.date else { return .normal }
        let today = calendar.startOfDay(for: now)
        if date < today { return .overdue }
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 99
        return days <= 1 ? .soon : .normal
    }
}
