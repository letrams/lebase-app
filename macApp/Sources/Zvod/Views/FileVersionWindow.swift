import SwiftUI
import AppKit
import ZvodCore

/// MAIN-06f (21.11): вікно різниці однієї версії файлу з «Зміни» в «Базі» — шапка «файл · хто · що · коли · +N −M»,
/// рядки цілком (−/+ кольором, контекст приглушено), унизу «Уся історія файлу» і «Відкотити версію…». Слово — «версія», не «коміт».
@MainActor
enum FileVersionWindow {
    private static var window: NSWindow?

    /// `confirmRevert` — «⋯ → Відкотити версію…»: вікно різниці відкривається одразу з підтвердженням відкату.
    static func show(_ c: GitCommit, path: String, confirmRevert: Bool = false) {
        let repo = AppModel.shared.lebase.root
        Task.detached {
            let out = (try? Shell.run(["git", "show", "--format=", c.sha, "--", path], cwd: repo))?.stdout ?? ""
            let d = FileVersionDiff.parse(out)
            await MainActor.run { open(c, path: path, diff: d, confirm: confirmRevert) }
        }
    }

    private static func open(_ c: GitCommit, path: String, diff: (lines: [FileVersionDiff.Line], added: Int, removed: Int), confirm: Bool) {
        window?.close()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 520), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = (path as NSString).lastPathComponent
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.backgroundColor = NSColor(Z.window)
        w.contentView = NSHostingView(rootView: FileVersionView(commit: c, path: path, lines: diff.lines, added: diff.added, removed: diff.removed,
                                                                confirmAtStart: confirm, close: { window?.close() }).environmentObject(AppModel.shared))
        w.center()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        window = w
    }
}

@MainActor
final class FileVersionState: ObservableObject { @Published var confirm = false }

struct FileVersionView: View {
    @EnvironmentObject var model: AppModel
    let commit: GitCommit
    let path: String
    let lines: [FileVersionDiff.Line]
    let added: Int
    let removed: Int
    var confirmAtStart = false
    let close: () -> Void
    @StateObject private var st = FileVersionState()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text((path as NSString).lastPathComponent).font(.z(size: 14, weight: .bold))
                Text("\(BaseAside.originLabel(commit.origin)) · \(commit.subject) · \(FileVersionView.when(commit.date))")
                    .font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                Spacer()
                Text("+\(added) −\(removed)").font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.faint)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            Rectangle().fill(Z.hairline).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if lines.isEmpty { Text("У цій версії файл не змінювався.").font(.z(size: 13)).foregroundStyle(Z.muted).padding(14) }
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                        HStack(alignment: .top, spacing: 10) {
                            Text(l.kind == .added ? "+" : l.kind == .removed ? "-" : " ")
                                .foregroundStyle(l.kind == .added ? Z.green : l.kind == .removed ? Z.red : Z.faint).frame(width: 10)
                            Text(l.text.isEmpty ? " " : l.text).foregroundStyle(l.kind == .context || l.kind == .gap ? Z.muted : Z.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .font(.z(size: 12, design: .monospaced))
                        .padding(.horizontal, 10).padding(.vertical, 2)
                        .background(l.kind == .added ? Z.green.opacity(0.10) : l.kind == .removed ? Z.red.opacity(0.10) : .clear)
                    }
                }
                .padding(.vertical, 8)
                .textSelection(.enabled)
            }
            Rectangle().fill(Z.hairline).frame(height: 1)
            HStack(spacing: 8) {
                Text("лише цей файл у цій версії · ⌘C — копіювати").font(.z(size: 11)).foregroundStyle(Z.faint)
                Spacer()
                Button("Уся історія файлу") { HistoryController.show() }.buttonStyle(PillButtonStyle())
                Button("Відкотити версію…") { st.confirm = true }.buttonStyle(PillButtonStyle())
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
        }
        .background(Z.window)
        .onAppear { if confirmAtStart { st.confirm = true } }
        .sheet(isPresented: $st.confirm) {
            FileRevertConfirm(commit: commit, path: path) { st.confirm = false } done: { st.confirm = false; close() }
        }
    }

    static func when(_ d: Date) -> String {
        Calendar.local.isDateInToday(d) ? "сьогодні " + DateFormats.HHmm.string(from: d) : DateFormats.ddMM.string(from: d) + " " + DateFormats.HHmm.string(from: d)
    }
}

/// MAIN-06f / ST-22: «Відкотити tasks.md до версії перед 14:03?» — відкат одного файлу новою версією; тост «Відкочено · Скасувати».
struct FileRevertConfirm: View {
    let commit: GitCommit
    let path: String
    let cancel: () -> Void
    let done: () -> Void

    var body: some View {
        let name = (path as NSString).lastPathComponent
        ConfirmDialog(title: "Відкотити \(name) до версії перед \(DateFormats.HHmm.string(from: commit.date))?",
                      message: "Зміна \(commit.origin == .agent ? "агента " : commit.origin == .schedule ? "Збору " : "")«\(commit.subject)» зникне з файлу. В історії лишиться і її, і цей відкат — можна повернути.",
                      confirm: "Відкотити", danger: false, cancel: cancel) { _ in
            AppModel.shared.revertFile(commit, path: path)
            done()
        }
    }
}
