import Foundation

/// ⌘K: збіг запиту з назвою команди / файлу / задачі. Кожне слово запиту має бути в тексті (без регістру й апострофів);
/// початок слова важить більше, ніж середина. 0 — не підходить.
public enum PaletteMatch {
    public static func score(_ query: String, _ text: String) -> Int {
        let q = normalize(query).split(separator: " ")
        guard !q.isEmpty else { return 1 }
        let t = normalize(text)
        let words = t.split(separator: " ")
        var total = 0
        for part in q {
            guard let r = t.range(of: part) else { return 0 }
            if r.lowerBound == t.startIndex { total += 30 }
            else if words.contains(where: { $0.hasPrefix(part) }) { total += 20 }
            else { total += 8 }
        }
        return total - min(t.count, 120) / 20
    }

    static func normalize(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "ʼ", with: "").replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
            .replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: "-", with: " ")
    }
}
