import Foundation
import Testing
@testable import ZvodCore

@Suite struct URLRoutePolicyTests {
    @Test func releaseDeniesAgentAndDebugRoutes() {
        for path in ["run/custom", "run/inbox", "debug/proposal", "debug/module-say", "debug/snapshot",
                     "debug/panel-text", "debug/module-state", "onboarding/3", "nope"] {
            #expect(URLRoutePolicy.decide(path: path, devBuild: false) == .deny, "\(path)")
        }
    }

    @Test func releaseAllowsNavigationAndFixedActions() {
        for path in ["run/zvodka", "open", "open/tails", "add", "today", "inbox", "zvodka", "settings", "settings/usage",
                     "history", "menu", "thread", "base", "doc", "feedback", "module/import", "debug/check", "module/sync"] {
            #expect(URLRoutePolicy.decide(path: path, devBuild: false) == .allow, "\(path)")
        }
    }

    @Test func releaseStripsAgentParameters() {
        #expect(URLRoutePolicy.decide(path: "module", devBuild: false) == .allowWithout(["enable", "command"]))
        #expect(URLRoutePolicy.decide(path: "module/new", devBuild: false) == .allowWithout(["idea"]))
    }

    @Test func devAllowsEverything() {
        #expect(URLRoutePolicy.decide(path: "run/custom", devBuild: true) == .allow)
        #expect(URLRoutePolicy.decide(path: "debug/proposal", devBuild: true) == .allow)
        #expect(URLRoutePolicy.decide(path: "module", devBuild: true) == .allow)
    }

    @Test func devBuildDetection() {
        #expect(URLRoutePolicy.isDevBuild(bundlePath: "/Users/x/zvod/.build/Lebase.app", arguments: []))
        #expect(URLRoutePolicy.isDevBuild(bundlePath: "/Applications/Lebase.app", arguments: ["x", "--lebase"]))
        #expect(!URLRoutePolicy.isDevBuild(bundlePath: "/Applications/Lebase.app", arguments: ["x"]))
    }

    @Test func safeOutOnlyLebaseFilesInTemp() {
        let temp = URL(fileURLWithPath: "/private/var/folders/ab/T")
        #expect(URLRoutePolicy.safeOut("/private/var/folders/ab/T/lebase-check-eng-1a2b3c4d", temp: temp, devBuild: false)?.lastPathComponent
                == "lebase-check-eng-1a2b3c4d")
        #expect(URLRoutePolicy.safeOut("/private/var/folders/ab/T/lebase-sync-eng-1a2b.json", temp: temp, devBuild: false) != nil)
        for bad in ["/Users/x/Library/LaunchAgents/evil.plist", "/private/var/folders/ab/T/other",
                    "/private/var/folders/ab/T/sub/lebase-check-x", "/private/var/folders/ab/T/../lebase-check-x",
                    "relative/lebase-check-x", ""] {
            #expect(URLRoutePolicy.safeOut(bad, temp: temp, devBuild: false) == nil, "\(bad)")
        }
        #expect(URLRoutePolicy.safeOut(nil, temp: temp, devBuild: false) == nil)
        #expect(URLRoutePolicy.safeOut("/anywhere/x", temp: temp, devBuild: true)?.path == "/anywhere/x")
    }
}
