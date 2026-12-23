import Combine
import SwiftUI
import WebKit
import ZvodCore

/// Панель або віджет модуля: WKWebView з файлами папки модуля, мостом `window.lebase` і без мережі (якщо маніфест не просить).
/// Міст пускає лише в межах `reads` / `writes` маніфесту; приватне, .git і вихід за межі бази — ніколи (`ModuleAPI.allowed`).
struct ModuleWebView: NSViewRepresentable {
    let manifest: ModuleManifest
    /// panel.html або widget.html
    let file: String
    let lebase: URL
    /// Команда з ⌘K, яку треба передати панелі (`window.onLebaseCommand`); змінюється — передаємо.
    var command: String? = nil
    /// Звідки брати файли модуля (пробна версія — з worktree); nil — `.lebase/modules/<id>`.
    var folder: URL? = nil
    /// «Стане» в порівнянні: читати можна, писати й доручати агенту — ні.
    var readOnly = false
    /// Масштаб сторінки (мініатюри «було → стане» в треді модуля).
    var zoom: CGFloat = 1
    /// Примусова тема (знімки самоперевірки); nil — як в аппці.
    var theme: String? = nil
    /// Висота вмісту сторінки після завантаження (превʼю зміни блоку: «було 140 → стане 96 px»).
    var onContentHeight: ((CGFloat) -> Void)? = nil
    /// Знімки самоперевірки: підставний стан замість справжніх даних («перший запуск», «оновлення»).
    var simulate: Simulation? = nil
    /// Вибраний розділ панелі (`manifest.sections`, перемикач у шапці): `lebase.section()` і подія `lebase.on('section')`.
    var section: String? = nil
    /// MOD-12: сторінка готова до викликів у фоні (`ModuleBackground`) — віддаємо сам WKWebView.
    var onWeb: ((WKWebView) -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme

    enum Simulation {
        /// Даних ще немає (`readFile` → null, `list` → []), перший синк іде.
        case firstRun
        /// Дані є, синк іде зараз (останній — 2 год тому, вдалий).
        case syncing
    }

    /// Координатор SwiftUI — лише тримач сторінки: сама сторінка й міст живуть у `ModuleViewCache` (`ModuleWebEntry`).
    @MainActor final class Host {
        var entry: ModuleWebEntry?
    }

    func makeCoordinator() -> Host { Host() }

    /// Кешуємо лише справжні панелі й блоки: превʼю «було → стане», знімки самоперевірки, масштаб і вимір висоти — свіжі.
    private var cacheKey: ModuleViewKey? {
        guard !readOnly, simulate == nil, theme == nil, zoom == 1, onContentHeight == nil else { return nil }
        return ModuleViewKey(id: manifest.id, zone: file == (manifest.widget ?? "widget.html") && file != (manifest.panel ?? "panel.html") ? .today : .tab)
    }

    private var moduleFolder: URL { folder ?? ModuleAPI.dir(lebase).appendingPathComponent(manifest.id) }

    func makeNSView(context: Context) -> NSView {
        let t0 = CACurrentMediaTime()
        let box = ModuleWebContainer()
        let sig = ModuleViewSignature.make(root: lebase, folder: moduleFolder, file: file, version: manifest.version,
                                           css: ModuleStyle.css, network: manifest.net.ruleListId)
        let got = ModuleViewCache.shared.acquire(key: cacheKey, signature: sig) { key in makeEntry(key: key, signature: sig) }
        let e = got.entry
        context.coordinator.entry = e
        e.bridge.onContentHeight = onContentHeight
        // Висоту вмісту для блоку на «Сьогодні» приймаємо лише від справжнього блоку (не панелі, не превʼю «було»).
        e.bridge.reportsHeight = !readOnly && simulate == nil && file == (manifest.widget ?? "widget.html") && file != (manifest.panel ?? "panel.html")
        e.web.frame = box.bounds
        e.web.autoresizingMask = [.width, .height]
        box.addSubview(e.web)
        onWeb?(e.web)
        #if DEBUG
        NSLog("Lebase: модуль \(cacheKey?.description ?? manifest.id + " (поза кешем)") — \(got.cached ? "з кешу" : "новий") за \(String(format: "%.1f", (CACurrentMediaTime() - t0) * 1000)) мс · кеш: \(ModuleViewCache.shared.debugSummary)")
        #endif
        return box
    }

    static func dismantleNSView(_ box: NSView, coordinator: Host) {
        guard let e = coordinator.entry else { return }
        coordinator.entry = nil
        e.bridge.onContentHeight = nil
        ModuleViewCache.shared.release(e)
    }

    private func makeEntry(key: ModuleViewKey?, signature: ModuleViewSignature) -> ModuleWebEntry {
        let b = Bridge(manifest: manifest, lebase: lebase, readOnly: readOnly)
        b.simulate = simulate
        b.section = section
        let cfg = WKWebViewConfiguration()
        let ucc = WKUserContentController()
        // Контролер тримає міст сильно, міст сторінку — слабко: циклу немає, `destroy` знімає обробник.
        ucc.addScriptMessageHandler(b, contentWorld: .page, name: "lebase")
        let th = theme ?? Self.currentTheme()
        b.theme = th
        ucc.addUserScript(WKUserScript(source: Self.bootstrap(css: ModuleStyle.css, theme: th, section: section), injectionTime: .atDocumentStart, forMainFrameOnly: true))
        cfg.userContentController = ucc
        cfg.websiteDataStore = .nonPersistent()
        cfg.setURLSchemeHandler(SFSymbolScheme(theme: { [weak b] in MainActor.assumeIsolated { b?.theme } }), forURLScheme: "lebase-sf")
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.setValue(false, forKey: "drawsBackground")
        web.pageZoom = zoom
        web.navigationDelegate = b
        b.web = web
        b.watchSync()
        let entry = ModuleWebEntry(key: key, signature: signature, web: web, bridge: b, lebase: lebase,
                                   patterns: simulate == nil ? manifest.reads + manifest.writes : [])
        b.entry = entry
        let folder = moduleFolder
        let page = folder.appendingPathComponent(file)
        // Без <meta charset> WebKit читає file:// як Latin-1 і кирилиця ламається: такі сторінки віддаємо як UTF-8 даними
        // (модуль за специфікацією — один файл, підресурсів йому не треба); з charset — звичайним file://.
        let loadPage = { [weak web] in
            guard let web else { return }
            if let data = try? Data(contentsOf: page), let head = String(data: data.prefix(1024), encoding: .utf8),
               !head.lowercased().contains("charset") {
                web.load(data, mimeType: "text/html", characterEncodingName: "utf-8", baseURL: folder)
            } else {
                web.loadFileURL(page, allowingReadAccessTo: folder)
            }
        }
        // Мережа (`ModuleNetwork`): без неї — блок http(s) і ws(s); з доменами — блок усього, крім https/wss до них;
        // `true` — без правил. Правила не скомпілювались — панель не вантажимо: відкрита мережа гірша за порожню панель.
        if let rules = manifest.net.contentRules {
            let key = manifest.net.ruleListId
            let id = manifest.id
            var ready = false
            // MOD-13: правила не скомпілювались — замість порожньої панелі рядок помилки з «Спробувати ще раз»
            // (сторінка без жодного зовнішнього ресурсу; кнопка — op `retryNetwork` у міст).
            let compile: () -> Void = { [weak web] in
                WKContentRuleListStore.default().compileContentRuleList(forIdentifier: key, encodedContentRuleList: rules) { list, error in
                    guard let list else {
                        NSLog("Lebase: правила мережі модуля \(id) не скомпілювались: \(String(describing: error))")
                        web?.loadHTMLString(ModuleNetFailPage.html, baseURL: folder)
                        return
                    }
                    ucc.add(list)
                    ready = true
                    loadPage()
                }
            }
            entry.load = { if ready { loadPage() } }
            b.retryNetwork = compile
            compile()
        } else {
            entry.load = loadPage
            loadPage()
        }
        return entry
    }

    func updateNSView(_ box: NSView, context: Context) {
        guard let e = context.coordinator.entry else { return }
        let b = e.bridge, web = e.web
        b.onContentHeight = onContentHeight
        // Тема аппки змінилась — атрибут на <html> і подія для модуля (`lebase.on('theme', …)`). Сторінка з кешу
        // могла пропустити зміну, поки була схована, — тут і наздоганяє.
        let th = theme ?? (colorScheme == .dark ? "dark" : "light")
        if th != b.theme {
            b.theme = th
            web.evaluateJavaScript("window.__lbSetTheme && window.__lbSetTheme(\(Self.js(th)))")
        }
        if section != b.section {
            b.section = section
            web.evaluateJavaScript("window.__lbSection && window.__lbSection(\(section.map(Self.js) ?? "null"))")
        }
        if let c = command, c != b.lastCommand {
            b.lastCommand = c
            let id = c.split(separator: "#").first.map(String.init) ?? c
            web.evaluateJavaScript("window.onLebaseCommand && window.onLebaseCommand(\(Self.js(id)))")
        }
    }

    static func js(_ s: String) -> String {
        (try? String(data: JSONSerialization.data(withJSONObject: [s]), encoding: .utf8)).map { String($0.dropFirst().dropLast()) } ?? "\"\""
    }

    @MainActor static func currentTheme() -> String {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? "dark" : "light"
    }

    /// Старі токени (до lebase.css) — лишились для превʼю поза модулями.
    @MainActor static func themeCSS() -> String {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let t: [(String, String)] = dark
            ? [("bg", "#141519"), ("surf", "#202127"), ("elev", "#2A2C33"), ("text", "#ECEDEF"), ("muted", "#A3A8B3"), ("line", "rgba(255,255,255,0.08)"), ("accent", "#FF7A45"), ("accent-text", "#FF9C73")]
            : [("bg", "#F7F7F5"), ("surf", "#FFFFFF"), ("elev", "#F1F1EE"), ("text", "#16181D"), ("muted", "#5E6470"), ("line", "rgba(0,0,0,0.08)"), ("accent", "#FF7A45"), ("accent-text", "#BA481B")]
        return ":root{" + t.map { "--\($0.0):\($0.1);" }.joined() + "color-scheme:\(dark ? "dark" : "light")}"
            + "html,body{margin:0;background:transparent;color:var(--text);font:13px Inter,-apple-system,sans-serif}"
    }

    static func bootstrap(css: String, theme: String = "dark", section: String? = nil) -> String {
        """
        (function(){
          document.documentElement.dataset.theme = \(js(theme));
          const st = document.createElement('style'); st.id = 'lebase-css'; st.textContent = \(js(css));
          document.documentElement.appendChild(st);
          document.addEventListener('DOMContentLoaded', () => document.head.prepend(st));
          const themeCbs = [], syncCbs = [], sectionCbs = [], changeCbs = [], agentCbs = [], zbirCbs = [], settingsCbs = [];
          const fire = (cbs, v) => cbs.forEach(cb => { try { cb(v) } catch (e) {} });
          window.__lbAgent = (s) => fire(agentCbs, s);
          window.__lbZbir = (s) => fire(zbirCbs, s);
          window.__lbSettings = (s) => fire(settingsCbs, s);
          let section = \(section.map(js) ?? "null");
          window.__lbSection = (s) => { section = s; sectionCbs.forEach(cb => { try { cb(s) } catch (e) {} }); };
          window.__lbSetTheme = (t) => { document.documentElement.dataset.theme = t; themeCbs.forEach(cb => { try { cb(t) } catch (e) {} }); };
          window.__lbSync = (s) => { syncCbs.forEach(cb => { try { cb(s) } catch (e) {} }); };
          window.__lbChange = (p) => { changeCbs.forEach(cb => { try { cb(p) } catch (e) {} }); };
          const call = (op, args) => window.webkit.messageHandlers.lebase.postMessage(Object.assign({op}, args || {}));
          window.lebase = {
            readFile: (path) => call('read', {path}),
            writeFile: (path, text) => call('write', {path, text}),
            list: (dir) => call('list', {path: dir || ''}),
            settings: () => call('settings'),
            notify: (title, body) => call('notify', {title, body: body || ''}),
            copy: (text) => call('copy', {text: String(text || '')}),
            hide: (on) => call('hide', {on: on !== false}),
            calendar: () => call('calendar', {}),
            askCalendar: () => call('askCalendar', {}),
            agent: (prompt) => call('agent', {text: prompt}),
            // Експериментально (MOD-11f): локальна модель Apple — лише з "ai": "local" у маніфесті; без моделі — {ok: false, reason}.
            ai: {
              ask: (prompt, opts) => call('ai.ask', {prompt: String(prompt || ''), schema: (opts && opts.schema) || null}),
              feedback: (id, outcome) => call('ai.feedback', {id: String(id || ''), outcome: String(outcome || '')}),
            },
            openTab: () => call('openTab'),
            syncState: () => call('syncState'),
            // v1.1 (21.11): база через аппку і стан агента — за правами `base` / `agentState` маніфесту.
            areas: () => call('areas'),
            search: (query, opts) => call('search', Object.assign({query: String(query || '')}, opts || {})),
            tasks: {
              list: (opts) => call('tasks', opts || {}),
              propose: (task) => call('propose', typeof task === 'string' ? {text: task} : (task || {})),
            },
            meetings: { list: (opts) => call('meetings', opts || {}) },
            people: { list: () => call('people'), get: (id) => call('person', {id: String(id || '')}) },
            agentState: () => call('agentState'),
            zbirState: () => call('zbirState'),
            openConversation: (id) => call('openConversation', {id: String(id || '')}),
            theme: () => document.documentElement.dataset.theme,
            section: () => section,
            on: (ev, cb) => {
              if (ev === 'theme') themeCbs.push(cb); else if (ev === 'sync') syncCbs.push(cb); else if (ev === 'section') sectionCbs.push(cb);
              else if (ev === 'change') { changeCbs.push(cb); if (changeCbs.length === 1) call('subscribe', {event: 'change'}); }
              else if (ev === 'agent') { agentCbs.push(cb); if (agentCbs.length === 1) call('subscribe', {event: 'agent'}); }
              else if (ev === 'zbir') { zbirCbs.push(cb); if (zbirCbs.length === 1) call('subscribe', {event: 'zbir'}); }
              else if (ev === 'settings') { settingsCbs.push(cb); if (settingsCbs.length === 1) call('subscribe', {event: 'settings'}); }
            },
          };
          // ST-03 / today-layout (23.11): висота вмісту → аппка — блок на «Сьогодні» росте під вміст замість скролу всередині.
          let lastH = 0, hTimer = null;
          const measure = () => {
            const b = document.body; if (!b) return;
            let m = 0; for (const e of b.querySelectorAll('*')) { const r = e.getBoundingClientRect(); if (r.height > 0) m = Math.max(m, r.bottom + window.scrollY); }
            const h = Math.ceil(m + parseFloat(getComputedStyle(b).paddingBottom || '0'));
            if (h > 0 && Math.abs(h - lastH) > 2) { lastH = h; try { call('height', {h}) } catch (e) {} }
          };
          const schedule = () => { clearTimeout(hTimer); hTimer = setTimeout(measure, 60); };
          document.addEventListener('DOMContentLoaded', () => {
            try { new ResizeObserver(schedule).observe(document.body); } catch (e) {}
            try { new MutationObserver(schedule).observe(document.body, {childList: true, subtree: true, characterData: true}); } catch (e) {}
            schedule();
          });
        })();
        """
    }

    @MainActor
    final class Bridge: NSObject, WKScriptMessageHandlerWithReply, WKNavigationDelegate {
        let manifest: ModuleManifest
        let lebase: URL
        weak var web: WKWebView?
        var lastCommand: String?
        var theme: String?
        let readOnly: Bool
        var onContentHeight: ((CGFloat) -> Void)?
        /// Ця сторінка — блок на «Сьогодні»: її `height` іде в `AppModel.widgetContentHeight`.
        var reportsHeight = false
        var simulate: Simulation?
        var section: String?
        /// Сторінка в кеші, якій належить міст (оновити знімок даних після власного запису).
        weak var entry: ModuleWebEntry?
        /// Сторінка підписалась на `lebase.on('change')` — перечитує дані сама; інакше з кешу її перевантажуємо.
        private(set) var followsChanges = false
        private var syncSub: AnyCancellable?
        private var lastSync: ModuleSyncState?

        /// Стан синку для мосту: справжній з `AppModel.syncStatus(for:)`, у знімках самоперевірки — підставний.
        var syncStatus: ModuleSyncState {
            switch simulate {
            case .firstRun: return ModuleSyncState(running: manifest.sync != nil, hasSync: manifest.sync != nil)
            case .syncing:
                let last = Date().addingTimeInterval(-7200)
                return ModuleSyncState(lastAt: last, lastOkAt: last, ok: true, running: true, hasSync: manifest.sync != nil)
            case nil: return AppModel.shared.syncStatus(for: manifest.id)
            }
        }

        /// Подія `lebase.on('sync')`: стан змінився (почався, закінчився, став у чергу) — шлемо панелі. Джерело стану
        /// не важливе: слухаємо будь-яку зміну моделі й порівнюємо з надісланим.
        func watchSync() {
            lastSync = syncStatus
            guard simulate == nil else { return }
            syncSub = AppModel.shared.objectWillChange
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in MainActor.assumeIsolated { self?.pushSync(); self?.pushLive() } }
        }

        func stop() { syncSub = nil; web = nil }

        /// v1.1: на які події `agent` / `zbir` / `settings` підписалась сторінка; останнє надіслане — щоб не слати однакове.
        private var subscribed = Set<String>()
        private var lastLive: [String: String] = [:]

        static func jsonString(_ o: Any) -> String? {
            (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) }
        }

