import SwiftUI
import AppKit
import WebKit
import ZvodCore

/// MOD-23: стан входу модулів у сервіси. Сесія — лише Keychain модуля (`ModuleSecrets`, ключ `login`), про неї —
/// UserDefaults `moduleLogin.<id>` (коли скінчиться, коли оновлено, чи відхилив сервіс). Помилка останньої спроби — в памʼяті.
@MainActor
final class ModuleLogins: ObservableObject {
    static let shared = ModuleLogins()
    enum Failure: Equatable { case timedOut, rejected, oauth(String) }
    @Published private(set) var tick = 0
    @Published var failures: [String: Failure] = [:]

    private func key(_ id: String) -> String { "moduleLogin.\(id)" }

    func session(_ id: String) -> ModuleLogin.Session? {
        UserDefaults.standard.data(forKey: key(id)).flatMap { try? JSONDecoder().decode(ModuleLogin.Session.self, from: $0) }
    }

    func state(_ id: String, now: Date = Date()) -> ModuleLogin.State {
        ModuleLogin.state(session(id), hasSecret: ModuleSecrets.has(module: id, id: ModuleLogin.secretId), now: now)
    }

    func save(_ id: String, value: String, expires: Date?) {
        try? ModuleSecrets.set(module: id, id: ModuleLogin.secretId, value: value)
        let s = ModuleLogin.Session(expires: expires, updated: Date())
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: key(id))
        failures[id] = nil
        tick += 1
    }

    /// «Вийти» і заміна модуля з іншим доменом входу: стерти сесію.
    func logout(_ id: String) {
        ModuleSecrets.delete(module: id, id: ModuleLogin.secretId)
        ModuleSecrets.delete(module: id, id: ModuleLogin.refreshId)
        UserDefaults.standard.removeObject(forKey: key(id))
        tick += 1
    }

    /// Сервіс відповів 401 / 403 із сесією — «Сесія не підходить / скінчилась».
    func markRejected(_ id: String) {
        guard var s = session(id), s.rejectedAt == nil else { return }
        s.rejectedAt = Date()
        UserDefaults.standard.set(try? JSONEncoder().encode(s), forKey: key(id))
        failures[id] = .rejected
        tick += 1
    }

    /// Вхід скінчився — короткий рядок для панелі й menu bar.
    func needsLogin(_ m: ModuleManifest) -> Bool {
        guard m.login != nil else { return false }
        if case .active = state(m.id) { return false }
        return true
    }
}

/// MOD-23 (4): окреме вікно Lebase з чистою сесією (без cookie Safari), адреса видна завжди; переходи на SSO — можна.
/// Береться лише cookie `login.cookie` з `login.domain`; знайшли — у Keychain модуля і вікно закривається само.
/// Пароль не зберігається, решта cookie зникає з вікном. 5 хв без cookie — «Вхід не вдався».
@MainActor
final class ModuleLoginController: NSObject, WKHTTPCookieStoreObserver, WKNavigationDelegate {
    static var open: [String: ModuleLoginController] = [:]

    let manifest: ModuleManifest
    let login: ModuleManifest.Login
    private var window: NSWindow?
    private var web: WKWebView?
    private let address = AddressModel()
    private var timer: Timer?
    private var done = false

    final class AddressModel: ObservableObject { @Published var url = "" }

