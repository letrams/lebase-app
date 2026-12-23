import Foundation

// MAIN-41a — зображення в хвостах і нотатках (docs/specs/attachments.md).
/// Вкладення — файли в базі: `attachments/` (у git) або `<приватна зона>/attachments/`, якщо файл прийшов з приватної зони.
/// У md — звичайний відносний лінк: `![](attachments/2026-11-09-ipad-1.png)`, не зображення — `[звіт.pdf](attachments/…)`.
/// Тут — чисті рішення (куди, як назвати, чи влазить, як записати лінк і знайти його в тексті); копіювання файлів — в аппці.
public enum Attachments {
    /// Папка вкладень від кореня бази (і всередині приватної зони).
    public static let folder = "attachments"
    /// Більше — «Завеликий: N МБ, до 10 МБ · стиснути».
    public static let maxBytes = 10 * 1024 * 1024
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp"]

    public static func isImage(_ name: String) -> Bool {
        imageExtensions.contains((name as NSString).pathExtension.lowercased())
    }

    // MARK: Перевірка

    public enum Check: Equatable, Sendable {
        case ok
        /// «Завеликий: 38 МБ, до 10 МБ».
        case tooBig(bytes: Int)
        /// «Не зображення — прикріпити як файл?»
        case notImage
    }

    /// Помилки вставлення — червоним під мініатюрами, по одній на файл (MAIN-41a, макет «Борг 10.11 — вкладення»).
    public enum Failure: Equatable, Sendable {
        /// Файл прибрали до копії (мініатюра скріншота macOS) або його не прочитати.
        case vanished
        /// «стиснути» не вклалось у ліміт навіть на 1200 px.
        case compress
        /// Перетягнули чи вставили папку.
        case folder
        /// Інша помилка файлової системи — її текст.
        case other(String)

        public var text: String {
            switch self {
            case .vanished: return "Файл уже зник — встав ще раз"
            case .compress: return "Не вдалося стиснути до \(sizeLabel(maxBytes))"
            case .folder: return "Папку не прикріпити"
            case .other(let m): return m
            }
        }
    }

    /// Перед копією: чи джерело ще є і чи це файл; nil — можна копіювати.
    public static func sourceFailure(exists: Bool, isDirectory: Bool) -> Failure? {
        guard exists else { return .vanished }
        return isDirectory ? .folder : nil
    }

    /// Помилка копії → що показати: файл зник посеред копії — `.vanished`, інакше її текст.
    public static func failure(copyError error: Error) -> Failure {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain, [NSFileNoSuchFileError, NSFileReadNoSuchFileError].contains(ns.code) { return .vanished }
        if ns.domain == NSPOSIXErrorDomain, ns.code == Int(ENOENT) { return .vanished }
        return .other(error.localizedDescription)
    }

    /// Спершу — чи це зображення (не зображення лише за згодою, `asFile`), потім розмір.
    public static func check(name: String, bytes: Int, asFile: Bool = false) -> Check {
        if !asFile, !isImage(name) { return .notImage }
        return bytes > maxBytes ? .tooBig(bytes: bytes) : .ok
    }

    /// «38 МБ», «2,4 МБ», «640 КБ».
    public static func sizeLabel(_ bytes: Int) -> String {
        let mb = Double(bytes) / 1_048_576
        if mb >= 10 { return "\(Int(mb.rounded())) МБ" }
        if mb >= 1 { return String(format: "%.1f МБ", mb).replacingOccurrences(of: ".", with: ",") }
        return "\(max(1, Int((Double(bytes) / 1024).rounded()))) КБ"
    }

    // MARK: Куди

