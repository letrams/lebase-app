import Foundation

/// Модулі з коробки (MOD-30–32, 20.11): готові файли в аппці, ставляться без агента — перші модулі, які людина бачить,
/// тому вони мають бути зразком `modules-api.md` (стани, токени, мова, віджет 90–260 px). Агент лише пише тексти
/// синком модуля; цифри й списки панель рахує сама з файлів бази.
public struct BuiltinModule: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let icon: String
    public let about: String
    /// Шлях у папці модуля → вміст.
    public let files: [String: String]

    /// Встановити в `.lebase/modules/<id>/` (вже є — не перезаписує). Повертає папку модуля.
    @discardableResult
    public func install(lebase: URL) throws -> URL {
        let dir = lebase.appendingPathComponent(".lebase/modules/\(id)")
        guard !FileManager.default.fileExists(atPath: dir.appendingPathComponent("manifest.json").path) else { return dir }
        try write(dir)
        return dir
    }

    /// Версія з маніфесту в аппці.
    public var version: Int {
        (files["manifest.json"].flatMap { try? JSONDecoder().decode(ModuleManifest.self, from: Data($0.utf8)) })?.version ?? 1
    }

    /// Штамп «цю версію поставила аппка» — поруч з маніфестом; агент, змінюючи модуль, піднімає версію маніфесту,
    /// тож штамп і версія розходяться — і модуль більше не оновлюється сам.
    public static let stampFile = ".builtin"
    /// Версії, які вийшли в 0.8.0 без штампа: така версія маніфесту = людина модуль не змінювала.
    static let legacyShipped: [String: Int] = ["daily": 2, "week": 1, "meetings-prep": 1]

    /// Оновити встановлений модуль до версії аппки, якщо його не змінювали (20.11): маніфест, панель і віджет — нові,
    /// `settings.json`, `data/`, `brief.md` та інше людини лишаються. Повертає стару версію, якщо оновлено.
    public func upgradeIfPristine(lebase: URL) throws -> Int? {
        let dir = lebase.appendingPathComponent(".lebase/modules/\(id)")
        guard let d = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
              let m = try? JSONDecoder().decode(ModuleManifest.self, from: d), m.origin == "template", m.version < version else { return nil }
        let stamp = (try? String(contentsOf: dir.appendingPathComponent(Self.stampFile), encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        let pristine = stamp.map { $0 == m.version } ?? (Self.legacyShipped[id] == m.version)
        guard pristine else { return nil }
        try write(dir)
        return m.version
    }

    private func write(_ dir: URL) throws {
        let fm = FileManager.default
        for (path, text) in files {
            let u = dir.appendingPathComponent(path)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: u, atomically: true, encoding: .utf8)
        }
        try "\(version)\n".write(to: dir.appendingPathComponent(Self.stampFile), atomically: true, encoding: .utf8)
    }
}

public enum BuiltinModules {
    public static var all: [BuiltinModule] { [daily, week, meetings] }
    public static func of(_ id: String) -> BuiltinModule? { all.first { $0.id == id } }

    // MARK: MOD-31 «Тиждень»

    /// Що агент пише в чернетку — спільне для синку (пт) і «Зібрати зараз».
    static let weekDraft = """
    Чернетка підсумку тижня у week/<рік>-W<номер ISO-тижня з двома цифрами>.md (напр. week/2026-W47.md): перший рядок \
    «# Тиждень <дд.мм>–<дд.мм>», далі три розділи «## для себе», «## керівнику», «## клієнту»; у кожному чотири рядки — \
    «**Зроблено.** …», «**У процесі.** …», «**Ризик.** …», «**Далі.** …» (немає чого — «—»). Бери: закриті цього тижня \
    хвости (tasks.md, «## Закрито», дата на початку рядка), міти meetings/ цього тижня (рішення, action items), задачі Jira, \
    закриті цього тижня (projects/*/jira-dump*.json, поле resolved), відкриті хвости з дедлайном наступного тижня — для «Далі». \
    Налаштування модуля — .lebase/modules/week/settings.json: «керівнику» — лише сфери з поля spheres (порожньо — усі, крім \
    особистих), без особистого; «клієнту» — лише сфера з поля client, нічого з інших сфер (порожньо — розділ «## клієнту» з \
    рядком «—»); tone «коротко» — по одному реченню, «для звіту» — 2–3 речення з цифрами. Тільки факти з файлів, без вигадок. \
    Файл переписуй цілком, людина правила попередню чернетку — свою не затирай, якщо тиждень той самий і файлу менше 2 год. \
    Нічого не надсилай.
    """

