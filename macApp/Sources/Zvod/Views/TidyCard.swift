import SwiftUI
import ZvodCore

@MainActor
final class TidyCardUI: ObservableObject {
    @Published var all = false
    @Published var selected: String?
}

// MAIN-01h
/// «Порядок» на «Сьогодні» — під «Агентом»: одна пропозиція локальної моделі за раз, дія прямо тут, після дії — підсумок
/// зі «Скасувати ⌘Z» і «наступна ›». Порожньо — картки немає (без «усе гаразд»). Внизу — хто помітив (SET-14c).
struct TidyCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var runner = TidyRunner.shared
    @StateObject private var ui = TidyCardUI()
    /// Знімок перевірки — без фільтра фокусу.
    var ignoreFocus = false

    private var focus: String? { model.onlyFocus && !ignoreFocus ? model.focusProject.code : nil }

    var body: some View {
        let pending = runner.state.pending(focus: focus)
        let cur = runner.current(focus: focus)
        if UserDefaults.standard.bool(forKey: LocalModel.enabledKey), cur != nil || runner.done != nil {
            Card("Порядок", trailing: { header(cur, pending) }) {
                VStack(alignment: .leading, spacing: 10) {
                    if let d = runner.done {
                        Text(d.text).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 10) {
                            if d.before != nil || d.restore != nil { LinkButton(title: "Скасувати ⌘Z") { model.tidyUndo() }.fixedSize().keyboardShortcut("z", modifiers: .command) }
                            Spacer()
                            if !pending.isEmpty { LinkButton(title: "наступна ›") { runner.next(focus: focus) }.fixedSize() }
                        }
                    } else if let s = cur {
                        body(s)
                        actions(s)
                        footer(s)
                            .onAppear { runner.markShown(s) }
                    }
                }
            }
        }
    }

    private func header(_ cur: TidySuggestion?, _ pending: [TidySuggestion]) -> some View {
        let n = pending.count
        let i = cur.flatMap { c in pending.firstIndex { $0.id == c.id } }.map { $0 + 1 } ?? 1
        return HStack(spacing: 6) {
            if n > 0 {
                Text("\(min(i, n)) з \(n) ·").font(.z(size: 12)).foregroundStyle(Z.muted)
                LinkButton(title: "усі ›") { ui.all = true }.fixedSize()
                    .popover(isPresented: $ui.all) { TidyAllList(focus: focus).environmentObject(model) }
            }
        }
    }

    @ViewBuilder private func body(_ s: TidySuggestion) -> some View {
        switch s.kind {
        case .merge:
            (Text("Схоже, одна задача: ").foregroundColor(Z.text) + Text("«\(s.task)»").bold() + Text(" і ").foregroundColor(Z.text)
             + Text("«\(s.other ?? "")»").bold() + Text(".").foregroundColor(Z.text))
                .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
        case .stale:
            (Text("«\(s.task)»").bold() + Text(" — \(s.why ?? "давно без руху").").foregroundColor(Z.text2))
                .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
        case .meeting:
            (Text("Міт ").foregroundColor(Z.text) + Text("«\(s.task)»").bold() + Text(" без проєкту → ").foregroundColor(Z.text)
             + Text(s.target.map { model.sphereTitle(ProjectCode($0)) } ?? "?").bold() + Text("?").foregroundColor(Z.text))
                .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
        case .sphere:
            // MAIN-01h «сфера»: «Оновити доступи для дизайнера» → Робота?
            (Text("«\(s.task)»").bold() + Text(" — схоже, це сфера ").foregroundColor(Z.text)
             + Text(s.target.map { model.sphereTitle(ProjectCode($0)) } ?? "?").bold() + Text("?").foregroundColor(Z.text))
                .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
        let sphere = s.project.map { model.sphereTitle(ProjectCode($0)) }
        let why = s.kind == .stale ? nil : s.why
        if sphere != nil || why != nil {
            Text([sphere, why].compactMap { $0 }.joined(separator: " · ")).font(.z(size: 12)).foregroundStyle(Z.muted)
        }
    }

    private func actions(_ s: TidySuggestion) -> some View {
        HStack(spacing: 6) {
            switch s.kind {
            case .merge: Button("Злити") { model.tidyAccept(s) }.buttonStyle(PillButtonStyle(primary: true))
            case .stale:
                Button("Закрити") { model.tidyAccept(s) }.buttonStyle(PillButtonStyle(primary: true))
                Button("Агенту") { model.tidyToAgent(s) }.buttonStyle(PillButtonStyle())
            case .meeting: Button("Дати проєкт") { model.tidyAccept(s) }.buttonStyle(PillButtonStyle(primary: true))
            case .sphere: Button("Перенести") { model.tidyAccept(s) }.buttonStyle(PillButtonStyle(primary: true))
            }
            Button("Не треба") { model.tidyDismiss(s) }.buttonStyle(PillButtonStyle()).help("Ця пропозиція більше не прийде")
            Spacer()
            Text("лише пропоную").font(.z(size: 11)).foregroundStyle(Z.faint)
        }
    }

    private func footer(_ s: TidySuggestion) -> some View {
        Text("помітила локальна модель · на цьому Mac · \(DateFormats.HHmm.string(from: s.createdAt))")
            .font(.z(size: 11)).foregroundStyle(Z.faint)
    }
}

/// «усі ›» — поповер поверх «Сьогодні»: усі пропозиції, ↵ прийняти · ⌫ не треба, ↑↓ — вибір.
struct TidyAllList: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var runner = TidyRunner.shared
    let focus: String?
    @StateObject private var ui = TidyCardUI()

    var body: some View {
        let list = runner.state.pending(focus: focus)
        let sel = ui.selected.flatMap { id in list.first { $0.id == id } } ?? list.first
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ПОРЯДОК · \(list.count)").font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.muted)
                Spacer()
                Text("↵ прийняти · ⌫ не треба").font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            if list.isEmpty { Text("Пропозицій немає").font(.z(size: 13)).foregroundStyle(Z.muted) }
            ForEach(list) { s in
                Button { ui.selected = s.id } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(s.kind.tag).font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.accentText)
                            .padding(.horizontal, 6).padding(.vertical, 1).background(Z.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
                            .frame(width: 76, alignment: .leading)
                        Text(Self.line(s, model: model)).font(.z(size: 13)).foregroundStyle(Z.text).lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(sel?.id == s.id ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14).frame(width: 460)
        .onKeyPress(.return) { if let s = sel { model.tidyAccept(s) }; return .handled }
        .onKeyPress(.delete) { if let s = sel { model.tidyDismiss(s) }; return .handled }
        .onKeyPress(.downArrow) { move(list, sel, 1); return .handled }
        .onKeyPress(.upArrow) { move(list, sel, -1); return .handled }
    }

    private func move(_ list: [TidySuggestion], _ sel: TidySuggestion?, _ d: Int) {
        guard let s = sel, let i = list.firstIndex(where: { $0.id == s.id }) else { return }
        ui.selected = list[max(0, min(list.count - 1, i + d))].id
    }

    static func line(_ s: TidySuggestion, model: AppModel) -> String {
        switch s.kind {
        case .merge: return "«\(s.task)» + «\(s.other ?? "")»"
        case .stale: return "«\(s.task)» — \(s.why ?? "")"
        case .meeting: return "«\(s.task)» без проєкту → \(s.target.map { model.sphereTitle(ProjectCode($0)) } ?? "?")"
        case .sphere: return "«\(s.task)» → \(s.target.map { model.sphereTitle(ProjectCode($0)) } ?? "?")"
        }
    }
}
