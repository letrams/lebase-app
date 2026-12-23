import Foundation
import Testing
@testable import ZvodCore

struct ProfilePauseTests {
    @Test func pauseOnlyOwnProfile() {
        #expect(ProfilePause.scope(.auth, dir: "/Users/x/.claude-work", appDir: "/Users/x/.claude-lebase") == "/Users/x/.claude-work")
        #expect(ProfilePause.scope(.auth, dir: "", appDir: nil) == nil, "типовий — пауза всієї черги")
        #expect(ProfilePause.scope(.auth, dir: "/Users/x/.claude-lebase", appDir: "/Users/x/.claude-lebase") == nil)
        #expect(ProfilePause.scope(.credits, dir: "/Users/x/.claude-work", appDir: nil) == nil)
        let b = ProfilePause.banner(dir: "/Users/x/.claude-work", spheres: ["Робота"], waiting: 2, others: ["Фриланс", "Особисте"], home: "/Users/x")
        #expect(b.title == "«Робота» на паузі")
        #expect(b.text == "профіль ~/.claude-work не увійшов. 2 задачі чекають; Фриланс і Особисте йдуть далі.")
    }

    @Test func newProfileNameAndURL() {
        #expect(NewProfile.name(" Work ") == "work" && NewProfile.name("acme-2") == "acme-2")
        #expect(NewProfile.name("робота") == nil && NewProfile.name("") == nil && NewProfile.name("-x") == nil)
        #expect(NewProfile.dir("work", home: "/Users/x").path == "/Users/x/.claude-work")
        #expect(NewProfile.loginURL(in: "Opening browser…\nIf it didn't open: https://claude.ai/oauth/authorize?code=1&x=2.\n")?.absoluteString
                == "https://claude.ai/oauth/authorize?code=1&x=2")
        #expect(NewProfile.loginURL(in: "nothing") == nil)
    }

    @Test func profileRows() {
        let rows = ProfileList.rows(found: ["/Users/x/.claude-old", "/Users/x/.claude-work"], assigned: ["work": "/Users/x/.claude-work"],
                                    titles: ["work": "Робота", "free": "Фриланс", "me": "Особисте"], hidden: ["/Users/x/.claude-old"])
        #expect(rows.count == 2)
        #expect(rows[0].dir == nil && rows[0].zvodka && Set(rows[0].spheres) == ["Фриланс", "Особисте"])
        #expect(rows[1].dir == "/Users/x/.claude-work" && rows[1].spheres == ["Робота"])
        var a = ProfileAuth(dir: "/x", spheres: [], loggedIn: true); a.account = "Olena@acme.com"
        var d = ProfileAuth(dir: nil, spheres: [], loggedIn: true); d.account = "olena@acme.com"
        #expect(ProfileList.sameAsDefault(a, default: d))
    }
}
