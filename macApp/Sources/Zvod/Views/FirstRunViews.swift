import SwiftUI
import ZvodCore

// Перший день і порожні стани, що пояснюють (first-run.md, 20.11).

// MAIN-01d — «Сьогодні», поки не було жодного збору.
struct FirstDayView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(DateFormats.longDay.string(from: Date()) + " · перший день").font(.z(size: 12)).foregroundStyle(Z.faint)
                Text(greeting).font(.z(size: 24, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                Text("Lebase наповнюється сам: Збір прочитає твої джерела і принесе задачі, міти й питання. Ось що з’явиться і коли.")
                    .font(.z(size: 14)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            }
            FirstZbirCard()
            HStack(alignment: .top, spacing: 12) {
                block("flame", "Зараз", "3–5 хвостів, з яких почати, — порада агента з дедлайнів, хто чекає і що в календарі.",
                      state: "з’явиться після збору")
                block("calendar", "Міти", "Сьогоднішні зустрічі з календаря і висновки з минулих.",
                      state: MacCalendarStore.shared.access == .granted ? "календар підключено" : "календар — після дозволу",
                      action: MacCalendarStore.shared.access == .notAsked ? ("Дозволити", { MacCalendarStore.shared.request() }) : nil)
                block("sparkle", "Агент питає", "Питання агента до тебе, щоб продовжити задачу.", state: "коли агент щось робитиме")
            }
            whileWaiting
            EarlyVersionCard()
        }
    }

    private var greeting: String {
        let name = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        return (name.isEmpty ? "Привіт" : "Привіт, \(name)") + ". Тут поки тихо — це нормально."
    }

    private func block(_ icon: String, _ title: String, _ text: String, state: String, action: (String, () -> Void)? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.z(size: 13)).foregroundStyle(Z.accentText)
                Text(title).font(.z(size: 14, weight: .semibold))
            }
            Text(text).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            RoundedRectangle(cornerRadius: 5).fill(Z.raised).frame(height: 9).frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 30)
            RoundedRectangle(cornerRadius: 5).fill(Z.raised).frame(height: 9).padding(.trailing, 90)
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                Circle().fill(Z.muted).frame(width: 6, height: 6)
                Text(state).font(.z(size: 11)).foregroundStyle(Z.faint)
                Spacer(minLength: 4)
                if let action { LinkButton(title: action.0, action: action.1).fixedSize() }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 150, alignment: .topLeading)
        .surface()
    }

    private var whileWaiting: some View {
        HStack(spacing: 10) {
            (Text("Поки чекаєш").bold() + Text(" — спробуй сам:").foregroundColor(Z.muted)).font(.z(size: 13))
            Spacer(minLength: 8)
            Button("⌥Space — записати задачу") { QuickPanelController.shared.show() }.buttonStyle(PillButtonStyle(height: 30))
            Button("Попросити агента: «що ти вмієш?»") {
                model.runCustom("Що ти вмієш у цій базі? Коротко, на прикладах з моїх сфер і джерел; закінчи однією дією, яку варто спробувати першою.", from: .today)
                model.tab = .agent
            }.buttonStyle(PillButtonStyle(height: 30))
            Button("Обійти розділи · 1 хв") { OnboardingController.shared.showTour() }.buttonStyle(PillButtonStyle(height: 30))
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }
}

