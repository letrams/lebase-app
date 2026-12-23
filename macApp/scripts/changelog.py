#!/usr/bin/env python3
"""CHANGELOG.md → «Що нового» і опис релізу (docs/specs/versioning.md, розділ «Список змін»).

  changelog.py json <версія|Наступна> [out.json]   розділ версії як JSON (WhatsNew в аппці, release-<build>.json)
  changelog.py status <версія>                     next-empty | next | next-no-summary | released | missing  (для make release)
  changelog.py cut <версія> <yyyy-mm-dd>            ## Наступна → ## <версія> — <дата>, нова порожня ## Наступна

JSON: {version, released, summary, notes: [{icon, title, line}], fixed: [...], changed: [...],
       breaking: [{api, replacement}], try: {title, url} | null}. notes — до 4 перших пунктів «Нове» з назвою.
"""
import json, re, sys, os

PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'CHANGELOG.md')
NEXT = 'Наступна'
HEAD = re.compile(r'^## (.+?)(?: — (\d{4}-\d{2}-\d{2}))?\s*$')


def sections(text):
    """[(назва, дата, рядки)] у порядку файлу."""
    out, cur = [], None
    for line in text.splitlines():
        m = HEAD.match(line)
        if m:
            cur = (m.group(1).strip(), m.group(2), [])
            out.append(cur)
        elif cur:
            cur[2].append(line)
    return out


def find(text, name):
    for n, d, lines in sections(text):
        if n == name:
            return n, d, lines
    return None


def has_content(lines):
    return any(l.strip() and not l.strip().startswith('<!--') for l in lines)


def strip_comment(s):
    return re.sub(r'\s*<!--.*?-->', '', s).strip()


def parse(name, date, lines):
    summary, tryit, part = [], None, None
    parts = {'Нове': [], 'Виправлено': [], 'Змінено поведінку': [], 'API модулів': []}
    for raw in lines:
        t = re.search(r'<!--\s*try:\s*(.+?)\s*\|\s*(\S+)\s*-->', raw)
        if t:
            tryit = {'title': t.group(1), 'url': t.group(2)}
        if raw.startswith('### '):
            part = raw[4:].strip(); continue
        if part is None:
            s = strip_comment(raw)
            if s:
                summary.append(s)
            continue
        if raw.startswith('- ') and part in parts:
            parts[part].append(raw[2:])
    notes = []
    for item in parts['Нове']:
        icon = re.search(r'<!--\s*icon:\s*([\w.]+)\s*-->', item)
        m = re.match(r'\*\*(.+?)\*\*\s*—\s*(.+)$', strip_comment(item))
        if not m or len(notes) == 4:
            continue
        line = re.sub(r'\s*\((?:[A-Z]{2,5}-\d{2,3}[a-z]?(?:[–-][a-z])?(?:,\s*)?)+\)\s*$', '', m.group(2)).strip()
        notes.append({'icon': icon.group(1) if icon else 'sparkles', 'title': m.group(1), 'line': line})
    breaking = []
    for b in parts['API модулів']:
        m = re.match(r'`([^`]+)`\s*→\s*`([^`]+)`', b)
        if m:
            breaking.append({'api': m.group(1), 'replacement': m.group(2)}); continue
        m = re.match(r'`([^`]+)`\s*прибрано', b)
        if m:
            breaking.append({'api': m.group(1)})
    return {'version': name, 'released': date, 'summary': ' '.join(summary) or None, 'notes': notes,
            'fixed': [strip_comment(x) for x in parts['Виправлено']],
            'changed': [strip_comment(x) for x in parts['Змінено поведінку']],
            'breaking': breaking, 'try': tryit}


def main():
    text = open(PATH, encoding='utf-8').read()
    cmd = sys.argv[1] if len(sys.argv) > 1 else ''
    if cmd == 'json':
        s = find(text, sys.argv[2])
        if not s:
            sys.exit(f'у CHANGELOG немає розділу {sys.argv[2]}')
        data = json.dumps(parse(*s), ensure_ascii=False, indent=2) + '\n'
        if len(sys.argv) > 3:
            open(sys.argv[3], 'w', encoding='utf-8').write(data)
        else:
            sys.stdout.write(data)
    elif cmd == 'status':
        v = sys.argv[2]
        nxt = find(text, NEXT)
        if nxt and has_content(nxt[2]):
            # Без підсумку (перший абзац) картка версії в «Оновленнях» лишається голою — не випускати (17.11).
            print('released' if find(text, v) else ('next' if parse(*nxt)['summary'] else 'next-no-summary'))
        else:
            print('released' if find(text, v) else ('next-empty' if nxt else 'missing'))
    elif cmd == 'cut':
        v, d = sys.argv[2], sys.argv[3]
        if find(text, v):
            sys.exit(f'версія {v} уже є в CHANGELOG — make bump')
        nxt = find(text, NEXT)
        if not nxt or not has_content(nxt[2]):
            sys.exit('## Наступна порожня — нічого випускати')
        text = text.replace(f'## {NEXT}\n', f'## {NEXT}\n\n## {v} — {d}\n', 1)
        open(PATH, 'w', encoding='utf-8').write(text)
    else:
        sys.exit(__doc__)


if __name__ == '__main__':
    main()
