import SwiftUI
import ZvodCore

/// Нещодавні модулі й дата останнього відкриття — локально для Mac (UserDefaults), не в базі:
/// «Нещодавні» в «Модулі ▾» і пропозиція сховати модуль, якого не відкривали 30 днів (`ModuleMenu`).
@MainActor
final class ModuleUsage: ObservableObject {
    static let shared = ModuleUsage()
    private let d = UserDefaults.standard
    @Published private(set) var recent: [String]
    @Published private(set) var lastOpened: [String: Date]

    private init() {
        recent = d.stringArray(forKey: "moduleRecent") ?? []
        lastOpened = ((d.dictionary(forKey: "moduleLastOpened") as? [String: Double]) ?? [:]).mapValues(Date.init(timeIntervalSince1970:))
    }

    func opened(_ id: String) {
        recent = ModuleMenu.touching(id, in: recent)
        d.set(recent, forKey: "moduleRecent")
        keep(id)
    }

    /// «Лишити»: наступна пропозиція — через 30 днів без відкриття.
    func keep(_ id: String) {
        lastOpened[id] = Date()
        save()
    }

    /// Нові модулі меню починають відлік з першої появи; зниклі забуваються.
    func seed(_ ids: [String]) {
        let s = ModuleMenu.seeded(lastOpened, ids: ids, now: Date())
        guard s != lastOpened else { return }
        lastOpened = s
        save()
    }

    /// lebase://debug/modules?stale=<id> — зробити вигляд, що модуль не відкривали 31 день.
    func debugAge(_ id: String) {
        lastOpened[id] = Date().addingTimeInterval(-31 * 86_400)
        save()
    }

    func stale(_ ids: [String]) -> [String] { ModuleMenu.stale(ids: ids, lastOpened: lastOpened, now: Date()) }

    private func save() { d.set(lastOpened.mapValues(\.timeIntervalSince1970), forKey: "moduleLastOpened") }
}

extension Notification.Name {
    /// lebase://debug/modules — відкрити «Модулі ▾».
    static let openModulesMenu = Notification.Name("lebase.openModulesMenu")
}

extension AppModel {
    /// Модулі меню (з вкладкою, увімкнені) у спільному порядку — для «Модулі ▾» і бічної панелі.
    var moduleMenuEntries: [ModuleMenu.Entry] {
        let pinned = Set(pinnedModuleTabs.map(\.id))
        return tabModules.map { m in
            let kind = m.sphere.flatMap { c in spheres.first { $0.code == ProjectCode(c).normalized.code }?.kind }
            return ModuleMenu.Entry(id: m.id, name: m.name, hint: m.description,
                                    group: ModuleMenu.group(override: moduleState(m.id)?.group, manifest: m.group, sphereKind: kind),
                                    pinned: pinned.contains(m.id))
        }
    }

    /// Шпилька: закріпити у вкладках (вкладка і ⌘N, `config.tabs.order`) або відкріпити (лишається в «Модулі ▾»).
    func setModulePinned(_ id: String, _ on: Bool) {
        let order = tabOrder, pinned = pinnedModuleTabs.map(\.id)
        // SET-09b: закріплених до трьох — понад це відмова з поясненням.
        if on, !ModuleMenu.canPin(id, pinned: pinned) { showToast(ModuleMenu.pinRefusal); return }
        updateConfig { c in
            var t = c.tabs ?? LebaseConfig.Tabs()
            t.order = ModuleMenu.pinning(id, on, order: order, pinned: pinned)
            c.tabs = t
            if let i = c.modules.firstIndex(where: { $0.id == id }) { c.modules[i].pinned = on; if on { c.modules[i].tab = true } }
        }
    }

    /// «Сховати з меню» (не видалити): без вкладки й без «Модулі ▾»; блок на «Сьогодні» і ⌘K лишаються.
    func hideModuleFromMenu(_ id: String) {
        let name = tabModules.first { $0.id == id }?.name ?? id
        setModulePinned(id, false)
        setModule(id) { $0.tab = false }
        if moduleShown == id { moduleShown = nil }
        showToast("«\(name)» — вкладку сховано · повернути — «⋯» праворуч від вкладок", action: ToastAction(title: "Повернути") { [weak self] in
            self?.setModule(id) { $0.tab = true }
        })
    }

    // MARK: Вкладки, варіант A (скорочення 30.11): перетягування, «⋯», правий клік

