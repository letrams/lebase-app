import AppKit
import Carbon
import SwiftUI
import ZvodCore

/// ⌥Space і ⌥⇧L — Carbon hot keys (без дозволів). Правий ⌘ (вікно) і правий ⌘ + ⌥ (меню menu bar) — flagsChanged,
/// потребують «Універсальний доступ»; розпізнавання — `RightCommandTap` у ядрі.
final class HotKeys {
    static let shared = HotKeys()

    var onQuickPanel: (() -> Void)?
    var onMainWindow: (() -> Void)?
    /// Правий ⌘ + ⌥ — відкрити меню menu bar (іконка могла сховатися за виріз камери, ONB-10c).
    var onMenuBar: (() -> Void)?
    /// Клавіші, які не вдалося зареєструвати (зайняті іншою аппкою): «⌥ Space», «⌥⇧L».
    private(set) var conflicts: [String] = []

    private var handlerRef: EventHandlerRef?
    private var hotKeyRefs: [UInt32: EventHotKeyRef] = [:]

    /// Своя комбінація (Налаштування → Клавіші → «змінити»): id 1 — Quick-панель, 2 — вікно.
    struct Combo: Codable, Equatable {
        var keyCode: UInt32
        var mods: UInt32
        var label: String
        /// Символ клавіші для SwiftUI `keyboardShortcut` (шорткати вікна); у старих записах — nil.
        var key: String? = nil

        var chord: KeyChord { KeyChord(keyCode: keyCode, mods: mods) }
        var eventModifiers: SwiftUI.EventModifiers { HotKeys.eventModifiers(mods) }
    }
    static let defaults: [UInt32: Combo] = [
        1: Combo(keyCode: UInt32(kVK_Space), mods: UInt32(optionKey), label: "⌥ Space"),
        2: Combo(keyCode: UInt32(kVK_ANSI_L), mods: UInt32(optionKey | shiftKey), label: "⌥⇧L"),
    ]
    func combo(_ id: UInt32) -> Combo {
        UserDefaults.standard.data(forKey: "hotkey.\(id)").flatMap { try? JSONDecoder().decode(Combo.self, from: $0) } ?? Self.defaults[id]!
    }

    /// Перепризначити: зняти стару, зареєструвати нову; nil — повернути типову.
    func rebind(_ id: UInt32, to c: Combo?) {
        if let c, let d = try? JSONEncoder().encode(c) { UserDefaults.standard.set(d, forKey: "hotkey.\(id)") }
        else { UserDefaults.standard.removeObject(forKey: "hotkey.\(id)") }
        if let r = hotKeyRefs.removeValue(forKey: id) { UnregisterEventHotKey(r) }
        conflicts.removeAll { $0 == Self.defaults[id]?.label || $0 == combo(id).label }
        let n = combo(id)
        register(keyCode: n.keyCode, modifiers: n.mods, id: id, name: n.label)
    }

    /// Комбінація з натиснутої клавіші: потрібен ⌘, ⌥ або ⌃ (лише ⇧ заважатиме друкувати).
    static func combo(from e: NSEvent) -> Combo? {
        let f = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        var mods: UInt32 = 0
        if f.contains(.control) { mods |= UInt32(controlKey) }
        if f.contains(.option) { mods |= UInt32(optionKey) }
        if f.contains(.shift) { mods |= UInt32(shiftKey) }
        if f.contains(.command) { mods |= UInt32(cmdKey) }
        guard KeyChord(keyCode: nil, mods: mods).hasCommandModifier else { return nil }
        let chars = (e.charactersIgnoringModifiers ?? "").lowercased()
        let key: String = {
            switch Int(e.keyCode) {
            case kVK_Space: return " Space"
            case kVK_Return: return "↩"
            case kVK_Tab: return "⇥"
            default: return chars.isEmpty ? "?" : chars.uppercased()
            }
        }()
        let swiftKey: String? = {
            switch Int(e.keyCode) {
            case kVK_Space: return " "
            case kVK_Return, kVK_Tab: return nil
            default: return chars.count == 1 ? chars : nil
            }
        }()
        return Combo(keyCode: UInt32(e.keyCode), mods: mods, label: modsLabel(mods) + key, key: swiftKey)
    }

    static func modsLabel(_ mods: UInt32) -> String {
        var l = ""
        if mods & UInt32(controlKey) != 0 { l += "⌃" }
        if mods & UInt32(optionKey) != 0 { l += "⌥" }
        if mods & UInt32(shiftKey) != 0 { l += "⇧" }
        if mods & UInt32(cmdKey) != 0 { l += "⌘" }
        return l
    }

