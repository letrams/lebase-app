import Foundation

/// Вбудований скіл Збору (20.11, SET-04d «шар 1»): аппка дає його агенту плагіном (`AgentPlugin`, `lebase:zvodka`), у базу
/// не кладе. Свій скіл у базі (`.claude/skills/zvodka/SKILL.md`, «шар 3») — якщо є, Збір іде за ним; його аппка не
/// оновлює, а пропонує адаптувати, коли вбудований новіший (`basedOn` < `version`). Що шукати й куди класти людина
/// змінює «шаром 2» (`config.zvodka`, `.lebase/zvodka/rules.md`), не скілом.
///
/// Формат, який пише скіл, задає аппка: `ZvodkaRun` / `ZvodkaFinding`, рядок прогресу `ZvodkaRuns.progressMarker`,
/// `CalendarFile`, `PriorityFile` (`AgentJobKind.priorityPrompt` вшито нижче). Змінив формат — онови текст і `version`.
public enum ZvodkaSkill {
    public static let name = "zvodka"
    /// Версія вбудованого скіла; свій скіл у базі пише `based_on: N` у frontmatter.
    public static let version = 9
    /// SET-04d (4): що змінилось у версіях вбудованого — коротко для людини («новий формат статистики, …»).
    public static let changes: [Int: String] = [
        4: "події Календаря як контекст збору",
        7: "з вимкненими Хвостами знахідки йдуть в Inbox",
        8: "звіряє нову задачу зі схожими хвостами",
        9: "продовження між зборами — нове про ту саму знахідку разом зі старим",
    ]

    /// Зміни після `basedOn` до поточної версії одним рядком; немає опису — nil.
    public static func changesSince(_ basedOn: Int?) -> String? {
        let from = basedOn ?? 0
        let list = changes.keys.sorted().filter { $0 > from && $0 <= version }.compactMap { changes[$0] }
        return list.isEmpty ? nil : list.joined(separator: ", ")
    }

    /// Стан скіла (`since`) — у службовій папці аппки, не поруч зі скілом.
    public static let statePath = ".lebase/zvodka/state.json"
    /// Свій скіл у базі.
    public static let basePath = ".claude/skills/zvodka/SKILL.md"
    /// SET-04d (2), 20.11: правка з агентом іде в чернетку поза git — у базу (і в коміт) лише після «Прийняти».
    public static let draftPath = ".lebase/runs/drafts/zvodka-skill.md"
    public static var pluginRef: String { "\(AgentPlugin.name):\(name)" }

    /// Чи в базі свій скіл Збору (тоді Збір іде за ним).
    public static func hasOwn(lebase: URL) -> Bool {
        FileManager.default.fileExists(atPath: lebase.appendingPathComponent(basePath).path)
    }

    /// `based_on: N` зі свого скіла; nil — скіл писали не з вбудованого (або до 20.11).
    public static func basedOn(_ text: String) -> Int? {
        guard text.hasPrefix("---") else { return nil }
        for line in text.split(separator: "\n").dropFirst().prefix(20) {
            if line.hasPrefix("---") { break }
            if line.hasPrefix("based_on:") { return Int(line.dropFirst("based_on:".count).trimmingCharacters(in: .whitespaces)) }
        }
        return nil
    }

    /// Копія вбудованого для бази («Правити з агентом…», перша правка): той самий текст з `based_on`.
    public static var copyForBase: String {
        text.replacingOccurrences(of: "\nname: \(name)\n", with: "\nname: \(name)\nbased_on: \(version)\n")
    }

    /// Команда запуску: свій скіл у базі — `/zvodka`, інакше вбудований `/lebase:zvodka`.
    /// `depth` — глибина першого прогону в днях (MAIN-10c: 7 або «лише за 3 дні»); далі — nil, скіл бере `since`.
    /// `tailsOff` — Хвости вимкнено в Налаштування → Модулі (v7, 21.11): tasks.md не чіпати в жодному режимі.
    public static func command(ownSkill: Bool, mode: String, trigger: String, depth: Int? = nil, tailsOff: Bool = false) -> String {
        "/\(ownSkill ? name : pluginRef) режим=\(mode) запуск=\(trigger)" + (depth.map { " глибина=\($0)" } ?? "") + (tailsOff ? " хвости=вимкнено" : "")
    }