        /// `agentState()`: що працює, черга, останні 10 завершених — без змісту розмов.
        static func agentJSON(_ m: AppModel) -> [[String: Any]] {
            var runs: [ModuleBaseAPI.Run] = m.agent.runs.map { r in
                ModuleBaseAPI.Run(id: r.id, title: r.record.kind.label, sphere: r.record.kind.projectHint, state: "working",
                                  startedAt: r.record.startedAt, lastStep: ModuleBaseAPI.stepName(r.live.last(where: { $0.kind == .tool })?.text))
            }
            runs += m.agent.queue.enumerated().map { i, j in
                ModuleBaseAPI.Run(id: "queue-\(i)", title: j.label, sphere: j.projectHint, state: "queued", startedAt: nil, lastStep: nil)
            }
            runs += m.agent.history.prefix(10).map { r in
                ModuleBaseAPI.Run(id: r.id, title: r.kind.label, sphere: r.kind.projectHint, state: ModuleBaseAPI.state(r.status), startedAt: r.startedAt, lastStep: nil)
            }
            return ModuleBaseAPI.agentJSON(runs)
        }

        static func zbirJSON(_ m: AppModel) -> [String: Any] {
            let last = m.agent.history.first { $0.kind.isZvodka }?.endedAt
            guard let z = m.agent.runs.first(where: { $0.record.kind.isZvodka }) else {
                return ModuleBaseAPI.zbirJSON(running: false, done: 0, total: nil, found: 0, lastAt: last)
            }
            let sources = m.zvodkaSourceNames
            let done = NotchLogic.zvodkaDone(tools: z.live.filter { $0.kind == .tool }.map(\.text), sources: sources, read: Array(z.zvodkaRead.keys))
            return ModuleBaseAPI.zbirJSON(running: true, done: sources.isEmpty ? done : min(done, sources.count),
                                          total: sources.isEmpty ? nil : sources.count, found: z.zvodkaRead.values.reduce(0, +), lastAt: last)
        }

