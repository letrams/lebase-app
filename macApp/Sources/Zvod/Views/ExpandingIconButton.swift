import SwiftUI

// MOD-03a: кнопка-іконка в шапці модуля, що на наведенні розкривається вліво в підпис («✎ → Змінити ⌘E», «⚙ → Налаштування
// модуля»). Іконка лишається під курсором, решта шапки не зсувається (кнопка стоїть праворуч, після Spacer). Затримка наміру
// 120 мс, розкриття 200 мс, згортання через 250 мс; фокус з клавіатури — розкрито одразу; `active` — розкрито з рамкою.
// «Зменшити рух» — ширина без анімації, підпис проявляється прозорістю (`Motion.expand`).

@MainActor
final class ExpandState: ObservableObject {
    @Published var open = false
    private var work: DispatchWorkItem?

    func schedule(_ on: Bool, after: Double) {
        work?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self else { return }
            withAnimation(on ? Motion.expand : Motion.collapse) { self.open = on }
        }
        work = w
        DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: w)
    }
}

struct ExpandingIconButton: View {
    enum Tone { case accent, gray }

    let icon: String
    let title: String
    var shortcut: String? = nil
    var tone: Tone = .gray
    /// Режим відкрито (тред зміни, налаштування модуля): розкрито з рамкою.
    var active = false
    /// Підказка «є така дія»: розкрито, поки true (перші відкриття вкладки).
    var hint = false
    /// Ім'я для VoiceOver — те саме і в згорнутому стані.
    let accessibility: String
    let action: () -> Void

    @StateObject private var st = ExpandState()
    @FocusState private var focused: Bool

    private var expanded: Bool { active || hint || st.open || focused }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if expanded {
                    HStack(spacing: 6) {
                        Text(title).font(.z(size: 12, weight: .semibold))
                            .foregroundStyle(tone == .accent ? Z.accentText : Z.text)
                        if let shortcut { Text(shortcut).font(.z(size: 10, design: .monospaced)).foregroundStyle(Z.faint) }
                    }
                    .lineLimit(1).fixedSize()
                    .transition(Motion.fadeLabel)
                }
                Image(systemName: icon).font(.z(size: 13))
                    .foregroundStyle(expanded ? (tone == .accent ? Z.accentText : (active ? Z.accentText : Z.text)) : Z.muted)
            }
            // Відступи як у PillButtonStyle (12): із 10/7 підпис впирався в заокруглення.
            .padding(.leading, expanded ? 12 : 0).padding(.trailing, expanded ? 9 : 0)
            .frame(minWidth: 28, minHeight: 28)
            .fixedSize()   // вузька шапка (тред модуля відкрито) не стискає капсулу — підпис не вилазить за рамку
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(border, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .onHover { inside in st.schedule(inside, after: inside ? 0.12 : 0.25) }
        .animation(Motion.expand, value: active)
        .animation(Motion.expand, value: hint)
        .animation(Motion.expand, value: focused)
        .help(shortcut.map { "\(title) \($0)" } ?? title)
        .accessibilityLabel(accessibility)
    }

    private var background: Color {
        guard expanded else { return .clear }
        return tone == .accent ? Z.accent.opacity(0.14) : Z.raised
    }

    private var border: Color {
        guard expanded else { return .clear }
        if active { return Z.accent }
        return tone == .accent ? Z.accent.opacity(0.45) : Z.line
    }
}
