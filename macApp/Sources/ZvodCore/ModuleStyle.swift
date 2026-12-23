import Foundation

/// `lebase.css` для модулів (нотатка «Стилі для модулів», 08.11): токени аппки як CSS-змінні для темної і світлої теми
/// (тема — атрибут `data-theme` на `<html>`, зміна — подія `lebase.on('theme', cb)`) і готові компоненти класами.
/// Агент не знає токенів аппки — без цього модулі виходили білими в темній темі.
public enum ModuleStyle {
    static let dark: [(String, String)] = [
        ("bg", "#141519"), ("surface", "#202127"), ("elev", "#2A2C33"), ("line", "rgba(255,255,255,0.08)"), ("line-strong", "rgba(255,255,255,0.14)"),
        ("text", "#ECEDEF"), ("text2", "#C9CCD3"), ("muted", "#A3A8B3"), ("faint", "#90959D"),
        ("accent", "#FF7A45"), ("accent-text", "#FF9C73"), ("accent-soft", "rgba(255,122,69,0.14)"), ("on-accent", "#1A0E08"),
        ("green", "#4ADE80"), ("yellow", "#FBBF24"), ("red", "#F87171"), ("blue", "#7AA7FF"),
    ]
    static let light: [(String, String)] = [
        ("bg", "#F7F7F5"), ("surface", "#FFFFFF"), ("elev", "#F1F1EE"), ("line", "rgba(0,0,0,0.08)"), ("line-strong", "rgba(0,0,0,0.14)"),
        ("text", "#16181D"), ("text2", "#2E3036"), ("muted", "#5E6470"), ("faint", "#676D77"),
        ("accent", "#FF7A45"), ("accent-text", "#BA481B"), ("accent-soft", "rgba(255,122,69,0.12)"), ("on-accent", "#1A0E08"),
        ("green", "#117D39"), ("yellow", "#946219"), ("red", "#D32222"), ("blue", "#2266DE"),
    ]

    static func vars(_ t: [(String, String)]) -> String {
        t.map { "--lb-\($0.0):\($0.1);" }.joined()
            // Старі імена (специфікація API v1) — ті самі значення.
            + "--bg:var(--lb-bg);--surf:var(--lb-surface);--elev:var(--lb-elev);--text:var(--lb-text);--muted:var(--lb-muted);--line:var(--lb-line);--accent:var(--lb-accent);--accent-text:var(--lb-accent-text);"
    }

