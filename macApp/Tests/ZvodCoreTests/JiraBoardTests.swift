import Testing
import Foundation
@testable import ZvodCore

@Suite struct JiraBoardTests {
    static let sample = """
    {"site": "shop.atlassian.net", "jql": "project IN (SHOP)", "fetched_at": "2026-11-02T11:05",
     "issues": [
      {"key": "SHOP-1", "url": "https://x/browse/SHOP-1", "project": "SHOP", "summary": "Промокоди", "type": "Bug", "status": "In Progress", "status_cat": "In Progress", "priority": "Medium", "assignee": "Dariia", "reporter": "", "created": "2026-10-01", "updated": "2026-10-30", "resolved": "", "due": "", "labels": [], "components": [], "parent": "", "parent_summary": "", "fix_versions": [], "links": []},
      {"key": "SHOP-2", "url": "https://x/browse/SHOP-2", "project": "SHOP", "summary": "Фіди", "type": "Task", "status": "Ready for test", "status_cat": "In Progress", "priority": "Medium", "assignee": "", "reporter": "", "created": "2026-10-01", "updated": "2026-11-01", "resolved": "", "due": "", "labels": ["be"], "parent": "SHOP-9", "parent_summary": "Епік"},
      {"key": "SHOP-3", "url": "https://x/browse/SHOP-3", "project": "SHOP", "summary": "У беклозі", "type": "Task", "status": "Backlog", "status_cat": "To Do", "assignee": "Dariia", "updated": "2026-09-01"},
      {"key": "SHOP-4", "url": "https://x/browse/SHOP-4", "project": "SHOP", "summary": "Зроблено", "type": "Task", "status": "Done", "status_cat": "Done", "assignee": "Pavel", "updated": "2026-09-01"},
      {"key": "SHOP-5", "url": "https://x/browse/SHOP-5", "project": "SHOP", "summary": "Ще одна Dariia", "type": "Task", "status": "To Do", "status_cat": "To Do", "assignee": "Dariia", "updated": "2026-10-20"}
     ]}
    """

    static let shop = JiraBoard(id: "shop", title: "Shop", site: "shop.atlassian.net",
                                      jql: "project IN (SHOP)", boardName: "Shop", project: ProjectCode("shop"))

    @Test func loadsAndFilters() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("zvod-jira-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("projects/shop"), withIntermediateDirectories: true)
        try Self.sample.write(to: Self.shop.dumpURL(lebase: dir), atomically: true, encoding: .utf8)

        let d = try JiraBoardData.load(Self.shop, lebase: dir)
        #expect(d.total == 5)
        #expect(d.inWork.map(\.key) == ["SHOP-1", "SHOP-2", "SHOP-5"])
        #expect(d.fetchedAt != nil)
        #expect(d.statuses.map(\.name) == ["In Progress", "Ready for test", "To Do"])   // по 1 — за назвою
        #expect(d.assignees.map { "\($0.name) \($0.count)" } == ["Dariia 2", "без виконавця 1"])

        let byPerson = d.groups(status: nil, assignee: nil, search: "", byPerson: true)
        #expect(byPerson.map(\.title) == ["Dariia", "без виконавця"])
        #expect(byPerson[0].items.map(\.key) == ["SHOP-1", "SHOP-5"])   // за updated, новіші вище

        let byStatus = d.groups(status: nil, assignee: "Dariia", search: "", byPerson: false)
        #expect(byStatus.map(\.title) == ["In Progress", "To Do"])
        #expect(d.groups(status: nil, assignee: nil, search: "фід", byPerson: false).flatMap(\.items).map(\.key) == ["SHOP-2"])

        // Приховані статуси — з налаштувань проєкту; типово лише Backlog.
        #expect(!JiraBoard.isInWork(d.inWork[2], hidden: ["Backlog", "To Do"]))
        #expect(JiraBoard.isInWork(d.inWork[2], hidden: JiraBoard.defaultHiddenStatuses))
        let hidden = try JiraBoardData.load(Self.shop, lebase: dir, hidden: ["Backlog", "To Do"])
        #expect(hidden.inWork.map(\.key) == ["SHOP-1", "SHOP-2"])
    }

    @Test func chipsByCountNoAssigneeLast() {
        func issue(_ k: String, _ st: String, _ a: String) -> JiraIssue {
            try! JSONDecoder().decode(JiraIssue.self, from: Data("{\"key\": \"\(k)\", \"status\": \"\(st)\", \"status_cat\": \"In Progress\", \"assignee\": \"\(a)\"}".utf8))
        }
        let items = [issue("A-1", "Waiting", ""), issue("A-2", "Waiting", ""), issue("A-3", "Waiting", ""),
                     issue("A-4", "In Progress", "Sofia"), issue("A-5", "INBOX", "Ivan"), issue("A-6", "INBOX", "Ivan")]
        let d = JiraBoardData(board: Self.shop, fetchedAt: nil, total: items.count, inWork: items)
        #expect(d.statuses.map(\.name) == ["Waiting", "INBOX", "In Progress"])
        #expect(d.assignees.map(\.name) == ["Ivan", "Sofia", "без виконавця"])
        #expect(d.groups(status: nil, assignee: nil, search: "", byPerson: true).map(\.title) == ["Ivan", "Sofia", "без виконавця"])
    }
}

