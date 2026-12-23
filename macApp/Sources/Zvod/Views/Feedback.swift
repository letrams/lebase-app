import SwiftUI
import AppKit
import ZvodCore

@MainActor
final class FeedbackState: ObservableObject {
    @Published var text = ""
    /// «Як відповісти» (FB-01, 19.11): необовʼязкове; памʼятається на цьому Mac (UserDefaults `feedbackContact`).
    @Published var contact = UserDefaults.standard.string(forKey: "feedbackContact") ?? ""
    @Published var kind: FeedbackKind = .idea
    @Published var withDiagnostics = true
    @Published var diag: FeedbackDiagnostics
    /// Знімок вікна аппки (не всього екрана); nil — прибрали або не знімали (відкрита приватна зона).
    @Published var shot: NSImage?
    @Published var shotTitle = ""
    /// Замазані прямокутники в частках розміру знімка (0…1); вшиваються в PNG перед збереженням.
    @Published var rects: [CGRect] = []
    @Published var redacting = false
    @Published var dragRect: CGRect?
    /// Знімок не прикріплено, бо відкрита приватна зона (рішення 08.11).
    @Published var privateSkipped = false
    /// FB-01b: підпис під мініатюрою — «Скріншот поточного вікна», «Lebase — Хвости», «область екрана», «весь екран».
    @Published var shotCaption = "Скріншот поточного вікна"
    /// FB-01b: хотіли зняти чуже вікно / область / екран, а дозволу «Запис екрана» немає.
    @Published var needsPermission = false
    /// Після «Відкрити налаштування»: macOS вмикає дозвіл лише після перезапуску — «Перезапустити зараз».
    @Published var sentToSettings = false

    init(diag: FeedbackDiagnostics) { self.diag = diag }

    var diagnosticsText: String {
        diag.text(home: NSHomeDirectory(), lebase: AppModel.shared.lebase.root.path, privatePaths: BaseIndex.privatePaths)
    }
}

/// FB-01 «Відгук про Lebase» (⌘⇧/, menu bar, низ Налаштувань, «Надіслати розробнику» на помилках): аркуш поверх вікна,
/// з якого відкрито. Доставка — бекенд Lebase через чергу `DevSender` (офлайн — дочекається мережі); у збірці без бекенду —
/// нова issue в репо аппки в браузері, скріншот — у «Завантаження».
@MainActor
enum FeedbackWindow {
    private static var sheet: NSWindow?
    static let repo = "letrams/lebase-app"

    /// `screenshot: false` — відкрито посиланням ззовні (`lebase://feedback`): знімок вікна людина додає сама, щоб чужий
    /// лінк з готовим текстом не ловив на «Надіслати» з уже знятим екраном.
    static func show(prefill: String = "", kind: FeedbackKind? = nil, screenshot: Bool = true) {
        if let s = sheet, let parent = s.sheetParent { parent.endSheet(s) }
        sheet = nil
        guard let host = hostWindow() else { return }
        Tour.did("feedback")
        let st = FeedbackState(diag: diagnostics())
        st.text = prefill
        st.kind = kind ?? (prefill.isEmpty ? .idea : .bug)
        if PrivateZone.shared.isUnlocked { st.privateSkipped = true }
        else if screenshot { st.shot = capture(host); st.shotTitle = host.title; st.shotCaption = "Скріншот поточного вікна" }
        loadClaudeVersion(into: st)

        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        w.title = "Відгук про Lebase"   // для scripts/shot.sh і debug/snapshot?view=key
        w.isReleasedWhenClosed = false
        let view = FeedbackView(st: st) { close() }.environmentObject(AppModel.shared)
        let hosting = NSHostingController(rootView: view)
        hosting.sizingOptions = [.preferredContentSize]
        w.contentViewController = hosting
        sheet = w
        NSApp.activate(ignoringOtherApps: true)
        host.makeKeyAndOrderFront(nil)
        host.beginSheet(w)
    }

    static func close() {
        if let s = sheet, let parent = s.sheetParent { parent.endSheet(s) }
        sheet?.orderOut(nil)
        sheet = nil
    }

    /// Вікно, поверх якого відкривається аркуш: ключове вікно аппки (головне, Налаштування, перегляд…), інакше — головне.
    private static func hostWindow() -> NSWindow? {
        if let k = NSApp.keyWindow, isCandidate(k) { return k }
        MainWindowController.shared.show()
        return NSApp.windows.first { $0.frameAutosaveName == "ZvodMain" } ?? NSApp.windows.first(where: isCandidate)
    }

    private static func isCandidate(_ w: NSWindow) -> Bool {
        w.isVisible && !(w is NSPanel) && w.styleMask.contains(.titled) && w.sheetParent == nil && w !== sheet && w.contentView != nil
    }

