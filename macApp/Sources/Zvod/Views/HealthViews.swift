import SwiftUI
import ZvodCore

// ST-40, ST-40a
/// Перевірка при запуску на «Сьогодні»: лише блокери, однією смугою — найважливіший, «ще N проблем»,
/// головна дія і «Надіслати розробнику». Попередження сюди не йдуть (чип у шапці й Налаштування → Загальне);
/// «Пізніше» немає — без виправлення не працює. Блокер git-імені — поля прямо в картці (ST-40a);
/// після «Зберегти» картка 3 с зелена «Виправлено» і зникає.
struct HealthBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let blockers = model.healthBlockers
        VStack(spacing: 8) {
            if let f = model.healthJustFixed { fixedCard(f) }
            if let top = blockers.first {
                if top.fix == .gitIdentity { gitCard(top) } else { strip(top, more: blockers.count - 1) }
            }
        }
        .animation(Motion.appear(0.2), value: model.healthJustFixed)
    }

    private func strip(_ top: HealthItem, more: Int) -> some View {
        HStack(spacing: 10) {
            Text("!").font(.z(size: 13, weight: .bold)).foregroundStyle(Z.red).frame(width: 14)
            Text(top.summary).font(.z(size: 13, weight: .medium)).foregroundStyle(Z.text)
                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
            if more > 0 {
                Button(HealthCheck.moreLabel(more)) { SettingsOpener.open(section: .general) }
                    .buttonStyle(.plain).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize()
            }
            Spacer(minLength: 8)
            if model.healthChecking { ProgressView().controlSize(.mini) }
            if let t = top.fixTitle, top.fix != nil {
                Button(t) { model.fixHealth(top) }.buttonStyle(PillButtonStyle(primary: true, height: 28)).fixedSize()
            }
            HealthFeedbackButton(item: top)
        }
        .padding(.horizontal, 14).padding(.vertical, 8).frame(minHeight: 44)
        .background(Z.red.opacity(0.10), in: RoundedRectangle(cornerRadius: Z.rCard))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard).strokeBorder(Z.red.opacity(0.35)))
        .transition(Motion.slide(.top))
    }

    // ST-40a «Блокер git на «Сьогодні»»
    private func gitCard(_ item: HealthItem) -> some View {
        let p = item.prefill ?? .init()
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text("●").font(.z(size: 11)).foregroundStyle(Z.red)
                Text("Заважає: " + item.summary).font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if model.healthChecking { ProgressView().controlSize(.mini) }
            }
            GitIdentityFields(prefill: p, compact: true).id(p.name + p.email)
            HStack(spacing: 4) {
                Text("Запишу в git config цієї бази (не глобально)." + (p.source.isEmpty ? "" : " Взяв з \(p.source) — перевір."))
                    .font(.z(size: 12)).foregroundStyle(Z.muted)
                LinkButton(title: "Інші проблеми — Налаштування → Стан аппки") { SettingsOpener.open(section: .general) }.fixedSize()
            }
        }
        .padding(14)
        .background(Z.red.opacity(0.08), in: RoundedRectangle(cornerRadius: Z.rCard))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard).strokeBorder(Z.red.opacity(0.35)))
        .transition(Motion.slide(.top))
    }

    private func fixedCard(_ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.green)
            Text("Виправлено").font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.text)
            Text(text).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
            Spacer()
        }
        .padding(.horizontal, 14).frame(minHeight: 44)
        .background(Z.green.opacity(0.10), in: RoundedRectangle(cornerRadius: Z.rCard))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard).strokeBorder(Z.green.opacity(0.35)))
        .transition(.opacity)
    }
}

