import AppKit
import SwiftUI
import ZvodCore

@MainActor
final class QuickPanelState: ObservableObject {
    enum Mode: Int, CaseIterable {
        case task, note, ai
        var title: String {
            switch self {
            case .task: return "Задача"
            case .note: return "Нотатка"
            case .ai: return "AI агенту"
            }
        }
    }
    @Published var mode: Mode = .task
    /// MOD-12a: режим модуля (id) поверх `mode`; nil — вбудований режим.
    @Published var moduleMode: String?
    /// MOD-12a: відповідь модуля — «✓ «ubiquitous» → Англійська · 185 слів»; модуль, який відкрити.
    @Published var moduleDone: (text: String, module: String)?
    /// MOD-12a «з контекстом: «міт …»» — що відкрито в головному вікні, коли викликали ⌥Space; модулю — другим аргументом.
    @Published var moduleContext: String?
    @Published var text = "" { didSet { if text != oldValue { settle(); if guess != nil, text != guessFor { guess = nil } } } }
    /// SET-14c (3): підказка сфери локальною моделлю — поки думає (`guessing`, чип переливається), далі «<сфера>?».
    @Published var guess: ProjectCode?
    @Published var guessing = false
    private var guessFor = ""
    /// Сферу вибрали руками — модель не питаємо.
    var projectPicked = false
    /// OUT-01b: текст, на якому друк зупинився на 0,5 с — плашка «Схоже, вже є» лише для нього.
    @Published private(set) var settled = ""
    /// Ключ тексту, для якого натиснули «Все одно нова».
    @Published var ignoredSimilar: String?
    private var settleWork: DispatchWorkItem?
    @Published var project: ProjectCode = .preferred
    @Published var status: String?
    @Published var isError = false
    /// «AI агенту»: файли з бази в контекст (поповер «Параметри»).
    @Published var files: [String] = []
    /// MAIN-41a: зображення ⌘V / перетягуванням — уже в базі, лінки підуть у запис.
    let attachments = AttachmentDraft()

    /// Що можна записати: задача й агент — з текстом; нотатка — і з самих зображень. Поки копіюється — чекаємо.
    var canSubmit: Bool {
        guard !attachments.isCopying else { return false }
        if moduleMode != nil { return !text.trimmed.isEmpty }
        return !text.trimmed.isEmpty || (mode == .note && !attachments.readyPaths.isEmpty)
    }

    init() { attachments.forward(to: objectWillChange) }

    /// Режими цього разу: Хвости вимкнено (SET-09) — без «Задачі».
    static var modes: [Mode] { AppModel.shared.tailsOff ? [.note, .ai] : Mode.allCases }

    /// Tab: Задача → Нотатка → AI агенту → режими модулів (MOD-12a, до 2) → Задача.
    func cycleMode() {
        let mods = QuickPanelState.moduleModes().map(\.id)
        if let cur = moduleMode {
            if let i = mods.firstIndex(of: cur), i + 1 < mods.count { moduleMode = mods[i + 1] } else { moduleMode = nil; mode = Self.modes[0] }
            return
        }
        if mode == .ai, let first = mods.first { moduleMode = first; return }
        let ms = Self.modes
        mode = ms[((ms.firstIndex(of: mode) ?? -1) + 1) % ms.count]
    }

    /// Увімкнені модулі з режимом у ⌥Space.
    static func moduleModes() -> [ModuleManifest] {
        let m = AppModel.shared
        return Array(ModuleZones.quickModes(m.modules.compactMap(\.manifest), states: m.config.modules).prefix(2))
    }
    static func allModuleModes() -> [ModuleManifest] {
        let m = AppModel.shared
        return ModuleZones.quickModes(m.modules.compactMap(\.manifest), states: m.config.modules)
    }

    func resetGuess() { guess = nil; guessing = false; guessFor = ""; projectPicked = false }

    /// Tab на підказці: сфера моделі стає звичайним чипом.
    func acceptGuess() {
        guard let g = guess else { return }
        project = g; projectPicked = true; guess = nil
        Self.recordGuess(.accepted, what: Self.guessLine(g, text), ref: text.trimmed)
    }

    /// SET-14d: рядок історії моделі для підказки сфери.
    static func guessLine(_ g: ProjectCode, _ text: String) -> String {
        "сфера «\(AppModel.shared.sphereTitle(g))» для «\(text.trimmed)»"
    }

