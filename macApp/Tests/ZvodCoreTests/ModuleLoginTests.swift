import Foundation
import Testing
@testable import ZvodCore

/// MOD-23: вхід модуля через браузер — маніфест, cookie, сесія, підпис запитів скрипта.
@Suite struct ModuleLoginTests {
    func manifest(network: String = #"["gitlab.acme.dev"]"#, login: String = #""login": {"service": "GitLab", "domain": "gitlab.acme.dev", "start": "https://gitlab.acme.dev/", "cookie": "CF_Authorization"}"#) throws -> ModuleManifest {
        try JSONDecoder().decode(ModuleManifest.self, from: Data("""
        {"id": "releases", "name": "Релізи", "version": 1, "apiVersion": 1, "placement": {"tab": true},
         "reads": [], "writes": ["releases/**"], "network": \(network), "sync": {"by": "script", "every": "30m"}, \(login)}
        """.utf8))
    }

    @Test func manifestValid() throws {
        #expect(ModuleLogin.problems(try manifest()).isEmpty)
    }

    @Test func domainMustBeInNetwork() throws {
        #expect(!ModuleLogin.problems(try manifest(network: #"["api.other.dev"]"#)).isEmpty)
        #expect(!ModuleLogin.problems(try manifest(network: "true")).isEmpty)
        let bad = try manifest(login: #""login": {"service": "X", "domain": "gitlab.acme.dev", "start": "http://x.dev", "cookie": "a b"}"#)
        #expect(ModuleLogin.problems(bad).count == 2)
    }

    @Test func cookieAcceptance() throws {
        let l = try #require(try manifest().login)
        #expect(ModuleLogin.accepts(name: "CF_Authorization", domain: ".gitlab.acme.dev", l))
        #expect(ModuleLogin.accepts(name: "CF_Authorization", domain: "gitlab.acme.dev", l))
        #expect(!ModuleLogin.accepts(name: "CF_Authorization", domain: "acme.cloudflareaccess.com", l))
        #expect(!ModuleLogin.accepts(name: "other", domain: "gitlab.acme.dev", l))
        #expect(!ModuleLogin.accepts(name: "CF_Authorization", domain: "evilgitlab.acme.dev.com", l))
    }

    @Test func sessionState() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ModuleLogin.state(nil, hasSecret: true, now: now) == .none)
        let s = ModuleLogin.Session(expires: now.addingTimeInterval(3600), updated: now)
        #expect(ModuleLogin.state(s, hasSecret: false, now: now) == .none)
        #expect(ModuleLogin.state(s, hasSecret: true, now: now) == .active(until: s.expires))
        #expect(ModuleLogin.state(s, hasSecret: true, now: now.addingTimeInterval(7200)) == .expired(at: s.expires!))
        var r = s; r.rejectedAt = now
        #expect(ModuleLogin.state(r, hasSecret: true, now: now) == .expired(at: now))
    }

    @Test func changedLogin() throws {
        let a = try manifest()
        #expect(!ModuleLogin.changed(from: a, to: a))
        #expect(ModuleLogin.changed(from: nil, to: a))
        let b = try manifest(network: #"["git.acme.dev"]"#, login: #""login": {"service": "GitLab", "domain": "git.acme.dev", "start": "https://git.acme.dev/", "cookie": "CF_Authorization"}"#)
        #expect(ModuleLogin.changed(from: a, to: b))
    }

    @Test func importCardAndNewRights() throws {
        let a = try manifest()
        let dir = FileManager.default.temporaryDirectory
        let r = ModuleImportReview.make(manifest: a, folder: dir, files: [], lebase: dir, existing: nil)
        #expect(r.asks.first { $0.kind == "login" }?.value == "через браузер у gitlab.acme.dev")
        #expect(ModuleProposal.rightsChanges(from: a, to: a).isEmpty)
        let b = try manifest(network: #"["git.acme.dev"]"#, login: #""login": {"service": "GitLab", "domain": "git.acme.dev", "start": "https://git.acme.dev/", "cookie": "CF_Authorization"}"#)
        #expect(ModuleProposal.rightsChanges(from: a, to: b).contains { $0.hasPrefix("вхід через браузер у git.acme.dev") })
        #expect(ModuleImportReview.keptRights(from: a, to: a).contains("Вхід через браузер у gitlab.acme.dev (як було)"))
    }

    @Test func scriptFetchSignedWithSession() async throws {
        let m = try manifest()
        var sent: URLRequest?
        let h = ModuleScriptHost(manifest: m, lebase: FileManager.default.temporaryDirectory, secret: { $0 == "login" ? "sess-123" : nil },
                                 fetch: { r, _ in sent = r; return .ok(status: 200, headers: [:], body: Data("{}".utf8)) })
        _ = await h.handle(op: "fetch", args: ["url": "https://gitlab.acme.dev/api/v4/projects", "headers": ["Cookie": "x=1"]])
        #expect(sent?.value(forHTTPHeaderField: "Cookie") == "CF_Authorization=sess-123")
        if case .value(let v) = await h.handle(op: "secret", args: ["id": "login"]) { #expect(v as? String == "sess-123") } else { Issue.record("secret") }
        #expect(h.redact("token sess-123") == "token •••")
    }

    @Test func scriptLoginNeeded() async throws {
        let m = try manifest()
        let none = ModuleScriptHost(manifest: m, lebase: FileManager.default.temporaryDirectory, secret: { _ in nil },
                                    fetch: { _, _ in .ok(status: 200, headers: [:], body: Data()) })
        _ = await none.handle(op: "fetch", args: ["url": "https://gitlab.acme.dev/x"])
        #expect(none.loginNeeded)
        let rejected = ModuleScriptHost(manifest: m, lebase: FileManager.default.temporaryDirectory, secret: { _ in "old" },
                                        fetch: { _, _ in .ok(status: 403, headers: [:], body: Data()) })
        _ = await rejected.handle(op: "fetch", args: ["url": "https://gitlab.acme.dev/x"])
        #expect(rejected.loginNeeded)
    }
}

/// MOD-23 (1): блок «ДОСТУП» у плані модуля.
@Suite struct ModulePlanAccessTests {
    @Test func parsesAccess() {
        let r = ModuleChat.parse("""
        Ок.
        ```plan
        {"name": "Релізи", "rows": [], "access": {"service": "GitLab", "where": "gitlab.acme.dev за Cloudflare Access", "chosen": "login",
         "key": "немає service token", "connector": "немає", "login": "лише так"}}
        ```
        """)
        let a = r.plan?.access
        #expect(a?.chosen == .login && a?.place == "gitlab.acme.dev за Cloudflare Access")
        #expect(a?.note(.key) == "немає service token" && a?.note(.connector) == "немає")
        #expect(ModuleChat.Plan.Access.Way.allCases.map(\.title) == ["Ключ надовго", "Готовий конектор", "Вхід через браузер"])
        #expect(ModuleChat.parse("```plan\n{\"name\": \"X\", \"rows\": []}\n```").plan?.access == nil)
    }
}

/// MOD-23 OAuth: системний браузер, PKCE, повернення в lebase://module/oauth.
@Suite struct ModuleOAuthTests {
    let o = ModuleManifest.OAuth(authorize: "https://gitlab.acme.dev/oauth/authorize", token: "https://gitlab.acme.dev/oauth/token", client: "abc", scope: "read_api")

    @Test func decodesWithoutCookie() throws {
        let j = #"{"service":"GitLab","domain":"gitlab.acme.dev","oauth":{"authorize":"https://gitlab.acme.dev/oauth/authorize","token":"https://gitlab.acme.dev/oauth/token","client":"abc"}}"#
        let l = try JSONDecoder().decode(ModuleManifest.Login.self, from: Data(j.utf8))
        #expect(l.cookie == "" && l.start == "" && l.oauth?.client == "abc")
        #expect(ModuleLogin.header(l, value: "t1") == ("Authorization", "Bearer t1"))
    }

    @Test func pkceAndAuthorizeURL() throws {
        // RFC 7636, додаток B.
        #expect(ModuleLogin.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
        let u = try #require(ModuleLogin.authorizeURL(o, state: "s1", verifier: "v"))
        let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        #expect(q["redirect_uri"] == ModuleLogin.redirect && q["state"] == "s1" && q["code_challenge_method"] == "S256" && q["scope"] == "read_api")
        #expect(ModuleLogin.randomToken(bytes: 48).count >= 43)
    }

    @Test func callbackAndToken() {
        let cb = ModuleLogin.callback(URL(string: "lebase://module/oauth?code=c1&state=s1")!)
        #expect(cb == ModuleLogin.Callback(state: "s1", code: "c1", error: nil))
        #expect(ModuleLogin.callback(URL(string: "lebase://module/oauth?code=c1")!) == nil)
        #expect(ModuleLogin.callback(URL(string: "lebase://module/oauth?state=s&error=access_denied")!)?.error == "access_denied")
        let now = Date(timeIntervalSince1970: 1000)
        let ok = ModuleLogin.parseToken(Data(#"{"access_token":"a","refresh_token":"r","expires_in":3600}"#.utf8), status: 200, now: now)
        #expect(ok == .success(.init(access: "a", refresh: "r", expires: now.addingTimeInterval(3600))))
        let bad = ModuleLogin.parseToken(Data(#"{"error":"invalid_grant","error_description":"code expired"}"#.utf8), status: 400, now: now)
        #expect(bad == .failure(.init(text: "code expired")))
        let body = String(decoding: ModuleLogin.tokenBody(o, code: "c 1", verifier: "v"), as: UTF8.self)
        #expect(body.contains("code=c%201") && body.contains("redirect_uri=lebase%3A%2F%2Fmodule%2Foauth") && body.contains("grant_type=authorization_code"))
    }

    @Test func problemsAndRefresh() {
        var m = try! JSONDecoder().decode(ModuleManifest.self, from: Data(#"{"id":"rel","name":"Релізи","version":1,"apiVersion":1,"placement":{"tab":true},"reads":[],"writes":[],"network":["gitlab.acme.dev"]}"#.utf8))
        m.login = .init(service: "GitLab", domain: "gitlab.acme.dev", start: "", cookie: "", oauth: o)
        #expect(ModuleLogin.problems(m).isEmpty)
        m.login?.oauth?.token = "https://auth.other.com/token"
        #expect(ModuleLogin.problems(m).contains { $0.contains("хост token") })
        let now = Date()
        #expect(ModuleLogin.needsRefresh(.init(expires: now.addingTimeInterval(60), updated: now), hasRefresh: true, now: now))
        let later = ModuleLogin.Session(expires: now.addingTimeInterval(3600), updated: now)
        let gone = ModuleLogin.Session(expires: now, updated: now)
        #expect(ModuleLogin.needsRefresh(later, hasRefresh: true, now: now) == false)
        #expect(ModuleLogin.needsRefresh(gone, hasRefresh: false, now: now) == false)
    }
}