// MAIN-01d / MAIN-10c — картка першого збору: до кліку — глибина, час і вартість, «лише за 3 дні»; під час — рядок
// на джерело (✓ прочитано · нових N, ● читаю…, ○ ще ні) і смужка прогресу.
struct FirstZbirCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var agent = AppModel.shared.agent

    var body: some View {
        let run = agent.runs.first { $0.record.kind.isZvodka }
        let queued = run == nil && agent.queue.contains(where: \.isZvodka)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Image(systemName: "sparkles").font(.z(size: 16)).foregroundStyle(Z.onAccent)
                    .frame(width: 36, height: 36).background(Z.accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(run != nil ? "Збираю вперше…" : queued ? "Перший збір — у черзі" : "Перший збір — \(when)").font(.z(size: 14, weight: .semibold))
                    if run != nil {
                        Text("Знайдене зʼявиться тут, щойно я закінчу. Можна закрити вікно.").font(.z(size: 12)).foregroundStyle(Z.muted)
                    } else if queued {
                        Text("Почну, щойно агент звільниться; причина паузи — вище.").font(.z(size: 12)).foregroundStyle(Z.muted)
                    } else {
                        (Text("Уперше читаю ") + Text(sources) + Text(" за ") + Text("\(FirstRun.firstDepthDays) днів").bold()
                         + Text(", щоб одразу було з чим працювати. Далі — лише нове."))
                            .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                        Text(estimate(FirstRun.firstDepthDays)).font(.z(size: 11)).foregroundStyle(Z.faint)
                    }
                }
                Spacer(minLength: 8)
                if let run {
                    Text(elapsed(run.record.startedAt) + " · можна закрити вікно").font(.z(size: 12)).foregroundStyle(Z.faint)
                } else if !queued {
                    VStack(alignment: .trailing, spacing: 4) {
                        Button("Зібрати зараз") { model.runZvodka() }.buttonStyle(PillButtonStyle(primary: true))
                        Button("лише за 3 дні") { agent.nextZvodkaDepth = 3; model.runZvodka() }
                            .buttonStyle(.plain).font(.z(size: 12)).foregroundStyle(Z.faint)
                            .help(estimate(3))
                    }
                }
            }
            if let run { live(run) }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.accent.opacity(0.4)))
    }

    /// MAIN-10c (2): рядок на джерело замість спінера.
    @ViewBuilder private func live(_ run: AgentRunner.ActiveRun) -> some View {
        let chips = ZvodkaRuns.liveSources(tools: run.live.filter { $0.kind == .tool }.map(\.text), enabled: model.zvodkaSourceNames, read: run.zvodkaRead)
        let done = chips.filter { $0.state == .done }.count
        VStack(alignment: .leading, spacing: 7) {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Z.raised)
                    Capsule().fill(Z.accent).frame(width: g.size.width * max(0.04, chips.isEmpty ? 0 : Double(done) / Double(chips.count)))
                }
            }
            .frame(height: 6)
            ForEach(chips) { c in
                HStack(spacing: 10) {
                    Text(c.state == .done ? "✓" : c.state == .active ? "●" : "○")
                        .foregroundStyle(c.state == .done ? Z.green : c.state == .active ? Z.accentText : Z.faint).frame(width: 14)
                    // «Slack — 214 повідомлень» — що прочитано, коли скіл це сказав (MAIN-10c).
                    let readText = run.zvodkaReadText.first { ZvodkaRuns.chipId($0.key) == c.id }?.value
                    Text(ZvodkaRuns.title(sourceId: c.id) + (readText.map { " — \($0)" } ?? "")).font(.z(size: 13))
                        .foregroundStyle(c.state == .pending ? Z.faint : Z.text)
                    Spacer(minLength: 8)
                    Text(c.state == .done ? (c.calls > 0 ? "нових: \(c.calls)" : "нового немає") : c.state == .active ? "читаю…" : "")
                        .font(.z(size: 12)).foregroundStyle(Z.faint)
                }
            }
            // MAIN-10c: скіл дописує файл прогону після кожного джерела — знайдене видно до кінця.
            let partial = model.zvodkaRuns.first(where: \.run.isPartial)
            HStack(spacing: 8) {
                Text(partial.map { _ in "Поки чекаєш: знайдене вже можна переглядати — прийняте застосую, коли збір закінчить." }
                     ?? "Поки чекаєш: знайдене з’являтиметься тут — можна починати.")
                    .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                if let p = partial, !p.run.findings.isEmpty {
                    LinkButton(title: "Переглянути · \(p.run.findings.count)") { model.showZvodka(p.id) }.fixedSize()
                }
            }
        }
        .padding(.leading, 50)
        .animation(Motion.appear(), value: chips)
    }

    private func estimate(_ days: Int) -> String {
        FirstZbir.estimate(sources: model.zvodkaSourceNames.count, days: days,
                           apiKey: agent.useApiKey && Secrets.exists(source: "anthropic"))
    }

    private func elapsed(_ start: Date) -> String {
        let m = max(0, Int(Date().timeIntervalSince(start) / 60))
        return m < 1 ? "щойно" : "\(m) хв"
    }

    private var when: String {
        guard let next = agent.schedule.nextSlot(after: Date(), calendar: .local) else { return "коли натиснеш" }
        let cal = Calendar.local
        let t = DateFormats.HHmm.string(from: next)
        if cal.isDateInToday(next) { return "сьогодні о \(t)" }
        if cal.isDateInTomorrow(next) { return "завтра о \(t)" }
        return DateFormats.longDay.string(from: next) + " о \(t)"
    }

    private var sources: String {
        var names: [String] = []
        for n in model.zvodkaSourceNames {
            let t: String
            if n.hasPrefix("module:") {
                let id = String(n.dropFirst(7))
                t = model.modules.first { $0.manifest?.id == id }?.manifest?.name ?? id
            } else if n.hasPrefix("folder:") {
                t = "папку «\((n.dropFirst(7) as Substring).split(separator: "/").last.map(String.init) ?? "")»"
            } else { t = McpServer.title(of: n) }
            if !names.contains(t) { names.append(t) }
        }
        if names.count > 4 { names = Array(names.prefix(3)) + ["ще \(names.count - 3)"] }
        switch names.count {
        case 0: return "підключені джерела"
        case 1: return names[0]
        default: return names.dropLast().joined(separator: ", ") + " і " + names.last!
        }
    }
}

