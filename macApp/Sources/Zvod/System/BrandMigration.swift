import Foundation
import ZvodCore

/// Zvod → Lebase: новий bundle id (dev.letrams.lebase) — свій домен UserDefaults. Один раз переносимо
/// налаштування зі старого домену і перевстановлюємо розклад під новою назвою LaunchAgent.
@MainActor
enum BrandMigration {
    static let legacyDomain = "dev.letrams.zvod"
    private static let doneKey = "migratedFromZvod"

    static func run() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: doneKey), Bundle.main.bundleIdentifier != legacyDomain else { return }
        if let old = d.persistentDomain(forName: legacyDomain) {
            // Позиції вікон («NSWindow Frame Zvod…») і ключі menu bar не переносимо — інші імена.
            for (k, v) in old where !k.hasPrefix("NS") && d.object(forKey: k) == nil { d.set(v, forKey: k) }
        }
        d.set(true, forKey: doneKey)
        if LaunchAgent.removeLegacy(),
           let data = d.data(forKey: "zvodkaSchedule"),
           let s = try? JSONDecoder().decode(ZvodkaSchedule.self, from: data), s.enabled, !s.times.isEmpty {
            try? LaunchAgent.install(schedule: s, appBundle: Bundle.main.bundleURL)
        }
    }
}
