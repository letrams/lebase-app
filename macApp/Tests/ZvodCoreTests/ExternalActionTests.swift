import Foundation
import Testing
@testable import ZvodCore

@Suite struct ExternalActionTests {
    @Test func splitsBlock() {
        let r = ExternalAction.split("""
        PR #42 відкрито.
        ```external
        {"service": "Slack", "target": "#team-dev", "text": "Тести падали через застарілий конфіг — PR #42."}
        ```
        """)
        #expect(r.body == "PR #42 відкрито.")
        #expect(r.action == ExternalAction(service: "Slack", target: "#team-dev", text: "Тести падали через застарілий конфіг — PR #42."))
        #expect(r.action?.confirmPrompt.contains("Підтверджую: надішли в Slack (#team-dev)") == true)
        #expect(r.action?.draft == "Надішли в Slack #team-dev: Тести падали через застарілий конфіг — PR #42.")
        #expect(ExternalAction.split("просто текст").action == nil)
        #expect(ExternalAction.split("x ```external {bad} ```").action == nil)
    }
}
