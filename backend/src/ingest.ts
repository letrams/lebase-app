import {
  type Env,
  UUID_RE,
  base64ToBytes,
  charLength,
  error,
  json,
  secondsToUtcMidnight,
  utcDay,
} from "./util";

export const LIMITS = {
  textChars: 20_000,
  /** «Як відповісти» — @telegram чи пошта (необовʼязкове). */
  contactChars: 200,
  diagnosticsChars: 200_000,
  momentAnswerChars: 20_000,
  pngBytes: 6 * 1024 * 1024,
  bodyBytes: 10 * 1024 * 1024,
  feedbackPerInstallPerDay: 30,
  feedbackPerDay: 500,
  statsPerInstallPerDay: 10,
  /** Усього звітів статистики за добу: ключ аппки публічний, install id вигадує клієнт. */
  statsPerDay: 2000,
  statsMapKeys: 100,
  /** Тиждень звіту — не раніше стількох днів тому (черга аппки живе 14 днів) і не в майбутньому. */
  statsWeekMaxAgeDays: 35,
  /** Скільки днів тримати лічильники rate limit. */
  rateCounterDays: 7,
} as const;

const PNG_SIGNATURE = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
const KINDS = ["bug", "idea", "friction"] as const;
const SOURCES = ["window", "error", "moment", "crash"] as const;
const MAP_KEY_RE = /^[a-z_:]{1,40}$/;

class HttpError extends Error {
  constructor(
    readonly status: number,
    message: string,
  ) {
    super(message);
  }
}

const bad = (msg: string) => new HttpError(400, msg);
const tooLarge = (msg: string) => new HttpError(413, msg);

/** Читає тіло як JSON-об'єкт з перевіркою Content-Type і розміру. */
async function readJsonObject(request: Request): Promise<Record<string, unknown>> {
  const type = request.headers.get("Content-Type") ?? "";
  if (!/^application\/json\b/i.test(type)) throw new HttpError(415, "Content-Type має бути application/json");
  const declared = Number(request.headers.get("Content-Length") ?? "0");
  if (declared > LIMITS.bodyBytes) throw tooLarge("тіло завелике");
  const raw = await request.arrayBuffer();
  if (raw.byteLength > LIMITS.bodyBytes) throw tooLarge("тіло завелике");
  let parsed: unknown;
  try {
    parsed = JSON.parse(new TextDecoder().decode(raw));
  } catch {
    throw bad("тіло не є JSON");
  }
  if (!isObject(parsed)) throw bad("тіло має бути JSON-об'єктом");
  return parsed;
}

function isObject(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function str(o: Record<string, unknown>, key: string, max: number, opts: { allowEmpty?: boolean } = {}): string {
  const v = o[key];
  if (typeof v !== "string") throw bad(`${key}: очікується рядок`);
  if (!opts.allowEmpty && v.trim() === "") throw bad(`${key}: порожній`);
  if (charLength(v) > max) throw tooLarge(`${key}: довше за ${max} символів`);
  return v;
}

function optStr(o: Record<string, unknown>, key: string, max: number): string | null {
  if (o[key] === undefined || o[key] === null) return null;
  return str(o, key, max, { allowEmpty: true });
}

function oneOf<T extends string>(o: Record<string, unknown>, key: string, values: readonly T[]): T {
  const v = o[key];
  if (typeof v !== "string" || !values.includes(v as T)) throw bad(`${key}: одне з ${values.join("|")}`);
  return v as T;
}

function num(o: Record<string, unknown>, key: string, min: number, max: number, integer = false): number {
  const v = o[key];
  if (typeof v !== "number" || !Number.isFinite(v)) throw bad(`${key}: очікується число`);
  if (integer && !Number.isInteger(v)) throw bad(`${key}: очікується ціле число`);
  if (v < min || v > max) throw bad(`${key}: поза межами ${min}…${max}`);
  return v;
}

function numberMap(o: Record<string, unknown>, key: string, integer: boolean): Record<string, number> {
  const v = o[key];
  if (v === undefined || v === null) return {};
  if (!isObject(v)) throw bad(`${key}: очікується об'єкт`);
  const entries = Object.entries(v);
  if (entries.length > LIMITS.statsMapKeys) throw bad(`${key}: забагато ключів`);
  const out: Record<string, number> = {};
  for (const [k, val] of entries) {
    if (!MAP_KEY_RE.test(k)) throw bad(`${key}: недопустимий ключ «${k.slice(0, 50)}»`);
    if (typeof val !== "number" || !Number.isFinite(val) || val < 0) throw bad(`${key}.${k}: очікується невід'ємне число`);
    if (integer && !Number.isInteger(val)) throw bad(`${key}.${k}: очікується ціле число`);
    out[k] = val;
  }
  return out;
}

function isoDateTime(o: Record<string, unknown>, key: string): string {
  const v = str(o, key, 64);
  // Строгий ISO 8601: поле йде в MCP розробника, тож без довільного хвоста після «T».
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d{1,6})?)?(Z|[+-]\d{2}:?\d{2})?$/.test(v) || Number.isNaN(Date.parse(v)))
    throw bad(`${key}: очікується дата ISO 8601`);
  return v;
}

