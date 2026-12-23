import AppKit
import SwiftUI
import ZvodCore

/// Стан рамки головного вікна, який треба знати SwiftUI: повний екран (без «світлофора» — без відступу під нього).
@MainActor
final class WindowChrome: ObservableObject {
    static let shared = WindowChrome()
    @Published private(set) var fullScreen = false
    /// Повний екран: висота смуги title bar, що лишається поверх контенту (macOS 27 з видимим меню в повному екрані).
    @Published private(set) var fullScreenTopInset: CGFloat = 0
    /// MAIN-31: у повному екрані «світлофор» зараз виїхав (курсор біля верхнього краю) — вкладки зсуваються праворуч.
    @Published private(set) var titlebarRevealed = false
    fileprivate func set(_ v: Bool) { if fullScreen != v { fullScreen = v }; if !v { setInset(0); setRevealed(false) } }
    fileprivate func setInset(_ v: CGFloat) { if fullScreenTopInset != v { fullScreenTopInset = v } }
    fileprivate func setRevealed(_ v: Bool) {
        guard titlebarRevealed != v else { return }
        withMotion(Motion.move) { titlebarRevealed = v }   // той самий рух, що й виїзд «світлофора», без стрибка
    }
}

/// MAIN-31: чи видно зараз «світлофор» у повному екрані. Публічного API «title bar виїхав» в AppKit немає
/// (`NSTitlebarAccessoryViewController` дає лише `fullScreenMinHeight`), тож міряємо саму кнопку закриття:
/// у повному екрані вона живе в окремому вікні title bar, яке macOS тримає за верхнім краєм екрана і висуває
/// при наведенні. Видно — коли середина кнопки в межах екрана, а її вікно видиме й непрозоре.
/// Коли міряти: рух миші (локальний монітор, лише в повному екрані) і переміщення вікна title bar
/// (`didMoveNotification`) запускають короткий опит раз на 80 мс, поки стан не встоїться і курсор не піде
/// від верхнього краю на 1,5 с — виїзд іде із затримкою після зупинки курсора, тож одного заміру мало.
/// Поза повним екраном нічого не працює.
@MainActor
private final class TitlebarRevealWatcher {
    private weak var window: NSWindow?
    private var monitor: Any?
    private var moveObserver: NSObjectProtocol?
    private var timer: Timer?
    private var quietSince: Date?

    func start(_ w: NSWindow) {
        stop()
        window = w
        w.acceptsMouseMovedEvents = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged]) { [weak self] e in
            MainActor.assumeIsolated { self?.poke() }
            return e
        }
        if let tw = w.standardWindowButton(.closeButton)?.window, tw !== w {
            moveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: tw, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.poke() }
            }
        }
        poke()
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        if let o = moveObserver { NotificationCenter.default.removeObserver(o) }
        monitor = nil; moveObserver = nil
        timer?.invalidate(); timer = nil
        WindowChrome.shared.setRevealed(false)
    }

    private func poke() {
        quietSince = nil
        sample()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.08, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
    }

    private func tick() {
        sample()
        guard let w = window, let screen = w.screen else { timer?.invalidate(); timer = nil; return }
        let nearTop = NSEvent.mouseLocation.y > screen.frame.maxY - 90
        if nearTop || WindowChrome.shared.titlebarRevealed { quietSince = nil; return }
        let since = quietSince ?? Date()
        quietSince = since
        if Date().timeIntervalSince(since) > 1.5 { timer?.invalidate(); timer = nil }
    }

    private func sample() {
        WindowChrome.shared.setRevealed(Self.revealed(window))
    }

    static func revealed(_ w: NSWindow?) -> Bool {
        guard let w, w.styleMask.contains(.fullScreen), let screen = w.screen,
              let btn = w.standardWindowButton(.closeButton), let bw = btn.window,
              bw.isVisible, bw.alphaValue > 0.05, !btn.isHiddenOrHasHiddenAncestor else { return false }
        let r = bw.convertToScreen(btn.convert(btn.bounds, to: nil))
        return r.midY < screen.frame.maxY && r.midY > screen.frame.minY
    }
}

