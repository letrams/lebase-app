import Foundation
import Testing
@testable import ZvodCore

/// MAIN-02k: файли, які змінив хід агента в треді.
@Suite struct ThreadFilesTests {
    let at = DateFormats.fileStamp.date(from: "2026-11-24-2251")!

    func rec(_ id: String, thread: String, ended: Date?) -> AgentRunRecord {
        AgentRunRecord(id: id, kind: .thread(threadId: thread, title: "t", text: "x", prompt: "p", sessionId: nil),
                       startedAt: at.addingTimeInterval(-30), endedAt: ended, status: .success)
    }

    @Test func matchesRunByThreadAndMinute() {
        let me = TaskThread.Message(author: .me, at: at, text: "x")
        let a1 = TaskThread.Message(author: .agent, at: at, text: "перша")
        let a2 = TaskThread.Message(author: .agent, at: at, text: "друга")
        let runs = [rec("a", thread: "other", ended: at.addingTimeInterval(20)),
                    rec("b", thread: "t1", ended: at.addingTimeInterval(-5)),
                    rec("late", thread: "t1", ended: at.addingTimeInterval(44)),
                    rec("early", thread: "t1", ended: at.addingTimeInterval(11)),
                    rec("open", thread: "t1", ended: nil)]
        // Дві відповіді в одній хвилині — кожна свій хід, по черзі.
        let m = ThreadFiles.match([me, a1, me, a2], thread: "t1", runs: runs)
        #expect(m[1]?.id == "early" && m[3]?.id == "late" && m[0] == nil && m[2] == nil)
        #expect(ThreadFiles.match([a1], thread: "t1", runs: [rec("open", thread: "t1", ended: nil)]).isEmpty)
    }

    @Test func candidateNames() {
        let names = ["2026-11-24-2250-thread.jsonl", "2026-11-24-1500-thread.jsonl", "2026-11-24-2250-zvodka.jsonl",
                     "2026-11-25-0900-thread.jsonl", "2026-11-24-1700-thread.jsonl"]
        #expect(ThreadFiles.candidateRunNames(names, from: at, to: at) == ["2026-11-24-1700-thread.jsonl", "2026-11-24-2250-thread.jsonl"])
    }

    @Test func parseCommit() {
        let ns = "A\tprojects/web/todo.md\nM\tprojects/web/index.md\nD\tprojects/web/old.md\nM\t.lebase/threads/t1.md\n"
        let num = "12\t0\tprojects/web/todo.md\n2\t0\tprojects/web/index.md\n0\t9\tprojects/web/old.md\n-\t-\tattachments/x.png\n"
        let order = ThreadFiles.visible(["projects/web/todo.md", "projects/web/index.md", ".lebase/threads/t1.md", "projects/web/old.md"])
        let e = ThreadFiles.parse(nameStatus: ns, numstat: num, order: order)
        #expect(e.map(\.change) == [.created, .modified, .deleted])
        #expect(e[1].added == 2 && e[1].removed == 0 && e[0].added == nil)
        #expect(e[0].name == "todo.md" && e[0].folder == "projects/web/")
        #expect(ThreadFiles.Entry(path: "tasks.md", change: .modified).folder == "")
    }

    @Test func uncommittedAndLive() {
        let u = ThreadFiles.uncommitted(["a.md", "b.md"], exists: { $0 == "a.md" })
        #expect(u.map(\.change) == [.modified, .deleted])
        let l = ThreadFiles.live(["projects/x.md", ".lebase/threads/t.md", "/tmp/out.txt", "projects/x.md"])
        #expect(l == [ThreadFiles.Entry(path: "projects/x.md", change: .writing)])
    }

    @Test func linkifyCodePaths() {
        let link: (String) -> String? = { $0.hasSuffix(".md") ? "lebase-file:\($0)" : nil }
        let md = """
        Створив `projects/web/todo.md` і `SKIP LOCKED`; уже [`a.md`](a.md).
        ```
        `projects/in-code.md`
        ```
        ``x.md``
        """
        let out = ThreadFiles.linkify(md, link: link)
        #expect(out.contains("[`projects/web/todo.md`](lebase-file:projects/web/todo.md)"))
        #expect(out.contains("`SKIP LOCKED`;"))
        #expect(out.contains("[`a.md`](a.md)") && !out.contains("[[`a.md`]"))
        #expect(out.contains("\n`projects/in-code.md`\n"))
        #expect(out.hasSuffix("``x.md``"))
    }

    @Test func linkablePaths() {
        let ok: (String) -> Bool = { ["projects/web/index.md", "tasks.md"].contains($0) }
        #expect(ThreadFiles.linkablePath("projects/web/index.md", exists: ok) == "projects/web/index.md")
        #expect(ThreadFiles.linkablePath("./tasks.md", exists: ok) == "tasks.md")
        #expect(ThreadFiles.linkablePath("projects/web/plan-2025.md", exists: ok) == nil)
        #expect(ThreadFiles.linkablePath("~/notes.md", exists: { _ in true }) == nil)
        #expect(ThreadFiles.linkablePath("../x.md", exists: { _ in true }) == nil)
        #expect(ThreadFiles.linkablePath("git status", exists: { _ in true }) == nil)
        #expect(ThreadFiles.linkablePath("SKIP LOCKED", exists: { _ in true }) == nil)
        #expect(ThreadFiles.linkablePath("enqueue()", exists: { _ in true }) == nil)
    }
}
