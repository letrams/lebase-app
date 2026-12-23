import Foundation
import ZvodCore

/// Останні ліміти підписки Claude на профіль (`ClaudeUsage` з `rate_limit_event` у `.lebase/runs/*.jsonl`)
/// і витрати через API-ключ цього місяця (OUT-02b «цей місяць · $84.10»).
/// Перечитується щоразу, як відкривається меню menu bar (там і показується); читання — не на головному потоці.
@MainActor
final class ClaudeUsageState: ObservableObject {
    static let shared = ClaudeUsageState()
    @Published private(set) var items: [ClaudeUsage] = []
    /// Сума `costUSD` ходів через ключ за цей місяць; nil — ще не рахували.
    @Published private(set) var spentThisMonth: Double?
    private var loading = false
    /// Завершені записи не змінюються — не читати їх щоразу (ім'я файла → запис).
    nonisolated(unsafe) private static var monthCache: [String: AgentRunRecord] = [:]

    func refresh(lebase: URL, apiKey: Bool = false) {
        guard !loading else { return }
        loading = true
        Task.detached(priority: .utility) {
            let found = ClaudeUsage.latest(lebase: lebase)
            let month = apiKey ? Self.monthSpend(lebase: lebase) : nil
            await MainActor.run {
                let s = ClaudeUsageState.shared
                s.loading = false
                if s.items != found { s.items = found }
                if let month, s.spentThisMonth != month { s.spentThisMonth = month }
            }
        }
    }

    /// Що показати зараз: лише підписка (не API-ключ), свіжі дані.
    func visible(usesApiKey: Bool, now: Date = Date()) -> [ClaudeUsage] {
        usesApiKey ? [] : items.filter { $0.isFresh(now: now) }
    }

    /// Записи запусків цього місяця (за префіксом імені) → сума через ключ. Лише з `refresh` (один потік за раз).
    nonisolated private static func monthSpend(lebase: URL, now: Date = Date()) -> Double {
        let dir = AgentRuns.dir(lebase: lebase)
        let prefix = AgentBudget.monthPrefix(now)
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [])
            .filter { $0.hasPrefix(prefix) && $0.hasSuffix(".jsonl") }
        var records: [AgentRunRecord] = []
        for name in names {
            if let r = monthCache[name] { records.append(r); continue }
            guard let r = AgentRuns.load(url: dir.appendingPathComponent(name)) else { continue }
            if r.endedAt != nil { monthCache[name] = r }
            records.append(r)
        }
        return AgentBudget.spentThisMonth(records, now: now)
    }
}

extension AgentRunner {
    /// Пауза через ліміт підписки Claude (OUT-02b: рядок стану меню «На паузі до 15:00 — ліміт 5 год»).
    var isUsagePause: Bool { if case .usage? = limit { return true } else { return false } }
}
