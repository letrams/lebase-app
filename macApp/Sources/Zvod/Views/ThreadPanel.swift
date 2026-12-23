import SwiftUI
import ZvodCore

@MainActor
final class ThreadPanelState: ObservableObject {
    let composer = ComposerState()
    @Published var expanded: Set<Int> = []
    /// Картка «З рядка задачі» згорнута (MAIN-02d).
    @Published var lineCollapsed = false
    /// MAIN-02h: «Надіслати в <сервіс>…» з картки «✦ Агент підготував» — питаємо «так» з дослівним текстом.
    @Published var sendPrepared: (action: ExternalAction, key: String)?
    /// MAIN-02k: файли ходів — індекс відповіді → що змінив хід.
    @Published var files: [Int: ThreadRunFiles] = [:]
    var sendPreparedOpen: Bool {
        get { sendPrepared != nil }
        set { if !newValue { sendPrepared = nil } }
    }
}

/// Про що тред: хвіст із tasks.md або файл бази («Запитати агента про цей файл»).
enum ThreadSubject: Equatable {
    case task(TaskItem)
    case file(String)

    var item: TaskItem? { if case .task(let i) = self { return i } else { return nil } }
}

/// Тред з агентом (макет MVP «14»): праворуч від «Хвостів» або «Бази». Розмова — `.lebase/threads/<id>.md`,
/// одна сесія claude на тред, коміти — автоматично.
struct ThreadPanel: View {
    @EnvironmentObject var model: AppModel
    let subject: ThreadSubject
    var onClose: (() -> Void)? = nil
    @StateObject private var ui = ThreadPanelState()

    init(item: TaskItem) { subject = .task(item) }
    init(file: String, onClose: @escaping () -> Void) { subject = .file(file); self.onClose = onClose }