// ST-40 (шапка)
/// Чип стану в шапці: червоний «! N», якщо є блокер; жовтий «⚠ N» — лише попередження (без відкладених «Пізніше»);
/// немає проблем — чипа немає. Клік → Налаштування → Загальне → «Стан аппки».
struct HealthChip: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let blockers = model.healthBlockers.count
        let warnings = model.healthVisibleWarnings.count
        if blockers + warnings > 0 {
            let tint = blockers > 0 ? Z.red : Z.yellow
            Button { SettingsOpener.open(section: .general) } label: {
                Text("\(blockers > 0 ? "!" : "⚠") \(blockers + warnings)").font(.z(size: 11, weight: .semibold)).foregroundStyle(tint)
                    .padding(.horizontal, 8).frame(height: 22)
                    .background(tint.opacity(0.12), in: Capsule())
                    .overlay(Capsule().strokeBorder(tint.opacity(0.5)))
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help(blockers > 0 ? "Стан аппки: щось заважає роботі" : "Стан аппки: варто виправити")
            .accessibilityLabel("Стан аппки")
        }
    }
}

/// ✈ «Надіслати розробнику»: текст і технічні дані (рівень, факт, версія, ОС) підставляються самі.
struct HealthFeedbackButton: View {
    let item: HealthItem
    var body: some View {
        Button {
            let level = item.level == .error ? "блокер" : item.level == .warning ? "попередження" : "авто"
            // Версія, macOS і решта технічних даних додаються у вікні відгуку (`FeedbackDiagnostics`).
            let tech = "рівень: \(level) · id: \(item.id)" + (item.fact.isEmpty ? "" : " · \(item.fact)")
            FeedbackWindow.show(prefill: "Перевірка: \(item.title)\n\(item.detail)\n\n\(tech)", kind: .bug)
        } label: { Image(systemName: "paperplane") }
            .buttonStyle(IconButtonStyle())
            .help("Надіслати розробнику — опис і технічні дані підставляться самі")
            .accessibilityLabel("Надіслати розробнику")
    }
}

/// Рядок «Стан аппки» (ST-41): значок, що не так, дія; для «Git не знає, хто комітить» — поля з підстановкою.
struct HealthRow: View {
    @EnvironmentObject var model: AppModel
    let item: HealthItem
    /// «Оновити» Claude Code — спершу ST-22 «Оновити Claude Code?».
    @StateObject private var confirm = Flag()

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            icon.frame(width: 16).padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title).font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.text)
                if !item.detail.isEmpty {
                    Text(item.detail).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                }
                if item.fix == .gitIdentity { GitIdentityFields(prefill: item.prefill ?? .init()).padding(.top, 6) }
                if !item.configFiles.isEmpty { configFiles.padding(.top, 3) }
            }
            Spacer(minLength: 12)
            if let fix = item.fix, let t = item.fixTitle, fix != .gitIdentity {
                if fix == .updateClaude {
                    // Поки агент працює чи вже оновлюю — не чіпаємо бінар, яким він іде.
                    Button(model.claudeUpdating ? "Оновлюю…" : t) { confirm.on = true }
                        .buttonStyle(PillButtonStyle(height: 28)).fixedSize()
                        .disabled(model.claudeUpdating || model.agent.isRunning)
                        .help(model.agent.isRunning ? "Агент працює — онови, коли він закінчить" : "")
                } else {
                    Button(t) { model.fixHealth(item) }.buttonStyle(PillButtonStyle(primary: item.level == .error, height: 28)).fixedSize()
                }
            }
            if item.level == .warning, item.configFiles.isEmpty { HealthLaterMenu(item: item).padding(.top, 5) }
            if item.level != .ok { HealthFeedbackButton(item: item) }
        }
        .padding(.vertical, 8)
        .sheet(isPresented: $confirm.on) {
            ConfirmDialog(title: "Оновити Claude Code до \(item.version ?? "нової версії")?",
                          message: "Оновлю у фоні, зазвичай за хвилину. Вивід — у ~/Library/Logs/Lebase/claude-update.log. Поки агент працює, кнопка неактивна.",
                          confirm: "Оновити", danger: false,
                          cancel: { confirm.on = false }) { _ in
                confirm.on = false
                model.fixHealth(item)
            }
        }
    }

    // ST-41a
    /// «У базі є налаштування Claude Code»: лише наявні файли — дата зміни і хто (з git; «агент» — головний сигнал),
    /// папка хуків — кількістю; «Показати у Finder» (виділені файли) і «Пізніше» — до зміни файлів.
    private var configFiles: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(item.configFiles, id: \.path) { f in
                HStack(spacing: 8) {
                    Text(f.label).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.text)
                    if !f.note.isEmpty { Text(f.note).font(.z(size: 12)).foregroundStyle(Z.faint) }
                }
            }
            HStack(spacing: 8) {
                Button("Показати у Finder") {
                    let root = model.lebase.root
                    NSWorkspace.shared.activateFileViewerSelecting(item.configFiles.map { root.appendingPathComponent($0.path) })
                }
                .buttonStyle(PillButtonStyle(height: 28)).fixedSize()
                HealthLaterMenu(item: item, pill: true)
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder private var icon: some View {
        if item.autoFixed {
            Image(systemName: "checkmark").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.green)
        } else {
            switch item.level {
            case .ok: Image(systemName: "checkmark").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.green)
            case .warning: Text("⚠").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.yellow)
            case .error: Text("!").font(.z(size: 13, weight: .bold)).foregroundStyle(Z.red)
            }
        }
    }
}

