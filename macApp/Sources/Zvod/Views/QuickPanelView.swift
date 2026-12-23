import SwiftUI
import ZvodCore

/// ⌥Space за дизайном v2 («⌥Space з параметрами»): режими пігулками, чипи (проєкт; для «AI агенту» — модель і «думати довше»),
/// поле-пігулка зі скріпкою і круглою ↑. ↵ — зберегти, ⇧↵ — новий рядок, Tab — режим, Esc — закрити (монітор у контролері).
struct QuickPanelView: View {
    let controller: QuickPanelController
    @EnvironmentObject var state: QuickPanelState
    @EnvironmentObject var model: AppModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                ForEach(QuickPanelState.modes, id: \.rawValue) { mode in
                    let sel = state.mode == mode && state.moduleMode == nil
                    Button { state.mode = mode; state.moduleMode = nil } label: {
                        Text(mode.title)
                            .font(.z(size: 12, weight: sel ? .semibold : .regular))
                            .foregroundStyle(sel ? Z.text : Z.muted)
                            .padding(.horizontal, 12).frame(height: 28)
                            .background(sel ? Z.raised : .clear, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                // MOD-12a: режими модулів — після вбудованих, за роздільником, з іконкою модуля.
                let mods = QuickPanelState.moduleModes()
                if !mods.isEmpty {
                    Rectangle().fill(Z.line).frame(width: 1, height: 14).padding(.horizontal, 4)
                    ForEach(mods, id: \.id) { m in
                        let sel = state.moduleMode == m.id
                        Button { state.moduleMode = m.id; state.moduleDone = nil } label: {
                            Label(m.quick?.mode ?? m.name, systemImage: m.icon ?? "puzzlepiece")
                                .font(.z(size: 12, weight: sel ? .semibold : .regular))
                                .foregroundStyle(sel ? Z.accentText : Z.muted)
                                .padding(.horizontal, 12).frame(height: 28)
                                .background(sel ? Z.accent.opacity(0.14) : .clear, in: Capsule())
                                .overlay { if sel { Capsule().strokeBorder(Z.accent, lineWidth: 1.5) } }
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Spacer()
                statusLine
            }

            if state.moduleMode == nil { FlowRow {
                SpherePicker(project: state.mode == .task ? draft.project : state.project, title: "Сфера") { state.project = $0; state.projectPicked = true; state.guess = nil }
                    .fixedSize()
                    .modifier(GuessShimmer(active: state.guessing))
                // SET-14c (3): пунктирна «<сфера>?» з позначкою моделі; Tab — так, ↵ — додати як є.
                if state.mode == .task, let g = state.guess { HStack(spacing: 8) {
                    Button { state.acceptGuess() } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "cpu").font(.z(size: 10)).foregroundStyle(Z.muted)
                            Text("\(model.sphereTitle(g))?").font(.z(size: 12))
                        }
                        .padding(.horizontal, 10).frame(height: 28)
                        .overlay(Capsule().strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).help("Сферу підказала локальна модель на цьому Mac")
                    .transition(Motion.enter(x: -6))
                    Text("Tab — так · ↵ додати").font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize()
                } }
                if state.mode == .ai {
                    ParamsChip(project: $state.project, files: $state.files)
                    Menu {
                        ForEach(AgentRunner.models, id: \.alias) { m in
                            Button(m.alias == model.agent.model ? "✓ \(m.title)" : m.title) { model.agent.model = m.alias }
                        }
                    } label: { ComposerChip(icon: "sparkle", title: "Модель: \(model.agent.modelTitle)", menu: true) }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    Button { model.agent.thinkLonger.toggle() } label: {
                        ComposerChip(icon: "brain", title: "Думати довше", selected: model.agent.thinkLonger)
                    }
                    .buttonStyle(.plain)
                }
            } }

            if state.mode == .ai, state.moduleMode == nil, !state.files.isEmpty { FileChips(files: $state.files) }

            HStack(spacing: 10) {
                Image(systemName: icon).font(.z(size: 15))
                    .foregroundStyle(Z.muted)
                    .frame(width: 40, height: 40)
                    .background(Z.surface, in: Circle())
                    .overlay(Circle().strokeBorder(Z.line))
                TextField(placeholder, text: $state.text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.z(size: 16))
                    .lineLimit(1...8)
                    .focused($focused)
                    .accessibilityLabel(placeholder)   // ST-21
                    .accessibilityHint("↵ — зберегти · ⌘V або перетягни — зображення")
                Button { controller.submit() } label: {
                    Image(systemName: "arrow.up").font(.z(size: 16, weight: .bold))
                        .foregroundStyle(Z.onAccent)
                        .frame(width: 40, height: 40)
                        .background(Z.accent.opacity(state.canSubmit ? 1 : 0.4), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!state.canSubmit)
                .accessibilityLabel("Зберегти")
            }
            .padding(6)
            .frame(minHeight: 52)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Z.line))

            // MAIN-41a: мініатюри з «×» і стани вставлення.
            AttachmentStrip(draft: state.attachments).padding(.horizontal, 8)

            if let s = controller.similarTask() { similarCard(s) }

            moduleHint
            HStack(spacing: 14) {
                if state.mode == .task, state.moduleMode == nil, state.text.contains("\n") {
                    Text("Задача — один рядок у tasks.md: абзаци з'єднаються через «; ». Довгий текст краще як Нотатку (Tab).").lineLimit(2)
                }
                Spacer()
                Text("Tab").bold() + Text(" режим")
                Text("⇧↵").bold() + Text(" новий рядок")
                Text("esc").bold() + Text(" закрити")
            }
            .font(.z(size: 11)).foregroundStyle(Z.faint)
            .padding(.horizontal, 6)
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 14, trailing: 18))
        .frame(width: 760)
        .background(Z.sidebar.opacity(0.97), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(Z.line))
        .tint(Z.accent)
        .attachmentDrop(state.attachments)
        .onAppear { focused = true }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            DispatchQueue.main.async { focused = true }
        }
    }

    /// Розбір тексту задачі — як у полі «Нова задача» Хвостів (MAIN-41).
    private var draft: TaskDraft {
        TaskDraft.parse(text: state.text, spheres: model.spheres, focus: nil, current: state.project)
    }

    // OUT-01b: «≈ Схоже, вже є: «…» · Фриланс · 02.11» і дві дії; ↵ — коментар туди, ⌘↵ — все одно нова.
    private func similarCard(_ item: TaskItem) -> some View {
        let date = item.parts.source?.split(separator: ",").first.map { String($0).trimmed }
        let meta = [item.project.map(model.sphereTitle), date].compactMap { $0 }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 8) {
            Text("≈ Схоже, вже є: «\(item.text)»" + (meta.isEmpty ? "" : " · \(meta)"))
                .font(.z(size: 12)).foregroundStyle(Z.yellow).lineLimit(2)
            HStack(spacing: 8) {
                Button("Додати коментар туди") { controller.commentOnSimilar() }
                    .buttonStyle(PillButtonStyle(primary: true))
                    .help("↵")
                Button("Все одно нова") { controller.submitAnyway() }
                    .buttonStyle(PillButtonStyle())
                    .help("⌘↵")
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Z.yellow.opacity(0.3)))
    }

    // OUT-01a — праворуч від режимів: куди піде запис (живе, поки друкуєш) → «✓ Збережено · …» → помилка з «ще раз».
    @ViewBuilder private var statusLine: some View {
        if let id = state.moduleMode {
            // MOD-12a: куди йде текст; результат і помилка — рядком під полем (`moduleHint`).
            Text("→ " + (QuickPanelState.allModuleModes().first { $0.id == id }?.name ?? "модуль"))
                .font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
        } else if state.isError, model.baseReadOnly {
            // ST-41b (24.11): база від новішої Lebase — причина словами і «Оновити», а не «ще раз», що знову впреться в те саме.
            HStack(spacing: 8) {
                Text(LebaseFormat.quickLine).foregroundStyle(Z.yellow).lineLimit(1)
                Button("Оновити") { controller.close(); SettingsOpener.open(section: .updates) }.buttonStyle(.plain).foregroundStyle(Z.accentText)
            }
            .font(.z(size: 12))
        } else if state.isError {
            HStack(spacing: 8) {
                Text("Не записалось").foregroundStyle(Z.red).help(state.status ?? "")
                Button("ще раз") { controller.submit() }.buttonStyle(.plain).foregroundStyle(Z.accentText)
            }
            .font(.z(size: 12))
        } else if let s = state.status {
            Label(s, systemImage: "checkmark").font(.z(size: 12, weight: .medium)).foregroundStyle(Z.green)
        } else {
            HStack(spacing: 6) {
                if !state.attachments.isEmpty { Text(imagesLabel).lineLimit(1) }
                Text(destination).lineLimit(1)
                Text(state.mode == .ai ? "⌘↵" : "↵")
                    .font(.z(size: 11, design: .monospaced))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Z.raised, in: RoundedRectangle(cornerRadius: 6))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Z.line))
            }
            .font(.z(size: 12)).foregroundStyle(Z.muted)
        }
    }

    /// MOD-12a: підказка режиму модуля, результат, «/» — перемикач.
    @ViewBuilder private var moduleHint: some View {
        let all = QuickPanelState.allModuleModes()
        if state.text.hasPrefix("/"), !all.isEmpty, state.moduleMode == nil {
            Text(all.map { "/\(($0.quick?.mode ?? $0.name).lowercased()) — режим «\($0.name)»" }.joined(separator: " · "))
                .font(.z(size: 12)).foregroundStyle(Z.muted).padding(.horizontal, 8)
        } else if let id = state.moduleMode, let m = all.first(where: { $0.id == id }) {
            HStack(spacing: 6) {
                if let d = state.moduleDone {
                    Text("✓ " + d.text).foregroundStyle(Z.green).lineLimit(1)
                    LinkButton(title: "Відкрити") { controller.close(); AppModel.shared.openModule(d.module) }.fixedSize()
                } else if state.isError {
                    Text(state.status ?? "").foregroundStyle(Z.red)
                    LinkButton(title: "Повторити") { controller.submit() }.fixedSize()
                } else if let c = state.moduleContext {
                    Text("→ \(m.name)").foregroundStyle(Z.text2)
                    Text("з контекстом: «\(c)»").foregroundStyle(Z.muted).lineLimit(1)
                    Button { state.moduleContext = nil } label: { Image(systemName: "xmark").font(.z(size: 9)) }
                        .buttonStyle(.plain).foregroundStyle(Z.faint).help("Без контексту")
                    Spacer(minLength: 6)
                    Text("⌘↵ — додати й відкрити").foregroundStyle(Z.faint)
                } else {
                    Text("Режим модуля «\(m.name)» · ↵ — надіслати модулю · ⌘↵ — додати й відкрити").foregroundStyle(Z.muted)
                }
            }
            .font(.z(size: 12)).padding(.horizontal, 8)
        }
    }

    /// «2 зображення ·» перед «→ Робота» (MAIN-41a).
    private var imagesLabel: String {
        let n = state.attachments.items.count
        let word = (2...4).contains(n % 10) && !(12...14).contains(n % 100) || (n % 10 == 1 && n % 100 != 11) ? "зображення" : "зображень"
        return "\(n) \(word) ·"
    }

    /// «→ Фриланс · пт» / «→ inbox/» / «→ новий тред».
    private var destination: String {
        switch state.mode {
        case .note: return "→ inbox/"
        case .ai: return "→ новий тред"
        case .task:
            let d = draft
            var parts = [d.toAgent ? "AI агенту" : model.sphereTitle(d.project)]
            if let h = d.deadline { parts.append(h.label) }
            return "→ " + parts.joined(separator: " · ")
        }
    }

    private var icon: String {
        if let id = state.moduleMode { return QuickPanelState.moduleModes().first { $0.id == id }?.icon ?? "puzzlepiece" }
        switch state.mode { case .task: return "checklist"; case .note: return "note.text"; case .ai: return "sparkles" }
    }

    private var placeholder: String {
        if let id = state.moduleMode, let m = QuickPanelState.allModuleModes().first(where: { $0.id == id }) {
            return m.quick?.placeholder ?? "Текст для «\(m.name)»…"
        }
        switch state.mode {
        case .task: return "Що треба зробити…"
        case .note: return "Думка, вставлений текст…"
        case .ai: return "Дай агенту задачу…"
        }
    }
}


/// SET-14c (3): поки модель думає (~1 с), чип сфери мʼяко переливається; «Зменшити рух» — без анімації.
struct GuessShimmer: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @StateObject private var phase = ShimmerPhase()

    func body(content: Content) -> some View {
        content
            .opacity(active && !reduce ? (phase.on ? 0.55 : 1) : 1)
            .animation(active && !reduce ? .easeInOut(duration: 0.5).repeatForever(autoreverses: true) : .default, value: phase.on)
            .onChange(of: active) { _, a in phase.on = a }
            .onAppear { phase.on = active }
    }
}

@MainActor
final class ShimmerPhase: ObservableObject { @Published var on = false }
