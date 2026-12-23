import Foundation

/// Що з `lebase://…` (і старої `zvod://…`) виконується, коли URL прийшов ззовні: посилання з вебсторінки,
/// листа, чату — будь-хто може дати таке посилання, а агент типово працює з `--dangerously-skip-permissions`.
///
/// У релізній збірці ззовні — лише показати екран і фіксовані дії: Збір за розкладом (LaunchAgent),
/// перевірка й синк модуля від `lebase-mcp` (підсумок лише в тимчасову папку). Запуск агента з чужим текстом
/// (`run/custom`, `module/new?idea=`), увімкнення модуля і команда модуля, `debug/*`, кроки онбордингу —
/// лише dev-збірка з `.build/` або запуск з `--lebase` (пісочниця, `make run-sandbox`) — `devBuild`.
public enum URLRoutePolicy {
    public enum Decision: Equatable {
        case allow
        /// Маршрут можна, але без цих параметрів запиту.
        case allowWithout(Set<String>)
        case deny
    }

    /// Маршрути, що лише показують екран або роблять фіксовану, безпечну дію.
    static let releaseRoutes: Set<String> = [
        "run/zvodka",   // LaunchAgent; промпт фіксований
        "open", "add", "today", "inbox", "zvodka", "settings", "history", "menu", "onboarding",
        "thread", "base", "doc", "feedback", "module", "module/new", "module/import",
        "module/oauth",   // MOD-23: повернення з OAuth — лише до відкритого входу з тим самим `state`
        "debug/check", "module/sync",   // lebase-mcp; out — лише тимчасова папка (`safeOut`)
    ]

    /// Маршрути `lebase-mcp`: у релізі — лише з `token=` (`AppIPCToken`), бо запускають скрипт і рендер модуля.
    public static let tokenRoutes: Set<String> = ["module/sync", "debug/check"]

    public static func decide(path: String, devBuild: Bool) -> Decision {
        if devBuild { return .allow }
        if path.hasPrefix("open/") || path.hasPrefix("settings/") { return .allow }
        guard releaseRoutes.contains(path) else { return .deny }
        switch path {
        case "module": return .allowWithout(["enable", "command"])   // вмикання модуля і його команда — лише з аппки
        case "module/new": return .allowWithout(["idea"])            // ідея одразу йде агенту
        default: return .allow
        }
    }

    /// Dev-збірка: бандл з `.build/` або `--lebase` (запуск на іншій базі, `make run-sandbox`). Лише з властивостей
    /// самого запуску: маркер `.sandbox` у базі сюди не входить — базу пишуть агент, модулі й git, і файл у даних
    /// не має відкривати всі маршрути релізній збірці.
    public static func isDevBuild(bundlePath: String, arguments: [String]) -> Bool {
        bundlePath.contains("/.build/") || arguments.contains("--lebase")
    }

    /// Куди можна писати підсумок `out=` у релізі: лише файл/папка `lebase-check-*` / `lebase-sync-*`
    /// прямо в тимчасовій папці користувача (так їх створює `lebase-mcp`). Інакше — nil (типове місце).
    public static func safeOut(_ raw: String?, temp: URL, devBuild: Bool) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        let url = URL(fileURLWithPath: raw).standardizedFileURL
        if devBuild { return url }
        guard !raw.contains("/../"), !raw.hasSuffix("/.."),
              url.deletingLastPathComponent().resolvingSymlinksInPath().path == temp.standardizedFileURL.resolvingSymlinksInPath().path
        else { return nil }
        let name = url.lastPathComponent
        return name.hasPrefix("lebase-check-") || name.hasPrefix("lebase-sync-") ? url : nil
    }
}
