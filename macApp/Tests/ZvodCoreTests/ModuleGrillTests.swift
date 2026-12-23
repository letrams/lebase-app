import Foundation
import Testing
@testable import ZvodCore

/// Розпитування перед планом, референси й `brief.md` (modules.md «Розпитування», «Референси», «Опис і правила»).
@Suite struct ModuleGrillTests {
    func tmp() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("grill-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func write(_ root: URL, _ rel: String, _ text: String = "x") throws {
        let u = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: u)
    }

    // MARK: Теми

    @Test func topicLineIsParsedAndHidden() {
        let r = ModuleChat.parse("""
        @@ Дані || 2
        Тепер про дані.
        ?? Звідки брати слова? || з файлу в базі || введу сам
        ?? Як часто оновлювати? || щодня || раз на тиждень
        """)
        #expect(r.topic == ModuleChat.Topic(title: "Дані", left: 2))
        #expect(r.topic?.label == "Дані · лишилось ще 2 теми")
        #expect(r.body == "Тепер про дані.")
        #expect(r.questions.count == 2 && r.questions[0].options.first == "з файлу в базі")
    }

    @Test func topicLabels() {
        #expect(ModuleChat.Topic(title: "Вигляд і дії", left: 0).label == "Вигляд і дії · остання тема")
        #expect(ModuleChat.Topic(title: "Мета", left: 1).label == "Мета · лишилось ще 1 тема")
        #expect(ModuleChat.Topic(title: "Мета", left: 3).label == "Мета · лишилось ще 3 теми")
    }

    @Test func topicWithoutQuestionsIsDropped() {
        // Поступ має сенс лише над питаннями: у відповіді з планом рядок «@@» не показуємо.
        let r = ModuleChat.parse("@@ Вигляд і дії || 0\nОсь план.")
        #expect(r.topic == nil && r.body == "Ось план.")
    }

    @Test func topicLeftIsClamped() {
        #expect(ModuleChat.parse("@@ Мета || 12 тем\n?? Для чого? || для себе").topic?.left == ModuleChat.topics.count)
        #expect(ModuleChat.parse("@@ Мета\n?? Для чого? || для себе").topic == ModuleChat.Topic(title: "Мета", left: 0))
    }

    // MARK: Відповіді і «Досить питань»

    @Test func answersKeepQuestionContext() {
        let qs = [ModuleChat.Question(text: "Скільки слів на день?", options: ["10", "20"]),
                  ModuleChat.Question(text: "Коли нагадувати?", options: ["о 9:00", "не треба"])]
        #expect(ModuleChat.answerText(qs, answers: ["Скільки слів на день?": ["10"], "Коли нагадувати?": ["не треба"]])
                == "Скільки слів на день? → 10\nКоли нагадувати? → не треба")
        #expect(ModuleChat.answerText([qs[0]], answers: ["Скільки слів на день?": ["20"]]) == "20")
    }

    @Test func multiSelectQuestions() {
        // «на що дивитись агенту» — кілька варіантів одразу.
        let r = ModuleChat.parse("@@ Логіка || 1\n?? Коли готувати? || заздалегідь || по епіку\n??+ На що дивитись? || назва, статус || опис і коментарі || код у репо")
        #expect(r.questions.map(\.multi) == [false, true])
        #expect(r.questions[1].text == "На що дивитись?" && r.questions[1].options.count == 3)
        #expect(!ModuleChat.autoSends(r.questions))
        #expect(ModuleChat.autoSends([r.questions[0]]))
        var a: [String: [String]] = [:]
        a = ModuleChat.toggle(r.questions[1], option: "код у репо", in: a)
        a = ModuleChat.toggle(r.questions[1], option: "назва, статус", in: a)
        a = ModuleChat.toggle(r.questions[0], option: "заздалегідь", in: a)
        a = ModuleChat.toggle(r.questions[0], option: "по епіку", in: a)   // звичайне — заміна
        // Порядок — як у варіантах, не як клікали.
        #expect(ModuleChat.answerText(r.questions, answers: a) == "Коли готувати? → по епіку\nНа що дивитись? → назва, статус, код у репо")
        a = ModuleChat.toggle(r.questions[1], option: "код у репо", in: a)
        a = ModuleChat.toggle(r.questions[1], option: "назва, статус", in: a)
        #expect(a["На що дивитись?"] == nil)
    }

    @Test func answerPairsForBubble() {
        // MOD-01e: надіслана пачка — питання сірим, вибір після; звичайний текст не розбирається.
        let p = ModuleChat.answerPairs("Звідки брати курс? → НБУ\nЯкі валюти? → USD, EUR, PLN")
        #expect(p?.count == 2)
        #expect(p?[1].question == "Які валюти?")
        #expect(p?[1].answer == "USD, EUR, PLN")
        #expect(ModuleChat.answerPairs("USD, EUR") == nil)
        #expect(ModuleChat.answerPairs("зроби так → і так\nа ще оце") == nil)
    }

    @Test func staleAnswersFromOtherBatchDontCount() {
        // 2 вибори з минулої пачки + 2 нові давали «4 з 4».
        let qs = ["А?", "Б?", "В?", "Г?"].map { ModuleChat.Question(text: $0, options: ["x", "y"]) }
        let stale: [String: [String]] = ["Старе 1?": ["x"], "Старе 2?": ["y"], "А?": ["x"], "Б?": ["y"]]
        #expect(ModuleChat.answered(qs, answers: stale) == 2)
    }

    @Test func skipButtonOnlyWhileAsking() {
        #expect(ModuleChat.canSkipQuestions(ModuleChat.parse("@@ Мета || 3\n?? Для чого? || для себе || для команди")))
        #expect(!ModuleChat.canSkipQuestions(ModuleChat.parse("Готово, думаю над планом.")))
        // План з питанням про мережу поруч — це вже не розпитування.
        let withPlan = ModuleChat.parse("""
        ```plan
        {"name": "Курс", "rows": []}
        ```
        ?? Модулю потрібен api.monobank.ua — дозволити? || так || ні
        """)
        #expect(!ModuleChat.canSkipQuestions(withPlan))
    }

    // MARK: Референс

    @Test func refBlockIsParsedAndHidden() {
        let r = ModuleChat.parse("""
        Подивився скриншот.
        ```ref
        {"see": "Канбан з трьома колонками", "take": ["колонки за статусом", " "], "skip": "кольорові мітки — у Lebase це чипи сфер"}
        ```
        ?? Правильно зрозумів референс? || так || поправлю
        """)
        #expect(r.ref?.see == "Канбан з трьома колонками")
        #expect(r.ref?.take == ["колонки за статусом"])
        #expect(r.ref?.skip == ["кольорові мітки — у Lebase це чипи сфер"])   // рядок замість масиву — теж приймаємо
        #expect(r.body == "Подивився скриншот.")
        #expect(r.questions.first?.options == ["так", "поправлю"])
    }

    @Test func emptyOrBrokenRefIsIgnored() {
        #expect(ModuleChat.parse("```ref\n{\"see\": \"\", \"take\": []}\n```").ref == nil)
        #expect(ModuleChat.parse("```ref\nне json\n```\nтекст").ref == nil)
    }

    // MARK: Припущення в плані

    @Test func planAssumptions() {
        let r = ModuleChat.parse("""
        ```plan
        {"name": "Звички", "rows": [{"label": "Логіка", "value": "день зараховано, якщо всі галочки"}],
         "assumptions": ["тиждень починається з понеділка", "  "]}
        ```
        """)
        #expect(r.plan?.assumed == ["тиждень починається з понеділка"])
        // Старий план без припущень розбирається, як і раніше.
        #expect(ModuleChat.parse("```plan\n{\"name\": \"A\", \"rows\": []}\n```").plan?.assumed == [])
    }

    // MARK: Промпти

    @Test func askPromptGrillsBeforePlan() {
        let p = ModuleChat.askPrompt("хочу трекер звичок")
        for t in ModuleChat.topics { #expect(p.contains("«\(t)»")) }
        #expect(p.contains("@@ <назва теми>"))
        #expect(p.contains(ModuleChat.enoughText))
        #expect(p.contains("```ref") && p.contains("```data") && p.contains("```plan"))
        #expect(p.contains("\"assumptions\""))
        #expect(p.contains("ПЕРШИЙ варіант — той, який радиш ти"))
        // Хто оновлює дані: скрипт (завжди, коли є API), агент або скрипт + агент; ключ — лише через картку плану.
        #expect(p.contains("Скрипт (sync.js у модулі, без агента)") && p.contains("Скрипт + агент"))
        #expect(p.contains("навіть якщо це джерело вже підключене"))
        #expect(p.contains("\"secrets\"") && p.contains("Сам ключ НЕ проси в розмові"))
        #expect(p.contains(".lebase/modules/<id>/data/"))
        #expect(p.contains("## Скрипт синку (`sync.js`)"))   // специфікація скрипта — у тому ж промпті
        #expect(p.range(of: "СПЕРШУ РОЗПИТАЙ")!.lowerBound < p.range(of: "```plan")!.lowerBound)
    }

    @Test func buildPromptAsksForBrief() {
        #expect(ModuleChat.buildPrompt.contains(ModuleBrief.file))
        #expect(ModuleChat.buildPrompt.contains("lebase_module_sync_run") && ModuleChat.buildPrompt.contains("\"by\": \"script\""))
        for s in ["## Мета", "## Дані", "## Правила", "## Як працює", "## Припущення", "## Референси"] {
            #expect(ModuleChat.buildPrompt.contains(s))
        }
    }

    @Test func changePromptReadsBriefFirst() throws {
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id": "english", "name": "Англійська", "version": 3, "apiVersion": 1, "placement": {"tab": true}, "reads": [], "writes": []}"#.utf8))
        for p in [ModuleProposal.prompt(m, request: "додай вимову", worktree: "/tmp/wt"),
                  ModuleProposal.followUp(m, request: "ще транскрипцію", worktree: "/tmp/wt", toVersion: 4)] {
            #expect(p.contains("/tmp/wt/.lebase/modules/english/brief.md"))
            #expect(p.contains(ModuleBrief.derivedMark))
            #expect(p.contains("?? Питання || варіант || варіант"))
            #expect(p.contains("lebase_module_sync_run") && p.contains("worktree"))   // полагоджений скрипт перевіряється з копії
        }
        // Прохання в першому рядку — тред модуля показує його як моє повідомлення.
        #expect(ModuleProposal.request(fromPrompt: ModuleProposal.prompt(m, request: "додай вимову", worktree: "/tmp/wt")) == "додай вимову")
    }

    @Test func clarifiedRequestIsOneLine() throws {
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id": "english", "name": "Англійська", "version": 3, "apiVersion": 1, "placement": {"tab": true}, "reads": [], "writes": []}"#.utf8))
        let req = ModuleProposal.clarified(request: "сортуй слова\nінакше", answers: [("За чим сортувати?", "за датою"), ("Нові зверху?", "так")])
        #expect(req == "сортуй слова інакше — уточнення: За чим сортувати? → за датою; Нові зверху? → так")
        #expect(ModuleProposal.request(fromPrompt: ModuleProposal.prompt(m, request: req, worktree: "/tmp/wt")) == req)
        #expect(ModuleProposal.clarified(request: " додай ", answers: []) == "додай")
        #expect(ModuleProposal.questions(in: "Це суперечить правилу про 10 слів.\n?? Що лишити? || 10 слів || без ліміту").first?.options == ["10 слів", "без ліміту"])
        #expect(ModuleProposal.questions(in: nil).isEmpty)
    }

    // MARK: Референси: чернетка → папка модуля

    @Test func draftPathsFromMessages() {
        let texts = ["хочу канбан ![](.lebase/runs/drafts/ab12cd34/refs/2026-11-17-kanban-1.png)",
                     "і ще ![](attachments/2026-11-17-other-1.png) ![](.lebase/runs/drafts/ab12cd34/refs/2026-11-17-kanban-1.png)",
                     "Подивись референс ![](.lebase/runs/drafts/ab12cd34/refs/2026-11-17-znimok-1.png)"]
        #expect(ModuleRefs.draftPaths(in: texts) == [".lebase/runs/drafts/ab12cd34/refs/2026-11-17-kanban-1.png",
                                                     ".lebase/runs/drafts/ab12cd34/refs/2026-11-17-znimok-1.png"])
        #expect(ModuleRefs.draftFolder("ab12cd34") == ".lebase/runs/drafts/ab12cd34/refs")
    }

    @Test func adoptMovesRefsIntoModule() throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        let a = ".lebase/runs/drafts/d1/refs/a.png", b = ".lebase/runs/drafts/d1/refs/b.png"
        try write(root, a); try write(root, b)
        try write(root, ".lebase/modules/kanban/manifest.json", "{}")
        let moved = ModuleRefs.adopt([a, b, ".lebase/runs/drafts/d1/refs/gone.png", "attachments/x.png"], moduleId: "kanban", root: root)
        #expect(moved == [".lebase/modules/kanban/refs/a.png", ".lebase/modules/kanban/refs/b.png"])
        let fm = FileManager.default
        #expect(fm.fileExists(atPath: root.appendingPathComponent(".lebase/modules/kanban/refs/a.png").path))
        #expect(!fm.fileExists(atPath: root.appendingPathComponent(".lebase/runs/drafts/d1").path))   // чернетка спорожніла — прибрано
        #expect(ModuleRefs.list(moduleId: "kanban", root: root) == moved)
    }

    @Test func adoptNeverLeavesDraftRoot() throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        try write(root, "tasks.md")
        #expect(ModuleRefs.adopt(["tasks.md", ".lebase/runs/drafts/../../../tasks.md"], moduleId: "m", root: root).isEmpty)
        #expect(FileManager.default.fileExists(atPath: root.appendingPathComponent("tasks.md").path))
    }

    @Test func discardAndSweep() throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        try write(root, ".lebase/runs/drafts/old/refs/a.png")
        try write(root, ".lebase/runs/drafts/new/refs/b.png")
        try write(root, ".lebase/runs/drafts/gone/refs/c.png")
        let fm = FileManager.default
        func has(_ id: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(".lebase/runs/drafts/\(id)").path) }
        ModuleRefs.discard(draftId: "gone", root: root)
        ModuleRefs.discard(draftId: "../..", root: root)
        #expect(!has("gone") && has("old") && has("new"))
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -8 * 24 * 3600)],
                             ofItemAtPath: root.appendingPathComponent(".lebase/runs/drafts/old").path)
        ModuleRefs.sweep(root: root)
        #expect(!has("old") && has("new"))
    }

    @Test func buildNoteNamesFinalPlace() {
        #expect(ModuleRefs.buildNote([]) == nil)
        let n = ModuleRefs.buildNote([".lebase/runs/drafts/d1/refs/a.png"])
        #expect(n?.contains(".lebase/runs/drafts/d1/refs/a.png") == true && n?.contains("refs/a.png") == true)
    }

    @Test func privateSourceIsRefused() throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        try write(root, "me/med/scan.png"); try write(root, "notes/sketch.png")
        #expect(ModuleRefs.isPrivateSource(root.appendingPathComponent("me/med/scan.png"), root: root, privatePaths: ["me/med"]))
        #expect(!ModuleRefs.isPrivateSource(root.appendingPathComponent("notes/sketch.png"), root: root, privatePaths: ["me/med"]))
    }

    // MARK: brief.md

    @Test func briefReadAndDisplay() throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        #expect(ModuleBrief.read(moduleId: "english", root: root) == nil)
        try write(root, ".lebase/modules/english/brief.md", "  \n")
        #expect(ModuleBrief.read(moduleId: "english", root: root) == nil)
        try write(root, ".lebase/modules/english/brief.md", "# Англійська\n\n> складено з коду, перевір\n\n## Мета\nВчити 10 слів щодня.\n")
        let b = try #require(ModuleBrief.read(moduleId: "english", root: root))
        #expect(ModuleBrief.isDerived(b) == false)   // позначка має бути першим рядком
        #expect(ModuleBrief.display(b) == "## Мета\nВчити 10 слів щодня.")
        #expect(ModuleBrief.isDerived("> складено з коду, перевір\n\n## Мета\nx"))
        #expect(!ModuleBrief.isDerived("## Мета\nx"))
    }

    @Test func installCheckWantsBrief() throws {
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id": "habits", "name": "Звички", "version": 1, "apiVersion": 1, "placement": {"tab": true}, "reads": [], "writes": []}"#.utf8))
        let without = ModuleInstallCheck.report(manifest: m, issues: [], shots: nil, data: [], expectsData: false, brief: false)
        #expect(!without.canEnable && without.blocker == "немає brief.md — опису і правил модуля")
        #expect(ModuleInstallCheck.report(manifest: m, issues: [], shots: nil, data: [], expectsData: false, brief: true).canEnable)
        // Модуль не з розмови створення — опису не вимагаємо.
        #expect(ModuleInstallCheck.report(manifest: m, issues: [], shots: nil, data: [], expectsData: false).canEnable)
    }

    // MARK: Ключі й id у плані

    @Test func planSecretsAndGate() {
        let withSecrets = """
        ```data
        {"source": "Jira API", "kind": "external", "sample": [], "need": "API-токен Jira"}
        ```
        ```plan
        {"name": "Спринт", "rows": [], "id": "Sprint-Load", "secrets": [{"id": "token", "title": "API-токен Jira", "hint": "Account → Security"}, {"id": "Bad Id", "title": "x"}]}
        ```
        """
        let r = ModuleChat.parse(withSecrets)
        #expect(r.plan?.moduleId == "sprint-load")
        #expect(r.plan?.neededSecrets.map(\.id) == ["token"])   // ключ з негодящим id відкидається
        // Ключа немає — «потрібен доступ»; ключ у Keychain — можна створювати (дані перевірить запуск скрипта).
        #expect(ModuleCreate.gate([r]) == .needsAccess("API-токен Jira"))
        #expect(ModuleCreate.gate([r], secretsReady: true) == .ready)
        // Без ключів у плані введений «ключ» нічого не відкриває.
        let noSecrets = ModuleChat.parse("```data\n{\"source\": \"x\", \"kind\": \"external\", \"sample\": [], \"need\": \"доступ\"}\n```\n```plan\n{\"name\": \"A\", \"rows\": []}\n```")
        #expect(ModuleCreate.gate([noSecrets], secretsReady: true) == .needsAccess("доступ"))
        // Без придатного id ключі нема куди покласти.
        #expect(ModuleChat.parse("```plan\n{\"name\": \"A\", \"rows\": [], \"id\": \"../x\", \"secrets\": [{\"id\": \"t\", \"title\": \"T\"}]}\n```").plan?.neededSecrets.isEmpty == true)
    }

    @Test func scriptPlanDoesNotNeedSample() {
        // Відкритий API: у розмові агент без мережі, зразка немає — дані перевірить запуск скрипта (перевірка 17.11).
        let r = ModuleChat.parse("""
        ```data
        {"source": "open-meteo.com", "kind": "external", "sample": [], "need": ""}
        ```
        ```plan
        {"name": "Погода", "rows": [], "id": "weather", "sync": "script"}
        ```
        """)
        #expect(r.plan?.byScript == true && r.data?.scriptNote != nil)
        #expect(ModuleCreate.gate([r]) == .ready)
        // Той самий план без "sync" (оновлює агент) — як і раніше, чекає зразка.
        let agent = ModuleChat.parse("```data\n{\"source\": \"x\", \"kind\": \"external\", \"sample\": []}\n```\n```plan\n{\"name\": \"A\", \"rows\": [], \"sync\": \"agent\"}\n```")
        #expect(ModuleCreate.gate([agent]) == .noSample)
        // Скрипт з ключем: без ключа — ні, навіть із "sync": "script".
        let keyed = ModuleChat.parse("```plan\n{\"name\": \"A\", \"rows\": [], \"id\": \"a\", \"sync\": \"script+agent\", \"secrets\": [{\"id\": \"t\", \"title\": \"T\"}]}\n```")
        #expect(ModuleCreate.gate([keyed]) == .noSample && ModuleCreate.gate([keyed], secretsReady: true) == .ready)
        #expect(ModuleChat.askPrompt("x").contains("дозволу на мережу не проси"))
    }

    @Test func buildLineAboutSecrets() {
        var p = ModuleChat.Plan(name: "Спринт", rows: [])
        #expect(ModuleCreate.secretsLine(p, missing: []) == nil)
        p.id = "sprint"
        #expect(ModuleCreate.secretsLine(p, missing: []) == "id модуля — рівно «sprint» (папка .lebase/modules/sprint/).")
        p.secrets = [.init(id: "token", title: "API-токен Jira")]
        let have = ModuleCreate.secretsLine(p, missing: []) ?? ""
        #expect(have.contains("Ключі вже в Keychain: token") && !have.contains("Ключів ще немає"))
        let none = ModuleCreate.secretsLine(p, missing: ["token"]) ?? ""
        #expect(none.contains("Ключів ще немає: token") && none.contains("запуск на реальних даних пропусти"))
    }

    @Test func installCheckWithScript() throws {
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id": "rates", "name": "Курс", "version": 1, "apiVersion": 1, "placement": {"tab": true}, "reads": [], "writes": ["rates/**"], "network": ["bank.gov.ua"], "sync": {"by": "script", "every": "1h"}}"#.utf8))
        func entry(ok: Bool, reason: String?) -> ModuleSyncEntry {
            var e = ModuleSyncEntry(at: Date(), status: ok ? .ok : .error, note: ok ? "оновлено 3" : "НБУ відповів 500", by: "script")
            e.reason = reason
            return e
        }
        let data = [ModuleInstallCheck.DataFile(path: "rates/today.md", records: 3)]
        #expect(ModuleInstallCheck.report(manifest: m, issues: [], shots: nil, data: data, expectsData: true, script: entry(ok: true, reason: nil)).canEnable)
        let broken = ModuleInstallCheck.report(manifest: m, issues: [], shots: nil, data: [], expectsData: true, script: entry(ok: false, reason: "script"))
        #expect(!broken.canEnable && broken.failures.contains("скрипт синку впав: НБУ відповів 500"))
        // Немає ключа («або без ключа») чи мережі — не привід не вмикати і не привід казати «дані порожні».
        #expect(ModuleInstallCheck.report(manifest: m, issues: [], shots: nil, data: [], expectsData: true, script: entry(ok: false, reason: "secret")).canEnable)
        #expect(ModuleInstallCheck.report(manifest: m, issues: [], shots: nil, data: [], expectsData: true, script: entry(ok: false, reason: "offline")).canEnable)
    }

    @Test func scriptDataFolderCountsAsModuleData() throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id": "rates", "name": "Курс", "version": 1, "apiVersion": 1, "placement": {"tab": true}, "reads": [], "writes": ["rates/**"], "sync": {"by": "script"}}"#.utf8))
        try write(root, ".lebase/modules/rates/data/raw.md", "- USD 41.5\n- EUR 45.1\n")
        try write(root, ".lebase/modules/rates/manifest.json", "{}")
        let files = ModuleInstallCheck.dataFiles(m, lebase: root)
        #expect(files == [ModuleInstallCheck.DataFile(path: ".lebase/modules/rates/data/raw.md", records: 2)])   // код модуля даними не рахується
    }

    @Test func gitignoreForRawData() {
        #expect(ModuleScriptPolicy.ignoringData(".lebase/runs/\n") == ".lebase/runs/\n# сирі дані модулів Lebase — знімок джерела, тягнеться скриптом заново\n.lebase/modules/*/data/\n")
        #expect(ModuleScriptPolicy.ignoringData("a\n.lebase/modules/*/data/\n") == nil)
        #expect(ModuleScriptPolicy.ignoringData("")?.hasSuffix(".lebase/modules/*/data/\n") == true)
    }

    @Test func mcpSyncRunText() {
        #expect(LebaseMCP.syncRunText(.init(ok: true, note: "оновлено 3", files: 1)).hasPrefix("Скрипт пройшов: оновлено 3."))
        #expect(LebaseMCP.syncRunText(.init(ok: true, note: "", files: 0)).contains("нічого не записав"))
        let secret = LebaseMCP.syncRunText(.init(ok: false, note: "Додай ключ", reason: "secret", log: ["крок 1"]))
        #expect(secret.contains("Бракує ключа") && secret.contains("крок 1"))
        // Пробний запуск з копії зміни модуля: нічого не записано, видно, що записав би.
        let dry = LebaseMCP.syncRunText(.init(ok: true, note: "оновлено", files: 1, dry: true, wouldWrite: ["fixme/usd.md (29 Б)"]))
        #expect(dry.contains("Пробний запуск з копії пройшов") && dry.contains("У базу нічого не записано") && dry.contains("fixme/usd.md (29 Б)"))
        #expect(LebaseMCP.tools.first { $0.name == "lebase_module_sync_run" }?.properties["worktree"] != nil)
        #expect(LebaseMCP.toolNames(readOnly: true).contains { $0.hasSuffix("lebase_module_sync_run") } == false)
        #expect(LebaseMCP.toolNames(readOnly: false).contains { $0.hasSuffix("lebase_module_sync_run") })
    }

    // MARK: Експорт

    @Test func exportTakesBriefButNotRefs() {
        #expect(ModulePackage.excluded("brief.md") == nil)
        #expect(ModulePackage.excluded("refs/2026-11-17-kanban-1.png") == "референси")
        #expect(ModulePackage.excluded("panel.html") == nil)
    }
}
