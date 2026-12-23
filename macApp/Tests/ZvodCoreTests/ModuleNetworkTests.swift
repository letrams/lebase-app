import Foundation
import Testing
@testable import ZvodCore

@Suite struct ModuleNetworkTests {
    func man(_ extra: String) throws -> ModuleManifest {
        let json = #"{"id":"english","name":"Англійська","version":3,"apiVersion":1,"placement":{"tab":true},"reads":["english/**"],"writes":["english/**"],"panel":"panel.html""#
            + (extra.isEmpty ? "" : "," + extra) + "}"
        return try JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8))
    }

    @Test func parsesBoolAndDomains() throws {
        #expect(try man("").network == nil)
        #expect(try man("").net == .off)
        #expect(try man(#""network":false"#).net == .off)
        #expect(try man(#""network":true"#).net == .any)
        #expect(try man(#""network":[]"#).net == .off)
        let d = try man(#""network":["api.dictionaryapi.dev","https://API.Example.com/"]"#).net
        #expect(d == .domains(["api.dictionaryapi.dev", "https://API.Example.com/"]))
        #expect(d.hosts == ["api.dictionaryapi.dev", "api.example.com"])
        #expect(d.isOn && d.label == "api.dictionaryapi.dev, api.example.com")
        #expect(throws: (any Error).self) { try man(#""network":"yes""#) }
    }

    @Test func roundTrip() throws {
        for n: ModuleNetwork in [.off, .any, .domains(["api.dictionaryapi.dev"])] {
            let data = try JSONEncoder().encode(["n": n])
            #expect(try JSONDecoder().decode([String: ModuleNetwork].self, from: data)["n"] == n)
        }
        #expect(String(data: try JSONEncoder().encode([ModuleNetwork.domains(["a.dev"])]), encoding: .utf8) == #"[["a.dev"]]"#)
    }

    @Test func normalizeRejectsLocalAndJunk() {
        #expect(ModuleNetwork.normalize("api.dictionaryapi.dev") == "api.dictionaryapi.dev")
        #expect(ModuleNetwork.normalize("wss://Stream.Example.com") == "stream.example.com")
        #expect(ModuleNetwork.normalize("*.example.com") == "*.example.com")
        for bad in ["", "localhost", "127.0.0.1", "192.168.1.10", "router.local", "example", "http://example.com",
                    "example.com/path", "example.com:8080", "user@example.com", "*example.com", "ex ample.com", "-a.com", "a.*.com"] {
            #expect(ModuleNetwork.normalize(bad) == nil, "\(bad)")
        }
    }

    @Test func allowsOnlyListedHttps() {
        let n = ModuleNetwork.domains(["api.dictionaryapi.dev", "*.open-meteo.com", "localhost"])
        func ok(_ s: String) -> Bool { n.allows(URL(string: s)!) }
        #expect(ok("https://api.dictionaryapi.dev/api/v2/entries/en/rollout"))
        #expect(ok("https://API.dictionaryapi.dev"))
        #expect(ok("wss://api.dictionaryapi.dev/socket"))
        #expect(ok("https://api.open-meteo.com/v1/forecast"))
        #expect(!ok("https://open-meteo.com/"))                     // зірочка — лише піддомени
        #expect(!ok("http://api.dictionaryapi.dev/"))                // лише https
        #expect(!ok("https://evil.dictionaryapi.dev/"))
        #expect(!ok("https://api.dictionaryapi.dev.evil.com/"))
        #expect(!ok("https://user:pw@api.dictionaryapi.dev/"))
        #expect(!ok("https://localhost/"))                           // некоректний запис не дозволяє нічого
        #expect(!ok("file:///Users/x/lebase/me/med/a.md"))
        #expect(!ok("https://example.com/"))
        #expect(!ModuleNetwork.off.allows(URL(string: "https://api.dictionaryapi.dev/")!))
        #expect(ModuleNetwork.any.allows(URL(string: "http://example.com/")!))
        #expect(!ModuleNetwork.any.allows(URL(string: "file:///etc/passwd")!))
    }

    @Test func contentRules() throws {
        #expect(ModuleNetwork.any.contentRules == nil)
        func rules(_ n: ModuleNetwork) throws -> [[String: [String: String]]] {
            try JSONSerialization.jsonObject(with: Data(try #require(n.contentRules).utf8)) as! [[String: [String: String]]]
        }
        let off = try rules(.off)
        #expect(off.count == 2 && off.allSatisfy { $0["action"]?["type"] == "block" })
        let d = try rules(.domains(["api.dictionaryapi.dev"]))
        #expect(d.count == 6)
        let ignores = d.dropFirst(2).compactMap { $0["trigger"]?["url-filter"] }
        #expect(ignores.contains(#"^https://api\.dictionaryapi\.dev(:[0-9]+)?[/?#]"#))
        // WebKit не компілює регулярки з «|» — тоді панель лишилась би без правил.
        #expect(!(try #require(ModuleNetwork.off.contentRules)).contains("|"))
        #expect(!(try #require(ModuleNetwork.domains(["a.dev", "*.b.dev"]).contentRules)).contains("|"))
        #expect(ModuleNetwork.off.ruleListId != ModuleNetwork.domains(["a.dev"]).ruleListId)
        #expect(ModuleNetwork.domains(["a.dev"]).ruleListId == ModuleNetwork.domains(["a.dev"]).ruleListId)
    }

    @Test func widenedAndProblems() throws {
        #expect(ModuleNetwork.widened(from: nil, to: .domains(["api.dictionaryapi.dev"])) == "мережа: api.dictionaryapi.dev")
        #expect(ModuleNetwork.widened(from: .domains(["a.dev"]), to: .domains(["a.dev", "b.dev"])) == "мережа: b.dev")
        #expect(ModuleNetwork.widened(from: .domains(["a.dev", "b.dev"]), to: .domains(["a.dev"])) == nil)
        #expect(ModuleNetwork.widened(from: .domains(["a.dev"]), to: .any) == "мережа: будь-які адреси")
        #expect(ModuleNetwork.widened(from: .any, to: .domains(["a.dev"])) == nil)
        #expect(ModuleNetwork.widened(from: .off, to: nil) == nil)
        let m = try man(#""network":["api.dictionaryapi.dev","localhost"]"#)
        #expect(m.problems(folder: "english") == ["«localhost» у network — не домен (лише імʼя на кшталт api.example.com, без localhost та IP)"])
        let old = try man("")
        #expect(ModuleImportReview.keptRights(from: m, to: m).contains("Мережа: api.dictionaryapi.dev (як було)"))
        #expect(ModuleProposal.rightsChanges(from: old, to: m) == ["мережа: api.dictionaryapi.dev"])
    }

    @Test func sections() throws {
        let old = try man("")
        #expect(old.sections == nil && old.panelSections.isEmpty && old.resolveSection("review") == nil)
        let m = try man(#""sections":[{"id":"review","title":"Повторення"},{"id":"words","title":"Слова"},{"id":"settings","title":"X"},{"id":"words","title":"Дубль"},{"id":"","title":"Порожній"}]"#)
        #expect(m.panelSections.map(\.title) == ["Повторення", "Слова"])
        #expect(m.resolveSection(nil) == "review")
        #expect(m.resolveSection("words") == "words")
        #expect(m.resolveSection("gone") == "review")
        #expect(m.resolveSection("settings") == "review")
    }
}
