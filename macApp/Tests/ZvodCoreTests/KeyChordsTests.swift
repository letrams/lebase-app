import Foundation
import Testing
@testable import ZvodCore

@Suite struct KeyChordsTests {
    let cmd = KeyChord.cmd, shift = KeyChord.shift, opt = KeyChord.option, ctrl = KeyChord.control

    @Test func sameChordConflicts() {
        let k = KeyChord(keyCode: 40, mods: cmd)   // ⌘K
        #expect(KeyConflicts.conflict(k, taken: [("команди і пошук", KeyChord(keyCode: 40, mods: cmd))]) == "команди і пошук")
        #expect(KeyConflicts.conflict(k, taken: [("щось", KeyChord(keyCode: 40, mods: cmd | shift))]) == nil)
    }

    @Test func digitsFamily() {
        let tabs = KeyChord(keyCode: nil, mods: ctrl)   // ⌃1…⌃9
        #expect(KeyConflicts.conflict(KeyChord(keyCode: 20, mods: ctrl), taken: [("розділи вікна", tabs)]) == "розділи вікна")
        #expect(KeyConflicts.conflict(tabs, taken: [("Mission Control", KeyChord(keyCode: 18, mods: ctrl))]) == "Mission Control")
        #expect(KeyConflicts.conflict(tabs, taken: [("розділи вікна", KeyChord(keyCode: nil, mods: cmd))]) == nil)
    }

    @Test func modifierMaskIgnoresOtherBits() {
        #expect(KeyChord(keyCode: 1, mods: cmd | 0x80_0000) == KeyChord(keyCode: 1, mods: cmd))
    }

    @Test func needsRealModifier() {
        #expect(!KeyChord(keyCode: 1, mods: shift).hasCommandModifier)
        #expect(KeyChord(keyCode: 49, mods: opt).hasCommandModifier)
    }

    @Test func symbolicSkipsDisabledAndUnset() {
        let dicts: [[String: Any]] = [
            ["kHISymbolicHotKeyCode": NSNumber(value: 49), "kHISymbolicHotKeyModifiers": NSNumber(value: cmd), "kHISymbolicHotKeyEnabled": true],
            ["kHISymbolicHotKeyCode": NSNumber(value: 49), "kHISymbolicHotKeyModifiers": NSNumber(value: opt), "kHISymbolicHotKeyEnabled": false],
            ["kHISymbolicHotKeyCode": NSNumber(value: 65535), "kHISymbolicHotKeyModifiers": NSNumber(value: 0), "kHISymbolicHotKeyEnabled": true],
        ]
        #expect(KeyConflicts.symbolic(dicts) == [KeyChord(keyCode: 49, mods: cmd)])
    }
}
