import Foundation

/// Що робити з кліком на посилання в Markdown (`LinkRouter`): md і веб — як раніше, а файл, що запускається,
/// з бази не відкривається ніколи (лише показати у Finder), чужа схема чи незнайомий файл — після підтвердження (ST-22a, ST-22b).
/// Нотатки в базі пишуть агент, Збір (Slack, пошта), модулі й імпорт — посилання в них не обовʼязково від людини.
public enum LinkOpenPolicy {
    public enum Action: Equatable {
        /// Віддати системі без питань: веб, пошта, свої `lebase://` (їх фільтрує `URLRoutePolicy`).
        case system
        /// md — у перегляді аппки.
        case markdown
        /// Відкрити програмою за замовчуванням без питань — документ, що сам нічого не запускає.
        case open
        /// Показати у Finder, не відкриваючи: папка або файл, що запускається.
        case reveal(runnable: Bool)
        /// Спитати: інша програма за схемою або незнайомий файл / файл поза базою.
        case askScheme(String)
        case askFile
        case missing
    }

    static let quietSchemes: Set<String> = ["http", "https", "mailto", "lebase", "zvod"]

    /// Розширення, що запускають код (або ведуть на нього) — ніколи не відкриваємо з кліку.
    static let runnable: Set<String> = [
        "app", "command", "tool", "sh", "bash", "zsh", "csh", "ksh", "fish", "py", "rb", "pl", "php", "js", "mjs", "jxa",
        "scpt", "scptd", "applescript", "workflow", "action", "terminal", "pkg", "mpkg", "dmg", "jar", "exe", "bin", "run",
        "webloc", "inetloc", "fileloc", "url", "prefpane", "saver", "plugin", "kext", "mobileconfig", "shortcut", "osax",
        "dylib", "so", "service", "xpc", "lnk",
    ]

    /// Документи, які відкриваємо одразу (з бази): зображення, PDF, текст, таблиці, медіа, офіс без макросів.
    static let quietFiles: Set<String> = [
        "png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tiff", "tif", "bmp", "pdf", "txt", "csv", "tsv", "log",
        "json", "yaml", "yml", "mov", "mp4", "m4v", "m4a", "mp3", "wav", "aac", "docx", "xlsx", "pptx", "pages", "numbers",
        "key", "rtf", "odt", "ods",
    ]

    /// `exists`/`isDirectory`/`executable` — з диска; `insideBase` — ціль після нормалізації в межах кореня бази;
    /// `trusted` — схеми з «Більше не питати» (ST-22b); небезпечним довіра не діє, навіть якщо потрапили в список.
    public static func decide(scheme: String?, ext: String, exists: Bool, isDirectory: Bool, executable: Bool,
                              insideBase: Bool, trusted: Set<String> = []) -> Action {
        if let s = scheme?.lowercased(), s != "file" {
            if quietSchemes.contains(s) { return .system }
            return trusted.contains(s) && canTrust(s) ? .system : .askScheme(s)
        }
        guard exists else { return .missing }
        let e = ext.lowercased()
        if isDirectory { return .reveal(runnable: runnable.contains(e)) }   // `.app` — теж папка
        if runnable.contains(e) || executable { return .reveal(runnable: true) }
        if e == "md" { return .markdown }
        return insideBase && quietFiles.contains(e) ? .open : .askFile
    }

    // MARK: - Довіра схемі (ST-22b, рішення 18.11: «більше не питати» — так, крім небезпечних)

    /// Ключ UserDefaults: схеми, які людина відкриває без питань (список рядків без «:»).
    public static let trustDefaultsKey = "linkTrustedSchemes"

    /// Схеми, що підключаються від твого імені, керують системою або запускають команди, — завжди з питанням.
    /// `x-apple.*` — префіксом (Системні параметри, Довідка, Finder…).
    static let alwaysAskSchemes: Set<String> = [
        "ssh", "sftp", "telnet", "terminal", "x-man-page", "shortcuts", "workflow", "applescript", "javascript",
        "vnc", "smb", "afp", "file", "data",
    ]
    static let connectSchemes: Set<String> = ["ssh", "sftp", "telnet"]

