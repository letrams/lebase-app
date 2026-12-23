import Foundation

// Скрипт синку модуля (`sync.by: "script"`, docs/specs/module-scripts.md): дані оновлюються без агента.
// Тут — усе, крім самого JavaScript: межі (`ModuleScriptPolicy`), виконання викликів `lebase.*` (`ModuleScriptHost`),
// запуск процесу-помічника `lebase-script` (`ModuleScriptRunner`), розклад змішаного режиму й журнал.
// Помічник не довіряється: у нього немає ні файлів, ні мережі — кожен виклик перевіряє й виконує ця сторона.

extension ModuleManifest {
    /// Дані оновлює скрипт, а не агент.
    public var isScriptSync: Bool { sync?.by?.trimmingCharacters(in: .whitespaces).lowercased() == "script" }
    /// Файл скрипта відносно папки модуля.
    public var scriptFile: String {
        let f = sync?.script?.trimmingCharacters(in: .whitespaces) ?? ""
        return f.isEmpty ? "sync.js" : f
    }
    /// Сирі знімки джерела — у папці модуля, поза git (`.gitignore` бази: `.lebase/modules/*/data/`): їх завжди можна стягнути заново.
    public var dataFolder: String { ".lebase/modules/\(id)/data" }
    /// Оголошені ключі з правильними id, без повторів.
    public var declaredSecrets: [Secret] {
        var seen = Set<String>()
        return (secrets ?? []).filter { ModuleScriptPolicy.validSecretId($0.id) && seen.insert($0.id).inserted }
    }
}

/// Межі скрипта: що можна читати, писати і куди ходити. Ті самі правила, що для мосту панелі, плюс суворіша мережа.
public enum ModuleScriptPolicy {
    public static let timeout: TimeInterval = 60
    public static let maxRequests = 50
    public static let maxResponseBytes = 5 * 1024 * 1024
    public static let maxWrittenBytes = 5 * 1024 * 1024
    /// Один рядок від помічника (запит скрипта з текстом запису — до `maxWrittenBytes`, у JSON до вдвічі довший).
    public static let maxLineBytes = 12 * 1024 * 1024
    public static let maxScriptBytes = 512 * 1024
    public static let maxLogLines = 200
    public static let maxLogLine = 300
    /// Ручне «Оновити зараз» — не частіше.
    public static let manualGap: TimeInterval = 10

