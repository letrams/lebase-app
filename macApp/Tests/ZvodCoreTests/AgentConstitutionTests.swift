import Foundation
import Testing
@testable import ZvodCore

/// Конституція агента (`AgentConstitution`, 19.11): спільні правила — один раз у системному промпті, не в кожному промпті задачі.
@Suite struct AgentConstitutionTests {
    func manifest() throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data("""
        {"id": "rates", "name": "Курс", "version": 1, "apiVersion": 1, "placement": {"tab": true},
         "reads": ["notes/**"], "writes": ["rates/**"], "network": false, "sync": {"by": "agent", "every": "1h"}}
        """.utf8))
    }

    @Test func partsByJob() throws {
        #expect(AgentConstitution.parts(for: .zvodka) == [.base])
        #expect(AgentConstitution.parts(for: .task(text: "x", project: nil)) == [.base, .git, .conversation])
        #expect(AgentConstitution.parts(for: .custom(prompt: "що в мене завтра?")) == [.base, .git, .conversation])
        #expect(AgentConstitution.parts(for: .custom(prompt: ModuleSync.prompt(try manifest()))) == [.base, .git])
        #expect(AgentConstitution.parts(for: .custom(prompt: SourceQuick.probePrompt(server: "s", service: "S"))) == [.base, .git])
        #expect(AgentConstitution.parts(for: .moduleChange(moduleId: "m", worktree: "/w", prompt: "p")) == [.base, .git])
    }

    @Test func text() {
        let chat = AgentConstitution.text(for: .reply(sessionId: "s", text: "так"), privatePaths: ["me/med", "work/hr"])
        #expect(chat.contains("не комітити") && chat.contains("?? <питання>") && chat.contains("Зроблено: …"))
        #expect(chat.contains("me/med, work/hr"))
        let zv = AgentConstitution.text(for: .zvodka, privatePaths: [])
        #expect(!zv.contains("комітити") && !zv.contains("??") && zv.contains("me/med"))
    }

    /// Збір у базі з історією поза папкою (iCloud) чи без remote — комітить аппка: зі sandbox скіл не закомітить (18.12).
    @Test func zvodkaAppCommits() {
        let ext = URL(fileURLWithPath: "/h/history/b.git")
        #expect(AgentConstitution.appCommitsZvodka(placement: .external(ext), hasRemote: true))
        #expect(AgentConstitution.appCommitsZvodka(placement: .missing(ext), hasRemote: true))
        #expect(AgentConstitution.appCommitsZvodka(placement: .inside, hasRemote: false))
        #expect(!AgentConstitution.appCommitsZvodka(placement: .inside, hasRemote: true))
        #expect(AgentConstitution.parts(for: .zvodka, appCommits: true) == [.base, .git])
        let zv = AgentConstitution.text(for: .zvodka, privatePaths: [], appCommits: true)
        #expect(zv.contains("крок «Коміт» скіла пропусти") && !zv.contains("??"))
        // Іншим запускам прапорець нічого не змінює.
        #expect(AgentConstitution.parts(for: .inbox, appCommits: true) == AgentConstitution.parts(for: .inbox))
    }

    /// Промпти задач не повторюють правил конституції.
    @Test func promptsDontRepeat() throws {
        let m = try manifest()
        let prompts = [
            AgentJobKind.inbox.prompt, AgentJobKind.priority.prompt, AgentJobKind.task(text: "x", project: "lebase").prompt,
            AgentJobKind.threadPrompt(task: "x", project: nil, threadPath: "t.md", message: "m"),
            AgentJobKind.fileThreadPrompt(file: "a.md", project: nil, threadPath: "t.md", message: "m"),
            InboxSuggestion.prompt(files: ["a.md"], spheres: []), ModuleSync.prompt(m), ModuleSync.thenPrompt(m),
            SourceQuick.probePrompt(server: "s", service: "S"),
            AppPrompts.searchBase("q"), AppPrompts.searchMeetings("q"), AppPrompts.todayBlockWish(title: "Фокус", text: "x"),
            AppPrompts.restructure(kind: "Obsidian"), AppPrompts.restructure(kind: nil), AppPrompts.adaptStructure(kind: "Obsidian"),
            AppPrompts.importExport(path: "/x.zip"), AppPrompts.moduleReset(id: "rates", name: "Курс", writes: ["rates/**"]),
        ]
        for p in prompts {
            for phrase in AgentConstitution.ownedPhrases { #expect(!p.contains(phrase), "\(phrase) у: \(p.prefix(60))") }
        }
    }

    /// Службові ходи з UI впізнаються за маркером (MCP модуля, без розмовного стилю); мова — з налаштувань, не «українською» в промпті.
    @Test func appPrompts() {
        let reset = AppPrompts.moduleReset(id: "rates", name: "Курс", writes: ["rates/**"])
        #expect(LebaseMCP.wants(.custom(prompt: reset)))
        #expect(!AgentConstitution.isConversation(.custom(prompt: reset)))
        #expect(AgentConstitution.isConversation(.custom(prompt: AppPrompts.searchBase("q"))))
        #expect(AppPrompts.restructure(kind: nil).hasPrefix("Запропонуй перенос"))
        #expect(AppPrompts.todayBlockWish(title: "Фокус", text: "x").contains("lebase:lebase-module"))
        for p in [AppPrompts.todayBlockWish(title: "a", text: "b")] { #expect(!p.contains("українською")) }
    }
}

/// Робота з модулем — профілем сфери модуля (19.11): запуск знає, над яким модулем працює.
@Suite struct WorkModuleIdTests {
    @Test func ids() {
        #expect(AgentJobKind.moduleChange(moduleId: "eng", worktree: "/w", prompt: "p").workModuleId == "eng")
        #expect(AgentJobKind.custom(prompt: ModuleSync.marker("rates") + " онови").workModuleId == "rates")
        #expect(AgentJobKind.custom(prompt: AppPrompts.moduleReset(id: "english", name: "А", writes: ["x/**"])).workModuleId == "english")
        #expect(AgentJobKind.moduleCreate(text: "t", prompt: "p", sessionId: nil, build: false).workModuleId == nil)
        #expect(AgentJobKind.custom(prompt: "що завтра?").workModuleId == nil)
    }
}
