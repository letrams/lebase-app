import Foundation
import Testing
@testable import ZvodCore

@Suite struct ScreenWindowTests {
    private func w(_ id: Int, _ app: String, _ title: String? = nil, pid: Int = 10, layer: Int = 0, alpha: Double = 1,
                   size: (Double, Double) = (800, 600)) -> [String: Any] {
        var d: [String: Any] = ["kCGWindowNumber": NSNumber(value: id), "kCGWindowOwnerName": app,
                                "kCGWindowOwnerPID": NSNumber(value: pid), "kCGWindowLayer": NSNumber(value: layer),
                                "kCGWindowAlpha": NSNumber(value: alpha),
                                "kCGWindowBounds": ["Width": NSNumber(value: size.0), "Height": NSNumber(value: size.1)] as [String: Any]]
        if let title { d["kCGWindowName"] = title }
        return d
    }

    @Test func filtersAndLabels() {
        let list = ScreenWindow.list([
            w(1, "Safari", "PR #128"),
            w(2, "Lebase", "Хвости", pid: 99),          // своє — знімається без дозволу, окремо
            w(3, "Window Server", "Menubar"),
            w(4, "Slack", "#web-dev", layer: 25),       // не звичайне вікно
            w(5, "Finder", alpha: 0),
            w(6, "Notes", "tiny", size: (40, 20)),
            w(7, "Slack", "#web-dev"),
            w(8, "Telegram"),                           // без дозволу назви немає
        ], ownPID: 99)
        #expect(list.map(\.id) == [1, 7, 8])
        #expect(list.map(\.label) == ["Safari — PR #128", "Slack — #web-dev", "Telegram"])
    }

    @Test func limit() {
        let list = ScreenWindow.list((1...20).map { w($0, "App\($0)", "x") }, ownPID: 0, limit: 5)
        #expect(list.count == 5)
    }
}
