import SwiftUI
import ZvodCore

/// Куди відкрити Лабораторію ззовні (menu bar → «Що робила локальна модель»).
@MainActor
final class LabRoute: ObservableObject {
    static let shared = LabRoute()
    @Published var idea: String?

    static func openHistory() {
        shared.idea = LocalModelHistoryView.page
        SettingsOpener.open(section: .lab)
    }
}

@MainActor
final class LocalModelHistoryUI: ObservableObject {
    @Published var log = LocalModelLog()
    @Published var group: LocalModelLog.Group = .all
    @Published var confirmClear = false
    @Published var popover: String?
}

// SET-14d
/// Лабораторія → «Що робила локальна модель»: пропозиції по днях, чим скінчилось, клік — куди лягло.
struct LocalModelHistoryView: View {
    static let page = "lm-history"
    @EnvironmentObject var model: AppModel
    @StateObject private var ui = LocalModelHistoryUI()
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                LinkButton(title: "‹ Лабораторія") { back() }.fixedSize()
                Spacer()
                if !ui.log.entries.isEmpty {
                    LinkButton(title: "Очистити історію…") { ui.confirmClear = true }.fixedSize()
                }
            }
            HStack(spacing: 10) {
                Image(systemName: "cpu").font(.z(size: 14)).foregroundStyle(Z.accentText)
                    .frame(width: 30, height: 30).background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                Text("Що робила локальна модель").font(.z(size: 18, weight: .bold))
            }
            Text("На цьому Mac · 30 днів · нікуди не відправляється. Лише що пропонувала і чим скінчилось — без вмісту записів модулів.")
                .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            if ui.log.entries.isEmpty {
                empty
            } else {
                HStack(spacing: 6) {
                    ForEach(LocalModelLog.Group.allCases, id: \.self) { g in
                        let n = ui.log.entries.filter(g.matches).count
                        Button { ui.group = g } label: {
                            Text("\(g.title) · \(n)").font(.z(size: 12, weight: ui.group == g ? .semibold : .regular))
                                .foregroundStyle(ui.group == g ? Z.text : Z.text2)
                                .padding(.horizontal, 10).frame(height: 26)
                                .background(ui.group == g ? Z.raised : .clear, in: Capsule())
                                .overlay(Capsule().strokeBorder(ui.group == g ? Z.accent : Z.line))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer(minLength: 8)
                    Text(ui.log.summary).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                }
                list
            }
        }
        .task { reload() }
        .sheet(isPresented: $ui.confirmClear) {
            ConfirmDialog(title: "Очистити історію локальної моделі?",
                          message: "Зітре список за 30 днів на цьому Mac. Пропозиції, що чекають, лишаться в «Порядку»; «прийнято N з M» — теж (окремо скидається в Лабораторії).",
                          confirm: "Очистити", cancel: { ui.confirmClear = false }) { _ in
                LocalModelLog.update(lebase: model.lebase.root) { $0.clear() }
                ui.confirmClear = false
                reload()
            }
        }
    }

    private func reload() { ui.log = LocalModelLog.load(lebase: model.lebase.root) }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "cpu").font(.z(size: 20)).foregroundStyle(Z.muted)
            Text("Ще нічого").font(.z(size: 14, weight: .semibold))
            Text("Модель працює у фоні після змін бази. Перші пропозиції — протягом години, у «Порядку» на «Сьогодні».")
                .font(.z(size: 12)).foregroundStyle(Z.muted).multilineTextAlignment(.center).frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
        .surface(14)
    }

    private var list: some View {
        let now = Date()
        let filtered = LocalModelLog(entries: ui.log.entries.filter(ui.group.matches))
        let failRun = ui.log.failuresInARow
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(filtered.byDay(), id: \.day) { d in
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(LocalModelLog.dayTitle(d.day, now: now)).font(.z(size: 11, weight: .bold)).tracking(0.66).foregroundStyle(Z.muted)
                        Text("\(d.entries.count)").font(.z(size: 11)).foregroundStyle(Z.faint)
                    }
                    .padding(EdgeInsets(top: 10, leading: 14, bottom: 6, trailing: 14))
                    ForEach(Array(d.entries.enumerated()), id: \.element.id) { i, e in
                        row(e, failRun: failRun, newestFailure: e.id == ui.log.entries.last?.id)
                            .overlay(alignment: .top) { if i > 0 { Rectangle().fill(Z.hairline).frame(height: 1).padding(.horizontal, 14) } }
                    }
                }
                .surface(14)
            }
        }
    }

    private func tint(_ e: LocalModelLog.Entry) -> Color {
        switch e.outcome {
        case .accepted?, .edited?: return Z.green
        case .failed?: return Z.red
        case nil: return Z.accentText
        default: return Z.muted
        }
    }

    @ViewBuilder private func row(_ e: LocalModelLog.Entry, failRun: Int, newestFailure: Bool) -> some View {
        let target = destination(e)
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(DateFormats.HHmm.string(from: e.at)).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.faint).frame(width: 40, alignment: .leading)
            Text(e.tag).font(.z(size: 11, weight: .medium)).foregroundStyle(e.outcome == .failed ? Z.red : Z.text2)
                .padding(.horizontal, 6).padding(.vertical, 1)
                .background(e.outcome == .failed ? Z.red.opacity(0.12) : Z.raised, in: RoundedRectangle(cornerRadius: 5))
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(e.what).font(.z(size: 13)).foregroundStyle(Z.text).fixedSize(horizontal: false, vertical: true)
                if let r = e.reason ?? (target == .gone ? "задачі вже немає" : nil) {
                    Text(r).font(.z(size: 11)).foregroundStyle(Z.muted)
                }
                if newestFailure, failRun >= 3 {
                    LinkButton(title: "Надіслати розробнику") {
                        FeedbackWindow.show(prefill: "Локальна модель: \(failRun) збоїв поспіль — \(e.reason ?? e.what)", kind: .bug, screenshot: false)
                    }.fixedSize()
                }
            }
            Spacer(minLength: 8)
            if let o = e.outcomeLabel { Text(o).font(.z(size: 12, weight: e.outcome == nil ? .semibold : .regular)).foregroundStyle(tint(e)) }
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .contentShape(Rectangle())
        .onTapGesture { open(e, target) }
        .help(help(e, target))
        .popover(isPresented: Binding(get: { ui.popover == e.id }, set: { if !$0 { ui.popover = nil; reload() } })) {
            TidyCard(ignoreFocus: true).environmentObject(model).frame(width: 420).padding(10)
        }
    }

    enum Destination: Equatable { case none, gone, pending(TidySuggestion), task(TaskItem), meeting(String), module(String) }

    /// Куди веде клік (SET-14d, 3): чекає — картка «Порядку» тут же; прийнято — куди лягло; не треба — нікуди.
    private func destination(_ e: LocalModelLog.Entry) -> Destination {
        switch e.outcome {
        case nil:
            if let s = TidyRunner.shared.state.suggestions.first(where: { $0.id == e.id }) { return .pending(s) }
            return e.kind.hasPrefix("tidy-") ? .gone : .none
        case .accepted?, .edited?:
            if e.kind.hasPrefix("module:"), let id = e.ref { return model.modules.contains { $0.folder == id } ? .module(id) : .none }
            if e.kind == "tidy-meeting", let f = e.ref { return .meeting(((f as NSString).lastPathComponent as NSString).deletingPathExtension) }
            if e.kind == "tidy-stale" { return .none }   // закрито — у Хвостах її вже й не має бути
            guard let ref = e.ref else { return .none }
            let key = MeetingTasks.key(ref)
            if let it = model.tasks?.openItems.first(where: { MeetingTasks.key($0.text) == key || MeetingTasks.key($0.text).hasPrefix(key) }) { return .task(it) }
            return .gone
        default: return .none
        }
    }

    private func help(_ e: LocalModelLog.Entry, _ d: Destination) -> String {
        switch d {
        case .pending: return "Відкрити пропозицію"
        case .task: return "Відкрити задачу в Хвостах"
        case .meeting: return "Відкрити міт"
        case .module: return "Відкрити модуль"
        case .gone: return "Задачі вже немає"
        case .none: return e.outcome == .rejected ? "Більше не прийде" : ""
        }
    }

    private func open(_ e: LocalModelLog.Entry, _ d: Destination) {
        switch d {
        case .pending(let s): TidyRunner.shared.show(s); ui.popover = e.id
        case .task(let it): model.openThread(for: it); MainWindowController.shared.show()
        case .meeting(let stem): model.openMeeting(stem: stem); MainWindowController.shared.show()
        case .module(let id): model.openModule(id); MainWindowController.shared.show()
        case .gone, .none: break
        }
    }
}
