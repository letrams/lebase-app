import Foundation
import ZvodCore

/// MAIN-01h «Порядок» / SET-14c: фонова робота локальної моделі. Після змін бази (не частіше `every`) — кандидати з ядра
/// (`Tidy`), моделлю підтверджуємо «злити» і пропонуємо проєкт мітам без нього; «застарілі» — без моделі. Стан —
/// `.lebase/local.json` → `tidy` (`TidyState`). Лише з перемикачем у Лабораторії і доступною моделлю; без неї — нічого.
@MainActor
final class TidyRunner: ObservableObject {
    static let shared = TidyRunner()
    static let every: TimeInterval = 20 * 60

    @Published private(set) var state = TidyState()
    @Published private(set) var running = false
    /// Остання дія на картці — «Злито в «…»» зі «Скасувати ⌘Z» і «наступна ›».
    @Published var done: Done?

    struct Done: Equatable {
        let text: String
        let before: [String]?
        let after: [String]?
        let id: String
        /// «Не треба» — «Скасувати ⌘Z» повертає пропозицію.
        var restore: TidySuggestion? = nil
    }

    private var root: URL?

    var enabled: Bool { UserDefaults.standard.bool(forKey: LocalModel.enabledKey) && LocalModel.status.isAvailable }

    func load(_ lebase: URL) {
        root = lebase
        let s = TidyState.load(lebase: lebase)
        if s != state { state = s }
    }

    func save() { if let root { TidyState.save(state, lebase: root) } }

    /// Після змін бази: прибрати неактуальні, і раз на `every` — новий прогін моделі.
    func kick(model: AppModel) {
        guard let doc = model.tasks else { return }
        if root != model.lebase.root { load(model.lebase.root) }
        let before = state.suggestions
        state.merge([]) { Tidy.alive($0, in: doc) }
        if state.suggestions != before { save() }
        guard enabled, !running, Date().timeIntervalSince(state.lastRun ?? .distantPast) > Self.every else { return }
        run(model: model, doc: doc)
    }

    /// Перевірка (лише dev/пісочниця): `lebase://debug/tidy` — прогін зараз, без паузи.
    func runNow(model: AppModel) {
        guard let doc = model.tasks, !running else { return }
        if root != model.lebase.root { load(model.lebase.root) }
        run(model: model, doc: doc)
    }

