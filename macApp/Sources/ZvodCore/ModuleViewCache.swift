import Foundation

/// Кеш живих WKWebView модулів (`docs/specs/modules.md`, «Кеш панелей і блоків»): чиста логіка — ключ, підпис сторінки,
/// черга LRU і «чи змінились дані модуля». Сам кеш з WKWebView — в аппці (`ModuleViewCache`).

/// Одна жива сторінка на модуль і зону: панель (`.tab`) або блок на «Сьогодні» (`.today`).
public struct ModuleViewKey: Hashable, Sendable, CustomStringConvertible {
    public let id: String
    public let zone: ModuleZone
    public init(id: String, zone: ModuleZone) { self.id = id; self.zone = zone }
    public var description: String { "\(id)/\(zone.rawValue)" }
}

/// Усе, від чого залежить завантажена сторінка. Інший підпис — сторінку з кешу викидаємо і вантажимо наново:
/// змінились файли модуля (сторінка, manifest.json), версія, папка (пробна версія / «Застосувати»), `lebase.css`,
/// правила мережі або сама база.
public struct ModuleViewSignature: Equatable, Sendable {
    public let root: String
    public let folder: String
    public let file: String
    public let version: Int
    public let page: FileStamp?
    public let manifest: FileStamp?
    public let css: Int
    public let network: String

    public init(root: String, folder: String, file: String, version: Int, page: FileStamp?, manifest: FileStamp?, css: Int, network: String) {
        self.root = root; self.folder = folder; self.file = file; self.version = version
        self.page = page; self.manifest = manifest; self.css = css; self.network = network
    }

    /// Підпис з диска: час зміни й розмір сторінки і manifest.json у папці модуля.
    public static func make(root: URL, folder: URL, file: String, version: Int, css: String, network: String) -> ModuleViewSignature {
        ModuleViewSignature(root: root.standardizedFileURL.path, folder: folder.standardizedFileURL.path, file: file, version: version,
                            page: FileStamp.of(folder.appendingPathComponent(file)),
                            manifest: FileStamp.of(folder.appendingPathComponent("manifest.json")),
                            css: Self.hash(css), network: network)
    }

    /// Стабільний між запусками хеш (FNV-1a): `String.hashValue` солиться на процес, а нам вистачить і в межах процесу,
    /// але так підпис зручно перевіряти в тестах.
    public static func hash(_ s: String) -> Int {
        var h: UInt64 = 0xcbf29ce484222325
        for b in s.utf8 { h ^= UInt64(b); h = h &* 0x100000001b3 }
        return Int(truncatingIfNeeded: h)
    }
}

/// Час зміни і розмір файлу.
public struct FileStamp: Equatable, Hashable, Sendable {
    public let modified: TimeInterval
    public let size: Int
    public init(modified: TimeInterval, size: Int) { self.modified = modified; self.size = size }

