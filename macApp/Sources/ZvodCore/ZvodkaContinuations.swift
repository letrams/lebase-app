import Foundation

/// Продовження знахідок між зборами («в один збір треба було зробити 1, у другий — продовження 1,
/// а в підсумку нема логічного продовження»). Скіл (v9) пише нову знахідку з `continues` = id нерозібраної старої;
/// тут — що з цього випливає для аппки. Прогони — новіші першими, як `AppModel.zvodkaRuns`.
public enum ZvodkaContinuations {
    public struct Ref: Equatable, Hashable, Sendable {
        public let run: Int
        public let finding: String
        public init(run: Int, finding: String) { self.run = run; self.finding = finding }
    }

    /// Нерозібрані знахідки, які вже продовжено нерозібраною новішою: id старої → id найновішого продовження.
    /// Ланцюжок 1 → 2 → 3 дає 1 → 3 і 2 → 3. Продовження, яке вже вирішили, нічого не ховає — тоді стару закриває `decide`.
    public static func superseded(_ runs: [ZvodkaRun]) -> [String: String] {
        // Новіший прогін — першим; той самий id у кількох файлах — береться з найновішого.
        var byId: [String: ZvodkaFinding] = [:], order: [String] = []
        for r in runs { for f in r.findings where byId[f.id] == nil { byId[f.id] = f; order.append(f.id) } }
        let pending = order.compactMap { byId[$0] }.filter { $0.status == .proposed }
        let continued = Set(pending.compactMap(\.continues))
        var out: [String: String] = [:]
        // Кінці ланцюжків: нерозібране продовження, яке ніхто не продовжив далі; новіші — першими, тож при розгалуженні
        // стару знахідку забирає найновіше.
        for tip in pending where tip.continues != nil && !continued.contains(tip.id) {
            var seen: Set<String> = [tip.id]
            var cur = tip.continues
            while let c = cur, !seen.contains(c), let old = byId[c] {
                seen.insert(c)
                if old.status == .proposed, out[c] == nil { out[c] = tip.id }
                cur = old.continues
            }
        }
        return out
    }

    /// Людина вирішила продовження (`decided` — уже з новим статусом): які старі знахідки ланцюжка закрити тим самим
    /// статусом з `merged_into`. Лише ті, що ще `proposed`; цикл і відсутня в прогонах — зупинка.
    public static func decide(_ decided: ZvodkaFinding, in runs: [ZvodkaRun]) -> [Ref] {
        guard decided.status != .proposed else { return [] }
        var out: [Ref] = []
        var seen: Set<String> = [decided.id]
        var cur = decided.continues
        while let c = cur, !seen.contains(c) {
            seen.insert(c)
            guard let (ri, f) = locate(c, in: runs) else { break }
            if f.status == .proposed { out.append(Ref(run: ri, finding: c)) }
            cur = f.continues
        }
        return out
    }

    /// Стара знахідка після рішення по продовженню.
    public static func closing(_ old: ZvodkaFinding, as status: ZvodkaFinding.Status, into id: String) -> ZvodkaFinding {
        var f = old
        f.status = status
        f.merged_into = id
        return f
    }

    static func locate(_ id: String, in runs: [ZvodkaRun]) -> (Int, ZvodkaFinding)? {
        for (i, r) in runs.enumerated() { if let f = r.findings.first(where: { $0.id == id }) { return (i, f) } }
        return nil
    }
}
