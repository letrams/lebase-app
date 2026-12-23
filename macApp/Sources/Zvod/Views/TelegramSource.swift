import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import ZvodCore

extension Notification.Name {
    /// Каталог «Додати джерело» → Telegram: відкрити вхід у картці SET-03e.
    static let telegramConnect = Notification.Name("lebase.telegramConnect")
}

/// SET-03e: стан картки Telegram — вхід (QR / номер і код / хмарний пароль), вибір чатів, вихід.
/// Рядок сесії — лише в Keychain `app.lebase.telegram`; api_id:api_hash — `app.lebase.telegram-api`.
@MainActor
final class TelegramSourceModel: ObservableObject {
    enum Mode: Equatable { case idle, creds, login, picking, saving }
    private enum Purpose { case none, check, login, dialogs, logout }

    @Published var mode: Mode = .idle
    @Published var login = TelegramLogin()
    @Published var phone = ""
    @Published var code = ""
    @Published var password = ""
    @Published var apiId = ""
    @Published var apiHash = ""
    @Published var credsFromManual = false
    @Published var chats: [TelegramChat] = []
    @Published var folders: [TelegramFolder] = []
    @Published var selected: Set<Int64> = []
    @Published var filter = ""
    /// Чип папки над списком (SET-03g): nil — «Усі».
    @Published var folder: String?
    @Published var loadingChats = false
    @Published var check: TelegramEvent?
    @Published var message: String?
    @Published var confirmLogout = false
    /// «Замінити ручний сервер?» (SET-03g): без «Замінити» ручний сервер `telegram` не чіпаємо.
    @Published var confirmSwitch = false
    @Published var replaceConfirmed = false
    @Published var tick = 0

    private let helper = TelegramHelperProcess()
    private var purpose: Purpose = .none
    private var checked = false
    weak var app: AppModel?
    var onBinding: (LebaseConfig.SourceBinding) -> Void = { _ in }

    init() { helper.onEvent = { [weak self] e in self?.handle(e) } }

    // MARK: Дані

    static var allowlistURL: URL { URL(fileURLWithPath: TelegramSetup.allowlistPath(home: NSHomeDirectory())) }

    var setup: TelegramSetup { TelegramSetup.detect(app?.mcpServers ?? []) }
    var hasSession: Bool { _ = tick; return Secrets.list().contains { $0.source == TelegramSetup.sessionSource } }
    var creds: TelegramCredentials? { Secrets.value(source: TelegramSetup.apiSource).flatMap(TelegramCredentials.parse) }

    var entries: [TelegramAllowlist.Entry] {
        _ = tick
        return (try? Data(contentsOf: Self.allowlistURL)).flatMap(TelegramAllowlist.parse) ?? []
    }

    var manualChats: Int? {
        guard case .manual(let target) = setup, let p = TelegramSetup.manualAllowlistPath(target: target, home: NSHomeDirectory()),
              let d = FileManager.default.contents(atPath: p) else { return nil }
        return TelegramAllowlist.parse(d)?.count
    }

