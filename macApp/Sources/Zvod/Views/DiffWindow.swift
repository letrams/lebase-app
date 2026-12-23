import SwiftUI
import AppKit

/// Вікно з `git diff` файлу (діалог «файл змінено поза аппкою» → «Показати різницю»). Рядки +/− кольором.
@MainActor
enum DiffWindow {
    private static var window: NSWindow?

    static func show(title: String, text: String) {
        window?.close()
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 620), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        w.title = title
        w.isReleasedWhenClosed = false
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.backgroundColor = NSColor(Z.window)
        w.contentView = NSHostingView(rootView: DiffView(text: text))
        w.center()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        window = w
    }
}

struct DiffView: View {
    let text: String
    var body: some View {
        ScrollView([.vertical, .horizontal]) {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, l in
                    Text(l.isEmpty ? " " : l).font(.z(size: 12, design: .monospaced))
                        .foregroundStyle(l.hasPrefix("+") && !l.hasPrefix("+++") ? Z.green : l.hasPrefix("-") && !l.hasPrefix("---") ? Z.red : l.hasPrefix("@@") ? Z.blue : Z.text2)
                        .padding(.horizontal, 6)
                        .background(l.hasPrefix("+") && !l.hasPrefix("+++") ? Z.green.opacity(0.08) : l.hasPrefix("-") && !l.hasPrefix("---") ? Z.red.opacity(0.08) : .clear)
                }
            }
            .textSelection(.enabled)
            .padding(16)
        }
        .background(Z.window)
    }
}
