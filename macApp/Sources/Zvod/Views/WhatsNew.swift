import SwiftUI
import AppKit
import ZvodCore

/// «Що нового» — один раз після оновлення на нову MINOR-версію (`MAIN-11b`). Усе — з розділу CHANGELOG.md цієї версії:
/// `Contents/Resources/whatsnew.json` (генерує `scripts/changelog.py`, кладе `make-app.sh`). Файлу немає — порожньо.
enum WhatsNew {
    struct Item { let icon: String; let title: String; let detail: String }

    static let entry: ChangelogEntry? = Bundle.main.url(forResource: "whatsnew", withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }.flatMap(ChangelogEntry.decode)

    /// Дата релізу поточної версії (yyyy-MM-dd) — показується замість сьогоднішньої.
    static var released: String { entry?.released ?? "" }
    /// Виправлені помилки цієї версії — «Виправлено: N помилок · повний список»; порожньо — рядка немає.
    static var fixed: [String] { entry?.fixed ?? [] }
    /// Головна фіча версії: кнопка «Спробувати …» і куди вона веде (`lebase://…`); nil — кнопки немає.
    static var tryIt: (title: String, url: String)? { entry?.try.map { ($0.title, $0.url) } }
    static var notes: [Item] { (entry?.notes ?? []).map { Item(icon: $0.icon, title: $0.title, detail: $0.line) } }

    /// «7 листопада».
    static var releasedLabel: String {
        guard let d = DateFormats.isoDay.date(from: released) else { return released }
        let f = DateFormatter()
        f.locale = Locale(identifier: "uk_UA"); f.timeZone = Calendar.local.timeZone; f.dateFormat = "d MMMM"
        return f.string(from: d)
    }
}

@MainActor
enum WhatsNewController {
    private static var window: NSWindow?

    /// «Модулі: усі 5 працюють» — модулі, що завантажились без помилки маніфесту; модулів немає — nil.
    static var modulesLine: String? {
        let m = AppModel.shared.modules
        return WhatsNewLines.modules(total: m.count, broken: m.filter { $0.error != nil || $0.manifest == nil }.count)
    }

    static func show(from previous: String) {
        window?.close()
        let w = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 560, height: 440), styleMask: [.titled, .closable, .fullSizeContentView],
                        backing: .buffered, defer: false)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isReleasedWhenClosed = false
        // Поверх повноекранного головного вікна — на тому ж робочому столі, а не на іншому Space.
        w.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        w.backgroundColor = NSColor(Z.window)
        let host = NSHostingView(rootView: WhatsNewView(previous: previous, modules: modulesLine) { w.close() })
        w.contentView = host
        w.setContentSize(host.fittingSize)
        w.center()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
        window = w
    }
}

// MAIN-11b
struct WhatsNewView: View {
    let previous: String
    var modules: String? = nil
    var close: () -> Void
    @StateObject private var fixesOpen = Flag()

    /// MAIN-01j: новий експеримент цієї версії (вимкнений, доступний на цьому Mac) — рахуємо раз при відкритті:
    /// показ сам ставить «Не зараз», і рядок не має зникнути, поки вікно відкрите.
    private let invite: LabInvite?

