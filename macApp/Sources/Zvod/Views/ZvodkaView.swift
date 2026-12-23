import SwiftUI
import ZvodCore

// MARK: - Смуга на «Сьогодні»

// MAIN-10
/// Макет «Сьогодні — збір працює»: «Збір 18:00 · за розкладом», чипи всіх увімкнених джерел — тьмяні, поки не читав,
/// акцентна рамка — читає зараз, зелена з «+N» — прочитав (N — звернення агента до джерела); смужка прогресу.
/// Наприкінці — «знайшла 7: …» і «Переглянути →»; видно, поки є нерозібрані знахідки за 3 дні (`ZvodkaPending`, 18.12):
/// останній збір без нового — «нового немає · нерозібрано N з попередніх зборів».
struct ZvodkaStrip: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var agent: AgentRunner
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var running: AgentRunner.ActiveRun? { agent.runs.first { $0.record.kind.isZvodka } }

    /// Увімкнені джерела, як «Звідки» в SET-04; поки Claude Code не спитали — з config.sources.
    private var enabled: [String] { model.zvodkaSourceNames }

    var body: some View {
        if let run = running {
            let names = enabled
            let chips = ZvodkaRuns.liveSources(tools: run.live.filter { $0.kind == .tool }.map(\.text), enabled: names, read: run.zvodkaRead)
            let done = chips.filter { $0.state == .done }.count
            // Скільки джерел — стільки, скільки видно чипів (з налаштувань і тих, що агент уже читає), не лише з конфігу (17.11).
            let n = chips.count
            strip(time: run.record.startedAt, trigger: run.record.trigger, chips: chips,
                  progress: chips.isEmpty ? 0 : Double(done) / Double(chips.count),
                  text: Text(n > 0 ? "читаю нове з \(n) \(n == 1 ? "джерела" : "джерел")…" : "читаю нове з джерел…").foregroundColor(Z.muted))
        } else if let e = model.latestZvodka, case let pending = model.zvodkaPending, !pending.isEmpty {
            // 18.12: нерозібране з кількох останніх прогонів — новий збір з «нічого нового» не ховає знахідки попереднього.
            let start = e.run.startedAt ?? Date()
            let rec = agent.history.first { $0.kind.isZvodka && abs($0.startedAt.timeIntervalSince(start)) < 600 }
            let chips = e.run.sources.map { ZvodkaRuns.LiveSource(id: $0.id, state: .done, calls: $0.read ?? 0) }
            let fresh = !model.openFindings(e).isEmpty
            strip(time: start, trigger: rec?.trigger, chips: chips, progress: nil, pending: pending,
                  text: (fresh ? Text("знайшов ").foregroundColor(Z.text) + Text(e.run.summary).bold()
                                : Text("нового немає").foregroundColor(Z.text))
                    + Text(" · нерозібрано \(pending.count)" + (fresh ? "" : " з попередніх зборів"))
                        .foregroundColor(Z.muted))
        }
    }

    /// `progress` nil — прогін закінчився (без смужки, з «Переглянути →»).
    private func strip(time: Date, trigger: ZvodkaTrigger?, chips: [ZvodkaRuns.LiveSource], progress: Double?,
                       pending: [ZvodkaPending.Item] = [], text: Text) -> some View {
        let active = progress != nil
        let when = DateFormats.HHmm.string(from: time) + (trigger.map { $0 == .manual ? " · вручну" : " · за розкладом" } ?? "")
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("Збір").font(.z(size: 13, weight: .semibold))
                Text(when).font(.z(size: 12)).foregroundStyle(Z.muted)
                if active { ProgressView().controlSize(.mini) }
                text.font(.z(size: 12)).lineLimit(1)
                Spacer(minLength: 8)
                // Сторінка — прогону з найновішою нерозібраною знахідкою, а не порожнього останнього.
                if !active { LinkButton(title: "усі знахідки ›") { model.showZvodka(pending.first?.entryId) } }
                Button { SettingsOpener.open(section: .zvodka) } label: { Image(systemName: "gearshape") }
                    .buttonStyle(IconButtonStyle()).help("Налаштування збору").accessibilityLabel("Налаштування збору")
            }
            if !chips.isEmpty {
                FlowRow {
                    ForEach(chips) { c in chip(c) }
                }
                .animation(Motion.appear(), value: chips)
            }
            if !active { findingRows(pending) }
            if let p = progress {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Z.raised)
                        Capsule().fill(Z.accent).frame(width: g.size.width * max(0.04, min(1, p)))
                    }
                }
                .frame(height: 3)
                .animation(Motion.appear(), value: p)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.hairline))
        .accessibilityElement(children: .combine)
    }

    // MAIN-10d (4): до 3 нерозібраних знахідок рядками з головною дією; схожа на хвіст — «≈ схоже на «…»» і «Дописати туди»;
    // «Все одно нова», правка і решта — у «усі знахідки ›».
    @ViewBuilder private func findingRows(_ pending: [ZvodkaPending.Item]) -> some View {
        let open = Array(pending.prefix(3))
        if !open.isEmpty {
            VStack(spacing: 0) {
                ForEach(open, id: \.finding.id) { item in
                    let f = item.finding
                    let e = item.entryId
                    let similar = model.similarTail(f)
                    HStack(spacing: 10) {
                        (Text(f.title).font(.z(size: 13))
                         + (similar.map { Text("  ≈ схоже на «\($0.text.count > 40 ? String($0.text.prefix(40)) + "…" : $0.text)»").font(.z(size: 12)).foregroundColor(Z.muted) } ?? Text("")))
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if let t = similar {
                            Button("Дописати туди") { model.mergeFinding(f, in: e, into: t) }.buttonStyle(PillButtonStyle(primary: true))
                        } else {
                            switch f.kind {
                            case .question: Button("Відповісти…") { model.showZvodka() }
                            case .inbox, .note: Button("В Inbox") { model.acceptFinding(f, in: e) }.buttonStyle(PillButtonStyle(primary: true))
                            case .task: Button("Додати") { model.acceptFinding(f, in: e) }.buttonStyle(PillButtonStyle(primary: true))
                            case .update: Button("Оновити") { model.acceptFinding(f, in: e) }.buttonStyle(PillButtonStyle(primary: true))
                            case .close: Button("Закрити хвіст") { model.acceptFinding(f, in: e) }.buttonStyle(PillButtonStyle(primary: true))
                            }
                        }
                    }
                    .padding(.vertical, 7)
                    .overlay(alignment: .top) { Rectangle().fill(Z.hairline).frame(height: 1) }
                }
            }
        }
    }

    private func chip(_ c: ZvodkaRuns.LiveSource) -> some View {
        let border: Color = c.state == .active ? Z.accent.opacity(0.6) : c.state == .done ? Z.green.opacity(0.35) : Z.hairline
        return HStack(spacing: 6) {
            Image(systemName: Self.icon(c.id)).font(.z(size: 11)).foregroundStyle(Z.muted)
            Text(ZvodkaRuns.title(sourceId: c.id)).font(.z(size: 12))
            if c.state == .done, c.calls > 0 {
                Text("+\(c.calls)").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.green)
                    .contentTransition(.numericText())
            }
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(Z.raised, in: Capsule())
        .overlay(Capsule().strokeBorder(border))
        .opacity(c.state == .pending ? 0.35 : 1)
    }

    static func icon(_ id: String) -> String {
        switch id {
        case "telegram": return "paperplane"
        case "slack": return "number"
        case "mail": return "envelope"
        case "meetings": return "person.2"
        case "calendar": return "calendar"
        case "jira": return "square.grid.3x3"
        default: return "doc.text"
        }
    }
}

