import { env, exports } from "cloudflare:workers";

export const INGEST_KEY = "test-ingest-key";
export const ADMIN_TOKEN = "test-admin-token";

export { env };

export function call(path: string, init: RequestInit = {}): Promise<Response> {
  return exports.default.fetch(new Request(`https://lebase.test${path}`, init));
}

export function postApp(
  path: string,
  body: unknown,
  opts: { key?: string | null; install?: string | null; contentType?: string } = {},
): Promise<Response> {
  const headers: Record<string, string> = { "Content-Type": opts.contentType ?? "application/json" };
  const key = opts.key === undefined ? INGEST_KEY : opts.key;
  if (key !== null) headers["X-Lebase-Key"] = key;
  const install = opts.install === undefined ? crypto.randomUUID() : opts.install;
  if (install !== null) headers["X-Lebase-Install"] = install;
  return call(path, { method: "POST", headers, body: typeof body === "string" ? body : JSON.stringify(body) });
}

/** Найменший «PNG»: сигнатура + трохи байтів (сервер перевіряє лише сигнатуру). */
export const PNG_BYTES = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 0x49, 0x48, 0x44, 0x52]);

export function toBase64(bytes: Uint8Array): string {
  let s = "";
  for (const b of bytes) s += String.fromCharCode(b);
  return btoa(s);
}

export function feedback(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    id: crypto.randomUUID(),
    kind: "bug",
    text: "Збір падає на другому джерелі\nдеталі нижче",
    source: "window",
    moment: null,
    diagnostics: "macOS 27.0\nclaude 2.3.1",
    screenshot: null,
    app_version: "0.4.0",
    build: "6",
    created_at: "2026-11-17T12:00:00+02:00",
    ...overrides,
  };
}

/** Понеділок (UTC) тижня, зсунутого на `offset` тижнів від поточного, — YYYY-MM-DD. */
export function weekStart(offset = 0): string {
  const d = new Date();
  const monday = Date.UTC(d.getUTCFullYear(), d.getUTCMonth(), d.getUTCDate() - ((d.getUTCDay() + 6) % 7) + offset * 7);
  return new Date(monday).toISOString().slice(0, 10);
}

export function stats(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    app_version: "0.4.0",
    week: weekStart(),
    active_days: 5,
    minutes_per_day: 42,
    opens_per_day: 9,
    minutes_by_section: { today: 120, tails: 30, modules: 15 },
    zvodka_runs: 12,
    cost_usd: 4.2,
    accepted_share: 0.72,
    error_codes: { network: 1 },
    ...overrides,
  };
}

export async function mcp(body: unknown, token: string | null = ADMIN_TOKEN): Promise<Response> {
  const headers: Record<string, string> = {
    "Content-Type": "application/json",
    Accept: "application/json, text/event-stream",
  };
  if (token !== null) headers.Authorization = `Bearer ${token}`;
  return call("/mcp", { method: "POST", headers, body: JSON.stringify(body) });
}

let rpcId = 0;
export async function rpc(method: string, params?: unknown): Promise<any> {
  const res = await mcp({ jsonrpc: "2.0", id: ++rpcId, method, params });
  if (res.status !== 200) throw new Error(`MCP HTTP ${res.status}`);
  return res.json();
}
