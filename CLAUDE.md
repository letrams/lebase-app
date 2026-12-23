# CLAUDE.md

Настанови для Claude Code (claude.ai/code) у цьому репозиторії.

## Що це

Lebase — аппка для macOS (menu bar, глобальні клавіші, вікно) поверх особистої бази знань: git-репозиторію з md-файлами. Своєї БД немає: файли бази — єдине джерело правди, аппка їх читає, пише і комітить. Агент — Claude Code CLI, який аппка запускає в папці бази. Що вміє аппка — `docs/features.uk.md`.

Розробку зупинено 20.12.2026, код відкрито як завершений проєкт. Нових функцій за замовчуванням не планується.

До 07.11.2026 продукт звався Zvod, і в коді ця назва лишилась: таргети `Zvod` і `ZvodCore`, бінар SwiftPM `Zvod`. У бандлі він `Lebase`, bundle id — `dev.letrams.lebase`. «Збір» в інтерфейсі = `zvodka` у коді й шляхах.

| Папка | Що там |
|---|---|
| `macApp/` | SwiftPM-пакет, тести, скрипти, `Makefile`, `CHANGELOG.md`, `VERSION` |
| `backend/` | Cloudflare Worker: відгуки й анонімна статистика (`backend/README.md`) |
| `releases/` | стрічка Sparkle, її віддає GitHub Pages; пише `make publish`, руками не правити |
| `docs/specs/` | логіка кожного екрана; список — `docs/specs/README.md` |
| `docs/modules-api.md` | API модулів, єдине джерело |
| `design/` | макети в HTML; набір неповний |

Мова інтерфейсу, коментарів і спек — українська. Код, ідентифікатори й повідомлення комітів у цьому репо — англійською. У документах без емодзі.

Шляхи `Sources/…`, `Support/…`, `scripts/…` і команди `make` далі — від `macApp/`.

## Збірка і тести

Потрібні macOS 14+ і Swift; вистачить Command Line Tools, Xcode-проєкту немає.

```bash
cd macApp
swift build
make test                                             # тести ZvodCore (Swift Testing, не XCTest)
make test ARGS="--filter TasksEditorTests"            # одна сюїта
make test ARGS="--filter TasksEditorTests/complete"   # один тест
make coverage         # покриття рядків ZvodCore, найменш покриті файли
make app              # .build/Lebase.app, debug, ad-hoc підпис
make run              # перезібрати бандл і перезапустити аппку
make sandbox          # вигадана база в ~/Projects/lebase-sandbox
make run-sandbox      # аппка на ній; у шапці чип «тестова база»
make module-api       # docs/modules-api.md → Sources/ZvodCore/ModuleAPIDocText.swift
make agent-usage      # контекст і вартість запусків агента за видами
```

- **Тести — через `make test`, не голий `swift test`.** Нова система збірки SwiftPM у CLT часом губить плагін `TestingMacros` на інкрементальній збірці; `make test` збирає в окремій `.build/tests`, повторює спробу, а потім збирає начисто. Пояс фіксований: `TZ=Europe/Kyiv`.
- **Запускати `.build/Lebase.app`, не бінар.** Без бандла немає bundle id: не працюють дозволи TCC, сповіщення, launchd і запуск при вході. Ad-hoc підпис змінюється з кожною збіркою, тож macOS може знову питати «Універсальний доступ».
- **`make run` і `make run-sandbox` закривають запущену Lebase**, зокрема встановлену. `UserDefaults` у пісочниці й звичайного запуску спільні.
- Аппка, відкрита з термінала Claude Code, успадкувала б його `CLAUDE_CONFIG_DIR`; `make run` це прибирає. Руками: `env -u CLAUDE_CONFIG_DIR -u CLAUDECODE open …`.
- **UI перевіряти на пісочниці, не на справжній базі.** Не класти її всередину цього репо: Claude Code підхопить цей файл як батьківський.

**Обмеження тулчейна.** У SDK macOS 27 `@State` — макрос із плагіна `SwiftUIMacros`, якого в CLT немає («plugin for module 'SwiftUIMacros' not found»). Локальний стан тримати в маленьких `ObservableObject` через `@StateObject` (зразки — `Flag`, `RowState`, `SettingsState`). Так само не можна `@Entry` і `@Animatable`. `@StateObject`, `@EnvironmentObject`, `@FocusState`, `@Published` працюють.

### Перевірка без кліків

Лише в dev-збірці з `.build/` і в пісочниці; у релізі ззовні виконуються тільки безпечні маршрути (`URLRoutePolicy`). Повний список — обробник URL у `ZvodApp.swift`.

```bash
open "lebase://run/custom?prompt=…"                         # поставити запуск агента в чергу
open "lebase://settings/<розділ>"
open "lebase://debug/size?w=900&h=700"
open "lebase://debug/limit?kind=usage|credits|auth|daily|off"
open "lebase://debug/offline?on=1"
open "lebase://debug/snapshot?view=window&out=/abs/x.png"   # рендер у PNG, без знімка екрана
```

