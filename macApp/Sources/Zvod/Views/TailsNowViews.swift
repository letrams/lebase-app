import SwiftUI
import ZvodCore

// MAIN-02h / MAIN-01f — «✦ Можу»: 1–3 дії агента для хвоста; клік — агент робить у треді хвоста тією ж сесією.
struct AssistChips: View {
    @EnvironmentObject var model: AppModel
    let item: TaskItem
    let can: [TailsAssist]
    /// MAIN-02i: показати поруч мітку «підготую завтра» / «не чіпаю» (лише в «Зараз»).
    var showPrepNote = false

    var body: some View {
        HStack(spacing: 6) {
            if showPrepNote, let note = model.prepNote(item) { Text(note).font(.z(size: 11)).foregroundStyle(Z.faint) ; Text("·").foregroundStyle(Z.faint) }
            Text("✦ Можу:").font(.z(size: 12)).foregroundStyle(Z.accentText)
            ForEach(can) { a in
                Button(a.title) { model.assist(a, item: item) }
                    .buttonStyle(AssistChipStyle())
                    .disabled(!model.agent.isAvailable)
                    .help("Агент зробить це в треді хвоста; назовні нічого без твого «так»")
            }
        }
    }
}

struct AssistChipStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.z(size: 12)).foregroundStyle(Z.text)
            .padding(.horizontal, 10).frame(height: 24)
            .overlay(Capsule().strokeBorder(Z.accent.opacity(0.4)))
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
            .zFocusRing(Capsule())
    }
}

// MAIN-02h «чому ці?» — поповер з причиною на кожен хвіст «Зараз».
struct WhyNowButton: View {
    let picks: [TailsNow.Pick]
    @StateObject private var open = Flag()

    var body: some View {
        Button("чому ці?") { open.on = true }
            .buttonStyle(.plain).font(.z(size: 12)).foregroundStyle(Z.faint)
            .popover(isPresented: $open.on, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(picks.count == 1 ? "Чому цей зараз?" : "Чому ці \(picks.count) зараз?").font(.z(size: 14, weight: .semibold))
                    ForEach(picks, id: \.item.id) { p in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("→").foregroundStyle(Z.accentText)
                            (Text(p.item.text).bold() + Text(p.why.map { " — " + $0 } ?? "").foregroundColor(Z.muted))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.z(size: 12))
                    }
                    Text("максимум \(TailsNow.limit) · порядок складає агент: дедлайни, хто чекає, календар, фокус")
                        .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
                }
                .padding(16).frame(width: 340, alignment: .leading)
            }
    }
}
