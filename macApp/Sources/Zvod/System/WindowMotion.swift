import AppKit
import QuartzCore

/// Рух вікон і панелей (`ST-30` 1–2, нотатка «Для розробки — рух»): власна анімація замість системного zoom.
/// Прозорість — `NSAnimationContext` на `alphaValue`, масштаб і зсув — шар рамки вікна (контент не перерозкладається).
/// «Зменшити рух» — лише fade 100 мс, без масштабу, зсувів і пульсу. Нічого не блокує ввід: вікно ключове одразу.
@MainActor
enum WindowMotion {
    /// `lebase://debug/motion?slow=10` — уповільнити рух для перевірки знімками (лише dev).
    static var slow: Double = 1
    private static let outCurve = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)   // ease-out (поява)
    private static let inCurve = CAMediaTimingFunction(name: .easeIn)                       // ease-in (зникнення)
    /// Spring без перельоту понад 3% — крива з легким «доїздом».
    private static let springCurve = CAMediaTimingFunction(controlPoints: 0.25, 1.1, 0.4, 1)

    /// Шар, який рухаємо: рамка вікна (з title bar і «світлофором»), інакше — контент.
    private static func layer(_ w: NSWindow) -> CALayer? {
        let v = w.contentView?.superview ?? w.contentView
        v?.wantsLayer = true
        return v?.layer
    }

    /// Масштаб навколо точки `at` шару (типово центр; anchorPoint у AppKit — лівий нижній кут).
    private static func scaled(_ s: CGFloat, in bounds: CGRect, dy: CGFloat = 0, at p: CGPoint? = nil) -> CATransform3D {
        let c = p ?? CGPoint(x: bounds.midX, y: bounds.midY)
        var t = CATransform3DMakeTranslation(c.x, c.y + dy, 0)
        t = CATransform3DScale(t, s, s, 1)
        return CATransform3DTranslate(t, -c.x, -c.y, 0)
    }

    /// ST-30 (1): «з точки, де курсор» — масштаб від курсора, а поза вікном — від найближчої до нього точки вікна
    /// (видно, з якого боку прийшло). Курсор на іншому екрані — від центру.
    private static func cursorPoint(in w: NSWindow, bounds: CGRect) -> CGPoint? {
        let m = NSEvent.mouseLocation, f = w.frame
        guard let s = w.screen, s.frame.contains(m) else { return nil }
        let x = min(max(m.x, f.minX), f.maxX) - f.minX
        let y = min(max(m.y, f.minY), f.maxY) - f.minY
        return CGPoint(x: x * bounds.width / max(f.width, 1), y: y * bounds.height / max(f.height, 1))
    }

    private static func animateTransform(_ l: CALayer, from: CATransform3D, duration: Double, curve: CAMediaTimingFunction) {
        let a = CABasicAnimation(keyPath: "transform")
        a.fromValue = from
        a.toValue = CATransform3DIdentity
        a.duration = duration * slow
        a.timingFunction = curve
        l.transform = CATransform3DIdentity
        l.add(a, forKey: "lebaseMotion")
    }

    /// Поява: fade + масштаб `scale`→1 і/або падіння на `drop` pt зверху. Вікно вже показане й ключове.
    static func appear(_ w: NSWindow, scale: CGFloat = 0.96, drop: CGFloat = 0, duration: Double = 0.18, spring: Bool = false, fromCursor: Bool = false) {
        w.animationBehavior = .none
        let reduce = Motion.reduce
        w.alphaValue = 0
        if !reduce, let l = layer(w) {
            let at = fromCursor ? cursorPoint(in: w, bounds: l.bounds) : nil
            animateTransform(l, from: scaled(scale, in: l.bounds, dy: drop, at: at), duration: duration, curve: spring ? springCurve : outCurve)
        }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = (reduce ? 0.1 : duration) * slow
            ctx.timingFunction = reduce ? CAMediaTimingFunction(name: .easeInEaseOut) : outCurve
            w.animator().alphaValue = 1
        }
    }

    /// Ховання: fade (ease-in, 120 мс), потім `orderOut` і повернути прозорість.
    static func disappear(_ w: NSWindow, duration: Double = 0.12, then done: @escaping () -> Void = {}) {
        guard w.isVisible else { done(); return }
        // Вікно в повному екрані не ховаємо orderOut — ламається його Space (WindowToggle у ядрі); ховаємо аппку.
        if w.styleMask.contains(.fullScreen) { NSApp.hide(nil); done(); return }
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = (Motion.reduce ? 0.1 : duration) * slow
            ctx.timingFunction = inCurve
            w.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                w.orderOut(nil)
                w.alphaValue = 1
                done()
            }
        })
    }

    /// Quick-панель після ↵: «летить» у значок menu bar — знімок панелі в тимчасовому прозорому вікні зменшується
    /// і їде до значка (розмір вікна змінюється, SwiftUI не перерозкладається), тане; справжня панель ховається одразу.
    /// На значку — пульс. Немає значка на цьому екрані (за вирізом) чи «Зменшити рух» — звичайне ховання.
    static func fly(_ w: NSWindow, then done: @escaping () -> Void) {
        guard !Motion.reduce, let button = MenuBarOpener.statusButton(), let bw = button.window,
              let screen = w.screen, bw.screen == screen,
              let view = w.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { disappear(w, then: done); return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(rep)
        let target = bw.convertToScreen(button.convert(button.bounds, to: nil))
        let ghost = NSPanel(contentRect: w.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        ghost.isOpaque = false
        ghost.backgroundColor = .clear
        ghost.hasShadow = true
        ghost.level = .statusBar
        ghost.ignoresMouseEvents = true
        ghost.animationBehavior = .none
        let iv = NSImageView(frame: NSRect(origin: .zero, size: w.frame.size))
        iv.image = image
        iv.imageScaling = .scaleProportionallyUpOrDown
        iv.autoresizingMask = [.width, .height]
        ghost.contentView = iv
        ghost.orderFrontRegardless()
        w.orderOut(nil)
        // Кінцевий розмір — пропорційно, шириною ~ значка ×3, центром на значку.
        let k = max(0.06, min(1, target.width * 3 / w.frame.width))
        let size = NSSize(width: w.frame.width * k, height: w.frame.height * k)
        let end = NSRect(x: target.midX - size.width / 2, y: target.midY - size.height / 2, width: size.width, height: size.height)
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.24 * slow
            ctx.timingFunction = inCurve
            ghost.animator().setFrame(end, display: true)
            ghost.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                ghost.orderOut(nil)
                pulse(button)
                done()
            }
        })
    }

    /// Пульс значка menu bar: 1 → 1,25 → 1 за 300 мс. «Зменшити рух» — без пульсу.
    static func pulse(_ button: NSView) {
        guard !Motion.reduce else { return }
        button.wantsLayer = true
        guard let l = button.layer else { return }
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = [CATransform3DIdentity, scaled(1.25, in: l.bounds), CATransform3DIdentity].map { NSValue(caTransform3D: $0) }
        a.keyTimes = [0, 0.4, 1]
        a.duration = 0.3 * slow
        a.timingFunction = outCurve
        l.add(a, forKey: "lebasePulse")
    }
}
