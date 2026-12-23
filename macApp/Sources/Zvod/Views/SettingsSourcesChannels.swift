import SwiftUI
import ZvodCore

/// SET-03j / SET-03s «Канали · вибрати…» (20.11): «4 вибрано» / «усі, де я є (18) · особисті повідомлення» і поповер.
/// Список каналів знає лише конектор — його приносить агент одним ходом лише з цим сервером (`SourceChannels`),
/// файл `.lebase/sources/<сервер>.channels.json`. Вибране — поле `only` у config.json, як і раніше.
// SET-03j, SET-03s
struct SourceChannelsRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var agent = AppModel.shared.agent
    let row: SourceRow
    @Binding var only: String?
    @StateObject private var open = Flag()
    @StateObject private var snap = ChannelsSnapshot()

    private var server: String { row.server ?? row.id }

    var body: some View {
        let sel = SourceChannels.selected(only: only)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(sel.isEmpty ? SourceChannels.summary(only: nil, snapshot: snap.value, role: row.role) : "\(sel.count) вибрано")
                .font(.z(size: 13)).foregroundStyle(Z.text2).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            Text("·").foregroundStyle(Z.faint)
            LinkButton(title: "вибрати…") { open.on = true }.fixedSize()
                .popover(isPresented: $open.on, arrowEdge: .bottom) {
                    ChannelPicker(row: row, server: server, only: $only, snapshot: snap.value, find: find) { open.on = false }
                        .environmentObject(model)
                }
            Spacer(minLength: 0)
        }
        .onAppear { snap.load(model.lebase.root, server) }
        .onChange(of: SourceChannels.job(server: server, agent: agent)?.running) { _, _ in snap.load(model.lebase.root, server) }
        .onChange(of: agent.history.first?.id) { _, _ in snap.load(model.lebase.root, server) }
    }

    private func find() {
        let path = SourceChannels.file(lebase: model.lebase.root, server: server).path
            .replacingOccurrences(of: model.lebase.root.path + "/", with: "")
        model.runCustom(SourceChannels.prompt(server: server, title: row.title, role: row.role, path: path), from: .settings)
    }
}

@MainActor
final class ChannelsSnapshot: ObservableObject {
    @Published var value: SourceChannels.Snapshot?
    func load(_ root: URL, _ server: String) { value = SourceChannels.load(lebase: root, server: server) }
}

extension SourceChannels {
    /// Хід «знайти канали» для сервера: іде (з часом старту) чи в черзі (індекс).
    @MainActor static func job(server: String, agent: AgentRunner) -> (running: Bool, since: Date?, runId: String?, queueIndex: Int?)? {
        let mine: (AgentJobKind) -> Bool = { if case .custom(let p) = $0 { return Self.server(inPrompt: p) == server }; return false }
        if let r = agent.runs.first(where: { mine($0.record.kind) }) { return (true, r.record.startedAt, r.id, nil) }
        if let i = agent.queue.firstIndex(where: mine) { return (false, nil, nil, i) }
        return nil
    }

    /// Останній завершений хід для сервера впав або нічого не записав — причина для «Ще раз».
    @MainActor static func failure(server: String, agent: AgentRunner, snapshot: Snapshot?) -> String? {
        guard let r = agent.history.first(where: { if case .custom(let p) = $0.kind { return Self.server(inPrompt: p) == server }; return false }) else { return nil }
        if r.status == .error {
            let why = (r.resultText ?? "").split(separator: "\n").first.map(String.init) ?? ""
            return why.isEmpty ? "конектор не відповів" : String(why.prefix(120))
        }
        let fetched = snapshot?.fetchedAt.flatMap { DateFormats.isoMinute.date(from: String($0.prefix(16))) }
        if r.status == .success, fetched.map({ $0 < r.startedAt.addingTimeInterval(-120) }) ?? true { return "агент не записав список" }
        return nil
    }
}

