-- source: 'crash' (звіти про падіння, 17.11). CHECK у SQLite не змінити ALTER-ом — перебудова таблиці.
-- Без цієї міграції INSERT з source = 'crash' падає на CHECK, сервер віддає 500, аппка повторює до 14 днів.

CREATE TABLE feedback_new (
  id                  TEXT PRIMARY KEY,
  install_id          TEXT NOT NULL,
  kind                TEXT NOT NULL CHECK (kind IN ('bug', 'idea', 'friction')),
  text                TEXT NOT NULL,
  source              TEXT NOT NULL CHECK (source IN ('window', 'error', 'moment', 'crash')),
  moment_question     TEXT,
  moment_answer       TEXT,
  diagnostics         TEXT,
  screenshot_key      TEXT,
  screenshot_redacted INTEGER,
  app_version         TEXT NOT NULL,
  build               TEXT NOT NULL,
  created_at          TEXT NOT NULL,
  received_at         TEXT NOT NULL,
  status              TEXT NOT NULL DEFAULT 'new' CHECK (status IN ('new', 'seen', 'done', 'wontfix')),
  dev_notes           TEXT NOT NULL DEFAULT ''
);

INSERT INTO feedback_new SELECT * FROM feedback;
DROP TABLE feedback;
ALTER TABLE feedback_new RENAME TO feedback;

CREATE INDEX feedback_received ON feedback (received_at);
CREATE INDEX feedback_status_received ON feedback (status, received_at);