    static func eventModifiers(_ mods: UInt32) -> SwiftUI.EventModifiers {
        var m: SwiftUI.EventModifiers = []
        if mods & UInt32(controlKey) != 0 { m.insert(.control) }
        if mods & UInt32(optionKey) != 0 { m.insert(.option) }
        if mods & UInt32(shiftKey) != 0 { m.insert(.shift) }
        if mods & UInt32(cmdKey) != 0 { m.insert(.command) }
        return m
    }

    // MARK: Шорткати вікна (SET-07): ⌘⇧S, ⌘K, ⌘⇧F, ⌘⌥S, ⌘1…⌘9 — працюють, коли вікно Lebase активне

    enum AppShortcut: String, CaseIterable, Identifiable {
        case focus, palette, search, nav, tabs
        var id: String { rawValue }
        var title: String {
            switch self {
            case .focus: return "фокус на сфері"
            case .palette: return "команди і пошук"
            case .search: return "пошук по базі"
            case .nav: return "наступний вигляд меню"
            case .tabs: return "розділи вікна за порядком вкладок"
            }
        }
        var defaultCombo: Combo {
            switch self {
            case .focus: return Combo(keyCode: UInt32(kVK_ANSI_S), mods: UInt32(cmdKey | shiftKey), label: "⌘⇧S", key: "s")
            case .palette: return Combo(keyCode: UInt32(kVK_ANSI_K), mods: UInt32(cmdKey), label: "⌘K", key: "k")
            case .search: return Combo(keyCode: UInt32(kVK_ANSI_F), mods: UInt32(cmdKey | shiftKey), label: "⌘⇧F", key: "f")
            case .nav: return Combo(keyCode: UInt32(kVK_ANSI_S), mods: UInt32(cmdKey | optionKey), label: "⌘⌥S", key: "s")
            case .tabs: return Combo(keyCode: 0, mods: UInt32(cmdKey), label: "⌘1 … ⌘9")
            }
        }
    }

    func shortcut(_ s: AppShortcut) -> Combo {
        UserDefaults.standard.data(forKey: "shortcut.\(s.rawValue)").flatMap { try? JSONDecoder().decode(Combo.self, from: $0) } ?? s.defaultCombo
    }

    /// SwiftUI-шорткат для невидимої кнопки в `MainWindow`; nil — клавішу не вдалося перекласти в символ.
    func keyboardShortcut(_ s: AppShortcut) -> KeyboardShortcut? {
        let c = shortcut(s)
        guard let k = c.key?.first else { return nil }
        return KeyboardShortcut(KeyEquivalent(k), modifiers: c.eventModifiers)
    }

    /// ⌘1…⌘9 → модифікатори групи цифр.
    var tabModifiers: SwiftUI.EventModifiers { shortcut(.tabs).eventModifiers }

    /// Ціль запису в `KeyRecorder`.
    enum Target: Equatable {
        case global(UInt32)
        case app(AppShortcut)
    }

    func combo(_ t: Target) -> Combo {
        switch t { case .global(let id): return combo(id); case .app(let s): return shortcut(s) }
    }

    func isDefault(_ t: Target) -> Bool {
        switch t {
        case .global(let id): return combo(id) == Self.defaults[id]
        case .app(let s): return shortcut(s) == s.defaultCombo
        }
    }

    /// Записати нову комбінацію (nil — типову). Для групи цифр береться лише набір модифікаторів.
    func set(_ t: Target, to c: Combo?) {
        switch t {
        case .global(let id): rebind(id, to: c)
        case .app(let s):
            var c = c
            if s == .tabs, let m = c?.mods { c = Combo(keyCode: 0, mods: m, label: "\(Self.modsLabel(m))1 … \(Self.modsLabel(m))9") }
            if let c, let d = try? JSONEncoder().encode(c) { UserDefaults.standard.set(d, forKey: "shortcut.\(s.rawValue)") }
            else { UserDefaults.standard.removeObject(forKey: "shortcut.\(s.rawValue)") }
        }
    }

    private func chord(_ t: Target, _ c: Combo) -> KeyChord {
        if case .app(.tabs) = t { return KeyChord(keyCode: nil, mods: c.mods) }
        return c.chord
    }