struct ChannelPicker: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var agent = AppModel.shared.agent
    let row: SourceRow
    let server: String
    @Binding var only: String?
    let snapshot: SourceChannels.Snapshot?
    let find: () -> Void
    let done: () -> Void
    @StateObject private var query = TextBox()
    @StateObject private var custom = TextBox()
    @StateObject private var all = Flag()
    /// «лише вибрані» → «усі» і назад: вибір не губиться, поки поповер відкритий.
    @StateObject private var remembered = TextBox()

    var body: some View {
        let sel = SourceChannels.selected(only: only)
        let selSet = Set(sel.map { $0.lowercased() })
        let job = SourceChannels.job(server: server, agent: agent)
        VStack(alignment: .leading, spacing: 8) {
            if let s = snapshot, !s.items.isEmpty {
                radio(row.role == "mail" ? "усі папки" : "усі, де я є (\(s.channelCount))", on: sel.isEmpty) {
                    if !sel.isEmpty { remembered.text = only ?? "" }
                    only = nil
                }
                radio("лише вибрані", on: !sel.isEmpty) {
                    if sel.isEmpty { only = remembered.text.isEmpty ? nil : remembered.text }
                }
                TextField("", text: $query.text, prompt: Text(row.role == "mail" ? "Пошук папки…" : "Пошук каналу…")).textFieldStyle(ZFieldStyle())
                let q = query.text.trimmed
                let known = Set(s.items.map { $0.name.lowercased() })
                // Вибрані, яких немає в новому списку, — лишаються з позначкою «не знайдено».
                let missing = sel.filter { !known.contains($0.lowercased()) }.map { SourceChannels.Item(name: $0, kind: "missing") }
                let items = (missing + s.items).filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) }
                let shown = all.on || !q.isEmpty ? items : Array(items.prefix(6))
                let list = VStack(alignment: .leading, spacing: 0) {
                    ForEach(shown) { it in
                        check(it, on: selSet.contains(it.name.lowercased()))
                    }
                }
                if shown.count > 10 { ScrollView { list }.frame(maxHeight: 280) } else { list }
                if items.count > shown.count {
                    HStack(spacing: 4) {
                        Text("ще \(items.count - shown.count) ·").font(.z(size: 11)).foregroundStyle(Z.faint)
                        LinkButton(title: "показати всі") { all.on = true }.fixedSize()
                    }
                }
            } else if job == nil {
                Text("Списку каналів ще немає — Lebase не ходить у \(row.title) сам, канали приносить агент через конектор.")
                    .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button("Знайти канали") { find() }.buttonStyle(PillButtonStyle(primary: true)).disabled(!model.agent.isAvailable)
                    Text("~15 с · частина ліміту").font(.z(size: 11)).foregroundStyle(Z.faint)
                }
            }
            if let j = job { searching(j) }
            else if let why = SourceChannels.failure(server: server, agent: agent, snapshot: snapshot) {
                HStack(spacing: 8) {
                    Circle().fill(Z.red).frame(width: 7, height: 7)
                    Text("Агент не зміг отримати список — \(why)").font(.z(size: 12)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    Button("Ще раз") { find() }.disabled(!model.agent.isAvailable)
                }
            }
            HStack(spacing: 8) {
                Text("свій:").font(.z(size: 12)).foregroundStyle(Z.muted)
                TextField("", text: $custom.text, prompt: Text(row.role == "mail" ? "папка" : "#канал")).textFieldStyle(ZFieldStyle())
                    .onSubmit { addCustom() }
                Button("+") { addCustom() }.disabled(custom.text.trimmed.isEmpty)
            }
            .padding(.top, 4)
            .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1).offset(y: -4) }
            if let s = snapshot, !s.items.isEmpty {
                HStack(spacing: 6) {
                    Text("список від агента · \(s.fetchedAt.map(Self.day) ?? "—") ·").font(.z(size: 11)).foregroundStyle(Z.faint)
                    LinkButton(title: "Оновити") { find() }.disabled(job != nil || !model.agent.isAvailable).fixedSize()
                    Spacer()
                    Button(sel.isEmpty ? "Готово" : "Готово · \(sel.count)") { done() }.buttonStyle(PillButtonStyle(primary: true))
                }
            }
        }
        .padding(14).frame(width: 340)
    }

    /// SET-03s «Агент шукає канали… 8 с» зі смужкою і «Скасувати».
    private func searching(_ j: (running: Bool, since: Date?, runId: String?, queueIndex: Int?)) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let secs = j.since.map { Int(ctx.date.timeIntervalSince($0)) } ?? 0
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text("✦").foregroundStyle(Z.accentText)
                    Text(j.running ? "Агент шукає канали… \(secs) с" : "У черзі агента — почну після поточного").font(.z(size: 12))
                    Spacer()
                    LinkButton(title: "Скасувати") {
                        if let id = j.runId { agent.stop(id) } else if let i = j.queueIndex { agent.removeFromQueue(at: i) }
                    }.fixedSize()
                }
                GeometryReader { g in
                    Capsule().fill(Z.raised).overlay(alignment: .leading) {
                        Capsule().fill(Z.accent).frame(width: g.size.width * min(0.95, Double(secs) / 15))
                    }
                }
                .frame(height: 6)
            }
        }
    }

    private func radio(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Z.accent : Z.faint)
                Text(title).font(.z(size: 13)).foregroundStyle(Z.text)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Рядок каналу: галочка, назва, сфера з «Куди класти» (або «не знайдено»).
    private func check(_ it: SourceChannels.Item, on: Bool) -> some View {
        Button { toggle(it.name) } label: {
            HStack(spacing: 10) {
                Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? Z.accent : Z.faint)
                Text(it.name).font(.z(size: 13)).foregroundStyle(Z.text).lineLimit(1)
                Spacer(minLength: 4)
                if it.kind == "missing" {
                    Text("не знайдено").font(.z(size: 11)).foregroundStyle(Z.yellow)
                } else if let sp = sphere(for: it.name) {
                    Text(sp).font(.z(size: 11)).foregroundStyle(Z.faint)
                }
            }
            .padding(.vertical, 5).padding(.horizontal, 2).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sphere(for channel: String) -> String? {
        let routes = model.config.sources.first { $0.name == row.id }?.routes ?? []
        let c = channel.lowercased()
        guard let r = routes.first(where: { $0.match.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.contains(c) }),
              let code = r.sphere else { return nil }
        return model.sphereTitle(ProjectCode(code))
    }

    private func toggle(_ name: String) {
        var cur = SourceChannels.selected(only: only)
        if let i = cur.firstIndex(where: { $0.lowercased() == name.lowercased() }) { cur.remove(at: i) } else { cur.append(name) }
        only = SourceChannels.only(cur)
    }

    private func addCustom() {
        let n = custom.text.trimmed
        guard !n.isEmpty else { return }
        if !SourceChannels.selected(only: only).contains(where: { $0.lowercased() == n.lowercased() }) { toggle(n) }
        custom.text = ""
    }

    static func day(_ iso: String) -> String {
        let p = iso.prefix(10).split(separator: "-")
        return p.count == 3 ? "\(p[2]).\(p[1])" : String(iso.prefix(10))
    }
}

