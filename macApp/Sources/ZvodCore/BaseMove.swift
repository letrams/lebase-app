import Foundation

/// SET-05a (2), 20.11: перенос бази між дисками — копіювання по файлу з прогресом «840 з 1 240 файлів» і «Скасувати»
/// (копія прибирається, база лишається на місці). На тому самому диску — `moveItem`, миттєво, без смужки.
public enum BaseMove {
    /// Обидві папки на одному томі (для цілі, якої ще немає, — її батьківська папка).
    public static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        func vol(_ u: URL) -> NSObject? {
            var cur = u
            while !FileManager.default.fileExists(atPath: cur.path), cur.pathComponents.count > 1 { cur.deleteLastPathComponent() }
            return (try? cur.resourceValues(forKeys: [.volumeIdentifierKey]))?.volumeIdentifier as? NSObject
        }
        guard let x = vol(a), let y = vol(b) else { return true }
        return x.isEqual(y)
    }

    /// Усі файли бази (з прихованими, без обходу симлінків — вони копіюються як посилання), відносні шляхи.
    public static func files(in root: URL) -> [String] {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: []) else { return [] }
        var out: [String] = []
        let base = root.standardizedFileURL.path
        for case let u as URL in e {
            let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            if v?.isSymbolicLink == true { e.skipDescendants(); out.append(String(u.standardizedFileURL.path.dropFirst(base.count + 1))); continue }
            if v?.isDirectory == true { continue }
            out.append(String(u.standardizedFileURL.path.dropFirst(base.count + 1)))
        }
        return out
    }

    /// Скопіювати `from` у `to` (якої ще немає) по файлу. `progress(done, total)` повертає false — скасувати:
    /// недокопійоване прибирається, повертається false. true — усе скопійовано (оригінал не чіпаємо — це робить виклик).
    public static func copy(from: URL, to: URL, progress: (Int, Int) -> Bool) throws -> Bool {
        let fm = FileManager.default
        let list = files(in: from)
        try fm.createDirectory(at: to, withIntermediateDirectories: true)
        for (i, rel) in list.enumerated() {
            guard progress(i, list.count) else { try? fm.removeItem(at: to); return false }
            let src = from.appendingPathComponent(rel), dst = to.appendingPathComponent(rel)
            try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: src, to: dst)
        }
        _ = progress(list.count, list.count)
        return true
    }
}
