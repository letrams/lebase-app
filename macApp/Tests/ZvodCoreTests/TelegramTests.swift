import Foundation
import Testing
@testable import ZvodCore

@Suite struct TelegramProtocolTests {
    @Test func commandsAreOneJsonLine() {
        #expect(TelegramCommand.qrStart.line == #"{"cmd":"qr_start"}"#)
        #expect(TelegramCommand.phone("+380671234500").line == #"{"cmd":"phone","phone":"+380671234500"}"#)
        #expect(TelegramCommand.password("pa\"ss\nword").line == #"{"cmd":"password","password":"pa\"ss\nword"}"#)
        #expect(!TelegramCommand.useSession("1Ab/c=").line.contains("\n"))
    }

    @Test func parsesEvents() {
        #expect(TelegramEvent.parse(#"{"event":"ready"}"#) == .ready)
        #expect(TelegramEvent.parse(#"{"event":"qr","url":"tg://login?token=AbC-_","expires":1700000000}"#)
                == .qr(url: "tg://login?token=AbC-_", expires: Date(timeIntervalSince1970: 1_700_000_000)))
        #expect(TelegramEvent.parse(#"{"event":"qr","url":"https://evil","expires":1}"#) == nil)
        #expect(TelegramEvent.parse(#"{"event":"code_sent","type":"app","timeout":60}"#) == .codeSent(type: "app", timeout: 60))
        #expect(TelegramEvent.parse(#"{"event":"password_needed","hint":"кіт"}"#) == .passwordNeeded(hint: "кіт"))
        let done = TelegramEvent.parse(#"{"event":"done","session":"1BVtsOK","user":{"id":42,"name":"Олена","username":"olena"}}"#)
        #expect(done == .done(session: "1BVtsOK", user: TelegramUser(id: 42, name: "Олена", username: "olena")))
        #expect(TelegramEvent.parse(#"{"event":"done","session":"","user":{"id":1}}"#) == nil)
        #expect(TelegramEvent.parse(#"{"event":"error","code":"FLOOD_WAIT","seconds":120}"#)
                == .error(TelegramError(code: "FLOOD_WAIT", seconds: 120)))
        #expect(TelegramEvent.parse("not json") == nil)
        #expect(TelegramEvent.parse(#"{"event":"whatever"}"#) == nil)
    }

    @Test func parsesDialogsWithBigIds() {
        let line = #"{"event":"dialogs","chats":[{"id":-1000000000001,"title":"Acme — сайт","kind":"group"},{"id":12345,"title":"Ігор","kind":"direct"}],"folders":[{"title":"Фриланс","ids":[-1000000000001,12345]}]}"#
        guard case .dialogs(let chats, let folders)? = TelegramEvent.parse(line) else { Issue.record("no dialogs"); return }
        #expect(chats.map(\.id) == [-1000000000001, 12345])
        #expect(chats[1].kindTitle == "особистий")
        #expect(folders == [TelegramFolder(title: "Фриланс", ids: [-1000000000001, 12345])])
    }

    @Test func descriptionHidesSession() {
        let e = TelegramEvent.done(session: "SECRET-SESSION", user: TelegramUser(id: 1, name: "x"))
        #expect(!"\(e)".contains("SECRET"))
    }

    @Test func errorTexts() {
        #expect(TelegramError(code: "PHONE_CODE_INVALID").text.contains("Код не підходить"))
        #expect(TelegramError(code: "FLOOD_WAIT", seconds: 125).text.hasSuffix("3 хв"))
        #expect(TelegramError(code: "FLOOD_WAIT", seconds: 30).text.hasSuffix("30 с"))
        #expect(TelegramError(code: "AUTH_KEY_UNREGISTERED").isSessionRevoked)
        #expect(TelegramError(code: "AUTH_KEY_UNREGISTERED").text.contains("завершив сесію"))
        #expect(TelegramError(code: "SOMETHING_ODD").text == "Telegram: something odd")
    }
}

