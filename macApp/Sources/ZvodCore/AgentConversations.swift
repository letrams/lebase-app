import Foundation

/// Розмова з агентом (дизайн v2, «Агент — розмови замість запусків»): одна сесія claude, кожне моє повідомлення — хід
/// (окремий запуск з `--resume`). Розмови не зберігаються окремо — збираються з `.lebase/runs/*.jsonl`:
/// - тред (`AgentJobKind.thread`) — розмова = тред, за `threadId`;
/// - усі `/zvodka` — одна розмова «Зводки», кожен прогін — хід;
/// - `reply(sessionId:)` чіпляється до розмови, де вже була ця сесія (і приносить свою, якщо CLI видав нову);
/// - «Новий модуль» (`moduleCreate`) — ходи однієї сесії `--resume` = одна розмова, не по розмові на хід;
/// - «Зміна модуля» (`moduleChange`) — усі зміни одного модуля = одна розмова (як тред модуля);
/// - решта (завдання, inbox, порядок хвостів) починає нову розмову.
public struct AgentConversation: Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    /// Ходи від старого до нового.
    public var runs: [AgentRunRecord]
    public var threadId: String?
    public var isZvodka: Bool

    public var last: AgentRunRecord? { runs.last }
    public var updatedAt: Date { runs.last.map { $0.endedAt ?? $0.startedAt } ?? .distantPast }
    /// Сесія для наступного ходу: остання відома.
    public var session: String? { runs.last(where: { $0.sessionId != nil })?.sessionId }
    public var cost: Double { runs.compactMap(\.costUSD).reduce(0, +) }
    public var isRunning: Bool { runs.contains { $0.status == .running } }
    public var asks: Bool { runs.last?.status == .question }
    /// Змінені файли за всю розмову, без повторів, у порядку появи.
    public var changedFiles: [String] {
        var seen: [String] = []
        for f in runs.flatMap(\.changedFiles) where !seen.contains(f) { seen.append(f) }
        return seen
    }

    /// Куди вести з вкладки «Агент»: розмову модуля продовжують на її екрані, а не в загальному чаті
    ///.
    public enum Route: Equatable, Sendable {
        case chat
        /// Розмова «Новий модуль» (`ModuleCreatePage`).
        case moduleCreate
        /// Тред модуля у його вкладці («✎ Змінити»).
        case moduleChange(String)
    }

    public var route: Route {
        switch runs.first?.kind {
        case .moduleCreate?: return .moduleCreate
        case .moduleChange(let id, _, _)?: return .moduleChange(id)
        default: return .chat
        }
    }

    /// Увесь текст розмови для «Копіювати все»: «ти · 09.11 15:29» / «агент · 15:30» і текст ходу.
    public func plainText(timeZone: TimeZone = .current) -> String {
        AgentConversations.plainText(title: title, runs: runs, timeZone: timeZone)
    }
}

