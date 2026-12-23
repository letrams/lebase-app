import Foundation
import Testing
@testable import ZvodCore

/// docs/modules-api.md — єдине джерело `ModuleAPI.spec` і скіла `lebase-module`.
@Suite struct ModuleAPIDocTests {
    static let docURL = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("docs/modules-api.md")

    @Test func generatedMatchesDoc() throws {
        let doc = try String(contentsOf: Self.docURL, encoding: .utf8)
        // Сирий рядок Swift не несе останнього переводу рядка.
        #expect(ModuleAPIDoc.markdown + "\n" == doc, "docs/modules-api.md змінився — make module-api")
    }

    @Test func specComesFromDoc() {
        let spec = ModuleAPI.spec
        #expect(spec.contains("## Маніфест (`manifest.json`)") && spec.contains("## Міст `window.lebase`"))
        #expect(spec.contains("lebase.syncState()") && spec.contains("lebase.on('sync'"))
        #expect(!spec.contains("<!--"))
        // Лише [v1]: зарезервованих зон і запропонованих функцій агенту не показуємо (v1.1 з 21.11 — уже [v1], крім сесій агентів).
        #expect(spec.contains("lebase.agentState()") && spec.contains("lebase.tasks.list"))
        for word in ["setBadge", "agentSession", "[v1.1]", "[v2]"] {
            #expect(!spec.contains(word), "у spec є «\(word)»")
        }
        // Не спец для людей: «Що робити агенту» і приклад — лише в скілі.
        #expect(!spec.contains("Що робити агенту") && !spec.contains("Норвегія"))
    }

    @Test func specListsEveryStyleTokenAndClass() throws {
        let css = ModuleStyle.css
        let tokens = Set(try NSRegularExpression(pattern: #"--lb-[a-z0-9-]+(?=:)"#).matches(in: css, range: NSRange(css.startIndex..., in: css))
            .compactMap { Range($0.range, in: css).map { String(css[$0]) } })
        let classes = Set(try NSRegularExpression(pattern: #"\.lb-[a-z0-9-]+"#).matches(in: css, range: NSRange(css.startIndex..., in: css))
            .compactMap { Range($0.range, in: css).map { String(css[$0]) } })
        #expect(tokens.count > 25 && classes.count > 15)
        for t in tokens { #expect(ModuleAPI.spec.contains("`\(t)`"), "у docs/modules-api.md немає токена \(t)") }
        for c in classes { #expect(ModuleAPI.spec.contains(c), "у docs/modules-api.md немає класу \(c)") }
    }

    /// 7 пунктів ревʼю скіла 08.11 (modules.md → «Скіл lebase-module»).
    @Test func skillHasReviewPoints() {
        let t = ModuleSkill.text
        #expect(t.hasPrefix("---\nname: lebase-module\ndescription: Модулі Lebase — "))
        #expect(!t.contains("description: \n"))
        #expect(t.contains("--lb-green") && t.contains("--lb-r-lg") && t.contains("--lb-gap") && t.contains("--lb-fs-stat") && t.contains("Зразок `panel.html`"))  // 1
        #expect(t.contains("Шапку малює аппка") && t.contains("↻"))                                         // 2
        #expect(t.contains("**Перший запуск**") && t.contains("**Синк**") && t.contains("**Порожньо**") && t.contains("**Помилка**"))  // 3
        #expect(t.contains("'uk-UA'") && t.contains("input type=\"date\""))                                 // 4
        #expect(t.contains("пропозицією") && t.contains("перечитай файл"))                                   // 5
        #expect(t.contains("lebase://debug/check?id="))                                                     // 6
        #expect(t.contains("росте сам до 420 px") && t.contains("API модулів v\(ModuleAPI.version)") && t.contains("«Що нового»"))  // 7
        #expect(t.contains("## Приклад: модуль «Норвегія»") && t.contains("Бракує API"))
    }

    /// Приклад «Норвегія» з документа проходить автоперевірку, з тією самою версією API.
    @Test func exampleModulePassesLint() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("norway-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let json = try #require(ModuleAPIDoc.example("manifest.json"))
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(json.utf8))
        #expect(m.id == "norway" && m.apiVersion == ModuleAPI.version)
        for f in ["panel.html", "widget.html"] {
            let html = try #require(ModuleAPIDoc.example(f))
            #expect(html.hasPrefix("<!doctype html>"))
            try html.write(to: root.appendingPathComponent(f), atomically: true, encoding: .utf8)
        }
        #expect(ModuleLint.check(folder: root, manifest: m) == [])
        #expect(ModuleZones.visible(m) == [.tab, .today, .commands])
    }

    @Test func blocksParsing() {
        let md = """
        intro
        <!-- agent:spec -->
        ## A
        a
        <!-- /agent -->
        human
        <!-- agent:skill -->
        <!-- example:x.json -->
        ```json
        {"x": 1}
        ```
        <!-- /agent -->
        """
        #expect(ModuleAPIDoc.blocks(["spec"], in: md) == ["## A\na"])
        #expect(ModuleAPIDoc.blocks(["spec", "skill"], in: md) == ["## A\na", "```json\n{\"x\": 1}\n```"])
        #expect(ModuleAPIDoc.example("x.json", in: md) == "{\"x\": 1}\n")
        #expect(ModuleAPIDoc.example("y.json", in: md) == nil)
    }
}

@Suite struct ModuleBridgeTests {
    @Test func zonesHideReserved() throws {
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data("""
        {"id": "w", "name": "Слово", "version": 1, "apiVersion": 1, "reads": [], "writes": [],
         "placement": {"tab": true, "today": true, "quick": true, "menubar": true}, "widget": "widget.html"}
        """.utf8))
        #expect(ModuleZones.requested(m) == [.tab, .today, .quick, .menubar])
        // Вкладки без panel.html, ⌥Space без quick.mode і panel.html, menu bar без файлу аппка не показує.
        #expect(ModuleZones.visible(m) == [.today])
        #expect(ModuleZone.allCases.filter(\.works).count == ModuleZone.allCases.count)
        var q = m; q.panel = "panel.html"; q.quick = .init(mode: "Слово")
        #expect(ModuleZones.visible(q).contains(.quick))
    }
}
