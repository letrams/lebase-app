import SwiftUI
import ZvodCore

struct Card<Content: View, Trailing: View>: View {
    let title: String
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: () -> Content
    var highlighted = false

    init(_ title: String, highlighted: Bool = false, @ViewBuilder trailing: @escaping () -> Trailing, @ViewBuilder content: @escaping () -> Content) {
        self.title = title; self.trailing = trailing; self.content = content; self.highlighted = highlighted
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.muted)
                Spacer()
                trailing().font(.z(size: 12))
            }
            content()
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(highlighted ? Z.accent.opacity(0.45) : .clear))
    }
}

extension Card where Trailing == EmptyView {
    init(_ title: String, highlighted: Bool = false, @ViewBuilder content: @escaping () -> Content) {
        self.init(title, highlighted: highlighted, trailing: { EmptyView() }, content: content)
    }
}

struct Badge: View {
    let text: String
    var tint: Color = Z.yellow
    var body: some View {
        Text(text)
            .font(.z(size: 11, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
    }
}

struct Chip: View {
    let title: String
    var count: Int? = nil
    let selected: Bool
    /// Колір сфери — крапка перед назвою (кіт: колір сфери лише в крапці й рамці фокусу).
    var dot: Color? = nil
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let dot { Circle().fill(dot).frame(width: 7, height: 7) }
                Text(title)
                if let c = count { Text("\(c)").font(Z.mono).foregroundStyle(selected ? Z.accentText : Z.faint) }
            }
            .font(.z(size: 12, weight: .medium))
            .padding(.horizontal, 12).frame(height: 28)
            .foregroundStyle(selected ? Z.accentText : Z.text2)
            .background(selected ? Z.accent.opacity(0.14) : Z.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(selected ? Z.accent.opacity(0.45) : Z.line))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

struct LinkButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) { Text(title).foregroundStyle(Z.accentText) }
            .buttonStyle(.plain).font(.z(size: 12)).onHover { $0 ? NSCursor.pointingHand.push() : NSCursor.pop() }
    }
}

struct SectionLabel: View {
    let text: String
    var count: Int? = nil
    var body: some View {
        HStack(spacing: 8) {
            Text(text.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.muted)
            if let c = count { Text("\(c)").font(Z.mono).foregroundStyle(Z.faint) }
        }
        .padding(.top, 10)
    }
}

/// У Command Line Tools немає плагіна SwiftUIMacros, тож `@State` не компілюється — локальний стан тримаємо так.
final class Flag: ObservableObject {
    @Published var on = false
}

/// `onAppear` для «показано / переглянуто» в головному вікні (21.11): вікно заготовляється приховано на старті
/// (`MainWindowController.prewarm`), і `onAppear` там спрацьовує ще до того, як людина щось побачила. Тож дія — коли
/// головне вікно справді на екрані: одразу, якщо видно, інакше — при першому показі. Раз на появу view.
struct OnShown: ViewModifier {
    let action: () -> Void
    @StateObject private var done = Flag()

    func body(content: Content) -> some View {
        content
            .onAppear { fire() }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in fire() }
    }

    private func fire() {
        guard !done.on, MainWindowController.shared.isVisible else { return }
        done.on = true
        action()
    }
}

extension View {
    func onShown(perform action: @escaping () -> Void) -> some View { modifier(OnShown(action: action)) }
}

/// Стан рядка задачі: натиснута галочка, відкрите поле коментаря.
@MainActor
final class RowState: ObservableObject {
    @Published var pressed = false
    /// Галочку поставлено, але рядок ще не перенесено: 600 мс, щоб передумати (макет «Рух», момент 4).
    var pendingDone: DispatchWorkItem?
    @Published var commenting = false
    @Published var comment = ""
    /// MAIN-41a: зображення в коментарі (⌘V / перетягування в поле коментаря).
    let attachments = AttachmentDraft()
    init() { attachments.forward(to: objectWillChange) }
}