@MainActor
final class MainWindowController: NSObject, NSWindowDelegate {
    static let shared = MainWindowController()
    private var window: NSWindow?
    private let reveal = TitlebarRevealWatcher()

    var isVisible: Bool { window?.isVisible ?? false }
    var isKey: Bool { window?.isKeyWindow ?? false }
    var contentWidth: CGFloat { window?.contentLayoutRect.width ?? 1280 }

    func show() {
        let wasFront = NSApp.isActive && (window?.isVisible ?? false) && (window?.isKeyWindow ?? false)
        let wasVisible = window?.isVisible ?? false
        let w = window ?? make()
        if NSApp.isHidden { NSApp.unhide(nil) }   // сховане з повного екрана — повертаємо всю аппку
        w.makeKeyAndOrderFront(nil)
        // ST-30 (1): поява 180 мс — scale 0,96→1 + fade; уже видиме вікно лише виходить наперед, без руху.
        if !wasVisible, !w.styleMask.contains(.fullScreen) { WindowMotion.appear(w, fromCursor: true) }
        DockPolicy.apply()
        NSApp.activate(ignoringOtherApps: true)
        UsageTracker.shared.windowShown(wasFront: wasFront)   // SET-01b: відкриття і звідки
        if !wasVisible { Updater.shared.windowOpened() }   // MAIN-11c: перевірка критичного, не частіше разу на годину
    }

