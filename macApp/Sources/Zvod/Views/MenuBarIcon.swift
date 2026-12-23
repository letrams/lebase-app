import AppKit
import SwiftUI
import ZvodCore

/// Іконка menu bar (`BR-04`, `BR-04a`): знак «L» — шаблонне зображення (колір під тему menu bar),
/// колір має лише крапка-стан. Пріоритет — `MenuDot.resolve` у ядрі; офлайн — порожнє кільце, «немає Claude Code» — червона, як помилка.
enum MenuBarIcon {
    typealias State = MenuDot

    /// `pulse` 0…1 — «дихання» крапки, поки агент працює (раз на 1.6 с). `badge` — лічильник Inbox праворуч від знака.
    static func image(_ state: State, pulse: Double = 1, focusColor: NSColor = NSColor(hex: 0x7AA7FF), badge: String? = nil, queue: Int = 0) -> NSImage {
        let font = NSFont(name: "Inter-SemiBold", size: 12) ?? NSFont(name: "Inter", size: 12) ?? NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
        let text = badge.map { NSAttributedString(string: $0, attributes: [.font: font, .foregroundColor: NSColor.labelColor]) }
        // BR-04a «агент питає»: помаранчева крапка + «?» праворуч.
        let qFont = NSFont(name: "Inter-ExtraBold", size: 10) ?? NSFont.systemFont(ofSize: 10, weight: .heavy)
        let question = state == .attention ? NSAttributedString(string: "?", attributes: [.font: qFont, .foregroundColor: accent]) : nil
        let qW = question.map { ceil($0.size().width) } ?? 0
        let textW = text.map { ceil($0.size().width) + 3 } ?? 0
        let size = NSSize(width: 18 + qW + textW, height: 18)
        let img = NSImage(size: size, flipped: true) { _ in
            let k: CGFloat = 18 / 24
            func p(_ x: CGFloat, _ y: CGFloat) -> NSPoint { NSPoint(x: x * k, y: y * k) }
            let l = NSBezierPath()
            l.move(to: p(7.2, 4.2)); l.line(to: p(7.2, 17.5)); l.line(to: p(14.6, 17.5))
            l.lineWidth = 3.6 * k; l.lineCapStyle = .round; l.lineJoinStyle = .round
            NSColor.labelColor.setStroke()
            l.stroke()

            let c = p(19.6, 17.5)
            func circle(_ r: CGFloat) -> NSBezierPath { NSBezierPath(ovalIn: NSRect(x: c.x - r * k, y: c.y - r * k, width: 2 * r * k, height: 2 * r * k)) }
            switch state {
            case .idle: break
            case .offline:
                let ring = circle(2.3); ring.lineWidth = 1.6 * k
                NSColor.labelColor.setStroke(); ring.stroke()
            case .attention:
                accent.setFill(); circle(2.3).fill()
                if let question {
                    question.draw(at: NSPoint(x: 18 - 1, y: c.y - question.size().height + 2))
                }
            case .running:
                accent.withAlphaComponent(0.35 + 0.65 * pulse).setFill()
                circle(2.4 * (0.8 + 0.2 * pulse)).fill()
            case .error, .noAgent, .criticalUpdate:   // MAIN-11c: критичне оновлення — та сама червона
                NSColor(hex: 0xF87171).setFill(); circle(2.3).fill()
            case .focus:
                focusColor.setFill(); circle(2.4).fill()
            case .paused:
                NSColor(hex: 0xFBBF24).setFill(); circle(2.3).fill()
            }
            if let text {
                let h = text.size().height
                text.draw(at: NSPoint(x: 18 + qW + 3, y: (18 - h) / 2))
            }
            return true
        }
        // Шаблон лише без кольору — інакше macOS перефарбує крапку.
        img.isTemplate = state == .idle || state.isRing
        // ST-21: «Lebase. Агент працює, 2 задачі в черзі».
        img.accessibilityDescription = state.spoken(queue: queue) + (badge.map { ", у inbox \($0)" } ?? "")
        return img
    }

    static let accent = NSColor(hex: 0xFF7A45)

    static func label(_ s: State) -> String { s.label }
}

/// Мітка MenuBarExtra: крапка «дихає», поки агент працює. Таймер живе лише в стані «працює».
struct MenuBarLabel: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var pulse = PulseClock()
    @AppStorage("menuDot") private var showDot = true
    @AppStorage("menuInboxCount") private var showInbox = false

    var body: some View {
        // «крапка стану» вимкнена — завжди спокійна іконка.
        let state = showDot ? model.menuIconState : .idle
        // BR-04: лічильник Inbox праворуч від знака — за перемикачем «Лічильник Inbox» (SET-08), типово вимкнено.
        let badge = MenuBarItems.inboxBadge(enabled: showInbox, count: model.inbox.count)
        Image(nsImage: MenuBarIcon.image(state, pulse: state == .running ? pulse.value : 1,
                                         focusColor: NSColor(model.sphereColor(model.focusProject)), badge: badge, queue: model.agent.queue.count))
            .accessibilityLabel(state.spoken(queue: model.agent.queue.count))
            // ST-30: при «Зменшити рух» крапка не дихає.
            .onAppear { pulse.set(running: state == .running && !Motion.reduce) }
            .onChange(of: state) { _, s in pulse.set(running: s == .running && !Motion.reduce) }
            // BR-04a: підказка при наведенні в паузі — «Агент на паузі до 15:00» (MenuBarExtra її не вміє — ставимо кнопці status item).
            .onAppear { MenuBarOpener.setToolTip(tooltip(state)) }
            .onChange(of: tooltip(state)) { _, t in MenuBarOpener.setToolTip(t) }
    }

    private func tooltip(_ s: MenuBarIcon.State) -> String? {
        guard s == .paused, let l = model.agent.limit else { return nil }
        return MenuBarItems.pausedTooltip(l)
    }
}

@MainActor
final class PulseClock: ObservableObject {
    @Published private(set) var value: Double = 1
    private var timer: Timer?
    private var start = Date()

    func set(running: Bool) {
        if running, timer == nil {
            start = Date()
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let t = Date().timeIntervalSince(self.start).truncatingRemainder(dividingBy: 1.6) / 1.6
                    self.value = 0.5 - 0.5 * cos(2 * .pi * t)
                }
            }
        } else if !running {
            timer?.invalidate(); timer = nil; value = 1
        }
    }
}