    private var item: TaskItem? { subject.item }
    private var thread: TaskThread? { model.thread(for: subject) }
    private var state: AppModel.ThreadState { model.threadState(thread) }
    private var busy: Bool { state == .running || state == .queued }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Z.hairline)
            messages
            VStack(spacing: 10) {
                if let q = thread?.pendingQuestion, !busy { questionStrip(q) }
                composer
            }
            .padding(EdgeInsets(top: 12, leading: 20, bottom: 16, trailing: 20))
        }
        .background(Z.sidebar, ignoresSafeAreaEdges: [])
        .sheet(isPresented: $ui.sendPreparedOpen) {
            if let p = ui.sendPrepared {
                // ST-22: незворотне — з «так»; той самий один дозвіл на сервіс, що «Надіслати» в ExternalActionCard.
                ConfirmDialog(title: "\(p.action.verb.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Надіслати") в \(p.action.service)\(p.action.target.map { " · " + $0 } ?? "")?",
                              message: "Агент надішле саме цей текст і нічого більше.",
                              detail: p.action.text, confirm: "Надіслати", danger: false,
                              cancel: { ui.sendPrepared = nil }) { _ in
                    ui.sendPrepared = nil
                    ExternalTouchID.confirm(p.action) {
                        ExternalHandled.insert(p.key)
                        AppModel.shared.agent.approve(p.action)
                        send(p.action.confirmPrompt)
                    }
                }
            }
        }
    }

    // MARK: Шапка

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                switch subject {
                // MAIN-02j: закрита задача — назва закреслена й приглушена.
                case .task(let item) where !item.isOpen: RichText(text: item.text, size: 17, color: Z.text2).fontWeight(.bold).strikethrough()
                case .task(let item): RichText(text: item.text, size: 17).fontWeight(.bold)
                case .file(let path):
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Агент про файл").font(.z(size: 17, weight: .bold))
                        Text(path).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.muted).textSelection(.enabled)
                    }
                }
                Spacer(minLength: 8)
                // MAIN-02j: «✓ закрито 18.11» праворуч від назви закритої задачі.
                if let item, !item.isOpen, let d = item.closedDate.flatMap({ DateFormats.isoDay.date(from: String($0.prefix(10))) }) {
                    Text("✓ закрито \(DateFormats.ddMM.string(from: d))").font(.z(size: 12)).foregroundStyle(Z.green).padding(.top, 4)
                }
                // MAIN-40a: «Зроби хвостом» — агент закінчить відповідь пропозицією хвоста (блок ```task).
                // Лише в треді про файл: тред задачі — вже хвіст.
                if case .file = subject, let t = thread, t.messages.contains(where: { $0.author == .agent }), !model.tailsOff {
                    Button("Зроби хвостом") { send(TaskProposal.ask) }.buttonStyle(PillButtonStyle())
                        .disabled(!model.agent.isAvailable)
                }
                if let t = thread, !t.messages.isEmpty {
                    CopyConversationButton {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(t.markdown(), forType: .string)
                        model.showToast(AgentConversationList.copiedToast(t.messages.count))
                    }
                }
                Button { if let onClose { onClose() } else { model.openThread = nil } } label: {
                    Image(systemName: "xmark").font(.z(size: 12, weight: .semibold))
                }
                .buttonStyle(IconButtonStyle()).help("Закрити панель (Esc)").keyboardShortcut(.cancelAction)
                .accessibilityLabel("Закрити панель")
            }
            HStack(spacing: 6) {
                if let item, let p = item.project, item.isOpen, !item.isNotMine {
                    // MAIN-02b, вхід 6: той самий чип і поповер, що під задачею в «Хвостах».
                    SpherePicker(project: p, title: "Перенести в сферу…", compact: true, hint: "↑↓ ↵ · Esc", skipCurrent: true) { to in
                        model.moveTask(item, to: to)
                    }
                    .fixedSize()
                } else if let item, let p = item.project, !item.isOpen, let t = thread {
                    // MAIN-02b: закрита задача — сфера міняється лише в треді; рядок у «Закрито» лишається на місці.
                    SpherePicker(project: p, title: "Сфера треду…", compact: true, hint: "закриті задачі не переносяться між секціями", skipCurrent: true) { to in
                        model.setThreadProject(t.id, to: to)
                    }
                    .fixedSize()
                    .help("Закриті задачі не переносяться між секціями — зміниться лише сфера треду")
                } else if let p = item?.project {
                    Circle().fill(model.sphereColor(p)).frame(width: 7, height: 7)
                    Text(model.sphereTitle(p)).font(.z(size: 12, weight: .medium)).foregroundStyle(Z.text2).lineLimit(1)
                }
                Text(metaLine).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                ForEach(jiraKeys, id: \.self) { k in
                    Text(k).font(Z.mono).foregroundStyle(Z.accentText)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 6))
                        .textSelection(.enabled)
                }
                Spacer()
                if let item, item.isOpen {   // 24.11: закритий хвіст «Закрити» не пропонує
                    Button { model.complete(item); model.openThread = nil } label: {
                        Label("Закрити хвіст", systemImage: "checkmark").labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(PillButtonStyle())
                        .help("Рядок у «Закрито» з датою; тред лишається в .lebase/threads/")
                }
            }
        }
        .padding(EdgeInsets(top: 16, leading: 20, bottom: 12, trailing: 20))
    }

    private var metaLine: String {
        guard let item else { return [thread?.project, "зміни — автосинком"].compactMap { $0 }.joined(separator: " · ") }
        // MAIN-02d: «<сфера> · 02.11 · Telegram Acme · 3 нотатки» (сфера — крапкою і назвою перед цим рядком).
        var parts: [String] = []
        if let src = item.parts.source {
            let bits = src.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if let d = bits.first { parts.append(d) }
            if bits.count > 1 { parts.append(bits[1]) }
        }
        let n = item.parts.comments.count + item.parts.aiNotes.count
        if n > 0 { parts.append("\(n) \(Plural.uk(n, "нотатка", "нотатки", "нотаток"))") }
        return (item.project == nil || parts.isEmpty ? "" : "· ") + parts.joined(separator: " · ")
    }

    private var jiraKeys: [String] {
        let all = ([item?.body ?? ""] + (thread?.messages.map(\.text) ?? [])).joined(separator: " ")
        let re = try! NSRegularExpression(pattern: #"\b[A-Z][A-Z0-9]{1,6}-\d{1,6}\b"#)
        var seen: [String] = []
        for m in re.matches(in: all, range: NSRange(all.startIndex..., in: all)) {
            if let r = Range(m.range, in: all) { let k = String(all[r]); if !seen.contains(k) { seen.append(k) } }
        }
        return Array(seen.prefix(3))
    }

    // MARK: Повідомлення

    private var messages: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let item, !item.parts.comments.isEmpty || !item.parts.aiNotes.isEmpty { fromLineCard(item) }
                    if thread?.messages.isEmpty ?? true, !busy {
                        if let item {
                            emptyTask(item)
                        } else {
                            Text("Спитай агента про цей файл: він прочитає його і згадки в базі. Зміни — автосинком; розмова зберігається в .lebase/threads/.")
                                .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    let msgs = thread?.messages ?? []
                    ForEach(Array(msgs.enumerated()), id: \.offset) { i, m in
                        if i == 0 || !Calendar.local.isDate(m.at, inSameDayAs: msgs[i - 1].at) {
                            Text(DateFormats.longDay.string(from: m.at)).font(.z(size: 11)).foregroundStyle(Z.muted)
                                .frame(maxWidth: .infinity)
                        }
                        bubble(m, index: i).id(i)
                    }
                    if busy { workingBubble.id("working") }
                }
                .padding(EdgeInsets(top: 16, leading: 20, bottom: 16, trailing: 20))
            }
            .copyOnSelect { model.showToast("Скопійовано") }
            .onAppear {
                // MAIN-02k: повернулись із «Бази» («‹ до треда») — на ту саму відповідь, а не в кінець.
                if let id = thread?.id, let i = ThreadReturn.shared.takeScroll(id) {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { proxy.scrollTo(i, anchor: .top) }
                } else { scrollToEnd(proxy) }
            }
            // Файли ходів: перечитуються, коли з'явилась відповідь і коли хід дописано в історію (коміт уже є).
            .task(id: "\(thread?.id ?? "")#\(thread?.messages.count ?? 0)#\(model.agent.history.first?.id ?? "")") { await loadFiles() }
            .onChange(of: thread?.messages.count) { _, _ in scrollToEnd(proxy) }
            .onChange(of: busy) { _, _ in scrollToEnd(proxy) }
        }
    }

    private func linkified(_ body: String, index: Int) -> String {
        guard body.contains("`"), let t = thread else { return body }
        let root = model.lebase.root
        return ThreadFiles.linkify(body) { code in
            guard let p = ThreadFiles.linkablePath(code, exists: { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }) else { return nil }
            var c = URLComponents()
            c.scheme = ThreadFiles.linkScheme
            c.path = p
            c.queryItems = [URLQueryItem(name: "thread", value: t.id), URLQueryItem(name: "index", value: "\(index)")]
            return c.url?.absoluteString
        }
    }

    private func loadFiles() async {
        guard let t = thread, t.messages.contains(where: { $0.author != .me }) else { ui.files = [:]; return }
        let root = model.lebase.root
        let f = await Task.detached(priority: .utility) { ThreadRunFilesLoader.load(thread: t, root: root) }.value
        if f != ui.files { ui.files = f }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            if busy { proxy.scrollTo("working", anchor: .bottom) }
            else if let n = thread?.messages.count, n > 0 { proxy.scrollTo(n - 1, anchor: .bottom) }
        }
    }

    // MAIN-02d: «З РЯДКА ЗАДАЧІ · з tasks.md, N · Згорнути» — коментарі й AI-нотатки рядка над розмовою, по даті.
    private func fromLineCard(_ item: TaskItem) -> some View {
        let notes = (item.parts.comments.map { ("коментар", $0) } + item.parts.aiNotes.map { ("AI", $0) })
            .map { kind, entry -> (kind: String, date: String, text: String) in
                let p = entry.split(separator: ":", maxSplits: 1).map(String.init)
                return (kind, p.first ?? "", (p.count > 1 ? p[1] : entry).trimmed)
            }
            .enumerated().sorted { a, b in
                let ka = Self.dayKey(a.element.date), kb = Self.dayKey(b.element.date)
                return ka != kb ? ka < kb : a.offset < b.offset
            }.map(\.element)
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text("З РЯДКА ЗАДАЧІ").font(.z(size: 11, weight: .bold)).tracking(0.66).foregroundStyle(Z.muted)
                Text("· з tasks.md, \(notes.count)").font(.z(size: 11, weight: .medium)).foregroundStyle(Z.faint)
                Spacer()
                Button(ui.lineCollapsed ? "Розгорнути" : "Згорнути") { ui.lineCollapsed.toggle() }
                    .buttonStyle(.plain).font(.z(size: 12, weight: .medium)).foregroundStyle(Z.accentText)
            }
            if !ui.lineCollapsed {
                ForEach(Array(notes.enumerated()), id: \.offset) { _, n in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(n.date).font(Z.mono).foregroundStyle(Z.faint).frame(width: 38, alignment: .leading)
                        Text(n.kind).font(.z(size: 10, weight: .semibold)).foregroundStyle(n.kind == "AI" ? Z.accentText : Z.muted)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(n.kind == "AI" ? Z.accent.opacity(0.12) : Z.hairline, in: RoundedRectangle(cornerRadius: 5))
                        RichText(text: n.text, size: 12, color: Z.text2)
                    }
                }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.hairline))
    }

    /// «дд.мм» → місяць*100+день для сортування нотаток рядка.
    private static func dayKey(_ s: String) -> Int {
        let p = s.split(separator: ".").compactMap { Int($0) }
        return p.count == 2 ? p[1] * 100 + p[0] : 0
    }

    // MAIN-02d: порожній тред задачі — пояснення і дії-чипи замість кнопок у полі.
    private func emptyTask(_ item: TaskItem) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "sparkle").font(.z(size: 20)).foregroundStyle(Z.accentText)
                .frame(width: 44, height: 44)
                .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text("Розмови по цій задачі ще не було").font(.z(size: 14, weight: .semibold)).foregroundStyle(Z.text)
            Text("Агент бачить задачу, її джерело і коментарі. Почни з однієї дії або напиши своє.")
                .font(.z(size: 12)).foregroundStyle(Z.muted).multilineTextAlignment(.center).frame(maxWidth: 360)
                .fixedSize(horizontal: false, vertical: true)
            FlowRow {
                ForEach(startActions(item), id: \.title) { a in
                    Button { send(a.text) } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkle").font(.z(size: 11)).foregroundStyle(Z.accentText)
                            Text(a.title).font(.z(size: 12)).foregroundStyle(Z.text)
                        }
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(Z.surface, in: Capsule())
                        .overlay(Capsule().strokeBorder(Z.line))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.agent.isAvailable)
                }
            }
            .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28).padding(.horizontal, 8)
    }

    private func startActions(_ item: TaskItem) -> [ComposerAction] {
        var a = [
            ComposerAction(title: "Візьмись за задачу", icon: "sparkle", text: "Візьмись за цю задачу: розберись, зроби, що можеш, і скажи, що лишилось."),
            ComposerAction(title: "Розпиши кроки", icon: "sparkle", text: "Розпиши кроки для цієї задачі: що зробити, в якому порядку і що потрібно від мене. Нічого не змінюй."),
        ]
        if let src = item.parts.collectedSource {
            let channel = src.split(separator: " ").first.map(String.init) ?? src
            a.append(ComposerAction(title: "Чернетка відповіді в \(channel)", icon: "sparkle",
                                    text: "Підготуй чернетку відповіді в \(src) по цій задачі. Нічого не надсилай — лише текст чернетки тут."))
        }
        a.append(ComposerAction(title: "Знайди в базі, що вже є", icon: "sparkle",
                                text: "Знайди в базі, що вже є по цій задачі (нотатки, міти, треди), і коротко підсумуй з посиланнями на файли. Нічого не змінюй."))
        return a
    }

    @ViewBuilder private func bubble(_ m: TaskThread.Message, index: Int) -> some View {
        let time = DateFormats.HHmm.string(from: m.at)
        switch m.author {
        case .me:
            VStack(alignment: .trailing, spacing: 3) {
                let shape = UnevenRoundedRectangle(topLeadingRadius: 16, bottomLeadingRadius: 16, bottomTrailingRadius: 4, topTrailingRadius: 16)
                // MAIN-41a: зображення повідомлення — мініатюри 120 px у бульбашці, клік — повний розмір.
                let refs = Attachments.refs(in: m.text)
                VStack(alignment: .leading, spacing: 6) {
                    RichText(text: refs.isEmpty ? m.text : Attachments.stripping(m.text), size: 13, color: Z.text)
                    if !refs.isEmpty { AttachmentGallery(refs: refs) }
                }
                    .padding(EdgeInsets(top: 9, leading: 13, bottom: 9, trailing: 13))
                    .background(Self.myBubble, in: shape)
                    .overlay(shape.strokeBorder(Z.line))
                Text(time).font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            .frame(maxWidth: 330, alignment: .trailing)   // MAIN-02g
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .agent, .error:
            let ext = ExternalAction.split(m.text)
            let proposal = TaskProposal.split(ext.body)   // MAIN-40: ```task — «Агент пропонує хвіст»
            let body = ThreadQuestion.parse(proposal.body).body
            // MAIN-02k (5): `шлях` у коді — посилання, якщо такий файл є в базі зараз.
            let doc = MarkdownDoc.parse(linkified(body, index: index))
            let split = ReplySummary.split(doc)
            let long = doc.blocks.count > 4 || body.count > 700
            let open = ui.expanded.contains(index)
            let prepared = m.author == .agent && (m.meta?.hasPrefix(TailsPrep.mark) ?? false)
            VStack(alignment: .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 8) {
                    // MAIN-02h: хід фонової підготовки — картка «✦ АГЕНТ ПІДГОТУВАВ · коли · та сама розмова».
                    if prepared {
                        HStack(spacing: 8) {
                            Text("✦").foregroundStyle(Z.accentText)
                            Text("АГЕНТ ПІДГОТУВАВ").font(.z(size: 12, weight: .bold)).tracking(0.5).foregroundStyle(Z.accentText)
                            Text("\(time) · та сама розмова").font(.z(size: 12)).foregroundStyle(Z.faint)
                        }
                    }
                    if m.author == .agent, split.hasLead {
                        summaryBlock(split.lead)
                        if !split.rest.isEmpty, open || !long {
                            MarkdownView(doc: MarkdownDoc(frontmatter: [], blocks: split.rest), base: model.lebase.root, size: 13)
                        }
                        if !split.leftover.isEmpty { leftoverBlock(split.leftover) }
                    } else {
                        MarkdownView(doc: open || !long ? doc : collapsed(doc), base: model.lebase.root, size: 13)
                    }
                    if long, !(m.author == .agent && split.hasLead && split.rest.isEmpty) {
                        Button(open ? "згорнути" : "розгорнути повністю") {
                            if open { ui.expanded.remove(index) } else { ui.expanded.insert(index) }
                        }
                        .buttonStyle(.plain).foregroundStyle(Z.accentText).font(.z(size: 12))
                    }
                    // MAIN-02k: «ЗМІНИВ ЦЕЙ ХІД» — одразу під текстом, перед «14 с · $0.09»; клік — файл у «Базі».
                    if let f = ui.files[index], let t = thread {
                        ThreadFilesBlock(files: f) { e in ThreadReturn.shared.open(e.path, thread: t, index: index, model: model) }
                    }
                    if let meta = m.meta {
                        Text(meta).font(.z(size: 11)).foregroundStyle(Z.muted)
                    }
                }
                .padding(m.author == .error || prepared ? EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14) : EdgeInsets())
                .background(m.author == .error ? Z.red.opacity(0.10) : prepared ? Z.accent.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 12))
                .overlay { if prepared { RoundedRectangle(cornerRadius: 12).strokeBorder(Z.accent.opacity(0.4)) } }
                if prepared, let t = thread, index == t.messages.count - 1 {
                    let key = "\(t.id)#\(index)"
                    let pending = ext.action.flatMap { ExternalHandled.contains(key) ? nil : $0 }
                    // MAIN-02h: чернетка назовні — дослівно в картці, «Надіслати в <сервіс>…» → «так» (ConfirmDialog).
                    if let a = pending {
                        Text(a.text).font(.z(size: 13)).foregroundStyle(Z.text2).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Z.window, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.hairline))
                    }
                    HStack(spacing: 8) {
                        if let a = pending {
                            Button("\(a.verb.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Надіслати") в \(a.service)…") { ui.sendPrepared = (a, key) }
                                .buttonStyle(PillButtonStyle(primary: true))
                        }
                        Button("Правити") { ui.composer.text = pending?.draft ?? "Поправ підготовлене: " }.buttonStyle(PillButtonStyle())
                        Button("Відкинути") { if pending != nil { ExternalHandled.insert(key) }; AppModel.shared.dismissPrep(threadId: t.id) }.buttonStyle(PillButtonStyle())
                        Spacer(minLength: 8)
                        Text(pending != nil ? "надішле лише після твого «так»" : "назовні — лише після твого «так»").font(.z(size: 11)).foregroundStyle(Z.faint)
                    }
                    .padding(.top, 4)
                }
                Text("\(m.author == .error ? "помилка" : "агент") · \(time)").font(.z(size: 11)).foregroundStyle(Z.faint)
                if !prepared, let a = ext.action, let t = thread, index == t.messages.count - 1, !ExternalHandled.contains("\(t.id)#\(index)") {
                    let key = "\(t.id)#\(index)"
                    ExternalActionCard(action: a,
                                       onSend: { ExternalTouchID.confirm(a) { ExternalHandled.insert(key); AppModel.shared.agent.approve(a); send(a.confirmPrompt) } },
                                       onEdit: { ExternalHandled.insert(key); ui.composer.text = a.draft },
                                       onCancel: { ExternalHandled.insert(key) })
                        .padding(.top, 6)
                }
                if !proposal.tasks.isEmpty, let t = thread, !model.tailsOff {
                    TaskProposalCard(key: "task:\(t.id)#\(index)", tasks: proposal.tasks, project: ProjectCode(t.project ?? model.focusProject.code),
                                     thread: t.id, threadTitle: t.task ?? t.file, active: index == t.messages.count - 1)
                        .padding(.top, 6)
                }
            }
            // MAIN-02g: у широкій панелі відповідь іде на всю ширину, межа — лише для читабельності.
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Бульбашка «ти» — піднята поверхня з рамкою (дизайн v2).
    static let myBubble = Z.raised

    /// Підсумок агента (перший абзац відповіді) — виділеним блоком угорі бульбашки.
    private func summaryBlock(_ blocks: [MarkdownDoc.Block]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ПІДСУМОК").font(.z(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(Z.accentText)
            MarkdownView(doc: MarkdownDoc(frontmatter: [], blocks: blocks), base: model.lebase.root, size: 13)
        }
        .padding(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.accent.opacity(0.45)))
    }

    /// «Що лишилось» — окремим блоком, видно навіть у згорнутій відповіді.
    private func leftoverBlock(_ blocks: [MarkdownDoc.Block]) -> some View {
        MarkdownView(doc: MarkdownDoc(frontmatter: [], blocks: blocks), base: model.lebase.root, size: 13)
            .padding(EdgeInsets(top: 8, leading: 10, bottom: 8, trailing: 10))
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.yellow.opacity(0.35)))
    }

    /// Згорнута відповідь: заголовок/абзац і до трьох пунктів першого списку.
    private func collapsed(_ doc: MarkdownDoc) -> MarkdownDoc {
        var out: [MarkdownDoc.Block] = []
        for b in doc.blocks {
            if case .list(let items) = b {
                out.append(.list(Array(items.filter { $0.level == 0 }.prefix(3))))
                break
            }
            out.append(b)
            if out.count >= 2 { break }
        }
        return MarkdownDoc(frontmatter: [], blocks: out)
    }

    @ViewBuilder private var workingBubble: some View {
        VStack(alignment: .leading, spacing: 0) {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            if state == .queued {
                Text(model.agent.runs.contains(where: { !$0.record.kind.canRunInParallel }) ? "у черзі — агент зайнятий іншим запуском" : "у черзі — уже йдуть \(model.agent.runs.count) треди").font(.z(size: 12)).foregroundStyle(Z.muted)
            } else if let id = thread?.id, let run = model.agent.run(forThread: id) {
                let c = run.record
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    VStack(alignment: .leading, spacing: 2) {
                        Text("агент працює · \(model.agent.elapsedLabel(c, now: ctx.date))").font(.z(size: 12))
                        if let last = run.live.last(where: { $0.kind == .tool }) {
                            Text(last.text).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).lineLimit(1)
                        }
                    }
                }
                Spacer()
                Button("Зупинити") { model.agent.stop(run.id) }.buttonStyle(PillButtonStyle())
            }
        }
        .padding(10)
        .surface(12)
        // MAIN-02k (3): «ПИШЕ ЗАРАЗ» — щойно записаний файл уже можна відкрити; хід скінчився — стане «ЗМІНИВ ЦЕЙ ХІД».
        if let t = thread, let run = model.agent.run(forThread: t.id), !ThreadFiles.live(run.written).isEmpty {
            ThreadFilesBlock(files: ThreadRunFiles(entries: ThreadFiles.live(run.written), sha: nil), live: true) { e in
                ThreadReturn.shared.open(e.path, thread: t, index: max(0, t.messages.count - 1), model: model)
            }
        }
        }
    }

    // MARK: Питання і поле

    private func questionStrip(_ q: ThreadQuestion) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            (Text("Агент питає: ").bold().foregroundColor(Z.accentText) + Text(q.text)).font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
            if !q.options.isEmpty {
                FlowRow {
                    ForEach(Array(q.options.enumerated()), id: \.offset) { i, o in
                        Button(o) { send(o) }.buttonStyle(PillButtonStyle(primary: i == 0))
                    }
                }
            }
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.accent.opacity(0.45)))
    }

    private var composer: some View {
        var actions: [ComposerAction] = []
        // Агент уже відповідав у треді (навіть якщо сесія не збереглась) — «Продовжуй», а не «Візьмись».
        let started = thread?.session != nil || (thread?.lastAgentMessage != nil)
        // Порожній тред задачі — дії-чипами посередині (MAIN-02d), у полі їх не дублюємо.
        let empty = item != nil && (thread?.messages.isEmpty ?? true)
        if (item != nil || started) && !empty {
            actions.append(!started
                ? ComposerAction(title: "Візьмись за задачу", icon: "play", text: "Візьмись за цю задачу: розберись, зроби, що можеш, і скажи, що лишилось.")
                : ComposerAction(title: "Продовжуй", icon: "arrow.right", text: "Продовжуй"))
        }
        if item != nil, started {
            actions.append(ComposerAction(title: "Підсумуй у рядок", icon: "text.append",
                text: "Підсумуй у рядок задачі: допиши до цього рядка в tasks.md « — AI \(DateFormats.ddMM.string(from: Date())): <що зроблено, що блокує>» одним рядком; позначку <!-- t:… --> не прибирай."))
        }
        let placeholder = started ? "Напиши агенту — та сама сесія…"
            : item == nil ? "Що хочеш дізнатись про файл?" : "Напиши агенту про цю задачу…"
        return AgentComposer(state: ui.composer, placeholder: placeholder, showProject: false, actions: actions, busy: busy) { text, _ in
            send(text)
        }
        .help(footer)
    }

    private var footer: String {
        var parts: [String] = []
        if let s = thread?.session { parts.append("сесія \(s.prefix(4))") }
        parts.append("синхр. автоматично")
        return parts.joined(separator: " · ")
    }

    private func send(_ text: String) {
        let t = text.trimmed
        guard !t.isEmpty, !busy else { return }
        model.sendToThread(t, subject: subject)
        ui.composer.text = ""
    }
}