    /// Заготовка вікна на старті (21.11): перше відкриття — це побудова всього дерева SwiftUI (≈ 0,35 с у релізі на
    /// пісочниці), повторні — ≈ 30 мс. Тож після першого читання бази збираємо і розкладаємо вікно приховано
    /// (≈ 0,25 с, поки людина ще не дивиться) — перше відкриття правим ⌘ стає ≈ 30–90 мс. Вікно вже є — нічого;
    /// поки сплеш — пізніше, щоб не смикати його анімацію.
    func prewarm(attempt: Int = 0) {
        guard window == nil else { return }
        if SplashController.isShowing, attempt < 20 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { self.prewarm(attempt: attempt + 1) } }
            return
        }
        let w = make()
        w.contentView?.layoutSubtreeIfNeeded()
        w.displayIfNeeded()
    }

    func resize(to size: NSSize) {
        let w = window ?? make()
        var f = w.frame
        f.origin.y += f.height - size.height
        f.size = size
        w.setFrame(f, display: true)
        show()
    }

    // Закрили / сховали вікно — за політикою «коли відкрите вікно» іконка з Dock зникає.
    func windowWillClose(_ notification: Notification) {
        DispatchQueue.main.async { DockPolicy.apply() }
    }

    // Повний екран: порожній toolbar у ньому малюється окремою непрозорою смугою зверху і закриває вкладки
    // (вони стоять у title bar, бо MainWindow ігнорує safe area). Тож на час повного екрана toolbar ховаємо —
    // вкладки лишаються нагорі; «світлофор» і меню виїжджають поверх, лише коли курсор біля краю.
    func windowWillEnterFullScreen(_ notification: Notification) {
        window?.toolbar?.isVisible = false
        WindowChrome.shared.set(true)
    }

    // Смуга заголовка в повному екрані лежить поверх контенту і safe area її не враховує —
    // міряємо її (кадр мінус contentLayoutRect) і відсуваємо вкладки нижче.
    func windowDidEnterFullScreen(_ notification: Notification) {
        guard let w = window else { return }
        WindowChrome.shared.setInset(max(0, w.frame.height - w.contentLayoutRect.height))
        reveal.start(w)
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) { leaveFullScreen() }
    func windowWillExitFullScreen(_ notification: Notification) { leaveFullScreen() }
    func windowDidExitFullScreen(_ notification: Notification) { leaveFullScreen() }

    private func leaveFullScreen() {
        reveal.stop()
        window?.toolbar?.isVisible = true
        WindowChrome.shared.set(false)
    }

    /// `lebase://debug/fullscreen` — увійти / вийти з повного екрана (перевірка вкладок і налаштувань поверх).
    func toggleFullScreen() {
        let w = window ?? make()
        show()
        w.toggleFullScreen(nil)
    }

    var isFullScreen: Bool { window?.styleMask.contains(.fullScreen) ?? false }

    /// Клавіша вікна (правий ⌘ / правий ⌥ / ⌘ двічі, ⌥⇧L). ONB-10b: повторний натиск ховає — якщо так налаштовано;
    /// відкривається на екрані з курсором або на головному.
    func toggle() {
        let w = window
        switch WindowToggle.action(visible: w?.isVisible ?? false, key: w?.isKeyWindow ?? false,
                                   fullScreen: isFullScreen, toggleHides: WindowKey.toggleHides) {
        case .focus:   // SET-07a: лише фокус
            NSApp.activate(ignoringOtherApps: true); w?.makeKeyAndOrderFront(nil)
        case .hideWindow:
            if let w { WindowMotion.disappear(w) { DockPolicy.apply() } }   // ST-30 (1): ховання 120 мс
        case .hideApp:
            NSApp.hide(nil)   // повний екран: orderOut ламає його Space (WindowToggle у ядрі)
        case .show:
            moveToTargetScreen()
            show()
        }
    }

    /// Вікно на іншому екрані — переносимо на потрібний, зберігаючи розмір (центр трохи вище середини).
    private func moveToTargetScreen() {
        let w = window ?? make()
        let target: NSScreen? = WindowKey.onCursorScreen
            ? NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
            : NSScreen.screens.first
        guard let s = target, w.screen != s, !w.styleMask.contains(.fullScreen) else { return }
        let v = s.visibleFrame
        var f = w.frame
        f.size.width = min(f.width, v.width); f.size.height = min(f.height, v.height)
        f.origin.x = v.midX - f.width / 2
        f.origin.y = min(v.maxY - f.height, v.midY - f.height / 2 + v.height * 0.05)
        w.setFrame(f, display: false)
    }

    static func screenKey() -> String { ScreenSetKey.name(frames: NSScreen.screens.map(\.frame)) }

    private func make() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 900),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Lebase"
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        // Порожній toolbar у стилі unified робить title bar заввишки ~52 pt зі «світлофором» по центру;
        // MainWindow ігнорує safe area зверху і кладе вкладки в той самий рядок.
        w.toolbar = NSToolbar(identifier: "ZvodMainToolbar")
        w.toolbarStyle = .unified
        w.titlebarSeparatorStyle = .none
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none   // ST-30: свій рух (WindowMotion), без системного zoom
        w.backgroundColor = NSColor(Z.window)
        w.minSize = NSSize(width: 760, height: 520)
        // ST-20: свій розмір і положення на кожен набір екранів; новий набір — спершу старе спільне «ZvodMain», далі по центру.
        let key = Self.screenKey()
        if !w.setFrameUsingName(key), !w.setFrameUsingName(ScreenSetKey.base) { w.center() }
        w.setFrameAutosaveName(key)
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak w] _ in
            MainActor.assumeIsolated {
                guard let w, !w.styleMask.contains(.fullScreen) else { return }
                let k = Self.screenKey()
                guard k != w.frameAutosaveName else { return }
                // Старий набір не перезаписуємо: autosave уже зберіг його при останньому русі людини, а зараз рамку посунула macOS.
                // Цей набір уже бачили — його розмір і місце; ні — лишаємо, як стоїть (macOS сам перенесе на живий екран).
                _ = w.setFrameUsingName(k)
                w.setFrameAutosaveName(k)
            }
        }
        w.contentView = NSHostingView(rootView: MainWindow().environmentObject(AppModel.shared))
        w.delegate = self
        window = w
        return w
    }
}