    /// «Інше вікно…»: видимі вікна аппки, крім самого аркуша.
    static func otherWindows() -> [NSWindow] { NSApp.windows.filter(isCandidate) }

    /// FB-01b: вікна інших аппок на екрані («Safari — PR #287»), згори вниз; відбір — `ScreenWindow.list` у ядрі.
    /// Без дозволу «Запис екрана» назв чужих вікон macOS не віддає — лише назва аппки.
    static func screenWindows() -> [ScreenWindow] {
        let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return ScreenWindow.list(info, ownPID: ProcessInfo.processInfo.processIdentifier)
    }

    /// Знімати поза аппкою можна лише з дозволом «Запис екрана». Немає — стан FB-01b («Відкрити налаштування»);
    /// перший запит показує і системне питання (і додає Lebase у список дозволів).
    private static func screenAccess(_ st: FeedbackState) -> Bool {
        if CGPreflightScreenCaptureAccess() { st.needsPermission = false; return true }
        _ = CGRequestScreenCaptureAccess()
        st.needsPermission = true
        return false
    }

    /// «Відкрити налаштування»: Системні параметри → Приватність і безпека → Запис екрана.
    static func openScreenRecordingSettings(_ st: FeedbackState) {
        if let u = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(u) }
        st.sentToSettings = true
    }

    /// «Перезапустити зараз»: дозвіл «Запис екрана» діє лише з нового процесу. Новий запуск — через `open` після виходу
    /// (`applicationShouldTerminate` спитає, якщо агент працює).
    static func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"",
                       Bundle.main.bundlePath]
        try? p.run()
        close()
        NSApp.terminate(nil)
    }

    /// FB-01b: знімок вікна іншої аппки — `screencapture -l <id>` (без тіні). Без дозволу — стан «потрібен дозвіл».
    static func captureWindow(_ w: ScreenWindow, into st: FeedbackState) {
        guard screenAccess(st) else { return }
        runCapture(["-x", "-o", "-l", String(w.id)], hideSheet: false, caption: w.label, into: st)
    }

    /// Знімок лише вікна аппки — вмістом власного view (як `DebugSnapshot`), без дозволу на запис екрана.
    static func capture(_ w: NSWindow) -> NSImage? {
        guard let v = w.contentView, v.bounds.width > 0, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return nil }
        v.cacheDisplay(in: v.bounds, to: rep)
        let img = NSImage(size: v.bounds.size)
        img.addRepresentation(rep)
        return img
    }

    /// Знімок поза аппкою системним `screencapture`: `-i` — вибрати область мишею (Пробіл — вікно, Esc — скасувати),
    /// інакше — весь головний екран. Потрібен дозвіл «Запис екрана» — без нього macOS спершу спитає.
    /// Скасовано — знімок лишається як був. Файл — тимчасовий, після читання видаляється.
    static func captureScreen(interactive: Bool, into st: FeedbackState) {
        guard screenAccess(st) else { return }
        runCapture(interactive ? ["-i", "-x"] : ["-x", "-m"], hideSheet: true, caption: interactive ? "область екрана" : "весь екран", into: st)
    }

    private static func runCapture(_ args: [String], hideSheet: Bool, caption: String, into st: FeedbackState) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lebase-feedback-\(UUID().uuidString).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = args + [url.path]
        p.terminationHandler = { _ in
            DispatchQueue.main.async {
                defer { try? FileManager.default.removeItem(at: url) }
                guard let data = try? Data(contentsOf: url), let img = NSImage(data: data) else { return }
                st.shot = img; st.shotTitle = caption; st.shotCaption = caption; st.rects = []; st.privateSkipped = false
            }
        }
        // Аркуш відгуку не заважає вибирати: ховаємо вікно на час знімка, після — назад. Вікно за id (`-l`)
        // знімається й під перекриттям — ховати не треба.
        let host = hideSheet ? sheet?.sheetParent : nil
        host?.orderOut(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            do { try p.run() } catch { host?.makeKeyAndOrderFront(nil); return }
            DispatchQueue.global().async {
                p.waitUntilExit()
                DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true); host?.makeKeyAndOrderFront(nil) }
            }
        }
    }

    static func retake(_ w: NSWindow, into st: FeedbackState) {
        st.shot = capture(w); st.shotTitle = w.title; st.rects = []; st.privateSkipped = false
        st.shotCaption = w === sheet?.sheetParent ? "Скріншот поточного вікна" : ownLabel(w)
    }

    static func ownLabel(_ w: NSWindow) -> String { w.title.isEmpty || w.title == "Lebase" ? "Lebase" : "Lebase — \(w.title)" }

    /// Технічні дані без вмісту бази (`FeedbackDiagnostics` у ядрі); версію Claude Code дописує `loadClaudeVersion`.
    static func diagnostics() -> FeedbackDiagnostics {
        let m = AppModel.shared
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
        return FeedbackDiagnostics(
            appVersion: SplashController.currentVersion, build: build,
            macOS: "\(os.majorVersion).\(os.minorVersion)" + (os.patchVersion > 0 ? ".\(os.patchVersion)" : ""),
            macModel: sysctl("hw.model"), chip: sysctl("machdep.cpu.brand_string"),
            claudeCode: m.agent.claudePath == nil ? nil : "…",
            modules: m.enabledModules.map { .init(id: $0.id, version: $0.version) },
            nav: m.navStyle.rawValue, lastError: lastError())
    }

    /// Остання помилка: поточна картка помилки, помилка агента або останній упалий запуск — що пізніше.
    private static func lastError() -> FeedbackDiagnostics.LastError? {
        let m = AppModel.shared
        var c: [FeedbackDiagnostics.LastError] = []
        if let e = m.error { c.append(.init(source: e.title, text: e.message, date: Date())) }
        if let e = m.agent.lastError { c.append(.init(source: "Агент", text: e, date: Date())) }
        if let r = m.agent.history.first(where: { $0.status == .error }) {
            c.append(.init(source: r.label, text: r.resultText ?? "запуск упав", date: r.endedAt ?? r.startedAt))
        }
        return c.max { $0.date < $1.date }
    }

    private static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }

    private static func loadClaudeVersion(into st: FeedbackState) {
        guard let path = AppModel.shared.agent.claudePath else { return }
        Task.detached {
            let r = try? Shell.run([path.path, "--version"])
            let v = r.flatMap { $0.ok ? $0.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : nil }?
                .replacingOccurrences(of: " (Claude Code)", with: "")
            await MainActor.run { st.diag.claudeCode = v?.isEmpty == false ? v : nil }
        }
    }

    /// «Надіслати» (FB-01a): з бекендом (`DevSender`) — відгук зі скріншотом у чергу і на сервер, тост «Надіслано, дякую»
    /// або «відправлю, коли буде мережа». Збірка без бекенду (dev з репо) — як раніше: issue в браузері, PNG у «Завантаження».
    static func send(_ st: FeedbackState, source: String = "window") {
        let text = st.text
        let diag = st.withDiagnostics ? st.diagnosticsText : nil
        if DevSender.shared.configured {
            let png = st.shot.flatMap { pngData($0, rects: st.rects) }
            let contact = FeedbackPayload.contact(st.contact)
            UserDefaults.standard.set(contact, forKey: "feedbackContact")
            DevSender.shared.sendFeedback(kind: st.kind, text: text, source: source, diagnostics: diag, contact: contact,
                                          png: png, redacted: st.rects.count)
            return
        }
        var shotURL: URL?
        if let img = st.shot, let data = pngData(img, rects: st.rects) { shotURL = saveToDownloads(data) }
        let body = FeedbackIssue.body(kind: st.kind, text: text, diagnostics: diag, screenshot: shotURL == nil ? nil : st.rects.count)
        var c = URLComponents(string: "https://github.com/\(repo)/issues/new")!
        c.queryItems = [URLQueryItem(name: "title", value: FeedbackIssue.title(kind: st.kind, text: text)), URLQueryItem(name: "body", value: body)]
        if let u = c.url { NSWorkspace.shared.open(u) }
        // FB-01a: файл показує «Показати» в тості — Finder не перекриває щойно відкриту issue.
        if let shotURL {
            AppModel.shared.showToast("Відкрив issue на GitHub, надішли його там. Скріншот — у «Завантаженнях»: перетягни його в issue",
                                      action: ToastAction(title: "Показати", shortcut: nil) {
                NSWorkspace.shared.activateFileViewerSelecting([shotURL])
            })
        }
    }

    private static func saveToDownloads(_ data: Data) -> URL? {
        let dir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.temporaryDirectory
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd-HHmmss"
        let url = dir.appendingPathComponent("Lebase-відгук-\(f.string(from: Date())).png")
        do { try data.write(to: url); return url } catch { return nil }
    }

    /// PNG з вшитими прямокутниками: замазане не потрапляє у файл. Більше 5 МБ (бекенд приймає до 6) — зменшується вдвічі.
    static func pngData(_ img: NSImage, rects: [CGRect], scale: CGFloat = 1) -> Data? {
        guard let src = img.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let w = Int(CGFloat(src.width) * scale), h = Int(CGFloat(src.height) * scale)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.draw(src, in: CGRect(x: 0, y: 0, width: w, height: h))
        ctx.setFillColor(CGColor(red: 0.16, green: 0.17, blue: 0.2, alpha: 1))
        for r in rects {
            // Частки від верхнього лівого кута → координати CG від нижнього.
            ctx.fill(CGRect(x: r.minX * CGFloat(w), y: (1 - r.maxY) * CGFloat(h), width: r.width * CGFloat(w), height: r.height * CGFloat(h)))
        }
        guard let out = ctx.makeImage(), let data = NSBitmapImageRep(cgImage: out).representation(using: .png, properties: [:]) else { return nil }
        if data.count > 5_000_000, scale > 0.2 { return pngData(img, rects: rects, scale: scale / 2) }
        return data
    }
}

