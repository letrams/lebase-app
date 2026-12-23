import Foundation

/// Усе, що `AppModel.reload()` читає з файлів бази, — одним знімком (21.11). Читання — чиста функція без UI, тож її можна
/// робити поза головним потоком: зміни ззовні (FSEvents — агент, Збір, git pull) і старт читають знімок у фоні, а
/// головний потік лише застосовує готове. Свої правки аппки, після яких код одразу читає стан, і далі читають синхронно
/// (`AppModel.reload()`), тим самим `read`.
public struct BaseSnapshot: @unchecked Sendable {
    public var config: LebaseConfig
    public var tasks: TasksDocument?
    /// Не прочитався tasks.md — текст помилки для `loadError`.
    public var tasksError: String?
    public var focus: [String]
    public var meetings: [MeetingSummary]
    public var allMeetings: [MeetingFile]
    public var inbox: [InboxItem]
    public var inboxSuggestions: [String: InboxSuggestion]
    public var calendarFile: CalendarFile?
    public var priority: PriorityFile?
    public var zvodka: ZvodkaState?
    public var zvodkaRuns: [(url: URL, run: ZvodkaRun)]
    public var reviewEvidence: WeeklyReview.EvidenceFile?
    public var modules: [(folder: String, manifest: ModuleManifest?, error: String?)]
    public var todayLayout: TodayLayout
    public var threads: [String: TaskThread]
    public var projectDirs: [ProjectCode]
    public var hasJiraDump: Bool

    /// Прочитати базу. Ставить `PrivatePaths.current` і `SphereAliases` (обидва під замком) до розбору tasks.md —
    /// як і раніше в `reload()`: секції розпізнаються за сферами конфігу.
    public static func read(_ lebase: Lebase) -> BaseSnapshot {
        let root = lebase.root
        let config = LebaseConfig.load(lebase: root)
        PrivatePaths.current = config.privatePathsResolved
        var tasks: TasksDocument?
        var tasksError: String?
        do {
            let text = try String(contentsOf: lebase.tasks, encoding: .utf8)
            applyAliases(config: config, tasksText: text)
            tasks = TasksDocument(text: text)
        } catch {
            tasksError = "tasks.md: \(error.localizedDescription)"
        }
        let fm = FileManager.default
        let projects = ((try? fm.contentsOfDirectory(atPath: root.appendingPathComponent("projects").path)) ?? [])
            .filter { !$0.hasPrefix(".") && !$0.hasPrefix("_") }
            .filter { var d: ObjCBool = false; return fm.fileExists(atPath: root.appendingPathComponent("projects/\($0)").path, isDirectory: &d) && d.boolValue }
            .sorted().map(ProjectCode.init)
        return BaseSnapshot(
            config: config, tasks: tasks, tasksError: tasksError,
            focus: (try? String(contentsOf: lebase.index, encoding: .utf8)).map(IndexFocus.parse) ?? [],
            meetings: Meetings.recent(lebase: root, limit: 40),
            allMeetings: Meetings.all(lebase: root),
            inbox: Inbox.list(lebase: root),
            inboxSuggestions: InboxSuggestion.load(lebase: root),
            calendarFile: CalendarFile.load(lebase: root),
            priority: PriorityFile.load(lebase: root),
            zvodka: ZvodkaState.load(lebase: root),
            zvodkaRuns: ZvodkaRuns.list(lebase: root),
            reviewEvidence: WeeklyReview.EvidenceFile.load(lebase: root),
            modules: ModuleAPI.list(lebase: root),
            todayLayout: TodayLayout.load(lebase: root),
            threads: Threads.all(lebase: root),
            projectDirs: projects,
            hasJiraDump: projects.contains { fm.fileExists(atPath: root.appendingPathComponent("projects/\($0.code)/jira-dump.json").path) })
    }

    /// Псевдоніми сфер з конфігу і заголовків секцій tasks.md (`SphereAliases`).
    public static func applyAliases(config: LebaseConfig, tasksText: String) {
        let titles = tasksText.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { $0.hasPrefix("## ") }.map { String($0.dropFirst(3)) }
        SphereAliases.current = SphereAliases.build(spheres: config.spheres.map { ($0.code, $0.title) }, sectionTitles: titles)
        SphereAliases.first = config.spheres.first { !$0.isArchived }?.code
    }
}
