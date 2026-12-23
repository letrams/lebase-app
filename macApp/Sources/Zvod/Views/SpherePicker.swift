import SwiftUI
import ZvodCore

// Спільний вибір сфери: назва і колір сфери замість коду (task-create.md, task-sphere-move.md — MAIN-02b, MAIN-41).
// Поповер відкривається під чипом і не перекриває список.

/// Чип сфери: кольорова крапка + назва; `menu` — шеврон, що чип відкриває вибір.
struct SphereChip: View {
    @EnvironmentObject var model: AppModel
    let project: ProjectCode?
    var menu = true
    var compact = false
    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(model.sphereColor(project)).frame(width: 7, height: 7)
            Text(project.map(model.sphereTitle) ?? "без сфери").lineLimit(1)
            if menu { Image(systemName: "chevron.down").font(.z(size: 9, weight: .semibold)).foregroundStyle(Z.faint) }
        }
        .font(.z(size: compact ? 11 : 12, weight: .medium))
        .foregroundStyle(Z.text2)
        .padding(.horizontal, compact ? 8 : 12).frame(height: compact ? 22 : 30)
        .background(Z.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(Z.line))
        .contentShape(Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Сфера: \(project.map(model.sphereTitle) ?? "без сфери")")
    }
}

/// Пошук і підсвічений рядок поповера сфер (↑↓ ↵).
@MainActor
final class SphereListState: ObservableObject {
    @Published var query = ""
    @Published var index: Int?
}

// MAIN-02b: поповер сфер — пошук зверху (`title` — його підказка), сфери в порядку налаштувань: крапка, назва,
// праворуч «зараз» (поточна) і «фокус»; ↑↓ ↵ — вибрати, Esc закриває поповер. Архівні не показуються.
/// `search: false` — без поля пошуку (Inbox: там ↵ — сфера за замовчуванням); `hint` — рядок підказки внизу;
/// `skipCurrent` — підсвітити спершу не поточну (перенос у ту саму сферу нічого не робить).
/// Без пошуку (MAIN-07c, MAIN-05c): заголовок великими, `numbered` — цифри 1–9 перед сферами і вибір цифрою,
/// `first` — ця сфера першою, `mark` — свої позначки праворуч замість «зараз · фокус» (`accentMark` — акцентом),
/// `footer` — рядок під роздільником (галочка); ↑↓ ↵ працюють і без поля пошуку.
struct SphereList: View {
    @EnvironmentObject var model: AppModel
    let selected: ProjectCode?
    var title: String? = nil
    var search = true
    var hint: String? = nil
    var skipCurrent = false
    var numbered = false
    var first: ProjectCode? = nil
    var mark: ((ProjectCode) -> String?)? = nil
    var accentMark: ((ProjectCode) -> Bool)? = nil
    var footer: AnyView? = nil
    let choose: (ProjectCode) -> Void
    @StateObject private var st = SphereListState()
    @FocusState private var focused: Bool

    private var items: [ProjectCode] {
        var list = SphereSearch.filter(model.selectableProjects, query: st.query, title: { model.sphereTitle($0) }, code: \.code)
        if let f = first, let i = list.firstIndex(where: { $0.normalized.code == f.normalized.code }) { list.insert(list.remove(at: i), at: 0) }
        return list
    }
    private func isCurrent(_ p: ProjectCode) -> Bool { p.normalized.code == selected?.normalized.code }

    /// Підсвічений рядок: вибраний стрілками, інакше — поточна (або перша не поточна, якщо `skipCurrent`).
    private func highlighted(_ items: [ProjectCode]) -> Int? {
        if let i = st.index, items.indices.contains(i) { return i }
        guard !items.isEmpty else { return nil }
        if !st.query.trimmed.isEmpty { return 0 }
        if skipCurrent { return items.firstIndex { !isCurrent($0) } ?? 0 }
        return items.firstIndex(where: isCurrent) ?? 0
    }

    private func step(_ d: Int) {
        let list = items
        guard !list.isEmpty else { return }
        let cur = highlighted(list) ?? 0
        st.index = min(max(cur + d, 0), list.count - 1)
    }