struct TaskRow: View {
    @EnvironmentObject var model: AppModel
    let item: TaskItem
    /// «порада агента»: номер у порядку і чому задача тут.
    var rank: Int? = nil
    var why: String? = nil
    /// MAIN-40: «нова» — порада агента її ще не бачила (сортування «порада агента»).
    var isFresh = false
    /// «Хвости» (MAIN-02b): чип сфери під текстом відкриває «Перенести в сферу…»; nil — чипа немає.
    var onMove: ((ProjectCode) -> Void)? = nil
    /// MAIN-02c: «перенесено з «<сфера>»» у рядку джерела.
    var movedFrom: String? = nil
    /// «Хвости» (MAIN-02c): вибір кількох — ⌘-клік / Shift-клік; nil — рядок не вибирається.
    var selection: Selection? = nil

    struct Selection {
        let selected: Bool
        /// Щось уже вибрано: чекбокс вибирає, а не закриває.
        let active: Bool
        let click: (TaskSelection.Click) -> Void
    }

    /// Поруч відкритий тред і список вужчий за 560 (MAIN-02g) — бейджі під текстом, щоб текст не ламався стовпчиком.
    @Environment(\.tailsListNarrow) private var narrow
    private var badges: [String] { [item.isAI ? "AI" : nil, item.waitingFor, item.deadline?.label].compactMap { $0 } }
    @ViewBuilder private var badgeViews: some View {
        if isFresh { Badge(text: "нова", tint: Z.green).help("Порада агента її ще не бачила — місце в порядку буде після «Перерахувати» чи Збору") }
        if item.isAI { Badge(text: "AI", tint: Z.accent) }
        if let w = item.waitingFor { Badge(text: "чекає: \(w)", tint: Z.blue) }
        if let d = item.deadline { Badge(text: d.label, tint: d.isOverdue ? Z.red : Z.yellow) }
        // MAIN-01h (4): тиха мітка пропозиції «Порядку» на самому хвості; клік — та сама картка на «Сьогодні».
        if UserDefaults.standard.bool(forKey: LocalModel.enabledKey), let s = TidyRunner.shared.tag(for: item) {
            Button { TidyRunner.shared.show(s); model.tab = .today } label: {
                Text(s.kind.tag + "?").font(.z(size: 11)).foregroundStyle(Z.muted)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
            }
            .buttonStyle(.plain).help("Пропозиція «Порядку» — відкрити на «Сьогодні»")
        }
    }
    @StateObject private var row = RowState()
    @FocusState private var commentFocused: Bool
    /// ST-21: курсор ↑↓ і Space / ↵ з клавіатури.
    @ObservedObject private var kb = RowKeyboard.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                if let rank {
                    Text("\(rank)").font(.z(size: 12, weight: .semibold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(rank <= 3 ? Z.accent : Z.muted)
                        .frame(width: 18, alignment: .trailing).padding(.top, 2)
                }
                let picked = selection?.selected == true
                Button { if let s = selection, s.active { s.click(.toggle) } else { toggleDone() } } label: {
                    Image(systemName: row.pressed || picked ? "checkmark.square.fill" : "square")
                        .font(.z(size: 16, weight: .light))
                        .foregroundStyle(row.pressed || picked ? Z.accent : Z.faint)
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                .disabled(AppModel.shared.baseReadOnly)   // ST-41b: лише читаю
                .help(AppModel.shared.baseReadOnly ? LebaseFormat.readOnlyLine : selection?.active == true ? (picked ? "Зняти вибір" : "Додати до вибраних")
                      : row.pressed ? "Передумав — клікни ще раз" : "Закрити — рядок у «Закрито» з датою, збережу за хвилину")
                .accessibilityLabel(selection?.active == true ? (picked ? "Зняти вибір: \(item.text)" : "Вибрати: \(item.text)")
                                    : row.pressed ? "Скасувати: \(item.text)" : "Позначити виконаною: \(item.text)")

                VStack(alignment: .leading, spacing: 2) {
                    RichText(text: item.text, size: 14)
                        .strikethrough(row.pressed, color: Z.muted)
                        .opacity(row.pressed ? 0.55 : 1)
                        .animation(Motion.appear(0.2), value: row.pressed)
                    if rank != nil {
                        // Одним текстом, щоб «чому» переносилось по ширині рядка. Сфера — чипом нижче, не кодом тут.
                        (((why ?? "").isEmpty ? Text("") : Text(Image(systemName: "sparkles")).foregroundColor(Z.accent) + Text(" "))
                         + Text(why ?? "").foregroundColor(Z.accent))
                            .font(.z(size: 12)).fixedSize(horizontal: false, vertical: true)
                    }
                    // MAIN-02g: у вузькому списку під текст ідуть і мітки треда («готово», «✦ підготував»), інакше текст ламається стовпчиком.
                    if narrow, !badges.isEmpty || isFresh || model.thread(for: item) != nil { HStack(spacing: 6) { threadBadges; badgeViews }.padding(.top, 2) }
                    if let onMove, item.project != nil {
                        let picker = SpherePicker(project: item.project, title: "Перенести в сферу…", compact: true,
                                                  hint: "↑↓ ↵ · M — перенести виділені · Esc", skipCurrent: true, onChoose: onMove).fixedSize()
                        // Тісно (тред відкритий, мітки праворуч) — джерело під чипом, а не стовпчиком по літері.
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 8) {
                                picker
                                if let s = item.parts.source { sourceLine(s).fixedSize() }
                                if let movedFrom { Text("· перенесено з «\(movedFrom)»").font(.z(size: 12)).foregroundStyle(Z.green).fixedSize() }
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                picker
                                if let s = item.parts.source { sourceLine(s) }
                                if let movedFrom { Text("перенесено з «\(movedFrom)»").font(.z(size: 12)).foregroundStyle(Z.green) }
                            }
                        }
                    } else if let s = item.parts.source {
                        sourceLine(s)
                    }
                    ForEach(item.parts.comments, id: \.self) { c in
                        RichText(text: "коментар \(c)", size: 12, color: Color.primary.opacity(0.75))
                    }
                    ForEach(item.parts.aiNotes, id: \.self) { c in
                        RichText(text: "AI \(c)", size: 12, color: Z.accent)
                    }
                }
                .contentShape(Rectangle())
                .simultaneousGesture(TapGesture().onEnded {
                    let mods = NSEvent.modifierFlags
                    if let s = selection, mods.contains(.command) { s.click(.toggle) }
                    else if let s = selection, mods.contains(.shift) { s.click(.extend) }
                    else { model.openThread(for: item) }
                })
                .help("Відкрити тред задачі з агентом")
                Spacer(minLength: 8)
                let refs = item.attachments
                if !refs.isEmpty { AttachmentBadge(refs: refs) }   // MAIN-41a
                if !narrow { threadBadges }
                Button { row.commenting.toggle() } label: {
                    Image(systemName: "text.bubble").font(.z(size: 12)).foregroundStyle(row.commenting ? Z.accent : Z.muted)
                }
                .buttonStyle(.plain)
                .padding(.top, 3)
                .help("Коментар: допишеться « — коментар дд.мм: …» у кінець рядка")
                let mark = model.agentMark(for: item)
                Button { model.openThread(for: item) } label: {
                    Image(systemName: "sparkles")
                        .font(.z(size: 12))
                        .foregroundStyle(mark == nil ? Z.muted : mark!.tint)
                        .symbolVariant(mark == nil ? .none : .fill)
                }
                .buttonStyle(.plain)
                .padding(.top, 3)
                .help("Розмова з агентом по задачі — тред праворуч, одна сесія claude на задачу")
                if let m = mark {
                    Button { model.tab = .agent } label: { Badge(text: m.label, tint: m.tint) }.buttonStyle(.plain).help("Відкрити вкладку «Агент»")
                }
                if !narrow { badgeViews }
            }
            if row.commenting {
                VStack(alignment: .leading, spacing: 6) {
                    // MAIN-41a: мініатюри 72 × 48 над полем коментаря, як у ⌥Space; помилки — червоним під ними.
                    AttachmentStrip(draft: row.attachments)
                    HStack(spacing: 8) {
                        TextField("Коментар… (↵ — дописати, ⌘V — зображення)", text: $row.comment)
                            .textFieldStyle(ZFieldStyle())
                            .focused($commentFocused)
                            .onSubmit(submitComment)
                        Button("Дописати") { submitComment() }
                            .disabled((row.comment.trimmed.isEmpty && row.attachments.readyPaths.isEmpty) || row.attachments.isCopying)
                    }
                }
                .padding(.leading, 27)
                .attachmentDrop(row.attachments)
                .onChange(of: commentFocused) { _, on in AttachmentPaste.shared.focus(row.attachments, on) }
                .onAppear { row.attachments.hintText = { [item] in item.text } }
                .onDisappear { row.attachments.discard() }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 12)
        // MAIN-40: щойно доданий рядок — коротка підсвітка.
        .background(isOpen ? Z.raised : model.justAddedLine == item.rawLine ? Z.accent.opacity(0.16) : highlighted ? Z.accent.opacity(0.06) : .clear,
                    in: RoundedRectangle(cornerRadius: Z.r, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Z.r, style: .continuous).strokeBorder(isOpen ? Z.accent : .clear, lineWidth: 2))
        .opacity(row.pressed ? 0.5 : 1)
        .zFocusRing(RoundedRectangle(cornerRadius: Z.r, style: .continuous), on: kb.isCursor(item.rawLine, in: model.tab))
        .onReceive(kb.$fired) { f in
            guard let f, f.key == item.rawLine, model.tab == .tails else { return }
            switch f.action {
            case .toggle: if let s = selection, s.active { s.click(.toggle) } else { toggleDone() }
            case .open: model.openThread(for: item)
            }
        }
    }

    /// Джерело в дужках; «міт <файл>» — лінк на міт.
    @ViewBuilder private func sourceLine(_ s: String) -> some View {
        if let stem = MeetingTasks.meetingStem(inSource: s), let m = model.allMeetings.first(where: { $0.stem == stem }) {
            HStack(spacing: 4) {
                Text(s.replacingOccurrences(of: "міт \(stem)", with: "").trimmingCharacters(in: CharacterSet(charactersIn: ", ")))
                Button("міт \(DateFormats.isoDay.date(from: m.date).map(DateFormats.ddMM.string) ?? m.date) «\(m.title)»") {
                    model.openMeeting(stem: stem)
                }
                .buttonStyle(.plain).foregroundStyle(Z.accent)
                .help("Відкрити міт у вкладці «Міти»")
            }
            .font(.z(size: 12)).foregroundStyle(Z.muted)
        } else {
            RichText(text: s, size: 12, color: Z.muted)
        }
    }

    private var isOpen: Bool {
        guard let o = model.openThread else { return false }
        if let id = o.threadId, item.threadId == id || model.thread(for: item)?.id == id { return true }
        return o.taskText == item.text
    }

    private var highlighted: Bool {
        isOpen || model.agentMark(for: item)?.active == true || [.running, .queued].contains(model.threadState(model.thread(for: item)))
    }

    @ViewBuilder private var threadBadges: some View {
        if let t = model.thread(for: item) {
            HStack(spacing: 6) {
                Label("\(t.messages.count)", systemImage: "bubble.left").font(.z(size: 12)).foregroundStyle(Z.muted)
                    .labelStyle(.titleAndIcon)
                // MAIN-02i: мітки підготовки — «готую…» замість «працює», «✦ підготував» до перегляду.
                if model.prepRunning(item) { Text("готую…").font(.z(size: 11)).foregroundStyle(Z.faint) }
                else if model.prepUnseen(item) { Badge(text: "✦ підготував", tint: Z.accent) }
                else { switch model.threadState(t) {
                case .running: Badge(text: "працює", tint: Z.blue)
                case .queued: Badge(text: "у черзі", tint: Z.muted)
                case .asks: Badge(text: "агент питає", tint: Z.accent).accessibilityLabel("Агент чекає твоєї відповіді")
                case .done: Badge(text: "готово", tint: Z.green)
                case .none: EmptyView()
                } }
            }
            .padding(.top, 2)
            .onTapGesture { model.openThread(for: item) }
        }
    }

    /// Галочка → закреслення → 600 мс на «передумав» → рядок їде в «Закрито». Повторний клік скасовує.
    private func toggleDone() {
        if let w = row.pendingDone {
            w.cancel(); row.pendingDone = nil
            row.pressed = false
            return
        }
        row.pressed = true
        let it = item, m = model
        let w = DispatchWorkItem { [row] in
            row.pendingDone = nil
            withMotion(Motion.disappear(0.25)) { m.complete(it) }
        }
        row.pendingDone = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: w)
    }

    private func submitComment() {
        let t = row.comment.trimmed
        let images = row.attachments.readyPaths
        guard !t.isEmpty || !images.isEmpty, !row.attachments.isCopying else { return }
        model.addComment(t.isEmpty ? "зображення" : t, to: item, attachments: row.attachments.take())
        row.comment = ""
        row.commenting = false
    }
}

