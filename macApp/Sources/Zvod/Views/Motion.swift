import SwiftUI
import AppKit
import ZvodCore

/// Рух (`ST-30`, нотатка «Для розробки — рух»): спільні криві й переходи. При системному «Зменшити рух» —
/// лише fade 100 мс, без масштабу, зсувів і пульсу. Нові анімації в робочих екранах — тільки через `Motion`.
enum Motion {
    static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private static let fade = Animation.easeInOut(duration: 0.1)

    /// Поява: ease-out (типово 180 мс).
    static func appear(_ d: Double = 0.18) -> Animation { reduce ? fade : .easeOut(duration: d) }
    /// Зникнення: ease-in, коротше (типово 120 мс).
    static func disappear(_ d: Double = 0.12) -> Animation { reduce ? fade : .easeIn(duration: d) }
    /// Переміщення: spring без перельоту понад 3%.
    /// MOD-03a: кнопка розкривається вліво — 200 мс; зі «Зменшити рух» — nil: ширина без анімації, підпис — `fadeLabel`.
    static var expand: Animation? { reduce ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.2) }
    static var collapse: Animation? { reduce ? nil : .easeIn(duration: 0.15) }
    /// Підпис, що зʼявляється поруч, — прозорістю за 100 мс (і зі «Зменшити рух»).
    static var fadeLabel: AnyTransition { .opacity.animation(.easeOut(duration: 0.1)) }
    /// Скелетон «вантажиться» — повільне дихання прозорості; зі «Зменшити рух» — nil (статично).
    static var breathe: Animation? { reduce ? nil : .easeInOut(duration: 0.9).repeatForever(autoreverses: true) }
    static var move: Animation { reduce ? fade : .spring(response: 0.3, dampingFraction: 0.85) }
    /// Рамка вибраної вкладки — spring 220 мс.
    static var tab: Animation { reduce ? fade : .spring(response: 0.22, dampingFraction: 0.86) }
    /// Кут іконки, що крутиться (↻ синку, MOD-03b), за часом `TimelineView(.animation)`; зі «Зменшити рух» — 0 (не крутиться).
    static func spin(_ date: Date, period: Double = 1.2) -> Angle {
        reduce ? .zero : .degrees(date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period * 360)
    }
    /// Рядки списку по одному: затримка 40 мс на індекс, анімуються перші 8.
    static func staggered(_ i: Int) -> Animation {
        reduce ? fade : .easeOut(duration: 0.18).delay(Double(min(i, 8)) * 0.04)
    }

    /// Виїзд від краю + fade; при «Зменшити рух» — лише fade.
    static func slide(_ edge: Edge) -> AnyTransition { reduce ? .opacity : .move(edge: edge).combined(with: .opacity) }
    /// Поява зі зсувом на `y` pt.
    static func rise(_ y: CGFloat = 4) -> AnyTransition { reduce ? .opacity : .opacity.combined(with: .offset(y: y)) }
    /// Вʼїзд збоку на `x` pt + fade (рядки нового від Збору); при «Зменшити рух» — лише fade.
    static func enter(x: CGFloat) -> AnyTransition { reduce ? .opacity : .opacity.combined(with: .offset(x: x)) }
    /// Поява з масштабом (поповери, палітра).
    static func pop(_ scale: CGFloat = 0.98) -> AnyTransition { reduce ? .opacity : .opacity.combined(with: .scale(scale: scale)) }
}

/// ST-30 (5): короткий спалах кільця акцентом (3 pt, 35%) — «ось сюди прийшло нове»; при «Зменшити рух» — без спалаху.
/// Спалахує раз на `trigger` (новий збір) за запуск аппки: повторне відкриття тієї ж сторінки — без спалаху.
private struct FlashRing<T: Hashable>: ViewModifier {
    let trigger: T
    let delay: Double
    let key: String
    @StateObject private var on = Flag()

    func body(content: Content) -> some View {
        content
            .overlay(Capsule().strokeBorder(Z.accent.opacity(on.on ? 0.35 : 0), lineWidth: 3).padding(-3).allowsHitTesting(false))
            .onAppear { flash() }
            .onChange(of: trigger) { _, _ in flash() }
    }

    private func flash() {
        let id = "\(trigger)#\(key)"
        guard !Motion.reduce, !FlashMemo.fired.contains(id) else { return }
        FlashMemo.fired.insert(id)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
            withAnimation(.easeOut(duration: 0.12)) { on.on = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { withAnimation(.easeIn(duration: 0.35)) { on.on = false } }
        }
    }
}

@MainActor private enum FlashMemo { static var fired: Set<String> = [] }

