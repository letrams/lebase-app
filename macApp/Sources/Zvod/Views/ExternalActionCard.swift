import SwiftUI
import ZvodCore

/// Що вже вирішено з картками «Агент хоче надіслати…» (ключ — запуск або тред+повідомлення), щоб картка не верталась.
@MainActor
enum ExternalHandled {
    static func contains(_ key: String) -> Bool { (UserDefaults.standard.stringArray(forKey: "externalHandled") ?? []).contains(key) }
    static func insert(_ key: String) {
        var a = UserDefaults.standard.stringArray(forKey: "externalHandled") ?? []
        guard !a.contains(key) else { return }
        a.append(key)
        UserDefaults.standard.set(Array(a.suffix(300)), forKey: "externalHandled")
        AppModel.shared.objectWillChange.send()
    }
}

/// Макет «Агент питає»: «Агент хоче надіслати в Slack · #team-dev · потрібне підтвердження», дослівний текст,
/// Надіслати / Змінити / Не надсилати (⌘↵ — надіслати, Esc — ні). Агент сам не надсилає.
struct ExternalActionCard: View {
    let action: ExternalAction
    let onSend: () -> Void
    let onEdit: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "paperplane").foregroundStyle(Z.accentText)
                Text("Агент хоче \(action.verb ?? "надіслати") в \(action.service)").font(.z(size: 13, weight: .semibold))
                if let t = action.target { Text("· \(t)").font(.z(size: 13)).foregroundStyle(Z.text2) }
                Spacer(minLength: 6)
                Text("потрібне підтвердження").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.accentText)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
            }
            Text(action.text).font(.z(size: 13)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Z.raised, in: RoundedRectangle(cornerRadius: 10))
            HStack(spacing: 6) {
                Button("Надіслати", action: onSend).buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.return, modifiers: .command)
                Button("Змінити", action: onEdit)
                Button("Не надсилати", action: onCancel).keyboardShortcut(.cancelAction)
                Spacer()
                Text("⌘↵ надіслати · Esc — ні").font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            Text("Дії назовні: «з підтвердженням» — Налаштування → Агент. «Змінити» кладе чернетку в поле, агент сам не надсилає.")
                .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.accent.opacity(0.55)))
    }
}

