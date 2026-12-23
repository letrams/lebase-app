import Testing
import Foundation
@testable import ZvodCore

/// SET-14a: стани експерименту Лабораторії.
@Suite struct LabLifecycleTests {
    @Test func realFeaturesAreExperimental() {
        #expect(LabLifecycle.declared.isEmpty)
        #expect(LabLifecycle.state("Експорт налаштувань", version: "0.9.8") == .experimental)
    }

    @Test func retiringTagAndFeedback() {
        let s = LabLifecycle.state("Експорт налаштувань", version: "0.9.8", debug: "retiring")
        #expect(s == .retiring(version: "0.10"))
        #expect(LabLifecycle.tag(s!) == "зникне в 0.10")
        #expect(LabLifecycle.needIt("Експорт налаштувань", version: "0.10") == "Лабораторія · Експорт налаштувань: Користуюсь — мені треба (зникне в 0.10)")
        #expect(LabLifecycle.tag(.experimental) == nil)
    }

    @Test func movedPointerOnlyUntilVersion() {
        #expect(LabLifecycle.state("Перезібрати базу під формат", version: "0.9.8", debug: "moved") == .moved(to: "«База» → «Структура»", section: "base", until: "99.0"))
        #expect(LabLifecycle.state("Перезібрати базу під формат", version: "99.0", debug: "moved") == nil)
        #expect(LabLifecycle.askTitle("Звички") == "Як вам «Звички»?")
    }
}
