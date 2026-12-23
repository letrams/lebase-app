import SwiftUI
import ZvodCore

/// Вкладка «База» (⌘6, макет MVP «База»): дерево md lebase, перегляд файлу, де згадується, хвости, зміни,
/// тред «Запитати агента про цей файл»; пошук по тексту ⌘⇧F. Скан і пошук — у фоні.
@MainActor
final class BaseModel: ObservableObject {
    enum Sidebar { case tree, recent }

    @Published private(set) var index: BaseIndex?
    /// Коли дерево востаннє переіндексовано (Налаштування → База → «Перечитати базу»).
    @Published private(set) var scannedAt: Date?
    /// SET-05a (8): «індексую 680 з 1 240» — лише для явного «Перечитати базу»; усього — з минулого скану.
    @Published private(set) var scanProgress: (done: Int, total: Int)?
    @Published private(set) var selected: String?
    @Published private(set) var text: String?
    @Published private(set) var doc: MarkdownDoc?
    @Published private(set) var aliases: [String] = []
    @Published private(set) var mentions: [BaseMention]?
    @Published private(set) var fileLog: [GitCommit] = []
    @Published var raw = false
    @Published var sidebar: Sidebar = .tree
    @Published var nameQuery = ""
    @Published var expanded: Set<String> = []
    @Published var allMentions = false
    @Published var askDraft = ""
    /// Поле «Запитати агента про цей файл» — той самий `AgentComposer`, що скрізь.
    let askComposer = ComposerState()
    @Published var threadOpen = false
    /// MAIN-06a: у центрі — сама приватна зона (клік на папку з замком), а не файл.
    @Published private(set) var zone: String?
    /// Скільки файлів було при останньому скані — для «Читаю базу… · N файлів» (MAIN-06c).
    @Published private(set) var lastFileCount: Int? = UserDefaults.standard.object(forKey: "baseFileCount") as? Int
    /// Чи кожна зона поза git (`PrivatePaths.gitState`), рахується у фоні при скані.
    @Published private(set) var zoneGit: [String: PrivatePaths.GitState] = [:]
    /// ⌘P: сфокусувати пошук за назвою (лічильник — щоб onChange спрацьовував щоразу).
    @Published var focusNameTick = 0

    // Пошук по тексту (⌘⇧F)
    @Published var searchShown = false
    @Published var searchQuery = "" { didSet { if searchQuery != oldValue { scheduleSearch() } } }
    @Published var searchGroup: String?
    @Published private(set) var hits: [BaseSearchHit] = []
    @Published private(set) var searching = false

    private var root: URL?
    private var loaded = false
    private var mtime: Date?
    private var searchWork: DispatchWorkItem?
    private var scanGen = 0

    var isPrivate: Bool { selected.map(BaseIndex.isPrivate) ?? false }

    func loadIfNeeded(root: URL) {
        self.root = root
        guard !loaded else { return }
        loaded = true
        rescan()
    }

    /// Після FSEvents: перескан дерева, перечитати відкритий файл, якщо змінився.
    func reload(root: URL) {
        if self.root != root { selected = nil; text = nil; doc = nil }
        self.root = root
        guard loaded else { return }
        rescan()
    }

    /// «Перечитати базу» (SET-04b / SET-05a (8)): перескан з прогресом, пошук тим часом — по старому індексу.
    func rescanNow(root: URL) {
        self.root = root
        loaded = true
        rescan(showProgress: true)
    }

    private func rescan(showProgress: Bool = false) {
        guard let root else { return }
        scanGen += 1
        let gen = scanGen
        let zones = BaseIndex.privatePaths
        let total = max(lastFileCount ?? UserDefaults.standard.integer(forKey: "baseFileCount"), 1)
        if showProgress { scanProgress = (0, total) }
        Task.detached(priority: .utility) {
            let idx = BaseIndex.scan(root: root, privatePaths: zones, progress: showProgress ? { n in
                Task { @MainActor in if gen == self.scanGen { self.scanProgress = (n, max(total, n)) } }
            } : nil)
            var states: [String: PrivatePaths.GitState] = [:]
            for z in zones { states[z] = PrivatePaths.gitState(z, root: root) }
            let zoneStates = states
            await MainActor.run {
                guard gen == self.scanGen else { return }
                self.index = idx
                self.zoneGit = zoneStates
                self.lastFileCount = idx.files.count
                UserDefaults.standard.set(idx.files.count, forKey: "baseFileCount")
                if let z = self.zone, !BaseIndex.isPrivateRoot(z) { self.zone = nil }
                self.scannedAt = Date()
                self.scanProgress = nil
                if let s = self.selected, idx.contains(s) {
                    self.loadSelected(force: false)
                } else if self.zone == nil {
                    self.open(idx.contains("index.md") ? "index.md" : idx.files.first?.path ?? "")
                }
                if self.searchShown { self.scheduleSearch() }
            }
        }
    }

    func open(_ path: String) {
        guard !path.isEmpty else { return }
        // Шлях самої зони (з Налаштувань, з лінка) — показати зону, а не шукати файл.
        if BaseIndex.isPrivateRoot(path) { openZone(path); return }
        zone = nil
        if selected != path {
            selected = path
            threadOpen = false
            allMentions = false
            askDraft = ""
        }
        expanded.formUnion(BaseIndex.ancestors(of: path))
        loadSelected(force: true)
    }