    /// Увесь `lebase.css`.
    public static var css: String {
        """
        :root{--lb-font:Inter,-apple-system,BlinkMacSystemFont,sans-serif;--lb-mono:'JetBrains Mono',ui-monospace,Menlo,monospace;\
        --lb-r:12px;--lb-r-sm:8px;--lb-r-lg:16px;--lb-gap:12px;--lb-pad:16px;--lb-fs-sm:12px;--lb-fs:13px;--lb-fs-lg:15px;--lb-fs-xl:22px;--lb-fs-stat:26px}
        html[data-theme=dark]{\(vars(dark))color-scheme:dark}
        html[data-theme=light]{\(vars(light))color-scheme:light}
        html,body{margin:0;background:transparent;color:var(--lb-text);font:var(--lb-fs)/1.45 var(--lb-font);-webkit-font-smoothing:antialiased}
        *{box-sizing:border-box}
        .lb-stack{display:flex;flex-direction:column;gap:var(--lb-gap)}
        .lb-hstack{display:flex;align-items:center;gap:8px}
        .lb-grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(140px,1fr));gap:var(--lb-gap)}
        .lb-title{font-size:var(--lb-fs-lg);font-weight:700}
        .lb-label{font-size:11px;font-weight:600;letter-spacing:.06em;text-transform:uppercase;color:var(--lb-muted)}
        .lb-muted{color:var(--lb-muted)}.lb-faint{color:var(--lb-faint)}.lb-mono{font-family:var(--lb-mono)}
        .lb-card{background:var(--lb-surface);border:1px solid var(--lb-line);border-radius:var(--lb-r-lg);padding:var(--lb-pad)}
        .lb-btn{height:30px;padding:0 14px;border-radius:15px;border:1px solid var(--lb-line-strong);background:transparent;color:var(--lb-text);\
        font:500 var(--lb-fs) var(--lb-font);cursor:pointer;display:inline-flex;align-items:center;gap:6px;white-space:nowrap}
        .lb-btn:hover{background:var(--lb-elev)}
        .lb-btn.primary{background:var(--lb-accent);border-color:var(--lb-accent);color:var(--lb-on-accent);font-weight:600}
        .lb-btn:disabled{opacity:.45;cursor:default}
        .lb-chip{display:inline-flex;align-items:center;gap:6px;height:24px;padding:0 10px;border-radius:12px;background:var(--lb-elev);color:var(--lb-text2);font-size:var(--lb-fs-sm)}
        .lb-chip.accent{background:var(--lb-accent-soft);color:var(--lb-accent-text)}
        .lb-row{display:flex;align-items:center;gap:10px;padding:9px 0;border-bottom:1px solid var(--lb-line)}
        .lb-row:last-child{border-bottom:0}
        .lb-stat{background:var(--lb-surface);border:1px solid var(--lb-line);border-radius:var(--lb-r);padding:12px 14px}
        .lb-stat b{display:block;font-size:var(--lb-fs-stat);font-weight:700;line-height:1.1}
        .lb-stat span{font-size:var(--lb-fs-sm);color:var(--lb-muted)}
        .lb-field{height:32px;padding:0 10px;border-radius:var(--lb-r-sm);border:1px solid var(--lb-line);background:var(--lb-elev);color:var(--lb-text);font:var(--lb-fs) var(--lb-font);outline:none}
        .lb-field:focus{border-color:var(--lb-accent)}
        .lb-seg{display:inline-flex;gap:2px;padding:3px;border-radius:10px;background:var(--lb-elev)}
        .lb-seg button{height:24px;padding:0 10px;border:0;border-radius:7px;background:transparent;color:var(--lb-muted);font:var(--lb-fs-sm) var(--lb-font);cursor:pointer}
        .lb-seg button.on{background:var(--lb-surface);color:var(--lb-text);font-weight:600;box-shadow:inset 0 0 0 1.5px var(--lb-accent)}
        .lb-empty{padding:28px 16px;text-align:center;color:var(--lb-muted)}
        .lb-empty b{display:block;color:var(--lb-text);font-size:var(--lb-fs-lg);margin-bottom:4px}
        .lb-skel{border-radius:var(--lb-r-sm);background:linear-gradient(90deg,var(--lb-elev),var(--lb-line),var(--lb-elev));background-size:200% 100%;animation:lb-skel 1.2s linear infinite;min-height:14px}
        @keyframes lb-skel{to{background-position:-200% 0}}
        .lb-icon{width:16px;height:16px;vertical-align:-3px}
        """
    }
    // Опис токенів і класів для агента — у docs/modules-api.md («Стиль: lebase.css»); тест звіряє його з `css`.

    /// Колір токена в темі (rgba — з прозорістю), nil — немає такого токена.
    static func rgba(_ token: String, dark: Bool) -> (r: Double, g: Double, b: Double, a: Double)? {
        guard let v = (dark ? self.dark : light).first(where: { $0.0 == token })?.1 else { return nil }
        if v.hasPrefix("#"), v.count == 7, let n = UInt32(v.dropFirst(), radix: 16) {
            return (Double((n >> 16) & 0xFF) / 255, Double((n >> 8) & 0xFF) / 255, Double(n & 0xFF) / 255, 1)
        }
        let inside = v.drop { $0 != "(" }.dropFirst().prefix { $0 != ")" }
        let parts = inside.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard parts.count >= 3 else { return nil }
        return (parts[0] / 255, parts[1] / 255, parts[2] / 255, parts.count > 3 ? parts[3] : 1)
    }