    public static func validSecretId(_ id: String) -> Bool {
        id.range(of: #"^[a-z0-9][a-z0-9_-]{0,39}$"#, options: .regularExpression) != nil
    }

    /// Назва ключа в Keychain: service `app.lebase.module.<id модуля>`, account — id ключа.
    public static func keychainService(module id: String) -> String { "app.lebase.module.\(id)" }

    /// Що не так з маніфестом для скрипта (іде в `ModuleManifest.problems` → `ModuleLint`).
    public static func problems(_ m: ModuleManifest) -> [String] {
        var out: [String] = []
        for s in m.secrets ?? [] where !validSecretId(s.id) { out.append("ключ «\(s.id)»: id — лише малі латинські літери, цифри, «-» і «_»") }
        let ids = (m.secrets ?? []).map(\.id)
        if Set(ids).count != ids.count { out.append("ключі в secrets повторюються") }
        guard m.isScriptSync else { return out }
        let f = m.scriptFile
        if f.hasPrefix("/") || f.split(separator: "/").contains("..") || f.contains("\\") || !f.lowercased().hasSuffix(".js") {
            out.append("скрипт синку «\(f)» має бути .js-файлом у папці модуля")
        }
        if case .any = m.net { out.append("скрипту синку потрібен список доменів у network, а не true") }
        return out
    }

    /// Адреса для `lebase.fetch`: лише https, лише домени з `network` (список, не `true`), без логіна, порту й локальних адрес.
    public static func url(_ raw: String, manifest m: ModuleManifest) -> Result<URL, Refusal> {
        guard let u = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)), let scheme = u.scheme?.lowercased() else {
            return .failure(Refusal("не адреса: \(raw.prefix(120))"))
        }
        guard scheme == "https" else { return .failure(Refusal("лише https://, а це \(scheme)://")) }
        guard u.user == nil, u.password == nil else { return .failure(Refusal("адреса з логіном чи паролем — ні")) }
        guard u.port == nil || u.port == 443 else { return .failure(Refusal("нестандартний порт — ні")) }
        guard let host = u.host?.lowercased(), !host.isEmpty else { return .failure(Refusal("в адресі немає домену")) }
        guard case .domains = m.net else {
            return .failure(Refusal(m.net.isOn ? "скрипту потрібен список доменів у network, а не true" : "модуль не має мережі (network у маніфесті)"))
        }
        guard m.net.allows(u) else { return .failure(Refusal("домену \(host) немає в network модуля")) }
        return .success(u)
    }

    /// Переадресація — теж лише туди, куди можна ходити.
    public static func allowsRedirect(to u: URL, manifest m: ModuleManifest) -> Bool {
        if case .success = url(u.absoluteString, manifest: m) { return true }
        return false
    }

    public static func canRead(_ path: String, manifest m: ModuleManifest) -> Bool {
        ModuleAPI.allowed(path, patterns: m.reads + m.writes, module: m.id) || isLocalData(path, manifest: m)
    }

    public static func canWrite(_ path: String, manifest m: ModuleManifest) -> Bool {
        ModuleAPI.allowed(path, patterns: m.writes, module: m.id) || isLocalData(path, manifest: m)
    }

    /// Файл у `data/` модуля — сирий знімок джерела, не в git. Скрипту він доступний і без запису в `writes`.
    public static func isLocalData(_ path: String, manifest m: ModuleManifest) -> Bool {
        let p = clean(path)
        guard !p.split(separator: "/").contains(".."), !p.hasPrefix("/") else { return false }
        return p.hasPrefix(m.dataFolder + "/") && p.count > m.dataFolder.count + 1
    }

    static func clean(_ path: String) -> String { path.hasPrefix("./") ? String(path.dropFirst(2)) : path }

    /// Рядок `.gitignore` бази для сирих даних модулів: знімок чужої системи не комітимо.
    public static let gitignoreLine = ".lebase/modules/*/data/"

    /// `.gitignore` з рядком для `data/` модулів; nil — рядок уже є, чіпати не треба.
    public static func ignoringData(_ gitignore: String) -> String? {
        let have = Set(gitignore.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) })
        if have.contains(gitignoreLine) || have.contains(".lebase/modules/*/data") || have.contains(".lebase/") { return nil }
        let base = gitignore.isEmpty || gitignore.hasSuffix("\n") ? gitignore : gitignore + "\n"
        return base + "# сирі дані модулів Lebase — знімок джерела, тягнеться скриптом заново\n" + gitignoreLine + "\n"
    }

    /// Файл скрипта на диску; nil — шлях виходить з папки модуля або це не .js.
    public static func scriptURL(_ m: ModuleManifest, folder: URL) -> URL? {
        guard problems(m).allSatisfy({ !$0.hasPrefix("скрипт синку") }) else { return nil }
        let u = folder.appendingPathComponent(m.scriptFile).standardizedFileURL
        let base = folder.standardizedFileURL.path
        guard u.path.hasPrefix(base + "/") else { return nil }
        // Посилання назовні — ні: скрипт має лежати в самій папці.
        guard u.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/") else { return nil }
        return u
    }

    public struct Refusal: Error, Equatable, Sendable {
        public var text: String
        public init(_ text: String) { self.text = text }
    }
}

/// Виконує виклики `lebase.*` одного запуску скрипта: перевіряє кожен, рахує ліміти, збирає журнал.
/// Записи **буферизуються** і застосовуються після вдалого завершення (`ModuleScriptRunner.apply`): скрипт, що впав
/// на півдорозі, нічого не псує, а записи у файли бази можна відкласти, поки працює агент.
public final class ModuleScriptHost {
    public enum FetchResult: Sendable {
        case ok(status: Int, headers: [String: String], body: Data)
        /// `offline` — мережі немає (це не привід лагодити скрипт).
        case failed(String, offline: Bool)
    }
    /// Запит і перевірка переадресацій (кожна — через `ModuleScriptPolicy.allowsRedirect`).
    public typealias Fetch = (URLRequest, @escaping @Sendable (URL) -> Bool) async -> FetchResult

    public enum Reply {
        case value(Any)
        case error(String)
    }

    public let manifest: ModuleManifest
    let lebase: URL
    let settings: [String: SettingValue]
    let secret: (String) -> String?
    let fetch: Fetch
    let now: () -> Date

    /// Буфер записів у порядку першого запису.
    public private(set) var writes: [(path: String, text: String)] = []
    public private(set) var log: [String] = []
    public private(set) var requests = 0
    public private(set) var writtenBytes = 0
    /// Скрипт питав ключ, якого немає, — збій «немає ключа», а не «зламаний скрипт».
    public private(set) var missingSecret: String?
    public private(set) var offline = false
    /// MOD-23: входу немає або сервіс відповів 401 / 403 на запит із сесією — «Увійти знову», а не «зламаний скрипт».
    public private(set) var loginNeeded = false
    private var secretValues: [String] = []

    public init(manifest: ModuleManifest, lebase: URL, settings: [String: SettingValue] = [:], secret: @escaping (String) -> String?,
                fetch: @escaping Fetch, now: @escaping () -> Date = Date.init) {
        self.manifest = manifest; self.lebase = lebase; self.settings = settings; self.secret = secret; self.fetch = fetch; self.now = now
    }

