import Foundation
import Testing
@testable import ZvodCore

/// Скрипт синку модуля (docs/specs/module-scripts.md): межі, виклики `lebase.*`, запуск помічника, розклад, журнал.
@Suite struct ModuleScriptTests {
    func manifest(network: String = #"["api.example.com"]"#, extra: String = "") throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data("""
        {"id": "rates", "name": "Курс", "version": 1, "apiVersion": 1, "placement": {"tab": true},
         "reads": ["notes/**"], "writes": ["rates/**"], "network": \(network),
         "secrets": [{"id": "token", "title": "API-ключ", "hint": "Settings → API"}],
         "sync": {"by": "script", "every": "1h"}\(extra)}
        """.utf8))
    }

    func tmp() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("script-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func write(_ root: URL, _ rel: String, _ text: String) throws {
        let u = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
    }

    /// Помічник з тієї ж збірки, що й тести (`swift test` збирає всі таргети).
    var helper: URL? {
        var dir = Bundle(for: Marker.self).bundleURL
        for _ in 0..<6 {
            let c = dir.appendingPathComponent("LebaseScript")
            if FileManager.default.isExecutableFile(atPath: c.path) { return c }
            dir = dir.deletingLastPathComponent()
        }
        return nil
    }
    final class Marker {}

    func host(_ m: ModuleManifest, root: URL, secrets: [String: String] = [:],
              fetch: @escaping ModuleScriptHost.Fetch = { _, _ in .ok(status: 200, headers: [:], body: Data("{}".utf8)) }) -> ModuleScriptHost {
        ModuleScriptHost(manifest: m, lebase: root, secret: { secrets[$0] }, fetch: fetch)
    }

    func text(_ r: ModuleScriptHost.Reply) -> String {
        switch r { case .value(let v): return "value:\(v)"; case .error(let e): return "error:\(e)" }
    }

    // MARK: Мережа

    @Test func urlOnlyHttpsToDeclaredDomains() throws {
        let m = try manifest()
        func ok(_ u: String) -> Bool { if case .success = ModuleScriptPolicy.url(u, manifest: m) { return true }; return false }
        #expect(ok("https://api.example.com/v1/rates?x=1"))
        #expect(ok("https://api.example.com:443/v1"))
        #expect(!ok("http://api.example.com/v1"))                 // лише https
        #expect(!ok("https://evil.example.org/v1"))               // чужий домен
        #expect(!ok("https://sub.api.example.com/"))              // піддомен — лише якщо записано *.domain
        #expect(!ok("https://api.example.com.evil.org/"))
        #expect(!ok("https://user:pass@api.example.com/"))
        #expect(!ok("https://api.example.com:8443/"))
        #expect(!ok("https://localhost/"))
        #expect(!ok("https://127.0.0.1/"))
        #expect(!ok("https://192.168.1.10/"))
        #expect(!ok("https://printer.local/"))
        #expect(!ok("file:///etc/passwd"))
        #expect(!ok("не адреса"))
    }

    @Test func wildcardAndNetworkModes() throws {
        let wild = try manifest(network: #"["*.example.com"]"#)
        if case .failure = ModuleScriptPolicy.url("https://a.example.com/x", manifest: wild) { Issue.record("піддомен за *.domain має проходити") }
        // `network: true` скрипту не діє — потрібен список; без мережі — fetch завжди відмова.
        for n in ["true", "false"] {
            let m = try manifest(network: n)
            if case .success = ModuleScriptPolicy.url("https://api.example.com/", manifest: m) { Issue.record("network \(n) не має пускати скрипт") }
        }
        #expect(ModuleScriptPolicy.problems(try manifest(network: "true")).contains { $0.contains("список доменів") })
    }

    @Test func redirectOnlyToAllowed() throws {
        let m = try manifest()
        #expect(ModuleScriptPolicy.allowsRedirect(to: URL(string: "https://api.example.com/next")!, manifest: m))
        #expect(!ModuleScriptPolicy.allowsRedirect(to: URL(string: "https://evil.org/next")!, manifest: m))
        #expect(!ModuleScriptPolicy.allowsRedirect(to: URL(string: "http://api.example.com/next")!, manifest: m))
    }

    // MARK: Файли

    @Test func pathsStayInsideModule() throws {
        let m = try manifest()
        #expect(ModuleScriptPolicy.canWrite("rates/today.md", manifest: m))
        #expect(ModuleScriptPolicy.canWrite(".lebase/modules/rates/data/raw.json", manifest: m))   // сирі дані — без запису в writes
        #expect(ModuleScriptPolicy.canRead("notes/a.md", manifest: m))
        #expect(!ModuleScriptPolicy.canWrite("notes/a.md", manifest: m))                           // reads — лише читати
        #expect(!ModuleScriptPolicy.canWrite("tasks.md", manifest: m))
        #expect(!ModuleScriptPolicy.canWrite("rates/../tasks.md", manifest: m))
        #expect(!ModuleScriptPolicy.canWrite("/etc/hosts", manifest: m))
        #expect(!ModuleScriptPolicy.canRead(".git/config", manifest: m))
        #expect(!ModuleScriptPolicy.canRead(".lebase/config.json", manifest: m))
        #expect(!ModuleScriptPolicy.canWrite(".lebase/modules/rates/manifest.json", manifest: m))  // свій код скрипт не переписує
        #expect(!ModuleScriptPolicy.canWrite(".lebase/modules/rates/sync.js", manifest: m))
        #expect(!ModuleScriptPolicy.canWrite(".lebase/modules/other/data/x.json", manifest: m))    // чужий модуль
        #expect(!ModuleScriptPolicy.canWrite(".lebase/modules/rates/data/../manifest.json", manifest: m))
        #expect(!ModuleScriptPolicy.canWrite(".lebase/modules/rates/data", manifest: m))
    }

    @Test func privateZoneIsNeverReadable() throws {
        let old = PrivatePaths.current
        PrivatePaths.current = ["me/med"]
        defer { PrivatePaths.current = old }
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data("""
        {"id": "m", "name": "M", "version": 1, "apiVersion": 1, "placement": {"tab": true}, "reads": ["me/**"], "writes": ["me/**"],
         "sync": {"by": "script"}}
        """.utf8))
        #expect(ModuleScriptPolicy.canRead("me/notes.md", manifest: m))
        #expect(!ModuleScriptPolicy.canRead("me/med/analiz.md", manifest: m))
        #expect(!ModuleScriptPolicy.canWrite("me/med/analiz.md", manifest: m))
    }

    @Test func scriptFileMustLiveInModuleFolder() throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent(".lebase/modules/rates")
        try write(root, ".lebase/modules/rates/sync.js", "return {}")
        #expect(ModuleScriptPolicy.scriptURL(try manifest(), folder: folder)?.lastPathComponent == "sync.js")
        for bad in ["../other/sync.js", "/tmp/x.js", "sync.sh", "a\\\\b.js"] {
            let m = try JSONDecoder().decode(ModuleManifest.self, from: Data("""
            {"id": "rates", "name": "Курс", "version": 1, "apiVersion": 1, "placement": {"tab": true}, "reads": [], "writes": [],
             "sync": {"by": "script", "script": "\(bad)"}}
            """.utf8))
            #expect(ModuleScriptPolicy.scriptURL(m, folder: folder) == nil)
            #expect(!ModuleScriptPolicy.problems(m).isEmpty)
        }
        // Модуль із синком агентом скриптових вимог не має.
        let agent = try JSONDecoder().decode(ModuleManifest.self, from: Data("""
        {"id": "a", "name": "A", "version": 1, "apiVersion": 1, "placement": {"tab": true}, "reads": [], "writes": [], "network": true,
         "sync": {"every": "1d"}}
        """.utf8))
        #expect(ModuleScriptPolicy.problems(agent).isEmpty && !agent.isScriptSync)
    }

    @Test func secretIds() throws {
        #expect(ModuleScriptPolicy.validSecretId("token") && ModuleScriptPolicy.validSecretId("api_key-2"))
        #expect(!ModuleScriptPolicy.validSecretId("API Key") && !ModuleScriptPolicy.validSecretId("") && !ModuleScriptPolicy.validSecretId("../x"))
        #expect(ModuleScriptPolicy.keychainService(module: "rates") == "app.lebase.module.rates")
        let m = try manifest(extra: "")
        #expect(m.declaredSecrets.map(\.id) == ["token"])
    }

    // MARK: Виклики

    @Test func hostBuffersWritesAndReadsThemBack() async throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        try write(root, "rates/today.md", "старе")
        let h = host(try manifest(), root: root)
        #expect(text(await h.handle(op: "read", args: ["path": "rates/today.md"])) == "value:старе")
        #expect(text(await h.handle(op: "write", args: ["path": "rates/today.md", "text": "нове"])) == "value:true")
        #expect(text(await h.handle(op: "write", args: ["path": ".lebase/modules/rates/data/raw.json", "text": "{}"])) == "value:true")
        // До кінця запуску на диску нічого не міняється, а скрипт бачить свій запис.
        #expect(try String(contentsOf: root.appendingPathComponent("rates/today.md"), encoding: .utf8) == "старе")
        #expect(text(await h.handle(op: "read", args: ["path": "rates/today.md"])) == "value:нове")
        #expect(text(await h.handle(op: "write", args: ["path": "tasks.md", "text": "x"])).hasPrefix("error:запис заборонено"))
        #expect(text(await h.handle(op: "read", args: ["path": ".git/config"])).hasPrefix("error:немає доступу"))
        #expect(h.writes.map(\.path) == ["rates/today.md", ".lebase/modules/rates/data/raw.json"])
        // Застосування: пишеться лише змінене.
        let first = ModuleScriptRunner.apply(h.writes, lebase: root)
        #expect(first.changed.count == 2)
        #expect(ModuleScriptRunner.apply(h.writes, lebase: root).changed.isEmpty)
        #expect(try String(contentsOf: root.appendingPathComponent("rates/today.md"), encoding: .utf8) == "нове")
    }

    @Test func hostListsOnlyAllowed() async throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        try write(root, "rates/a.md", "a"); try write(root, "tasks.md", "t"); try write(root, "notes/n.md", "n")
        let h = host(try manifest(), root: root)
        _ = await h.handle(op: "write", args: ["path": "rates/b.md", "text": "b"])
        #expect(text(await h.handle(op: "list", args: ["path": "rates"])).contains("rates/a.md"))
        #expect(text(await h.handle(op: "list", args: ["path": "rates"])).contains("rates/b.md"))   // і ще не записане
        let top = text(await h.handle(op: "list", args: ["path": ""]))
        #expect(top.contains("rates") && top.contains("notes") && !top.contains("tasks.md"))
    }

    @Test func secretsAreScopedAndRedacted() async throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        let h = host(try manifest(), root: root, secrets: ["token": "sk-live-12345", "other": "zzz"])
        #expect(text(await h.handle(op: "secret", args: ["id": "token"])) == "value:sk-live-12345")
        #expect(text(await h.handle(op: "secret", args: ["id": "other"])).hasPrefix("error:"))   // не оголошений у secrets
        _ = await h.handle(op: "log", args: ["text": "ключ sk-live-12345 працює"])
        #expect(h.log == ["ключ ••• працює"])
        #expect(h.redact("401 for sk-live-12345") == "401 for •••")
        // Ключа немає — null і позначка «бракує ключа».
        let empty = host(try manifest(), root: root)
        #expect(text(await empty.handle(op: "secret", args: ["id": "token"])) == "value:<null>")
        #expect(empty.missingSecret == "token")
    }

    @Test func fetchLimitsAndRefusals() async throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        var seen: [URLRequest] = []
        let h = host(try manifest(), root: root) { req, redirect in
            seen.append(req)
            #expect(!redirect(URL(string: "https://evil.org/")!))
            return .ok(status: 200, headers: ["content-type": "application/json"], body: Data(#"{"ok":1}"#.utf8))
        }
        #expect(text(await h.handle(op: "fetch", args: ["url": "http://api.example.com/x"])).hasPrefix("error:fetch: лише https"))
        #expect(text(await h.handle(op: "fetch", args: ["url": "https://evil.org/x"])).contains("немає в network"))
        #expect(seen.isEmpty && h.requests == 0)   // відмова не доходить до мережі і не рахується
        let r = await h.handle(op: "fetch", args: ["url": "https://api.example.com/x", "method": "post", "headers": ["X-Key": "k", "Cookie": "a=b"], "body": "{}"])
        guard case .value(let v) = r, let d = v as? [String: Any] else { Issue.record("fetch мав пройти"); return }
        #expect(d["status"] as? Int == 200 && d["ok"] as? Bool == true && d["body"] as? String == #"{"ok":1}"#)
        #expect(seen.first?.httpMethod == "POST" && seen.first?.value(forHTTPHeaderField: "X-Key") == "k")
        #expect(seen.first?.value(forHTTPHeaderField: "Cookie") == nil)
        for _ in 1..<ModuleScriptPolicy.maxRequests { _ = await h.handle(op: "fetch", args: ["url": "https://api.example.com/x"]) }
        #expect(text(await h.handle(op: "fetch", args: ["url": "https://api.example.com/x"])).contains("забагато запитів"))
    }

    @Test func fetchTooBigAndOffline() async throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        let big = host(try manifest(), root: root) { _, _ in .ok(status: 200, headers: [:], body: Data(count: ModuleScriptPolicy.maxResponseBytes + 1)) }
        #expect(text(await big.handle(op: "fetch", args: ["url": "https://api.example.com/x"])).contains("завелика"))
        let off = host(try manifest(), root: root) { _, _ in .failed("немає мережі", offline: true) }
        #expect(text(await off.handle(op: "fetch", args: ["url": "https://api.example.com/x"])).hasPrefix("error:fetch:"))
        #expect(off.offline)
    }

    @Test func writeBudget() async throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        let h = host(try manifest(), root: root)
        let chunk = String(repeating: "a", count: ModuleScriptPolicy.maxWrittenBytes / 2 + 1)
        #expect(text(await h.handle(op: "write", args: ["path": "rates/a.md", "text": chunk])) == "value:true")
        #expect(text(await h.handle(op: "write", args: ["path": "rates/b.md", "text": chunk])).contains("забагато записано"))
    }

    // MARK: Запуск у помічнику (наскрізно)

    func run(_ script: String, m: ModuleManifest? = nil, secrets: [String: String] = [:], timeout: TimeInterval = 20,
             fetch: @escaping ModuleScriptHost.Fetch = { _, _ in .ok(status: 200, headers: [:], body: Data(#"{"rate": 41.5}"#.utf8)) })
    async throws -> (ModuleScriptOutcome, URL) {
        let root = try tmp()
        let man = try m ?? manifest()
        try write(root, ".lebase/modules/rates/sync.js", script)
        let h = try #require(helper, "немає бінаря LebaseScript поруч з тестами")
        let o = await ModuleScriptRunner.run(manifest: man, folder: root.appendingPathComponent(".lebase/modules/rates"), lebase: root, helper: h,
                                             settings: ["perDay": .number(5)], secret: { secrets[$0] }, fetch: fetch, timeout: timeout)
        return (o, root)
    }

    @Test func scriptFetchesAndWrites() async throws {
        let (o, root) = try await run("""
        const key = await lebase.secret("token");
        const r = await lebase.fetch("https://api.example.com/rate", { headers: { "X-API-KEY": key } });
        if (!r.ok) throw new Error("API " + r.status);
        const d = await r.json();
        await lebase.write("rates/today.md", "# Курс\\n\\n- USD " + d.rate + " (" + lebase.settings.perDay + ")\\n");
        await lebase.write(".lebase/modules/rates/data/raw.json", JSON.stringify(d));
        lebase.log("курс", d.rate);
        return { note: "оновлено 1" };
        """, secrets: ["token": "sk-live-12345"])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(o.ok && o.note == "оновлено 1" && o.reason == nil)
        #expect(o.log == ["курс 41.5"] && o.requests == 1)
        #expect(o.writes.map(\.path) == ["rates/today.md", ".lebase/modules/rates/data/raw.json"])
        #expect(o.writes.first?.text == "# Курс\n\n- USD 41.5 (5)\n")
        // Нічого не на диску, доки аппка не застосує.
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("rates/today.md").path))
    }

    @Test func thrownErrorAndMissingSecret() async throws {
        let (o, root) = try await run("""
        const key = await lebase.secret("token");
        if (!key) throw new Error("Додай API-ключ у налаштуваннях модуля");
        return {};
        """)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!o.ok && o.reason == .secret && o.note == "Додай API-ключ у налаштуваннях модуля" && o.writes.isEmpty)
    }

    @Test func failedScriptWritesNothingAndHidesSecret() async throws {
        let (o, root) = try await run("""
        const key = await lebase.secret("token");
        await lebase.write("rates/today.md", "половина");
        const r = await lebase.fetch("https://api.example.com/rate");
        throw new Error("API 401 for key " + key);
        """, secrets: ["token": "sk-live-12345"], fetch: { _, _ in .ok(status: 401, headers: [:], body: Data()) })
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!o.ok && o.reason == .script && o.writes.isEmpty)
        #expect(o.note == "API 401 for key •••")
    }

    @Test func refusedCallsRejectButScriptContinues() async throws {
        let (o, root) = try await run("""
        let refused = 0;
        try { await lebase.write("tasks.md", "x"); } catch (e) { refused++; lebase.log(e.message); }
        try { await lebase.fetch("https://evil.org/"); } catch (e) { refused++; }
        try { await lebase.fetch("http://api.example.com/"); } catch (e) { refused++; }
        try { await lebase.read(".git/config"); } catch (e) { refused++; }
        await lebase.write("rates/ok.md", "так");
        return { note: "відмов: " + refused };
        """)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(o.ok && o.note == "відмов: 4" && o.writes.map(\.path) == ["rates/ok.md"])
        #expect(o.log.first?.contains("запис заборонено") == true)
    }

    @Test func noAccessToAnythingButLebase() async throws {
        let (o, root) = try await run("""
        const has = n => typeof globalThis[n] !== "undefined";
        return { note: ["fetch", "XMLHttpRequest", "require", "process", "setTimeout", "importScripts", "__call", "__script"].filter(has).join(",") || "чисто" };
        """)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(o.ok && o.note == "чисто")
    }

    @Test func syntaxErrorIsAFailure() async throws {
        let (o, root) = try await run("const = ;")
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!o.ok && o.reason == .script && !o.note.isEmpty)
    }

    @Test func infiniteLoopIsKilled() async throws {
        let started = Date()
        let (o, root) = try await run("while (true) {}", timeout: 1.5)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!o.ok && o.reason == .timeout && o.note.contains("зупинено"))
        #expect(Date().timeIntervalSince(started) < 10)
    }

    /// 21.11: скрипт чекав відповіді на fetch, коли тайм-аут зупинив помічник; відповідь ішла в мертвий канал — SIGPIPE
    /// вбивав усю аппку (і вбив би цей тестовий процес). Тепер — звичайний тайм-аут.
    @Test func slowFetchAfterTimeoutDoesNotKillProcess() async throws {
        let (o, root) = try await run("""
        for (let i = 0; i < 5; i++) { await lebase.fetch("https://api.example.com/rate"); }
        return { note: "ok" };
        """, timeout: 1.0, fetch: { _, _ in
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            return .ok(status: 200, headers: [:], body: Data("{}".utf8))
        })
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!o.ok && o.reason == .timeout)
        try await Task.sleep(nanoseconds: 800_000_000)   // відповідь на fetch приходить уже після зупинки помічника
    }

    @Test func neverResolvingScriptIsKilled() async throws {
        let (o, root) = try await run("await new Promise(() => {});", timeout: 1.5)
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(!o.ok && o.reason == .timeout)
    }

    @Test func cancelStopsHelper() async throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent(".lebase/modules/rates")
        try write(root, ".lebase/modules/rates/sync.js", "return {}")
        let man = try manifest()
        let started = Date()
        // `cat` повторює рядок скрипту і далі чекає вводу — зупинить лише скасування (модуль вимкнули посеред запуску).
        let t = Task { await ModuleScriptRunner.run(manifest: man, folder: folder, lebase: root, helper: URL(fileURLWithPath: "/bin/cat"),
                                                    secret: { _ in nil }, fetch: { _, _ in .failed("x", offline: false) }, timeout: 30) }
        try await Task.sleep(nanoseconds: 400_000_000)
        t.cancel()
        let o = await t.value
        #expect(!o.ok && o.note == ModuleScriptRunner.stoppedNote)
        #expect(Date().timeIntervalSince(started) < 5)
    }

    @Test func missingScriptOrHelper() async throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent(".lebase/modules/rates")
        let noFile = await ModuleScriptRunner.run(manifest: try manifest(), folder: folder, lebase: root, helper: URL(fileURLWithPath: "/usr/bin/true"),
                                                  secret: { _ in nil }, fetch: { _, _ in .failed("x", offline: false) })
        #expect(!noFile.ok && noFile.reason == .script && noFile.note.contains("sync.js"))
        try write(root, ".lebase/modules/rates/sync.js", "return {}")
        let noHelper = await ModuleScriptRunner.run(manifest: try manifest(), folder: folder, lebase: root, helper: root.appendingPathComponent("nope"),
                                                    secret: { _ in nil }, fetch: { _, _ in .failed("x", offline: false) })
        #expect(!noHelper.ok && noHelper.reason == .helper)
    }

    // MARK: Розклад і журнал

    func entry(_ minutesAgo: Double, by: String, status: ModuleSyncEntry.Status = .ok, files: Int = 0, now: Date) -> ModuleSyncEntry {
        ModuleSyncEntry(at: now.addingTimeInterval(-minutesAgo * 60), status: status, files: files, by: by)
    }

    @Test func scriptScheduleIgnoresAgentEntries() {
        let now = Date()
        // Агент опрацьовував 5 хв тому, скрипт — 2 год тому: скрипту (щогодини) пора.
        let log = [entry(5, by: "agent", now: now), entry(120, by: "script", files: 1, now: now)]
        #expect(ModuleSync.isScriptDue(every: "1h", log: log, now: now))
        #expect(!ModuleSync.isScriptDue(every: "1h", log: [entry(10, by: "script", now: now)], now: now))
        #expect(!ModuleSync.isScriptDue(every: "manual", log: [], now: now))
    }

    @Test func scheduleToleratesTickLag() {
        // Таймер раз на хвилину, запис журналу — на секунду пізніше: 4 хв 59 с після минулого запуску — уже пора (інакше 5 хв ставали 6).
        let now = Date()
        func at(_ sec: Double) -> [ModuleSyncEntry] { [ModuleSyncEntry(at: now.addingTimeInterval(-sec), status: .ok, by: "script")] }
        #expect(ModuleSync.isScriptDue(every: "5m", log: at(299), now: now))
        #expect(!ModuleSync.isScriptDue(every: "5m", log: at(239), now: now))
        #expect(ModuleSync.isDue(every: "1h", log: at(3599), now: now))
    }

    @Test func thenRunsOnlyWhenScriptBroughtNew() {
        let now = Date()
        let daily = ModuleManifest.Sync(every: "1h", by: "script")
        var withThen = daily
        withThen.then = .init(prompt: "напиши, що зависло")
        #expect(!ModuleSync.isThenDue(daily, log: [entry(1, by: "script", files: 2, now: now)], now: now))            // змішаного режиму немає
        #expect(ModuleSync.isThenDue(withThen, log: [entry(1, by: "script", files: 2, now: now)], now: now))          // перше опрацювання
        #expect(!ModuleSync.isThenDue(withThen, log: [entry(1, by: "script", files: 0, now: now)], now: now))         // скрипт нічого не приніс
        #expect(!ModuleSync.isThenDue(withThen, log: [entry(1, by: "script", status: .error, files: 1, now: now)], now: now))
        // Нове є, але агент уже ходив сьогодні — чекає свого інтервалу (типово доба).
        let recent = [entry(1, by: "script", files: 1, now: now), entry(60, by: "agent", now: now), entry(90, by: "script", files: 1, now: now)]
        #expect(!ModuleSync.isThenDue(withThen, log: recent, now: now))
        let old = [entry(1, by: "script", files: 1, now: now), entry(25 * 60, by: "agent", now: now)]
        #expect(ModuleSync.isThenDue(withThen, log: old, now: now))
        // Нового після ходу агента немає — порожній хід не запускаємо, скільки б часу не минуло.
        #expect(!ModuleSync.isThenDue(withThen, log: [entry(25 * 60, by: "agent", now: now), entry(26 * 60, by: "script", files: 1, now: now)], now: now))
        withThen.then?.every = "each"
        #expect(ModuleSync.isThenDue(withThen, log: recent, now: now))
        withThen.then?.every = "manual"
        #expect(!ModuleSync.isThenDue(withThen, log: old, now: now))
    }

    @Test func thenPromptForbidsSource() throws {
        let m = try manifest(extra: "")
        let p = ModuleSync.thenPrompt(m)
        #expect(ModuleSync.moduleId(inPrompt: p) == "rates")
        #expect(p.contains("У джерело сам НЕ ходи") && p.contains(".lebase/modules/rates/data/"))
        #expect(ModuleSync.whoLabel(m) == "скрипт")
    }

    @Test func journalEntryFromScriptRun() {
        let policy = ModuleSync.ErrorPolicy(retries: 3, notify: true)
        let ok = ModuleSyncLog.entry(script: .init(ok: true, note: "", log: ["a"], duration: 1.2), changed: 2, bytes: 900, log: [], policy: policy, scheduled: true)
        #expect(ok.status == .ok && ok.by == "script" && ok.note == "оновлено" && ok.files == 2 && ok.reason == nil && ok.log == ["a"])
        #expect(ModuleSyncLog.entry(script: .init(ok: true, note: ""), changed: 0, bytes: 0, log: [], policy: policy, scheduled: true).note == "без змін")
        let broken = ModuleSyncLog.entry(script: .init(ok: false, note: "API 500", reason: .script), changed: 0, bytes: 0, log: [], policy: policy, scheduled: true)
        #expect(broken.status == .retry && broken.reason == "script")
        // Вручну — без повторів; немає ключа — повтор не допоможе.
        #expect(ModuleSyncLog.entry(script: .init(ok: false, note: "API 500", reason: .script), changed: 0, bytes: 0, log: [], policy: policy, scheduled: false).status == .error)
        #expect(ModuleSyncLog.entry(script: .init(ok: false, note: "Додай ключ", reason: .secret), changed: 0, bytes: 0, log: [], policy: policy, scheduled: true).status == .error)
    }

    @Test func journalEntryRoundTripsNewFields() throws {
        var e = ModuleSyncEntry(at: Date(timeIntervalSince1970: 1_800_000_000), status: .error, note: "API 500", by: "script")
        e.reason = "script"; e.log = ["рядок"]
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        #expect(try dec.decode(ModuleSyncEntry.self, from: enc.encode(e)) == e)
        // Старий рядок журналу без нових полів читається.
        let old = try dec.decode(ModuleSyncEntry.self, from: Data(#"{"at":"2026-11-10T10:00:00Z","status":"ok","files":1,"bytes":10,"note":"ок","by":"agent"}"#.utf8))
        #expect(old.reason == nil && old.log == nil)
    }

    // MARK: Крок 2: імпортований скрипт і автолагодження

    @Test func importedScriptIsOffUntilEnabled() throws {
        let m = try manifest()
        var st = ModuleState(id: "rates", enabled: true)
        #expect(ModuleScriptGate.canRun(m, state: nil) && ModuleScriptGate.canRun(m, state: st))   // свій модуль
        ModuleScriptGate.afterImport(m, &st)
        #expect(st.scriptEnabled == false && !ModuleScriptGate.canRun(m, state: st))
        st.scriptEnabled = true
        #expect(ModuleScriptGate.canRun(m, state: st))
        // Заміна новою версією знову вимикає скрипт: людина ще не бачила, куди він тепер ходить.
        ModuleScriptGate.afterImport(m, &st)
        #expect(!ModuleScriptGate.canRun(m, state: st))
        // Модуль без скрипта теж: якщо згодом стане скриптовим — скрипт не запуститься без згоди.
        let agent = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id": "a", "name": "A", "version": 1, "apiVersion": 1, "placement": {"tab": true}, "reads": [], "writes": [], "sync": {"every": "1d"}}"#.utf8))
        var ast = ModuleState(id: "a")
        ModuleScriptGate.afterImport(agent, &ast)
        #expect(ast.scriptEnabled == false && !ModuleScriptGate.canRun(agent, state: ast))
        let became = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id": "a", "name": "A", "version": 2, "apiVersion": 1, "placement": {"tab": true}, "reads": [], "writes": [], "sync": {"every": "1d", "by": "script"}}"#.utf8))
        #expect(!ModuleScriptGate.canRun(became, state: ast))
    }

    @Test func scriptStateSurvivesConfigRoundTrip() throws {
        var st = ModuleState(id: "rates", enabled: true)
        st.scriptEnabled = false; st.fixByAgent = false
        let back = try JSONDecoder().decode(ModuleState.self, from: JSONEncoder().encode(st))
        #expect(back.scriptEnabled == false && back.fixByAgent == false)
        // Старий запис конфіга без нових полів читається: свій скрипт працює, лагодження ввімкнене.
        let old = try JSONDecoder().decode(ModuleState.self, from: Data(#"{"id": "rates", "enabled": true, "tab": true, "today": true, "commands": true, "pinned": true}"#.utf8))
        #expect(old.scriptEnabled == nil && old.fixByAgent == nil)
    }

    @Test func importCardLinesForScript() throws {
        let lines = ModuleScriptGate.importLines(try manifest())
        #expect(lines == ["скрипт ходить у мережу: api.example.com",
                          "скрипт вимкнено до твого «Увімкнути» в налаштуваннях модуля",
                          "скрипту потрібні ключі (API-ключ) — введеш свої після встановлення"])
        let local = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id": "m", "name": "M", "version": 1, "apiVersion": 1, "placement": {"tab": true}, "reads": [], "writes": ["m/**"], "sync": {"by": "script"}}"#.utf8))
        #expect(ModuleScriptGate.importLines(local) == ["скрипт вимкнено до твого «Увімкнути» в налаштуваннях модуля"])
        let agent = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id": "a", "name": "A", "version": 1, "apiVersion": 1, "placement": {"tab": true}, "reads": [], "writes": [], "sync": {"every": "1d"}}"#.utf8))
        #expect(ModuleScriptGate.importLines(agent).isEmpty)
    }

    @Test func importReviewWarnsAboutScript() throws {
        let root = try tmp(); defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("pkg")
        try write(folder, "sync.js", "return {}")
        let r = ModuleImportReview.make(manifest: try manifest(), folder: folder, files: ["manifest.json", "sync.js"], lebase: root, existing: nil)
        #expect(r.checks.contains { $0.level == .warn && $0.text == "скрипт вимкнено до твого «Увімкнути» в налаштуваннях модуля" })
        #expect(r.checks.contains { $0.text == "скрипт ходить у мережу: api.example.com" })
        #expect(r.asks.first { $0.kind == "sync" }?.value.contains("скрипт · мережа лише до: api.example.com") == true)
    }

    @Test func autoFixOnlyWhenItCanHelp() {
        let now = Date()
        func e(_ reason: String?, status: ModuleSyncEntry.Status = .error) -> ModuleSyncEntry {
            var x = ModuleSyncEntry(at: now, status: status, note: "API 500", by: "script")
            x.reason = reason
            return x
        }
        func due(_ entry: ModuleSyncEntry, scheduled: Bool = true, enabled: Bool? = nil, last: Date? = nil, pending: Bool = false) -> Bool {
            ModuleScriptFix.autoFixDue(entry, scheduled: scheduled, enabled: enabled, lastFixAt: last, changePending: pending, now: now)
        }
        #expect(due(e("script")) && due(e("timeout")))
        #expect(!due(e("script", status: .retry)))            // ще повторюємо
        #expect(!due(e("script"), scheduled: false))          // ручний запуск — людина сама бачить кнопку
        #expect(!due(e("secret")) && !due(e("offline")) && !due(e("helper")) && !due(e(ModuleScriptGate.offReason)))
        #expect(!due(e("script"), enabled: false))            // «Лагодити агентом» вимкнено
        #expect(!due(e("script"), pending: true))             // у модуля вже є зміна — не перебиваємо
        #expect(!due(e("script"), last: now.addingTimeInterval(-3600)))          // сьогодні вже лагодили
        #expect(due(e("script"), last: now.addingTimeInterval(-25 * 3600)))
        #expect(!due(e(nil, status: .ok)))
    }

    @Test func fixActionByReason() {
        func e(_ reason: String?, by: String = "script", status: ModuleSyncEntry.Status = .error) -> ModuleSyncEntry {
            var x = ModuleSyncEntry(at: Date(), status: status, note: "API 500: Internal", by: by)
            x.reason = reason; x.log = ["крок 1", "крок 2"]
            return x
        }
        #expect(ModuleScriptFix.action(for: e("secret")) == .addSecret)
        #expect(ModuleScriptFix.action(for: e("offline")) == .wait)
        #expect(ModuleScriptFix.action(for: e("helper")) == nil)
        #expect(ModuleScriptFix.action(for: e("script", status: .ok)) == nil)
        #expect(ModuleScriptFix.action(for: e("script", by: "agent")) == nil)
        guard case .agent(let req)? = ModuleScriptFix.action(for: e("timeout")) else { Issue.record("має бути прохання агенту"); return }
        #expect(req.contains("API 500: Internal") && req.contains("крок 1 · крок 2") && !req.contains("\n"))
    }

    @Test func resultDroppedWhenModuleTurnedOffMidRun() throws {
        let m = try manifest()
        let on = ModuleState(id: "rates", enabled: true)
        var off = on; off.enabled = false
        var scriptOff = on; scriptOff.scriptEnabled = false
        #expect(ModuleScriptGate.keepsResult(m, before: on, after: on, exists: true))
        #expect(!ModuleScriptGate.keepsResult(m, before: on, after: off, exists: true))
        #expect(!ModuleScriptGate.keepsResult(m, before: on, after: scriptOff, exists: true))
        #expect(!ModuleScriptGate.keepsResult(m, before: on, after: on, exists: false))
        // Ще не ввімкнений на старті (новий модуль) — вимкненість не причина відкидати.
        #expect(ModuleScriptGate.keepsResult(m, before: nil, after: nil, exists: true))
    }

    @Test func bridgeSymlinkOutsideBaseEscapes() throws {
        let base = try tmp(), outside = try tmp()
        try FileManager.default.createDirectory(at: base.appendingPathComponent("rates"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: base.appendingPathComponent("rates/link"), withDestinationURL: outside)
        #expect(ModuleAPI.escapesBase(base.appendingPathComponent("rates/link/x.md"), root: base))
        #expect(!ModuleAPI.escapesBase(base.appendingPathComponent("rates/new.md"), root: base))
    }

    @Test func moduleNoticeTitleAndLimit() {
        #expect(ModuleNotice.title(module: "Англійська", title: "10 слів") == "Англійська · 10 слів")
        #expect(ModuleNotice.title(module: "Англійська", title: nil) == "Англійська")
        #expect(ModuleNotice.title(module: "Англійська", title: "Англійська") == "Англійська")
        let now = Date()
        let recent = (0..<3).map { now.addingTimeInterval(TimeInterval(-60 * $0)) }
        #expect(!ModuleNotice.allow(sent: recent, now: now))
        #expect(ModuleNotice.allow(sent: recent.map { $0.addingTimeInterval(-3700) }, now: now))
        #expect(NoticeCategory.response(category: "", action: "x", thread: nil, commit: nil, text: nil, module: "eng") == .openModule("eng"))
    }
}
