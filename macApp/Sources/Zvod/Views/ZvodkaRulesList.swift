import AppKit
import SwiftUI
import ZvodCore

@MainActor
final class RulesListState: ObservableObject {
    @Published var rules: [ZvodkaRule] = []
    /// Рядок, що редагується (✎ або «+ Правило»), і текст джерела в полі.
    @Published var editing: Int?
    @Published var draft = ""
    /// Новий рядок з «+ Правило» ще не збережено — Esc його прибирає.
    @Published var adding = false
    /// Підсвічене після тосту (MAIN-10b → SET-04c): джерело правила, рамка 3 с і «щойно».
    @Published var flash: String?
}

// SET-04c
/// Збір → «Що шукати і як застосовувати» → «ПРАВИЛА · КУДИ КЛАСТИ»: правила сфер з `.lebase/zvodka/rules.md` списком —
/// «з <джерело> → сфера», сфера міняється в рядку, ✎ — джерело, × — видалити (тост «Скасувати»), «+ Правило».
/// Решта рядків файлу — «Своя інструкція» полем вище; пишуться обидва в той самий файл (`ZvodkaRule.file`).
struct ZvodkaRulesList: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var ui = RulesListState()
    @FocusState private var fieldFocused: Bool
    /// Після зміни списку — перечитати поле «Своя інструкція» (вона в тому ж файлі).
    var onSaved: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("ПРАВИЛА · КУДИ КЛАСТИ").font(.z(size: 11, weight: .bold)).tracking(0.6).foregroundStyle(Z.muted)
                Spacer()
                LinkButton(title: "+ Правило") { add() }.disabled(ui.editing != nil)
            }
            .padding(.horizontal, 10).padding(.bottom, 6)
            if ui.rules.isEmpty {
                Text("Правил ще немає. Зʼявляться, коли переносиш знахідку в іншу сферу і натискаєш «Запамʼятати» — або додай сам.")
                    .font(.z(size: 12)).foregroundStyle(Z.text2).multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity).padding(.vertical, 18).padding(.horizontal, 12)
            } else {
                ScrollViewReader { proxy in
                    VStack(spacing: 0) {
                        ForEach(Array(ui.rules.enumerated()), id: \.offset) { i, r in
                            Group {
                                if ui.editing == i { editRow(i, r) } else { row(i, r, last: i == ui.rules.count - 1) }
                            }
                            .id(ZvodkaRuns.ruleFragment(r.source))
                        }
                    }
                    .onAppear { scrollToFlash(proxy) }
                    .onChange(of: ui.flash) { _, _ in scrollToFlash(proxy) }
                }
            }
            HStack {
                Text("з .lebase/zvodka/rules.md").font(.z(size: 11)).foregroundStyle(Z.faint)
                Spacer()
                LinkButton(title: "Відкрити файл") {
                    let u = ZvodkaRuns.rulesURL(model.lebase.root)
                    if FileManager.default.fileExists(atPath: u.path) { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                }
            }
            .padding(.horizontal, 10).padding(.top, 8)
        }
        .padding(.top, 8).padding(.horizontal, 6).padding(.bottom, 6)
        .background(Z.raised.opacity(0.5), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Z.hairline))
        .onAppear { load(); takeHighlight() }
        .onChange(of: model.highlightRule) { _, _ in load(); takeHighlight() }
    }

    // MARK: Рядки

    private func row(_ i: Int, _ r: ZvodkaRule, last: Bool) -> some View {
        let fresh = ui.flash == ZvodkaRuns.ruleFragment(r.source)
        return HStack(spacing: 10) {
            HStack(spacing: 8) {
                Text("з").font(.z(size: 13)).foregroundStyle(Z.text2)
                Text(r.source).font(.z(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(Z.raised, in: RoundedRectangle(cornerRadius: 6))
                Text("→").font(.z(size: 13)).foregroundStyle(Z.faint)
                spherePicker(i, r)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let m = r.meta(fresh: fresh) {
                Text(m).font(.z(size: 11)).foregroundStyle(fresh ? Z.accentText : Z.faint).lineLimit(1).fixedSize()
            }
            Button { ui.draft = r.source; ui.adding = false; ui.editing = i; fieldFocused = true } label: { Image(systemName: "pencil") }
                .buttonStyle(IconButtonStyle()).help("Змінити джерело").accessibilityLabel("Змінити джерело")
                .disabled(ui.editing != nil)
            Button { delete(i) } label: { Image(systemName: "xmark") }
                .buttonStyle(IconButtonStyle()).help("Видалити правило").accessibilityLabel("Видалити правило")
                .disabled(ui.editing != nil)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(fresh ? Z.accent.opacity(0.14) : .clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(fresh ? Z.accent : .clear, lineWidth: 1.5))
        .overlay(alignment: .bottom) { if !last && !fresh { Rectangle().fill(Z.hairline).frame(height: 1) } }
        .animation(Motion.appear(0.2), value: fresh)
    }

    private func editRow(_ i: Int, _ r: ZvodkaRule) -> some View {
        HStack(spacing: 8) {
            Text("з").font(.z(size: 13)).foregroundStyle(Z.text2)
            TextField("#канал, міт, пошта · домен…", text: $ui.draft)
                .textFieldStyle(.plain).font(.z(size: 12, design: .monospaced))
                .padding(.horizontal, 8).frame(height: 28)
                .background(Z.window, in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Z.accent))
                .focused($fieldFocused)
                .onSubmit { saveEdit(i) }
                .onExitCommand { cancelEdit() }
            Text("→").font(.z(size: 13)).foregroundStyle(Z.faint)
            spherePicker(i, r)
            Button("Зберегти") { saveEdit(i) }.buttonStyle(PillButtonStyle(primary: true, height: 28))
                .disabled(ZvodkaRuns.ruleFragment(ui.draft).isEmpty)
            Button("Esc") { cancelEdit() }.buttonStyle(.plain).font(.z(size: 12)).foregroundStyle(Z.text2)
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 9))
    }

    private func spherePicker(_ i: Int, _ r: ZvodkaRule) -> some View {
        let p = ProjectCode(r.code)
        return Menu {
            ForEach(model.spheres.filter { !$0.isArchived }, id: \.code) { s in
                Button(s.title) { setSphere(i, code: s.code, title: s.title) }
            }
        } label: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3).fill(model.sphereColor(p)).frame(width: 7, height: 7)
                Text(model.sphere(p)?.title ?? r.sphereTitle).font(.z(size: 12)).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.down").font(.z(size: 9)).foregroundStyle(Z.faint)
            }
            .padding(.horizontal, 8).frame(width: 120, height: 26)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: 7))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Z.hairline))
        }
        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Сфера: \(model.sphere(p)?.title ?? r.sphereTitle)")
    }

    // MARK: Дії

    private func load() {
        ui.rules = ZvodkaRule.split(ZvodkaRuns.rules(lebase: model.lebase.root)).rules
        if let e = ui.editing, e >= ui.rules.count { ui.editing = nil }
    }

    /// Рядок з тосту: прокрутка, рамка 3 с і «щойно» (MAIN-10b).
    private func takeHighlight() {
        guard let h = model.highlightRule else { return }
        model.highlightRule = nil
        ui.flash = h
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { if ui.flash == h { ui.flash = nil } }
    }

    private func scrollToFlash(_ proxy: ScrollViewProxy) {
        guard let f = ui.flash else { return }
        withMotion(Motion.move) { proxy.scrollTo(f, anchor: .center) }
    }

    private func add() {
        let first = model.spheres.first { !$0.isArchived }
        ui.rules.append(ZvodkaRule(source: "", sphereTitle: first?.title ?? model.sphereTitle(model.defaultProject), code: first?.code ?? model.defaultProject.code,
                                   date: DateFormats.ddMM.string(from: Date()), origin: ZvodkaRule.manual))
        ui.draft = ""; ui.adding = true; ui.editing = ui.rules.count - 1; fieldFocused = true
    }

    private func saveEdit(_ i: Int) {
        let src = ZvodkaRuns.ruleFragment(ui.draft)
        guard !src.isEmpty, ui.rules.indices.contains(i) else { return }
        ui.rules[i].source = src
        ui.editing = nil; ui.adding = false
        write(ui.rules)
    }

    private func cancelEdit() {
        if ui.adding, let i = ui.editing, ui.rules.indices.contains(i) { ui.rules.remove(at: i) }
        ui.editing = nil; ui.adding = false
    }

    private func setSphere(_ i: Int, code: String, title: String) {
        guard ui.rules.indices.contains(i) else { return }
        ui.rules[i].code = code; ui.rules[i].sphereTitle = title
        if ui.editing == i { return }   // новий рядок — збережеться з джерелом
        write(ui.rules)
    }

    private func delete(_ i: Int) {
        guard ui.rules.indices.contains(i) else { return }
        let before = ui.rules
        let gone = ui.rules.remove(at: i)
        write(ui.rules)
        model.showToast("Правило «з \(ZvodkaRuns.ruleButtonFragment(gone.source))» видалено",
                        action: ToastAction(title: "Скасувати", shortcut: nil) { [weak model] in
                            guard let model else { return }
                            Self.save(before, model: model)
                            model.highlightRule = nil
                            NotificationCenter.default.post(name: .zvodkaRulesChanged, object: nil)
                        })
    }

    /// Пише список разом з чинною «Своєю інструкцією» з диска (незбережене в полі не чіпаємо) — у коміт пакетом.
    private func write(_ rules: [ZvodkaRule]) {
        Self.save(rules, model: model)
        onSaved()
    }

    static func save(_ rules: [ZvodkaRule], model: AppModel) {
        let root = model.lebase.root
        let instruction = ZvodkaRule.split(ZvodkaRuns.rules(lebase: root)).instruction
        let url = ZvodkaRuns.rulesURL(root)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ZvodkaRule.file(instruction: instruction, rules: rules).write(to: url, atomically: true, encoding: .utf8)
            model.zvodkaRulesSaved(quiet: true)
        } catch { model.showToast("Не вдалося: \(error.localizedDescription)") }
    }
}

