import AppKit
import ZvodCore

/// Іконка в Dock (Налаштування → Вигляд): за замовчуванням — лише поки відкрите головне вікно (тоді й ⌘Tab),
/// інакше Lebase живе в menu bar. Бейдж — «?», коли агент питає, інакше кількість у Inbox.
enum DockPolicy: String, CaseIterable, Identifiable {
    case withWindow, always, never
    var id: String { rawValue }

    static var stored: DockPolicy { DockPolicy(rawValue: UserDefaults.standard.string(forKey: "dockPolicy") ?? "") ?? .withWindow }

    @MainActor static var current: DockPolicy {
        get { stored }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "dockPolicy"); apply() }
    }

    @MainActor static func apply() {
        let regular: Bool
        switch current {
        case .always: regular = true
        case .never: regular = false
        case .withWindow: regular = MainWindowController.shared.isVisible
        }
        let want: NSApplication.ActivationPolicy = regular ? .regular : .accessory
        if NSApp.activationPolicy() != want {
            NSApp.setActivationPolicy(want)
            if regular { NSApp.activate(ignoringOtherApps: true) }
        }
        updateBadge()
    }

    @MainActor static func updateBadge() {
        let m = AppModel.shared
        let label: String?
        if Updater.shared.critical != nil { label = "!" }   // MAIN-11c: важливіше за «?» і Inbox
        else if !m.askingThreads.isEmpty || m.agent.history.first?.status == .question { label = "?" }
        else if !m.inbox.isEmpty { label = "\(m.inbox.count)" }
        // SET-10a: нова версія — «↑», коли важливішого («?», Inbox) немає.
        else if Updater.shared.phase.dockBadge(hidden: Updater.shared.hiddenVersion) { label = "↑" }
        else { label = nil }
        if NSApp.dockTile.badgeLabel != label { NSApp.dockTile.badgeLabel = label }
    }
}
