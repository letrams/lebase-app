import SwiftUI
import ZvodCore

@MainActor
final class WeeklyReviewState: ObservableObject {
    /// «Лишити» у «Схоже, вже зроблено» і щойно розібрані (поки запис чекає агента) — з картки зникають одразу.
    @Published var hidden: Set<String> = []
    @Published var showAllStale = false
}

// MAIN-02i (4) — розбір тижня над списком Хвостів: «Схоже, вже зроблено» з доказом і «Без руху» з чотирма діями.
// Дія — одразу (рядок зникає, у тості «Скасувати ⌘Z»); вибору і «Застосувати · N» унизу більше немає —
// вибрана наперед «Закрити» не реагувала на клік, а кнопка застосування ховалась нижче екрана. «Готово» — розбір завершено.
struct WeeklyReviewCard: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var st = WeeklyReviewState()

    var body: some View {
        let all = model.reviewCandidates()
        let done = all.done.filter { !st.hidden.contains($0.id) }
        let stale = all.stale.filter { !st.hidden.contains($0.id) }
        let staleShown = st.showAllStale ? stale : Array(stale.prefix(6))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Розбір тижня").font(.z(size: 15, weight: .bold))
                Text("\(stale.count + done.count) \(Plural.uk(stale.count + done.count, "хвіст", "хвости", "хвостів")) · \(model.reviewSettings.title)")
                    .font(.z(size: 12)).foregroundStyle(Z.faint)
                Spacer()
                LinkButton(title: "Пізніше") { model.reviewLater(); model.reviewOpen = false }.fixedSize()
            }
            if done.isEmpty && stale.isEmpty {
                Text("Тиждень чистий: старших 2 тижнів хвостів без руху немає.").font(.z(size: 13)).foregroundStyle(Z.muted)
            }
            if !done.isEmpty {
                Text("СХОЖЕ, ВЖЕ ЗРОБЛЕНО · \(done.count)").font(.z(size: 11, weight: .bold)).tracking(0.6).foregroundStyle(Z.green)
                ForEach(done) { cand in
                    row(cand) {
                        HStack(spacing: 4) {
                            Button("✓ Закрити") { act(cand, .close) }.buttonStyle(ReviewChipStyle(on: true))
                            Button("Лишити") { withMotion(Motion.appear(0.2)) { _ = st.hidden.insert(cand.id) } }
                                .buttonStyle(ReviewChipStyle(on: false))
                                .help("Не закривати — прибрати з розбору")
                        }
                    }
                }
            }
            if !stale.isEmpty {
                Text("БЕЗ РУХУ · \(stale.count)").font(.z(size: 11, weight: .bold)).tracking(0.6).foregroundStyle(Z.muted).padding(.top, 4)
                ForEach(staleShown) { cand in
                    row(cand) {
                        HStack(spacing: 4) {
                            ForEach(WeeklyReview.Action.allCases, id: \.self) { a in
                                Button(a.title) { act(cand, a) }.buttonStyle(ReviewChipStyle(on: false))
                            }
                        }
                    }
                }
                if stale.count > staleShown.count {
                    LinkButton(title: "ще \(stale.count - staleShown.count)…") { st.showAllStale = true }.fixedSize()
                }
            }
            HStack(spacing: 8) {
                Text("Дія — одразу, «Скасувати» в тості. «Агенту» — в «AI агенту»; «Відкласти» — сховає на 2 тижні, не видаляє; «Передати» — у «в циклі, не моє».")
                    .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Готово") { model.reviewFinish() }
                    .buttonStyle(PillButtonStyle(primary: done.isEmpty && stale.isEmpty))
                    .help("Розбір цього тижня завершено — картка зникне до наступного")
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .surface()
    }

    private func act(_ c: WeeklyReview.Candidate, _ a: WeeklyReview.Action) {
        // Запис застосується одразу — рядок зникне сам (і повернеться на «Скасувати»); поки працює агент, запис чекає — ховаємо руками.
        if model.agent.isRunning, a != .snooze { withMotion(Motion.appear(0.2)) { _ = st.hidden.insert(c.id) } }
        withMotion(Motion.appear(0.2)) { model.reviewAct(c.item, a) }
    }

    private func row<Trailing: View>(_ c: WeeklyReview.Candidate, @ViewBuilder trailing: () -> Trailing) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.item.text).font(.z(size: 13)).lineLimit(1).truncationMode(.tail)
                    Text(sub(c)).font(.z(size: 11)).foregroundStyle(Z.faint).lineLimit(1)
                }
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.vertical, 7)
            Rectangle().fill(Z.hairline).frame(height: 1)
        }
        .transition(.opacity)
    }

    private func sub(_ c: WeeklyReview.Candidate) -> String {
        if let e = c.evidence { return e }
        let sphere = c.item.project.map(model.sphereTitle) ?? ""
        let days = c.days.map { "\($0) \(Plural.uk($0, "день", "дні", "днів"))" } ?? ""
        return [sphere, days].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct ReviewChipStyle: ButtonStyle {
    /// Залита акцентом — запропонована дія («✓ Закрити» для схоже зробленого); решта — контурні.
    let on: Bool
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.z(size: 12, weight: on ? .semibold : .regular))
            .foregroundStyle(on ? Z.onAccent : Z.text)
            .padding(.horizontal, 9).frame(height: 24)
            .background(on ? Z.accent : .clear, in: Capsule())
            .overlay(Capsule().strokeBorder(on ? .clear : Z.line))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .zFocusRing(Capsule())
    }
}

// MAIN-01f — у день розбору рядок унизу блоку «Зараз».
struct ReviewDueLine: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let c = model.reviewCandidates()
        let day = ["Неділя", "Понеділок", "Вівторок", "Середа", "Четвер", "Пʼятниця", "Субота"][max(0, min(6, model.reviewSettings.weekday - 1))]
        HStack(spacing: 10) {
            Text("✦").foregroundStyle(Z.accentText)
            (Text("\(day) — розбір тижня: ").bold()
             + Text("\(c.stale.count) \(Plural.uk(c.stale.count, "хвіст", "хвости", "хвостів")) старші 2 тижнів"
                    + (c.done.isEmpty ? "" : ", \(c.done.count) схоже вже зроблені") + ".").foregroundColor(Z.muted))
                .font(.z(size: 12)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Розібрати · 5 хв") { model.reviewOpen = true; model.tab = .tails }.buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Z.window, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.top, 8)
    }
}
