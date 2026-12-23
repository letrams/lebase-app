import SwiftUI
import UniformTypeIdentifiers
import ZvodCore

// MOD-11 — імпорт модуля: файл .lebasemodule / zip, git або папка → що просить, налаштуй під себе, перевірка → встановити.
// Експорт — «Експортувати…» у картці модуля (Налаштування → Лабораторія → Свої модулі).

extension UTType {
    static let lebaseModule = UTType(filenameExtension: ModulePackage.fileExtension, conformingTo: .zip) ?? .zip
}

/// Стан імпорту — один на аппку: відкривається з Налаштувань, перетягуванням файлу і `lebase://module/import`.
@MainActor
final class ModuleImportFlow: ObservableObject {
    static let shared = ModuleImportFlow()

    @Published var shown = false
    @Published var loading: String?
    @Published var error: String?
    @Published private(set) var staged: ModulePackage.Staged?
    @Published private(set) var review: ModuleImportReview?
    @Published var sphere: String?
    /// Згода на нові права (мережа, ширший запис) — без неї «Встановити» неактивне, «вимкненим» — можна.
    @Published var agreed = false
    @Published var gitURL = ""
    @Published var gitShown = false
    /// MOD-11a: наступні кроки під «Клоную… / Розпаковую…» («· Розпаковую», «· Читаю маніфест»).
    @Published var steps: [String] = []
    /// Помилка — пакет без manifest.json: біля неї «що має бути».
    @Published var notModule = false
    @Published var whatShown = false
    /// Скасоване завантаження — результат ігнорується.
    private var generation = 0

    /// Потрібна явна згода: заміна з новими правами або модуль просить мережу.
    var needsConsent: Bool {
        guard let review, let m = staged?.manifest else { return false }
        return !review.newRights.isEmpty || (review.replaces == nil && m.net.isOn)
    }

    func open() {
        if staged == nil { error = nil }
        shown = true
    }

    func load(file url: URL) {
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        let folder = isDir.boolValue
        run(folder ? "Читаю папку…" : "Розпаковую…", steps: ["Читаю маніфест"]) {
            folder ? try ModulePackage.stage(folder: url) : try ModulePackage.stage(archive: url)
        }
    }

    func loadGit() {
        let u = gitURL.trimmingCharacters(in: .whitespaces)
        guard !u.isEmpty else { return }
        let short = u.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: ".git", with: "")
        run("Клоную \(short)…", steps: ["Розпаковую", "Читаю маніфест"]) { try ModulePackage.stage(git: u) }
    }

    private func run(_ label: String, steps: [String], _ work: @escaping @Sendable () throws -> ModulePackage.Staged) {
        discardStaged()
        shown = true
        loading = label
        self.steps = steps
        error = nil; notModule = false; whatShown = false
        generation += 1
        let gen = generation
        Task.detached(priority: .userInitiated) {
            let result = Result { try work() }
            await MainActor.run {
                guard gen == self.generation else {   // «Скасувати» під час завантаження
                    if case .success(let s) = result { ModulePackage.discard(s) }
                    return
                }
                self.loading = nil
                switch result {
                case .success(let s):
                    let model = AppModel.shared
                    let existing = model.modules.first { $0.folder == s.manifest.id }?.manifest
                    self.staged = s
                    self.review = ModuleImportReview.make(s, lebase: model.lebase.root, existing: existing)
                    self.renderCheck(s)
                    self.sphere = existing?.sphere
                    self.agreed = false
                    self.gitShown = false
                case .failure(let e):
                    self.error = e.localizedDescription
                    self.notModule = (e as? ModulePackage.PackError)?.isNotModule == true
                }
            }
        }
    }

    /// MOD-11 (21.11): рендер сторінки з тимчасової папки — рядком у перевірках картки (спершу «Відкриваю…»).
    private func renderCheck(_ s: ModulePackage.Staged) {
        let planned = [s.manifest.panel, s.manifest.widget].compactMap { $0 }.count
        review?.checks.append(ModuleImportReview.renderLine(shots: nil, planned: planned))
        let gen = generation
        Task { @MainActor in
            let out = s.work.appendingPathComponent("render-check")
            let shots = planned == 0 ? [] : await ModuleSnapshot.renderAll(manifest: s.manifest, folder: s.root, lebase: AppModel.shared.lebase.root, out: out)
            guard gen == self.generation, self.staged == s, var r = self.review else { return }
            r.checks.removeAll { $0.text == ModuleImportReview.renderPending }
            r.checks.append(ModuleImportReview.renderLine(shots: shots.count, planned: planned))
            self.review = r
        }
    }

    private func discardStaged() {
        if let s = staged { ModulePackage.discard(s) }
        staged = nil; review = nil; sphere = nil; agreed = false
    }

    func cancel() {
        generation += 1
        discardStaged()
        error = nil; loading = nil; gitURL = ""; gitShown = false; notModule = false; whatShown = false
        shown = false
    }

    /// Скасувати завантаження — назад до вибору джерела, аркуш лишається.
    func stopLoading() {
        generation += 1
        loading = nil; steps = []
    }

    /// «Інше джерело» після помилки пакета.
    func otherSource() {
        discardStaged()
        error = nil; notModule = false; whatShown = false
    }

    func install(enabled: Bool) {
        guard let s = staged else { return }
        let enable = enabled && (!needsConsent || agreed)
        if AppModel.shared.installModule(s, sphere: sphere, enable: enable, replacing: review?.replaces) { cancel() }
    }

    func revealCode() {
        guard let s = staged else { return }
        NSWorkspace.shared.activateFileViewerSelecting([s.root.appendingPathComponent("manifest.json")])
    }

    func pickFile(folder: Bool) {
        let p = NSOpenPanel()
        p.canChooseFiles = !folder
        p.canChooseDirectories = folder
        p.allowsMultipleSelection = false
        if !folder { p.allowedContentTypes = [.lebaseModule, .zip] }
        p.message = folder ? "Папка модуля — з manifest.json" : "Файл .lebasemodule або zip з модулем"
        guard p.runModal() == .OK, let u = p.url else { return }
        load(file: u)
    }
}

