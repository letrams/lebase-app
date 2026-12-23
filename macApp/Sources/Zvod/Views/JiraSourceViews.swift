import SwiftUI
import ZvodCore

/// Відкрити сторінку джерела Jira в Налаштування → Джерела (з Борди, каталогу, банера 401). `boards` — одразу «Дошки».
@MainActor
enum JiraSourceRoute {
    static let id = "jira"
    static func open(boards: Bool) {
        SourcesSettings.openDetail = id
        SettingsOpener.open(section: .sources)
        NotificationCenter.default.post(name: .sourcesOpenDetail, object: id)
    }
}

@MainActor
final class JiraSourceUI: ObservableObject {
    @Published var site = ""
    @Published var email = ""
    @Published var token = ""
    @Published var busy = false
    @Published var error: String?
    @Published var addingSite = false
    @Published var addingBoard = false
    /// MAIN-03a: «+ Дошка» з групи сфери — сфера вже вибрана.
    @Published var addSphere: String?
    @Published var confirmDisconnect = false
    @Published var envEntries: [JiraEnvFile.Entry] = []
}

// SET-03n, SET-03o
/// Сторінка вбудованого джерела «Jira»: вхід (сайт · пошта · API-токен), сайти, оновлення знімка, дошки, «Брати в збір».
struct JiraSourcePage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var board: BoardModel
    let back: () -> Void
    @StateObject private var ui = JiraSourceUI()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LinkButton(title: "‹ Джерела", action: back)
            header
            HStack(alignment: .top, spacing: 12) {
                loginCard.frame(maxWidth: .infinity)
                if board.isConnected { updateCard.frame(maxWidth: .infinity) }
            }
            // Дошки видно й без входу (перенесені з колишніх знімків) — щоб було видно, що оновиться після «Увійти».
            // MAIN-03a: трекер по сферах — на всю ширину (сегмент «Статуси на Борді» і чипи статусів не вміщались у колонку).
            if board.isConnected || !(model.config.boards ?? []).filter({ !($0.site ?? "").isEmpty }).isEmpty {
                boardsCard
            }
            if board.isConnected {
                HStack(spacing: 10) {
                    Text("Брати в збір:").font(.z(size: 12)).foregroundStyle(Z.muted)
                    Spacer()
                    Toggle("", isOn: Binding(get: { model.config.jira?.collect ?? true },
                                             set: { v in model.updateConfig { $0.jira?.collect = v } }))
                        .toggleStyle(.switch).labelsHidden().controlSize(.small)
                    Button("Відʼєднати…") { ui.confirmDisconnect = true }.buttonStyle(PillButtonStyle())
                }
                .padding(.horizontal, 4)
            }
        }
        .onAppear {
            board.loadIfNeeded()
            for s in board.sites where board.whoami[s.site] == nil { board.checkSite(s.site) }
            if let t = try? String(contentsOfFile: JiraEnvFile.defaultPath, encoding: .utf8) {
                ui.envEntries = JiraEnvFile.parse(t).filter { e in !board.sites.contains { $0.site == e.site && board.hasToken($0.site) } }
            }
        }
        .sheet(isPresented: $ui.addingBoard) { JiraAddBoardSheet(board: board, sphere: ui.addSphere) { ui.addingBoard = false; ui.addSphere = nil } }
        .sheet(isPresented: $ui.confirmDisconnect) {
            ConfirmDialog(title: "Відʼєднати Jira?",
                          message: "Токени зникнуть з Keychain, Lebase перестане оновлювати знімки. Дошки й останні знімки в базі лишаться — Борда покаже їх, поки не підключиш знову.",
                          confirm: "Відʼєднати", cancel: { ui.confirmDisconnect = false }) { _ in
                ui.confirmDisconnect = false
                board.disconnect()
            }
        }
    }

    private var header: some View {
        let failing = board.sites.contains { board.siteErrors[$0.site] == .unauthorized }
        return HStack(spacing: 12) {
            Image(systemName: ZvodkaStrip.icon("jira")).font(.z(size: 17)).foregroundStyle(Z.blue)
                .frame(width: 40, height: 40).background(Z.raised, in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    Text("Jira").font(.z(size: 20, weight: .bold))
                    if board.isConnected {
                        if failing { Badge(text: "● токен не приймається", tint: Z.red) }
                        else if model.config.jira?.collect ?? true { Badge(text: "● у зборі", tint: Z.green) }
                    }
                    Badge(text: "вбудоване", tint: Z.green)
                }
                Text("Lebase читає дошки сама — без агента і без конекторів Claude").font(.z(size: 12)).foregroundStyle(Z.muted)
            }
        }
    }

    // MARK: Вхід

    private var loginCard: some View {
        SCard("Вхід") {
            VStack(alignment: .leading, spacing: 8) {
                if !ui.envEntries.isEmpty {
                    HStack(spacing: 8) {
                        Text("Знайшов \(ui.envEntries.count) \(Plural.uk(ui.envEntries.count, "сайт", "сайти", "сайтів")) у ~/.config/jira/env — взяти?")
                            .font(.z(size: 12))
                        Spacer()
                        Button("Взяти") { board.importEnv(ui.envEntries); ui.envEntries = [] }.buttonStyle(PillButtonStyle(primary: true))
                    }
                    .padding(.horizontal, 10).padding(.vertical, 8)
                    .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
                }
                ForEach(board.sites) { s in siteRow(s) }
                if board.sites.isEmpty || ui.addingSite {
                    if !board.sites.isEmpty || !ui.envEntries.isEmpty { Text("або вручну:").font(.z(size: 12)).foregroundStyle(Z.muted) }
                    TextField("сайт, напр. acme.atlassian.net", text: $ui.site).textFieldStyle(ZFieldStyle())
                    TextField("пошта", text: $ui.email).textFieldStyle(ZFieldStyle())
                    SecureField("API-токен", text: $ui.token).textFieldStyle(ZFieldStyle())
                    if let e = ui.error { Text("✗ " + e).font(.z(size: 12)).foregroundStyle(Z.red) }
                    HStack {
                        LinkButton(title: "Де взяти токен ›") {
                            NSWorkspace.shared.open(URL(string: "https://id.atlassian.com/manage-profile/security/api-tokens")!)
                        }.fixedSize()
                        Spacer()
                        if ui.addingSite { LinkButton(title: "Скасувати") { ui.addingSite = false; ui.error = nil }.fixedSize() }
                        Button(ui.busy ? "Перевіряю…" : "Увійти") { signIn() }
                            .buttonStyle(PillButtonStyle(primary: true))
                            .disabled(ui.busy || ui.site.trimmed.isEmpty || ui.email.trimmed.isEmpty || ui.token.trimmed.isEmpty)
                    }
                } else {
                    HStack {
                        Spacer()
                        LinkButton(title: "+ Ще сайт") { ui.addingSite = true; ui.site = ""; ui.email = ""; ui.token = "" }.fixedSize()
                    }
                }
            }
            .padding(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
        }
    }

    private func siteRow(_ s: LebaseConfig.Jira.Site) -> some View {
        let err = board.siteErrors[s.site]
        return HStack(spacing: 8) {
            if !board.hasToken(s.site) || err == .unauthorized {
                Circle().fill(Z.red).frame(width: 7, height: 7)
                Text(s.site).font(.z(size: 13))
                Spacer()
                Text(board.hasToken(s.site) ? "токен не приймається (401)" : "немає токена").font(.z(size: 12)).foregroundStyle(Z.red)
                Button("Увійти") { ui.addingSite = true; ui.site = s.site; ui.email = s.email; ui.token = "" }
                    .buttonStyle(PillButtonStyle(primary: true))
            } else {
                Text("✓").foregroundStyle(Z.green)
                Text(s.site).font(.z(size: 13))
                Spacer()
                Text(board.whoami[s.site].map { "увійшов як \($0)" } ?? s.email).font(.z(size: 12)).foregroundStyle(Z.muted)
            }
        }
        .padding(.vertical, 3)
    }

    private func signIn() {
        ui.busy = true; ui.error = nil
        let (site, email, token) = (ui.site, ui.email, ui.token)
        Task {
            let r = await board.signIn(site: site, email: email, token: token)
            ui.busy = false
            switch r {
            case .success: ui.addingSite = false; ui.token = ""; ui.site = ""; ui.email = ""
            case .failure(let e): ui.error = e.text
            }
        }
    }

    // MARK: Оновлення

    private var updateCard: some View {
        let last = board.boards.compactMap { board.data[$0.id]?.fetchedAt }.max()
        let total = board.boards.compactMap { board.data[$0.id]?.total }.reduce(0, +)
        let refreshingN = board.boards.filter { board.refreshing.contains($0.id) }.count
        return SCard("Оновлення") {
            SRow("Знімок") {
                HStack(spacing: 10) {
                    if refreshingN > 0 {
                        Text("оновлюю… \(board.boards.count - refreshingN + 1) з \(board.boards.count) дошок").font(.z(size: 12)).foregroundStyle(Z.muted)
                    } else if !model.network.isOnline {
                        Text("немає мережі" + (last.map { " — показую знімок \(DateFormats.HHmm.string(from: $0))" } ?? "")).font(.z(size: 12)).foregroundStyle(Z.yellow)
                    } else {
                        Text(last.map { "\(DateFormats.HHmm.string(from: $0)) · \(total) задач" } ?? "ще не оновлював").font(.z(size: 12))
                    }
                    Spacer()
                    Button("Оновити зараз") { board.refreshAll() }.buttonStyle(PillButtonStyle()).disabled(refreshingN > 0 || board.boards.isEmpty)
                }
            }
            SRow("Як часто", last: true) {
                VStack(alignment: .leading, spacing: 4) {
                    SSegmented(options: [("1h", "раз на годину"), ("15m", "15 хв"), ("manual", "вручну")],
                               selection: Binding(get: { model.config.jira?.every ?? "1h" }, set: { v in model.updateConfig { $0.jira?.every = v } }))
                    SHint("лише в робочий час (Пн–Пт, 9–18) · Борда, Збір, модулі й агент читають один знімок")
                }
            }
        }
    }

    // MARK: Дошки

    // MAIN-03a (рішення 24.11 — за канвасом): трекер по сферах — «Jira <сайт> · сфера «…»», «Дошки» чипами,
    // «Статуси на Борді» одним сегментом на сферу, «Активні статуси» чипами. Опції дошки — меню на її чипі.
    private var boardsCard: some View {
        let list = model.config.boards?.filter { !($0.site ?? "").isEmpty } ?? []
        let total = board.boards.compactMap { board.data[$0.id]?.total }.reduce(0, +)
        let spheres = list.map(\.project).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return SCard("Дошки", note: list.isEmpty ? nil : "\(list.count) \(Plural.uk(list.count, "дошка", "дошки", "дошок")) · \(total) задач") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(spheres, id: \.self) { sp in sphereGroup(sp, boards: list.filter { $0.project == sp }) }
                if list.isEmpty {
                    Text("Ще немає дошок — додай першу.").font(.z(size: 13)).foregroundStyle(Z.muted).padding(.vertical, 8)
                }
                Button("+ Дошка") { ui.addSphere = nil; ui.addingBoard = true }.buttonStyle(PillButtonStyle()).padding(.top, 8)
            }
            .padding(EdgeInsets(top: 4, leading: 16, bottom: 12, trailing: 16))
        }
    }

    private func sphereGroup(_ sp: String, boards bs: [LebaseConfig.Board]) -> some View {
        let site = bs.first?.site.map { $0.replacingOccurrences(of: ".atlassian.net", with: "") } ?? "Jira"
        let mode = bs.first?.statusMode ?? .active
        // Статуси, які трапились у знімках дошок сфери, і ті, що вже приховані.
        let seen = bs.flatMap { board.data[$0.boardKey]?.statuses.map(\.name) ?? [] }
        let hidden = Set(bs.flatMap(\.hiddenStatuses))
        let all = (seen + hidden).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(model.sphereColor(ProjectCode(sp))).frame(width: 7, height: 7)
                Text("Jira \(site) · сфера «\(model.sphereTitle(ProjectCode(sp)))»").font(.z(size: 13, weight: .semibold))
            }
            .padding(.top, 10).padding(.bottom, 4)
            groupRow("Дошки") {
                FlowRow {
                    ForEach(bs) { b in boardChip(b) }
                    Button { ui.addSphere = sp; ui.addingBoard = true } label: {
                        Text("+ Дошка").font(.z(size: 12, weight: .medium)).foregroundStyle(Z.text2)
                            .padding(.horizontal, 12).frame(height: 28)
                            .overlay(Capsule().strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                SHint("Звідки: дошки Jira, до яких маєш доступ на цьому сайті; опції дошки — клік по чипу")
            }
            groupRow("Статуси на Борді") {
                SSegmented(options: [(LebaseConfig.StatusMode.all, "Усі"), (.active, "Лише активні"), (.none, "Не показувати")],
                           selection: Binding(get: { mode }, set: { m in
                               for b in bs { board.updateBoard(b.boardKey) { $0.statuses = m == .active ? nil : m } }
                           }))
                SHint("«Не показувати» — Борда без колонок статусів, лише люди і задачі")
            }
            if mode == .active {
                groupRow("Активні статуси", last: true) {
                    if all.isEmpty {
                        Text("з’являться після першого знімка").font(.z(size: 12)).foregroundStyle(Z.muted)
                    } else {
                        FlowRow {
                            ForEach(all, id: \.self) { st in
                                Chip(title: st, selected: !hidden.contains(st)) {
                                    let hide = !hidden.contains(st)
                                    for b in bs { board.updateBoard(b.boardKey) { $0.hiddenStatuses = hide ? Array(Set($0.hiddenStatuses + [st])).sorted() : $0.hiddenStatuses.filter { $0 != st } } }
                                }
                            }
                        }
                        SHint("підсвічені — на Борді; Done — ніколи")
                    }
                }
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    private func groupRow<C: View>(_ label: String, last: Bool = false, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(label).font(.z(size: 13)).foregroundStyle(Z.text2).frame(width: 130, alignment: .leading).padding(.top, 5)
            VStack(alignment: .leading, spacing: 4) { content() }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
    }

    private func boardChip(_ b: LebaseConfig.Board) -> some View {
        let keys = board.data[b.boardKey].map { Array(Set($0.inWork.map(\.project))).sorted().prefix(3).joined(separator: " + ") }
        let tag = b.boardId == nil ? "свій JQL" : (keys?.isEmpty == false ? keys! : "дошка Jira")
        return Menu {
            Text(tag)
            Toggle("З коментарями (довше оновлюється)", isOn: Binding(get: { b.comments ?? false },
                                                                      set: { v in board.updateBoard(b.boardKey) { $0.comments = v ? true : nil } }))
            // board.md «Опції дошки» (21.11): історія переходів — «N дн у статусі» на Борді.
            Toggle("Історія переходів (скільки днів у статусі)", isOn: Binding(get: { b.history ?? false },
                                                                               set: { v in board.updateBoard(b.boardKey) { $0.history = v ? true : nil } }))
            Divider()
            Button("Прибрати дошку") { board.removeBoard(b.boardKey) }
        } label: {
            HStack(spacing: 5) {
                Text(b.title ?? b.project)
                if b.comments == true || b.history == true { Text("·").foregroundStyle(Z.faint); Image(systemName: "slider.horizontal.3").font(.z(size: 10)) }
            }
            .font(.z(size: 12, weight: .medium)).foregroundStyle(Z.accentText)
            .padding(.horizontal, 12).frame(height: 28)
            .background(Z.accent.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(Z.accent.opacity(0.45)))
            .contentShape(Capsule())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(tag + ((b.comments ?? false) ? " · з коментарями" : "") + ((b.history ?? false) ? " · з історією переходів" : ""))
    }
}

@MainActor
final class JiraAddBoardUI: ObservableObject {
    @Published var site = ""
    @Published var query = ""
    @Published var list: [JiraClient.AgileBoard] = []
    @Published var loading = false
    @Published var error: String?
    @Published var pick: Int?
    @Published var customJQL = false
    @Published var jql = ""
    @Published var title = ""
    @Published var sphere = ""
    @Published var hidden: Set<String> = ["Backlog"]
    @Published var comments = false
    @Published var adding = false
}

// SET-03o (4) «+ Дошка»
struct JiraAddBoardSheet: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var board: BoardModel
    var sphere: String? = nil
    let close: () -> Void
    @StateObject private var ui = JiraAddBoardUI()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Нова дошка").font(.z(size: 14, weight: .bold))
                Spacer()
                if board.sites.count > 1 {
                    Menu(ui.site + " ▾") {
                        ForEach(board.sites) { s in Button(s.site) { ui.site = s.site; load() } }
                    }
                    .menuStyle(.button).buttonStyle(.plain).font(.z(size: 11)).foregroundStyle(Z.muted).fixedSize()
                } else {
                    Text(ui.site).font(.z(size: 11)).foregroundStyle(Z.muted)
                }
            }
            if ui.customJQL {
                TextField("назва, напр. «Клієнт · Редизайн»", text: $ui.title).textFieldStyle(ZFieldStyle())
                TextField("JQL, напр. project = RED AND statusCategory != Done", text: $ui.jql).textFieldStyle(ZFieldStyle())
                LinkButton(title: "‹ Вибрати зі списку дошок") { ui.customJQL = false }.fixedSize()
            } else {
                TextField("Пошук дошки…", text: $ui.query).textFieldStyle(ZFieldStyle())
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if ui.loading { HStack { ProgressView().controlSize(.small); Text("питаю Jira…").font(.z(size: 12)).foregroundStyle(Z.muted) }.padding(.vertical, 6) }
                        if let e = ui.error { Text("✗ " + e).font(.z(size: 12)).foregroundStyle(Z.red).padding(.vertical, 6) }
                        ForEach(filtered) { b in
                            Button { ui.pick = b.id; if ui.title.isEmpty || ui.list.contains(where: { $0.name == ui.title }) { ui.title = b.name } } label: {
                                HStack(spacing: 8) {
                                    Text(ui.pick == b.id ? "●" : "○").foregroundStyle(Z.accentText).frame(width: 14)
                                    Text(b.name).font(.z(size: 12))
                                    Spacer()
                                    if let k = b.projectKey {
                                        Text(k).font(.z(size: 11, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Z.raised, in: RoundedRectangle(cornerRadius: 5))
                                    }
                                }
                                .padding(.vertical, 5).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
                        }
                    }
                }
                .frame(height: 180)
                LinkButton(title: "Немає потрібної — свій JQL ›") { ui.customJQL = true }.fixedSize()
            }
            HStack(spacing: 10) {
                Text("Сфера").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 90, alignment: .leading)
                Menu {
                    ForEach(model.selectableProjects) { p in Button(model.sphereTitle(p)) { ui.sphere = p.code } }
                } label: {
                    HStack(spacing: 5) {
                        Circle().fill(model.sphereColor(ProjectCode(ui.sphere))).frame(width: 7, height: 7)
                        Text(ui.sphere.isEmpty ? "вибрати" : model.sphereTitle(ProjectCode(ui.sphere))).font(.z(size: 12))
                    }
                }
                .menuStyle(.button).buttonStyle(PillButtonStyle()).fixedSize()
            }
            HStack(spacing: 6) {
                Text("Приховати").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 90, alignment: .leading)
                ForEach(["Backlog", "To Do", "Won't do"], id: \.self) { s in
                    Chip(title: s, selected: ui.hidden.contains(s)) { if ui.hidden.contains(s) { ui.hidden.remove(s) } else { ui.hidden.insert(s) } }
                }
            }
            HStack(spacing: 10) {
                Text("Коментарі").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 90, alignment: .leading)
                Toggle("", isOn: $ui.comments).toggleStyle(.switch).labelsHidden().controlSize(.small)
                Text("довше оновлюється").font(.z(size: 12)).foregroundStyle(Z.faint)
            }
            HStack {
                Spacer()
                Button("Скасувати", action: close).buttonStyle(PillButtonStyle())
                Button(ui.adding ? "Додаю…" : "Додати") { add() }.buttonStyle(PillButtonStyle(primary: true)).disabled(!canAdd || ui.adding)
            }
        }
        .padding(18)
        .frame(width: 440)
        .onAppear {
            ui.site = board.sites.first { board.hasToken($0.site) }?.site ?? board.sites.first?.site ?? ""
            ui.sphere = sphere ?? model.defaultProject.code
            load()
        }
    }

    private var filtered: [JiraClient.AgileBoard] {
        let q = ui.query.trimmed.lowercased()
        return ui.list.filter { q.isEmpty || $0.name.lowercased().contains(q) || ($0.projectKey ?? "").lowercased().contains(q) }
    }

    private var canAdd: Bool {
        !ui.sphere.isEmpty && (ui.customJQL ? !ui.jql.trimmed.isEmpty && !ui.title.trimmed.isEmpty : ui.pick != nil)
    }

    private func load() {
        guard !ui.site.isEmpty else { return }
        ui.loading = true; ui.error = nil; ui.list = []
        let site = ui.site
        Task {
            switch await board.agileBoards(site: site) {
            case .success(let l): ui.list = l; if l.isEmpty { ui.error = "дошок не знайшов — спробуй «свій JQL»" }
            case .failure(let e): ui.error = e.text
            }
            ui.loading = false
        }
    }

    private func add() {
        let hidden = Array(ui.hidden).sorted()
        if ui.customJQL {
            board.addBoard(site: ui.site, title: ui.title.trimmed, jql: ui.jql.trimmed, sphere: ui.sphere, boardId: nil, hidden: hidden, comments: ui.comments)
            close()
            return
        }
        guard let id = ui.pick, let b = ui.list.first(where: { $0.id == id }) else { return }
        ui.adding = true
        let site = ui.site
        Task {
            let jql = await board.boardJQL(site: site, id: id) ?? b.projectKey.map { "project = \($0)" } ?? ""
            ui.adding = false
            guard !jql.isEmpty else { ui.error = "не вдалося взяти фільтр дошки — спробуй «свій JQL»"; return }
            board.addBoard(site: site, title: ui.title.trimmed.isEmpty ? b.name : ui.title.trimmed, jql: jql, sphere: ui.sphere,
                           boardId: id, hidden: hidden, comments: ui.comments)
            close()
        }
    }
}
