# Дизайн-система і спільні компоненти

Канвас «Lebase — дизайн» (приватне полотно Claude Design, не опубліковане): токени і компоненти — колишній артборд «Стиль: токени і компоненти» (зі сторінки «Дизайн v2», 08.11 розкладеної по нумерованих сторінках; де він тепер — зміст на «1. Огляд»).

Знак, іконки, сплеш, шкала типографіки і повна таблиця токенів кіту ↔ `Z.*` (темна і світла) — `brand.md`.

## Мета

Один вигляд у всіх вікнах і обох темах; нові екрани збираються з наявних компонентів, а не з системних контролів.

## Правила

- **Шрифти** — лише `.z(size:weight:design:)`: Inter, `.monospaced` → JetBrains Mono (`Support/Fonts`, OFL, реєструє `ZFonts.register()`; без бандла — системний). Не `.system(size:)`.
- **Кольори** — лише з `Z` (`Theme.swift`): `Z.window/sidebar/surface/raised`, `Z.text/text2/muted/faint`, `Z.line/hairline`, `Z.accent` #FF7A45 + `Z.accentText` для тексту, статуси `Z.blue/green/yellow/red`. Не `Color.accentColor` і не системні `NSColor`: токени динамічні, світла тема — ті самі ролі інвертовані (`AppTheme`: темна / світла / системна, типово темна, перемикач у налаштуваннях); поза таблицею кіту — `Z.popover`, `Z.track`, `Z.onAccent`, `Z.purple`, `Z.well`.
- **Акцент** — лише головна дія, вибране і «агент питає».
- **Слова:** у UI «Збір» / «Зібрати зараз», не «/zvodka» (скіл і коміти `зводка дд.мм` лишаються).
- **Компоненти:** `PillButtonStyle` (типовий стиль кнопок у головному вікні; вимкнена — прозорість 0,4, з 30.11), `IconButtonStyle`, `ZFieldStyle`, `Card`, `Chip`, `ComposerChip`, `.surface()`.

## Поле агента

Одне скрізь — `AgentComposer` (+ `ComposerState`): скріпка, пігулка, кругла ↑, чипи-дії, проєкт, модель (`AgentRunner.model` → `--model`) і «думати довше» (`thinkLonger` → `--effort xhigh`). ⌥Space-панель повторює його вручну (`QuickPanelView`).

Поповер «Параметри» (`RunParams.swift`, `ParamsChip`):

- «Агент може» = `AgentRunner.access` (`AgentAccess`): усе → `--dangerously-skip-permissions`, база → `acceptEdits`, лише читати → `default` без інструментів запису (не `plan`: той вмикає plan mode, `agent.md`); /zvodka з «лише читати» йде з acceptEdits.
- «Зовнішні дії» = `external` (`AgentExternal`): лише чернетки / з підтвердженням / самостійно → `--append-system-prompt`, на /zvodka не діє. «З підтвердженням» — агент закінчує відповідь блоком ```` ```external {service, target, verb, text} ```` (`ExternalAction`), аппка показує `ExternalActionCard` у треді й на «Агенті»: «Надіслати» = «Підтверджую: …» в ту ж сесію, «Змінити» — чернетка в поле, вирішене — `ExternalHandled`.
- Також рядки «Проєкт», «Модель», «Автосинк після запуску», «Думати довше» і «Додати файли з бази…» (`ComposerState.files` → `BaseFiles.message` дописує до повідомлення); на чипі — «Параметри · N» за кількістю файлів.

## Вкладка «Агент»

Розмови: `AgentConversations.group` (ядро) збирає їх з `.lebase/runs` (тред = розмова, усі /zvodka — одна розмова «Збір», `reply` чіпляється за сесією), `AgentRunner.conversations` підміняє активні запуски живими, `transcript(_:)` — кроки ходу.

## Навігація

`AppModel.navStyle` (`NavStyle`: бічна панель / іконки / вкладки / авто — вкладки вужче `NavStyle.autoThreshold` 1280 pt, інакше бічна панель; < 1100 pt (`compactBelow`) — компакт за будь-якого вибору; ⌘⌥S по колу вкладки → бічна панель → іконки, з «Авто» — на вкладки), `SideNav` і тулбар з назад/вперед (`tabBack`/`tabForward`) у `MainWindow`; вибір — `NavStylePicker` у налаштуваннях і кроком «Вигляд» онбордингу.

## Menu bar

`MenuBarExtra(.window)` з власною панеллю `MenuBarMenu` (рядки `MenuRowStyle`, після дії ховає своє вікно через `WindowReader`). `lebase://debug/menu` показує її у звичайному вікні для скріншотів, бо іконка часто за вирізом.
