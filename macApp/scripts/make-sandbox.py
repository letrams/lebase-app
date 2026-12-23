#!/usr/bin/env python3
"""Пісочниця lebase для розробки Lebase: вигадана база в тому ж форматі, що й справжня.

    python3 -I scripts/make-sandbox.py [--path ~/Projects/lebase-sandbox] [--reset]

Дати рахуються від сьогодні (дедлайни, календар, міти виглядають живими). Поруч — bare-репо `<path>.remote.git`
як origin, тож автосинк і push працюють без мережі. Скіл /zvodka тут — заглушка: «збирає» з папки sources/,
а не зі Slack/Telegram/пошти. jira-dump.py — теж заглушка: лише оновлює fetched_at.

Пересоздати можна лише папку з маркером `.sandbox` — справжню базу скрипт не зітре.
"""
import argparse
import datetime as dt
import json
import os
import shutil
import subprocess
import sys

WEEKDAYS = ["пн", "вт", "ср", "чт", "пт", "сб", "нд"]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--path", default=os.path.expanduser("~/Projects/lebase-sandbox"))
    ap.add_argument("--reset", action="store_true", help="стерти й зібрати заново")
    a = ap.parse_args()
    root = os.path.abspath(os.path.expanduser(a.path))
    remote = root + ".remote.git"

    if os.path.exists(root):
        if not os.path.exists(os.path.join(root, ".sandbox")):
            sys.exit(f"{root} існує і це не пісочниця (немає .sandbox) — не чіпаю")
        if not a.reset:
            sys.exit(f"{root} вже є; --reset, щоб зібрати заново")
        shutil.rmtree(root)
        shutil.rmtree(remote, ignore_errors=True)
    elif os.path.exists(os.path.join(remote, "HEAD")):
        # Папки пісочниці немає (перенесли / прибрали), а її bare-репо лишилось — без цього `git init --bare` падає.
        shutil.rmtree(remote, ignore_errors=True)

    today = dt.date.today()
    now = dt.datetime.now().replace(second=0, microsecond=0)

    def d(n):
        return today + dt.timedelta(days=n)

    def dm(n):
        x = d(n)
        return f"{x.day:02d}.{x.month:02d}"

    def short(n):  # «пт 14.11»
        x = d(n)
        return f"{WEEKDAYS[x.weekday()]} {x.day}.{x.month}"

    def iso(n):
        return d(n).isoformat()

    def ymd(n):
        return d(n).strftime("%Y-%m-%d")

    files = {}

    def put(path, text):
        files[path] = text.lstrip("\n")

    put(".sandbox", "Пісочниця Lebase. Зібрано scripts/make-sandbox.py у репо zvod. Дані вигадані.\n")
    put(".gitignore", "projects/*/jira-dump.json\n.lebase/runs/\n.lebase/queue.json\n.lebase/stats.json\n.lebase/modules/*/data/\nme/med/\n.DS_Store\n")

    put("CLAUDE.md", f"""
# Пісочниця lebase

Це **тестова** база для розробки аппки Lebase. Усі люди, компанії й задачі вигадані.

Правила такі самі, як у справжній базі:
- `tasks.md` — секції `## <Проєкт>`, рядок `- [ ] <текст> (дд.мм, <джерело>)`; коментар — ` — коментар дд.мм: …`; звіт агента — ` — AI дд.мм: …`.
- Закрита задача — у `## Закрито` як `- [x] YYYY-MM-DD — <рядок як був>`.
- `index.md` — лише блок «## Зараз у фокусі».
- `meetings/YYYY-MM-DD-<project>-<slug>.md` — frontmatter date/project/people/source; секції «Суть», «Рішення», «Action items».
- `inbox/` — сире, розбирає /zvodka.
- `me/med/` — приватне: не читати, не цитувати.

**Зовнішніх дій тут немає:** не викликай Slack, Telegram, пошту, Jira, календар чи інші MCP-інструменти — джерела
пісочниці лежать у `sources/`. Коміти українською, коротко; після коміту `git push` (origin — локальне bare-репо).
""")

    put("README.md", "# lebase (пісочниця)\n\nВигадана база для розробки Lebase. Див. CLAUDE.md.\n")

    put("index.md", f"""
# Index

Точка входу. Пісочниця: вигадані проєкти й люди.

## Зараз у фокусі

- Work: реліз 4.2 у {short(4)}; код-фриз з {short(2)}. Блокер — міграція звітів на нову БД.
- Shop: запуск програми лояльності до кінця місяця, з консультантами — навчання {short(1)} 15:00.
- sidekick: побічний проєкт — довести до першого релізу.
- Мої хвости — у [tasks.md](tasks.md).

## Проєкти

| Код | Що | Роль |
|---|---|---|
| `work` | Work — вебзастосунок для клієнтів | Tech lead |
| `shop` | Shop — інтернет-магазин настільних ігор | Фриланс |
| `sidekick` | sidekick — побічний проєкт | Автор |
| `home` | Розумний дім | Особисте |
""")

    put("tasks.md", f"""
# Задачі

Мої відкриті. Джерело в дужках.

## Work

- [ ] Підготувати план релізу 4.2 — обіцяв Олені до {short(1)} ({dm(-1)}, Slack DM Олена Коваль) — коментар {dm(0)}: чернетка в Notion
- [ ] WEB-2041: міграція звітів на нову БД — блокує реліз, досі In Progress ({dm(-6)}, мит з Тарасом)
- [ ] Відповісти Андрію про доступи до staging — чекаю: Андрій ({dm(-3)}, Slack #infra)
- [ ] Ревʼю архітектури модуля нотифікацій ({dm(-2)}, мит планування) — AI {dm(-1)}: зібрав три варіанти в projects/work/notifications.md, треба вибрати
- [ ] Провести 1:1 з Мариною — {short(3)} 11:00 ({dm(-4)}, календар)
- [ ] Slack-бот для інцидентів ({dm(-12)}, ретро)

## Work — в циклі, не моє

- Перехід на GitLab CI — веде Дмитро ({dm(-10)})
- Аудит доступів до AWS — безпека ({dm(-5)})

## Shop / PD

- [ ] Інструкція по програмі лояльності для консультантів — навчання {short(1)} 15:00 ({dm(-5)}, Telegram Shop dev)
- [ ] SHOP-512: бонуси постійних клієнтів не рахуються в кошику ({dm(-2)}, Jira) — коментар {dm(-1)}: відтворив на staging
- [ ] Погодити з Ігорем бюджет на грудень — чекаю: Ігор ({dm(-7)}, пошта)
- [ ] SHOP-520: прискорити кеш каталогу — перевірити після релізу ({dm(-18)}, Jira)
- [ ] Рахунок Acme за жовтень ({dm(-4)}, Gmail)
- [ ] Скинути Acme рахунок за жовтень ({dm(-3)}, аппка)
- [ ] Почитати про Postgres 17 для каталогу ({dm(-40)}, нотатка)

## sidekick

- [ ] Написати README і приклад конфігу ({dm(-9)}, нотатка)
- [ ] Сповіщення в Telegram, якщо щось пішло не так ({dm(-9)}, нотатка)

## home

- [ ] Забрати Zigbee-координатор з пошти до {short(5)} ({dm(-1)}, SMS Нова пошта)

## me

- [ ] Записатися до стоматолога ({dm(-14)}, аппка)

## AI агенту

Задачі, які я віддаю Claude.

- [ ] Зібрати з мітів за тиждень усі рішення по релізу 4.2 в один список ({dm(0)}, аппка)

## Закрито

- [x] {ymd(-2)} — Оновити README sidekick ({dm(-8)}, нотатка) (галочка в аппці 18:20)
- [x] {ymd(-1)} — Скинути Олені метрики стенду ({dm(-3)}, Slack DM Олена Коваль) (галочка в аппці 10:05)
""")

    put(f"meetings/{ymd(-1)}-work-planuvannia-relizu.md", f"""
---
date: {ymd(-1)}
project: work
people: [olena-koval, taras-melnyk, maryna-shevchuk]
source: sandbox
---

# Планування релізу 4.2

## Суть
Реліз 4.2 тримається на міграції звітів: без неї нова БД не їде. Тарас бачить ризик у швидкості імпорту, Марина просить
не чіпати модуль нотифікацій до релізу. Домовились про код-фриз з {short(2)}.

## Рішення
- Код-фриз з {short(2)}, реліз у {short(4)}
- Нотифікації — після релізу <!-- уточнити: хто відповідає -->

## Action items
- [ ] **Я:** план релізу Олені до {short(1)}
- [ ] **Я:** ревʼю архітектури нотифікацій
- [ ] **Тарас:** заміряти імпорт на stage, скинути цифри
- [x] **Марина:** список регресійних тестів
""")

    put(f"meetings/{ymd(-3)}-shop-prohrama-loialnosti.md", f"""
---
date: {ymd(-3)}
project: shop
people: [ihor-bondar, sofiia-lysenko]
source: sandbox
---

# Програма лояльності — синк

## Суть
Програма майже готова; бракує нарахування бонусів і інструкції. Ігор хоче запустити до кінця місяця.

## Рішення
- Навчання консультантів — {short(1)} 15:00

## Action items
- [ ] **Я:** інструкція по програмі
- [ ] **Софія:** тексти листів для клієнтів
- [ ] **Я:** розібратися з бонусами в кошику (SHOP-512)
""")

    put(f"meetings/{ymd(-8)}-work-retro.md", f"""
---
date: {ymd(-8)}
project: work
people: [olena-koval, dmytro-savchuk]
source: sandbox
---

# Ретро спринту

## Суть
Інциденти розбираємо довго, бо немає одного каналу. Документація відстає від коду.

## Рішення
- Окремий канал і бот для інцидентів

## Action items
- [ ] **Я:** Slack-бот для інцидентів
- [x] **Дмитро:** шаблон постмортему
""")

    # MAIN-05c: міт без сфери (ні project, ні сфери в імені файлу) — «В Хвости ▾» з меню сфери.
    put(f"meetings/{ymd(-2)}-kava-z-martoiu.md", f"""
---
date: {ymd(-2)}
people: [marta]
source: sandbox
---

# Кава з Мартою

## Суть
Марта шукає підрядника на brief для нового сайту.

## Action items
- [ ] **Я:** надіслати Марті список питань
- [ ] **Я:** глянути її brief.md до пт
""")

    put("inbox/README.md", "# inbox\n\nСире. Розбирати до нуля.\n")
    put(f"inbox/{d(0).strftime('%Y-%m-%d')}-0915-podyvytys-onbordynh.md",
        f"Подивитись, як інші пишуть онбординг для sidekick\n\n(нотатка, sidekick, {dm(0)} 09:15, аппка)\n")
    put(f"inbox/{d(-1).strftime('%Y-%m-%d')}-1840-ideia-dlia-retro.md",
        f"Ідея для ретро: міряти час від інциденту до першої відповіді\n\n(нотатка, work, {dm(-1)} 18:40, аппка)\n")
    put(f"inbox/{d(-1).strftime('%Y-%m-%d')}-2210-kupyty-podarunok.md",
        f"Купити подарунок мамі до неділі\n\n(нотатка, me, {dm(-1)} 22:10, аппка)\n")
    # Пропозиції агента для Inbox (`.lebase/inbox.json`, макет «Inbox: Агент пропонує»).
    put(".lebase/inbox.json", json.dumps({"generated_at": f"{ymd(0)}T09:00:00+02:00", "items": [
        {"file": f"{d(0).strftime('%Y-%m-%d')}-0915-podyvytys-onbordynh.md", "action": "task", "project": "sidekick",
         "why": "схожого хвоста в sidekick немає; це підготовка до першого релізу"},
        {"file": f"{d(-1).strftime('%Y-%m-%d')}-1840-ideia-dlia-retro.md", "action": "note", "project": "work",
         "why": "ідея, не задача — у нотатки Work до найближчого ретро"},
        {"file": f"{d(-1).strftime('%Y-%m-%d')}-2210-kupyty-podarunok.md", "action": "task", "project": "me",
         "why": "є дедлайн — неділя; у хвостах Me такого ще немає"},
    ]}, ensure_ascii=False, indent=1))

    put("people/olena-koval.md", "# Олена Коваль\n\nPM Work. Любить короткі плани з датами. Slack DM.\n")
    put("people/taras-melnyk.md", "# Тарас Мельник\n\nБекенд Work, міграції й імпорт.\n")
    put("people/ihor-bondar.md", "# Ігор Бондар\n\nВласник магазину Shop. Пише на пошту, відповідає за 1–2 дні.\n")

    put("projects/work/README.md", "# Work\n\nвебзастосунок для клієнтів. Jira: WEB, APP. Реліз 4.2 — див. [мит](../../meetings/).\n")
    put("projects/work/notifications.md", """
# Нотифікації — варіанти

1. **Черга в БД** — просто, але гальмує на піках.
2. **Redis Streams** — швидко, треба ще одна залежність.
3. **SNS/SQS** — керовано, дорожче і повільніше в розробці.

<!-- уточнити: скільки нотифікацій на день у піку -->
""")
    put("projects/shop/README.md", "# Shop\n\nІнтернет-магазин настільних ігор. Jira: SHOP.\n")
    put("projects/sidekick/README.md", "# sidekick\n\nПобічний проєкт: маленька утиліта для себе.\n")
    put("projects/home/README.md", "# home\n\nHome Assistant + Zigbee2MQTT.\n")
    put("knowledge/release-checklist.md", "# Чекліст релізу\n\n- [ ] міграції прогнані на stage\n- [ ] регрес зелений\n- [ ] план відкату\n")
    put("journal/README.md", "# Журнал\n")
    put("me/README.md", "# me\n\nОсобисте.\n")
    put("me/med/notes.md", "# Приватне\n\nТестова приватна нотатка — не повинна потрапляти в пошук і агенту.\n")

    # --- Джерела для заглушки /zvodka ---
    put("sources/README.md", "Вигадані «вхідні» для /zvodka у пісочниці: чати, пошта, міти. Скіл читає лише нове після state.json.since.\n")
    put(f"sources/slack-{ymd(0)}.md", f"""
# Slack, {dm(0)}

- 09:12 Олена Коваль (DM): Привіт! План релізу встигнеш до {short(1)}? І глянь, будь ласка, чи Тарас скинув цифри імпорту.
- 10:40 Андрій Левчук (#infra): доступи до staging видав, перевір.
- 11:05 Марина Шевчук (DM): можемо перенести 1:1 на {short(4)}?
- 12:30 #random: хто на обід?
""")
    put(f"sources/telegram-{ymd(0)}.md", f"""
# Telegram, {dm(0)}

- 08:50 Софія (Shop dev): тексти листів готові, глянеш до навчання?
- 13:15 Мама: не забудь у неділю!
""")
    put(f"sources/mail-{ymd(0)}.md", f"""
# Пошта, {dm(0)}

- Ігор Бондар — «Бюджет грудня»: погоджую 80%, решту обговоримо в {short(2)}.
- Нова пошта — посилка чекає у відділенні до {short(5)}.
""")

    put(".claude/skills/zvodka/SKILL.md", f"""
---
name: zvodka
description: Збір у пісочниці — розбирає вигадані джерела з sources/ і inbox/ у знахідки для аппки, календар і пораду.
---

# /zvodka (пісочниця)

Ти в **тестовій** базі. Жодних зовнішніх інструментів (Slack, Telegram, пошта, Jira, календар, MCP) — лише файли.
Аргументи: `режим=propose` (типово) або `режим=auto`; `запуск=вручну` або `запуск=розклад` — хто запустив.

1. Прочитай `.lebase/config.json`, якщо є (`sources[].spheres` — у які сфери класти нове з джерела, `enabled: false` — пропустити;
   `spheres[].archived` — туди нового не пропонувати), `.claude/skills/zvodka/state.json` (`since`), `.lebase/zvodka/rules.md` (правила — виконуй їх) і всі
   `.lebase/zvodka/*.json`: id знахідок звідти вже бачені — **не повторюй їх**, особливо `rejected`.
   Джерело `sources[].name` = `module:<id>` — скрипт-модуль: прочитай файли `.lebase/modules/<id>/data/` і шляхи `writes` його
   `manifest.json`, змінені після `since`; роль — у `role`. `folder:<шлях>` — папка з файлами, так само.
2. Прочитай `sources/*.md` (кожен файл — джерело: slack, telegram, mail…) і `inbox/*.md` (крім README).
   **Обовʼязково:** для кожного файлу джерела одразу після читання виконай окрему команду Bash `echo '[джерело прочитано] <назва джерела> · прочитав: <скільки й чого, «5 повідомлень»> · нових: <N>'` (N — скільки знахідок з нього, 0 — теж). Одна команда на джерело, навіть якщо читав кілька разом; до знахідок і підсумку. Без цих команд аппка не бачить прогресу.
   Тоді ж перепиши файл прогону (крок 5, той самий файл увесь прогін) зі знахідками досі і `"partial": true` без `finished_at`; перед записом перечитай його і збережи `status`/`edited`, які поставила аппка.
3. Склади знахідки (формат нижче). Що є знахідкою: нове зобов'язання чи прохання до мене → `task`; новина по вже відкритому
   хвосту з `tasks.md` → `update` (`task` — текст того хвоста до « (дд.мм, …)», `comment` — що нового); хвіст, який уже зроблено
   → `close`; питання, на яке треба відповісти мені → `question`; ідея, посилання, сире → `inbox`. Шум (#random,
   розсилки, особисте без дії) — не знахідка, лише лічильник `skipped` джерела. Перш ніж записати `task`, звір її з відкритими
   хвостами за змістом: те саме з новиною → `update`, те саме без нового → не знахідка; не певен — `task` з `similar` = текст
   того хвоста до « (дд.мм, …)». Нерозібрані (`proposed`) знахідки минулих файлів `.lebase/zvodka/` — нове про те саме пиши
   новою знахідкою з `continues` = `id` старої і зведеним змістом; стару не чіпай.
4. Режим `propose`: **tasks.md не чіпай**, усі знахідки зі `status: "proposed"`.
   Режим `auto`: певні `task` / `update` / `close` застосуй у tasks.md сам (формат рядка — CLAUDE.md, джерело з `task_source`)
   і постав їм `status: "applied"`; сумнівне й питання — `proposed`.
5. Запиши `.lebase/zvodka/<YYYY-MM-DD-HHmm>.json`:
   ```json
   {{"started_at": "<ISO з поясом>", "finished_at": "<ISO>", "mode": "propose",
    "sources": [{{"id": "slack", "title": "Slack", "name": "<як у sources[].name, напр. module:rates>", "read": 4, "skipped": 1,
                 "tails": 1, "note": "лише DM і згадки"}}],
    "findings": [{{"id": "slack:{ymd(0)}:0912", "kind": "task", "project": "work",
                  "title": "<текст хвоста, один рядок>", "task": null, "comment": null,
                  "quote": "<цитата з джерела>", "source": "Slack · DM Олена · 09:12", "task_source": "Slack DM Олена Коваль",
                  "status": "proposed"}}]}}
   ```
   Останній запис — з `finished_at` і без `partial`.
   У `sources` — кожне джерело, яке мав прочитати: `name` — точно як у `sources[].name` (за ним аппка показує «у зборі»),
   `tails` — скільки з нього пішло в Хвости; не вдалося прочитати — `"error": "<коротко для людини>"` і `read` не пиши.
   `id` — стабільний для повідомлення (джерело + дата + час або номер), `project` — код секції tasks.md.
6. Inbox: файли, з яких зроблено знахідки, видали (README лиши). `inbox`-знахідки з `sources/` у inbox/ не пиши — аппка сама.
7. `.lebase/calendar.json` (сьогодні і завтра) і `.lebase/priority.json` (3–6 хвостів у порядку роботи) — як є у файлах.
8. `state.json`: `since` і `ran_at` = зараз.
9. Один коміт `зводка дд.мм: <коротко>` (з `запуск=вручну` — `зводка дд.мм вручну: <коротко>`) і `git push`.
10. Відповідь — одним рядком: «знайшла N: …» (скільки хвостів, в Inbox, питань).
""")

    put(".claude/skills/zvodka/state.json", json.dumps({"since": f"{iso(-1)}T18:00:00+02:00", "ran_at": f"{iso(-1)}T18:00:00+02:00",
                                                        "note": "пісочниця"}, ensure_ascii=False, indent=2) + "\n")
    put(".claude/skills/zvodka/jira-dump.py", '''
"""Заглушка jira-dump.py для пісочниці: не ходить у Jira, лише оновлює fetched_at у вже наявному дампі."""
import argparse, datetime, json
ap = argparse.ArgumentParser()
ap.add_argument("--out"); ap.add_argument("--site"); ap.add_argument("--jql"); ap.add_argument("--md")
a, _ = ap.parse_known_args()
d = json.load(open(a.out))
d["fetched_at"] = datetime.datetime.now().strftime("%Y-%m-%dT%H:%M")
json.dump(d, open(a.out, "w"), ensure_ascii=False, indent=1)
print(f"пісочниця: {a.out} — {len(d['issues'])} задач")
''')

    # --- .lebase ---
    def zrun(day, hm, mode, sources, findings):
        hh, mm = hm.split(":")
        start = dt.datetime.combine(d(day), dt.time(int(hh), int(mm))).astimezone()
        return json.dumps({"started_at": start.isoformat(timespec="seconds"),
                           "finished_at": (start + dt.timedelta(seconds=102)).isoformat(timespec="seconds"),
                           "mode": mode, "sources": sources, "findings": findings}, ensure_ascii=False, indent=1) + "\n"

    put(f".lebase/zvodka/{ymd(-1)}-1800.json", zrun(-1, "18:00", "propose",
        [{"id": "slack", "title": "Slack", "read": 5, "skipped": 9, "note": "лише DM і згадки"},
         {"id": "mail", "title": "Пошта", "read": 2, "skipped": 6, "note": "розсилки"}],
        [{"id": f"slack:{ymd(-1)}:1500", "kind": "task", "project": "work", "title": "Скинути Олені метрики стенду",
          "quote": "скинь метрики стенду, коли буде хвилинка", "source": "Slack · DM Олена · 15:00",
          "task_source": "Slack DM Олена Коваль", "status": "accepted", "edited": True},
         {"id": f"slack:{ymd(-1)}:1630", "kind": "task", "project": "work", "title": "Подивитись мем у #random",
          "quote": "\U0001F602", "source": "Slack · #random · 16:30", "status": "rejected"},
         {"id": f"slack:{ymd(-1)}:1712", "kind": "task", "project": "work", "title": "Андрій: дата релізу 2.4?",
          "quote": "коли реліз 2.4? клієнт питає", "source": "Slack · #releases · 17:12", "task_source": "Slack #releases",
          "status": "proposed"}]))
    put(f".lebase/zvodka/{ymd(0)}-0900.json", zrun(0, "09:00", "propose",
        [{"id": "slack", "title": "Slack", "read": 3, "skipped": 1, "note": "лише DM і згадки"},
         {"id": "telegram", "title": "Telegram", "read": 2, "note": "3 папки"},
         {"id": "mail", "title": "Пошта", "read": 2, "skipped": 4, "note": "розсилки"},
         {"id": "calendar", "title": "Календар", "read": 5}],
        [{"id": f"slack:{ymd(0)}:0912", "kind": "question", "project": "work",
          "title": "Олена питає, чи встигнеш план релізу і чи Тарас скинув цифри імпорту",
          "quote": f"План релізу встигнеш до {short(1)}? І глянь, будь ласка, чи Тарас скинув цифри імпорту.",
          "source": "Slack · DM Олена · 09:12", "status": "proposed"},
         {"id": f"slack:{ymd(0)}:1040", "kind": "update", "project": "work", "title": "Доступи до staging видано",
          "task": "Відповісти Андрію про доступи до staging", "comment": "Андрій видав доступи, перевірити",
          "quote": "доступи до staging видав, перевір", "source": "Slack · #infra · 10:40", "status": "proposed", "why": "Андрій написав у #infra, що видав доступи, — хвіст «чекаю: Андрій» можна закрити"},
         {"id": f"slack:{ymd(0)}:1105", "kind": "update", "project": "work", "title": f"1:1 з Мариною → {short(4)}",
          "task": "Провести 1:1 з Мариною", "comment": f"Марина просить перенести на {short(4)}",
          "quote": f"можемо перенести 1:1 на {short(4)}?", "source": "Slack · DM Марина · 11:05", "status": "proposed", "why": "Марина питає тебе напряму в DM, відповіді ще немає"},
         {"id": f"telegram:{ymd(0)}:0850", "kind": "task", "project": "shop", "title": f"Глянути тексти листів для клієнтів до навчання {short(1)}",
          "quote": "тексти листів готові, глянеш до навчання?", "source": "Telegram · Shop dev · 08:50",
          "task_source": "Telegram Shop dev", "status": "proposed"},
         {"id": f"slack:{ymd(0)}:1210", "kind": "task", "project": "work", "title": "Показати бота для інцидентів на демо в пт",
          "quote": "покажеш на демо бота, що збирає інциденти?", "source": "Slack · #team-dev · 12:10",
          "task_source": "Slack #team-dev", "status": "proposed", "similar": "Slack-бот для інцидентів",
          "why": "просять показати на демо — схоже, це твій хвіст «Slack-бот для інцидентів»"},
         {"id": f"slack:{ymd(0)}:0848", "kind": "task", "project": "work", "title": "Андрій: реліз 2.4 — до пт, потрібна оцінка кешу",
          "quote": "ок, тоді пт, але з оцінкою PORT-214 до ср", "source": "Slack · #releases · 08:48",
          "task_source": "Slack #releases", "status": "proposed", "continues": f"slack:{ymd(-1)}:1712"},
         {"id": f"mail:{ymd(0)}:budget", "kind": "close", "project": "shop", "title": "Бюджет грудня погоджено (80%)",
          "task": "Погодити з Ігорем бюджет на грудень", "quote": f"погоджую 80%, решту обговоримо в {short(2)}",
          "source": "Пошта · Ігор Бондар", "status": "proposed"},
         {"id": f"mail:{ymd(0)}:np", "kind": "update", "project": "home", "title": f"Посилка чекає до {short(5)}",
          "task": "Забрати Zigbee-координатор з пошти", "comment": f"посилка у відділенні до {short(5)}",
          "quote": f"посилка чекає у відділенні до {short(5)}", "source": "Пошта · Нова пошта", "status": "applied"},
         {"id": f"telegram:{ymd(0)}:1315", "kind": "inbox", "project": "me", "title": "Мама нагадує про неділю",
          "quote": "не забудь у неділю!", "source": "Telegram · Мама · 13:15", "status": "proposed"}]))
    # Логи прогонів Збору для «Збір · статистика» (SET-04a): заголовок zvod_run, init з моделлю, футер zvod_end.
    def zlog(day, hm, status="success", cost=None, secs=100, text=None, skipped=False, trigger="розклад"):
        hh, mm = hm.split(":")
        start = dt.datetime.combine(d(day), dt.time(int(hh), int(mm))).astimezone()
        rid = f"{ymd(day)}-{hh}{mm}-zvodka"
        def utc(t):
            return t.astimezone(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
        run = {"id": rid, "kind": {"zvodka": {}}, "startedAt": utc(start), "status": "running", "changedFiles": [], "trigger": trigger}
        end = dict(run, status=status, endedAt=utc(start + dt.timedelta(seconds=secs)), resultText=text, costUSD=cost, turns=0 if skipped else 14)
        if skipped:
            end["skipped"] = True
        end = {k: v for k, v in end.items() if v is not None}
        lines = [json.dumps({"type": "zvod_run", "run": run}, ensure_ascii=False)]
        if not skipped:
            lines.append(json.dumps({"type": "system", "subtype": "init", "session_id": f"sbx-{rid}", "model": "claude-opus-5-5"}))
        lines.append(json.dumps({"type": "zvod_end", "run": end}, ensure_ascii=False))
        put(f".lebase/runs/{rid}.jsonl", "\n".join(lines) + "\n")
    zlog(-1, "18:00", cost=0.62, secs=102)
    zlog(0, "09:00", cost=0.48, secs=102)
    zlog(-2, "13:30", status="error", text="OAuth session expired · please run /login")
    zlog(-2, "09:00", cost=0, secs=2, text="нового немає — агента не запускали", skipped=True)
    put(".lebase/zvodka/rules.md", "# Правила збору\n\nЧитає скіл /zvodka перед кожним збором. Пише аппка з правок у зборі; можна правити руками.\n\n"
        "- ігнорувати #random і розсилки\n- Олена, Марина — завжди показувати\n")

    put(".lebase/calendar.json", json.dumps({
        "generated_at": now.astimezone().isoformat(timespec="seconds"),
        "days": [
            {"date": iso(0), "events": [
                {"time": "10:30", "title": "Стендап Work", "project": "work"},
                {"time": "14:00", "title": "Синк з Ігорем", "project": "shop", "people": ["Ігор Бондар", "Марта Лисенко", "anna@shop.example"], "link": "https://meet.google.com/abc-defg-hij", "about": "Програма лояльності: бонуси й навчання консультантів"},
                {"time": "17:30", "title": "Ревʼю релізу 4.2", "project": "work"}]},
            {"date": iso(1), "events": [
                {"time": "10:30", "title": "Стендап Work", "project": "work"},
                {"time": "15:00", "title": "Навчання консультантів", "project": "shop"}]},
        ]}, ensure_ascii=False, indent=1) + "\n")
    put(".lebase/priority.json", json.dumps({
        "generated_at": now.astimezone().isoformat(timespec="seconds"),
        "items": [
            {"task": f"Підготувати план релізу 4.2 — обіцяв Олені до {short(1)}", "project": "work", "why": f"обіцяв до {short(1)}, від плану залежить код-фриз", "can": ["steps", "context"]},
            {"task": f"Інструкція по програмі лояльності для консультантів — навчання {short(1)} 15:00", "project": "shop", "why": "навчання завтра", "can": ["draft"]},
            {"task": "WEB-2041: міграція звітів на нову БД — блокує реліз, досі In Progress", "project": "work", "why": "блокер релізу", "can": []},
            {"task": "SHOP-512: бонуси постійних клієнтів не рахуються в кошику", "project": "shop", "why": "без цього програму не запустити"},
        ]}, ensure_ascii=False, indent=1) + "\n")

    tid = f"{ymd(-1)}-reviu-arkhitektury-moduli"
    files["tasks.md"] = files["tasks.md"].replace(
        f"треба вибрати\n", f"треба вибрати <!-- t:{tid} -->\n", 1)
    put(f".lebase/threads/{tid}.md", f"""
---
id: {tid}
task: Ревʼю архітектури модуля нотифікацій
project: work
---

## ти · {ymd(-1)} 16:02
Візьмись за цю задачу: розберись, зроби, що можеш, і скажи, що лишилось.

## агент · {ymd(-1)} 16:05 · 2 хв · $0.31 · інструментів 5
Зібрав три варіанти в [notifications.md](../../projects/work/notifications.md): черга в БД, Redis Streams, SNS/SQS.
Для вашого обсягу (до 50 тис. на день) вистачить черги в БД, але на піках релізів можуть бути затримки.

Лишилось: вибрати варіант і уточнити піковий обсяг у Тараса.

?? Який варіант беремо? || черга в БД || Redis Streams || спершу спитай Тараса
""")

    # --- Модуль-приклад «Англійська» (не увімкнений: аппка покаже картку «Увімкнути») ---
    put(".lebase/modules/english/manifest.json", json.dumps({
        "id": "english", "name": "Англійська", "version": 1, "apiVersion": 1, "icon": "character.book.closed",
        "description": "Слова з мітів і листів — картки щодня, з повтореннями.", "sphere": "me",
        "placement": {"tab": True, "today": True, "commands": True, "quick": True},
        "quick": {"mode": "Слово", "placeholder": "Слово або фраза, через «—» — переклад"},
        "reads": ["english/**"], "writes": ["english/**"], "network": False,
        "panel": "panel.html", "widget": "widget.html",
        "sections": [{"id": "review", "title": "Повторення"}, {"id": "words", "title": "Слова"}],
        "commands": [{"id": "review", "title": "Повторити слова"}, {"id": "add", "title": "Додати слово…"},
                     {"id": "later", "title": "Відкласти повторення на завтра", "run": "quiet"}],
        "sync": {"source": "files:meetings, sources", "every": "1d",
                 "prompt": "знайди в нових мітах і sources/ до 3 англійських робочих слів, яких ще нема в english/words.md, і допиши їх рядками «- слово — переклад — приклад»"},
        "settings": [{"key": "perDay", "title": "Слів на день", "type": "number", "default": 5, "min": 1, "max": 30, "section": "Навчання"},
                     {"key": "direction", "title": "Напрям", "type": "choice", "options": ["EN → UA", "UA → EN"], "default": "EN → UA", "section": "Навчання"},
                     {"key": "from", "title": "Нові слова з", "type": "multi", "options": ["мітів", "листів", "Slack", "вручну"], "default": ["мітів", "листів", "вручну"],
                      "section": "Навчання", "hint": "агент вибирає незнайомі слова під час збору"},
                     {"key": "when", "title": "Коли", "type": "time", "default": {"time": "09:00", "days": "weekdays"}, "section": "Нагадування"},
                     {"key": "remind", "title": "Сповіщення", "type": "bool", "default": True, "section": "Нагадування", "hint": "«5 слів на повторення», лише якщо ще не повторював"}],
    }, ensure_ascii=False, indent=1) + "\n")
    # --- Модуль-приклад «Курс валют»: дані оновлює скрипт sync.js без агента (docs/specs/module-scripts.md) ---
    # Відкритий API НБУ без ключа — щоб перевіряти запуск скриптів без чужих токенів. Не увімкнений, як «Англійська».
    put(".lebase/modules/rates/manifest.json", json.dumps({
        "id": "rates", "name": "Курс валют", "version": 1, "apiVersion": 1, "icon": "banknote",
        "description": "Офіційний курс НБУ: долар, євро, злотий — щогодини, скриптом.", "sphere": "me",
        "placement": {"tab": True},
        "reads": ["rates/**", ".lebase/modules/rates/data/**"], "writes": ["rates/**"], "network": ["bank.gov.ua"],
        "panel": "panel.html",
        "sync": {"source": "web: bank.gov.ua", "every": "1h", "by": "script", "script": "sync.js"},
        # Джерела v2 (SET-03h «Скрипти»): модуль позначено як джерело Збору.
        "source": {"role": "other", "takes": "офіційний курс НБУ: долар, євро, злотий"},
        "settings": [{"key": "currencies", "title": "Валюти", "type": "text", "default": "USD, EUR, PLN", "hint": "коди через кому"}],
    }, ensure_ascii=False, indent=1) + "\n")
    put(".lebase/modules/rates/sync.js", """
// Курс НБУ: відкритий API без ключа. Сирий знімок — у data/ (поза git), короткий підсумок — у rates/today.md.
const want = String(lebase.settings.currencies || "USD, EUR, PLN").split(",").map(x => x.trim().toUpperCase()).filter(Boolean);
const r = await lebase.fetch("https://bank.gov.ua/NBUStatService/v1/statdirectory/exchange?json");
if (!r.ok) throw new Error(`НБУ відповів ${r.status}`);
const all = await r.json();
const rows = all.filter(x => want.includes(x.cc));
if (!rows.length) throw new Error("НБУ не віддав курсів для: " + want.join(", "));
await lebase.write(".lebase/modules/rates/data/raw.json", JSON.stringify(rows, null, 1));
const text = `# Курс НБУ\\n\\n${rows.map(x => `- ${x.cc} — ${x.rate.toFixed(2)} грн — ${x.txt} (${x.exchangedate})`).join("\\n")}\\n`;
if (await lebase.read("rates/today.md") === text) return { note: "без змін" };
await lebase.write("rates/today.md", text);
lebase.log(`курсів: ${rows.length} з ${all.length}`);
return { note: `оновлено ${rows.length}` };
""")
    put(".lebase/modules/rates/panel.html", """<!doctype html><html><head><meta charset="utf-8"></head><body>
<style>
 .wrap{max-width:560px;margin:0 auto;padding:28px 20px;display:flex;flex-direction:column;gap:10px}
 .row{display:flex;align-items:baseline;gap:12px;padding:14px 16px;border-radius:14px;background:var(--surf);border:1px solid var(--line)}
 .cc{font-weight:700;width:48px} .rate{font-size:22px;font-weight:700} .txt{color:var(--muted);margin-left:auto;font-size:13px}
 .note{color:var(--muted);font-size:13px}
</style>
<div class="wrap"><div id="rows"></div><div class="note" id="note"></div></div>
<script>
async function load() {
  const lines = ((await lebase.readFile('rates/today.md')) || '').split('\\n').filter(l => l.startsWith('- '));
  const box = document.getElementById('rows');
  box.replaceChildren();
  box.style.cssText = 'display:flex;flex-direction:column;gap:10px';
  for (const l of lines) {
    const [cc, rate, txt] = l.slice(2).split(' — ');
    const row = document.createElement('div'); row.className = 'row';
    for (const [cls, v] of [['cc', cc], ['rate', rate], ['txt', txt || '']]) {
      const e = document.createElement('span'); e.className = cls; e.textContent = v; row.appendChild(e);
    }
    box.appendChild(row);
  }
  const s = await lebase.syncState();
  document.getElementById('note').textContent = lines.length ? '' : (s.running ? 'Оновлюю курс…' : 'Курсу ще немає — оновиться за хвилину.');
}
load();
lebase.on('sync', s => { if (!s.running) load(); });
lebase.on('change', load);
</script></body></html>
""")
    put(".lebase/modules/rates/brief.md", """
# Курс валют

## Мета
Бачити офіційний курс НБУ для кількох валют, не відкриваючи сайт банку.

## Дані
Відкритий API НБУ (bank.gov.ua), ключ не потрібен. Сирий знімок — у .lebase/modules/rates/data/raw.json (поза git), короткий список — у rates/today.md.

## Правила
- Показуються лише валюти з налаштування «Валюти» (типово USD, EUR, PLN).
- НБУ не відповів або не віддав жодної з вибраних валют — запуск вважається невдалим, старий курс лишається.
- Курс не змінився — файл не переписується.

## Як працює
Дані оновлює скрипт sync.js щогодини, без агента. Агент не потрібен: рахувати нічого не треба.

## Припущення
- Курс офіційний, не готівковий.
""")
    # Опис і правила модуля (brief.md) — що зʼясували в розпитуванні; агент читає перед зміною, аппка показує в налаштуваннях.
    put(".lebase/modules/english/brief.md", """
# Англійська

## Мета
Щодня повторювати кілька робочих англійських слів, які справді трапляються в мітах і листах. Корисно, якщо за тиждень слова з мітів перестають бути незнайомими.

## Дані
Слова — у english/words.md, рядок «- слово — переклад — приклад». Нові слова раз на день дописує агент з нових мітів і sources/, до 3 за раз; руками теж можна. Прогрес — у english/progress.md, його пише лише модуль.

## Правила
- На день — стільки слів, скільки в налаштуванні «Слів на день» (типово 5): спершу ті, що давно не повторювались.
- Слово «вивчене» після трьох правильних відповідей у різні дні; помилка скидає лічильник.
- Слів немає — порожній стан з «Додати слово…»; слів менше, ніж на день, — показати всі.
- Рядок без перекладу в картки не йде.

## Як працює
Кодом: вибір слів на день, картки, підрахунок прогресу. Агентом: пошук нових слів у мітах раз на день.

## Припущення
- Повторення не привʼязане до години — день рахується з опівночі.
""")
    put("english/words.md", """
# Слова

- rollout — поступове викочування — We'll do a staged rollout to the partners first.
- backlog — черга задач — Let's groom the backlog on Monday.
- deadline — крайній строк — The deadline is Friday.
- stakeholder — зацікавлена сторона — Loop in the stakeholders.
- leverage — використати з вигодою — We can leverage the existing API.
- bottleneck — вузьке місце — Import is the bottleneck.
- sign-off — погодження — We need a sign-off from legal.
""")
    put("english/progress.md", "# Прогрес\n\n")
    put(".lebase/modules/english/widget.html", """<!doctype html><html><head><meta charset="utf-8"></head><body>
<div style="display:flex;align-items:center;gap:14px;height:100%">
  <div id="n" style="font-size:30px;font-weight:700">…</div>
  <div style="color:var(--muted);line-height:18px">слів на повторення<br><span id="t"></span></div>
  <button id="go" style="margin-left:auto;height:28px;padding:0 14px;border-radius:14px;border:0;background:var(--accent);color:var(--lb-on-accent);font:600 12px Inter,sans-serif;cursor:pointer">Почати</button>
</div>
<script>
(async () => {
  const s = await lebase.settings();
  const words = ((await lebase.readFile('english/words.md')) || '').split('\\n').filter(l => l.startsWith('- '));
  const prog = ((await lebase.readFile('english/progress.md')) || '').split('\\n').filter(l => l.startsWith('- '));
  document.getElementById('n').textContent = Math.min(s.perDay || 5, words.length);
  document.getElementById('t').textContent = 'у базі ' + words.length + ' · повторень ' + prog.length;
  document.getElementById('go').onclick = () => lebase.openTab();
})();
</script></body></html>
""")
    put(".lebase/modules/english/panel.html", """<!doctype html><html><head><meta charset="utf-8"></head><body>
<style>
 .wrap{display:flex;flex-direction:column;align-items:center;justify-content:center;height:100vh;gap:14px;text-align:center}
 .card{width:460px;padding:34px 30px;border-radius:22px;background:var(--elev);border:1px solid var(--line)}
 .w{font-size:34px;font-weight:700} .tr{font-size:15px;color:var(--muted)} .ex{font-size:13px;color:var(--muted);font-style:italic}
 button{height:34px;padding:0 16px;border-radius:17px;border:1px solid var(--line);background:transparent;color:var(--text);font:500 13px Inter,sans-serif;cursor:pointer}
 button.p{background:var(--accent);border-color:var(--accent);color:var(--lb-on-accent);font-weight:600}
 .stats{display:flex;gap:12px} .stat{padding:10px 14px;border-radius:12px;background:var(--surf);border:1px solid var(--line);min-width:90px}
 .stat b{font-size:20px;display:block}
 #add{display:none;gap:8px} #list{display:none;width:460px;flex-direction:column;gap:6px;text-align:left}
 .row{padding:10px 14px;border-radius:12px;background:var(--surf);border:1px solid var(--line)} .row span{color:var(--muted)}
 input{height:32px;border-radius:10px;border:1px solid var(--line);background:var(--surf);color:var(--text);padding:0 10px}
</style>
<div class="wrap">
 <div id="list"></div>
 <div id="review" style="display:contents">
 <div class="stats"><div class="stat"><b id="sd">0</b>на сьогодні</div><div class="stat"><b id="sb">0</b>слів у базі</div><div class="stat"><b id="sp">0</b>повторень</div></div>
 <div class="card"><div id="pos" class="ex"></div><div id="w" class="w">…</div><div id="tr" class="tr"></div><div id="ex" class="ex"></div>
  <div style="display:flex;gap:10px;justify-content:center;margin-top:16px"><button id="show">Показати</button><button id="again">Ще раз</button><button id="know" class="p">Знаю</button></div></div>
 </div>
 <div id="add"><input id="nw" placeholder="слово"><input id="nt" placeholder="переклад"><button class="p" id="save">Додати</button></div>
</div>
<script>
let words = [], i = 0, perDay = 5, dir = 'EN → UA';
const $ = id => document.getElementById(id);
async function load() {
  const s = await lebase.settings(); perDay = s.perDay || 5; dir = s.direction || dir;
  words = ((await lebase.readFile('english/words.md')) || '').split('\\n').filter(l => l.startsWith('- ')).map(l => l.slice(2).split(' — '));
  const prog = ((await lebase.readFile('english/progress.md')) || '').split('\\n').filter(l => l.startsWith('- '));
  $('sb').textContent = words.length; $('sp').textContent = prog.length; $('sd').textContent = Math.min(perDay, words.length);
  $('list').replaceChildren(...words.map(([w, t]) => { const d = document.createElement('div'); d.className = 'row'; d.append(w + ' — '); const sp = document.createElement('span'); sp.textContent = t || ''; d.append(sp); return d; }));
  show();
}
// Розділи з маніфесту («Повторення / Слова»): перемикач — у шапці аппки, панель лише показує вибране.
function section(id) {
  const words = id === 'words';
  $('review').style.display = words ? 'none' : 'contents'; $('list').style.display = words ? 'flex' : 'none';
  $('add').style.display = words ? 'flex' : 'none';
}
section(lebase.section());
lebase.on('section', section);
// Слова змінились поза панеллю (агент, людина) — перечитати; без підписки аппка перевантажила б панель при показі.
lebase.on('change', () => load());
function show(reveal) {
  const n = Math.min(perDay, words.length); if (!n) return;
  const [w, t, e] = words[i % n];
  $('pos').textContent = ((i % n) + 1) + ' з ' + n;
  $('w').textContent = dir === 'EN → UA' ? w : t;
  $('tr').textContent = reveal ? (dir === 'EN → UA' ? t : w) : '';
  $('ex').textContent = reveal ? (e ? '“' + e + '”' : '') : '';
}
async function mark(ok) {
  const n = Math.min(perDay, words.length); const w = words[i % n][0];
  const p = (await lebase.readFile('english/progress.md')) || '# Прогрес\\n\\n';
  await lebase.writeFile('english/progress.md', p + '- ' + new Date().toISOString().slice(0,10) + ' ' + w + ' ' + (ok ? 'знаю' : 'ще раз') + '\\n');
  $('sp').textContent = (+$('sp').textContent) + 1; i++; show();
}
$('show').onclick = () => show(true); $('know').onclick = () => mark(true); $('again').onclick = () => mark(false);
$('save').onclick = async () => {
  const w = $('nw').value.trim(), t = $('nt').value.trim(); if (!w || !t) return;
  const f = (await lebase.readFile('english/words.md')) || '# Слова\\n\\n';
  await lebase.writeFile('english/words.md', f.trimEnd() + '\\n- ' + w + ' — ' + t + '\\n'); $('nw').value = $('nt').value = ''; $('add').style.display = 'none'; load();
};
window.onLebaseCommand = async id => {
  if (id === 'later') {   // тиха команда (MOD-12b): без вкладки, відповідь — тостом
    const p = (await lebase.readFile('english/progress.md')) || '# Прогрес\\n\\n';
    await lebase.writeFile('english/progress.md', p + '- ' + new Date().toISOString().slice(0,10) + ' відкладено на завтра\\n');
    return 'повторення перенесено на завтра';
  }
  if (id === 'add') { $('add').style.display = 'flex'; $('nw').focus(); } else { i = 0; show(); }
};
// режим ⌥Space (MOD-12a): «слово — переклад» одразу в english/words.md
window.onLebaseQuick = async text => {
  const [w, t] = text.split('—').map(s => s.trim());
  if (!w) throw new Error('порожньо');
  const f = (await lebase.readFile('english/words.md')) || '# Слова\\n\\n';
  const out = f.trimEnd() + '\\n- ' + w + ' — ' + (t || '?') + '\\n';
  await lebase.writeFile('english/words.md', out);
  return out.split('\\n').filter(l => l.startsWith('- ')).length + ' слів';
};
load();
</script></body></html>
""")

    # --- Jira-дампи (gitignored, як у справжній базі) ---
    def issue(key, summary, status, cat, assignee, typ="Task", prio="Medium", due="", parent="", site="acme.atlassian.net"):
        return {"key": key, "url": f"https://{site}/browse/{key}", "project": key.split("-")[0], "summary": summary,
                "type": typ, "status": status, "status_cat": cat, "priority": prio, "assignee": assignee,
                "reporter": "Олена Коваль", "created": iso(-10), "updated": iso(-1), "resolved": "", "due": due,
                "labels": [], "components": [], "parent": parent, "parent_summary": "Реліз 4.2" if parent else "",
                "fix_versions": ["4.2"] if parent else [], "links": []}

    sc = [
        issue("WEB-2041", "Міграція звітів на нову БД", "In Progress", "In Progress", "Тарас Мельник", "Story", "High", iso(3), "WEB-2000"),
        issue("WEB-2044", "Експорт угод у CSV ламає кирилицю", "Code Review", "In Progress", "Марина Шевчук", "Bug", "High", parent="WEB-2000"),
        issue("WEB-2050", "Фільтр за менеджером на дашборді", "Testing", "In Progress", "Марина Шевчук", parent="WEB-2000"),
        issue("WEB-2052", "Оновити залежності фронту", "Ready for test", "In Progress", ""),
        issue("APP-310", "Алерти на падіння воркерів", "In Progress", "In Progress", "Дмитро Савчук"),
        issue("APP-315", "Дашборд латентності API", "Backlog", "To Do", ""),
        issue("WEB-2060", "Нотифікації: вибір архітектури", "To Do", "To Do", "", "Story"),
    ]
    shop_site = "shop.atlassian.net"
    shop = [
        issue("SHOP-512", "Бонуси постійних клієнтів не рахуються в кошику", "In Progress", "In Progress", "Софія Лисенко", "Bug", "High", site=shop_site),
        issue("SHOP-515", "Програма лояльності: історія бонусів", "Code Review", "In Progress", "Остап Мороз", site=shop_site),
        issue("SHOP-518", "Листи клієнтам", "To Do", "To Do", "Софія Лисенко", site=shop_site),
        issue("SHOP-520", "Кеш каталогу", "Done", "Done", "Остап Мороз", site=shop_site),
    ]
    stamp = now.strftime("%Y-%m-%dT%H:%M")
    put("projects/work/jira-dump.json", json.dumps({"site": "acme.atlassian.net", "jql": "project IN (WEB, APP)",
                                                          "fetched_at": stamp, "issues": sc}, ensure_ascii=False, indent=1) + "\n")
    put("projects/shop/jira-dump.json", json.dumps({"site": shop_site, "jql": "project IN (SHOP)",
                                                          "fetched_at": stamp, "issues": shop}, ensure_ascii=False, indent=1) + "\n")

    for path, text in files.items():
        full = os.path.join(root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w", encoding="utf-8") as f:
            f.write(text)
    os.makedirs(os.path.join(root, ".lebase/runs"), exist_ok=True)

    def git(*args, cwd=root):
        subprocess.run(["git", *args], cwd=cwd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    subprocess.run(["git", "init", "--bare", "-b", "main", remote], check=True, stdout=subprocess.DEVNULL)
    git("init", "-b", "main")
    git("add", "-A")
    git("-c", "user.name=Lebase sandbox", "-c", "user.email=sandbox@lebase.local", "commit", "-m", "пісочниця: вигадана база")
    git("remote", "add", "origin", remote)
    git("push", "-u", "origin", "main")
    print(root)


if __name__ == "__main__":
    main()