    private func run(model: AppModel, doc: TasksDocument) {
        running = true
        let meetings = model.allMeetings.filter { $0.project == nil }.prefix(4)
        let spheres = model.sphereHintsForModel()
        let lebase = model.lebase.root
        Task { @MainActor in
            defer { self.running = false }
            var fresh = Tidy.staleCandidates(doc)
            var stats = LocalModelStats.load(lebase: lebase)
            var failures: [(kind: String, what: String, reason: String)] = []
            #if canImport(FoundationModels)
            if #available(macOS 26, *) {
                for (a, b, _) in Tidy.mergeCandidates(doc) {
                    let id = Tidy.mergeId(a.text, b.text)
                    guard !self.state.dismissed.contains(id), !self.state.suggestions.contains(where: { $0.id == id }) else { continue }
                    let t0 = Date()
                    do {
                        let r = try await LocalTidy.sameTask(a.text, b.text)
                        stats.timing(TidySuggestion.Kind.merge.statKind, ms: Int(Date().timeIntervalSince(t0) * 1000))
                        if r.same {
                            // Лишається раніший у файлі (його вже знають), пізніший стає коментарем.
                            let (keep, drop) = a.lineIndex <= b.lineIndex ? (a, b) : (b, a)
                            fresh.append(TidySuggestion(id: id, kind: .merge, project: keep.project?.code, task: keep.text, other: drop.text, why: r.why))
                        }
                    } catch {
                        stats.record(TidySuggestion.Kind.merge.statKind, .failed)
                        failures.append((TidySuggestion.Kind.merge.statKind, "не вдалось порівняти «\(a.text)» і «\(b.text)»", error.localizedDescription))
                    }
                }
                // MAIN-01h «сфера»: свіжі хвости — модель вгадує сферу; інша, ніж стоїть, — пропозиція «Перенести».
                var checked: [String] = []
                for t in Tidy.sphereCandidates(doc, checked: Set(self.state.sphereChecked ?? [])) where spheres.count > 1 {
                    let id = Tidy.sphereId(t.text)
                    checked.append(id)
                    guard !self.state.dismissed.contains(id), let cur = t.project?.code else { continue }
                    do {
                        if let g = try await LocalSphereGuess.guess(task: t.text, spheres: spheres), g.code != cur {
                            fresh.append(TidySuggestion(id: id, kind: .sphere, project: cur, task: t.text, target: g.code, why: g.why))
                        }
                    } catch {
                        stats.record(TidySuggestion.Kind.sphere.statKind, .failed)
                        failures.append((TidySuggestion.Kind.sphere.statKind, "не вдалось вгадати сферу для «\(t.text)»", error.localizedDescription))
                    }
                }
                self.state.markSphereChecked(checked)
                for m in meetings where !spheres.isEmpty {
                    let id = "meeting:" + m.url.lastPathComponent
                    guard !self.state.dismissed.contains(id) else { continue }
                    do {
                        if let g = try await LocalSphereGuess.guess(task: "Міт «\(m.title)» з \(m.people.prefix(4).joined(separator: ", "))", spheres: spheres) {
                            fresh.append(TidySuggestion(id: id, kind: .meeting, task: m.title, other: "meetings/" + m.url.lastPathComponent,
                                                        target: g.code, why: g.why))
                        }
                    } catch {
                        stats.record(TidySuggestion.Kind.meeting.statKind, .failed)
                        failures.append((TidySuggestion.Kind.meeting.statKind, "не вдалось вгадати сферу міту «\(m.title)»", error.localizedDescription))
                    }
                }
            }
            #endif
            let had = Set(self.state.suggestions.map(\.id))
            self.state.merge(fresh) { Tidy.alive($0, in: doc) }
            self.state.lastRun = Date()
            self.state.scannedTails = doc.openItems.count
            self.state.scannedMeetings = meetings.count
            self.state.proposed = self.state.suggestions.filter { !had.contains($0.id) }.count
            self.save()
            LocalModelStats.save(stats, lebase: lebase)
            // SET-14d: історія — нові пропозиції, збої, і ті, що зникли без рішення.
            let suggestions = self.state.suggestions
            LocalModelLog.update(lebase: lebase) { log in
                for sg in suggestions where !had.contains(sg.id) { log.proposed(id: sg.id, kind: sg.kind.statKind, what: sg.logLine, ref: sg.logRef) }
                for f in failures { log.add(kind: f.kind, what: f.what, reason: f.reason, .failed) }
                log.expire(alive: Set(suggestions.map(\.id)), kinds: Set(TidySuggestion.Kind.allCases.map(\.statKind)))
            }
        }
    }

    // MARK: Картка

    /// Що показує картка зараз: «нова пропозиція на «Сьогодні» — не частіше разу на день»; після дії — та сама, доки «наступна ›».
    func current(focus: String?) -> TidySuggestion? {
        let list = state.pending(focus: focus)
        guard !list.isEmpty else { return nil }
        let today = DateFormats.isoDay.string(from: Date())
        if let id = state.shownId, let s = list.first(where: { $0.id == id }) { return s }
        if state.shownDay == today, state.shownId != nil { return nil }   // сьогоднішню вже показали і розібрали
        return list.first
    }

    func markShown(_ s: TidySuggestion) {
        guard state.shownId != s.id else { return }
        state.shownId = s.id
        state.shownDay = DateFormats.isoDay.string(from: Date())
        save()
    }

    /// Клік по мітці на хвості — ця пропозиція на картці.
    func show(_ s: TidySuggestion) {
        done = nil
        state.shownId = s.id
        state.shownDay = DateFormats.isoDay.string(from: Date())
        save()
    }

    /// «наступна ›» — людина сама просить ще одну сьогодні.
    func next(focus: String?) {
        done = nil
        state.shownId = state.pending(focus: focus).first?.id
        state.shownDay = DateFormats.isoDay.string(from: Date())
        save()
    }

    func resolve(_ s: TidySuggestion, outcome: LocalModelOutcome, done: Done?) {
        if outcome == .rejected { state.dismiss(s.id) } else { state.resolve(s.id) }
        save()
        self.done = done
        if let root {
            var stats = LocalModelStats.load(lebase: root)
            stats.record(s.kind.statKind, outcome)
            LocalModelStats.save(stats, lebase: root)
            LocalModelLog.update(lebase: root) { $0.decide(id: s.id, kind: s.kind.statKind, what: s.logLine, ref: s.logRef, outcome) }
        }
    }

    /// «Скасувати» після «Не треба»: пропозиція знову на картці.
    func undismiss(_ s: TidySuggestion) {
        state.undismiss(s)
        state.shownId = s.id
        save()
        done = nil
    }

    /// Мітка на хвості (4): пропозиція, що його стосується.
    func tag(for item: TaskItem) -> TidySuggestion? {
        let k = MeetingTasks.key(item.text)
        return state.pending(focus: nil).first { s in
            MeetingTasks.key(s.task) == k || s.other.map { MeetingTasks.key($0) == k } == true
        }
    }
}