extension AppModel {
    /// Експорт: `.lebasemodule` без `data/`, без значень `settings.json` і секретів; README — з маніфесту, якщо свого немає.
    func exportModule(_ id: String) {
        guard let m = modules.first(where: { $0.folder == id })?.manifest else { return }
        let panel = NSSavePanel()
        let base = m.name.lowercased().replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "\(base).\(ModulePackage.fileExtension)"
        panel.allowedContentTypes = [.lebaseModule]
        panel.message = "Без даних, твоїх налаштувань і секретів — лише маніфест, код і README"
        guard panel.runModal() == .OK, let out = panel.url else { return }
        let folder = ModuleAPI.dir(lebase.root).appendingPathComponent(id)
        Task.detached(priority: .userInitiated) {
            let r = Result { try ModulePackage.export(folder: folder, manifest: m, to: out) }
            await MainActor.run {
                switch r {
                case .success(let plan):
                    let secrets = plan.skipped.filter { $0.reason.hasPrefix("схоже на") }.map(\.path)
                    self.showToast("Експортовано «\(m.name)»: \(out.lastPathComponent)"
                                   + (secrets.isEmpty ? " — без даних і налаштувань" : " · пропущено як секрет: \(secrets.prefix(2).joined(separator: ", "))"))
                case .failure(let e):
                    self.showToast("Не вдалося експортувати: \(e.localizedDescription)")
                }
            }
        }
    }