/** Версія чи збірка аппки: лише `[0-9A-Za-z.+-]`, до 40 символів (поле йде в MCP розробника). */
function versionStr(o: Record<string, unknown>, key: string): string {
  const v = str(o, key, 40);
  if (!/^[0-9A-Za-z.+-]{1,40}$/.test(v)) throw bad(`${key}: лише цифри, латиниця, «.», «+», «-»`);
  return v;
}

/** Перевірка ключа аппки та install id. Повертає Response з помилкою або install id. */
export async function authorizeApp(
  request: Request,
  env: Env,
  safeEqual: (a: string | null, b: string | undefined) => Promise<boolean>,
): Promise<Response | string> {
  if (!(await safeEqual(request.headers.get("X-Lebase-Key"), env.INGEST_KEY))) return error(401, "unauthorized");
  const install = request.headers.get("X-Lebase-Install") ?? "";
  if (!UUID_RE.test(install)) return error(400, "X-Lebase-Install: очікується uuid");
  return install.toLowerCase();
}

/** Резерв одного місця в лічильнику: збільшує n, лише якщо n < cap; повертає рядок, якщо місце є. Атомарно в D1 —
 *  паралельні запити не проскочать повз ліміт, як було з «прочитати, потім збільшити». */
function reserveStatement(env: Env, scope: string, subject: string, day: string, cap: number): D1PreparedStatement {
  return env.DB.prepare(
    "INSERT INTO rate_counters (scope, subject, day, n) VALUES (?, ?, ?, 1) " +
      "ON CONFLICT (scope, subject, day) DO UPDATE SET n = n + 1 WHERE n < ? RETURNING n",
  ).bind(scope, subject, day, cap);
}

function refundStatement(env: Env, scope: string, subject: string, day: string): D1PreparedStatement {
  return env.DB.prepare("UPDATE rate_counters SET n = n - 1 WHERE scope = ? AND subject = ? AND day = ? AND n > 0")
    .bind(scope, subject, day);
}

type Counter = { scope: string; subject: string; cap: number };

/** Резервує місце в усіх лічильниках разом; якщо бодай один повний — повертає взяте і false. */
async function reserve(env: Env, day: string, counters: Counter[]): Promise<boolean> {
  const results = await env.DB.batch(counters.map((c) => reserveStatement(env, c.scope, c.subject, day, c.cap)));
  const got = results.map((r) => (r.results?.length ?? 0) > 0);
  if (got.every(Boolean)) return true;
  const taken = counters.filter((_, i) => got[i]);
  if (taken.length) await env.DB.batch(taken.map((c) => refundStatement(env, c.scope, c.subject, day)));
  return false;
}

async function refund(env: Env, day: string, counters: Counter[]): Promise<void> {
  await env.DB.batch(counters.map((c) => refundStatement(env, c.scope, c.subject, day)));
}

/** Старі лічильники — геть, щоб таблиця не росла з кожним новим install id. */
function pruneStatement(env: Env, day: string): D1PreparedStatement {
  const cutoff = utcDay(new Date(Date.parse(`${day}T00:00:00Z`) - LIMITS.rateCounterDays * 86_400_000));
  return env.DB.prepare("DELETE FROM rate_counters WHERE day < ?").bind(cutoff);
}

function tooMany(): Response {
  const retry = secondsToUtcMidnight();
  return error(429, "забагато запитів, спробуйте пізніше", { "Retry-After": String(retry) });
}

function withHttpErrors(fn: () => Promise<Response>): Promise<Response> {
  return fn().catch((e: unknown) => {
    if (e instanceof HttpError) return error(e.status, e.message);
    throw e;
  });
}

