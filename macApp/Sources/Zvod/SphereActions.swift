import Foundation
import ZvodCore

/// Дії над сферами з Налаштування → Сфери (SET-02 / 02a / 02b, `docs/specs/spheres.md`). Логіка — в ядрі (`SphereOps`).
@MainActor
extension AppModel {
    struct SphereModule: Identifiable, Equatable { let id: String; let name: String }

    func sphereTaskCount(_ code: String) -> Int { SphereStats.taskCount(tasks, code: code) }

    func sphereFileCount(_ code: String) -> Int {
        SphereFiles.list(lebase.root.appendingPathComponent("projects/\(code)")).count
    }

    /// Модулі, що належать сфері (`manifest.sphere`).
    func sphereModules(_ code: String) -> [SphereModule] {
        modules.compactMap { m in
            guard let man = m.manifest, man.sphere == code else { return nil }
            return SphereModule(id: man.id, name: man.name)
        }
    }

    /// «Додати сферу» (форма ONB-04a у Налаштуваннях і ⌘K «Нова сфера»): запис у конфіг, прив'язка вибраних джерел,
    /// порожня секція `## <Назва>` у tasks.md. Повертає код.
    @discardableResult
    func addSphere(title: String, kind: String, color: String, about: String?, sources: [String], focus: Bool, routes: [String: [String]] = [:]) -> String? {
        let t = title.trimmed
        guard !t.isEmpty else { return nil }
        let code = LebaseConfig.Sphere.newCode(title: t, taken: Set(spheres.map(\.code)))
        let sp = LebaseConfig.Sphere(code: code, title: t, kind: kind, color: color, about: about?.trimmed.isEmpty == false ? about?.trimmed : nil)
        updateConfig { c in
            c.upsert(sp)
            for i in c.sources.indices where sources.contains(c.sources[i].name) && !c.sources[i].spheres.contains(code) {
                c.sources[i].spheres.append(code)
            }
            for i in c.sources.indices where sources.contains(c.sources[i].name) {
                if let m = routes[c.sources[i].name] { c.sources[i].addRoutes(m, sphere: code) }
            }
        }
        addSphereSection(ProjectCode(code), title: sp.title)
        if focus { focusProject = ProjectCode(code) }
        showToast("Сфера «\(t)» додана")
        return code
    }

    /// В архів: лише config.json (відкладений коміт). Прив'язки джерел запам'ятовуються — «Повернути» їх відновить.
    func archiveSphere(_ code: String) {
        let title = sphereTitle(ProjectCode(code))
        updateConfig { $0.archiveSphere(code, today: DateFormats.isoDay.string(from: Date())) }
        showToast("«\(title)» в архіві", action: ToastAction(title: "Повернути") { [weak self] in self?.restoreSphere(code) })
    }

    func restoreSphere(_ code: String) {
        updateConfig { $0.restoreSphere(code) }
    }

    /// Перенести сферу в іншу (SET-02a): секції tasks.md → нагору секцій цілі, `projects/<код>/` → `projects/<ціль>/`
    /// (збіг імен → «-2»), джерела → ціль, модулі сфери вимкнути, запис сфери геть. Одним комітом «сфери: <назва> → <ціль>».
    func mergeSphere(_ code: String, into target: String) {
        if deferWhileAgentRuns("Сфери: «\(sphereTitle(ProjectCode(code)))» → «\(sphereTitle(ProjectCode(target)))»", { [weak self] in self?.mergeSphere(code, into: target) }) { return }
        guard code != target, let dst = spheres.first(where: { $0.code == target }) else { return }
        let from = ProjectCode(code), to = ProjectCode(target)
        let title = sphereTitle(from)
        let mods = sphereModules(code).map(\.id)
        flushCommit()
        var retagged: [String] = []
        do {
            let snap = try SafeFile.read(lebase.tasks)
            let lines = TasksEditor.moveSection(from: from, to: to, toTitle: dst.sectionTitle, in: TasksDocument(text: snap.text))
            try SafeFile.write(lines.joined(separator: "\n"), replacing: snap)
            try moveSphereFiles(code, into: target)
            // SET-02a (21.11): міти й треди перенесеної сфери — `project:` на нову, тим самим комітом.
            retagged = try SphereRetag.apply(lebase: lebase.root, from: [code, title], to: target)
            var c = fixedConfig()
            c.mergeSphere(code, into: target, modules: mods)
            try c.save(lebase: lebase.root)
        } catch {
            self.error = .io(error.localizedDescription)
            reload()
            return
        }
        reload()
        commitSphereChange(paths: ["tasks.md", ".lebase/config.json", "projects/\(code)", "projects/\(target)"] + retagged,
                           message: "сфери: \(title) → \(dst.title)")
    }

