import Foundation
import Testing
@testable import ZvodCore

@Suite struct MeetingTasksTests {
    let doc = TasksDocument(text: """
    # Хвости

    ## Work

    - [ ] на Daily сказати команді: результат AI перевіряти. — з міту 02.11 «Release Sync» (02.11, аппка)
    - [ ] Олег: підняти стенд (02.11, аппка, міт 2026-11-02-work-release-sync)

    ## Закрито

    - [x] 2026-11-01 — надіслати Олені шаблон звіту (31.10, кол з Оленою) (галочка в аппці 10:12)
    """)

    @Test func cleanAction() {
        #expect(MeetingTasks.cleanAction("**Я:** зробити X") == "зробити X")
        #expect(MeetingTasks.cleanAction("**Олег:** зробити X") == "Олег: зробити X")
    }

    @Test func findsOpenLegacyAndLinked() {
        let a = MeetingTasks.existing("**Я:** на Daily сказати команді: результат AI перевіряти.", in: doc)
        #expect(a?.isOpen == true)
        let b = MeetingTasks.existing("**Олег:** підняти стенд", in: doc)
        #expect(b?.parts.source?.contains("міт 2026-11-02") == true)
    }

    @Test func findsClosed() {
        let c = MeetingTasks.existing("Я: надіслати Олені шаблон звіту", in: doc)
        #expect(c?.isOpen == false)
    }

    @Test func newActionNotFound() {
        #expect(MeetingTasks.existing("**Я:** написати Олі про реліз", in: doc) == nil)
        #expect(MeetingTasks.existing("ок", in: doc) == nil)
    }

    @Test func stemFromSource() {
        #expect(MeetingTasks.meetingStem(inSource: "02.11, аппка, міт 2026-11-02-work-release-sync") == "2026-11-02-work-release-sync")
        #expect(MeetingTasks.meetingStem(inSource: "27.10, кол з Оленою") == nil)
    }

    /// Збір записав хвіст з міту своїми словами — «В Хвости» з того самого міту не дублює його (10.11).
    @Test func sameMeetingReworded() {
        let d = TasksDocument(text: """
        ## Work

        - [ ] Імпорт WEB-101: запланувати кешування окремою задачею, з налаштуваннями від DevOps (10.11, міт 2026-11-10-work-tech-meet)
        - [ ] Написати інструкцію до Atlas (для Олі й команди) — до деплою цього тижня (10.11, міт 2026-11-10-work-tech-meet)
        """)
        let m = "2026-11-10-work-tech-meet"
        #expect(MeetingTasks.existing("**Я:** інструкція до Atlas.", in: d, meeting: m)?.text.hasPrefix("Написати") == true)
        #expect(MeetingTasks.existing("**Я:** кешування імпорту — запланувати окремо, потрібні налаштування DevOps (некритично).", in: d, meeting: m)?.text.hasPrefix("Імпорт") == true)
        // Інший пункт того самого міту — не збіг.
        #expect(MeetingTasks.existing("**DevOps:** задеплоїти Atlas цього тижня.", in: d, meeting: m) == nil)
        #expect(MeetingTasks.existing("**Я:** WEB-120 — замінити картинку на сторінці входу", in: d, meeting: m) == nil)
        // Без міту або з іншого міту — лише точний ключ.
        #expect(MeetingTasks.existing("**Я:** інструкція до Atlas.", in: d) == nil)
        #expect(MeetingTasks.existing("**Я:** інструкція до Atlas.", in: d, meeting: "2026-11-09-other") == nil)
    }
}