    static func show(_ m: ModuleManifest) {
        if m.login?.oauth != nil { ModuleOAuth.start(m); return }   // сервіс уміє OAuth — системний браузер
        guard let l = m.login, let start = URL(string: l.start) else { return }
        if let c = open[m.id] { c.window?.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps: true); return }
        let c = ModuleLoginController(manifest: m, login: l)
        open[m.id] = c
        c.present(start)
    }

    private init(manifest: ModuleManifest, login: ModuleManifest.Login) {
        self.manifest = manifest; self.login = login
    }

    private func present(_ start: URL) {
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .nonPersistent()   // чиста сесія: без cookie Safari і без сліду після закриття
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.navigationDelegate = self
        cfg.websiteDataStore.httpCookieStore.add(self)
        self.web = web
        let root = ModuleLoginView(title: "Вхід у \(login.service) — для модуля «\(manifest.name)»", note: note, address: address,
                                   web: web, cancel: { [weak self] in self?.finish(nil) })
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 640), styleMask: [.titled, .closable, .resizable],
                         backing: .buffered, defer: false)
        w.title = "Вхід у \(login.service)"
        w.contentView = NSHostingView(rootView: root.environmentObject(AppModel.shared))
        w.isReleasedWhenClosed = false
        w.center()
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(nil) }
        }
        window = w
        address.url = start.absoluteString
        web.load(URLRequest(url: start))
        w.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        timer = Timer.scheduledTimer(withTimeInterval: ModuleLogin.timeout, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.finish(.timedOut) }
        }
    }

    private var note: String {
        "Lebase візьме лише \(login.cookie) для \(login.domain) і закриє вікно сам. Пароль не зберігає; решта cookie зникає з вікном."
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        cookieStore.getAllCookies { cookies in
            MainActor.assumeIsolated {
                guard !self.done, let c = cookies.first(where: { ModuleLogin.accepts(name: $0.name, domain: $0.domain, self.login) }),
                      !c.value.isEmpty else { return }
                ModuleLogins.shared.save(self.manifest.id, value: c.value, expires: c.expiresDate)
                self.finish(nil, ok: true)
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        MainActor.assumeIsolated { address.url = webView.url?.absoluteString ?? "" }
    }

    private func finish(_ failure: ModuleLogins.Failure?, ok: Bool = false) {
        guard !done else { return }
        done = true
        timer?.invalidate()
        if let failure { ModuleLogins.shared.failures[manifest.id] = failure }
        web?.stopLoading()
        if let w = window { w.orderOut(nil); w.close() }
        Self.open[manifest.id] = nil
        let m = manifest
        if ok {
            AppModel.shared.showToast("Увійшов у \(login.service) · модуль «\(m.name)»")
            AppModel.shared.setModule(m.id) { $0.syncPaused = false }
            AppModel.shared.syncModule(m)
        }
    }
}

/// MOD-23 (4, OAuth): сервіс уміє OAuth — замість вікна Lebase системний браузер (там твої паролі й ключі доступу)
/// і повернення в `lebase://module/oauth?code&state`. PKCE, публічний клієнт; код міняє на токен аппка (`token` — у
/// `network` модуля), токен і refresh — Keychain модуля; запити на `domain` ідуть з `Authorization: Bearer`.
@MainActor
enum ModuleOAuth {
    struct Pending { let moduleId: String; let verifier: String; let started: Date }
    /// `state` → вхід, що чекає повернення; чужий чи застарілий `state` відкидається.
    static var pending: [String: Pending] = [:]
    static var refreshing: Set<String> = []

    static func start(_ m: ModuleManifest) {
        guard let o = m.login?.oauth else { return }
        pending = pending.filter { $0.value.moduleId != m.id && Date().timeIntervalSince($0.value.started) < ModuleLogin.timeout }
        let state = ModuleLogin.randomToken(), verifier = ModuleLogin.randomToken(bytes: 48)
        guard let url = ModuleLogin.authorizeURL(o, state: state, verifier: verifier) else { return }
        pending[state] = Pending(moduleId: m.id, verifier: verifier, started: Date())
        ModuleLogins.shared.failures[m.id] = nil
        NSWorkspace.shared.open(url)
        AppModel.shared.showToast("Вхід у \(m.login?.service ?? "сервіс") — у браузері; Lebase повернеться сам")
    }

    /// `lebase://module/oauth?…` — повернення з браузера.
    static func complete(_ url: URL) {
        guard let cb = ModuleLogin.callback(url), let p = pending.removeValue(forKey: cb.state),
              Date().timeIntervalSince(p.started) < ModuleLogin.timeout,
              let m = AppModel.shared.modules.first(where: { $0.id == p.moduleId })?.manifest, let o = m.login?.oauth else { return }
        guard let code = cb.code else {
            // Скасовано в браузері — тихо, стан як був (макет ModLogin, 6); інша помилка — рядком у «Вході».
            if let e = cb.error, !e.lowercased().contains("denied") { ModuleLogins.shared.failures[m.id] = .oauth(e) }
            return
        }
        Task { @MainActor in
            switch await exchange(o, body: ModuleLogin.tokenBody(o, code: code, verifier: p.verifier)) {
            case .success(let t):
                store(m, t)
                AppModel.shared.showToast("Увійшов у \(m.login?.service ?? "сервіс") · модуль «\(m.name)»")
                AppModel.shared.setModule(m.id) { $0.syncPaused = false }
                AppModel.shared.syncModule(m)
                MainWindowController.shared.show()
            case .failure(let e):
                ModuleLogins.shared.failures[m.id] = .oauth(e.text)
            }
        }
    }

    static func canRefresh(_ m: ModuleManifest) -> Bool {
        m.login?.oauth != nil && ModuleLogin.needsRefresh(ModuleLogins.shared.session(m.id),
                                                          hasRefresh: ModuleSecrets.has(module: m.id, id: ModuleLogin.refreshId), now: Date())
    }

    /// Оновити токен refresh-токеном. Не вдалось — refresh стерто, стан «скінчилась» → «Увійти знову».
    @discardableResult
    static func refresh(_ m: ModuleManifest, _ o: ModuleManifest.OAuth) async -> Bool {
        guard let r = ModuleSecrets.get(module: m.id, id: ModuleLogin.refreshId), !r.isEmpty else { return false }
        refreshing.insert(m.id); defer { refreshing.remove(m.id) }
        switch await exchange(o, body: ModuleLogin.refreshBody(o, refresh: r)) {
        case .success(var t):
            if t.refresh == nil { t.refresh = r }
            store(m, t); return true
        case .failure:
            ModuleSecrets.delete(module: m.id, id: ModuleLogin.refreshId)
            return false
        }
    }

    private static func store(_ m: ModuleManifest, _ t: ModuleLogin.Token) {
        if let r = t.refresh { try? ModuleSecrets.set(module: m.id, id: ModuleLogin.refreshId, value: r) }
        ModuleLogins.shared.save(m.id, value: t.access, expires: t.expires)
    }

    private static func exchange(_ o: ModuleManifest.OAuth, body: Data) async -> Result<ModuleLogin.Token, ModuleLogin.TokenError> {
        guard let u = URL(string: o.token), u.scheme == "https" else { return .failure(.init(text: "token — не https")) }
        var req = URLRequest(url: u, timeoutInterval: 20)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.httpBody = body
        do {
            let (d, resp) = try await URLSession(configuration: .ephemeral).data(for: req)
            return ModuleLogin.parseToken(d, status: (resp as? HTTPURLResponse)?.statusCode ?? 0, now: Date())
        } catch {
            return .failure(.init(text: "сервіс не відповів — \(error.localizedDescription)"))
        }
    }
}

// MOD-23 (4) — вікно входу: заголовок, адреса на виду, сторінка сервісу, внизу — що саме візьме Lebase, «Скасувати».
struct ModuleLoginView: View {
    let title: String
    let note: String
    @ObservedObject var address: ModuleLoginController.AddressModel
    let web: WKWebView
    let cancel: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.z(size: 13, weight: .semibold))
                HStack(spacing: 6) {
                    Image(systemName: "lock.fill").font(.z(size: 10)).foregroundStyle(Z.muted)
                    Text(address.url).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.text2).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
            }
            .padding(12)
            WebHost(web: web)
            HStack(spacing: 10) {
                Text(note).font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Скасувати", action: cancel).buttonStyle(PillButtonStyle()).keyboardShortcut(.cancelAction)
            }
            .padding(12)
        }
        .background(Z.window)
    }

    struct WebHost: NSViewRepresentable {
        let web: WKWebView
        func makeNSView(context: Context) -> WKWebView { web }
        func updateNSView(_ v: WKWebView, context: Context) {}
    }
}