    public static var text: String {
        """
        ---
        name: \(name)
        description: Збір Lebase — прочитати нове з підключених джерел (чати, пошта, міти, календар, трекер) з минулого прогону, розкласти по сферах у знахідки для аппки, оновити календар і пораду. Запускає аппка Lebase командою з аргументами режим=… запуск=….
        version: \(version)
        ---

        <!-- Вбудований скіл Збору аппки Lebase v\(version). Свій варіант — «Налаштування → Збір → Правити з агентом…». -->

        # Збір

        Один прогін = прочитати все нове з моменту `since`, вибрати те, що змінює стан людини (нова задача чи прохання до неї, \
        домовленість, питання до неї, дедлайн, новина по відкритому хвосту), і записати знахідки для аппки. Не стенограма. \
        Не вигадувати: немає факту — немає знахідки.

        Аргументи: `режим=propose|all|auto` (типово propose), `запуск=вручну|розклад` і, лише в першому прогоні, \
        `глибина=N` — скільки днів назад читати. `хвости=вимкнено` — людина вимкнула Хвости: tasks.md не чіпай у жодному \
        режимі, `task` / `update` / `close` лиши `proposed` (аппка покладе їх в Inbox).

        ## 1. Що прочитати перед джерелами

        - `\(statePath)` → `since` (ISO з поясом). Немає файлу (перший прогін) — останні `глибина` днів, без аргументу — 7.
        - `.lebase/config.json`:
          - `spheres[]` — сфери (`code` = секція tasks.md і `projects/<code>/`); `archived` — туди нового не пропонувати.
          - `sources[]` — джерела: `name` (як у `claude mcp list`, `folder:<шлях>` — папка з файлами, `module:<id>` — скрипт-модуль), \
        `role`, `spheres` (куди класти), `routes` (`match` «#канал / папка» → `sphere`), `take` (`mentions` — лише згадки й відповіді \
        людині, `all` — усе нове), `only` — читай лише ці канали / папки / акаунти через кому (немає — усе, де людина є), \
        `enabled: false` — пропустити. Немає жодного запису — читай підключені джерела ролей міти, чати, \
        пошта, календар, задачі.
          - `zvodka.look` — що шукати: \(LebaseConfig.Zvodka.lookAll.map { "`\($0.id)` — \($0.title)" }.joined(separator: ", ")); \
        `zvodka.take` — типове `take`.
          - `jira` — вбудоване джерело Jira: якщо є і `collect` не false, задачі бери зі знімків `projects/*/jira-dump*.json` \
        (оновлює аппка; поле `updated` — що змінилось після `since`). Jira MCP — лише якщо `mcp_extras: true`, і лише читати \
        коментарі та історію змінених задач.
        - `\(MacCalendar.zvodkaPath)` — якщо є: події з Календаря macOS, які аппка читає сама (формат як `.lebase/calendar.json`). \
        Бери з нього, хто і коли зустрічається, як контекст для знахідок (не як задачі); календар через MCP тоді не читай \
        і `.lebase/calendar.json` не пиши.
        - `.lebase/zvodka/rules.md` — правила людини («з #team-dev — у Роботу», «#random — ігнорувати»). Виконуй їх.
        - `.lebase/zvodka/*.json` — минулі прогони: `findings[].id` звідти вже бачені — **не повторюй**, особливо `rejected`. \
        Нерозібрані (`"status": "proposed"`) за 7 днів — людина їх ще не бачила: нове про те саме (продовження, уточнення, \
        зміна домовленості) — не окрема знахідка, а нова з `continues` = `id` тієї старої і зведеним змістом обох \
        (`title` / `comment` — як є тепер, у `quote` — обидві цитати). Стару не чіпай: аппка закриє її разом з новою.
        - `tasks.md` — відкриті хвости і «## Закрито» за 14 днів: з ними звіряєш кожну нову задачу (крок 3), а `update` / `close` посилаються на наявний рядок.
        - Приватні папки з `private_paths` не читай.

        ## 2. Джерела

        Для кожного джерела з `sources[]`, яке треба читати, — лише нове з `since`. Інструменти джерел — тільки читати: нічого не \
        надсилай, не відповідай, не змінюй (аппка це й так блокує).
        Одразу після кожного джерела виконай окрему команду Bash \
        `echo '\(ZvodkaRuns.progressMarker) <name як у sources[].name> · прочитав: <скільки й чого: «214 повідомлень», «38 листів», «3 міти»> · нових: <N>'` \
        (N — скільки знахідок з нього, 0 — теж). Без неї аппка не бачить прогресу.
        Тоді ж перепиши файл прогону (крок 4, той самий файл увесь прогін) зі знахідками, знайденими досі, і `"partial": true` \
        без `finished_at` — людина бачить знахідки до кінця збору. Перед кожним записом перечитай файл: `status` і `edited`, \
        які там уже поставила аппка (не `proposed`), збережи.

        ## 3. Знахідки

        - нове зобовʼязання чи прохання до людини → `task`;
        - новина по відкритому хвосту → `update` (`task` — текст того хвоста до « (дд.мм, …)», `comment` — що нового);
        - хвіст, який уже зроблено → `close`;
        - питання, на яке має відповісти людина → `question`;
        - ідея, посилання, сире → `inbox`.
        Перш ніж записати `task`, звір її з відкритими хвостами тієї ж сфери **за змістом, не за словами**: людина часто вже \
        записала це сама, коротше чи інакше («дати Олені доступ до адмінки» = «доступи Олені»). Те саме і є новина → `update` \
        до того хвоста; те саме без нового → не знахідка (лічильник `skipped`); уже в «Закрито» за 14 днів → не знахідка. \
        Не певна — лиши `task`, але в `similar` впиши текст того хвоста до « (дд.мм, …)»: аппка спитає людину, дописати туди \
        чи завести нову.
        Шум (розсилки, #random, особисте без дії) — не знахідка, лише лічильник `skipped`. Сфера — з `routes`, потім `spheres` \
        джерела, потім за змістом; не певна — без `project`.

        Режими: `propose` — tasks.md і inbox/ не чіпай, усі знахідки `status: "proposed"`. `all` — `task` / `update` / `close` \
        застосуй у tasks.md (формат рядка — CLAUDE.md бази, джерело в дужках — `task_source`), `status: "applied"`; питання й \
        inbox — `proposed`. `auto` — застосуй лише певні, сумнівне — `proposed`.

        ## 4. Файли для аппки

        `.lebase/zvodka/<YYYY-MM-DD-HHmm>.json` (UTF-8):
        ```json
        {"started_at": "<ISO з поясом>", "finished_at": "<ISO>", "mode": "propose",
         "sources": [{"id": "slack", "title": "Slack", "name": "<точно як у sources[].name>", "read": 4, "skipped": 1, "tails": 1, "note": "лише згадки"}],
         "findings": [{"id": "<стабільний id повідомлення: slack:<канал>:<ts>, telegram:<chat>:<msg>, granola:<meeting>:<n>, jira:<key>>",
                       "kind": "task", "project": "<код сфери або null>", "title": "<один рядок>", "task": null, "comment": null,
                       "quote": "<цитата з джерела>", "source": "Slack · DM Олена · 09:12", "task_source": "Slack DM Олена", "status": "proposed",
                       "why": "<до 14 слів: звідки і чому це саме людині — «Андрій згадав тебе в #releases і спитав дату, відповіді ще немає»>",
                       "similar": "<лише для task, коли не певна: текст схожого відкритого хвоста; інакше поле пропусти>",
                       "continues": "<id нерозібраної знахідки минулого прогону, яку ця продовжує; інакше поле пропусти>"}]}
        ```
        У `sources` — кожне джерело, яке мав прочитати; не вдалося — `"error": "<коротко для людини>"` без `read`.
        Останній запис — з `finished_at` і без `partial`.

        `.lebase/calendar.json` — сьогодні й завтра з календаря, якщо календар серед джерел і немає `\(MacCalendar.zvodkaPath)`:
        ```json
        {"generated_at": "<ISO>", "days": [{"date": "YYYY-MM-DD", "note": "вихідний", "events": [{"time": "10:30", "title": "…", "project": "<код або пропусти>"}]}]}
        ```

        Порада, в якому порядку робити хвости:
        \(AgentJobKind.priorityCore)

        `\(statePath)`: `{"since": "<зараз ISO>", "ran_at": "<зараз ISO>"}`.

        ## 5. Коміт і відповідь

        Один коміт `зводка дд.мм: <коротко>` (з `запуск=вручну` — `зводка дд.мм вручну: <коротко>`) і `git push`. Відповідь — одним \
        рядком: скільки знахідок (хвостів, оновлень, питань, в Inbox) і що з джерел не вдалося прочитати.

        """
    }
}