    /// «Перемістити ліворуч / праворуч» — серед видимих вкладок.
    func shiftTab(_ key: String, by d: Int) {
        applyTabOrderOnly(MenuTabs.shifting(key, by: d, visible: menuTabs, order: tabOrder))
    }
    /// Перетягування на «⋯» — у кінець смуги.
    func moveTabToEnd(_ key: String) { applyTabOrderOnly(MenuTabs.movingToEnd(key, in: tabOrder)) }

    private func applyTabOrderOnly(_ order: [String]) {
        guard order != tabOrder else { return }
        updateConfig { c in var t = c.tabs ?? LebaseConfig.Tabs(); t.order = order; c.tabs = t }
    }

    /// Чи модуль зараз вкладкою в шапці (галочка в «⋯»).
    func moduleHasTab(_ id: String) -> Bool { menuTabs.contains(MenuTabs.moduleKey(id)) }

    /// «⋯» → галочка модуля. Увімкнути: модуль з коробки, якого ще немає, — поставити без агента; новий чи вимкнений —
    /// увімкнути (як «Увімкнути» на картці); далі — вкладка й закріплення. Вимкнути — «Сховати вкладку» (модуль працює).
    func setModuleTabShown(_ id: String, _ on: Bool) {
        guard on else { hideModuleFromMenu(id); return }
        if modules.first(where: { $0.manifest?.id == id }) == nil, BuiltinModules.of(id) != nil { installBuiltinModule(id, quiet: true) }
        guard let m = modules.compactMap(\.manifest).first(where: { $0.id == id }) else { return }
        if moduleState(id)?.enabled != true { enableCreatedModule(m); return }
        setModule(id) { $0.tab = true }
        setModulePinned(id, true)
    }

    /// Перший модуль меню, якого не відкривали 30 днів (пропозиція сховати).
    var staleMenuModule: ModuleManifest? {
        ModuleUsage.shared.stale(tabModules.map(\.id)).first.flatMap { id in tabModules.first { $0.id == id } }
    }

    func openPaletteForModules() {
        base.loadIfNeeded(root: lebase.root)
        palette.query = ""
        palette.shown = true
    }
}

/// Рядок «не відкривали 30 днів — сховати з меню?» (MOD-10): у «Модулі ▾» і в Налаштуваннях → Модулі.
/// Сам стежить за `ModuleUsage`: після «Лишити» / «Сховати» зникає або показує наступний модуль.
// MOD-10b
struct StaleModuleRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var usage = ModuleUsage.shared

    var body: some View {
        if let m = model.staleMenuModule {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath").font(.z(size: 12)).foregroundStyle(Z.muted)
                Text("«\(m.name)» не відкривали \(ModuleMenu.staleDays) днів — сховати з меню?")
                    .font(.z(size: 12)).foregroundStyle(Z.text2).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("Лишити") { usage.keep(m.id) }.buttonStyle(PillButtonStyle(height: 24))
                Button("Сховати") { model.hideModuleFromMenu(m.id) }.buttonStyle(PillButtonStyle(height: 24))
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: Z.r, style: .continuous))
            .help("Модуль не видаляється: блок на «Сьогодні» і ⌘K лишаються, повернути — «⋯» праворуч від вкладок")
        }
    }
}

/// Вкладки модулів у шапці (MOD-10 «Багато модулів — вкладки»): закріплені — на своїх місцях у спільному порядку (до 3, у межах
/// ширини), решта — «Модулі ▾ +N». Вузьке вікно — модулі лише в «Модулі ▾». Розкладка — `ModuleMenu.header`.
struct ModuleTabs: View {
    @EnvironmentObject var model: AppModel
    let compact: Bool
    var maxPinned = 3
    /// Лише кнопка цього модуля (на його місці в спільному порядку), якщо він влазить.
    var only: String? = nil
    /// Лише «Модулі ▾ +N».
    var overflowOnly = false
    @StateObject private var open = Flag()