// FB-01
struct FeedbackView: View {
    @ObservedObject var st: FeedbackState
    let close: () -> Void

    private var empty: Bool { st.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            editor
            screenshot
            if st.withDiagnostics {
                Text(st.diagnosticsText)
                    .font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.muted).lineSpacing(3)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                    .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Z.window, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.hairline))
            }
            agentHint
            contactRow
            HStack(spacing: 8) {
                Text("⌘⇧/ · menu bar · Налаштування").font(.z(size: 11)).foregroundStyle(Z.faint)
                Spacer()
                Button("Скасувати", action: close).keyboardShortcut(.cancelAction)
                Button("Надіслати") { FeedbackWindow.send(st); close() }
                    .buttonStyle(PillButtonStyle(primary: true)).disabled(empty)
                    .keyboardShortcut(.return, modifiers: .command)
                    // 24.11: з бекендом відгук іде розробнику одразу; issue — лише в збірці без адреси бекенду.
                    .help(DevSender.shared.configured ? "Надішле розробнику — те, що видно вище, і нічого більше"
                                                      : "Відкриє нову issue в репо аппки — перевіриш і надішлеш сам")
            }
        }
        .padding(EdgeInsets(top: 20, leading: 22, bottom: 20, trailing: 22))
        .frame(width: 620)
        .background(Z.sidebar)
        .foregroundStyle(Z.text)
        .buttonStyle(PillButtonStyle())
    }

    private var header: some View {
        HStack(spacing: 12) {
            LebaseMark(size: 22)
                .frame(width: 36, height: 36)
                .background(LinearGradient(colors: [Z.raised, Z.window], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text("Відгук про Lebase").font(.z(size: 16, weight: .bold))
                Text("прийде розробнику").font(.z(size: 12)).foregroundStyle(Z.muted)
            }
            Spacer()
            SSegmented(options: FeedbackKind.allCases.map { ($0, $0.title) }, selection: $st.kind)
        }
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            if st.text.isEmpty {
                Text(st.kind.placeholder).font(.z(size: 14)).foregroundStyle(Z.faint)
                    .padding(.horizontal, 14).padding(.vertical, 12).allowsHitTesting(false)
            }
            TextEditor(text: $st.text).font(.z(size: 14)).scrollContentBackground(.hidden)
                .padding(.horizontal, 9).padding(.vertical, 8)
        }
        .frame(height: 104)
        .background(Z.raised, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.accent.opacity(0.45)))
    }

    // FB-01c «Як відповісти»: під скріншотом, перед кнопками; необовʼязкове — без нього відгук анонімний.
    // Підпис під полем: «без цього — анонімно» / «запамʼятав на цьому Mac» / жовте «не схоже на пошту чи @нік» (надіслати можна).
    private var contactRow: some View {
        let kind = FeedbackPayload.contactKind(st.contact)
        let hint: String = switch kind {
        case .none: "без цього — анонімно"
        case .other: "не схоже на пошту чи @нік"
        case .telegram, .email: "запамʼятав на цьому Mac"
        }
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Text("Як відповісти").font(.z(size: 12)).foregroundStyle(Z.text2).frame(width: 104, alignment: .leading)
                TextField("", text: $st.contact, prompt: Text("@telegram або пошта · не обовʼязково"))
                    .textFieldStyle(ZFieldStyle(border: kind == .other ? Z.yellow.opacity(0.6) : nil, font: .z(size: 12)))
                    .accessibilityLabel("Як відповісти")
            }
            Text(hint).font(.z(size: 11)).foregroundStyle(kind == .other ? Z.yellow : Z.faint)
                .padding(.leading, 114)
        }
    }

    // FB-01 / FB-01a. Скріншот: мініатюра з лічильником «замазано N»; у режимі «Замазати» — знімок на всю ширину аркуша,
    // прямокутники мишею, під ним підказка, «Повернути» (останній прямокутник) і «Готово».
    @ViewBuilder private var screenshot: some View {
        if st.redacting, let img = st.shot {
            VStack(alignment: .leading, spacing: 10) {
                ShotCanvas(st: st, image: img, editable: true)
                    .frame(maxWidth: .infinity).frame(height: min(340, 576 * img.size.height / max(img.size.width, 1)))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.line))
                HStack(spacing: 8) {
                    Text("Виділи прямокутником, що сховати").font(.z(size: 12)).foregroundStyle(Z.muted)
                    Spacer()
                    Button("Повернути") { _ = st.rects.popLast() }.disabled(st.rects.isEmpty)
                    Button("Готово") { st.redacting = false }.buttonStyle(PillButtonStyle(primary: true))
                }
            }
        } else {
            HStack(alignment: .top, spacing: 16) {
                Group {
                    if let img = st.shot { ShotCanvas(st: st, image: img, editable: false) }
                    else {
                        // FB-01a «Без скріншота»: лишається тільки «Інше вікно…».
                        HStack(spacing: 6) {
                            if st.privateSkipped { Image(systemName: "lock").font(.z(size: 12)).foregroundStyle(Z.faint) }
                            Text(st.privateSkipped ? "не знято: відкрита приватна зона" : "без скріншота")
                                .font(.z(size: 12)).foregroundStyle(Z.muted).multilineTextAlignment(.center)
                        }
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Z.window)
                    }
                }
                .frame(width: 210, height: 130)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.line))
                VStack(alignment: .leading, spacing: 10) {
                    if st.shot != nil { Text(st.shotCaption).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1).truncationMode(.middle) }
                    // FB-01b: Замазати / Прибрати / Інше вікно…
                    HStack(spacing: 6) {
                        if st.shot != nil { Button("Замазати") { st.redacting = true } }
                        if st.shot != nil { Button("Прибрати") { st.shot = nil; st.rects = [] } }
                        otherWindowMenu
                    }
                    if st.needsPermission { permissionNote }
                    Button { st.withDiagnostics.toggle() } label: {
                        HStack(alignment: .top, spacing: 8) {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(st.withDiagnostics ? Z.accent : Color.clear)
                                .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(st.withDiagnostics ? Color.clear : Z.line))
                                .overlay { if st.withDiagnostics { Image(systemName: "checkmark").font(.z(size: 9, weight: .heavy)).foregroundStyle(Z.onAccent) } }
                                .frame(width: 16, height: 16)
                            (Text("Технічні дані — ").foregroundColor(Z.text2) + Text("що саме піде:").foregroundColor(Z.muted))
                                .font(.z(size: 12))
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(st.withDiagnostics ? .isSelected : [])
                }
            }
        }
    }

    // FB-01b: «Інше вікно…» — вікна Lebase і інших аппок («App — назва»), під роздільником — область і весь екран.
    // Меню збирається при відкритті: список вікон завжди свіжий.
    private var otherWindowMenu: some View {
        Menu("Інше вікно…") {
            ForEach(FeedbackWindow.otherWindows(), id: \.windowNumber) { w in
                Button(FeedbackWindow.ownLabel(w)) { FeedbackWindow.retake(w, into: st) }
            }
            ForEach(FeedbackWindow.screenWindows(), id: \.id) { w in
                Button(w.label) { FeedbackWindow.captureWindow(w, into: st) }
            }
            Divider()
            Button("Вікно або область на екрані…") { FeedbackWindow.captureScreen(interactive: true, into: st) }
            Button("Весь екран") { FeedbackWindow.captureScreen(interactive: false, into: st) }
        }
        .menuStyle(.button).fixedSize()
    }

    // FB-01b «Немає дозволу»: знімок вікна самої Lebase працює і без нього. Після дозволу macOS вмикає його лише
    // з нового запуску — «Перезапустити зараз».
    private var permissionNote: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Text("!").font(.z(size: 11, weight: .heavy)).foregroundStyle(Z.onAccent)
                    .frame(width: 16, height: 16).background(Z.yellow, in: Circle())
                Text("Щоб знімати інші вікна, Lebase потрібен дозвіл «Запис екрана»")
                    .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Button("Відкрити налаштування") { FeedbackWindow.openScreenRecordingSettings(st) }
                if st.sentToSettings {
                    Button("Перезапустити зараз") { FeedbackWindow.relaunch() }.buttonStyle(PillButtonStyle(primary: true))
                }
            }
        }
        .padding(10)
        .background(Z.yellow.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.yellow.opacity(0.35)))
    }

    private var agentHint: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkle").font(.z(size: 13)).foregroundStyle(Z.accentText)
            (Text("Хочеш, щоб Lebase ") + Text("робила інакше").bold() + Text(" — сортувала, показувала, ігнорувала? Скажи агенту: це стане правилом одразу. Тут — про саму аппку."))
                .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button {
                let text = st.text
                close()
                let q = QuickPanelController.shared
                q.show()
                q.state.mode = .ai
                q.state.text = text
            } label: {
                Text("Сказати агенту →").font(.z(size: 12)).foregroundStyle(Z.accentText).fixedSize()
            }
            .buttonStyle(.plain)
        }
        .padding(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
        .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
    }
}

