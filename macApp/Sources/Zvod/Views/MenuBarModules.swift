import SwiftUI
import ZvodCore

/// Числа модулів для блоку «МОДУЛІ» в menu bar (OUT-02c): файли `manifest.menubar` перечитуються, коли меню відкривається, —
/// не в body і без відкритої панелі модуля.
@MainActor
final class ModuleBadgeState: ObservableObject {
    static let shared = ModuleBadgeState()
    @Published private(set) var badges: [String: ModuleBadge] = [:]

    func refresh(_ model: AppModel) {
        let root = model.lebase.root
        let list = model.enabledModules.filter { ModuleZones.visible($0).contains(.menubar) }
        Task.detached(priority: .userInitiated) {
            var out: [String: ModuleBadge] = [:]
            for m in list { out[m.id] = ModuleBadge.load(m, lebase: root) }
            await MainActor.run { [out] in if self.badges != out { self.badges = out } }
        }
    }
}

extension AppModel {
    /// OUT-02c: до 3 модулів із зоною menu bar за порядком вкладок; помилка синку — «не оновилось».
    func menuBarModuleRows(_ badges: [String: ModuleBadge]) -> [ModuleMenuBar.Row] {
        let order = tabOrder
        return ModuleMenuBar.rows(enabledModules.map { m in
            .init(manifest: m, state: moduleState(m.id), badge: badges[m.id],
                  syncFailed: m.sync != nil && syncStatus(for: m.id).ok == false, needsLogin: ModuleLogins.shared.needsLogin(m))
        }, order: order)
    }
}
