import Foundation
import Testing
@testable import ZvodCore

/// MOD-11f: `lebase.ai` для модулів — перевірки, схема, рядки дозволів.
@Suite struct ModuleAITests {
    func manifest(ai: Bool) throws -> ModuleManifest {
        let a = ai ? #","ai":"local""# : ""
        return try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id":"english","name":"Англійська","version":3,"apiVersion":1,"placement":{"tab":true},"reads":["english/**"],"writes":["english/**"]\#(a)}"#.utf8))
    }

    @Test func checkOrder() throws {
        let yes = try manifest(ai: true), no = try manifest(ai: false)
        #expect(ModuleAI.check(no, prompt: "x", enabled: true, status: .available) == .denied)
        #expect(ModuleAI.check(yes, prompt: "x", enabled: false, status: .available) == .off)
        #expect(ModuleAI.check(yes, prompt: "x", enabled: true, status: .notEnabled) == .unavailable)
        #expect(ModuleAI.check(yes, prompt: String(repeating: "a", count: ModuleAI.maxChars + 1), enabled: true, status: .available) == .tooLong)
        #expect(ModuleAI.check(yes, prompt: "  ", enabled: true, status: .available) == .tooLong)
        #expect(ModuleAI.check(yes, prompt: "Склади 3 вправи", enabled: true, status: .available) == nil)
    }

    @Test func schemaSubset() {
        #expect(ModuleAI.schemaSupported(["type": "object", "properties": ["items": ["type": "array", "items": ["type": "string"]]]]))
        #expect(ModuleAI.schemaSupported(["type": "string", "enum": ["a", "b"]]))
        #expect(!ModuleAI.schemaSupported(["type": "object", "properties": [:]]))
        #expect(!ModuleAI.schemaSupported(["type": "null"]))
        #expect(!ModuleAI.schemaSupported(["oneOf": []]))
        #expect(!ModuleAI.schemaSupported(["type": "string", "enum": []]))
    }

    @Test func rightsLines() throws {
        #expect(ModuleAI.added(from: try manifest(ai: false), to: try manifest(ai: true)) == "+ Локальна модель · на цьому Mac, без мережі")
        #expect(ModuleAI.added(from: try manifest(ai: true), to: try manifest(ai: true)) == nil)
        // «Нові дозволи» з галочкою згоди — без моделі: нового доступу до даних вона не дає.
        #expect(ModuleProposal.rightsChanges(from: try manifest(ai: false), to: try manifest(ai: true)).isEmpty)
    }

    @Test func statsLine() {
        #expect(ModuleAI.statsLine(nil) == nil)
        var k = LocalModelStats.Kind()
        k.timed = 4; k.failed = 1
        #expect(ModuleAI.statsLine(k) == "підказок: 4, збоїв: 1")
        k.accepted = 9; k.rejected = 2
        #expect(ModuleAI.statsLine(k) == "підказки модуля: прийнято 9 з 11 · 82 %")
    }
}
