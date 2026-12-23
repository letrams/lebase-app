import Foundation

/// MOD-07c (24.11): що саме змінилось у панелі модуля між «Було» і «Стане».
/// Обидві версії рендеряться (поза екраном), з кожної знімається відбиток — текстові блоки з шляхом у DOM (`collectJS`);
/// тут — порівняння відбитків у позначки «нове / змінено / прибрано», а `markJS` / `focusJS` накладають їх на видиму панель.
public enum ModuleDiff {
    /// Елемент з власним текстом (або картинка / поле): `path` — індекси серед дітей від body («0/2/1»), `text` — нормалізований.
    public struct Block: Codable, Equatable, Sendable {
        public let path: String
        public let text: String
        public init(path: String, text: String) { self.path = path; self.text = text }
    }

    public enum Kind: String, Codable, Sendable {
        case added, changed, removed
        public var label: String {
            switch self {
            case .added: return "нове"
            case .changed: return "змінено"
            case .removed: return "прибрано"
            }
        }
    }

    public struct Mark: Codable, Equatable, Sendable {
        public let path: String
        public let kind: Kind
        public init(path: String, kind: Kind) { self.path = path; self.kind = kind }
    }

    public struct Result: Equatable, Sendable {
        /// Позначки для «Стане» (нове, змінено) — у порядку документа.
        public var new: [Mark]
        /// Позначки для «Було» (прибрано).
        public var old: [Mark]
        public static let empty = Result(new: [], old: [])
    }

    /// Більше — уже не «що змінилось», а нова панель: позначаємо перші, решту не шукаємо очима.
    public static let maxMarks = 40

    /// MOD-07c: рядок картки агента («+ вимова і ▶ біля слова») → ділянка «Стане» з найбільшою спільністю слів
    /// (індекс у `marks`, той самий, що у `focusJS`); спільних слів немає — nil.
    public static func bestMark(for line: String, marks: [Mark], blocks: [Block]) -> Int? {
        let want = words(line).filter { $0.count >= 3 }   // «і», «на», «до» — не ознака
        guard !want.isEmpty else { return nil }
        let text = Dictionary(blocks.map { ($0.path, $0.text) }, uniquingKeysWith: { a, _ in a })
        var best: (i: Int, score: Int)?
        for (i, m) in marks.enumerated() {
            let score = words(text[m.path] ?? "").intersection(want).count
            if score > 0, score > (best?.score ?? 0) { best = (i, score) }
        }
        return best?.i
    }

    public static func compare(old: [Block], new: [Block]) -> Result {
        // 1. Той самий текст (будь-де — перестановка не зміна) — збіг.
        var pool: [String: [Int]] = [:]
        for (i, b) in old.enumerated() { pool[b.text, default: []].append(i) }
        var usedOld = Set<Int>()
        var unmatchedNew: [Int] = []
        for (j, b) in new.enumerated() {
            if var idx = pool[b.text], !idx.isEmpty { usedOld.insert(idx.removeFirst()); pool[b.text] = idx } else { unmatchedNew.append(j) }
        }
        // 2. Нетотожне, але схоже на нерозібране старе (≥ 60 % слів коротшого) — «змінено»; інакше «нове».
        var marksNew: [Mark] = []
        for j in unmatchedNew {
            let w = words(new[j].text)
            let best = old.indices.filter { !usedOld.contains($0) }
                .map { ($0, similarity(w, words(old[$0].text))) }
                .filter { $0.1 >= 0.6 }.max { $0.1 < $1.1 }
            if let (i, _) = best { usedOld.insert(i); marksNew.append(Mark(path: new[j].path, kind: .changed)) }
            else { marksNew.append(Mark(path: new[j].path, kind: .added)) }
        }
        // 3. Старе без пари — «прибрано».
        let marksOld = old.indices.filter { !usedOld.contains($0) }.map { Mark(path: old[$0].path, kind: .removed) }
        return Result(new: Array(collapse(marksNew).prefix(maxMarks)), old: Array(collapse(marksOld).prefix(maxMarks)))
    }

    static func words(_ s: String) -> Set<String> {
        Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    static func similarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        let small = min(a.count, b.count)
        guard small > 0 else { return 0 }
        return Double(a.intersection(b).count) / Double(small)
    }

    /// Предок уже позначений тим самим видом — дитина зайва (одна рамка на блок, а не на кожен рядок у ньому).
    static func collapse(_ marks: [Mark]) -> [Mark] {
        let byKind = Dictionary(grouping: marks, by: \.kind).mapValues { Set($0.map(\.path)) }
        return marks.filter { m in
            let same = byKind[m.kind] ?? []
            var p = m.path
            while let i = p.lastIndex(of: "/") {
                p = String(p[..<i])
                if same.contains(p) { return false }
            }
            return true
        }
    }

