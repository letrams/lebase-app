import Foundation
import Testing
@testable import ZvodCore

@Suite struct RightCommandTapTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    typealias M = RightCommandTap.Mods

    @Test func aloneOpensWindow() {
        var r = RightCommandTap()
        #expect(r.flagsChanged(keyCode: 54, mods: [.command], at: t0) == nil)
        #expect(r.flagsChanged(keyCode: 54, mods: [], at: t0.addingTimeInterval(0.1)) == .window)
    }

    @Test func longHoldIsNothing() {
        var r = RightCommandTap()
        _ = r.flagsChanged(keyCode: 54, mods: [.command], at: t0)
        #expect(r.flagsChanged(keyCode: 54, mods: [], at: t0.addingTimeInterval(0.5)) == nil)
    }

    @Test func comboWithKeyIsNothing() {
        var r = RightCommandTap()
        _ = r.flagsChanged(keyCode: 54, mods: [.command], at: t0)
        r.keyDown()   // ⌘C
        #expect(r.flagsChanged(keyCode: 54, mods: [], at: t0.addingTimeInterval(0.1)) == nil)
        // наступний одиночний — знову працює
        _ = r.flagsChanged(keyCode: 54, mods: [.command], at: t0.addingTimeInterval(1))
        #expect(r.flagsChanged(keyCode: 54, mods: [], at: t0.addingTimeInterval(1.1)) == .window)
    }

    @Test func optionHeldFirstOpensMenu() {
        var r = RightCommandTap()
        #expect(r.flagsChanged(keyCode: 58, mods: [.option], at: t0) == nil)
        _ = r.flagsChanged(keyCode: 54, mods: [.command, .option], at: t0.addingTimeInterval(0.2))
        #expect(r.flagsChanged(keyCode: 54, mods: [.option], at: t0.addingTimeInterval(0.35)) == .menu)
    }

    @Test func optionPressedWhileHoldingOpensMenu() {
        var r = RightCommandTap()
        _ = r.flagsChanged(keyCode: 54, mods: [.command], at: t0)
        _ = r.flagsChanged(keyCode: 61, mods: [.command, .option], at: t0.addingTimeInterval(0.15))
        _ = r.flagsChanged(keyCode: 61, mods: [.command], at: t0.addingTimeInterval(0.3))   // ⌥ відпустили першим
        #expect(r.flagsChanged(keyCode: 54, mods: [], at: t0.addingTimeInterval(0.45)) == .menu)
    }

    @Test func otherModifiersSpoil() {
        var r = RightCommandTap()
        _ = r.flagsChanged(keyCode: 54, mods: [.command], at: t0)
        _ = r.flagsChanged(keyCode: 56, mods: [.command, .shift], at: t0.addingTimeInterval(0.05))
        #expect(r.flagsChanged(keyCode: 54, mods: [.shift], at: t0.addingTimeInterval(0.1)) == nil)

        var c = RightCommandTap()
        _ = c.flagsChanged(keyCode: 54, mods: [.command, .control], at: t0)
        #expect(c.flagsChanged(keyCode: 54, mods: [.control], at: t0.addingTimeInterval(0.1)) == nil)
    }

    @Test func otherKeysWithoutCommandIgnored() {
        var r = RightCommandTap()
        r.keyDown()
        #expect(r.flagsChanged(keyCode: 58, mods: [.option], at: t0) == nil)
        #expect(r.flagsChanged(keyCode: 54, mods: [], at: t0) == nil)   // відпускання без натиску
    }

    @Test func unhurriedTapCounts() {
        // 21.11: натиск 0,4 с — ще одиночний (було «через раз» з порогом 0,3 с).
        var r = RightCommandTap()
        let t0 = Date()
        _ = r.flagsChanged(keyCode: 54, mods: [.command], at: t0)
        #expect(r.flagsChanged(keyCode: 54, mods: [], at: t0.addingTimeInterval(0.4)) == .window)
    }
}
