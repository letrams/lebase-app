import AppKit
import SwiftUI
import ZvodCore

// ST-22b · Відкрити посилання з нотатки v2: іконка програми, «Більше не питати» для безпечних схем,
// тости Finder і «нема вікна», список довіри в Налаштування → Загальне → Приватність. Рішення — `LinkOpenPolicy` (ядро).

/// Схеми, які людина відкриває без питань (UserDefaults `LinkOpenPolicy.trustDefaultsKey`). Читається щоразу з UserDefaults —
/// «Скинути все» в налаштуваннях знімає довіру одразу; небезпечні схеми список не приймає (`LinkOpenPolicy.trusted`).
@MainActor
final class LinkTrust: ObservableObject {
    static let shared = LinkTrust()
    private let defaults = UserDefaults.standard

    var schemes: [String] { LinkOpenPolicy.trusted(defaults.stringArray(forKey: LinkOpenPolicy.trustDefaultsKey) ?? []) }
    var set: Set<String> { Set(schemes) }

    /// Лише після «Відкрити» з галочкою.
    func trust(_ scheme: String) {
        objectWillChange.send()
        defaults.set(LinkOpenPolicy.trusting(scheme, in: schemes), forKey: LinkOpenPolicy.trustDefaultsKey)
        var added = defaults.dictionary(forKey: "linkTrustAdded") as? [String: Double] ?? [:]
        added[scheme.lowercased()] = Date().timeIntervalSince1970
        defaults.set(added, forKey: "linkTrustAdded")
    }

    func forget(_ scheme: String) {
        objectWillChange.send()
        defaults.set(LinkOpenPolicy.forgetting(scheme, in: schemes), forKey: LinkOpenPolicy.trustDefaultsKey)
    }

    func forgetAll() { schemes.forEach(forget) }

    /// Коли схему додано (SET-01e «додано 12.11»); nil — до 20.11 не записували.
    func added(_ scheme: String) -> Date? {
        (defaults.dictionary(forKey: "linkTrustAdded") as? [String: Double])?[scheme.lowercased()].map(Date.init(timeIntervalSince1970:))
    }
}

/// Програма, що відкриє посилання чи файл: назва і іконка з `NSWorkspace`; nil — не знайшли.
@MainActor
enum LinkApp {
    static func handler(for url: URL) -> (name: String, icon: NSImage)? {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return nil }
        var name = FileManager.default.displayName(atPath: app.path)
        if name.hasSuffix(".app") { name.removeLast(4) }
        return (name, NSWorkspace.shared.icon(forFile: app.path))
    }

    static func name(scheme: String) -> String? {
        URL(string: "\(scheme)://").flatMap { handler(for: $0)?.name }
    }
}

/// Аркуші й тости для посилань (`LinkRouter`).
@MainActor
enum LinkConfirm {
    /// Інша схема: іконка програми, галочка «Більше не питати» — лише для безпечних, для решти — жовтий рядок.
    static func scheme(_ url: URL, scheme s: String) {
        let app = LinkApp.handler(for: url)
        let trustable = LinkOpenPolicy.canTrust(s)
        ConfirmSheet.present(title: LinkOpenPolicy.schemeTitle(s, app: app?.name), message: LinkOpenPolicy.schemeMessage(s),
                             detail: url.absoluteString, icon: app.map { .app($0.icon) } ?? .mark,
                             option: trustable ? LinkOpenPolicy.trustOption(s) : nil,
                             optionHint: trustable ? LinkOpenPolicy.trustHint : nil,
                             note: trustable ? nil : LinkOpenPolicy.alwaysAskNote, confirm: "Відкрити") { remember in
            if remember && trustable { LinkTrust.shared.trust(s) }
            NSWorkspace.shared.open(url)
        }
    }

    /// Незнайомий файл або файл поза базою: «Відкрити «<файл>» у <Програма>?», без довіри.
    static func file(_ url: URL, detail: String, insideBase: Bool) {
        let app = LinkApp.handler(for: url)
        ConfirmSheet.present(title: LinkOpenPolicy.fileTitle(url.lastPathComponent, app: app?.name),
                             message: LinkOpenPolicy.fileMessage(insideBase: insideBase), detail: detail,
                             icon: app.map { .app($0.icon) } ?? .mark, confirm: "Відкрити") { _ in NSWorkspace.shared.open(url) }
    }

