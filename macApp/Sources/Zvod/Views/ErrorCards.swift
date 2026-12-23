import SwiftUI
import ZvodCore

@MainActor
final class ErrorStripState: ObservableObject {
    /// «ще N помилок · показати» — розгорнути решту карток.
    @Published var expanded = false
}

// ST-02a
/// Помилки — неблокуюча картка під шапкою головного вікна, над вмістом будь-якої вкладки (замість модального `.alert`).
/// Одна картка; решта — рядок «ще N помилок · показати». Червона (смуга ліворуч) — дані не дійшли (push, коміт, запис);
/// жовта — дію не виконано, але все ціле (файл змінено). Після успішної дії зникає сама; × — сховати до наступного разу.
struct ErrorCardStrip: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var st = ErrorStripState()

    var body: some View {
        let cards = model.errorCards.ordered
        if let top = cards.first {
            VStack(alignment: .leading, spacing: 8) {
                ErrorCardView(entry: top)
                if cards.count > 1 {
                    if st.expanded {
                        ForEach(cards.dropFirst()) { ErrorCardView(entry: $0) }
                    } else {
                        HStack(spacing: 8) {
                            Text(NoticeStack<AppError>.moreLabel(cards.count - 1)).font(.z(size: 12)).foregroundStyle(Z.muted)
                            LinkButton(title: "показати") { st.expanded = true }
                        }
                    }
                }
            }
            .padding(.horizontal, 18).padding(.top, 14)
            .transition(Motion.slide(.top))
            .onChange(of: cards.count) { _, n in if n <= 1 { st.expanded = false } }
        }
    }
}

struct ErrorCardView: View {
    @EnvironmentObject var model: AppModel
    let entry: NoticeStack<AppError>.Entry
    @StateObject private var tip = Flag()

    private var e: AppError { entry.value }
    private var tint: Color { entry.severe ? Z.red : Z.yellow }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text("●").font(.z(size: 12)).foregroundStyle(tint).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.title).font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.text)
                Text(e.message).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    actions
                    Spacer(minLength: 8)
                    Text(meta).font(.z(size: 11)).foregroundStyle(Z.faint)
                }
                .padding(.top, 8)
            }
            // FB-03 (3): ✈ на кожній картці; уперше — одноразова підказка під нею.
            Button { tip.on = false; FeedbackWindow.show(prefill: e.report, kind: .bug) } label: { Image(systemName: "paperplane").font(.z(size: 11)) }
                .buttonStyle(IconButtonStyle()).help("Надіслати розробнику — опис помилки і технічні дані підставляться самі")
                .accessibilityLabel("Надіслати розробнику")
                .popover(isPresented: $tip.on, arrowEdge: .bottom) {
                    (Text("Надіслати розробнику — опис помилки і технічні дані підставляться самі. ").font(.z(size: 12, weight: .semibold))
                     + Text("Показую один раз.").font(.z(size: 12)).foregroundColor(Z.muted))
                        .fixedSize(horizontal: false, vertical: true).frame(width: 280).padding(12)
                }
                .onShown {
                    guard !model.firstRun.errorSendTipShown else { return }
                    model.updateFirstRun { $0.errorSendTipShown = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { tip.on = true }
                }
            Button { dismiss() } label: { Image(systemName: "xmark").font(.z(size: 11)) }
                .buttonStyle(IconButtonStyle()).help("Сховати").accessibilityLabel("Сховати помилку")
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .surface(14)
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Z.line))
        .overlay(alignment: .leading) {
            UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14, style: .continuous).fill(tint).frame(width: 3)
        }
        .accessibilityElement(children: .contain)
    }

    private var meta: String {
        DateFormats.HHmm.string(from: entry.at) + (e.context.map { " · \($0)" } ?? "")
    }

    @ViewBuilder private var actions: some View {
        switch e {
        case .fileChanged:
            // Аппка ніколи не перезаписує файл, що змінився після читання: та сама правка — поверх свіжого файлу.
            Button("Перечитати і повторити") {
                let r = model.retryAfterConflict; model.retryAfterConflict = nil
                dismiss(); r?()
            }
            .buttonStyle(PillButtonStyle(primary: true))
            Button("Показати різницю") { model.showConflictDiff() }
        case .push:
            Button("Підтягнути і відправити") { dismiss(); model.pullRebaseAndPush() }.buttonStyle(PillButtonStyle(primary: true))
            Button("Показати лог") { HistoryController.show() }
            Button("Надіслати розробнику") { FeedbackWindow.show(prefill: e.report) }
        case .git:
            Button("Показати лог") { HistoryController.show() }
            Button("Надіслати розробнику") { FeedbackWindow.show(prefill: e.report) }
        case .io:
            Button("Надіслати розробнику") { FeedbackWindow.show(prefill: e.report) }
        case .proposalGone(let id, let request, _):
            // Та сама зміна ще раз — нова копія з тим самим проханням.
            if let m = model.modules.first(where: { $0.folder == id })?.manifest {
                Button("Змінити ще раз") { dismiss(); model.changeModule(m, request: request) }.buttonStyle(PillButtonStyle(primary: true))
            }
        }
    }

    private func dismiss() {
        if case .fileChanged = e, model.errorCards.entries.count == 1 { model.retryAfterConflict = nil }
        withMotion(Motion.appear(0.15)) { model.errorCards.remove(id: entry.id) }
    }
}
