import CryptoKit
import Foundation
import Testing
@testable import ZvodCore

/// Аудит 18.11: `release-<build>.json` — лише з підписом ключа оновлень і для тієї самої версії.
@Suite struct UpdateSignatureTests {
    let key = Curve25519.Signing.PrivateKey()
    var pub: String { key.publicKey.rawRepresentation.base64EncodedString() }
    let json = Data(#"{"version": "0.5.0", "build": "300", "module_api": 2, "breaking": [{"api": "lebase.notify", "replacement": "lebase.alert"}]}"#.utf8)

    func sign(_ d: Data) throws -> String { try key.signature(for: d).base64EncodedString() }

    @Test func validSignatureAndVersion() throws {
        let r = UpdateRelease.verified(json, signature: try sign(json) + "\n", publicKey: pub, version: "0.5.0", build: "300")
        #expect(r?.breaking.first?.api == "lebase.notify")
    }

    @Test func rejectsForeignKeyTamperingAndOtherVersion() throws {
        let other = Curve25519.Signing.PrivateKey()
        #expect(UpdateRelease.verified(json, signature: try other.signature(for: json).base64EncodedString(), publicKey: pub,
                                       version: "0.5.0", build: "300") == nil)
        var bad = json; bad[bad.count - 2] = UInt8(ascii: " ")
        #expect(UpdateRelease.verified(bad, signature: try sign(json), publicKey: pub, version: "0.5.0", build: "300") == nil)
        #expect(UpdateRelease.verified(json, signature: try sign(json), publicKey: pub, version: "0.5.1", build: "301") == nil)
        #expect(UpdateRelease.verified(json, signature: "", publicKey: pub, version: "0.5.0", build: "300") == nil)
        #expect(UpdateRelease.verified(json, signature: "<html>404</html>", publicKey: pub, version: "0.5.0", build: "300") == nil)
    }

    @Test func realKeyFromInfoPlistParses() throws {
        let plist = try String(contentsOfFile: "Support/Info.plist", encoding: .utf8)
        let k = try #require(plist.range(of: #"(?<=<key>SUPublicEDKey</key>\s{0,8}<string>)[^<]+"#, options: .regularExpression).map { String(plist[$0]) })
        #expect(throws: Never.self) { _ = try Curve25519.Signing.PublicKey(rawRepresentation: Data(base64Encoded: k) ?? Data()) }
    }

    /// MAIN-11c: критичне — лише з підписаного опису; без поля — звичайне.
    @Test func criticalOnlyFromSignedRelease() throws {
        let crit = Data(#"{"version": "0.9.8", "build": "520", "module_api": 2, "critical": true, "reason": "Виправляє втрату задач"}"#.utf8)
        let r = try #require(UpdateRelease.verified(crit, signature: try sign(crit), publicKey: pub, version: "0.9.8", build: "520"))
        #expect(r.isCritical && r.reason == "Виправляє втрату задач")
        let plain = try #require(UpdateRelease.verified(json, signature: try sign(json), publicKey: pub, version: "0.5.0", build: "300"))
        #expect(!plain.isCritical && plain.reason == nil)
        // Без підпису опису немає зовсім — отже, і критичного.
        #expect(UpdateRelease.verified(crit, signature: "", publicKey: pub, version: "0.9.8", build: "520") == nil)
    }

    @Test func criticalDotPriority() {
        #expect(MenuDot.resolve(.init(error: true, criticalUpdate: true)) == .error)
        #expect(MenuDot.resolve(.init(attention: true, running: true, criticalUpdate: true)) == .criticalUpdate)
        #expect(MenuDot.criticalUpdate.isError)
    }
}