    /// Папка чи файл, що запускається, — лише у Finder; для файлу — тост без дій (причина в самому тексті).
    static func reveal(_ url: URL, runnable: Bool) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
        if runnable {
            // ST-22b: системна іконка файлу 20 pt; не вдалось — SF «doc».
            let icon = FileManager.default.fileExists(atPath: url.path) ? NSWorkspace.shared.icon(forFile: url.path) : nil
            LinkNotice.show(LinkOpenPolicy.revealToast(url.lastPathComponent),
                            extra: ToastExtra(fileIcon: icon, fileIconFallback: icon == nil))
        }
    }
}

/// Тост, видимий і без головного вікна: є вікно — звичайний тост аппки, нема (клік з menu bar чи «біля камери») —
/// той самий `Toast` у плаваючій панелі вгорі екрана, що не забирає фокус.
@MainActor
enum LinkNotice {
    private static var panel: NSPanel?
    private static var hide: DispatchWorkItem?

    static func show(_ text: String, action: ToastAction? = nil, extra: ToastExtra? = nil) {
        if MainWindowController.shared.isVisible {
            AppModel.shared.showToast(text, action: action, extra: extra)
            return
        }
        close()
        let wrapped = action.map { a in ToastAction(title: a.title, shortcut: a.shortcut) { close(); a.run() } }
        let host = NSHostingView(rootView: Toast(text: text, action: wrapped, extra: extra).padding(24))
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.isFloatingPanel = true
        p.level = .statusBar
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.isReleasedWhenClosed = false
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.contentView = host
        if let screen = NSScreen.main {
            let v = screen.visibleFrame
            p.setFrameOrigin(NSPoint(x: v.midX - size.width / 2, y: v.maxY - size.height))
        }
        p.orderFrontRegardless()
        panel = p
        let w = DispatchWorkItem { close() }
        hide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + (action == nil ? 3.5 : 6), execute: w)
    }

    static func close() {
        hide?.cancel(); hide = nil
        panel?.orderOut(nil); panel = nil
    }
}

/// ST-22b · Налаштування → Загальне → Приватність → «Програми без питань»: схема чипом, програма, «Забути».
struct TrustedLinksList: View {
    @ObservedObject private var trust = LinkTrust.shared
    @StateObject private var open = Flag()

    // SET-01: чипи схем і «Керувати…» → аркуш SET-01e.
    var body: some View {
        let list = trust.schemes
        VStack(alignment: .leading, spacing: 4) {
            if list.isEmpty {
                Text(LinkOpenPolicy.trustEmpty).font(.z(size: 13)).foregroundStyle(Z.text2).padding(.top, 5)
            } else {
                HStack(spacing: 6) {
                    ForEach(list.prefix(4), id: \.self) { s in
                        Text("\(s):").font(.z(size: 11, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Z.raised, in: RoundedRectangle(cornerRadius: 5))
                    }
                    if list.count > 4 { Text("ще \(list.count - 4)").font(.z(size: 12)).foregroundStyle(Z.muted) }
                    Spacer()
                    Button("Керувати…") { open.on = true }
                }
                .padding(.top, 2)
            }
            SHint("посилання цих програм з нотаток відкриваються без підтвердження; ssh: і файли, що запускаються, — завжди з питанням")
        }
        .sheet(isPresented: $open.on) { TrustedAppsSheet { open.on = false } }
    }
}

// SET-01e
/// «Програми без питань → Керувати…»: схема → програма, коли додано, «Забути»; «Забути всі».
struct TrustedAppsSheet: View {
    @ObservedObject private var trust = LinkTrust.shared
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Програми без питань").font(.z(size: 16, weight: .bold))
            Text("Посилання цих програм з нотаток і тредів відкриваються одразу.").font(.z(size: 12)).foregroundStyle(Z.muted)
            VStack(spacing: 0) {
                ForEach(trust.schemes, id: \.self) { s in
                    HStack(spacing: 10) {
                        Text("\(s):").font(.z(size: 12, design: .monospaced)).padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Z.raised, in: RoundedRectangle(cornerRadius: 5))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("→ " + (LinkApp.name(scheme: s) ?? "програма не знайдена")).font(.z(size: 13))
                            if let d = trust.added(s) { Text("додано \(DateFormats.ddMM.string(from: d))").font(.z(size: 11)).foregroundStyle(Z.faint) }
                        }
                        Spacer()
                        LinkButton(title: "Забути") { trust.forget(s) }.fixedSize()
                    }
                    .padding(.vertical, 8)
                    .overlay(alignment: .bottom) { Rectangle().fill(Z.hairline).frame(height: 1) }
                }
                if trust.schemes.isEmpty { Text(LinkOpenPolicy.trustEmpty).font(.z(size: 13)).foregroundStyle(Z.muted).padding(.vertical, 8) }
            }
            (Text("Завжди з питанням: ").fontWeight(.semibold) + Text("ssh:, file:, terminal і файли, що запускаються (.command, .sh, .app) — їх сюди додати не можна."))
                .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            Text("Програма потрапляє сюди, коли у вікні «Відкрити посилання?» ставиш «Більше не питати». Вручну не додається.")
                .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Забути всі") { trust.forgetAll() }.disabled(trust.schemes.isEmpty)
                Spacer()
                Button("Готово", action: close).buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 460)
    }
}