    /// Відбиток сторінки: `[{path, text}]` JSON-рядком.
    public static let collectJS = """
    (() => {
      const out = [];
      const norm = s => (s || '').replace(/\\s+/g, ' ').trim();
      const walk = (el, path) => {
        const kids = Array.from(el.children);
        kids.forEach((c, i) => {
          const tag = c.tagName.toLowerCase();
          if (tag === 'script' || tag === 'style' || tag === 'template' || c.closest('[data-lbd-ui]')) return;
          const p = path === '' ? String(i) : path + '/' + i;
          const r = c.getBoundingClientRect();
          const visible = r.width > 0 && r.height > 0 && getComputedStyle(c).visibility !== 'hidden';
          let own = '';
          for (const n of c.childNodes) if (n.nodeType === 3) own += n.textContent;
          own = norm(own);
          if (tag === 'img') own = 'img:' + (c.getAttribute('src') || '').split('/').pop();
          if (tag === 'input' || tag === 'textarea') own = tag + ':' + (c.getAttribute('placeholder') || c.value || '');
          if (visible && own) out.push({ path: p, text: own.slice(0, 200) });
          walk(c, p);
        });
      };
      if (document.body) walk(document.body, '');
      return JSON.stringify(out);
    })()
    """

    /// Накласти позначки (`marks` — JSON `[{path, kind}]`), «Стане» чи «Було»: рамка (outline — без зсуву розкладки) і мітка.
    /// Повторний виклик спершу прибирає попередні.
    public static func markJS(marksJSON: String) -> String {
        """
        (() => {
          const marks = \(marksJSON);
          document.querySelectorAll('[data-lbd]').forEach(e => { e.removeAttribute('data-lbd'); e.removeAttribute('data-lbd-i'); });
          if (!document.getElementById('__lbd_css')) {
            const st = document.createElement('style'); st.id = '__lbd_css';
            st.textContent = `
              [data-lbd] { outline-offset: 3px; border-radius: 6px; position: relative; }
              [data-lbd="added"] { outline: 2px solid var(--lb-accent, #FF7A45); background: color-mix(in srgb, var(--lb-accent, #FF7A45) 6%, transparent); }
              [data-lbd="changed"] { outline: 2px dashed var(--lb-blue, #7AA7FF); }
              [data-lbd="removed"] { outline: 2px dashed var(--lb-red, #F87171); text-decoration: line-through; }
              [data-lbd]::after { position: absolute; right: -6px; top: -12px; font: 700 10px/1.4 var(--lb-font, -apple-system);
                padding: 1px 5px; border-radius: 5px; pointer-events: none; z-index: 2147483000; }
              [data-lbd="added"]::after { content: 'нове'; background: var(--lb-accent, #FF7A45); color: var(--lb-on-accent, #1A0E08); }
              [data-lbd="changed"]::after { content: 'змінено'; background: var(--lb-blue, #7AA7FF); color: #0B1020; }
              [data-lbd="removed"]::after { content: 'прибрано'; background: var(--lb-red, #F87171); color: #1A0808; }
              [data-lbd].__lbd_flash { animation: __lbd_flash .9s ease-out 1; }
              @keyframes __lbd_flash { 0% { outline-width: 5px; } 100% { outline-width: 2px; } }
              @media (prefers-reduced-motion: reduce) { [data-lbd].__lbd_flash { animation: none; } }`;
            document.head.appendChild(st);
          }
          const find = path => {
            let el = document.body;
            for (const i of path.split('/')) { if (!el) return null; el = el.children[Number(i)]; }
            return el;
          };
          let n = 0;
          for (const m of marks) { const el = find(m.path); if (el) { el.setAttribute('data-lbd', m.kind); el.setAttribute('data-lbd-i', String(n++)); } }
          return n;
        })()
        """
    }

    /// Перескок до позначки `index` (0…): прокрутити до неї і блимнути раз.
    public static func focusJS(index: Int) -> String {
        """
        (() => {
          const el = document.querySelector('[data-lbd-i="\(index)"]');
          if (!el) return false;
          el.scrollIntoView({ block: 'center', behavior: matchMedia('(prefers-reduced-motion: reduce)').matches ? 'auto' : 'smooth' });
          el.classList.remove('__lbd_flash'); void el.offsetWidth; el.classList.add('__lbd_flash');
          return true;
        })()
        """
    }

    public static func parse(_ json: String) -> [Block] {
        (try? JSONDecoder().decode([Block].self, from: Data(json.utf8))) ?? []
    }

    public static func json(_ marks: [Mark]) -> String {
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        return (try? String(data: e.encode(marks), encoding: .utf8)) ?? "[]"
    }
}