@Suite struct TelegramLoginTests {
    let now = Date(timeIntervalSince1970: 1_000)
    let user = TelegramUser(id: 7, name: "Олена", username: "olena")

    @Test func qrFlowWithPassword() {
        var l = TelegramLogin()
        #expect(l.step == .starting)
        #expect(l.choose(.qr) == .qrStart)
        l.apply(.qr(url: "tg://login?token=a", expires: now.addingTimeInterval(30)), now: now)
        #expect(l.step == .qr(url: "tg://login?token=a", expires: now.addingTimeInterval(30)))
        // Токен оновився — показуємо новий.
        l.apply(.qr(url: "tg://login?token=b", expires: now.addingTimeInterval(60)), now: now)
        if case .qr(let u, _) = l.step { #expect(u.hasSuffix("b")) } else { Issue.record("not qr") }
        l.apply(.passwordNeeded(hint: "кіт"), now: now)
        #expect(l.step == .password(hint: "кіт"))
        #expect(l.submitPassword("", now: now) == nil)
        #expect(l.submitPassword("secret", now: now) == .password("secret"))
        #expect(l.busy)
        #expect(l.submitPassword("again", now: now) == nil)
        l.apply(.error(TelegramError(code: "PASSWORD_HASH_INVALID")), now: now)
        #expect(!l.busy && l.error?.code == "PASSWORD_HASH_INVALID")
        #expect(l.step == .password(hint: "кіт"))
        _ = l.submitPassword("right", now: now)
        let r = l.apply(.done(session: "S", user: user), now: now)
        #expect(r?.session == "S" && r?.user == user)
        #expect(l.step == .done(user))
    }

    @Test func phoneFlow() {
        var l = TelegramLogin(method: .phone)
        #expect(l.step == .phone)
        #expect(l.submitPhone("067", now: now) == nil)
        #expect(l.error?.code == "PHONE_NUMBER_INVALID")
        #expect(l.submitPhone("+380 (67) 123-45-00", now: now) == .phone("+380671234500"))
        l.apply(.codeSent(type: "app", timeout: 42), now: now)
        #expect(l.step == .code && l.resendAt == now.addingTimeInterval(42))
        #expect(l.resend(now: now) == nil)
        #expect(l.submitCode("12", now: now) == nil)
        #expect(l.submitCode("41 8 22", now: now) == .code("41822"))
        l.apply(.error(TelegramError(code: "PHONE_CODE_INVALID")), now: now)
        #expect(l.step == .code && l.error?.text.contains("Код") == true)
        #expect(l.resend(now: now.addingTimeInterval(43)) == .resend)
        l.apply(.codeSent(type: "sms", timeout: 0), now: now)
        #expect(l.codeType == "sms")
        l.editPhone()
        #expect(l.step == .phone)
    }

    @Test func floodWaitBlocks() {
        var l = TelegramLogin(method: .phone)
        _ = l.submitPhone("+380671234500", now: now)
        l.apply(.error(TelegramError(code: "FLOOD_WAIT", seconds: 300)), now: now)
        #expect(l.isBlocked(now: now.addingTimeInterval(10)))
        #expect(l.submitPhone("+380671234500", now: now.addingTimeInterval(10)) == nil)
        #expect(l.submitPhone("+380671234500", now: now.addingTimeInterval(301)) == .phone("+380671234500"))
    }

    @Test func qrIgnoredInPhoneMode() {
        var l = TelegramLogin(method: .phone)
        l.apply(.qr(url: "tg://login?token=a", expires: now), now: now)
        #expect(l.step == .phone)
        #expect(TelegramLogin.qrSecondsLeft(now.addingTimeInterval(12.2), now: now) == 13)
    }

    @Test func phoneHelpers() {
        #expect(TelegramPhone.normalize("00380671234500") == "+380671234500")
        #expect(TelegramPhone.normalize("380671234500") == "+380671234500")
        #expect(TelegramPhone.normalize("+380 67 abc") == nil)
        #expect(TelegramPhone.masked("+380671234500") == "+380 •• ••• •• 00")
    }
}

@Suite struct TelegramSetupTests {
    @Test func credentials() {
        let h = "0123456789abcdef0123456789ABCDEF"
        #expect(TelegramCredentials(apiId: "12345", apiHash: h)?.keychainValue == "12345:" + h.lowercased())
        #expect(TelegramCredentials(apiId: "12a", apiHash: h) == nil)
        #expect(TelegramCredentials(apiId: "1", apiHash: "short") == nil)
        #expect(TelegramCredentials.parse("12345:" + h)?.apiId == "12345")
        let env = """
        TELEGRAM_API_ID=12345
        export TELEGRAM_API_HASH="\(h)"
        TELEGRAM_SESSION_STRING=1BVtsSECRET
        """
        let c = TelegramCredentials.fromEnv(env)
        #expect(c?.apiId == "12345" && c?.apiHash == h.lowercased())
        #expect(TelegramCredentials.fromEnv("TELEGRAM_SESSION_STRING=x") == nil)
    }