/// Стан питань у моменті (UserDefaults `feedbackMoments`): логіка — `FeedbackMoment` у ядрі.
@MainActor
final class FeedbackMoments: ObservableObject {
    static let shared = FeedbackMoments()
    private static let key = "feedbackMoments"
    @Published private(set) var seen: FeedbackMoment.Seen

    private init() {
        seen = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(FeedbackMoment.Seen.self, from: $0) } ?? .init()
    }

    private func save() { UserDefaults.standard.set(try? JSONEncoder().encode(seen), forKey: Self.key) }

    func markShown(_ m: FeedbackMoment) {
        guard seen.shownOn[m.rawValue] == nil else { return }
        seen.shownOn[m.rawValue] = FeedbackMoment.day(Date()); save()
    }

    func hide(_ m: FeedbackMoment) { seen.hidden.insert(m.rawValue); save() }

    /// FB-02 «Пізніше»: сьогодні не показувати, завтра — знову.
    func later(_ m: FeedbackMoment) {
        var l = seen.later ?? [:]; l[m.rawValue] = FeedbackMoment.day(Date()); seen.later = l
        seen.shownOn[m.rawValue] = nil
        save()
    }

    /// `lebase://debug/feedback-moment` — показати знову.
    func reset() { seen = .init(); save() }
}