    var body: some View {
        let all = model.tabModules
        let header = ModuleMenu.header(pinned: model.pinnedModuleTabs.map(\.id), all: all.map(\.id), budget: maxPinned, compact: compact)
        if !overflowOnly {
            ForEach(all.filter { m in header.tabs.contains(m.id) && (only.map { $0 == m.id } ?? true) }) { m in tab(m) }
        }
        // MOD-10: «Модулі ▾» — лише коли якийсь модуль не вмістився вкладкою.
        if only == nil, header.showsMenu {
            let n = header.overflow.count
            Button { open.on.toggle() } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.grid.2x2").font(.z(size: 12, weight: .medium)).foregroundStyle(open.on ? Z.accentText : Z.muted)
                    if !compact { Text("Модулі").fixedSize() }
                    if n > 0 { Text("+\(n)").font(Z.mono).foregroundStyle(Z.faint).fixedSize() }
                    Image(systemName: "chevron.down").font(.z(size: 9, weight: .semibold)).foregroundStyle(Z.faint)
                }
                .font(.z(size: 13, weight: .medium)).foregroundStyle(Z.text2)
                .padding(.horizontal, 10).frame(height: 30)
                .background(open.on ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Модулі: усі, нещодавні, закріпити у вкладках")
            .accessibilityLabel(n > 0 ? "Модулі, ще \(n)" : "Модулі")
            .popover(isPresented: $open.on, arrowEdge: .bottom) {
                ModulesPopover { open.on = false }.environmentObject(model)
            }
            .onReceive(NotificationCenter.default.publisher(for: .openModulesMenu)) { _ in open.on = true }
        }
    }