        /// Події v1.1 на будь-яку зміну моделі: шлемо, лише коли значення інше, ніж минулого разу.
        private func pushLive() {
            guard let web, !subscribed.isEmpty, simulate == nil else { return }
            let m = AppModel.shared
            var send: [(String, String, String)] = []
            if subscribed.contains("agent"), let s = Self.jsonString(Self.agentJSON(m)) { send.append(("agent", "__lbAgent", s)) }
            if subscribed.contains("zbir"), let s = Self.jsonString(Self.zbirJSON(m)) { send.append(("zbir", "__lbZbir", s)) }
            if subscribed.contains("settings"), let s = Self.jsonString(ModuleAPI.settings(manifest, lebase: lebase).mapValues(\.json)) { send.append(("settings", "__lbSettings", s)) }
            for (k, fn, s) in send where lastLive[k] != s {
                let first = lastLive[k] == nil && k == "settings"
                lastLive[k] = s
                if !first { web.evaluateJavaScript("window.\(fn) && window.\(fn)(\(s))") }
            }
        }

        /// Подія `lebase.on('change')`: файли з `reads`/`writes` змінив хтось інший (синк, агент, людина, інша сторінка).
        func pushChange(_ paths: [String]) {
            guard let web, let data = try? JSONSerialization.data(withJSONObject: paths), let json = String(data: data, encoding: .utf8) else { return }
            web.evaluateJavaScript("window.__lbChange && window.__lbChange(\(json))")
        }

