import SwiftUI
import ZvodCore

// MARK: - Джерела

@MainActor
final class SourcesUIState: ObservableObject {
    @Published var adding = false
    @Published var name = ""
    @Published var isURL = false
    @Published var command = ""
    @Published var role = "tasks"
    @Published var busy = false
    @Published var probing = false
    @Published var message: String?
    /// SET-03b / SET-03r: що вміє сервер після «Перевірити» (`tools/list`), які брати в збір, як пройшла перевірка.
    @Published var tools: [McpProbe.Tool] = []
    @Published var take: Set<String> = []
    @Published var probe: (result: McpProbe.Result, seconds: TimeInterval, log: String)?
    /// Джерела в режимі «налаштувати» (правила канал → сфера, роль, що брати).
    @Published var editing: Set<String> = []
    @Published var showOthers = false
    /// Каталог «Додати джерело»: роль, пошук, своя форма MCP.
    @Published var catalogRole = "meetings"
    @Published var catalogQuery = ""
    @Published var customOpen = false
    /// SET-03c: підтвердження «Відʼєднати», «також відкликати доступ», результат («Після», 5 с).
    @Published var disconnect: SourceDisconnect?
    @Published var revoke = false
    @Published var disconnected: SourceDisconnect?
    @Published var disconnectError: String?
    /// SET-03d «лог» у жовтій помилці `claude mcp remove`.
    @Published var disconnectLog = false
    var doneWork: DispatchWorkItem?
    /// «Немає в списку?» — SET-03f «Нове джерело за хвилину» (замість розмови з агентом, SET-03b шлях 3).
    @Published var describeOpen = false
    let quick = SourceQuickModel()
    /// SET-03j/k: відкрита сторінка джерела (`SourceRow.id`); nil — список SET-03h.
    @Published var detail: String?
    /// SET-03k «Файли»: розбір папки-джерела (шлях → підсумок), рахується у фоні.
    @Published var folderFiles: [String: FolderFiles] = [:]
    /// «Як розкладати · Змінити…» розгорнуто.
    @Published var layoutOpen = false
    /// SET-03m: фільтр каталогу за видом; nil — усі.
    @Published var catalogKind: SourceKind?
}

/// Макет «Налаштування → Сфери і джерела»: кожне джерело — MCP-сервер Claude Code, з роллю і сферами, куди збір кладе нове.
/// Додати — свій MCP (команда або URL, токен у Keychain) або словами агенту.
/// SET-03h (980 pt): рядок джерела — плитка 28 · назва і звідки (один рядок з «…») · останній збір · куди кладе · стан · «›».
/// Спільний для конекторів, Календаря, Jira і скриптів, щоб колонки стояли однаково.
struct SourceRowFrame<Last: View, Where: View, State: View>: View {
    let icon: String
    var tint: Color = Z.muted
    let title: String
    let origin: String
    @ViewBuilder let last: () -> Last
    @ViewBuilder let place: () -> Where
    @ViewBuilder let state: () -> State

    static var colLast: CGFloat { 176 }
    static var colWhere: CGFloat { 118 }
    static var colState: CGFloat { 118 }

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.z(size: 13)).foregroundStyle(tint)
                    .frame(width: 28, height: 28).background(Z.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.z(size: 13, weight: .semibold)).lineLimit(1)
                    Text(origin).font(.z(size: 11)).foregroundStyle(Z.muted).lineLimit(1).truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            last().font(.z(size: 12)).frame(width: Self.colLast, alignment: .leading)
            place().frame(width: Self.colWhere, alignment: .leading)
            state().frame(width: Self.colState, alignment: .leading)
            Image(systemName: "chevron.right").font(.z(size: 10, weight: .semibold)).foregroundStyle(Z.faint).frame(width: 10)
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .contentShape(Rectangle())
    }
}

/// Стан джерела: крапка і текст, під ним — одна дія.
struct SourceStateLabel<Action: View>: View {
    let text: String
    let tint: Color
    @ViewBuilder var action: () -> Action
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Circle().fill(tint).frame(width: 7, height: 7)
                Text(text).font(.z(size: 12, weight: .medium)).foregroundStyle(tint == Z.faint ? Z.muted : tint).lineLimit(1)
            }
            action()
        }
    }
}

