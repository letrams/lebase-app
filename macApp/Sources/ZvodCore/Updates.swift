import CryptoKit
import Foundation

// Оновлення аппки (docs/specs/updates.md): Sparkle 2 знаходить версію в appcast, а все, що бачить людина, —
// наше (SET-10, SET-10a, MAIN-11/11a, пункт menu bar). Тут — чиста логіка: опис релізу поруч з appcast,
// сумісність модулів з API нової версії, коли можна ставити самому вночі, і тексти станів.

/// Як оновлюватись (SET-10 «Як оновлювати»). UserDefaults `updateMode`.
public enum UpdateMode: String, CaseIterable, Sendable {
    case auto, ask, manual

    public var title: String {
        switch self {
        case .auto: return "автоматично вночі"
        case .ask: return "питати"
        case .manual: return "вручну"
        }
    }
}

/// Канал (SET-10 «Канал»). UserDefaults `updateChannel`; бета — пункти appcast з `<sparkle:channel>beta</sparkle:channel>`.
public enum UpdateChannel: String, CaseIterable, Sendable {
    case stable, beta

    public var title: String { self == .stable ? "стабільний" : "бета" }
    /// Канали Sparkle поверх типового (`allowedChannels(for:)`).
    public var sparkleChannels: Set<String> { self == .beta ? ["beta"] : [] }
}

/// Опис релізу — `release-<build>.json` поруч з appcast (у appcast Sparkle своїх полів не передає).
/// Пише `scripts/publish-release.sh` з CHANGELOG і `ModuleAPI`.
public struct UpdateRelease: Codable, Equatable, Sendable {
    public var version: String
    public var build: String
    /// yyyy-MM-dd.
    public var released: String?
    /// Один рядок під версією на SET-10: «Розмови з агентом замість запусків, …».
    public var summary: String?
    /// `ModuleAPI.version` нової версії.
    public var moduleApi: Int
    /// Що в API модулів прибрали або змінили (лише якщо `moduleApi` зріс).
    public var breaking: [Breaking]
    /// «Що нового» нової версії (MAIN-11b): до 4 пунктів.
    public var notes: [Note]
    public var fixed: [String]
    /// «Змінено поведінку» з CHANGELOG.
    public var changed: [String]
    /// MAIN-11c: критичне — ставиться без «Пізніше», і в режимі «вручну». Вірити лише підписаному опису (`verified`).
    public var critical: Bool?
    /// Чому треба оновитись — одним-двома реченнями («Виправляє втрату задач у Хвостах»).
    public var reason: String?
    public var isCritical: Bool { critical == true }

    public struct Breaking: Codable, Equatable, Sendable {
        /// Що шукати в коді модуля: `lebase.notify`, `sync.every`.
        public var api: String
        /// Чим замінили (немає — прибрали).
        public var replacement: String?
        public init(api: String, replacement: String? = nil) { self.api = api; self.replacement = replacement }

        public var reason: String {
            replacement.map { "`\(api)` перейменовано на `\($0)`" } ?? "`\(api)` прибрано"
        }
    }

    public struct Note: Codable, Equatable, Sendable {
        public var icon: String
        public var title: String
        public var line: String
        public init(icon: String, title: String, line: String) { self.icon = icon; self.title = title; self.line = line }
    }

    enum CodingKeys: String, CodingKey {
        case version, build, released, summary, breaking, notes, fixed, changed, critical, reason
        case moduleApi = "module_api"
    }

    public init(version: String, build: String, released: String? = nil, summary: String? = nil, moduleApi: Int,
                breaking: [Breaking] = [], notes: [Note] = [], fixed: [String] = [], changed: [String] = []) {
        self.version = version; self.build = build; self.released = released; self.summary = summary
        self.moduleApi = moduleApi; self.breaking = breaking; self.notes = notes; self.fixed = fixed; self.changed = changed
    }

