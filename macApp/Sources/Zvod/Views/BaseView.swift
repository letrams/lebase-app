import SwiftUI
import ZvodCore

/// Вкладка «База» (⌘6): зліва дерево / нещодавні / пошук за назвою (⌘P), по центру файл (перегляд або сирий md),
/// справа — де згадується, відкриті хвости, зміни з git і «Запитати агента про цей файл» (або тред файлу).
struct BaseView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var base: BaseModel

    var body: some View {
        GeometryReader { geo in
        HStack(spacing: 0) {
            BaseSidebar(base: base).frame(width: 270)
            Divider()
            center.frame(maxWidth: .infinity)
            if base.threadOpen, let p = base.selected {
                ThreadPanel(file: p) { base.threadOpen = false }
                    .id(p)
                    .resizableThreadPanel(available: geo.size.width, reserve: 270 + 420)
            } else {
                Divider()
                BaseAside(base: base).frame(width: 300)
            }
        }
        }
        .onAppear { base.loadIfNeeded(root: model.lebase.root) }
    }

    // MARK: Файл

    private var center: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let z = base.zone {
                // MAIN-06a: сама зона — замок або список файлів
                PrivateGate(files: base.zoneFiles(z).count, zonePath: z, git: base.zoneGitState(z)) { PrivateZoneList(base: base, zone: z) }
            } else if let p = base.selected, base.text != nil {
                if base.isPrivate {
                    PrivateGate(files: privateCount, zonePath: zoneOf(p), git: zoneOf(p).flatMap(base.zoneGitState)) { fileBody(p) }
                } else {
                    fileBody(p)
                }
            } else if base.index == nil {
                // MAIN-06c · «Читаю базу»
                centerEmpty(icon: nil, title: "Читаю базу…",
                            text: (base.lastFileCount.map { "\(Self.thousands($0)) \(Plural.uk($0, "файл", "файли", "файлів")) · " } ?? "") + "перший раз довше, далі — миттєво")
            } else {
                // MAIN-06c · «Нічого не вибрано»
                centerEmpty(icon: "doc.text", title: "Обери файл зліва", text: "або ⌘⇧F — пошук по назві й тексту")
            }
        }
    }

    private func zoneOf(_ path: String) -> String? { BaseIndex.privatePaths.first { PrivatePaths.contains(path, in: [$0]) } }

    static func thousands(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.groupingSeparator = " "; f.usesGroupingSeparator = true
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    private func centerEmpty(icon: String?, title: String, text: String) -> some View {
        VStack(spacing: 8) {
            if let icon { Image(systemName: icon).font(.z(size: 20)).foregroundStyle(Z.muted).padding(.bottom, 4) }
            else { ProgressView().controlSize(.small).padding(.bottom, 4) }
            Text(title).font(.z(size: 15, weight: .semibold)).foregroundStyle(Z.text)
            Text(text).font(.z(size: 13)).foregroundStyle(Z.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func fileBody(_ p: String) -> some View {
        VStack(spacing: 0) {
        // MAIN-02k (2): відкрили з треда — «‹ до треда «…»» і «Показати у Finder» над файлом.
        ThreadReturnStrip(path: p)
        AgentWritingNote(agent: model.agent, path: p)
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if base.isPrivate {
                    Label("Приватне: видно лише тобі, не індексується і не йде агенту", systemImage: "lock")
                        .font(.z(size: 12)).foregroundStyle(Z.muted)
                    PrivateValuesList(text: base.text ?? "")
                }
                if base.raw {
                    Text(base.text ?? "").font(.z(size: 12, design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if let d = base.doc {
                    MarkdownView(doc: d, base: model.lebase.root.appendingPathComponent(p).deletingLastPathComponent(), chips: true)
                }
            }
            .padding(EdgeInsets(top: 24, leading: 32, bottom: 32, trailing: 32))
            .frame(maxWidth: base.raw ? .infinity : 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(p)
        }
    }

    /// Скільки приватних файлів (для замка).
    private var privateCount: Int { base.index?.files.filter(\.isPrivate).count ?? 0 }

    private var header: some View {
        HStack(spacing: 10) {
            if let z = base.zone {
                (Text("База → " + z.replacingOccurrences(of: "/", with: " / ")).bold() + Text(" · приватне").foregroundColor(.secondary))
                    .font(.z(size: 13)).lineLimit(1)
            } else if let p = base.selected {
                let dir = (p as NSString).deletingLastPathComponent
                (Text("lebase / " + (dir.isEmpty ? "" : dir.replacingOccurrences(of: "/", with: " / ") + " / ")).foregroundColor(.secondary)
                 + Text((p as NSString).lastPathComponent).bold())
                    .font(.z(size: 13)).lineLimit(1).truncationMode(.head)
            }
            Spacer()
            HStack(spacing: 2) {
                modeButton("Перегляд", raw: false)
                modeButton("Markdown", raw: true)
            }
            .padding(2)
            .background(Z.line.opacity(0.5), in: RoundedRectangle(cornerRadius: 7))
            Button("У редакторі") {
                if let p = base.selected { LinkRouter.openInEditor(model.lebase.root.appendingPathComponent(p)) }
            }
            .controlSize(.small)
            .disabled(base.zone != nil || base.selected == nil || (base.isPrivate && !PrivateZone.shared.isUnlocked))
            Button {
                if let p = base.selected { NSWorkspace.shared.activateFileViewerSelecting([model.lebase.root.appendingPathComponent(p)]) }
            } label: { Image(systemName: "folder") }
            .controlSize(.small).help("Показати у Finder")
            .disabled(base.zone != nil || base.selected == nil)
        }
        .padding(.horizontal, 24).frame(height: 48)
    }

    private func modeButton(_ title: String, raw: Bool) -> some View {
        Button { base.raw = raw } label: {
            Text(title).font(.z(size: 12, weight: base.raw == raw ? .semibold : .regular))
                .padding(.horizontal, 10).frame(height: 24)
                .background(base.raw == raw ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 5))
                .shadow(color: base.raw == raw ? .black.opacity(0.12) : .clear, radius: 1, y: 1)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Ліва колонка

struct BaseSidebar: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var base: BaseModel
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.z(size: 12)).foregroundStyle(Z.muted)
                TextField("Шукати в базі…", text: $base.nameQuery)
                    .textFieldStyle(.plain).font(.z(size: 13))
                    .focused($nameFocused)
                    .onSubmit { if let f = base.index?.matching(base.nameQuery).first { base.open(f.path) } }
                Text("⌘P").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .background(Z.surface, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.line))
            .onChange(of: base.focusNameTick) { _, _ in nameFocused = true }

            HStack(spacing: 4) {
                toggle("Дерево", .tree)
                toggle("Нещодавні", .recent)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if !base.nameQuery.trimmed.isEmpty {
                        let found = base.index?.matching(base.nameQuery) ?? []
                        if found.isEmpty, base.index != nil {
                            // MAIN-06c · «Пошук: назва — нічого»
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Немає файлів з такою назвою").font(.z(size: 12)).foregroundStyle(Z.muted)
                                Text("Немає файлів «\(base.nameQuery.trimmed)»").font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.text)
                                    .padding(.top, 8)
                                Text("Шукаю в назвах. Спробуй шукати в тексті.").font(.z(size: 12)).foregroundStyle(Z.muted)
                                    .fixedSize(horizontal: false, vertical: true)
                                Button("Шукати в тексті") {
                                    base.searchQuery = base.nameQuery.trimmed
                                    base.showSearch()
                                }
                                .buttonStyle(PillButtonStyle()).padding(.top, 2)
                            }
                            .padding(8)
                        }
                        ForEach(found, id: \.path) { f in fileRow(f.path, subtitle: (f.path as NSString).deletingLastPathComponent, isPrivate: f.isPrivate) }
                    } else if base.sidebar == .recent {
                        // MAIN-06d: шлях і коротка давність праворуч
                        ForEach(base.index?.recent() ?? [], id: \.path) { f in recentRow(f) }
                    } else {
                        ForEach(flat(base.index?.nodes ?? [], depth: 0), id: \.node.path) { e in treeRow(e.node, depth: e.depth) }
                    }
                }
            }

            if let idx = base.index {
                Text("\(model.lebase.root.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) · \(idx.publicCount) md · repo* приховані")
                    .font(.z(size: 11)).foregroundStyle(Z.muted).padding(.horizontal, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(EdgeInsets(top: 14, leading: 10, bottom: 14, trailing: 10))
        .background(Color.primary.opacity(0.025))
    }

    private func toggle(_ title: String, _ s: BaseModel.Sidebar) -> some View {
        Button { base.sidebar = s; base.nameQuery = "" } label: {
            Text(title).font(.z(size: 12)).frame(maxWidth: .infinity).frame(height: 26)
                .foregroundStyle(base.sidebar == s ? Z.window : .primary)
                .background(base.sidebar == s ? Color.primary : Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private struct Entry { let node: BaseNode; let depth: Int }

    private func flat(_ nodes: [BaseNode], depth: Int) -> [Entry] {
        nodes.flatMap { n -> [Entry] in
            [Entry(node: n, depth: depth)] + (n.isDir && base.expanded.contains(n.path) ? flat(n.children, depth: depth + 1) : [])
        }
    }

    private func treeRow(_ n: BaseNode, depth: Int) -> some View {
        let sel = !n.isDir && base.selected == n.path
        return Button {
            if n.isDir && BaseIndex.isPrivateRoot(n.path) {
                // MAIN-06a: клік на папку з замком → зона в центрі і системний запит Touch ID
                base.openZone(n.path)
            } else if n.isDir {
                if base.expanded.contains(n.path) { base.expanded.remove(n.path) } else { base.expanded.insert(n.path) }
            } else {
                base.open(n.path)
            }
        } label: {
            HStack(spacing: 6) {
                Text(n.isDir ? (base.expanded.contains(n.path) ? "▾" : "▸") : "").font(.z(size: 10)).foregroundStyle(Z.muted).frame(width: 10)
                Image(systemName: n.isDir ? "folder" : "doc.text").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 14)
                Text(n.name).font(.z(size: 13, weight: sel ? .semibold : .regular)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                if BaseIndex.isPrivateRoot(n.path) {
                    HStack(spacing: 3) {
                        Image(systemName: "lock").font(.z(size: 10))
                        Text("приватне").font(.z(size: 11))
                    }
                    .foregroundStyle(Z.muted)
                } else if n.isPrivate && n.isDir {
                    Image(systemName: "lock").font(.z(size: 10)).foregroundStyle(Z.muted).help("приватне")
                } else if n.isDir {
                    Text("\(n.mdCount)").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
                }
            }
            .foregroundStyle(sel ? Z.accent : .primary)
            .padding(.leading, 8 + CGFloat(depth) * 16).padding(.trailing, 8).frame(height: 28)
            .background(sel ? Z.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func fileRow(_ path: String, subtitle: String, isPrivate: Bool) -> some View {
        let sel = base.selected == path
        return Button { base.open(path) } label: {
            HStack(spacing: 6) {
                Image(systemName: "doc.text").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 14)
                VStack(alignment: .leading, spacing: 1) {
                    Text((path as NSString).lastPathComponent).font(.z(size: 13, weight: sel ? .semibold : .regular)).lineLimit(1).truncationMode(.middle)
                    if !subtitle.isEmpty { Text(subtitle).font(.z(size: 11)).foregroundStyle(Z.muted).lineLimit(1) }
                }
                Spacer(minLength: 4)
                if isPrivate { Image(systemName: "lock").font(.z(size: 10)).foregroundStyle(Z.muted) }
            }
            .foregroundStyle(sel ? Z.accent : .primary)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(sel ? Z.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func recentRow(_ f: BaseFile) -> some View {
        let sel = base.selected == f.path
        return Button { base.open(f.path) } label: {
            HStack(spacing: 6) {
                Text(f.path).font(.z(size: 13, weight: sel ? .semibold : .regular)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 6)
                Text(ShortAge.label(f.modified)).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
            }
            .foregroundStyle(sel ? Z.accent : .primary)
            .padding(.horizontal, 8).frame(height: 28)
            .background(sel ? Z.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func relative(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.unitsStyle = .short
        return f.localizedString(for: d, relativeTo: Date())
    }
}

// MARK: - Права колонка

struct BaseAside: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var base: BaseModel

    private var openTails: [TaskItem] {
        guard let p = base.selected, !base.isPrivate, let doc = model.tasks, p != "tasks.md" else { return [] }
        return doc.sections.flatMap(\.items).filter {
            $0.isOpen && BaseLinks.mentions($0.text, from: "tasks.md", target: p, aliases: base.aliases)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    mentionsSection
                    tailsSection
                    changesSection
                }
                .padding(.bottom, 12)
            }
            askCard
        }
        .padding(EdgeInsets(top: 6, leading: 18, bottom: 16, trailing: 18))
    }

    private func heading(_ t: String, _ n: Int? = nil) -> some View {
        Text(t.uppercased() + (n.map { " · \($0)" } ?? ""))
            .font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.muted)
            .padding(.top, 14).padding(.bottom, 4)
    }

    @ViewBuilder private var mentionsSection: some View {
        if base.isPrivate {
            heading("Згадується в")
            Text("приватне — не індексується").font(.z(size: 12)).foregroundStyle(Z.muted)
        } else if let ms = base.mentions {
            heading("Згадується в", ms.count)
            if ms.isEmpty { Text("ніде").font(.z(size: 12)).foregroundStyle(Z.muted) }
            ForEach(base.allMentions ? ms : Array(ms.prefix(3))) { m in
                row(title: m.title, meta: m.meta) { base.open(m.path) }
            }
            if ms.count > 3 {
                LinkButton(title: base.allMentions ? "згорнути" : "ще \(ms.count - 3)") { base.allMentions.toggle() }.padding(.vertical, 6)
            }
        } else {
            heading("Згадується в")
            ProgressView().controlSize(.small).padding(.vertical, 6)
        }
    }

    @ViewBuilder private var tailsSection: some View {
        let items = openTails
        if !items.isEmpty {
            heading("Відкриті хвости", items.count)
            ForEach(items) { it in
                row(title: it.displayBody, meta: [it.project.map(model.sphereTitle), it.parts.source].compactMap { $0 }.joined(separator: " · ")) {
                    model.openThread(for: it)
                }
            }
        }
    }

    @ViewBuilder private var changesSection: some View {
        heading("Зміни")
        if base.fileLog.isEmpty {
            Text(base.isPrivate ? "не в git" : "немає версій").font(.z(size: 12)).foregroundStyle(Z.muted)
        }
        // MAIN-06d: «3e81c0a агент: номер договору   14:03»
        // MAIN-06d / MAIN-06f (21.11): без хешів — що змінилось, хто; час праворуч; клік — вікно різниці версії файлу,
        // «⋯» — «Показати різницю» / «Відкотити версію…» (відкат саме цього файлу, з підтвердженням).
        ForEach(base.fileLog) { c in
            HStack(alignment: .center, spacing: 8) {
                Button { if let p = base.selected { FileVersionWindow.show(c, path: p) } } label: {
                    HStack(alignment: .center, spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(c.subject).font(.z(size: 13)).foregroundStyle(Z.text).lineLimit(2)
                            Text(Self.originLabel(c.origin)).font(.z(size: 11)).foregroundStyle(Z.faint)
                        }
                        Spacer(minLength: 4)
                        Text(ShortAge.commitLabel(c.date)).font(.z(size: 12)).foregroundStyle(Z.faint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help("Показати, що змінилось у цій версії")
                Menu {
                    Button("Показати різницю") { if let p = base.selected { FileVersionWindow.show(c, path: p) } }
                    Button("Відкотити версію…") { if let p = base.selected { FileVersionWindow.show(c, path: p, confirmRevert: true) } }
                } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .foregroundStyle(Z.muted).accessibilityLabel("Дії з версією")
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
        }
        LinkButton(title: "Уся історія файлу") { HistoryController.show() }.padding(.top, 4)
    }

    static func originLabel(_ o: GitCommit.Origin) -> String {
        switch o { case .me: "ти"; case .agent: "агент"; case .schedule: "Збір"; case .otherMac: "інший Mac" }
    }

    private func row(title: String, meta: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.z(size: 13)).lineLimit(2).multilineTextAlignment(.leading)
                if !meta.isEmpty { Text(meta).font(.z(size: 11)).foregroundStyle(Z.muted).lineLimit(1) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 7)
            .overlay(alignment: .bottom) { Divider() }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Запитати агента

    private var presets: [(String, String)] {
        let p = base.selected ?? ""
        if p.hasPrefix("people/") {
            return [("Підготуй 1:1", "Підготуй тези на найближчий 1:1 з цією людиною: що змінилось, відкриті питання й домовленості, що спитати."),
                    ("Що нового за тиждень", "Що нового про цю людину за останній тиждень: міти, хвости, переписки в базі?"),
                    ("Онови «Останнє»", "Онови розділ «Останнє» в цьому файлі за свіжими мітами й хвостами; що змінив — коротко.")]
        }
        if p.hasPrefix("meetings/") {
            return [("Що вирішили", "Що вирішили на цьому міті і що з того вже зроблено (хвости, Jira)?"),
                    ("Action items", "Які action items з цього міту ще відкриті і в кого?")]
        }
        if p.hasPrefix("projects/") {
            return [("Що горить", "Що зараз горить у цьому проєкті: дедлайни, блокери, хто чекає?"),
                    ("Що застаріло", "Що в цьому файлі застаріло порівняно з мітами й хвостами? Не правь, лише список.")]
        }
        return [("Підсумуй", "Підсумуй цей файл у 3–5 пунктах."),
                ("Що застаріло", "Що в цьому файлі застаріло порівняно з мітами й хвостами? Не правь, лише список.")]
    }

    private var askCard: some View {
        let thread = base.selected.flatMap(model.fileThread)
        let busy = [.running, .queued].contains(model.threadState(thread))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Запитати агента про цей файл").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.accent)
                Spacer()
                if let t = thread {
                    LinkButton(title: busy ? "працює…" : "тред · \(t.messages.count)") { base.threadOpen = true }
                }
            }
            if base.isPrivate {
                Text("Приватне — агенту не йде.").font(.z(size: 12)).foregroundStyle(Z.muted)
            } else {
                // MAIN-06: чипи-пресети під тип файлу («Підготуй 1:1», «Що нового за тиждень»…) — одразу в тред файлу.
                FlowRow {
                    ForEach(presets, id: \.0) { p in
                        Button { send(p.1) } label: { ComposerChip(icon: "sparkles", title: p.0) }
                            .buttonStyle(.plain).disabled(busy || !model.agent.isAvailable)
                    }
                }
                AgentComposer(state: base.askComposer,
                              placeholder: "Спитати про цей файл…",   // MAIN-06
                              showProject: false, showChips: false,
                              busy: busy) { text, _ in send(text) }
                Text("Відкриє тред з файлом у контексті; зміни — через автосинк")
                    .font(.z(size: 11)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(busy || !model.agent.isAvailable)
        .padding(12)
        .background(Z.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.accent.opacity(0.25)))
    }

    private func send(_ text: String) {
        guard let p = base.selected, !text.trimmed.isEmpty else { return }
        model.sendToFileThread(text, path: p)
        base.askDraft = ""
    }
}

// MARK: - Пошук по тексту (⌘⇧F)

struct BaseSearchOverlay: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var base: BaseModel
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.28).ignoresSafeArea().onTapGesture { close() }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Z.muted)
                    TextField("Пошук по тексту бази", text: $base.searchQuery)
                        .textFieldStyle(.plain).font(.z(size: 18))
                        .focused($focused)
                        .onSubmit { if let h = base.visibleHits.first { openHit(h) } }
                    if base.searching { ProgressView().controlSize(.small) }
                    Text("⌘⇧F").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
                Divider()
                if !base.hits.isEmpty {
                    FlowRow {
                        Chip(title: "Усе", count: base.hits.count, selected: base.searchGroup == nil) { base.searchGroup = nil }
                        ForEach(base.hitGroups, id: \.name) { g in
                            Chip(title: g.name, count: g.count, selected: base.searchGroup == g.name) { base.searchGroup = g.name }
                        }
                    }
                    .padding(EdgeInsets(top: 10, leading: 18, bottom: 0, trailing: 18))
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        if base.searchQuery.trimmed.count >= 2, !base.searching, base.hits.isEmpty {
                            // MAIN-06c · «Пошук: текст — нічого»: пошук не бачить приватне ніколи, і відкритим (base.md).
                            VStack(alignment: .leading, spacing: 6) {
                                Text("0 збігів у тексті").font(.z(size: 12)).foregroundStyle(Z.muted)
                                Text("Нічого не знайшлось у тексті").font(.z(size: 15, weight: .semibold)).foregroundStyle(Z.text).padding(.top, 6)
                                Text("Приватну зону пошук не бачить.").font(.z(size: 13)).foregroundStyle(Z.muted)
                                if let z = BaseIndex.privatePaths.first, base.index?.files.contains(where: \.isPrivate) == true {
                                    LinkButton(title: "Відкрити приватну зону") { close(); model.openBase(z) }
                                }
                            }
                        }
                        ForEach(base.visibleHits) { h in hitRow(h) }
                    }
                    .padding(EdgeInsets(top: 12, leading: 18, bottom: 4, trailing: 18))
                }
                .frame(maxHeight: 420)
                if base.searchQuery.trimmed.count >= 2 { askAgent.padding(EdgeInsets(top: 4, leading: 18, bottom: 16, trailing: 18)) }
            }
            .frame(width: 680)
            .background(Z.window, in: RoundedRectangle(cornerRadius: 14))
            .shadow(color: .black.opacity(0.3), radius: 30, y: 12)
            .padding(.top, 60)
        }
        .onAppear { focused = true }
        .onExitCommand { close() }
        .background(
            Button("") { close() }.keyboardShortcut(.cancelAction).opacity(0)
        )
    }

    private func hitRow(_ h: BaseSearchHit) -> some View {
        Button { openHit(h) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(h.path).font(.z(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    Text(":\(h.line)").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
                }
                Text(highlighted(h.snippet)).font(.z(size: 13)).foregroundStyle(Z.muted).lineLimit(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12).padding(.vertical, 10)
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.line))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func highlighted(_ s: String) -> AttributedString {
        var a = AttributedString(s)
        let q = base.searchQuery.trimmed
        var from = s.startIndex
        while let r = s.range(of: q, options: [.caseInsensitive, .diacriticInsensitive], range: from..<s.endIndex) {
            let lo = a.characters.index(a.startIndex, offsetBy: s.distance(from: s.startIndex, to: r.lowerBound))
            let hi = a.characters.index(lo, offsetBy: s.distance(from: r.lowerBound, to: r.upperBound))
            a[lo..<hi].backgroundColor = Color.yellow.opacity(0.45)
            a[lo..<hi].foregroundColor = .primary
            from = r.upperBound
        }
        return a
    }

    private var askAgent: some View {
        Button(action: askAgentRun) {
            HStack(spacing: 10) {
                Text("Не те? Спитати агента: «\(base.searchQuery.trimmed)»").font(.z(size: 13)).lineLimit(1)
                Spacer()
                Text("⌘↵").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(Z.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Z.accent.opacity(0.25)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!model.agent.isAvailable)
    }

    private func askAgentRun() {
        let q = base.searchQuery.trimmed
        guard !q.isEmpty else { return }
        model.runCustom(AppPrompts.searchBase(q), from: .base)
        close()
        model.showToast("Спитав агента — відповідь у вкладці «Агент»")
    }

    private func openHit(_ h: BaseSearchHit) {
        if h.path.hasPrefix(".lebase/threads/") {
            model.openThread(id: ((h.path as NSString).lastPathComponent as NSString).deletingPathExtension)
        } else {
            model.openBase(h.path)
        }
        close()
    }

    private func close() { base.searchShown = false }
}