struct SourcesSettings: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var ui = SourcesUIState()
    /// «Сфери і джерела» — одна сторінка: відкрита сторінка джерела ховає сфери над собою.
    var onDetail: (Bool) -> Void = { _ in }
    nonisolated(unsafe) static var openAdd = false
    /// Лабораторія → «Свої джерела»: «+ Додати джерело» з розгорнутим «Свій MCP-сервер».
    nonisolated(unsafe) static var openCustom = false
    /// `lebase://settings/sources?source=<ім'я>` — одразу сторінка джерела.
    nonisolated(unsafe) static var openDetail: String?

    // SET-03h, SET-03i, SET-03j, SET-03k
    var body: some View {
        let board = self.board
        Group {
            if ui.detail == JiraSourceRoute.id {
                JiraSourcePage(board: model.board) { ui.detail = nil }
            } else if ui.detail == CalendarSourceRoute.id {
                CalendarSourcePage { ui.detail = nil }
            } else if let id = ui.detail, let row = (board.rows + board.others).first(where: { $0.id == id }) {
                detailPage(row, board: board)
            } else {
                overview(board)
            }
        }
        .onAppear {
            if model.mcpServers == nil { model.refreshMcp() }
            if Self.openAdd { ui.adding = true; Self.openAdd = false }
            if Self.openCustom { ui.adding = true; ui.customOpen = true; Self.openCustom = false }
            if let d = Self.openDetail { ui.detail = d; Self.openDetail = nil }
            onDetail(ui.detail != nil)
        }
        .onReceive(NotificationCenter.default.publisher(for: .sourcesOpenDetail)) { n in
            if let d = n.object as? String { ui.detail = d; Self.openDetail = nil }
        }
        .onChange(of: ui.detail) { _, d in onDetail(d != nil) }
        .sheet(item: Binding(get: { ui.disconnect.map(DisconnectBox.init) }, set: { if $0 == nil { ui.disconnect = nil } })) { box in
            disconnectSheet(box.plan)
        }
    }

    /// Дошка «Джерел v2» з того, що аппка знає зараз (`SourcesBoard` у ядрі).
    private var board: SourcesBoard {
        let scripts: [ScriptSource] = model.modules.compactMap { e in
            guard let m = e.manifest else { return nil }
            return ScriptSource(m, sync: model.syncStatus(for: m), off: model.moduleState(m.id)?.scriptEnabled == false)
        }
        return SourcesBoard.build(servers: model.mcpServers, checking: model.mcpChecking, claudeFound: model.agent.isAvailable,
                                  usesApiKey: model.agent.useApiKey && Secrets.exists(source: "anthropic"),
                                  bindings: model.config.sources, scripts: scripts, lastRun: model.latestZvodka?.run)
    }

    // MARK: SET-03h — головний екран

    private func overview(_ board: SourcesBoard) -> some View {
        VStack(spacing: 14) {
            if let d = ui.disconnected { disconnectedBanner(d) }
            if ui.adding { addCard }
            summaryCard(board)
            bannerView(board)
            listCard(board)
            // SET-03e: поки Telegram не підключено через Lebase — вхід тут; підключений живе в рядку «Вбудовані».
            // 24.11: без Claude Code список серверів невідомий — не пропонуємо «Підключити» вже підключений Telegram.
            if let servers = model.mcpServers, TelegramSetup.detect(servers) != .lebase {
                TelegramSourceCard { b in saveTelegram(b) }
            }
            if !board.others.isEmpty, ui.showOthers { othersCard(board.others) }
            layoutCard
        }
    }

    private func saveTelegram(_ b: LebaseConfig.SourceBinding) {
        model.updateConfig { c in
            var nb = c.sources.first { $0.name == b.name } ?? b
            nb.enabled = true; nb.custom = true; nb.role = b.role
            c.sources.removeAll { $0.name == b.name }
            c.sources.append(nb)
        }
    }

    /// «6 з 8 джерел читає Збір · останній збір 10:40 — 41 нове, 12 у Хвости · наступний 13:00 · Зібрати зараз».
    private func summaryCard(_ board: SourcesBoard) -> some View {
        // 24.11: Календар і Jira (вбудовані, рядки поза `SourcesBoard`) теж у «N з M»: Календар — дозволений і увімкнений,
        // читає — коли «Брати в збір»; Jira — є сайт / дошки, читає — коли вхід приймається.
        let cal = model.macCalendarConfig
        let calOn = cal.enabled && MacCalendarStore.shared.access == .granted
        let jiraOk = jiraShown && model.board.isConnected && !model.board.sites.contains { model.board.siteErrors[$0.site] == .unauthorized }
        let reading = board.reading + (calOn && cal.inZvodka ? 1 : 0) + (jiraOk ? 1 : 0)
        let total = board.total + (calOn ? 1 : 0) + (jiraShown ? 1 : 0)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                (Text(board.claudeList == .checking ? "…" : "\(reading)")
                 + Text(" з ").font(.z(size: 18, weight: .semibold)).foregroundColor(Z.faint)
                 + Text("\(total)").foregroundColor(Z.muted))
                    .font(.z(size: 26, weight: .bold)).monospacedDigit()
                VStack(alignment: .leading, spacing: 2) {
                    Text("джерел читає Збір").font(.z(size: 13, weight: .semibold))
                    Text(runLine).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(2)
                }
                Spacer()
                LinkButton(title: "+ Додати джерело") { ui.adding.toggle() }
                Button("Зібрати зараз") { model.runZvodka() }
                    .buttonStyle(PillButtonStyle()).disabled(!model.agent.isAvailable)
            }
            if !board.problems.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("!").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.yellow)
                    Text("\(board.problems.count) не читаються: " + board.problems.map(\.problemText).joined(separator: " · "))
                        .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.hairline))
    }

    private var runLine: String {
        var parts: [String] = []
        if let e = model.latestZvodka, let at = e.run.finishedAt ?? e.run.startedAt {
            let t = SourcesBoard.totals(e.run)
            let when = Calendar.local.isDateInToday(at) ? DateFormats.HHmm.string(from: at)
                : DateFormats.ddMM.string(from: at) + " " + DateFormats.HHmm.string(from: at)
            parts.append("останній збір \(when) — \(t.read) \(Plural.uk(t.read, "нове", "нові", "нових")), \(t.tails) у Хвости")
        } else {
            parts.append("збору ще не було")
        }
        if let next = model.agent.schedule.nextSlot(after: Date()) {
            parts.append("наступний " + (Calendar.local.isDateInToday(next) ? DateFormats.HHmm.string(from: next)
                : DateFormats.ddMM.string(from: next) + " " + DateFormats.HHmm.string(from: next)))
        }
        return parts.joined(separator: " · ")
    }

    /// SET-03i: API-ключ (1), Claude Code не знайдено (3), нічого не читає (4).
    @ViewBuilder private func bannerView(_ board: SourcesBoard) -> some View {
        switch board.banner {
        case .apiKey?:
            notice(tone: Z.yellow, bold: "Агент іде через API-ключ.",
                   text: "Конектори claude.ai працюють лише з підпискою — збір їх зараз не читає. Свої MCP-сервери, вбудовані джерела і скрипти — читає.") {
                LinkButton(title: "Агент →") { SettingsOpener.open(section: .agent) }
            }
        case .noClaude?:
            notice(tone: Z.yellow, bold: "Claude Code не знайдено.",
                   text: "Збір не запускається. Підключення не губляться: Telegram, папки і скрипти чекають, нове з них Збір забере першим прогоном.") {
                Button("Як встановити") { NSWorkspace.shared.open(URL(string: "https://docs.claude.com/en/docs/claude-code/setup")!) }
                    .buttonStyle(PillButtonStyle())
            }
        case .empty?:
            VStack(spacing: 8) {
                Text("Збір ще нічого не читає").font(.z(size: 15, weight: .semibold))
                Text("Підключи, звідки брати нове: чати, пошту, міти. Можна почати з одного.").font(.z(size: 12)).foregroundStyle(Z.muted)
                Button("+ Додати джерело") { ui.adding = true }.buttonStyle(PillButtonStyle(primary: true))
            }
            .padding(18).frame(maxWidth: .infinity)
            .surface()
        case nil:
            EmptyView()
        }
    }

    private func notice<A: View>(tone: Color, bold: String, text: String, @ViewBuilder action: () -> A) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("!").font(.z(size: 11, weight: .bold)).foregroundStyle(tone).padding(.top, 2)
            (Text(bold + " ").fontWeight(.semibold) + Text(text))
                .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            action()
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(tone.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(tone.opacity(0.35)))
    }

    /// Таблиця: «ОСТАННІЙ ЗБІР · КУДИ КЛАДЕ · СТАН», три групи, «Ще N конекторів», «Немає конектора?».
    // SET-03h (980 pt): шапка колонок над групами, кожна група — окрема картка.
    private func listCard(_ board: SourcesBoard) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Spacer().frame(maxWidth: .infinity)
                Text("ОСТАННІЙ ЗБІР").frame(width: Self.colLast, alignment: .leading)
                Text("КУДИ КЛАДЕ").frame(width: Self.colWhere, alignment: .leading)
                Text("СТАН").frame(width: Self.colState, alignment: .leading)
                Color.clear.frame(width: 10, height: 1)
            }
            .font(.z(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
            .padding(.horizontal, 14)
            groupCard(.claude, count: board.claude.count) { claudeGroup(board) }
            groupCard(.builtin, count: board.builtin.count + (jiraShown ? 1 : 0) + 1) {
                // SET-03q (5): Календар — перший у групі «Вбудовані».
                CalendarSourceRow(open: { ui.detail = CalendarSourceRoute.id }, widths: (Self.colLast, Self.colWhere, Self.colState))
                if jiraShown { divider; jiraRow }
                ForEach(board.builtin) { r in divider; rowView(r) }
            }
            groupCard(.script, count: board.script.count) {
                if board.script.isEmpty { emptyGroup("Скриптів поки немає — агент напише, коли в джерела є API.") }
                ForEach(Array(board.script.enumerated()), id: \.element.id) { i, r in
                    if i > 0 { divider }
                    rowView(r)
                }
            } footer: {
                HStack(spacing: 10) {
                    Text("Немає конектора? Агент знайде готовий або напише скрипт за хвилину.").font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                    Spacer()
                    LinkButton(title: "Нове джерело…") { ui.adding = true; ui.describeOpen = true }
                }
            }
        }
    }

    private var divider: some View { Rectangle().fill(Z.hairline).frame(height: 1).padding(.leading, 52) }

    private func groupCard<C: View>(_ kind: SourceKind, count: Int, @ViewBuilder _ content: () -> C) -> some View {
        groupCard(kind, count: count, content) { EmptyView() }
    }

    private func groupCard<C: View, F: View>(_ kind: SourceKind, count: Int, @ViewBuilder _ content: () -> C, @ViewBuilder footer: () -> F) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            groupHeader(kind, count: count)
            content()
            let f = footer()
            if !(f is EmptyView) {
                Rectangle().fill(Z.hairline).frame(height: 1)
                f.padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.hairline))
    }

    /// Jira (вбудоване, 20.11) — рядок у групі «Вбудовані», коли є сайт або дошки.
    private var jiraShown: Bool { model.config.jira != nil || !(model.config.jiraBoards.isEmpty) }

    // SET-03h / SET-03o: рядок Jira — останній знімок, сфери дошок, стан (червоний — токен не приймається).
    private var jiraRow: some View {
        let b = model.board
        let last = b.boards.compactMap { b.data[$0.id]?.fetchedAt }.max()
        let spheres = Array(Set(b.boards.map { model.sphereTitle($0.project) })).sorted().joined(separator: ", ")
        let bad = !b.isConnected || b.sites.contains { b.siteErrors[$0.site] == .unauthorized }
        let site = b.sites.first?.site ?? "вбудоване"
        return Button { ui.detail = JiraSourceRoute.id } label: {
            SourceRowFrame(icon: ZvodkaStrip.icon("jira"), tint: Z.blue, title: "Jira",
                           origin: "\(site) · \(b.boards.count) \(Plural.uk(b.boards.count, "дошка", "дошки", "дошок"))") {
                Text(last.map { "знімок " + DateFormats.HHmm.string(from: $0) } ?? "ще не оновлював").foregroundStyle(Z.text2).lineLimit(2)
            } place: {
                Text(spheres.isEmpty ? "—" : spheres).font(.z(size: 12)).foregroundStyle(Z.text2).lineLimit(1)
            } state: {
                SourceStateLabel(text: bad ? (b.isConnected ? "токен не приймається" : "немає входу") : (model.config.jira?.collect ?? true) ? "у зборі" : "не в зборі",
                                 tint: bad ? Z.red : Z.green) { EmptyView() }
            }
        }
        .buttonStyle(.plain)
    }

    static var colLast: CGFloat { SourceRowFrame<EmptyView, EmptyView, EmptyView>.colLast }
    static var colWhere: CGFloat { SourceRowFrame<EmptyView, EmptyView, EmptyView>.colWhere }
    static var colState: CGFloat { SourceRowFrame<EmptyView, EmptyView, EmptyView>.colState }

    @ViewBuilder private func claudeGroup(_ board: SourcesBoard) -> some View {
        switch board.claudeList {
        case .checking:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("питаю Claude Code…").font(.z(size: 13)).foregroundStyle(Z.muted) }
                .padding(.horizontal, 16).padding(.vertical, 10)
        case .unknown:
            HStack {
                Text("Список конекторів дає Claude Code.").font(.z(size: 13)).foregroundStyle(Z.muted)
                Spacer()
                Button("Перевірити") { model.refreshMcp() }.buttonStyle(PillButtonStyle())
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        case .noClaude:
            HStack {
                Text("Список конекторів дає Claude Code — без нього не знаю, що підключено.").font(.z(size: 13)).foregroundStyle(Z.muted)
                Spacer()
                LinkButton(title: "Шукати ще раз") { model.refreshMcp() }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        case .listed:
            if board.claude.isEmpty { emptyGroup("Жоден конектор Claude Code Збір зараз не читає.") }
            ForEach(Array(board.claude.enumerated()), id: \.element.id) { i, r in
                if i > 0 { divider }
                rowView(r)
            }
            if !board.others.isEmpty {
                Rectangle().fill(Z.hairline).frame(height: 1)
                HStack(spacing: 8) {
                    Text("Ще \(board.others.count) \(Plural.uk(board.others.count, "конектор", "конектори", "конекторів")) Claude Code не в зборі: "
                         + board.others.prefix(4).map(\.title).joined(separator: ", ") + (board.others.count > 4 ? "…" : ""))
                        .font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                    Spacer()
                    LinkButton(title: ui.showOthers ? "Згорнути" : "Показати") { ui.showOthers.toggle() }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
    }

    private func emptyGroup(_ text: String) -> some View {
        Text(text).font(.z(size: 12)).foregroundStyle(Z.faint).padding(.horizontal, 16).padding(.vertical, 8)
    }

    private func groupHeader(_ kind: SourceKind, count: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(kind.title.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.muted)
                if count > 0 { Text("\(count)").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.faint) }
                Text(kind.about).font(.z(size: 11)).foregroundStyle(Z.faint).lineLimit(1)
                Spacer()
            }
            .padding(EdgeInsets(top: 12, leading: 14, bottom: 8, trailing: 14))
            Rectangle().fill(Z.hairline).frame(height: 1)
        }
    }

    /// Рядок джерела: назва і звідки · останній збір · куди кладе · стан і одна дія. Клік — сторінка джерела.
    private func rowView(_ r: SourceRow) -> some View {
        SourceRowFrame(icon: icon(r), title: r.title, origin: r.origin) {
            Text(r.lastLine).foregroundStyle(r.state.isProblem ? tone(r.state.tone) : Z.text2).lineLimit(2)
        } place: {
            whereLabel(r)
        } state: {
            SourceStateLabel(text: r.state.label, tint: tone(r.state.tone)) { rowAction(r) }
        }
        .onTapGesture { ui.detail = r.id }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(r.title), \(r.state.label)")
    }

    /// Колонка «КУДИ КЛАДЕ»: сфери правил і «Решти»; без них — «за змістом».
    private func whereLabel(_ r: SourceRow) -> some View {
        let b = model.config.sources.first { $0.name == r.id }
        let codes = Array(Set((b?.routes ?? []).compactMap(\.sphere) + (b?.spheres ?? []))).sorted()
        return HStack(spacing: 6) {
            if codes.isEmpty {
                Text("за змістом").font(.z(size: 12)).foregroundStyle(Z.muted)
            } else {
                // SET-03h (980 pt): перша сфера і «+N».
                let c = codes[0]
                Circle().fill(model.sphereColor(ProjectCode(c))).frame(width: 7, height: 7)
                Text(model.sphereTitle(ProjectCode(c))).font(.z(size: 12)).lineLimit(1)
                if codes.count > 1 {
                    Text("+\(codes.count - 1)").font(.z(size: 10, weight: .semibold)).foregroundStyle(Z.muted)
                        .padding(.horizontal, 4).frame(height: 15).background(Z.raised, in: RoundedRectangle(cornerRadius: 4))
                        .help(codes.dropFirst().map { model.sphereTitle(ProjectCode($0)) }.joined(separator: ", "))
                }
            }
        }
    }

    private func stateBadge(_ s: SourceRow.State) -> some View {
        Badge(text: s.label, tint: tone(s.tone))
    }

    private func tone(_ t: String) -> Color {
        switch t {
        case "green": return Z.green
        case "yellow": return Z.yellow
        case "red": return Z.red
        default: return Z.faint
        }
    }

    /// Одна дія в рядку — там, де живе причина: вхід, ключ, «Брати в збір».
    @ViewBuilder private func rowAction(_ r: SourceRow) -> some View {
        switch r.state {
        case .needsLogin where r.origin.hasPrefix("claude.ai"):
            LinkButton(title: "Увійти") { NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/connectors")!) }
        case .failed(let e) where r.kind == .script:
            if let id = r.moduleId, (e ?? "").contains("ключ") {
                LinkButton(title: "Додати ключ") { ModuleSettingsRoute.shared.open(id, model: model) }
            }
        case .notCollected where r.kind == .claude:
            LinkButton(title: "Брати в збір") { bindName(r.id, role: r.role) { $0.enabled = true } }
        default:
            EmptyView()
        }
    }

    /// SET-03i (5): «Ще 3 конектори» розгорнуто — «Брати в збір» з роллю з каталогу.
    private func othersCard(_ others: [SourceRow]) -> some View {
        SCard("Інші конектори Claude Code · не в зборі", link: ("Згорнути", { ui.showOthers = false })) {
            ForEach(others) { r in
                HStack(spacing: 10) {
                    Image(systemName: icon(r)).font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(r.title).font(.z(size: 13, weight: .semibold))
                        Text(r.origin.components(separatedBy: " · ").first.map { "\($0) · " + SourceRole.title(r.role).lowercased() } ?? r.origin)
                            .font(.z(size: 11)).foregroundStyle(Z.muted)
                    }
                    Spacer()
                    stateBadge(.notCollected)
                    Button("Брати в збір") { bindName(r.id, role: r.role) { $0.enabled = true } }.buttonStyle(PillButtonStyle())
                }
                .padding(.horizontal, 16).padding(.vertical, 7)
            }
            SHint("«Брати в збір» — запис у sources[] з роллю; невідома роль — «інше», агент спитає, що брати. Сам конектор не чіпаю.")
                .padding(EdgeInsets(top: 4, leading: 16, bottom: 12, trailing: 16))
        }
    }

    /// «Як розкладати: згадки і відповіді мені · нерозкладене — вчитись з моїх правок · Змінити…».
    @ViewBuilder private var layoutCard: some View {
        if ui.layoutOpen {
            SCard("Як розкладати", link: ("Готово", { ui.layoutOpen = false })) {
                SRow("Що брати") {
                    VStack(alignment: .leading, spacing: 4) {
                        SSegmented(options: [("mentions", "згадки і відповіді мені"), ("all", "усе нове")], selection: Binding(
                            get: { model.config.zvodka?.take ?? "mentions" },
                            set: { v in model.updateConfig { c in var z = c.zvodka ?? .init(); z.take = v; c.zvodka = z } }))
                        SHint("для кожного джерела можна інакше — на його сторінці")
                    }
                }
                SRow("Нерозкладене", last: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        SSwitch("вчитись з моїх правок", isOn: Binding(
                            get: { model.config.zvodka?.learn ?? true },
                            set: { v in model.updateConfig { c in var z = c.zvodka ?? .init(); z.learn = v; c.zvodka = z } }))
                        SHint("що агент не розклав — в Inbox без сфери; коли ти вибираєш сферу, він запам'ятовує")
                    }
                }
            }
        } else {
            HStack(spacing: 6) {
                Text("Як розкладати:").foregroundStyle(Z.muted)
                Text((model.config.zvodka?.take ?? "mentions") == "all" ? "усе нове" : "згадки і відповіді мені").fontWeight(.semibold)
                Text("· нерозкладене — " + ((model.config.zvodka?.learn ?? true) ? "вчитись з моїх правок" : "в Inbox без сфери")).foregroundStyle(Z.muted)
                Spacer()
                LinkButton(title: "Змінити…") { ui.layoutOpen = true }
            }
            .font(.z(size: 12))
            .padding(.horizontal, 4)
        }
    }

    private func icon(_ r: SourceRow) -> String {
        if r.kind == .script { return "curlybraces" }
        if r.id.hasPrefix("folder:") { return "folder" }
        let role = r.role
        return ZvodkaStrip.icon(role == "chats" ? (r.title.lowercased().contains("telegram") ? "telegram" : "slack") : role == "mail" ? "mail" : role == "meetings" ? "meetings" : role == "calendar" ? "calendar" : role == "tasks" ? "jira" : "other")
    }

    /// Запис `sources[]` за іменем (сервер, папка, `module:<id>`): немає — створити з роллю.
    private func bindName(_ name: String, role: String, _ change: (inout LebaseConfig.SourceBinding) -> Void) {
        model.updateConfig { c in
            var b = c.sources.first { $0.name == name } ?? .init(name: name, role: role, enabled: true)
            change(&b)
            c.sources.removeAll { $0.name == name }
            c.sources.append(b)
        }
    }

    // MARK: SET-03j / SET-03k — сторінка джерела

    private func detailPage(_ r: SourceRow, board: SourcesBoard) -> some View {
        let b = model.config.sources.first { $0.name == r.id }
        // SET-03j (980 pt): шапка з плиткою, далі дві рівні колонки — ліворуч що взяв і підключення, праворуч що читати і куди класти.
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon(r)).font(.z(size: 16)).foregroundStyle(Z.text2)
                    .frame(width: 40, height: 40).background(Z.raised, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    LinkButton(title: "‹ Джерела") { ui.detail = nil }
                    HStack(spacing: 10) {
                        Text(r.title).font(.z(size: 20, weight: .bold)).lineLimit(1)
                        SourceStateLabel(text: r.state.label, tint: tone(r.state.tone)) { EmptyView() }
                        Badge(text: r.kind.badge, tint: r.kind == .claude ? Z.blue : r.kind == .builtin ? Z.green : Z.accentText)
                    }
                    Text(detailOrigin(r)).font(.z(size: 12)).foregroundStyle(Z.muted)
                }
            }
            detailProblem(r)
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 14) {
                    takenCard(r)
                    connectionCard(r, binding: b)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                VStack(alignment: .leading, spacing: 14) {
                    if r.kind == .claude || r.id == TelegramSetup.serverName { readCard(r, binding: b) }
                    placeCard(r, binding: b)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
            }
            .environment(\.sRowLabelWidth, 84)
            bottomAction(r, binding: b)
        }
    }

    private func detailOrigin(_ r: SourceRow) -> String {
        switch r.kind {
        case .claude: return r.origin + " · читає агент під час збору"
        case .builtin: return r.id.hasPrefix("folder:") ? "вбудоване · Збір читає нові файли напряму" : "вбудоване · " + r.origin
        case .script: return "скрипт · " + r.origin + " · написав агент"
        }
    }

    /// Причина й одна дія — як у модулях (MOD-09a): ключ → «Додати ключ», скрипт → «Полагодити з агентом», вхід → «Увійти».
    @ViewBuilder private func detailProblem(_ r: SourceRow) -> some View {
        if case .failed(let e) = r.state {
            notice(tone: Z.red, bold: r.kind == .script ? "Не вдалося оновити." : "Збір не прочитав.", text: e ?? "") {
                if let id = r.moduleId, let m = manifest(id) {
                    switch ModuleScriptFix.action(for: model.moduleSyncLog[id]?.first) {
                    case .addSecret:
                        Button("Додати ключ") { ModuleSettingsRoute.shared.open(id, model: model) }.buttonStyle(PillButtonStyle(primary: true))
                    case .agent(let req):
                        Button("Полагодити з агентом") { model.fixModuleScript(m, request: req) }.buttonStyle(PillButtonStyle())
                    default:
                        EmptyView()
                    }
                }
            }
        } else if r.state == .needsLogin {
            notice(tone: Z.yellow, bold: "Вхід застарів.", text: "Збір пропускає джерело, доки не увійдеш знову.") {
                if r.origin.hasPrefix("claude.ai") {
                    Button("Увійти в claude.ai") { NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/connectors")!) }
                        .buttonStyle(PillButtonStyle(primary: true))
                }
            }
        } else if r.state == .subscriptionOnly {
            notice(tone: Z.yellow, bold: "Лише з підпискою.", text: "Агент іде через API-ключ — цього конектора він не бачить.") {
                LinkButton(title: "Агент →") { SettingsOpener.open(section: .agent) }
            }
        }
    }

    /// «ЩО ВЗЯВ ОСТАННІЙ ЗБІР»: підсумок і до трьох знахідок з цього джерела.
    private func takenCard(_ r: SourceRow) -> some View {
        let run = model.latestZvodka?.run
        let found = run.map { SourcesBoard.findings(for: r, in: $0) } ?? []
        let when = (run?.finishedAt ?? run?.startedAt).map { DateFormats.HHmm.string(from: $0) }
        return SCard("Що взяв останній збір", link: run == nil ? nil : ("Прогони збору →", { model.showZvodka() })) {
            VStack(alignment: .leading, spacing: 8) {
                if run == nil {
                    Text("Збору ще не було.").font(.z(size: 13)).foregroundStyle(Z.muted)
                } else {
                    let line = run.flatMap { rn in SourcesBoard.match(r, in: rn).map { SourcesBoard.readLine(r, $0, run: rn) } } ?? "це джерело не читав"
                    (Text(when.map { "\($0) — " } ?? "").fontWeight(.semibold) + Text(line))
                        .font(.z(size: 13))
                    // SET-03k: останній збір нового не взяв — рядок про попередній, що взяв: «вчора 18:20 — 2 знахідки: …».
                    if found.isEmpty, let prev = previousTake(r) {
                        (Text(prev.when + " — ").fontWeight(.semibold) + Text(prev.text)).font(.z(size: 13)).foregroundStyle(Z.text2).lineLimit(2)
                    }
                    // SET-03j (980 pt): у два рядки — текст, під ним канал · сфера · результат.
                    ForEach(found.prefix(3)) { f in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.title).font(.z(size: 13)).lineLimit(1)
                            HStack(spacing: 6) {
                                if let s = f.source { Text(s).lineLimit(1) }
                                if let p = f.project {
                                    if f.source != nil { Text("·") }
                                    Circle().fill(model.sphereColor(ProjectCode(p))).frame(width: 6, height: 6)
                                    Text(model.sphereTitle(ProjectCode(p))).foregroundStyle(Z.text2).lineLimit(1)
                                }
                                Spacer(minLength: 6)
                                Text(SourcesBoard.outcome(f)).font(.z(size: 11, weight: .semibold))
                                    .foregroundStyle(f.status == .rejected ? Z.faint : f.status == .proposed ? Z.yellow : Z.green)
                            }
                            .font(.z(size: 11)).foregroundStyle(Z.faint)
                        }
                    }
                    if found.count > 3 { SHint("ще \(found.count - 3) — у «Прогони збору»") }
                }
            }
            .padding(EdgeInsets(top: 8, leading: 16, bottom: 14, trailing: 16))
        }
    }

    /// SET-03k: попередній прогін, де це джерело щось дало: «вчора 18:20», «2 знахідки: «…», «…»».
    private func previousTake(_ r: SourceRow) -> (when: String, text: String)? {
        for e in model.zvodkaRuns.dropFirst() {
            let f = SourcesBoard.findings(for: r, in: e.run)
            guard !f.isEmpty, let d = e.run.finishedAt ?? e.run.startedAt else { continue }
            let day = Calendar.local.isDateInToday(d) ? "" : Calendar.local.isDateInYesterday(d) ? "вчора " : DateFormats.ddMM.string(from: d) + " "
            let names = f.prefix(2).map { "«\($0.title.count > 40 ? String($0.title.prefix(40)) + "…" : $0.title)»" }.joined(separator: ", ")
            return (day + DateFormats.HHmm.string(from: d), "\(f.count) \(Plural.uk(f.count, "знахідка", "знахідки", "знахідок")): \(names)")
        }
        return nil
    }

    /// «ПІДКЛЮЧЕННЯ» — свій блок для кожного виду.
    @ViewBuilder private func connectionCard(_ r: SourceRow, binding b: LebaseConfig.SourceBinding?) -> some View {
        if r.id == TelegramSetup.serverName && r.kind == .builtin {
            TelegramSourceCard { nb in saveTelegram(nb) }
        } else if r.kind == .script, let id = r.moduleId, let m = manifest(id) {
            scriptCard(m)
        } else {
            SCard("Підключення") {
                if r.kind == .claude {
                    SRow("Звідки") {
                        VStack(alignment: .leading, spacing: 4) {
                            if r.origin.hasPrefix("claude.ai") {
                                Text("конектор claude.ai — вхід і доступи живуть у Claude").font(.z(size: 13))
                                LinkButton(title: "Відкрити конектори claude.ai") { NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/connectors")!) }
                            } else {
                                SValue((model.mcpServers ?? []).first { $0.name == r.server }?.target ?? r.origin)
                            }
                        }
                    }
                } else {
                    // SET-03k: «Змінити…» — інша папка, правила й сфери лишаються; «Файли» — що в ній.
                    SRow("Шлях") {
                        HStack(spacing: 8) {
                            SValue(r.origin)
                            if r.id.hasPrefix("folder:") { LinkButton(title: "Змінити…") { changeFolder(r) }.fixedSize() }
                        }
                    }
                    if r.id.hasPrefix("folder:") {
                        let path = String(r.id.dropFirst("folder:".count))
                        SRow("Файли") {
                            Text(ui.folderFiles[path]?.label ?? "рахую…").font(.z(size: 13)).foregroundStyle(ui.folderFiles[path] == nil ? Z.muted : Z.text)
                                .onAppear {
                                    guard ui.folderFiles[path] == nil else { return }
                                    let full = (path as NSString).expandingTildeInPath
                                    Task.detached(priority: .utility) {
                                        let f = FolderFiles.scan(full) ?? FolderFiles(count: 0, exts: [], subfolders: false, partial: false)
                                        await MainActor.run { ui.folderFiles[path] = f }
                                    }
                                }
                        }
                    }
                }
                SRow("Роль") {
                    VStack(alignment: .leading, spacing: 4) {
                        SDropdown(value: SourceRole.title(b?.role ?? r.role), items: SourceRole.all.map { ($0.id, $0.title) }) { v in
                            bindName(r.id, role: r.role) { $0.role = v }
                        }
                        if let note = SourceCatalog.roleNote[b?.role ?? r.role] { SHint(note) }
                    }
                }
                if r.kind == .claude {
                    SRow("Брати в збір", last: true) {
                        VStack(alignment: .leading, spacing: 4) {
                            SSwitch(r.state == .notCollected ? "не читає" : "читає", isOn: Binding(
                                get: { r.state != .notCollected },
                                set: { v in bindName(r.id, role: r.role) { $0.enabled = v } }))
                            SHint("вимкнеш — конектор лишиться в Claude, Lebase просто не читатиме")
                        }
                    }
                } else {
                    Color.clear.frame(height: 4)
                }
            }
        }
    }

    /// SET-03k «Скрипт»: розклад, що забирає, ключ, мережа, журнал і «Запустити зараз».
    private func scriptCard(_ m: ModuleManifest) -> some View {
        let log = Array((model.moduleSyncLog[m.id] ?? []).prefix(2))
        let failed = log.first?.ok == false
        return VStack(spacing: 12) {
            scriptMain(m, log: log, failed: failed)
            // SET-03k: остання спроба впала — журнал окремою карткою під скриптом.
            if failed { SCard("Журнал") { journal(m, log: log) } }
        }
    }

    private func scriptMain(_ m: ModuleManifest, log: [ModuleSyncEntry], failed: Bool) -> some View {
        let missing = ModuleSecrets.missing(module: m.id, m.declaredSecrets)
        return SCard("Скрипт", link: ("Відкрити модуль", { model.openModule(m.id) })) {
            SRow("Розклад") {
                Text(SourcesBoard.everyLabel(m.sync?.every ?? "manual")).font(.z(size: 13))
            }
            if let t = m.source?.takes { SRow("Забирає") { Text(t).font(.z(size: 13)) } }
            if !m.declaredSecrets.isEmpty {
                SRow("Ключ") {
                    HStack(spacing: 8) {
                        Text(missing.isEmpty ? "у Keychain" : "немає — дані не оновлюються").font(.z(size: 13))
                            .foregroundStyle(missing.isEmpty ? Z.text : Z.yellow)
                        LinkButton(title: missing.isEmpty ? "Змінити" : "Додати") { ModuleSettingsRoute.shared.open(m.id, model: model) }
                    }
                }
            }
            SRow("Мережа", last: failed) { Text(m.net.isOn ? "лише " + m.net.label : "без мережі").font(.z(size: 13)) }
            if !failed { journal(m, log: log) }
        }
    }

    private func journal(_ m: ModuleManifest, log: [ModuleSyncEntry]) -> some View {
            SRow("Журнал", last: true) {
                VStack(alignment: .leading, spacing: 6) {
                    if log.isEmpty { Text("ще не запускався").font(.z(size: 12)).foregroundStyle(Z.muted) }
                    ForEach(Array(log.enumerated()), id: \.offset) { _, e in
                        HStack(spacing: 8) {
                            Text(e.ok ? "✓" : "✗").foregroundStyle(e.ok ? Z.green : Z.red)
                            Text(DateFormats.HHmm.string(from: e.at)).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.muted)
                            Text(e.note).font(.z(size: 12)).lineLimit(1)
                        }
                    }
                    HStack(spacing: 8) {
                        Button("Запустити зараз") { model.syncModule(m) }.buttonStyle(PillButtonStyle())
                            .disabled(model.syncStatus(for: m).running)
                        Button("Змінити словами") { model.openModule(m.id) }.buttonStyle(PillButtonStyle())
                            .help("Відкриє модуль — там «✎ Змінити»")
                    }
                    .padding(.top, 2)
                }
            }
    }

    /// SET-03k «Змінити…» шлях папки: той самий запис з новим `folder:<шлях>` (роль, сфери, правила — ті самі).
    private func changeFolder(_ r: SourceRow) {
        let p = NSOpenPanel()
        p.canChooseFiles = false; p.canChooseDirectories = true; p.prompt = "Вибрати"
        p.directoryURL = URL(fileURLWithPath: (String(r.id.dropFirst("folder:".count)) as NSString).expandingTildeInPath)
        NSApp.activate(ignoringOtherApps: true)
        guard p.runModal() == .OK, let u = p.url else { return }
        let new = "folder:" + (u.path as NSString).abbreviatingWithTildeInPath
        guard new != r.id else { return }
        model.updateConfig { c in
            guard let i = c.sources.firstIndex(where: { $0.name == r.id }) else { return }
            c.sources[i].name = new
        }
        ui.detail = new
    }

    /// Ролі, де є канали / папки, з яких можна вибрати (SET-03j).
    static func hasChannels(_ role: String) -> Bool { ["chats", "mail"].contains(role) }

    /// «ЩО ЧИТАТИ»: «Брати» для цього джерела.
    private func readCard(_ r: SourceRow, binding b: LebaseConfig.SourceBinding?) -> some View {
        SCard("Що читати") {
            SRow("Брати", last: !Self.hasChannels(r.role)) {
                VStack(alignment: .leading, spacing: 4) {
                    SSegmented(options: [("", "як у збору"), ("mentions", "згадки"), ("all", "усе нове")], selection: Binding(
                        get: { b?.take ?? "" }, set: { v in bindName(r.id, role: r.role) { $0.take = v.isEmpty ? nil : v } }))
                    SHint("зараз у збору: " + ((model.config.zvodka?.take ?? "mentions") == "all" ? "усе нове" : "згадки і відповіді мені"))
                }
            }
            // SET-03j «Канали»: лише перелічені; порожньо — усі, де ти є (поле `only` у config.json, скіл Збору v6).
            if Self.hasChannels(r.role) {
                SRow(r.role == "mail" ? "Папки" : "Канали", last: true) {
                    SourceChannelsRow(row: r, only: Binding(get: { b?.only }, set: { v in bindName(r.id, role: r.role) { $0.only = v } }))
                }
            }
        }
    }

    /// «КУДИ КЛАСТИ»: правила «що → сфера», «Решта», «+ Правило».
    private func placeCard(_ r: SourceRow, binding b: LebaseConfig.SourceBinding?) -> some View {
        let routes = b?.routes ?? []
        let learn = model.config.zvodka?.learn ?? true
        return SCard("Куди класти" + (learn ? " · агент вчиться з твоїх правок" : "")) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(routes) { rt in
                    HStack(spacing: 8) {
                        TextField("", text: Binding(get: { rt.match }, set: { v in setRoute(r, rt.id) { $0.match = v } }),
                                  prompt: Text(r.kind == .claude ? "#канал, папка «Робота», акаунт…" : "папка, чат, тип запису…"))
                            .textFieldStyle(ZFieldStyle()).lineLimit(1).truncationMode(.tail)
                        Image(systemName: "chevron.right").font(.z(size: 9, weight: .semibold)).foregroundStyle(Z.faint)
                        sphereMenu(rt.sphere) { v in setRoute(r, rt.id) { $0.sphere = v } }
                        Button { bindName(r.id, role: r.role) { $0.routes?.removeAll { $0.id == rt.id } } } label: { Image(systemName: "xmark") }
                            .buttonStyle(IconButtonStyle()).accessibilityLabel("Прибрати правило")
                    }
                }
                HStack(spacing: 10) {
                    Text(routes.isEmpty ? "Усе" : "Решта").font(.z(size: 13)).foregroundStyle(Z.text2).frame(width: 60, alignment: .leading)
                    sphereMenu(b?.spheres.first) { v in bindName(r.id, role: r.role) { $0.spheres = v.map { [$0] } ?? [] } }
                    Spacer()
                    LinkButton(title: "+ Правило") { bindName(r.id, role: r.role) { x in x.routes = (x.routes ?? []) + [.init(match: "")] } }
                }
                SHint("Зміни одразу в .lebase/config.json — версія «налаштування: сфери і джерела».")
            }
            .padding(EdgeInsets(top: 8, leading: 16, bottom: 14, trailing: 16))
        }
    }

    private func setRoute(_ r: SourceRow, _ id: String, _ change: @escaping (inout LebaseConfig.SourceBinding.Route) -> Void) {
        bindName(r.id, role: r.role) { x in
            guard var rs = x.routes, let i = rs.firstIndex(where: { $0.id == id }) else { return }
            change(&rs[i]); x.routes = rs
        }
    }

    /// Тиха дія внизу за видом: конектор — «Не читати в Lebase…», свій MCP / Telegram — «Відʼєднати…»,
    /// папка — «Прибрати», скрипт — «Не брати в збір».
    @ViewBuilder private func bottomAction(_ r: SourceRow, binding b: LebaseConfig.SourceBinding?) -> some View {
        HStack(spacing: 10) {
            switch r.kind {
            case .script:
                SHint("Модуль лишається — Збір просто не читатиме")
                Spacer()
                Button(r.state == .notCollected ? "Брати в збір" : "Не брати в збір") {
                    let on = r.state == .notCollected
                    bindName(r.id, role: r.role) { $0.enabled = on }
                }
                .buttonStyle(PillButtonStyle())
            case .builtin where r.id.hasPrefix("folder:"):
                SHint("Файли не чіпаю — лише читаю")
                Spacer()
                Button("Прибрати") {
                    ui.detail = nil
                    confirmDisconnect(SourceDisconnect.plan(name: r.id, binding: b, hasSecret: false))
                }
                .buttonStyle(PillButtonStyle())
            default:
                if let srv = (model.mcpServers ?? []).first(where: { $0.name == r.server }) {
                    let d = plan(srv)
                    SHint(d.kind == .foreign ? "Конектор лишається в Claude — Lebase просто перестане читати"
                                             : "Свій сервер Lebase — «Відʼєднати» прибирає сервер і токен або сесію")
                    Spacer()
                    Button(d.kind == .foreign ? "Не читати в Lebase…" : "Відʼєднати…") { confirmDisconnect(d) }
                        .buttonStyle(PillButtonStyle())
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private func manifest(_ id: String) -> ModuleManifest? { model.modules.first { $0.manifest?.id == id }?.manifest }

    private struct DisconnectBox: Identifiable { let plan: SourceDisconnect; var id: String { plan.name } }

    /// Папка — одразу; решта — через підтвердження SET-03c.
    private func confirmDisconnect(_ d: SourceDisconnect) {
        if d.needsConfirm { ui.revoke = false; ui.disconnectError = nil; ui.disconnect = d } else { runDisconnect(d) }
    }

    private func plan(_ srv: McpServer) -> SourceDisconnect {
        SourceDisconnect.plan(name: srv.name, server: srv, binding: binding(srv),
                              hasSecret: Secrets.list().contains { $0.source == srv.name })
    }

    private func runDisconnect(_ d: SourceDisconnect) {
        let revoke = ui.revoke
        model.disconnectSource(d) { err in
            ui.disconnect = nil
            ui.editing.remove(d.name)
            ui.disconnectError = err
            ui.disconnectLog = false
            ui.doneWork?.cancel()
            // SET-03c «Після» (21.11): тост аппки — у вікні Налаштувань, поки воно активне; «Підключити знову» — дія тосту.
            // SET-03d: жовта помилка `claude mcp remove` лишається плашкою в розділі, поки не скопіюєш команду чи не відʼєднаєш інше.
            if err == nil {
                ui.disconnected = nil
                model.showToast(d.doneText, action: ToastAction(title: "Підключити знову", shortcut: nil) { reconnect(d) })
            } else {
                ui.disconnected = d
            }
            if revoke, let u = d.revokeURL.flatMap(URL.init(string:)) { NSWorkspace.shared.open(u) }
        }
    }

    /// SET-03c «Після»: «● Slack ACME відʼєднано · токен видалено · Підключити знову» — 5 с угорі розділу.
    /// SET-03d: `claude mcp remove` упав — жовта плашка з «лог» і «Скопіювати команду».
    @ViewBuilder private func disconnectedBanner(_ d: SourceDisconnect) -> some View {
        if let e = ui.disconnectError {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("!").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.yellow)
                    Text(d.removeFailedTitle).font(.z(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                    LinkButton(title: "лог") { ui.disconnectLog.toggle() }
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.yellow.opacity(0.35)))
                if ui.disconnectLog {
                    Text(e).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                (Text("Lebase перестала читати джерело; сам сервер лишився в конфігу Claude Code. Прибрати вручну: ")
                 + Text(d.manualRemoveCommand).font(.z(size: 12, design: .monospaced))
                 + Text(" — кнопка «Скопіювати команду»."))
                    .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                Button("Скопіювати команду") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(d.manualRemoveCommand, forType: .string)
                    model.showToast("Скопійовано: \(d.manualRemoveCommand)")
                }
            }
            .padding(14)
            .surface(14)
        } else {
            HStack(spacing: 10) {
                Circle().fill(Z.green).frame(width: 7, height: 7)
                Text(d.doneText).font(.z(size: 13))
                Spacer()
                LinkButton(title: "Підключити знову") { reconnect(d) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .surface(12)
        }
    }

    /// Чужий сервер і папка — повертаємо запис як був; свій — форма «Свій MCP-сервер» з назвою і роллю (токен — заново).
    private func reconnect(_ d: SourceDisconnect) {
        ui.disconnected = nil; ui.doneWork?.cancel()
        if d.kind == .ownMcp {
            ui.name = d.name; ui.role = d.previous?.role ?? "tasks"; ui.command = ""; ui.message = nil
            ui.adding = true; ui.customOpen = true
        } else {
            model.updateConfig { d.restore(&$0) }
        }
    }

    // SET-03c
    private func disconnectSheet(_ d: SourceDisconnect) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Налаштування → Сфери і джерела → \(d.title)" + (d.origin.map { " · \($0)" } ?? "")).font(.z(size: 11)).foregroundStyle(Z.faint)
            Text(d.confirmTitle).font(.z(size: 17, weight: .bold))
            if let lead = d.foreignLead {
                // SET-03d: чужий конектор Lebase не видаляє — лише перестає читати.
                (Text(lead + " ") + Text(SourceDisconnect.foreignKeeps).foregroundColor(Z.text).fontWeight(.semibold)
                 + Text(SourceDisconnect.foreignTail))
                    .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            } else {
            VStack(alignment: .leading, spacing: 6) {
                Text("Що зміниться:").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.muted)
                ForEach(d.lines { model.sphereTitle(ProjectCode($0)) }, id: \.self) { l in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("·").foregroundStyle(Z.faint)
                        Text(l).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.z(size: 13)).foregroundStyle(Z.text2)
                }
            }
            }
            // SET-03c: «Також відкликати доступ у <сервіс> (відкрию …)» — після відʼєднання відкриваємо сторінку доступів сервісу.
            if let label = d.revokeLabel {
                Toggle(isOn: $ui.revoke) { Text(label).font(.z(size: 12)) }.toggleStyle(.checkbox)
            }
            HStack {
                Spacer()
                Button("Скасувати") { ui.disconnect = nil }.keyboardShortcut(.cancelAction)
                if d.kind == .foreign {
                    // SET-03d: нічого не видаляє — звичайна головна дія.
                    Button(d.confirmButton) { runDisconnect(d) }.buttonStyle(PillButtonStyle(primary: true))
                } else {
                    // Червона, бо доступ доведеться давати заново (макет SET-03c).
                    Button { runDisconnect(d) } label: {
                        Text(d.confirmButton).font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.onAccent)
                            .padding(.horizontal, 12).frame(height: 28).background(Z.red, in: Capsule()).contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(22)
        .frame(width: 520)
        .background(Z.window)
        .foregroundStyle(Z.text)
    }

    static let collectRoles: Set<String> = ["meetings", "chats", "mail", "calendar", "tasks"]

    private func binding(_ srv: McpServer) -> LebaseConfig.SourceBinding? { model.config.sources.first { $0.name == srv.name } }

    /// Збір читає джерело: явно увімкнено, або без запису — роль, з якої буває нове для мене.
    private func isOn(_ srv: McpServer) -> Bool { Self.collects(srv, binding(srv)) }

    /// Без запису в конфігу збір читає лише підключені джерела тих ролей, звідки буває нове для мене.
    static func collects(_ srv: McpServer, _ b: LebaseConfig.SourceBinding?) -> Bool { SourcesBoard.collects(srv, b) }

    private func icon(_ srv: McpServer) -> String {
        let role = binding(srv)?.role ?? srv.guessedRole
        return ZvodkaStrip.icon(role == "chats" ? (srv.title.lowercased().contains("telegram") ? "telegram" : "slack") : role == "mail" ? "mail" : role == "meetings" ? "meetings" : role == "calendar" ? "calendar" : role == "tasks" ? "jira" : "other")
    }

    private func sphereLabel(_ code: String?) -> some View {
        HStack(spacing: 6) {
            if let c = code {
                Circle().fill(model.sphereColor(ProjectCode(c))).frame(width: 8, height: 8)
                Text(model.sphereTitle(ProjectCode(c))).font(.z(size: 13))
            } else {
                Text("за змістом").font(.z(size: 13)).foregroundStyle(Z.muted)
            }
        }
    }

    private func sphereMenu(_ current: String?, _ set: @escaping (String?) -> Void) -> some View {
        Menu {
            Button("за змістом") { set(nil) }
            Divider()
            ForEach(model.spheres.filter { !$0.isArchived }) { sp in Button(sp.title) { set(sp.code) } }
        } label: { sphereLabel(current) }
            .menuStyle(.borderlessButton).fixedSize()
    }

    private func setRoute(_ srv: McpServer, _ id: String, _ change: @escaping (inout LebaseConfig.SourceBinding.Route) -> Void) {
        bind(srv) { x in
            guard var rs = x.routes, let i = rs.firstIndex(where: { $0.id == id }) else { return }
            change(&rs[i]); x.routes = rs
        }
    }

    private func status(_ s: McpServer.Status) -> some View {
        let (t, c): (String, Color) = {
            switch s {
            case .connected: return ("підключено", Z.green)
            case .needsAuth: return ("треба увійти", Z.yellow)
            case .failed: return ("не відповідає", Z.red)
            case .notConfigured: return ("не налаштовано", Z.faint)
            case .unknown: return ("?", Z.faint)
            case .subscriptionOnly: return ("лише з підпискою", Z.yellow)
            }
        }()
        return Text(t).font(.z(size: 11, weight: .semibold)).foregroundStyle(c)
    }

    private func bind(_ srv: McpServer, _ change: (inout LebaseConfig.SourceBinding) -> Void) {
        model.updateConfig { c in
            var b = c.sources.first { $0.name == srv.name }
                ?? .init(name: srv.name, role: srv.guessedRole, enabled: Self.collectRoles.contains(srv.guessedRole))
            change(&b)
            c.sources.removeAll { $0.name == srv.name }
            c.sources.append(b)
        }
    }

    /// Макет «Джерела → Додати джерело»: каталог за ролями (готовий конектор / через MCP / папка з файлами), пошук,
    /// свій MCP-сервер і «Немає в списку? — опиши словами».
    private var addCard: some View {
        let servers = model.mcpServers ?? []
        let found = SourceCatalog.search(ui.catalogQuery)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("ДОДАТИ ДЖЕРЕЛО").font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.muted)
                Spacer()
                TextField("", text: $ui.catalogQuery, prompt: Text("Знайти: Notion, Linear, Teams…")).textFieldStyle(ZFieldStyle()).frame(width: 240)
                Button { ui.adding = false } label: { Image(systemName: "xmark") }.buttonStyle(IconButtonStyle()).accessibilityLabel("Закрити")
            }
            .padding(EdgeInsets(top: 10, leading: 16, bottom: 8, trailing: 12))
            // SET-03m: вид = група, в яку джерело ляже на SET-03h.
            HStack {
                SSegmented(options: [("", "Усі"), ("claude", "Через Claude"), ("builtin", "Вбудовані"), ("script", "Скрипти")], selection: Binding(
                    get: { ui.catalogKind?.rawValue ?? "" }, set: { ui.catalogKind = SourceKind(rawValue: $0) }))
                Spacer()
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
            if ui.catalogQuery.trimmed.isEmpty {
                FlowRow {
                    ForEach(SourceRole.all, id: \.id) { r in
                        Chip(title: r.title, selected: ui.catalogRole == r.id) { ui.catalogRole = r.id }
                    }
                }
                .padding(.horizontal, 16)
                if let note = SourceCatalog.roleNote[ui.catalogRole] {
                    Text(note).font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Z.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 10)).padding(.horizontal, 16).padding(.top, 10)
                }
            }
            let all: [(role: String, item: SourceCatalogItem)] = ui.catalogQuery.trimmed.isEmpty
                ? (SourceCatalog.items[ui.catalogRole] ?? []).map { (ui.catalogRole, $0) } : found
            let list = all.filter { ui.catalogKind == nil || SourceKind.of($0.item) == ui.catalogKind }
            VStack(spacing: 0) {
                ForEach(list, id: \.item.id) { role, it in
                    HStack(spacing: 12) {
                        Text(it.letter).font(.z(size: 12, weight: .bold)).frame(width: 32, height: 32)
                            .background(Z.raised, in: RoundedRectangle(cornerRadius: 8)).foregroundStyle(Z.text2)
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 8) {
                                Text(it.name).font(.z(size: 13, weight: .semibold))
                                let kind = SourceKind.of(it)
                                Badge(text: kind.badge, tint: kind == .claude ? Z.blue : Z.green)
                            }
                            Text(it.about).font(.z(size: 12)).foregroundStyle(Z.muted)
                        }
                        Spacer()
                        if it.isConnected(in: servers) { Text("підключено").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.green) }
                        else { Button("Підключити") { connect(it, role: role) } }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 9)
                    Rectangle().fill(Z.hairline).frame(height: 1).padding(.leading, 60)
                }
                if list.isEmpty && !ui.catalogQuery.trimmed.isEmpty {
                    // SET-03m: пошук без результату → SET-03f з назвою в полі.
                    VStack(spacing: 8) {
                        Text("У каталозі немає «\(ui.catalogQuery.trimmed)»").font(.z(size: 14, weight: .semibold))
                        Text("Перевірю підключені конектори, MCP-реєстр і API «\(ui.catalogQuery.trimmed)». Готового немає — напишу скрипт.")
                            .font(.z(size: 12)).foregroundStyle(Z.muted).multilineTextAlignment(.center)
                        Button("Знайти за хвилину") { quickSearch(ui.catalogQuery.trimmed) }.buttonStyle(PillButtonStyle(primary: true))
                    }
                    .padding(18).frame(maxWidth: .infinity)
                } else if list.isEmpty {
                    Text(ui.catalogKind == .script ? "Скрипт-джерела пише агент — «Немає в списку?» нижче." : "У цій ролі такого виду немає.")
                        .font(.z(size: 12)).foregroundStyle(Z.muted).padding(16)
                }
            }
            .padding(.top, 6)
            Button { ui.customOpen.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "terminal").frame(width: 32, height: 32).background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text("Свій MCP-сервер").font(.z(size: 13, weight: .semibold))
                            Badge(text: "через Claude", tint: Z.muted)   // SET-03m: бейдж виду, як у рядків каталогу
                        }
                        Text("вже маєш MCP для свого сервісу — вкажи команду або URL").font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                    Spacer()
                    Image(systemName: ui.customOpen ? "chevron.down" : "chevron.right").font(.z(size: 11)).foregroundStyle(Z.faint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(.horizontal, 16).padding(.vertical, 9)
            if ui.customOpen {
                VStack(alignment: .leading, spacing: 10) {
                    TextField("", text: $ui.name, prompt: Text("Назва: my-crm")).textFieldStyle(ZFieldStyle())
                    SSegmented(options: [(false, "команда"), (true, "URL (HTTP/SSE)")], selection: $ui.isURL)
                    TextField("", text: $ui.command, prompt: Text(ui.isURL ? "https://…/mcp" : "npx -y @acme/crm-mcp --token …"))
                        .textFieldStyle(ZFieldStyle()).font(.z(size: 12, design: .monospaced))
                    HStack(spacing: 10) {
                        Text("Роль джерела").font(.z(size: 12)).foregroundStyle(Z.muted)
                        SSegmented(options: [("tasks", "задачі"), ("chats", "чати"), ("meetings", "міти"), ("other", "інше")], selection: $ui.role)
                    }
                    SHint(ui.isURL ? "Токени — у Keychain, не в базі; сервер за URL входить сам (вхід у браузері)."
                                   : "Токени — у Keychain, не в базі: «--token …» чи «API_KEY=…» з команди Lebase перенесе туди сам, сервер бере його при запуску.")
                    HStack(spacing: 8) {
                        // SET-03r: стан перевірки — запускаю / ✓ запустився за 1,2 с · N інструментів / не запустився · лог.
                        if ui.probing {
                            Circle().fill(Z.muted).frame(width: 7, height: 7)
                            Text("запускаю сервер…").font(.z(size: 12))
                        } else if let p = ui.probe {
                            probeLine(p)
                        } else if let m = ui.message {
                            Text(m.hasPrefix("ok ") ? String(m.dropFirst(3)) : m).font(.z(size: 12)).foregroundStyle(m.hasPrefix("ok") ? Z.green : Z.red).lineLimit(3)
                        }
                        Spacer()
                        // SET-03b: чи сервер відповідає — до запису в Claude.
                        Button(ui.probing ? "перевіряю…" : "Перевірити") {
                            ui.probing = true; ui.message = nil; ui.tools = []; ui.probe = nil
                            model.probeMcp(ui.command, isURL: ui.isURL) { r, tools, secs, log in
                                ui.probing = false; ui.tools = tools; ui.probe = (r, secs, log)
                                ui.take = Set(tools.filter(McpProbe.defaultTake).map(\.name))
                            }
                        }
                        .buttonStyle(PillButtonStyle()).disabled(ui.probing || ui.busy || ui.command.trimmed.isEmpty)
                        if ui.tools.isEmpty {
                            Button(ui.busy ? "додаю…" : "Додати") { add() }.buttonStyle(PillButtonStyle(primary: true)).disabled(ui.busy)
                        }
                    }
                    if !ui.tools.isEmpty {
                        ProbeToolsView(tools: ui.tools, take: $ui.take)
                        HStack(spacing: 8) {
                            if let m = ui.message { Text(m.hasPrefix("ok ") ? String(m.dropFirst(3)) : m).font(.z(size: 12)).foregroundStyle(m.hasPrefix("ok") ? Z.green : Z.red).lineLimit(2) }
                            Spacer()
                            Button("Скасувати") { ui.tools = []; ui.probe = nil; ui.take = [] }
                            // SET-03r: без жодного читального з галочкою — збору нічого брати.
                            Button(ui.busy ? "додаю…" : "Додати") { add() }.buttonStyle(PillButtonStyle(primary: true))
                                .disabled(ui.busy || ui.take.isEmpty)
                        }
                    }
                }
                .padding(EdgeInsets(top: 0, leading: 58, bottom: 12, trailing: 16))
            }
            Button { ui.describeOpen.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "sparkles").foregroundStyle(Z.accentText).frame(width: 32, height: 32).background(Z.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Немає в списку? Знайду за хвилину").font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.accentText)
                        Text("готовий конектор — або напишу скрипт").font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                    Spacer()
                    Image(systemName: ui.describeOpen ? "chevron.down" : "chevron.right").font(.z(size: 11)).foregroundStyle(Z.faint)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).padding(EdgeInsets(top: 4, leading: 16, bottom: ui.describeOpen ? 6 : 14, trailing: 16))
            if ui.describeOpen {
                // SET-03f: назва → готовий конектор (токен у Keychain) або адаптер модулем; без команд і розмови.
                SourceQuickCard(quick: ui.quick)
                .padding(EdgeInsets(top: 0, leading: 58, bottom: 14, trailing: 16))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.hairline))
    }

    /// Готовий конектор — сторінка конекторів claude.ai; MCP — агент знаходить і підключає після «так»; папка — вибрати і прив'язати.
    private func connect(_ it: SourceCatalogItem, role: String) {
        // SET-03o: Jira — вбудоване, свій вхід токеном на сторінці джерела.
        if it.kind == .builtin && it.match.contains("jira-builtin") {
            ui.adding = false
            ui.detail = JiraSourceRoute.id
            return
        }
        // SET-03e: Telegram — свій вхід Lebase у картці, не агент.
        if it.match.contains("telegram") {
            ui.adding = false
            NotificationCenter.default.post(name: .telegramConnect, object: nil)
            return
        }
        switch it.kind {
        case .connector:
            NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/connectors")!)
            model.showToast("Підключи «\(it.name)» на claude.ai, потім «Перевірити ще раз»")
        case .mcp:
            // SET-03f: той самий короткий шлях, що й «Немає в списку?», — не розмова з агентом.
            quickSearch(it.name)
        case .folder:
            let p = NSOpenPanel()
            p.canChooseDirectories = true; p.canChooseFiles = false; p.prompt = "Підключити"
            p.message = "Папка, звідки збір читатиме нові файли (\(it.name.lowercased()))"
            NSApp.activate(ignoringOtherApps: true)
            guard p.runModal() == .OK, let u = p.url else { return }
            let name = "folder:" + u.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
            model.updateConfig { c in
                c.sources.removeAll { $0.name == name }
                c.sources.append(.init(name: name, role: role, enabled: true))
            }
            model.showToast("Папку підключено — збір читатиме нові файли")
        case .builtin:
            ui.adding = false
            ui.detail = JiraSourceRoute.id
        }
    }

    /// SET-03f: розгорнути «Нове джерело за хвилину» і одразу шукати.
    private func quickSearch(_ service: String) {
        ui.describeOpen = true
        ui.quick.query = service
        ui.quick.search(model)
    }

    private func add() {
        ui.busy = true; ui.message = nil
        let skip = ui.tools.filter { !$0.writes && !ui.take.contains($0.name) }.map(\.name)
        model.addMcpSource(name: ui.name, commandOrURL: ui.command, isURL: ui.isURL, role: ui.role, skipTools: skip) { err in
            ui.busy = false
            if let err { ui.message = err } else {
                ui.message = "ok · додано в Claude Code"
                ui.name = ""; ui.command = ""; ui.tools = []; ui.probe = nil; ui.take = []
            }
        }
    }

    /// SET-03r: рядок стану перевірки.
    @ViewBuilder private func probeLine(_ p: (result: McpProbe.Result, seconds: TimeInterval, log: String)) -> some View {
        let secs = String(format: "%.1f", p.seconds).replacingOccurrences(of: ".", with: ",")
        switch p.result {
        case .failed(let why):
            Circle().fill(Z.red).frame(width: 7, height: 7)
            Text(why).font(.z(size: 12)).lineLimit(2)
            if !p.log.trimmed.isEmpty {
                LinkButton(title: "лог") { DiffWindow.show(title: "Лог запуску · \(ui.name.isEmpty ? "MCP" : ui.name)", text: p.log) }.fixedSize()
            }
        case .needsLogin:
            Circle().fill(Z.yellow).frame(width: 7, height: 7)
            Text(p.result.text).font(.z(size: 12)).lineLimit(2)
        case .ok:
            if ui.tools.isEmpty {
                Circle().fill(Z.yellow).frame(width: 7, height: 7)
                Text("запустився, але інструментів немає").font(.z(size: 12))
            } else if ui.tools.allSatisfy(\.writes) {
                Circle().fill(Z.yellow).frame(width: 7, height: 7)
                Text("усі інструменти «пише» — для збору нічого").font(.z(size: 12))
            } else {
                Text("✓").foregroundStyle(Z.green)
                Text("запустився за \(secs) с · \(ui.tools.count) \(Plural.uk(ui.tools.count, "інструмент", "інструменти", "інструментів"))").font(.z(size: 12))
            }
        }
    }
}

extension Notification.Name {
    /// `lebase://settings/sources?source=…` при вже відкритих «Джерелах».
    static let sourcesOpenDetail = Notification.Name("lebase.sourcesOpenDetail")
}