    /// Папка для вкладення від кореня бази. Файл з приватної зони (за шляхом у базі або за справжнім шляхом,
    /// якщо зона — симлінк) — у `<зона>/attachments`: він лишається приватним для пошуку,
    /// агента й git (зона типово в .gitignore). Решта (Finder, скріншот з /var/folders, буфер) — `attachments`.
    public static func folder(forSource source: URL?, root: URL, privatePaths: [String]) -> String {
        guard let source else { return folder }
        let src = source.standardizedFileURL.path
        let real = source.standardizedFileURL.resolvingSymlinksInPath().path
        for zone in PrivatePaths.resolve(privatePaths) {
            let z = root.appendingPathComponent(zone).standardizedFileURL
            let candidates = [z.path, z.resolvingSymlinksInPath().path]
            for c in candidates {
                let pre = PrivatePaths.fold(c) + "/"
                if PrivatePaths.fold(src).hasPrefix(pre) || PrivatePaths.fold(real).hasPrefix(pre) { return zone + "/" + folder }
            }
        }
        return folder
    }

    /// Шлях вкладення в приватній зоні — показуємо лише назву, без мініатюри (поза `PrivateGate`).
    public static func isPrivate(_ path: String, privatePaths: [String]) -> Bool {
        PrivatePaths.contains(path, in: PrivatePaths.resolve(privatePaths))
    }

    /// Тимчасовий файл, який macOS скоро прибере: мініатюра скріншота (`/var/folders/…/NSIRD_screencaptureui_…`),
    /// TemporaryItems. Такі копіюються одразу при вставленні (як і решта — але ці не можна відкладати навіть на мить).
    public static func isEphemeral(_ url: URL) -> Bool {
        let p = url.standardizedFileURL.path
        return p.hasPrefix("/var/folders/") || p.hasPrefix("/private/var/folders/") || p.contains("/NSIRD_screencaptureui")
            || p.contains("/TemporaryItems/")
    }

    // MARK: Ім'я

