import Foundation

/// Розібраний вміст файлу, поки файл не змінився (mtime + розмір). Для списків, що перечитуються на кожну подію
/// FSEvents (`AppModel.reload` на головному потоці): треди, міти — розбір усіх файлів щоразу коштував десятки мс.
/// Лише для чистих розборів `текст → значення`; запис і редагування читають файл напряму.
final class FileCache<Value>: @unchecked Sendable {
    private struct Entry { let mtime: Date; let size: Int; let value: Value? }
    private var items: [String: Entry] = [:]
    private let lock = NSLock()

    /// `parse` викликається лише коли файлу немає в кеші або він змінився; nil (не прочитався / не розібрався) теж кешується.
    func value(_ url: URL, parse: (String) -> Value?) -> Value? {
        let path = url.path
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              let mtime = attrs[.modificationDate] as? Date, let size = (attrs[.size] as? NSNumber)?.intValue else {
            lock.withLock { items[path] = nil }
            return nil
        }
        if let e = lock.withLock({ items[path] }), e.mtime == mtime, e.size == size { return e.value }
        let v = (try? String(contentsOf: url, encoding: .utf8)).flatMap(parse)
        lock.withLock { items[path] = Entry(mtime: mtime, size: size, value: v) }
        return v
    }

    /// Прибрати записи файлів, яких більше немає в списку (видалені треди / міти не тримаються в пам'яті).
    func keep(only paths: Set<String>, under dir: URL) {
        let prefix = dir.path + "/"
        lock.withLock { items = items.filter { !$0.key.hasPrefix(prefix) || paths.contains($0.key) } }
    }
}
