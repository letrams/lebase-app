import SwiftUI
import ZvodCore

final class UsageViewState: ObservableObject {
    @Published var showShare = false
    @Published var confirmReset = false
    @Published var share = UserDefaults.standard.bool(forKey: "analytics") {
        didSet { UserDefaults.standard.set(share, forKey: "analytics") }
    }
}

// SET-01b — Налаштування → Загальне · використання: дні, час, відкриття, на що йде час; ділитися цифрами — за згодою.
struct UsageSettings: View {
    /// `lebase://settings/usage` — відкрити одразу цю сторінку.
    static var requested = false
    static let title = "Загальне · використання"
    static let subtitle = "Як часто й на що йде час. Лише цей Mac, лише цифри."

    @EnvironmentObject var model: AppModel
    @ObservedObject var agent: AgentRunner
    @ObservedObject private var tracker = UsageTracker.shared
    @StateObject private var st = UsageViewState()

    var body: some View {
        let week = UsageWeek.make(tracker.stats, now: Date())
        VStack(alignment: .leading, spacing: 12) {
            SCard("Цей тиждень") {
                if week.isEmpty {
                    // SET-12: порожній тиждень — рядок по центру в картці.
                    Text("Цього тижня Lebase ще не відкривали").font(.z(size: 12)).foregroundStyle(Z.muted)
                        .frame(maxWidth: .infinity).padding(10)
                        .background(Z.surface, in: RoundedRectangle(cornerRadius: 10))
                        .padding(EdgeInsets(top: 4, leading: 16, bottom: 10, trailing: 16))
                } else {
                    HStack(spacing: 10) {
                        tile("\(week.activeDays) з \(week.elapsed)", "активних днів", week.missed.isEmpty ? "без пропусків" : "пропущено: \(week.missed.joined(separator: ", "))")
                        tile("\(week.minutesPerDay) хв", "на день у Lebase", "лише коли вікно активне; простій > 2 хв не рахується")
                        tile("\(week.opensPerDay)", "\(Plural.uk(week.opensPerDay, "відкриття", "відкриття", "відкриттів")) на день",
                             week.opensBySource.map { "\($0.source.title) — \($0.perDay)" }.joined(separator: ", "))
                    }
                    .padding(EdgeInsets(top: 2, leading: 16, bottom: 8, trailing: 16))
                    bars(week)
                }
            }
            let rows = week.rows(conversations: conversations(week), title: { MainTab(key: $0)?.title ?? $0 }, moduleTitle: moduleTitle)
            if !rows.isEmpty {
                SCard("На що йде час") {
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                        VStack(spacing: 0) {
                            HStack(spacing: 14) {
                                Text(r.title).font(.z(size: 13)).frame(width: 150, alignment: .leading).lineLimit(1)
                                GeometryReader { g in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Z.track)
                                        Capsule().fill(Z.accent).frame(width: max(r.share > 0 ? 3 : 0, g.size.width * min(r.share, 1)))
                                    }
                                }
                                .frame(width: 220, height: 8)
                                Text(r.detail).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 5)
                            if i < rows.count - 1 { Rectangle().fill(Z.hairline).frame(height: 1) }
                        }
                    }
                    Spacer().frame(height: 6)
                }
            }
            HStack(spacing: 4) {
                Text("Рахується лише на цьому Mac · .lebase/stats.json; видалити —").font(.z(size: 11)).foregroundStyle(Z.faint)
                Button("«Скинути статистику»") { st.confirmReset = true }.buttonStyle(.plain).font(.z(size: 11)).foregroundStyle(Z.accentText)
                Text(". Ділитися цифрами з розробниками — експеримент у").font(.z(size: 11)).foregroundStyle(Z.faint)
                Button("«Лабораторії»") { NotificationCenter.default.post(name: .settingsSection, object: SettingsSection.lab) }
                    .buttonStyle(.plain).font(.z(size: 11)).foregroundStyle(Z.accentText)
            }
        }
        // ST-22: «Скасувати» — типова; видалення — червоне.
        .sheet(isPresented: $st.confirmReset) {
            ConfirmDialog(title: "Скинути статистику?",
                          message: "Видалить .lebase/stats.json на цьому Mac. Задачі, розмови і логи агента не зміняться.",
                          confirm: "Скинути", cancel: { st.confirmReset = false }) { _ in
                st.confirmReset = false
                UsageTracker.shared.reset()
            }
        }
    }

    private func tile(_ value: String, _ label: String, _ hint: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(.z(size: 22, weight: .bold)).foregroundStyle(Z.text)
            Text(label).font(.z(size: 12, weight: .semibold))
            Text(hint).font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.hairline))
    }

    private func bars(_ week: UsageWeek) -> some View {
        let top = Double(max(week.bars.map(\.minutes).max() ?? 1, 1))
        return HStack(alignment: .bottom, spacing: 10) {
            ForEach(week.bars, id: \.label) { b in
                VStack(spacing: 4) {
                    Text(b.minutes > 0 ? "\(b.minutes)" : " ").font(.z(size: 10)).foregroundStyle(Z.faint)
                    UnevenRoundedRectangle(topLeadingRadius: 5, bottomLeadingRadius: 2, bottomTrailingRadius: 2, topTrailingRadius: 5)
                        .fill(b.minutes > 0 ? Z.accent : Z.track.opacity(0.6))
                        .frame(maxWidth: 34).frame(height: b.minutes > 0 ? max(4, 58 * Double(b.minutes) / top) : 2)
                    Text(b.label).font(.z(size: 11)).foregroundStyle(b.future ? Z.faint : Z.muted)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: 92, alignment: .bottom)
        .padding(EdgeInsets(top: 4, leading: 16, bottom: 6, trailing: 16))
    }

    /// Розмови з агентом цього тижня — з `.lebase/runs/` (історія агента), без Збору.
    private func conversations(_ week: UsageWeek) -> Int {
        AgentConversations.group(agent.history.filter { $0.startedAt >= week.start })
            .filter { !$0.isZvodka }.count
    }

    private func moduleTitle(_ id: String) -> String {
        model.modules.first { $0.folder == id }?.manifest?.name ?? id
    }
}

extension Notification.Name {
    static let settingsUsage = Notification.Name("lebase.settingsUsage")
}

extension UsageSettings {
    /// `lebase://settings/usage` — Налаштування → Загальне · використання.
    @MainActor static func open() {
        requested = true
        SettingsOpener.open(section: .general)
        NotificationCenter.default.post(name: .settingsUsage, object: nil)
    }
}


// SET-12: аркуш «Показати, що саме піде» — точний JSON перед відправкою моноширинним блоком.
struct UsageShareSheet: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var agent: AgentRunner
    @ObservedObject private var tracker = UsageTracker.shared
    let close: () -> Void

    var body: some View {
        let week = UsageWeek.make(tracker.stats, now: Date())
        let findings = model.zvodkaRuns.filter { ($0.run.startedAt ?? .distantPast) >= week.start }.flatMap { $0.run.findings.map(\.status) }
        let payload = UsageShare.make(week: week, version: SplashController.currentVersion, records: agent.history, findings: findings,
                                   modules: UserDefaults.standard.bool(forKey: "analyticsModules"), tasks: model.tasks,
                                    localModel: UserDefaults.standard.bool(forKey: LocalModel.enabledKey) ? LocalModelStats.load(lebase: model.lebase.root) : nil).json()
        VStack(alignment: .leading, spacing: 12) {
            Text("Що саме піде розробникам").font(.z(size: 16, weight: .bold))
            SHint("Цифри цього тижня, як їх побачать розробники. Без текстів, назв задач, файлів, імен, чатів і модулів. Іде раз на тиждень, за минулий тиждень.")
            ScrollView {
                Text(payload).font(.z(size: 11, design: .monospaced)).lineSpacing(3).foregroundStyle(Z.text2)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .frame(height: 320)
            .background(Z.well, in: RoundedRectangle(cornerRadius: 10))
            HStack { Spacer(); Button("Готово", action: close).buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction) }
        }
        .padding(20).frame(width: 520)
        .background(Z.window)
    }
}