/// Ширина панелі треда («Хвости», «База»): тягнеш ліву межу, ширина запамʼятовується; подвійний клік — типова.
/// MAIN-02g: поки ширину не тягнули (`custom` = false), у «Хвостах» список — 600 pt, тред — уся решта вікна.
@MainActor
final class ThreadPanelWidth: ObservableObject {
    static let shared = ThreadPanelWidth()
    static let standard: CGFloat = 520
    static let range: ClosedRange<CGFloat> = 380...1100
    /// MAIN-02g: ширина списку «Хвостів» поруч із тредом, поки ширину панелі не тягнули.
    static let tailsList: CGFloat = 600

    @Published var width: CGFloat
    /// Людина тягнула межу — далі лише її ширина; подвійний клік повертає типову.
    @Published private(set) var custom: Bool
    fileprivate var dragStart: CGFloat?
    private let key = "threadPanelWidth"

    private init() {
        let w = UserDefaults.standard.double(forKey: key)
        custom = w > 0
        width = w > 0 ? min(max(CGFloat(w), Self.range.lowerBound), Self.range.upperBound) : Self.standard
    }

    func save() { custom = true; UserDefaults.standard.set(Double(width), forKey: key) }

    func reset() { width = Self.standard; custom = false; UserDefaults.standard.removeObject(forKey: key) }

