import SwiftUI
import ZvodCore

enum MeetingsFilter: String, CaseIterable, Identifiable {
    case all, decisions, oneOnOne, mine
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "Усі"
        case .decisions: return "з рішеннями"
        case .oneOnOne: return "1:1"
        case .mine: return "мої action items"
        }
    }
}

@MainActor
final class MeetingsState: ObservableObject {
    @Published var selectedId: String?
    @Published var search = ""
    @Published var filter: MeetingsFilter = .all
    /// MAIN-05c: відкрите меню «В Хвости ▾» (ключ action item), галочка «для всіх пунктів цього міту»
    /// і вибір без галочки — запамʼятовується для міту до перезапуску (stem → сфера).
    @Published var pickFor: String?
    @Published var pickAll = true
    @Published var sphereFor: [String: ProjectCode] = [:]
    func resetFilters() { filter = .all; search = "" }
}

struct MeetingsView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var state: MeetingsState
    @ObservedObject private var cal = MacCalendarStore.shared
    /// MAIN-05d: «Календар — дозволити» закрили × — UserDefaults `meetingsCalendarAskHidden`.
    @StateObject private var ask = Flag()
    static let calendarAskKey = "meetingsCalendarAskHidden"

    private var items: [MeetingFile] {
        let q = state.search.trimmed.lowercased()
        return model.allMeetings.filter { m in
            guard model.passesProjectFilter(m.project) else { return false }
            switch state.filter {
            case .all: break
            case .decisions: if !m.hasDecisions { return false }
            case .oneOnOne: if !m.isOneOnOne { return false }
            case .mine: if m.myActionItems.isEmpty { return false }
            }
            if q.isEmpty { return true }
            return m.title.lowercased().contains(q) || m.gist.lowercased().contains(q)
                || m.people.contains { $0.contains(q) } || m.date.contains(q)
        }
    }

    private var selected: MeetingFile? {
        let list = items
        return list.first { $0.id == state.selectedId } ?? list.first
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 400)
            Divider()
            if let m = selected {
                detail(m)
            } else if model.allMeetings.isEmpty {
                // ST-03a: мітів ще не було — що це, звідки з’являться, «Підключити».
                ScrollView { MeetingsIntroEmpty().padding(24) }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !state.search.trimmed.isEmpty {
                // MAIN-05a: порожній пошук — «Нічого не знайшлось» і «Спитати агента» (як ⌘K).
                EmptyStateView(title: "Нічого не знайшлось", text: "Немає мітів за «\(state.search.trimmed)»\(state.filter == .all ? "" : " серед «\(state.filter.title)»").",
                               button: "Спитати агента") { askAgent(state.search.trimmed) }
                    .disabled(!model.agent.isAvailable)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                // ST-03: «Нічого за фільтром» — називає, що відфільтровано, і скидає фільтри (Esc).
                let own = state.filter != .all || !state.search.trimmed.isEmpty
                EmptyStateView(title: "Нічого за фільтром", text: filterDescription,
                               button: own ? "Скинути фільтри" : nil, escape: own && model.openThread == nil) { state.resetFilters() }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func askAgent(_ q: String) {
        model.runCustom(AppPrompts.searchMeetings(q), from: .meetings)
        model.showToast("Спитав агента — відповідь у вкладці «Агент»")
    }

    /// «Немає мітів «з рішеннями» у Робота за «синк».»
    private var filterDescription: String {
        var parts = ["Немає мітів"]
        if state.filter != .all { parts.append("«\(state.filter.title)»") }
        if let p = model.onlyFocus ? model.focusProject : model.projectFilter { parts.append("у \(model.sphereTitle(p))") }
        let q = state.search.trimmed
        if !q.isEmpty { parts.append("за «\(q)»") }
        return parts.joined(separator: " ") + "."
    }

    // MARK: Список

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Міти").font(.z(size: 26, weight: .bold))
                let shown = items.count, total = model.allMeetings.count
                Text(shown == total ? "\(total)" : "\(shown) з \(total)").font(.z(size: 13, design: .monospaced)).foregroundStyle(Z.muted)
                Spacer()
                // MAIN-05a: «папка» — meetings/ у Базі (MAIN-06), не у Finder.
                LinkButton(title: "папка") {
                    model.base.loadIfNeeded(root: model.lebase.root)
                    model.base.expanded.insert("meetings")
                    model.tab = .base
                }
            }
            // ST-03b (1): перші міти після пояснення — один рядок, один раз.
            if FirstRun.showsFirstDataHint(model.firstRun, section: "meetings", hasData: !model.allMeetings.isEmpty) {
                let n = model.allMeetings.count
                FirstDataHintLine(section: "meetings", text: "\(n) \(Plural.uk(n, "міт", "міти", "мітів")) у базі. Клік — суть і рішення; «у хвости» — action items одним кліком.")
            }
            TextField("пошук: назва, суть, людина, дата", text: $state.search).textFieldStyle(ZFieldStyle())
            FlowRow {
                ForEach(MeetingsFilter.allCases) { f in
                    Chip(title: f.title, selected: state.filter == f) { state.filter = f }
                }
            }
            // SET-03p / MAIN-05d (21.11): сьогоднішні зустрічі з Календаря macOS — над списком нотаток; клік — нотатка міту, якщо вже є.
            // Минулі приглушені, поточна — акцентна смужка ліворуч, «· зараз» і акцентне «Приєднатися».
            let today = MacCalendar.today(model.macCalendarFile)
            // MAIN-05d: без дозволу на Календар — рядок «Календар — дозволити» один раз (× — більше не показуємо).
            if model.macCalendarConfig.enabled, cal.access != .granted, !ask.on, !UserDefaults.standard.bool(forKey: Self.calendarAskKey) {
                HStack(spacing: 10) {
                    Image(systemName: "calendar").font(.z(size: 13)).foregroundStyle(Z.muted)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Календар — дозволити").font(.z(size: 13, weight: .medium))
                        Text(cal.access == .denied ? "заборонено в Системних параметрах — там і дозволити" : "зустрічі дня з Календаря macOS — тут, над нотатками")
                            .font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                    Spacer(minLength: 8)
                    Button(cal.access == .denied ? "Відкрити налаштування" : "Дозволити") {
                        if cal.access == .denied { MacCalendarStore.openPrivacySettings() } else { cal.request() }
                    }
                    .buttonStyle(PillButtonStyle())
                    Button { ask.on = true; UserDefaults.standard.set(true, forKey: Self.calendarAskKey) } label: { Image(systemName: "xmark") }
                        .buttonStyle(IconButtonStyle()).help("Більше не показувати").accessibilityLabel("Більше не показувати")
                }
                .padding(.horizontal, 12).padding(.vertical, 9)
                .surface()
                .padding(.bottom, 6)
            }
            if !today.isEmpty {
                let now = MacCalendar.nowIndex(today, at: Date())
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("СЬОГОДНІ В КАЛЕНДАРІ · \(today.count)").font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
                        Spacer()
                        Text("з Календаря · щойно").font(.z(size: 11)).foregroundStyle(Z.faint)
                    }
                    ForEach(Array(today.enumerated()), id: \.offset) { i, e in
                        let day = DateFormats.isoDay.string(from: Date())
                        let note = model.allMeetings.first { MacCalendar.matches(e, meetingTitle: $0.title, meetingDate: $0.date, day: day) }
                        let current = i == now, past = now.map { i < $0 } ?? MacCalendar.isPast(e, at: Date())
                        HStack(alignment: .center, spacing: 12) {
                            Button { if let note { state.selectedId = note.id } } label: {
                                HStack(alignment: .center, spacing: 12) {
                                    Text(e.time ?? "весь день").font(.z(size: 13)).foregroundStyle(current ? Z.accentText : Z.muted).frame(width: 44, alignment: .leading)
                                    VStack(alignment: .leading, spacing: 1) {
                                        (Text(e.title).font(.z(size: 14)) + (current ? Text(" · зараз").font(.z(size: 11)).foregroundColor(Z.accentText) : Text(""))).lineLimit(1)
                                        if let p = e.people, !p.isEmpty {
                                            Text(p.prefix(3).joined(separator: ", ") + (p.count > 3 ? " і ще \(p.count - 3)" : ""))
                                                .font(.z(size: 12)).foregroundStyle(Z.faint).lineLimit(1).help(p.joined(separator: ", "))
                                        }
                                    }
                                    Spacer(minLength: 6)
                                    if note != nil { Text("нотатка ›").font(.z(size: 12)).foregroundStyle(Z.accentText) }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).allowsHitTesting(note != nil)
                            if let l = e.link, let u = URL(string: l), !past {
                                Button { NSWorkspace.shared.open(u) } label: { Label("Приєднатися", systemImage: "video") }
                                    .buttonStyle(PillButtonStyle(primary: current, height: 28)).help(u.host ?? l)
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9)
                        .background(current ? Z.accent.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .overlay(alignment: .leading) { if current { Rectangle().fill(Z.accent).frame(width: 2).padding(.vertical, 2) } }
                        .opacity(past ? 0.55 : 1)
                    }
                }
                .padding(12)
                .surface()
                .padding(.bottom, 6)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { m in
                        Button { state.selectedId = m.id } label: { listRow(m) }
                            .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(EdgeInsets(top: 20, leading: 20, bottom: 0, trailing: 12))
    }

    private func listRow(_ m: MeetingFile) -> some View {
        let isSel = selected?.id == m.id
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(shortDate(m.date)).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
                Text(m.title).font(.z(size: 13, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                if m.hasDecisions { Badge(text: "рішення", tint: .blue) }
                if m.isOneOnOne { Badge(text: "1:1", tint: .purple) }
                SphereChip(project: sphere(m), menu: false, compact: true)
            }
            Text(m.gist).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(2)
        }
        .padding(.vertical, 8).padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isSel ? Z.accent.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    // MARK: Міт

    private func detail(_ m: MeetingFile) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    // MAIN-05: «понеділок, 2 листопада · робота · 11:30–12:10, Google Meet».
                    HStack(spacing: 6) {
                        Text(longDate(m.date))
                        let p = sphere(m)
                        Text("·").foregroundStyle(Z.faint)
                        Circle().fill(model.sphereColor(p)).frame(width: 7, height: 7)
                        Text(p.map(model.sphereTitle) ?? "без сфери")
                        if let w = m.when {
                            Text("·").foregroundStyle(Z.faint)
                            Text(w).lineLimit(1)
                        }
                    }
                    .font(.z(size: 12)).foregroundStyle(Z.muted)
                    Text(m.title).font(.z(size: 22, weight: .bold)).textSelection(.enabled)
                    if !m.people.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(m.people, id: \.self) { p in
                                Button(personName(p)) { openPerson(p) }.buttonStyle(.plain)
                                    .font(.z(size: 12))
                                    .padding(.horizontal, 8).padding(.vertical, 2)
                                    .overlay(Capsule().strokeBorder(Z.line))
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Button { DocViewerController.shared.open(m.url) } label: { Label("Відкрити файл", systemImage: "doc.text") }
                        if let s = m.source, let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased() ?? "") {
                            Button { NSWorkspace.shared.open(u) } label: { Label(s.contains("granola") ? "Granola" : "Джерело", systemImage: "arrow.up.right") }
                        }
                    }
                    .padding(.top, 4)
                }
                if !m.introRest.isEmpty { RichText(text: m.introRest, size: 13, color: Z.muted, base: m.url.deletingLastPathComponent()) }
                ForEach(m.sections, id: \.title) { sec in
                    let isSummary = ["суть", "summary", "коротко"].contains(sec.title.lowercased())
                    VStack(alignment: .leading, spacing: 6) {
                        SectionLabel(text: sec.title)
                        sectionBody(sec, meeting: m)
                    }
                    .padding(isSummary ? 16 : 0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(isSummary ? Z.surface : .clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay { if isSummary { RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Z.hairline) } }
                }
            }
            .padding(28)
            .frame(maxWidth: 860, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func sectionBody(_ sec: MeetingFile.Section, meeting m: MeetingFile) -> some View {
        let isActions = sec.title.lowercased().hasPrefix("action")
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(blocks(sec.lines).enumerated()), id: \.offset) { _, b in
                switch b {
                case .para(let t):
                    RichText(text: t, size: 14, base: m.url.deletingLastPathComponent())
                case .bullet(let t, let checkbox, let ordinal):
                    HStack(alignment: .top, spacing: 8) {
                        if isActions {
                            Button { model.setMeetingAction(ordinal, done: !(checkbox ?? false), meeting: m) } label: {
                                Image(systemName: checkbox == true ? "checkmark.square.fill" : "square").font(.z(size: 13))
                                    .foregroundStyle(checkbox == true ? Z.accent : Z.muted)
                            }
                            .buttonStyle(.plain).padding(.top, 2)
                            .help(checkbox == true ? "Зняти галочку (у файлі міту)" : "Відмітити виконаним (у файлі міту)")
                        } else if let done = checkbox {
                            Image(systemName: done ? "checkmark.square" : "square").font(.z(size: 12)).foregroundStyle(Z.muted).padding(.top, 3)
                        } else {
                            Text("•").foregroundStyle(Z.muted)
                        }
                        RichText(text: t, size: 14, base: m.url.deletingLastPathComponent())
                            .strikethrough(isActions && checkbox == true, color: Z.muted)
                            .opacity(isActions && checkbox == true ? 0.6 : 1)
                        Spacer(minLength: 8)
                        // «у хвости» — лише мої action items («**Я:** …» або без виконавця); чужі («**Олег:** …») — для контексту.
                        // MAIN-05b: новий → у черзі → у Хвостах → закрито; чужі — «не моє», без дій.
                        if isActions {
                            if !Self.isMine(t) {
                                Text("не моє").font(.z(size: 11)).foregroundStyle(Z.faint)
                            } else if checkbox != true || isTracked(t, m) {
                                tailsButton(t, m)
                            }
                        }
                    }
                }
            }
        }
    }

    private enum Block { case para(String), bullet(String, Bool?, Int) }

    private func blocks(_ lines: [String]) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var ordinal = 0
        func flush() { if !para.isEmpty { out.append(.para(para.joined(separator: " "))); para = [] } }
        for raw in lines {
            let l = raw.trimmed
            if l.isEmpty { flush(); continue }
            if raw.hasPrefix("- ") || raw.hasPrefix("* ") {
                flush()
                var t = String(raw.dropFirst(2))
                var cb: Bool? = nil
                if t.hasPrefix("[ ] ") { cb = false; t = String(t.dropFirst(4)) }
                else if t.lowercased().hasPrefix("[x] ") { cb = true; t = String(t.dropFirst(4)) }
                out.append(.bullet(t, cb, ordinal))
                ordinal += 1
            } else if raw.hasPrefix("  "), case .bullet(let t, let cb, let n)? = out.last, para.isEmpty {
                out[out.count - 1] = .bullet(t + " " + l, cb, n)
            } else {
                para.append(l)
            }
        }
        flush()
        return out
    }

    @ViewBuilder private func tailsButton(_ t: String, _ m: MeetingFile) -> some View {
        switch model.meetingActionState(t, meeting: m) {
        case .none:
            if let p = sphere(m) {
                Button("В Хвости") { model.addMeetingAction(t, meeting: m, project: p) }
                    .buttonStyle(PillButtonStyle(height: 24))
                    .help("Додати в tasks.md, сфера «\(model.sphereTitle(p))», з джерелом «міт \(m.stem)»")
            } else {
                spherePick(t, m)
            }
        case .queued:
            Text("у черзі — агент працює").font(.z(size: 11)).foregroundStyle(Z.muted)
                .help("Правка чекає кінця ходу агента")
        case .open(let item):
            HStack(spacing: 4) {
                Text("у Хвостах ·").font(.z(size: 11)).foregroundStyle(Z.muted)
                LinkButton(title: "відкрити") { model.openThread(for: item) }
                    .help("Тред задачі у «Хвостах» (\(model.sectionLabel(item.sectionTitle)))")
            }
        case .closed(let item):
            Text("✓ закрито \(item.closedDate.map(shortDate) ?? "")")
                .font(.z(size: 11)).foregroundStyle(Z.green)
                .help("Задачу закрито в tasks.md")
        }
    }

    /// Пункт уже має задачу в tasks.md (відкриту чи закриту) — стан показуємо і для відміченого в міті.
    private func isTracked(_ t: String, _ m: MeetingFile) -> Bool {
        if case .none = model.meetingActionState(t, meeting: m) { return false }
        return true
    }

    /// Сфера міту з frontmatter / імені файлу — лише якщо така сфера є; nil — без сфери (MAIN-05c: тоді меню).
    private func sphere(_ m: MeetingFile) -> ProjectCode? {
        guard let p = m.project.map({ ProjectCode($0).normalized }) else { return nil }
        return model.selectableProjects.contains { $0.normalized.code == p.code } ? p : nil
    }

    // MAIN-05c: міт без сфери — «В Хвости ▾» і коротке меню «У яку сферу»: сфера фокусу перша і вибрана (↵ підтверджує),
    // галочка «для всіх пунктів цього міту» пише project у файл міту; без неї вибір памʼятається для міту до перезапуску.
    @ViewBuilder private func spherePick(_ t: String, _ m: MeetingFile) -> some View {
        let key = m.stem + "\n" + MeetingTasks.key(t)
        let state = state
        let focus = model.focusProject
        let remembered = state.sphereFor[m.stem]
        Button { state.pickAll = true; state.pickFor = key } label: { Text("В Хвости ▾") }
            .buttonStyle(PillButtonStyle(height: 24))
            .help("У міта немає сфери — вибрати, у яку сферу tasks.md додати")
            .popover(isPresented: Binding(get: { state.pickFor == key }, set: { if !$0, state.pickFor == key { state.pickFor = nil } }),
                     arrowEdge: .bottom) {
                SphereList(selected: remembered ?? focus, title: "У яку сферу", search: false, first: focus,
                           mark: { $0.normalized.code == focus.normalized.code ? "фокус" : nil },
                           footer: AnyView(MeetingPickAll(state: state))) { p in
                    state.pickFor = nil
                    state.sphereFor[m.stem] = p
                    model.addMeetingAction(t, meeting: m, project: p)
                    if state.pickAll { model.setMeetingProject(p, meeting: m) }
                }
                .frame(width: 280)
                .environmentObject(model)
            }
    }

    /// Чужий action item — «**Андрій:** …» без «Я» у виконавцях; без виконавця або «**Я + Марта:**» — мій.
    static func isMine(_ t: String) -> Bool {
        let s = t.trimmingCharacters(in: .whitespaces)
        guard s.hasPrefix("**"), let end = s.dropFirst(2).range(of: ":**") ?? s.dropFirst(2).range(of: "**:") else { return true }
        let owner = s[s.index(s.startIndex, offsetBy: 2)..<end.lowerBound]
        return owner.split(whereSeparator: { " +,/&".contains($0) }).contains { $0 == "Я" || $0 == "я" }
    }

    /// Ім'я людини з people/<slug>.md («# Олена Коваль»); немає файлу — slug словами.
    private func personName(_ slug: String) -> String {
        let url = model.lebase.root.appendingPathComponent("people/\(slug).md")
        if let t = try? String(contentsOf: url, encoding: .utf8),
           let h = t.split(separator: "\n").first(where: { $0.hasPrefix("# ") }) {
            return String(h.dropFirst(2)).trimmingCharacters(in: .whitespaces)
        }
        return slug.split(separator: "-").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    private func openPerson(_ slug: String) {
        let url = model.lebase.root.appendingPathComponent("people/\(slug).md")
        if FileManager.default.fileExists(atPath: url.path) { DocViewerController.shared.open(url) }
        else { state.search = slug }
    }

    private func shortDate(_ iso: String) -> String {
        DateFormats.isoDay.date(from: iso).map(DateFormats.ddMM.string) ?? iso
    }

    private func longDate(_ iso: String) -> String {
        DateFormats.isoDay.date(from: iso).map(DateFormats.longDay.string) ?? iso
    }
}

/// Галочка під меню сфери міту (MAIN-05c).
private struct MeetingPickAll: View {
    @ObservedObject var state: MeetingsState
    var body: some View {
        Toggle(isOn: $state.pickAll) {
            Text("для всіх пунктів цього міту").font(.z(size: 12)).foregroundStyle(Z.muted)
        }
        .toggleStyle(.checkbox)
        .help("Записати сферу в файл міту (project:) — Збір надалі розкладатиме його пункти сам")
    }
}