extension Notification.Name {
    /// Правила Збору змінено поза списком («Скасувати» після видалення) — список перечитується.
    static let zvodkaRulesChanged = Notification.Name("lebase.zvodkaRulesChanged")
}

@MainActor
final class ZvodkaSkillUI: ObservableObject {
    @Published var editing = false
    @Published var request = ""
    @Published var confirmRestore = false
}

/// SET-04d (2): тред правки скіла в картці — твій запит, відповідь агента (або «править…»), різниця і рішення.
struct SkillDraftThread: View {
    @EnvironmentObject var model: AppModel
    let request: String
    let busy: Bool
    let own: Bool

    var body: some View {
        let diff = model.zvodkaSkillDraft.map { TextDiff.make(old: model.zvodkaSkillCurrent, new: $0.text) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Скіл збору").font(.z(size: 13, weight: .semibold))
                Text(".claude/skills/zvodka").font(.z(size: 11, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Z.raised, in: RoundedRectangle(cornerRadius: 5))
                Spacer()
                Text("тред агента").font(.z(size: 12)).foregroundStyle(Z.faint)
            }
            if !own {
                bubble("Скопіював вбудований v\(ZvodkaSkill.version) — правимо твою копію. У базу вона ляже, коли приймеш.", mine: false)
            }
            if !request.isEmpty { bubble(request, mine: true) }
            if busy {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("агент править…").font(.z(size: 12)).foregroundStyle(Z.muted) }
            } else if let d = diff {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(model.zvodkaSkillDraftReply.map { String($0.prefix(400)) } ?? "Готово.").font(.z(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("SKILL.md " + d.stat).font(.z(size: 11, design: .monospaced))
                        .padding(.horizontal, 6).padding(.vertical, 2).background(Z.raised, in: RoundedRectangle(cornerRadius: 5)).fixedSize()
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Z.raised, in: RoundedRectangle(cornerRadius: 10))
                .frame(maxWidth: 480, alignment: .leading)
                HStack(spacing: 8) {
                    Spacer()
                    LinkButton(title: "Показати зміни") { model.showZvodkaSkillDiff() }.fixedSize().disabled(d.isEmpty)
                    Button("Відкинути") { model.discardZvodkaSkillDraft() }.buttonStyle(PillButtonStyle())
                    Button("Прийняти") { model.acceptZvodkaSkillDraft() }.buttonStyle(PillButtonStyle(primary: true)).disabled(d.isEmpty)
                }
                if d.isEmpty { SHint("агент нічого не змінив у скілі — напиши точніше або відкинь") }
            }
        }
        .padding(12)
        .surface()
    }

