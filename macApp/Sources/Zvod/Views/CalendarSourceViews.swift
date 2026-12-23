import SwiftUI
import ZvodCore

enum CalendarSourceRoute { static let id = "calendar" }

// SET-03p — сторінка вбудованого джерела «Календар»: доступ, що брати, календарі зі сферами, де зʼявляється.
struct CalendarSourcePage: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var store = MacCalendarStore.shared
    @StateObject private var confirmOff = Flag()
    let back: () -> Void

    var body: some View {
        let cfg = model.macCalendarConfig
        VStack(alignment: .leading, spacing: 14) {
            LinkButton(title: "‹ Джерела", action: back)
            header(cfg)
            // SET-03q (4): подвійне джерело — раз.
            if let dual = model.calendarDualSource {
                VStack(alignment: .leading, spacing: 8) {
                    (Text("\(McpServer.title(of: dual.name)) через Claude теж дає ці події. ") + Text("Календар уже бере їх локально і швидше.").foregroundColor(Z.muted))
                        .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("Не брати \(McpServer.title(of: dual.name)) у збір") { model.resolveCalendarDual(dropConnector: true) }.buttonStyle(PillButtonStyle(primary: true))
                        Button("Лишити обидва") { model.resolveCalendarDual(dropConnector: false) }.buttonStyle(PillButtonStyle())
                    }
                    Text("конектор у Claude не чіпаємо — лише в зборі Lebase").font(.z(size: 11)).foregroundStyle(Z.faint)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .surface()
            }
            SCard("Доступ") {
                SRow("Дозвіл") { CalendarAccessView() }
                SRow("Оновлено", last: true) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 10) {
                            Text(updated).font(.z(size: 13))
                            Spacer()
                            Button("Оновити") { model.refreshMacCalendar() }.buttonStyle(PillButtonStyle()).disabled(store.access != .granted)
                        }
                        SHint("Календар macOS сам каже, коли щось змінилось — без опитування")
                    }
                }
            }
            SCard("Що брати") {
                SRow("Наперед") {
                    SSegmented(options: MacCalendar.horizons.map { ($0, "\($0) \(Plural.uk($0, "день", "дні", "днів"))") },
                               selection: Binding(get: { cfg.days }, set: { v in model.updateCalendarConfig { $0.days = v } }))
                }
                SRow("Події", last: true) {
                    VStack(alignment: .leading, spacing: 6) {
                        SSwitch("лише де я учасник або організатор", isOn: Binding(get: { cfg.onlyMine }, set: { v in model.updateCalendarConfig { $0.onlyMine = v } }))
                        SSwitch("цілоденні — тільки як рядок «сьогодні: …»", isOn: Binding(get: { cfg.allDayAsNote }, set: { v in model.updateCalendarConfig { $0.allDayAsNote = v } }))
                        SSwitch("посилання на дзвінок і учасники — у міт", isOn: Binding(get: { cfg.details }, set: { v in model.updateCalendarConfig { $0.details = v } }))
                    }
                }
            }
            calendarsCard(cfg)
            SCard("Де зʼявляється") {
                VStack(alignment: .leading, spacing: 8) {
                    place("Сьогодні", "блок «Міти» одразу, без чекання Збору")
                    place("Міти", "сьогоднішні зустрічі")
                    place("Модуль «Зустрічі»", "бере учасників і опис події")
                    place("Збір", "події як контекст — не задачі")
                }
                .padding(16)
            }
            HStack(spacing: 10) {
                Text("Брати в збір:").font(.z(size: 12)).foregroundStyle(Z.muted)
                Toggle("", isOn: Binding(get: { cfg.inZvodka }, set: { v in model.updateCalendarConfig { $0.inZvodka = v } }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small)
                Spacer()
                // 24.11: «Вимкнути…» — з підтвердженням (три крапки обіцяють діалог); «Увімкнути» — одразу.
                Button(cfg.enabled ? "Вимкнути…" : "Увімкнути") {
                    if cfg.enabled { confirmOff.on = true } else { model.updateCalendarConfig { $0.enabled = true } }
                }
                    .buttonStyle(PillButtonStyle())
            }
            .padding(.horizontal, 4)
        }
        .onAppear { model.refreshMacCalendar() }
        .sheet(isPresented: $confirmOff.on) {
            ConfirmDialog(title: "Вимкнути Календар?",
                          message: "«Сьогодні», «Міти» і модулі перестануть брати події з Календаря macOS; запасний — календар зі Збору. Дозвіл macOS лишається, увімкнути можна знову тут.",
                          confirm: "Вимкнути", cancel: { confirmOff.on = false }) { _ in
                confirmOff.on = false
                model.updateCalendarConfig { $0.enabled = false }
            }
        }
    }

    private var updated: String {
        guard let at = store.refreshedAt, let f = model.macCalendarFile else { return "—" }
        let n = MacCalendar.count(f)
        let when = Date().timeIntervalSince(at) < 90 ? "щойно" : DateFormats.HHmm.string(from: at)
        return "\(when) · \(n) \(Plural.uk(n, "подія", "події", "подій"))"
    }

    private func header(_ cfg: MacCalendar.Config) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "calendar").font(.z(size: 17)).foregroundStyle(Z.accentText)
                .frame(width: 40, height: 40).background(Z.raised, in: RoundedRectangle(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 10) {
                    Text("Календар").font(.z(size: 20, weight: .bold))
                    if cfg.enabled && store.access == .granted && cfg.inZvodka { Badge(text: "● у зборі", tint: Z.green) }
                    if !cfg.enabled { Badge(text: "вимкнено", tint: Z.muted) }
                    Badge(text: "вбудоване", tint: Z.green)
                }
                Text("Події з Календаря macOS — усі акаунти, які там додані. Без агента, конекторів і входу.").font(.z(size: 12)).foregroundStyle(Z.muted)
            }
        }
    }

    @ViewBuilder private func calendarsCard(_ cfg: MacCalendar.Config) -> some View {
        let cals = store.calendars
        let taken = cals.filter { cfg.takes($0) }.count
        SCard(cals.isEmpty ? "Календарі" : "Календарі · \(cals.count) · \(taken) беру") {
            VStack(alignment: .leading, spacing: 0) {
                if store.access != .granted {
                    Text("Список зʼявиться після дозволу.").font(.z(size: 12)).foregroundStyle(Z.muted).padding(16)
                } else if cals.isEmpty {
                    // SET-03q (3): порожньо.
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) { Circle().fill(Z.yellow).frame(width: 7, height: 7); Text("Календарів не знайшов").font(.z(size: 13)) }
                        Text("У Календарі macOS немає акаунтів. Додай Google, Exchange або iCloud — і вони зʼявляться тут.").font(.z(size: 12)).foregroundStyle(Z.muted)
                        Button("Відкрити Календар") { MacCalendarStore.openCalendarApp() }.buttonStyle(PillButtonStyle())
                    }
                    .padding(16)
                } else {
                    ForEach(cals) { c in
                        HStack(spacing: 10) {
                            Toggle("", isOn: Binding(get: { cfg.takes(c) }, set: { v in setCal(c, enabled: v) }))
                                .toggleStyle(.switch).labelsHidden().controlSize(.mini)
                            // SET-03p: колір календаря з Календаря macOS — дані, як колір сфери.
                            Circle().fill(c.color.flatMap { UInt32($0.dropFirst(), radix: 16) }.map { Color(hex: $0) } ?? Z.faint).frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(c.title).font(.z(size: 13)).lineLimit(1)
                                Text(c.account).font(.z(size: 11)).foregroundStyle(Z.faint).lineLimit(1)
                            }
                            Spacer(minLength: 8)
                            Text("→").foregroundStyle(Z.faint)
                            if cfg.takes(c) {
                                Menu {
                                    Button("без сфери") { setCal(c, sphere: nil) }
                                    ForEach(model.config.spheres.filter { !$0.isArchived }, id: \.code) { s in
                                        Button(s.title) { setCal(c, sphere: s.code) }
                                    }
                                } label: {
                                    Text(cfg.sphere(c).map { model.sphereTitle(ProjectCode($0)) } ?? "без сфери").font(.z(size: 12))
                                }
                                .menuStyle(.button).fixedSize()
                            } else {
                                Text("не беру").font(.z(size: 12)).foregroundStyle(Z.faint)
                            }
                        }
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        Rectangle().fill(Z.hairline).frame(height: 1)
                    }
                    SHint("Немає потрібного календаря — додай акаунт у Календарі macOS (Google, Exchange, iCloud), він зʼявиться тут сам.")
                        .padding(16)
                }
            }
        }
    }

    private func setCal(_ c: MacCalendar.CalendarInfo, enabled: Bool? = nil, sphere: String?? = nil) {
        model.updateCalendarConfig { cfg in
            var entry = cfg.calendars.first { $0.key == c.key } ?? .init(key: c.key, enabled: c.takenByDefault)
            if let enabled { entry.enabled = enabled }
            if let sphere { entry.sphere = sphere }
            cfg.calendars.removeAll { $0.key == c.key }
            cfg.calendars.append(entry)
        }
    }

    private func place(_ title: String, _ text: String) -> some View {
        HStack(spacing: 8) {
            Text("→").foregroundStyle(Z.accentText)
            Text(title).font(.z(size: 13, weight: .semibold))
            Text(text).font(.z(size: 12)).foregroundStyle(Z.muted)
        }
    }
}

