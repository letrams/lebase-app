import AppKit
import SwiftUI
import WebKit
import ZvodCore

/// MOD-07c: підсвітка змін у «Було / Стане». Обидві версії панелі рендеряться поза екраном (той самий `ModuleWebView`,
/// лише читання), з кожної — відбиток (`ModuleDiff.collectJS`), порівняння — `ModuleDiff.compare` (ядро); позначки
/// накладаються на видиму панель (`markJS`), «‹ 1 з N ›» у смузі превʼю — `focusJS`.
@MainActor
final class ModuleDiffController: ObservableObject {
    static let shared = ModuleDiffController()

    struct State: Equatable {
        let key: String
        var result: ModuleDiff.Result
        var index = 0
        /// Відбиток «Стане» — для переходу з рядка картки агента (MOD-07c).
        var newBlocks: [ModuleDiff.Block] = []
    }
    @Published private(set) var states: [String: State] = [:]

    private final class WeakWeb { weak var web: WKWebView?; var old = false; init(_ w: WKWebView, old: Bool) { web = w; self.old = old } }
    private var visible: [String: WeakWeb] = [:]
    private var computing: Set<String> = []

    /// Порахувати зміни для непробуваної пропозиції (раз на версію пропозиції).
    func ensure(_ m: ModuleManifest, proposal: ModuleProposal, model: AppModel) {
        let key = proposal.moduleFolder.path + "#\(proposal.toVersion)"
        guard states[m.id]?.key != key, !computing.contains(m.id) else { return }
        guard let d = try? Data(contentsOf: proposal.moduleFolder.appendingPathComponent("manifest.json")),
              let newManifest = try? JSONDecoder().decode(ModuleManifest.self, from: d) else { return }
        let base = model.moduleSource(m)
        computing.insert(m.id)
        Task { @MainActor in
            defer { self.computing.remove(m.id) }
            async let o = Self.fingerprint(base.manifest, folder: base.folder)
            async let n = Self.fingerprint(newManifest, folder: proposal.moduleFolder)
            let (old, new) = await (o, n)
            guard !old.isEmpty || !new.isEmpty else { return }
            self.states[m.id] = State(key: key, result: ModuleDiff.compare(old: old, new: new), newBlocks: new)
            self.apply(m.id)
        }
    }

    func forget(_ id: String) { states[id] = nil; visible[id] = nil }

    /// Видима панель превʼю («Стане» чи «Було») — накласти позначки, коли сторінка домалюється.
    func attach(_ web: WKWebView, moduleId: String, old: Bool) {
        visible[moduleId] = WeakWeb(web, old: old)
        for delay in [0.4, 1.2, 2.5] {   // модулі домальовують вміст з readFile асинхронно
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.apply(moduleId) }
        }
    }

    func count(_ id: String, old: Bool) -> Int { states[id].map { old ? $0.result.old.count : $0.result.new.count } ?? 0 }

    /// ‹ › / ⌥↑ ⌥↓ — до попередньої / наступної ділянки «Стане».
    func step(_ id: String, _ delta: Int) {
        guard var s = states[id], !s.result.new.isEmpty else { return }
        s.index = (s.index + delta + s.result.new.count) % s.result.new.count
        states[id] = s
        visible[id]?.web?.evaluateJavaScript(ModuleDiff.focusJS(index: s.index))
    }

    /// MOD-07c: клік по рядку картки агента — до своєї ділянки «Стане» (за словами рядка). Чи знайшли.
    @discardableResult
    func focus(_ id: String, line: String) -> Bool {
        guard var s = states[id], let i = ModuleDiff.bestMark(for: line, marks: s.result.new, blocks: s.newBlocks) else { return false }
        s.index = i
        states[id] = s
        visible[id]?.web?.evaluateJavaScript(ModuleDiff.focusJS(index: i))
        return true
    }

    /// Перевірка: знімок видимої панелі превʼю з позначками (`lebase://debug/snapshot?view=module-diff&id=…`).
    func debugSnapshot(_ id: String, to out: URL) {
        guard let web = visible[id]?.web else { return }
        web.takeSnapshot(with: nil) { img, _ in
            guard let img, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return }
            try? rep.representation(using: .png, properties: [:])?.write(to: out)
        }
    }

    private func apply(_ id: String) {
        guard let s = states[id], let v = visible[id], let web = v.web else { return }
        web.evaluateJavaScript(ModuleDiff.markJS(marksJSON: ModuleDiff.json(v.old ? s.result.old : s.result.new)))
    }

    /// Відбиток версії панелі: рендер у прихованому вікні, чекаємо завантаження і домальовування, знімаємо `collectJS`.
    private static func fingerprint(_ m: ModuleManifest, folder: URL) async -> [ModuleDiff.Block] {
        final class Box { var web: WKWebView? }
        let box = Box()
        let w = NSWindow(contentRect: NSRect(x: -20000, y: -20000, width: 900, height: 1400), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.alphaValue = 0
        w.ignoresMouseEvents = true
        w.contentView = NSHostingView(rootView: ModuleWebView(manifest: m, file: m.panel ?? "panel.html", lebase: AppModel.shared.lebase.root,
                                                              folder: folder, readOnly: true, onWeb: { box.web = $0 })
            .environmentObject(AppModel.shared)
            .frame(width: 900, height: 1400))
        w.orderBack(nil)
        defer { w.contentView = nil; w.close() }
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if let web = box.web, !web.isLoading, web.url != nil { break }
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
        try? await Task.sleep(nanoseconds: 1_200_000_000)   // домальовування з даних
        guard let web = box.web, let json = try? await web.evaluateJavaScript(ModuleDiff.collectJS) as? String else { return [] }
        return ModuleDiff.parse(json)
    }
}
