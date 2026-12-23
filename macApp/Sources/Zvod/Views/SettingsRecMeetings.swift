import SwiftUI
import ZvodCore

// SET-13
/// Лабораторія → «Запис мітів · Як це могло б виглядати ›» — ідея без обіцянок, як SET-11: три ескізи (пропозиція біля
/// камери, запис з доріжками «я / інші», готовий міт), три факти і «Розповісти, як я записую міти…» (FB-01, тип «Ідея»).
/// Нічого не записує і нічого не вмикає (`settings.md`).
struct RecMeetingsIdea: View {
    static let feedbackPrefill = "Запис мітів: "
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Image(systemName: "mic").font(.z(size: 18)).foregroundStyle(Z.accentText)
                    .frame(width: 40, height: 40).background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    LinkButton(title: "‹ Лабораторія", action: back).fixedSize()
                    HStack(spacing: 8) {
                        Text("Запис мітів").font(.z(size: 20, weight: .bold))
                        Badge(text: "ідея", tint: Z.muted)
                    }
                    Text("Свій запис дзвінків на цьому Mac — поки лише думаємо, як це могло б виглядати.")
                        .font(.z(size: 13)).foregroundStyle(Z.muted)
                }
            }
            HStack(alignment: .top, spacing: 14) {
                sketch("Пропоную записати, коли починається дзвінок") {
                    VStack(spacing: 8) {
                        Text("Weekly sync з Acme · 10:00").font(.z(size: 12)).foregroundStyle(NotchInk.text)
                        HStack(spacing: 8) {
                            Text("Записати").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.onAccent)
                                .padding(.horizontal, 12).padding(.vertical, 4).background(Z.accent, in: Capsule())
                            Text("Не зараз").font(.z(size: 11)).foregroundStyle(NotchInk.text)
                                .padding(.horizontal, 12).padding(.vertical, 4).overlay(Capsule().strokeBorder(NotchInk.faint))
                        }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .background(Color.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 18, bottomTrailingRadius: 18))
                    .frame(maxWidth: .infinity)
                    Text("сам ніколи не пише").font(.z(size: 11)).foregroundStyle(Z.faint).frame(maxWidth: .infinity)
                    bar(0.8); bar(0.55)
                }
                sketch("Іде запис — видно біля камери") {
                    HStack(spacing: 8) {
                        Circle().fill(Z.red).frame(width: 8, height: 8)
                        Text("12:04").font(.z(size: 12, design: .monospaced)).foregroundStyle(NotchInk.text)
                        Text("· Стоп").font(.z(size: 12)).foregroundStyle(NotchInk.faint)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background(Color.black, in: UnevenRoundedRectangle(bottomLeadingRadius: 16, bottomTrailingRadius: 16))
                    .frame(maxWidth: .infinity)
                    track("я", Z.accentText, 0.6)
                    track("інші", Z.blue, 0.85)
                    Text("«я» — мікрофон, «інші» — звук дзвінка").font(.z(size: 11)).foregroundStyle(Z.faint)
                }
                sketch("Міт готовий — як з Granola") {
                    Text("Weekly sync з Acme").font(.z(size: 13, weight: .bold))
                    Text("свій запис · 42 хв · 3 учасники").font(.z(size: 11)).foregroundStyle(Z.muted)
                    Text("Суть: реліз 2.4 переносимо на пʼятницю").font(.z(size: 12)).foregroundStyle(Z.text2)
                    Text("☐ Андрій — оцінка до середи").font(.z(size: 12)).foregroundStyle(Z.text2)
                    Text("☐ я — лист Acme про дату").font(.z(size: 12)).foregroundStyle(Z.text2)
                    Text("транскрипт по голосах ›").font(.z(size: 11)).foregroundStyle(Z.faint)
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                fact("Без сервісів", "запис і транскрипт на цьому Mac, без Granola чи Otter")
                fact("Приватно", "аудіо не йде нікуди; агенту — лише текст транскрипту")
                fact("Як джерело", "міт приходить у Збір і Хвости так само, як з підключених сервісів")
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .surface()
            HStack(spacing: 14) {
                Text("Без термінів. Підключені сервіси мітів працюють як і раніше. Розкажи, як ти записуєш міти зараз і чого бракує — це допоможе вирішити, чи робити.")
                    .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Розповісти, як я записую міти…") { FeedbackWindow.show(prefill: Self.feedbackPrefill, kind: .idea) }
                    .buttonStyle(PillButtonStyle())
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
    }

    private func sketch<C: View>(_ caption: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 9) { content(); Spacer(minLength: 0) }
                .padding(14)
                .frame(maxWidth: .infinity, minHeight: 210, maxHeight: 210, alignment: .topLeading)
                .background(Z.window, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Z.line))
                .clipped()
            Text(caption).font(.z(size: 12)).foregroundStyle(Z.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func bar(_ w: CGFloat) -> some View {
        GeometryReader { g in RoundedRectangle(cornerRadius: 4).fill(Z.raised).frame(width: g.size.width * w, height: 8) }.frame(height: 8)
    }

    private func track(_ who: String, _ color: Color, _ part: CGFloat) -> some View {
        HStack(spacing: 8) {
            Text(who).font(.z(size: 11)).foregroundStyle(color).frame(width: 36, alignment: .leading)
            GeometryReader { g in RoundedRectangle(cornerRadius: 3).fill(color.opacity(0.33)).frame(width: g.size.width * part, height: 12) }
                .frame(height: 12)
        }
    }

    private func fact(_ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).font(.z(size: 13)).foregroundStyle(Z.muted).frame(width: 150, alignment: .leading)
            Text(text).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
        }
    }
}