// MARK: - Екран збору

@MainActor
final class ZvodkaUIState: ObservableObject {
    @Published var editing: String?
    @Published var editText = ""
    /// Поле «Поправ збір…» (MAIN-10a) — спільне поле агента.
    let composer = ComposerState()
    @Published var remember = true
    /// Поле відповіді на питання («Відповісти…»), id знахідки.
    @Published var answering: String?
    /// MAIN-10e: розгорнуте «↳ продовжує знахідку з 13:30» — id знахідок.
    @Published var expanded: Set<String> = []
}

/// Макет «Збір — результат»: зліва історія зборів, по центру знахідки по сферах з цитатою і джерелом
/// (прийняти / змінити / відхилити, «прийняти все»), внизу правка словами → правило; справа що прочитано і правила.
struct ZvodkaPage: View {
    @EnvironmentObject var model: AppModel
    let entryId: String
    @StateObject private var ui = ZvodkaUIState()

    private var entry: AppModel.ZvodkaEntry? {
        model.zvodkaRuns.first { $0.id == entryId } ?? model.latestZvodka
    }

    var body: some View {
        HStack(spacing: 0) {
            history.frame(width: 230)
            Rectangle().fill(Z.hairline).frame(width: 1)
            center.frame(maxWidth: .infinity)
            Rectangle().fill(Z.hairline).frame(width: 1)
            side.frame(width: 280)
        }
        .background(Z.window)
        .onKeyPress(.escape) { model.zvodkaShown = nil; return .handled }
    }

