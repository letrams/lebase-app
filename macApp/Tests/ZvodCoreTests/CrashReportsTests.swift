import Foundation
import Testing
@testable import ZvodCore

@Suite struct CrashReportsTests {
    let sample = #"{"app_name":"Lebase","bundleID":"dev.letrams.lebase"}"# + "\n" + #"{ "exception" : {"codes":"0x1","type":"EXC_BREAKPOINT","signal":"SIGTRAP"}, "path" : "/Users/olena/Projects/lebase/me/med/x.md", "home" : "/Users/olena/Library" }"#

    @Test func onlyOurProcesses() {
        #expect(CrashReports.isOurs("Lebase-2026-11-17-230133.ips"))
        #expect(CrashReports.isOurs("lebase-mcp-2026-11-17-230133.ips"))
        #expect(!CrashReports.isOurs("LebaseHelper-2026-11-17-230133.ips"))
        #expect(!CrashReports.isOurs("ServiceExtension-2026-11-16-195031.ips"))
    }

    @Test func titleFromException() {
        #expect(CrashReports.title(sample, file: "Lebase-2026-11-17-230133.ips") == "Lebase впала · EXC_BREAKPOINT (SIGTRAP)")
        #expect(CrashReports.title("{}", file: "lebase-mcp-2026.ips") == "lebase-mcp впав")
    }

    @Test func sanitizeHidesPaths() {
        let s = CrashReports.sanitize(sample, home: "/Users/olena", lebase: "/Users/olena/Projects/lebase", privatePaths: ["me/med"])
        #expect(s.contains("‹приватне›/x.md") && s.contains("~/Library") && !s.contains("olena"))
    }

    @Test func findsNewReportsOnly() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("crash-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["Lebase-2026-11-17-230133.ips", "Other-2026-11-17-230133.ips", "Lebase-2026-11-17-230133.txt"] {
            try "x".write(to: dir.appendingPathComponent(n), atomically: true, encoding: .utf8)
        }
        #expect(CrashReports.find(in: dir, since: Date(timeIntervalSinceNow: -60)).map(\.url.lastPathComponent) == ["Lebase-2026-11-17-230133.ips"])
        #expect(CrashReports.find(in: dir, since: Date(timeIntervalSinceNow: 60)).isEmpty)
    }
}
