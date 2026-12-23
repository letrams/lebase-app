import SwiftUI
import AppKit
import ZvodCore

/// MAIN-02k: файли одного ходу — записи і коміт ходу (для різниці; nil — не збережено).
struct ThreadRunFiles: Equatable {
    var entries: [ThreadFiles.Entry]
    var sha: String?
}

enum ThreadRunFilesLoader {
    /// Індекс відповіді в треді → файли її ходу. Читає лише заголовки й кінці файлів запусків тредів поруч у часі
    /// і `git show` комітів ходів; поза головним потоком.
    static func load(thread t: TaskThread, root: URL) -> [Int: ThreadRunFiles] {
        let replies = t.messages.enumerated().filter { $0.element.author != .me }
        guard let first = replies.first?.element.at, let last = replies.last?.element.at else { return [:] }
        let dir = AgentRuns.dir(lebase: root)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let runs = ThreadFiles.candidateRunNames(names, from: first, to: last.addingTimeInterval(60))
            .compactMap { AgentRuns.load(url: dir.appendingPathComponent($0)) }
            .filter { $0.kind.threadId == t.id }
        guard !runs.isEmpty else { return [:] }
        var out: [Int: ThreadRunFiles] = [:]
        for (i, r) in ThreadFiles.match(t.messages, thread: t.id, runs: runs) {
            let paths = ThreadFiles.visible(r.changedFiles)
            guard !paths.isEmpty else { continue }
            if let sha = r.committed {
                let ns = (try? Shell.run(["git", "-c", "core.quotepath=off", "show", "--format=", "--no-renames", "--name-status", sha, "--"] + paths, cwd: root))?.stdout ?? ""
                let num = (try? Shell.run(["git", "-c", "core.quotepath=off", "show", "--format=", "--no-renames", "--numstat", sha, "--"] + paths, cwd: root))?.stdout ?? ""
                let e = ThreadFiles.parse(nameStatus: ns, numstat: num, order: paths)
                if !e.isEmpty { out[i] = ThreadRunFiles(entries: e, sha: sha) }
            } else {
                out[i] = ThreadRunFiles(entries: ThreadFiles.uncommitted(paths) { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }, sha: nil)
            }
        }
        return out
    }
}

/// MAIN-02k (2): «‹ до треда «…»» над файлом у «Базі» — той самий тред, на тій самій відповіді.
@MainActor
final class ThreadReturn: ObservableObject {
    static let shared = ThreadReturn()
    struct Target: Equatable { var threadId: String; var title: String; var path: String; var index: Int }
    @Published var target: Target?
    /// Відповідь, до якої прокрутити тред після повернення.
    var scrollTo: (threadId: String, index: Int)?

    /// Клік по файлу в треді: «База» на файлі з дорогою назад.
    func open(_ path: String, thread: TaskThread, index: Int, model: AppModel) {
        target = Target(threadId: thread.id, title: thread.file.map { "Файл: \(($0 as NSString).lastPathComponent)" } ?? thread.task, path: path, index: index)
        model.base.loadIfNeeded(root: model.lebase.root)
        model.openBase(path)
        model.base.threadOpen = false
    }

    func back(model: AppModel) {
        guard let t = target else { return }
        target = nil
        scrollTo = (t.threadId, t.index)
        model.openThread(id: t.threadId)
    }

    func takeScroll(_ threadId: String) -> Int? {
        guard let s = scrollTo, s.threadId == threadId else { return nil }
        scrollTo = nil
        return s.index
    }
}