// SET-03q (1–2): стан дозволу — пояснення перед системним вікном, заборонено, дозволено.
struct CalendarAccessView: View {
    @ObservedObject private var store = MacCalendarStore.shared
    var compact = false
    /// «Не зараз» (онбординг) — сховати картку без запиту.
    var onLater: (() -> Void)? = nil

    var body: some View {
        switch store.access {
        case .granted:
            HStack(spacing: 8) {
                Text("✓ дозволено").font(.z(size: 13)).foregroundStyle(Z.green)
                if !compact {
                    Text("· лише читаємо; події не створюємо і не змінюємо ·").font(.z(size: 12)).foregroundStyle(Z.muted)
                    LinkButton(title: "Системні параметри") { MacCalendarStore.openPrivacySettings() }.fixedSize()
                }
            }
        case .denied:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) { Circle().fill(Z.red).frame(width: 7, height: 7); Text("Доступ до Календаря заборонено").font(.z(size: 13)) }
                Text("macOS більше не спитає сам. Увімкни Lebase у Системні параметри → Приватність → Календарі.").font(.z(size: 12)).foregroundStyle(Z.muted)
                Button("Відкрити Системні параметри") { MacCalendarStore.openPrivacySettings() }.buttonStyle(PillButtonStyle(primary: true))
            }
        case .notAsked:
            VStack(alignment: .leading, spacing: 8) {
                Text("Lebase покаже зустрічі на «Сьогодні» одразу, а модуль «Зустрічі» знатиме учасників. Події лише читаємо — нічого не створюємо і нікуди не відправляємо.")
                    .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    if let onLater { Button("Не зараз", action: onLater).buttonStyle(PillButtonStyle()) }
                    Button("Дозволити") { store.request() }.buttonStyle(PillButtonStyle(primary: true))
                }
            }
        }
    }
}