// MOD-23 (3) — Налаштування модуля, картка «ВХІД» (заголовок — ModuleFormCard): не входив / увійдено до … · Вийти / сесія скінчилась — «Увійти знову»;
// помилки (6): не вдався — «Спробувати ще» / «Полагодити з агентом»; сесія не підходить — «Увійти іншим акаунтом».
struct ModuleLoginSection: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject private var logins = ModuleLogins.shared
    let manifest: ModuleManifest

    var body: some View {
        if let l = manifest.login {
            let _ = logins.tick
            let now = Date()
            let st = logins.state(manifest.id, now: now)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    switch st {
                    case .none:
                        (Text(l.service).bold() + Text(" · не входив").foregroundColor(Z.muted)).font(.z(size: 13))
                        Spacer(minLength: 8)
                        Button("Увійти в \(l.service)") { ModuleLoginController.show(manifest) }.buttonStyle(PillButtonStyle(primary: true))
                    case .active(let until):
                        HStack(spacing: 6) {
                            Circle().fill(Z.green).frame(width: 7, height: 7)
                            (Text(l.service).bold() + Text(" · увійдено · \(ModuleLogin.untilLabel(until, now: now))").foregroundColor(Z.muted)).font(.z(size: 13))
                        }
                        Spacer(minLength: 8)
                        Button("Вийти") { ModuleLogins.shared.logout(manifest.id) }.buttonStyle(PillButtonStyle())
                    case .expired(let at):
                        HStack(spacing: 6) {
                            Circle().fill(Z.yellow).frame(width: 7, height: 7)
                            (Text(l.service).bold() + Text(logins.failures[manifest.id] == .rejected ? " · сесія не підходить" : " · сесія скінчилась о \(DateFormats.HHmm.string(from: at))").foregroundColor(Z.muted)).font(.z(size: 13))
                        }
                        Spacer(minLength: 8)
                        Button(logins.failures[manifest.id] == .rejected ? "Увійти іншим акаунтом" : "Увійти знову") { ModuleLoginController.show(manifest) }
                            .buttonStyle(PillButtonStyle(primary: true))
                    }
                }
                if case .oauth(let e)? = logins.failures[manifest.id] {
                    HStack(spacing: 8) {
                        Text("Вхід не вдався — \(e)").font(.z(size: 12)).foregroundStyle(Z.red).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        LinkButton(title: "Спробувати ще") { ModuleLoginController.show(manifest) }.fixedSize()
                        LinkButton(title: "Полагодити з агентом") {
                            model.fixModuleScript(manifest, request: "Вхід у \(l.service) через OAuth не вдався: «\(e)». Перевір login.oauth у маніфесті (authorize, token, client, scope; redirect — \(ModuleLogin.redirect)) — токен не дивись.")
                        }.fixedSize()
                    }
                }
                if logins.failures[manifest.id] == .timedOut {
                    HStack(spacing: 8) {
                        Text("Вхід не вдався — сторінка не віддала \(l.cookie) за 5 хв.").font(.z(size: 12)).foregroundStyle(Z.red)
                        Spacer(minLength: 8)
                        LinkButton(title: "Спробувати ще") { ModuleLoginController.show(manifest) }.fixedSize()
                        LinkButton(title: "Полагодити з агентом") {
                            model.fixModuleScript(manifest, request: "Вхід у \(l.service) не вдався: вікно входу за 5 хв не отримало cookie «\(l.cookie)» з \(l.domain) (старт — \(l.start)). Перевір опис входу в маніфесті (login: domain, start, cookie) — сесію не дивись.")
                        }.fixedSize()
                    }
                }
                Text(subtitle(st, l)).font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
            }
            .padding(EdgeInsets(top: 8, leading: 16, bottom: 12, trailing: 16))
        }
    }

    private func subtitle(_ st: ModuleLogin.State, _ l: ModuleManifest.Login) -> String {
        switch st {
        case .none: return l.oauth != nil ? "у браузері · повернешся в Lebase сам · \(l.domain)" : "вікно входу в Lebase · \(l.domain)"
        case .active:
            let t = logins.session(manifest.id).map { DateFormats.HHmm.string(from: $0.updated) } ?? ""
            return (l.oauth != nil ? "токен" : "сесія") + " в Keychain модуля · оновлено \(t)"
                + (l.oauth != nil && ModuleSecrets.has(module: manifest.id, id: ModuleLogin.refreshId) ? " · оновлюється сам" : "")
        case .expired(let at): return "дані модуля — на \(DateFormats.HHmm.string(from: at)); синк чекає входу"
        }
    }
}