    var user: TelegramUser? {
        get { _ = tick; return UserDefaults.standard.data(forKey: "telegramUser").flatMap { try? JSONDecoder().decode(TelegramUser.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: "telegramUser"); tick += 1 }
    }

    var status: TelegramStatus {
        TelegramStatus.resolve(setup: setup, hasSession: hasSession, check: check, user: user, chats: entries.count, manualChats: manualChats)
    }

    // MARK: Дії

    /// «Підключити» / «Увійти знову»: без api_id — спершу форма, далі QR.
    func connect() {
        message = nil
        guard let c = creds else { prefillCreds(); mode = .creds; return }
        startLogin(c)
    }

    /// Ручне налаштування (`~/.config/telegram-mcp/env`) — беремо лише TELEGRAM_API_ID і TELEGRAM_API_HASH.
    private func prefillCreds() {
        guard apiId.isEmpty, let text = try? String(contentsOfFile: TelegramSetup.manualEnvPath(home: NSHomeDirectory()), encoding: .utf8),
              let c = TelegramCredentials.fromEnv(text) else { return }
        apiId = c.apiId; apiHash = c.apiHash; credsFromManual = true
    }

    func saveCreds() {
        guard let c = TelegramCredentials(apiId: apiId, apiHash: apiHash) else {
            message = "API ID — лише цифри, hash — 32 символи з my.telegram.org"; return
        }
        do { try Secrets.set(source: TelegramSetup.apiSource, value: c.keychainValue, label: "Lebase · Telegram API", kind: "API ID і hash Telegram") }
        catch { message = "Keychain: \(error.localizedDescription)"; return }
        apiHash = ""; message = nil
        startLogin(c)
    }

    private func startLogin(_ c: TelegramCredentials) {
        login = TelegramLogin(method: .qr)
        phone = ""; code = ""; password = ""
        mode = .login; purpose = .login
        helper.start(c)
        helper.send(.qrStart)
    }

    func choose(_ m: TelegramLogin.Method) {
        guard login.method != m else { return }
        if let cmd = login.choose(m) { helper.send(cmd) }
        else if let c = creds, !helper.isRunning { helper.start(c) }
    }

    func sendPhone() { if let c = login.submitPhone(phone) { helper.send(c) } }
    func sendCode() { if let c = login.submitCode(code) { helper.send(c) } }
    func resend() { if let c = login.resend() { helper.send(c) } }
    func sendPassword() { if let c = login.submitPassword(password) { password = ""; helper.send(c) } }

    func cancel() {
        helper.stop(); purpose = .none
        mode = .idle; message = nil; filter = ""; folder = nil; replaceConfirmed = false
    }

    /// Вибір чатів для вже підключеного входу Lebase: сесія з Keychain → список діалогів.
    func pickChats() {
        guard let c = creds, let s = Secrets.value(source: TelegramSetup.sessionSource) else { connect(); return }
        message = nil; loadingChats = true; purpose = .dialogs
        helper.start(c)
        helper.send(.useSession(s))
        helper.send(.dialogs)
    }

    /// Раз на відкриття розділу: чи сесія ще жива (Telegram міг завершити її з іншого пристрою).
    func checkOnce() {
        guard !checked, mode == .idle, setup == .lebase, app?.network.isOnline ?? true,
              let c = creds, let s = Secrets.value(source: TelegramSetup.sessionSource) else { return }
        checked = true; purpose = .check
        helper.start(c)
        helper.send(.useSession(s))
        helper.send(.status)
    }

    func logout() {
        confirmLogout = false
        guard let c = creds, let s = Secrets.value(source: TelegramSetup.sessionSource) else { finishLogout(nil); return }
        purpose = .logout; mode = .saving
        helper.start(c)
        helper.send(.useSession(s))
        helper.send(.logout)
    }

    private func finishLogout(_ err: TelegramError?) {
        helper.stop(); purpose = .none
        if let it = Secrets.list().first(where: { $0.source == TelegramSetup.sessionSource }) { Secrets.delete(it) }
        user = nil; check = nil; mode = .idle; tick += 1
        if err != nil { app?.showToast("Сесію прибрано з цього Mac; у Telegram → Пристрої заверши «Lebase (Mac)» вручну") }
    }

    private func handle(_ e: TelegramEvent) {
        switch e {
        case .dialogs(let c, let f):
            chats = c; folders = f; loadingChats = false
            let have = Set(entries.map(\.id))
            selected = have.intersection(c.map(\.id))
            helper.stop(); purpose = .none
            mode = .picking
        case .authorized(let u):
            check = e; user = u
            if purpose == .check { helper.stop(); purpose = .none }
        case .unauthorized:
            check = e
            if purpose == .check { helper.stop(); purpose = .none }
        case .loggedOut:
            finishLogout(nil)
        case .error(let err):
            switch purpose {
            case .check: check = e; helper.stop(); purpose = .none
            case .logout: finishLogout(err)
            case .dialogs: loadingChats = false; message = err.text; helper.stop(); purpose = .none; if err.isSessionRevoked { check = e }
            default: login.apply(e)
            }
        default:
            guard purpose == .login, let r = login.apply(e) else { return }
            do {
                try Secrets.set(source: TelegramSetup.sessionSource, value: r.session, label: "Lebase · Telegram",
                                kind: "сесія Telegram — лише читання вибраних чатів")
            } catch { message = "Keychain: \(error.localizedDescription)"; helper.stop(); mode = .idle; return }
            user = r.user; check = nil; tick += 1
            // Той самий процес уже ввійшов — одразу список чатів.
            purpose = .dialogs; loadingChats = true
            helper.send(.dialogs)
        }
    }

    /// Чипи папок «Усі / <папка>»: назва і чати з неї, що є в списку (`TelegramPicker.chips`).
    var folderChips: [(title: String, ids: [Int64])] { TelegramPicker.chips(chats: chats, folders: folders) }

    func toggleFolder(_ ids: [Int64]) {
        if Set(ids).isSubset(of: selected) { selected.subtract(ids) } else { selected.formUnion(ids) }
    }

    /// Список під чипом і пошуком: вибрані зверху, далі чати з папок, далі решта (`TelegramPicker.shown`).
    var shownChats: [TelegramChat] {
        TelegramPicker.shown(chats: chats, folders: folders, selected: selected, folder: folder, query: filter)
    }

    /// «Налаштовано вручну: …» — що запускає ручний сервер.
    var manualCaption: String? {
        guard case .manual(let target) = setup else { return nil }
        return TelegramSetup.manualCaption(target: target, home: NSHomeDirectory())
    }

    /// «Зберегти»: allowlist Lebase, сервер `telegram` у Claude Code (ручний — замінюємо лише після «Замінити»
    /// в «Замінити ручний сервер?», зі знімком його налаштувань), запис джерела в config.json.
    func save() {
        guard let app else { return }
        if case .manual = setup, !replaceConfirmed { confirmSwitch = true; return }
        let entries = TelegramAllowlist.entries(chats: chats, selected: selected, folders: folders)
        let url = Self.allowlistURL
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try TelegramAllowlist.encode(entries).write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch { message = "Не вдалося записати список чатів: \(error.localizedDescription)"; return }
        tick += 1
        let setup = self.setup
        let done: (String?) -> Void = { [weak self] err in
            guard let self else { return }
            if let err { self.message = err; self.mode = .picking; return }
            self.onBinding(.init(name: TelegramSetup.serverName, role: "chats", enabled: true, custom: true))
            self.mode = .idle; self.filter = ""
            app.refreshMcp()
            app.showToast("Telegram: читаю \(entries.count) \(Plural.uk(entries.count, "чат", "чати", "чатів")) — Збір візьме їх з наступного запуску")
        }
        if setup == .lebase { done(nil); return }
        guard let claude = app.agent.claudePath else { message = "Claude Code не знайдено"; return }
        guard let uvx = TelegramHelperProcess.tool("uvx") else { message = "Немає uvx — постав uv (brew install uv), сервер Telegram запускається через нього"; return }
        mode = .saving
        let add = [claude.path] + TelegramSetup.addArgs(uvx: uvx, allowlist: url.path)
        let manual: Bool = { if case .manual = setup { return true }; return false }()
        let remove: [String]? = manual ? [claude.path] + TelegramSetup.removeArgs : nil
        let get: [String]? = manual ? [claude.path] + TelegramSetup.getArgs : nil
        let backup = URL(fileURLWithPath: TelegramSetup.manualBackupPath(home: NSHomeDirectory()))
        let cwd = app.lebase.root
        let env = app.agent.cliEnv   // той самий профіль Claude, яким іде агент (профіль аппки)
        Task.detached(priority: .userInitiated) {
            // Знімок ручного сервера перед заміною: не вдалося зберегти — не прибираємо.
            if let get {
                guard let r = try? Shell.run(get, cwd: cwd, env: env), r.ok,
                      (try? Data(r.stdout.utf8).write(to: backup, options: .atomic)) != nil else {
                    await MainActor.run { done("Не вдалося зберегти налаштування ручного сервера — його не чіпаю") }
                    return
                }
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: backup.path)
            }
            if let remove { _ = try? Shell.run(remove, cwd: cwd, env: env) }
            let r = try? Shell.run(add, cwd: cwd, env: env)
            let err: String? = r?.ok == true ? nil : ((r?.stderr.trimmed).flatMap { $0.isEmpty ? nil : $0 } ?? "claude mcp add не вдалося")
            await MainActor.run { done(err) }
        }
    }