    /// Чи є що показати в «Що змінилось» (SET-10).
    public var hasChanges: Bool { !notes.isEmpty || !fixed.isEmpty || !changed.isEmpty }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = try c.decode(String.self, forKey: .version)
        build = try c.decode(String.self, forKey: .build)
        released = try c.decodeIfPresent(String.self, forKey: .released)
        summary = try c.decodeIfPresent(String.self, forKey: .summary)
        moduleApi = try c.decode(Int.self, forKey: .moduleApi)
        breaking = try c.decodeIfPresent([Breaking].self, forKey: .breaking) ?? []
        notes = try c.decodeIfPresent([Note].self, forKey: .notes) ?? []
        fixed = try c.decodeIfPresent([String].self, forKey: .fixed) ?? []
        changed = try c.decodeIfPresent([String].self, forKey: .changed) ?? []
        critical = try c.decodeIfPresent(Bool.self, forKey: .critical)
        reason = try c.decodeIfPresent(String.self, forKey: .reason)
    }

    public static func decode(_ data: Data) -> UpdateRelease? { try? JSONDecoder().decode(UpdateRelease.self, from: data) }

    /// `https://…/appcast.xml` → `https://…/release-<build>.json`.
    public static func url(feed: URL, build: String) -> URL {
        feed.deletingLastPathComponent().appendingPathComponent("release-\(build).json")
    }

    /// Підпис поруч: `release-<build>.json.sig` — base64 EdDSA того самого ключа, що й архів (`sign_update`).
    public static func signatureURL(feed: URL, build: String) -> URL {
        feed.deletingLastPathComponent().appendingPathComponent("release-\(build).json.sig")
    }

    /// Опис релізу, якому можна вірити: підпис Ed25519 ключем `SUPublicEDKey` над дослівними байтами файлу
    /// і та сама версія/збірка, що знайшов Sparkle. Інакше nil — аппка поводиться як без опису (лише `apiVersion`):
    /// чужий файл на Pages не вимкне модулі «зламаним API» і не підкладе агенту текст «Адаптувати».
    public static func verified(_ data: Data, signature: String, publicKey: String, version: String, build: String) -> UpdateRelease? {
        guard let key = Data(base64Encoded: publicKey.trimmingCharacters(in: .whitespacesAndNewlines)),
              let sig = Data(base64Encoded: signature.trimmingCharacters(in: .whitespacesAndNewlines)),
              let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: key),
              pub.isValidSignature(sig, for: data),
              let r = decode(data), r.version == version, r.build == build else { return nil }
        return r
    }
}

/// Сумісність одного модуля з новою версією (SET-10 «Сумісність модулів»).
public enum ModuleCompat: Equatable, Sendable {
    case compatible
    case adapt(reason: String)

    public var isCompatible: Bool { self == .compatible }
}

extension UpdateRelease {
    /// Версія для тексту й промптів: appcast не підписаний, а без підписаного опису `version` береться з нього —
    /// тож лише `[0-9A-Za-z.+-]`, до 40 символів, інакше nil (і тоді показуємо свою).
    public static func plainVersion(_ v: String?) -> String? {
        guard let v, !v.isEmpty, v.count <= 40,
              v.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || ".+-".unicodeScalars.contains($0)) }) else { return nil }
        return v
    }
}

public enum UpdateCompat {
    /// Модуль сумісний, якщо API не мінявся або його код не чіпає нічого з `breaking`.
    /// `code` — разом маніфест, панель, віджет і `sync.js` модуля.
    public static func check(manifest: ModuleManifest, code: String, release: UpdateRelease) -> ModuleCompat {
        if manifest.apiVersion > release.moduleApi {
            return .adapt(reason: "написано під новіше API модулів (v\(manifest.apiVersion)), ніж у \(UpdateRelease.plainVersion(release.version) ?? "новій версії") (v\(release.moduleApi))")
        }
        guard release.moduleApi > manifest.apiVersion else { return .compatible }
        for b in release.breaking where uses(code, b.api) { return .adapt(reason: b.reason) }
        return .compatible
    }

    /// `lebase.notify` у коді — але не `lebase.notifyAll` і не `mylebase.notify`.
    static func uses(_ code: String, _ api: String) -> Bool {
        guard !api.isEmpty else { return false }
        let pattern = "(?<![A-Za-z0-9_$])" + NSRegularExpression.escapedPattern(for: api) + "(?![A-Za-z0-9_$])"
        return code.range(of: pattern, options: .regularExpression) != nil
    }

    /// Текст під заголовком «Сумісність модулів»: «4 сумісні · 1 треба адаптувати».
    public static func summary(_ results: [ModuleCompat]) -> String {
        let bad = results.filter { !$0.isCompatible }.count
        let ok = results.count - bad
        if results.isEmpty { return "модулів немає" }
        if bad == 0 { return ok == 1 ? "1 модуль сумісний" : "усі \(ok) \(ok < 5 ? "модулі" : "модулів") сумісні" }
        return "\(ok) \(ok == 1 ? "сумісний" : "сумісні") · \(bad) треба адаптувати"
    }
}

/// Нічне автооновлення (SET-10, MAIN-11a (4)).
public enum UpdateSchedule {
    public static let nightHour = 23

