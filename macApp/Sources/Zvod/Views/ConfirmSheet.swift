import AppKit
import SwiftUI
import ZvodCore

/// `ConfirmDialog` (ST-22) аркушем над ключовим вікном аппки — там, де немає SwiftUI `.sheet`: клік у Markdown з будь-якого
/// вікна (головне, перегляд md, тред). Одне підтвердження за раз; нове замінює старе як «Скасувати».
@MainActor
enum ConfirmSheet {
    private static var sheet: NSWindow?

    static func present(title: String, message: String, detail: String? = nil, confirm: String, danger: Bool = false,
                        done: @escaping () -> Void) {
        present(title: title, message: message, detail: detail, confirm: confirm, danger: danger) { (_: Bool) in done() }
    }

    /// Повна форма: іконка програми, опція-галочка з підписом, жовтий рядок (ST-22b). `done` отримує стан галочки.
    static func present(title: String, message: String, detail: String? = nil, icon: ConfirmIcon? = nil,
                        option: String? = nil, optionHint: String? = nil, note: String? = nil,
                        confirm: String, danger: Bool = false, done: @escaping (Bool) -> Void) {
        present(title: title) {
            ConfirmDialog(title: title, message: message, option: option, detail: detail, optionHint: optionHint,
                          icon: icon, note: note, confirm: confirm, danger: danger,
                          cancel: { close() }) { on in close(); done(on) }
        }
    }

    /// Свій вміст аркуша (діалоги модулів MOD-21a / MOD-22) — з тими самими правилами: один за раз; нема вікна — тост
    /// «підтвердь у вікні Lebase» з «Відкрити вікно» (ST-22b), дія лише після підтвердження в аркуші.
    static func present<V: View>(title: String, @ViewBuilder content: @escaping () -> V) {
        close()
        guard let host = NSApp.keyWindow.flatMap({ $0.isVisible && $0.sheetParent == nil && $0.styleMask.contains(.titled) ? $0 : nil })
                ?? NSApp.windows.first(where: { $0.frameAutosaveName == "ZvodMain" && $0.isVisible }) else {
            // Нема над чим показати (клік з menu bar чи «біля камери», ST-22b): дію не виконуємо; «Відкрити вікно» показує
            // головне вікно й одразу цей самий аркуш — дія і далі лише після «Відкрити».
            LinkNotice.show(LinkOpenPolicy.noWindowToast, action: ToastAction(title: LinkOpenPolicy.noWindowAction, shortcut: nil) {
                MainWindowController.shared.show()
                DispatchQueue.main.async {
                    guard MainWindowController.shared.isVisible else { return }
                    present(title: title, content: content)
                }
            })
            return
        }
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        w.title = title
        w.isReleasedWhenClosed = false
        let hosting = NSHostingController(rootView: content())
        hosting.sizingOptions = [.preferredContentSize]
        w.contentViewController = hosting
        sheet = w
        host.beginSheet(w)
    }

    static func close() {
        if let s = sheet, let parent = s.sheetParent { parent.endSheet(s) }
        sheet?.orderOut(nil)
        sheet = nil
    }
}
