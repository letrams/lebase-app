import Foundation

/// Форма налаштувань модуля у вкладці модуля (MOD-06, ⚙ у шапці модуля): розділи з `settings[]`,
/// група модуля в меню (MOD-10b), пауза синку і повний вивід запуску (MOD-09a). Чисті функції — UI лише малює.
public enum ModuleSettingsForm {
    /// Розділ форми — картка з заголовком і рядками налаштувань.
    public struct Section: Equatable, Sendable {
        public var title: String
        public var settings: [ModuleManifest.Setting]
    }

    /// Налаштування за `section` у порядку першої появи; без розділу — «Налаштування» (на своєму місці).
    public static func sections(_ settings: [ModuleManifest.Setting]) -> [Section] {
        var out: [Section] = []
        for s in settings {
            let t = s.section?.trimmingCharacters(in: .whitespaces).nilIfEmpty ?? "Налаштування"
            if let i = out.firstIndex(where: { $0.title == t }) { out[i].settings.append(s) }
            else { out.append(Section(title: t, settings: [s])) }
        }
        return out
    }

    // MARK: група (MOD-10b)

    /// Сегмент «Робота / Особисте / Своя…».
    public enum GroupChoice: String, CaseIterable, Sendable {
        case work, personal, custom
        public var title: String {
            switch self {
            case .work: return "Робота"
            case .personal: return "Особисте"
            case .custom: return "Своя…"
            }
        }
    }

    /// Який сегмент вибраний для групи (уже розв'язаної `ModuleMenu.group`): немає групи — жоден.
    public static func groupChoice(_ group: String?) -> GroupChoice? {
        guard let g = group?.trimmingCharacters(in: .whitespaces), !g.isEmpty else { return nil }
        switch g.lowercased() {
        case "робота": return .work
        case "особисте": return .personal
        default: return .custom
        }
    }

    /// Що записати в `ModuleState.group`: та сама, що в маніфесті (чи виведена зі сфери), — nil, щоб лишалась початковою.
    public static func groupOverride(_ value: String?, derived: String?) -> String? {
        guard let v = value?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { return nil }
        if let d = derived, d.lowercased() == v.lowercased() { return nil }
        return v.capitalizedFirst
    }
}

extension ModuleSync {
    /// MOD-09a «ЯКЩО ПОМИЛКА»: «повторити за 1 хв» / «не повторювати».
    public static var retryLabel: String { "повторити за \(Int(retryDelay / 60)) хв" }

    /// Скільки помилок поспіль ставлять синк на паузу до ручного «Продовжити» (MOD-09a «на паузі після 3 помилок поспіль»).
    public static let pauseAfterFailures = 3

    /// Чи ставити синк на паузу після цього запису (`log` — уже з ним, новіші зверху): ✗ за розкладом і або «не повторювати»,
    /// або N помилок поспіль. Ручний запуск і зупинений людиною — ні.
    public static func shouldPause(after e: ModuleSyncEntry, log: [ModuleSyncEntry], policy: ErrorPolicy, scheduled: Bool) -> Bool {
        guard scheduled, e.status == .error else { return false }
        return policy.retries == 0 || failuresInRow(log) >= pauseAfterFailures
    }

    /// «⏸ Оновлення на паузі після 3 помилок поспіль» — або просто «на паузі», якщо поставила людина.
    public static func pauseText(log: [ModuleSyncEntry]) -> String {
        let n = failuresInRow(log)
        guard n > 0 else { return "Оновлення на паузі" }
        if n == 1 { return "Оновлення на паузі після помилки" }
        return "Оновлення на паузі після \(n) \(Plural.uk(n, "помилки", "помилок", "помилок")) поспіль"
    }

    /// «лог» біля рядка журналу (MOD-09a): повний вивід запуску рядками — текст агента, кроки, результат.
    public static func transcript(_ events: [AgentEvent]) -> [String] {
        var out: [String] = []
        for e in events {
            switch e {
            case .text(let t): out += t.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            case .toolUse(let name, let summary): out.append("→ \(name)" + (summary.isEmpty ? "" : " \(summary)"))
            case .toolResult(let isError): if isError { out.append("  ✗ інструмент повернув помилку") }
            case .result(let r):
                out.append(r.success ? "✓ готово" : "✗ \(r.subtype.isEmpty ? "помилка" : r.subtype)")
                if !r.text.isEmpty { out += r.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) }
            case .started, .other: break
            }
        }
        return out
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