    public static let week = BuiltinModule(id: "week", name: "Тиждень", icon: "calendar.badge.clock",
        about: "що зроблено і що далі",
        files: [
            "manifest.json": weekManifest,
            "panel.html": weekPanel,
            "widget.html": weekWidget,
        ])

    static var weekManifest: String {
        let prompt = "Збери чернетку за останній робочий тиждень: якщо сьогодні пт–нд — за поточний, якщо пн–чт — за минулий. " + weekDraft
        let obj: [String: Any] = [
            "id": "week", "name": "Тиждень", "version": 2, "apiVersion": 1, "icon": "calendar.badge.clock",
            "description": "Підсумок тижня по сферах — для себе, керівника чи клієнта; чернетка в пʼятницю.",
            "origin": "template",
            "intro": ["У пʼятницю о 16:00 — чернетка на «Сьогодні»", "«Для кого» — себе, керівник чи клієнт: різний текст", "⚙ — день, тон і сфери"],
            "placement": ["tab": true, "today": true],
            "reads": ["tasks.md", "meetings/**", "projects/*/jira-dump*.json", "week/**"],
            "writes": ["week/**"],
            "network": false,
            "panel": "panel.html", "widget": "widget.html",
            "sync": ["source": "files:tasks.md, meetings, projects", "every": "manual", "onError": "retry3", "prompt": prompt],
            "settings": [
                ["key": "day", "title": "Коли", "type": "choice", "options": ["пт 16:00", "пн 9:00"], "default": "пт 16:00",
                 "hint": "коли збирати чернетку і показувати блок на «Сьогодні»"],
                ["key": "audience", "title": "Для кого типово", "type": "choice", "options": ["для себе", "керівнику", "клієнту"], "default": "керівнику"],
                ["key": "spheres", "title": "Сфери для керівника", "type": "text", "default": "", "hint": "коди сфер через кому; порожньо — усі, крім особистих"],
                ["key": "client", "title": "Клієнт", "type": "text", "default": "", "hint": "сфера клієнта: у його текст не потрапляє нічого з інших сфер"],
                ["key": "tone", "title": "Тон", "type": "choice", "options": ["коротко", "для звіту"], "default": "коротко"],
            ],
        ]
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    /// Спільний JS: тижні ISO, цифри тижня з файлів, розбір чернетки.
    static let weekLib = #"""
    const AUD = ['для себе', 'керівнику', 'клієнту'];
    function monday(d) { const x = new Date(d); x.setHours(0, 0, 0, 0); x.setDate(x.getDate() - (x.getDay() + 6) % 7); return x; }
    function ymd(d) { return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0'); }
    function weekKey(mon) {
      const t = new Date(Date.UTC(mon.getFullYear(), mon.getMonth(), mon.getDate() + 3));
      const y = t.getUTCFullYear(), jan4 = new Date(Date.UTC(y, 0, 4));
      const w = 1 + Math.round(((t - jan4) / 86400000 - 3 + (jan4.getUTCDay() + 6) % 7) / 7);
      return y + '-W' + String(w).padStart(2, '0');
    }
    /** Останній робочий тиждень: пт–нд — поточний, пн–чт — минулий (як синк). */
    function targetMonday(now) { const m = monday(now); const d = (now.getDay() + 6) % 7; if (d < 4) m.setDate(m.getDate() - 7); return m; }
    const dm = new Intl.DateTimeFormat('uk-UA', { day: '2-digit', month: '2-digit' });
    function range(mon) { const s = new Date(mon); s.setDate(s.getDate() + 4); return dm.format(mon) + '–' + dm.format(s); }
    async function weekStats(mon) {
      const from = ymd(mon), e = new Date(mon); e.setDate(e.getDate() + 6); const to = ymd(e);
      const tasks = (await lebase.readFile('tasks.md')) || '';
      let closed = 0, ai = 0;
      for (const l of tasks.split('\n')) {
        const m = l.match(/^- \[x\] (\d{4}-\d{2}-\d{2})/);
        if (m && m[1] >= from && m[1] <= to) { closed++; if (/ — AI \d/.test(l)) ai++; }
      }
      let meetings = 0, decisions = 0;
      for (const f of await lebase.list('meetings')) {
        const d = f.slice(0, 10);
        if (!f.endsWith('.md') || d < from || d > to) continue;
        meetings++;
        const t = (await lebase.readFile('meetings/' + f)) || '';
        const sec = t.split(/\n## /).find(s => s.startsWith('Рішення'));
        if (sec) decisions += sec.split('\n').filter(x => /^\s*[-*] /.test(x)).length;
      }
      return { closed, ai, meetings, decisions };
    }
    function parseDraft(text) {
      const out = {}; let cur = null;
      for (const l of (text || '').split('\n')) {
        const h = l.match(/^## (.+)$/);
        if (h) { cur = h[1].trim(); out[cur] = []; continue; }
        if (cur) out[cur].push(l);
      }
      for (const k in out) out[k] = out[k].join('\n').trim();
      return out;
    }
    function replaceSection(text, name, body) {
      const lines = (text || '').split('\n'), out = []; let skip = false, done = false;
      for (const l of lines) {
        const h = l.match(/^## (.+)$/);
        if (h) { if (skip) skip = false; if (h[1].trim() === name) { out.push(l, body.trim(), ''); skip = true; done = true; continue; } }
        if (!skip) out.push(l);
      }
      if (!done) out.push('', '## ' + name, body.trim());
      return out.join('\n').replace(/\n{3,}/g, '\n\n').trim() + '\n';
    }
    function plain(md) { return (md || '').replace(/\*\*(.+?)\*\*/g, '$1').trim(); }
    function esc(s) { return String(s).replace(/[&<>]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;' }[c])); }
    function html(md) { return esc(md).replace(/\*\*(.+?)\*\*/g, '<b>$1</b>').replace(/\n/g, '<br>'); }
    """#

    static var weekPanel: String {
        #"""
        <!doctype html>
        <html lang="uk"><head><meta charset="utf-8">
        <style>
          .wk-draft { width: 100%; min-height: 150px; resize: vertical; box-sizing: border-box; font: inherit; font-size: var(--lb-fs); line-height: 20px;
            color: var(--lb-text); background: transparent; border: 1px solid var(--lb-line); border-radius: var(--lb-r-sm); padding: 10px 12px; }
          .wk-draft:focus { outline: none; border-color: var(--lb-accent); }
          .wk-stats { display: grid; grid-template-columns: repeat(3, 1fr); gap: var(--lb-gap); }
          .wk-past { display: flex; flex-wrap: wrap; gap: 6px; }
        </style></head>
        <body>
        <div class="lb-stack" style="padding: var(--lb-pad)">
          <div class="lb-hstack" style="justify-content: space-between; align-items: center">
            <div class="lb-stack" style="gap: 2px"><div class="lb-title" id="title">Тиждень</div><div class="lb-faint" id="sub"></div></div>
            <div class="lb-hstack"><button class="lb-btn primary" id="copy">Скопіювати</button></div>
          </div>
          <div class="lb-hstack" style="align-items: center; flex-wrap: wrap">
            <span class="lb-muted">Для кого:</span>
            <div class="lb-seg" id="aud"></div>
            <span class="lb-faint" style="margin-left: auto">інші сфери в цей текст не потрапляють</span>
          </div>
          <div class="wk-stats" id="stats"><div class="lb-skel" style="height: 64px"></div><div class="lb-skel" style="height: 64px"></div><div class="lb-skel" style="height: 64px"></div></div>
          <div class="lb-card" id="draftCard">
            <div class="lb-label" id="draftLabel">ЧЕРНЕТКА</div>
            <div id="draftBox"><div class="lb-skel" style="height: 120px"></div></div>
          </div>
          <div class="lb-hstack" style="align-items: center"><span class="lb-faint" id="note"></span></div>
          <div class="lb-stack" style="gap: 6px"><div class="lb-label">Минулі тижні</div><div class="wk-past" id="past"></div></div>
        </div>
        <script>
        \#(weekLib)
        const $ = id => document.getElementById(id);
        let mon = targetMonday(new Date()), key = weekKey(mon), aud = 'керівнику', text = null, saveT = null, settings = {};
        async function render() {
          settings = await lebase.settings();
          const client = (settings.client || '').trim();
          $('aud').innerHTML = AUD.map(a => `<button class="${a === aud ? 'on' : ''}" data-a="${a}">${a === 'клієнту' && client ? 'клієнту ' + esc(client) : a}</button>`).join('');
          for (const b of $('aud').querySelectorAll('button')) b.onclick = () => { aud = b.dataset.a; render(); };
          $('sub').textContent = range(mon) + (text ? ' · чернетка готова' : ' · чернетки ще немає');
          const s = await weekStats(mon);
          $('stats').innerHTML = [[s.closed, 'хвостів закрито'], [s.ai, 'з агентом'], [s.meetings, 'міти · ' + s.decisions + ' рішень']]
            .map(([n, l]) => `<div class="lb-card lb-stat"><b>${n}</b><span>${l}</span></div>`).join('');
          const sec = parseDraft(text)[aud];
          $('draftLabel').textContent = aud.toUpperCase() + ' · ЧЕРНЕТКА';
          if (text === null) {
            const st = await lebase.syncState();
            $('draftBox').innerHTML = st.running
              ? '<div class="lb-skel" style="height: 120px"></div><div class="lb-faint" style="margin-top: 8px">Збираю чернетку тижня: закриті хвости, міти, Jira…</div>'
              : `<div class="lb-empty"><b>Чернетки за ${range(mon)} ще немає</b>Зберу її сам у ${esc(settings.day || 'пт 16:00')} — або зараз.<div style="margin-top: 10px"><button class="lb-btn" id="now">Зібрати зараз</button></div></div>`;
            const b = $('now'); if (b) b.onclick = async () => { b.disabled = true; b.textContent = 'чекаю…'; await lebase.agent('[синк модуля week] чернетка тижня зараз'); render(); };
          } else {
            $('draftBox').innerHTML = `<textarea class="wk-draft" id="draft"></textarea>`;
            $('draft').value = sec || '';
            $('draft').oninput = () => { clearTimeout(saveT); saveT = setTimeout(save, 800); };
          }
          $('note').textContent = text === null ? '' : 'зібрав агент з: закриті хвости, Jira, міти тижня · текст правиться тут';
          const files = (await lebase.list('week')).filter(f => /^\d{4}-W\d{2}\.md$/.test(f)).sort().reverse();
          $('past').innerHTML = files.length ? files.map(f => `<button class="lb-chip${f === key + '.md' ? ' accent' : ''}" data-k="${f.slice(0, -3)}">${f.slice(0, -3)}</button>`).join('')
            : '<span class="lb-faint">ще немає</span>';
          for (const b of $('past').querySelectorAll('button')) b.onclick = () => openWeek(b.dataset.k);
        }
        function mondayOf(k) {
          const [y, w] = k.split('-W').map(Number); const jan4 = new Date(y, 0, 4); const m = monday(jan4); m.setDate(m.getDate() + (w - 1) * 7); return m;
        }
        async function openWeek(k) { key = k; mon = mondayOf(k); text = await lebase.readFile('week/' + key + '.md'); render(); }
        async function save() {
          const fresh = (await lebase.readFile('week/' + key + '.md')) || ('# Тиждень ' + range(mon) + '\n');
          text = replaceSection(fresh, aud, $('draft').value);
          await lebase.writeFile('week/' + key + '.md', text);
        }
        async function copy() {
          const sec = $('draft') ? $('draft').value : parseDraft(text)[aud];
          if (!sec) return;
          if (await lebase.copy('Тиждень ' + range(mon) + '\n' + plain(sec))) { $('note').textContent = 'Скопійовано · «Для: ' + aud + '» · ' + new Intl.DateTimeFormat('uk-UA', { hour: '2-digit', minute: '2-digit' }).format(new Date()); }
        }
        $('copy').onclick = copy;
        lebase.on('sync', s => { if (!s.running) openWeek(key); });
        lebase.on('change', () => openWeek(key));
        (async () => { settings = await lebase.settings(); aud = settings.audience || 'керівнику'; await openWeek(key); })();
        </script>
        </body></html>
        """#
    }

    static var weekWidget: String {
        #"""
        <!doctype html>
        <html lang="uk"><head><meta charset="utf-8"></head>
        <body>
        <div class="lb-stack" style="padding: 12px 16px; gap: 6px" id="root"><div class="lb-skel" style="height: 40px"></div></div>
        <script>
        \#(weekLib)
        /** Час збирати: «пт 16:00» — пт від 16:00 і вихідні; «пн 9:00» — пн від 9:00. */
        function due(now, day) {
          const d = (now.getDay() + 6) % 7, h = now.getHours();
          return day === 'пн 9:00' ? (d === 0 && h >= 9) : ((d === 4 && h >= 16) || d >= 5);
        }
        async function render() {
          const now = new Date(), s = await lebase.settings(), mon = targetMonday(now), key = weekKey(mon);
          const text = await lebase.readFile('week/' + key + '.md');
          const isDue = due(now, s.day || 'пт 16:00');
          const shown = isDue ? mon : monday(now);
          const n = await weekStats(shown);
          const sync = await lebase.syncState();
          // Пора, а чернетки немає — синк модуля сам (не частіше раз на 10 хв, обмежує аппка).
          if (isDue && text === null && !sync.running) lebase.agent('[синк модуля week] пора: чернетка тижня');
          const line = `${n.closed} закрито · ${n.ai} з агентом · ${n.meetings} міти`;
          const $root = document.getElementById('root');
          if (text && isDue) {
            $root.innerHTML = `<div class="lb-label">ТИЖДЕНЬ · ЧЕРНЕТКА ГОТОВА</div><div>${line}</div>
              <div class="lb-hstack"><button class="lb-btn primary" id="open">Переглянути</button><button class="lb-btn" id="copy">Скопіювати</button></div>`;
            document.getElementById('copy').onclick = async () => {
              const sec = parseDraft(text)[s.audience || 'керівнику'];
              if (sec && await lebase.copy('Тиждень ' + range(mon) + '\n' + plain(sec))) document.getElementById('copy').textContent = 'Скопійовано';
            };
          } else {
            $root.innerHTML = `<div class="lb-label">ТИЖДЕНЬ · ${range(shown)}</div><div>${line}</div>
              <div class="lb-faint">${sync.running ? 'збираю чернетку…' : 'чернетка — ' + esc(s.day || 'пт 16:00')}</div>
              <div class="lb-hstack"><button class="lb-btn" id="open">Відкрити</button></div>`;
          }
          document.getElementById('open').onclick = () => lebase.openTab();
        }
        lebase.on('sync', s => { if (!s.running) render(); });
        lebase.on('change', render);
        render();
        </script>
        </body></html>
        """#
    }
}

/// `lebase.calendar()` для модулів: події дня у простому JSON, без службових полів.
public enum ModuleCalendar {
    public static func json(_ f: CalendarFile?) -> [String: Any] {
        ["days": (f?.days ?? []).map { d -> [String: Any] in
            var o: [String: Any] = ["date": d.date, "events": d.events.map { e -> [String: Any] in
                ["time": e.time.map { $0 as Any } ?? NSNull(), "title": e.title, "sphere": e.project.map { $0 as Any } ?? NSNull(),
                 "people": e.people ?? [], "link": e.link.map { $0 as Any } ?? NSNull(), "about": e.about.map { $0 as Any } ?? NSNull()]
            }]
            if let n = d.note { o["note"] = n }
            return o
        }]
    }
}