// FB-02a: питання в моменті — першою карткою в правій колонці «Сьогодні», над «Агентом»; не блок, у редакторі її немає.
// Без бота відповідь нікуди не йде: «корисно» ховає картку, решта відкриває FB-01 з підставленим текстом.
struct FeedbackMomentCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var store = FeedbackMoments.shared

    var body: some View {
        if let m = FeedbackMoment.due(now: Date(), zvodkaRuns: model.zvodkaRuns.count, seen: store.seen, weekStart: model.firstRun.week.startedAt),
           m == .week {
            WeekFeedbackCard(store: store)
        } else if let m = FeedbackMoment.due(now: Date(), zvodkaRuns: model.zvodkaRuns.count, seen: store.seen, weekStart: model.firstRun.week.startedAt) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Text(m.question).font(.z(size: 13, weight: .bold))
                    Spacer(minLength: 0)
                    Button { store.hide(m) } label: { Image(systemName: "xmark").font(.z(size: 10, weight: .semibold)).foregroundStyle(Z.faint) }
                        .buttonStyle(.plain).help("Сховати назавжди").accessibilityLabel("Сховати")
                }
                HStack(spacing: 6) {
                    ForEach(m.answers, id: \.title) { a in
                        Button(a.title) {
                            store.hide(m)
                            // З бекендом відповідь іде розробнику тихо, без технічних даних; «так собі» — ще й вікно відгуку
                            // для подробиць. Без бекенду тихо нікуди не йде — лише вікно (FB-02a).
                            if DevSender.shared.configured {
                                DevSender.shared.sendFeedback(kind: a.good ? .idea : .friction, text: "", source: "moment",
                                                              moment: .init(question: m.rawValue, answer: a.title),
                                                              diagnostics: nil, png: nil, redacted: 0, toast: a.good)
                            }
                            if !a.good { FeedbackWindow.show(prefill: a.prefill, kind: .friction) }
                        }
                        .buttonStyle(PillButtonStyle())
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.accent.opacity(0.35)))
            .onShown { store.markShown(m) }
        }
    }
}