    /// Встановити перевірений пакет окремою версією «модулі: встановлено <назва>». Повертає, чи вийшло.
    func installModule(_ s: ModulePackage.Staged, sphere: String?, enable: Bool, replacing old: Int?) -> Bool {
        guard !agent.isRunning else { showToast("Агент працює — встанови модуль, коли він закінчить"); return false }
        let m = s.manifest
        let previous = modules.first(where: { $0.folder == m.id })?.manifest
        let rel: String
        do { rel = try ModulePackage.install(s, lebase: lebase.root, sphere: sphere) }
        catch { showToast("Не вдалося встановити: \(error.localizedDescription)"); return false }
        // Чужий скрипт не запускається, доки людина не ввімкне його в налаштуваннях модуля (і після заміни новою версією теж).
        setModule(m.id) { $0.enabled = enable; ModuleScriptGate.afterImport(m, &$0) }
        // Заміна новою версією з ширшою мережею: ключі `app.lebase.module.<id>` давала людина старій версії —
        // новий код з новими доменами їх не успадковує, ключ треба ввести знову.
        // Картка імпорту попередила про це ще до «Встановити» (MOD-11c, `ModuleImportReview.secretsReset`).
        let keysReset = ModuleScriptGate.resetsSecrets(new: m, old: previous)
        if keysReset { ModuleSecrets.deleteAll(module: m.id) }
        // MOD-23: нова версія входить в інший домен чи іншою cookie (або без входу) — стара сесія не для неї.
        if previous?.login != nil, keysReset || m.login == nil || ModuleLogin.changed(from: previous, to: m) {
            ModuleLogins.shared.logout(m.id)
        }
        reload()
        let message = old.map { "модулі: встановлено \(m.name) v\(m.version) замість v\($0)" } ?? "модулі: встановлено \(m.name)"
        let repo = lebase.root, online = network.isOnline
        Task.detached(priority: .utility) {
            do {
                let sha = try Git.commit(paths: [rel], message: message, repo: repo)
                let r = Git.sync(repo: repo, online: online)
                await MainActor.run { self.handleSync(r, sha: sha) }
            } catch GitError.nothingToCommit {
                await MainActor.run { self.refreshGit() }
            } catch {
                await MainActor.run { self.error = .git(error.localizedDescription); self.refreshGit() }
            }
        }
        ModulesSettings.select = m.id
        if keysReset {
            // MOD-11c: тост з дією «Ввести ключі» → налаштування модуля (MOD-06b).
            let id = m.id
            showToast("«\(m.name)» v\(m.version) встановлено · ключі скинуто — нова версія ходить на інші домени",
                      action: ToastAction(title: "Ввести ключі", shortcut: nil) { [weak self] in
                          guard let self else { return }
                          ModuleSettingsRoute.shared.open(id, model: self)
                      }, extra: ToastExtra(pillAction: true, done: true))   // як на дошці: «✓» і «Ввести ключі» пігулкою
        } else {
            showToast(enable ? "Модуль «\(m.name)» встановлено й увімкнено" : "Модуль «\(m.name)» встановлено вимкненим — увімкнеш у Налаштуваннях → Модулі")
        }
        return true
    }
}