/// «Контакт для відповідей» (SET-01): запамʼятований з вікна відгуку (FB-01c) нік чи пошта; «Забути».
struct ReplyContactRow: View {
    @StateObject private var tick = Flag()
    var body: some View {
        let c = UserDefaults.standard.string(forKey: "feedbackContact") ?? ""
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Text(c.isEmpty ? "—" : c).font(.z(size: 13)).foregroundStyle(c.isEmpty ? Z.faint : Z.text).padding(.top, 4)
                Spacer()
                if !c.isEmpty { LinkButton(title: "Забути") { UserDefaults.standard.removeObject(forKey: "feedbackContact"); tick.on.toggle() }.fixedSize() }
            }
            SHint(c.isEmpty ? "порожньо — відгуки анонімні" : "запамʼятав з вікна відгуку")
        }
        .id(tick.on)
    }
}

/// Роль одним полем (SET-01): чипи «Тімлід ×», «+ роль» — підказки з типових ролей або свій текст. Зберігається через «, ».
struct RoleChipsField: View {
    @Binding var role: String
    let save: () -> Void
    @StateObject private var adding = Flag()
    @StateObject private var draft = TextBox()

    private var items: [String] { role.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }

    var body: some View {
        FlowRow {
            ForEach(items, id: \.self) { r in
                HStack(spacing: 6) {
                    Text(r).font(.z(size: 12))
                    Button { set(items.filter { $0 != r }) } label: { Text("×").font(.z(size: 12)).foregroundStyle(Z.muted) }
                        .buttonStyle(.plain).accessibilityLabel("Прибрати роль \(r)")
                }
                .padding(.horizontal, 10).frame(height: 26).background(Z.raised, in: Capsule())
            }
            if adding.on {
                TextField("своя роль", text: $draft.text).textFieldStyle(ZFieldStyle()).frame(width: 140)
                    .onSubmit { add(draft.text) }
            }
            Menu {
                ForEach(OnboardingView.roles.filter { !items.contains($0) }, id: \.self) { r in Button(r) { add(r) } }
                Divider()
                Button("Своя…") { adding.on = true }
            } label: { Text("+ роль").font(.z(size: 12)).foregroundStyle(Z.accentText) }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
        }
    }

    private func add(_ r: String) {
        let t = r.trimmingCharacters(in: .whitespaces)
        adding.on = false; draft.text = ""
        guard !t.isEmpty, !items.contains(t) else { return }
        set(items + [t])
    }
    private func set(_ list: [String]) { role = list.joined(separator: ", "); save() }
}

/// Маленький стан поля для view без `@State` (SDK: `@State` — макрос без плагіна в CLT).
@MainActor
final class TextBox: ObservableObject { @Published var text = "" }
