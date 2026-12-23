import SwiftUI
import ZvodCore

/// ⌘K — команди і пошук поверх будь-якого розділу: дії аппки, розділи, задачі (→ тред), файли бази.
/// Приватне (`me/med`) сюди не потрапляє — як і в пошук.
struct PaletteItem: Identifiable {
    enum Kind: String { case action = "дія", section = "розділ", task = "задача", file = "файл" }
    let id: String
    let kind: Kind
    let title: String
    var hint: String = ""
    var icon: String
    /// Група в списку (макет «⌘K: команди модулів»): Дії, Модулі, Агент, Розділи, Задачі, Файли бази.
    var group: String? = nil
    let run: @MainActor () -> Void

    var groupTitle: String {
        if let group { return group }
        switch kind { case .action: return "Дії"; case .section: return "Розділи"; case .task: return "Задачі"; case .file: return "Файли бази" }
    }
}

@MainActor
final class PaletteState: ObservableObject {
    @Published var shown = false { didSet { if shown { Tour.did("palette") } } }
    @Published var query = "" { didSet { selection = 0 } }
    @Published var selection = 0
}

struct CommandPalette: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var state: PaletteState
    @FocusState private var focused: Bool

    private var results: [PaletteItem] {
        let q = state.query
        let scored = allItems().compactMap { it -> (PaletteItem, Int)? in
            let s = PaletteMatch.score(q, it.title + " " + it.hint)
            return s > 0 ? (it, s + boost(it.kind, q)) : nil
        }
        // Стабільно: однаковий бал (порожній запит) — у порядку `allItems`, а не як вийде (sorted у Swift не стабільний).
        let top = Array(scored.enumerated().sorted { $0.element.1 != $1.element.1 ? $0.element.1 > $1.element.1 : $0.offset < $1.offset }.map(\.element).prefix(q.trimmed.isEmpty ? 16 : 30).map(\.0))
        // Групами, у порядку першої появи групи (найкраща група — зверху).
        var order: [String] = []
        for it in top where !order.contains(it.groupTitle) { order.append(it.groupTitle) }
        var out = order.flatMap { g in top.filter { $0.groupTitle == g } }
        // OUT-05 / ONB-10e: з запитом — останнім рядком «Спитати агента: «…»» (те саме, що ⌘↵).
        if !q.trimmed.isEmpty { out.append(askItem(q.trimmed)); out.append(searchItem(q.trimmed)) }
        return out
    }

    /// OUT-05: останнім — «Шукати в базі ⌘⇧F» з тим самим запитом (повнотекстовий пошук, без приватного).
    private func searchItem(_ q: String) -> PaletteItem {
        PaletteItem(id: "a.searchq", kind: .action, title: "Шукати в тексті бази", hint: "⌘⇧F", icon: "folder", group: "Агент") { [model] in
            model.base.loadIfNeeded(root: model.lebase.root)
            model.base.searchQuery = q
            model.base.showSearch()
        }
    }

    private func askItem(_ q: String) -> PaletteItem {
        PaletteItem(id: "a.ask", kind: .action, title: "Спитати агента: «\(q)»", hint: "⌘↵", icon: "sparkles", group: "Агент") { [model] in
            model.addAITask(q, project: model.focusProject, from: .palette)
        }
    }

    /// ⌘↵ — віддати введений запит агенту, хоч би що було вибрано.
    private func askAgent() {
        let q = state.query.trimmed
        guard !q.isEmpty else { return }
        close()
        askItem(q).run()
    }

    /// Без запиту — спершу дії й розділи; з запитом файли й задачі рівноправні.
    private func boost(_ k: PaletteItem.Kind, _ q: String) -> Int {
        guard q.trimmed.isEmpty else { return k == .action || k == .section ? 4 : 0 }
        return k == .action ? 200 : k == .section ? 100 : 0
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.28).ignoresSafeArea().onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "command").foregroundStyle(Z.muted)
                    TextField("Команда, задача або файл бази…", text: $state.query)
                        .textFieldStyle(.plain).font(.z(size: 17))
                        .focused($focused)
                        .onSubmit { execute(state.selection) }
                        .onKeyPress(.downArrow) { move(1); return .handled }
                        .onKeyPress(.upArrow) { move(-1); return .handled }
                        .onKeyPress(.escape) { close(); return .handled }
                        .onKeyPress(keys: [.return]) { press in
                            guard press.modifiers.contains(.command) else { return .ignored }
                            askAgent(); return .handled
                        }
                        .accessibilityLabel("Команди і пошук")
                    Text("⌘K").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
                Rectangle().fill(Z.hairline).frame(height: 1)
                let items = results
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                                if i == 0 || items[i - 1].groupTitle != it.groupTitle {
                                    Text(it.groupTitle.uppercased()).font(.z(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
                                        .padding(.horizontal, 10).padding(.top, i == 0 ? 4 : 10).padding(.bottom, 2)
                                }
                                row(it, selected: i == state.selection)
                                    .onTapGesture { execute(i) }
                                // OUT-05 «Нічого не знайдено»: лишились тільки «Спитати агента» і «Шукати в тексті бази» — пояснення між ними.
                                if it.id == "a.ask", items.allSatisfy({ $0.id == "a.ask" || $0.id == "a.searchq" }) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("Нічого не знайшов").font(.z(size: 13, weight: .semibold))
                                        Text("Ні команди, ні задачі, ні файлу з «\(state.query.trimmed)». ⌘⇧F — пошук по тексту бази.")
                                            .font(.z(size: 12)).foregroundStyle(Z.muted)
                                    }
                                    .padding(.horizontal, 10).padding(.vertical, 8)
                                }
                            }
                        }
                        .padding(6)
                    }
                    .frame(maxHeight: 380)
                    .onChange(of: state.selection) { _, s in if items.indices.contains(s) { proxy.scrollTo(items[s].id) } }
                }
                Rectangle().fill(Z.hairline).frame(height: 1)
                HStack(spacing: 14) {
                    hintKey("↑↓", "вибрати"); hintKey("↵", "виконати"); hintKey("⌘↵", "агенту"); hintKey("Esc", "закрити")
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.vertical, 8)
            }
            .frame(width: 620)
            .background(Z.popover, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Z.line))
            .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
            .padding(.top, 70)
        }
        .onAppear { focused = true }
        .transition(Motion.pop())
    }

    private func row(_ it: PaletteItem, selected: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: it.icon).font(.z(size: 13)).foregroundStyle(selected ? Z.accentText : Z.muted).frame(width: 20)
            Text(it.title).font(.z(size: 13)).lineLimit(1)
            if !it.hint.isEmpty { Text(it.hint).font(.z(size: 12)).foregroundStyle(Z.faint).lineLimit(1) }
            Spacer(minLength: 8)
            Text(it.kind.rawValue).font(.z(size: 11)).foregroundStyle(Z.faint)
        }
        .padding(.horizontal, 10).frame(height: 34)
        .background(selected ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    private func hintKey(_ k: String, _ t: String) -> some View {
        HStack(spacing: 5) {
            Text(k).font(.z(size: 11, design: .monospaced)).padding(.horizontal, 5).padding(.vertical, 1)
                .background(Z.raised, in: RoundedRectangle(cornerRadius: 4))
            Text(t).font(.z(size: 11)).foregroundStyle(Z.muted)
        }
    }

    private func move(_ d: Int) {
        let n = results.count
        guard n > 0 else { return }
        state.selection = (state.selection + d + n) % n
    }

    private func execute(_ i: Int) {
        let items = results
        guard items.indices.contains(i) else { return }
        close()
        items[i].run()
    }

    private func close() {
        state.shown = false
        state.query = ""
    }

    // MARK: Що є в палітрі

    private func allItems() -> [PaletteItem] {
        let m = model
        var out: [PaletteItem] = [
            PaletteItem(id: "a.add", kind: .action, title: "Додати задачу або нотатку", hint: "⌥Space", icon: "plus") { QuickPanelController.shared.show() },
            PaletteItem(id: "a.collect", kind: .action, title: "Зібрати зараз", hint: "збір", icon: "arrow.clockwise") { m.runZvodka() },
            PaletteItem(id: "a.new", kind: .action, title: "Нова розмова з агентом", icon: "sparkles") { m.tab = .agent; m.newConversationTick += 1 },
            PaletteItem(id: "a.inbox", kind: .action, title: "Розібрати inbox", hint: "\(m.inbox.count) у inbox", icon: "tray") { m.showInbox() },
            PaletteItem(id: "a.zvodka", kind: .action, title: "Результат збору", hint: m.latestZvodka?.run.summary ?? "", icon: "tray.full") { m.showZvodka() },
            PaletteItem(id: "a.priority", kind: .action, title: "Перерахувати пораду агента", hint: "порядок хвостів", icon: "list.number") { m.runPriority(from: .palette) },
            PaletteItem(id: "a.review", kind: .action, title: "Розбір тижня", hint: "старі й, схоже, зроблені хвости", icon: "calendar.badge.checkmark") { m.reviewOpen = true; m.tab = .tails },
            PaletteItem(id: "a.search", kind: .action, title: "Пошук по тексту бази", hint: "⌘⇧F", icon: "magnifyingglass") {
                m.base.loadIfNeeded(root: m.lebase.root); m.base.showSearch()
            },
            PaletteItem(id: "a.focus", kind: .action, title: m.onlyFocus ? "Показати всі сфери" : "Фокус: тільки \(m.sphereTitle(m.focusProject))", hint: "⌘⇧S", icon: "scope") { m.onlyFocus.toggle() },
            PaletteItem(id: "a.nav", kind: .action, title: "Вигляд меню: далі", hint: "⌘⌥S · зараз \(m.navStyle.title.lowercased())", icon: "sidebar.left") {
                m.navStyle = m.navStyle.next; m.showToast("Навігація: \(m.navStyle.title.lowercased())")
            },
            PaletteItem(id: "a.history", kind: .action, title: "Історія змін", hint: "відкат", icon: "clock.arrow.circlepath") { HistoryController.show() },
            PaletteItem(id: "a.settings", kind: .action, title: "Налаштування", hint: "⌘,", icon: "gearshape") { SettingsOpener.open() },
            PaletteItem(id: "a.newsphere", kind: .action, title: "Нова сфера…", hint: "Налаштування → Сфери", icon: "circle.grid.2x2") {
                SpheresUIState.requestAdd = true
                SettingsOpener.open(section: .spheres)
                NotificationCenter.default.post(name: .newSphereRequested, object: nil)
            },
            PaletteItem(id: "a.theme", kind: .action, title: "Тема: \(AppTheme.current == .dark ? "світла" : "темна")", icon: "circle.lefthalf.filled") {
                AppTheme.current = AppTheme.current == .dark ? .light : .dark
            },
        ]
        out.append(PaletteItem(id: "a.newmodule", kind: .action, title: "Новий модуль…", hint: "«зроби модуль …»", icon: "puzzlepiece", group: "Агент") { m.createModule() })
        for mod in m.enabledModules {
            // MOD-10: ⌘K знаходить будь-який модуль з панеллю — і закріплений, і з «Модулі ▾», і схований з меню.
            if mod.panel != nil {
                let hint = m.shortcutNumber(module: mod.id).map { "вкладка · ⌘\($0)" } ?? (m.tabModules.contains { $0.id == mod.id } ? "Модулі ▾" : "модуль")
                out.append(PaletteItem(id: "m.\(mod.id)", kind: .section, title: "Відкрити «\(mod.name)»", hint: hint, icon: mod.icon ?? "puzzlepiece", group: "Модулі") { m.openModule(mod.id) })
            }
            if m.moduleState(mod.id)?.commands != false {
                for c in mod.commands ?? [] {
                    out.append(PaletteItem(id: "mc.\(mod.id).\(c.id)", kind: .action, title: c.title, hint: mod.name + (c.isQuiet ? " · тихо" : " · відкриє"), icon: mod.icon ?? "puzzlepiece", group: "Модулі") { m.runModuleCommand(mod.id, c.id) })
                }
            }
            out.append(PaletteItem(id: "mm.\(mod.id)", kind: .action, title: "Змінити модуль «\(mod.name)»…", hint: "відкриє тред модуля", icon: "pencil", group: "Агент") {
                m.openModule(mod.id); m.moduleEditing = true
            })
        }
        for t in m.visibleTabs {
            out.append(PaletteItem(id: "s.\(t.rawValue)", kind: .section, title: t.title, hint: m.shortcutNumber(t).map { "⌘\($0)" } ?? "", icon: t.icon) { m.tab = t })
        }
        for it in (m.tasks?.sections.flatMap(\.items) ?? []) where it.isOpen {
            out.append(PaletteItem(id: "t.\(it.text)", kind: .task, title: it.text, hint: it.project.map(m.sphereTitle) ?? "", icon: "checklist") {
                m.openThread(for: it)
            })
        }
        for f in m.base.index?.files ?? [] where !f.isPrivate {
            out.append(PaletteItem(id: "f.\(f.path)", kind: .file, title: f.path, icon: "doc.text") { m.openBase(f.path) })
        }
        return out
    }
}