    // MARK: Історія

    private var history: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button { model.zvodkaShown = nil } label: { Label("Назад", systemImage: "chevron.left") }.buttonStyle(PillButtonStyle())
                Spacer()
                Button { model.runZvodka() } label: { Label("Зараз", systemImage: "arrow.clockwise") }
                    .buttonStyle(PillButtonStyle()).disabled(!model.agent.isAvailable || !model.network.isOnline)
            }
            .padding(12)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(groups, id: \.0) { title, items in
                        Text(title.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
                            .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4)
                        ForEach(items) { e in historyRow(e) }
                    }
                }
                .padding(.horizontal, 8)
            }
        }
        .background(Z.sidebar)
    }

    private var groups: [(String, [AppModel.ZvodkaEntry])] {
        let cal = Calendar.current
        let today = model.zvodkaRuns.filter { cal.isDateInToday($0.run.startedAt ?? .distantPast) }
        let rest = model.zvodkaRuns.filter { !cal.isDateInToday($0.run.startedAt ?? .distantPast) }
        return [("Сьогодні", today), ("Раніше", rest)].filter { !$0.1.isEmpty }
    }

    private func historyRow(_ e: AppModel.ZvodkaEntry) -> some View {
        let sel = e.id == entry?.id
        let d = e.run.startedAt ?? Date()
        let cal = Calendar.current
        let when = cal.isDateInToday(d) ? DateFormats.HHmm.string(from: d) : "\(DateFormats.ddMM.string(from: d)) \(DateFormats.HHmm.string(from: d))"
        let open = model.openFindings(e).count
        // MAIN-10e: продовжене новішим збором — не «нерозібрано», а «N продовжено».
        let superseded = model.zvodkaSuperseded
        let continued = e.run.open.filter { superseded[$0.id] != nil }.count
        let tail = continued > 0 ? " · \(continued) продовжено" : ""
        return Button { model.zvodkaShown = e.id } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(when).font(.z(size: 13, weight: .semibold))
                let n = e.run.findings.count, word = Plural.uk(n, "знахідка", "знахідки", "знахідок")
                Text(e.run.findings.isEmpty ? "нічого нового" : open > 0 ? "\(n) \(word) · \(open) нерозібрано\(tail)" : "\(n) \(word) · усе розібрано\(tail)")
                    .font(.z(size: 12)).foregroundStyle(open > 0 ? Z.accentText : Z.muted)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(sel ? Z.raised : .clear, in: RoundedRectangle(cornerRadius: 10))
            .overlay { if sel { RoundedRectangle(cornerRadius: 10).strokeBorder(Z.accent, lineWidth: 2) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Знахідки

    @ViewBuilder private var center: some View {
        if let e = entry {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header(e)
                        if e.run.findings.isEmpty {
                            // MAIN-10c, крайовий випадок: перший збір нічого не знайшов.
                            Text(model.zvodkaRuns.count == 1 ? "За \(FirstRun.firstDepthDays) днів нічого для тебе — це теж відповідь. Наступний збір — за розкладом."
                                 : "Нічого нового — усе вже розібрано або це шум.").font(.z(size: 14)).foregroundStyle(Z.muted)
                        }
                        ForEach(spheres(e), id: \.0) { project, items in
                            VStack(alignment: .leading, spacing: 8) {
                                Text("\(project.uppercased()) · \(items.count)").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
                                ForEach(Array(items.enumerated()), id: \.element.id) { i, f in
                                    // ST-30 (5): рядки вʼїжджають зліва по одному (40 мс, перші 8), чип сфери коротко спалахує.
                                    findingCard(f, entry: e, index: i)
                                        .transition(Motion.enter(x: -14))
                                        .animation(Motion.staggered(i), value: e.id)
                                }
                            }
                        }
                    }
                    .padding(EdgeInsets(top: 22, leading: 26, bottom: 22, trailing: 26))
                    // FB-03 (4): під знахідками перших зборів — «Не моє» вчить мене, груба помилка — відгук з темою «Збір».
                    if model.zvodkaRuns.count <= 3, !e.run.findings.isEmpty {
                        HStack(spacing: 6) {
                            (Text("Знайшов не те? ").bold() + Text("«Не моє» вчить мене. Збір помилився грубо — ").foregroundColor(Z.muted)).font(.z(size: 12))
                            LinkButton(title: "⌘⇧/, тема «Збір»") { FeedbackWindow.show(prefill: "Збір: ", kind: .bug) }.fixedSize()
                            Spacer()
                        }
                        .padding(.horizontal, 26).padding(.bottom, 18)
                    }
                }
                feedbackBar
            }
        } else {
            VStack(spacing: 10) {
                Text("Зборів ще не було").font(.z(size: 16, weight: .semibold))
                Text("Збір читає нове з джерел і пропонує хвости.").font(.z(size: 13)).foregroundStyle(Z.muted)
                Button("Зібрати зараз") { model.runZvodka() }.buttonStyle(PillButtonStyle(primary: true))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func header(_ e: AppModel.ZvodkaEntry) -> some View {
        let d = e.run.startedAt ?? Date()
        var dur = ""
        if let a = e.run.startedAt, let b = e.run.finishedAt {
            let s = Int(b.timeIntervalSince(a)); dur = s >= 60 ? " · \(s / 60) хв \(s % 60) с" : " · \(s) с"
        }
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(DateFormats.longDay.string(from: d)) · \(DateFormats.HHmm.string(from: d))\(dur)\(e.run.mode == "auto" ? " · певне додано одразу" : "")")
                .font(.z(size: 13)).foregroundStyle(Z.muted)
            // MAIN-10c: незавершений прогін — знайдене досі; обірваний (агент уже не працює) — так і сказати.
            if e.run.isPartial {
                let running = model.agent.runs.contains { $0.record.kind.isZvodka }
                HStack(spacing: 6) {
                    if running { ProgressView().controlSize(.mini) }
                    Text(running ? "Збираю далі — знайдене досі; прийняте застосую, коли збір закінчить"
                                 : "Збір обірвався — тут знайдене до того").font(.z(size: 12, weight: .medium)).foregroundStyle(running ? Z.accentText : Z.yellow)
                }
            }
            HStack {
                Text("Збір · \(e.run.findings.count) \(Plural.uk(e.run.findings.count, "знахідка", "знахідки", "знахідок"))").font(.z(size: 24, weight: .bold))
                Spacer()
                if model.openFindings(e).contains(where: { $0.kind != .question }) {
                    Button("Прийняти все запропоноване") { model.acceptAllFindings(in: e.id) }.buttonStyle(PillButtonStyle(primary: true, height: 32))
                }
            }
        }
    }

    /// Знахідки по сферах; питання — першими в сфері.
    private func spheres(_ e: AppModel.ZvodkaEntry) -> [(String, [ZvodkaFinding])] {
        var order: [String] = []
        var map: [String: [ZvodkaFinding]] = [:]
        for f in e.run.findings {
            let p = f.project.map { model.sphereTitle(ProjectCode($0)) } ?? "інше"
            if map[p] == nil { order.append(p) }
            map[p, default: []].append(f)
        }
        return order.map { p in (p, map[p]!.sorted { ($0.kind == .question ? 0 : 1) < ($1.kind == .question ? 0 : 1) }) }
    }

    /// MAIN-10c: перші три збори — дії «У Хвости / Не моє / Інша сфера ▾».
    private var firstRuns: Bool { model.zvodkaRuns.filter { !$0.run.isPartial }.count <= 3 }

    private func findingCard(_ f: ZvodkaFinding, entry e: AppModel.ZvodkaEntry, index: Int = 0) -> some View {
        let done = f.status != .proposed
        // MAIN-10e: стару, вже продовжену новішим збором, показуємо приглушено без дій.
        let continuedBy = done ? nil : model.zvodkaSuperseded[f.id].flatMap { model.zvodkaLocate($0) }
        // MAIN-10d: нова задача, схожа на відкритий хвіст.
        let similar = (done || continuedBy != nil) ? nil : model.similarTail(f)
        if let c = continuedBy { return AnyView(continuedRow(f, by: c)) }
        return AnyView(VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(f.title).font(.z(size: 14, weight: .semibold)).strikethrough(f.status == .rejected, color: Z.muted)
                if f.isMerged, f.status == .accepted {
                    Badge(text: "дописано", tint: Z.green)
                } else if similar != nil {
                    Badge(text: "схожий хвіст", tint: Z.blue)
                } else {
                    Badge(text: f.kindLabel, tint: f.kind == .question ? Z.accent : f.kind == .close ? Z.green : Z.blue)
                }
                Spacer(minLength: 8)
            }
            // MAIN-10a: сфера знахідки — чип з вибором (як MAIN-02b), поки її не прийнято; далі — лише джерело.
            // На перших зборах задачу переносить «Інша сфера ▾» у рядку дій (MAIN-10c) — чипа немає.
            if f.canMoveSphere, !(f.kind == .task && firstRuns) {
                HStack(spacing: 8) {
                    SpherePicker(project: f.project.map { ProjectCode($0) }, title: "Перенести в сферу", compact: true, skipCurrent: true) { p in
                        withMotion(Motion.move) { model.setFindingSphere(f, in: e.id, to: p) }
                    }
                    .flashRing(trigger: e.id, key: f.id, delay: Double(min(index, 8)) * 0.04 + 0.12)
                    if let src = f.source { Text(src).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1) }
                }
            } else if let src = f.source { Text(src).font(.z(size: 12)).foregroundStyle(Z.muted) }
            // MAIN-10c (3): «✦ чому» — під першими ~10 знахідками (Налаштування → Збір → «Пояснювати знахідки»).
            if let why = f.why?.trimmed, !why.isEmpty, model.showsWhy(f.id) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("✦").foregroundStyle(Z.accentText)
                    (Text("чому: ").foregroundColor(Z.text2).fontWeight(.medium) + Text(why).foregroundColor(Z.muted))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.z(size: 12))
            }
            if let q = f.quote, !q.isEmpty {
                Text("«\(q)»").font(.z(size: 13)).foregroundStyle(Z.text2)
                    .padding(.leading, 10)
                    .overlay(alignment: .leading) { Rectangle().fill(Z.line).frame(width: 2) }
            }
            if let t = similar {
                // MAIN-10d: «≈ схоже на: «…» · сфера ›» — клік відкриває той хвіст.
                Button { model.openThread(for: t) } label: {
                    HStack(spacing: 6) {
                        Text("≈").foregroundStyle(Z.faint)
                        (Text("схоже на: ").foregroundColor(Z.muted) + Text("«\(t.text)»").foregroundColor(Z.text2).underline(color: Z.line)
                            + Text(t.project.map { " · \(model.sphereTitle($0)) ›" } ?? " ›").foregroundColor(Z.muted)).lineLimit(1)
                    }
                    .font(.z(size: 12))
                }
                .buttonStyle(.plain).help("Відкрити цей хвіст")
            } else if f.isMerged, f.status == .accepted, let t = f.task {
                // MAIN-10d: «→ коментар у «…» · сфера ›» — клік відкриває той хвіст.
                let tail = model.tasks.flatMap { Tidy.item(t, in: $0) }
                Button { if let tail { model.openThread(for: tail) } } label: {
                    Text("→ коментар у «\(t)»" + (tail?.project.map { " · \(model.sphereTitle($0)) ›" } ?? "")).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                }
                .buttonStyle(.plain).disabled(tail == nil)
            } else if f.kind == .update || f.kind == .close, let t = f.task {
                Text("хвіст: \(t)").font(.z(size: 12)).foregroundStyle(Z.faint).lineLimit(1)
            }
            if let prev = f.continues.flatMap({ model.zvodkaLocate($0) }) { continuesLine(f, prev: prev) }
            if ui.editing == f.id {
                HStack(spacing: 8) {
                    TextField("Текст", text: $ui.editText).textFieldStyle(ZFieldStyle())
                        .onSubmit { model.acceptFinding(f, in: e.id, title: ui.editText); ui.editing = nil }
                    Button("Зберегти") { model.acceptFinding(f, in: e.id, title: ui.editText); ui.editing = nil }.buttonStyle(PillButtonStyle(primary: true))
                    Button("Скасувати") { ui.editing = nil }
                }
            } else if ui.answering == f.id {
                HStack(spacing: 8) {
                    TextField(ZvodkaAnswer.placeholder(sends: model.agent.external.answerSends), text: $ui.editText).textFieldStyle(ZFieldStyle())
                        .onSubmit { model.answerFinding(f, in: e.id, answer: ui.editText); ui.answering = nil }
                    Button("Надіслати агенту") { model.answerFinding(f, in: e.id, answer: ui.editText); ui.answering = nil }
                        .buttonStyle(PillButtonStyle(primary: true)).disabled(ui.editText.trimmed.isEmpty)
                    Button("Скасувати") { ui.answering = nil }
                }
            } else if model.queuedFindings.contains(f.id) {
                // MAIN-10a: прийнято, поки працює агент — правка в черзі, кнопок уже немає.
                HStack(spacing: 6) {
                    Image(systemName: "hourglass").font(.z(size: 11))
                    Text("застосую, коли агент закінчить")
                }
                .font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.yellow)
            } else if done {
                HStack(spacing: 6) {
                    Text(statusLabel(f) + mergedWith(f)).font(.z(size: 12, weight: .semibold)).foregroundStyle(f.status == .rejected ? Z.muted : Z.green)
                    if f.isMerged, model.recentlyMerged.contains(f.id) {
                        Text("·").foregroundStyle(Z.faint)
                        LinkButton(title: "Скасувати") { model.undoMerge(f, in: e.id) }.fixedSize()
                    }
                    // MAIN-10d: дата зі знахідки — окремою пропозицією, не мовчки.
                    if let p = model.deadlineProposal(f) {
                        Text("·").foregroundStyle(Z.faint)
                        Text("Оновити дедлайн? до \(DateFormats.ddMM.string(from: p.date))").font(.z(size: 12)).foregroundStyle(Z.text2)
                        LinkButton(title: "Так") { model.applyDeadline(p.date, to: p.tail) }.fixedSize()
                    }
                }
            } else if let t = similar {
                // MAIN-10d: головна — «Дописати туди» (коментар у той хвіст), поруч «Все одно нова».
                HStack(spacing: 6) {
                    Button("Дописати туди") { model.mergeFinding(f, in: e.id, into: t) }.buttonStyle(PillButtonStyle(primary: true))
                    Button("Все одно нова") { model.acceptFinding(f, in: e.id) }
                    Button { model.rejectFinding(f, in: e.id) } label: { Image(systemName: "xmark") }
                        .help("Відхилити — наступного разу не повториться").accessibilityLabel("Відхилити")
                }
            } else {
                HStack(spacing: 6) {
                    switch f.kind {
                    case .question:
                        Button("Відповісти…") { ui.editText = ""; ui.answering = f.id }.buttonStyle(PillButtonStyle(primary: true))
                        Button("Дати агенту") { model.giveFindingToAgent(f, in: e.id) }
                    case .inbox, .note:
                        Button("В Inbox") { model.acceptFinding(f, in: e.id) }.buttonStyle(PillButtonStyle(primary: true))
                    case .task where firstRuns:
                        // MAIN-10c (3): на перших зборах — «У Хвости / Не моє / Інша сфера ▾» і «→ сфера»; «Не моє» і
                        // «Інша сфера» пропонують правило на майбутнє.
                        Button("У Хвости") { model.acceptFinding(f, in: e.id) }.buttonStyle(PillButtonStyle(primary: true))
                        Button("Не моє") { model.notMineFinding(f, in: e.id) }
                        SpherePicker(project: f.project.map { ProjectCode($0) }, title: "Інша сфера", skipCurrent: true, buttonTitle: "Інша сфера ▾") { p in
                            withMotion(Motion.move) { model.setFindingSphere(f, in: e.id, to: p) }
                        }
                        Spacer(minLength: 8)
                        Text("→ " + (f.project.map { model.sphereTitle(ProjectCode($0)) } ?? "без сфери")).font(.z(size: 11)).foregroundStyle(Z.faint)
                    case .task:
                        Button("Додати") { model.acceptFinding(f, in: e.id) }.buttonStyle(PillButtonStyle(primary: true))
                        Button("Змінити") { ui.editText = f.title; ui.editing = f.id }
                    case .update:
                        Button("Оновити") { model.acceptFinding(f, in: e.id) }.buttonStyle(PillButtonStyle(primary: true))
                        Button("Змінити") { ui.editText = f.comment ?? f.title; ui.editing = f.id }
                    case .close:
                        Button("Закрити хвіст") { model.acceptFinding(f, in: e.id) }.buttonStyle(PillButtonStyle(primary: true))
                    }
                    if !(f.kind == .task && firstRuns) {
                        Button { model.rejectFinding(f, in: e.id) } label: { Image(systemName: "xmark") }
                            .help("Відхилити — наступного разу не повториться").accessibilityLabel("Відхилити")
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(12)
        .opacity(f.status == .rejected || (f.isMerged && f.status == .accepted) ? 0.55 : 1))
    }

    /// MAIN-10e: «↳ продовжує знахідку з 13:30 · показати ▾»; розгорнуто — стара пунктиром (назва, джерело, цитата).
    @ViewBuilder private func continuesLine(_ f: ZvodkaFinding, prev: (entry: AppModel.ZvodkaEntry, finding: ZvodkaFinding)) -> some View {
        let open = ui.expanded.contains(f.id)
        HStack(spacing: 4) {
            Text("↳ продовжує знахідку з \(Self.time(prev.entry)) ·").font(.z(size: 12)).foregroundStyle(Z.muted)
            LinkButton(title: open ? "сховати ▴" : "показати ▾") {
                if open { ui.expanded.remove(f.id) } else { ui.expanded.insert(f.id) }
            }
            .fixedSize()
        }
        if open {
            VStack(alignment: .leading, spacing: 3) {
                Text(prev.finding.title).font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                if let s = prev.finding.source { Text(s).font(.z(size: 12)).foregroundStyle(Z.muted) }
                if let q = prev.finding.quote, !q.isEmpty {
                    Text("«\(q)»").font(.z(size: 12)).foregroundStyle(Z.muted)
                        .padding(.leading, 8)
                        .overlay(alignment: .leading) { Rectangle().fill(Z.line).frame(width: 2) }
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Z.window, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
        }
    }

    /// MAIN-10e: стара знахідка, яку продовжено новішим збором: приглушено, без дій, «продовжено о 18:00 →».
    private func continuedRow(_ f: ZvodkaFinding, by c: (entry: AppModel.ZvodkaEntry, finding: ZvodkaFinding)) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(f.title).font(.z(size: 14, weight: .semibold))
                if let s = f.source { Text(s).font(.z(size: 12)).foregroundStyle(Z.muted) }
            }
            Spacer(minLength: 8)
            LinkButton(title: "продовжено о \(Self.time(c.entry)) →") { model.zvodkaShown = c.entry.id }.fixedSize()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(12)
        .opacity(0.55)
    }

    /// MAIN-10e: стара, закрита разом з продовженням, — « · разом з 18:00».
    private func mergedWith(_ f: ZvodkaFinding) -> String {
        guard let id = f.merged_into, let c = model.zvodkaLocate(id) else { return "" }
        return " · разом з \(Self.time(c.entry))"
    }

    static func time(_ e: AppModel.ZvodkaEntry) -> String {
        let d = e.run.startedAt ?? Date()
        return Calendar.current.isDateInToday(d) ? DateFormats.HHmm.string(from: d)
            : "\(DateFormats.ddMM.string(from: d)) \(DateFormats.HHmm.string(from: d))"
    }

    private func statusLabel(_ f: ZvodkaFinding) -> String {
        switch f.status {
        case .applied: return "✓ додано збором"
        case .accepted:
            switch f.kind {
            case .task: return "✓ додано"
            case .update: return f.isMerged ? "✓ дописано" : "✓ оновлено"
            case .close: return "✓ закрито"
            case .question: return "✓ розібрано"
            case .inbox, .note: return "✓ в Inbox"
            }
        case .rejected: return "відхилено — більше не покажу"
        case .proposed: return ""
        }
    }

    private var feedbackBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            SSwitch("запам'ятати як правило", isOn: $ui.remember)
            AgentComposer(state: ui.composer,
                          placeholder: ui.remember ? "Поправ збір: «наступного разу ігноруй #random», «Андрій — завжди важливо»…"
                                                   : "Спитай агента про цей збір…",
                          showProject: false, showChips: false) { text, _ in
                model.zvodkaFeedback(text, remember: ui.remember)
            }
        }
        .padding(EdgeInsets(top: 10, leading: 26, bottom: 16, trailing: 26))
    }

    // MARK: Справа

    private var side: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let e = entry, !e.run.sources.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("ЩО ПРОЧИТАВ").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
                        ForEach(e.run.sources) { s in
                            HStack(spacing: 8) {
                                Image(systemName: ZvodkaStrip.icon(s.id)).font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 18)
                                Text(s.title).font(.z(size: 13))
                                Spacer()
                                if let r = s.read { Text("\(r)").font(.z(size: 12, design: .monospaced)) }
                                if let k = s.skipped, k > 0 { Text("\(k) без тебе").font(.z(size: 11)).foregroundStyle(Z.faint) }
                            }
                            if let n = s.note, !n.isEmpty { Text(n).font(.z(size: 11)).foregroundStyle(Z.faint).padding(.leading, 26) }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    let rules = ZvodkaRuns.rules(lebase: model.lebase.root)
                    Text("ПРАВИЛА · \(rules.count)").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
                    if rules.isEmpty {
                        Text("Поки немає. Напиши правку внизу з «запам'ятати як правило».").font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                    ForEach(rules, id: \.self) { r in
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("•").foregroundStyle(Z.faint)
                            Text(r).font(.z(size: 12)).foregroundStyle(Z.text2)
                        }
                    }
                    LinkButton(title: "Налаштування збору →") { SettingsOpener.open(section: .zvodka) }
                }
                Text("Кожен збір — запис у .lebase/zvodka/ і одна версія в історії змін. Відхилене не повторюється наступного разу.")
                    .font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            .padding(18)
        }
        .background(Z.sidebar)
    }
}