/// Дія в тості: «Скасувати ⌘Z» (task-create.md, MAIN-07b). Клавіша працює, лише поки тост видно; nil — без клавіші.
struct ToastAction {
    let title: String
    var shortcut: KeyboardShortcut? = KeyboardShortcut("z", modifiers: .command)
    let run: () -> Void
}

/// Розширений тост (MAIN-10b): назва жирним після тексту (««…» → **Фриланс**»), дія кнопкою-пігулкою,
/// друга дія посиланням («Скасувати» / «Правила»), «✓» замість крапки — після підтвердження.
struct ToastExtra {
    var bold: String? = nil
    var pillAction = false
    var secondary: ToastAction? = nil
    var done = false
    /// ST-22b: іконка файлу 20 pt замість крапки (тост Finder: «Показав «…» у Finder…»); `NSImage` без файлу — SF «doc».
    var fileIcon: NSImage? = nil
    var fileIconFallback = false
    /// MAIN-41b: другий рядок дрібніше («Схоже, вже є «…»»), значок замість крапки («≈» жовтим), скільки тримати.
    var subtitle: String? = nil
    var mark: String? = nil
    var duration: TimeInterval? = nil
}

struct Toast: View {
    let text: String
    var action: ToastAction? = nil
    var extra: ToastExtra? = nil
    var body: some View {
        if let extra { rich(extra) } else { plain }
    }