interface FeedbackRow {
  id: string;
  install_id: string;
  received_at: string;
}

async function existingFeedback(env: Env, id: string): Promise<FeedbackRow | null> {
  return env.DB.prepare("SELECT id, install_id, received_at FROM feedback WHERE id = ?").bind(id).first<FeedbackRow>();
}

function sameFeedbackResult(row: FeedbackRow, install: string): Response {
  if (row.install_id !== install) return error(409, "id вже використано");
  return json({ id: row.id, received_at: row.received_at });
}

export function handleFeedback(request: Request, env: Env, install: string): Promise<Response> {
  return withHttpErrors(async () => {
    const body = await readJsonObject(request);

    const idRaw = body.id;
    if (typeof idRaw !== "string" || !UUID_RE.test(idRaw)) throw bad("id: очікується uuid");
    const id = idRaw.toLowerCase();

    // Повтор того самого відгуку — той самий результат, без дубля і без лічильника.
    const prior = await existingFeedback(env, id);
    if (prior) return sameFeedbackResult(prior, install);

    const kind = oneOf(body, "kind", KINDS);
    const source = oneOf(body, "source", SOURCES);
    const text = str(body, "text", LIMITS.textChars, { allowEmpty: true });
    const diagnostics = optStr(body, "diagnostics", LIMITS.diagnosticsChars);
    const contactRaw = optStr(body, "contact", LIMITS.contactChars);
    const contact = contactRaw && contactRaw.trim() ? contactRaw.trim() : null;
    const appVersion = versionStr(body, "app_version");
    const build = versionStr(body, "build");
    const createdAt = isoDateTime(body, "created_at");

    let momentQuestion: string | null = null;
    let momentAnswer: string | null = null;
    if (body.moment !== undefined && body.moment !== null) {
      if (!isObject(body.moment)) throw bad("moment: очікується об'єкт або null");
      momentQuestion = str(body.moment, "question", 200);
      momentAnswer = str(body.moment, "answer", LIMITS.momentAnswerChars, { allowEmpty: true });
    }
    if (text.trim() === "" && !momentAnswer?.trim()) throw bad("text: порожній");

    let png: Uint8Array | null = null;
    let redacted: number | null = null;
    if (body.screenshot !== undefined && body.screenshot !== null) {
      if (!isObject(body.screenshot)) throw bad("screenshot: очікується об'єкт або null");
      const b64 = body.screenshot.png_base64;
      if (typeof b64 !== "string" || b64 === "") throw bad("screenshot.png_base64: очікується рядок base64");
      if (b64.length > Math.ceil((LIMITS.pngBytes * 4) / 3) + 1024) throw tooLarge("скріншот більший за 6 МБ");
      png = base64ToBytes(b64);
      if (!png) throw bad("screenshot.png_base64: не base64");
      if (png.byteLength > LIMITS.pngBytes) throw tooLarge("скріншот більший за 6 МБ");
      if (png.byteLength < PNG_SIGNATURE.length || PNG_SIGNATURE.some((b, i) => png![i] !== b)) {
        throw bad("screenshot: не PNG");
      }
      redacted = num(body.screenshot, "redacted", 0, 10_000, true);
    }

    const day = utcDay();
    const counters: Counter[] = [
      { scope: "feedback", subject: install, cap: LIMITS.feedbackPerInstallPerDay },
      { scope: "feedback_all", subject: "*", cap: LIMITS.feedbackPerDay },
    ];
    if (!(await reserve(env, day, counters))) return tooMany();

    const shotKey = png ? `feedback/${id}.png` : null;
    if (png && shotKey) {
      await env.SHOTS.put(shotKey, png, {
        httpMetadata: { contentType: "image/png" },
        customMetadata: { install, redacted: String(redacted ?? 0) },
      });
    }

    const receivedAt = new Date().toISOString();
    const insert = env.DB.prepare(
      `INSERT INTO feedback (id, install_id, kind, text, source, moment_question, moment_answer, diagnostics,
         screenshot_key, screenshot_redacted, app_version, build, created_at, received_at, contact)
       VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
       ON CONFLICT (id) DO NOTHING`,
    ).bind(
      id, install, kind, text, source, momentQuestion, momentAnswer, diagnostics,
      shotKey, redacted, appVersion, build, createdAt, receivedAt, contact,
    );
    const [inserted] = await env.DB.batch([insert, pruneStatement(env, day)]);

    if ((inserted?.meta.changes ?? 0) === 0) {
      // Паралельний дубль устиг першим — повертаємо його результат і місце в лічильниках.
      await refund(env, day, counters);
      const row = await existingFeedback(env, id);
      if (row) return sameFeedbackResult(row, install);
    }
    return json({ id, received_at: receivedAt });
  });
}

