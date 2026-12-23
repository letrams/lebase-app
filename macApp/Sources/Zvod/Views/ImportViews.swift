import SwiftUI
import AppKit
import ZvodCore

/// ONB-06g: системний вибір експорту за типом (zip або розпакована папка; для «папки» — лише папка).
@MainActor
enum ImportPicker {
    static func choose(_ kind: ImportKind) -> URL? {
        let p = NSOpenPanel()
        p.canChooseFiles = kind != .folder; p.canChooseDirectories = true; p.prompt = "Імпортувати"
        p.message = kind.panelMessage
        NSApp.activate(ignoringOtherApps: true)
        return p.runModal() == .OK ? p.url : nil
    }
}

// ONB-06g (1) — поповер «як отримати експорт»: 2–3 кроки, «Відкрити Takeout / Notion», «Вибрати архів… / zip…»,
// «Ще не маю — нагадати» (лише де є куди нагадати — онбординг).
struct ImportExportPopover: View {
    let kind: ImportKind
    let pick: () -> Void
    var remind: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(kind.title) → Lebase").font(.z(size: 14, weight: .bold))
            ForEach(Array(kind.steps.enumerated()), id: \.offset) { i, s in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(i + 1)").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.muted)
                        .frame(width: 18, height: 18).background(Z.window, in: Circle())
                    Text(s).font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                if let t = kind.openTitle, let u = kind.openURL {
                    Button(t) { NSWorkspace.shared.open(u) }.buttonStyle(PillButtonStyle(height: 26))
                }
                Button(kind.pickTitle) { pick() }.buttonStyle(PillButtonStyle(primary: true, height: 26))
                Spacer(minLength: 12)
                if let remind { LinkButton(title: "Ще не маю — нагадати") { remind() }.fixedSize() }
            }
            .padding(.top, 2)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(width: 420)
    }
}

// ONB-06g (2) — чип вибраного: тип і кількість; «нагадати» — пунктирний.
struct ImportChip: View {
    let title: String
    let detail: String?
    var reminder = false
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.z(size: 12, weight: .semibold)).foregroundStyle(reminder ? Z.text2 : Z.green).lineLimit(1)
            if let detail { Text(detail).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1) }
            Button(action: remove) { Image(systemName: "xmark").font(.z(size: 9, weight: .bold)) }
                .buttonStyle(.plain).foregroundStyle(Z.faint).accessibilityLabel("Прибрати \(title)")
        }
        .padding(.horizontal, 10).frame(height: 28)
        .background(reminder ? Color.clear : Z.green.opacity(0.14), in: Capsule())
        .overlay { if reminder { Capsule().strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) } }
    }
}

/// Кнопки «+ Google Tasks · + Google Keep · + Notion export · + Ще папка…»: сервіс — поповер з кроками, папка — одразу вибір.
struct ImportButtons: View {
    @Binding var open: ImportKind?
    var disabled = false
    let pick: (ImportKind) -> Void
    var remind: ((ImportKind) -> Void)?

    var body: some View {
        ForEach(ImportKind.allCases, id: \.self) { k in
            Button(k.addTitle) { if k.needsExport { open = k } else { pick(k) } }
                .buttonStyle(PillButtonStyle(height: 28))
                .disabled(disabled)
                .popover(isPresented: Binding(get: { open == k }, set: { if !$0, open == k { open = nil } }), arrowEdge: .bottom) {
                    ImportExportPopover(kind: k, pick: { pick(k) }, remind: remind.map { r in { r(k) } })
                }
        }
    }
}

@MainActor
final class ImportRowState: ObservableObject {
    @Published var open: ImportKind?
}

