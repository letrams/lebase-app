import SwiftUI
import ZvodCore

/// Вікно перегляду md-файлу lebase: рендер markdown, відносні лінки ведуть усередині вікна, «Назад».
@MainActor
final class DocViewerState: ObservableObject {
    @Published private(set) var url: URL?
    @Published private(set) var doc: MarkdownDoc?
    @Published private(set) var error: String?
    private(set) var back: [URL] = []
    private var mtime: Date?

    var canGoBack: Bool { !back.isEmpty }

    func show(_ u: URL, pushing: Bool) {
        if pushing, let cur = url, cur != u { back.append(cur) }
        url = u
        load()
    }

    func goBack() {
        guard let prev = back.popLast() else { return }
        url = prev
        load()
    }

    /// Перечитати, якщо файл змінився (агент, зводка, редактор).
    func refreshIfChanged() {
        guard let u = url else { return }
        let m = (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date
        if m != mtime { load() }
    }

    private func load() {
        guard let u = url else { return }
        mtime = (try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate]) as? Date
        do {
            doc = MarkdownDoc.parse(try String(contentsOf: u, encoding: .utf8))
            error = nil
        } catch {
            doc = nil
            self.error = "Не вдалося прочитати: \(error.localizedDescription)"
        }
    }
}

struct DocViewerView: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var state: DocViewerState

    private var relativePath: String {
        guard let u = state.url else { return "" }
        let root = model.lebase.root.standardizedFileURL.path + "/"
        let p = u.standardizedFileURL.path
        return p.hasPrefix(root) ? String(p.dropFirst(root.count)) : p
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { state.goBack() } label: { Image(systemName: "chevron.left") }
                    .disabled(!state.canGoBack).help("Назад (⌘[)")
                    .keyboardShortcut("[", modifiers: .command)
                Text(relativePath).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.muted)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                Spacer()
                if let u = state.url {
                    LinkButton(title: "у редакторі") { LinkRouter.openInEditor(u) }
                    LinkButton(title: "у Finder") { NSWorkspace.shared.activateFileViewerSelecting([u]) }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            Divider()
            ScrollView {
                Group {
                    if let d = state.doc {
                        MarkdownView(doc: d, base: state.url?.deletingLastPathComponent())
                    } else if let e = state.error {
                        Text(e).foregroundStyle(Z.red)
                    }
                }
                .padding(EdgeInsets(top: 20, leading: 28, bottom: 28, trailing: 28))
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .id(state.url)
        }
        .frame(minWidth: 560, minHeight: 400)
        .onReceive(model.objectWillChange) { _ in DispatchQueue.main.async { state.refreshIfChanged() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in state.refreshIfChanged() }
    }
}

@MainActor
final class DocViewerController: NSObject, NSWindowDelegate {
    static let shared = DocViewerController()
    private var window: NSWindow?
    private let state = DocViewerState()

    /// Відкрити md у вікні перегляду. Якщо вікно вже відкрите — перейти з історією «Назад».
    func open(_ url: URL) {
        // Приватне — лише у «Базі» за замком (Touch ID), не в окремому вікні.
        // Шлях — після симлінків і без огляду на регістр (`BasePath`): інакше аліас бази обходив би замок.
        if let rel = BasePath.relative(url, root: AppModel.shared.lebase.root), BaseIndex.isPrivate(rel) {
            AppModel.shared.openBase(rel)
            MainWindowController.shared.show()
            return
        }
        let w = window ?? make()
        state.show(url, pushing: w.isVisible)
        w.title = url.lastPathComponent
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    private func make() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 900),
                         styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        // Поверх повноекранного головного вікна — на тому ж робочому столі, а не на іншому Space.
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.setFrameAutosaveName("ZvodDocViewer")
        if w.frame.origin == .zero { w.center() }
        w.delegate = self
        w.contentView = NSHostingView(rootView: DocViewerView(state: state).environmentObject(AppModel.shared))
        window = w
        return w
    }

    func windowWillClose(_ notification: Notification) {}
}