export function handleStats(request: Request, env: Env, install: string): Promise<Response> {
  return withHttpErrors(async () => {
    const body = await readJsonObject(request);

    const appVersion = versionStr(body, "app_version");
    const week = str(body, "week", 10);
    if (!/^\d{4}-\d{2}-\d{2}$/.test(week) || Number.isNaN(Date.parse(`${week}T00:00:00Z`))) {
      throw bad("week: очікується YYYY-MM-DD");
    }
    // Тиждень поза вікном (майбутній чи давній) зсунув би справжні тижні зі stats_summary.
    const weekMs = Date.parse(`${week}T00:00:00Z`);
    const nowMs = Date.now();
    if (weekMs > nowMs + 86_400_000 || weekMs < nowMs - LIMITS.statsWeekMaxAgeDays * 86_400_000) {
      throw bad(`week: поза вікном (останні ${LIMITS.statsWeekMaxAgeDays} днів)`);
    }
    // Аппка шле понеділок свого тижня; інші дні стали б окремими «тижнями» і витіснили справжні зі stats_summary.
    if (new Date(weekMs).getUTCDay() !== 1) throw bad("week: очікується понеділок (початок тижня)");
    const activeDays = num(body, "active_days", 0, 7, true);
    const minutesPerDay = num(body, "minutes_per_day", 0, 1440);
    const opensPerDay = num(body, "opens_per_day", 0, 100_000);
    const minutesBySection = numberMap(body, "minutes_by_section", false);
    const zvodkaRuns = num(body, "zvodka_runs", 0, 1_000_000, true);
    const costUsd = num(body, "cost_usd", 0, 1_000_000);
    const acceptedShare = body.accepted_share === null || body.accepted_share === undefined
      ? null
      : num(body, "accepted_share", 0, 1);
    const errorCodes = numberMap(body, "error_codes", true);
    // MAIN-02i (21.11): необов'язкові — старі версії аппки не шлють.
    const optInt = (key: string): number | null =>
      body[key] === null || body[key] === undefined ? null : num(body, key, 0, 100_000, true);
    const tailsClosed = optInt("tails_closed");
    const tailsWithAgent = optInt("tails_closed_with_agent");
    if (tailsClosed !== null && tailsWithAgent !== null && tailsWithAgent > tailsClosed) {
      throw bad("tails_closed_with_agent: більше за tails_closed");
    }

    const day = utcDay();
    const counters: Counter[] = [
      { scope: "stats", subject: install, cap: LIMITS.statsPerInstallPerDay },
      { scope: "stats_all", subject: "*", cap: LIMITS.statsPerDay },
    ];
    if (!(await reserve(env, day, counters))) return tooMany();

    const now = new Date().toISOString();
    await env.DB.batch([
      env.DB.prepare(
        `INSERT INTO stats (install_id, week, app_version, active_days, minutes_per_day, opens_per_day,
           minutes_by_section, zvodka_runs, cost_usd, accepted_share, error_codes, tails_closed, tails_closed_with_agent,
           received_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT (install_id, week) DO UPDATE SET
           app_version = excluded.app_version, active_days = excluded.active_days,
           minutes_per_day = excluded.minutes_per_day, opens_per_day = excluded.opens_per_day,
           minutes_by_section = excluded.minutes_by_section, zvodka_runs = excluded.zvodka_runs,
           cost_usd = excluded.cost_usd, accepted_share = excluded.accepted_share,
           error_codes = excluded.error_codes, tails_closed = excluded.tails_closed,
           tails_closed_with_agent = excluded.tails_closed_with_agent, updated_at = excluded.updated_at`,
      ).bind(
        install, week, appVersion, activeDays, minutesPerDay, opensPerDay,
        JSON.stringify(minutesBySection), zvodkaRuns, costUsd, acceptedShare, JSON.stringify(errorCodes), tailsClosed, tailsWithAgent,
        now, now,
      ),
      pruneStatement(env, day),
    ]);
    return json({ ok: true });
  });
}