    /// Найближчі 23:00 від `now` (сьогодні, якщо ще не минуло).
    public static func nextNight(after now: Date, calendar: Calendar = .current) -> Date {
        let today = calendar.date(bySettingHour: nightHour, minute: 0, second: 0, of: now) ?? now
        return today > now ? today : calendar.date(byAdding: .day, value: 1, to: today) ?? today
    }

    /// Ставити саме: лише режим «автоматично», агент вільний (черга порожня, ніхто не працює),
    /// усі модулі сумісні і вже настала ніч.
    public static func canInstallNow(mode: UpdateMode, agentIdle: Bool, allCompatible: Bool, now: Date, due: Date) -> Bool {
        mode == .auto && agentIdle && allCompatible && now >= due
    }
}

/// Де зараз оновлення — один стан на всі місця показу.
public enum UpdatePhase: Equatable, Sendable {
    /// SET-10a: бейдж у доку, коли нова версія чекає людину (знайдена, заплановано, готова до перезапуску); прихована — ні.
    public func dockBadge(hidden: String?) -> Bool {
        switch self {
        case .available(let v, _, _), .scheduled(let v, _), .readyToRelaunch(let v): return v != hidden
        default: return false
        }
    }

    /// Нової версії немає (або перевірок не буває: dev-збірка).
    case current
    /// «Перевірити зараз» — іде запит appcast.
    case checking
    /// Знайшли версію, перевіряю модулі.
    case checkingModules(version: String, done: Int, total: Int)
    /// Перевірку пройдено. `adapt` — скільки модулів треба адаптувати.
    case available(version: String, modules: Int, adapt: Int)
    /// Автоматично вночі (MAIN-11a (4)).
    case scheduled(version: String, at: Date)
    case downloading(version: String, fraction: Double?)
    case readyToRelaunch(version: String)
    case installing(version: String)
    case failed(String)

    /// Уже качається / ставиться — кнопку «Оновити зараз» не тиснемо вдруге.
    public var isBusyInstalling: Bool {
        switch self { case .downloading, .installing: return true; default: return false }
    }

    public var version: String? {
        switch self {
        case .checkingModules(let v, _, _), .available(let v, _, _), .scheduled(let v, _), .downloading(let v, _),
             .readyToRelaunch(let v), .installing(let v): return v
        default: return nil
        }
    }

    /// «Оновити» активна лише після перевірки модулів (критерій приймання).
    public var canInstall: Bool {
        switch self {
        case .available, .scheduled, .readyToRelaunch: return true
        default: return false
        }
    }
}

public enum UpdateTone: String, Sendable { case quiet, accent, ok, warn }

/// Тексти станів: низ бічної панелі Налаштувань (SET-10a), блок на «Сьогодні» (MAIN-11a), пункт menu bar.
public enum UpdateLabels {
    public struct Line: Equatable, Sendable {
        public var text: String
        public var tone: UpdateTone
        public var link: String?
        /// 0…1 — смужка прогресу під рядком.
        public var progress: Double?
    }

    /// SET-10a — завжди один рядок (і посилання під ним).
    public static func sidebar(_ p: UpdatePhase, current: String) -> Line {
        switch p {
        case .current, .checking, .failed:
            return Line(text: "Lebase \(current) · актуальна", tone: .quiet)
        case .checkingModules(_, let d, let t):
            return Line(text: "Перевіряю модулі · \(d) з \(t)", tone: .quiet, progress: t > 0 ? Double(d) / Double(t) : nil)
        case .available(let v, _, let adapt):
            return adapt > 0
                ? Line(text: "\(v) · \(modulesToAdapt(adapt))", tone: .warn, link: "Подивитись")
                : Line(text: "Lebase \(v) доступна", tone: .accent, link: "Оновити…")
        case .scheduled(let v, _):
            return Line(text: "Lebase \(v) доступна", tone: .accent, link: "Оновити…")
        case .downloading(let v, let f):
            return Line(text: "Завантажую \(v)…", tone: .quiet, progress: f)
        case .readyToRelaunch(let v), .installing(let v):
            return Line(text: "\(v) готова · модулі сумісні", tone: .ok, link: "Перезапустити")
        }
    }

    public struct Banner: Equatable, Sendable {
        public var title: String
        public var subtitle: String
        public var tone: UpdateTone
        /// Кнопки зліва направо; остання — головна.
        public var buttons: [String]
        public var spinning: Bool
        /// «Оновити» видно, але ще не можна (стан 1).
        public var primaryEnabled: Bool
    }