    func onDisappear() { if mode != .saving { helper.stop(); purpose = .none } }

    /// Час останнього Збору сьогодні — «читаю 3 чати · 10:40».
    var lastRead: String? {
        guard let d = app?.zvodka?.ranAt, Calendar.current.isDateInToday(d) else { return nil }
        return DateFormats.HHmm.string(from: d)
    }

    static func qrImage(_ text: String) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let scaled = out.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        // Тиха зона з білим тлом — частина картинки: QR читається лише темним на світлому, в обох темах.
        let pad: CGFloat = 16
        let canvas = scaled.extent.insetBy(dx: -pad, dy: -pad)
        let img = scaled.transformed(by: CGAffineTransform(translationX: pad, y: pad))
            .composited(over: CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(origin: .zero, size: canvas.size)))
        guard let cg = CIContext().createCGImage(img, from: CGRect(origin: .zero, size: canvas.size)) else { return nil }
        return NSImage(cgImage: cg, size: canvas.size)
    }
}

// SET-03e
/// Картка «Telegram» у Налаштування → Джерела і на кроці «Джерела» онбордингу: вхід Lebase, вибір чатів, вихід.
/// Читає telegram-mcp (лише читання, лише вибрані чати); Збір отримує готові повідомлення.
struct TelegramSourceCard: View {
    @EnvironmentObject var model: AppModel
    @StateObject private var tg = TelegramSourceModel()
    /// Онбординг (SET-03g): аркуш поверх кроку «Джерела» — «×» у шапці і одразу вхід, якщо ще не підключено.
    var onClose: (() -> Void)? = nil
    var onBinding: (LebaseConfig.SourceBinding) -> Void