@MainActor
final class GitIdentityDraft: ObservableObject {
    @Published var name: String
    @Published var email: String
    init(_ p: GitIdentityPrefill) { name = p.name; email = p.email }
}

/// Імʼя й пошта для git цієї бази, без термінала: підставлено з GitHub (`gh api user`) або з імені користувача Mac.
struct GitIdentityFields: View {
    @EnvironmentObject var model: AppModel
    let prefill: GitIdentityPrefill
    /// На «Сьогодні» (ST-40a): поля на всю ширину, підказка — під карткою, не тут.
    var compact = false
    @StateObject private var d: GitIdentityDraft

    init(prefill: GitIdentityPrefill, compact: Bool = false) {
        self.prefill = prefill
        self.compact = compact
        _d = StateObject(wrappedValue: GitIdentityDraft(prefill))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("Імʼя", text: $d.name).textFieldStyle(ZFieldStyle()).frame(maxWidth: compact ? .infinity : 200)
                TextField("пошта@приклад.com", text: $d.email).textFieldStyle(ZFieldStyle())
                    .frame(maxWidth: compact ? .infinity : 240).layoutPriority(compact ? 1 : 0)
                Button("Зберегти") { model.saveGitIdentity(name: d.name, email: d.email) }
                    .buttonStyle(PillButtonStyle(primary: true, height: 28)).fixedSize()
                    .disabled(d.name.trimmed.isEmpty || !d.email.contains("@"))
            }
            if !compact {
                SHint((prefill.source.isEmpty ? "" : "підставлено з \(prefill.source) · ") + "запишу в git config для цієї бази")
            }
        }
    }
}

// ST-40a «Попередження · «Пізніше»»
/// «Пізніше» — посилання праворуч у рядку попередження, після кнопки дії: «Нагадати завтра» / «через тиждень» /
/// «Не нагадувати про цю версію» (лише для попереджень про версію). Відкладене — «до 10.11» з «Нагадувати знову».
struct HealthLaterMenu: View {
    @EnvironmentObject var model: AppModel
    let item: HealthItem
    /// ST-41a: кнопкою-пігулкою під переліком, а не посиланням праворуч.
    var pill = false

