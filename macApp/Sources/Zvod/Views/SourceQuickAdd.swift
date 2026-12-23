import AppKit
import Combine
import SwiftUI
import ZvodCore

/// SET-03f «Нове джерело за хвилину»: назва → уже підключений конектор / один хід агента → «знайшов готове» (токен у Keychain,
/// `claude mcp add` робить аппка) або «зроблю адаптер модулем» → підключаю і перевіряю. Ні команд, ні JSON людині.
@MainActor
final class SourceQuickModel: ObservableObject {
    enum Stage: Equatable {
        case idle
        /// Хід агента: `queued` — чекає в черзі за іншим запуском.
        case searching(String)
        /// Уже є в Claude Code (claude.ai, плагін, свій) — лише взяти в збір.
        case existing(McpServer)
        case found(SourceQuick)
        case notFound(SourceQuick)
        /// Підключаю (`claude mcp add` + перевірка статусу) → пробний запит.
        case connecting(SourceQuick, probing: Bool)
        case done(service: String, items: [String]?)
        case failed(SourceQuick.Failure, service: String)
    }

    @Published var query = ""
    @Published var stage: Stage = .idle
    @Published var token = ""
    @Published var role = "other"
    @Published var sphere: String?
    /// Перший рядок прогресу (уже підключені конектори) пройдено.
    @Published var checkedConnected = false
    @Published var queued = false

    private var job: AgentJobKind?
    private var jobStarted = Date()
    private var waiting: AnyCancellable?
    /// Що повторити після помилки (мережа / не відповідає).
    private var retry: (() -> Void)?
    /// Остання знахідка: «Ввести інший» повертає до неї.
    private var last: SourceQuick?
    /// Ім'я, під яким сервер додано в Claude Code.
    private var addedName: String?

    /// SET-03l «Скасувати»: хід ще в черзі — прибрати його звідти і повернутись до пошуку.
    func cancelQueued(_ model: AppModel) {
        if let job, let i = model.agent.queue.firstIndex(of: job) { model.agent.removeFromQueue(at: i) }
        reset()
    }

    func reset() {
        waiting = nil; job = nil; retry = nil; last = nil; addedName = nil
        token = ""; checkedConnected = false; queued = false
        stage = .idle
    }

    /// «Знайти»: спершу підключені конектори (без агента і без інтернету), далі — один хід агента.
    func search(_ model: AppModel) {
        let service = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !service.isEmpty else { return }
        reset()
        query = service
        let servers = model.mcpServers ?? []
        if let srv = SourceQuick.existing(service, in: servers) {
            checkedConnected = true
            takeExisting(srv, model)
            return
        }
        checkedConnected = true
        guard model.network.isOnline else { fail(.network, service) { [weak self] in self?.search(model) }; return }
        let prompt = SourceQuick.searchPrompt(
            service: service,
            connected: servers.filter { $0.status == .connected }.map(\.name),
            spheres: model.spheres.filter { !$0.isArchived }.map { ($0.code, $0.title) })
        stage = .searching(service)
        run(.custom(prompt: prompt), model) { [weak self] rec in
            guard let self else { return }
            let text = rec.resultText ?? ""
            if rec.status == .error || rec.status == .stopped {
                let f = SourceQuick.Failure.classify(text, service: service)
                    ?? .other(rec.status == .stopped ? "Пошук зупинено" : "Пошук не вдався: \(AgentFailure.classify(text).reason)")
                self.fail(f, service) { [weak self] in self?.search(model) }
                return
            }
            if let srv = SourceQuick.existingName(text, in: model.mcpServers ?? []) { self.takeExisting(srv, model); return }
            guard let q = SourceQuick.parse(text, service: service) else {
                self.fail(.other("Не вдалося розібрати відповідь агента"), service) { [weak self] in self?.search(model) }
                return
            }
            self.last = q
            self.role = q.role
            self.sphere = q.sphere.flatMap { code in model.spheres.contains { $0.code == code && !$0.isArchived } ? code : nil }
            self.stage = q.kind == .found ? .found(q) : .notFound(q)
        }
    }

    private func takeExisting(_ srv: McpServer, _ model: AppModel) {
        role = model.config.sources.first { $0.name == srv.name }?.role ?? srv.guessedRole
        sphere = model.config.sources.first { $0.name == srv.name }?.spheres.first
        stage = .existing(srv)
    }

