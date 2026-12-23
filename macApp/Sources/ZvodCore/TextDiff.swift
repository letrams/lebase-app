import Foundation

/// Построчна різниця двох текстів для «Показати зміни» / «Порівняти» (SET-04d): рядки `+` / `-` / ` `, довгі незмінні
/// шматки згорнуто в `@@ … N рядків без змін`. Лічильники — для «SKILL.md +6 −1».
public struct TextDiff: Equatable, Sendable {
    public let text: String
    public let added: Int
    public let removed: Int
    public var isEmpty: Bool { added == 0 && removed == 0 }
    public var stat: String { "+\(added) −\(removed)" }

    public static func make(old: String, new: String, context: Int = 2) -> TextDiff {
        let a = old.components(separatedBy: "\n"), b = new.components(separatedBy: "\n")
        let diff = b.difference(from: a)
        var removedAt = Set<Int>(), insertedAt = Set<Int>()
        for c in diff {
            switch c {
            case .remove(let o, _, _): removedAt.insert(o)
            case .insert(let o, _, _): insertedAt.insert(o)
            }
        }
        // Злиття: йдемо по обох масивах, як у unified diff.
        var rows: [(Character, String)] = []
        var i = 0, j = 0
        while i < a.count || j < b.count {
            if i < a.count, removedAt.contains(i) { rows.append(("-", a[i])); i += 1; continue }
            if j < b.count, insertedAt.contains(j) { rows.append(("+", b[j])); j += 1; continue }
            if i < a.count, j < b.count { rows.append((" ", a[i])); i += 1; j += 1; continue }
            if i < a.count { rows.append((" ", a[i])); i += 1 } else if j < b.count { rows.append((" ", b[j])); j += 1 }
        }
        let changed = rows.indices.filter { rows[$0].0 != " " }
        var keep = Set<Int>()
        for k in changed { for d in -context...context where rows.indices.contains(k + d) { keep.insert(k + d) } }
        var out: [String] = [], skipped = 0
        for (n, r) in rows.enumerated() {
            if keep.contains(n) {
                if skipped > 0 { out.append("@@ … \(skipped) без змін"); skipped = 0 }
                out.append(String(r.0) + r.1)
            } else { skipped += 1 }
        }
        if skipped > 0, !out.isEmpty { out.append("@@ … \(skipped) без змін") }
        return TextDiff(text: out.joined(separator: "\n"), added: insertedAt.count, removed: removedAt.count)
    }
}