    init(previous: String, modules: String? = nil, close: @escaping () -> Void) {
        self.previous = previous; self.modules = modules; self.close = close
        let f = LabInvite.Facts(localModelOn: UserDefaults.standard.bool(forKey: LocalModel.enabledKey),
                                localModelAvailable: LocalModel.status.isAvailable, zvodkaRuns: 1, otherCardToday: false)
        invite = MainActor.assumeIsolated {
            LabInvite.whatsNew(previous: previous, current: SplashController.currentVersion, facts: f, state: LabInvites.shared.state, now: Date())
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                LebaseMark(size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Що нового в \(SplashController.currentVersion)").font(.z(size: 20, weight: .bold))
                    Text("\(WhatsNew.releasedLabel) · оновлено з \(previous)").font(.z(size: 12)).foregroundStyle(Z.muted)
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark") }.buttonStyle(IconButtonStyle())
                    .keyboardShortcut(.cancelAction).accessibilityLabel("Закрити")
            }
            VStack(alignment: .leading, spacing: 14) {
                ForEach(Array(WhatsNew.notes.enumerated()), id: \.offset) { _, it in
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: it.icon).font(.z(size: 14)).foregroundStyle(Z.accentText)
                            .frame(width: 30, height: 30).background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(it.title).font(.z(size: 14, weight: .semibold))
                            Text(it.detail).font(.z(size: 12)).foregroundStyle(Z.muted)
                        }
                    }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                if let f = WhatsNewLines.fixed(WhatsNew.fixed.count) {
                    HStack(spacing: 4) {
                        Text(f)
                        Text("·")
                        Button(fixesOpen.on ? "сховати" : "повний список") { fixesOpen.on.toggle() }
                            .buttonStyle(.plain).foregroundStyle(Z.accentText)
                    }
                    if fixesOpen.on {
                        ForEach(WhatsNew.fixed, id: \.self) { Text("· " + $0).foregroundStyle(Z.muted) }
                    }
                }
                if let modules { Text(modules) }
            }
            .font(.z(size: 12)).foregroundStyle(Z.text2)
            // MAIN-01j (4): експеримент з'явився в цій версії і вимкнений — один рядок замість картки на «Сьогодні».
            if let i = invite {
                HStack(spacing: 8) {
                    Image(systemName: i.icon).font(.z(size: 12)).foregroundStyle(Z.accentText)
                    Text("Новий експеримент: \(i.name)").font(.z(size: 13, weight: .semibold))
                    Spacer(minLength: 8)
                    LinkButton(title: "Спробувати ›") { close(); LabInvites.enable(i, model: AppModel.shared, preparingCard: false) }.fixedSize()
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(Z.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .onShown { LabInvites.shared.update { $0.later(i, now: Date()) } }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer()
                if let t = WhatsNew.tryIt, let url = URL(string: t.url) {
                    Button(t.title) { close(); NSWorkspace.shared.open(url) }.buttonStyle(PillButtonStyle(height: 32))
                }
                Button("Зрозуміло", action: close).buttonStyle(PillButtonStyle(primary: true, height: 32)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(EdgeInsets(top: 34, leading: 28, bottom: 22, trailing: 28))
        .frame(width: 560, alignment: .topLeading)
        .frame(minHeight: 440, alignment: .topLeading)
        .background(Z.window)
    }
}

/// Конфлікт клавіш при запуску (ST-11 «При запуску»): картка «⌥Space не спрацює · Обрати іншу / Пізніше» —
/// один раз, доки набір зайнятих клавіш не зміниться (`hotkeyConflictShown`). Назви аппки, що забрала клавішу,
/// Carbon не каже — тому «інша аппка».
@MainActor
enum HotKeyWarning {
    private static var panel: NSPanel?

    static func showIfNeeded() {
        let c = HotKeys.shared.conflicts
        let key = "hotkeyConflictShown"
        guard !c.isEmpty else { UserDefaults.standard.removeObject(forKey: key); return }
        let sig = c.joined(separator: ",")
        guard UserDefaults.standard.string(forKey: key) != sig else { return }
        UserDefaults.standard.set(sig, forKey: key)
        show(c)
    }

    static func show(_ keys: [String]) {
        panel?.orderOut(nil)
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 170), styleMask: [.titled, .closable, .fullSizeContentView],
                        backing: .buffered, defer: false)
        p.titleVisibility = .hidden; p.titlebarAppearsTransparent = true
        p.level = .floating; p.isReleasedWhenClosed = false
        p.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        p.backgroundColor = NSColor(Z.window)
        p.contentView = NSHostingView(rootView: HotKeyConflictCard(keys: keys) { choose in
            panel?.orderOut(nil); panel = nil
            if choose { SettingsOpener.open(section: .keys) }
        })
        p.center()
        panel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }
}

// ST-11 · «При запуску»
struct HotKeyConflictCard: View {
    let keys: [String]
    let done: (_ chooseOther: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(keys.joined(separator: ", ")) не спрацює").font(.z(size: 16, weight: .semibold))
            Text(keys.count == 1 ? "Її вже займає інша аппка. Обери іншу в Налаштування → Загальне → Клавіші або вимкни її в тій аппці."
                                 : "Їх уже займають інші аппки. Обери інші в Налаштування → Загальне → Клавіші або вимкни їх у тих аппках.")
                .font(.z(size: 13)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Spacer()
                Button("Пізніше") { done(false) }.buttonStyle(PillButtonStyle(height: 30)).keyboardShortcut(.cancelAction)
                Button("Обрати іншу") { done(true) }.buttonStyle(PillButtonStyle(primary: true, height: 30)).keyboardShortcut(.defaultAction)
            }
        }
        .padding(EdgeInsets(top: 30, leading: 22, bottom: 18, trailing: 22))
        .frame(width: 420, height: 170, alignment: .topLeading)
        .background(Z.window)
        .foregroundStyle(Z.text)
    }
}