    /// Значення ключів не мають потрапити ні в журнал, ні в текст помилки.
    public func redact(_ s: String) -> String {
        var out = s
        for v in secretValues where v.count >= 4 { out = out.replacingOccurrences(of: v, with: "•••") }
        return out
    }

    public func handle(op: String, args: [String: Any]) async -> Reply {
        func str(_ k: String) -> String { (args[k] as? String) ?? "" }
        switch op {
        case "settings":
            return .value(settings.mapValues(\.json))
        case "now":
            return .value(ISO8601DateFormatter().string(from: now()))
        case "log":
            if log.count < ModuleScriptPolicy.maxLogLines {
                log.append(String(redact(str("text")).prefix(ModuleScriptPolicy.maxLogLine)))
            }
            return .value(true)
        case "secret":
            let id = str("id")
            // MOD-23: сесія входу — той самий ключ, але лише коли модуль оголосив `login`.
            if id == ModuleLogin.secretId, manifest.login != nil {
                guard let v = secret(id), !v.isEmpty else { loginNeeded = true; return .value(NSNull()) }
                if !secretValues.contains(v) { secretValues.append(v) }
                return .value(v)
            }
            guard manifest.declaredSecrets.contains(where: { $0.id == id }) else { return .error("ключ «\(id)» не оголошено в secrets модуля") }
            guard let v = secret(id), !v.isEmpty else { if missingSecret == nil { missingSecret = id }; return .value(NSNull()) }
            if !secretValues.contains(v) { secretValues.append(v) }
            return .value(v)
        case "read":
            let p = ModuleScriptPolicy.clean(str("path"))
            guard ModuleScriptPolicy.canRead(p, manifest: manifest),
                  !ModuleAPI.escapesBase(lebase.appendingPathComponent(p), root: lebase) else { return .error("немає доступу: \(p)") }
            if let w = writes.first(where: { $0.path == p }) { return .value(w.text) }
            return .value((try? String(contentsOf: lebase.appendingPathComponent(p), encoding: .utf8)) ?? NSNull())
        case "list":
            let dir = ModuleScriptPolicy.clean(str("path")).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !dir.split(separator: "/").contains(".."),
                  !ModuleAPI.escapesBase(lebase.appendingPathComponent(dir), root: lebase) else { return .error("немає доступу: \(dir)") }
            let prefix = dir.isEmpty ? "" : dir + "/"
            var names = Set((try? FileManager.default.contentsOfDirectory(atPath: lebase.appendingPathComponent(dir).path)) ?? [])
            for w in writes where w.path.hasPrefix(prefix) {
                if let first = w.path.dropFirst(prefix.count).split(separator: "/").first { names.insert(String(first)) }
            }
            let ok = names.filter { ModuleScriptPolicy.canRead(prefix + $0, manifest: manifest) || ModuleScriptPolicy.canRead(prefix + $0 + "/x", manifest: manifest) }
            return .value(ok.sorted().map { prefix + $0 })
        case "write":
            let p = ModuleScriptPolicy.clean(str("path"))
            guard ModuleScriptPolicy.canWrite(p, manifest: manifest),
                  !ModuleAPI.escapesBase(lebase.appendingPathComponent(p), root: lebase) else { return .error("запис заборонено: \(p)") }
            guard let text = args["text"] as? String else { return .error("write: потрібен текст") }
            let size = text.utf8.count
            guard writtenBytes + size <= ModuleScriptPolicy.maxWrittenBytes else {
                return .error("забагато записано за запуск (ліміт \(ModuleScriptPolicy.maxWrittenBytes / 1_048_576) МБ)")
            }
            writtenBytes += size
            if let i = writes.firstIndex(where: { $0.path == p }) { writes[i].text = text } else { writes.append((p, text)) }
            return .value(true)
        case "fetch":
            return await doFetch(args)
        default:
            return .error("невідомий виклик lebase.\(op)")
        }
    }

