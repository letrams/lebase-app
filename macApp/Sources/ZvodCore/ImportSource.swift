import Foundation

/// ONB-06g «Що ще перенести» (`onboarding-base.md`, питання 2; 23.11): звідки імпорт, як отримати експорт, що в чипі.
/// Той самий набір — крок «База» онбордингу, Налаштування → База → «Імпорт…» і пункт першого тижня після «нагадати».
public enum ImportKind: String, CaseIterable, Codable, Sendable {
    case googleTasks = "google-tasks", keep, notion, folder

    /// Назва в чипі й заголовку поповера.
    public var title: String {
        switch self {
        case .googleTasks: return "Google Tasks"
        case .keep: return "Google Keep"
        case .notion: return "Notion"
        case .folder: return "Папка"
        }
    }

    /// Кнопка «+ …».
    public var addTitle: String {
        switch self {
        case .googleTasks: return "+ Google Tasks"
        case .keep: return "+ Google Keep"
        case .notion: return "+ Notion export"
        case .folder: return "+ Ще папка…"
        }
    }

    /// Папка — одразу вибір, без поповера.
    public var needsExport: Bool { self != .folder }

    /// 2–3 кроки «як отримати експорт».
    public var steps: [String] {
        switch self {
        case .googleTasks: return ["takeout.google.com — «Зняти всі», лишити лише Tasks.",
                                   "Формат zip, «Надіслати посилання електронною поштою».",
                                   "Архів приходить від кількох хвилин до доби — завантаж і вибери його тут."]
        case .keep: return ["takeout.google.com — «Зняти всі», лишити лише Keep.",
                            "Формат zip, «Надіслати посилання електронною поштою».",
                            "Архів приходить від кількох хвилин до доби — завантаж і вибери його тут."]
        case .notion: return ["Notion → Settings → Workspace → «Export all workspace content».",
                              "Формат «Markdown & CSV», з підсторінками.",
                              "Notion надішле zip на пошту — вибери його тут."]
        case .folder: return []
        }
    }

    public var openTitle: String? {
        switch self { case .googleTasks, .keep: return "Відкрити Takeout"; case .notion: return "Відкрити Notion"; case .folder: return nil }
    }

    public var openURL: URL? {
        switch self {
        case .googleTasks, .keep: return URL(string: "https://takeout.google.com")
        case .notion: return URL(string: "https://www.notion.so")
        case .folder: return nil
        }
    }

    public var pickTitle: String { self == .notion ? "Вибрати zip…" : self == .folder ? "Вибрати папку…" : "Вибрати архів…" }

    /// Підпис системного вибору файла.
    public var panelMessage: String {
        switch self {
        case .googleTasks: return "Google Takeout → Tasks: zip або розпакована папка"
        case .keep: return "Google Takeout → Keep: zip або розпакована папка"
        case .notion: return "Notion → Export → Markdown & CSV: zip"
        case .folder: return "Папка з нотатками — скопіюю її файли в базу"
        }
    }

    /// MAIN-01g: «Архів Google Takeout прийшов?» / «Експорт Notion прийшов?».
    public var archiveQuestion: String {
        switch self {
        case .googleTasks, .keep: return "Архів Google Takeout прийшов?"
        case .notion: return "Експорт Notion прийшов?"
        case .folder: return "Папка з нотатками готова?"
        }
    }

    /// Пункт першого тижня після «Ще не маю — нагадати».
    public var reminderTitle: String {
        switch self {
        case .googleTasks: return "Перенести з Google Tasks — архів Takeout прийшов?"
        case .keep: return "Перенести з Google Keep — архів Takeout прийшов?"
        case .notion: return "Перенести з Notion — експорт прийшов?"
        case .folder: return "Перенести папку з нотатками"
        }
    }

    /// «214 нотаток», «38 файлів», «12 задач».
    public func countLabel(_ n: Int) -> String {
        switch self {
        case .googleTasks: return "\(n) \(Plural.uk(n, "задача", "задачі", "задач"))"
        case .keep: return "\(n) \(Plural.uk(n, "нотатка", "нотатки", "нотаток"))"
        case .notion: return "\(n) \(Plural.uk(n, "сторінка", "сторінки", "сторінок"))"
        case .folder: return "\(n) \(Plural.uk(n, "файл", "файли", "файлів"))"
        }
    }

    /// Назва в чипі: «Google Keep» або «Папка F».
    public func chipTitle(path: String) -> String {
        self == .folder ? "Папка " + (path as NSString).lastPathComponent : title
    }

    /// Підпис під кнопками.
    public static let caption = "Копіюю — оригінали не чіпаю. Агент розкладе задачі в Хвости, нотатки — по сферах, з позначкою «імпорт»."
    /// Без агента кнопки неактивні, замість підпису.
    public static let noAgent = "Імпорт робить агент — підключи його на кроці «Агент»."
}

extension ImportCount {
    /// Скільки всередині експорту — для чипа; nil — не вдалось порахувати (чип лише з назвою).
    /// Keep — нотатки (`*.json` Takeout), Tasks — задачі (`"tasks#task"` у Tasks.json), Notion — сторінки (`*.md`),
    /// папка — файли нотаток. Zip читається без розпакування (`unzip -Z1` / `unzip -p`).
    public static func count(at path: String, kind: ImportKind) -> Int? {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: path, isDirectory: &isDir) else { return nil }
        if kind == .folder { return notes(at: path) }
        let zip = !isDir.boolValue && path.lowercased().hasSuffix(".zip")
        switch kind {
        case .googleTasks:
            var text = ""
            if zip {
                text = (try? Shell.run(["/usr/bin/unzip", "-p", path, "*Tasks*.json", "*tasks*.json"]))?.stdout ?? ""
            } else if isDir.boolValue {
                for f in files(path) where f.lastPathComponent.lowercased().contains("tasks") && f.pathExtension.lowercased() == "json" {
                    text += (try? String(contentsOf: f, encoding: .utf8)) ?? ""
                }
            } else {
                text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            }
            let n = text.components(separatedBy: "\"tasks#task\"").count - 1
            return n > 0 ? n : nil
        case .keep, .notion:
            let ext = kind == .keep ? "json" : "md"
            let names: [String] = zip
                ? ((try? Shell.run(["/usr/bin/unzip", "-Z1", path]))?.stdout.split(separator: "\n").map(String.init) ?? [])
                : isDir.boolValue ? files(path).map(\.path) : [path]
            let all = names.filter { ($0 as NSString).pathExtension.lowercased() == ext && !$0.hasSuffix("/") }
            // Takeout з кількома сервісами: для Keep — лише файли в папці Keep/, якщо вона є.
            let inKeep = kind == .keep ? all.filter { $0.hasPrefix("Keep/") || $0.contains("/Keep/") } : []
            let n = inKeep.isEmpty ? all.count : inKeep.count
            return n > 0 ? n : nil
        case .folder:
            return nil
        }
    }

    private static func files(_ path: String, limit: Int = 20000) -> [URL] {
        guard let e = FileManager.default.enumerator(at: URL(fileURLWithPath: path), includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { return [] }
        var out: [URL] = []
        for case let u as URL in e { out.append(u); if out.count >= limit { break } }
        return out
    }
}
