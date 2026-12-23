import SwiftUI
import ZvodCore

/// Локальний стан поля: ✦ «агенту», «Все одно нова» для поточного тексту. `@State` у CLT не компілюється.
@MainActor
final class NewTaskFieldState: ObservableObject {
    @Published var agent = false
    /// Ключ тексту, для якого натиснули «Все одно нова» — жовтий рядок більше не показуємо.
    @Published var ignoredSimilar: String?
    /// Сферу вибрали чипом — фокус її вже не перебиває (лише `#сфера` у тексті).
    @Published var picked = false
    /// MAIN-41a: зображення ⌘V / перетягуванням — лінки в кінці рядка задачі.
    let attachments = AttachmentDraft()
    init() { attachments.forward(to: objectWillChange) }
}

// MAIN-41 — поле «Нова задача»: до ↵ показує, що аппка зрозуміла (сфера з #, дедлайн, «чекаю»),
// і схожу відкриту задачу з пропозицією коментаря замість дубля (task-create.md).
struct NewTaskField: View {
    @EnvironmentObject var model: AppModel
    @Binding var text: String
    /// Секція, в якій відкрито поле, або остання вибрана; змінюється чипом сфери.
    @Binding var project: ProjectCode
    var source = "аппка"
    var placeholder = "Нова задача…  #сфера, «до пт», «чекаю …»"
    @StateObject private var st = NewTaskFieldState()
    @FocusState private var focused: Bool

    private var draft: TaskDraft {
        TaskDraft.parse(text: text, spheres: model.spheres, focus: model.onlyFocus && !st.picked ? model.focusProject : nil, current: project)
    }

    private var similar: TaskItem? {
        let d = draft
        guard !d.isEmpty, let doc = model.tasks, st.ignoredSimilar != MeetingTasks.key(d.text) else { return nil }
        return SimilarTask.find(d.text, in: doc)
    }

    var body: some View {
        // ST-41b: база від новішої Lebase — поле неактивне, підказка — та сама фраза.
        content.disabled(model.baseReadOnly).help(model.baseReadOnly ? LebaseFormat.readOnlyLine : "")
    }