    private func tab(_ m: ModuleManifest) -> some View {
        let sel = model.moduleShown == m.id
        return Button { model.openModule(m.id) } label: {
            HStack(spacing: 6) {
                Image(systemName: m.icon ?? "puzzlepiece").font(.z(size: 12, weight: .medium)).foregroundStyle(sel ? Z.accentText : Z.muted)
                Text(m.name).fixedSize()
                if m.sync != nil { ModuleSyncDot(id: m.id) }   // MOD-09: стан синку
            }
            .font(.z(size: 13, weight: sel ? .semibold : .medium))
            .foregroundStyle(sel ? Z.text : Z.text2)
            .padding(.horizontal, 12).frame(height: 30)
            .background(sel ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(sel ? Z.accent : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(m.name) · модуль\(model.shortcutNumber(module: m.id).map { " · ⌘\($0)" } ?? "")")
        // Скорочення 30.11 (вкладки, A): правий клік по вкладці модуля.
        .contextMenu {
            Button("Налаштування модуля…") { ModuleSettingsRoute.shared.open(m.id, model: model) }
            Button("Сховати вкладку") { model.hideModuleFromMenu(m.id) }
            Divider()
            Button("Перемістити ліворуч") { model.shiftTab(MenuTabs.moduleKey(m.id), by: -1) }
            Button("Перемістити праворуч") { model.shiftTab(MenuTabs.moduleKey(m.id), by: 1) }
        }
        .modifier(TabReorder(key: MenuTabs.moduleKey(m.id)))
    }
}

@MainActor
final class ModulesPopoverState: ObservableObject {
    @Published var query = ""
}

/// Поповер «Модулі ▾» (MOD-10): пошук, «Закріплені у вкладках» з ⌘N, «Нещодавні», «Усі · <група>», шпилька,
/// «Керувати модулями…» і «⌘K — пошук по всьому».
struct ModulesPopover: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var usage = ModuleUsage.shared
    @StateObject private var ui = ModulesPopoverState()
    @FocusState private var focused: Bool
    let close: () -> Void

    var body: some View {
        let entries = model.moduleMenuEntries
        let sections = ModuleMenu.sections(entries, recent: usage.recent, query: ui.query)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.z(size: 12)).foregroundStyle(Z.muted)
                TextField("Знайти модуль…", text: $ui.query).textFieldStyle(.plain).font(.z(size: 13)).focused($focused)
                    .onSubmit { if let id = sections.first?.ids.first { open(id) } }
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: Z.r, style: .continuous))
            .padding(10)
            if ui.query.isEmpty { StaleModuleRow().padding(.horizontal, 10).padding(.bottom, 6) }
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if sections.isEmpty {
                        Text("Нічого не знайшлось").font(.z(size: 12)).foregroundStyle(Z.muted).padding(.horizontal, 10).padding(.vertical, 8)
                    }
                    ForEach(sections) { s in
                        Text(title(s)).font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.faint)
                            .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)
                        ForEach(s.ids, id: \.self) { id in
                            if let e = entries.first(where: { $0.id == id }) { row(e) }
                        }
                    }
                }
                .padding(.horizontal, 6).padding(.bottom, 6)
            }
            .frame(maxHeight: 420)
            Rectangle().fill(Z.hairline).frame(height: 1)
            HStack {
                Button("Керувати модулями…") { close(); SettingsOpener.open(section: .modules) }
                    .buttonStyle(.plain).font(.z(size: 12, weight: .medium)).foregroundStyle(Z.text2)
                Spacer()
                Button { close(); model.openPaletteForModules() } label: {
                    Text("⌘K — пошук по всьому").font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14).frame(height: 36)
        }
        .frame(width: 340)
        .background(Z.popover)
        .onAppear { focused = true; usage.seed(model.tabModules.map(\.id)) }
    }

    private func title(_ s: ModuleMenu.Section) -> String {
        switch s.kind {
        case .pinned: return "Закріплені у вкладках"
        case .recent: return "Нещодавні"
        case .group: return s.title.isEmpty ? "Усі" : "Усі · \(s.title.lowercased())"
        }
    }

    private func open(_ id: String) { close(); model.openModule(id) }

    /// SET-09b (21.11): «ті самі правила в «Модулі ▾»» — перетягування рядків тією ж логікою, що в Налаштування → Загальне → Вкладки і модулі
    /// (`ModuleMenu.drop`): кинув на рядок — стає перед ним, у його зоні (закріплені / ні); понад 3 закріплених — відмова.
    private var reorderLayout: ModuleMenu.Layout {
        let ids = Set(model.tabModules.map(\.id))
        let rows = model.tabOrder.filter { k in MainTab(key: k) != nil || MenuTabs.moduleId(k).map(ids.contains) == true }
        return ModuleMenu.layout(rows: rows, pinned: Set(model.tabModules.map(\.id).filter { model.moduleState($0)?.pinned != false }))
    }

    private func drop(_ providers: [NSItemProvider], on target: String) -> Bool {
        _ = providers.first?.loadObject(ofClass: NSString.self) { obj, _ in
            guard let s = obj as? String, s.hasPrefix("popmod:") else { return }
            let id = String(s.dropFirst(7))
            DispatchQueue.main.async {
                guard id != target else { return }
                let l = reorderLayout
                let key = MenuTabs.moduleKey(id), tkey = MenuTabs.moduleKey(target)
                let pinned = l.above.contains(tkey)
                let zone = pinned ? l.above : l.below
                let slot = zone.firstIndex(of: tkey) ?? zone.count
                switch ModuleMenu.drop(key, slot: slot, pinned: pinned, layout: l, order: model.tabOrder) {
                case .none: break
                case .refused: model.showToast("У вкладках — до \(ModuleMenu.headerMax) модулів; відкріпи інший")
                case .moved(let order, let pin):
                    withMotion(Motion.move) { model.applyTabOrder(order, pin: pin.map { (id, $0) }) }
                }
            }
        }
        return true
    }

    private func row(_ e: ModuleMenu.Entry) -> some View {
        let m = model.tabModules.first { $0.id == e.id }
        let sel = model.moduleShown == e.id
        return HStack(spacing: 8) {
            Button { open(e.id) } label: {
                HStack(spacing: 8) {
                    Image(systemName: m?.icon ?? "puzzlepiece").font(.z(size: 13)).foregroundStyle(sel ? Z.accentText : Z.muted).frame(width: 18)
                    Text(e.name).font(.z(size: 13, weight: sel ? .semibold : .regular)).foregroundStyle(Z.text)
                    if let h = e.hint, !h.isEmpty { Text("· " + h).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1) }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { model.setModulePinned(e.id, !e.pinned) } label: {
                Image(systemName: e.pinned ? "pin.fill" : "pin").font(.z(size: 11)).foregroundStyle(e.pinned ? Z.accentText : Z.faint)
            }
            .buttonStyle(.plain)
            .help(e.pinned ? "Відкріпити" : "Закріпити у вкладках")
            .accessibilityLabel(e.pinned ? "Відкріпити «\(e.name)»" : "Закріпити «\(e.name)» у вкладках")
            Text(e.pinned ? model.shortcutNumber(module: e.id).map { "⌘\($0)" } ?? "" : "").font(Z.mono).foregroundStyle(Z.faint)
                .frame(width: 24, alignment: .trailing)
        }
        .padding(.horizontal, 8).frame(height: 30)
        .background(sel ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onDrag { NSItemProvider(object: "popmod:\(e.id)" as NSString) }
        .onDrop(of: [.text], isTargeted: nil) { drop($0, on: e.id) }
    }
}

/// Згорнуті групи бічної панелі — локально (UserDefaults).
@MainActor
final class SideGroupsState: ObservableObject {
    @Published var collapsed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "sideNavCollapsedGroups") ?? []) {
        didSet { UserDefaults.standard.set(Array(collapsed), forKey: "sideNavCollapsedGroups") }
    }
    func toggle(_ id: String) { if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) } }
}