    private func doFetch(_ args: [String: Any]) async -> Reply {
        guard requests < ModuleScriptPolicy.maxRequests else { return .error("забагато запитів за запуск (ліміт \(ModuleScriptPolicy.maxRequests))") }
        let m = manifest
        let url: URL
        switch ModuleScriptPolicy.url((args["url"] as? String) ?? "", manifest: m) {
        case .success(let u): url = u
        case .failure(let r): return .error("fetch: \(r.text)")
        }
        requests += 1
        var req = URLRequest(url: url, timeoutInterval: 30)
        let method = ((args["method"] as? String) ?? "GET").uppercased()
        guard ["GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"].contains(method) else { return .error("fetch: метод \(method) не підтримується") }
        req.httpMethod = method
        for (k, v) in (args["headers"] as? [String: Any]) ?? [:] {
            let low = k.lowercased()
            if ["host", "cookie", "content-length", "connection"].contains(low) { continue }
            req.setValue("\(v)", forHTTPHeaderField: k)
        }
        if let b = args["body"] as? String { req.httpBody = Data(b.utf8) }
        // MOD-23: запит на домен входу аппка підписує сесією сама (скрипт cookie не ставить).
        let withLogin = m.login.map { ModuleLogin.matches(host: url.host, $0) } ?? false
        if withLogin, let l = m.login {
            guard let v = secret(ModuleLogin.secretId), !v.isEmpty else { loginNeeded = true; return .error("fetch: немає входу в \(l.service) — «Увійти» в налаштуваннях модуля") }
            if !secretValues.contains(v) { secretValues.append(v) }
            let h = ModuleLogin.header(l, value: v)
            req.setValue(h.value, forHTTPHeaderField: h.name)
        }
        switch await fetch(req, { ModuleScriptPolicy.allowsRedirect(to: $0, manifest: m) }) {
        case .failed(let e, let off):
            if off { offline = true }
            return .error("fetch: \(redact(e))")
        case .ok(let status, let headers, let body):
            if withLogin, status == 401 || status == 403 { loginNeeded = true }
            guard body.count <= ModuleScriptPolicy.maxResponseBytes else {
                return .error("fetch: відповідь завелика (\(body.count / 1_048_576) МБ, ліміт \(ModuleScriptPolicy.maxResponseBytes / 1_048_576) МБ)")
            }
            return .value(["status": status, "ok": (200..<300).contains(status), "headers": headers, "body": String(decoding: body, as: UTF8.self)] as [String: Any])
        }
    }
}

/// Підсумок одного запуску скрипта.
public struct ModuleScriptOutcome {
    public enum Reason: String, Sendable {
        /// Бракує ключа — «Додай ключ», агент не потрібен.
        case secret
        /// Немає мережі — чекаємо.
        case offline
        case timeout
        /// Помилка самого скрипта чи відповіді джерела — «Полагодити з агентом».
        case script
        /// Помічника немає або він упав.
        case helper
        /// MOD-23: потрібен вхід (немає сесії або сервіс її не прийняв) — «Увійти знову».
        case login
    }

    public var ok: Bool
    /// `return {note}` скрипта або текст помилки (без ключів).
    public var note: String
    public var reason: Reason?
    public var log: [String]
    public var writes: [(path: String, text: String)]
    public var duration: TimeInterval
    public var requests: Int

    public init(ok: Bool, note: String, reason: Reason? = nil, log: [String] = [], writes: [(path: String, text: String)] = [],
                duration: TimeInterval = 0, requests: Int = 0) {
        self.ok = ok; self.note = note; self.reason = reason; self.log = log; self.writes = writes; self.duration = duration; self.requests = requests
    }
}