// FB-03 (1) — останній блок першого тижня: рання версія, ⌘⇧/.
struct EarlyVersionCard: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "paperplane").font(.z(size: 13)).foregroundStyle(Z.muted)
                .frame(width: 30, height: 30).background(Z.raised, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            (Text("Це рання версія — і ти можеш її змінити. ").bold()
             + Text("Баг, незрозуміле місце чи чогось бракує — ⌘⇧/ з будь-якого місця. Скріншот і технічні дані додам сам; перед відправкою побачиш усе.").foregroundColor(Z.muted))
                .font(.z(size: 13)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Надіслати відгук") { FeedbackWindow.show() }.buttonStyle(PillButtonStyle())
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .surface()
    }
}

// MAIN-01e (5) — чекліст першого тижня: пункти закриваються самі; зникає, коли все, через 7 днів або по ×.
struct WeekChecklistCard: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let done = Set(model.firstRun.week.done)
        Card("Перший тиждень", trailing: {
            HStack(spacing: 8) {
                Text("\(FirstRun.Step.allCases.filter { done.contains($0.rawValue) }.count) з \(FirstRun.Step.allCases.count)").foregroundStyle(Z.faint)
                Button { model.updateFirstRun { $0.week.dismissed = true } } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).foregroundStyle(Z.faint).help("Сховати чекліст").accessibilityLabel("Сховати чекліст")
            }
        }) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(FirstRun.Step.allCases, id: \.self) { s in
                    let ok = done.contains(s.rawValue)
                    HStack(spacing: 10) {
                        Image(systemName: ok ? "checkmark.square.fill" : "square").font(.z(size: 14))
                            .foregroundStyle(ok ? Z.green : Z.faint)
                        Text(s.title).font(.z(size: 13)).foregroundStyle(ok ? Z.faint : Z.text).strikethrough(ok)
                    }
                }
                // ONB-06g (4): «Ще не маю — нагадати» з онбордингу — пункт до імпорту або ×.
                ForEach(model.firstRun.week.importReminders.compactMap(ImportKind.init(rawValue:)), id: \.self) { k in
                    HStack(spacing: 10) {
                        Image(systemName: "square").font(.z(size: 14)).foregroundStyle(Z.faint)
                        Text(k.reminderTitle).font(.z(size: 13)).foregroundStyle(Z.text)
                        Spacer(minLength: 8)
                        Button(k.pickTitle) {
                            guard let u = ImportPicker.choose(k) else { return }
                            model.startImport(k, path: u, from: .today)
                        }
                        .buttonStyle(PillButtonStyle(height: 26)).disabled(!model.agent.isAvailable)
                        Button { model.updateFirstRun { $0.week.importReminders.removeAll { $0 == k.rawValue } } } label: { Image(systemName: "xmark") }
                            .buttonStyle(.plain).foregroundStyle(Z.faint).accessibilityLabel("Не нагадувати")
                    }
                }
            }
        }
    }
}

