import Foundation

/// Промпти дрібних запусків агента з UI (пошук у Базі й Мітах, блок «Сьогодні», перенос і вивчення бази, імпорт,
/// модуль із шаблону, скидання прогресу модуля). Раніше жили рядками у View; тепер тут — з тестом
/// `AgentConstitutionTests.promptsDontRepeat`. Спільні правила (не комітити, стиль, питання, приватне) — у `AgentConstitution`.
public enum AppPrompts {
    /// «Спитати агента» в пошуку вкладки «База».
    public static func searchBase(_ q: String) -> String {
        "Знайди в базі lebase: «\(q)». Коротко: що про це є і що вирішили, з лінками на файли (meetings/, tasks.md, people/, .lebase/threads/). Нічого не змінюй."
    }

    /// «Спитати агента» в пошуку вкладки «Міти».
    public static func searchMeetings(_ q: String) -> String {
        "Знайди в мітах lebase (meetings/): «\(q)». Коротко: які міти, що вирішили, з лінками на файли. Нічого не змінюй."
    }

    /// «Хочу інакше» в налаштуваннях вбудованого блоку «Сьогодні».
    public static func todayBlockWish(title: String, text: String) -> String {
        "Блок «\(title)» на «Сьогодні» в Lebase: хочу «\(text)». Якщо це можна зробити налаштуваннями блоку в .lebase/today.json (поле options блоку) — зроби і скажи одним реченням. Якщо ні — запропонуй блок-модуль за скілом \(AgentPlugin.moduleSkillRef) (не створюй без мого «так»)."
    }

    /// План переносу наявної бази під формат lebase (онбординг «Перебудувати», Налаштування → База «Перезібрати під формат…»).
    /// `kind` — що це за нотатки (Obsidian, Markdown…); nil — без вступу (база вже давно підключена).
    public static func restructure(kind: String?) -> String {
        let intro = kind.map { "Ця база — мої нотатки (\($0)), її щойно підключено до Lebase. " } ?? ""
        return intro + "Запропонуй перенос під формат lebase (tasks.md по сферах, meetings/, people/, projects/<код>/, inbox/): план «було → стане» у .lebase/restructure-plan.md — що куди переїде, що лишиться. Нічого не переноси і не видаляй: перенос — лише після мого «так», в окремій гілці lebase/restructure, оригінал не чіпаю."
    }

    /// Онбординг «Працювати як є»: описати структуру чужої бази в її CLAUDE.md.
    public static func adaptStructure(kind: String) -> String {
        "Ця база — мої нотатки (\(kind)), її щойно підключено до Lebase. Нічого не переноси: вивчи структуру (де задачі, міти, люди, проєкти, щоденник) і запиши її коротко в розділ «## Структура» файлу CLAUDE.md у корені бази (створи, якщо немає), щоб агент і збір працювали з нею як є."
    }

    /// Онбординг: імпорт з експорту Google Tasks / Keep / Notion.
    public static func importExport(path: String) -> String {
        "Імпортуй у базу з експорту \(path) (Google Tasks / Keep / Notion або папка з нотатками): задачі — у tasks.md у відповідні сфери з джерелом «(дд.мм, імпорт)», нотатки — Markdown у projects/<код>/ за сферою (не ясно — inbox/) з позначкою «(імпорт)». Оригінал лише читай — не змінюй і не видаляй. Нічого не дублюй з того, що вже є в базі. Підсумок — що і куди."
    }

    /// Онбординг, крок «План»: модуль із шаблону без розпитувань.
    public static func moduleFromTemplate(_ t: ModuleTemplate) -> String {
        "Створи модуль Lebase без уточнень: \(t.prompt). Пиши за скілом \(AgentPlugin.moduleSkillRef), \"origin\": \"template\", дані — у нову папку бази. Якщо модуль з таким id уже є — нічого не роби. Відповідь — одне речення."
    }

    /// Онбординг, «+ Попросити свій» (ONB-08): модуль за описом людини, без розпитувань (вона вже сказала, що хоче).
    public static func moduleFromWords(_ text: String) -> String {
        "Створи модуль Lebase без уточнень за описом людини: «\(TasksEditor.singleLine(text))». Пиши за скілом \(AgentPlugin.moduleSkillRef), дані — у нову папку бази, назва українською. Відповідь — одне речення."
    }

    /// Маркер скидання прогресу — за ним `LebaseMCP.wants` і конституція впізнають службовий хід модуля.
    public static let moduleResetMarker = "[скинути прогрес модуля "

    /// id модуля з промпту скидання прогресу.
    public static func moduleResetId(inPrompt p: String) -> String? {
        guard p.hasPrefix(moduleResetMarker), let end = p.firstIndex(of: "]") else { return nil }
        let id = String(p[p.index(p.startIndex, offsetBy: moduleResetMarker.count)..<end])
        return id.isEmpty ? nil : id
    }

    /// «Скинути прогрес» модуля без своєї команди (MOD-06): лише в межах writes.
    public static func moduleReset(id: String, name: String, writes: [String]) -> String {
        """
        \(moduleResetMarker)\(id)] Скинь прогрес модуля Lebase «\(name)»: обнули лічильники, повторення, статистику.
        Самі записи (слова, нотатки, дані) не видаляй. Пиши ЛИШЕ у \(writes.joined(separator: ", ")). Модуль (.lebase/modules/\(id)/) не змінюй.
        Відповідь — один рядок: що скинуто.
        """
    }

    /// MAIN-01e (4): «Перенести з іншого трекера…» з порожніх Хвостів — план «що куди», потім запис після «так».
    /// MAIN-01e (4): вибрали трекер у картці «Задачі вже десь є?» — без питання «звідки»; `path` — експорт, якщо вибрали файл.
    public static func importTasks(from tracker: String, path: String?) -> String {
        """
        [імпорт задач] Хочу перенести свої задачі з \(tracker) в tasks.md.\(path.map { " Експорт: \($0)" } ?? " Експорту-файла немає — скажи, як найпростіше дістати задачі (і зроби сам, якщо можна прочитати локально).") \
        Прочитай і покажи план «що куди»: сфера (секції tasks.md), дата, нотатка — коротким списком. \
        Нічого не записуй, доки я не скажу «так»; потім додай задачі у формат tasks.md з джерелом «(дд.мм, імпорт \(tracker))».
        """
    }

    public static let importTasks = """
    [імпорт задач] Хочу перенести свої задачі з іншого трекера в tasks.md. Спитай одним питанням, звідки \
    (Things, Todoist, Apple Нагадування, Notion, файл .md / .csv) і де лежить експорт, якщо не видно. Прочитай його і покажи план \
    «що куди»: сфера (секції tasks.md), дата, нотатка — коротким списком. Нічого не записуй, доки я не скажу «так»; \
    потім додай задачі у формат tasks.md з джерелом «(дд.мм, імпорт <звідки>)».
    """
}