extension View {
    /// `key` — що саме спалахує в межах `trigger` (знахідка), щоб кожен чип збору — раз.
    func flashRing<T: Hashable>(trigger: T, key: String = "", delay: Double = 0) -> some View { modifier(FlashRing(trigger: trigger, delay: delay, key: key)) }
}

/// `withAnimation` з урахуванням «Зменшити рух» (крива вже з `Motion`).
@discardableResult
func withMotion<R>(_ a: Animation = Motion.appear(), _ body: () throws -> R) rethrows -> R {
    try withAnimation(a, body)
}

// MARK: - Оголошення для VoiceOver (ST-21)

/// Зміни стану, яких не видно з фокусу (тост, агент почав і закінчив), VoiceOver читає вголос. Без VoiceOver — нічого.
@MainActor
enum Announce {
    static func say(_ text: String, high: Bool = false) {
        guard NSWorkspace.shared.isVoiceOverEnabled, !text.isEmpty else { return }
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text,
                                        .priority: (high ? NSAccessibilityPriorityLevel.high : .medium).rawValue])
    }
}

// MARK: - Фокус (ST-21)

/// Кільце фокусу клавіатури: синє 2 px з відступом 2 px (`box-shadow: 0 0 0 2px window, 0 0 0 4px blue`).
/// Системне кільце вимкнено; кнопки на macOS беруть фокус лише з клавіатури (Tab), тож клік мишею кільця не малює.
struct FocusRing<S: InsettableShape>: ViewModifier {
    let shape: S
    var on: Bool? = nil
    @Environment(\.isFocused) private var focused

    func body(content: Content) -> some View {
        content
            .focusEffectDisabled()
            .overlay {
                if on ?? focused {
                    shape.inset(by: -4).strokeBorder(Z.blue, lineWidth: 2).allowsHitTesting(false)
                }
            }
    }
}

extension View {
    /// Кільце, коли елемент у фокусі клавіатури.
    func zFocusRing<S: InsettableShape>(_ shape: S) -> some View { modifier(FocusRing(shape: shape)) }
    /// Кільце за явним станом (курсор ↑↓ у списку).
    func zFocusRing<S: InsettableShape>(_ shape: S, on: Bool) -> some View { modifier(FocusRing(shape: shape, on: on)) }
}

// MARK: - ↑↓ / Space / ↵ по рядках (ST-21)

/// Курсор клавіатури в «Хвостах» і «Зараз»: ↑↓ — рядки, Space — галочка (як клік по чекбоксу, з 600 мс на «передумав»),
/// ↵ — тред, Esc / клік мишею — сховати курсор. Не в полях вводу. Порядок рядків кожен список віддає через `setOrder`.
@MainActor
final class RowKeyboard: ObservableObject {
    static let shared = RowKeyboard()

    enum Action: Equatable { case toggle, open }
    struct Fire: Equatable { let key: String; let action: Action; let n: Int }

    /// Ключ рядка під курсором (`rawLine`) і вкладка, де він.
    @Published private(set) var cursor: String?
    @Published private(set) var cursorTab: MainTab?
    @Published private(set) var fired: Fire?
    private var orders: [MainTab: [String]] = [:]
    private var monitor: Any?
    private var seq = 0

    func isCursor(_ key: String, in tab: MainTab) -> Bool { cursor == key && cursorTab == tab }

    func setOrder(_ tab: MainTab, _ keys: [String]) {
        orders[tab] = keys
        if cursorTab == tab, RowCursor.prune(cursor, to: keys) == nil { cursor = nil }
        install()
    }

    private func install() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] e in
            guard let self else { return e }
            return self.handle(e)
        }
    }

    private func handle(_ e: NSEvent) -> NSEvent? {
        let m = AppModel.shared
        if e.type == .leftMouseDown { if cursor != nil { cursor = nil }; return e }
        guard e.window?.frameAutosaveName == "ZvodMain",
              e.modifierFlags.intersection([.command, .option, .control]).isEmpty,
              !(e.window?.firstResponder is NSTextView),
              m.moduleShown == nil, !m.inboxShown, m.zvodkaShown == nil, !m.moduleCreateShown,
              let order = orders[m.tab], !order.isEmpty else { return e }
        let tab = m.tab
        let here = cursorTab == tab ? cursor : nil
        switch e.keyCode {
        case 125, 126: // ↓ ↑
            cursor = RowCursor.step(here, in: order, by: e.keyCode == 125 ? 1 : -1)
            cursorTab = tab
            return nil
        case 49, 36, 76: // Space, ↵
            guard let k = here, order.contains(k) else { return e }
            seq += 1
            fired = Fire(key: k, action: e.keyCode == 49 ? .toggle : .open, n: seq)
            return nil
        case 53, 48: // Esc, Tab — курсор геть, подія йде далі
            if cursor != nil { cursor = nil }
            return e
        default:
            return e
        }
    }
}
