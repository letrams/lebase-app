import Foundation
import Testing
@testable import ZvodCore

/// SET-04c: правила «куди класти» списком.
@Suite struct ZvodkaRuleTests {
    @Test func roundTripWithMeta() throws {
        let r = ZvodkaRule(source: "#client-acme", sphereTitle: "Фриланс", code: "freelance", date: "19.11", origin: ZvodkaRule.fromToast)
        #expect(r.line == "Нове з «#client-acme» класти у сферу «Фриланс» (freelance) <!-- 19.11 · з тосту -->")
        #expect(ZvodkaRule.parse(r.line) == r)
        #expect(r.meta(fresh: true) == "щойно · з тосту")
        #expect(r.meta(fresh: false) == "19.11 · з тосту")
    }

    @Test func oldRuleWithoutMeta() throws {
        let line = ZvodkaRuns.sphereRule(source: "міт: Weekly sync з Acme", sphereTitle: "Робота", code: "work")
        let r = try #require(ZvodkaRule.parse(line))
        #expect(r.source == "міт: Weekly sync з Acme" && r.sphereTitle == "Робота" && r.code == "work")
        #expect(r.date == nil && r.origin == nil && r.meta(fresh: false) == nil)
        #expect(ZvodkaRule.parse("Нове з «x» класти у сферу «y» (z) <!-- вручну -->")?.origin == "вручну")
    }

    @Test func splitAndFile() throws {
        let lines = ["Ігноруй #random і розсилки.", "Нове з «пошта · acme.com» класти у сферу «Фриланс» (freelance) <!-- 08.11 · вручну -->",
                     "Андрій і Марта — завжди показувати", "Нове з «зламане правило» класти кудись"]
        let s = ZvodkaRule.split(lines)
        #expect(s.rules.map(\.source) == ["пошта · acme.com"])
        #expect(s.instruction == ["Ігноруй #random і розсилки.", "Андрій і Марта — завжди показувати", "Нове з «зламане правило» класти кудись"])
        let text = ZvodkaRule.file(instruction: s.instruction, rules: s.rules + [ZvodkaRule(source: "  ", sphereTitle: "x", code: "x")])
        #expect(text.hasPrefix("# Правила збору"))
        #expect(text.hasSuffix("- Нове з «пошта · acme.com» класти у сферу «Фриланс» (freelance) <!-- 08.11 · вручну -->\n"))
        #expect(!text.contains("«  »"))   // порожнє джерело не пишеться
        // Те, що пише аппка, правило вже знайде і не спитає вдруге.
        #expect(ZvodkaRuns.hasSphereRule(source: "пошта · acme.com", in: lines))
    }

    @Test func sourceIsSanitized() {
        let r = ZvodkaRule(source: "«злий» канал\nз переносом", sphereTitle: "Робота", code: "work")
        #expect(r.line == "Нове з «злий канал; з переносом» класти у сферу «Робота» (work)")
        #expect(ZvodkaRule.parse(r.line)?.source == "злий канал; з переносом")
    }
}

/// SET-04 / ONB-08a «+ своє».
@Suite struct ZvodkaLookCustomTests {
    @Test func addsLineOnceToInstruction() {
        #expect(ZvodkaRule.addingLook(" відгуки клієнтів. ", to: "") == "Також шукай: відгуки клієнтів.")
        let a = ZvodkaRule.addingLook("відгуки клієнтів", to: "Рахунки — у Фриланс.")
        #expect(a == "Рахунки — у Фриланс.\nТакож шукай: відгуки клієнтів.")
        #expect(ZvodkaRule.addingLook("відгуки клієнтів", to: a) == a)
        #expect(ZvodkaRule.addingLook("  ", to: "x") == "x")
    }
}
