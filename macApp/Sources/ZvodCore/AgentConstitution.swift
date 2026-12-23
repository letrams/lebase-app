import Foundation

/// Спільні правила агента аппки — перший шар `--append-system-prompt` кожного запуску з черги (`docs/specs/agent.md`,
/// «Конституція»). Промпти задач (`AgentJobKind.prompt`, `ModuleSync`, `InboxSuggestion`…) їх не повторюють, лише своє.
/// Одноразові JSON-виклики (онбординг, «Сфери словами» — `AgentAccess.textOnlyArgs`) її не отримують.
/// Формат відповіді, який задає сама задача (блок ```source```, «один рядок»), важливіший за загальний стиль — це сказано в тексті.
public enum AgentConstitution {
    /// Розділи; тест `AgentConstitutionTests` перевіряє, що їх слова не повертаються в промпти задач.
    public enum Part: CaseIterable, Sendable { case base, git, conversation }

    /// Які розділи цьому запуску.
    /// - `git` — усім, крім Збору: скіл Збору комітить сам (`зводка дд.мм …`). Але коли коміт зі sandbox не вийде або
    ///   пушити нікуди (`appCommits`: історія бази поза папкою — база в iCloud, `BaseHistory`; або немає remote) — і Збору:
    ///   крок «Коміт» скіла він пропускає, комітить аппка після ходу (18.12).
    /// - `conversation` (стиль відповіді, «Зроблено», `?? питання`) — розмовам з людиною. Службові ходи з власним
    ///   форматом (синк модуля, пропозиції inbox, пошук і проба джерела, модулі зі своїми блоками) — без нього.
    public static func parts(for job: AgentJobKind, appCommits: Bool = false) -> [Part] {
        if job.isZvodka { return appCommits ? [.base, .git] : [.base] }
        return isConversation(job) ? [.base, .git, .conversation] : [.base, .git]
    }

    /// Збору — комітить аппка: історія бази поза її папкою (sandbox агента туди не пише) або remote немає.
    public static func appCommitsZvodka(placement: BaseHistory.Placement, hasRemote: Bool) -> Bool {
        switch placement {
        case .external, .missing: return true
        case .inside, .none: return !hasRemote
        }
    }

    public static func isConversation(_ job: AgentJobKind) -> Bool {
        switch job {
        case .zvodka, .moduleCreate, .moduleChange: return false
        case .task, .reply, .thread, .inbox, .priority: return true
        case .custom(let p):
            return !(ModuleSync.moduleId(inPrompt: p) != nil || p.hasPrefix(AppPrompts.moduleResetMarker)
                     || p.hasPrefix(InboxSuggestion.marker) || p.hasPrefix(SourceQuick.marker) || p.hasPrefix(SourceQuick.probeMarker))
        }
    }

    /// Текст для `--append-system-prompt`. `privatePaths` — `PrivatePaths.agentDeny` (заборону тримають і deny-правила, `AgentPrivacy`).
    /// `jira` — у базі є знімки Jira (`projects/*/jira-dump*.json`, вбудоване джерело): агенту — читати їх, а не MCP.
    /// `tailsOff` — Хвости вимкнено (SET-09, 21.11): задач не ставити й не закривати, хвостів не пропонувати.
    /// `appCommits` — Збору теж не комітити (див. `parts`).
    public static func text(for job: AgentJobKind, privatePaths: [String], jira: Bool = false, tailsOff: Bool = false,
                            appCommits: Bool = false) -> String {
        let priv = privatePaths.isEmpty ? "me/med" : privatePaths.joined(separator: ", ")
        var lines: [String] = []
        for part in parts(for: job, appCommits: appCommits) {
            switch part {
            case .base:
                lines += [
                    "Ти — агент аппки Lebase. Працюєш у базі знань людини (поточна папка) за її CLAUDE.md; твою відповідь людина читає в аппці.",
                    "- Не вигадуй: бракує фактів — зроби, що можеш, і скажи, чого бракує.",
                    "- Приватне (\(priv)) не читай і не згадуй.",
                    "- Формат відповіді, заданий у завданні, важливіший за ці загальні правила.",
                ]
                if tailsOff {
                    lines.append("- Хвости вимкнено: tasks.md не правь (не став, не закривай, не коментуй задачі) і не пропонуй хвостів; що варто запамʼятати — нотаткою в inbox/.")
                }
                if jira {
                    lines.append("- Задачі Jira — спершу знімок projects/<сфера>/jira-dump*.json (Lebase оновлює його сама); Jira MCP — лише для того, чого там немає (коментарі, історія), і лише читати.")
                }
            case .git:
                lines.append(job.isZvodka
                    ? "- Git: крок «Коміт» скіла пропусти — не комітити і не пушити, коміт зробить аппка після ходу. Про коміт і push у відповіді не пиши."
                    : "- Git: не комітити і не пушити — коміт і push зробить аппка після ходу.")
            case .conversation:
                lines += [
                    "- Відповідай коротко: спершу головне (2–3 пункти), деталі нижче, без вступів.",
                    "- Змінив файли бази чи щось назовні — окремим абзацом «Зроблено: …» зі шляхами чи лінками.",
                    "- Потрібне рішення людини — одне питання останнім рядком: `?? <питання> || <варіант> || <варіант>` (до 3 варіантів, рекомендований першим). Немає питання — не закінчуй відповідь знаком «?».",
                ]
                if !tailsOff {
                    lines.append("- Просять зробити з розмови хвіст чи задачу — tasks.md сам не правь: закінчи відповідь блоком ```task — по рядку на задачу, до 5 (дедлайн словами, «#сфера», якщо не та, що в розмові); людина додасть їх в аппці. Те, що людина вже відхилила в цій розмові, не пропонуй знову.")
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Фрази, які мають жити лише тут (тест: жоден промпт задачі їх не містить).
    public static let ownedPhrases = ["не комітити", "не коміть", "коміт зробить аппка", "правилами CLAUDE.md", "Відповідай коротко", "Зроблено: …", "?? <питання>"]
}

/// Вбудований плагін аппки для `claude -p` (`--plugin-dir`): скіли, які аппка дає агенту, не кладучи їх у базу (рішення 19.11 —
/// база лишається нотатками людини). Зараз — `lebase-module` (`ModuleSkill.text`). Папка — в Application Support аппки,
/// переписується, коли текст змінився (нова версія аппки).
public enum AgentPlugin {
    public static let name = "lebase"

    /// Файли плагіна: шлях від кореня → вміст.
    public static var files: [String: String] {
        [
            ".claude-plugin/plugin.json": #"{"name": "\#(name)", "description": "Скіли аппки Lebase для агента", "version": "\#(ModuleAPI.version).\#(ZvodkaSkill.version)"}"# + "\n",
            "skills/\(ModuleSkill.name)/SKILL.md": ModuleSkill.text,
            "skills/\(ZvodkaSkill.name)/SKILL.md": ZvodkaSkill.text,
        ]
    }

    /// Записати відсутнє чи застаріле. true — щось змінено.
    @discardableResult
    public static func install(at dir: URL) throws -> Bool {
        var changed = false
        for (rel, text) in files {
            let u = dir.appendingPathComponent(rel)
            if let cur = try? String(contentsOf: u, encoding: .utf8), cur == text { continue }
            try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: u, atomically: true, encoding: .utf8)
            changed = true
        }
        return changed
    }

    /// Як агенту назвати скіл у промпті: плагінні скіли Claude Code — з префіксом плагіна.
    public static var moduleSkillRef: String { "\(name):\(ModuleSkill.name)" }
}