// MAIN-02k (2): чип над файлом у «Базі» і «Показати у Finder».
struct ThreadReturnStrip: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var ret = ThreadReturn.shared
    let path: String

    var body: some View {
        if let t = ret.target, t.path == path {
            HStack(spacing: 10) {
                Button { ret.back(model: model) } label: {
                    Text("‹ до треда «\(t.title.count > 40 ? String(t.title.prefix(40)) + "…" : t.title)»")
                        .font(.z(size: 12.5)).foregroundStyle(Z.text)
                        .padding(.horizontal, 10).frame(height: 26)
                        .background(Z.raised, in: Capsule())
                        .overlay(Capsule().strokeBorder(Z.accent, lineWidth: 1.5))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut("[", modifiers: .command)
                Spacer()
                if !BaseIndex.isPrivate(path) {
                    LinkButton(title: "Показати у Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.lebase.root.appendingPathComponent(path)])
                    }.fixedSize()
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 8)
            .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
        }
    }
}

// MAIN-02k (1, 4): «ЗМІНИВ ЦЕЙ ХІД» під відповіддю агента — до 4 рядків, «ще N файлів ›» на місці.
struct ThreadFilesBlock: View {
    @EnvironmentObject var model: AppModel
    let files: ThreadRunFiles
    var live = false
    let open: (ThreadFiles.Entry) -> Void
    @StateObject private var more = Flag()

    var body: some View {
        let all = files.entries
        let shown = more.on ? all : Array(all.prefix(ThreadFiles.visibleLimit))
        VStack(alignment: .leading, spacing: 0) {
            Text((live ? "ПИШЕ ЗАРАЗ" : "ЗМІНИВ ЦЕЙ ХІД") + (all.count > ThreadFiles.visibleLimit ? " · \(all.count)" : ""))
                .font(.z(size: 10.5, weight: .bold)).tracking(0.6).foregroundStyle(Z.faint)
                .padding(EdgeInsets(top: 2, leading: 8, bottom: 4, trailing: 8))
            ForEach(shown) { e in ThreadFileRow(entry: e, sha: files.sha, open: { open(e) }) }
            if all.count > shown.count {
                LinkButton(title: "ще \(all.count - shown.count) \(Plural.uk(all.count - shown.count, "файл", "файли", "файлів")) ›") { more.on = true }
                    .fixedSize().padding(EdgeInsets(top: 4, leading: 8, bottom: 2, trailing: 8))
            }
        }
        .padding(EdgeInsets(top: 6, leading: 6, bottom: 4, trailing: 6))
        .background(Z.window, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.hairline))
        .padding(.top, 4)
    }
}

struct ThreadFileRow: View {
    @EnvironmentObject var model: AppModel
    let entry: ThreadFiles.Entry
    let sha: String?
    let open: () -> Void
    @StateObject private var hover = Flag()

    private var tint: Color {
        switch entry.change {
        case .created: return Z.green
        case .modified: return Z.blue
        case .deleted: return Z.red
        case .writing: return Z.green
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "doc").font(.z(size: 11)).foregroundStyle(tint).frame(width: 14)
            Text(entry.name).font(.z(size: 12.5, weight: .semibold))
                .strikethrough(entry.change == .deleted).foregroundStyle(entry.change == .deleted ? Z.text2 : Z.text)
                .lineLimit(1)
            if BaseIndex.isPrivate(entry.path) {
                Image(systemName: "lock").font(.z(size: 10)).foregroundStyle(Z.faint).accessibilityLabel("приватне")
            }
            Text(entry.folder).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.faint)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            Text(entry.change.label).font(.z(size: 11)).foregroundStyle(entry.change == .writing ? Z.faint : tint)
            if let a = entry.added, let r = entry.removed {
                // Клік по «+N −M» — різниця цієї версії (MAIN-06f).
                Button { showDiff() } label: {
                    (Text("+\(a)").foregroundColor(Z.green) + Text(" −\(r)").foregroundColor(Z.red)).font(.z(size: 11, design: .monospaced))
                }
                .buttonStyle(.plain).help("Показати, що змінилось")
            }
            Text("›").font(.z(size: 12)).foregroundStyle(Z.faint)
        }
        .padding(.horizontal, 8).padding(.vertical, 6)
        .background(hover.on ? Z.accent.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 8))
        .overlay { if hover.on { RoundedRectangle(cornerRadius: 8).strokeBorder(Z.accent.opacity(0.45)) } }
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .onHover { hover.on = $0 }
        .onTapGesture { entry.change == .deleted ? showDiff() : open() }
        .help(entry.change == .deleted ? "Версія до видалення — в історії" : "Відкрити в «Базі»")
    }

    /// Різниця коміту ходу для файлу; видалений — його вміст до видалення.
    private func showDiff() {
        guard let sha else {
            model.showToast(entry.change == .deleted ? "Файл видалено, а версію ще не збережено — в історії його ще немає" : "Зміни ще не збережено — різниця з’явиться після збереження")
            return
        }
        let repo = model.lebase.root, path = entry.path
        Task.detached {
            let c = Git.commit(sha: sha, repo: repo)
            await MainActor.run { if let c { FileVersionWindow.show(c, path: path) } }
        }
    }
}

// MAIN-02k (3): файл, який хід агента ще пише, відкрили в «Базі» — він може змінитись.
struct AgentWritingNote: View {
    @ObservedObject var agent: AgentRunner
    let path: String

    var body: some View {
        if agent.runs.contains(where: { $0.written.contains(path) }) {
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("агент ще працює — файл може змінитись").font(.z(size: 12)).foregroundStyle(Z.muted)
                Spacer()
            }
            .padding(.horizontal, 24).padding(.vertical, 6)
            .background(Z.yellow.opacity(0.08))
            .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
        }
    }
}