/// MOD-11: картка імпорту (аркуш поверх Налаштувань → Модулі).
struct ModuleImportSheet: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var flow = ModuleImportFlow.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(EdgeInsets(top: 18, leading: 20, bottom: 14, trailing: 20))
            Rectangle().fill(Z.hairline).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if let l = flow.loading {
                        loadingState(l)
                    } else if let e = flow.error {
                        errorState(e)
                    } else {
                        sources
                    }
                    if let s = flow.staged, let r = flow.review {
                        HStack(alignment: .top, spacing: 14) {
                            asks(s, r).frame(maxWidth: .infinity, alignment: .topLeading)
                            checks(s, r).frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                }
                .padding(20)
            }
            // Невисоке вікно Налаштувань: аркуш не ширшає за вікно, і без мінімуму середина стискалась до смужки (21.11).
            .frame(minHeight: 340, maxHeight: 560)
            Rectangle().fill(Z.hairline).frame(height: 1)
            footer.padding(EdgeInsets(top: 12, leading: 20, bottom: 14, trailing: 20))
        }
        .frame(width: 760)
        .background(Z.window)
        .onDrop(of: [.fileURL], isTargeted: nil) { ModuleImportDrop.handle($0) }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "arrow.up").font(.z(size: 16, weight: .semibold)).foregroundStyle(Z.accentText)
                .frame(width: 40, height: 40).background(Z.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                let s = flow.staged
                Text((["Імпорт модуля"] + [s?.author.map { "від \($0)" }, s?.source].compactMap { $0 }).joined(separator: " · "))
                    .font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
                if let m = s?.manifest {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(m.name).font(.z(size: 18, weight: .bold))
                        // MOD-11b: заміна — «v3 → v4».
                        Text((flow.review?.replaces.map { "v\($0) → " } ?? "") + "v\(m.version) · API \(m.apiVersion)")
                            .font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.faint)
                    }
                } else {
                    Text("Звідки взяти модуль").font(.z(size: 18, weight: .bold))
                }
            }
            Spacer()
            if flow.staged != nil { Badge(text: "не з твоєї бази — перевір дозволи", tint: Z.yellow) }
        }
    }

    /// Три входи: файл / git / папка.
    private var sources: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                tile("Файл .lebasemodule або .zip", "перетягни сюди або вибери…") { flow.pickFile(folder: false) }
                tile("Git-посилання", "github.com/…") { flow.gitShown.toggle() }
                tile("Папка", "вже на диску") { flow.pickFile(folder: true) }
            }
            if flow.gitShown {
                HStack(spacing: 8) {
                    TextField("https://github.com/…", text: $flow.gitURL).textFieldStyle(ZFieldStyle())
                        .onSubmit { flow.loadGit() }
                    Button("Завантажити") { flow.loadGit() }.buttonStyle(PillButtonStyle(primary: true))
                        .disabled(flow.gitURL.trimmingCharacters(in: .whitespaces).isEmpty || flow.loading != nil)
                }
                SHint("Приватне репо — через git цього Mac (ті самі ключі). Клоную в тимчасову папку поза базою, без історії.")
            }
        }
    }

    /// MOD-11a «Завантажую»: поточний крок зі спінером, наступні — сірими.
    private func loadingState(_ label: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text(label).font(.z(size: 13, weight: .medium)) }
            ForEach(flow.steps, id: \.self) { st in
                Text("· " + st).font(.z(size: 12)).foregroundStyle(Z.faint).padding(.leading, 26)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// MOD-11a «Помилка пакета»: червоний рядок; для «не модуль» — «що має бути».
    private func errorState(_ e: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(Z.red).frame(width: 7, height: 7)
                Text(e).font(.z(size: 13)).foregroundStyle(Z.text).fixedSize(horizontal: false, vertical: true)
                if flow.notModule { LinkButton(title: "що має бути") { flow.whatShown.toggle() } }
                Spacer(minLength: 0)
            }
            if flow.whatShown {
                Text("Модуль Lebase — папка з manifest.json у корені (або в єдиній підпапці) і panel.html чи widget.html. Такий пакет дає «Експортувати…» в Налаштування → Лабораторія → Свої модулі.")
                    .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true).padding(.leading, 15)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Z.red.opacity(0.3)))
    }

    /// MOD-11b «Заміна»: що заміниться, нові дозволи «+», ті, що як були, «=», згода.
    private func replaceBlock(_ s: ModulePackage.Staged, _ r: ModuleImportReview, old: Int) -> some View {
        let existing = model.modules.first { $0.folder == s.manifest.id }?.manifest
        let data = existing.map { ModuleData.folderLabel($0) } ?? ""
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("!").font(.z(size: 11, weight: .bold)).foregroundStyle(Z.yellow)
                    .frame(width: 16, height: 16).background(Z.yellow.opacity(0.18), in: Circle())
                Text("Замінить твій модуль «\(existing?.name ?? s.manifest.name)» v\(old). " + (data.isEmpty ? "Твої налаштування лишаються." : "Дані в \(data) лишаються."))
                    .font(.z(size: 12, weight: .medium)).foregroundStyle(Z.text).fixedSize(horizontal: false, vertical: true)
            }
            section("НОВІ ДОЗВОЛИ").padding(.top, 2)
            if r.newRights.isEmpty && r.addedModel == nil { Text("нових немає").font(.z(size: 12)).foregroundStyle(Z.muted) }
            ForEach(r.newRights, id: \.self) { t in Text("+ " + t.prefix(1).uppercased() + t.dropFirst()).font(.z(size: 12)).foregroundStyle(Z.yellow) }
            // MOD-11f: модель — звичайним кольором, без «!» і без галочки згоди.
            if let a = r.addedModel { Text(a).font(.z(size: 12)).foregroundStyle(Z.text2) }
            ForEach(r.keptRights, id: \.self) { t in Text("= " + t).font(.z(size: 12)).foregroundStyle(Z.muted) }
            if flow.needsConsent {
                Toggle(isOn: $flow.agreed) { Text("Дозволяю нові доступи").font(.z(size: 12)) }
                    .toggleStyle(.checkbox).padding(.top, 2)
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Z.yellow.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.yellow.opacity(0.3)))
    }

    private func tile(_ title: String, _ sub: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.text)
                Text(sub).font(.z(size: 12)).foregroundStyle(Z.muted).lineLimit(1)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Z.surface, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(flow.loading != nil)
    }

    private func section(_ t: String) -> some View {
        Text(t).font(.z(size: 11, weight: .semibold)).tracking(0.6).foregroundStyle(Z.faint)
    }

    private static let askIcons = ["reads": "doc.text", "writes": "pencil", "network": "arrow.up.right", "sync": "arrow.triangle.2.circlepath", "places": "square.grid.2x2", "base": "tray.full", "ai": "cpu", "login": "person.badge.key"]

    private func asks(_ s: ModulePackage.Staged, _ r: ModuleImportReview) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            section("ЩО ПРОСИТЬ")
            ForEach(r.asks, id: \.kind) { a in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: Self.askIcons[a.kind] ?? "circle").font(.z(size: 11)).foregroundStyle(Z.faint).frame(width: 16)
                    Text(a.title).font(.z(size: 13)).foregroundStyle(Z.muted).frame(width: 62, alignment: .leading)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(a.value).font(.z(size: 12, design: ["reads", "writes"].contains(a.kind) ? .monospaced : .default))
                            .foregroundStyle(a.kind == "network" && a.value != "ні" ? Z.yellow : Z.text2)
                        if let n = a.note { Text(n).font(.z(size: 11)).foregroundStyle(Z.faint) }
                        // MOD-11c: кроки синку (змішаний режим — нумеровані) і завдання агенту дослівно.
                        ForEach(Array(a.steps.enumerated()), id: \.offset) { i, st in
                            Text(a.steps.count > 1 ? "\(i + 1) · \(st)" : st).font(.z(size: 11)).foregroundStyle(Z.faint).padding(.top, 3)
                        }
                        if let t = a.task { ModuleTaskText(text: t).padding(.top, 3) }
                    }
                }
                // MOD-11e: «Через аппку» і «Модель» — підсвічений рядок (нове право, без окремої згоди).
                .padding(.vertical, ["base", "ai"].contains(a.kind) ? 4 : 0)
                .padding(.horizontal, ["base", "ai"].contains(a.kind) ? 6 : 0)
                .background(["base", "ai"].contains(a.kind) ? Z.accent.opacity(0.05) : .clear, in: RoundedRectangle(cornerRadius: 6))
            }
            section("НАЛАШТУЙ ПІД СЕБЕ").padding(.top, 6)
            HStack(spacing: 8) {
                Image(systemName: "circle.fill").font(.z(size: 8)).foregroundStyle(Z.faint).frame(width: 16)
                Text("Сфера").font(.z(size: 13)).foregroundStyle(Z.muted).frame(width: 62, alignment: .leading)
                SpherePicker(project: flow.sphere.map(ProjectCode.init), compact: true) { p in flow.sphere = p.code }
            }
            ForEach(s.manifest.settings ?? []) { st in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "slider.horizontal.3").font(.z(size: 11)).foregroundStyle(Z.faint).frame(width: 16)
                    Text(st.title).font(.z(size: 13)).foregroundStyle(Z.muted).lineLimit(1)
                    Text(Self.settingHint(st)).font(.z(size: 12)).foregroundStyle(Z.faint)
                }
            }
        }
        .padding(14)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Z.hairline))
    }

    private static func settingHint(_ s: ModuleManifest.Setting) -> String {
        switch s.default {
        case nil, .string("")?: return "порожньо — заповниш після встановлення"
        case .bool(let b)?: return "типово \(b ? "так" : "ні") — зміниш після встановлення"
        case .number(let d)?: return "типово \(d.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(d)) : String(d))"
        case .string(let v)?: return "типово «\(v)»"
        case .list(let l)?: return l.isEmpty ? "типово нічого — вибереш після встановлення" : "типово " + l.joined(separator: ", ")
        case .dict?: return "типово " + (s.default?.timeValue.map { "\($0.time) · \($0.days == "daily" ? "щодня" : "Пн–Пт")" } ?? "—")
        }
    }

    private func checks(_ s: ModulePackage.Staged, _ r: ModuleImportReview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                section("ПЕРЕВІРКА · аппка")
                Text("перевіряє аппка, не агент: код і пробне відкриття сторінки").font(.z(size: 11)).foregroundStyle(Z.faint)
            }
            ForEach(Array(r.checks.enumerated()), id: \.offset) { _, l in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(l.level == .ok ? "✓" : l.level == .warn ? "!" : "✗").font(.z(size: 12, weight: .bold))
                        .foregroundStyle(l.level == .ok ? Z.green : l.level == .warn ? Z.yellow : Z.red).frame(width: 12)
                    Text(l.text).font(.z(size: 12)).foregroundStyle(l.level == .block ? Z.red : Z.text2).fixedSize(horizontal: false, vertical: true)
                }
            }
            // MOD-11e: жовте — не заборона.
            if r.checks.contains(where: { $0.level == .warn }) {
                Text("жовте — не заборона: подивись, куди мережа, і встанови вимкненим, якщо сумніваєшся")
                    .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true)
            }
            // MOD-11c: про скинуті ключі — ще до «Встановити».
            if let line = r.secretsResetLine {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("!").font(.z(size: 12, weight: .bold)).foregroundStyle(Z.yellow).frame(width: 12)
                    Text(line).font(.z(size: 12)).foregroundStyle(Z.yellow).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let old = r.replaces {
                replaceBlock(s, r, old: old)
            } else if flow.needsConsent {
                Toggle(isOn: $flow.agreed) {
                    Text(r.replaces == nil ? "Дозволяю мережу — розумію, що вона закрита і частина може не працювати" : "Погоджуюсь з новими дозволами")
                        .font(.z(size: 12)).fixedSize(horizontal: false, vertical: true)
                }
                .toggleStyle(.checkbox)
            }
            Text("Ляже в .lebase/modules/\(s.manifest.id)/ окремою версією — видалити чи відкотити можна з історії змін. Оновлення від автора — лише з твого підтвердження.")
                .font(.z(size: 11)).foregroundStyle(Z.faint).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
            LinkButton(title: "Подивитись код…") { flow.revealCode() }
        }
        .padding(14)
        .background(Z.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Z.hairline))
    }

    private var footer: some View {
        let ready = flow.staged != nil && flow.review?.canInstall == true && flow.loading == nil
        let replace = flow.review?.replaces != nil
        return HStack(spacing: 8) {
            Text("Експорт — у картці модуля: «Експортувати…» (без даних і секретів)").font(.z(size: 11)).foregroundStyle(Z.faint)
            Spacer()
            if flow.loading != nil {
                Button("Скасувати") { flow.stopLoading() }.buttonStyle(PillButtonStyle()).keyboardShortcut(.cancelAction)
            } else if flow.error != nil, flow.staged == nil {
                Button("Закрити") { flow.cancel() }.buttonStyle(PillButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Інше джерело") { flow.otherSource() }.buttonStyle(PillButtonStyle(primary: true))
            } else {
                installButtons(ready: ready, replace: replace)
            }
        }
    }

    @ViewBuilder private func installButtons(ready: Bool, replace: Bool) -> some View {
        Group {
            Button("Скасувати") { flow.cancel() }.buttonStyle(PillButtonStyle()).keyboardShortcut(.cancelAction)
            Button(replace ? "Замінити вимкненим" : "Встановити вимкненим") { flow.install(enabled: false) }
                .buttonStyle(PillButtonStyle()).disabled(!ready)
            Button(replace ? "Замінити" : "Встановити") { flow.install(enabled: true) }
                .buttonStyle(PillButtonStyle(primary: true))
                .disabled(!ready || (flow.needsConsent && !flow.agreed))
                .help(flow.needsConsent && !flow.agreed ? "Спершу погодься з дозволами — або встанови вимкненим" : "")
        }
    }
}

/// Перетягнутий файл чи папка → імпорт.
enum ModuleImportDrop {
    @MainActor static func handle(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else { return false }
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            guard let url else { return }
            Task { @MainActor in ModuleImportFlow.shared.load(file: url) }
        }
        return true
    }
}