Якщо на Mac є ще й встановлена Lebase, посилання може піти в неї: цілитись через `open -a <шлях до .build/Lebase.app> "lebase://…"`. Знімок лише вікна аппки — `scripts/shot.sh <out.png> [назва вікна]`.

### Реліз

`make bump PART=minor|patch` → `make release` (підпис Developer ID, нотаризація, DMG) → `make publish` (GitHub Release і `releases/appcast.xml`). Відбиток сертифіката — у `Support/signing.local` (`SIGN_ID = …`), профіль нотаризації — `NOTARY_PROFILE`, ключ EdDSA — у Keychain. Адреса бекенду — `Support/backend.local`; без нього відгук відкриває issue на GitHub, статистика не надсилається. Обидва файли поза git. Номер збірки = 600 + кількість комітів. `make publish` пушить і публікує: лише на прямий запит.

## Архітектура

- `Sources/ZvodCore/` — усе без UI: парсери, редактори, git, записи агента. Переважно чисті функції над рядками й файлами, покрито тестами. **Нову логіку класти сюди і тестувати тут.**
- `Sources/Zvod/` — оболонка на SwiftUI, перевіряється запуском.
- `Sources/LebaseMCP/` — MCP-сервер аппки для агента і хуки (`docs/specs/lebase-mcp.md`).
- `Sources/LebaseScript/` — помічник скриптів модулів: JavaScriptCore без доступу назовні (`docs/specs/module-scripts.md`).

**Стан.** `AppModel` (`@MainActor`, `AppModel.shared`) — єдиний. `LebaseWatcher` (FSEvents) викликає `reloadInBackground()`; полінгу немає. База читається одним знімком `BaseSnapshot.read` поза головним потоком; запізнілий знімок не перезаписує свіжий (`readGen`).

**Запис правки.** `TasksEditor` / `MeetingEditor` — чиста функція `[String] → [String]`, решта файлу не чіпається → `SafeFile` пише, лише якщо файл не змінився після читання; інакше картка «Перечитати і повторити», ніколи не перезапис → відкладений коміт за `commitDelay` (60 с тиші) і push. Поки працює агент, правки стоять у черзі.

**Запуск агента** (`Agent/AgentRunner.swift`, `docs/specs/agent.md`). `AgentJobKind` збирає промпт → `claude -p … --output-format stream-json` у папці бази → `AgentStream` розбирає stdout по рядках. Обробка — `DispatchQueue.main`, не `Task`: порядок подій важливий.
- Запис запуску — `.lebase/runs/<стамп>-<тег>.jsonl`, з нього ж історія і статистика.
- Черга — і на диску (`.lebase/queue.json`). Треди йдуть паралельно (типово до 3), синк модуля — поруч з будь-чим, решта — сама.
- Що змінив запуск — `RunChanges`: різниця `git status` від знімка перед стартом. Запуск комітить лише свої файли.
- Паузи черги: ліміт підписки, кошти, вхід, денний ліміт, офлайн. Задача, що впала на ліміті, повертається на голову черги.
- Системний промпт — `AgentConstitution`; скіли — вбудований плагін `AgentPlugin` (`--plugin-dir`), у базу не пишуться.

**Треди** (`Threads.swift`) — `.lebase/threads/<дата>-<slug>.md`, повідомлення `## ти|агент|помилка · …`. Рядок задачі отримує `<!-- t:<id> -->`. Питання агента — останній рядок `?? питання || варіант || варіант`.

**Вікна.** Аппка — LSUIElement: `MenuBarExtra`, а головне вікно, ⌥Space, перегляд файлів, історія, онбординг і налаштування — власні `NSWindow` / `NSPanel` з контролерами. Головне вікно збирається приховано на старті, тому «показано / переглянуто» рахувати через `.onShown`, а не `onAppear`. Налаштування відкриває `SettingsOpener`: `Settings` зі SwiftUI в accessory-аппці на macOS 27 не працює.

**Модулі** (`docs/specs/modules.md`) — `.lebase/modules/<id>/`: `manifest.json`, `panel.html`, `widget.html`, `settings.json`, `sync.js`. Панель — `WKWebView` з мостом `window.lebase`; кожен доступ перевіряє `ModuleAPI.allowed`. Git-історію модуля читати поза `body`: синхронний git під час розкладки SwiftUI валить аппку.

**Іконка в menu bar.** На Mac з вирізом нова іконка може сховатись за шевроном. Програмно це не виправити: ключі `NSStatusItem Preferred Position` macOS 27 ігнорує. Код позиції не додавати.

## Правила, які легко порушити

**Приватне.** `PrivatePaths` (`config.json` → `private_paths`, типово `me/med`) видно в дереві із замком, але воно не потрапляє в пошук, згадки, ⌘K, модулі і не віддається агенту. Кожен `claude -p` отримує deny-правила `AgentPrivacy`. Зберігати це при будь-якій зміні пошуку, промптів чи мосту модулів. `me/med` агенту заборонено завжди.

**Модулі** ніколи не мають доступу до приватного, git, `.claude/`, `CLAUDE.md`, службового `.lebase/` (крім `modules/*/data/`) і шляхів за межами бази, зокрема через симлінки.