    var body: some View {
        let st = tg.status
        VStack(alignment: .leading, spacing: 10) {
            header(st)
            switch tg.mode {
            case .creds: credsForm
            case .login: loginView
            case .picking: picker
            case .saving: HStack(spacing: 8) { ProgressView().controlSize(.small); Text("зберігаю…").font(.z(size: 12)).foregroundStyle(Z.muted) }
            case .idle: idle(st)
            }
            if let m = tg.message, tg.mode != .login { errorPlate(m, action: nil) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surface()
        .overlay(RoundedRectangle(cornerRadius: Z.rCard, style: .continuous).strokeBorder(Z.hairline))
        .onAppear {
            tg.app = model; tg.onBinding = onBinding; tg.checkOnce()
            if onClose != nil, tg.mode == .idle, tg.status == .off { tg.connect() }
        }
        .onDisappear { tg.onDisappear() }
        .onReceive(NotificationCenter.default.publisher(for: .telegramConnect)) { _ in if tg.mode == .idle { tg.connect() } }
        .sheet(isPresented: $tg.confirmLogout) {
            // ST-22
            ConfirmDialog(title: "Вийти з Telegram?",
                          message: "Lebase завершить свою сесію «Lebase (Mac)» і прибере її з Keychain. Збір перестане читати Telegram, вибір чатів збережу — після нового входу все повернеться.",
                          confirm: "Вийти", danger: false, cancel: { tg.confirmLogout = false }) { _ in tg.logout() }
        }
        .sheet(isPresented: $tg.confirmSwitch) {
            // SET-03g · «Замінити ручний сервер?» (ST-22): до «Замінити» ручний сервер не чіпаємо.
            ConfirmDialog(title: "Замінити ручний сервер?",
                          message: "Lebase запустить свій telegram-mcp і вимкне твій. Налаштування ручного збережу в ~/Library/Application Support/Lebase/telegram/manual-server.bak; папку ~/.config/telegram-mcp не чіпаю.",
                          confirm: "Замінити", danger: false, cancel: { tg.confirmSwitch = false }) { _ in
                tg.confirmSwitch = false; tg.replaceConfirmed = true
                if tg.mode == .picking { tg.save() } else { tg.connect() }
            }
        }
    }

    private func header(_ st: TelegramStatus) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "paperplane").font(.z(size: 14)).foregroundStyle(Z.blue)
                .frame(width: 32, height: 32).background(Z.blue.opacity(0.14), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 1) {
                Text("Telegram").font(.z(size: 14, weight: .bold))
                Text("особисті чати і групи · читає telegram-mcp").font(.z(size: 11)).foregroundStyle(Z.muted)
            }
            Spacer()
            if tg.mode == .idle, st == .off {
                Button("Підключити") { tg.connect() }.buttonStyle(PillButtonStyle(primary: true))
            } else if tg.mode != .idle, tg.mode != .saving, onClose == nil {
                Button("Скасувати") { tg.cancel() }.buttonStyle(PillButtonStyle())
            }
            if let onClose {
                Button { tg.cancel(); onClose() } label: { Image(systemName: "xmark") }
                    .buttonStyle(IconButtonStyle()).help("Закрити").accessibilityLabel("Закрити")
            }
        }
    }

    @ViewBuilder private func idle(_ st: TelegramStatus) -> some View {
        switch st {
        case .off:
            Text("Підключення — лише вхід. Читає telegram-mcp: лише вибрані чати, нічого не надсилає. Збір отримує готові повідомлення.")
                .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
        case .connected(let u, let n):
            connectedHead(title: "Підключено" + (u.map { " · \($0.shown)" } ?? ""), n: n)
            Text("ЩО ЧИТАТИ · ЛИШЕ ВИБРАНЕ").font(.z(size: 11, weight: .bold)).tracking(0.66).foregroundStyle(Z.muted)
            let es = tg.entries
            if es.isEmpty { Text("Чатів ще не вибрано — Збір нічого не читає з Telegram.").font(.z(size: 12)).foregroundStyle(Z.muted) }
            ForEach(es.prefix(12), id: \.id) { e in
                HStack(spacing: 8) {
                    checkbox(true)
                    Text(e.title).font(.z(size: 12)).lineLimit(1)
                    Spacer()
                    Text(Self.noteCaption(e.note)).font(.z(size: 11)).foregroundStyle(Z.faint)
                }
            }
            if es.count > 12 { Text("і ще \(es.count - 12)").font(.z(size: 11)).foregroundStyle(Z.faint) }
            HStack(spacing: 14) {
                LinkButton(title: tg.loadingChats ? "завантажую чати…" : "Змінити чати…") { tg.pickChats() }.disabled(tg.loadingChats)
                LinkButton(title: "Вийти з Telegram") { tg.confirmLogout = true }
            }
        case .manual(let n):
            connectedHead(title: "Підключено · налаштовано вручну", n: n)
            // SET-03g · «i Налаштовано вручну: …» — інформаційний рядок, Lebase сервер не змінює.
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("i").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.blue)
                (Text("Налаштовано вручну: ") + Text(tg.manualCaption ?? "свій сервер telegram").font(.z(size: 12, design: .monospaced)))
                    .font(.z(size: 13)).foregroundStyle(Z.text).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Z.blue.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.blue.opacity(0.35)))
            Text("Lebase його не змінює; чати вибираються в його власному налаштуванні.")
                .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
            LinkButton(title: "Увійти через Lebase і вибрати чати тут…") { tg.confirmSwitch = true }
        case .revoked:
            errorPlate("Telegram завершив сесію (вихід на іншому пристрої)", action: ("Увійти знову", { tg.connect() }))
            Text("Збір пропускає Telegram — у Джерелах він буде з помилкою, поки не ввійдеш; вибрані чати зберігаються до нового входу.")
                .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
        case .loggedOut:
            HStack(spacing: 10) {
                Text("●").font(.z(size: 11)).foregroundStyle(Z.muted)
                Text("Вийшов з Telegram · вибір чатів збережено").font(.z(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                LinkButton(title: "Увійти") { tg.connect() }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(Z.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.hairline))
        }
    }

    private func connectedHead(title: String, n: Int?) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 3).fill(Z.green).frame(width: 7, height: 7)
            Text(title).font(.z(size: 14, weight: .bold))
            Spacer()
            if let n {
                Text("читаю \(n) \(Plural.uk(n, "чат", "чати", "чатів"))" + (tg.lastRead.map { " · \($0)" } ?? ""))
                    .font(.z(size: 11)).foregroundStyle(Z.muted)
            }
        }
    }

    /// «folder Фриланс, group, lebase» → «група · Фриланс».
    static func noteCaption(_ note: String) -> String {
        let parts = note.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        let folder = parts.first { $0.hasPrefix("folder ") }.map { String($0.dropFirst(7)) }
        let kind = parts.first { ["direct", "group", "channel", "bot"].contains($0) }.map { TelegramChat(id: 0, title: "", kind: $0).kindTitle }
        return [kind, folder].compactMap { $0 }.joined(separator: " · ")
    }

    private func checkbox(_ on: Bool) -> some View {
        Image(systemName: on ? "checkmark.square.fill" : "square").font(.z(size: 14)).foregroundStyle(on ? Z.accent : Z.faint)
    }

    private func errorPlate(_ text: String, action: (String, () -> Void)?) -> some View {
        HStack(spacing: 10) {
            Text("●").font(.z(size: 11)).foregroundStyle(Z.red)
            Text(text).font(.z(size: 13)).frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
            if let action { Button(action.0, action: action.1).buttonStyle(PillButtonStyle()) }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Z.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Z.red.opacity(0.35)))
    }

    // SET-03g · «Перед першим входом»: API ID і API hash (Keychain `app.lebase.telegram-api`).
    private var credsForm: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Перед першим входом").font(.z(size: 14, weight: .bold))
            credsRow("API ID") {
                TextField("", text: $tg.apiId, prompt: Text("1234567")).textFieldStyle(ZFieldStyle(font: .z(size: 12, design: .monospaced)))
                    .frame(width: 160)
            }
            credsRow("API hash") {
                SecureField("", text: $tg.apiHash, prompt: Text("a1b2c3…")).textFieldStyle(ZFieldStyle(font: .z(size: 12, design: .monospaced)))
                    .onSubmit { tg.saveCreds() }
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Де взяти: my.telegram.org → API development tools. Зберігається в Keychain.")
                    .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                LinkButton(title: "Як отримати") { NSWorkspace.shared.open(URL(string: "https://core.telegram.org/api/obtaining_api_id")!) }
            }
            if tg.credsFromManual { SHint("взяв з ~/.config/telegram-mcp/env — того ж застосунку, що й ручне налаштування") }
            HStack { Spacer(); Button("Далі") { tg.saveCreds() }.buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction) }
        }
    }

    private func credsRow<F: View>(_ label: String, @ViewBuilder field: () -> F) -> some View {
        HStack(spacing: 12) {
            Text(label).font(.z(size: 13)).foregroundStyle(Z.text2).frame(width: 80, alignment: .leading)
            field()
        }
    }

    private var loginView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Увійти в Telegram").font(.z(size: 14, weight: .bold))
            SSegmented(options: [(TelegramLogin.Method.qr, "QR-код"), (.phone, "Номер і код")],
                       selection: Binding(get: { tg.login.method }, set: { tg.choose($0) }))
                .fixedSize()
            switch tg.login.step {
            case .starting:
                if tg.login.error == nil {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("готую QR-код…").font(.z(size: 12)).foregroundStyle(Z.muted) }
                }
            case .qr(let url, let exp):
                HStack(alignment: .center, spacing: 14) {
                    if let img = TelegramSourceModel.qrImage(url) {
                        Image(nsImage: img).interpolation(.none).resizable().frame(width: 150, height: 150)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .accessibilityLabel("QR-код для входу в Telegram")
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Telegram на телефоні → Налаштування → Пристрої → «Підключити пристрій» → наведи камеру.")
                            .font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true)
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text("новий код через \(TelegramLogin.qrSecondsLeft(exp, now: ctx.date)) с").font(.z(size: 11)).foregroundStyle(Z.faint)
                        }
                    }
                }
            case .phone:
                HStack(spacing: 8) {
                    TextField("", text: $tg.phone, prompt: Text("+380 67 123 45 67")).textFieldStyle(ZFieldStyle()).frame(width: 220)
                        .onSubmit { tg.sendPhone() }
                    Button(tg.login.busy ? "надсилаю…" : "Надіслати код") { tg.sendPhone() }
                        .buttonStyle(PillButtonStyle(primary: true)).disabled(tg.login.busy)
                }
                SHint("Код прийде в чат «Telegram» на іншому твоєму пристрої. Lebase — ще один пристрій, як Telegram Desktop.")
            case .code:
                HStack(spacing: 8) {
                    Text("✓").font(.z(size: 12, weight: .bold)).foregroundStyle(Z.green)
                    Text("Номер \(TelegramPhone.masked(tg.login.phone))").font(.z(size: 13))
                    LinkButton(title: "змінити") { tg.login.editPhone(); tg.code = "" }
                }
                Text("Код з Telegram").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                Text(tg.login.codeType == "sms" ? "Надіслали SMS на цей номер." : "Надіслали в чат «Telegram» на твоєму телефоні — не SMS.")
                    .font(.z(size: 12)).foregroundStyle(Z.muted)
                // SET-03g: код — одне поле, не 5 клітинок; вставка з буфера працює (лишаються цифри).
                HStack(spacing: 8) {
                    TextField("", text: $tg.code, prompt: Text("•••••")).textFieldStyle(ZFieldStyle(font: .z(size: 18, weight: .semibold, design: .monospaced)))
                        .frame(width: 140).onSubmit { tg.sendCode() }
                        .onChange(of: tg.code) { _, v in
                            let s = TelegramPicker.codeInput(v)
                            if s != v { tg.code = s }
                        }
                    Button(tg.login.busy ? "перевіряю…" : "Увійти") { tg.sendCode() }
                        .buttonStyle(PillButtonStyle(primary: true)).disabled(tg.login.busy)
                }
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let left = Int((tg.login.resendAt ?? .distantPast).timeIntervalSince(ctx.date).rounded(.up))
                    if left > 0 {
                        Text(String(format: "Надіслати ще раз через %d:%02d", left / 60, left % 60)).font(.z(size: 12)).foregroundStyle(Z.faint)
                    } else {
                        LinkButton(title: "Надіслати ще раз") { tg.resend() }
                    }
                }
                SHint("Двоетапна перевірка? Якщо є хмарний пароль Telegram — попрошу його наступним кроком. Я його не зберігаю.")
            case .password(let hint):
                Text("Хмарний пароль Telegram").font(.z(size: 12, weight: .semibold)).foregroundStyle(Z.text2)
                HStack(spacing: 8) {
                    SecureField("", text: $tg.password, prompt: Text(hint.isEmpty ? "пароль" : "підказка: \(hint)"))
                        .textFieldStyle(ZFieldStyle()).frame(width: 240).onSubmit { tg.sendPassword() }
                    Button(tg.login.busy ? "перевіряю…" : "Увійти") { tg.sendPassword() }
                        .buttonStyle(PillButtonStyle(primary: true)).disabled(tg.login.busy)
                }
                SHint("Пароль іде лише в Telegram — Lebase його не зберігає.")
            case .done:
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("увійшов · завантажую чати…").font(.z(size: 12)).foregroundStyle(Z.muted) }
            }
            if let e = tg.login.error {
                errorPlate(e.text, action: e.code.hasPrefix("API_ID") ? ("Змінити API ID", { tg.cancel(); tg.mode = .creds }) : nil)
            }
            Text("Сесію видно в Telegram → Налаштування → Пристрої як «Lebase (Mac)»; звідти її можна завершити будь-коли. Зберігається лише в Keychain цього Mac.")
                .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
        }
    }

    // SET-03g · папки і пошук: чипи «Усі / <папка Telegram>» фільтрують список, «Знайти чат…» — пошук по назві.
    private var picker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("ЩО ЧИТАТИ · ЛИШЕ ВИБРАНЕ").font(.z(size: 11, weight: .bold)).tracking(0.66).foregroundStyle(Z.muted)
                Spacer()
                Text("вибрано \(tg.selected.count)").font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            let chips = tg.folderChips
            if !chips.isEmpty {
                FlowRow {
                    Chip(title: "Усі", selected: tg.folder == nil) { tg.folder = nil }
                    ForEach(chips, id: \.title) { f in
                        Chip(title: f.title, count: f.ids.count, selected: tg.folder == f.title) { tg.folder = f.title }
                    }
                }
            }
            TextField("", text: $tg.filter, prompt: Text("Знайти чат…")).textFieldStyle(ZFieldStyle(icon: "magnifyingglass"))
            if let f = tg.folder, let ids = chips.first(where: { $0.title == f })?.ids {
                let all = Set(ids).isSubset(of: tg.selected)
                LinkButton(title: all ? "Зняти всі в «\(f)»" : "Вибрати всі в «\(f)» (\(ids.count))") { tg.toggleFolder(ids) }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if tg.shownChats.isEmpty {
                        Text(tg.filter.trimmed.isEmpty ? "У цій папці чатів немає" : "Немає чатів «\(tg.filter.trimmed)»")
                            .font(.z(size: 12)).foregroundStyle(Z.muted).padding(.vertical, 6)
                    }
                    ForEach(tg.shownChats) { c in
                        let on = tg.selected.contains(c.id)
                        Button {
                            if on { tg.selected.remove(c.id) } else { tg.selected.insert(c.id) }
                        } label: {
                            HStack(spacing: 8) {
                                checkbox(on)
                                Text(c.title).font(.z(size: 12)).lineLimit(1)
                                Spacer()
                                Text(([c.kindTitle] + [TelegramAllowlist.folder(of: c.id, in: tg.folders)].compactMap { $0 }).joined(separator: " · "))
                                    .font(.z(size: 11)).foregroundStyle(Z.faint)
                            }
                            .padding(.vertical, 4).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .frame(maxHeight: 260)
            SHint("Агент і Збір бачать лише вибрані чати — решта для них не існує. Писати від твого імені telegram-mcp не вміє.")
            HStack {
                Spacer()
                Button("Зберегти") { tg.save() }.buttonStyle(PillButtonStyle(primary: true)).keyboardShortcut(.defaultAction)
            }
        }
    }
}
