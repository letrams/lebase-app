import SwiftUI
import AppKit
import ZvodCore

/// Знак Lebase «L з крапкою» (сітка 24: штрих 3.6, крапка r 2.3 на лінії основи). Крапка — агент.
struct LebaseL: Shape {
    func path(in rect: CGRect) -> Path {
        let k = min(rect.width, rect.height) / 24
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + 7.2 * k, y: rect.minY + 4.2 * k))
        p.addLine(to: CGPoint(x: rect.minX + 7.2 * k, y: rect.minY + 17.5 * k))
        p.addLine(to: CGPoint(x: rect.minX + 14.6 * k, y: rect.minY + 17.5 * k))
        return p
    }
}

struct LebaseMark: View {
    var size: CGFloat = 24
    var ink: Color = Z.text
    var dot: Color? = Z.accent
    /// 0…1 — скільки літери намальовано (для стартового екрана).
    var draw: CGFloat = 1

    var body: some View {
        let k = size / 24
        ZStack(alignment: .topLeading) {
            LebaseL().trim(from: 0, to: draw)
                .stroke(ink, style: StrokeStyle(lineWidth: 3.6 * k, lineCap: .round, lineJoin: .round))
            if let dot {
                Circle().fill(dot).frame(width: 4.6 * k, height: 4.6 * k)
                    .offset(x: (19.6 - 2.3) * k, y: (17.5 - 2.3) * k)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Знак + слово «Lebase» (Inter Bold, трекінг −3.5%).
struct LebaseWordmark: View {
    var size: CGFloat = 24
    var body: some View {
        HStack(spacing: size * 0.3) {
            LebaseMark(size: size)
            Text("Lebase").font(.z(size: size, weight: .bold)).tracking(-0.035 * size).foregroundStyle(Z.text)
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Lebase")
    }
}

// MARK: - Стартовий екран

/// Макет «Бренд Lebase → 5»: літера малюється (0–880 мс) → крапка падає (–1080) → «вмикається» (–1500) → слово і статус (–1800).
/// Лише на першому запуску і після оновлення; «Зменшити рух» — статичний кадр.
@MainActor
enum SplashController {
    private static var panel: NSPanel?
    /// Чи показувався стартовий екран на цьому запуску.
    static private(set) var wasShown = false
    /// Стартовий екран зараз на екрані — важку роботу на головному потоці (заготовка вікна) відкладаємо.
    static var isShowing: Bool { panel != nil }
    private static let versionKey = "lastLaunchedVersion"

    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// Показати, якщо це перший запуск або нова версія. Повертає, чи показав.
    @discardableResult
    static func showIfNeeded(firstRun: Bool, then done: @escaping () -> Void) -> Bool {
        let last = UserDefaults.standard.string(forKey: versionKey)
        UserDefaults.standard.set(currentVersion, forKey: versionKey)
        guard firstRun || last != currentVersion else { done(); return false }
        let st = SplashPlan.status(firstRun: firstRun, previous: last, current: currentVersion)
        wasShown = true
        // BR-05a: оновлення вимкнуло несумісні модулі — жовта крапка і рядок про них замість «було X».
        let off = Updater.shared.adaptModules.keys.sorted().map { id in
            AppModel.shared.modules.first { $0.id == id }?.manifest?.name ?? id
        }
        if !firstRun, last != currentVersion, let line = SplashPlan.disabledLine(off) {
            show(status: st.0, detail: line, warn: true, then: done)
        } else {
            show(status: st.0, detail: st.1, then: done)
        }
        return true
    }

    /// BR-05: вистава ≈ 3.2 с (`SplashPlan`). Зникання — від початку анімації (`SplashView` → `onDone`), а не від створення панелі:
    /// після оновлення аппка стартує повільно, і з фіксованим таймером було видно лише початок літери.
    static func show(status: String, detail: String? = nil, warn: Bool = false, then done: @escaping () -> Void = {}) {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 480), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.level = .floating; p.isReleasedWhenClosed = false
        var finished = false
        let hide: () -> Void = {
            guard !finished else { return }
            finished = true
            NSAnimationContext.runAnimationGroup({ $0.duration = SplashPlan.fadeOut; p.animator().alphaValue = 0 }, completionHandler: {
                MainActor.assumeIsolated { p.orderOut(nil); if panel === p { panel = nil }; done() }
            })
        }
        p.contentView = NSHostingView(rootView: SplashView(status: status, detail: detail, warn: warn, onDone: hide))
        p.center()
        p.alphaValue = 0
        p.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = SplashPlan.fadeIn; p.animator().alphaValue = 1 }
        panel = p
        DispatchQueue.main.asyncAfter(deadline: .now() + SplashPlan.safety) { MainActor.assumeIsolated { hide() } }
    }
}

struct SplashView: View {
    let status: String
    /// Другий рядок під статусом (BR-05a: «було 0.4»).
    var detail: String? = nil
    /// BR-05a: модуль не пройшов перевірку — крапка жовта.
    var warn = false
    /// Вистава дограла (з утриманням `SplashPlan.hold`) — можна ховати панель.
    var onDone: (() -> Void)? = nil
    @StateObject private var s: SplashState

    init(status: String, detail: String? = nil, warn: Bool = false, still: Bool = false, onDone: (() -> Void)? = nil) {
        self.status = status
        self.detail = detail
        self.warn = warn
        self.onDone = onDone
        let st = SplashState()
        if still { st.finish() }
        _s = StateObject(wrappedValue: st)
    }
    private var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var body: some View {
        ZStack {
            RadialGradient(colors: [Color(hex: 0x24262E), Color(hex: 0x16171C), Color(hex: 0x101115)],
                           center: UnitPoint(x: 0.5, y: 0.38), startRadius: 0, endRadius: 520)
            HStack(spacing: 26) {
                ZStack(alignment: .topLeading) {
                    LebaseMark(size: 150, ink: Color(hex: 0xECEDEF), dot: nil, draw: s.draw)
                    // «Вмикання»: кільце розходиться від крапки.
                    Circle().fill(warn ? Z.yellow : Z.accent).frame(width: 28.75, height: 28.75)
                        .scaleEffect(s.glow).opacity(s.glowOpacity)
                        .offset(x: (19.6 - 2.3) * 6.25, y: (17.5 - 2.3) * 6.25)
                    Circle().fill(warn ? Z.yellow : Z.accent).frame(width: 28.75, height: 28.75)
                        .scaleEffect(s.dotScale).opacity(s.dotOpacity)
                        .offset(x: (19.6 - 2.3) * 6.25, y: (17.5 - 2.3) * 6.25 + s.dotDrop)
                }
                .frame(width: 150, height: 150)
                Text("Lebase").font(.z(size: 84, weight: .bold)).tracking(-0.035 * 84)
                    .foregroundStyle(Color(hex: 0xECEDEF))
                    .opacity(s.word).offset(x: (1 - s.word) * -14)
            }
            VStack {
                Spacer()
                VStack(spacing: 4) {
                    HStack(spacing: 10) {
                        Circle().fill(Z.accent).frame(width: 7, height: 7)
                        Text(status).font(.z(size: 13)).foregroundStyle(Color(hex: 0xA3A8B3))
                    }
                    if let detail { Text(detail).font(.z(size: 12)).foregroundStyle(Color(hex: 0x80868F)) }
                }
                .opacity(s.word).padding(.bottom, 56)
            }
            // BR-05: версія — у кутку.
            Text(SplashController.currentVersion).font(.z(size: 11, design: .monospaced)).foregroundStyle(Color(hex: 0x80868F))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(EdgeInsets(top: 0, leading: 0, bottom: 18, trailing: 22))
                .opacity(s.word)
        }
        .frame(width: 760, height: 480)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
        .environment(\.colorScheme, .dark)
        .onAppear {
            if s.word == 0 { reduce ? s.finish() : s.run() }
            // «Зменшити рух» — статичний кадр стоїть стільки ж, скільки вистава.
            if let onDone { DispatchQueue.main.asyncAfter(deadline: .now() + SplashPlan.fadeOutAt) { onDone() } }
        }
        .accessibilityElement(children: .ignore).accessibilityLabel("Lebase \(SplashController.currentVersion). \(status)")
    }
}

@MainActor
final class SplashState: ObservableObject {
    @Published var draw: CGFloat = 0
    @Published var dotScale: CGFloat = 0
    @Published var dotOpacity: Double = 0
    @Published var dotDrop: CGFloat = -25
    @Published var glow: CGFloat = 0.6
    @Published var glowOpacity: Double = 0
    @Published var word: Double = 0

    func finish() { draw = 1; dotScale = 1; dotOpacity = 1; dotDrop = 0; word = 1 }

    func run() {
        withAnimation(.timingCurve(0.6, 0, 0.2, 1, duration: 0.88)) { draw = 1 }
        after(0.88) {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.5)) { self.dotScale = 1; self.dotOpacity = 1; self.dotDrop = 0 }
        }
        after(1.08) {
            self.glowOpacity = 0.55
            withAnimation(.easeOut(duration: 0.42)) { self.glow = 2.2; self.glowOpacity = 0 }
        }
        after(SplashPlan.wordAt) { withAnimation(.timingCurve(0.2, 0.7, 0.2, 1, duration: SplashPlan.wordDuration)) { self.word = 1 } }
    }

    private func after(_ t: Double, _ f: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + t) { MainActor.assumeIsolated { f() } }
    }
}
