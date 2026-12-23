import Foundation

// MOD-30 «Дейлік» і MOD-32 «Зустрічі» — модулі з коробки (див. `BuiltinModules`). Обидва рахують усе з файлів бази
// і `lebase.calendar()` самі, без агента; агент — лише «Варто підняти» у «Зустрічах» (синк за кнопкою).

extension BuiltinModules {
    static func manifestText(_ obj: [String: Any]) -> String {
        let data = try! JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data, as: UTF8.self) + "\n"
    }

    /// Слова, за якими подія календаря — дейлік (налаштування модуля «Дейлік» `match` типово).
    public static let dailyWords = "daily, дейлік, стендап, standup, stand-up, дейлі"

    /// Чи є в календарі дейлік (для онбордингу: ставити «Дейлік» усім, у кого він є).
    public static func hasDaily(_ f: CalendarFile?) -> Bool {
        let words = dailyWords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        return (f?.days ?? []).flatMap(\.events).contains { e in e.time != nil && words.contains { e.title.lowercased().contains($0) } }
    }

    /// Чи є зустрічі, крім дейліка (онбординг: «Зустрічі» — тим, у кого вони є).
    public static func hasMeetings(_ f: CalendarFile?) -> Bool {
        let words = dailyWords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        return (f?.days ?? []).flatMap(\.events).contains { e in e.time != nil && !words.contains { e.title.lowercased().contains($0) } }
    }

    /// Типовий вибір на ONB-08: «Тиждень» — усім, «Дейлік» — якщо в календарі є дейлік, «Зустрічі» — якщо є інші зустрічі.
    public static func defaults(_ f: CalendarFile?) -> [String] {
        ["week"] + (hasDaily(f) ? ["daily"] : []) + (hasMeetings(f) ? ["meetings-prep"] : [])
    }

    /// Спільне для обох: дати, екранування, розбір tasks.md і мітів.
    static let dayLib = #"""
    function ymd(d) { return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0'); }
    function esc(s) { return String(s == null ? '' : s).replace(/[&<>"]/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c])); }
    const fmtDay = new Intl.DateTimeFormat('uk-UA', { weekday: 'short', day: '2-digit', month: '2-digit' });
    const fmtTime = new Intl.DateTimeFormat('uk-UA', { hour: '2-digit', minute: '2-digit' });
    function words(list) { return String(list || '').split(',').map(w => w.trim().toLowerCase()).filter(Boolean); }
    function at(day, hhmm) { const [h, m] = String(hhmm).split(':').map(Number); const d = new Date(day); d.setHours(h || 0, m || 0, 0, 0); return d; }
    /** Відкриті й закриті хвости з tasks.md: текст без джерела, дата закриття, сфера (назва секції). */
    function parseTasks(text) {
      const open = [], closed = []; let section = '';
      for (const l of String(text || '').split('\n')) {
        const h = l.match(/^## (.+)$/); if (h) { section = h[1].trim(); continue; }
        const c = l.match(/^- \[x\] (\d{4}-\d{2}-\d{2}) — (.+)$/);
        if (c) { closed.push({ date: c[1], text: clean(c[2]), raw: c[2] }); continue; }
        const o = l.match(/^- \[ \] (.+)$/);
        if (o && section !== 'Закрито') open.push({ text: clean(o[1]), raw: o[1], section });
      }
      return { open, closed };
    }
    /** «Текст (10.11, аппка) — коментар…» → «Текст». */
    function clean(s) { return String(s).replace(/<!--.*?-->/g, '').replace(/!\[[^\]]*\]\([^)]*\)/g, '').replace(/\s*\(\d{1,2}\.\d{1,2}[^)]*\).*$/, '').replace(/\s*\(галочка в аппці[^)]*\)/, '').trim(); }
    async function jiraIssues() {
      const out = []; let fetched = null, failed = null;
      for (const dir of await lebase.list('projects')) {
        for (const f of await lebase.list('projects/' + dir)) {
          if (!/^jira-dump.*\.json$/.test(f)) continue;
          try {
            const j = JSON.parse((await lebase.readFile('projects/' + dir + '/' + f)) || '{}');
            if (j.fetched_at && (!fetched || j.fetched_at < fetched)) fetched = j.fetched_at;
            if (j.failed_at && (!j.fetched_at || j.failed_at > j.fetched_at) && (!failed || j.failed_at > failed)) failed = j.failed_at;
            for (const i of j.issues || []) out.push(i);
          } catch (e) { /* битий знімок — пропустити */ }
        }
      }
      return { issues: out, fetched, failed };
    }
    """#

    // MARK: MOD-30 «Дейлік»

    public static let daily = BuiltinModule(id: "daily", name: "Дейлік", icon: "sun.horizon",
        about: "вчора, сьогодні, блокери",
        files: ["manifest.json": dailyManifest, "panel.html": dailyPanel, "widget.html": dailyWidget])

    static var dailyManifest: String {
        manifestText([
            "id": "daily", "name": "Дейлік", "version": 4, "apiVersion": 1, "icon": "sun.horizon", "origin": "template",
            "description": "Вчора / сьогодні / блокери з хвостів і Jira — текст на дейлік за хвилину.",
            "intro": ["За 15 хв до дейліка — блок на «Сьогодні»", "«Скопіювати текст» — у буфер, одразу в чат команди", "⚙ — свій час і що брати"],
            "placement": ["tab": true, "today": true, "commands": true, "menubar": true],
            "reads": ["tasks.md", "projects/*/jira-dump*.json", "daily/**"],
            "writes": ["daily/**"],
            // MOD-30: «треди агента» у «Звідки» — що агент робив учора / робить зараз (без змісту розмов).
            "agentState": true,
            "menubar": "daily/menubar.json",
            "commands": [["id": "copy", "title": "Скопіювати текст дейліка", "run": "quiet"]],
            "network": false, "panel": "panel.html", "widget": "widget.html",
            "settings": [
                ["key": "when", "title": "Коли дейлік", "type": "choice", "options": ["з календаря", "свій час"], "default": "з календаря", "section": "Час"],
                ["key": "match", "title": "Подія календаря", "type": "text", "default": dailyWords, "section": "Час",
                 "hint": "слова в назві події через кому"],
                ["key": "time", "title": "Свій час", "type": "time", "default": ["time": "10:00", "days": "weekdays"], "section": "Час",
                 "hint": "коли в календарі дейліка немає"],
                ["key": "tasks", "title": "Хвости", "type": "bool", "default": true, "section": "Звідки"],
                ["key": "jira", "title": "Jira", "type": "bool", "default": true, "section": "Звідки"],
                ["key": "calendar", "title": "Календар", "type": "bool", "default": true, "section": "Звідки",
                 "hint": "зустрічі дня — у «Сьогодні», крім самого дейліка"],
                ["key": "threads", "title": "Треди агента", "type": "bool", "default": true, "section": "Звідки",
                 "hint": "що агент зробив учора і робить зараз"],
                ["key": "assignee", "title": "Моє імʼя в Jira", "type": "text", "default": "", "section": "Звідки",
                 "hint": "щоб брати лише свої задачі; порожньо — усі зі знімка"],
                ["key": "format", "title": "Формат", "type": "choice", "options": ["коротко", "детально"], "default": "коротко", "section": "Текст"],
                ["key": "where", "title": "Куди надсилати", "type": "text", "default": "", "section": "Текст",
                 "hint": "напр. Slack #standup; порожньо — лише «Скопіювати»"],
            ],
        ])
    }

    static let dailyLib = #"""
    /** Попередній робочий день (пн → пт). */
    function prevWorkday(d) { const x = new Date(d); x.setHours(0, 0, 0, 0); do { x.setDate(x.getDate() - 1); } while (x.getDay() === 0 || x.getDay() === 6); return x; }
    /** Коли дейлік у день `day`: {time, title, from: 'calendar'|'own'} або null. */
    async function dailyEvent(day, s) {
      const cal = await lebase.calendar(), iso = ymd(day), ws = words(s.match);
      const d = (cal.days || []).find(x => x.date === iso);
      const e = d && d.events.find(e => e.time && ws.some(w => e.title.toLowerCase().includes(w)));
      if (e) return { time: e.time, title: e.title, from: 'calendar' };
      // Тип `time`: {time: "10:00", days: "weekdays" | "daily"} (старий запис — рядок «10:00»).
      const own = typeof s.time === 'object' && s.time ? s.time : { time: s.time || '10:00', days: 'weekdays' };
      const weekend = day.getDay() === 0 || day.getDay() === 6;
      if (s.when === 'свій час' && (own.days === 'daily' || !weekend)) return { time: own.time || '10:00', title: 'дейлік', from: 'own' };
      return null;
    }
    const BLOCK = /чекаю|блок|blocked|waiting|не відповід|жду/i;
    /** Пункти трьох колонок: [{col, text, src}]. */
    async function collect(day, s, week) {
      const items = [], iso = ymd(day), prev = ymd(prevWorkday(day));
      const weekAgo = new Date(day); weekAgo.setDate(weekAgo.getDate() - 7);
      const dd = String(day.getDate()).padStart(2, '0') + '.' + String(day.getMonth() + 1).padStart(2, '0');
      let jiraNote = null;
      if (s.tasks !== false) {
        const t = parseTasks(await lebase.readFile('tasks.md'));
        // «Взяти з Хвостів за тиждень» (MOD-30, порожній стан): закриті за 7 днів, а не лише вчора.
        for (const c of t.closed) if (c.date === prev || (week && c.date >= ymd(weekAgo) && c.date < iso)) items.push({ col: 'y', text: c.text, src: c.date === prev ? 'хвіст' : 'хвіст · ' + c.date.slice(8, 10) + '.' + c.date.slice(5, 7) });
        for (const o of t.open) {
          if (o.section.startsWith('AI ') || /не моє/.test(o.section)) continue;
          if (BLOCK.test(o.raw)) items.push({ col: 'b', text: o.text, src: 'хвіст' });
          else if (/сьогодні/i.test(o.raw) || o.raw.includes(dd)) items.push({ col: 't', text: o.text, src: 'хвіст' });
        }
      }
      if (s.jira !== false) {
        const j = await jiraIssues(), me = String(s.assignee || '').trim().toLowerCase();
        const mine = j.issues.filter(i => !me || String(i.assignee || '').toLowerCase().includes(me));
        for (const i of mine) {
          const label = 'Jira ' + i.key;
          if (i.resolved && i.resolved.slice(0, 10) === prev) items.push({ col: 'y', text: i.summary, src: label });
          else if (i.status_cat === 'In Progress') items.push({ col: /block/i.test(i.status) ? 'b' : 't', text: i.summary, src: label });
        }
        const dm = iso => iso.slice(8, 10) + '.' + iso.slice(5, 7) + ' ' + iso.slice(11, 16);
        // MOD-30 «Jira не відповіла»: остання спроба знімка впала — задачі з попереднього знімка.
        if (j.failed) jiraNote = 'Jira не відповіла о ' + j.failed.slice(11, 16) + (j.fetched ? ' — задачі зі знімка ' + dm(j.fetched) : ' — задач з Jira немає');
        else if (j.issues.length && j.fetched && (Date.now() - new Date(j.fetched)) > 36 * 3600 * 1000) jiraNote = 'Jira давно не оновлювалась — задачі можуть бути неповні';
      }
      if (s.calendar !== false) {
        const cal = await lebase.calendar(), d = (cal.days || []).find(x => x.date === iso), ws = words(s.match);
        for (const e of (d && d.events) || []) {
          if (!e.title || ws.some(w => e.title.toLowerCase().includes(w))) continue;   // сам дейлік — не пункт
          items.push({ col: 't', text: e.title + (e.time ? ' ' + e.time : ''), src: 'календар' });
        }
      }
      if (s.threads !== false) {
        try {
          for (const r of await lebase.agentState()) {
            const on = String(r.startedAt || '').slice(0, 10);
            if (r.state === 'done' && on === prev) items.push({ col: 'y', text: r.title, src: 'агент' });
            else if (r.state === 'working' || r.state === 'queued') items.push({ col: 't', text: r.title, src: 'агент' });
            else if (r.state === 'asks') items.push({ col: 'b', text: r.title + ' — агент чекає відповіді', src: 'агент' });
          }
        } catch (e) { /* права немає (старий модуль) — без тредів */ }
      }
      const seen = new Set();
      return { items: items.filter(i => { const k = i.col + i.text.toLowerCase(); if (seen.has(k)) return false; seen.add(k); return true; }).slice(0, 24), jiraNote };
    }
    /** Рядок menu bar (MOD-30 «Де видно»): час сьогоднішнього дейліка; пишемо лише коли змінився. */
    async function writeMenubar(ev) {
      const want = JSON.stringify({ text: ev ? 'о ' + ev.time : '', state: 'ok' });
      if ((await lebase.readFile('daily/menubar.json')) !== want) await lebase.writeFile('daily/menubar.json', want);
    }
    const COLS = [['y', 'Вчора'], ['t', 'Сьогодні'], ['b', 'Блокери']];
    function compose(items, format) {
      const out = [];
      for (const [c, title] of COLS) {
        const list = items.filter(i => i.col === c && i.on !== false);
        if (format === 'детально') { out.push(title + ':'); out.push(...(list.length ? list.map(i => '• ' + i.text + (i.src.startsWith('Jira') ? ' (' + i.src.slice(5) + ')' : '')) : ['• —'])); }
        else out.push(title + ': ' + (list.length ? list.map(i => i.text).join('; ') : '—'));
      }
      return out.join('\n');
    }
    """#

    static var dailyPanel: String {
        #"""
        <!doctype html>
        <html lang="uk"><head><meta charset="utf-8">
        <style>
          .dl-cols { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: var(--lb-gap); }
          .dl-item { display: flex; gap: 8px; align-items: flex-start; padding: 6px 0; border-top: 1px solid var(--lb-line); }
          .dl-item:first-of-type { border-top: 0; }
          .dl-item input { margin-top: 3px; accent-color: var(--lb-accent); }
          .dl-item.off span.t { color: var(--lb-faint); text-decoration: line-through; }
          .dl-src { font-size: var(--lb-fs-sm); color: var(--lb-muted); }
          .dl-text { width: 100%; min-height: 110px; resize: vertical; box-sizing: border-box; font: inherit; font-size: var(--lb-fs); line-height: 20px;
            color: var(--lb-text); background: transparent; border: 1px solid var(--lb-line); border-radius: var(--lb-r-sm); padding: 10px 12px; }
          .dl-text:focus { outline: none; border-color: var(--lb-accent); }
          .dl-add { width: 100%; box-sizing: border-box; margin-top: 6px; }
        </style></head>
        <body>
        <div class="lb-stack" style="padding: var(--lb-pad)">
          <div class="lb-hstack" style="justify-content: space-between; align-items: center; flex-wrap: wrap">
            <div class="lb-hstack" style="align-items: center">
              <button class="lb-btn" id="prev" aria-label="Попередній день"><img class="lb-icon" src="lebase-sf://chevron.left?size=12&color=muted" alt=""></button>
              <div class="lb-stack" style="gap: 2px"><div class="lb-title" id="title">Дейлік</div><div class="lb-faint" id="sub"></div></div>
              <button class="lb-btn" id="next" aria-label="Наступний день"><img class="lb-icon" src="lebase-sf://chevron.right?size=12&color=muted" alt=""></button>
            </div>
            <div class="lb-hstack"><button class="lb-btn" id="rebuild">Перезібрати</button></div>
          </div>
          <div id="body"><div class="lb-skel" style="height: 160px"></div></div>
        </div>
        <script>
        \#(dayLib)
        \#(dailyLib)
        const $ = id => document.getElementById(id);
        let day = new Date(); day.setHours(0, 0, 0, 0);
        let items = [], text = null, force = false, week = false, s = {};
        async function load(rebuild) {
          s = await lebase.settings();
          const ev = await dailyEvent(day, s);
          const isToday = ymd(day) === ymd(new Date());
          if (isToday) writeMenubar(ev);
          $('title').textContent = 'Дейлік · ' + fmtDay.format(day);
          $('sub').textContent = ev ? 'о ' + ev.time + (ev.from === 'calendar' ? ' · з календаря «' + ev.title + '»' : ' · свій час') : 'дейліка в цей день немає';
          if (!ev && !force) {
            $('body').innerHTML = `<div class="lb-empty"><b>${isToday ? 'Сьогодні дейліка немає' : 'У цей день дейліка немає'}</b>У календарі не знайшов події «${esc(words(s.match)[0] || 'daily')}». Час — у налаштуваннях модуля.<div style="margin-top: 10px"><button class="lb-btn" id="anyway">Зібрати все одно</button></div></div>`;
            $('anyway').onclick = () => { force = true; load(true); };
            return;
          }
          const saved = await lebase.readFile('daily/' + ymd(day) + '.md');
          const c = await collect(day, s, week);
          if (rebuild || !items.length || items.day !== ymd(day)) { items = c.items; items.day = ymd(day); text = null; }
          if (text === null) text = (!rebuild && saved) ? saved.replace(/^# .*\n+/, '').trim() : compose(items, s.format);
          render(c.jiraNote);
        }
        function render(jiraNote) {
          const any = items.length > 0;
          const col = (c, title) => {
            const list = items.map((it, n) => ({ it, n })).filter(x => x.it.col === c);
            return `<div class="lb-card"><div class="lb-label">${title.toUpperCase()}</div>
              ${list.length ? list.map(({ it, n }) => `<label class="dl-item${it.on === false ? ' off' : ''}"><input type="checkbox" data-n="${n}" ${it.on === false ? '' : 'checked'} title="брати в текст"><span><span class="t">${esc(it.text)}</span><br><span class="dl-src">${esc(it.src)}</span></span></label>`).join('')
                : '<div class="lb-faint" style="padding: 6px 0">нічого не знайшов</div>'}
              <input class="lb-field dl-add" data-c="${c}" placeholder="+ додати своє"></div>`;
          };
          const where = String(s.where || '').trim();
          $('body').innerHTML = `
            ${any ? '' : '<div class="lb-empty" style="margin-bottom: var(--lb-gap)"><b>Поки нічого не знайшов</b>Закриті вчора хвости, задачі Jira в роботі і «чекаю» в хвостах зʼявляться тут самі. Додай своє в колонки.' + (week ? '' : '<div style="margin-top: 10px"><button class="lb-btn" id="week">Взяти з Хвостів за тиждень</button></div>') + '</div>'}
            <div class="dl-cols">${COLS.map(([c, t]) => col(c, t)).join('')}</div>
            <div class="lb-card" style="margin-top: var(--lb-gap)"><div class="lb-label">ТЕКСТ · ЯК ПІДЕ</div><textarea class="dl-text" id="text"></textarea>
              <div class="lb-hstack" style="margin-top: 10px; align-items: center; flex-wrap: wrap">
                <button class="lb-btn primary" id="copy">Скопіювати</button>
                ${where ? `<button class="lb-btn" id="send">Надіслати в ${esc(where)}…</button>` : ''}
                <span class="lb-faint" id="note">${esc(jiraNote || '')}</span>
                ${jiraNote ? '<button class="lb-btn" id="retry">Повторити</button>' : ''}
              </div></div>`;
          $('text').value = text;
          $('text').oninput = () => { text = $('text').value; };
          for (const cb of document.querySelectorAll('input[type=checkbox]')) cb.onchange = () => { items[+cb.dataset.n].on = cb.checked; text = compose(items, s.format); render(jiraNote); };
          for (const f of document.querySelectorAll('.dl-add')) f.onkeydown = e => {
            if (e.key !== 'Enter' || !f.value.trim()) return;
            items.push({ col: f.dataset.c, text: f.value.trim(), src: 'своє' }); text = compose(items, s.format); render(jiraNote);
          };
          $('copy').onclick = copy;
          const w = $('week'); if (w) w.onclick = () => { week = true; load(true); };
          // «Повторити» — перечитати знімок Jira (аппка оновлює його за розкладом Борди).
          const r = $('retry'); if (r) r.onclick = () => load(true);
          const b = $('send'); if (b) b.onclick = async () => {
            b.disabled = true; b.textContent = 'чекаю…';
            const ok = await lebase.agent('Надішли в ' + where + ' дослівно цей текст дейліка, нічого не міняючи:\n\n' + text);
            b.textContent = ok ? 'Поставлено агенту' : 'Надіслати в ' + where + '…'; b.disabled = ok;
          };
        }
        async function copy() {
          if (!text || !(await lebase.copy(text))) return;
          await lebase.writeFile('daily/' + ymd(day) + '.md', '# Дейлік ' + ymd(day) + '\n\n' + text + '\n');
          const n = $('note'); if (n) n.textContent = 'Скопійовано · ' + fmtTime.format(new Date());
        }
        $('prev').onclick = () => { day.setDate(day.getDate() - 1); force = false; load(true); };
        $('next').onclick = () => { day.setDate(day.getDate() + 1); force = false; load(true); };
        $('rebuild').onclick = () => load(true);
        // ⌘K «Скопіювати текст дейліка» — тихо, без вкладки (MOD-30 «Де видно»).
        window.onLebaseCommand = async id => {
          if (id !== 'copy') return '';
          const today = new Date(); today.setHours(0, 0, 0, 0);
          const st = await lebase.settings(), saved = await lebase.readFile('daily/' + ymd(today) + '.md');
          const t = saved ? saved.replace(/^# .*\n+/, '').trim() : compose((await collect(today, st)).items, st.format);
          return (await lebase.copy(t)) ? 'текст дейліка скопійовано' : 'не вдалось скопіювати';
        };
        load(false);
        </script>
        </body></html>
        """#
    }

    static var dailyWidget: String {
        #"""
        <!doctype html>
        <html lang="uk"><head><meta charset="utf-8"></head>
        <body>
        <div class="lb-stack" style="padding: 12px 16px; gap: 6px" id="root"><div class="lb-skel" style="height: 40px"></div></div>
        <script>
        \#(dayLib)
        \#(dailyLib)
        async function render() {
          const now = new Date(), day = new Date(now); day.setHours(0, 0, 0, 0);
          const s = await lebase.settings(), ev = await dailyEvent(day, s), root = document.getElementById('root');
          writeMenubar(ev);
          if (!ev) {
            lebase.hide(false);
            root.innerHTML = '<div class="lb-label">ДЕЙЛІК</div><div class="lb-muted">Сьогодні дейліка немає</div>';
            return;
          }
          const start = at(day, ev.time), min = Math.round((start - now) / 60000);
          // Блок живе за 15 хв до дейліка і до кінця (+30 хв); решту часу блоку на «Сьогодні» немає (MOD-30, `lebase.hide`).
          if (min > 15 || min < -30) {
            lebase.hide(true);
            root.innerHTML = '';
            return;
          } else {
            lebase.hide(false);
            const c = await collect(day, s), n = col => c.items.filter(i => i.col === col).length;
            root.innerHTML = `<div class="lb-label">ДЕЙЛІК · ${min > 0 ? 'ЧЕРЕЗ ' + min + ' ХВ' : 'ЗАРАЗ'}</div>
              <div>вчора ${n('y')} · сьогодні ${n('t')} · блокерів ${n('b')}</div>
              <div class="lb-hstack"><button class="lb-btn primary" id="copy">Скопіювати текст</button><button class="lb-btn" id="open">Переглянути</button></div>`;
            document.getElementById('copy').onclick = async () => {
              const saved = await lebase.readFile('daily/' + ymd(day) + '.md');
              const text = saved ? saved.replace(/^# .*\n+/, '').trim() : compose(c.items, s.format);
              if (await lebase.copy(text)) document.getElementById('copy').textContent = 'Скопійовано';
            };
          }
          document.getElementById('open').onclick = () => lebase.openTab();
        }
        lebase.on('change', render);
        render();
        setInterval(render, 60000);
        </script>
        </body></html>
        """#
    }

    // MARK: MOD-32 «Зустрічі»

    public static let meetings = BuiltinModule(id: "meetings-prep", name: "Зустрічі", icon: "person.2",
        about: "контекст перед мітом",
        files: ["manifest.json": meetingsManifest, "panel.html": meetingsPanel, "widget.html": meetingsWidget])

    static var meetingsManifest: String {
        manifestText([
            "id": "meetings-prep", "name": "Зустрічі", "version": 4, "apiVersion": 1, "icon": "person.2", "origin": "template",
            "description": "Перед кожною зустріччю: що обіцяли минулого разу, відкриті хвости з цими людьми, що варто підняти.",
            "intro": ["Найближча зустріч — першою, з календаря", "⚙ — за скільки нагадати і які зустрічі не готувати"],
            "placement": ["tab": true, "today": true],
            "reads": ["tasks.md", "meetings/**", "prep/**"],
            "writes": ["prep/**"],
            "network": false, "panel": "panel.html", "widget": "widget.html",
            "sync": ["source": "files:tasks.md, meetings", "every": "manual", "onError": "retry3-silent",
                     "prompt": "Для сьогоднішніх зустрічей (Календар у «Сьогодні», запит у тексті синку) запиши prep/<YYYY-MM-DD>.md: на кожну зустріч розділ «## <ГГ:ХХ> <назва>» і до 3 булетів «- …» — що варто підняти: невиконані обіцянки з минулих мітів meetings/ з цими людьми чи на цю тему, відкриті хвости з tasks.md про них, питання, що висять. Лише факти з бази, коротко, без вигадок; нічого не надсилай. Приватне не чіпай."],
            "settings": [
                ["key": "lead", "title": "Нагадати за", "type": "choice", "options": ["5 хв", "10 хв", "15 хв"], "default": "10 хв"],
                ["key": "notify", "title": "Сповіщення перед зустріччю", "type": "bool", "default": true],
                ["key": "skip", "title": "Не готувати", "type": "text", "default": dailyWords + ", обід, lunch, focus, фокус",
                 "hint": "слова в назві події через кому — дейлік, обід, фокус-час"],
            ],
        ])
    }

    static let meetingsLib = #"""
    const STOP = new Set(['зустріч', 'зустріча', 'meeting', 'call', 'sync', 'синк', 'дзвінок', 'with', 'about', 'week', 'weekly', 'review', 'plan', 'щотижнева']);
    /** Значущі слова назви: імена, теми (від 4 літер, без службових). */
    function keys(title) { return String(title).toLowerCase().split(/[^\p{L}\p{N}]+/u).filter(w => w.length >= 4 && !STOP.has(w)); }
    /** Події дня без тих, що в «Не готувати». */
    async function todayMeetings(day, s) {
      const cal = await lebase.calendar(), d = (cal.days || []).find(x => x.date === ymd(day)), skip = words(s.skip);
      if (!cal.days || !cal.days.length) return null;
      return (d ? d.events : []).filter(e => e.time).map(e => ({ ...e, skipped: skip.some(w => e.title.toLowerCase().includes(w)) }));
    }
    /** Минулий міт: найсвіжіший файл meetings/, де в назві файлу, people чи заголовку є слово з назви події. */
    async function lastMeeting(ev) {
      const pk = (ev.people || []).map(personKey).filter(k => k.length >= 3);
      const ks = keys(ev.title).concat(pk, pk.map(tr).filter((t, i) => t !== pk[i])); if (!ks.length) return null;
      const files = (await lebase.list('meetings')).filter(f => f.endsWith('.md') && f.slice(0, 10) < ymd(new Date())).sort().reverse();
      for (const f of files.slice(0, 120)) {
        const t = (await lebase.readFile('meetings/' + f)) || '';
        const head = (f + '\n' + t.split('\n').slice(0, 12).join('\n')).toLowerCase();
        if (!ks.some(k => head.includes(k))) continue;
        const people = ((t.match(/^people:\s*(.+)$/m) || [])[1] || '').replace(/[\[\]"]/g, '').split(',').map(x => x.trim()).filter(Boolean);
        const ai = (t.split(/\n## /).find(x => x.startsWith('Action items')) || '').split('\n').filter(l => /^\s*- \[ \]/.test(l)).map(l => l.replace(/^\s*- \[ \]\s*/, ''));
        return { file: f, date: f.slice(0, 10), title: ((t.match(/^# (.+)$/m) || [])[1] || f.slice(11, -3)), people, promises: ai };
      }
      return null;
    }
    // У мітах люди — слагами транслітом (people: [ihor-bondar]), тому шукаємо й «ihor» (КМУ-2010, як `Slug`).
    const TR = {а:'a',б:'b',в:'v',г:'h',ґ:'g',д:'d',е:'e',є:'ie',ж:'zh',з:'z',и:'y',і:'i',ї:'i',й:'i',к:'k',л:'l',м:'m',н:'n',о:'o',п:'p',р:'r',с:'s',т:'t',у:'u',ф:'f',х:'kh',ц:'ts',ч:'ch',ш:'sh',щ:'shch',ь:'',ю:'iu',я:'ia','’':'',"'":''};
    const tr = s => s.split('').map(c => TR[c] !== undefined ? TR[c] : c).join('');
    /** Ключ людини для пошуку в тексті: імʼя (перше слово) або частина пошти до «@» і «.». */
    function personKey(p) { const s = String(p).toLowerCase().trim(); return (s.includes('@') ? s.split('@')[0].split(/[._-]/)[0] : s.split(/\s+/)[0]); }
    /** «Хто» (MOD-32): учасники з календаря і останній міт з кожним — найсвіжіший файл meetings/, де людина в people чи заголовку. */
    async function lastContacts(people) {
      if (!people || !people.length) return [];
      const files = (await lebase.list('meetings')).filter(f => f.endsWith('.md') && f.slice(0, 10) < ymd(new Date())).sort().reverse().slice(0, 150);
      const heads = [];
      for (const f of files) heads.push({ f, head: (f + '\n' + ((await lebase.readFile('meetings/' + f)) || '').split('\n').slice(0, 12).join('\n')).toLowerCase() });
      return people.slice(0, 6).map(p => {
        const k = personKey(p), t = tr(k);
        const hit = k.length >= 3 ? heads.find(h => h.head.includes(k) || (t !== k && t.length >= 3 && h.head.includes(t))) : null;
        return { name: p.includes('@') ? p.split('@')[0] : p, last: hit ? hit.f.slice(8, 10) + '.' + hit.f.slice(5, 7) : null };
      });
    }
    /** Відкриті хвости, де згадано людей чи тему зустрічі. */
    function relatedTasks(open, ev, last) {
      const ks = keys(ev.title).concat((last ? last.people : []).concat(ev.people || []).map(personKey).filter(w => w.length >= 3));
      if (!ks.length) return [];
      return open.filter(o => !/не моє/.test(o.section) && ks.some(k => o.raw.toLowerCase().includes(k))).slice(0, 6);
    }
    /** «Варто підняти» з prep/<день>.md: розділ «## ГГ:ХХ назва». */
    function raises(prep, ev) {
      const sec = String(prep || '').split(/\n## /).find(x => x.startsWith(ev.time) || x.toLowerCase().includes(ev.title.toLowerCase()));
      return sec ? sec.split('\n').filter(l => /^\s*- /.test(l)).map(l => l.replace(/^\s*- /, '')) : null;
    }
    function agenda(ev, last, tasks, up) {
      const out = [ev.time + ' ' + ev.title];
      if (ev.link) out.push('Дзвінок: ' + ev.link);
      if (last && last.promises.length) { out.push('', 'Минулого разу (' + last.date.slice(8) + '.' + last.date.slice(5, 7) + '):'); out.push(...last.promises.map(p => '• ' + p)); }
      if (tasks.length) { out.push('', 'Відкрите:'); out.push(...tasks.map(t => '• ' + t.text)); }
      if (up && up.length) { out.push('', 'Варто підняти:'); out.push(...up.map(t => '• ' + t)); }
      return out.join('\n');
    }
    """#

    static var meetingsPanel: String {
        #"""
        <!doctype html>
        <html lang="uk"><head><meta charset="utf-8">
        <style>
          .mp-wrap { display: grid; grid-template-columns: minmax(180px, 240px) 1fr; gap: var(--lb-gap); align-items: start; }
          @media (max-width: 560px) { .mp-wrap { grid-template-columns: 1fr; } }
          .mp-ev { width: 100%; text-align: left; display: flex; gap: 10px; align-items: baseline; padding: 8px 10px; border-radius: var(--lb-r-sm);
            border: 1px solid transparent; background: transparent; color: var(--lb-text); font: inherit; cursor: pointer; }
          .mp-ev.on { border-color: var(--lb-accent); background: var(--lb-accent-soft); }
          .mp-ev.skip { color: var(--lb-faint); }
          .mp-ev .lb-mono { color: var(--lb-muted); }
          .mp-list { margin: 4px 0 0; padding-left: 18px; }
          .mp-list li { margin: 3px 0; }
        </style></head>
        <body>
        <div class="lb-stack" style="padding: var(--lb-pad)">
          <div class="lb-stack" style="gap: 2px"><div class="lb-title" id="title">Зустрічі</div><div class="lb-faint" id="sub"></div></div>
          <div id="body"><div class="lb-skel" style="height: 160px"></div></div>
        </div>
        <script>
        \#(dayLib)
        \#(meetingsLib)
        const $ = id => document.getElementById(id);
        const day = new Date(); day.setHours(0, 0, 0, 0);
        let evs = [], pick = null, s = {};
        async function load() {
          s = await lebase.settings();
          $('title').textContent = 'Зустрічі · ' + fmtDay.format(day);
          evs = await todayMeetings(day, s);
          if (evs === null) {
            $('sub').textContent = '';
            $('body').innerHTML = '<div class="lb-empty"><b>Календар не підключено</b>Зустрічі беру з Календаря macOS: Налаштування → Сфери і джерела → Календар.<div style="margin-top: 10px"><button class="lb-btn primary" id="allow">Дозволити</button></div></div>';
            // Після відповіді в діалозі macOS перевіряємо ще хвилину — подія `change` про календар не приходить.
            $('allow').onclick = async () => {
              await lebase.askCalendar();
              let n = 0;
              const t = setInterval(async () => { if (++n > 40 || (await todayMeetings(day, s)) !== null) { clearInterval(t); load(); } }, 1500);
            };
            return;
          }
          const real = evs.filter(e => !e.skipped);
          $('sub').textContent = real.length ? real.length + ' ' + (real.length === 1 ? 'зустріч' : real.length < 5 ? 'зустрічі' : 'зустрічей') + ' сьогодні' : '';
          if (!evs.length) { $('body').innerHTML = '<div class="lb-empty"><b>Сьогодні зустрічей немає</b>Коли в календарі зʼявиться подія, тут буде підготовка до неї.</div>'; return; }
          const now = fmtTime.format(new Date());
          if (!pick || !evs.some(e => e.time === pick.time && e.title === pick.title)) pick = real.find(e => e.time >= now) || real[0] || evs[0];
          $('body').innerHTML = `<div class="mp-wrap"><div class="lb-card" style="padding: 6px">${evs.map((e, n) =>
            `<button class="mp-ev${e === pick ? ' on' : ''}${e.skipped ? ' skip' : ''}" data-n="${n}"><span class="lb-mono">${esc(e.time)}</span><span>${esc(e.title)}</span></button>`).join('')}</div>
            <div id="card"><div class="lb-skel" style="height: 140px"></div></div></div>`;
          for (const b of document.querySelectorAll('.mp-ev')) b.onclick = () => { pick = evs[+b.dataset.n]; load(); };
          card(pick);
        }
        async function card(ev) {
          if (ev.skipped) {
            const daily = /daily|дейл|стендап|standup/i.test(ev.title);
            $('card').innerHTML = `<div class="lb-empty"><b>${daily ? 'Це дейлік' : 'Цю подію не готую'}</b>${daily ? 'Текст на дейлік — у модулі «Дейлік».' : 'Вона в «Не готувати» в налаштуваннях модуля.'}</div>`;
            return;
          }
          const t = parseTasks(await lebase.readFile('tasks.md'));
          const last = await lastMeeting(ev), tasks = relatedTasks(t.open, ev, last), who = await lastContacts(ev.people);
          const up = raises(await lebase.readFile('prep/' + ymd(day) + '.md'), ev);
          // 21.11: опис події і посилання на дзвінок з Календаря macOS (`about`, `link`).
          const aboutHtml = ev.about ? `<div class="lb-muted" style="margin-top: 4px">${esc(ev.about)}</div>` : '';
          const linkHtml = ev.link ? `<div class="lb-hstack" style="align-items: center; margin-top: 6px"><span class="lb-faint">Дзвінок</span>
              <span class="lb-mono" style="overflow: hidden; text-overflow: ellipsis; white-space: nowrap; max-width: 320px">${esc(ev.link.replace(/^https?:\/\//, ''))}</span>
              <button class="lb-btn" id="copylink">Скопіювати</button></div>` : '';
          const whoHtml = who.length ? `<div><div class="lb-label">ХТО</div><div class="lb-stack" style="gap: 3px; margin-top: 4px">${who.map(w =>
            `<div>${esc(w.name)} <span class="lb-faint">· ${w.last ? 'міт ' + esc(w.last) : 'вперше'}</span></div>`).join('')}</div></div>` : '';
          const sync = await lebase.syncState();
          const lastHtml = last
            ? `<div class="lb-muted">${esc(last.date.slice(8) + '.' + last.date.slice(5, 7))} · ${esc(last.title)}${last.people.length ? ' · ' + esc(last.people.join(', ')) : ''}</div>
               ${last.promises.length ? '<ul class="mp-list">' + last.promises.map(p => `<li>${esc(p)}</li>`).join('') + '</ul>' : '<div class="lb-faint">невиконаних обіцянок немає</div>'}`
            : '<div class="lb-faint">Раніше мітів з цими людьми чи на цю тему не знайшов — перша зустріч.</div>';
          const upHtml = up && up.length ? '<ul class="mp-list">' + up.map(p => `<li>${esc(p)}</li>`).join('') + '</ul>'
            : sync.running ? '<div class="lb-faint">агент готує…</div>'
            : '<div class="lb-hstack" style="align-items: center"><span class="lb-faint">агент ще не дивився</span><button class="lb-btn" id="ask">Попросити агента</button></div>';
          $('card').innerHTML = `<div class="lb-stack">
            <div class="lb-card"><div class="lb-label">${esc(ev.time)} · ${esc(ev.title)}</div>${aboutHtml}${linkHtml}
              <div class="lb-stack" style="gap: 14px; margin-top: 8px">
                ${whoHtml}
                <div><div class="lb-label">МИНУЛОГО РАЗУ</div>${lastHtml}</div>
                <div><div class="lb-label">ВІДКРИТІ ХВОСТИ</div>${tasks.length ? '<ul class="mp-list">' + tasks.map(x => `<li>${esc(x.text)} <span class="lb-faint">${esc(x.section)}</span></li>`).join('') + '</ul>' : '<div class="lb-faint">відкритого з ними нічого</div>'}</div>
                <div><div class="lb-label">ВАРТО ПІДНЯТИ</div>${upHtml}</div>
              </div></div>
            <div class="lb-hstack" style="flex-wrap: wrap; align-items: center">
              <button class="lb-btn primary" id="agenda">Скопіювати агенду</button>
              <button class="lb-btn" id="after">Після зустрічі — записати хвости</button>
              <span class="lb-faint" id="note"></span>
            </div></div>`;
          const cl = $('copylink'); if (cl) cl.onclick = async () => { if (await lebase.copy(ev.link)) cl.textContent = 'Скопійовано'; };
          $('agenda').onclick = async () => { if (await lebase.copy(agenda(ev, last, tasks, up))) $('note').textContent = 'Агенду скопійовано'; };
          $('after').onclick = async () => {
            const b = $('after'); b.disabled = true; b.textContent = 'чекаю…';
            const ok = await lebase.agent('Після зустрічі «' + ev.title + '» (' + ev.time + '): спитай мене, про що домовились, і додай мої хвости в tasks.md у потрібну сферу; міт — у meetings/, якщо його ще немає.');
            b.textContent = ok ? 'Поставлено агенту' : 'Після зустрічі — записати хвости'; b.disabled = ok;
          };
          const a = $('ask'); if (a) a.onclick = async () => {
            a.disabled = true; a.textContent = 'чекаю…';
            const list = evs.filter(e => !e.skipped).map(e => e.time + ' ' + e.title).join('; ');
            await lebase.agent('[синк модуля meetings-prep] зустрічі ' + ymd(day) + ': ' + list); card(ev);
          };
        }
        lebase.on('sync', st => { if (!st.running) load(); });
        lebase.on('change', load);
        load();
        </script>
        </body></html>
        """#
    }

    static var meetingsWidget: String {
        #"""
        <!doctype html>
        <html lang="uk"><head><meta charset="utf-8"></head>
        <body>
        <div class="lb-stack" style="padding: 12px 16px; gap: 6px" id="root"><div class="lb-skel" style="height: 40px"></div></div>
        <script>
        \#(dayLib)
        \#(meetingsLib)
        async function render() {
          const now = new Date(), day = new Date(now); day.setHours(0, 0, 0, 0);
          const s = await lebase.settings(), root = document.getElementById('root');
          const evs = await todayMeetings(day, s);
          if (evs === null) { root.innerHTML = '<div class="lb-label">НАСТУПНА ЗУСТРІЧ</div><div class="lb-muted">Календар не підключено</div>'; return; }
          const hhmm = fmtTime.format(now);
          const next = evs.find(e => !e.skipped && e.time >= hhmm) || evs.find(e => !e.skipped && at(day, e.time) > new Date(now - 10 * 60000));
          if (!next) { root.innerHTML = '<div class="lb-label">НАСТУПНА ЗУСТРІЧ</div><div class="lb-muted">Сьогодні зустрічей більше немає</div>'; return; }
          const min = Math.round((at(day, next.time) - now) / 60000), lead = parseInt(s.lead || '10', 10);
          const t = parseTasks(await lebase.readFile('tasks.md')), last = await lastMeeting(next), tasks = relatedTasks(t.open, next, last);
          const promises = last ? last.promises.length : 0;
          // Сповіщення і «біля камери» за `lead` хв робить аппка сама (`BuiltinReminders`), навіть без відкритого вікна.
          root.innerHTML = `<div class="lb-label">НАСТУПНА ЗУСТРІЧ · ${min > 0 ? 'ЧЕРЕЗ ' + (min >= 60 ? Math.floor(min / 60) + ' ГОД ' + (min % 60 ? min % 60 + ' ХВ' : '') : min + ' ХВ') : 'ЗАРАЗ'}</div>
            <div><span class="lb-mono">${esc(next.time)}</span> ${esc(next.title)}</div>
            <div class="lb-muted">${promises ? promises + ' обіцянок з минулого разу · ' : ''}${tasks.length ? tasks.length + ' відкритих хвостів' : 'відкритого нічого'}</div>
            <div class="lb-hstack"><button class="lb-btn${min <= lead ? ' primary' : ''}" id="open">Підготовка</button></div>`;
          document.getElementById('open').onclick = () => lebase.openTab();
        }
        lebase.on('change', render);
        render();
        setInterval(render, 60000);
        </script>
        </body></html>
        """#
    }
}
