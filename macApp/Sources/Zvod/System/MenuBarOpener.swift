import AppKit
import SwiftUI
import ZvodCore

/// Меню menu bar програмно (правий ⌘ + ⌥, `lebase://menu`; `outside-window.md`, ONB-10c).
/// `MenuBarExtra` свого API для цього не має: шукаємо його `NSStatusBarButton` серед вікон аппки і натискаємо.
/// Якщо іконки не видно (схована за вирізом камери, вимкнена в Налаштуваннях) — те саме меню панеллю під menu bar по центру.
@MainActor
enum MenuBarOpener {
    /// Коли меню відкрили сполученням: `MenuBarMenu` тоді не сприймає затиснутий ⌥ як «⌥-клік → Quick-панель».
    private(set) static var openedByKeyAt: Date?
    static var openedByKey: Bool { openedByKeyAt.map { Date().timeIntervalSince($0) < 1.5 } ?? false }

    static func open() {
        openedByKeyAt = Date()
        if MenuBarFallbackPanel.shared.isShown { MenuBarFallbackPanel.shared.close(); return }
        if AppModel.shared.showMenuBarIcon, let b = statusButton(), isOnScreen(b) {
            NSApp.activate(ignoringOtherApps: true)
            b.performClick(nil)
            return
        }
        MenuBarFallbackPanel.shared.show()
    }

    /// Кнопка status item, яку створив `MenuBarExtra`.
    static func statusButton() -> NSStatusBarButton? {
        for w in NSApp.windows where String(describing: type(of: w)).contains("StatusBarWindow") {
            if let b = find(in: w.contentView) { return b }
        }
        return nil
    }

    /// Підказка при наведенні на іконку (BR-04a: «Агент на паузі до 15:00»); nil — прибрати.
    static func setToolTip(_ text: String?) {
        guard let b = statusButton(), b.toolTip != text else { return }
        b.toolTip = text
    }

    private static func find(in v: NSView?) -> NSStatusBarButton? {
        guard let v else { return nil }
        if let b = v as? NSStatusBarButton { return b }
        for s in v.subviews { if let b = find(in: s) { return b } }
        return nil
    }

    /// Іконку справді видно: вікно status item на екрані і не закрите (за вирізом macOS його ховає).
    private static func isOnScreen(_ b: NSStatusBarButton) -> Bool {
        guard let w = b.window, w.isVisible, w.occlusionState.contains(.visible), w.frame.width > 0 else { return false }
        return NSScreen.screens.contains { $0.frame.intersects(w.frame) }
    }
}

// SET-12 «Запасна панель меню»
/// Запасна панель меню menu bar: та сама `MenuBarMenu`, під вирізом (по його центру; без вирізу — по центру екрана) з
/// відступом 8 pt, на екрані з курсором (`FallbackMenuPlacement`). Ховається, коли втрачає фокус.
@MainActor
final class MenuBarFallbackPanel {
    static let shared = MenuBarFallbackPanel()
    private var panel: KeyPanel?
    private var observer: Any?

    var isShown: Bool { panel?.isVisible == true }

    func show() {
        let p = panel ?? make()
        panel = p
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        p.contentView?.layoutSubtreeIfNeeded()
        let size = p.contentView?.fittingSize ?? NSSize(width: 352, height: 560)
        if let s = screen {
            let f = s.frame
            var notchMid: Double?
            if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea, r.minX > l.maxX { notchMid = (l.maxX + r.minX) / 2 }
            let o = FallbackMenuPlacement.origin(
                screen: .init(x: f.minX, y: f.minY, width: f.width, height: f.height),
                menuBarBottom: s.visibleFrame.maxY, safeTop: s.safeAreaInsets.top, notchMidX: notchMid,
                width: size.width, height: size.height)
            p.setFrame(NSRect(x: o.x, y: o.y, width: size.width, height: size.height), display: true)
        }
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    func close() { panel?.orderOut(nil) }

    private func make() -> KeyPanel {
        let p = KeyPanel(contentRect: NSRect(x: 0, y: 0, width: 352, height: 560), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .popUpMenu
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let host = NSHostingView(rootView: MenuBarMenu().environmentObject(AppModel.shared)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.line)))
        host.sizingOptions = [.preferredContentSize]
        p.contentView = host
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: p, queue: .main) { [weak p] _ in
            MainActor.assumeIsolated { p?.orderOut(nil) }
        }
        return p
    }

    /// Безрамкова панель, що приймає клавіатуру (поле «Дати агенту…»).
    final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
        override func cancelOperation(_ sender: Any?) { orderOut(nil) }
    }
}