@MainActor
final class WeekAnswers: ObservableObject {
    @Published var open = false
    @Published var answers = Array(repeating: "", count: FeedbackMoment.weekQuestions.count)
}

// FB-02: на 7-й день — «Тиждень з Lebase», 5 питань; відповіді — відгуком (з бекендом — тихо, без нього — вікно FB-01).
struct WeekFeedbackCard: View {
    @ObservedObject var store: FeedbackMoments
    @StateObject private var ui = WeekAnswers()
    @FocusState private var focus: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                LebaseMark(size: 20)
                Text("Тиждень з Lebase").font(.z(size: 15, weight: .bold))
                Spacer(minLength: 0)
                Text("2 хв · можна голосом").font(.z(size: 12)).foregroundStyle(Z.faint)
            }
            ForEach(Array(FeedbackMoment.weekQuestions.enumerated()), id: \.offset) { i, q in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text("\(i + 1)").font(.z(size: 11)).foregroundStyle(Z.muted).frame(width: 20, height: 20).background(Z.raised, in: Circle())
                        Text(q).font(.z(size: 13))
                    }
                    if ui.open {
                        TextField("", text: $ui.answers[i], axis: .vertical).textFieldStyle(ZFieldStyle()).lineLimit(1...4)
                            .focused($focus, equals: i).padding(.leading, 30)
                    }
                }
            }
            HStack(spacing: 8) {
                Button("Пізніше") { store.later(.week) }.buttonStyle(PillButtonStyle(height: 28))
                Spacer()
                // Диктування macOS у поле з фокусом (те саме, що двічі Fn).
                Button { dictate() } label: { Label("Надиктувати", systemImage: "mic") }.buttonStyle(PillButtonStyle(height: 28))
                if ui.open {
                    Button("Надіслати") { send() }.buttonStyle(PillButtonStyle(primary: true, height: 28))
                        .disabled(FeedbackMoment.weekText(ui.answers).isEmpty)
                } else {
                    Button("Відповісти") { ui.open = true; focus = 0 }.buttonStyle(PillButtonStyle(primary: true, height: 28))
                }
            }
        }
        .padding(EdgeInsets(top: 16, leading: 18, bottom: 16, trailing: 18))
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface(16)
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Z.accent.opacity(0.45)))
        .onShown { store.markShown(.week) }
    }

    private func dictate() {
        if !ui.open { ui.open = true }
        let first = ui.answers.firstIndex { $0.trimmed.isEmpty } ?? 0
        focus = focus ?? first
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { NSApp.sendAction(Selector(("startDictation:")), to: nil, from: nil) }
    }

    private func send() {
        let text = FeedbackMoment.weekText(ui.answers)
        store.hide(.week)
        if DevSender.shared.configured {
            DevSender.shared.sendFeedback(kind: .idea, text: text, source: "moment", moment: .init(question: FeedbackMoment.week.rawValue, answer: "відповів"),
                                          diagnostics: nil, png: nil, redacted: 0)
        } else {
            FeedbackWindow.show(prefill: "Тиждень з Lebase\n\n" + text, kind: .idea)
        }
    }
}