        /// Нова сторінка (перевантаження) — підписки старої зникли.
        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { followsChanges = false }

        /// Процес сторінки впав (памʼять, збій WebKit) — вантажимо наново, а не лишаємо білий прямокутник у кеші.
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { entry?.load() }

        private func pushSync() {
            let s = syncStatus
            guard s != lastSync, let web else { return }
            lastSync = s
            guard let data = try? JSONSerialization.data(withJSONObject: s.json), let json = String(data: data, encoding: .utf8) else { return }
            web.evaluateJavaScript("window.__lbSync && window.__lbSync(\(json))")
        }

        /// Низ найнижчого елемента body + нижній padding — висота вмісту, незалежно від висоти рамки.
        static let heightJS = "(() => { const b = document.body; if (!b) return 0; let m = 0; for (const e of b.querySelectorAll('*')) { const r = e.getBoundingClientRect(); if (r.height > 0) m = Math.max(m, r.bottom + window.scrollY); } return Math.ceil(m + parseFloat(getComputedStyle(b).paddingBottom || '0')); })()"

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard let cb = onContentHeight else { return }
            // Модулі домальовують вміст з readFile асинхронно — міряємо ще раз трохи згодом.
            for delay in [0.05, 0.6] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak webView] in
                    webView?.evaluateJavaScript(Self.heightJS) { v, _ in
                        if let n = v as? NSNumber, n.doubleValue > 0 { cb(CGFloat(n.doubleValue)) }
                    }
                }
            }
        }

        init(manifest: ModuleManifest, lebase: URL, readOnly: Bool) { self.manifest = manifest; self.lebase = lebase; self.readOnly = readOnly }
        /// MOD-13: повторити компіляцію правил мережі.
        var retryNetwork: (() -> Void)?

        func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage,
                                   replyHandler: @escaping (Any?, String?) -> Void) {
            // Міст — лише сторінці модуля: не фреймам усередині і не сторінкам з мережі (домени з `network`).
            guard ModuleNavPolicy.bridgeAllowed(isMainFrame: message.frameInfo.isMainFrame, urlScheme: message.frameInfo.request.url?.scheme,
                                                originProtocol: message.frameInfo.securityOrigin.protocol) else { replyHandler(nil, "немає доступу"); return }
            guard let body = message.body as? [String: Any], let op = body["op"] as? String else { replyHandler(nil, "bad message"); return }
            let path = (body["path"] as? String) ?? ""
            let m = AppModel.shared
            if readOnly, ["write", "agent", "notify"].contains(op) { replyHandler(nil, "у перегляді «стане» запис вимкнено"); return }
            if LebaseFormat.readOnly, ["write", "agent"].contains(op) { replyHandler(nil, LebaseFormatError.newerBase.localizedDescription); return }
            switch op {
            case "retryNetwork":   // MOD-13: «Спробувати ще раз» на сторінці «не вдалось закрити мережу»
                retryNetwork?(); replyHandler(nil, nil)
            case "read":
                guard ModuleAPI.allowed(path, patterns: manifest.reads + manifest.writes, module: manifest.id),
                      !ModuleAPI.escapesBase(lebase.appendingPathComponent(path), root: lebase) else { replyHandler(nil, "немає доступу: \(path)"); return }
                if simulate == .firstRun { replyHandler(NSNull(), nil); return }
                replyHandler((try? String(contentsOf: lebase.appendingPathComponent(path), encoding: .utf8)) ?? NSNull(), nil)
            case "syncState":
                replyHandler(syncStatus.json, nil)
            case "subscribe":
                switch body["event"] as? String {
                case "change": followsChanges = true
                case "agent", "zbir":
                    guard manifest.agentState == true else { replyHandler(nil, ModuleBaseAPI.denied("agentState")); return }
                    subscribed.insert(body["event"] as! String); pushLive()
                case "settings": subscribed.insert("settings"); lastLive["settings"] = Self.jsonString(ModuleAPI.settings(manifest, lebase: lebase).mapValues(\.json))
                default: break
                }
                replyHandler(true, nil)
            case "areas":
                replyHandler(ModuleBaseAPI.areas(m.config.spheres), nil)
            case "search":
                guard ModuleBaseAPI.allows(manifest, "search") else { replyHandler(nil, ModuleBaseAPI.denied("search")); return }
                let q = (body["query"] as? String) ?? "", type = body["type"] as? String, sphere = body["sphere"] as? String
                let known = m.base.index?.searchable, root = lebase
                Task.detached(priority: .userInitiated) {
                    let paths = known ?? BaseIndex.scan(root: root).searchable   // «База» ще не відкривалась — індекс сам
                    let hits = BaseSearch.search(q, root: root, paths: paths)
                    let out = ModuleBaseAPI.search(hits, type: type, sphere: sphere)
                    await MainActor.run { replyHandler(out, nil) }
                }
            case "tasks":
                guard ModuleBaseAPI.allows(manifest, "tasks:read") else { replyHandler(nil, ModuleBaseAPI.denied("tasks:read")); return }
                replyHandler(simulate == .firstRun ? [] : ModuleBaseAPI.tasks(m.tasks, sphere: body["sphere"] as? String, status: body["status"] as? String,
                                                                               due: body["due"] as? String), nil)
            case "propose":
                // Нова задача — лише пропозицією: людина бачить дослівний текст і вирішує (як `lebase.agent`).
                guard ModuleBaseAPI.allows(manifest, "tasks:propose") else { replyHandler(nil, ModuleBaseAPI.denied("tasks:propose")); return }
                guard !m.tailsOff else { replyHandler(nil, "Хвости вимкнено — задачі не додаються"); return }
                guard m.moduleAgentAsk == nil else { replyHandler(nil, "уже відкрите інше підтвердження"); return }
                guard let p = ModuleBaseAPI.proposal(body) else { replyHandler(nil, "порожня або задовга задача (до 300 символів)"); return }
                let name = manifest.name, mf = manifest
                let sphere = p.sphere.map(ProjectCode.init) ?? mf.sphere.map(ProjectCode.init)
                m.moduleAgentAsk = ModuleAgentRequest(module: name, icon: mf.icon, imported: ModuleAgentAsk.isImported(mf, state: m.moduleState(mf.id)),
                                                      canTrust: false, text: p.text, purpose: .task(sphere.map { m.sphereTitle($0) })) { ok, _ in
                    if ok { m.addTask(p.text, project: sphere ?? m.focusProject, source: "модуль \(name)", toAgent: false, attachments: [], fromModule: name) }
                    replyHandler(ok, nil)
                }
            case "meetings":
                guard ModuleBaseAPI.allows(manifest, "meetings:read") else { replyHandler(nil, ModuleBaseAPI.denied("meetings:read")); return }
                replyHandler(simulate == .firstRun ? [] : ModuleBaseAPI.meetings(m.allMeetings, root: lebase, from: body["from"] as? String, to: body["to"] as? String), nil)
            case "people":
                guard ModuleBaseAPI.allows(manifest, "people:read") else { replyHandler(nil, ModuleBaseAPI.denied("people:read")); return }
                if simulate == .firstRun { replyHandler([], nil); return }
                let known = m.base.index?.searchable, root = lebase
                Task.detached(priority: .userInitiated) {
                    let out = ModuleBaseAPI.people(paths: known ?? BaseIndex.scan(root: root).searchable, root: root)
                    await MainActor.run { replyHandler(out, nil) }
                }
            case "person":
                guard ModuleBaseAPI.allows(manifest, "people:read") else { replyHandler(nil, ModuleBaseAPI.denied("people:read")); return }
                let known = m.base.index?.searchable, root = lebase, id = (body["id"] as? String) ?? ""
                Task.detached(priority: .userInitiated) {
                    let out: Any = ModuleBaseAPI.person(id, paths: known ?? BaseIndex.scan(root: root).searchable, root: root) ?? NSNull()
                    await MainActor.run { replyHandler(out, nil) }
                }
            case "agentState":
                guard manifest.agentState == true else { replyHandler(nil, ModuleBaseAPI.denied("agentState")); return }
                replyHandler(Self.agentJSON(m), nil)
            case "zbirState":
                guard manifest.agentState == true else { replyHandler(nil, ModuleBaseAPI.denied("agentState")); return }
                replyHandler(Self.zbirJSON(m), nil)
            case "openConversation":
                // Відкрити розмову з `agentState()`: тред — панель треда, інше — вкладка «Агент» на цьому запуску.
                guard manifest.agentState == true else { replyHandler(nil, ModuleBaseAPI.denied("agentState")); return }
                let id = (body["id"] as? String) ?? ""
                if m.threads[id] != nil { m.openThread(id: id) }
                else if let r = (m.agent.runs.map(\.record) + m.agent.history).first(where: { $0.id == id }) {
                    if let t = r.kind.threadId { m.openThread(id: t) } else { m.tab = .agent; m.agent.focusedRunId = r.id }
                } else { replyHandler(false, nil); return }
                MainWindowController.shared.show()
                replyHandler(true, nil)
            case "list" where simulate == .firstRun:
                replyHandler([String](), nil)
            case "list":
                let dir = path.isEmpty ? "" : (path.hasSuffix("/") ? path : path + "/")
                // Папка-симлінк за межі бази — порожньо, як для lebase-mcp.
                guard !ModuleAPI.escapesBase(lebase.appendingPathComponent(path), root: lebase) else { replyHandler([String](), nil); return }
                let names = (try? FileManager.default.contentsOfDirectory(atPath: lebase.appendingPathComponent(path).path)) ?? []
                replyHandler(names.filter { ModuleAPI.allowed(dir + $0, patterns: manifest.reads + manifest.writes, module: manifest.id) || ModuleAPI.allowed(dir + $0 + "/x", patterns: manifest.reads + manifest.writes, module: manifest.id) }.sorted(), nil)
            case "write":
                let url = lebase.appendingPathComponent(path)
                guard ModuleAPI.allowed(path, patterns: manifest.writes, module: manifest.id), !ModuleAPI.escapesBase(url, root: lebase) else { replyHandler(nil, "запис заборонено: \(path)"); return }
                do {
                    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try ((body["text"] as? String) ?? "").write(to: url, atomically: true, encoding: .utf8)
                    // Свій запис — не зміна для цієї сторінки; іншим сторінкам (блок ↔ панель) — зміна.
                    entry?.stamp.note(path.hasPrefix("./") ? String(path.dropFirst(2)) : path, stamp: FileStamp.of(url))
                    ModuleViewCache.shared.dataMaybeChanged()
                    m.moduleWrote(manifest, paths: [path])
                    replyHandler(true, nil)
                } catch { replyHandler(nil, error.localizedDescription) }
            case "settings":
                replyHandler(ModuleAPI.settings(manifest, lebase: lebase).mapValues(\.json), nil)
            case "height":
                // Висота вмісту сторінки — блок на «Сьогодні» підлаштовує висоту (`ModuleWidget`).
                if reportsHeight, let h = body["h"] as? Double, h > 0, abs((m.widgetContentHeight[manifest.id] ?? 0) - CGFloat(h)) > 2 {
                    m.widgetContentHeight[manifest.id] = CGFloat(h)
                }
                replyHandler(true, nil)
            case "hide":
                // MOD-30: віджет ховає свій блок на «Сьогодні» (і показує знову) — без перезавантаження сторінки.
                let on = (body["on"] as? Bool) ?? true
                if on { if !m.widgetHidden.contains(manifest.id) { m.widgetHidden.insert(manifest.id) } }
                else if m.widgetHidden.contains(manifest.id) { m.widgetHidden.remove(manifest.id) }
                replyHandler(true, nil)
            case "calendar":
                // Події з календаря macOS (або calendar.json Збору) — без доступу модуля до `.lebase/`.
                replyHandler(ModuleCalendar.json(simulate == .firstRun ? nil : m.calendar), nil)
            case "askCalendar":
                // MOD-32 «Дозволити»: ще не питали — системний запит; заборонено — Системні параметри; дозволено,
                // але джерело вимкнене — Налаштування → Джерела → Календар.
                switch MacCalendarStore.shared.access {
                case .notAsked: MacCalendarStore.shared.request()
                case .denied: MacCalendarStore.openPrivacySettings()
                case .granted: if let u = URL(string: "lebase://settings/sources?source=calendar") { NSWorkspace.shared.open(u) }
                }
                replyHandler(true, nil)
            case "copy":
                // Буфер обміну macOS: `navigator.clipboard` у WebView без «безпечного контексту» ненадійний.
                let text = (body["text"] as? String) ?? ""
                guard !text.isEmpty, text.count <= 20_000 else { replyHandler(false, nil); return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                replyHandler(true, nil)
            case "notify":
                // Зона 5: назва модуля в заголовку, не частіше ModuleNotice.perHour на годину, клік → вкладка модуля.
                let sent = m.moduleNotices[manifest.id] ?? []
                guard ModuleNotice.allow(sent: sent) else { replyHandler(false, nil); return }
                m.moduleNotices[manifest.id] = (sent + [Date()]).filter { Date().timeIntervalSince($0) < 3600 }
                Notifier.shared.notify(title: ModuleNotice.title(module: manifest.name, title: body["title"] as? String),
                                       body: (body["body"] as? String) ?? "", module: manifest.id)
                replyHandler(true, nil)
            case "agent":
                // Панель просить свій синк (`lebase.agent("[синк модуля <id>] …")`) — це синк, а не задача: легка модель,
                // поруч зі Збором, без дублів у черзі. Як задача він ішов Opus-ом і чекав, поки Збір закінчить (10.11).
                // Решта — лише після підтвердження людини (MOD-21): відповідь мосту — коли людина вирішила.
                // MOD-21a: «Не питати» — лише свому модулю і лише цій його версії.
                switch ModuleAgentAsk.decide(text: (body["text"] as? String) ?? "", moduleId: manifest.id, pending: m.moduleAgentAsk != nil,
                                             trusted: ModuleAgentAsk.isTrusted(manifest, state: m.moduleState(manifest.id))) {
                case .sync:
                    guard ModuleScriptGate.bridgeSyncAllowed(manifest, state: m.moduleState(manifest.id), last: m.bridgeSyncAt[manifest.id]) else {
                        replyHandler(false, nil); return
                    }
                    m.bridgeSyncAt[manifest.id] = Date()
                    m.syncModule(manifest); replyHandler(true, nil)
                case .reject(let why):
                    if why == "порожній текст" { replyHandler(false, nil) } else { replyHandler(nil, why) }
                case .trusted(let t):
                    m.agent.enqueue(.task(text: ModuleAgentAsk.task(module: manifest.name, text: t), project: manifest.sphere), from: .module(manifest.name))
                    replyHandler(true, nil)
                case .ask(let t):
                    let mf = manifest, name = manifest.name, sphere = manifest.sphere
                    let st = m.moduleState(mf.id)
                    m.moduleAgentAsk = ModuleAgentRequest(module: name, icon: mf.icon, imported: ModuleAgentAsk.isImported(mf, state: st),
                                                          canTrust: ModuleAgentAsk.canTrust(mf, state: st), text: t) { ok, trust in
                        if ok { m.agent.enqueue(.task(text: ModuleAgentAsk.task(module: name, text: t), project: sphere), from: .module(name)) }
                        if trust, let tr = ModuleAgentAsk.trust(mf, state: m.moduleState(mf.id)) { m.setModule(mf.id) { $0.agentTrust = tr } }
                        replyHandler(ok, nil)
                    }
                }
            case "openTab":
                m.openModule(manifest.id)
                replyHandler(true, nil)
            case "ai.ask":
                // MOD-11f: локальна модель для модуля — по одному від усіх модулів, тайм-аут, причина замість мовчання.
                let prompt = (body["prompt"] as? String) ?? ""
                let schema = body["schema"] as? [String: Any]
                let fail: (ModuleAI.Reason) -> Void = { replyHandler(["ok": false, "reason": $0.rawValue], nil) }
                if let r = ModuleAI.check(manifest, prompt: prompt, enabled: UserDefaults.standard.bool(forKey: LocalModel.enabledKey),
                                          status: LocalModel.status) { fail(r); return }
                if let schema, !ModuleAI.schemaSupported(schema) { fail(.denied); return }
                let kind = ModuleAI.statKind(manifest.id), root = lebase
                Task { @MainActor in
                    let r = await ModuleAIRunner.ask(prompt: prompt, schema: schema)
                    var stats = LocalModelStats.load(lebase: root)
                    switch r {
                    case .ok(let text, let json, let ms):
                        stats.timing(kind, ms: ms)
                        var out: [String: Any] = ["ok": true, "id": UUID().uuidString]
                        if let text { out["text"] = text }
                        if let json, let d = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed]) { out["data"] = d }
                        replyHandler(out, nil)
                        // SET-14d: у історію — лише що модуль питав модель, без запиту й відповіді (це дані модуля).
                        LocalModelLog.update(lebase: root) { $0.add(kind: kind, what: "підказка для модуля «\(manifest.name)»", ref: manifest.id, nil) }
                    case .failed(let reason):
                        if reason != .busy {
                            stats.record(kind, .failed)
                            LocalModelLog.update(lebase: root) { $0.add(kind: kind, what: "підказка для модуля «\(manifest.name)» не вдалась", ref: manifest.id, reason: reason.human, .failed) }
                        }
                        fail(reason)
                    }
                    LocalModelStats.save(stats, lebase: root)
                }
            case "ai.feedback":
                // MOD-11f: модуль каже, чи згодилась підказка — стата «підказки модуля: прийнято N з M».
                guard ModuleAI.wants(manifest), let o = LocalModelOutcome(rawValue: (body["outcome"] as? String) ?? ""), o != .failed else {
                    replyHandler(false, nil); return
                }
                var stats = LocalModelStats.load(lebase: lebase)
                stats.record(ModuleAI.statKind(manifest.id), o)
                LocalModelStats.save(stats, lebase: lebase)
                LocalModelLog.update(lebase: lebase) { $0.decideLatest(kind: ModuleAI.statKind(manifest.id), o) }
                replyHandler(true, nil)
            default:
                replyHandler(nil, "невідома дія \(op)")
            }
        }

        /// Посилання назовні з панелі — у браузер, а не в саму панель; на чужий модулю сайт — з підтвердженням (MOD-22).
        /// Решта переходів — за `ModuleNavPolicy`: головний фрейм лишається файлом модуля, чужі схеми скасовуються.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            let u = action.request.url
            switch ModuleNavPolicy.decide(scheme: u?.scheme, linkActivated: action.navigationType == .linkActivated,
                                          mainFrame: action.targetFrame?.isMainFrame != false) {
            case .allow: decisionHandler(.allow)
            case .cancel: decisionHandler(.cancel)
            case .link:
                decisionHandler(.cancel)
                guard let u else { return }
                switch ModuleLinkPolicy.decide(u, network: manifest.net) {
                case .open: NSWorkspace.shared.open(u)
                case .ask(let target):
                    // MOD-22: чип «від модуля», адреса з жовтими параметрами або розібраний лист; «Скасувати» типова.
                    let m = manifest   // аркуш може показатись пізніше («Відкрити вікно», ST-22b) — без захоплення self
                    ConfirmSheet.present(title: ModuleLinkPolicy.title(target)) {
                        ModuleLinkAskDialog(module: m.name, icon: m.icon, imported: ModuleAgentAsk.isImported(m, state: AppModel.shared.moduleState(m.id)),
                                            url: u, target: target, cancel: { ConfirmSheet.close() }) {
                            ConfirmSheet.close(); NSWorkspace.shared.open(u)
                        }
                    }
                case .block: break
                }
            }
        }
    }
}


