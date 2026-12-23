import SwiftUI
import ZvodCore

// Оновлення аппки на екранах (docs/specs/updates.md): MAIN-11a — блок на «Сьогодні», SET-10a — низ бічної панелі,
// SET-10 — Налаштування → Оновлення. Стан — `Updater.shared`, тексти — `UpdateLabels` у ядрі.

private func toneColor(_ t: UpdateTone) -> Color {
    switch t {
    case .quiet: return Z.line
    case .accent: return Z.accent.opacity(0.45)
    case .ok: return Z.green.opacity(0.35)
    case .warn: return Z.yellow.opacity(0.4)
    }
}

/// Позначка ✓ / ! на початку підпису — кольором, решта тексту — приглушена.
private func markedText(_ s: String) -> Text {
    if s.hasPrefix("✓ ") { return Text("✓").foregroundColor(Z.green) + Text(s.dropFirst(1)) }
    if s.hasPrefix("! ") { return Text("!").foregroundColor(Z.yellow) + Text(s.dropFirst(1)) }
    return Text(s)
}

// MAIN-11 / MAIN-11a: блок «нова версія» у шапці «Сьогодні» праворуч від заголовка. Не блок «Сьогодні» (у редакторі
// блоків його немає). × ховає до наступної версії. Будь-яка кнопка — Налаштування → Оновлення.
struct UpdateBlock: View {
    @ObservedObject var up = Updater.shared
    @ObservedObject var model = AppModel.shared

    var body: some View {
        if let c = up.critical {
            CriticalUpdateBlock(version: c.version, reason: c.reason)   // MAIN-11c — замість звичайного блоку
        } else if let from = up.updatedFrom {
            card(UpdateLabels.updated(to: up.currentVersion), close: up.dismissUpdated) {
                up.dismissUpdated(); WhatsNewController.show(from: from)
            }
        } else if !UpdateLabels.hidden(up.phase, hiddenVersion: up.hiddenVersion),
                  let b = UpdateLabels.banner(up.phase, modules: up.rows.count) {
            card(b, close: up.hide) { SettingsOpener.open(section: .updates) }
        }
    }

    private func card(_ b: UpdateLabels.Banner, close: @escaping () -> Void, primary: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            LebaseMark(size: 26)
                .frame(width: 40, height: 40)
                .background(LinearGradient(colors: [Color(hex: 0x2B2E36), Color(hex: 0x15161A)], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(b.title).font(.z(size: 13, weight: .semibold))
                HStack(spacing: 6) {
                    if b.spinning { ProgressView().controlSize(.mini).frame(width: 11, height: 11).tint(Z.accent) }
                    markedText(b.subtitle).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                ForEach(Array(b.buttons.enumerated()), id: \.offset) { i, t in
                    let last = i == b.buttons.count - 1
                    Button(t) { last ? primary() : SettingsOpener.open(section: .updates) }
                        .buttonStyle(PillButtonStyle(primary: last && b.tone != .quiet))
                        .disabled(last && !b.primaryEnabled)
                        .opacity(last && !b.primaryEnabled ? 0.35 : 1)
                }
            }
            Button(action: close) { Image(systemName: "xmark").font(.z(size: 11)) }
                .buttonStyle(.plain).foregroundStyle(Z.faint).frame(width: 24, height: 24)
                .help("Сховати до наступної версії").accessibilityLabel("Сховати до наступної версії")
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 10))
        .frame(maxWidth: 470)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(toneColor(b.tone)))
        .shadow(color: .black.opacity(0.25), radius: 15, y: 10)
        .accessibilityElement(children: .contain)
    }
}

// SET-10a: низ бічної панелі Налаштувань — один рядок і посилання; клік будь-де — Налаштування → Оновлення.
struct UpdateSidebarLine: View {
    @ObservedObject var up = Updater.shared
    var openUpdates: () -> Void

    var body: some View {
        let l = UpdateLabels.sidebar(up.enabled ? up.phase : .current, current: up.currentVersion)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                switch l.tone {
                case .accent: Circle().fill(Z.accent).frame(width: 6, height: 6)
                case .ok: Text("✓").foregroundStyle(Z.green)
                case .warn: Text("!").foregroundStyle(Z.yellow)
                case .quiet: if l.progress != nil { ProgressView().controlSize(.mini).frame(width: 10, height: 10).tint(Z.accent) }
                }
                Text(l.text).foregroundStyle(l.tone == .quiet ? Z.faint : Z.text)
            }
            .font(.z(size: 11))
            .contentShape(Rectangle())
            .onTapGesture { if up.enabled { openUpdates() } }
            if let p = l.progress {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Z.raised)
                        Capsule().fill(Z.accent).frame(width: g.size.width * p)
                    }
                }
                .frame(height: 3).padding(.vertical, 2)
            }
            if let link = l.link { LinkButton(title: link) { openUpdates(); if link == "Перезапустити" { up.install() } } }
        }
    }
}