extension AgentConversations {
    /// Текст ходів по порядку (`runs` — від старого до нового): і розмова вкладки «Агент», і «Новий модуль».
    public static func plainText(title: String?, runs: [AgentRunRecord], timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA"); f.timeZone = timeZone; f.dateFormat = "dd.MM HH:mm"
        var out: [String] = title.map { [$0] } ?? []
        for r in runs {
            out.append("ти · \(f.string(from: r.startedAt))\n\(AgentConversations.myText(r.kind).trimmingCharacters(in: .whitespacesAndNewlines))")
            let reply = (r.resultText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            switch r.status {
            case .running: out.append("агент · працює…")
            case .error, .stopped:
                out.append("агент · \(f.string(from: r.endedAt ?? r.startedAt)) · \(r.status.title)\n\(reply)".trimmingCharacters(in: .whitespacesAndNewlines))
            default:
                out.append("агент · \(f.string(from: r.endedAt ?? r.startedAt))\n\(reply)".trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return out.joined(separator: "\n\n")
    }
}

public enum AgentConversations {
    public static let zvodkaId = "zvodka"

    /// `records` — у будь-якому порядку; результат — найсвіжіші розмови зверху.
    public static func group(_ records: [AgentRunRecord]) -> [AgentConversation] {
        var convs: [AgentConversation] = []
        var bySession: [String: Int] = [:]
        var byThread: [String: Int] = [:]
        var byModule: [String: Int] = [:]

        for r in records.sorted(by: { $0.startedAt < $1.startedAt }) {
            var idx: Int?
            switch r.kind {
            case .thread(let tid, _, _, _, _):
                idx = byThread[tid]
            case .zvodka:
                idx = convs.firstIndex { $0.isZvodka }
            case .reply(let sid, _):
                idx = bySession[sid]
            case .moduleCreate(_, _, let sid, _):
                idx = sid.flatMap { bySession[$0] }
            case .moduleChange(let mid, _, _):
                idx = byModule[mid]
            default:
                idx = nil
            }
            if let i = idx {
                convs[i].runs.append(r)
            } else {
                convs.append(AgentConversation(id: conversationId(for: r), title: title(for: r), runs: [r],
                                               threadId: r.kind.threadId, isZvodka: r.kind.isZvodka))
                idx = convs.count - 1
            }
            let i = idx!
            if let tid = r.kind.threadId { byThread[tid] = i }
            if case .moduleChange(let mid, _, _) = r.kind { byModule[mid] = i }
            if let sid = r.sessionId { bySession[sid] = i }
            if let sid = r.kind.resumeSessionId { bySession[sid] = i }
        }
        return convs.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Перший запуск ланцюжка, з якого походить сесія `sid` (не відповідь): за ним визначаємо профіль Claude для `--resume`.
    /// `reply` у s1 може видати нову сесію s2 — тоді для s2 ідемо назад до s1 і далі.
    public static func sessionOrigin(_ sid: String, in records: [AgentRunRecord]) -> AgentRunRecord? {
        var current = sid
        var seen: Set<String> = []
        while seen.insert(current).inserted {
            let candidates = records.filter { $0.sessionId == current }.sorted { $0.startedAt < $1.startedAt }
            guard let first = candidates.first(where: { $0.kind.resumeSessionId != current }) ?? candidates.first else { return nil }
            guard case .reply(let prev, _) = first.kind else { return first }
            if prev == current { return nil }
            current = prev
        }
        return nil
    }

    static func conversationId(for r: AgentRunRecord) -> String {
        if r.kind.isZvodka { return zvodkaId }
        if let t = r.kind.threadId { return "thread:" + t }
        if case .moduleChange(let mid, _, _) = r.kind { return "module:" + mid }
        return r.id
    }

    /// Службові запуски з маркером у промпті — людською назвою («Синк модуля «Норвегія»», «Пропозиції для Inbox»).
    public static func customTitle(_ p: String) -> String? {
        if let id = ModuleSync.moduleId(inPrompt: p) {
            let name = p.range(of: "«").flatMap { o in p[o.upperBound...].range(of: "»").map { String(p[o.upperBound..<$0.lowerBound]) } } ?? id
            return "Синк модуля «\(name)»"
        }
        if p.hasPrefix(InboxSuggestion.marker) { return "Пропозиції для Inbox" }
        if let t = SourceQuick.title(inPrompt: p) { return t }
        if let t = SourceChannels.title(inPrompt: p) { return t }
        return nil
    }

    public static func title(for r: AgentRunRecord) -> String {
        switch r.kind {
        case .zvodka: return "Збір"
        case .thread(_, let title, _, _, _): return title
        case .inbox: return "Розбір Inbox"
        case .priority: return "Порада: порядок хвостів"
        case .moduleCreate(let t, _, _, _): return "Новий модуль: " + firstLine(t, limit: 60)
        case .moduleChange(let id, _, let p):
            let name = p.range(of: "«").flatMap { o in p[o.upperBound...].range(of: "»").map { String(p[o.upperBound..<$0.lowerBound]) } } ?? id
            return "Зміна модуля «\(name)»"
        case .custom(let p): return customTitle(p) ?? firstLine(p, limit: 70)
        case .task(let t, _):
            // «текст (дд.мм, джерело) — коментар…» → лише текст задачі.
            let core = t.range(of: #" \(\d{1,2}\.\d{1,2}"#, options: .regularExpression).map { String(t[..<$0.lowerBound]) } ?? t
            return firstLine(core, limit: 70)
        default: return firstLine(myText(r.kind), limit: 70)
        }
    }

    /// Що я написав у цьому ході — для бульбашки «ти».
    public static func myText(_ kind: AgentJobKind) -> String {
        switch kind {
        case .zvodka: return "Збір"
        case .inbox: return "Розбери inbox/"
        case .priority: return "Склади порядок хвостів"
        case .task(let t, _): return t
        case .custom(let p): return p
        case .reply(_, let t): return t
        case .thread(_, _, let t, _, _): return t
        case .moduleCreate(let t, _, _, _): return t
        case .moduleChange(let id, _, let p):
            let req = p.split(separator: "\n").first.map(String.init) ?? p
            return req.isEmpty ? "Зміни модуль \(id)" : req
        }
    }

    static func firstLine(_ s: String, limit: Int) -> String {
        let line = s.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? s
        return line.count > limit ? String(line.prefix(limit)) + "…" : line
    }
}
