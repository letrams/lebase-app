import Foundation
import Testing
@testable import ZvodCore

@Suite struct InboxTriageTests {
    @Test func bodyStripsTrailer() {
        #expect(Inbox.body("Подивитись Turso\n\n(нотатка, sidekick, 07.11 09:15, аппка)\n") == "Подивитись Turso")
        #expect(Inbox.body("# brief.md\n\nчекаємо доку") == "brief.md\n\nчекаємо доку")
    }

    @Test func noteIntoNewReadme() {
        let r = Inbox.appendNote("ідея", project: ProjectCode("sidekick"), readme: nil, now: Fixtures.now)
        #expect(r == "# sidekick\n\n## Нотатки\n\n- 01.11: ідея\n")
    }

    @Test func noteIntoExistingSection() {
        let readme = "# X\n\nопис\n\n## Нотатки\n\n- 30.10: стара\n\n## Інше\n\nтекст\n"
        let r = Inbox.appendNote("нова", project: ProjectCode("x"), readme: readme, now: Fixtures.now)
        #expect(r == "# X\n\nопис\n\n## Нотатки\n\n- 30.10: стара\n- 01.11: нова\n\n## Інше\n\nтекст\n")
    }

    @Test func noteAppendsSection() {
        let r = Inbox.appendNote("нова", project: ProjectCode("x"), readme: "# X\n\nопис", now: Fixtures.now)
        #expect(r == "# X\n\nопис\n\n## Нотатки\n\n- 01.11: нова\n")
    }
}