    public static func of(_ url: URL) -> FileStamp? {
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
              (a[.type] as? FileAttributeType) != .typeDirectory else { return nil }
        return FileStamp(modified: (a[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0,
                         size: (a[.size] as? NSNumber)?.intValue ?? 0)
    }
}

/// Порядок використання для LRU: останній — щойно показаний. `evict` віддає найстаріші ключі понад місткість,
/// крім тих, що зараз на екрані (`busy`) — їх не викидаємо.
public struct LRUOrder<Key: Hashable>: Equatable {
    public private(set) var keys: [Key] = []
    public init() {}

    public mutating func touch(_ k: Key) {
        keys.removeAll { $0 == k }
        keys.append(k)
    }

    public mutating func remove(_ k: Key) { keys.removeAll { $0 == k } }

    public mutating func evict(capacity: Int, busy: Set<Key> = []) -> [Key] {
        var out: [Key] = []
        var extra = keys.count - capacity
        for k in keys where extra > 0 && !busy.contains(k) {
            out.append(k); extra -= 1
        }
        keys.removeAll { out.contains($0) }
        return out
    }
}

/// Знімок даних, які бачить модуль: файли бази, що проходять `ModuleAPI.allowed` для його `reads` + `writes`
/// (приватне і .git — ніколи), з часом зміни і розміром. Різниця двох знімків — які файли змінились.
public struct ModuleDataStamp: Equatable, Sendable {
    public private(set) var files: [String: FileStamp]
    /// Обхід зупинився на `limit` записах (шаблон на пів бази): порівнюємо те, що встигли переглянути.
    public private(set) var truncated: Bool

    public init(files: [String: FileStamp] = [:], truncated: Bool = false) { self.files = files; self.truncated = truncated }

    /// Папка, з якої починати обхід для шаблону: літеральна частина до першого сегмента з `*`/`?`
    /// («data/english/*.json» → «data/english», «**/*.md» → «»); шаблон без масок — сам файл.
    public static func scanRoot(_ pattern: String) -> (dir: String, exact: Bool) {
        let p = pattern.hasPrefix("./") ? String(pattern.dropFirst(2)) : pattern
        let parts = p.split(separator: "/", omittingEmptySubsequences: true)
        var lit: [Substring] = []
        for s in parts {
            if s.contains("*") || s.contains("?") { return (lit.joined(separator: "/"), false) }
            lit.append(s)
        }
        return (lit.joined(separator: "/"), true)
    }

    public static func scan(lebase: URL, patterns: [String], limit: Int = 20_000) -> ModuleDataStamp {
        var files: [String: FileStamp] = [:]
        var seen = 0
        var truncated = false
        let fm = FileManager.default
        var roots: [String] = []
        for p in patterns {
            let r = scanRoot(p)
            if r.exact {
                if ModuleAPI.allowed(r.dir, patterns: patterns), let st = FileStamp.of(lebase.appendingPathComponent(r.dir)) { files[r.dir] = st; continue }
                // «data/english» без маски — це може бути й папка: обходимо її.
            }
            roots.append(r.dir)
        }
        // Не обходити ту саму гілку двічі: «data» вже покриває «data/english».
        let uniq = Set(roots).filter { r in !roots.contains { o in o != r && (o.isEmpty || r.hasPrefix(o + "/")) } }
        outer: for r in uniq.sorted() {
            let base = r.isEmpty ? lebase : lebase.appendingPathComponent(r)
            // Рядкове API віддає шляхи вже відносно `base` і атрибути без зайвого stat.
            guard let en = fm.enumerator(atPath: base.path) else { continue }
            while let name = en.nextObject() as? String {
                seen += 1
                if seen > limit { truncated = true; break outer }
                let rel = r.isEmpty ? name : r + "/" + name
                let a = en.fileAttributes ?? [:]
                let type = a[.type] as? FileAttributeType
                if type == .typeSymbolicLink { continue }
                if type == .typeDirectory {
                    if (name as NSString).lastPathComponent == ".git" || BaseIndex.isPrivate(rel) { en.skipDescendants() }
                    continue
                }
                guard ModuleAPI.allowed(rel, patterns: patterns) else { continue }
                files[rel] = FileStamp(modified: (a[.modificationDate] as? Date)?.timeIntervalSinceReferenceDate ?? 0,
                                       size: (a[.size] as? NSNumber)?.intValue ?? 0)
            }
        }
        return ModuleDataStamp(files: files, truncated: truncated)
    }

    /// Шляхи (відносно бази), що зʼявились, зникли або змінились з `old`; сортовано.
    public func changed(since old: ModuleDataStamp) -> [String] {
        var out: [String] = []
        for (k, v) in files where old.files[k] != v { out.append(k) }
        for k in old.files.keys where files[k] == nil { out.append(k) }
        return out.sorted()
    }

    /// Модуль сам записав файл — оновити лише цей запис, щоб власний запис не вважався чужою зміною.
    public mutating func note(_ path: String, stamp: FileStamp?) {
        files[path] = stamp
    }
}

/// Що робити з живою сторінкою, коли дані модуля змінились.
public enum ModuleViewRefresh: Equatable, Sendable {
    /// Нічого не змінилось.
    case none
    /// Сторінка підписана на `lebase.on('change')` — шлемо їй змінені шляхи, вона перечитає сама.
    case notify([String])
    /// Не підписана і зараз схована — перевантажити, коли покажемо знову.
    case reloadOnShow
    /// Не підписана і зараз на екрані — лишаємо як є (як без кешу), перевантажимо при наступному показі.
    case staleOnScreen

    public static func decide(changed: [String], followsChanges: Bool, onScreen: Bool) -> ModuleViewRefresh {
        guard !changed.isEmpty else { return .none }
        if followsChanges { return .notify(changed) }
        return onScreen ? .staleOnScreen : .reloadOnShow
    }
}