    /// Фіксовані шорткати вікна і стандартні macOS — їх не перепризначаємо.
    private static let reserved: [(String, UInt32, UInt32)] = [
        ("налаштування", UInt32(kVK_ANSI_Comma), UInt32(cmdKey)), ("нова задача", UInt32(kVK_ANSI_N), UInt32(cmdKey)),
        ("перечитати", UInt32(kVK_ANSI_R), UInt32(cmdKey)), ("закрити вікно", UInt32(kVK_ANSI_W), UInt32(cmdKey)),
        ("вийти", UInt32(kVK_ANSI_Q), UInt32(cmdKey)), ("файл бази", UInt32(kVK_ANSI_P), UInt32(cmdKey)),
        ("змінити модуль", UInt32(kVK_ANSI_E), UInt32(cmdKey)), ("відгук", UInt32(kVK_ANSI_Slash), UInt32(cmdKey | shiftKey)),
        ("закрити приватне", UInt32(kVK_ANSI_L), UInt32(cmdKey)), ("скасувати", UInt32(kVK_ANSI_Z), UInt32(cmdKey)),
        ("копіювати", UInt32(kVK_ANSI_C), UInt32(cmdKey)), ("вставити", UInt32(kVK_ANSI_V), UInt32(cmdKey)),
        ("вирізати", UInt32(kVK_ANSI_X), UInt32(cmdKey)), ("виділити все", UInt32(kVK_ANSI_A), UInt32(cmdKey)),
        ("сховати аппку", UInt32(kVK_ANSI_H), UInt32(cmdKey)), ("згорнути", UInt32(kVK_ANSI_M), UInt32(cmdKey)),
        ("перемикач аппок", UInt32(kVK_Tab), UInt32(cmdKey)),
    ]