    /// `what` — у історію моделі (SET-14d); без нього — лише стата (модель погодилась із наявною сферою).
    static func recordGuess(_ o: LocalModelOutcome, ms: Int? = nil, what: String? = nil, ref: String? = nil, reason: String? = nil) {
        let root = AppModel.shared.lebase.root
        var s = LocalModelStats.load(lebase: root)
        s.record("sphere", o)
        if let ms { s.timing("sphere", ms: ms) }
        LocalModelStats.save(s, lebase: root)
        if let what { LocalModelLog.update(lebase: root) { $0.add(kind: "sphere", what: what, ref: ref, reason: reason, o) } }
    }

    private func maybeGuess() {
        let t = text.trimmed
        guard mode == .task, moduleMode == nil, !projectPicked, t.count >= 10, t != guessFor,
              UserDefaults.standard.bool(forKey: LocalModel.enabledKey), LocalModel.status.isAvailable else { return }
        let model = AppModel.shared
        let d = TaskDraft.parse(text: t, spheres: model.spheres, focus: nil, current: project)
        if case .tag = d.reason { return }   // #сфера в тексті — модель не питаємо
        let spheres = model.sphereHintsForModel()
        guard spheres.count > 1 else { return }
        guessFor = t
        guessing = true
        let current = project
        let t0 = Date()
        Task { @MainActor in
            defer { self.guessing = false }
            #if canImport(FoundationModels)
            if #available(macOS 26, *) {
                do {
                    let g = try await LocalSphereGuess.guess(task: t, spheres: spheres)
                    let ms = Int(Date().timeIntervalSince(t0) * 1000)
                    guard self.text.trimmed == t, !self.projectPicked else { return }
                    if let g, g.code != current.code { self.guess = ProjectCode(g.code) } else { Self.recordGuess(.ignored, ms: ms) }
                } catch { Self.recordGuess(.failed, what: "не вдалось вгадати сферу для «\(t)»", reason: error.localizedDescription) }
            }
            #endif
        }
    }

    private func settle() {
        settleWork?.cancel()
        let w = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self { self.settled = self.text; self.maybeGuess() } } }
        settleWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: w)
    }
}

/// ⌥Space. NSPanel, що не активує аппку як «вікно», але бере фокус на ввід.
@MainActor
final class QuickPanelController {
    static let shared = QuickPanelController()
    let state = QuickPanelState()

    private(set) var panel: NSPanel?
    private var keyMonitor: Any?
    private var previousApp: NSRunningApplication?

    var isVisible: Bool { panel?.isVisible ?? false }

    func toggle() { isVisible ? close() : show() }

    func show() {
        let p = panel ?? makePanel()
        previousApp = NSWorkspace.shared.frontmostApplication
        state.status = nil
        state.isError = false
        retries = 0
        state.text = ""
        state.ignoredSimilar = nil
        state.files = []
        state.attachments.discard()
        state.attachments.hintText = { [weak state] in state?.text ?? "" }
        // Режим за замовчуванням (Налаштування → Клавіші): кожне відкриття — з нього.
        state.mode = QuickPanelState.Mode(rawValue: UserDefaults.standard.integer(forKey: "quickDefaultMode")) ?? .task
        if !QuickPanelState.modes.contains(state.mode) { state.mode = .note }   // Хвости вимкнено — «Задачі» немає
        state.moduleMode = nil; state.moduleDone = nil   // MOD-12a: режим модуля не памʼятаємо між відкриттями
        state.moduleContext = AppModel.shared.quickContext   // MOD-12a: що відкрито в головному вікні — контекст для модуля
        state.resetGuess()
        if let defaultProject = AppModel.shared.taskProjectFilter { state.project = defaultProject }
        else if AppModel.shared.onlyFocus { state.project = AppModel.shared.focusProject }
        else if !AppModel.shared.selectableProjects.contains(state.project) { state.project = AppModel.shared.defaultProject }
        position(p)
        NSApp.activate(ignoringOtherApps: true)
        let wasVisible = p.isVisible
        p.makeKeyAndOrderFront(nil)
        // ST-30 (2): падає на 8 px зі spring 160 мс (і fade).
        if !wasVisible { WindowMotion.appear(p, scale: 0.98, drop: 8, duration: 0.16, spring: true) }
        AttachmentPaste.shared.focus(state.attachments, true, window: p)   // MAIN-41a: ⌘V зображення — у панель
        installKeyMonitor()
        Tour.did("quick")
        UsageTracker.shared.quickShown()   // SET-01b: ⌥Space — скільки разів і скільки секунд
    }

