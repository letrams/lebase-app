import AppKit
import WebKit
import ZvodCore

/// Жива сторінка модуля: WKWebView + міст. Живе в `ModuleViewCache` довше за SwiftUI-представлення,
/// тож обробник повідомлень (`Bridge`) — тут, а не в координаторі SwiftUI.
@MainActor
final class ModuleWebEntry: NSObject {
    /// nil — сторінка поза кешем (превʼю, знімки, та сама зона вдруге на екрані): знищується разом з представленням.
    let key: ModuleViewKey?
    let signature: ModuleViewSignature
    let web: WKWebView
    let bridge: ModuleWebView.Bridge
    let lebase: URL
    /// `reads` + `writes`; порожньо — дані не стежимо (знімки з підставним станом).
    let patterns: [String]
    var stamp = ModuleDataStamp()
    var inUse = false
    /// Дані змінились, а сторінка не підписана на `change` — перевантажити при наступному показі.
    var needsReload = false
    /// Завантажити сторінку (з правилами мережі, якщо треба) — і для першого показу, і для перевантаження.
    var load: () -> Void = {}

    init(key: ModuleViewKey?, signature: ModuleViewSignature, web: WKWebView, bridge: ModuleWebView.Bridge, lebase: URL, patterns: [String]) {
        self.key = key; self.signature = signature; self.web = web; self.bridge = bridge; self.lebase = lebase; self.patterns = patterns
        super.init()
        if !patterns.isEmpty { stamp = ModuleDataStamp.scan(lebase: lebase, patterns: patterns) }
    }

    func destroy() {
        web.stopLoading()
        web.navigationDelegate = nil
        web.configuration.userContentController.removeAllScriptMessageHandlers()
        web.configuration.userContentController.removeAllUserScripts()
        web.removeFromSuperview()
        bridge.stop()
    }
}

/// Кеш живих сторінок модулів (`docs/specs/modules.md`, «Кеш панелей і блоків»): одна на (модуль, зона), до 8, LRU.
/// Перемикання вкладок перевішує той самий WKWebView, а не створює новий (40–80 мс, перший — ~330 мс).
@MainActor
final class ModuleViewCache {
    static let shared = ModuleViewCache()
    let capacity = 8

    private var entries: [ModuleViewKey: ModuleWebEntry] = [:]

    /// Перевірка без знімка екрана (`lebase://debug/panel-text`): видимий текст живих сторінок модуля — WKWebView у вікні,
    /// якого немає на екрані, у знімок вікна не потрапляє, а текст сторінки читається.
    func debugTexts(module id: String, done: @escaping ([String]) -> Void) {
        let webs = entries.values.filter { "\($0.key as Any)".contains(id) }.map(\.web)
        guard !webs.isEmpty else { done(["(живої сторінки модуля немає в кеші)"]); return }
        var out: [String] = []
        for w in webs {
            w.evaluateJavaScript("document.body ? document.body.innerText : '(немає body)'") { v, e in
                out.append((v as? String) ?? "помилка: \(String(describing: e))")
                if out.count == webs.count { done(out) }
            }
        }
    }
    private var order = LRUOrder<ModuleViewKey>()
    /// Усі живі сторінки, і поза кешем теж, — щоб розіслати їм зміну даних.
    private let live = NSHashTable<ModuleWebEntry>.weakObjects()
    private var pressure: DispatchSourceMemoryPressure?

    private init() {
        let src = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        src.setEventHandler { MainActor.assumeIsolated { ModuleViewCache.shared.purge() } }
        src.resume()
        pressure = src
    }

    /// Сторінка для показу. З кешу — якщо підпис той самий і її зараз ніде не видно; та сама зона вдруге на екрані —
    /// свіжа сторінка поза кешем (одна NSView не може бути у двох місцях).
    func acquire(key: ModuleViewKey?, signature: ModuleViewSignature, make: (ModuleViewKey?) -> ModuleWebEntry) -> (entry: ModuleWebEntry, cached: Bool) {
        guard let key else { return (fresh(nil, make), false) }
        if let e = entries[key] {
            if e.inUse { return (fresh(nil, make), false) }
            if e.signature == signature {
                e.inUse = true
                order.touch(key)
                refresh(e, onScreen: false)
                if e.needsReload { e.needsReload = false; e.load() }
                return (e, true)
            }
            drop(key)
        }
        let e = fresh(key, make)
        entries[key] = e
        order.touch(key)
        evict()
        return (e, false)
    }

    private func fresh(_ key: ModuleViewKey?, _ make: (ModuleViewKey?) -> ModuleWebEntry) -> ModuleWebEntry {
        let e = make(key)
        e.inUse = true
        live.add(e)
        return e
    }

    /// Представлення зникло: сторінка з кешу лишається жити схованою, решта — знищується.
    func release(_ e: ModuleWebEntry) {
        e.inUse = false
        e.web.removeFromSuperview()
        if let k = e.key, entries[k] === e { evict() } else { live.remove(e); e.destroy() }
    }

    private func drop(_ key: ModuleViewKey) {
        guard let e = entries.removeValue(forKey: key) else { return }
        order.remove(key)
        // На екрані — знищить `release`, коли представлення зникне.
        if !e.inUse { live.remove(e); e.destroy() }
    }

    private func evict() {
        let busy = Set(entries.filter { $0.value.inUse }.map(\.key))
        for k in order.evict(capacity: capacity, busy: busy) {
            if let e = entries.removeValue(forKey: k) { live.remove(e); e.destroy() }
        }
    }

    /// Тиск памʼяті — викинути всі сховані сторінки.
    func purge() {
        for (k, e) in entries where !e.inUse { drop(k) }
    }

    /// База перечитана (`AppModel.reload`): модулі вимкнені, видалені або з іншої бази — геть; живим — зміна даних.
    func baseReloaded(root: URL, enabled: Set<String>) {
        for (k, e) in entries where !enabled.contains(k.id) || e.lebase.standardizedFileURL != root.standardizedFileURL { drop(k) }
        dataMaybeChanged()
    }

    /// Модулі вимкнено / прибрано з конфігу без перечитування бази.
    func prune(enabled: Set<String>) {
        for k in entries.keys where !enabled.contains(k.id) { drop(k) }
    }

    /// Перевірити дані кожної живої сторінки (після перечитування бази, після запису модуля).
    func dataMaybeChanged() {
        for e in live.allObjects { refresh(e, onScreen: e.inUse) }
    }

    private func refresh(_ e: ModuleWebEntry, onScreen: Bool) {
        guard !e.patterns.isEmpty else { return }
        let now = ModuleDataStamp.scan(lebase: e.lebase, patterns: e.patterns)
        let changed = now.changed(since: e.stamp)
        e.stamp = now
        switch ModuleViewRefresh.decide(changed: changed, followsChanges: e.bridge.followsChanges, onScreen: onScreen) {
        case .none: break
        case .notify(let paths): e.bridge.pushChange(paths)
        case .reloadOnShow, .staleOnScreen: e.needsReload = true
        }
    }

    #if DEBUG
    var debugSummary: String { order.keys.map { "\($0)\(entries[$0]?.inUse == true ? "*" : "")" }.joined(separator: " ") }
    #endif
}

/// Контейнер, у який перевішується WKWebView з кешу: сама NSView представлення — нова щоразу, сторінка — та сама.
final class ModuleWebContainer: NSView {
    override var isFlipped: Bool { true }
}