    /// Уже підключений конектор — у збір з роллю і сферою; сам конектор не чіпаємо.
    func useExisting(_ srv: McpServer, _ model: AppModel) {
        let role = role, sphere = sphere
        model.updateConfig { c in
            var b = c.sources.first { $0.name == srv.name } ?? .init(name: srv.name, role: role)
            b.role = role; b.enabled = true
            if let sphere { b.spheres = [sphere] }
            c.sources.removeAll { $0.name == srv.name }
            c.sources.append(b)
        }
        stage = .done(service: srv.title.capitalizedFirst, items: nil)
    }

    /// «Підключити»: токен → Keychain, `claude mcp add` (аппка, не агент), статус сервера, далі пробний запит.
    func connect(_ q: SourceQuick, _ model: AppModel) {
        let tok = token.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.needsToken && tok.isEmpty { return }
        guard model.network.isOnline else { fail(.network, q.service) { [weak self] in self?.connect(q, model) }; return }
        last = q
        stage = .connecting(q, probing: false)
        // Повтор у цій самій картці — те саме ім'я (`addedName`); нове — ніколи не збігається з наявним.
        let existing = Set((model.mcpServers ?? []).map(\.name) + model.config.sources.map(\.name))
        let name = addedName ?? SourceQuick.freshName(q.server, existing: existing)
        model.addQuickSource(q, name: name, token: q.needsToken ? tok : nil, role: role, sphere: sphere) { [weak self] failure in
            guard let self else { return }
            self.token = ""
            self.addedName = name
            if let failure {
                self.fail(failure, q.service) { [weak self] in self?.connect(q, model) }
                return
            }
            self.probe(q, name: name, model)
        }
    }

    /// Пробний запит — короткий хід агента лише з новим сервером.
    private func probe(_ q: SourceQuick, name: String, _ model: AppModel) {
        stage = .connecting(q, probing: true)
        run(.custom(prompt: SourceQuick.probePrompt(server: name, service: q.service)), model) { [weak self] rec in
            guard let self else { return }
            let text = rec.resultText ?? ""
            if let p = SourceQuick.parseProbe(text, service: q.service) {
                if let f = p.failure { self.fail(f, q.service) { [weak self] in self?.probe(q, name: name, model) }; return }
                self.stage = .done(service: q.service, items: p.items)
                return
            }
            if rec.status == .error, let f = SourceQuick.Failure.classify(text, service: q.service) {
                self.fail(f, q.service) { [weak self] in self?.probe(q, name: name, model) }
                return
            }
            // Сервер підключено, а пробу не розібрали — не блокуємо: Збір перевірить на першому запуску.
            self.stage = .done(service: q.service, items: nil)
        }
    }

    /// Дія з картки помилки.
    func recover(_ f: SourceQuick.Failure, _ model: AppModel) {
        if f == .token, let q = last { token = ""; stage = .found(q); return }
        if case .login = f { model.refreshMcp() }
        retry?()
    }

    func makeModule(_ q: SourceQuick, _ model: AppModel) {
        let title = sphere.map { model.sphereTitle(ProjectCode($0)) }
        let idea = q.moduleIdea(role: role, sphereTitle: title)
        SettingsOpener.goToApp {
            model.moduleCreatePrefill = idea
            model.createModule()
        }
    }

    private func fail(_ f: SourceQuick.Failure, _ service: String, retry: @escaping () -> Void) {
        self.retry = retry
        stage = .failed(f, service: service)
    }

    /// Поставити хід у чергу агента і дочекатися його запису в історії.
    private func run(_ kind: AgentJobKind, _ model: AppModel, done: @escaping (AgentRunRecord) -> Void) {
        job = kind
        jobStarted = Date().addingTimeInterval(-1)
        model.agent.enqueue(kind, from: .settings)
        queued = model.agent.runs.contains { $0.record.kind != kind }
        waiting = model.agent.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self, weak model] _ in
                guard let self, let model, let job = self.job else { return }
                self.queued = !model.agent.runs.contains { $0.record.kind == job } && model.agent.queue.contains(job)
                guard let rec = model.agent.history.first(where: { $0.kind == job && $0.startedAt >= self.jobStarted && $0.status != .running })
                else { return }
                self.waiting = nil
                self.job = nil
                self.queued = false
                done(rec)
            }
    }
}