/// Запуск `sync.js` у процесі-помічнику `lebase-script` (JavaScriptCore): JSON-рядки по stdin/stdout.
/// Помічник → сюди: `{"id":1,"op":"fetch","args":{…}}`, у кінці `{"op":"done","note":"…"}` або `{"op":"fail","error":"…"}`.
/// Сюди → помічнику: першим рядком `{"script":"…"}`, далі `{"id":1,"ok":true,"value":…}` / `{"id":1,"ok":false,"error":"…"}`.
public enum ModuleScriptRunner {
    public static func run(manifest m: ModuleManifest, folder: URL, lebase: URL, helper: URL, settings: [String: SettingValue] = [:],
                           secret: @escaping (String) -> String?, fetch: @escaping ModuleScriptHost.Fetch,
                           timeout: TimeInterval = ModuleScriptPolicy.timeout) async -> ModuleScriptOutcome {
        let started = Date()
        func fail(_ note: String, _ reason: ModuleScriptOutcome.Reason, host: ModuleScriptHost? = nil) -> ModuleScriptOutcome {
            ModuleScriptOutcome(ok: false, note: String((host?.redact(note) ?? note).prefix(300)), reason: reason, log: host?.log ?? [],
                                duration: Date().timeIntervalSince(started), requests: host?.requests ?? 0)
        }
        guard let scriptURL = ModuleScriptPolicy.scriptURL(m, folder: folder) else { return fail("скрипт синку має бути .js-файлом у папці модуля", .script) }
        guard let data = try? Data(contentsOf: scriptURL) else { return fail("немає файлу \(m.scriptFile)", .script) }
        guard data.count <= ModuleScriptPolicy.maxScriptBytes else { return fail("\(m.scriptFile) завеликий", .script) }
        guard FileManager.default.isExecutableFile(atPath: helper.path) else { return fail("у цій збірці немає помічника скриптів (lebase-script)", .helper) }

        let host = ModuleScriptHost(manifest: m, lebase: lebase, settings: settings, secret: secret, fetch: fetch)
        let p = Process()
        p.executableURL = helper
        p.environment = [:]   // помічнику не потрібне оточення аппки (токени, шляхи)
        p.currentDirectoryURL = FileManager.default.temporaryDirectory
        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()
        p.standardInput = inPipe; p.standardOutput = outPipe; p.standardError = errPipe
        Shell.noSigPipe(inPipe)
        do { try p.run() } catch { return fail("помічник скриптів не запустився: \(error.localizedDescription)", .helper) }
        defer { if p.isRunning { p.terminate() } }

        let timedOut = Flag()
        let killer = Task {
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            if !Task.isCancelled, p.isRunning { timedOut.set(); p.terminate() }
        }
        defer { killer.cancel() }

        func send(_ obj: [String: Any]) {
            // Помічник уже зупинено (тайм-аут, скасування) — не писати в мертвий канал (SIGPIPE, 21.11).
            guard p.isRunning, let d = try? JSONSerialization.data(withJSONObject: obj, options: [.fragmentsAllowed]) else { return }
            try? inPipe.fileHandleForWriting.write(contentsOf: d + Data("\n".utf8))
        }
        send(["script": String(decoding: data, as: UTF8.self)])

        // Модуль вимкнули чи видалили посеред запуску (21.11): аппка скасовує задачу — помічник зупиняємо одразу.
        let box = ProcessBox(p)
        var final: ModuleScriptOutcome?
        await withTaskCancellationHandler { do {
            for try await line in CappedLines(outPipe.fileHandleForReading.bytes, cap: ModuleScriptPolicy.maxLineBytes) {
                guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any], let op = obj["op"] as? String else { continue }
                if op == "done" {
                    // MOD-23: сервіс відповів 401 / 403 на запит із сесією, а скрипт це проковтнув — дані не свіжі, потрібен вхід.
                    if host.loginNeeded {
                        final = fail("\(m.login?.service ?? "сервіс") не прийняв вхід — увійди знову", .login, host: host)
                        break
                    }
                    let note = (obj["note"] as? String) ?? ""
                    final = ModuleScriptOutcome(ok: true, note: String(host.redact(note).prefix(160)), log: host.log, writes: host.writes,
                                                duration: Date().timeIntervalSince(started), requests: host.requests)
                    break
                }
                if op == "fail" {
                    let e = (obj["error"] as? String) ?? "помилка скрипта"
                    final = fail(e, host.loginNeeded ? .login : host.missingSecret != nil ? .secret : host.offline ? .offline : .script, host: host)
                    break
                }
                let reply = await host.handle(op: op, args: (obj["args"] as? [String: Any]) ?? [:])
                let id = obj["id"] ?? NSNull()
                switch reply {
                case .value(let v): send(["id": id, "ok": true, "value": v])
                case .error(let e): send(["id": id, "ok": false, "error": e])
                }
            }
        } catch is CappedLines<FileHandle.AsyncBytes>.TooLong {
            final = fail("скрипт надіслав завеликий запит — понад \(ModuleScriptPolicy.maxLineBytes / 1_048_576) МБ одним рядком", .script, host: host)
        } catch {} } onCancel: { box.stop() }
        if Task.isCancelled { return fail(Self.stoppedNote, .script, host: host) }
        if let final { return final }
        if timedOut.isSet { return fail("скрипт працював довше \(Int(timeout)) с — зупинено", .timeout, host: host) }
        let err = String(decoding: errPipe.fileHandleForReading.availableData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return fail("помічник скриптів завершився несподівано" + (err.isEmpty ? "" : ": \(err.suffix(200))"), .helper, host: host)
    }

    public static let stoppedNote = "модуль вимкнено посеред запуску — скрипт зупинено, дані не записано"

    /// Застосувати буфер записів: пише лише те, що справді змінилось. Повертає змінені шляхи і їхній розмір.
    @discardableResult
    public static func apply(_ writes: [(path: String, text: String)], lebase: URL) -> (changed: [String], bytes: Int) {
        var changed: [String] = [], bytes = 0
        guard !LebaseFormat.readOnly else { return (changed, bytes) }   // база від новішої Lebase — лише читання
        for w in writes {
            let u = lebase.appendingPathComponent(w.path)
            // Перевірка ще раз перед записом: між запуском і застосуванням у дорозі міг зʼявитись симлінк.
            guard !ModuleAPI.escapesBase(u, root: lebase) else { continue }
            if (try? String(contentsOf: u, encoding: .utf8)) == w.text { continue }
            try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? w.text.write(to: u, atomically: true, encoding: .utf8)) != nil else { continue }
            changed.append(w.path)
            bytes += w.text.utf8.count
        }
        return (changed, bytes)
    }

    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func set() { lock.lock(); value = true; lock.unlock() }
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }
}

extension ModuleSync {
    /// Записи журналу від скрипта / від агента (у змішаному режимі в одному журналі обидва).
    public static func entries(_ log: [ModuleSyncEntry], by: String) -> [ModuleSyncEntry] { log.filter { $0.by == by } }