// MAIN-01e (7) — база з історією на цьому Mac: один рядок замість пояснень.
struct WelcomeBackLine: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            Text("✦").foregroundStyle(Z.accentText)
            (Text("Вітаю знову. ").bold() + Text("База вже налаштована — пояснення вимкнено, «?» у шапці поруч.").foregroundColor(Z.muted))
                .font(.z(size: 13))
            Spacer(minLength: 8)
            LinkButton(title: "Увімкнути пояснення") { model.updateFirstRun { $0 = FirstRun.resetIntro($0) } }.fixedSize()
            Button { model.updateFirstRun { $0.welcomeBack = false } } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(Z.faint).accessibilityLabel("Закрити")
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .surface()
    }
}

// ST-03a — порожній розділ = пояснення: що це, «Звідки з’явиться» з живим станом, дії, приклад пунктиром.
struct IntroEmptyState<Extra: View>: View {
    @EnvironmentObject var model: AppModel
    let intro: SectionIntro
    let icon: String
    var sources: [Source] = []
    var examples: [(title: String, meta: String)] = []
    @ViewBuilder var actions: () -> Extra

    struct Source: Identifiable {
        enum State { case ok, idle, warn }
        let id = UUID()
        let state: State
        let text: String
        var action: String? = nil
        var run: (() -> Void)? = nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.z(size: 17)).foregroundStyle(Z.accentText)
                    .frame(width: 40, height: 40).background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(intro.title).font(.z(size: 16, weight: .semibold))
                    Text(intro.what).font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !sources.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    Text("ЗВІДКИ З’ЯВИТЬСЯ").font(.z(size: 10, weight: .bold)).tracking(0.6).foregroundStyle(Z.faint)
                    ForEach(sources) { s in
                        HStack(spacing: 8) {
                            Circle().fill(s.state == .ok ? Z.green : s.state == .warn ? Z.yellow : Z.muted).frame(width: 7, height: 7)
                            Text(s.text).font(.z(size: 12)).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 6)
                            if let a = s.action, let run = s.run { LinkButton(title: a, action: run).fixedSize() }
                        }
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Z.window, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            HStack(spacing: 8) { actions(); ExplainSectionChip(intro: intro) }
            if !examples.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(examples.enumerated()), id: \.offset) { n, e in
                        HStack(spacing: 10) {
                            RoundedRectangle(cornerRadius: 4).strokeBorder(Z.faint, lineWidth: 1.5).frame(width: 14, height: 14)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(e.title).font(.z(size: 13)).foregroundStyle(Z.muted)
                                Text(e.meta).font(.z(size: 11)).foregroundStyle(Z.faint)
                            }
                            Spacer(minLength: 6)
                            if n == 0 {
                                Text("ПРИКЛАД").font(.z(size: 10, weight: .bold)).tracking(0.6).foregroundStyle(Z.faint)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Z.line))
                            }
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8)
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                    }
                }
                .accessibilityElement(children: .combine).accessibilityLabel("Приклад, як це виглядатиме")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(maxWidth: 560, alignment: .leading)
        .surface(16)
        .onShown { model.updateFirstRun { if !$0.seenIntro.contains(intro.id) { $0.seenIntro.append(intro.id) } } }
    }
}

// ST-03b (1) — перші дані в розділі: один рядок над списком, один раз; × — більше не показувати.
struct FirstDataHintLine: View {
    @EnvironmentObject var model: AppModel
    let section: String
    let text: String

    var body: some View {
        HStack(spacing: 10) {
            Text("✦").foregroundStyle(Z.accentText)
            Text(text).font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if let intro = SectionIntro.of(section) { SectionHelpButton(intro: intro, label: "Ще про \(intro.title.components(separatedBy: " — ").first ?? "") ?") }
            Button { model.updateFirstRun { if !$0.firstDataHint.contains(section) { $0.firstDataHint.append(section) } } } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(Z.faint).accessibilityLabel("Більше не показувати")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background(Z.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: Z.r, style: .continuous))
    }
}

