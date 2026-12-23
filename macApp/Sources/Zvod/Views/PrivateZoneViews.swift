import SwiftUI
import ZvodCore

/// Описи файлів відкритої зони: читаються у фоні лише тоді, коли список видно (тобто зону відкрито), і живуть
/// у пам'яті, поки живе view — після блокування `PrivateGate` view прибирає разом з описами.
@MainActor
final class ZoneSummaries: ObservableObject {
    @Published var byPath: [String: String] = [:]
    private var loadedFor: [String] = []

    func load(root: URL, paths: [String]) {
        guard paths != loadedFor else { return }
        loadedFor = paths
        Task.detached(priority: .userInitiated) {
            var out: [String: String] = [:]
            for p in paths {
                if let t = try? String(contentsOf: root.appendingPathComponent(p), encoding: .utf8) { out[p] = PrivateFile.summary(t) }
            }
            let result = out
            await MainActor.run { self.byPath = result }
        }
    }
}

// MAIN-06a · відкрита зона: файли з описом і давністю
struct PrivateZoneList: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var base: BaseModel
    let zone: String
    @StateObject private var summaries = ZoneSummaries()

    var body: some View {
        let files = base.zoneFiles(zone)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(files, id: \.path) { f in
                    Button { base.open(f.path) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "doc").font(.z(size: 13)).foregroundStyle(Z.muted).frame(width: 16)
                            Text(String(f.path.dropFirst(zone.count + 1))).font(.z(size: 13, weight: .medium)).foregroundStyle(Z.text)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text([summaries.byPath[f.path], Self.age(f.modified)].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "))
                                .font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                        }
                        .padding(.horizontal, 14).frame(height: 40)
                        .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Text("Відкривається тут, у Lebase. Копіювання значення — по кліку; буфер очищається через 30 с. ⌘K і пошук сюди не дивляться.")
                    .font(.z(size: 12)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14).padding(.horizontal, 4)
            }
            .surface()
            .padding(EdgeInsets(top: 24, leading: 32, bottom: 32, trailing: 32))
            .frame(maxWidth: 720, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear { summaries.load(root: model.lebase.root, paths: files.map(\.path)) }
        .onChange(of: files.map(\.path)) { _, p in summaries.load(root: model.lebase.root, paths: p) }
    }

    /// «2 дні тому», «тиждень тому», «місяць тому».
    static func age(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "uk_UA")
        f.unitsStyle = .full
        f.dateTimeStyle = .named
        return f.localizedString(for: d, relativeTo: Date())
    }
}

// MAIN-06a · ключ — значення: значення маскою («UA•• •••• 4412»), «копіювати» — у буфер через `PrivateZone.copy`
// (очиститься через 30 с, при блокуванні — одразу); тост «Скопійовано · буфер очиститься через 30 с».
struct PrivateValuesList: View {
    @EnvironmentObject var model: AppModel
    let text: String

    var body: some View {
        let values = PrivateFile.values(text)
        if !values.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(values, id: \.self) { v in
                    HStack(spacing: 8) {
                        Text(v.label).font(.z(size: 12)).foregroundStyle(Z.text2).frame(width: 120, alignment: .leading).lineLimit(1)
                        Text(PrivateFile.mask(v.value)).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.text).lineLimit(1)
                        Spacer(minLength: 6)
                        LinkButton(title: "копіювати") {
                            PrivateZone.shared.copy(v.value)
                            model.showToast("Скопійовано · буфер очиститься через 30 с")
                        }
                        .frame(width: 60, alignment: .trailing)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 30)
                    .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
                }
            }
            .surface()
        }
    }
}

// MAIN-06e
/// Рядок-попередження зони: «!» + текст + дія праворуч (макет DebtBase: жовтий — не в .gitignore, червоний — уже в git).
struct ZoneWarning<Trailing: View>: View {
    let text: String
    let tone: Color
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            Text("!").font(.z(size: 11, weight: .bold)).foregroundStyle(tone)
            Text(text).font(.z(size: 13)).foregroundStyle(Z.text).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing()
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(tone.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(tone.opacity(0.35)))
    }
}

extension ZoneWarning where Trailing == EmptyView {
    init(text: String, tone: Color) { self.init(text: text, tone: tone) { EmptyView() } }
}

// MAIN-06e
/// SET-05: попередження git на кожну зону; стан перераховується при показі (Налаштування відкривають і без «Бази»).
struct ZoneGitWarningsList: View {
    @ObservedObject var base: BaseModel
    let zones: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(zones, id: \.self) { z in
                if let g = base.zoneGitState(z) { ZoneGitWarnings(zone: z, state: g) }
            }
        }
        .onAppear { base.refreshZoneGit() }
        .onChange(of: zones) { _, _ in base.refreshZoneGit() }
    }
}

// MAIN-06e · SET-05 · Де / MAIN-06a · замок: «! <зона>/ не в .gitignore — потрапить у git» + «Додати в .gitignore» (дописує
// рядок у .gitignore бази, без коміту) і «! У <зона>/ уже є файли в git (N) — вони в історії» + «що робити».
struct ZoneGitWarnings: View {
    @EnvironmentObject var model: AppModel
    let zone: String
    let state: PrivatePaths.GitState
    @StateObject private var help = Flag()

    var body: some View {
        if state.needsIgnore || state.trackedCount > 0 {
            VStack(alignment: .leading, spacing: 6) {
                if state.needsIgnore {
                    ZoneWarning(text: "\(zone)/ не в .gitignore — потрапить у git", tone: Z.yellow) {
                        Button("Додати в .gitignore") { model.base.ignoreZone(zone) }.buttonStyle(PillButtonStyle())
                    }
                }
                if state.trackedCount > 0 {
                    ZoneWarning(text: "У \(zone)/ уже є файли в git (\(state.trackedCount)) — вони в історії", tone: Z.red) {
                        LinkButton(title: "що робити") { help.on.toggle() }
                            .popover(isPresented: $help.on, arrowEdge: .bottom) { whatToDo }
                    }
                }
            }
        }
    }

    private var command: String { "git rm -r --cached \"\(zone)\"" }

    private var whatToDo: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Файли вже в історії git").font(.z(size: 14, weight: .semibold)).foregroundStyle(Z.text)
            Text("Рядок у .gitignore не прибирає того, що вже є в історії змін: ці версії лишаються в історії і на GitHub. Щоб git перестав їх вести, а файли лишились на диску, — виконай у папці бази і закоміть:")
                .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text(command).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.text).textSelection(.enabled)
                    .padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Z.raised, in: RoundedRectangle(cornerRadius: 6))
                Button("Скопіювати команду") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(command, forType: .string)
                }
                .buttonStyle(PillButtonStyle())
            }
            Text("Зі старих версій їх прибирає лише переписування історії (git filter-repo) — і тоді варто змінити паролі й ключі, що там були.")
                .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(width: 380)
    }
}