    /// Ширина панелі: `listWidth` — типова ширина списку ліворуч (лише поки не тягнули), `reserve` — мінімум під список.
    func resolved(available: CGFloat, reserve: CGFloat, listWidth: CGFloat?) -> CGFloat {
        let want = !custom && listWidth != nil ? max(Self.standard, available - listWidth!) : width
        return max(Self.range.lowerBound, min(want, Self.range.upperBound, available - reserve))
    }
}

/// Межа ліворуч від панелі треда: лінія + зона 8 pt, курсор ↔, перетягування змінює ширину.
struct ThreadPanelResizer: View {
    @ObservedObject var size = ThreadPanelWidth.shared
    /// Ширина, з якою панель зараз намальована (типова у «Хвостах» — не `size.width`), — від неї тягнемо без стрибка.
    var current: CGFloat? = nil

    var body: some View {
        Divider()
            .overlay(
                Color.clear
                    .frame(width: 8)
                    .contentShape(Rectangle())
                    .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { v in
                                let start = size.dragStart ?? current ?? size.width
                                size.dragStart = start
                                // Ліворуч лишаємо щонайменше 460 pt під список.
                                let maxW = min(ThreadPanelWidth.range.upperBound, MainWindowController.shared.contentWidth - 460)
                                size.width = min(max(start - v.translation.width, ThreadPanelWidth.range.lowerBound), max(maxW, ThreadPanelWidth.range.lowerBound))
                            }
                            .onEnded { _ in size.dragStart = nil; size.save() }
                    )
                    .onTapGesture(count: 2) { size.reset() }
                    .help("Тягни, щоб змінити ширину; подвійний клік — типова")
            )
    }
}

extension View {
    /// Панель треда змінної ширини: межа ліворуч і запамʼятована ширина.
    /// `available` — ширина батьківського HStack, `reserve` — скільки лишити ліворуч (список, бічна панель бази).
    /// `listWidth` — MAIN-02g: поки ширину не тягнули, список ліворуч такої ширини, панель — решта.
    func resizableThreadPanel(available: CGFloat, reserve: CGFloat, listWidth: CGFloat? = nil) -> some View {
        modifier(ResizableThreadPanel(available: available, reserve: reserve, listWidth: listWidth))
    }
}

private struct ResizableThreadPanel: ViewModifier {
    @ObservedObject var size = ThreadPanelWidth.shared
    let available: CGFloat
    let reserve: CGFloat
    let listWidth: CGFloat?
    func body(content: Content) -> some View {
        // Ліворуч лишаємо `reserve` під список, навіть якщо збережена ширина більша (вікно звузили) — інакше панель вилазить за край.
        let w = size.resolved(available: available, reserve: reserve, listWidth: listWidth)
        HStack(spacing: 0) {
            ThreadPanelResizer(current: w)
            content.frame(width: w)
        }
    }
}