// MAIN-01e (6) — «Поясни цей розділ»: чип у порожньому стані й у поповері «?»; розмова з агентом у вкладці «Агент».
struct ExplainSectionChip: View {
    @EnvironmentObject var model: AppModel
    let intro: SectionIntro
    var done: (() -> Void)? = nil

    var body: some View {
        Button("Поясни цей розділ") {
            done?()
            model.runCustom(intro.explainPrompt, from: .other("розділ «\(intro.title.components(separatedBy: " — ").first ?? intro.id)»"))
            model.tab = .agent
        }
        .buttonStyle(PillButtonStyle(height: 30))
        .disabled(!model.agent.isAvailable)
        .help("Агент коротко пояснить цей розділ на твоїх даних — розмова відкриється у вкладці «Агент»")
    }
}

// ST-03b (2) — «?»: поповер біля кнопки з текстом розділу; внизу — відгук з темою розділу (FB-03, 5).
struct SectionHelpButton: View {
    @EnvironmentObject var model: AppModel
    let intro: SectionIntro
    var label: String? = nil
    @StateObject private var open = Flag()

    var body: some View {
        Group {
            if let label {
                LinkButton(title: label) { show() }.fixedSize()
            } else {
                Button { show() } label: { Text("?").font(.z(size: 13, weight: .bold)) }
                    .buttonStyle(IconButtonStyle(active: open.on)).help("Що це за розділ").accessibilityLabel("Що це за розділ")
            }
        }
        .popover(isPresented: $open.on, arrowEdge: .bottom) { SectionHelpPopover(intro: intro) { open.on = false } }
    }

    private func show() {
        open.on = true
        model.updateFirstRun { if !$0.seenIntro.contains(intro.id) { $0.seenIntro.append(intro.id) } }
    }
}

struct SectionHelpPopover: View {
    let intro: SectionIntro
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(intro.title).font(.z(size: 14, weight: .semibold))
            Text(intro.what).font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            Text(intro.from).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            ForEach(intro.hints, id: \.self) { h in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("→").foregroundStyle(Z.accentText)
                    Text(h).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                }.font(.z(size: 12))
            }
            ExplainSectionChip(intro: intro, done: close).padding(.top, 2)
            Rectangle().fill(Z.hairline).frame(height: 1).padding(.vertical, 2)
            HStack(spacing: 6) {
                Text("Не зрозуміло або працює не так?").font(.z(size: 12)).foregroundStyle(Z.muted)
                LinkButton(title: "Написати нам ⌘⇧/") {
                    close()
                    FeedbackWindow.show(prefill: "Розділ «\(intro.title.components(separatedBy: " — ").first ?? intro.id)»: ", kind: .idea)
                }.fixedSize()
            }
        }
        .padding(16).frame(width: 320, alignment: .leading)
    }
}

// MARK: ST-03a — порожні розділи

@MainActor private func nextZvodkaText(_ model: AppModel) -> String {
    guard let next = model.agent.schedule.nextSlot(after: Date(), calendar: .local) else { return "коли натиснеш «Зібрати»" }
    let t = DateFormats.HHmm.string(from: next)
    return Calendar.local.isDateInToday(next) ? "сьогодні о \(t)" : Calendar.local.isDateInTomorrow(next) ? "завтра о \(t)" : DateFormats.longDay.string(from: next) + " о \(t)"
}

/// Хвости без жодної задачі.
struct TailsIntroEmpty: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        IntroEmptyState(intro: .tails, icon: "list.bullet.rectangle", sources: [
            .init(state: .idle, text: "Збір запропонує з чатів, пошти й мітів — \(nextZvodkaText(model))", action: "Зібрати зараз", run: { model.runZvodka() }),
            .init(state: .ok, text: "ти сам — ⌥Space з будь-якого місця"),
        ], examples: [
            ("Відповісти Acme про дату релізу", "Робота · з Slack · пт"),
            ("Рахунок за жовтень", "Фриланс · дедлайн 25.11"),
        ]) {
            Button("+ Перша задача") { QuickPanelController.shared.show() }.buttonStyle(PillButtonStyle(primary: true))
        }
        TrackerImportCard().frame(maxWidth: 520)
    }
}

