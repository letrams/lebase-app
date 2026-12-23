import AppKit
import SwiftUI

/// Виділив текст мишею (протягнув або подвійний/потрійний клік) — він одразу в буфері, як у терміналі.
/// Працює на `.textSelection(.enabled)`: після відпускання кнопки шлемо `copy:` першому респондеру
/// і дивимось, чи змінився буфер. Поле вводу не чіпаємо — там виділяють, щоб редагувати.
@MainActor
final class CopyOnSelectMonitor: ObservableObject {
    private var monitor: Any?
    private var dragged = false
    weak var hostView: NSView?
    var onCopied: (() -> Void)?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] e in
            MainActor.assumeIsolated { self?.handle(e) }
            return e
        }
    }

    func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
    }

    private func handle(_ e: NSEvent) {
        switch e.type {
        case .leftMouseDown: dragged = false
        case .leftMouseDragged: dragged = true
        case .leftMouseUp:
            guard dragged || e.clickCount >= 2, let host = hostView, e.window === host.window else { return }
            let p = host.convert(e.locationInWindow, from: nil)
            guard host.bounds.contains(p) else { return }
            // Після mouseUp виділення ще оновлюється — копіюємо на наступному циклі.
            DispatchQueue.main.async { [weak self] in self?.copySelection(in: host.window) }
        default: break
        }
    }

    private func copySelection(in window: NSWindow?) {
        guard let window else { return }
        if let tv = window.firstResponder as? NSTextView, tv.isEditable { return }
        let before = NSPasteboard.general.changeCount
        NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
        if NSPasteboard.general.changeCount != before { onCopied?() }
    }
}

/// NSView-якір, щоб знати межі області в координатах вікна.
private struct HostViewReader: NSViewRepresentable {
    let monitor: CopyOnSelectMonitor
    func makeNSView(context: Context) -> NSView {
        let v = PassthroughView()
        monitor.hostView = v
        return v
    }
    func updateNSView(_ nsView: NSView, context: Context) { monitor.hostView = nsView }

    final class PassthroughView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

struct CopyOnSelect: ViewModifier {
    var onCopied: () -> Void
    @StateObject private var monitor = CopyOnSelectMonitor()

    func body(content: Content) -> some View {
        content
            .background(HostViewReader(monitor: monitor))
            .onAppear { monitor.onCopied = onCopied; monitor.start() }
            .onDisappear { monitor.stop() }
    }
}

extension View {
    func copyOnSelect(_ onCopied: @escaping () -> Void = {}) -> some View { modifier(CopyOnSelect(onCopied: onCopied)) }
}