/// MAIN-40a «Тред → Агент пропонує хвіст» (макет 20.11): агент закінчує відповідь блоком ```task (рядок — хвіст, до 5).
/// Один — поле з текстом (правиться, ↵ — додати), чипи сфери й дедлайну як у полі «Нова задача», «+ чекаю», джерело;
/// кілька — рядки з галочками, клік по рядку — правити; схожий хвіст — жовта смужка і «Коментарем туди» / «Все одно новий».
/// Після «Додати» — «✓ У Хвостах: … · Відкрити · Скасувати» (10 с), після «Не треба» — «Пропозицію хвоста сховано · Повернути»;
/// обидва лишаються в історії треду (`TaskProposalStore`).
// MAIN-40a
struct TaskProposalCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var store = TaskProposalStore.shared
    let key: String
    let tasks: [String]
    let project: ProjectCode
    /// Тред (для «не пропонувати вдруге») і його назва для «джерело: тред «…»».
    var thread: String? = nil
    var threadTitle: String? = nil
    /// Остання відповідь — картка активна; у старіших — лише згорнутий рядок стану.
    var active = true
    @StateObject private var ui = TaskProposalUI()

    var body: some View {
        let shown = tasks.filter { !store.isDismissed($0, thread: thread) }
        Group {
            switch store.states[key] {
            case .added(let list): addedRow(list)
            case .hidden: hiddenRow
            case nil:
                if active, !shown.isEmpty, !ExternalHandled.contains(key) { card }
            }
        }
        .onAppear { if ui.texts.isEmpty { ui.reset(shown) } }
    }

    // MARK: Картка

    private var card: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("✦").foregroundStyle(Z.accentText)
                Text("АГЕНТ ПРОПОНУЄ ХВІСТ").font(.z(size: 12, weight: .bold)).tracking(0.5).foregroundStyle(Z.accentText)
                Text(ui.texts.count > 1 ? "\(ui.texts.count) з розмови" : "з цієї розмови").font(.z(size: 12)).foregroundStyle(Z.faint)
            }
            if ui.texts.count > 1 { multi } else if !ui.texts.isEmpty { single(0) }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .background(Z.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.accent.opacity(0.4)))
    }

    private func draft(_ i: Int) -> TaskDraft {
        TaskDraft.parse(text: ui.texts[i], spheres: model.spheres, focus: nil, current: ui.sphere[i] ?? project)
    }

    @ViewBuilder private func single(_ i: Int) -> some View {
        let d = draft(i)
        let similar = model.tasks.flatMap { SimilarTask.find(d.text, in: $0) }
        TextField("", text: $ui.texts[i], axis: .vertical).textFieldStyle(ZFieldStyle()).lineLimit(1...3)
            .onSubmit { if similar == nil { add([i]) } }
        chips(i, d)
        if let s = similar {
            HStack(spacing: 8) {
                Text("≈").foregroundStyle(Z.yellow)
                (Text("Схоже, вже є: ") + Text("«\(s.text)»").bold()
                 + Text(" · \(model.sphereTitle(s.project ?? project))\(s.sourceDate().map { " · " + DateFormats.ddMM.string(from: $0) } ?? "")").foregroundColor(Z.muted))
                    .font(.z(size: 12)).lineLimit(2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Z.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.yellow.opacity(0.3)))
            HStack(spacing: 10) {
                Button("Коментарем туди") { model.addComment("\(d.text) (тред «\(threadTitle ?? "розмова")»)", to: s); store.set(key, .hidden) }
                    .buttonStyle(PillButtonStyle(primary: true))
                Button("Все одно новий") { add([i]) }.buttonStyle(PillButtonStyle())
                LinkButton(title: "Не треба") { dismiss() }.fixedSize()
                Spacer(minLength: 0)
            }
        } else {
            HStack(spacing: 10) {
                Button("Додати в хвости") { add([i]) }.buttonStyle(PillButtonStyle(primary: true)).disabled(d.isEmpty)
                LinkButton(title: "Не треба") { dismiss() }.fixedSize()
                Spacer(minLength: 0)
                Text("↵ додати · текст правиться тут").font(.z(size: 11)).foregroundStyle(Z.faint)
            }
        }
    }

    /// Чипи сфери й дедлайну, як у полі «Нова задача»; «+ чекаю»; праворуч — джерело.
    private func chips(_ i: Int, _ d: TaskDraft) -> some View {
        HStack(spacing: 6) {
            Menu {
                ForEach(model.selectableProjects, id: \.code) { p in Button(model.sphereTitle(p)) { ui.sphere[i] = p } }
            } label: {
                HStack(spacing: 6) {
                    Circle().fill(model.sphereColor(d.project)).frame(width: 7, height: 7)
                    Text((d.toAgent ? "AI агенту" : model.sphereTitle(d.project)) + " ▾").font(.z(size: 12))
                }
                .padding(.horizontal, 10).frame(height: 26).background(Z.raised, in: Capsule())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            if let dl = d.deadline {
                Text("⏰ " + TaskDraft.deadlineLabel(dl)).font(.z(size: 12)).foregroundStyle(Z.yellow)
                    .padding(.horizontal, 10).frame(height: 26).background(Z.yellow.opacity(0.14), in: Capsule())
            }
            if WaitingDetector.detect(in: ui.texts[i]) == nil {
                Button { ui.texts[i] = ui.texts[i].trimmed + " — чекаю: " } label: {
                    Text("+ чекаю").font(.z(size: 12)).foregroundStyle(Z.faint)
                        .padding(.horizontal, 10).frame(height: 26)
                        .overlay(Capsule().strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [3, 2])))
                }.buttonStyle(.plain)
            }
            Spacer(minLength: 4)
            Text("джерело: тред «\(threadTitle ?? "розмова")»").font(.z(size: 11)).foregroundStyle(Z.faint).lineLimit(1)
        }
    }

    private var multi: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ui.texts.indices, id: \.self) { i in
                if ui.editing == i {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("", text: $ui.texts[i], axis: .vertical).textFieldStyle(ZFieldStyle()).lineLimit(1...3)
                            .onSubmit { ui.editing = nil }
                        chips(i, draft(i))
                    }
                    .padding(.vertical, 7)
                } else {
                    let d = draft(i)
                    HStack(spacing: 10) {
                        Button { ui.toggle(i) } label: {
                            Image(systemName: ui.picked.contains(i) ? "checkmark.square.fill" : "square")
                                .foregroundStyle(ui.picked.contains(i) ? Z.accent : Z.muted)
                        }.buttonStyle(.plain)
                        Text(d.text).font(.z(size: 13)).foregroundStyle(ui.picked.contains(i) ? Z.text : Z.muted).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle()).onTapGesture { ui.editing = i }
                        Circle().fill(model.sphereColor(d.project)).frame(width: 7, height: 7)
                        Text(d.toAgent ? "AI агенту" : model.sphereTitle(d.project)).font(.z(size: 12)).foregroundStyle(Z.text2)
                        if let dl = d.deadline { Text("⏰ " + TaskDraft.deadlineLabel(dl)).font(.z(size: 12)).foregroundStyle(Z.yellow) }
                    }
                    .padding(.vertical, 7)
                }
                Rectangle().fill(Z.hairline).frame(height: 1)
            }
            HStack(spacing: 10) {
                Button("Додати \(ui.picked.count)") { add(ui.picked.sorted()) }.buttonStyle(PillButtonStyle(primary: true)).disabled(ui.picked.isEmpty)
                LinkButton(title: "Не треба") { dismiss() }.fixedSize()
                Spacer(minLength: 0)
                Text("клік по рядку — правити").font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            .padding(.top, 10)
        }
    }

    // MARK: Згорнуті рядки

    private func addedRow(_ list: [TaskProposalStore.Added]) -> some View {
        HStack(spacing: 10) {
            Text("✓").foregroundStyle(Z.green)
            if list.count == 1, let a = list.first {
                (Text("У Хвостах: ") + Text(a.text).bold() + Text(" · \(a.sphere)\(a.deadline.map { " · " + $0 } ?? "")").foregroundColor(Z.muted))
                    .font(.z(size: 13)).lineLimit(2)
            } else {
                Text("У Хвостах: \(list.count) \(Plural.uk(list.count, "хвіст", "хвости", "хвостів"))").font(.z(size: 13))
            }
            Spacer(minLength: 6)
            LinkButton(title: "Відкрити") {
                if let a = list.first, let it = model.tasks?.items.first(where: { $0.text == a.text }) { model.openThread(for: it) } else { model.tab = .tails }
            }.fixedSize()
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                if store.canUndo(key, now: ctx.date) {
                    LinkButton(title: "Скасувати") { model.undoProposedTasks(key: key) }.fixedSize()
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Z.green.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.green.opacity(0.35)))
    }

    private var hiddenRow: some View {
        HStack(spacing: 10) {
            Text("✦ Пропозицію хвоста сховано").font(.z(size: 12)).foregroundStyle(Z.faint)
            Spacer()
            LinkButton(title: "Повернути") { store.restore(key, thread: thread, texts: tasks); ui.reset(tasks) }.fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    // MARK: Дії

    private func add(_ idx: [Int]) { model.addProposedTasks(idx.map(draft), key: key) }
    private func dismiss() { store.dismiss(key, thread: thread, texts: ui.texts) }
}

@MainActor
final class TaskProposalUI: ObservableObject {
    @Published var texts: [String] = []
    @Published var sphere: [Int: ProjectCode] = [:]
    @Published var picked: Set<Int> = []
    @Published var editing: Int?
    func reset(_ tasks: [String]) { texts = tasks; picked = Set(tasks.indices); sphere = [:]; editing = nil }
    func toggle(_ i: Int) { if picked.contains(i) { picked.remove(i) } else { picked.insert(i) } }
}