    private func marks(_ p: ProjectCode) -> String {
        if let mark { return mark(p) ?? "" }
        return [isCurrent(p) ? "зараз" : nil, p.normalized == model.focusProject.normalized ? "фокус" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        let list = items
        let hi = highlighted(list)
        VStack(alignment: .leading, spacing: 2) {
            if search {
                TextField(title ?? "Сфера…", text: $st.query)
                    .textFieldStyle(.plain).font(.z(size: 12))
                    .focused($focused)
                    .onChange(of: st.query) { _, _ in st.index = nil }
                    .onSubmit { if let hi { choose(list[hi]) } }
                    .onKeyPress(.downArrow) { step(1); return .handled }
                    .onKeyPress(.upArrow) { step(-1); return .handled }
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(Z.sidebar, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.bottom, 4)
                    .onAppear { DispatchQueue.main.async { focused = true } }
            } else if let title {
                Text(title.uppercased()).font(.z(size: 11, weight: .bold)).tracking(0.66).foregroundStyle(Z.muted)
                    .padding(.horizontal, 10).padding(.vertical, 6)
            }
            ForEach(Array(list.enumerated()), id: \.element.id) { i, p in
                Button { choose(p) } label: {
                    HStack(spacing: 8) {
                        if numbered && i < 9 {
                            Text("\(i + 1)").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.text2)
                                .padding(.horizontal, 7).padding(.vertical, 2)
                                .background(Z.raised, in: RoundedRectangle(cornerRadius: 6))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Z.line))
                        }
                        Circle().fill(model.sphereColor(p)).frame(width: numbered ? 8 : 9, height: numbered ? 8 : 9)
                        Text(model.sphereTitle(p)).font(.z(size: 13)).foregroundStyle(Z.text)
                        Spacer(minLength: 12)
                        Text(marks(p)).font(.z(size: 11)).foregroundStyle(accentMark?(p) == true ? Z.accentText : Z.faint)
                    }
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(i == hi ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { if $0 { st.index = i } }
                .accessibilityLabel(model.sphereTitle(p) + (marks(p).isEmpty ? "" : ", " + marks(p)))
            }
            if list.isEmpty {
                Text("Немає такої сфери").font(.z(size: 12)).foregroundStyle(Z.muted)
                    .padding(.horizontal, 10).frame(height: 32)
            }
            if let hint {
                Rectangle().fill(Z.hairline).frame(height: 1).padding(.horizontal, 6).padding(.vertical, 4)
                Text(hint).font(.z(size: footer == nil && !search ? 12 : 11)).foregroundStyle(search ? Z.faint : Z.muted)
                    .padding(.horizontal, 10).padding(.vertical, search ? 0 : 6).padding(.bottom, search ? 4 : 0)
            }
            if let footer {
                Rectangle().fill(Z.hairline).frame(height: 1).padding(.horizontal, 6).padding(.vertical, 4)
                footer.padding(.horizontal, 10).padding(.vertical, 6)
            }
        }
        .padding(6).frame(minWidth: search ? 240 : 268)
        .modifier(SphereListKeys(enabled: !search, focused: $focused, step: step, submit: { if let hi { choose(list[hi]) } },
                                 digit: numbered ? { n in if list.indices.contains(n - 1) { choose(list[n - 1]) } } : nil))
    }
}

/// Чип + поповер під ним. `onChoose` — вибір; поповер закривається сам.
struct SpherePicker: View {
    @EnvironmentObject var model: AppModel
    let project: ProjectCode?
    var title: String? = nil
    var compact = false
    /// Перенос (Хвости, шапка треда): підказка внизу і підсвітка не на поточній.
    var hint: String? = nil
    var skipCurrent = false
    /// Кнопкою замість чипа («Інша сфера ▾», MAIN-10c).
    var buttonTitle: String? = nil
    let onChoose: (ProjectCode) -> Void
    @StateObject private var open = Flag()
    var body: some View {
        Group {
            if let t = buttonTitle {
                Button(t) { open.on.toggle() }.buttonStyle(PillButtonStyle())
            } else {
                Button { open.on.toggle() } label: { SphereChip(project: project, compact: compact) }.buttonStyle(.plain)
            }
        }
            .help("Змінити сферу")
            .popover(isPresented: $open.on, arrowEdge: .bottom) {
                SphereList(selected: project, title: title, hint: hint, skipCurrent: skipCurrent) { p in
                    open.on = false
                    onChoose(p)
                }
                .environmentObject(model)
            }
    }
}

/// Клавіші списку без поля пошуку: ↑↓, ↵ — підсвічена, цифри 1–9 (`digit`); Esc закриває поповер сам.
private struct SphereListKeys: ViewModifier {
    let enabled: Bool
    var focused: FocusState<Bool>.Binding
    let step: (Int) -> Void
    let submit: () -> Void
    let digit: ((Int) -> Void)?
    func body(content: Content) -> some View {
        if enabled {
            content
                .focusable()
                .focusEffectDisabled()
                .focused(focused)
                .onAppear { DispatchQueue.main.async { focused.wrappedValue = true } }
                .onKeyPress(.downArrow) { step(1); return .handled }
                .onKeyPress(.upArrow) { step(-1); return .handled }
                .onKeyPress(.return) { submit(); return .handled }
                .onKeyPress(characters: .decimalDigits) { press in
                    guard let digit, let n = Int(press.characters), (1...9).contains(n) else { return .ignored }
                    digit(n); return .handled
                }
        } else {
            content
        }
    }
}