    /// Видалити порожню сферу (без задач і файлів): секції tasks.md, порожня папка, запис у конфігу; джерела відв'язати,
    /// модулі вимкнути. Одним комітом «сфери: видалено <назва>».
    func deleteSphere(_ code: String) {
        if deferWhileAgentRuns("Сфери: видалити «\(sphereTitle(ProjectCode(code)))»", { [weak self] in self?.deleteSphere(code) }) { return }
        guard sphereTaskCount(code) == 0, sphereFileCount(code) == 0 else { return }
        let p = ProjectCode(code)
        let title = sphereTitle(p)
        let mods = sphereModules(code).map(\.id)
        flushCommit()
        do {
            let snap = try SafeFile.read(lebase.tasks)
            let lines = TasksEditor.removeSections(of: p, in: TasksDocument(text: snap.text))
            if lines != snap.text.components(separatedBy: "\n") { try SafeFile.write(lines.joined(separator: "\n"), replacing: snap) }
            let dir = lebase.root.appendingPathComponent("projects/\(code)")
            if FileManager.default.fileExists(atPath: dir.path) { try FileManager.default.removeItem(at: dir) }
            var c = fixedConfig()
            c.deleteSphere(code, modules: mods)
            try c.save(lebase: lebase.root)
        } catch {
            self.error = .io(error.localizedDescription)
            reload()
            return
        }
        reload()
        commitSphereChange(paths: ["tasks.md", ".lebase/config.json", "projects/\(code)"], message: "сфери: видалено \(title)")
    }

    /// Конфіг зі знайденими в базі сферами, зафіксованими так само, як у `updateConfig`.
    private func fixedConfig() -> LebaseConfig {
        var c = config
        for s in spheres where !c.spheres.contains(where: { $0.code == s.code }) { c.spheres.append(s) }
        return c
    }

    private func moveSphereFiles(_ code: String, into target: String) throws {
        let fm = FileManager.default
        let src = lebase.root.appendingPathComponent("projects/\(code)")
        let dst = lebase.root.appendingPathComponent("projects/\(target)")
        let files = SphereFiles.list(src)
        guard !files.isEmpty else {
            if fm.fileExists(atPath: src.path) { try fm.removeItem(at: src) }
            return
        }
        for (from, to) in SphereFiles.plan(moving: files, into: Set(SphereFiles.list(dst))) {
            let u = dst.appendingPathComponent(to)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: src.appendingPathComponent(from), to: u)
        }
        if SphereFiles.list(src).isEmpty { try fm.removeItem(at: src) }
    }

    private func commitSphereChange(paths: [String], message: String) {
        let repo = lebase.root, online = network.isOnline
        Task.detached(priority: .utility) {
            do {
                let sha = try Git.commit(paths: paths, message: message, repo: repo)
                let r = Git.sync(repo: repo, online: online)
                await MainActor.run { self.handleSync(r, sha: sha) }
            } catch GitError.nothingToCommit {
                await MainActor.run { self.refreshGit() }
            } catch {
                await MainActor.run { self.error = .git(error.localizedDescription); self.refreshGit() }
            }
        }
    }
}