    /// `fly` — після запису: панель «летить» у значок menu bar і там пульс (ST-30 (2)); інакше — ховання 120 мс.
    func close(fly: Bool = false) {
        if let m = keyMonitor { NSEvent.removeMonitor(m); keyMonitor = nil }
        // Закрили без запису — скопійовані зображення прибрати (після запису чернетка вже порожня).
        state.attachments.discard()
        AttachmentPaste.shared.focus(state.attachments, false)
        if let p = panel { if fly { WindowMotion.fly(p) {} } else { WindowMotion.disappear(p) } }
        UsageTracker.shared.quickClosed()
        if !MainWindowController.shared.isVisible, let prev = previousApp, prev.bundleIdentifier != Bundle.main.bundleIdentifier {
            prev.activate()
        }
    }

    func submit() {
        let text = state.text.trimmingCharacters(in: .whitespacesAndNewlines)
        // MOD-12a «/сл» + ↵ — перемкнути на режим модуля.
        if let m = ModuleZones.slashMode(text, in: QuickPanelState.allModuleModes()), !text.contains(" ") {
            state.moduleMode = m.id; state.text = ""; return
        }
        if let id = state.moduleMode { submitToModule(id, text: text); return }
        guard state.canSubmit else { return }
        let model = AppModel.shared
        // ST-41b: база від новішої Lebase — не пишемо, текст лишається в полі.
        if model.baseReadOnly { state.status = LebaseFormat.quickLine; state.isError = true; return }
        let images = state.attachments.readyPaths
        // Помилка саме цієї дії — картка новіша за цю мітку (старі картки головного вікна не чіпаємо, ST-02a).
        let mark = model.errorCards.lastId
        switch state.mode {
        case .task:
            // SET-14c: ↵ при підказці — «додати як є»: модель не вгадала.
            if let g = state.guess { QuickPanelState.recordGuess(.rejected, what: QuickPanelState.guessLine(g, state.text), ref: state.text.trimmed); state.guess = nil }
            // Той самий розбір, що в полі Хвостів (task-create.md): #сфера, «агенту:»; джерело — «Quick-панель».
            let d = TaskDraft.parse(text: text, spheres: model.spheres, focus: nil, current: state.project)
            model.addTask(d.text, project: d.project, source: "Quick-панель", toAgent: d.toAgent, attachments: images)
        case .note: model.addNote(text, project: state.project, attachments: images)
        case .ai:
            model.registerAttachments(images)
            model.addAITask(BaseFiles.message(Attachments.appending(images, to: text), files: state.files), project: state.project, from: .quickPanel)
        }
        // OUT-01a: помилка — панель лишається з текстом, повтор сам за 5 с (до 3 разів); успіх — «✓ Збережено · …» 1 с.
        if let err = model.errorCards.newest(after: mark)?.value {
            state.status = err.message
            state.isError = true
            guard retries < 3 else { return }
            retries += 1
            let same = state.text
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                guard let self, self.isVisible, self.state.isError, self.state.text == same else { return }
                self.submit()
            }
            return
        }
        retries = 0
        _ = state.attachments.take()
        state.status = "Збережено · \(savedWhere(text))"
        state.isError = false
        // Налаштування → Клавіші → «Після запису: ховати панель і повертати фокус»; вимкнено — панель лишається для наступного.
        guard UserDefaults.standard.object(forKey: "quickHideAfter") as? Bool ?? true else {
            state.text = ""
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                if self?.state.isError == false { self?.state.status = nil }
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.isVisible, !self.state.isError else { return }
            self.close(fly: true)
        }
    }

    private var retries = 0

    /// OUT-01b: схожа відкрита задача для тексту «Задачі» — коли друк зупинився на 0,5 с і не натиснуто «Все одно нова».
    func similarTask() -> TaskItem? {
        let model = AppModel.shared
        guard state.mode == .task, !state.isError, state.status == nil, !state.text.contains("\n"),
              state.settled == state.text, let doc = model.tasks else { return nil }
        let d = TaskDraft.parse(text: state.text, spheres: model.spheres, focus: nil, current: state.project)
        guard !d.isEmpty, state.ignoredSimilar != MeetingTasks.key(d.text) else { return nil }
        return SimilarTask.find(d.text, in: doc)
    }

    /// «Додати коментар туди» (↵ при плашці): текст — коментарем у рядок наявної задачі, як у Хвостах; панель ховається з «✓ Додано до …».
    func commentOnSimilar() {
        guard let item = similarTask() else { submit(); return }
        let model = AppModel.shared
        model.error = nil
        let d = TaskDraft.parse(text: state.text, spheres: model.spheres, focus: nil, current: state.project)
        model.addComment(d.text, to: item, attachments: state.attachments.readyPaths)
        if let err = model.error {
            state.status = err.message
            state.isError = true
            return
        }
        _ = state.attachments.take()
        let title = item.text.count > 40 ? String(item.text.prefix(40)).trimmed + "…" : item.text
        state.status = "Додано до «\(title)»"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, self.isVisible, !self.state.isError else { return }
            self.close(fly: true)
        }
    }

    /// «Все одно нова» (⌘↵ при плашці): нова задача, плашку для цього тексту більше не показувати.
    /// MOD-12a: текст — модулю (`window.onLebaseQuick(text)` у сторінці модуля у фоні), до 3 с; не відповів — текст лишається.
    /// `open` — ⌘↵ «додати й відкрити»: після «ok» — вкладка модуля.
    private func submitToModule(_ id: String, text: String, open: Bool = false) {
        guard !text.isEmpty, let m = AppModel.shared.modules.first(where: { $0.id == id })?.manifest else { return }
        state.status = "надсилаю модулю…"; state.isError = false; state.moduleDone = nil
        let ctx = state.moduleContext
        Task { @MainActor in
            let r = await ModuleBackground.shared.call(m, function: "onLebaseQuick", argument: text, context: ctx, timeout: 3)
            guard self.state.moduleMode == id else { return }
            switch r {
            case .ok(let reply):
                self.state.status = nil
                self.state.moduleDone = ("«\(text.prefix(40))» → \(m.name)" + (reply.isEmpty ? "" : " · \(reply)"), id)
                self.state.text = ""
                if open { self.close(); AppModel.shared.openModule(id); MainWindowController.shared.show() }
            case .failed:
                self.state.status = "Модуль не відповів — текст лишив у полі."
                self.state.isError = true
            }
        }
    }

    func submitAnyway() {
        let model = AppModel.shared
        let d = TaskDraft.parse(text: state.text, spheres: model.spheres, focus: nil, current: state.project)
        state.ignoredSimilar = MeetingTasks.key(d.text)
        submit()
    }

    /// Куди лягло: сфера задачі (з #сфери), «inbox/», «агенту».
    private func savedWhere(_ text: String) -> String {
        let model = AppModel.shared
        switch state.mode {
        case .task:
            let d = TaskDraft.parse(text: text, spheres: model.spheres, focus: nil, current: state.project)
            return d.toAgent ? "AI агенту" : model.sphereTitle(d.project)
        case .note: return "inbox/"
        case .ai: return "агенту"
        }
    }

    // MARK: -

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 760, height: 220),
                        styleMask: [.titled, .fullSizeContentView, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isFloatingPanel = true
        p.level = .floating
        p.hidesOnDeactivate = false
        p.isMovableByWindowBackground = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.standardWindowButton(.closeButton)?.isHidden = true
        p.standardWindowButton(.miniaturizeButton)?.isHidden = true
        p.standardWindowButton(.zoomButton)?.isHidden = true
        p.isReleasedWhenClosed = false
        // Скруглена панель v2: вікно прозоре, форму й тінь малює SwiftUI.
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        // Висота панелі йде за вмістом (чипи файлів, підказка про багаторядкову задачу).
        let host = NSHostingController(rootView: QuickPanelView(controller: self).environmentObject(state).environmentObject(AppModel.shared))
        host.sizingOptions = [.preferredContentSize]
        p.contentViewController = host
        panel = p
        return p
    }

    private func position(_ p: NSPanel) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let frame = screen?.visibleFrame else { return }
        let size = p.frame.size
        let origin = NSPoint(x: frame.midX - size.width / 2, y: frame.midY + frame.height * 0.12)
        p.setFrameOrigin(origin)
    }

    private func installKeyMonitor() {
        if let m = keyMonitor { NSEvent.removeMonitor(m) }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] e in
            guard let self, let panel = self.panel, NSApp.keyWindow === panel else { return e }
            switch e.keyCode {
            case 53:  // esc
                self.close(); return nil
            case 48:  // tab — прийняти підказку сфери (SET-14c), інакше — режим
                if self.state.guess != nil { self.state.acceptGuess() } else { self.state.cycleMode() }
                return nil
            case 36, 76:  // return / enter
                if e.modifierFlags.contains(.shift) { return e }   // ⇧↵ — новий рядок
                // MOD-12a: у режимі модуля ⌘↵ — додати й відкрити модуль.
                if let id = self.state.moduleMode, e.modifierFlags.contains(.command) {
                    self.submitToModule(id, text: self.state.text.trimmed, open: true); return nil
                }
                // OUT-01b: при плашці «Схоже, вже є» ↵ — коментар туди, ⌘↵ — все одно нова.
                if self.similarTask() != nil {
                    if e.modifierFlags.contains(.command) { self.submitAnyway() } else { self.commentOnSimilar() }
                    return nil
                }
                self.submit(); return nil
            default:
                return e
            }
        }
    }
}
