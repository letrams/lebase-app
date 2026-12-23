import Foundation
import JavaScriptCore

// lebase-script — помічник для скриптів синку модулів (docs/specs/module-scripts.md), лежить у Lebase.app/Contents/MacOS.
// JavaScriptCore без жодного доступу назовні: у скрипта є лише `lebase.*`, і кожен виклик іде в аппку JSON-рядком
// по stdout, а відповідь приходить по stdin. Файли, мережу, ключі й ліміти перевіряє та виконує аппка (`ModuleScriptHost`);
// цей процес нічого не читає з диска і нікуди не ходить. Завис чи впав — аппка його вбиває, запуск — ✗.
//
// stdin, перший рядок: {"script": "<тіло асинхронної функції>"}; далі {"id": 1, "ok": true, "value": …} / {"id": 1, "ok": false, "error": "…"}
// stdout: {"id": 1, "op": "fetch", "args": {…}} …, у кінці {"op": "done", "note": "…"} або {"op": "fail", "error": "…"}

setvbuf(stdout, nil, _IOLBF, 0)

func send(_ obj: [String: Any]) {
    guard let d = try? JSONSerialization.data(withJSONObject: obj, options: [.fragmentsAllowed]) else { return }
    FileHandle.standardOutput.write(d + Data("\n".utf8))
}

func parse(_ line: String) -> [String: Any]? {
    (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any]
}

guard let first = readLine(strippingNewline: true), let script = parse(first)?["script"] as? String else {
    send(["op": "fail", "error": "помічник не отримав скрипт"])
    exit(2)
}

let ctx = JSContext()!
var finished = false
var pending: [Int: (resolve: JSValue, reject: JSValue)] = [:]
var nextId = 1

let call: @convention(block) (String, String, JSValue, JSValue) -> Void = { op, argsJSON, resolve, reject in
    let id = nextId
    nextId += 1
    pending[id] = (resolve, reject)
    send(["id": id, "op": op, "args": parse(argsJSON) ?? [:]])
}
let done: @convention(block) (String) -> Void = { note in
    guard !finished else { return }
    finished = true
    send(["op": "done", "note": note])
}
let fail: @convention(block) (String) -> Void = { error in
    guard !finished else { return }
    finished = true
    send(["op": "fail", "error": error])
}
ctx.setObject(call, forKeyedSubscript: "__call" as NSString)
ctx.setObject(done, forKeyedSubscript: "__done" as NSString)
ctx.setObject(fail, forKeyedSubscript: "__fail" as NSString)
ctx.setObject(script, forKeyedSubscript: "__script" as NSString)
ctx.exceptionHandler = { _, e in fail(e?.toString() ?? "помилка скрипта") }

ctx.evaluateScript("""
(function () {
  const nativeCall = __call, nativeDone = __done, nativeFail = __fail, body = __script;
  delete globalThis.__call; delete globalThis.__done; delete globalThis.__fail; delete globalThis.__script;
  const call = (op, args) => new Promise((res, rej) =>
    nativeCall(op, JSON.stringify(args || {}), v => res(JSON.parse(v)), e => rej(new Error(e))));
  const text = x => typeof x === 'string' ? x : (() => { try { return JSON.stringify(x); } catch (_) { return String(x); } })();
  let settings = {};
  globalThis.lebase = Object.freeze({
    fetch: async (url, o) => {
      o = o || {};
      const r = await call('fetch', { url: String(url), method: o.method, headers: o.headers,
                                      body: o.body == null ? undefined : text(o.body) });
      return { ok: r.ok, status: r.status, headers: r.headers, text: async () => r.body, json: async () => JSON.parse(r.body) };
    },
    read: p => call('read', { path: String(p) }),
    list: p => call('list', { path: String(p == null ? '' : p) }),
    write: (p, t) => call('write', { path: String(p), text: String(t) }),
    secret: id => call('secret', { id: String(id) }),
    log: (...a) => { call('log', { text: a.map(text).join(' ') }).catch(() => {}); },
    now: () => new Date().toISOString(),
    get settings() { return settings; },
  });
  (async () => {
    try {
      settings = await call('settings');
      const AsyncFunction = (async function () {}).constructor;
      const r = await new AsyncFunction(body)();
      nativeDone(r && r.note != null ? String(r.note) : '');
    } catch (e) {
      nativeFail(String(e && e.message ? e.message : e));
    }
  })();
})();
""")

while !finished, let line = readLine(strippingNewline: true) {
    guard let msg = parse(line), let id = msg["id"] as? Int, let p = pending.removeValue(forKey: id) else { continue }
    if (msg["ok"] as? Bool) == true {
        let value = msg["value"] ?? NSNull()
        let json = (try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])).map { String(decoding: $0, as: UTF8.self) } ?? "null"
        p.resolve.call(withArguments: [json])
    } else {
        p.reject.call(withArguments: [(msg["error"] as? String) ?? "помилка"])
    }
}
exit(finished ? 0 : 1)