/// Модулі в бічній панелі (MOD-10a): «▾ Закріплені», далі групи з лічильником, що згортаються; прокрутка лише в цій зоні;
/// унизу «Модуль… ⌘K». Вузька колонка іконок — без заголовків, групи розділені рискою.
struct ModuleNavItems: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var groups = SideGroupsState()
    let compact: Bool

    var body: some View {
        let entries = model.moduleMenuEntries
        if !entries.isEmpty {
            let sections = ModuleMenu.sections(entries, recent: nil)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(sections) { s in
                        if compact {
                            Rectangle().fill(Z.hairline).frame(height: 1).padding(.vertical, 6)
                        } else {
                            header(s)
                        }
                        if compact || !groups.collapsed.contains(s.id) {
                            ForEach(s.ids, id: \.self) { id in
                                if let m = model.tabModules.first(where: { $0.id == id }) { item(m) }
                            }
                        }
                    }
                    Button { model.openPaletteForModules() } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").font(.z(size: 13)).foregroundStyle(Z.muted).frame(width: compact ? nil : 18)
                            if !compact {
                                Text("Модуль…").font(.z(size: 13)).foregroundStyle(Z.muted)
                                Spacer(minLength: 4)
                                Text("⌘K").font(.z(size: 10, design: .monospaced)).foregroundStyle(Z.faint)
                            }
                        }
                        .padding(.leading, compact ? 0 : 30).padding(.trailing, compact ? 0 : 10)
                        .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
                        .frame(height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Знайти модуль · ⌘K")
                    .padding(.top, 4)
                }
            }
            .layoutPriority(1)
        }
    }

    private func header(_ s: ModuleMenu.Section) -> some View {
        let open = !groups.collapsed.contains(s.id)
        let title = s.kind == .pinned ? "Закріплені" : s.title.isEmpty ? "Модулі" : s.title
        return Button { groups.toggle(s.id) } label: {
            HStack(spacing: 6) {
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.z(size: 9, weight: .semibold)).foregroundStyle(Z.faint).frame(width: 10)
                Text(title).font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.muted)
                if s.kind == .group { Text("\(s.ids.count)").font(Z.mono).foregroundStyle(Z.faint) }
                Spacer()
            }
            .padding(.leading, 10).padding(.top, 10).padding(.bottom, 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title), \(open ? "згорнути" : "розгорнути")")
    }

    private func item(_ m: ModuleManifest) -> some View {
        let sel = model.moduleShown == m.id
        let pinned = model.pinnedModuleTabs.contains { $0.id == m.id }
        return Button { model.openModule(m.id) } label: {
            HStack(spacing: 10) {
                if !compact { Text(model.shortcutNumber(module: m.id).map(String.init) ?? "").font(Z.mono).foregroundStyle(Z.faint).frame(width: 14, alignment: .trailing) }
                Image(systemName: m.icon ?? "puzzlepiece").font(.z(size: 14)).foregroundStyle(sel ? Z.accentText : Z.muted).frame(width: 18)
                    // MOD-09 (21.11): стан синку і в бічній панелі; вузька колонка — крапкою в куті іконки.
                    .overlay(alignment: .topTrailing) { if compact, m.sync != nil { SidebarSyncDot(id: m.id, name: m.name).offset(x: 4, y: -2) } }
                if !compact {
                    Text(m.name).font(.z(size: 13, weight: sel ? .semibold : .regular)).foregroundStyle(sel ? Z.text : Z.text2).lineLimit(1)
                    if m.sync != nil { SidebarSyncDot(id: m.id, name: m.name) }
                    Spacer(minLength: 4)
                }
            }
            .padding(.leading, compact ? 0 : 8).padding(.trailing, compact ? 0 : 10)
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
            .frame(height: 36)
            .background(sel ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: Z.r, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Z.r, style: .continuous).strokeBorder(sel ? Z.accent : .clear, lineWidth: 2))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("\(m.name) · модуль\(model.shortcutNumber(module: m.id).map { " · ⌘\($0)" } ?? "")")
        .contextMenu {
            Button(pinned ? "Відкріпити з вкладок" : "Закріпити у вкладках") { model.setModulePinned(m.id, !pinned) }
            Button("Сховати з меню") { model.hideModuleFromMenu(m.id) }
        }
    }
}
