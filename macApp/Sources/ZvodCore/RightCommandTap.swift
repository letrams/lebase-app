import Foundation

/// Одиночний натиск правого ⌘ (`outside-window.md`): сам — показати / сховати вікно, з ⌥ — відкрити меню menu bar
/// (на MacBook іконка часто схована за вирізом камери; ONB-10c). Лише розпізнавання над подіями `flagsChanged` / `keyDown`;
/// монітор подій — `HotKeys` в аппці.
public struct RightCommandTap: Sendable {
    public enum Action: Equatable, Sendable {
        /// Правий ⌘ сам.
        case window
        /// Правий ⌘ + ⌥ (будь-який ⌥, натиснутий до чи під час утримання ⌘).
        case menu
    }

    /// Модифікатори з події (device-independent).
    public struct Mods: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let command = Mods(rawValue: 1)
        public static let option = Mods(rawValue: 2)
        public static let shift = Mods(rawValue: 4)
        public static let control = Mods(rawValue: 8)
        public static let function = Mods(rawValue: 16)
    }

    /// ONB-10b «Клавіша»: що відкриває і ховає вікно. Меню menu bar (правий ⌘ + ⌥) — за будь-якого вибору.
    public enum Trigger: String, CaseIterable, Sendable {
        case rightCommand, rightOption, doubleCommand
        public var title: String {
            switch self { case .rightCommand: return "правий ⌘"; case .rightOption: return "правий ⌥"; case .doubleCommand: return "⌘ двічі" }
        }
        public init(stored: String?) { self = stored.flatMap(Trigger.init(rawValue:)) ?? .rightCommand }
    }
    public var trigger: Trigger = .rightCommand

    public static let rightCommand: UInt16 = 54
    public static let leftCommand: UInt16 = 55
    public static let rightOption: UInt16 = 61
    /// «⌘ двічі»: другий короткий натиск ⌘ (будь-якого) не пізніше за це після першого (SET-07a «Інтервал»).
    public var doubleWindow: TimeInterval = 0.3
    public enum Interval: String, CaseIterable, Sendable {
        case fast, normal, slow
        public var seconds: TimeInterval { switch self { case .fast: return 0.2; case .normal: return 0.3; case .slow: return 0.45 } }
        public var title: String { switch self { case .fast: return "швидко"; case .normal: return "звичайно"; case .slow: return "повільно" } }
        public init(stored: String?) { self = stored.flatMap(Interval.init(rawValue:)) ?? .normal }
    }
    /// Лівий і правий ⌥.
    public static let optionKeys: Set<UInt16> = [58, 61]
    /// Натиск коротший за це — «одиночний»; довше — людина тримає ⌘ для комбінації. 21.11: було 0,3 с — звичайний
    /// натиск триває 0,2–0,4 с, тож правий ⌘ спрацьовував «через раз»; комбінацію однаково відсікає `keyDown` під час утримання.
    public static let tapWindow: TimeInterval = 0.45
    /// З ⌥ — трохи довше: два пальці ставляться не одночасно.
    public static let chordWindow: TimeInterval = 0.6

    private var downAt: Date?
    private var spoiled = false
    private var option = false
    /// Правий ⌥ сам (`rightOption`).
    private var optDownAt: Date?
    private var optSpoiled = false
    /// Перший короткий ⌘ (`doubleCommand`).
    private var lastTap: Date?

    public init(trigger: Trigger = .rightCommand) { self.trigger = trigger }

    /// Звичайна клавіша під час утримання — це була комбінація (⌘C, ⌘V), не одиночний натиск.
    public mutating func keyDown() {
        if downAt != nil { spoiled = true }
        if optDownAt != nil { optSpoiled = true }
        lastTap = nil
    }

    private var isCommandKey: (UInt16) -> Bool {
        let double = trigger == .doubleCommand
        return { $0 == Self.rightCommand || (double && $0 == Self.leftCommand) }
    }

    /// Подія `flagsChanged`: `keyCode` — клавіша-модифікатор, що змінилась; `mods` — стан після зміни.
    public mutating func flagsChanged(keyCode: UInt16, mods: Mods, at now: Date) -> Action? {
        // Правий ⌥ сам — лише в режимі `rightOption`; під час утримання правого ⌘ він — частина сполучення меню.
        if trigger == .rightOption, keyCode == Self.rightOption, downAt == nil {
            if mods.contains(.option) {
                optDownAt = now
                optSpoiled = !mods.intersection([.command, .shift, .control, .function]).isEmpty
                return nil
            }
            guard let started = optDownAt else { return nil }
            optDownAt = nil
            defer { optSpoiled = false }
            guard !optSpoiled, mods.intersection([.command, .shift, .control, .function]).isEmpty else { return nil }
            return now.timeIntervalSince(started) < Self.tapWindow ? .window : nil
        }
        if optDownAt != nil { optSpoiled = true }
        guard isCommandKey(keyCode) else {
            guard downAt != nil else { return nil }
            if Self.optionKeys.contains(keyCode) {
                if mods.contains(.option) { option = true }   // ⌥ під час утримання — сполучення меню; відпускання ⌥ — не псує
            } else {
                spoiled = true   // ⇧, ⌃, fn, лівий ⌘ — інша комбінація
            }
            return nil
        }
        if mods.contains(.command) {
            downAt = now
            spoiled = !mods.intersection([.shift, .control, .function]).isEmpty
            option = mods.contains(.option)
            return nil
        }
        guard let started = downAt else { return nil }
        downAt = nil
        defer { spoiled = false; option = false }
        guard !spoiled, mods.intersection([.shift, .control, .function]).isEmpty else { return nil }
        let held = now.timeIntervalSince(started)
        let withOption = option || mods.contains(.option)
        if withOption { return keyCode == Self.rightCommand && held < Self.chordWindow ? .menu : nil }
        guard held < Self.tapWindow else { lastTap = nil; return nil }
        switch trigger {
        case .rightCommand: return keyCode == Self.rightCommand ? .window : nil
        case .rightOption: return nil
        case .doubleCommand:
            if let first = lastTap, now.timeIntervalSince(first) < doubleWindow { lastTap = nil; return .window }
            lastTap = now
            return nil
        }
    }
}

/// Клавіша вікна (SET-07a, ONB-10b): що робити з головним вікном. Повний екран (25.11): вікно в окремому Space
/// не можна `orderOut` — macOS лишає порожній Space, а наступний показ («Invalid tile rect null passed to
/// NSFullScreenSpace») не повертає вікно: аппка «не відкривається», хоч вікно формально на екрані. Тож у повному
/// екрані ховаємо всю аппку (як ⌘H), а показ — `unhide`.
public enum WindowToggle: Equatable, Sendable {
    case show, focus, hideWindow, hideApp

    public static func action(visible: Bool, key: Bool, fullScreen: Bool, toggleHides: Bool) -> WindowToggle {
        guard visible, key else { return .show }
        guard toggleHides else { return .focus }
        return fullScreen ? .hideApp : .hideWindow
    }
}