    /// MAIN-11a — блок на «Сьогодні». nil — блоку немає.
    public static func banner(_ p: UpdatePhase, modules: Int, now: Date = Date(), calendar: Calendar = .current) -> Banner? {
        switch p {
        case .checkingModules(let v, let d, let t):
            return Banner(title: "Lebase \(v) доступна", subtitle: "перевіряю модулі… \(d) з \(t)", tone: .accent,
                          buttons: ["Що нового", "Оновити"], spinning: true, primaryEnabled: false)
        case .available(let v, let n, let adapt):
            if adapt > 0 {
                return Banner(title: "Lebase \(v) доступна", subtitle: "! \(modulesToAdapt(adapt))", tone: .warn,
                              buttons: ["Подивитись"], spinning: false, primaryEnabled: true)
            }
            return Banner(title: "Lebase \(v) доступна", subtitle: "✓ \(allModules(n))", tone: .accent,
                          buttons: ["Що нового", "Оновити"], spinning: false, primaryEnabled: true)
        case .scheduled(_, let at):
            return Banner(title: "Встановиться \(day(at, now: now, calendar: calendar)) о \(time(at, calendar: calendar))",
                          subtitle: "автооновлення · модулі сумісні", tone: .quiet,
                          buttons: ["Оновити зараз"], spinning: false, primaryEnabled: true)
        case .downloading(let v, let f):
            return Banner(title: "Lebase \(v)", subtitle: f.map { "завантажую… \(Int(($0 * 100).rounded())) %" } ?? "завантажую…",
                          tone: .accent, buttons: ["Оновити"], spinning: true, primaryEnabled: false)
        case .readyToRelaunch(let v), .installing(let v):
            return Banner(title: "Lebase \(v) готова", subtitle: "✓ модулі сумісні", tone: .ok,
                          buttons: ["Перезапустити"], spinning: false, primaryEnabled: true)
        case .current, .checking, .failed:
            return nil
        }
    }

    /// MAIN-11a (5) — раз після перезапуску на нову версію.
    public static func updated(to v: String) -> Banner {
        Banner(title: "Оновлено до \(v)", subtitle: "✓ модулі працюють · що нового", tone: .ok,
               buttons: ["Показати"], spinning: false, primaryEnabled: true)
    }

    /// Пункт menu bar (SET-10a): «Оновити до 0.5…», без окремої крапки.
    public static func menuItem(_ p: UpdatePhase) -> String? {
        switch p {
        case .available(let v, _, _), .scheduled(let v, _): return "Оновити до \(v)…"
        case .readyToRelaunch(let v), .installing(let v): return "Перезапустити з \(v)"
        default: return nil
        }
    }

    /// × на блоці ховає лише цю версію (× на 0.5 не ховає 0.6).
    public static func hidden(_ p: UpdatePhase, hiddenVersion: String?) -> Bool {
        guard let v = p.version, let h = hiddenVersion else { return false }
        return v == h
    }

    /// «Остання перевірка» на SET-10: «сьогодні 09:12», «вчора 18:00», «12.11 09:12», «ще не було».
    public static func lastCheck(_ d: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let d else { return "ще не було" }
        return "\(day(d, now: now, calendar: calendar)) \(time(d, calendar: calendar))"
    }

    /// «12 МБ» з `contentLength` appcast.
    public static func size(_ bytes: UInt64) -> String? {
        guard bytes > 0 else { return nil }
        let mb = Double(bytes) / 1_048_576
        return mb < 1 ? "< 1 МБ" : "\(Int(mb.rounded())) МБ"
    }

    static func modulesToAdapt(_ n: Int) -> String {
        "\(n) \(n == 1 ? "модуль" : n < 5 ? "модулі" : "модулів") треба адаптувати"
    }

    static func allModules(_ n: Int) -> String {
        switch n {
        case 0: return "модулів немає — можна оновлювати"
        case 1: return "модуль сумісний"
        default: return "усі \(n) \(n < 5 ? "модулі" : "модулів") сумісні"
        }
    }

    static func day(_ d: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(d, inSameDayAs: now) { return "сьогодні" }
        if let y = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(d, inSameDayAs: y) { return "вчора" }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(d, inSameDayAs: t) { return "завтра" }
        let c = calendar.dateComponents([.day, .month], from: d)
        return String(format: "%02d.%02d", c.day ?? 0, c.month ?? 0)
    }