    private func bubble(_ text: String, mine: Bool) -> some View {
        Text(text).font(.z(size: 12)).fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(mine ? Z.accent.opacity(0.14) : Z.raised, in: RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: 480, alignment: mine ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
    }
}

// SET-04d
/// «Скіл збору»: шар 1 — вбудований (оновлюється з аппкою); шар 3 — свій у базі (лише коли треба змінити сам процес).
/// «Правити з агентом…» — перша правка кладе копію в базу; оновлення вбудованого — пропозицією, не перезаписом.
struct ZvodkaSkillCard: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var ui = ZvodkaSkillUI()

    var body: some View {
        let own = model.zvodkaOwnSkill
        SCard("Скіл збору") {
            VStack(alignment: .leading, spacing: 0) {
                let draft = model.zvodkaSkillDraft, busy = model.zvodkaSkillDraftBusy
                SRow("Скіл", last: model.zvodkaUpdateOffer == nil && !ui.editing && draft == nil && !busy) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            Text(own ? "свій" : "вбудований").font(.z(size: 13))
                            if own {
                                if let b = model.zvodkaOwnBasedOn { Badge(text: "на основі v\(b)", tint: Z.muted) }
                                Text(".claude/skills/zvodka").font(.z(size: 11, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Z.raised, in: RoundedRectangle(cornerRadius: 5))
                            } else {
                                Badge(text: "v\(ZvodkaSkill.version)", tint: Z.accentText)
                            }
                            Spacer()
                            Button("Правити з агентом…") { ui.editing.toggle() }.buttonStyle(PillButtonStyle())
                                .disabled(!model.agent.isAvailable)
                        }
                        if own {
                            LinkButton(title: "Повернути вбудований…") { ui.confirmRestore = true }.fixedSize()
                            SHint("живе в базі, у git · оновлення аппки приходять пропозицією — не перезаписують")
                        } else {
                            SHint("оновлюється разом з аппкою · що шукати й куди класти — краще через «Своя інструкція» нижче; скіл правиш, коли треба змінити сам процес збору")
                        }
                    }
                }
                if let v = model.zvodkaUpdateOffer {
                    HStack(spacing: 10) {
                        (Text("Вбудований оновився до v\(v)").fontWeight(.semibold)
                         + Text(" · твій на основі v\(model.zvodkaOwnBasedOn ?? 0)").foregroundColor(Z.muted)
                         // SET-04d (4): що саме змінилось.
                         + Text(ZvodkaSkill.changesSince(model.zvodkaOwnBasedOn).map { " · \($0)" } ?? "").foregroundColor(Z.muted))
                            .font(.z(size: 12)).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("Адаптувати з агентом") { model.adaptZvodkaSkill() }.buttonStyle(PillButtonStyle(primary: true))
                            .disabled(!model.agent.isAvailable || busy)
                        LinkButton(title: "Порівняти") { model.showZvodkaSkillDiff(compareBuiltin: true) }.fixedSize()   // SET-04d (4)
                        LinkButton(title: "Лишити як є") { model.keepZvodkaSkill() }.fixedSize()
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                    .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
                    .padding(EdgeInsets(top: 0, leading: 16, bottom: 12, trailing: 16))
                }
                // SET-04d (2): розмова в картці — запит, відповідь агента, «Показати зміни / Відкинути / Прийняти».
                if draft != nil || busy {
                    SkillDraftThread(request: draft?.request ?? "", busy: busy, own: own)
                        .padding(EdgeInsets(top: 0, leading: 16, bottom: ui.editing ? 8 : 14, trailing: 16))
                }
                if ui.editing {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(draft != nil ? "Що ще змінити? Агент правитиме ту саму чернетку." : own ? "Що змінити в процесі збору?" : "Агент правитиме копію вбудованого v\(ZvodkaSkill.version); у базу вона ляже, коли приймеш. Що змінити в процесі збору?")
                            .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                        TextField("напр. «Slack читай лише до 19:00, нічні — наступного ранку окремим блоком»", text: $ui.request, axis: .vertical)
                            .textFieldStyle(ZFieldStyle()).lineLimit(2...5)
                        HStack {
                            Spacer()
                            LinkButton(title: "Скасувати") { ui.editing = false; ui.request = "" }.fixedSize()
                            Button("Передати агенту") {
                                model.editZvodkaSkill(ui.request); ui.editing = false; ui.request = ""
                            }
                            .buttonStyle(PillButtonStyle(primary: true)).disabled(ui.request.trimmed.isEmpty)
                        }
                    }
                    .padding(EdgeInsets(top: 0, leading: 16, bottom: 14, trailing: 16))
                }
            }
        }
        .sheet(isPresented: $ui.confirmRestore) {
            ConfirmDialog(title: "Повернути вбудований скіл?",
                          message: ".claude/skills/zvodka буде видалено з бази, збір піде за вбудованим v\(ZvodkaSkill.version). Твій — в історії git.",
                          confirm: "Повернути", danger: false, cancel: { ui.confirmRestore = false }) { _ in
                ui.confirmRestore = false
                model.restoreBuiltinZvodka()
            }
        }
    }
}
