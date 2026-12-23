import AppKit
import SwiftUI
import WebKit
import ZvodCore

/// MOD-12a / MOD-12b (20.11): сторінка модуля поза екраном — для тихої команди з ⌘K і режиму ⌥Space.
/// Той самий `ModuleWebView` (міст, мережа, межі reads/writes), лише у прихованому вікні; після 60 с тиші вікно закривається.
@MainActor
final class ModuleBackground {
    static let shared = ModuleBackground()

    private final class Host {
        let window: NSWindow
        var web: WKWebView?
        var closeWork: DispatchWorkItem?
        init(window: NSWindow) { self.window = window }
    }
    private var hosts: [String: Host] = [:]

    enum Outcome { case ok(String), failed(String) }

    /// Викликати функцію сторінки модуля (`onLebaseCommand` / `onLebaseQuick`) з аргументом і дочекатися відповіді
    /// (рядок або Promise рядка). Функції немає / не відповіла за `timeout` — `failed`.
    /// `context` — MOD-12a: другим аргументом («міт «Acme sync»»); модулі зі старим `onLebaseQuick(text)` його просто не беруть.
    func call(_ m: ModuleManifest, function: String, argument: String, context: String? = nil, timeout: Double) async -> Outcome {
        let h = host(for: m)
        h.closeWork?.cancel()
        defer { scheduleClose(m.id) }
        let deadline = Date().addingTimeInterval(timeout)
        // Чекаємо сторінку і функцію (перше завантаження — кілька сотень мс).
        while Date() < deadline {
            if let web = h.web, !web.isLoading,
               (try? await web.callAsyncJavaScript("return typeof window[f] === 'function'", arguments: ["f": function], contentWorld: .page)) as? Bool == true {
                break
            }
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
        guard let web = h.web, Date() < deadline else { return .failed("модуль не відповів") }
        let js = "const r = await window[f](a, c || undefined); return r == null ? '' : String(r)"
        do {
            let left = max(0.5, deadline.timeIntervalSinceNow)
            let r = try await withThrowingTaskGroup(of: String.self) { g -> String in
                g.addTask { @MainActor in (try await web.callAsyncJavaScript(js, arguments: ["f": function, "a": argument, "c": context ?? ""], contentWorld: .page) as? String) ?? "" }
                g.addTask { try await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)); throw CancellationError() }
                let first = try await g.next() ?? ""
                g.cancelAll()
                return first
            }
            return .ok(String(r.prefix(80)))
        } catch is CancellationError {
            return .failed("модуль не відповів")
        } catch {
            let msg = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String ?? error.localizedDescription
            return .failed(String(msg.prefix(80)))
        }
    }

    private func host(for m: ModuleManifest) -> Host {
        if let h = hosts[m.id] { return h }
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 480, height: 640), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.alphaValue = 0
        w.ignoresMouseEvents = true
        let h = Host(window: w)
        let root = AppModel.shared.lebase.root
        w.contentView = NSHostingView(rootView: ModuleWebView(manifest: m, file: m.panel ?? "panel.html", lebase: root,
                                                              onWeb: { [weak h] web in h?.web = web })
            .frame(width: 480, height: 640))
        w.orderBack(nil)
        hosts[m.id] = h
        return h
    }

    private func scheduleClose(_ id: String) {
        guard let h = hosts[id] else { return }
        let w = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let h = self.hosts.removeValue(forKey: id) else { return }
                h.window.contentView = nil
                h.window.close()
            }
        }
        h.closeWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 60, execute: w)
    }
}