    /// Чи пора запускати скрипт: рахуємо лише його власні записи (хід агента в змішаному режимі розклад скрипта не зсуває).
    public static func isScriptDue(every: String?, log: [ModuleSyncEntry], now: Date = Date()) -> Bool {
        isDue(every: every, log: entries(log, by: "script"), now: now)
    }

    /// Змішаний режим: чи пора агенту опрацювати забране скриптом. Лише якщо скрипт приніс нове після останнього ходу агента;
    /// `each` — одразу, `manual` — ніколи сам, інакше — не частіше свого інтервалу (типово раз на день).
    public static func isThenDue(_ sync: ModuleManifest.Sync?, log: [ModuleSyncEntry], now: Date = Date()) -> Bool {
        guard let then = sync?.then, !then.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        let every = (then.every ?? "1d").trimmingCharacters(in: .whitespaces).lowercased()
        if every == "manual" { return false }
        let lastAgent = entries(log, by: "agent").first
        let fresh = entries(log, by: "script").contains { $0.ok && $0.files > 0 && $0.at > (lastAgent?.at ?? .distantPast) }
        guard fresh else { return false }
        if every == "each" { return true }
        guard let i = interval(every) else { return false }
        guard let lastAgent else { return true }
        return now.timeIntervalSince(lastAgent.at) >= (lastAgent.status == .retry ? retryDelay : i)
    }

    /// Хід агента в змішаному режимі: дані вже забрані скриптом — у джерело не ходити.
    public static func thenPrompt(_ m: ModuleManifest) -> String {
        let what = m.sync?.then?.prompt ?? ""
        return """
        \(marker(m.id)) Опрацюй дані модуля Lebase «\(m.name)»: \(what)
        Сирі дані вже забрав скрипт модуля — вони у \(m.dataFolder)/ і файлах \((m.reads + m.writes).joined(separator: ", ")). У джерело сам НЕ ходи.
        Пиши ЛИШЕ у \(m.writes.joined(separator: ", ")) — інші файли бази не чіпай. Модуль (.lebase/modules/\(m.id)/, крім його даних) не змінюй.
        Нового немає — нічого не пиши. Відповідь — один рядок: що оновлено (або «без змін»).
        """
    }

    /// Підпис «як оновлюється» для плану, налаштувань і журналу: «скрипт щогодини · агент раз на день».
    public static func whoLabel(_ m: ModuleManifest) -> String {
        guard m.isScriptSync else { return "агент" }
        return m.sync?.then == nil ? "скрипт" : "скрипт + агент"
    }
}

extension ModuleSyncLog {
    /// Запис журналу із запуску скрипта: статус за політикою помилок; «немає ключа» і «немає мережі» не повторюємо.
    public static func entry(script o: ModuleScriptOutcome, changed: Int, bytes: Int, log: [ModuleSyncEntry], policy: ModuleSync.ErrorPolicy,
                             scheduled: Bool, at: Date = Date()) -> ModuleSyncEntry {
        let status: ModuleSyncEntry.Status
        if o.ok { status = .ok }
        else if o.reason == .secret || o.reason == .helper { status = .error }
        else { status = scheduled && ModuleSync.failuresInRow(ModuleSync.entries(log, by: "script")) < policy.retries ? .retry : .error }
        let note = o.ok ? (o.note.isEmpty ? (changed > 0 ? "оновлено" : "без змін") : o.note) : o.note
        var e = ModuleSyncEntry(at: at, status: status, duration: o.duration, files: changed, bytes: bytes, note: String(note.prefix(160)), by: "script")
        e.reason = o.ok ? nil : o.reason?.rawValue
        e.log = o.log.isEmpty ? nil : Array(o.log.suffix(40))
        return e
    }
}

/// Чи можна запускати скрипт модуля: чужий (імпортований) — лише після явного «Скрипт увімкнено» в налаштуваннях модуля.
public enum ModuleScriptGate {
    public static func canRun(_ m: ModuleManifest, state: ModuleState?) -> Bool {
        m.isScriptSync && state?.scriptEnabled != false
    }

    /// Синк агентом за розкладом: у імпортованого модуля `sync.prompt` написав автор, а агент іде з правами людини —
    /// тож так само, як скрипт, лише після ввімкнення людиною (`scriptEnabled == false` ставить `afterImport`).
    public static func canAutoSync(_ m: ModuleManifest, state: ModuleState?) -> Bool {
        m.sync != nil && state?.scriptEnabled != false && state?.syncPaused != true
    }

    /// Панель просить свій синк (`[синк модуля <id>]`, без підтвердження): лише якщо синк оголошено, увімкнено, не на паузі,
    /// і не частіше за `bridgeSyncGap` — інакше панель ганяла б агента циклом.
    public static let bridgeSyncGap: TimeInterval = 600

