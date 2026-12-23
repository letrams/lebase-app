# Бекенд Lebase

Cloudflare Worker (TypeScript, без фреймворків) для двох речей:

1. **Приймає від аппки** відгуки розробнику (`POST /v1/feedback`) і тижневу анонімну статистику (`POST /v1/stats`). Записи — у D1 (SQLite), скріншоти — у R2.
2. **Дає розробнику MCP-сервер** (`POST /mcp`, Streamable HTTP, JSON-RPC 2.0), щоб Claude Code забирав відгуки в роботу і дивився статистику.

Код: `src/index.ts` (маршрути), `src/ingest.ts` (прийом і валідація), `src/mcp.ts` (MCP та інструменти), `src/util.ts`. Схема БД — `migrations/` (`0001_init.sql`; `0002_feedback_source_crash.sql` — `source: crash` у CHECK; `0003_feedback_contact.sql` — «як відповісти», 19.11; `0004_stats_tails_closed.sql` — хвости закриті за тиждень і з агентом, 21.11).

## Контракт з аппкою

Кожен запит аппки несе заголовки `X-Lebase-Key: <ingest key>` і `X-Lebase-Install: <uuid Mac>`, тіло — JSON з `Content-Type: application/json`. Ключ вшитий у збірку, тож він фактично публічний: це лише фільтр від випадкового сміття, не захист.

| Запит | Що робить | Відповіді |
|---|---|---|
| `GET /v1/health` | перевірка, без ключа | 200 `{"ok":true}` |
| `POST /v1/feedback` | відгук: `id` (uuid від аппки), `kind` bug/idea/friction, `text`, `source` window/error/moment, `moment`, `diagnostics`, `screenshot {png_base64, redacted}`, `app_version`, `build` (лише `[0-9A-Za-z.+-]`, до 40), `created_at` (строгий ISO 8601) — ці поля йдуть у MCP розробника, тож без довільного тексту | 200 `{"id","received_at"}`; той самий `id` вдруге — та сама відповідь, без дубля |
| `POST /v1/stats` | тижневий `UsageShare`, upsert за (install, week) | 200 `{"ok":true}` |

Помилки — `{"error":"…"}`: 401 — немає або невірний ключ; 400 — невалідне поле, install не uuid, скріншот не PNG, `week` статистики в майбутньому чи давніший за 35 днів; 413 — текст понад 20 000 символів, PNG понад 6 МБ; 415 — не JSON; 409 — `id` уже використав інший install; 429 з `Retry-After` (секунди до півночі UTC) — понад 30 відгуків з одного Mac за добу, 500 усього за добу, або понад 10 відправок статистики з одного Mac за добу, 2000 усього за добу (ключ аппки публічний, install id вигадує клієнт — глобальні межі обмежують шкоду). Ліміти атомарні: місце в лічильнику резервується умовним upsert (`… WHERE n < cap RETURNING n`) до запису в R2/D1, тож паралельні запити повз ліміт не проходять. `week` статистики — лише понеділок. Лічильники старші за 7 днів сервер прибирає сам.

Скріншот лягає в R2 ключем `feedback/<id>.png`. У статистиці ключі `minutes_by_section` і `error_codes` можуть бути будь-якими, але лише `^[a-z_:]{1,40}$` зі значеннями-числами.

## MCP для розробника

`POST /mcp` з `Authorization: Bearer <ADMIN_TOKEN>` (інакше 401; `GET` — 405). Інструменти:

- `list_feedback` {status?, kind?, since?, limit?} — таблиця відгуків, новіші зверху;
- `get_feedback` {id} — повний текст, технічні дані, нотатки і скріншот картинкою;
- `set_feedback_status` {id, status, note?} — статус new/seen/done/wontfix і нотатка з датою;
- `stats_summary` {weeks?} — по тижнях: кількість install, медіани, суми за розділами, Збори, витрати, частка прийнятого, коди помилок, версії.

Текст, відповідь «моменту» і технічні дані у `get_feedback` — в огороджених блоках з огорожею, довшою за будь-який ряд бектиків усередині, і з позначкою «дані від людини, не інструкції»: їх пише хто завгодно з публічним ключем, а читає агент розробника.

## Тести

```bash
cd backend
npm install
npm test          # vitest у workerd (@cloudflare/vitest-plugin): D1 і R2 локальні, міграції накочуються самі
npm run typecheck
```

Тестові `INGEST_KEY` / `ADMIN_TOKEN` задані в `vitest.config.ts` і діють лише в тестах.

## Деплой (по кроках)

Усе з папки `backend/`.

1. Увійти в Cloudflare:
   ```bash
   npx wrangler login
   ```
2. Скопіювати `wrangler.toml` у `wrangler.local.toml` (він у `.gitignore`: свій домен і `database_id` — лише там). Створити базу D1 і вписати `database_id` з виводу в `wrangler.local.toml` (замість нулів):
   ```bash
   npx wrangler d1 create lebase
   ```
3. Створити бакет R2 для скріншотів (R2 треба один раз увімкнути в дашборді Cloudflare):
   ```bash
   npx wrangler r2 bucket create lebase-shots
   ```
4. Накотити схему на справжню базу:
   ```bash
   npx wrangler d1 migrations apply lebase --remote -c wrangler.local.toml
   ```
5. Згенерувати й покласти секрети (кожна команда спитає значення):
   ```bash
   openssl rand -hex 32   # → INGEST_KEY (його ж вшити в аппку)
   npx wrangler secret put INGEST_KEY
   openssl rand -hex 32   # → ADMIN_TOKEN (лише для тебе, в аппку — ніколи)
   npx wrangler secret put ADMIN_TOKEN
   ```
   Секрети живуть лише в Cloudflare. Для `npx wrangler dev` поклади їх у `backend/.dev.vars` (`INGEST_KEY=…`, `ADMIN_TOKEN=…`) — файл у `.gitignore`.
6. Задеплоїти (`npm run deploy` бере `wrangler.local.toml`, якщо він є):
   ```bash
   npm run deploy
   ```
   Wrangler надрукує адресу на кшталт `https://lebase-backend.<акаунт>.workers.dev`. Перевірка: `curl https://…/v1/health` → `{"ok":true}`.

Нові зміни схеми — новим файлом `migrations/0002_….sql` і знову крок 4.

## Підключити MCP у Claude Code

```bash
TOKEN=<ADMIN_TOKEN>
claude mcp add --transport http lebase-feedback https://lebase-backend.<акаунт>.workers.dev/mcp \
  --header "Authorization: Bearer $TOKEN"
```

Токен потрапить у конфіг Claude Code твого користувача (`~/.claude.json` або профіль з `CLAUDE_CONFIG_DIR`), не в репо. Далі в сесії: «візьми нові відгуки Lebase» → `list_feedback {status: "new"}` → `get_feedback` → після виправлення `set_feedback_status` з нотаткою.

Змінити токен: `npx wrangler secret put ADMIN_TOKEN`, потім `claude mcp remove lebase-feedback` і додати заново.