// SET-10: Налаштування → Оновлення — картка версії, сумісність модулів, «Як оновлювати».
struct UpdatesSettings: View {
    @ObservedObject var up = Updater.shared
    @ObservedObject var network = AppModel.shared.network

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            versionCard
            if up.enabled, !up.rows.isEmpty || !up.adaptModules.isEmpty { compatCard }
            howCard
        }
    }

    private var offlineHint: String? { network.isOnline ? nil : "офлайн — перевірю, коли буде мережа" }

    @ViewBuilder private var versionCard: some View {
        SCard("Оновлення") {
            if !up.enabled {
                SRow("Версія", last: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Lebase \(up.currentVersion)").font(.z(size: 13, weight: .semibold))
                        if let b = up.buildLabel { Text(b).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.muted).textSelection(.enabled) }
                        SHint(up.devHint)
                    }
                }
            } else if let v = up.phase.version {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Lebase \(v)").font(.z(size: 18, weight: .bold))
                        Text(["ти на \(up.currentVersion)", up.size].compactMap { $0 }.joined(separator: " · "))
                            .font(.z(size: 12)).foregroundStyle(Z.muted)
                    }
                    if let s = up.release?.summary { Text(s).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true) }
                    // SET-10: що змінилось — завжди, без кнопки (17.11: картка 0.4.2 без «Нового» лишалась голою).
                    if let r = up.release, r.hasChanges { notes(r) }
                    HStack(spacing: 8) {
                        Button(primaryTitle) { up.install() }
                            .buttonStyle(PillButtonStyle(primary: true))
                            .disabled(!up.phase.canInstall || !network.isOnline)
                        if case .scheduled(_, let at) = up.phase {
                            Text("або сама — \(UpdateLabels.lastCheck(at).replacingOccurrences(of: " ", with: " о "))")
                                .font(.z(size: 12)).foregroundStyle(Z.muted)
                        }
                        if case .downloading(_, let f) = up.phase {
                            Text(f.map { "завантажую… \(Int(($0 * 100).rounded())) %" } ?? "завантажую…").font(.z(size: 12)).foregroundStyle(Z.muted)
                        }
                    }
                    if let h = offlineHint { SHint(h) }
                }
                .padding(16)
            } else {
                SRow("Версія", last: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Lebase \(up.currentVersion) · актуальна").font(.z(size: 13, weight: .semibold))
                        if let b = up.buildLabel { Text(b).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.muted).textSelection(.enabled) }
                        if up.phase == .checking { SHint("перевіряю…") } else if let e = up.lastError { SHint("остання перевірка не вдалась: \(e)") }
                    }
                }
            }
        }
    }

    private var primaryTitle: String {
        switch up.phase {
        case .readyToRelaunch, .installing: return "Перезапустити"
        default: return "Оновити і перезапустити"
        }
    }

    private func notes(_ r: UpdateRelease) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(r.notes.enumerated()), id: \.offset) { _, n in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: n.icon).font(.z(size: 13)).foregroundStyle(Z.accentText).frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(n.title).font(.z(size: 13, weight: .semibold))
                        Text(n.line).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            changeList("Виправлено", r.fixed)
            changeList("Змінено поведінку", r.changed)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: Z.r))
    }

    @ViewBuilder private func changeList(_ title: String, _ items: [String]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text(title.uppercased()).font(.z(size: 10, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
                ForEach(items, id: \.self) { Text("· " + $0).font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    private var compatCard: some View {
        SCard("Сумісність модулів" + (up.phase.version.map { " з \($0)" } ?? "")) {
            VStack(alignment: .leading, spacing: 0) {
                let done = up.rows.compactMap(\.result)
                Group {
                    if case .checkingModules(_, let d, let t) = up.phase {
                        Text("Перевіряю кожен модуль на API нової версії… \(d) з \(t)")
                    } else if !up.rows.isEmpty {
                        Text(UpdateCompat.summary(done))
                    } else {
                        Text("Вимкнено до адаптації під нову версію")
                    }
                }
                .font(.z(size: 12)).foregroundStyle(Z.muted).padding(EdgeInsets(top: 6, leading: 16, bottom: 8, trailing: 16))
                ForEach(up.rows) { r in row(id: r.id, name: r.name, origin: r.origin, result: r.result) }
                ForEach(up.adaptModules.keys.sorted().filter { id in !up.rows.contains { $0.id == id } }, id: \.self) { id in
                    let name = AppModel.shared.modules.first { $0.manifest?.id == id }?.manifest?.name ?? id
                    row(id: id, name: name, origin: "вимкнено", result: .adapt(reason: up.adaptModules[id] ?? ""))
                }
                if done.contains(where: { !$0.isCompatible }) || !up.adaptModules.isEmpty {
                    SHint("Оновлення можна ставити: несумісний модуль вимкну до адаптації, решта працює. «Адаптувати» — агент зробить нову версію модуля і покаже «було → стане».")
                        .padding(16)
                }
            }
        }
    }

    private func row(id: String, name: String, origin: String, result: ModuleCompat?) -> some View {
        VStack(spacing: 0) {
            Rectangle().fill(Z.hairline).frame(height: 1)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(name).font(.z(size: 13, weight: .medium))
                        Text(origin).font(.z(size: 11)).foregroundStyle(Z.faint)
                    }
                    if case .adapt(let reason) = result, !reason.isEmpty {
                        Text(verbatim: reason).font(.z(size: 12)).foregroundStyle(Z.muted)   // з опису релізу — простим текстом, без лінків
                    }
                }
                Spacer()
                switch result {
                case nil: Text("перевіряю…").font(.z(size: 12)).foregroundStyle(Z.faint)
                case .compatible?: (Text("✓ ").foregroundColor(Z.green) + Text("сумісний")).font(.z(size: 12))
                case .adapt?:
                    (Text("! ").foregroundColor(Z.yellow) + Text("треба адаптувати")).font(.z(size: 12))
                    Button("Адаптувати") { up.adapt(id) }.buttonStyle(PillButtonStyle())
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
        }
    }

    private var howCard: some View {
        SCard("Як оновлювати") {
            // SET-10 (21.11): «Lebase 0.6» і моноширинне «збірка N» (виділяється); dev — «0.8.0-dev · коміт».
            SRow("Версія") {
                HStack(spacing: 8) {
                    Text("Lebase \(up.currentVersion)").font(.z(size: 13))
                    if let c = up.critical { Text("· потрібне \(c.version)").font(.z(size: 13)).foregroundStyle(Z.red) }   // MAIN-11c
                    if let b = up.buildLabel { Text(b).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.muted).textSelection(.enabled) }
                }
            }
            SRow("Оновлення") {
                VStack(alignment: .leading, spacing: 6) {
                    SSegmented(options: UpdateMode.allCases.map { ($0, $0.title) }, selection: $up.mode)
                    SHint("автоматично — лише якщо всі модулі сумісні й агент вільний; інакше спитаю")
                    if up.mode == .manual {   // MAIN-11c: режим не змінюється — лише пояснення
                        Text("критичне — ставиться і в режимі «вручну»: перевіряю при запуску і при відкритті вікна, не частіше разу на годину")
                            .font(.z(size: 11)).foregroundStyle(Z.yellow).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            SRow("Канал") {
                SSegmented(options: UpdateChannel.allCases.map { ($0, $0.title) }, selection: $up.channel)
            }
            SRow("Остання перевірка", last: true) {
                HStack(spacing: 10) {
                    Text(UpdateLabels.lastCheck(up.lastCheck)).font(.z(size: 13))
                    Button("Перевірити зараз") { up.checkNow() }
                        .buttonStyle(PillButtonStyle())
                        .disabled(!up.enabled || !network.isOnline || up.phase == .checking)
                    if let h = offlineHint { SHint(h) }
                }
            }
        }
        .disabled(!up.enabled)
        .opacity(up.enabled ? 1 : 0.6)
    }
}


// MAIN-11c: критичне оновлення — червоним, без × і «Пізніше»; лише «Оновити зараз» і «що нового». Агент працює —
// «Оновлю, щойно агент закінчить» (черга стоїть); не завантажилось — причина і «Спробувати ще».
struct CriticalUpdateBlock: View {
    @ObservedObject var up = Updater.shared
    @ObservedObject var agent = AppModel.shared.agent
    let version: String
    let reason: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("! ПОТРІБНЕ ОНОВЛЕННЯ").font(.z(size: 11, weight: .bold)).tracking(0.66).foregroundStyle(Z.red)
                Spacer()
                Text("\(up.currentVersion) → \(version)").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
            }
            if up.criticalWaitsAgent {
                Text("Оновлю, щойно агент закінчить").font(.z(size: 15, weight: .bold))
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let run = agent.runs.first
                    Text([run.map { "хід «\($0.record.label)»" }, run.map { agent.elapsedLabel($0.record, now: ctx.date) }, "далі черга не стартує"]
                            .compactMap { $0 }.joined(separator: " · "))
                        .font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(2)
                }
                Button("Зупинити агента й оновити") { up.stopAgentAndInstall() }.buttonStyle(PillButtonStyle())
            } else if let e = up.criticalError {
                Text("Не вдалося завантажити \(version)").font(.z(size: 15, weight: .bold))
                Text("\(e) · спробую сам, щойно з’явиться мережа").font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                Button("Спробувати ще") { up.installCritical() }.buttonStyle(PillButtonStyle())
            } else {
                Text("Онови Lebase до \(version)").font(.z(size: 15, weight: .bold))
                if let r = reason { Text(r).font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true) }
                HStack(spacing: 10) {
                    Button(up.phase.isBusyInstalling ? "Оновлюю…" : "Оновити зараз") { up.installCritical() }
                        .buttonStyle(PillButtonStyle(primary: true)).disabled(up.phase.isBusyInstalling)
                    LinkButton(title: "що нового") { SettingsOpener.open(section: .updates) }.fixedSize()
                }
                Text("≈ 30 с · база і задачі не зачіпаються").font(.z(size: 11)).foregroundStyle(Z.faint)
            }
        }
        .padding(14)
        .frame(maxWidth: 470, alignment: .leading)
        .background(LinearGradient(colors: [Z.red.opacity(0.12), Z.red.opacity(0.04)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
        .background(Z.surface, in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.red.opacity(0.5)))
        .accessibilityElement(children: .contain)
    }
}
