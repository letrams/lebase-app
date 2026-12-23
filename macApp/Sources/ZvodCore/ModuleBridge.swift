import Foundation

/// Зони модуля (`docs/specs/module-zones.md`): що модуль просить у `placement` і що аппка справді вміє показати.
public enum ModuleZone: String, CaseIterable, Sendable {
    case tab, today, commands, quick, menubar

    /// Аппка показує цю зону. quick — з 20.11 (MOD-12a): режим у ⌥Space, якщо є `quick` і `panel.html`.
    public var works: Bool { true }

    public var title: String {
        switch self {
        case .tab: return "вкладка в меню"
        case .today: return "блок на «Сьогодні»"
        case .commands: return "команди в ⌘K"
        case .quick: return "режим ⌥Space"
        case .menubar: return "рядок у menu bar"
        }
    }
}

public enum ModuleZones {
    /// Усе, що модуль просить (разом із зонами, яких аппка не показує).
    public static func requested(_ m: ModuleManifest) -> [ModuleZone] {
        var out: [ModuleZone] = []
        if m.placement.tab == true { out.append(.tab) }
        if m.placement.today == true { out.append(.today) }
        if m.placement.commands == true || !(m.commands ?? []).isEmpty, m.placement.commands != false { out.append(.commands) }
        if m.placement.quick == true { out.append(.quick) }
        if m.placement.menubar == true { out.append(.menubar) }
        return out
    }

    /// Зони, які аппка покаже (картка підключення, чипи місць): лише ті, що працюють, і з потрібним файлом —
    /// вкладка без panel.html, блок без widget.html, ⌘K без команд і menu bar без файлу `menubar` не показуються.
    public static func visible(_ m: ModuleManifest) -> [ModuleZone] {
        requested(m).filter { z in
            guard z.works else { return false }
            switch z {
            case .tab: return m.panel != nil
            case .today: return m.widget != nil
            case .commands: return !(m.commands ?? []).isEmpty
            case .menubar: return m.menubar.map { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? false
            case .quick: return m.quick.map { !$0.mode.trimmingCharacters(in: .whitespaces).isEmpty } == true && m.panel != nil
            }
        }
    }

    /// MOD-12a: модулі з режимом у ⌥Space — увімкнені, зона видна і не вимкнена людиною; до 2 (решта — лише «/»).
    public static func quickModes(_ manifests: [ModuleManifest], states: [ModuleState]) -> [ModuleManifest] {
        manifests.filter { m in
            guard let st = states.first(where: { $0.id == m.id }), st.enabled, st.quick ?? true else { return false }
            return visible(m).contains(.quick)
        }
    }

    /// «/сл» → модуль, чий режим починається з «сл» (без регістру); «/» без літер — nil.
    public static func slashMode(_ text: String, in modes: [ModuleManifest]) -> ModuleManifest? {
        guard text.hasPrefix("/") else { return nil }
        let q = text.dropFirst().trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return nil }
        return modes.first { ($0.quick?.mode.lowercased() ?? "").hasPrefix(q) }
    }
}