// ONB-06g (4) — Налаштування → База: «Імпорт · Google Tasks, Keep, Notion, папка» + «Імпорт…» (той самий набір; сервіс —
// поповер з кроками, папка — одразу вибір); імпорт одразу ставиться агенту.
struct SettingsImportRow: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var ui = ImportRowState()

    var body: some View {
        HStack(spacing: 10) {
            Text("Google Tasks, Keep, Notion, папка").font(.z(size: 13)).foregroundStyle(Z.text2)
            Spacer(minLength: 8)
            Menu("Імпорт…") {
                ForEach(ImportKind.allCases, id: \.self) { k in
                    Button(k == .folder ? "Папка…" : k.title) { if k.needsExport { ui.open = k } else { run(k) } }
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            .disabled(!model.agent.isAvailable)
            .popover(isPresented: Binding(get: { ui.open != nil }, set: { if !$0 { ui.open = nil } }), arrowEdge: .bottom) {
                if let k = ui.open { ImportExportPopover(kind: k, pick: { run(k) }) }
            }
        }
        if !model.agent.isAvailable {
            Text(ImportKind.noAgent.replacingOccurrences(of: " на кроці «Агент»", with: " у Налаштування → Агент"))
                .font(.z(size: 12)).foregroundStyle(Z.yellow)
        }
    }

    private func run(_ k: ImportKind) {
        ui.open = nil
        guard let u = ImportPicker.choose(k) else { return }
        model.startImport(k, path: u, from: .settings)
    }
}

// ONB-00c — онбординг на свіжій версії: картка над кроком майстра. Пропозиція → завантаження → встановлення і
// перезапуск (майстер відкриється на тому ж кроці) або помилка з «Ще раз». Вікно не закриваємо до перезапуску.
struct OnboardingUpdateCard: View {
    let card: OnboardingUpdate.Card
    let current: String
    let stepTitle: String
    let downloadText: String?
    let offline: Bool
    let summary: String?
    @ObservedObject var model: OnboardingModel

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            LebaseMark(size: 30)
            VStack(alignment: .leading, spacing: 8) {
                switch card {
                case .offer(let v):
                    Text("Є Lebase \(v) — налаштування краще пройти на ній").font(.z(size: 15, weight: .bold))
                    Text((summary.map { "У \(v): \($0.hasSuffix(".") ? String($0.dropLast()) : $0). " } ?? "") + "Оновлення — ~1 хв, потім продовжиш з цього ж місця. Нічого з уже вибраного не загубиться.")
                        .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button("Оновити і продовжити") { model.startUpdate() }.buttonStyle(PillButtonStyle(primary: true, height: 30))
                        Button("Продовжити на \(current)") { model.declineUpdate() }.buttonStyle(PillButtonStyle(height: 30))
                        Spacer()
                        if let s = Updater.shared.size { Text(s).font(.z(size: 12)).foregroundStyle(Z.faint) }
                    }
                case .downloading(let v, let f):
                    Text("Завантажую Lebase \(v)…").font(.z(size: 15, weight: .bold))
                    if let f { ProgressView(value: f).tint(Z.accent) } else { ProgressView().progressViewStyle(.linear).tint(Z.accent) }
                    HStack {
                        Text(downloadText ?? f.map { "\(Int($0 * 100))%" } ?? " ").font(.z(size: 12)).foregroundStyle(Z.muted)
                        Spacer()
                        LinkButton(title: "Скасувати") { model.declineUpdate() }.fixedSize()
                    }
                case .installing:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Встановлюю і перезапускаю…").font(.z(size: 15, weight: .bold))
                    }
                    Text("Lebase закриється на кілька секунд і відкриє налаштування на кроці «\(stepTitle)».")
                        .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                case .failed:
                    Text("Не вдалося завантажити оновлення").font(.z(size: 15, weight: .bold))
                    Text((offline ? "Мережа обірвалась. " : "") + "Можна спробувати ще раз або продовжити на \(current) — оновлення запропоную потім, як звичайно.")
                        .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Button("Ще раз") { model.retryUpdate() }.buttonStyle(PillButtonStyle(primary: true, height: 30))
                        Button("Продовжити на \(current)") { model.declineUpdate() }.buttonStyle(PillButtonStyle(height: 30))
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(card.blocksStep ? Z.accent : Z.hairline, lineWidth: card.blocksStep ? 2 : 1))
    }
}