    @Test func detectsSetup() {
        let manual = McpServer(name: "telegram", target: "/Users/x/.config/telegram-mcp/serve.sh", status: .connected)
        let plugin = McpServer(name: "plugin:telegram:telegram", target: "bun run", status: .failed)
        #expect(TelegramSetup.detect([plugin]) == .none)
        #expect(TelegramSetup.detect([plugin, manual]) == .manual(target: manual.target))
        #expect(TelegramSetup.manualAllowlistPath(target: manual.target, home: "/Users/x") == "/Users/x/.config/telegram-mcp/allowed_chats.json")
        #expect(TelegramSetup.manualAllowlistPath(target: "npx tg", home: "/Users/x") == nil)
        let cmd = TelegramSetup.serverCommand(uvx: "/opt/homebrew/bin/uvx", allowlist: "/Users/x/Library/Application Support/Lebase/telegram/allowed_chats.json")
        let own = McpServer(name: "telegram", target: cmd.joined(separator: " "), status: .connected)
        #expect(TelegramSetup.detect([own]) == .lebase)
        // Власний сервер Lebase «Відʼєднати» прибирає повністю (SET-03c).
        #expect(SourceDisconnect.plan(name: own.name, server: own, binding: nil, hasSecret: true).kind == .ownMcp)
        #expect(SourceDisconnect.plan(name: manual.name, server: manual, binding: nil, hasSecret: false).kind == .foreign)
    }

    @Test func serverCommandHasNoSecretsAndParses() {
        let cmd = TelegramSetup.serverCommand(uvx: "/Users/x/.local/bin/uvx", allowlist: "/Users/x/Library/Application Support/Lebase/telegram/allowed_chats.json")
        #expect(cmd.count == 3 && cmd[0] == "/bin/sh" && cmd[1] == "-c")
        let s = cmd[2]
        #expect(s.contains("security find-generic-password -s app.lebase.telegram -a lebase -w"))
        #expect(s.contains("security find-generic-password -s app.lebase.telegram-api -a lebase -w"))
        #expect(s.contains("TG_ALLOWED_CHATS_FILE='/Users/x/Library/Application Support/Lebase/telegram/allowed_chats.json'"))
        #expect(s.hasSuffix("exec '/Users/x/.local/bin/uvx' --from git+https://github.com/nskondratev/telegram-mcp@700f708790bd929828f53ae4f3b9d7046810b859 telegram-mcp serve"))
        #expect(TelegramSetup.serverPackage.range(of: #"@[0-9a-f]{40}$"#, options: .regularExpression) != nil)
        // `claude mcp list` ріже рядок по останньому « - »: у команді його не має бути.
        #expect(!s.contains(" - "))
        let line = "telegram: " + cmd.joined(separator: " ") + " - ✔ Connected"
        #expect(McpServer.parseList(line).first?.status == .connected)
        #expect(TelegramSetup.addArgs(uvx: "u", allowlist: "a").prefix(6) == ["mcp", "add", "--scope", "user", "telegram", "--"])
    }

