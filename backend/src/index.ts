// Бекенд Lebase: відгуки розробнику і тижнева анонімна статистика від аппки + MCP для розробника.
import { authorizeApp, handleFeedback, handleStats } from "./ingest";
import { handleMcp, mcpMethodNotAllowed } from "./mcp";
import { type Env, error, json, safeEqual } from "./util";

export type { Env };

async function route(request: Request, env: Env): Promise<Response> {
  const { pathname } = new URL(request.url);
  const method = request.method;

  if (pathname === "/v1/health") {
    return method === "GET" || method === "HEAD" ? json({ ok: true }) : error(405, "лише GET", { Allow: "GET" });
  }

  if (pathname === "/v1/feedback" || pathname === "/v1/stats") {
    if (method !== "POST") return error(405, "лише POST", { Allow: "POST" });
    const install = await authorizeApp(request, env, safeEqual);
    if (install instanceof Response) return install;
    return pathname === "/v1/feedback" ? handleFeedback(request, env, install) : handleStats(request, env, install);
  }

  if (pathname === "/mcp") {
    if (method !== "POST") return mcpMethodNotAllowed();
    const auth = request.headers.get("Authorization") ?? "";
    const token = /^Bearer\s+(.+)$/i.exec(auth)?.[1]?.trim() ?? null;
    if (!(await safeEqual(token, env.ADMIN_TOKEN))) {
      return error(401, "unauthorized", { "WWW-Authenticate": 'Bearer realm="lebase-feedback"' });
    }
    return handleMcp(request, env);
  }

  return error(404, "not found");
}

export default {
  async fetch(request, env): Promise<Response> {
    try {
      return await route(request, env);
    } catch (e) {
      console.error("unhandled", e instanceof Error ? (e.stack ?? e.message) : e);
      return error(500, "internal error");
    }
  },
} satisfies ExportedHandler<Env>;
