import SwiftUI

/// Вибір навігації (дизайн v2, «Перемикач навігації» і «Онбординг — вигляд»): чотири картки з мініпрев'ю.
/// Розділи одні й ті самі, змінюється лише те, як вони намальовані.
struct NavStylePicker: View {
    @EnvironmentObject var model: AppModel
    /// Своя прив'язка (крок «Ритм і вигляд» онбордингу пише в чернетку); nil — `model.navStyle`.
    var selection: Binding<NavStyle>? = nil
    /// SET-08: малі картки 98 pt — мініпрев'ю і назва, без опису (Налаштування → Вигляд).
    var compact = false

    private var current: NavStyle { selection?.wrappedValue ?? model.navStyle }
    private func choose(_ s: NavStyle) { if let b = selection { b.wrappedValue = s } else { model.navStyle = s } }

    var body: some View {
        HStack(spacing: compact ? 8 : 12) {
            ForEach(compact ? [.tabs, .sidebar, .icons, .auto] : NavStyle.allCases) { s in compact ? AnyView(smallCard(s)) : AnyView(card(s)) }
        }
    }

    private func card(_ s: NavStyle) -> some View {
        let sel = current == s
        return Button { choose(s) } label: {
            VStack(alignment: .leading, spacing: 10) {
                preview(s)
                Text(s.title).font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.text)
                Text(s.subtitle).font(.z(size: 12)).foregroundStyle(Z.muted)
                    .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(sel ? Z.raised : Z.surface, in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(sel ? Z.accent : Z.line, lineWidth: sel ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(sel ? .isSelected : [])
    }

    private func smallCard(_ s: NavStyle) -> some View {
        let sel = current == s
        return Button { choose(s) } label: {
            VStack(alignment: .leading, spacing: 6) {
                preview(s, height: 52)
                Text(s.title).font(.z(size: 12)).foregroundStyle(Z.text).lineLimit(1)
            }
            .padding(7)
            .frame(width: 98, alignment: .leading)
            .background(sel ? Z.raised : Z.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(sel ? Z.accent : Z.line, lineWidth: sel ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(s.subtitle)
        .accessibilityAddTraits(sel ? .isSelected : [])
    }

    @ViewBuilder private func preview(_ s: NavStyle, height: CGFloat = 80) -> some View {
        let bar = RoundedRectangle(cornerRadius: 2)
        ZStack(alignment: .topLeading) {
            Z.window
            switch s {
            case .sidebar, .icons:
                VStack(spacing: 0) {
                    Z.raised.frame(height: 10)
                    HStack(spacing: 0) {
                        VStack(spacing: 4) {
                            bar.fill(Z.accent).frame(height: 6)
                            bar.fill(Z.track).frame(height: 6)
                            bar.fill(Z.track).frame(height: 6)
                            Spacer()
                        }
                        .padding(.horizontal, s == .sidebar ? 4 : 3).padding(.top, 6)
                        .frame(width: s == .sidebar ? 34 : 14)
                        .background(Z.sidebar)
                        Spacer()
                    }
                }
            case .tabs:
                VStack(spacing: 0) {
                    HStack(spacing: 3) {
                        bar.fill(Z.accent).frame(width: 16)
                        bar.fill(Z.track).frame(width: 16)
                        bar.fill(Z.track).frame(width: 16)
                        Spacer()
                    }
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .frame(height: 14).background(Z.raised)
                    Spacer()
                }
            case .auto:
                VStack(spacing: 0) {
                    Z.raised.frame(height: 10)
                    Text("за шириною").font(.z(size: 11)).foregroundStyle(Z.muted).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.hairline))
    }
}
