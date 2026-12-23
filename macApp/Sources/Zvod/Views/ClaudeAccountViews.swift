import SwiftUI
import ZvodCore

/// SET-06 «Мій Claude · Claude Code 2.1, підписка Max · увійдено» і статус профілів у «Акаунт по сферах» (SET-06a):
/// `claude --version` і `CLAUDE_CONFIG_DIR=<dir> claude auth status` у фоні, профіль — не частіше раз на хвилину (`ProfileAuthCache`).
@MainActor
final class ClaudeAccountState: ObservableObject {
    static let shared = ClaudeAccountState()

    @Published private(set) var version: String?
    /// Ключ — шлях профілю ("" — типовий).
    @Published private(set) var profiles: [String: ProfileAuth] = [:]
    @Published private(set) var checking: Set<String> = []
    private var versionFor: String?

    func profile(_ dir: String?) -> ProfileAuth? { profiles[dir ?? ""] }
    func isChecking(_ dir: String?) -> Bool { checking.contains(dir ?? "") }

    /// Перевірити версію і профілі (типовий + `dirs`). `force` — без кешу на хвилину.
    func refresh(claude: URL?, dirs: [String?], force: Bool = false) {
        guard let claude else { version = nil; return }
        if versionFor != claude.path || force {
            versionFor = claude.path
            Task.detached {
                let v = (try? Shell.run([claude.path, "--version"])).flatMap { $0.ok ? ClaudeEngine.parseVersion($0.stdout) : nil }
                await MainActor.run { self.version = v }
            }
        }
        var seen: Set<String> = []
        for dir in [nil] + dirs {
            let key = dir ?? ""
            guard seen.insert(key).inserted, !checking.contains(key) else { continue }
            if !force, let c = ProfileAuthCache.shared.get(dir) { profiles[key] = c; continue }
            checking.insert(key)
            Task.detached {
                let p = ProfileAuth.check(claude: claude, dir: dir, spheres: [])
                ProfileAuthCache.shared.set(p)
                await MainActor.run {
                    self.profiles[key] = p
                    self.checking.remove(key)
                }
            }
        }
    }
}

// SET-06
/// Підпис і бейдж рядка «Мій Claude».
struct ClaudeEngineInfo {
    let subtitle: String
    let badge: (String, Color)

    @MainActor init(found: Bool, state: ClaudeAccountState) {
        let p = state.profile(nil)
        subtitle = ClaudeEngine.subtitle(found: found, version: state.version, profile: p, latest: ClaudeUpdater.cached?.version)
        let b = ClaudeEngine.badge(found: found, profile: p, checking: state.isChecking(nil))
        let tint: Color
        switch b {
        case .missing: tint = Z.yellow
        case .loggedIn: tint = Z.green
        case .loggedOut: tint = Z.red
        case .checking, .unknown: tint = Z.muted
        }
        badge = (b.title, tint)
    }
}

// SET-06a
/// «olena@work.example · Max ● увійдено» поруч з профілем сфери.
struct ProfileStatusLabel: View {
    @ObservedObject var state = ClaudeAccountState.shared
    let dir: String?

    var body: some View {
        let expanded = dir.map { ($0 as NSString).expandingTildeInPath }
        HStack(spacing: 6) {
            if state.isChecking(expanded) {
                Text("перевіряю…").font(.z(size: 12)).foregroundStyle(Z.muted)
            } else if let p = state.profile(expanded) {
                let (title, tint): (String, Color) = p.dirMissing ? ("папки немає", Z.red)
                    : p.loggedIn == true ? ("увійдено", Z.green) : p.loggedIn == false ? ("не увійдено", Z.red) : ("невідомо", Z.muted)
                Circle().fill(tint).frame(width: 6, height: 6)
                Text([p.accountLabel, title].compactMap { $0 }.joined(separator: " · "))
                    .font(.z(size: 12)).foregroundStyle(p.loggedIn == false ? Z.red : Z.muted).lineLimit(1)
            }
        }
    }
}

/// Перемальовує вміст при зміні `object` — щоб у великому view (Налаштування) підписатися на маленький стан.
struct Observing<O: ObservableObject, Content: View>: View {
    @ObservedObject var object: O
    @ViewBuilder let content: (O) -> Content
    var body: some View { content(object) }
}