/// Знімок вікна з замазаними прямокутниками; `editable` — малювати нові перетягуванням.
private struct ShotCanvas: View {
    @ObservedObject var st: FeedbackState
    let image: NSImage
    let editable: Bool

    var body: some View {
        GeometryReader { geo in
            let size = fitted(geo.size)
            let origin = CGPoint(x: (geo.size.width - size.width) / 2, y: (geo.size.height - size.height) / 2)
            ZStack(alignment: .topLeading) {
                Image(nsImage: image).resizable().frame(width: size.width, height: size.height)
                ForEach(Array((st.rects + (st.dragRect.map { [$0] } ?? [])).enumerated()), id: \.offset) { _, r in
                    RoundedRectangle(cornerRadius: 2).fill(Z.track.opacity(st.dragRect == r ? 0.6 : 1))
                        .frame(width: r.width * size.width, height: r.height * size.height)
                        .offset(x: r.minX * size.width, y: r.minY * size.height)
                }
                if !editable && !st.rects.isEmpty {
                    Text("замазано \(st.rects.count)").font(.z(size: 10)).foregroundStyle(Z.text2)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(Z.window.opacity(0.8), in: RoundedRectangle(cornerRadius: 5))
                        .frame(width: size.width - 6, height: size.height - 6, alignment: .bottomTrailing)
                }
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .gesture(editable ? DragGesture(minimumDistance: 3).onChanged { g in
                st.dragRect = norm(g.startLocation, g.location, size)
            }.onEnded { g in
                let r = norm(g.startLocation, g.location, size)
                st.dragRect = nil
                if r.width > 0.005, r.height > 0.005 { st.rects.append(r) }
            } : nil)
            .offset(x: origin.x, y: origin.y)
        }
        .background(Z.window)
    }

    private func fitted(_ box: CGSize) -> CGSize {
        let a = image.size.width / max(image.size.height, 1)
        return box.width / max(box.height, 1) > a ? CGSize(width: box.height * a, height: box.height) : CGSize(width: box.width, height: box.width / a)
    }

    private func norm(_ a: CGPoint, _ b: CGPoint, _ s: CGSize) -> CGRect {
        let x0 = max(0, min(a.x, b.x)) / s.width, y0 = max(0, min(a.y, b.y)) / s.height
        let x1 = min(s.width, max(a.x, b.x)) / s.width, y1 = min(s.height, max(a.y, b.y)) / s.height
        return CGRect(x: x0, y: y0, width: max(0, x1 - x0), height: max(0, y1 - y0))
    }
}

/// MAIN-01j: стан запрошень спробувати експеримент (`LabInvite` у ядрі), UserDefaults `labInvites` — на цей Mac.
@MainActor
final class LabInvites: ObservableObject {
    static let shared = LabInvites()
    private static let key = "labInvites"
    @Published private(set) var state: LabInvite.State

    private init() {
        state = UserDefaults.standard.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(LabInvite.State.self, from: $0) } ?? .init()
    }

    func update(_ f: (inout LabInvite.State) -> Void) {
        f(&state); UserDefaults.standard.set(try? JSONEncoder().encode(state), forKey: Self.key)
    }