    /// Основа імені: з назви файлу, якщо вона щось каже («макет-лендингу.png» → «maket-lendynhu»), інакше з тексту
    /// задачі / нотатки (перші слова), інакше «znimok». Скріншоти («Screenshot 2026-…», «Знімок екрана …») — не кажуть.
    public static func hint(sourceName: String?, text: String) -> String {
        if let n = sourceName {
            let stem = (n as NSString).deletingPathExtension
            let low = stem.lowercased()
            let generic = ["screenshot", "screen shot", "знімок екрана", "знімок", "снимок экрана", "cleanshot", "image", "img_", "img-", "зображення"]
            if !stem.trimmed.isEmpty, !generic.contains(where: low.hasPrefix), stem.rangeOfCharacter(from: .letters) != nil {
                return Slug.make(stem, maxLength: 24)
            }
        }
        let words = text.replacingOccurrences(of: #"#\S+"#, with: "", options: .regularExpression)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).prefix(3).joined(separator: " ")
        let s = Slug.make(words, maxLength: 24)
        return words.isEmpty || s == "note" ? "znimok" : s
    }

    /// `2026-11-09-ipad-1.png`: дата, slug (КМУ-2010), номер — перший вільний у папці.
    public static func fileName(hint: String, ext: String, date: Date = Date(), taken: (String) -> Bool) -> String {
        let e = ext.isEmpty ? "png" : ext.lowercased()
        let base = "\(DateFormats.isoDay.string(from: date))-\(hint.isEmpty ? "znimok" : hint)"
        var n = 1
        while taken("\(base)-\(n).\(e)") { n += 1 }
        return "\(base)-\(n).\(e)"
    }

    // MARK: Лінки

    /// Лінк у md: зображення — `![](шлях)`, інший файл — `[назва](шлях)`. `path` — від кореня бази,
    /// `from` — папка документа, куди пишемо («» — tasks.md і треди, «inbox» — нотатка в inbox/).
    public static func link(_ path: String, from dir: String = "") -> String {
        let rel = relative(path, from: dir)
        let name = (path as NSString).lastPathComponent
        return isImage(path) ? "![](\(rel))" : "[\(name)](\(rel))"
    }

    /// Відносний шлях від папки `dir` до `path` (обидва від кореня бази): `attachments/x.png` з `inbox` → `../attachments/x.png`.
    public static func relative(_ path: String, from dir: String) -> String {
        let p = path.split(separator: "/").map(String.init)
        let d = dir.split(separator: "/").map(String.init)
        var common = 0
        while common < min(p.count - 1, d.count), p[common] == d[common] { common += 1 }
        let up = Array(repeating: "..", count: d.count - common)
        return (up + p[common...]).joined(separator: "/")
    }

    /// Текст задачі з лінками вкладень у кінці (перед джерелом піде вже `TasksEditor`): «Баг … ![](attachments/a.png)».
    public static func appending(_ paths: [String], to text: String, from dir: String = "") -> String {
        let links = paths.map { link($0, from: dir) }
        return ([text.trimmed] + links).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Вкладення, знайдене в тексті.
    public struct Ref: Hashable, Sendable {
        /// Як записано в md (відносно папки документа).
        public let target: String
        /// Від кореня бази.
        public let path: String
        public let isImage: Bool
        public var name: String { (path as NSString).lastPathComponent }
    }

    static let linkRE = NSRegularExpression(#"(!?)\[([^\]\n]*)\]\(([^)\s]+)\)"#)

    /// Зображення `![…](відносний шлях)` і лінки на файли в папці `attachments` — від папки документа `dir`.
    /// URL з схемою (https:, file:) і абсолютні шляхи — не вкладення.
    public static func refs(in text: String, from dir: String = "") -> [Ref] {
        matches(text).compactMap { m in ref(m, in: text, from: dir) }
    }

    /// Текст без лінків вкладень (для показу рядка задачі й коментарів): подвійні пробіли — один.
    public static func stripping(_ text: String, from dir: String = "") -> String {
        var out = text
        for m in matches(text).reversed() where ref(m, in: text, from: dir) != nil {
            out = (out as NSString).replacingCharacters(in: m.range, with: "")
        }
        guard out != text else { return text }
        // «текст; ![](a)» (нотатка, склеєна `singleLine`) → «текст», не «текст;».
        return out.replacingOccurrences(of: #"[ \t]{2,}"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " \t;,"))
    }

    /// Перенести текст з лінками в документ в іншій папці (нотатка з inbox/ → tasks.md чи projects/<код>/README.md):
    /// лінки вкладень переписуються від нової папки, решта тексту — як є.
    public static func rebase(_ text: String, from: String, to: String) -> String {
        var out = text
        for m in matches(text).reversed() {
            guard let r = ref(m, in: text, from: from) else { continue }
            let ns = text as NSString
            let bang = ns.substring(with: m.range(at: 1)), alt = ns.substring(with: m.range(at: 2))
            out = (out as NSString).replacingCharacters(in: m.range, with: "\(bang)[\(alt)](\(relative(r.path, from: to)))")
        }
        return out
    }

    private static func matches(_ text: String) -> [NSTextCheckingResult] {
        linkRE.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length))
    }

    private static func ref(_ m: NSTextCheckingResult, in text: String, from dir: String) -> Ref? {
        let ns = text as NSString
        let bang = ns.substring(with: m.range(at: 1)) == "!"
        let target = ns.substring(with: m.range(at: 3))
        guard !target.hasPrefix("/"), !target.contains(":"), !target.hasPrefix("#") else { return nil }
        let clean = target.removingPercentEncoding ?? target
        let path = BaseLinks.resolve(clean, from: dir)
        let inFolder = path.split(separator: "/").dropLast().contains(Substring(folder))
        guard bang ? isImage(path) || inFolder : inFolder else { return nil }
        return Ref(target: target, path: path, isImage: isImage(path))
    }
}

public extension TaskLineParts {
    /// Вкладення рядка задачі (і її коментарів) — шляхи від кореня бази, у порядку появи.
    static func attachments(in body: String) -> [Attachments.Ref] {
        var seen = Set<String>()
        return Attachments.refs(in: strippingThread(body)).filter { seen.insert($0.path).inserted }
    }
}

public extension TaskItem {
    /// MAIN-41a: зображення й файли з рядка (`![](attachments/…)`) — скрепка з кількістю і перша мініатюра.
    var attachments: [Attachments.Ref] { TaskLineParts.attachments(in: body) }
}