    /// Чи можна запамʼятати «Більше не питати» для схеми: лише коректна схема, не тиха і не з небезпечних.
    public static func canTrust(_ scheme: String) -> Bool {
        let s = scheme.lowercased()
        guard let first = s.unicodeScalars.first, ("a"..."z").contains(first),
              s.unicodeScalars.allSatisfy({ ("a"..."z").contains($0) || ("0"..."9").contains($0) || "+-.".unicodeScalars.contains($0) })
        else { return false }
        if quietSchemes.contains(s) || alwaysAskSchemes.contains(s) || s.hasPrefix("x-apple") { return false }
        return true
    }

    /// Список довіри з UserDefaults: нижній регістр без «:», лише ті, яким можна довіряти, без повторів, за абеткою.
    public static func trusted(_ stored: [String]) -> [String] {
        Array(Set(stored.map { $0.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ":", with: "") }
            .filter(canTrust))).sorted()
    }

    /// Додати схему після «Відкрити» з галочкою; небезпечну — ні.
    public static func trusting(_ scheme: String, in stored: [String]) -> [String] {
        canTrust(scheme) ? trusted(stored + [scheme]) : trusted(stored)
    }

    public static func forgetting(_ scheme: String, in stored: [String]) -> [String] {
        trusted(stored).filter { $0 != scheme.lowercased() }
    }

    // MARK: - Тексти (ST-22b)

    /// «у <Програма>» — місцевий відмінок для системних програм з українськими назвами; інші — як є.
    public static func inApp(_ app: String?) -> String {
        guard let app, !app.isEmpty else { return "в іншій програмі" }
        let loc: [String: String] = [
            "Термінал": "Терміналі", "Календар": "Календарі", "Пошта": "Пошті", "Нотатки": "Нотатках",
            "Нагадування": "Нагадуваннях", "Карти": "Картах", "Книги": "Книгах", "Музика": "Музиці",
            "Повідомлення": "Повідомленнях", "Контакти": "Контактах", "Системні параметри": "Системних параметрах",
            "Попередній перегляд": "Попередньому перегляді", "Швидкі команди": "Швидких командах", "Довідка": "Довідці",
            "Фото": "Фото", "Подкасти": "Подкастах",
        ]
        return "у " + (loc[app] ?? app)
    }

    /// Безпечна схема з відомою програмою — «Відкрити у Visual Studio Code?»; небезпечна чи без програми — зі схемою.
    public static func schemeTitle(_ scheme: String, app: String?) -> String {
        if let app, !app.isEmpty, canTrust(scheme) { return "Відкрити \(inApp(app))?" }
        return "Відкрити «\(scheme):» \(inApp(app))?"
    }
    public static func schemeMessage(_ scheme: String) -> String {
        if connectSchemes.contains(scheme.lowercased()) { return "Таке посилання підключається до сервера від твого імені." }
        return "Посилання «\(scheme):» передає дію іншій програмі. Посилання в нотатках могли прийти зі Збору, від агента чи модуля — відкривай, лише якщо знаєш, звідки воно."
    }
    public static func fileTitle(_ name: String, app: String?) -> String { "Відкрити «\(name)» \(inApp(app))?" }
    /// Незнайомий тип у базі — текст дошки; файл поза базою — загальний.
    public static func fileMessage(insideBase: Bool) -> String {
        insideBase ? "Незнайомий тип файлу — відкриється програмою за замовчуванням."
                   : "Файл поза базою — відкриється програмою за замовчуванням. Відкривай, лише якщо знаєш, звідки він."
    }
    public static func trustOption(_ scheme: String) -> String { "Більше не питати для \(scheme):" }
    public static let trustHint = "зняти — Налаштування → Загальне → Приватність"
    public static let alwaysAskNote = "ssh:, x-apple.*, terminal: і файли, що запускаються, — завжди з питанням."
    public static let trustEmpty = "Lebase питає щоразу."
    public static func revealToast(_ name: String) -> String { "Показав «\(name)» у Finder — такий файл запускає програму, тому не відкриваю" }
    /// Клік з menu bar чи «біля камери», вікна нема: тост з «Відкрити вікно» → вікно й одразу аркуш (ST-22b).
    public static let noWindowToast = "Посилання з панелі над вікном — підтвердь у вікні Lebase"
    public static let noWindowAction = "Відкрити вікно"
}