    @Test func shellCommandRuns() throws {
        // Обгортка — валідний sh: замість security/uvx — echo, щоб нічого не викликати.
        let cmd = TelegramSetup.serverCommand(uvx: "/bin/echo", allowlist: "/tmp/a b.json")[2]
            .replacingOccurrences(of: "security find-generic-password -s app.lebase.telegram-api -a lebase -w", with: "echo 123:abc")
            .replacingOccurrences(of: "security find-generic-password -s app.lebase.telegram -a lebase -w", with: "echo S")
            .replacingOccurrences(of: "telegram-mcp serve", with: "\"$TELEGRAM_API_ID|$TELEGRAM_API_HASH|$TELEGRAM_SESSION_STRING|$TG_ALLOWED_CHATS_FILE\"")
        let r = try Shell.run(["/bin/sh", "-c", cmd])
        #expect(r.ok)
        #expect(r.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "--from git+https://github.com/nskondratev/telegram-mcp@700f708790bd929828f53ae4f3b9d7046810b859 123|abc|S|/tmp/a b.json")
    }

    @Test func tools() {
        let have: Set<String> = ["/Users/x/.local/bin/uv", "/opt/homebrew/bin/uvx", "/usr/bin/python3"]
        #expect(TelegramTools.locate("uv", home: "/Users/x", exists: have.contains) == "/Users/x/.local/bin/uv")
        #expect(TelegramTools.locate("uvx", home: "/Users/x", exists: have.contains) == "/opt/homebrew/bin/uvx")
        #expect(TelegramTools.helperArgs(uv: "/u/uv", python: "/usr/bin/python3", script: "/s.py")
                == ["/u/uv", "run", "--quiet", "--no-project", "--with", "telethon==1.46.0", "python", "-I", "/s.py"])
        #expect(TelegramTools.helperArgs(uv: nil, python: "/usr/bin/python3", script: "/s.py") == ["/usr/bin/python3", "-I", "/s.py"])
        #expect(TelegramTools.helperArgs(uv: nil, python: nil, script: "/s.py") == nil)
    }
}

@Suite struct TelegramAllowlistTests {
    let chats = [TelegramChat(id: -1000000000001, title: "Acme — сайт", kind: "group"),
                 TelegramChat(id: 12345, title: "Ігор", kind: "direct"),
                 TelegramChat(id: 777, title: "Ігор", kind: "direct"),
                 TelegramChat(id: -55, title: "Новини", kind: "channel")]
    let folders = [TelegramFolder(title: "Фриланс", ids: [-1000000000001, 12345, 777])]

    @Test func slugLikePython() {
        #expect(TelegramAllowlist.slug("Acme — сайт") == "acme-сайт")
        #expect(TelegramAllowlist.slug("  PD - testing ") == "pd-testing")
        #expect(TelegramAllowlist.slug("\u{1F642}") == "chat")
        #expect(TelegramAllowlist.slug(String(repeating: "a", count: 50)).count == 40)
    }

    @Test func buildsEntries() {
        let e = TelegramAllowlist.entries(chats: chats, selected: [-1000000000001, 12345, 777], folders: folders)
        #expect(e.map(\.alias) == ["фриланс-acme-сайт", "фриланс-ігор", "фриланс-ігор-2"])
        #expect(e[0].note == "folder Фриланс, group, lebase")
        #expect(e.allSatisfy { $0.id != -55 })
        let solo = TelegramAllowlist.entries(chats: chats, selected: [-55], folders: folders)
        #expect(solo == [.init(alias: "новини", id: -55, title: "Новини", note: "channel, lebase")])
    }

