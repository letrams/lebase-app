import Foundation
import Testing
@testable import ZvodCore

@Suite struct ClaudeUpdateTests {
    @Test func parsesVersions() {
        #expect(SemVer("2.1.319")?.numbers == [2, 1, 319])
        #expect(SemVer("v1.0.8")?.numbers == [1, 0, 8])
        #expect(SemVer("1.1.0-beta.2")?.prerelease == ["beta", "2"])
        #expect(SemVer("2.0.0+build.7")?.description == "2.0.0")
        #expect(SemVer("") == nil)
        #expect(SemVer("abc") == nil)
        #expect(SemVer("1..2") == nil)
        #expect(SemVer("1.2.3-") == nil)
    }

    @Test func comparesNumerically() {
        #expect(SemVer("1.0.8")! < SemVer("1.1.2")!)
        #expect(SemVer("1.0.10")! > SemVer("1.0.9")!)
        #expect(SemVer("2.1")! == SemVer("2.1.0")!)
        #expect(SemVer("2.0.0")! > SemVer("1.99.999")!)
    }

    @Test func comparesPrerelease() {
        #expect(SemVer("1.1.0-beta.1")! < SemVer("1.1.0")!)
        #expect(SemVer("1.1.0-beta.1")! > SemVer("1.0.9")!)
        #expect(SemVer("1.0.0-alpha")! < SemVer("1.0.0-alpha.1")!)
        #expect(SemVer("1.0.0-alpha.1")! < SemVer("1.0.0-alpha.beta")!)
        #expect(SemVer("1.0.0-beta.2")! < SemVer("1.0.0-beta.11")!)
        #expect(SemVer("1.0.0-beta")! < SemVer("1.0.0-rc.1")!)
    }

    @Test func isNewer() {
        #expect(SemVer.isNewer("1.1.2", than: "1.0.8"))
        #expect(!SemVer.isNewer("1.0.8", than: "1.0.8"))
        #expect(!SemVer.isNewer("1.0.7", than: "1.0.8"))
        #expect(!SemVer.isNewer(nil, than: "1.0.8"))
        #expect(!SemVer.isNewer("щось", than: "1.0.8"))
    }

    @Test func detectsInstall() {
        #expect(ClaudeInstall.detect(path: "/opt/homebrew/bin/claude",
                                     resolved: "/opt/homebrew/Caskroom/claude-code@latest/2.1.319/claude") == .homebrewCask("claude-code@latest"))
        #expect(ClaudeInstall.detect(path: "/usr/local/bin/claude", resolved: "/usr/local/Cellar/claude-code/2.1.0/bin/claude") == .homebrewFormula("claude-code"))
        #expect(ClaudeInstall.detect(path: "/Users/o/.nvm/versions/node/v22/bin/claude",
                                     resolved: "/Users/o/.nvm/versions/node/v22/lib/node_modules/@anthropic-ai/claude-code/cli.js") == .npm)
        #expect(ClaudeInstall.detect(path: "/Users/o/.local/bin/claude", resolved: "/Users/o/.local/share/claude/versions/2.1.319") == .native)
        #expect(ClaudeInstall.detect(path: "/Users/o/.claude/local/claude", resolved: "/Users/o/.claude/local/node_modules/@anthropic-ai/claude-code/cli.js") == .native)
        #expect(ClaudeInstall.detect(path: "/somewhere/claude", resolved: "/somewhere/claude") == .unknown)
    }

    @Test func updateCommands() {
        #expect(ClaudeInstall.homebrewCask("claude-code").updateCommand(claude: "/x/claude") == ["brew", "upgrade", "--cask", "claude-code"])
        #expect(ClaudeInstall.npm.updateCommand(claude: "/x/claude") == ["npm", "install", "-g", "@anthropic-ai/claude-code@latest"])
        #expect(ClaudeInstall.native.updateCommand(claude: "/x/claude") == ["/x/claude", "update"])
    }

    @Test func registryAndCache() {
        #expect(ClaudeLatest.parseRegistry(Data(#"{"name":"@anthropic-ai/claude-code","version":"2.1.320"}"#.utf8)) == "2.1.320")
        #expect(ClaudeLatest.parseRegistry(Data("<html>".utf8)) == nil)
        #expect(ClaudeLatest.parseRegistry(Data(#"{"version":"latest"}"#.utf8)) == nil)
        let now = Date(timeIntervalSince1970: 1_000_000)
        #expect(ClaudeLatest.isDue(nil, now: now))
        let fresh = ClaudeLatest(version: "1", checkedAt: now.addingTimeInterval(-3600))
        let stale = ClaudeLatest(version: "1", checkedAt: now.addingTimeInterval(-86400))
        let freshDue = ClaudeLatest.isDue(fresh, now: now)
        let staleDue = ClaudeLatest.isDue(stale, now: now)
        #expect(freshDue == false)
        #expect(staleDue == true)
    }

    @Test func healthWarnsAboutNewVersion() {
        var f = HealthFacts(); f.profiles = [ProfileAuth(spheres: ["Особисте"])]
        f.claudeVersion = "1.0.8"; f.claudeLatest = "1.1.2"; f.claudeInstall = .homebrewCask("claude-code")
        let item = HealthCheck.evaluate(f).first { $0.id == "claude-version" }
        #expect(item?.level == .warning)
        #expect(item?.title == "Claude Code 1.0.8 — є 1.1.2")
        #expect(item?.fix == .updateClaude && item?.fixTitle == "Оновити")
        #expect(item?.version == "1.1.2")
        #expect(HealthSnooze.options(for: item!).contains(.version))
        // Та сама або старша — нічого; без Claude Code — лише блокер.
        f.claudeLatest = "1.0.8"
        #expect(!HealthCheck.evaluate(f).contains { $0.id == "claude-version" })
        f.claudeLatest = "1.1.2"; f.claudeFound = false
        #expect(!HealthCheck.evaluate(f).contains { $0.id == "claude-version" })
    }

    @Test func versionSnoozeEndsWithNextVersion() {
        var f = HealthFacts(); f.profiles = [ProfileAuth(spheres: ["Особисте"])]
        f.claudeVersion = "1.0.8"; f.claudeLatest = "1.1.2"
        let item = HealthCheck.evaluate(f).first { $0.id == "claude-version" }!
        let sn = HealthSnooze().snoozing(item, .version)
        #expect(HealthCheck.visibleWarnings([item], snooze: sn, today: "2026-11-09").isEmpty)
        f.claudeLatest = "1.2.0"
        let next = HealthCheck.evaluate(f).first { $0.id == "claude-version" }!
        #expect(HealthCheck.visibleWarnings([next], snooze: sn, today: "2026-11-09").count == 1)
    }

    @Test func settingsSubtitleShowsNewVersion() {
        #expect(ClaudeEngine.subtitle(found: true, version: "2.1.319", profile: nil, latest: "2.2.0") == "Claude Code 2.1 · є нова: 2.2.0")
        #expect(ClaudeEngine.subtitle(found: true, version: "2.1.319", profile: nil, latest: "2.1.319") == "Claude Code 2.1")
    }
}