    // MAIN-10b
    private func rich(_ e: ToastExtra) -> some View {
        HStack(spacing: 10) {
            if let img = e.fileIcon {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fit).frame(width: 20, height: 20)
            } else if e.fileIconFallback {
                Image(systemName: "doc").font(.z(size: 14)).foregroundStyle(Z.muted).frame(width: 20, height: 20)
            } else if e.done {
                Image(systemName: "checkmark").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.green)
            } else if let m = e.mark {
                Text(m).font(.z(size: 14, weight: .bold)).foregroundStyle(Z.yellow)
            } else {
                Circle().fill(Z.accent).frame(width: 7, height: 7)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(text).font(.z(size: 13)).lineLimit(1)
                    if let b = e.bold { Text(b).font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.text).lineLimit(1) }
                }
                if let s = e.subtitle { Text(s).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(2) }
            }
            if let action {
                if e.pillAction {
                    Button(action.title, action: action.run).buttonStyle(PillButtonStyle(primary: e.mark != nil, height: 28)).fixedSize()   // MAIN-41b: «Коментарем туди» — головна
                } else {
                    link(action)
                }
            }
            if let s = e.secondary { link(s) }
        }
        .padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 40)
        .background(Z.popover, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.line))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
    }

    private func link(_ a: ToastAction) -> some View {
        Button(action: a.run) {
            Text(a.title).font(.z(size: 12, weight: .medium)).foregroundStyle(Z.accentText).fixedSize()
        }
        .buttonStyle(.plain)
        .keyboardShortcut(a.shortcut)
    }

    private var plain: some View {
        HStack(spacing: 10) {
            Circle().fill(Z.accent).frame(width: 7, height: 7)
            Text(text).font(.z(size: 13))
            if let action {
                Text("·").font(.z(size: 13)).foregroundStyle(Z.faint)
                Button(action: action.run) {
                    HStack(spacing: 4) {
                        Text(action.title).font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.accentText)
                        if action.shortcut == KeyboardShortcut("z", modifiers: .command) {
                            Text("⌘Z").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
                        }
                    }
                }
                .buttonStyle(.plain)
                .keyboardShortcut(action.shortcut)
            }
        }
        .padding(.horizontal, 16).frame(height: 40)
        .background(Z.popover, in: Capsule())
        .overlay(Capsule().strokeBorder(Z.line))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
    }
}

struct Placeholder: View {
    let title: String
    let lines: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.z(size: 22, weight: .bold))
            Text("Тиждень 2").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.muted)
            ForEach(lines, id: \.self) { Text("· \($0)").font(.z(size: 14)).foregroundStyle(Z.muted) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(28)
    }
}
