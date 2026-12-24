import SwiftUI
import ZvodCore

// SET-11
/// Налаштування → «Мобільна аппка» — ідея без обіцянок: три ескізи екранів, напрям і «Розповісти, що потрібно на телефоні…»
/// (вікно відгуку FB-01, тип «Ідея», тема «Мобільна»). Жодних дат і «скоро»; більше нічого розділ не робить (`settings.md`).
struct MobileSettings: View {
    static let feedbackPrefill = "Мобільна: "

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .top, spacing: 20) {
                phone("Сьогодні") {
                    ForEach(["Зараз · 4", "Агент питає", "Пн 9.11 · 5 подій", "Inbox · 2"], id: \.self) { tile($0) }
                }
                phone("Хвости") {
                    ForEach(["Рахунок Acme", "PR #128", "brief.md", "DNS demo"], id: \.self) { t in
                        HStack(spacing: 5) {
                            RoundedRectangle(cornerRadius: 3).strokeBorder(Z.faint).frame(width: 8, height: 8)
                            Text(t).font(.z(size: 9)).foregroundStyle(Z.text2).lineLimit(1)
                        }
                    }
                }
                phone("Записати") {
                    Text("задача, нотатка або агенту…").font(.z(size: 9)).foregroundStyle(Z.faint)
                        .padding(6).frame(maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
                        .background(Z.surface, in: RoundedRectangle(cornerRadius: 8))
                    HStack(spacing: 4) {
                        ForEach(["Задача", "Нотатка", "Агенту"], id: \.self) { c in
                            Text(c).font(.z(size: 8)).padding(.horizontal, 5).padding(.vertical, 2)
                                .background(Z.raised, in: RoundedRectangle(cornerRadius: 5))
                        }
                    }
                }
            }
            .accessibilityHidden(true)
            .padding(.bottom, 4)
            Text("Lebase на iPhone — поки ідея").font(.z(size: 14, weight: .semibold))
            Text("Думаємо, як це могло б виглядати: огляд дня, хвости, швидкий запис. Без термінів — агент і Збір у будь-якому разі лишаються на Mac.")
                .font(.z(size: 12)).foregroundStyle(Z.muted).multilineTextAlignment(.center)
                .frame(maxWidth: 460).fixedSize(horizontal: false, vertical: true)
            Button("Розповісти, що потрібно на телефоні…") { FeedbackWindow.show(prefill: Self.feedbackPrefill, kind: .idea) }
                .buttonStyle(PillButtonStyle())
                .padding(.top, 2)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(Z.sidebar, in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.hairline))
    }

    private func phone<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.z(size: 12, weight: .bold))
            content()
            Spacer(minLength: 0)
        }
        .padding(EdgeInsets(top: 14, leading: 10, bottom: 14, trailing: 10))
        .frame(width: 128, height: 218, alignment: .topLeading)
        .background(Z.window, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(6)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func tile(_ t: String) -> some View {
        Text(t).font(.z(size: 9)).foregroundStyle(Z.muted).lineLimit(1)
            .padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .background(Z.surface, in: RoundedRectangle(cornerRadius: 6))
    }
}
