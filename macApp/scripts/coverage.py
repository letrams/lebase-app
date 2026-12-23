#!/usr/bin/env python3
"""Покриття рядків ZvodCore з JSON llvm-cov, який пише `swift test --enable-code-coverage`.

Використання: scripts/coverage.py <шлях до codecov/*.json> [--all]
"""
import json
import sys

path = sys.argv[1]
show_all = "--all" in sys.argv
rows = []
for f in json.load(open(path))["data"][0]["files"]:
    name = f["filename"]
    if "/Sources/ZvodCore/" not in name:
        continue
    s = f["summary"]["lines"]
    rows.append((name.split("/Sources/")[1], s["covered"], s["count"]))

covered = sum(r[1] for r in rows)
total = sum(r[2] for r in rows)
rows.sort(key=lambda r: r[1] / max(r[2], 1))
for name, c, t in rows if show_all else rows[:12]:
    print(f"{100 * c / max(t, 1):5.0f} %  {name:42} {c}/{t}")
if not show_all and len(rows) > 12:
    print(f"   … ще {len(rows) - 12} файлів (make coverage ARGS=--all)")
print(f"\nZvodCore: {covered}/{total} рядків = {100 * covered / max(total, 1):.1f} %  ·  UI (Sources/Zvod) тестами не покрито")
