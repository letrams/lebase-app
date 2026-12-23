#!/usr/bin/env python3
"""Скільки коштує і скільки контексту бере кожен тип запуску агента — з `.lebase/runs/*.jsonl` бази.

Для кожного запуску: стартовий контекст (вхід першого повідомлення моделі = системний промпт, інструменти, скіли,
CLAUDE.md і промпт задачі), скільки інструментів / MCP-серверів / скілів / плагінів бачив агент (подія init),
вартість ходу (`costUSD` футера — уже за хід, не за сесію), кроки. Групує за видом запуску; `custom` розбито за
маркером промпту (синк модуля, пропозиції inbox, джерела, вільний текст).
Конектори claude.ai підключаються асинхронно — у `init` їх може ще не бути, тож «інстр.» і «MCP» — нижня межа;
надійніша міра — контекст старту.

Запуск: make agent-usage [ARGS="--days 7 --base ~/Projects/lebase-sandbox"]
"""
import argparse
import json
import pathlib
import statistics
from datetime import datetime, timedelta, timezone


def kind_tag(kind: dict) -> str:
    if not isinstance(kind, dict) or not kind:
        return "?"
    k = next(iter(kind))
    if k != "custom":
        return {"moduleChange": "module-change", "moduleCreate": "module-new"}.get(k, k)
    p = (kind["custom"] or {}).get("prompt", "")
    for marker, tag in [("[синк модуля ", "custom:module-sync"), ("[скинути прогрес модуля ", "custom:module-reset"),
                        ("[пропозиції inbox]", "custom:inbox-suggest"), ("[нове джерело]", "custom:source-search"),
                        ("[проба джерела]", "custom:source-probe")]:
        if p.startswith(marker):
            return tag
    return "custom:free"


def parse(path: pathlib.Path):
    run = end = init = first = None
    for line in path.open(encoding="utf-8", errors="replace"):
        try:
            o = json.loads(line)
        except ValueError:
            continue
        t = o.get("type")
        if t == "zvod_run":
            run = o.get("run", {})
        elif t == "zvod_end":
            end = o.get("run", {})
        elif t == "system" and o.get("subtype") == "init" and init is None:
            init = o
        elif t == "assistant" and first is None:
            first = (o.get("message") or {}).get("usage")
    if not run:
        return None
    r = {"tag": kind_tag((end or run).get("kind")), "started": run.get("startedAt", ""),
         "cost": (end or {}).get("costUSD"), "turns": (end or {}).get("turns"),
         "status": (end or {}).get("status", run.get("status"))}
    if first:
        r["ctx"] = sum(first.get(k, 0) or 0 for k in ("input_tokens", "cache_creation_input_tokens", "cache_read_input_tokens"))
    if init:
        for k in ("tools", "mcp_servers", "skills", "plugins"):
            v = init.get(k)
            r[k] = len(v) if isinstance(v, list) else None
        r["model"] = init.get("model")
    return r


def med(xs):
    xs = [x for x in xs if x is not None]
    return statistics.median(xs) if xs else None


def fmt(v, kind=""):
    if v is None:
        return "—"
    if kind == "k":
        return f"{v / 1000:.0f}k"
    if kind == "$":
        return f"${v:.2f}"
    return f"{v:g}" if isinstance(v, float) else str(v)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="~/Projects/lebase")
    ap.add_argument("--days", type=int, default=14)
    a = ap.parse_args()
    runs_dir = pathlib.Path(a.base).expanduser() / ".lebase" / "runs"
    since = (datetime.now(timezone.utc) - timedelta(days=a.days)).strftime("%Y-%m-%dT%H:%M:%SZ")
    rows = [r for p in sorted(runs_dir.glob("*.jsonl")) if (r := parse(p)) and r["started"] >= since]
    if not rows:
        print(f"Немає запусків за {a.days} дн. у {runs_dir}")
        return
    groups = {}
    for r in rows:
        groups.setdefault(r["tag"], []).append(r)
    head = ["вид", "n", "контекст старту", "інстр.", "MCP", "скіли", "плагіни", "кроки", "$ медіана", "$ разом", "модель"]
    table = []
    for tag, rs in sorted(groups.items(), key=lambda kv: -sum(r["cost"] or 0 for r in kv[1])):
        models = {r.get("model") for r in rs if r.get("model")}
        table.append([tag, str(len(rs)), fmt(med(r.get("ctx") for r in rs), "k"), fmt(med(r.get("tools") for r in rs)),
                      fmt(med(r.get("mcp_servers") for r in rs)), fmt(med(r.get("skills") for r in rs)),
                      fmt(med(r.get("plugins") for r in rs)), fmt(med(r.get("turns") for r in rs)),
                      fmt(med(r.get("cost") for r in rs), "$"), fmt(sum(r["cost"] or 0 for r in rs), "$"),
                      ", ".join(sorted(m.replace("claude-", "") for m in models))])
    total = sum(r["cost"] or 0 for r in rows)
    table.append(["разом", str(len(rows)), "", "", "", "", "", "", "", fmt(total, "$"), ""])
    w = [max(len(row[i]) for row in [head] + table) for i in range(len(head))]
    print(f"Запуски агента за {a.days} дн. ({runs_dir}); контекст старту — медіана, токени першого запиту\n")
    for row in [head] + table:
        print("  ".join(c.ljust(w[i]) if i in (0, 10) else c.rjust(w[i]) for i, c in enumerate(row)))


if __name__ == "__main__":
    main()