// SET-03h / SET-03q (5): рядок «Календар» — перший у групі «Вбудовані».
struct CalendarSourceRow: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var store = MacCalendarStore.shared
    let open: () -> Void
    let widths: (last: CGFloat, where: CGFloat, state: CGFloat)

    var body: some View {
        let cfg = model.macCalendarConfig
        let n = model.macCalendarFile.map(MacCalendar.count) ?? 0
        let taken = store.calendars.filter { cfg.takes($0) }.count
        Button(action: open) {
            SourceRowFrame(icon: "calendar", tint: Z.accentText, title: "Календар", origin: "вбудоване · Календар macOS") {
                Text(store.access == .granted ? "\(n) \(Plural.uk(n, "подія", "події", "подій")) на \(cfg.days) дн. · \(taken) кал." : "—")
                    .foregroundStyle(Z.text2).lineLimit(2)
            } place: {
                Text("зустрічі").font(.z(size: 12)).foregroundStyle(Z.text2)
            } state: {
                switch (cfg.enabled, store.access) {
                case (false, _): SourceStateLabel(text: "вимкнено", tint: Z.faint) { EmptyView() }
                case (true, .granted): SourceStateLabel(text: cfg.inZvodka ? "у зборі" : "не в зборі", tint: cfg.inZvodka ? Z.green : Z.faint) { EmptyView() }
                case (true, .denied): SourceStateLabel(text: "заборонено", tint: Z.red) { EmptyView() }
                case (true, .notAsked): SourceStateLabel(text: "немає дозволу", tint: Z.yellow) { Text("Дозволити").font(.z(size: 12)).foregroundStyle(Z.accentText) }
                }
            }
        }
        .buttonStyle(.plain)
    }
}


// ONB-05 / SET-03q (1): Календар у кроці «Джерела» — увімкнений за замовчуванням, та сама картка-пояснення.
struct OnboardingCalendarCard: View {
    @ObservedObject private var store = MacCalendarStore.shared
    @StateObject private var later = Flag()

    var body: some View {
        if !later.on || store.access == .granted {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "calendar").font(.z(size: 16)).foregroundStyle(Z.accentText)
                    .frame(width: 34, height: 34).background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        Text("Календар").font(.z(size: 14, weight: .semibold))
                        Badge(text: "вбудоване", tint: Z.green)
                    }
                    if store.access == .granted {
                        Text("✓ дозволено · \(store.calendars.count) \(Plural.uk(store.calendars.count, "календар", "календарі", "календарів")) — зустрічі будуть на «Сьогодні» одразу")
                            .font(.z(size: 12)).foregroundStyle(Z.green)
                    } else {
                        CalendarAccessView(onLater: { later.on = true })
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .surface(14)
        }
    }
}