extension AppModel {
    /// SET-03f: додати знайдений сервер у Claude Code (scope user, профіль агента). Токен — лише в Keychain, команда бере його
    /// звідти при запуску (`Secrets.wrap`); у конфіг Claude, базу й промпт він не потрапляє. Після — статус `claude mcp get`.
    func addQuickSource(_ q: SourceQuick, name: String, token: String?, role: String, sphere: String?,
                        done: @escaping (SourceQuick.Failure?) -> Void) {
        guard let claude = agent.claudePath else { done(.other("Claude Code не знайдено")); return }
        if let token {
            do { try Secrets.set(source: name, value: token, label: "Lebase · \(q.service)") }
            catch { done(.other("Keychain: \(error.localizedDescription)")); return }
        }
        guard let args = q.addArgs(name: name, wrap: { Secrets.wrap(command: $0, env: $1, source: name) }) else {
            done(.other("Немає як запустити \(q.service)")); return
        }
        // Повтор («Ввести інший», «Спробувати ще раз») — наш же сервер: прибрати і додати наново (помилку remove ігноруємо).
        let replace = config.sources.contains { $0.name == name && $0.custom == true }
        let isURL: Bool = { if case .url = q.install { return true } else { return false } }()
        let cwd = lebase.root
        let env = agent.cliEnv
        Task.detached(priority: .userInitiated) {
            if replace { _ = try? Shell.run([claude.path, "mcp", "remove", "--scope", "user", name], cwd: cwd, env: env) }
            let r = try? Shell.run([claude.path] + args, cwd: cwd, env: env)
            var status: McpServer.Status?
            if r?.ok == true {
                let g = try? Shell.run([claude.path, "mcp", "get", name], cwd: cwd, env: env)
                status = SourceQuick.status(fromGet: (g?.stdout ?? "") + "\n" + (g?.stderr ?? ""))
                if status == .unknown {
                    let l = try? Shell.run([claude.path, "mcp", "list"], cwd: cwd, env: env)
                    status = McpServer.parseList((l?.stdout ?? "") + "\n" + (l?.stderr ?? "")).first { $0.name == name }?.status
                }
            }
            let added = r?.ok == true
            let stderr = (r?.stderr ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let st = status
            await MainActor.run {
                if added {
                    // Запис джерела — одразу: навіть якщо перевірка не пройшла, сервер уже в Claude Code і його видно в «Підключених».
                    self.updateConfig { c in
                        c.sources.removeAll { $0.name == name }
                        c.sources.append(q.binding(name: name, role: role, sphere: sphere))
                    }
                    self.refreshMcp()
                    done(SourceQuick.Failure.from(status: st, service: q.service, isURL: isURL))
                } else {
                    done(SourceQuick.Failure.classify(stderr, service: q.service)
                         ?? .other(stderr.isEmpty ? "Не вдалося підключити \(q.service)" : String(stderr.prefix(160))))
                }
            }
        }
    }
}

// SET-03f
/// Картка «Нове джерело за хвилину» в «Додати джерело» (замість розмови з агентом на 14 кроків).
struct SourceQuickCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var quick: SourceQuickModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("", text: $quick.query, prompt: Text("Назва сервісу: PeopleForce, Fathom, BambooHR…"))
                    .textFieldStyle(ZFieldStyle())
                    .onSubmit { quick.search(model) }
                Button("Знайти") { quick.search(model) }
                    .buttonStyle(PillButtonStyle(primary: true))
                    .disabled(quick.query.trimmingCharacters(in: .whitespaces).isEmpty || isBusy)
            }
            stageView
        }
    }

    private var isBusy: Bool {
        switch quick.stage {
        case .searching, .connecting: return true
        default: return false
        }
    }

    @ViewBuilder private var stageView: some View {
        switch quick.stage {
        case .idle:
            SHint("Назви сервіс — Lebase знайде готовий конектор або зробить адаптер модулем. Без команд; токен — у Keychain.")
        case .searching(let s):
            panel {
                Text("Шукаю \(s)…").font(.z(size: 13, weight: .semibold))
                progressRow(quick.checkedConnected ? .done : .running, "уже підключені конектори")
                progressRow(.running, "MCP-реєстр і GitHub")
                progressRow(.pending, "API \(s) — чи можна зробити адаптер")
                if quick.queued { SHint("у черзі агента — почну після поточного запуску") }
            }
            if quick.queued {
                Button("Скасувати") { quick.cancelQueued(model) }.buttonStyle(PillButtonStyle())
                SHint("Агент один: пошук стає в чергу. У вкладці «Агент» — «Нове джерело «\(s)»».")
            }
        case .existing(let srv):
            panel {
                HStack(spacing: 8) {
                    Text(srv.title.capitalizedFirst).font(.z(size: 14, weight: .semibold))
                    Badge(text: "уже підключено", tint: Z.green)
                }
                Text(SourceDisconnect.plan(name: srv.name, server: srv, binding: nil, hasSecret: false).origin.map { "конектор \($0) — новий не потрібен" }
                     ?? "свій сервер у Claude Code — новий не потрібен")
                    .font(.z(size: 12)).foregroundStyle(Z.muted)
                roleSphere
                HStack {
                    Spacer()
                    Button("Інший сервіс") { quick.reset() }
                    Button("Брати в збір") { quick.useExisting(srv, model) }.buttonStyle(PillButtonStyle(primary: true))
                }
            }
        case .found(let q):
            panel {
                HStack(spacing: 8) {
                    Text("\(q.service) · готовий конектор").font(.z(size: 14, weight: .semibold))
                    Badge(text: "знайшов", tint: Z.green)
                }
                HStack(spacing: 6) {
                    Text([q.server, q.author.map { "від \($0)" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.z(size: 12)).foregroundStyle(Z.muted)
                    if let link = q.link, let u = URL(string: link) { LinkButton(title: "сторінка") { NSWorkspace.shared.open(u) } }
                }
                // SET-03f: що саме запустить аппка — до «Підключити», не лише ім'я від агента.
                if let line = q.installLine {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(line.command).font(.z(size: 11, design: .monospaced)).foregroundStyle(Z.text2)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .surface()
                        HStack(spacing: 6) {
                            SHint("Запущу на твоєму Mac: \(line.origin). Підключай, лише якщо довіряєш автору.")
                            if let page = line.page { LinkButton(title: "пакет") { NSWorkspace.shared.open(page) } }
                        }
                    }
                }
                takeList(q.take)
                roleSphere
                if q.needsToken {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Токен API").font(.z(size: 12)).foregroundStyle(Z.text2)
                        HStack(spacing: 8) {
                            SecureField("", text: $quick.token, prompt: Text("вставити токен"))
                                .textFieldStyle(ZFieldStyle()).font(.z(size: 12, design: .monospaced))
                                .onSubmit { quick.connect(q, model) }
                            Button("Підключити") { quick.connect(q, model) }
                                .buttonStyle(PillButtonStyle(primary: true))
                                .disabled(quick.token.trimmingCharacters(in: .whitespaces).isEmpty)
                        }
                        if let hint = q.tokenHint { SHint("Де взяти: \(hint)") }
                        SHint("Токен піде в Keychain, не в розмову.")
                    }
                } else {
                    HStack {
                        SHint(isURL(q) ? "Токена не треба: сервер попросить увійти в браузері." : "Токена не треба.")
                        Spacer()
                        Button("Підключити") { quick.connect(q, model) }.buttonStyle(PillButtonStyle(primary: true))
                    }
                }
            }
        case .notFound(let q):
            panel {
                // SET-03l (6): «Не знайшов» веде у скрипт — група «Скрипти» на SET-03h.
                HStack(spacing: 6) {
                    Text("Готового немає — напишу скрипт").font(.z(size: 14, weight: .semibold))
                    Badge(text: SourceKind.script.badge, tint: Z.accentText)
                }
                Text((q.api == nil ? "" : "API \(q.service) відкрите. ") + "Агент один раз розбереться і напише скрипт-модуль; далі скрипт сам забирає дані за розкладом — він з’явиться в «Скриптах».")
                    .font(.z(size: 12)).foregroundStyle(Z.muted).fixedSize(horizontal: false, vertical: true)
                takeList(q.take)
                roleSphere
                HStack {
                    SHint("Відкриє новий модуль з готовим описом і sync.by: script; ключ — поле в плані, агент його не бачить.")
                    Spacer()
                    Button("Інший сервіс") { quick.reset() }
                    Button("Написати скрипт") { quick.makeModule(q, model) }.buttonStyle(PillButtonStyle(primary: true))
                }
            }
        case .connecting(_, let probing):
            panel {
                progressRow(probing ? .done : .running, "Підключаю — пишу конфіг, токен у Keychain")
                progressRow(probing ? .running : .pending, "Перевіряю — пробний запит")
                if quick.queued && probing { SHint("у черзі агента — перевірю після поточного запуску") }
            }
        case .done(let s, let items):
            panel {
                progressRow(.done, "Підключаю — пишу конфіг, токен у Keychain")
                progressRow(.done, "Перевіряю — пробний запит")
                HStack(spacing: 6) {
                    Circle().fill(Z.green).frame(width: 7, height: 7)
                    Text(items.map { "Підключено · \(SourceQuick.readLabel($0.count))" } ?? "Підключено · \(s) у збір")
                        .font(.z(size: 13, weight: .semibold)).foregroundStyle(Z.green)
                }
                if let items, !items.isEmpty {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(items, id: \.self) { Text($0).font(.z(size: 12, design: .monospaced)).foregroundStyle(Z.text2) }
                    }
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Z.raised, in: RoundedRectangle(cornerRadius: 8))
                } else {
                    // SET-03l: пробний запит нічого не показав — чесно, і де буде видно.
                    SHint("Зразка немає — перевірю на першому зборі, результат буде в рядку джерела.")
                }
                HStack { Spacer(); Button("Готово") { quick.reset(); quick.query = "" } }
            }
        case .failed(let f, _):
            panel {
                HStack(spacing: 8) {
                    Circle().fill(Z.red).frame(width: 7, height: 7)
                    Text(f.title).font(.z(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button(f.action) { quick.recover(f, model) }.buttonStyle(PillButtonStyle(primary: true))
                }
            }
        }
    }

    private func isURL(_ q: SourceQuick) -> Bool { if case .url = q.install { return true } else { return false } }

    private enum Progress { case done, running, pending }

    private func progressRow(_ p: Progress, _ text: String) -> some View {
        HStack(spacing: 8) {
            Group {
                switch p {
                case .done: Image(systemName: "checkmark").font(.z(size: 11, weight: .semibold)).foregroundStyle(Z.green)
                case .running: ProgressView().controlSize(.mini)
                case .pending: Text("·").font(.z(size: 13)).foregroundStyle(Z.faint)
                }
            }
            .frame(width: 16)
            Text(text).font(.z(size: 12)).foregroundStyle(p == .pending ? Z.faint : Z.text2)
        }
    }

    private func takeList(_ take: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("ЩО БРАТИМУ В ЗБІР").font(.z(size: 11, weight: .semibold)).tracking(0.66).foregroundStyle(Z.muted)
            if take.isEmpty { Text("· що нового — агент вирішить на першому Зборі").font(.z(size: 12)).foregroundStyle(Z.text2) }
            ForEach(take, id: \.self) { t in Text("· " + t).font(.z(size: 12)).foregroundStyle(Z.text2).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private var roleSphere: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 10) {
                Text("Роль").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 50, alignment: .leading).padding(.top, 3)
                FlowRow {
                    ForEach(SourceRole.all, id: \.id) { r in Chip(title: r.title.lowercased(), selected: quick.role == r.id) { quick.role = r.id } }
                }
            }
            HStack(alignment: .top, spacing: 10) {
                Text("Сфера").font(.z(size: 12)).foregroundStyle(Z.muted).frame(width: 50, alignment: .leading).padding(.top, 3)
                FlowRow {
                    Chip(title: "за змістом", selected: quick.sphere == nil) { quick.sphere = nil }
                    ForEach(model.spheres.filter { !$0.isArchived }, id: \.code) { s in
                        Chip(title: s.title, selected: quick.sphere == s.code, dot: model.sphereColor(ProjectCode(s.code))) { quick.sphere = s.code }
                    }
                }
            }
        }
    }

    private func panel<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) { content() }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(Z.raised.opacity(0.6), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Z.hairline))
    }
}