    /// Після «Увімкнути» картка ще хвилину — «Модель готується» (лише в памʼяті).
    @Published var preparing: LabInvite?
    @Published var preparingUntil: Date?

    /// «Увімкнути» на картці або «Спробувати ›» у «Що нового»: увімкнути, прогріти, тост 6 с зі «Скасувати».
    static func enable(_ i: LabInvite, model: AppModel, preparingCard: Bool = true) {
        let s = shared
        s.update { $0.close(i, now: Date()) }
        switch i {
        case .localModel:
            UserDefaults.standard.set(true, forKey: LocalModel.enabledKey)
            LocalModel.prewarm()
        }
        if preparingCard { s.preparing = i; s.preparingUntil = Date().addingTimeInterval(60) }
        model.showToast("Локальну модель увімкнено · вимкнути — Лабораторія", action: ToastAction(title: "Скасувати") {
            UserDefaults.standard.set(false, forKey: LocalModel.enabledKey)
            s.preparing = nil
            s.update { $0.reopen(i) }
        })
    }
}

// MAIN-01j — «Спробуй …» (макет `LabInvite`): клітинка S у правій колонці під «Агентом»; шапка «ЕКСПЕРИМЕНТ» з іконкою і ×,
// абзац «що дасть», «Лише пропонує…», «Увімкнути» / «Не зараз», праворуч «що це?» → Лабораторія. Після «Увімкнути» —
// стан «Модель готується · ≈ 1 хв» до хвилини (поки модель гріється), далі картка зникає.
struct LabInviteCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var store = LabInvites.shared
    @ObservedObject private var moments = FeedbackMoments.shared

    var body: some View {
        let now = Date()
        if let i = store.preparing, let until = store.preparingUntil, until > now {
            card(i) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Модель готується").font(.z(size: 15, weight: .bold))
                    Text("· ≈ 1 хв").font(.z(size: 13)).foregroundStyle(Z.muted)
                }
                Text("Перша пропозиція з’явиться в «Порядку» тут же, коли буде що запропонувати.")
                    .font(.z(size: 13)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
            }
            .task { try? await Task.sleep(for: .seconds(max(1, until.timeIntervalSinceNow))); store.preparing = nil }
        } else if let i = LabInvite.due(facts(now), state: store.state, now: now) {
            card(i) {
                Text(i.title).font(.z(size: 15, weight: .bold))
                Text(i.text).font(.z(size: 13)).foregroundStyle(Z.text2).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                Text(LabInvite.note).font(.z(size: 12)).foregroundStyle(Z.muted)
                HStack(spacing: 6) {
                    Button("Увімкнути") { enable(i) }.buttonStyle(PillButtonStyle(primary: true))
                    Button("Не зараз") { store.update { $0.later(i, now: Date()) } }.buttonStyle(PillButtonStyle())
                    Spacer(minLength: 0)
                    LinkButton(title: "що це?") { SettingsOpener.open(section: .lab) }.foregroundStyle(Z.muted).fixedSize()
                }
            }
        }
    }

    private func facts(_ now: Date) -> LabInvite.Facts {
        let today = FeedbackMoment.day(now)
        let other = FeedbackMoment.due(now: now, zvodkaRuns: model.zvodkaRuns.count, seen: moments.seen, weekStart: model.firstRun.week.startedAt) != nil
            || moments.seen.shownOn.values.contains(today)
        return LabInvite.Facts(localModelOn: UserDefaults.standard.bool(forKey: LocalModel.enabledKey),
                               localModelAvailable: LocalModel.status.isAvailable,
                               zvodkaRuns: model.zvodkaRuns.count, otherCardToday: other)
    }

    private func card<C: View>(_ i: LabInvite, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Image(systemName: i.icon).font(.z(size: 11, weight: .semibold))
                Text("ЕКСПЕРИМЕНТ").font(.z(size: 11, weight: .bold)).tracking(0.66)
                Spacer(minLength: 0)
                Button { store.update { $0.close(i, now: Date()) }; store.preparing = nil } label: {
                    Image(systemName: "xmark").font(.z(size: 10, weight: .semibold)).foregroundStyle(Z.faint)
                }
                .buttonStyle(.plain).help("Більше не пропонувати — увімкнути можна в Лабораторії").accessibilityLabel("Закрити")
            }
            .foregroundStyle(Z.accentText)
            content()
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [Z.accent.opacity(0.10), Z.accent.opacity(0.04)], startPoint: .top, endPoint: .bottom),
                    in: RoundedRectangle(cornerRadius: Z.rCard, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.accent.opacity(0.45)))
    }

    private func enable(_ i: LabInvite) {
        LabInvites.enable(i, model: model)
    }
}