    @Test func roundTripsFileFormat() throws {
        let e = TelegramAllowlist.entries(chats: chats, selected: [12345], folders: folders)
        let data = TelegramAllowlist.encode(e)
        #expect(TelegramAllowlist.parse(data) == e)
        let o = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let first = (o?["chats"] as? [[String: Any]])?.first
        #expect((first?["id"] as? NSNumber)?.int64Value == 12345)
        // Формат ручного налаштування читається так само.
        let py = #"{"chats": [{"alias": "sc-x", "id": -1001, "title": "X", "note": "folder SC, group"}]}"#
        #expect(TelegramAllowlist.parse(Data(py.utf8))?.first?.id == -1001)
    }
}

@Suite struct TelegramStatusTests {
    let u = TelegramUser(id: 1, name: "Олена", username: "olena")

    @Test func resolves() {
        #expect(TelegramStatus.resolve(setup: .none, hasSession: false, check: nil, user: nil, chats: 0, manualChats: nil) == .off)
        #expect(TelegramStatus.resolve(setup: .manual(target: "x"), hasSession: false, check: nil, user: nil, chats: 0, manualChats: 37) == .manual(chats: 37))
        #expect(TelegramStatus.resolve(setup: .lebase, hasSession: false, check: nil, user: nil, chats: 3, manualChats: nil) == .loggedOut)
        #expect(TelegramStatus.resolve(setup: .lebase, hasSession: true, check: .unauthorized, user: u, chats: 3, manualChats: nil) == .revoked)
        #expect(TelegramStatus.resolve(setup: .lebase, hasSession: true, check: .error(.init(code: "SESSION_REVOKED")), user: u, chats: 3, manualChats: nil) == .revoked)
        #expect(TelegramStatus.resolve(setup: .lebase, hasSession: true, check: .error(.init(code: "NETWORK")), user: u, chats: 3, manualChats: nil) == .connected(user: u, chats: 3))
        #expect(TelegramStatus.resolve(setup: .lebase, hasSession: true, check: .authorized(u), user: nil, chats: 3, manualChats: nil) == .connected(user: u, chats: 3))
    }
}

@Suite struct TelegramPickerTests {
    let chats = [TelegramChat(id: 1, title: "Мама", kind: "direct"), TelegramChat(id: 2, title: "Acme dev", kind: "group"),
                 TelegramChat(id: 3, title: "Новини", kind: "channel"), TelegramChat(id: 4, title: "Acme sales", kind: "group")]
    let folders = [TelegramFolder(title: "Робота", ids: [2, 4]), TelegramFolder(title: "Особисте", ids: [1]), TelegramFolder(title: "Порожня", ids: [99])]

    @Test func filtersByFolderAndQuery() {
        #expect(TelegramPicker.shown(chats: chats, folders: folders, selected: [], folder: nil, query: "").map(\.id) == [1, 2, 4, 3])
        #expect(TelegramPicker.shown(chats: chats, folders: folders, selected: [4], folder: "Робота", query: "").map(\.id) == [4, 2])
        #expect(TelegramPicker.shown(chats: chats, folders: folders, selected: [], folder: nil, query: " acme ").map(\.id) == [2, 4])
        #expect(TelegramPicker.shown(chats: chats, folders: folders, selected: [], folder: "Особисте", query: "acme").isEmpty)
        #expect(TelegramPicker.chips(chats: chats, folders: folders).map(\.title) == ["Робота", "Особисте"])
    }

    @Test func codeIsOneFieldWithPaste() {
        #expect(TelegramPicker.codeInput("Код: 4 8 2 1 3") == "48213")
        #expect(TelegramPicker.codeInput("1234567890") == "123456")
    }

    @Test func manualCaption() {
        #expect(TelegramSetup.manualCaption(target: "/Users/o/.config/telegram-mcp/serve.sh", home: "/Users/o") == "~/.config/telegram-mcp/serve.sh")
        let long = TelegramSetup.manualCaption(target: String(repeating: "a", count: 100), home: "/Users/o", limit: 21)
        #expect(long.count == 21 && long.contains("…"))
    }
}
