import SwiftUI
import ZvodCore

@MainActor
final class ZvodkaStatsState: ObservableObject {
    @Published var period: ZvodkaStats.Period = .week
    @Published var stats: ZvodkaStats?
    private var token = 0

    /// Логи й файли збору читаються поза головним потоком (місяць логів — десятки файлів).
    func load(lebase: URL) {
        token += 1
        let t = token, period = period
        Task.detached(priority: .userInitiated) {
            let now = Date()
            let since = period.interval(now: now).start
            let logs = ZvodkaRunLogs.load(lebase: lebase, since: since)
            let zvodka = ZvodkaRuns.list(lebase: lebase).map { (id: $0.url.lastPathComponent, run: $0.run) }
            let tasks = (try? String(contentsOf: Lebase(root: lebase).tasks, encoding: .utf8)).map { TasksDocument(text: $0, now: now) }
            let s = ZvodkaStats.compute(logs: logs, zvodka: zvodka, tasks: tasks, period: period, now: now)
            await MainActor.run { [weak self] in
                guard let self, self.token == t else { return }
                self.stats = s
            }
        }
    }
}

// SET-04a
/// «Збір · статистика»: прогони, витрати, частка прийнятих по джерелах, останні прогони з дією на помилку.
/// Рахується з `.lebase/runs/`, `.lebase/zvodka/` і tasks.md (`ZvodkaStats`), нікуди не надсилається.
struct ZvodkaStatsView: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var st = ZvodkaStatsState()
    /// «Усі прогони» / «Використання» — перехід у інший розділ налаштувань.
    let openSection: (SettingsSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let s = st.stats {
                summary(s)
                sources(s)
                recent(s)
            } else {
                ProgressView().controlSize(.small).padding(20)
            }
            HStack(spacing: 4) {
                Text("Нікуди не надсилається. Поділитися цифрами з розробниками —").font(.z(size: 11)).foregroundStyle(Z.faint)
                LinkButton(title: "Налаштування → Загальне → «Використання»") { openSection(.general) }
            }
        }
        .onAppear { st.load(lebase: model.lebase.root) }
        .onChange(of: st.period) { _, _ in st.load(lebase: model.lebase.root) }
    }

    // MARK: Підсумок

    private func summary(_ s: ZvodkaStats) -> some View {
        box(title: "\(st.period.heading) · \(ZvodkaStats.label(s.interval))", trailing: {
            SSegmented(options: ZvodkaStats.Period.allCases.map { ($0, $0.title) }, selection: $st.period)
        }) {
            HStack(spacing: 10) {
                tile("\(s.runs)", "прогонів",
                     "\(s.ok) \(Plural.uk(s.ok, "вдалий", "вдалих", "вдалих")) · \(s.skipped) пропущено · \(s.errors) \(Plural.uk(s.errors, "помилка", "помилки", "помилок"))")
                // ST-01c: «$1.40 · за прогін», усього і хвилини — у підказці.
                if let avg = s.avgCost {
                    tile(Self.perRun(avg), "за прогін",
                         (["усього \(Self.money(s.cost, whole: true))"] + [s.avgMinutes.map { "≈ " + Self.minutes($0) }].compactMap { $0 }).joined(separator: " · "))
                } else {
                    tile(Self.money(s.cost, whole: true), "витрати", s.avgMinutes.map { "≈ " + Self.minutes($0) } ?? "")
                }
                // ST-01c: «72% · прийнято · 9 змінено».
                tile(s.acceptedShare.map { "\(Int(($0 * 100).rounded()))%" } ?? "—",
                     "прийнято" + (s.edited > 0 ? " · \(s.edited) змінено" : ""),
                     "\(s.accepted) з \(s.decided) знахідок",
                     tint: s.acceptedShare == nil ? Z.text : (s.acceptedShare! < ZvodkaStats.lowShare ? Z.yellow : Z.green))
                tile("\(s.missed)", "пропущено", "ти додав руками з джерел, які Збір читав", tint: s.missed > 0 ? Z.yellow : Z.text)
            }
            .padding(EdgeInsets(top: 2, leading: 16, bottom: 8, trailing: 16))
        }
    }

    private func tile(_ value: String, _ label: String, _ hint: String, tint: Color = Z.text) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.z(size: 22, weight: .bold)).foregroundStyle(tint)
            Text(label).font(.z(size: 12, weight: .semibold))
            Text(hint).font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.hairline))
    }

    // MARK: Джерела

    private func sources(_ s: ZvodkaStats) -> some View {
        box(title: "Джерела · частка прийнятих", trailing: {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 2).fill(Z.accent).frame(width: 8, height: 8)
                Text("прийнято").font(.z(size: 11)).foregroundStyle(Z.muted)
                RoundedRectangle(cornerRadius: 2).fill(Z.line).frame(width: 8, height: 8).padding(.leading, 6)
                Text("відхилено").font(.z(size: 11)).foregroundStyle(Z.muted)
            }
        }) {
            if s.sources.isEmpty { emptyState("Знахідок за цей час ще не було") }
            ForEach(Array(s.sources.enumerated()), id: \.element.id) { i, q in
                sourceRow(q)
                if i < s.sources.count - 1 { Rectangle().fill(Z.hairline).frame(height: 1) }
            }
        }
    }

    private func sourceRow(_ q: ZvodkaStats.Quality) -> some View {
        let title = ZvodkaRuns.title(sourceId: q.id).capitalizedFirst
        let tint = q.isLow ? Z.yellow : Z.accent
        return HStack(spacing: 14) {
            Text(title).font(.z(size: 13)).frame(width: 110, alignment: .leading).lineLimit(1)
            Text("\(q.total) \(Plural.uk(q.total, "знахідка", "знахідки", "знахідок"))").font(.z(size: 12)).foregroundStyle(Z.muted)
                .frame(width: 90, alignment: .leading)
            ZStack(alignment: .leading) {
                Capsule().fill(Z.line)
                Capsule().fill(tint).frame(width: 170 * (q.share ?? 0))
            }
            .frame(width: 170, height: 8)
            Text(q.share.map { "\(Int(($0 * 100).rounded())) %" } ?? "—").font(.z(size: 13, weight: .semibold))
                .foregroundStyle(q.isLow ? Z.yellow : Z.text).frame(width: 44, alignment: .trailing)
            if let n = q.noise {
                HStack(spacing: 4) {
                    Text("найшумніше: \(n.rejected) відхилено з \(n.channel) —").font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                    LinkButton(title: "Додати правило") {
                        model.zvodkaFeedback(ZvodkaStats.noiseRule(channel: n.channel, sourceTitle: title), remember: true)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .help(q.edited > 0 ? "змінено перед прийняттям: \(q.edited)" : "")
    }

    // MARK: Останні прогони

    private func recent(_ s: ZvodkaStats) -> some View {
        box(title: "Останні прогони", trailing: {
            LinkButton(title: "Усі прогони") { SettingsOpener.goToApp { model.tab = .agent } }
        }) {
            if s.recent.isEmpty { emptyState("За цей час Збір не запускався") }
            ForEach(Array(s.recent.enumerated()), id: \.element.id) { i, r in
                runRow(r)
                if i < s.recent.count - 1 { Rectangle().fill(Z.hairline).frame(height: 1) }
            }
        }
    }

    private func runRow(_ r: ZvodkaStats.RunRow) -> some View {
        let (mark, tint): (String, Color) = switch r.outcome {
        case .ok: ("✓", Z.green)
        case .error: ("!", Z.red)
        case .skipped, .stopped, .running: ("–", Z.faint)
        }
        let showNumbers = r.outcome == .ok || r.outcome == .skipped
        return HStack(spacing: 12) {
            Text(mark).font(.z(size: 13, weight: .bold)).foregroundStyle(tint).frame(width: 16)
            Text(DateFormats.ddMMHHmm.string(from: r.startedAt)).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
                .frame(width: 92, alignment: .leading)
            Text(r.text).font(.z(size: 13)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(showNumbers ? (r.duration.map(Self.duration) ?? "—") : "—").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
                .frame(width: 60, alignment: .trailing)
            Text(showNumbers ? (r.cost.map { Self.money($0) } ?? "—") : "—").font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted)
                .frame(width: 48, alignment: .trailing)
            HStack {
                Spacer(minLength: 0)
                if let a = r.action { LinkButton(title: a) { act(a, r) } }
            }
            .frame(width: 120)
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
        .help([r.model.map { "модель: \($0)" }, r.turns.map { "кроків: \($0)" },
               r.trigger.map { $0 == .manual ? "вручну" : "за розкладом" }].compactMap { $0 }.joined(separator: " · "))
    }

    private func act(_ action: String, _ r: ZvodkaStats.RunRow) {
        switch action {
        case "Увійти знову": PauseBanner.openLogin()
        case "Вказати шлях…": ClaudeMissingBanner.choose()
        case "Змінити ключ": SettingsOpener.openApiKey()
        default: if let u = r.logURL { NSWorkspace.shared.open(u) }
        }
    }

    // MARK: Каркас

    /// ST-01c: порожній стан картки — текст по центру на підкладці.
    private func emptyState(_ text: String) -> some View {
        Text(text).font(.z(size: 12)).foregroundStyle(Z.muted)
            .frame(maxWidth: .infinity).padding(12)
            .background(Z.raised, in: RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 16).padding(.vertical, 4)
    }

    private func box<T: View, C: View>(title: String, @ViewBuilder trailing: () -> T, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(title.uppercased()).font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.muted)
                Spacer()
                trailing()
            }
            .padding(EdgeInsets(top: 8, leading: 16, bottom: 6, trailing: 16))
            content()
        }
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.hairline))
    }

    /// «$38», «$1,2», «$0,51», «$0».
    static func money(_ v: Double, whole: Bool = false) -> String {
        if v == 0 { return "$0" }
        let digits = whole && v >= 10 ? 0 : v >= 1 ? 1 : 2
        let f = NumberFormatter()
        f.locale = Locale(identifier: "uk_UA"); f.numberStyle = .decimal
        f.minimumFractionDigits = 0; f.maximumFractionDigits = digits
        return "$" + (f.string(from: NSNumber(value: v)) ?? "\(v)")
    }

    /// Середня вартість прогону — завжди два знаки: «$1.40», «$0.05» (ST-01c).
    static func perRun(_ v: Double) -> String { String(format: "$%.2f", v) }

    static func minutes(_ m: Double) -> String {
        let f = NumberFormatter()
        f.locale = Locale(identifier: "uk_UA"); f.maximumFractionDigits = 1
        return (f.string(from: NSNumber(value: m)) ?? "\(m)") + " хв"
    }

    static func duration(_ d: TimeInterval) -> String {
        let s = Int(d)
        return s < 60 ? "\(s) с" : "\(s / 60) хв \(s % 60) с"
    }
}