/// Промпти «Правити з агентом…» і «Адаптувати з агентом» (SET-04d). Маркер — за ним хід видно як службовий.
public enum ZvodkaSkillPrompts {
    public static let marker = "[скіл збору]"

    /// SET-04d (2): правка — у чернетці `ZvodkaSkill.draftPath` (копія твого скіла чи вбудованого); людина дивиться зміни і приймає.
    public static func editDraft(_ request: String) -> String {
        """
        \(marker) Зміни процес Збору в чернетці \(ZvodkaSkill.draftPath) — це копія скіла Збору людини, яку вона перегляне \
        і прийме сама: \(request.trimmingCharacters(in: .whitespacesAndNewlines))
        Розділ «Файли для аппки» (формат .lebase/zvodka/*.json, calendar.json, priority.json, рядок прогресу) не ламай — інакше «Сьогодні» лишиться порожнім.
        Що шукати й куди класти — краще правилами в .lebase/zvodka/rules.md; скіл — для змін самого процесу. Інших файлів не змінюй, \
        \(ZvodkaSkill.basePath) не чіпай.
        У відповіді — 2–3 рядки: що змінив.
        """
    }

    /// «Адаптувати з агентом» — теж у чернетку: перенести зміни нового вбудованого, людина бачить різницю і приймає.
    public static func adaptDraft() -> String {
        """
        \(marker) Вбудований скіл Збору оновився до v\(ZvodkaSkill.version). У чернетці \(ZvodkaSkill.draftPath) — копія свого скіла \
        людини: перенеси туди зміни нової версії, збережи її відмінності (свої кроки, джерела, правила), візьми нові вимоги до файлів \
        для аппки, постав у frontmatter `based_on: \(ZvodkaSkill.version)`. Інших файлів не змінюй, \(ZvodkaSkill.basePath) не чіпай. \
        У відповіді — коротко, що взяв з нової версії і що лишив своє.

        Новий вбудований скіл:
        \(ZvodkaSkill.text)
        """
    }

    public static func edit(_ request: String) -> String {
        """
        \(marker) Зміни процес Збору в \(ZvodkaSkill.basePath) (свій скіл людини, на основі вбудованого): \(request.trimmingCharacters(in: .whitespacesAndNewlines))
        Розділ «Файли для аппки» (формат .lebase/zvodka/*.json, calendar.json, priority.json, рядок прогресу) не ламай — інакше «Сьогодні» лишиться порожнім.
        Що шукати й куди класти — краще правилами в .lebase/zvodka/rules.md; скіл — для змін самого процесу. Інших файлів не змінюй.
        У відповіді — 2–3 рядки: що змінив.
        """
    }

    public static func adapt() -> String {
        """
        \(marker) Вбудований скіл Збору оновився до v\(ZvodkaSkill.version). Перенеси його зміни у свій скіл людини \(ZvodkaSkill.basePath): \
        збережи її відмінності (свої кроки, джерела, правила), візьми нові вимоги до файлів для аппки, постав у frontmatter `based_on: \(ZvodkaSkill.version)`. \
        Інших файлів не змінюй. У відповіді — коротко, що взяв з нової версії і що лишив своє.

        Новий вбудований скіл:
        \(ZvodkaSkill.text)
        """
    }
}