/// `lebase-sf://speaker.wave.2?size=16&color=muted` → SF Symbol картинкою (PNG): у WebView модуля немає системних іконок,
/// а емодзі за кітом не використовуємо. `color` — токен теми (text, muted, accent, accent-text…) або hex «%23FF7A45».
final class SFSymbolScheme: NSObject, WKURLSchemeHandler {
    /// Тема сторінки (не аппки): знімки самоперевірки рендерять світлу тему в темній аппці.
    let theme: () -> String?
    init(theme: @escaping () -> String? = { nil }) { self.theme = theme }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url, let name = url.host, !name.isEmpty else { task.didFailWithError(URLError(.badURL)); return }
        let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let size = q.first { $0.name == "size" }?.value.flatMap(Double.init) ?? 16
        let colorName = q.first { $0.name == "color" }?.value ?? "text"
        let dark = theme().map { $0 == "dark" } ?? MainActor.assumeIsolated { NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
        let color = Self.color(colorName, dark: dark)
        let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .regular).applying(.init(paletteColors: [color]))
        guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: name)?.withSymbolConfiguration(cfg) else {
            task.didFailWithError(URLError(.fileDoesNotExist)); return
        }
        let scale: CGFloat = 2
        let px = NSSize(width: sym.size.width * scale, height: sym.size.height * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px.width), pixelsHigh: Int(px.height), bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else {
            task.didFailWithError(URLError(.cannotDecodeContentData)); return
        }
        rep.size = sym.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        sym.draw(in: NSRect(origin: .zero, size: sym.size))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = rep.representation(using: .png, properties: [:]) else { task.didFailWithError(URLError(.cannotDecodeContentData)); return }
        task.didReceive(URLResponse(url: url, mimeType: "image/png", expectedContentLength: png.count, textEncodingName: nil))
        task.didReceive(png)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    static func color(_ name: String, dark: Bool) -> NSColor {
        let tokens: [String: (UInt32, UInt32)] = [
            "text": (0xECEDEF, 0x16181D), "muted": (0xA3A8B3, 0x5E6470), "faint": (0x90959D, 0x676D77),
            "accent": (0xFF7A45, 0xFF7A45), "accent-text": (0xFF9C73, 0xBA481B), "green": (0x4ADE80, 0x117D39),
            "red": (0xF87171, 0xD32222), "yellow": (0xFBBF24, 0x946219), "blue": (0x7AA7FF, 0x2266DE),
        ]
        if let t = tokens[name] { return NSColor(hex: dark ? t.0 : t.1) }
        let hex = name.hasPrefix("#") ? String(name.dropFirst()) : name
        return UInt32(hex, radix: 16).map { NSColor(hex: $0) } ?? NSColor(hex: dark ? 0xECEDEF : 0x16181D)
    }
}


/// MOD-13 «Панель не відкрита: не вдалось закрити мережу» — сторінка без зовнішніх ресурсів, у стилі `lebase.css`.
enum ModuleNetFailPage {
    static let html = """
    <!doctype html><meta charset="utf-8"><body style="margin:0;padding:16px;font:13px -apple-system,Inter,sans-serif;background:transparent">
    <div style="display:flex;align-items:center;gap:10px;padding:9px 12px;border-radius:12px;background:rgba(248,113,113,.10);border:1px solid rgba(248,113,113,.35);color:var(--lb-text,#ECEDEF)">
    <span style="color:#F87171;font-size:11px">●</span><span style="flex:1">Панель не відкрита: не вдалось закрити мережу. Модуль без дозволу на мережу не відкриваємо, поки мережа панелі не закрита.</span>
    <button onclick="window.webkit.messageHandlers.lebase.postMessage({op:'retryNetwork'})" style="height:28px;padding:0 12px;border-radius:14px;border:1px solid rgba(127,127,127,.4);background:transparent;color:inherit;font:inherit;font-size:12px;cursor:pointer">Спробувати ще раз</button>
    </div></body>
    """
}
