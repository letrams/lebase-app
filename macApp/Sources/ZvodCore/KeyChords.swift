import Foundation

/// Комбінація клавіш для перевірки на зайняті (Налаштування → Клавіші, SET-07).
/// `mods` — Carbon-модифікатори (cmdKey 0x100, shiftKey 0x200, optionKey 0x800, controlKey 0x1000), як у `RegisterEventHotKey`
/// і в системних клавішах macOS (`CopySymbolicHotKeys`). `keyCode == nil` — лише модифікатори для групи ⌘1…⌘9.
public struct KeyChord: Hashable, Sendable {
    public var keyCode: UInt32?
    public var mods: UInt32

    public init(keyCode: UInt32?, mods: UInt32) { self.keyCode = keyCode; self.mods = mods & KeyChord.modMask }

    public static let cmd: UInt32 = 0x100, shift: UInt32 = 0x200, option: UInt32 = 0x800, control: UInt32 = 0x1000
    public static let modMask: UInt32 = cmd | shift | option | control
    /// kVK_ANSI_1 … kVK_ANSI_9.
    public static let digitKeyCodes: [UInt32] = [18, 19, 20, 21, 23, 22, 26, 28, 25]

    /// Конкретні клавіші: для групи цифр — дев'ять комбінацій.
    public var expanded: [KeyChord] {
        keyCode == nil ? Self.digitKeyCodes.map { KeyChord(keyCode: $0, mods: mods) } : [self]
    }

    /// Без ⌘ / ⌥ / ⌃ комбінація заважатиме друкувати (лише ⇧ — теж ні).
    public var hasCommandModifier: Bool { mods & (Self.cmd | Self.option | Self.control) != 0 }
}

public enum KeyConflicts {
    /// Чим зайнята комбінація: перша назва з `taken`, у якої є спільна клавіша; nil — вільна.
    /// `taken` — свої шорткати (крім того, що зараз міняємо) і системні клавіші macOS.
    public static func conflict(_ candidate: KeyChord, taken: [(name: String, chord: KeyChord)]) -> String? {
        let mine = Set(candidate.expanded)
        return taken.first { !mine.isDisjoint(with: $0.chord.expanded) }?.name
    }

    /// ST-11 «Вільні поруч»: та сама клавіша з іншими модифікаторами (спершу додаємо ⇧, ⌃, ⌥, потім пари), що вільні.
    public static func nearby(_ c: KeyChord, limit: Int = 2, isFree: (KeyChord) -> Bool) -> [KeyChord] {
        guard c.keyCode != nil else { return [] }
        let singles = [KeyChord.shift, KeyChord.control, KeyChord.option, KeyChord.cmd]
        var tries: [UInt32] = singles.filter { c.mods & $0 == 0 }.map { c.mods | $0 }
        tries += [KeyChord.option | KeyChord.shift, KeyChord.control | KeyChord.option, KeyChord.cmd | KeyChord.shift, KeyChord.control | KeyChord.shift]
        var out: [KeyChord] = [], seen: Set<UInt32> = [c.mods]
        for m in tries where !seen.contains(m) {
            seen.insert(m)
            let k = KeyChord(keyCode: c.keyCode, mods: m)
            guard k.hasCommandModifier, isFree(k) else { continue }
            out.append(k)
            if out.count == limit { break }
        }
        return out
    }

    /// Системні клавіші з `CopySymbolicHotKeys`: словники з `kHISymbolicHotKeyCode`, `…Modifiers`, `…Enabled`.
    /// Вимкнені й без коду (65535) пропускаються.
    public static func symbolic(_ dicts: [[String: Any]]) -> [KeyChord] {
        dicts.compactMap { d in
            guard (d["kHISymbolicHotKeyEnabled"] as? Bool) ?? ((d["kHISymbolicHotKeyEnabled"] as? NSNumber)?.boolValue ?? false),
                  let code = (d["kHISymbolicHotKeyCode"] as? NSNumber)?.uint32Value, code != 0xFFFF,
                  let mods = (d["kHISymbolicHotKeyModifiers"] as? NSNumber)?.uint32Value else { return nil }
            return KeyChord(keyCode: code, mods: mods)
        }
    }
}