    /// Контраст тексту кольору `fg` на фоні `bg` за WCAG 2.1 (напівпрозорий фон — поверх `--lb-surface`). nil — невідомий токен.
    public static func contrast(_ fg: String, on bg: String, dark: Bool) -> Double? {
        guard let f = rgba(fg, dark: dark), var b = rgba(bg, dark: dark), let base = rgba("surface", dark: dark) else { return nil }
        if b.a < 1 { b = (b.r * b.a + base.r * (1 - b.a), b.g * b.a + base.g * (1 - b.a), b.b * b.a + base.b * (1 - b.a), 1) }
        func ch(_ x: Double) -> Double { x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        func lum(_ c: (r: Double, g: Double, b: Double, a: Double)) -> Double { 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b) }
        let x = lum(f), y = lum(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }
}

/// Автоперевірка модуля перед показом людині (нотатка «Агент перевіряє модуль сам»): правила, які видно з коду без рендеру.
public enum ModuleLint {
    /// Колір — лише як значення (після «:», «(», «,» чи в лапках), не CSS-селектор `#add`.
    static let hexRE = try! NSRegularExpression(pattern: #"(?<=[:(,'"]\s{0,3})#(?:[0-9a-fA-F]{3}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})\b"#)
    static let rgbRE = try! NSRegularExpression(pattern: #"\brgba?\(\s*\d"#)
    static let fontRE = try! NSRegularExpression(pattern: #"font-family\s*:\s*(?!\s*(var\(--lb-|inherit))[^;}"]+"#)
    static let externalRE = try! NSRegularExpression(pattern: #"<(script|link|img)[^>]+(src|href)\s*=\s*["']https?:"#, options: .caseInsensitive)
    static let localeRE = try! NSRegularExpression(pattern: #"toLocale(Date|Time)?String\(\s*(\)|['"](?!uk)[a-z]{2})"#)

    /// Знайдені проблеми, людською мовою (для агента і для «Деталей»). Порожньо — усе гаразд.
    public static func check(folder: URL, manifest: ModuleManifest) -> [String] {
        var out = manifest.problems(folder: manifest.id) + checkCommands(manifest)
        for file in [manifest.panel, manifest.widget].compactMap({ $0 }) {
            guard let html = try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8) else {
                out.append("\(file): файлу немає"); continue
            }
            out += check(html: html, file: file)
            if file == manifest.panel { out += checkPanel(html: html, file: file, manifest: manifest) }
        }
        return out
    }

    /// Блоки оголошень: CSS-правила `{…}` і атрибути `style="…"`.
    static let ruleRE = try! NSRegularExpression(pattern: #"\{([^{}]*)\}|style\s*=\s*"([^"]*)""#)
    static let colorRE = try! NSRegularExpression(pattern: #"(?<![-\w])color\s*:\s*var\(--lb-([a-z0-9-]+)\)"#)
    static let bgRE = try! NSRegularExpression(pattern: #"background(?:-color)?\s*:\s*var\(--((?:lb-)?[a-z0-9-]+)\)"#)
    /// Короткі аліаси з `lebase.css` (`--accent: var(--lb-accent)` …) → токен без `--lb-`.
    static let bgAliases = ["bg": "bg", "surf": "surface", "elev": "elev", "accent": "accent", "text": "text", "muted": "muted", "line": "line"]
    static func bgToken(_ raw: String) -> String? {
        raw.hasPrefix("lb-") ? String(raw.dropFirst(3)) : bgAliases[raw]
    }
    static let buttonRE = try! NSRegularExpression(pattern: #"<button\b([^>]*)>([\s\S]*?)</button>"#, options: .caseInsensitive)
    static let labelRE = try! NSRegularExpression(pattern: #"(?:title|aria-label)\s*=\s*["']([^"']*)["']"#)
    static let sfRE = try! NSRegularExpression(pattern: #"lebase-sf://([a-z0-9.]+)"#)
    static let dateInputRE = try! NSRegularExpression(pattern: #"<input[^>]+type\s*=\s*["']?date\b"#, options: .caseInsensitive)

    /// Поріг контрасту тексту (WCAG AA, нотатка «Агент перевіряє модуль сам»; світлі токени — `BR-07a`, усі ≥ 4.5:1 на фоні).
    public static let minContrast = 4.5
    /// Великий текст (від 24 px, `--lb-fs-stat`) — 3:1.
    public static let minContrastLarge = 3.0
    static let fontSizeRE = try! NSRegularExpression(pattern: #"font-size\s*:\s*(?:(\d+(?:\.\d+)?)px|var\(--lb-(fs-[a-z]+)\))"#)

    /// Текст у правилі великий: font-size ≥ 24 px або `--lb-fs-stat`.
    static func isLarge(_ decl: String) -> Bool {
        guard let g = groups(fontSizeRE, decl).first else { return false }
        if let px = g[0].flatMap(Double.init) { return px >= 24 }
        return g[1] == "fs-stat"
    }

    static func groups(_ re: NSRegularExpression, _ s: String) -> [[String?]] {
        re.matches(in: s, range: NSRange(s.startIndex..., in: s)).map { m in
            (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } }
        }
    }

    /// Текст токеном з малим контрастом: пара color/background в одному правилі або колір тексту на фоні сторінки
    /// (тоді — найгірше з --lb-bg і --lb-surface), в обох темах.
    public static func contrast(html: String, file: String) -> [String] {
        var out: [String] = []
        var seen: Set<String> = []
        for g in groups(ruleRE, html) {
            guard let decl = g[0] ?? g[1] else { continue }
            let bg = (groups(bgRE, decl).first?[0] ?? nil).flatMap(bgToken)
            let need = isLarge(decl) ? minContrastLarge : minContrast
            for c in groups(colorRE, decl) {
                guard let fg = c[0] else { continue }
                var worst: (ratio: Double, dark: Bool)?
                for dark in [true, false] {
                    for b in bg.map({ [$0] }) ?? ["bg", "surface"] {
                        if let r = ModuleStyle.contrast(fg, on: b, dark: dark), r < (worst?.ratio ?? .infinity) { worst = (r, dark) }
                    }
                }
                guard let w = worst, w.ratio < need, seen.insert("\(fg)/\(bg ?? "")").inserted else { continue }
                let on = bg.map { "на --lb-\($0)" } ?? "на фоні сторінки"
                let ratio = String(format: "%.1f", w.ratio)
                out.append("\(file): текст --lb-\(fg) \(on) — контраст \(ratio):1 у \(w.dark ? "темній" : "світлій") темі (треба ≥ \(need == minContrast ? "4.5" : "3"):1) — текстом бери --lb-text, --lb-muted або --lb-accent-text")
            }
        }
        return out
    }

    /// MOD-03b: команда, що робить те саме, що ↻ синку в шапці («Оновити Code Review»), — дубль; у шапці аппка її не показує.
    public static func checkCommands(_ m: ModuleManifest) -> [String] {
        (m.commands ?? []).filter { ModuleSyncButton.duplicatesSync($0, in: m) }.map {
            "manifest.json: команда «\($0.title)» дублює ↻ (синк) у шапці модуля — прибери її з commands"
        }
    }

    /// Панель не дублює шапку модуля (команди, ↻, ⚙, ✎ — їх малює аппка) і не має однакових кнопок двічі.
    public static func checkPanel(html: String, file: String, manifest: ModuleManifest) -> [String] {
        func norm(_ s: String) -> String {
            s.lowercased().replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
        }
        var out: [String] = []
        var counts: [String: Int] = [:]
        let commands = (manifest.commands ?? []).map { norm($0.title) }.filter { !$0.isEmpty }
        for g in groups(buttonRE, html) {
            let attrs = g[0] ?? "", inner = g[1] ?? ""
            let text = norm(inner.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression))
            let label = norm(text + " " + ((groups(labelRE, attrs).first?[0] ?? nil) ?? ""))
            guard !label.contains("${") else { continue }
            let icons = groups(sfRE, inner).compactMap { $0[0] }
            func shown(_ fallback: String) -> String { text.isEmpty ? (label.isEmpty ? fallback : label) : text }
            if let c = commands.first(where: { !label.isEmpty && label.contains($0) }) {
                out.append("\(file): кнопка «\(shown(c))» дублює команду «\(c)» — команди аппка показує кнопками в шапці")
            } else if manifest.sync != nil, label.contains("оновити") || label.contains("синхрон") || label.contains("↻")
                        || icons.contains(where: { $0.hasPrefix("arrow.clockwise") || $0.hasPrefix("arrow.triangle.2.circlepath") }) {
                out.append("\(file): кнопка «\(shown("↻"))» дублює ↻ (синк) у шапці модуля")
            } else if label.contains("⚙") || label.hasPrefix("налаштування") || icons.contains(where: { $0.hasPrefix("gearshape") }) {
                out.append("\(file): кнопка «\(shown("⚙"))» дублює ⚙ у шапці модуля")
            } else if label.contains("✎") || label.contains("змінити модуль") {
                out.append("\(file): кнопка «\(shown("✎"))» дублює ✎ Змінити у шапці модуля")
            }
            if !text.isEmpty { counts[text, default: 0] += 1 }
        }
        for (t, n) in counts.sorted(by: { $0.key < $1.key }) where n > 1 {
            out.append("\(file): кнопка «\(t)» \(n) рази — одна дія, одна кнопка")
        }
        return out
    }

    public static func check(html: String, file: String) -> [String] {
        var out: [String] = []
        let r = NSRange(html.startIndex..., in: html)
        if !html.prefix(2048).lowercased().contains("charset") { out.append("\(file): немає <meta charset=\"utf-8\">") }
        let emoji = Set(html.unicodeScalars.filter { $0.properties.isEmojiPresentation && $0.value > 0x2000 }.map { String($0) })
        if !emoji.isEmpty { out.append("\(file): емодзі замість іконок (\(emoji.prefix(5).joined(separator: " "))) — lebase-sf://<SF Symbol>") }
        let hexes = Set(hexRE.matches(in: html, range: r).compactMap { Range($0.range, in: html).map { String(html[$0]) } })
            .filter { !["#fff0", "#0000"].contains($0) }
        let rgb = rgbRE.numberOfMatches(in: html, range: r)
        if !hexes.isEmpty || rgb > 0 {
            out.append("\(file): власні кольори (\((Array(hexes.prefix(4)) + (rgb > 0 ? ["rgb(…)"] : [])).joined(separator: ", "))) — лише var(--lb-…) з lebase.css, інакше ламається тема")
        }
        if fontRE.firstMatch(in: html, range: r) != nil { out.append("\(file): свій шрифт — font-family: var(--lb-font) або var(--lb-mono)") }
        if externalRE.firstMatch(in: html, range: r) != nil { out.append("\(file): зовнішні скрипти, стилі чи картинки — модуль працює без мережі") }
        if localeRE.firstMatch(in: html, range: r) != nil { out.append("\(file): дати й числа не в uk-форматі — toLocaleDateString('uk-UA') / Intl") }
        if dateInputRE.firstMatch(in: html, range: r) != nil {
            out.append("\(file): системне поле дати (input type=date) може показати US-формат — свій вибір дати, дд.мм.рррр")
        }
        out += contrast(html: html, file: file)
        return out
    }
}