    public static func bridgeSyncAllowed(_ m: ModuleManifest, state: ModuleState?, last: Date?, now: Date = Date()) -> Bool {
        guard canAutoSync(m, state: state) else { return false }
        if m.isScriptSync, !canRun(m, state: state) { return false }
        if let last, now.timeIntervalSince(last) < bridgeSyncGap { return false }
        return true
    }

    /// Знімки й «стане» до рішення людини: нову версію показуємо з правами встановленої — reads, writes і мережа
    /// старі, бо нові права людина ще не погодила (інакше панель-пропозиція читала б базу ширше і слала б назовні).
    public static func preview(_ proposed: ModuleManifest, approved: ModuleManifest?) -> ModuleManifest {
        var m = proposed
        m.reads = approved?.reads ?? []
        m.writes = approved?.writes ?? []
        m.network = approved?.network ?? .off
        return m
    }

    /// Пробний запуск копії модуля (зміна агентом): справжні ключі з Keychain даються лише тоді, коли мережа копії
    /// не ширша за мережу встановленої версії — інакше агент дописав би собі домен і відправив ключ туди ще до картки «було → стане».
    public static func trialMayUseSecrets(trial: ModuleManifest, installed: ModuleManifest?) -> Bool {
        guard let installed else { return false }
        switch (trial.net, installed.net) {
        case (.off, _): return true
        case (_, .any): return true
        case (.any, _): return false
        case (.domains, .domains): return Set(trial.net.hosts).isSubset(of: Set(installed.net.hosts))
        case (.domains, .off): return false
        }
    }

    /// Заміна новою версією (імпорт): ключі `app.lebase.module.<id>` людина давала старій версії — якщо нова ходить ширше
    /// (`trialMayUseSecrets` ні) і ключі в неї є, їх скидаємо, і картка імпорту каже про це ще до «Встановити» (MOD-11c).
    public static func resetsSecrets(new: ModuleManifest, old: ModuleManifest?) -> Bool {
        guard let old else { return false }
        return !trialMayUseSecrets(trial: new, installed: old) && !(new.secrets ?? []).isEmpty
    }

    /// Домени, на які нова версія ходить понад стару: «uploads.github.com»; мережа без обмежень — «будь-які адреси».
    public static func newDomains(new: ModuleManifest, old: ModuleManifest) -> [String] {
        if new.net == .any { return [new.net.label] }
        let had = old.net == .any ? Set(new.net.hosts) : Set(old.net.hosts)
        return new.net.hosts.filter { !had.contains($0) }
    }

    /// Завдання агенту, яке написав автор модуля (MOD-11c, MOD-06c): синк агентом — `sync.prompt` (без нього агент бере опис
    /// модуля), змішаний режим — `sync.then.prompt`; скрипт без агента — nil.
    public static func agentTask(_ m: ModuleManifest) -> String? {
        guard let sync = m.sync else { return nil }
        let t: String?
        if m.isScriptSync { t = sync.then?.prompt } else { t = sync.prompt ?? m.description }
        guard let t, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return t
    }

    /// MOD-06c, аркуш «Увімкнути синк агентом?»: як часто і чиє завдання.
    public static func enableAgentSyncMessage(every: String?) -> String {
        let when: String
        switch every {
        case nil, "manual": when = "за «Оновити зараз»"
        default: when = ModulePackage.syncLabel(every)
        }
        return "Агент виконуватиме це завдання \(when) з твоїми правами. Завдання написав автор модуля, не ти."
    }

    /// Стан після встановлення з пакета: скрипт вимкнено — і для нового модуля, і для заміни наявного новою версією.
    /// І для модуля без скрипта: інакше він міг би згодом стати скриптовим (новою версією чи правкою
    /// маніфесту) і запуститись без згоди — `scriptEnabled == nil` для `canRun` означає «свій, увімкнено».
    public static func afterImport(_ m: ModuleManifest, _ state: inout ModuleState) {
        state.scriptEnabled = false
        state.everImported = true   // MOD-21a: імпортований лишається «чужим» для «Не питати» і після зміни агентом
        state.agentTrust = nil   // MOD-21a: імпорт поверх свого модуля тієї ж версії не успадковує «Не питати»
    }

    /// Чи застосовувати результат запуску, що вже закінчився: модуль видалили, вимкнули (якщо на старті був увімкнений)
    /// або вимкнули його скрипт посеред запуску — записи відкидаємо, як при зміні бази.
    public static func keepsResult(_ m: ModuleManifest, before: ModuleState?, after: ModuleState?, exists: Bool) -> Bool {
        guard exists, canRun(m, state: after) else { return false }
        if before?.enabled == true, after?.enabled != true { return false }
        return true
    }

