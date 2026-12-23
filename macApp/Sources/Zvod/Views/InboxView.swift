import SwiftUI
import ZvodCore

@MainActor
final class InboxUIState: ObservableObject {
    @Published var selected = 0
    /// Відкритий вибір сфери для T («Хвіст у сферу…») чи N («Нотатка в проєкт…»).
    @Published var pickTask = false
    @Published var pickNote = false
}

// MAIN-07
/// Макет «Inbox — розбір»: список зліва з номерами, запис праворуч, клавіші J/K, T хвіст, N нотатка, A агенту,
/// Z відкласти, ⌫ видалити. T і N відкривають вибір сфери (↵ — сфера за замовчуванням). Унизу списку — що вже розібрано.
struct InboxPage: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var ui = InboxUIState()
    @FocusState private var focused: Bool

    private var items: [InboxItem] { model.inboxVisible }
    private var current: InboxItem? { items.indices.contains(ui.selected) ? items[ui.selected] : items.first }
    /// Сфера, яку пропонує агент для поточного запису (`inbox.json`), — у виборі T / N виділена і з «✦ агент».
    private var suggestedProject: ProjectCode? {
        guard let it = current, let code = model.inboxSuggestions[it.url.lastPathComponent]?.project, !code.isEmpty else { return nil }
        return ProjectCode(code).normalized
    }
    private var defaultProject: ProjectCode { suggestedProject ?? current?.project ?? (model.onlyFocus ? model.focusProject : model.defaultProject) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            HStack(alignment: .top, spacing: 20) {
                list.frame(maxWidth: .infinity)
                detail.frame(width: 400)
            }
            .padding(EdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 28))
            Spacer(minLength: 0)
            keysBar
        }
        .background(Z.window)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear { focused = true }
        .onKeyPress(characters: .init(charactersIn: "jkJKоолл"), phases: .down) { press in
            let c = press.characters.lowercased()
            move(c == "j" || c == "о" ? 1 : -1); return .handled
        }
        .onKeyPress(.downArrow) { move(1); return .handled }
        .onKeyPress(.upArrow) { move(-1); return .handled }
        .onKeyPress(.escape) { model.inboxShown = false; return .handled }
        .onKeyPress(.return) {
            guard let it = current, model.inboxSuggestions[it.url.lastPathComponent] != nil else { return .ignored }
            withMotion(Motion.appear(0.2)) { model.acceptSuggestion(it) }
            ui.selected = min(ui.selected, max(0, items.count - 2))
            return .handled
        }
        .onKeyPress(.delete) { act(.delete); return .handled }
        .onKeyPress(characters: .init(charactersIn: "tTеЕ")) { _ in if current != nil { ui.pickTask = true }; return .handled }
        .onKeyPress(characters: .init(charactersIn: "nNтТ")) { _ in if current != nil { ui.pickNote = true }; return .handled }
        .onKeyPress(characters: .init(charactersIn: "aAфФ")) { _ in act(.agent); return .handled }
        .onKeyPress(characters: .init(charactersIn: "zZяЯ")) { _ in act(.snooze); return .handled }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Button { model.inboxShown = false } label: { Label("Сьогодні", systemImage: "chevron.left") }.buttonStyle(PillButtonStyle())
            Text("Inbox · \(items.count)").font(.z(size: 24, weight: .bold))
            let done = model.triagedLog.count
            if done > 0 { Text("розібрано \(done) з \(done + items.count)").font(.z(size: 13)).foregroundStyle(Z.muted) }
            Spacer()
            // MAIN-07: смужка прогресу розбору за цей захід — 160 × 6 перед «Розібрати з агентом».
            if done > 0 {
                let part = Double(done) / Double(done + items.count)
                ZStack(alignment: .leading) {
                    Capsule().fill(Z.raised)
                    Capsule().fill(Z.accent).frame(width: 160 * part)
                }
                .frame(width: 160, height: 6)
                .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
                .accessibilityElement().accessibilityLabel("Розібрано \(done) з \(done + items.count)")
                .animation(Motion.appear(0.25), value: done)
            }
            Button("Розібрати з агентом") { model.runInbox() }
                .disabled(items.isEmpty || !model.agent.isAvailable)
                .help("Агент розкладе все сам за правилами бази")
        }
        .padding(EdgeInsets(top: 22, leading: 28, bottom: 16, trailing: 28))
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 4) {
                if items.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Inbox порожній").font(.z(size: 15, weight: .semibold))
                        Text("Усе розібрано. Нові нотатки — через ⌥Space.").font(.z(size: 13)).foregroundStyle(Z.muted)
                        Button("Нова нотатка") { QuickPanelController.shared.show() }
                    }
                    .padding(16)
                }
                ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                    row(it, index: i)
                }
                ForEach(Array(model.triagedLog.enumerated()), id: \.offset) { _, t in
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.green).frame(width: 22)
                        Text(t.title).font(.z(size: 13)).foregroundStyle(Z.muted).lineLimit(1)
                        Text("→ \(t.outcome)").font(.z(size: 12)).foregroundStyle(Z.faint)
                        Spacer()
                    }
                    .padding(.horizontal, 12).frame(height: 34)
                }
            }
        }
    }

    private func row(_ it: InboxItem, index i: Int) -> some View {
        let sel = it.id == current?.id
        return Button { ui.selected = i; focused = true } label: {
            HStack(spacing: 12) {
                Text("\(i + 1)").font(.z(size: 12, design: .monospaced)).foregroundStyle(sel ? Z.accentText : Z.faint).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(it.title).font(.z(size: 14)).lineLimit(1)
                    // «звідки · коли»: ⌥Space · вчора 18:40, збір · 09:00, файл · пт.
                    Text("\(it.origin.label) · \(relative(it.modified))")
                        .font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                Spacer()
                // MAIN-07b: праворуч — пропозиція агента («✦ задача»); поки агент дивиться — «…».
                if let sug = model.inboxSuggestions[it.url.lastPathComponent] {
                    // MAIN-07c: «✦ задача · Фриланс».
                    let sphere = (sug.action == "task" || sug.action == "note") ? sug.project.flatMap { $0.isEmpty ? nil : model.sphereTitle(ProjectCode($0).normalized) } : nil
                    Text((["✦ \(sug.shortLabel)"] + [sphere].compactMap { $0 }).joined(separator: " · "))
                        .font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.accentText).lineLimit(1)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else if model.inboxSuggesting {
                    Text("…").font(.z(size: 12)).foregroundStyle(Z.faint)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(sel ? Z.raised : Z.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay { if sel { RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Z.accent, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(i + 1). \(it.title)")
    }

    @ViewBuilder private var detail: some View {
        if let it = current {
            VStack(alignment: .leading, spacing: 14) {
                Text("ЗАПИС").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
                ScrollView {
                    // MAIN-41a: зображення нотатки — мініатюрами під текстом, не лінками.
                    let text = model.inboxText(it)
                    let refs = Attachments.refs(in: text)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(refs.isEmpty ? text : Attachments.stripping(text)).font(.z(size: 15)).textSelection(.enabled)
                        if !refs.isEmpty { AttachmentGallery(refs: refs) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 220)
                Text("\(originPhrase(it)) · \(relative(it.modified))").font(.z(size: 12)).foregroundStyle(Z.muted)
                let sug = model.inboxSuggestions[it.url.lastPathComponent]
                if let sug {
                    VStack(alignment: .leading, spacing: 10) {
                        (Text("Агент пропонує: ").font(.z(size: 13, weight: .semibold)).foregroundColor(Z.accentText)
                         + Text(sug.label { code in model.spheres.first { $0.code == ProjectCode(code).normalized.code }?.title ?? code }).font(.z(size: 13, weight: .semibold))
                         + Text(sug.why.isEmpty ? "" : ". " + sug.why.prefix(1).uppercased() + sug.why.dropFirst()).font(.z(size: 13)).foregroundColor(Z.text2))
                            .fixedSize(horizontal: false, vertical: true)
                        action("Прийняти пропозицію", key: "↵", primary: true) {
                            withMotion(Motion.appear(0.2)) { model.acceptSuggestion(it) }
                            ui.selected = min(ui.selected, max(0, items.count - 2))
                        }
                    }
                    .padding(12)
                    .background(Z.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.accent.opacity(0.35)))
                } else {
                    // MAIN-07b: «Агент дивиться… ~10 с» — картка зі скелетоном майбутньої пропозиції; під нею — підказка про клавіші.
                    if model.inboxSuggesting {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.mini).frame(width: 12, height: 12).tint(Z.accent)
                                Text("Агент дивиться…").font(.z(size: 13)).foregroundStyle(Z.accentText)
                                Text("~10 с").font(.z(size: 13)).foregroundStyle(Z.faint)
                            }
                            SkeletonBar(width: 0.8)
                            SkeletonBar(width: 0.55)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Z.surface, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.hairline))
                        .accessibilityElement(children: .combine)
                        Text("Поки чекаєш — клавіші працюють: T хвіст · N нотатка · A агенту · ⌫ видалити")
                            .font(.z(size: 12)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
                    } else {
                        HStack(spacing: 10) {
                            Text("Пропозиції ще немає").font(.z(size: 13)).foregroundStyle(Z.muted)
                            Spacer()
                            Button("✦ Попросити") { model.suggestInbox() }.buttonStyle(PillButtonStyle())
                                .disabled(!model.agent.isAvailable)
                        }
                    }
                }
                Rectangle().fill(Z.hairline).frame(height: 1)
                VStack(spacing: 6) {
                    action("Хвіст у сферу…", key: "T", primary: sug == nil) { ui.pickTask = true }
                        .popover(isPresented: $ui.pickTask, arrowEdge: .bottom) {
                            spherePicker(title: "Хвіст у сферу") { act(.task($0)) }
                        }
                    action("Нотатка в проєкт…", key: "N") { ui.pickNote = true }
                        .popover(isPresented: $ui.pickNote, arrowEdge: .bottom) {
                            spherePicker(title: "Нотатка в проєкт") { act(.note($0)) }
                        }
                    action("Дати агенту як задачу", key: "A") { act(.agent) }
                    action("Відкласти до завтра", key: "Z") { act(.snooze) }
                    action("Видалити", key: "⌫") { act(.delete) }
                }
            }
            .padding(18)
            .surface()
        }
    }

    private func action(_ title: String, key: String, primary: Bool = false, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack {
                Text(title).font(.z(size: 13, weight: primary ? .semibold : .regular))
                Spacer()
                Text(key).font(.z(size: 11, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 1)
                    .background(primary ? Z.onAccent.opacity(0.12) : Z.raised, in: RoundedRectangle(cornerRadius: 4))
            }
            .padding(.horizontal, 12).frame(height: 32)
            .foregroundStyle(primary ? Z.onAccent : Z.text)
            .background(primary ? Z.accent : .clear, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(primary ? .clear : Z.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MAIN-07c: поповер під записом — «ХВІСТ У СФЕРУ», цифри 1–9 — сфери за порядком, сфера агента виділена і з «✦ агент»;
    // ↵ — виділена (як пропонує агент; без пропозиції — сфера запису, фокусу або `me`), Esc — назад.
    private func spherePicker(title: String, _ choose: @escaping (ProjectCode) -> Void) -> some View {
        let agent = suggestedProject
        let hint = agent != nil ? "↵ — як пропонує агент · Esc — назад" : "↵ — «\(model.sphereTitle(defaultProject))» · Esc — назад"
        return SphereList(selected: defaultProject, title: title, search: false, hint: hint, numbered: true,
                          mark: { p in p.normalized.code == agent?.code ? "✦ агент" : nil },
                          accentMark: { p in p.normalized.code == agent?.code }) { p in
            ui.pickTask = false; ui.pickNote = false
            choose(p)
        }
        .frame(width: 300)
        .environmentObject(model)
    }

    private func originPhrase(_ it: InboxItem) -> String {
        switch it.origin {
        case .quick: return "записано через ⌥Space"
        case .zvodka: return "додав збір"
        case .file: return "файл у inbox/"
        }
    }

    // MAIN-07c: «↵ пропозиція» — перша і помаранчева, лише коли агент щось запропонував; без пропозиції рядок починається з T.
    private var keysBar: some View {
        let hasSuggestion = current.map { model.inboxSuggestions[$0.url.lastPathComponent] != nil } ?? false
        let keys = (hasSuggestion ? [("↵", "пропозиція")] : [])
            + [("T", "хвіст"), ("N", "нотатка"), ("A", "агенту"), ("Z", "відкласти"), ("⌫", "видалити"), ("J/K", "далі")]
        return HStack(spacing: 10) {
            ForEach(keys, id: \.0) { k, t in
                let lit = k == "↵"
                HStack(spacing: 6) {
                    Text(k).font(.z(size: 11, design: .monospaced)).foregroundStyle(lit ? Z.onAccent : Z.text2)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(lit ? Z.accent : Z.raised, in: RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(lit ? .clear : Z.line))
                    Text(t).font(.z(size: 12)).foregroundStyle(lit ? Z.accentText : Z.muted)
                }
            }
            Spacer()
        }
        .padding(.horizontal, 28).padding(.vertical, 12)
        .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    private func move(_ d: Int) {
        guard !items.isEmpty else { return }
        ui.selected = max(0, min(items.count - 1, ui.selected + d))
    }

    private func act(_ a: AppModel.TriageAction) {
        guard let it = current else { return }
        withMotion(Motion.appear(0.2)) { model.triage(it, a) }
        ui.selected = min(ui.selected, max(0, items.count - 2))
    }

    /// Сьогодні — «08:12», вчора — «вчора 18:40», цього тижня — «пт», раніше — «дд.мм».
    private func relative(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return DateFormats.HHmm.string(from: d) }
        if cal.isDateInYesterday(d) { return "вчора \(DateFormats.HHmm.string(from: d))" }
        if let days = cal.dateComponents([.day], from: cal.startOfDay(for: d), to: cal.startOfDay(for: Date())).day, days < 7 {
            return ["нд", "пн", "вт", "ср", "чт", "пт", "сб"][cal.component(.weekday, from: d) - 1]
        }
        return DateFormats.ddMM.string(from: d)
    }
}

/// MAIN-07b: сіра смужка-заглушка рядка тексту (висота 10, частка ширини), поки агент складає пропозицію.
/// Легко «дихає»; зі «Зменшити рух» — статична.
private struct SkeletonBar: View {
    let width: CGFloat
    @StateObject private var pulse = Flag()
    var body: some View {
        GeometryReader { g in
            Capsule().fill(Z.raised).frame(width: g.size.width * width, height: 10)
                .opacity(pulse.on ? 0.55 : 1)
        }
        .frame(height: 10)
        .onAppear {
            guard let a = Motion.breathe else { return }
            withAnimation(a) { pulse.on = true }
        }
    }
}
