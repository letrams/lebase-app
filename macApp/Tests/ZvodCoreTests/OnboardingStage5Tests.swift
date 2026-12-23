import Foundation
import Testing
@testable import ZvodCore

@Suite struct OnboardingStage5Tests {
    @Test func draftAddSphereBindsSourcesAndFocus() {
        var d = OnboardingDraft()
        d.sources = [.init(name: "slack", role: "chats"), .init(name: "gcal", role: "calendar")]
        let a = d.addSphere(title: " Університет ", kind: "study", color: "#4C8DFF", about: "лекції ", sources: ["gcal"], focus: false)
        #expect(a == "universytet")
        #expect(d.focus == "universytet")
        #expect(d.spheres.first?.about == "лекції" && d.spheres.first?.kind == "study")
        #expect(d.sources[1].spheres == ["universytet"] && d.sources[0].spheres.isEmpty)
        // Код зайнятий у базі або в чернетці — «-2»; «зробити фокусом» перемикає фокус.
        let b = d.addSphere(title: "Університет", kind: nil, color: "#000000", about: nil, sources: [], focus: true, taken: ["x"])
        #expect(b == "universytet-2" && d.focus == "universytet-2")
        #expect(d.addSphere(title: "  ", kind: nil, color: "", about: nil, sources: [], focus: false) == nil)
    }

    @Test func aboutSuggestionFormalAndSources() throws {
        let s = try #require(AboutSuggestion.parse(#"{"roles": ["Тімлід"], "text": "Веду команду.", "language": "uk", "formal": true, "sources": [" README бази ", ""]}"#))
        #expect(s.formal == true && s.sources == ["README бази"])
        var c = AboutContext()
        c.sources = [.init(title: "~/.claude/CLAUDE.md", detail: "роль"), .init(title: "README бази", detail: "сфери")]
        #expect(s.usedSources(in: c).map(\.title) == ["README бази"])
        #expect(AboutSuggestion(sources: ["щось інше"]).usedSources(in: c).count == 2)
        #expect(AboutSuggestion.prompt(c, roles: []).contains("«README бази»"))
    }

    @Test func resumeSummary() {
        var d = OnboardingDraft()
        d.step = 4
        d.about = .init(role: "Тімлід", formal: false)
        d.spheres = [.init(code: "robota", title: "Робота", color: "#000000"), .init(code: "osobyste", title: "Особисте", color: "#000000")]
        d.focus = "robota"
        d.sources = [.init(name: "slack", role: "chats"), .init(name: "gmail", role: "mail", enabled: false)]
        let l = d.resumeLines(agent: "мій Claude, назовні лише чернетки")
        #expect(l.map(\.title) == ["Агент", "Про тебе", "Сфери", "Джерела"])
        #expect(l[1].value == "тімлід, українська, на ти")
        #expect(l[2].value == "Робота (фокус), Особисте")
        #expect(l[3].value == "slack")
        #expect(d.minutesLeft == 3)
        #expect(d.nextStepsSummary == "база, ритм, план")
        d.step = 7
        #expect(d.nextStepsSummary == nil && d.minutesLeft == 1 && d.resumeLines(agent: nil).count == 6)
        d.step = 0
        #expect(d.resumeLines(agent: nil).isEmpty)
    }

    @Test func claudeCandidatesIncludePath() {
        let c = ClaudeCLI.candidates(home: "/Users/x", path: "/Users/x/.nvm/versions/node/v22/bin:/usr/local/bin::/opt/bin").map(\.path)
        #expect(c.first == "/opt/homebrew/bin/claude")
        #expect(c.contains("/Users/x/.nvm/versions/node/v22/bin/claude") && c.contains("/opt/bin/claude"))
        #expect(c.filter { $0 == "/usr/local/bin/claude" }.count == 1)
        #expect(ClaudeCLI.candidates(home: "/h", path: nil).count == 4)
    }
}