// MOD-23 (5) — смуга зверху панелі модуля, коли вхід скінчився: «Сесія <сервіс> скінчилась · дані на HH:MM · Увійти знову».
struct ModuleLoginStrip: View {
    @ObservedObject private var logins = ModuleLogins.shared
    let manifest: ModuleManifest

    var body: some View {
        if let l = manifest.login {
            let _ = logins.tick
            let st = logins.state(manifest.id)
            if !isActive(st) {
                HStack(spacing: 8) {
                    Circle().fill(Z.yellow).frame(width: 7, height: 7)
                    Text(text(st, l)).font(.z(size: 13)).foregroundStyle(Z.text)
                    Spacer(minLength: 8)
                    Button(isNone(st) ? "Увійти в \(l.service)" : "Увійти знову") { ModuleLoginController.show(manifest) }
                        .buttonStyle(PillButtonStyle(primary: true))
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .background(Z.yellow.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Z.yellow.opacity(0.35)))
            }
        }
    }

    private func isActive(_ s: ModuleLogin.State) -> Bool { if case .active = s { return true }; return false }
    private func isNone(_ s: ModuleLogin.State) -> Bool { s == .none }
    private func text(_ s: ModuleLogin.State, _ l: ModuleManifest.Login) -> String {
        switch s {
        case .expired(let at): return "Сесія \(l.service) скінчилась · дані на \(DateFormats.HHmm.string(from: at))"
        default: return "Модуль бере дані з \(l.service) — увійди один раз"
        }
    }
}