    var body: some View {
        let label = model.healthSnooze?.label(for: item)
        Menu {
            ForEach(HealthSnooze.options(for: item), id: \.self) { k in
                Button(HealthSnooze.title(k)) { model.snoozeHealth(item, k) }
            }
            if label != nil {
                Divider()
                Button("Нагадувати знову") { model.unsnoozeHealth(item) }
            }
        } label: {
            if pill {
                Text(label ?? "Пізніше").font(.z(size: 12)).foregroundStyle(label == nil ? Z.text : Z.faint)
                    .padding(.horizontal, 12).frame(height: 28)
                    .overlay(Capsule().strokeBorder(Z.line))
                    .contentShape(Capsule())
            } else {
                Text(label ?? "Пізніше").font(.z(size: 12)).foregroundStyle(label == nil ? Z.accentText : Z.faint)
            }
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        .help(label == nil ? "Сховати з чипа в шапці" : "Відкладено — у чипі не рахується")
    }
}

// ST-41
/// Налаштування → Загальне → «Стан аппки»: «Заважає роботі» / «Варто виправити» / «Виправлено автоматично» /
/// «Усе гаразд» (чипи ✓, згорнуто); «перевірено N хв тому» і «Перевірити ще раз».
struct HealthSettingsCard: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var okOpen = Flag()

    var body: some View {
        let errors = model.health.filter { $0.level == .error }
        let warnings = model.health.filter { $0.level == .warning }
        let fixed = model.health.filter(\.autoFixed)
        let ok = model.health.filter { $0.level == .ok && !$0.autoFixed }
        SCard("Стан аппки") {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    SHint("Чи вистачає Lebase всього, щоб працювати. Перевіряю при запуску, після змін бази і виправлень.")
                    Spacer()
                    if let at = model.healthCheckedAt {
                        Text("перевірено \(ModuleSyncStatus.ago(at, now: Date()))").font(.z(size: 11)).foregroundStyle(Z.faint)
                    }
                    Button(model.healthChecking ? "перевіряю…" : "Перевірити ще раз") { model.runHealthCheck(force: true) }
                        .buttonStyle(PillButtonStyle(height: 28)).disabled(model.healthChecking).fixedSize()
                }
                .padding(.vertical, 8)
                if !errors.isEmpty { group("Заважає роботі", errors) }
                if !warnings.isEmpty { group("Варто виправити", warnings) }
                if !fixed.isEmpty { group("Виправлено автоматично", fixed) }
                if !ok.isEmpty {
                    Button { withMotion(Motion.appear(0.15)) { okOpen.on.toggle() } } label: {
                        HStack(spacing: 6) {
                            groupTitle("Усе гаразд")
                            Text(okLabel(ok.count)).font(.z(size: 11)).foregroundStyle(Z.faint)
                            Image(systemName: okOpen.on ? "chevron.up" : "chevron.down").font(.z(size: 9, weight: .semibold)).foregroundStyle(Z.faint)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.top, 10)
                    if okOpen.on {
                        FlowRow {
                            ForEach(ok) { i in
                                Text("✓ \(i.title)").font(.z(size: 11)).foregroundStyle(Z.text2)
                                    .padding(.horizontal, 8).frame(height: 22)
                                    .overlay(Capsule().strokeBorder(Z.line))
                            }
                        }
                        .padding(.top, 6)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 12)
        }
    }

    private func okLabel(_ n: Int) -> String {
        let m10 = n % 10, m100 = n % 100
        return "\(n) " + (m10 == 1 && m100 != 11 ? "перевірка" : (2...4).contains(m10) && !(12...14).contains(m100) ? "перевірки" : "перевірок")
    }

    private func groupTitle(_ t: String) -> some View {
        Text(t).font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.muted)
    }

    private func group(_ title: String, _ items: [HealthItem]) -> some View {
        group(title, items) { EmptyView() }
    }

    private func group<A: View>(_ title: String, _ items: [HealthItem], @ViewBuilder accessory: () -> A) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack { groupTitle(title); Spacer(); accessory() }.padding(.top, 10).padding(.bottom, 2)
            ForEach(Array(items.enumerated()), id: \.element.id) { i, item in
                HealthRow(item: item)
                if i < items.count - 1 { Rectangle().fill(Z.hairline).frame(height: 1) }
            }
        }
    }
}