**Секрети** — лише Keychain (`Secrets`, `ModuleSecrets`). Не в конфіг, не в промпт, не в базу, не в лог.

**Дії назовні** (Slack, пошта, Jira) — за вибраним режимом: типово «лише чернетки», «з підтвердженням» дає один дозвіл на дослівний текст (`ExternalApproval`). Збору інструменти запису джерел блокує хук `SourceToolGuard`.

**Вигляд** (`docs/specs/design-system.md`):
- шрифти — лише `.z(size:weight:design:)`, не `.system(size:)`;
- кольори — лише з `Z` (`Theme.swift`), не `Color.accentColor` і не системні `NSColor`;
- акцент — тільки головна дія, вибране і «агент питає»;
- кнопки — `PillButtonStyle` / `IconButtonStyle`, поля — `ZFieldStyle`, картки — `Card` / `.surface()`;
- анімації — через `Motion`, з «Зменшити рух» лише згасання; незворотне — `ConfirmDialog`.

**Екрани мають стабільні ID** (`MAIN-02`, `SET-05`, `ST-41`): вони однакові в коді, спеках, `design/` і CHANGELOG. ID ставиться коментарем над відповідним View.

**Час** — системний пояс Mac (`Calendar.local`, `DateFormats`), нічого зашитого.

## Змінив код — онови в тому ж коміті

- спеку екрана в `docs/specs/` (умови, значення, назви типів);
- `macApp/CHANGELOG.md`, розділ `## Наступна`, якщо зміну видно в аппці: людською мовою, з ID екрана;
- `docs/features.md` і `docs/features.uk.md`, якщо змінилась сама можливість;
- цей файл, якщо застаріло описане тут.

Разом правляться:
- граматика рядка `tasks.md` ↔ `TasksDocument` / `TaskLineParts` ↔ `Tests/ZvodCoreTests/Fixtures.swift`;
- формат `ZvodkaRun` / `ZvodkaFinding`, рядок прогресу, `CalendarFile`, `PriorityFile` ↔ вбудований скіл `ZvodkaSkill.text` (підняти `ZvodkaSkill.version` і дописати `ZvodkaSkill.changes`) ↔ заглушка в `scripts/make-sandbox.py`;
- `docs/modules-api.md` → `make module-api` (тест ловить розбіжність).

Дані в тестах, прикладах, знімках і макетах — лише вигадані.

## Формат бази

Читати перед змінами в парсерах чи записі. Зразок усього формату — `scripts/make-sandbox.py`.

**`tasks.md`** — секції `## <Сфера>`; зашитих сфер у коді немає, назва → код через `SphereAliases`.

```
- [ ] <текст> (дд.мм, <джерело>)
- [ ] <текст> (дд.мм, <джерело>) — коментар дд.мм: <текст>
- [ ] <текст> (дд.мм, <джерело>) — AI дд.мм: <що зроблено, що блокує>
```

- Задача — завжди один рядок; нові — на початок секції.
- Закрита — у `## Закрито`: `- [x] YYYY-MM-DD — <рядок як був> (галочка в аппці HH:MM)`.
- `## AI агенту` — задачі для агента. `## <Сфера> — в циклі, не моє` — булети без чекбоксів.
- Зображення — файл у `attachments/`, лінк у рядку перед джерелом.
- Дедлайн і «чекаю» виводяться з тексту (`DeadlineHint`, `WaitingDetector`), окремого поля немає.

**Решта бази**

| Шлях | Що це |
|---|---|
| `index.md` | лише блок «## Зараз у фокусі» (`IndexFocus`) |
| `inbox/YYYY-MM-DD-HHmm-<slug>.md` | нотатки на розбір |
| `meetings/YYYY-MM-DD-<сфера>-<slug>.md` | frontmatter `date/project/people/source`; «Суть», «Рішення», «Action items» (мої — «**Я:**») |
| `projects/<код>/` | файли сфери, `jira-dump*.json` (поза git) |

**`.lebase/`** — службова папка аппки

| Файл | Що це | У git |
|---|---|---|
| `config.json` | сфери, джерела, вкладки, приватні шляхи, дошки (`LebaseConfig`) | так |
| `threads/` | розмови з агентом | так |
| `zvodka/<стамп>.json`, `zvodka/rules.md` | прогони Збору зі статусами знахідок; правила людини | так |
| `calendar.json`, `priority.json` | події від Збору; порада, що робити першим | так |
| `modules/<id>/` | модулі; `data/` — поза git | так |
| `runs/`, `queue.json`, `stats.json`, `local.json` | журнали запусків, черга, локальна статистика | ні |

Знахідка зі статусом `rejected` не повертається: її `id` стабільний, Збір його враховує.

**Git бази** (не цього репо). Коміти, які пише аппка, — українською, коротко (`хвости: закрито 2`). Push — `Git.sync`: офлайн пропускається, відхилений — `pull --rebase` і повтор, конфлікт — `rebase --abort`, коміт лишається локально.
