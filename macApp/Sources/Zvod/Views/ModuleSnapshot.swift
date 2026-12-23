import AppKit
import SwiftUI
import WebKit
import ZvodCore

/// Знімки модуля поза екраном для самоперевірки (нотатка «Агент перевіряє модуль сам», docs/modules-api.md → «Самоперевірка»):
/// панель — темна, світла, 360 px, перший запуск (даних ще немає, синк іде), оновлення (дані є, синк іде); блок — темний,
/// світлий, перший запуск. Той самий WKWebView, що в аппці (міст, lebase.css, без мережі), лише в невидимому вікні.
@MainActor
enum ModuleSnapshot {
    struct Shot { let name: String; let url: URL }

    /// Відрендерити всі стани в `out/`; повертає записані файли.
    /// Два знімки майже однакові (менше 0,5 % пікселів відрізняються помітно) — для «панель не читає даних».
    static func looksSame(_ a: URL, _ b: URL) -> Bool {
        guard let ra = NSImage(contentsOf: a).flatMap({ $0.tiffRepresentation }).flatMap(NSBitmapImageRep.init(data:)),
              let rb = NSImage(contentsOf: b).flatMap({ $0.tiffRepresentation }).flatMap(NSBitmapImageRep.init(data:)),
              ra.pixelsWide == rb.pixelsWide, ra.pixelsHigh == rb.pixelsHigh else { return false }
        let w = ra.pixelsWide, h = ra.pixelsHigh
        var diff = 0, total = 0
        let step = 3   // кожен третій піксель — досить для рішення, у 9 разів швидше
        for y in stride(from: 0, to: h, by: step) {
            for x in stride(from: 0, to: w, by: step) {
                total += 1
                guard let ca = ra.colorAt(x: x, y: y), let cb = rb.colorAt(x: x, y: y) else { continue }
                if abs(ca.redComponent - cb.redComponent) + abs(ca.greenComponent - cb.greenComponent) + abs(ca.blueComponent - cb.blueComponent) > 0.06 { diff += 1 }
            }
        }
        return total > 0 && Double(diff) / Double(total) < 0.005
    }

    static func renderAll(manifest m: ModuleManifest, folder: URL, lebase: URL, out: URL) async -> [Shot] {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let wide = CGSize(width: 960, height: 640), narrow = CGSize(width: 360, height: 640), block = CGSize(width: 520, height: 180)
        var plan: [(String, String, CGSize, String, ModuleWebView.Simulation?)] = []
        if let p = m.panel {
            plan += [("panel-dark", p, wide, "dark", nil), ("panel-light", p, wide, "light", nil), ("panel-360", p, narrow, "dark", nil),
                     ("panel-first-run", p, wide, "dark", .firstRun), ("panel-syncing", p, wide, "dark", .syncing)]
        }
        if let w = m.widget {
            plan += [("widget-dark", w, block, "dark", nil), ("widget-light", w, block, "light", nil), ("widget-first-run", w, block, "dark", .firstRun)]
        }
        var shots: [Shot] = []
        for (name, file, size, theme, sim) in plan {
            if let png = await render(manifest: m, file: file, folder: folder, lebase: lebase, size: size, theme: theme, simulate: sim) {
                let u = out.appendingPathComponent("\(name).png")
                if (try? png.write(to: u)) != nil { shots.append(Shot(name: name, url: u)) }
            }
        }
        return shots
    }

    static func render(manifest m: ModuleManifest, file: String, folder: URL, lebase: URL, size: CGSize, theme: String,
                       simulate: ModuleWebView.Simulation? = nil) async -> Data? {
        let bg = theme == "dark" ? NSColor(hex: 0x141519) : NSColor(hex: 0xF7F7F5)
        let view = ModuleWebView(manifest: m, file: file, lebase: lebase, folder: folder, readOnly: true, theme: theme, simulate: simulate)
            .frame(width: size.width, height: size.height)
            .background(Color(nsColor: bg))
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        let win = NSWindow(contentRect: NSRect(x: -10_000, y: -10_000, width: size.width, height: size.height),
                           styleMask: .borderless, backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.contentView = host
        win.orderBack(nil)
        defer { win.orderOut(nil); win.close() }
        // Панель вантажить дані через міст асинхронно — даємо їй намалюватись.
        try? await Task.sleep(nanoseconds: 1_600_000_000)
        guard let web = findWeb(host) else { return nil }
        let cfg = WKSnapshotConfiguration()
        cfg.rect = web.bounds
        guard let img = try? await web.takeSnapshot(configuration: cfg) else { return nil }
        // Підкладаємо фон теми: сторінка модуля прозора.
        let out = NSImage(size: size)
        out.lockFocus()
        bg.setFill(); NSRect(origin: .zero, size: size).fill()
        img.draw(in: NSRect(origin: .zero, size: size))
        out.unlockFocus()
        guard let tiff = out.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }

    private static func findWeb(_ v: NSView) -> WKWebView? {
        if let w = v as? WKWebView { return w }
        for s in v.subviews { if let w = findWeb(s) { return w } }
        return nil
    }
}