    private func loadSelected(force: Bool) {
        guard let root, let path = selected else { return }
        let url = root.appendingPathComponent(path)
        let m = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        if !force, m == mtime { refreshSide(path: path, root: root); return }
        mtime = m
        guard let t = try? String(contentsOf: url, encoding: .utf8) else {
            text = nil; doc = nil; mentions = []; fileLog = []
            return
        }
        text = t
        doc = MarkdownDoc.parse(t)
        aliases = BaseLinks.aliases(path: path, text: t)
        if force { mentions = nil; fileLog = [] }
        refreshSide(path: path, root: root)
    }

    /// Права колонка: хто згадує файл (усі md без приватних + треди) і коміти, що його чіпали.
    /// Попередній пошук згадок: новий вибір файлу його скасовує (25.11 — раніше кожен клік лишав повний прохід базою
    /// працювати далі, і кілька таких разом тримали CPU хвилинами).
    private var sideTask: Task<Void, Never>?

    private func refreshSide(path: String, root: URL) {
        let paths = BaseIndex.isPrivate(path) ? [] : (index?.searchable ?? [])
        sideTask?.cancel()
        sideTask = Task.detached(priority: .utility) {
            let found = paths.isEmpty ? [] : BaseLinks.find(target: path, root: root, paths: paths, cancelled: { Task.isCancelled })
            if Task.isCancelled { return }
            let log = (try? Git.fileHistory(path, repo: root, limit: 5)) ?? []
            if Task.isCancelled { return }
            await MainActor.run {
                guard self.selected == path else { return }
                self.mentions = found
                self.fileLog = log
            }
        }
    }

    // MARK: Приватна зона (MAIN-06a)

    /// Клік на папку з замком: зона в центрі і, якщо замкнено, — одразу системний запит Touch ID.
    func openZone(_ path: String) {
        zone = path
        threadOpen = false
        expanded.formUnion(BaseIndex.ancestors(of: path) + [path])
        if !PrivateZone.shared.isUnlocked { PrivateZone.shared.unlock() }
    }

    /// Файли зони для списку, новіші зверху.
    func zoneFiles(_ zone: String) -> [BaseFile] {
        (index?.files ?? []).filter { PrivatePaths.contains($0.path, in: [zone]) }.sorted { $0.modified > $1.modified }
    }

    /// Стан git зони (`PrivatePaths.gitState`) для замка і Налаштувань (`ZoneGitWarnings`); nil — ще не перевірено.
    func zoneGitState(_ zone: String) -> PrivatePaths.GitState? { zoneGit[zone] }

    /// «Додати в .gitignore» (SET-05, MAIN-06a): дописати `<зона>/` у `.gitignore` бази, без коміту
    /// (там можуть бути незакомічені правки людини) — як автовиправлення `.lebase/runs/`. Потім перерахувати стан.
    func ignoreZone(_ zone: String) {
        let root = self.root ?? AppModel.shared.lebase.root
        let u = root.appendingPathComponent(".gitignore")
        let text = (try? String(contentsOf: u, encoding: .utf8)) ?? ""
        let next = PrivatePaths.ignoring(zone, in: text)
        if next != text { try? next.write(to: u, atomically: true, encoding: .utf8) }
        AppModel.shared.showToast("«\(zone)/» додано в .gitignore — в історію змін не потрапить")
        refreshZoneGit()
    }

    /// Перерахувати лише стан git зон (без перескану дерева).
    func refreshZoneGit() {
        let root = self.root ?? AppModel.shared.lebase.root
        let zones = BaseIndex.privatePaths
        Task.detached(priority: .utility) {
            var states: [String: PrivatePaths.GitState] = [:]
            for z in zones { states[z] = PrivatePaths.gitState(z, root: root) }
            let result = states
            await MainActor.run { self.zoneGit = result }
        }
    }

    // MARK: Пошук по тексту

    func showSearch() {
        searchShown = true
        if !searchQuery.isEmpty { scheduleSearch() }
    }

    private func scheduleSearch() {
        searchWork?.cancel()
        let q = searchQuery.trimmed
        guard q.count >= 2, let root, let paths = index?.searchable else { hits = []; searching = false; return }
        searching = true
        let work = DispatchWorkItem { [weak self] in
            Task.detached(priority: .userInitiated) {
                let found = BaseSearch.search(q, root: root, paths: paths)
                await MainActor.run {
                    guard let self, self.searchQuery.trimmed == q else { return }
                    self.hits = found
                    self.searching = false
                    if let g = self.searchGroup, !found.contains(where: { $0.group == g }) { self.searchGroup = nil }
                }
            }
        }
        searchWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18, execute: work)
    }

    /// Групи для чипів у порядку кількості збігів.
    var hitGroups: [(name: String, count: Int)] {
        var counts: [String: Int] = [:]
        for h in hits { counts[h.group, default: 0] += 1 }
        return counts.map { ($0.key, $0.value) }.sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
    }

    var visibleHits: [BaseSearchHit] { searchGroup.map { g in hits.filter { $0.group == g } } ?? hits }
}
