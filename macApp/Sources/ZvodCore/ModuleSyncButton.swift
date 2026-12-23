import Foundation

/// MOD-03b: синк у шапці модуля — одна кнопка «оновлено 10:40 ↻» праворуч перед ✎ і ⚙. Текст, іконка (крутиться чи ні)
/// і доступність беруться з одного стану синку (`ModuleSyncState`), тож «оновлюю…» поруч із нерухомим ↻ не буває.
public struct ModuleSyncButton: Equatable, Sendable {
    public enum Tone: String, Sendable { case idle, running, done, error }
    /// Змішаний режим (`sync.then`): спершу скрипт забирає дані, потім агент їх опрацьовує.
    public enum Phase: String, Sendable { case fetch, process }

    public var text: String
    /// Підпис на наведенні («Оновити зараз»); nil — наведення підпис не міняє.
    public var hoverText: String?
    public var tone: Tone
    /// ↻ видно (у «✓ оновлено щойно» — без іконки).
    public var icon: Bool
    /// ↻ крутиться — синк працює («Зменшити рух» вирішує UI: тоді не крутиться, а напівпрозорий).
    public var spinning: Bool
    public var enabled: Bool

    public static let hover = "Оновити зараз"
    /// Скільки стоїть «✓ оновлено щойно», потім — знову час.
    public static let doneSeconds: Double = 2

    public init(text: String, hoverText: String? = nil, tone: Tone, icon: Bool = true, spinning: Bool = false, enabled: Bool = true) {
        self.text = text; self.hoverText = hoverText; self.tone = tone; self.icon = icon; self.spinning = spinning; self.enabled = enabled
    }

    /// Кнопка зі стану синку. nil — модуль без синку: кнопки немає зовсім.
    /// - `phase`: що зараз працює у змішаному режимі (`mixed`) — «оновлюю… 1/2» → «опрацьовую… 2/2».
    /// - `justDone`: синк щойно закінчився успіхом — 2 с «✓ оновлено щойно».
    /// - `available`: чи можна запустити зараз (агент є; для скрипта — завжди).
    public static func make(_ s: ModuleSyncState, mixed: Bool = false, phase: Phase? = nil, justDone: Bool = false,
                            available: Bool = true, now: Date = Date()) -> ModuleSyncButton? {
        guard s.hasSync else { return nil }
        if s.running {
            let text = !mixed ? "оновлюю…" : (phase == .process ? "опрацьовую… 2/2" : "оновлюю… 1/2")
            return ModuleSyncButton(text: text, tone: .running, spinning: true, enabled: false)
        }
        if justDone, s.ok == true {
            return ModuleSyncButton(text: "✓ оновлено щойно", tone: .done, icon: false, enabled: false)
        }
        let pause = s.paused ? " · пауза" : ""
        guard let at = s.lastAt else {
            return ModuleSyncButton(text: s.paused ? "синк на паузі" : "ще не оновлювалось", hoverText: available ? hover : nil,
                                    tone: .idle, enabled: available)
        }
        if s.ok == false {
            return ModuleSyncButton(text: "не вдалося · " + time(at, now: now) + pause, tone: .error, enabled: available)
        }
        return ModuleSyncButton(text: "оновлено " + time(at, now: now) + pause, hoverText: available ? hover : nil,
                                tone: .idle, enabled: available)
    }

    /// Сьогодні — «10:40», раніше — «18.11».
    static func time(_ d: Date, now: Date) -> String {
        Calendar.local.isDate(d, inSameDayAs: now) ? DateFormats.HHmm.string(from: d) : DateFormats.ddMM.string(from: d)
    }

    /// Команда модуля, що дублює синк (↻ уже в шапці): у шапці не показується, `ModuleLint` про неї каже.
    /// Дубль — лише коли в модуля є `sync`: id команди — слово про синк (`sync`, `refresh`, `reload`, `resync`),
    /// назва «Синхронізувати…» / з «↻», або «Оновити» без об'єкта, «Оновити дані / зараз / все» чи «Оновити <назва модуля>».
    /// «Оновити ціль» — своя дія модуля, не дубль.
    public static func duplicatesSync(_ c: ModuleManifest.Command, in m: ModuleManifest) -> Bool {
        guard m.sync != nil else { return false }
        let words = c.id.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
        if words.contains(where: { ["sync", "refresh", "reload", "resync"].contains($0) }) { return true }
        func norm(_ s: String) -> String {
            s.lowercased().replacingOccurrences(of: #"[\s«»"'.!…]+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }
        let t = norm(c.title)
        if t.hasPrefix("синхроніз") || c.title.contains("↻") { return true }
        guard t == "оновити" || t.hasPrefix("оновити ") else { return false }
        let rest = String(t.dropFirst("оновити".count)).trimmingCharacters(in: .whitespaces)
        return ["", "дані", "зараз", "все", "усе", "дані зараз", "модуль"].contains(rest) || rest == norm(m.name)
    }

    /// Команди для шапки — без дубля синку.
    public static func headerCommands(_ m: ModuleManifest) -> [ModuleManifest.Command] {
        (m.commands ?? []).filter { !duplicatesSync($0, in: m) }
    }
}