// MAIN-01e (4) — «Задачі вже десь є?» у порожніх Хвостах: трекер чипом; з файлом (Todoist, Notion, .md / .csv) — спершу вибір
// експорту; далі агент показує план «що куди» і пише лише після «так», одним комітом.
struct TrackerImportCard: View {
    @EnvironmentObject var model: AppModel

    private static let trackers: [(title: String, file: Bool)] = [
        ("Things", false), ("Todoist", true), ("Apple Нагадування", false), ("Notion", true), ("Файл .md / .csv", true),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("Задачі вже десь є?").font(.z(size: 14, weight: .semibold))
            Text("Перенесу в Хвости — розкладу по сферах, дати й нотатки збережу.").font(.z(size: 12)).foregroundStyle(Z.muted)
            FlowRow {
                ForEach(Self.trackers, id: \.title) { t in
                    Chip(title: t.title, selected: false) { start(t.title, file: t.file) }
                        .disabled(!model.agent.isAvailable)
                }
            }
            Text("агент покаже план «що куди» до перенесення · один коміт").font(.z(size: 11)).foregroundStyle(Z.faint)
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .surface()
    }

    private func start(_ tracker: String, file: Bool) {
        var path: String?
        if file {
            let p = NSOpenPanel()
            p.canChooseFiles = true; p.canChooseDirectories = true; p.prompt = "Імпортувати"
            p.message = "Експорт \(tracker): файл .csv / .md, zip або папка"
            NSApp.activate(ignoringOtherApps: true)
            guard p.runModal() == .OK, let u = p.url else { return }
            path = u.path
        }
        let name = tracker == "Файл .md / .csv" ? "файлу" : tracker
        model.runCustom(AppPrompts.importTasks(from: name, path: path), from: .tails)
        model.tab = .agent
    }
}

/// Агент без жодної розмови: стан агента і чипи-підказки.
struct AgentIntroEmpty: View {
    @EnvironmentObject var model: AppModel
    let newConversation: () -> Void

    var body: some View {
        IntroEmptyState(intro: .agent, icon: "sparkles", sources: [
            model.agent.isAvailable ? .init(state: .ok, text: "Claude Code підключено — можна писати")
                : .init(state: .warn, text: "Claude Code не знайдено", action: "Налаштування", run: { SettingsOpener.open(section: .agent) }),
            .init(state: .idle, text: "Збір — окрема розмова, \(nextZvodkaText(model))"),
        ]) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ForEach(["Що ти вмієш?", "Підготуй мій тиждень", "Що зараз горить?"], id: \.self) { q in
                        Button(q) { model.runCustom(q, from: .agentTab) }.buttonStyle(PillButtonStyle(height: 30)).disabled(!model.agent.isAvailable)
                    }
                }
                Button("+ Нова розмова") { newConversation() }.buttonStyle(PillButtonStyle(primary: true)).disabled(!model.agent.isAvailable)
            }
        }
    }
}

/// Міти без жодного міту: чи є сервіс записів, календар.
struct MeetingsIntroEmpty: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let recorders = model.config.sources.filter { $0.enabled && $0.role == "meetings" }.map { McpServer.title(of: $0.name) }
        IntroEmptyState(intro: .meetings, icon: "calendar", sources: [
            recorders.isEmpty
                ? .init(state: .warn, text: "сервіс записів не підключено", action: "Підключити Granola, Zoom…", run: { SettingsOpener.open(section: .sources) })
                : .init(state: .ok, text: "записи: \(recorders.joined(separator: ", ")) — з’являться після першої зустрічі"),
            MacCalendarStore.shared.access == .granted
                ? .init(state: .ok, text: "календар — підключено")
                : MacCalendarStore.shared.access == .denied
                    ? .init(state: .warn, text: "календар — доступ заборонено", action: "Системні параметри", run: { MacCalendarStore.openPrivacySettings() })
                    : .init(state: .idle, text: "календар — щоб знати, які зустрічі були", action: "Дозволити", run: { MacCalendarStore.shared.request() }),
        ], examples: [("Weekly sync з Acme", "вт 10:00 · 3 рішення · 2 твої дії")]) {
            if recorders.isEmpty {
                Button("Підключити джерело мітів") { SettingsOpener.open(section: .sources) }.buttonStyle(PillButtonStyle(primary: true))
            }
        }
    }
}