    @ViewBuilder private var content: some View {
        let d = draft
        let toAgent = d.toAgent || st.agent
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "plus").font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.muted)
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain).font(.z(size: 14))
                    .focused($focused)
                    .onSubmit { submit(openThread: false) }
                    .onExitCommand { text = ""; st.agent = false; st.attachments.discard() }
                SpherePicker(project: d.project, title: "Куди покласти") { project = $0; st.picked = true }
                    .fixedSize()
                    .opacity(toAgent ? 0.5 : 1)
                Button { st.agent.toggle() } label: {
                    Image(systemName: "sparkle").font(.z(size: 13, weight: .semibold))
                        .foregroundStyle(toAgent ? Z.onAccent : Z.muted)
                        .frame(width: 30, height: 30)
                        .background(toAgent ? Z.accent : Z.hairline, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Агенту: у секцію «AI агенту», агент візьме на найближчому ході (або «агенту:» на початку)")
                .accessibilityLabel("Агенту")
                // ⌘↵ — додати і відкрити тред; лише коли поле у фокусі, щоб не перехоплювати ⌘↵ поля агента.
                Button("") { submit(openThread: true) }
                    .keyboardShortcut(focused && !d.isEmpty ? KeyboardShortcut(.return, modifiers: .command) : nil)
                    .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
            }
            .padding(.leading, 14).padding(.trailing, 8).frame(height: 44)
            .background(Z.raised, in: Capsule())
            .overlay(Capsule().strokeBorder(focused ? Z.accent.opacity(0.45) : Z.line))

            AttachmentStrip(draft: st.attachments).padding(.leading, 14)   // MAIN-41a
            if !d.isEmpty { understood(d, toAgent: toAgent) }
            if d.isMultiline || text.contains("\n") {
                Text("Задача — один рядок у tasks.md: абзаци з'єднаються через «; ». Довгий текст краще як Нотатку (⌥Space, Tab).")
                    .font(.z(size: 11)).foregroundStyle(Z.faint).padding(.leading, 6)
            }
            if let s = similar { similarRow(s, draft: d) }
        }
        .padding(12)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Z.hairline))
        .onChange(of: text) { _, new in if new.isEmpty { st.ignoredSimilar = nil } }
        .attachmentDrop(st.attachments)
        .onChange(of: focused) { _, on in AttachmentPaste.shared.focus(st.attachments, on) }
        .onAppear { let t = $text; st.attachments.hintText = { t.wrappedValue } }
    }

    /// «аппка зрозуміла: ● Фриланс · з #фриланс  ⏰ пт 13.11  ⏳ чекаю: акт      ↵ додати · ⌘↵ і відкрити тред · esc»
    private func understood(_ d: TaskDraft, toAgent: Bool) -> some View {
        HStack(spacing: 6) {
            Text("аппка зрозуміла:").font(.z(size: 11)).foregroundStyle(Z.faint)
            if toAgent {
                tag(icon: "sparkle", text: "AI агенту", color: Z.accentText, background: Z.accent.opacity(0.14))
            } else {
                HStack(spacing: 5) {
                    Circle().fill(model.sphereColor(d.project)).frame(width: 7, height: 7)
                    Text("\(model.sphereTitle(d.project)) · \(reason(d.reason))")
                }
                .font(.z(size: 12)).foregroundStyle(Z.text)
                .padding(.horizontal, 9).frame(height: 24)
                .background(Z.hairline, in: Capsule())
            }
            if let h = d.deadline {
                tag(icon: "alarm", text: TaskDraft.deadlineLabel(h), color: Z.yellow, background: Z.yellow.opacity(0.12))
            }
            if let w = d.waiting {
                tag(icon: "hourglass", text: w, color: Z.blue, background: Z.blue.opacity(0.14))
            }
            Spacer(minLength: 8)
            Text("↵ додати · ⌘↵ і відкрити тред · esc").font(.z(size: 11)).foregroundStyle(Z.faint).lineLimit(1)
        }
        .padding(.leading, 6)
    }

    private func tag(icon: String, text: String, color: Color, background: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.z(size: 10, weight: .semibold))
            Text(text).lineLimit(1)
        }
        .font(.z(size: 12)).foregroundStyle(color)
        .padding(.horizontal, 9).frame(height: 24)
        .background(background, in: Capsule())
    }

    private func reason(_ r: TaskDraft.SphereReason) -> String {
        switch r {
        case .tag(let t): return "з #\(t)"
        case .focus: return "фокус"
        case .current: return "вибрано"
        }
    }

    /// «≈ Схоже, вже є: «…» · Фриланс · 02.11   [Додати коментар туди] [Все одно нова]»
    private func similarRow(_ item: TaskItem, draft d: TaskDraft) -> some View {
        let date = item.parts.source?.split(separator: ",").first.map { String($0).trimmed }
        let meta = [item.project.map(model.sphereTitle), date].compactMap { $0 }.joined(separator: " · ")
        return HStack(spacing: 10) {
            Text("≈").font(.z(size: 14, weight: .heavy)).foregroundStyle(Z.yellow)
            (Text("Схоже, вже є: ") + Text("«\(item.text)»").bold() + Text(meta.isEmpty ? "" : " · \(meta)").foregroundColor(Z.muted))
                .font(.z(size: 13)).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Додати коментар туди") {
                model.addComment(d.text, to: item, attachments: st.attachments.take())
                text = ""; st.agent = false
            }
            .buttonStyle(PillButtonStyle(primary: true))
            Button("Все одно нова") { st.ignoredSimilar = MeetingTasks.key(d.text) }
                .buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Z.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.yellow.opacity(0.35)))
    }

    private func submit(openThread: Bool) {
        let d = draft
        guard !d.isEmpty, !st.attachments.isCopying else { return }
        model.addTask(d.text, project: d.project, source: source, toAgent: d.toAgent || st.agent, openThread: openThread,
                      attachments: st.attachments.take())
        project = d.project   // остання вибрана — для наступної
        text = ""
        st.agent = false
        st.picked = false
    }
}
