-- Початкова схема D1 бекенду Lebase.
-- Застосування: npx wrangler d1 migrations apply lebase --remote (локально — --local).

-- Відгуки розробнику. id — uuid від аппки (ідемпотентність повторної відправки).
CREATE TABLE feedback (
  id                  TEXT PRIMARY KEY,
  install_id          TEXT NOT NULL,
  kind                TEXT NOT NULL CHECK (kind IN ('bug', 'idea', 'friction')),
  text                TEXT NOT NULL,
  source              TEXT NOT NULL CHECK (source IN ('window', 'error', 'moment')),
  moment_question     TEXT,
  moment_answer       TEXT,
  diagnostics         TEXT,
  screenshot_key      TEXT,             -- ключ у R2 (feedback/<id>.png) або NULL
  screenshot_redacted INTEGER,          -- скільки ділянок аппка замазала
  app_version         TEXT NOT NULL,
  build               TEXT NOT NULL,
  created_at          TEXT NOT NULL,    -- як прислала аппка (локальний час з офсетом)
  received_at         TEXT NOT NULL,    -- UTC ISO, коли прийняв сервер
  status              TEXT NOT NULL DEFAULT 'new' CHECK (status IN ('new', 'seen', 'done', 'wontfix')),
  dev_notes           TEXT NOT NULL DEFAULT ''
);

CREATE INDEX feedback_received ON feedback (received_at);
CREATE INDEX feedback_status_received ON feedback (status, received_at);

-- Тижнева анонімна статистика: один рядок на (install, week), повторна відправка — upsert.
CREATE TABLE stats (
  install_id         TEXT NOT NULL,
  week               TEXT NOT NULL,     -- YYYY-MM-DD, початок тижня
  app_version        TEXT NOT NULL,
  active_days        INTEGER NOT NULL,
  minutes_per_day    REAL NOT NULL,
  opens_per_day      REAL NOT NULL,
  minutes_by_section TEXT NOT NULL,     -- JSON {розділ: хвилини}
  zvodka_runs        INTEGER NOT NULL,
  cost_usd           REAL NOT NULL,
  accepted_share     REAL,              -- 0…1 або NULL, якщо знахідок не було
  error_codes        TEXT NOT NULL,     -- JSON {код: кількість}
  received_at        TEXT NOT NULL,
  updated_at         TEXT NOT NULL,
  PRIMARY KEY (install_id, week)
);

CREATE INDEX stats_week ON stats (week);

-- Лічильники для rate limit за добу UTC. scope: feedback | feedback_all | stats; subject: install або '*'.
CREATE TABLE rate_counters (
  scope   TEXT NOT NULL,
  subject TEXT NOT NULL,
  day     TEXT NOT NULL,                -- YYYY-MM-DD (UTC)
  n       INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (scope, subject, day)
);