    /// Системні клавіші macOS (Spotlight, Mission Control, знімки екрана…), що ввімкнені зараз.
    static func systemChords() -> [KeyChord] {
        var arr: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&arr) == noErr, let list = arr?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return KeyConflicts.symbolic(list)
    }

    /// Чим зайнята комбінація для цілі `t`: своя клавіша, системна macOS або інша аппка (Carbon не дав зареєструвати).
    func conflict(for t: Target, _ c: Combo) -> String? {
        let candidate = chord(t, c)
        var taken: [(name: String, chord: KeyChord)] = []
        for id: UInt32 in [1, 2] where t != .global(id) {
            taken.append((id == 1 ? "Quick-панель" : "показати і сховати Lebase", combo(id).chord))
        }
        for s in AppShortcut.allCases where t != .app(s) { taken.append((s.title, chord(.app(s), shortcut(s)))) }
        taken += Self.reserved.map { ($0.0, KeyChord(keyCode: $0.1, mods: $0.2)) }
        taken += Self.systemChords().map { ("системна клавіша macOS", $0) }
        if let name = KeyConflicts.conflict(candidate, taken: taken) { return name }
        // Глобальну клавішу іншої аппки видно лише спробою зареєструвати (для глобальних — це робить сам `rebind`).
        if case .app = t {
            for k in candidate.expanded where heldElsewhere(k) { return "інша аппка" }
        }
        return nil
    }

    private func heldElsewhere(_ k: KeyChord) -> Bool {
        guard let code = k.keyCode else { return false }
        var ref: EventHotKeyRef?
        let st = RegisterEventHotKey(code, k.mods, EventHotKeyID(signature: 0x7A766F64, id: 99), GetApplicationEventTarget(), 0, &ref)
        if let ref { UnregisterEventHotKey(ref) }
        return st != noErr || ref == nil
    }
    private var monitors: [Any] = []

    private var rightCommand = RightCommandTap()

    func install() {
        installCarbon()
        installRightCommandMonitor()
    }

    // MARK: Carbon

    private func installCarbon() {
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let callback: EventHandlerUPP = { _, event, userData in
            guard let event, let userData else { return noErr }
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                              nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            Unmanaged<HotKeys>.fromOpaque(userData).takeUnretainedValue().fire(id.id)
            return noErr
        }
        InstallEventHandler(GetApplicationEventTarget(), callback, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
        for id: UInt32 in [1, 2] {   // 1 — ⌥Space (Quick-панель), 2 — ⌥⇧L (вікно); або свої з налаштувань
            let c = combo(id)
            register(keyCode: c.keyCode, modifiers: c.mods, id: id, name: c.label)
        }
    }

    private func register(keyCode: UInt32, modifiers: UInt32, id: UInt32, name: String) {
        var ref: EventHotKeyRef?
        let hotKeyID = EventHotKeyID(signature: 0x7A766F64 /* 'zvod' */, id: id)
        let status = RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
        // eventHotKeyExistsErr: клавішу вже забрала інша аппка (Raycast, Alfred…) — Lebase її не отримає.
        if status != noErr || ref == nil { conflicts.append(name) }
        if let ref { hotKeyRefs[id] = ref }
    }

    // MARK: ⌥1…⌥3 біля камери (OUT-10c, 21.11)

    /// Варіант відповіді агенту біля камери: панель фокусу не бере, тож ⌥1…⌥3 — глобальні, але лише поки розгорнуте
    /// питання з варіантами (`setOptionKeys(n)`); 0 — зняти, і ⌥1 знову друкує свій символ в інших аппках.
    var onOptionKey: ((Int) -> Void)?
    private static let optionKeyCodes: [UInt32] = [0x12, 0x13, 0x14]   // kVK_ANSI_1…3

    func setOptionKeys(_ count: Int) {
        for i in 0..<3 {
            let id = UInt32(11 + i)
            if let r = hotKeyRefs.removeValue(forKey: id) { UnregisterEventHotKey(r) }
            guard i < count else { continue }
            var ref: EventHotKeyRef?
            if RegisterEventHotKey(Self.optionKeyCodes[i], UInt32(optionKey), EventHotKeyID(signature: 0x7A766F64, id: id),
                                   GetApplicationEventTarget(), 0, &ref) == noErr, let ref { hotKeyRefs[id] = ref }
        }
    }

    private func fire(_ id: UInt32) {
        DispatchQueue.main.async {
            switch id {
            case 11, 12, 13: self.onOptionKey?(Int(id) - 10)
            case 1: self.onQuickPanel?()
            case 2: MainActor.assumeIsolated { UsageTracker.shared.hint(.hotkey) }; self.onMainWindow?()
            default: break
            }
        }
    }

    // MARK: Правий ⌘ — одиночне натискання < 300 мс без інших клавіш; з ⌥ — меню menu bar

    private func installRightCommandMonitor() {
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e) }) {
            monitors.append(m)
        }
        if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] e in self?.handle(e); return e }) {
            monitors.append(m)
        }
    }

    private func handle(_ e: NSEvent) {
        if e.type == .keyDown { rightCommand.keyDown(); return }
        let f = e.modifierFlags
        var mods: RightCommandTap.Mods = []
        if f.contains(.command) { mods.insert(.command) }
        if f.contains(.option) { mods.insert(.option) }
        if f.contains(.shift) { mods.insert(.shift) }
        if f.contains(.control) { mods.insert(.control) }
        if f.contains(.function) { mods.insert(.function) }
        let trigger = WindowKey.trigger
        if rightCommand.trigger != trigger { rightCommand = RightCommandTap(trigger: trigger) }
        rightCommand.doubleWindow = WindowKey.interval.seconds
        switch rightCommand.flagsChanged(keyCode: e.keyCode, mods: mods, at: Date()) {
        case .window:
            DispatchQueue.main.async { MainActor.assumeIsolated { UsageTracker.shared.hint(.rightCommand) }; self.onMainWindow?(); MainActor.assumeIsolated { Tour.did("rightcmd"); AppModel.shared.markFirstRun(.rightCmd) } }
        case .menu:
            DispatchQueue.main.async { self.onMenuBar?() }
        case nil: break
        }
    }
}

/// ONB-10b «Як працює»: клавіша вікна, де відкривати, чи ховає повторний натиск (UserDefaults, локально для Mac).
enum WindowKey {
    static var trigger: RightCommandTap.Trigger {
        get { .init(stored: UserDefaults.standard.string(forKey: "windowKey")) }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "windowKey") }
    }
    /// true — на екрані з курсором (типово), false — на головному.
    static var onCursorScreen: Bool {
        get { UserDefaults.standard.string(forKey: "windowScreen") != "main" }
        set { UserDefaults.standard.set(newValue ? "cursor" : "main", forKey: "windowScreen") }
    }
    /// SET-07a «Інтервал» для «⌘ двічі».
    static var interval: RightCommandTap.Interval {
        get { .init(stored: UserDefaults.standard.string(forKey: "windowKeyInterval")) }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "windowKeyInterval") }
    }
    static var toggleHides: Bool {
        get { UserDefaults.standard.object(forKey: "windowToggleHides") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "windowToggleHides") }
    }
}

enum Permissions {
    static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        AXIsProcessTrustedWithOptions(opts)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