    /// Запуск ззовні — `lebase://module/sync` (його шле `lebase-mcp`, але може й будь-яке посилання): лише ввімкнений модуль
    /// не на паузі синку. Виняток — модуль, який зараз будує агент: «Увімкнути» людина натисне після перевірки.
    public static func canRunFromLink(_ m: ModuleManifest, state: ModuleState?, creating: Bool) -> Bool {
        guard canRun(m, state: state) else { return false }
        if creating { return true }
        return state?.enabled == true && state?.syncPaused != true
    }

    public static let offNote = "Скрипт цього модуля вимкнено — увімкни його в налаштуваннях модуля"
    public static let moduleOffNote = "Модуль вимкнено або його синк на паузі — увімкни модуль чи зніми паузу в його налаштуваннях"
    /// Причина в підсумку запуску, якого не було, бо скрипт вимкнено.
    public static let offReason = "disabled"

    /// Рядки картки імпорту (`MOD-11a`): куди скрипт ходить і що він вимкнений до явного ввімкнення.
    public static func importLines(_ m: ModuleManifest) -> [String] {
        guard m.isScriptSync else { return [] }
        var out: [String] = []
        if m.net.isOn { out.append("скрипт ходить у мережу: \(m.net.label)") }
        out.append("скрипт вимкнено до твого «Увімкнути» в налаштуваннях модуля")
        let keys = m.declaredSecrets.map(\.title)
        if !keys.isEmpty { out.append("скрипту потрібні ключі (\(keys.joined(separator: ", "))) — введеш свої після встановлення") }
        return out
    }
}

/// «Полагодити з агентом»: що робити зі збоєм скрипта і яке прохання піде в тред модуля.
public enum ModuleScriptFix {
    /// Автолагодження — не частіше разу на добу на модуль.
    public static let autoGap: TimeInterval = 24 * 3600

    /// Чи ставити агенту хід «полагодь скрипт» самим: запуск за розкладом, повтори вичерпано (✗, не ↻), причина — сам скрипт
    /// чи джерело (не ключ і не мережа), людина не вимкнула «Лагодити агентом», сьогодні ще не лагодили, іншої зміни модуля немає.
    public static func autoFixDue(_ e: ModuleSyncEntry, scheduled: Bool, enabled: Bool?, lastFixAt: Date?, changePending: Bool,
                                  now: Date = Date()) -> Bool {
        guard scheduled, enabled != false, !changePending, e.status == .error, case .agent? = action(for: e) else { return false }
        if let last = lastFixAt, now.timeIntervalSince(last) < autoGap { return false }
        return true
    }

    public enum Action: Equatable, Sendable {
        /// Бракує ключа — відкрити налаштування модуля.
        case addSecret
        /// Немає мережі — нічого не пропонуємо.
        case wait
        /// Зламаний скрипт чи змінилось джерело — прохання агенту.
        case agent(String)
    }

    public static func action(for e: ModuleSyncEntry?) -> Action? {
        guard let e, e.by == "script", !e.ok else { return nil }
        switch e.reason {
        case "secret": return .addSecret
        case "offline": return .wait
        case "helper", ModuleScriptGate.offReason: return nil
        default: return .agent(request(e))
        }
    }

    /// Прохання одним рядком (тред модуля показує його як моє повідомлення): помилка і кінець журналу запуску.
    public static func request(_ e: ModuleSyncEntry) -> String {
        let tail = (e.log ?? []).suffix(5).map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " · ")
        let log = tail.isEmpty ? "" : " Журнал: \(String(tail.prefix(400)))"
        return "Полагодь скрипт оновлення даних: останній запуск упав — «\(e.note.replacingOccurrences(of: "\n", with: " "))».\(log)"
    }
}


/// Рядки з потоку байтів з обмеженням довжини: `bytes.lines` збирав би в памʼять рядок будь-якого розміру.
public struct CappedLines<Base: AsyncSequence & Sendable>: AsyncSequence where Base.Element == UInt8 {
    public typealias Element = String
    public struct TooLong: Error {}
    let base: Base
    let cap: Int
    public init(_ base: Base, cap: Int) { self.base = base; self.cap = cap }

    public struct AsyncIterator: AsyncIteratorProtocol {
        var it: Base.AsyncIterator
        let cap: Int
        var done = false
        public mutating func next() async throws -> String? {
            guard !done else { return nil }
            var buf = Data()
            while let b = try await it.next() {
                if b == 10 { return String(decoding: buf, as: UTF8.self) }
                buf.append(b)
                if buf.count > cap { done = true; throw TooLong() }
            }
            done = true
            return buf.isEmpty ? nil : String(decoding: buf, as: UTF8.self)
        }
    }
    public func makeAsyncIterator() -> AsyncIterator { AsyncIterator(it: base.makeAsyncIterator(), cap: cap) }
}

/// Процес помічника для `onCancel` (той викликається з іншого потоку).
final class ProcessBox: @unchecked Sendable {
    private let p: Process
    init(_ p: Process) { self.p = p }
    func stop() { if p.isRunning { p.terminate() } }
}