    static func time(_ d: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

/// Коли не перевіряти оновлень зовсім: dev-збірка з `.build/`, пісочниця, бандл без `SUFeedURL`.
public enum UpdateEligibility {
    public static func enabled(bundlePath: String, feedURL: String?, publicKey: String?, sandbox: Bool) -> Bool {
        guard let feedURL, !feedURL.isEmpty, let publicKey, !publicKey.isEmpty, !sandbox else { return false }
        return !bundlePath.contains("/.build/")
    }

    /// Підпис для рядка «Версія», коли оновлень немає.
    public static func devHint(bundlePath: String, sandbox: Bool) -> String {
        if sandbox { return "тестова база — оновлення не перевіряються" }
        if bundlePath.contains("/.build/") { return "збірка з репо (make app) — оновлення не перевіряються, щоб не перезаписати її" }
        return "у цій збірці немає адреси оновлень"
    }
}

/// Розділ CHANGELOG.md поточної версії — `Contents/Resources/whatsnew.json` (генерує `scripts/changelog.py`, кладе `make-app.sh`).
/// Звідси «Що нового» (MAIN-11b): пункти, дата, виправлення, «Спробувати …».
public struct ChangelogEntry: Codable, Equatable, Sendable {
    public struct Try: Codable, Equatable, Sendable { public var title: String; public var url: String }
    public var version: String
    public var released: String?
    public var summary: String?
    public var notes: [UpdateRelease.Note]
    public var fixed: [String]
    public var changed: [String]?
    public var `try`: Try?

    public static func decode(_ data: Data) -> ChangelogEntry? { try? JSONDecoder().decode(ChangelogEntry.self, from: data) }
}

public enum AppVersion {
    /// «0.4.1» → (0, 4). «Що нового» показується лише при зміні MAJOR.MINOR (PATCH — лише виправлення).
    static func minor(_ v: String) -> [Int] {
        Array(v.split(separator: ".").prefix(2).map { Int($0.prefix { $0.isNumber }) ?? 0 })
    }

    public static func minorChanged(from old: String, to new: String) -> Bool { minor(old) != minor(new) }
}

/// ONB-00c (23.11): онбординг на свіжій версії — картка в майстрі. Тиха перевірка на старті; знайшли новішу —
/// пропонуємо оновитись до першого кроку і продовжуємо з того ж місця після перезапуску (`onboarding.md`, `updates.md`).
public enum OnboardingUpdate {
    public enum Card: Equatable, Sendable {
        /// «Є Lebase X — налаштування краще пройти на ній» · «Оновити і продовжити» / «Продовжити на <поточна>».
        case offer(version: String)
        /// «Завантажую Lebase X…» · «11 з 18 МБ» · «Скасувати».
        case downloading(version: String, fraction: Double?)
        /// «Встановлюю і перезапускаю…».
        case installing(version: String)
        /// «Не вдалося завантажити оновлення» · «Ще раз» / «Продовжити на <поточна>».
        case failed(version: String)

        public var version: String {
            switch self { case .offer(let v), .downloading(let v, _), .installing(let v), .failed(let v): return v }
        }
        /// Поки людина не вибрала (лише пропозиція) — крок під карткою приглушений.
        public var blocksStep: Bool { if case .offer = self { return true }; return false }
    }

    /// `started` — людина натиснула «Оновити і продовжити» в майстрі; `failed` — після цього Sparkle повернув помилку;
    /// `declined` — «Продовжити на цій» (до кінця сесії майстра). Перевірка модулів ще йде — картки немає (чекаємо).
    public static func card(phase: UpdatePhase, started: Bool, failed: Bool, declined: Bool, lastVersion: String?) -> Card? {
        if declined { return nil }
        if started {
            switch phase {
            case .downloading(let v, let f): return .downloading(version: v, fraction: f)
            case .readyToRelaunch(let v), .installing(let v): return .installing(version: v)
            case .available(let v, _, _), .scheduled(let v, _): return failed ? .failed(version: v) : .downloading(version: v, fraction: nil)
            default: return failed ? lastVersion.map { .failed(version: $0) } : lastVersion.map { .downloading(version: $0, fraction: nil) }
            }
        }
        switch phase {
        case .available(let v, _, _), .scheduled(let v, _), .readyToRelaunch(let v): return .offer(version: v)
        default: return nil
        }
    }

    /// «11 з 18 МБ»; розміру не знаємо — nil.
    public static func progress(received: UInt64, expected: UInt64) -> String? {
        guard expected > 0 else { return nil }
        let mb = { (b: UInt64) in Int((Double(b) / 1_048_576).rounded()) }
        return "\(mb(min(received, expected))) з \(mb(expected)) МБ"
    }

    /// Рядок після перезапуску: «Lebase 0.9.4 — продовжуємо з «Джерел». Усе вибране на місці.»
    public static func resumedLine(version: String, step: String) -> String {
        "Lebase \(version) — продовжуємо з кроку «\(step)». Усе вибране на місці."
    }
}
