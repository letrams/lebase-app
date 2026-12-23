import SwiftUI
import ZvodCore

/// MAIN-40a (20.11): що сталося з пропозицією хвоста в треді — додано (що й куди) чи сховано. Картка згортається в рядок
/// і лишається в історії треду; стан — UserDefaults `taskProposals` (ключ — тред і номер повідомлення).
/// «Скасувати» — 10 с після додавання (повертає tasks.md, якщо його ніхто не змінив), далі — лише з Хвостів.
@MainActor
final class TaskProposalStore: ObservableObject {
    static let shared = TaskProposalStore()

    struct Added: Codable, Equatable { let text: String; let sphere: String; let deadline: String? }
    enum State: Codable, Equatable { case hidden, added([Added]) }

    @Published private(set) var states: [String: State] =
        (UserDefaults.standard.data(forKey: "taskProposals").flatMap { try? JSONDecoder().decode([String: State].self, from: $0) }) ?? [:]
    /// Для «Скасувати»: tasks.md до і після додавання, коли.
    private(set) var undo: [String: (before: String?, after: String?, at: Date)] = [:]
    /// Відхилені тексти в треді — не показувати їх знову (агент теж знає з конституції, але про всяк випадок).
    @Published private(set) var dismissed: [String: [String]] =
        (UserDefaults.standard.dictionary(forKey: "taskProposalsDismissed") as? [String: [String]]) ?? [:]

    static let undoWindow: TimeInterval = 10
    static func norm(_ s: String) -> String { s.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    func set(_ key: String, _ s: State?) {
        states[key] = s
        UserDefaults.standard.set(try? JSONEncoder().encode(states), forKey: "taskProposals")
    }

    func dismiss(_ key: String, thread: String?, texts: [String]) {
        set(key, .hidden)
        guard let thread else { return }
        dismissed[thread, default: []].append(contentsOf: texts.map { Self.norm($0) })
        UserDefaults.standard.set(dismissed, forKey: "taskProposalsDismissed")
    }

    /// «Повернути»: картка знову активна, відхилені тексти — знову можна.
    func restore(_ key: String, thread: String?, texts: [String]) {
        set(key, nil)
        guard let thread else { return }
        let n = Set(texts.map { Self.norm($0) })
        dismissed[thread] = dismissed[thread]?.filter { !n.contains($0) }
        UserDefaults.standard.set(dismissed, forKey: "taskProposalsDismissed")
    }

    func isDismissed(_ text: String, thread: String?) -> Bool {
        guard let thread else { return false }
        return dismissed[thread]?.contains(Self.norm(text)) ?? false
    }

    func remember(_ key: String, before: String?, after: String?) { undo[key] = (before, after, Date()) }
    func canUndo(_ key: String, now: Date = Date()) -> Bool { undo[key].map { now.timeIntervalSince($0.at) < Self.undoWindow } ?? false }
}

