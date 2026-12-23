#!/usr/bin/env python3
"""docs/modules-api.md → Sources/ZvodCore/ModuleAPIDocText.swift (`ModuleAPIDoc.markdown`).

Документ — єдине джерело правди про модулі: `ModuleAPI.spec` і скіл `lebase-module` (вбудований плагін `AgentPlugin`) аппка бере з його
блоків `<!-- agent:… -->` (розбір — `ModuleAPIDoc` у ядрі). Тест `ModuleAPIDocTests` падає, якщо файл відстав.
Запуск: make module-api
"""
import pathlib
import sys

root = pathlib.Path(__file__).resolve().parent.parent
doc = (root.parent / "docs/modules-api.md").read_text(encoding="utf-8")
out = root / "Sources/ZvodCore/ModuleAPIDocText.swift"

# Сирий рядок Swift: стільки «#», щоб ні закриття, ні інтерполяція не трапились у тексті.
n = 1
while ('"""' + "#" * n) in doc or ("\\" + "#" * n) in doc:
    n += 1
h = "#" * n
body = doc if doc.endswith("\n") else doc + "\n"
swift = (
    "// Згенеровано scripts/gen-module-api.py з docs/modules-api.md — руками не правити, запуск: make module-api.\n\n"
    "extension ModuleAPIDoc {\n"
    f"    public static let markdown = {h}\"\"\"\n{body}\"\"\"{h}\n"
    "}\n"
)
if out.exists() and out.read_text(encoding="utf-8") == swift:
    sys.exit(0)
out.write_text(swift, encoding="utf-8")
print(f"оновлено {out.relative_to(root)}")
