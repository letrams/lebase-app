import SwiftUI
import ZvodCore

/// Стан поля агента: текст і проєкт. ObservableObject, бо `@State` у CLT не компілюється.
@MainActor
final class ComposerState: ObservableObject {
    @Published var text = ""
    @Published var project: ProjectCode
    /// Файли з бази, прикріплені до наступного повідомлення.
    @Published var files: [String] = []
    /// MAIN-41a: зображення ⌘V / перетягуванням — лінками в повідомлення (агент читає файл з бази).
    let attachments = AttachmentDraft()
    init(project: ProjectCode = .preferred) {
        self.project = project
        attachments.forward(to: objectWillChange)
        attachments.hintText = { [weak self] in self?.text ?? "" }
    }
}

/// Поле агента-пігулка v2 (одне скрізь: «Сьогодні», тред, «Агент», ⌥Space): скріпка зліва, кругла ↑ справа,
/// над ним чипи — проєкт, модель, «думати довше». Модель і «думати довше» — налаштування запусків агента (`AgentRunner`).
struct AgentComposer: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var state: ComposerState
    var placeholder = "Дай агенту задачу…"
    var large = false
    var showProject = true
    var showChips = true
    /// Чипи-дії перед модельними (у треді: «Продовжуй», «Підсумуй у рядок»): надсилають готовий текст.
    var actions: [ComposerAction] = []
    var busy = false
    /// MAIN-01f: «+ Хвіст» (⌥↵) — записати текст хвостом у вибрану сферу замість задачі агенту.
    var tail: ((String, ProjectCode) -> Void)? = nil
    let send: (String, ProjectCode) -> Void

    @FocusState private var focused: Bool
    private var h: CGFloat { large ? 52 : 46 }
    private var b: CGFloat { large ? 40 : 34 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showChips { chips }
            if !state.files.isEmpty { FileChips(files: $state.files) }
            AttachmentStrip(draft: state.attachments).padding(.leading, 8)   // MAIN-41a
            HStack(spacing: 10) {
                Button { attach() } label: {
                    Image(systemName: "paperclip").font(.z(size: 14))
                        .foregroundStyle(Z.muted)
                        .frame(width: b, height: b)
                        .background(Z.surface, in: Circle())
                        .overlay(Circle().strokeBorder(Z.line))
                }
                .buttonStyle(.plain)
                .help("Прикріпити файли з бази: агент прочитає їх спершу")
                .accessibilityLabel("Прикріпити файл з бази")

                TextField(model.network.isOnline ? placeholder : "Агент офлайн — задача стане в чергу, думка запишеться одразу", text: $state.text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.z(size: large ? 16 : 14))
                    .lineLimit(1...6)
                    .focused($focused)
                    .onSubmit(submit)
                    .accessibilityLabel("Повідомлення агенту")   // ST-21
                    .accessibilityHint("⌘↵ — надіслати")

                if let tail {
                    Button {
                        let t = state.text.trimmed
                        guard !t.isEmpty else { return }
                        tail(t, state.project)
                        state.text = ""
                    } label: { Label("Хвіст", systemImage: "plus").labelStyle(.titleAndIcon) }
                    .buttonStyle(PillButtonStyle(height: b))
                    .disabled(state.text.trimmed.isEmpty)
                    .keyboardShortcut(.return, modifiers: .option)
                    .help("⌥↵ — записати хвостом у сферу, без агента")
                }
                Button(action: submit) {
                    Image(systemName: "arrow.up").font(.z(size: 15, weight: .bold))
                        .foregroundStyle(Z.onAccent)
                        .frame(width: b, height: b)
                        .background(Z.accent.opacity(canSend ? 1 : 0.4), in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(!canSend)
                .keyboardShortcut(.return, modifiers: .command)
                .help("Надіслати (↵ або ⌘↵)")
                .accessibilityLabel("Надіслати")
            }
            .padding(.horizontal, 6).padding(.vertical, 6)
            .frame(minHeight: h)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: h / 2, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: h / 2, style: .continuous).strokeBorder(Z.line))
            .attachmentDrop(state.attachments)
            .onChange(of: focused) { _, on in AttachmentPaste.shared.focus(state.attachments, on) }
        }
    }

    /// Без Claude Code теж можна: задача стане в чергу (MAIN-04b).
    private var canSend: Bool {
        (!state.text.trimmed.isEmpty || !state.attachments.readyPaths.isEmpty) && !state.attachments.isCopying && !busy
    }

    private func submit() {
        let t = state.text.trimmed
        guard canSend else { return }
        let images = state.attachments.take()
        model.registerAttachments(images)   // файли — тим самим комітом, що й повідомлення треда
        let text = Attachments.appending(images, to: t.isEmpty ? "Подивись зображення" : t)
        send(BaseFiles.message(text, files: state.files), state.project)
        state.text = ""
        state.files = []
    }

    private func attach() {
        for f in BaseFiles.pick(root: model.lebase.root) where !state.files.contains(f) { state.files.append(f) }
    }

    private var chips: some View {
        let agent = model.agent
        return FlowRow {
            ForEach(actions) { a in
                Button { if !busy && model.agent.isAvailable { send(a.text, state.project) } } label: { ComposerChip(icon: a.icon, title: a.title) }
                    .buttonStyle(.plain).disabled(busy || !model.agent.isAvailable)
            }
            if showProject {
                SpherePicker(project: state.project, title: "Сфера запуску") { state.project = $0 }
                    .fixedSize()
                    .help("Сфера запуску: контекст і профіль Claude")
            }
            ParamsChip(project: showProject ? $state.project : nil, files: $state.files)
            Menu {
                ForEach(AgentRunner.models, id: \.alias) { m in
                    Button { agent.model = m.alias } label: {
                        Text(m.alias == agent.model ? "✓ \(m.title)" : m.title)
                    }
                }
            } label: {
                ComposerChip(icon: "sparkle", title: "Модель: \(agent.modelTitle)", menu: true)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("--model для всіх запусків; Auto — як у профілі Claude")
            Button { agent.thinkLonger.toggle() } label: {
                ComposerChip(icon: "brain", title: "Думати довше", selected: agent.thinkLonger)
            }
            .buttonStyle(.plain)
            .help("--effort xhigh для всіх запусків")
        }
    }
}

struct ComposerAction: Identifiable {
    let title: String
    var icon: String = "arrow.turn.down.right"
    let text: String
    var id: String { title }
}

/// Чип над полем агента: 30 pt, пігулка, іконка зліва.
struct ComposerChip: View {
    let icon: String
    let title: String
    var selected = false
    var menu = false
    /// Кольорова крапка сфери замість іконки (фільтр сфери в «Хвостах»).
    var dot: Color? = nil
    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(dot).frame(width: 7, height: 7) } else { Image(systemName: icon).font(.z(size: 11)) }
            Text(title)
            if menu { Image(systemName: "chevron.down").font(.z(size: 9, weight: .semibold)).foregroundStyle(Z.faint) }
        }
        .font(.z(size: 12, weight: .medium))
        .foregroundStyle(selected ? Z.accentText : Z.text2)
        .padding(.horizontal, 12).frame(height: 30)
        .background(selected ? Z.accent.opacity(0.14) : Z.surface, in: Capsule())
        .overlay(Capsule().strokeBorder(selected ? Z.accent.opacity(0.45) : Z.line))
        .contentShape(Capsule())
    }
}
