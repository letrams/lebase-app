import Foundation
import ZvodCore

// lebase-mcp — MCP-сервер аппки для агента (docs/specs/lebase-mcp.md). Запускає його `claude -p` аппки через
// `--mcp-config`; stdin/stdout — JSON-RPC рядками, лог — у stderr. Логіка — `LebaseMCP` у ядрі.
// lebase-mcp --base <корінь бази> [--app <шлях до Lebase.app>] [--tools info]

let args = CommandLine.arguments
// Хук PreToolUse Збору (`SourceToolGuard`): stdin — JSON виклику, код 2 + причина в stderr — заблокувати.
if args.contains("--guard-zvodka") {
    if let why = SourceToolGuard.hookVerdict(stdin: FileHandle.standardInput.readDataToEndOfFile()) {
        FileHandle.standardError.write(Data((why + "\n").utf8))
        exit(2)
    }
    exit(0)
}
// Хук «дій назовні: лише чернетки / з підтвердженням»: без файлу дозволу — блок запису; з ним — один виклик з підтвердженим
// текстом до сервера цього сервісу, далі файл видаляється (дозвіл одноразовий).
if let i = args.firstIndex(of: "--guard-external") {
    let file = i + 1 < args.count && !args[i + 1].hasPrefix("--") ? args[i + 1] : nil
    let approval = file.flatMap { FileManager.default.contents(atPath: $0) }.flatMap { try? JSONDecoder().decode(ExternalApproval.self, from: $0) }
    switch SourceToolGuard.externalVerdict(stdin: FileHandle.standardInput.readDataToEndOfFile(), approval: approval) {
    case .allow: exit(0)
    case .consume:
        // Атомарно: дозвіл забирає той, чий rename вдався; паралельний виклик з тим самим дозволом — блок.
        guard let file, rename(file, file + ".used") == 0 else {
            FileHandle.standardError.write(Data("Lebase: дозвіл на цю дію вже використано — потрібна нова картка ```external```.\n".utf8))
            exit(2)
        }
        try? FileManager.default.removeItem(atPath: file + ".used")
        exit(0)
    case .block(let why):
        FileHandle.standardError.write(Data((why + "\n").utf8))
        exit(2)
    }
}
func arg(_ name: String) -> String? { args.firstIndex(of: name).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
guard let base = arg("--base") else {
    FileHandle.standardError.write(Data("lebase-mcp: потрібен --base <корінь бази>\n".utf8))
    exit(2)
}
let root = URL(fileURLWithPath: (base as NSString).expandingTildeInPath)
// Приватна зона бази — і для глобальних перевірок ядра (`BaseIndex.isPrivate`), як в аппці при reload().
PrivatePaths.current = LebaseConfig.load(lebase: root).privatePaths ?? []
// Бандл, з якого запущено (Lebase.app/Contents/MacOS/lebase-mcp) — щоб перевірку робила саме ця аппка.
let app = arg("--app") ?? {
    let exe = URL(fileURLWithPath: args[0]).resolvingSymlinksInPath()
    let bundle = exe.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return bundle.pathExtension == "app" ? bundle.path : nil
}()

/// Токен аппки для `module/sync` і `debug/check` (`AppIPCToken`): без нього реліз ці посилання не приймає.
func ipcToken() -> [URLQueryItem] {
    guard let app, let t = AppIPCToken.read(bundlePath: app) else { return [] }
    return [URLQueryItem(name: AppIPCToken.queryName, value: t)]
}

/// Перевірка модуля запущеною аппкою: `lebase://debug/check` пише знімки й issues.txt у тимчасову папку; чекаємо до 90 с.
func runCheck(_ id: String) -> LebaseMCP.CheckResult? {
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("lebase-check-\(id)-\(UUID().uuidString.prefix(8))")
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
    var c = URLComponents()
    c.scheme = "lebase"; c.host = "debug"; c.path = "/check"
    c.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "out", value: out.path)]
        + ipcToken()
    guard let url = c.url?.absoluteString else { return nil }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-g"] + (app.map { ["-a", $0] } ?? []) + [url]
    do { try p.run(); p.waitUntilExit() } catch { return nil }
    let issuesFile = out.appendingPathComponent("issues.txt")
    let deadline = Date().addingTimeInterval(90)
    while Date() < deadline {
        if let text = try? String(contentsOf: issuesFile, encoding: .utf8) {
            let issues = text.split(separator: "\n").map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            let shots = ((try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? [])
                .filter { $0.hasSuffix(".png") }.sorted().map { out.appendingPathComponent($0).path }
            return .init(issues: issues, shots: shots)
        }
        Thread.sleep(forTimeInterval: 0.5)
    }
    return nil
}

/// Запуск скрипта синку запущеною аппкою: `lebase://module/sync?id=…&out=<файл>` пише підсумок JSON; чекаємо до 90 с.
func runSync(_ id: String, _ worktree: String?) -> LebaseMCP.SyncRunResult? {
    let out = FileManager.default.temporaryDirectory.appendingPathComponent("lebase-sync-\(id)-\(UUID().uuidString.prefix(8)).json")
    defer { try? FileManager.default.removeItem(at: out) }
    var c = URLComponents()
    c.scheme = "lebase"; c.host = "module"; c.path = "/sync"
    c.queryItems = [URLQueryItem(name: "id", value: id), URLQueryItem(name: "out", value: out.path)]
        + (worktree.map { [URLQueryItem(name: "worktree", value: $0)] } ?? [])
        + ipcToken()
    guard let url = c.url?.absoluteString else { return nil }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    p.arguments = ["-g"] + (app.map { ["-a", $0] } ?? []) + [url]
    do { try p.run(); p.waitUntilExit() } catch { return nil }
    let deadline = Date().addingTimeInterval(90)
    while Date() < deadline {
        if let d = try? Data(contentsOf: out), let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            return .init(ok: (o["ok"] as? Bool) ?? false, note: (o["note"] as? String) ?? "", reason: (o["reason"] as? String) ?? "",
                         log: (o["log"] as? [String]) ?? [], files: (o["files"] as? Int) ?? 0,
                         dry: (o["dry"] as? Bool) ?? false, wouldWrite: (o["wouldWrite"] as? [String]) ?? [])
        }
        Thread.sleep(forTimeInterval: 0.5)
    }
    return nil
}

let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "1"
var server = LebaseMCP(lebase: root, version: version, check: runCheck, syncRun: runSync)
// `--tools info` — розмови поза модулями: лише довідка про аппку (`LebaseMCP.infoTools`).
if arg("--tools") == "info" { server.only = LebaseMCP.infoTools }
setvbuf(stdout, nil, _IOLBF, 0)
while let line = readLine(strippingNewline: true) {
    if let reply = server.handle(line) {
        FileHandle.standardOutput.write(Data((reply + "\n").utf8))
    }
}