/// SET-03r (20.11): «Що вміє сервер · N» після «Перевірити» — інструмент, опис, «читає» / «пише»; галочка — брати в збір
/// (читальні; пошукові — без галочки за замовчуванням, `McpProbe.defaultTake`); пишучі без галочки і ніколи не в збір.
// SET-03r
struct ProbeToolsView: View {
    let tools: [McpProbe.Tool]
    @Binding var take: Set<String>

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("ЩО ВМІЄ СЕРВЕР · \(tools.count)").font(.z(size: 11, weight: .bold)).tracking(0.6).foregroundStyle(Z.muted)
                Spacer()
                Text("галочка — брати в збір").font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            .padding(.bottom, 4)
            ForEach(tools) { t in
                HStack(spacing: 10) {
                    if t.writes {
                        Color.clear.frame(width: 15, height: 15)
                    } else {
                        Button { if take.contains(t.name) { take.remove(t.name) } else { take.insert(t.name) } } label: {
                            Image(systemName: take.contains(t.name) ? "checkmark.square.fill" : "square")
                                .foregroundStyle(take.contains(t.name) ? Z.accent : Z.muted).frame(width: 15, height: 15)
                        }
                        .buttonStyle(.plain).accessibilityLabel("Брати в збір: \(t.name)")
                    }
                    Text(t.name).font(.z(size: 12, design: .monospaced)).lineLimit(1).frame(width: 150, alignment: .leading)
                    Text(t.summary).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Badge(text: t.writes ? "пише" : "читає", tint: t.writes ? Z.accentText : Z.muted)
                }
                .padding(.vertical, 6)
                .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
            }
            Text("«пише» — Збір їх ніколи не викликає; агент — лише з твоїм «так». Як визначаємо: анотація readOnlyHint / destructiveHint, без неї — за назвою (create, update, delete, send…) і вважаємо «пише».")
                .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true).padding(.top, 8)
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
    }
}
