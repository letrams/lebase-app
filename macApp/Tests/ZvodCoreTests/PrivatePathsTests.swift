import Testing
import Foundation
@testable import ZvodCore

/// Безпека приватної зони: шляхи з налаштувань доходять до кожного споживача, а порожній/битий конфіг не відкриває приватне.
/// `.serialized`: `PrivatePaths.current` — глобальне; інші сюїти покладаються лише на `me/med`, тож ставимо надмножину.
@Suite(.serialized) struct PrivatePathsTests {
    private func tmp() throws -> URL {
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-priv-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private func write(_ root: URL, _ rel: String, _ text: String = "# x\n") throws {
        let u = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: u, atomically: true, encoding: .utf8)
    }

    @Test func resolveFallsBackToDefault() {
        #expect(PrivatePaths.resolve(nil) == ["me/med"])
        #expect(PrivatePaths.resolve([]) == ["me/med"])
        #expect(PrivatePaths.resolve(["", "/", " ", "..", "../etc", "me/../x", "./"]) == ["me/med"])
        #expect(PrivatePaths.resolve(["/me/health/", "me/health", "work/секрети"]) == ["me/health", "work/секрети"])
    }

    @Test func containsIgnoresCaseDotsAndSlashes() {
        let z = ["me/health"]
        for p in ["me/health", "me/health/a.md", "Me/Health/a.md", "./me/health/a.md", "me//health/a.md", "/me/health/x", "me/./health/x"] {
            #expect(PrivatePaths.contains(p, in: z), "\(p)")
        }
        for p in ["me/healthy.md", "me/a.md", "health/a.md", "me"] { #expect(!PrivatePaths.contains(p, in: z), "\(p)") }
        // NFD («й» розкладене) — той самий шлях.
        #expect(PrivatePaths.contains("work/секрети/x.md".decomposedStringWithCanonicalMapping, in: ["work/секрети"]))
    }

    @Test func configDecodesAndBrokenValueDoesNotBreakConfig() throws {
        let ok = try JSONDecoder().decode(LebaseConfig.self, from: Data(#"{"private_paths": ["me/health"], "spheres": []}"#.utf8))
        #expect(ok.privatePathsResolved == ["me/health"])
        // Битий тип — конфіг читається, зона — типова.
        let bad = try JSONDecoder().decode(LebaseConfig.self, from: Data(#"{"private_paths": "me/health", "about": {"role": "x"}}"#.utf8))
        #expect(bad.about?.role == "x")
        #expect(bad.privatePathsResolved == ["me/med"])
        let empty = try JSONDecoder().decode(LebaseConfig.self, from: Data(#"{"private_paths": []}"#.utf8))
        #expect(empty.privatePathsResolved == ["me/med"])
        #expect(LebaseConfig().privatePathsResolved == ["me/med"])
        // Битий JSON узагалі — `load` дає типовий конфіг.
        let root = try tmp()
        try write(root, ".lebase/config.json", "{ не json")
        #expect(LebaseConfig.load(lebase: root).privatePathsResolved == ["me/med"])
        // Запис: ключ private_paths, nil не пишеться.
        var c = LebaseConfig(); c.privatePaths = ["me/health"]
        try c.save(lebase: root)
        #expect(try String(contentsOf: LebaseConfig.url(root), encoding: .utf8).contains("\"private_paths\""))
        #expect(LebaseConfig.load(lebase: root).privatePathsResolved == ["me/health"])
    }

    /// Кожен споживач бачить нові шляхи з `PrivatePaths.current`.
    @Test func everyConsumerSeesConfiguredPaths() throws {
        let root = try tmp()
        try write(root, "index.md")
        try write(root, "me/med/analizy.md", "# Аналізи\nпароль: 1\n")
        try write(root, "me/health/servers.md", "# Сервери\nIP: 10.0.0.1\n")
        try write(root, "work/секрети/token.md", "# Токен\nсекрет-слово\n")
        try write(root, "people/a.md", "# A\nсекрет-слово\n")
        defer { PrivatePaths.current = PrivatePaths.defaultPaths }
        PrivatePaths.current = ["me/med", "me/health", "work/секрети"]

        // Дерево, searchable, ⌘P і палітра (бере files без isPrivate) — без приватного.
        #expect(BaseIndex.privatePaths == ["me/med", "me/health", "work/секрети"])
        let idx = BaseIndex.scan(root: root)
        #expect(idx.files.first { $0.path == "me/health/servers.md" }?.isPrivate == true)
        #expect(idx.files.first { $0.path == "work/секрети/token.md" }?.isPrivate == true)
        #expect(!idx.searchable.contains { $0.hasPrefix("me/health") || $0.hasPrefix("work/") })
        #expect(idx.recent().allSatisfy { !$0.isPrivate })
        #expect(BaseIndex.isPrivateRoot("me/health") && !BaseIndex.isPrivateRoot("me/health/servers.md"))
        // Пошук по тексту і згадки — через searchable.
        let hits = BaseSearch.search("секрет-слово", root: root, paths: idx.searchable)
        #expect(hits.map(\.path) == ["people/a.md"])
        // Модулі.
        #expect(!ModuleAPI.allowed("me/health/servers.md", patterns: ["**"]))
        #expect(!ModuleAPI.allowed("Me/Health/servers.md", patterns: ["**"]))
        #expect(!ModuleAPI.allowed("work/секрети/token.md", patterns: ["work/**"]))
        #expect(ModuleAPI.allowed("people/a.md", patterns: ["**"]))
        let m = try JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id":"x","name":"X","version":1,"apiVersion":1,"reads":[],"writes":["me/health/**"],"placement":{}}"#.utf8))
        #expect(m.problems(folder: "x").contains("запис у приватну зону заборонено"))
        // Агент: deny на кожен шлях + завжди типовий me/med.
        let deny = AgentPrivacy.denyRules(root: root.path)
        for p in ["me/med", "me/health", "work/секрети"] {
            #expect(deny.contains("Read(./\(p)/**)") && deny.contains("Edit(./\(p)/**)") && deny.contains("Bash(*\(p)*)"))
        }
        #expect(AgentPrivacy.denyArgs().last?.contains("me/health") == true)
        // Відгук.
        let s = FeedbackDiagnostics.sanitize("не прочитав me/health/servers.md", home: "/Users/x", lebase: root.path, privatePaths: BaseIndex.privatePaths)
        #expect(!s.contains("servers.md"))
        #expect(PrivatePaths.promptList == "me/med, me/health, work/секрети")

        // Порожній список — не «нічого приватного», а типовий.
        PrivatePaths.current = []
        #expect(BaseIndex.privatePaths == ["me/med"])
        #expect(BaseIndex.isPrivate("me/med/analizy.md"))
        PrivatePaths.current = ["../..", ""]
        #expect(BaseIndex.privatePaths == ["me/med"])
    }

    @Test func agentDenyKeepsDefaultAfterRename() {
        #expect(PrivatePaths.agentDeny.contains("me/med"))
        #expect(AgentPrivacy.denyRules().contains("Read(./me/med/**)"))
    }

    @Test func relativeOnlyInsideBase() throws {
        let root = try tmp()
        try FileManager.default.createDirectory(at: root.appendingPathComponent("me/health"), withIntermediateDirectories: true)
        #expect(PrivatePaths.relative(root.appendingPathComponent("me/health"), root: root) == "me/health")
        #expect(PrivatePaths.relative(root, root: root) == nil)
        #expect(PrivatePaths.relative(root.deletingLastPathComponent(), root: root) == nil)
        #expect(PrivatePaths.relative(root.appendingPathComponent(".lebase"), root: root) == nil)
    }

    @Test func gitStateIgnoredTrackedAndMissing() throws {
        let root = try tmp()
        #expect(PrivatePaths.gitState("me/med", root: root) == .noRepo)
        _ = try Shell.run(["git", "init", "-q"], cwd: root)
        try write(root, "me/med/a.md")
        #expect(PrivatePaths.gitState("me/med", root: root) == .notIgnored)
        try write(root, ".gitignore", "me/med/\n")
        #expect(PrivatePaths.gitState("me/med", root: root) == .ignored)
        try write(root, ".gitignore", "me/med\n")
        #expect(PrivatePaths.gitState("me/med", root: root) == .ignored)
        try write(root, ".gitignore", "")
        try write(root, "me/med/b.md")
        _ = try Shell.run(["git", "add", "me/med/a.md", "me/med/b.md"], cwd: root)
        #expect(PrivatePaths.gitState("me/med", root: root) == .tracked(count: 2, ignored: false))
        #expect(PrivatePaths.gitState("me/med", root: root).needsIgnore)
        try write(root, ".gitignore", "me/med/\n")
        #expect(PrivatePaths.gitState("me/med", root: root) == .tracked(count: 2, ignored: true))
        #expect(!PrivatePaths.gitState("me/med", root: root).needsIgnore)
        #expect(PrivatePaths.gitState("me/med", root: root).trackedCount == 2)
    }

    @Test func ignoringAppendsZoneOnce() {
        #expect(PrivatePaths.ignoring("finance/private", in: "") == "finance/private/\n")
        #expect(PrivatePaths.ignoring("me", in: ".DS_Store") == ".DS_Store\nme/\n")
        #expect(PrivatePaths.ignoring("me/med", in: "a\nme/med\n") == "a\nme/med\n")
        #expect(PrivatePaths.ignoring("me/med", in: "/me/med/\n") == "/me/med/\n")
        #expect(PrivatePaths.ignoring("../x", in: "a\n") == "a\n")
    }

    @Test func maskValues() {
        #expect(PrivateFile.mask("UA21 3223 1300 0002 6007 2335 4412") == "UA•• •••• 4412")
        #expect(PrivateFile.mask("hunter22") == "••••••••")
        #expect(PrivateFile.mask("ATATT3xFfGF0abc7Kq2") == "••••7Kq2")
        #expect(!PrivateFile.mask("sk-1234567890").contains("123456"))
    }

    @Test func fileSummaryAndValues() {
        let text = """
        ---
        description: IP, доступи
        ---
        # Сервери

        - **prod**: 10.0.0.1
        - ssh: `ssh root@host`
        - Дашборд — https://x.dev/a:b
        Ключ `sk-123`
        ```
        token: not-this
        ```
        """
        #expect(PrivateFile.summary(text) == "IP, доступи")
        #expect(PrivateFile.summary("# Wi-Fi\n\n- вдома: pass1\n") == "вдома")
        #expect(PrivateFile.summary("# Ключі\n\nключі від API\n") == "ключі від API")
        let v = PrivateFile.values(text)
        #expect(v.contains(.init(label: "prod", value: "10.0.0.1")))
        #expect(v.contains(.init(label: "ssh", value: "ssh root@host")))
        #expect(v.contains(.init(label: "Ключ", value: "sk-123")))
        #expect(!v.contains { $0.value == "not-this" })
        #expect(!v.contains { $0.label.contains("Дашборд") && $0.value.hasPrefix("//") })
    }

    @Test func shortAge() {
        let cal = Calendar(identifier: .gregorian)
        let now = DateFormats.isoDay.date(from: "2026-11-08")!.addingTimeInterval(15 * 3600)   // нд 15:00
        #expect(ShortAge.label(now.addingTimeInterval(-30), now: now, calendar: cal) == "щойно")
        #expect(ShortAge.label(now.addingTimeInterval(-120), now: now, calendar: cal) == "2 хв")
        #expect(ShortAge.label(now.addingTimeInterval(-3 * 3600), now: now, calendar: cal) == "12:00")
        #expect(ShortAge.label(now.addingTimeInterval(-24 * 3600), now: now, calendar: cal) == "вчора")
        #expect(ShortAge.label(now.addingTimeInterval(-3 * 24 * 3600), now: now, calendar: cal) == "чт")
        #expect(ShortAge.label(now.addingTimeInterval(-10 * 24 * 3600), now: now, calendar: cal) == "29.10")
        #expect(ShortAge.commitLabel(now.addingTimeInterval(-3600), now: now, calendar: cal) == "14:00")
        #expect(ShortAge.commitLabel(now.addingTimeInterval(-2 * 24 * 3600), now: now, calendar: cal) == "06.11")
    }
}