/// Jira — вбудоване джерело (20.11): розбір REST, знімок у форматі jira-dump.json, міграція, env-файл, розклад.
@Suite struct JiraSourceTests {
    @Test func flattenMatchesDumpFormat() throws {
        let issue: [String: Any] = ["key": "PORT-7", "fields": [
            "summary": "Логін", "project": ["key": "PORT"], "issuetype": ["name": "Bug"],
            "status": ["name": "In Progress", "statusCategory": ["name": "In Progress"]], "priority": ["name": "High"],
            "assignee": ["displayName": "Олена"], "created": "2026-11-01T10:00:00.000+0200", "updated": "2026-11-19T09:00:00.000+0200",
            "labels": ["be"], "components": [["name": "API"]], "parent": ["key": "PORT-1", "fields": ["summary": "Епік"]],
            "fixVersions": [["name": "1.2"]], "issuelinks": [["outwardIssue": ["key": "PORT-9"]]],
            "comment": ["comments": [["author": ["displayName": "Ігор"], "created": "2026-11-18T12:00:00.000+0200",
                                      "body": ["type": "doc", "content": [["type": "paragraph", "content": [["type": "text", "text": "Глянь"]]]]]]]],
        ]]
        let r = JiraClient.flatten(issue, site: "acme.atlassian.net", comments: true)
        #expect(r["url"] as? String == "https://acme.atlassian.net/browse/PORT-7")
        #expect(r["created"] as? String == "2026-11-01" && r["status_cat"] as? String == "In Progress")
        #expect(r["parent_summary"] as? String == "Епік" && (r["links"] as? [String]) == ["PORT-9"])
        #expect(((r["comments"] as? [[String: Any]])?.first?["body"] as? String) == "Глянь")
        // Знімок розбирається тим самим JiraDump, що й старий дамп.
        let data = JiraSnapshot.data(site: "acme.atlassian.net", jql: "project = PORT", rows: [r])
        let dump = try JSONDecoder().decode(JiraDump.self, from: data)
        #expect(dump.issues.first?.key == "PORT-7" && dump.issues.first?.assignee == "Олена" && dump.fetchedAt != nil)
    }

    @Test func searchAndBoardsParsing() {
        let s = JiraClient.parseSearch(Data(#"{"issues":[{"key":"A-1"}],"nextPageToken":"t2","isLast":false}"#.utf8))
        #expect(s?.issues.count == 1 && s?.next == "t2" && s?.isLast == false)
        let b = JiraClient.parseBoards(Data(#"{"isLast":true,"values":[{"id":3,"name":"Portal","location":{"projectKey":"PORT"}}]}"#.utf8))
        #expect(b.boards == [.init(id: 3, name: "Portal", projectKey: "PORT")] && b.isLast)
        #expect(JiraClient.stripOrderBy("project = PORT ORDER BY Rank ASC") == "project = PORT")
        #expect(JiraClient.normalizeSite("https://Acme.atlassian.net/jira/software") == "acme.atlassian.net")
    }

    @Test func envFileAndMigration() {
        let env = JiraEnvFile.parse("""
        # робоча
        JIRA_SITE_1=acme.atlassian.net
        JIRA_EMAIL_1="me@acme.com"
        JIRA_TOKEN_1='tok1'
        JIRA_SITE_2=client.atlassian.net
        JIRA_EMAIL_2=me@gmail.com
        """)
        #expect(env == [.init(site: "acme.atlassian.net", email: "me@acme.com", token: "tok1")], "без токена — не беремо")

        var c = LebaseConfig()
        c.boards = [.init(project: "work", hiddenStatuses: ["Backlog", "To Do"])]
        let first = c.migrateJiraBoards(dumps: [("work", "acme.atlassian.net", "project IN (WEB, APP)"),
                                                ("shop", "shop.atlassian.net", "project IN (SHOP)")])
        #expect(first)
        #expect(c.jiraBoards.map(\.id) == ["work", "shop"])
        #expect(c.hiddenStatuses(board: "work") == ["Backlog", "To Do"], "приховані статуси лишаються")
        #expect(c.jira?.sites.map(\.site) == ["acme.atlassian.net", "shop.atlassian.net"])
        let again = c.migrateJiraBoards(dumps: [("work", "acme.atlassian.net", "x")])
        #expect(!again, "вдруге — нічого")
        #expect(c.jiraBoards[0].dumpPath == "projects/work/jira-dump.json")
        let extra = JiraBoard(LebaseConfig.Board(project: "work", hiddenStatuses: [], key: "support", site: "s", jql: "q"))
        #expect(extra.dumpPath == "projects/work/jira-dump-support.json")
    }

    @Test func scheduleOnlyInWorkingHours() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "Europe/Kyiv")!
        func at(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }
        let wedMorning = at("2026-11-18T08:30:00Z")   // ср 10:30 Київ
        #expect(JiraSchedule.due(last: nil, interval: 3600, now: wedMorning, calendar: cal))
        #expect(!JiraSchedule.due(last: wedMorning.addingTimeInterval(-600), interval: 3600, now: wedMorning, calendar: cal))
        #expect(!JiraSchedule.due(last: nil, interval: 3600, now: at("2026-11-21T08:30:00Z"), calendar: cal), "субота")
        #expect(!JiraSchedule.due(last: nil, interval: nil, now: wedMorning, calendar: cal), "вручну")
    }
}

@Suite struct JiraIgnoreTests {
    @Test func snapshotsStayOutOfGit() {
        #expect(JiraSnapshot.ignoring("node_modules\n")?.hasSuffix("projects/*/jira-dump*.json\n") == true)
        #expect(JiraSnapshot.ignoring("a\nprojects/*/jira-dump*.json\n") == nil)
        #expect(AgentConstitution.text(for: .task(text: "x", project: nil), privatePaths: [], jira: true).contains("jira-dump"))
        #expect(!AgentConstitution.text(for: .task(text: "x", project: nil), privatePaths: []).contains("jira-dump"))
    }
}