// MAIN-01g — нагадування про імпорт після першого тижня: тонкий рядок під полем агента, де був чекліст; до 30 днів.
// Один сервіс — «Архів Google Takeout прийшов? Перенеси Google Keep у Lebase · Вибрати архів… · ×»; кілька —
// «Чекаю експорти: …» і меню сервісів. Стани імпорту: «Переношу…» (без ×), «✓ перенесено» (зникне за день), «не вдалося».
struct ImportRemindLine: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var agent: AgentRunner

    var body: some View {
        VStack(spacing: 8) {
            ForEach(Array(model.importJobs.keys.sorted()), id: \.self) { raw in
                if let k = ImportKind(rawValue: raw), let st = model.importState(raw) { stateLine(k, st) }
            }
            if FirstRun.importLineVisible(model.firstRun) { remindLine }
        }
    }

    private var kinds: [ImportKind] { model.firstRun.week.importReminders.compactMap(ImportKind.init(rawValue:)) }

    @ViewBuilder private var remindLine: some View {
        let ks = kinds
        let text = FirstRun.importLine(ks)
        if !agent.isAvailable {
            line(icon: "exclamationmark.circle", tint: Z.yellow, title: "Імпорт робить агент", detail: "підключи його в Налаштування → Агент") {
                Button("Відкрити") { SettingsOpener.open(section: .agent) }.buttonStyle(PillButtonStyle(height: 26))
            } close: { model.updateFirstRun { $0.week.importReminders = [] } }
        } else {
            line(icon: "tray.and.arrow.down", tint: Z.muted, title: text.title, detail: text.detail) {
                if ks.count == 1, let k = ks.first {
                    Button(k.pickTitle) { pick(k) }.buttonStyle(PillButtonStyle(height: 26))
                } else {
                    Menu("Вибрати архів… ▾") {
                        ForEach(ks, id: \.self) { k in Button("\(k.title)…") { pick(k) } }
                        Divider()
                        ForEach(ks, id: \.self) { k in
                            Button("Не нагадувати про \(k.title)") { model.updateFirstRun { $0.week.importReminders.removeAll { $0 == k.rawValue } } }
                        }
                    }
                    .menuStyle(.button).fixedSize()
                }
            } close: { model.updateFirstRun { $0.week.importReminders = [] } }
        }
    }

    private func pick(_ k: ImportKind) {
        guard let u = ImportPicker.choose(k) else { return }
        model.startImport(k, path: u, from: .today)
    }

    @ViewBuilder private func stateLine(_ k: ImportKind, _ st: AppModel.ImportJobState) -> some View {
        switch st {
        case .running:
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                (Text("Переношу \(k.title)…").bold() + Text("  агент розкладає по сферах").foregroundColor(Z.muted)).font(.z(size: 13))
                Spacer(minLength: 8)
                LinkButton(title: "Відкрити агента") { model.tab = .agent }.fixedSize()
            }
            .padding(.horizontal, 14).padding(.vertical, 9).surface()
        case .done:
            line(icon: "checkmark.circle", tint: Z.green, title: "\(k.title) перенесено", detail: "зникне за день") {
                Button("Подивитись") { model.tab = .tails }.buttonStyle(PillButtonStyle(height: 26))
            } close: { model.importJobs[k.rawValue]?.hidden = true }
        case .failed:
            line(icon: "exclamationmark.circle", tint: Z.red, title: "Не вдалося перенести \(k.title)", detail: "архів пошкоджений або не той — деталі у вкладці «Агент»") {
                Button("Вибрати інший…") { pick(k) }.buttonStyle(PillButtonStyle(height: 26))
            } close: { model.importJobs[k.rawValue]?.hidden = true }
        }
    }

    private func line<A: View>(icon: String, tint: Color, title: String, detail: String, @ViewBuilder actions: () -> A, close: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.z(size: 13)).foregroundStyle(tint)
            (Text(title).bold() + Text("  " + detail).foregroundColor(Z.muted)).font(.z(size: 13)).lineLimit(1)
            Spacer(minLength: 8)
            actions()
            Button(action: close) { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(Z.faint).help("Не нагадувати").accessibilityLabel("Не нагадувати")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .surface()
    }
}
