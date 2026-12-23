import Foundation
import ZvodCore

/// Вхід у GitHub кодом без `gh` (21.11): device flow OAuth App Lebase → токен у Keychain (`app.lebase.github`).
/// Працює, лише коли `gh` немає і в Info.plist є `LebaseGitHubClientID`; інакше — як раніше, через `gh`.
enum GitHubLogin {
    static let keychainSource = "github"

    static var clientId: String? {
        (Bundle.main.object(forInfoDictionaryKey: "LebaseGitHubClientID") as? String).flatMap { $0.trimmed.isEmpty ? nil : $0.trimmed }
    }
    /// Шлях без `gh` доступний (є client_id).
    static var available: Bool { clientId != nil }
    /// Іти через REST і токен з Keychain: `gh` немає, client_id є.
    static var preferred: Bool { available && (Shell.find("gh") == nil || forceInDev) }
    /// Перевірка на Mac з `gh`: `defaults write dev.letrams.lebase githubDeviceFlow -bool YES` — лише dev-збірка з `.build/`.
    static var forceInDev: Bool { Bundle.main.bundlePath.contains("/.build/") && UserDefaults.standard.bool(forKey: "githubDeviceFlow") }

    static var token: String? { Secrets.value(source: keychainSource) }
    /// Чи є токен — без читання значення (без запиту доступу Keychain); для перевірок з головного потоку.
    static var hasToken: Bool { Secrets.exists(source: keychainSource) }

    /// Для `git` аппки (`GitHubAuth`): токен з Keychain, лише коли `gh` немає — з `gh` git іде як завжди.
    static func install() {
        GitHubAuth.token = { (Shell.find("gh") == nil || forceInDev) ? Secrets.value(source: keychainSource) : nil }
    }

    private static func send(_ r: URLRequest) async throws -> (Data, Int) {
        let (d, resp) = try await URLSession.shared.data(for: r)
        return (d, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Код для людини; далі `poll` чекає підтвердження в браузері.
    static func requestCode() async throws -> GitHubDevice.Code {
        guard let id = clientId else { throw msg("Вхід кодом не налаштовано") }
        let (d, _) = try await send(GitHubDevice.codeRequest(clientId: id))
        guard let c = GitHubDevice.parseCode(d) else { throw msg("GitHub не дав коду — спробуй ще раз") }
        return c
    }

    /// Чекати, поки людина підтвердить код (або скасує / мине час). Токен — у Keychain.
    static func poll(_ code: GitHubDevice.Code) async throws {
        guard let id = clientId else { throw msg("Вхід кодом не налаштовано") }
        var interval = max(code.interval, 5)
        let deadline = Date().addingTimeInterval(TimeInterval(code.expiresIn))
        while Date() < deadline {
            try await Task.sleep(nanoseconds: UInt64(interval) * 1_000_000_000)
            let (d, _) = try await send(GitHubDevice.tokenRequest(clientId: id, deviceCode: code.deviceCode))
            switch GitHubDevice.parsePoll(d) {
            case .token(let t):
                try Secrets.set(source: keychainSource, value: t, label: "GitHub", kind: "вхід кодом — приватні репозиторії (repo)")
                return
            case .pending: continue
            case .slowDown(let i): interval = max(i, interval + 5)
            case .denied: throw msg(expiredText)
            case .expired: throw msg(expiredText)
            case .error(let e): throw msg("GitHub: \(e)")
            }
        }
        throw msg(expiredText)
    }

    /// ONB-06e: прострочений код і скасування в браузері — одним рядком, поруч «Ще раз».
    static let expiredText = "Код прострочено або вхід скасовано в браузері."

    static func login() async -> String? {
        guard let t = token, let (d, s) = try? await send(GitHubDevice.userRequest(token: t)), s == 200 else { return nil }
        return GitHubDevice.parseLogin(d)
    }

    static func repos() async -> [String] {
        guard let t = token else { return [] }
        var out: [String] = []
        for page in 1...5 {
            guard let (d, s) = try? await send(GitHubDevice.reposRequest(token: t, page: page)), s == 200 else { break }
            let r = GitHubDevice.parseRepos(d)
            out += r
            if r.count < 100 { break }
        }
        return out
    }

    /// Новий приватний репозиторій; повертає «owner/name».
    static func create(_ name: String) async throws -> String {
        guard let t = token else { throw msg("Спершу увійди в GitHub") }
        let (d, s) = try await send(GitHubDevice.createRequest(token: t, name: name))
        let r = GitHubDevice.parseCreated(d)
        if (200..<300).contains(s), let repo = r.repo { return repo }
        throw msg(r.error.map { $0.lowercased().contains("already exists") ? "Репозиторій з такою назвою вже є — вибери його в «Вибрати наявний» або дай іншу назву." : "Не вдалося створити репозиторій: \($0)" }
                  ?? "Не вдалося створити репозиторій (\(s))")
    }

    static func forget() { Secrets.remove(source: keychainSource) }

    private static func msg(_ s: String) -> NSError { NSError(domain: "lebase.github", code: 1, userInfo: [NSLocalizedDescriptionKey: s]) }
}

/// Рядок «Увійти в GitHub кодом» для онбордингу (крок «База», «Приватний GitHub» без `gh`).
@MainActor
final class GitHubDeviceState: ObservableObject {
    enum Phase: Equatable { case idle, asking, code(String), done(String), error(String) }
    @Published var phase: Phase = .idle
    private var task: Task<Void, Never>?

    func refresh() {
        guard GitHubLogin.hasToken else { return }
        Task { if let l = await GitHubLogin.login() { self.phase = .done(l) } }
    }

    func start() {
        task?.cancel()
        phase = .asking
        task = Task {
            do {
                let c = try await GitHubLogin.requestCode()
                self.phase = .code(c.userCode)
                try await GitHubLogin.poll(c)
                self.phase = .done(await GitHubLogin.login() ?? "GitHub")
            } catch is CancellationError {
            } catch { self.phase = .error(error.localizedDescription) }
        }
    }

    func cancel() { task?.cancel(); task = nil; phase = .idle }
}
