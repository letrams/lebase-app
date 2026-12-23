import Foundation
import Testing
@testable import ZvodCore

@Suite struct OnboardingTests {
    @Test func suggestionParsesWrappedJSON() throws {
        let text = """
        Ось:
        ```json
        {"role": "Тімлід", "spheres": [{"title": "Робота", "kind": "work", "about": "команда, продукт"},
         {"title": "Фриланс", "kind": "client"}, {"title": "Особисте", "kind": "personal"}], "focus": "Робота", "times": null}
        ```
        """
        let s = try #require(AgentSetupSuggestion.parse(text))
        #expect(s.role == "Тімлід" && s.focus == "Робота" && s.times == nil)
        let sp = s.makeSpheres()
        #expect(sp.map(\.code) == ["robota", "frylans", "osobyste"])
        #expect(sp[0].color == LebaseConfig.palette[0] && sp[1].kind == "client")
        #expect(AgentSetupSuggestion.parse("не JSON") == nil)
        #expect(AgentSetupSuggestion.parse("{\"spheres\": []}") == nil)
    }

    @Test func templateIsReadableByApp() throws {
        let spheres = [LebaseConfig.Sphere(code: "robota", title: "Робота", color: "#7AA7FF", about: "команда"),
                       LebaseConfig.Sphere(code: "me", title: "me", color: "#FBBF24"),
                       LebaseConfig.Sphere(code: "old", title: "Старе", color: "#000000", archived: "2026-01-01")]
        let files = BaseTemplate.files(spheres: spheres, about: .init(role: "Тімлід"))
        let tasks = try #require(files["tasks.md"])
        // Секція — назвою: «Робота» розбором дає той самий код robota (транслітерація в ProjectCode.fromTitle).
        #expect(tasks.contains("## Робота\n") && tasks.contains("## me\n") && !tasks.contains("Старе"))
        let doc = TasksDocument(text: tasks)
        #expect(doc.section(.project(ProjectCode("robota"), notMine: false)) != nil)
        #expect(doc.section(.closed) != nil)
        #expect(IndexFocus.parse(try #require(files["index.md"])).count == 2)
        #expect(files["projects/robota/README.md"] != nil && files["projects/old/README.md"] == nil)
        #expect(files["CLAUDE.md"]!.contains("Моя роль: Тімлід."))
        #expect(files[".gitignore"]!.contains("me/med/"))
    }

    @Test func draftRoundTrip() throws {
        var d = OnboardingDraft()
        d.step = 4; d.path = .existing; d.sync = .icloud
        let back = try JSONDecoder().decode(OnboardingDraft.self, from: JSONEncoder().encode(d))
        #expect(back == d)
    }
}
