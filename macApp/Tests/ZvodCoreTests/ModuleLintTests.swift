import Foundation
import Testing
@testable import ZvodCore

@Suite struct ModuleLintTests {
    @Test func flagsBadModules() {
        let bad = """
        <html><head><style>body{background:#fff;color:#333;font-family:Arial}</style>
        <script src="https://cdn.x/y.js"></script></head><body>\u{1F50A} <span>${d.toLocaleDateString()}</span></body></html>
        """
        let p = ModuleLint.check(html: bad, file: "panel.html")
        #expect(p.count == 6)
        #expect(p.contains { $0.contains("charset") } && p.contains { $0.contains("емодзі") } && p.contains { $0.contains("#fff") })
        #expect(p.contains { $0.contains("шрифт") } && p.contains { $0.contains("зовнішні") } && p.contains { $0.contains("uk-") })
        let good = """
        <html><head><meta charset="utf-8"><style>#add{color:var(--lb-text);font-family:var(--lb-font)} #fed .x{}</style></head>
        <body><a href="#top">↑</a><img src="lebase-sf://speaker.wave.2"> ${n.toLocaleString('uk-UA')}</body></html>
        """
        #expect(ModuleLint.check(html: good, file: "panel.html").isEmpty)
    }

    @Test func cssHasBothThemes() {
        #expect(ModuleStyle.css.contains("html[data-theme=dark]{--lb-bg:#141519") && ModuleStyle.css.contains("html[data-theme=light]{--lb-bg:#F7F7F5"))
        #expect(ModuleStyle.css.contains("--surf:var(--lb-surface)") && ModuleStyle.css.contains(".lb-btn.primary"))
    }

    @Test func contrastRatios() throws {
        // Акцент текстом на світлому фоні — 2.4:1; основний текст — 17:1; темний «on-accent» на акценті — читається.
        #expect(try #require(ModuleStyle.contrast("accent", on: "bg", dark: false)) < 2.5)
        #expect(try #require(ModuleStyle.contrast("text", on: "surface", dark: false)) > 15)
        #expect(try #require(ModuleStyle.contrast("on-accent", on: "accent", dark: true)) > 4.5)
        // Напівпрозорий фон — поверх surface.
        #expect(try #require(ModuleStyle.contrast("accent-text", on: "accent-soft", dark: true)) > 4.5)
        #expect(ModuleStyle.contrast("nope", on: "bg", dark: true) == nil)
    }

    @Test func flagsLowContrast() {
        let bad = """
        <meta charset="utf-8"><style>.save{color:var(--lb-accent)} .on{background:var(--lb-accent);color:var(--lb-accent-text)}</style>
        <div style="color: var(--lb-on-accent)">x</div>
        """
        let p = ModuleLint.contrast(html: bad, file: "panel.html")
        #expect(p.count == 3)
        #expect(p.contains { $0.contains("--lb-accent на фоні сторінки") && $0.contains("світлій") })
        #expect(p.contains { $0.contains("--lb-accent-text на --lb-accent") })
        #expect(p.contains { $0.contains("--lb-on-accent на фоні сторінки") && $0.contains("темній") })
        let good = "<style>.a{color:var(--lb-muted)} .b{background:var(--lb-accent);color:var(--lb-on-accent)} .c{color:var(--lb-green)}</style>"
        #expect(ModuleLint.contrast(html: good, file: "panel.html").isEmpty)
    }

    /// BR-07a: світлі токени тексту — ≥ 4.5:1 на фоні сторінки і картки; змінені — і на --lb-elev (найгірший фон).
    @Test func lightTextTokensMeetAA() throws {
        for t in ["text", "text2", "muted", "faint", "accent-text", "green", "yellow", "red", "blue"] {
            for bg in ["bg", "surface"] {
                #expect(try #require(ModuleStyle.contrast(t, on: bg, dark: false)) >= 4.5, "\(t) на \(bg)")
            }
        }
        for t in ["accent-text", "green", "yellow", "blue", "faint"] {
            #expect(try #require(ModuleStyle.contrast(t, on: "elev", dark: false)) >= 4.5, "\(t) на elev")
        }
    }

