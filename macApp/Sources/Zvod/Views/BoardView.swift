import SwiftUI
import ZvodCore

@MainActor
final class BoardUIState: ObservableObject {
    /// Показати причину «Не вдалося оновити».
    @Published var why = false
    /// Пошук у списку дошок (більше 5).
    @Published var pickerQuery = ""
    @Published var pickerOpen = false
}

// MAIN-03, MAIN-03a, MAIN-03b, MAIN-03c
struct BoardView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var board: BoardModel
    @StateObject private var ui = BoardUIState()

    /// Дошки з налаштувань Jira; фокус сфери (⌘⇧S) — лише її дошки.
    private var boards: [JiraBoard] {
        let all = board.boards
        let focused = all.filter { $0.project.normalized == model.focusProject.normalized }
        return model.onlyFocus && !focused.isEmpty ? focused : all
    }

    private var selected: JiraBoard? { boards.first { $0.id == board.selectedId } ?? boards.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let sel = selected {
                    // ST-03b (1): перший знімок дошки після пояснення — один рядок, один раз.
                    if let d = board.data[sel.id], FirstRun.showsFirstDataHint(model.firstRun, section: "board", hasData: !d.inWork.isEmpty) {
                        FirstDataHintLine(section: "board", text: "На дошці \(d.inWork.count) \(Plural.uk(d.inWork.count, "задача", "задачі", "задач")) в роботі. Групи — за статусом чи людьми; клік — задача в Jira.")
                    }
                    if let e = board.siteErrors[sel.site], e == .unauthorized { tokenBanner(sel) }
                    header(sel)
                    statusLine(sel)
                    if let d = board.data[sel.id] {
                        if let e = board.loadErrors[sel.id] { parseErrorBanner(e, d, sel) }
                        filters(d)
                        list(d, sel)
                    } else if board.missing.contains(sel.id) {
                        EmptyStateView(title: "Ще немає знімка дошки", text: "Lebase забере задачі з Jira сама — або онови зараз.",
                                       button: refreshing(sel) ? "Оновлюю…" : "Оновити зараз") { board.refresh(sel) }
                            .disabled(refreshing(sel) || !board.hasToken(sel.site))
                    } else if let e = board.loadErrors[sel.id] {
                        EmptyStateView(title: "Борда не завантажена", text: e,
                                       button: refreshing(sel) ? "Оновлюю…" : "Оновити зараз") { board.refresh(sel) }
                            .disabled(refreshing(sel))
                    } else {
                        Text("Читаю знімок…").font(.z(size: 13)).foregroundStyle(Z.muted)
                    }
                } else {
                    noBoards
                }
            }
            .padding(EdgeInsets(top: 20, leading: 28, bottom: 28, trailing: 28))
        }
        .onAppear {
            board.loadIfNeeded()
            if model.onlyFocus, let f = boards.first { board.selectedId = f.id }
            board.refreshOnOpenIfStale()
        }
        .onChange(of: model.onlyFocus) { _, on in if on, let f = boards.first { board.selectedId = f.id } }
    }

    // MAIN-03c (1): немає дошок — «Підключити Jira» (немає входу) або «Вибрати дошки…» (вхід є, дошок немає).
    // ST-03a (21.11): порожня Борда — пояснення розділу (`SectionIntro.board`) з живим станом Jira, як Хвости / Агент / Міти.
    private var noBoards: some View {
        let connected = board.isConnected
        return IntroEmptyState(intro: .board, icon: "square.grid.3x3", sources: [
            connected ? .init(state: .ok, text: "Jira підключено — вибери дошки, і задачі зʼявляться тут за статусами")
                      : .init(state: .idle, text: "Jira — вбудоване джерело: сайт, пошта й токен", action: "Підключити", run: { JiraSourceRoute.open(boards: false) }),
            .init(state: .idle, text: "свій трекер — через джерело", action: "Джерела", run: { SettingsOpener.open(section: .sources) }),
        ], examples: [
            ("WEB-214 · Кеш каталогу", "In Progress · Андрій"),
            ("WEB-198 · Звіт по замовленнях", "Review · без виконавця"),
        ]) {
            // ST-03d: «Вибрати дошки…» або «Підключити Jira» + «Свій трекер…».
            Button(connected ? "Вибрати дошки…" : "Підключити Jira") { JiraSourceRoute.open(boards: connected) }
                .buttonStyle(PillButtonStyle(primary: true))
            if !connected { Button("Свій трекер…") { SettingsOpener.open(section: .sources) }.buttonStyle(PillButtonStyle()) }
        }
        .frame(maxWidth: .infinity).padding(.top, 40)
    }

    // MAIN-03c (3): токен не приймається — банер над дошкою, дошка з останнього знімка не ховається.
    private func tokenBanner(_ b: JiraBoard) -> some View {
        HStack(spacing: 10) {
            Circle().fill(Z.red).frame(width: 7, height: 7)
            Text("Jira не приймає токен" + (board.data[b.id]?.fetchedAt.map { " — показую знімок \(snapshotLabel($0))" } ?? ""))
                .font(.z(size: 13)).foregroundStyle(Z.text)
            Spacer(minLength: 8)
            Button("Увійти") { JiraSourceRoute.open(boards: false) }.buttonStyle(PillButtonStyle(primary: true))
        }
        .padding(12)
        .background(Z.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.red.opacity(0.3)))
    }

    private func snapshotLabel(_ f: Date) -> String {
        Calendar.local.isDateInToday(f) ? DateFormats.HHmm.string(from: f) : "\(DateFormats.ddMM.string(from: f)) \(DateFormats.HHmm.string(from: f))"
    }

    // MAIN-03b / MAIN-03c (4): рядок під назвою — «знімок 10:40» / «оновлюю…» / «немає мережі · знімок 09:12» / помилка.
    @ViewBuilder private func statusLine(_ b: JiraBoard) -> some View {
        let snap = board.data[b.id]?.fetchedAt.map { "знімок " + snapshotLabel($0) }
        if refreshing(b) {
            Text("оновлюю…").font(.z(size: 12)).foregroundStyle(Z.muted)
        } else if board.siteErrors[b.site] == .offline || !model.network.isOnline {
            Text(["немає мережі", snap].compactMap { $0 }.joined(separator: " · ")).font(.z(size: 12)).foregroundStyle(Z.muted)
        } else if let r = board.refreshResults[b.id], let err = r.error, err != .unauthorized {
            HStack(spacing: 4) {
                Text("Не вдалося оновити о \(DateFormats.HHmm.string(from: r.at))" + (snap.map { " — показую \($0)" } ?? "") + " ·")
                    .foregroundStyle(Z.yellow)
                LinkButton(title: "чому") { ui.why.toggle() }
            }
            .font(.z(size: 12))
            if ui.why { Text(err.text).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).textSelection(.enabled) }
        } else if let snap {
            Text(snap).font(.z(size: 12)).foregroundStyle(Z.muted)
        }
    }

    // MAIN-03a: свіжий знімок не розібрався — банер над попереднім знімком.
    private func parseErrorBanner(_ e: String, _ d: JiraBoardData, _ b: JiraBoard) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle().fill(Z.red).frame(width: 7, height: 7).padding(.top, 5)
            Text("Не вдалося прочитати свіжий знімок дошки \(b.title) (\(e)). Показую попередній"
                 + (d.fetchedAt.map { " — від \(DateFormats.ddMM.string(from: $0))" } ?? "") + ".")
                .font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(refreshing(b) ? "Оновлюю…" : "Оновити ще раз") { board.refresh(b) }
                .buttonStyle(PillButtonStyle()).disabled(refreshing(b))
            // MAIN-03a «лог»: сирий знімок, що не розібрався, — у Finder.
            LinkButton(title: "лог") { NSWorkspace.shared.activateFileViewerSelecting([b.dumpURL(lebase: model.lebase.root)]) }.fixedSize()
                .help("Показати файл знімка у Finder")
        }
        .padding(12)
        .background(Z.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.red.opacity(0.3)))
    }

    private func refreshing(_ b: JiraBoard) -> Bool { board.refreshing.contains(b.id) }

    /// Що відфільтровано — для порожнього стану «Нічого за фільтром» (ST-03 називає фільтр).
    private var filterDescription: String {
        var parts: [String] = []
        if let s = board.statusFilter { parts.append("у статусі \(s)") }
        if let a = board.assigneeFilter { parts.append(a == "без виконавця" ? "без виконавця" : "у \(a)") }
        let q = board.search.trimmed
        if !q.isEmpty { parts.append("за «\(q)»") }
        return "Немає задач " + parts.joined(separator: " ") + "."
    }

    private var hasFilters: Bool { board.statusFilter != nil || board.assigneeFilter != nil || !board.search.trimmed.isEmpty }

    /// «Борда» + вибір дошки: одна — лише назва; до 5 — перемикач; більше — «Назва ▾» зі списком (MAIN-03c).
    private func header(_ b: JiraBoard) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text("Борда").font(.z(size: 26, weight: .bold))
            if boards.count == 1 {
                Text(b.title + (board.data[b.id].map { " · у роботі \($0.inWork.count)" } ?? "")).font(.z(size: 15)).foregroundStyle(Z.muted)
            } else if boards.count <= 5 {
                SSegmented(options: boards.map { ($0.id, $0.title) }, selection: Binding(get: { b.id }, set: { board.selectedId = $0 }))
            } else {
                Button { ui.pickerOpen.toggle() } label: {
                    HStack(spacing: 6) { Text(b.title).font(.z(size: 14, weight: .semibold)); Image(systemName: "chevron.down").font(.z(size: 10)) }
                }
                .buttonStyle(PillButtonStyle())
                .popover(isPresented: $ui.pickerOpen, arrowEdge: .bottom) { picker.frame(width: 320) }
            }
            Spacer()
            Button(refreshing(b) ? "Оновлюю…" : "Оновити") { board.refresh(b) }
                .buttonStyle(PillButtonStyle())
                .disabled(refreshing(b) || !board.hasToken(b.site))
                .help("Забрати задачі з Jira зараз — Lebase робить це сама, повз чергу агента")
        }
    }

    /// Більше 5 дошок: пошук, «Останні», далі групи за сферою, внизу «Налаштувати дошки…».
    private var picker: some View {
        let q = ui.pickerQuery.trimmed.lowercased()
        let match = boards.filter { q.isEmpty || $0.title.lowercased().contains(q) }
        let recent = q.isEmpty ? board.recent.compactMap { id in match.first { $0.id == id } } : []
        let bySphere = Dictionary(grouping: match.filter { b in !recent.contains { $0.id == b.id } }, by: { $0.project.normalized.code })
        return VStack(alignment: .leading, spacing: 6) {
            TextField("Знайти дошку…", text: $ui.pickerQuery).textFieldStyle(ZFieldStyle())
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    if !recent.isEmpty { pickerSection("Останні", recent) }
                    ForEach(bySphere.keys.sorted(), id: \.self) { k in
                        pickerSection(model.sphereTitle(ProjectCode(k)), bySphere[k] ?? [])
                    }
                }
            }
            .frame(maxHeight: 340)
            Rectangle().fill(Z.hairline).frame(height: 1)
            LinkButton(title: "Налаштувати дошки…") { ui.pickerOpen = false; JiraSourceRoute.open(boards: true) }
        }
        .padding(12)
    }

    private func pickerSection(_ title: String, _ list: [JiraBoard]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased()).font(.z(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint).padding(.top, 6)
            ForEach(list) { b in
                Button {
                    board.selectedId = b.id; ui.pickerOpen = false; ui.pickerQuery = ""
                } label: {
                    HStack(spacing: 8) {
                        Text(b.id == selected?.id ? "✓" : "").frame(width: 12).foregroundStyle(Z.accentText)
                        Text(b.title).font(.z(size: 13))
                        Spacer()
                        Text(model.sphereTitle(b.project)).font(.z(size: 11)).foregroundStyle(Z.muted)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).padding(.vertical, 4)
            }
        }
    }

    private func filters(_ d: JiraBoardData) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !board.statusesOff { FlowRow {
                Chip(title: "Усі статуси", count: d.inWork.count, selected: board.statusFilter == nil) { board.statusFilter = nil }
                ForEach(d.statuses, id: \.name) { s in
                    Chip(title: s.name, count: s.count, selected: board.statusFilter == s.name) {
                        board.statusFilter = board.statusFilter == s.name ? nil : s.name
                    }
                }
            } }
            HStack(alignment: .top) {
            FlowRow {
                Chip(title: "Усі", selected: board.assigneeFilter == nil) { board.assigneeFilter = nil }
                ForEach(d.assignees, id: \.name) { a in
                    Chip(title: a.name, count: a.count, selected: board.assigneeFilter == a.name) {
                        board.assigneeFilter = board.assigneeFilter == a.name ? nil : a.name
                    }
                }
            }
            Spacer(minLength: 12)
            TextField("ключ або текст", text: $board.search).textFieldStyle(ZFieldStyle()).frame(width: 180)
            if !board.statusesOff { SSwitch("по людях", isOn: $board.byPerson).fixedSize() }
            }
        }
    }

    private func list(_ d: JiraBoardData, _ sel: JiraBoard) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if board.groups.isEmpty {
                // ST-03: «Нічого за фільтром» — називає, що відфільтровано; без фільтрів — усе в прихованих статусах.
                if hasFilters {
                    EmptyStateView(title: "Нічого за фільтром", text: filterDescription, button: "Скинути фільтри",
                                   escape: model.openThread == nil) { board.resetFilters() }
                        .padding(.top, 8)
                } else {
                    EmptyStateView(title: "Нічого за фільтром",
                                   text: board.hiddenStatuses(sel).isEmpty ? "Немає відкритих задач." : "Немає задач у роботі: приховано \(board.hiddenStatuses(sel).joined(separator: ", ")) і закриті.")
                        .padding(.top, 8)
                }
            }
            ForEach(board.groups, id: \.title) { g in
                // Макет «Борда команди»: у групі людини — підсумок статусів бейджами, перші 3 задачі і «ще N».
                let open = board.expanded.contains(g.title) || board.assigneeFilter != nil || !board.search.trimmed.isEmpty
                let limit = 3
                HStack(spacing: 8) {
                    Text(g.title).font(.z(size: 14, weight: .semibold))
                    Text("\(g.items.count)").font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.muted)
                    Spacer()
                    if board.byPerson && !board.statusesOff {
                        let counts = Dictionary(grouping: g.items, by: \.status).map { ($0.key, $0.value.count) }.sorted { $0.1 > $1.1 }
                        ForEach(counts.prefix(4), id: \.0) { st, n in Badge(text: "\(st) \(n)", tint: statusTint(st)) }
                    }
                }
                .padding(.top, 18).padding(.bottom, 4)
                ForEach(open ? g.items : Array(g.items.prefix(limit))) { issue in
                    row(issue)
                    Divider()
                }
                if g.items.count > limit {
                    LinkButton(title: open ? "згорнути" : "ще \(g.items.count - limit)") {
                        if board.expanded.contains(g.title) { board.expanded.remove(g.title) } else { board.expanded.insert(g.title) }
                    }
                    .padding(.vertical, 8)
                }
            }
        }
    }

    private func row(_ i: JiraIssue) -> some View {
        Button {
            if let u = URL(string: i.url), u.scheme?.lowercased() == "https" { NSWorkspace.shared.open(u) }   // лише https
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Text(i.key).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.accent).frame(width: 84, alignment: .leading).padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    Text(i.summary).font(.z(size: 13)).lineLimit(2)
                    HStack(spacing: 8) {
                        if i.type != "Task" && !i.type.isEmpty { Text(i.type) }
                        if !i.parentSummary.isEmpty { Text(i.parentSummary.trimmed).lineLimit(1) }
                        if !i.priority.isEmpty && i.priority != "Medium" { Text(i.priority) }
                        if !i.due.isEmpty { Text("до \(shortDate(i.due))") }
                        // «Історія переходів» (21.11): скільки днів у нинішньому статусі; тиждень і довше — жовтим.
                        if let d = i.daysInStatus(), !i.isDone {
                            Text(d == 0 ? "у статусі з сьогодні" : "\(d) дн у статусі").foregroundStyle(d >= 7 ? Z.yellow : Z.muted)
                        }
                    }
                    .font(.z(size: 11)).foregroundStyle(Z.muted)
                }
                Spacer()
                if board.statusesOff {
                    EmptyView()
                } else if board.byPerson {
                    Badge(text: i.status, tint: statusTint(i.status))
                } else {
                    Text(i.assigneeLabel).font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                Text(shortDate(i.updated)).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).frame(width: 40, alignment: .trailing).padding(.top, 3)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func shortDate(_ iso: String) -> String {
        DateFormats.isoDay.date(from: iso).map(DateFormats.ddMM.string) ?? iso
    }

    private func statusTint(_ s: String) -> Color {
        switch s {
        case "In Progress", "Code Review", "Codereview", "Review approved", "For Merge": return Z.blue
        case "Testing", "Ready for test", "Testing on Prod", "Test Done": return Z.green
        case "Waiting", "Need Response": return Z.yellow
        case "Reopen", "Reopened": return Z.red
        default: return Z.faint
        }
    }
}

/// Чипи, що переносяться на новий рядок. Без `Layout`-магії: простий flow через alignment guides.
struct FlowRow<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        _FlowLayout(spacing: 6) { content() }
    }
}

struct _FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 800
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += rowH + spacing; rowH = 0 }
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
        return CGSize(width: width, height: y + rowH)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = bounds.minX, y: CGFloat = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX, x + s.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowH = max(rowH, s.height)
        }
    }
}
