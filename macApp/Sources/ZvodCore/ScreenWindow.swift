import Foundation

/// FB-01b: вікно на екрані для «Інше вікно…» у відгуку — з `CGWindowListCopyWindowInfo` (словники з ключами `kCGWindow*`).
/// Підпис — «App — назва»; без дозволу «Запис екрана» macOS не віддає назви чужих вікон — тоді лише назва аппки.
public struct ScreenWindow: Equatable, Sendable {
    public let id: UInt32
    public let app: String
    public let title: String

    public init(id: UInt32, app: String, title: String) { self.id = id; self.app = app; self.title = title }

    public var label: String { title.isEmpty ? app : "\(app) — \(title)" }

    /// Службові процеси системи, чиї «вікна» — шпалери, меню, Dock, сповіщення, а не вікна для знімка.
    static let system: Set<String> = ["Window Server", "Dock", "Control Center", "SystemUIServer", "Notification Center",
                                      "NotificationCenter", "Spotlight", "WindowManager", "Wallpaper", "TextInputMenuAgent",
                                      "Screenshot", "screencapture", "loginwindow"]

    /// Звичайні вікна інших аппок у порядку на екрані (згори вниз): шар 0, непрозорі, не менші за 80 × 50,
    /// не власного процесу (`ownPID` — вікна Lebase знімаються самі, без дозволу) і не службові. Ключі — як у CG:
    /// `kCGWindowNumber`, `kCGWindowOwnerName`, `kCGWindowOwnerPID`, `kCGWindowName`, `kCGWindowLayer`,
    /// `kCGWindowAlpha`, `kCGWindowBounds` {Width, Height}. Не більше `limit`.
    public static func list(_ info: [[String: Any]], ownPID: Int32, limit: Int = 12) -> [ScreenWindow] {
        var out: [ScreenWindow] = []
        for w in info {
            guard let id = (w["kCGWindowNumber"] as? NSNumber)?.uint32Value,
                  let app = (w["kCGWindowOwnerName"] as? String)?.trimmingCharacters(in: .whitespaces), !app.isEmpty,
                  !system.contains(app) else { continue }
            if let pid = (w["kCGWindowOwnerPID"] as? NSNumber)?.int32Value, pid == ownPID { continue }
            if let layer = (w["kCGWindowLayer"] as? NSNumber)?.intValue, layer != 0 { continue }
            if let alpha = (w["kCGWindowAlpha"] as? NSNumber)?.doubleValue, alpha < 0.05 { continue }
            if let b = w["kCGWindowBounds"] as? [String: Any] {
                let width = (b["Width"] as? NSNumber)?.doubleValue ?? 0, height = (b["Height"] as? NSNumber)?.doubleValue ?? 0
                if width < 80 || height < 50 { continue }
            }
            let title = ((w["kCGWindowName"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            out.append(ScreenWindow(id: id, app: app, title: title))
            if out.count >= limit { break }
        }
        return out
    }
}