    /// Поріг 4.5:1, великий текст (від 24 px, --lb-fs-stat) — 3:1. Після BR-07a (09.11) --lb-faint проходить скрізь.
    @Test func largeTextThreshold() {
        #expect(ModuleLint.contrast(html: "<style>.n{color:var(--lb-faint)}</style>", file: "widget.html").isEmpty)
        #expect(ModuleLint.contrast(html: "<style>.n{font-size:13px;color:var(--lb-faint)}</style>", file: "w").isEmpty)
        let p = ModuleLint.contrast(html: "<style>.n{color:var(--lb-accent)}</style>", file: "widget.html")
        #expect(p.count == 1 && p[0].contains("≥ 4.5:1"))
    }

    /// `lebase.css` і `Z.*` (Theme.swift) — ті самі світлі значення тексту й статусів.
    @Test func lightTokensMatchTheme() throws {
        let theme = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Zvod/Views/Theme.swift")
        let src = try String(contentsOf: theme, encoding: .utf8)
        let pairs = ["text": "text", "text2": "text2", "muted": "muted", "faint": "faint", "accentText": "accent-text",
                     "green": "green", "yellow": "yellow", "red": "red", "blue": "blue", "window": "bg", "surface": "surface", "raised": "elev"]
        for (z, css) in pairs {
            let re = try NSRegularExpression(pattern: "static let \(z) = dyn\\(dark: 0x[0-9A-F]{6}, light: 0x([0-9A-F]{6})\\)")
            let m = try #require(re.firstMatch(in: src, range: NSRange(src.startIndex..., in: src)), "Z.\(z)")
            let hex = "#" + src[Range(m.range(at: 1), in: src)!]
            #expect(ModuleStyle.light.first { $0.0 == css }?.1 == hex, "Z.\(z) ↔ --lb-\(css)")
        }
    }

    @Test func flagsHeaderDuplicates() throws {
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data("""
        {"id": "norway", "name": "Норвегія", "version": 2, "apiVersion": 1, "reads": [], "writes": [], "placement": {"tab": true},
         "panel": "panel.html", "commands": [{"id": "add", "title": "Додати місце"}], "sync": {"every": "1h"}}
        """.utf8))
        let html = """
        <button class="lb-btn">Оновити погоду зараз</button>
        <button class="lb-btn" title="Оновити"><img src="lebase-sf://arrow.clockwise"></button>
        <button class="lb-btn">+ Додати місце</button>
        <button><img src="lebase-sf://gearshape?size=14"></button>
        <button class="lb-btn">Зберегти</button><button class="lb-btn">Зберегти</button>
        <button>${label}</button><button>${label}</button>
        """
        let p = ModuleLint.checkPanel(html: html, file: "panel.html", manifest: m)
        #expect(p.filter { $0.contains("дублює ↻") }.count == 2)
        #expect(p.contains { $0.contains("«+ додати місце» дублює команду «додати місце»") })
        #expect(p.contains { $0.contains("дублює ⚙") })
        #expect(p.contains { $0.contains("«зберегти» 2 рази") })
        #expect(p.count == 5)
        // Без синку «Оновити» в панелі — своя дія, не дубль.
        var noSync = m; noSync.sync = nil; noSync.commands = nil
        #expect(ModuleLint.checkPanel(html: "<button>Оновити список</button>", file: "panel.html", manifest: noSync).isEmpty)
    }

    @Test func flagsSystemDateInput() {
        let p = ModuleLint.check(html: "<meta charset=\"utf-8\"><input class=\"lb-field\" type=\"date\">", file: "panel.html")
        #expect(p.count == 1 && p[0].contains("input type=date"))
    }

    /// Фон коротким аліасом з lebase.css (`--accent`) — та сама пара, що й `--lb-accent` (модуль «Англійська» з пісочниці).
    @Test func contrastUnderstandsShortAliases() {
        let html = "<style>button.p{background:var(--accent);border-color:var(--accent);color:var(--lb-on-accent);font-weight:600}</style>"
        #expect(ModuleLint.contrast(html: html, file: "panel.html").isEmpty)
    }
}
