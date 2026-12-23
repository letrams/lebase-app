#!/bin/sh
# Збирає .build/Lebase.app з SwiftPM-бінаря (таргет Zvod). Бандл потрібен для menu bar, TCC-дозволів і launchd.
set -e
CONFIG="${1:-debug}"
cd "$(dirname "$0")/.."
# Реліз: без шляхів машини, на якій збирали (#file, налагоджувальні символи).
MAP=""; [ "$CONFIG" = "release" ] && MAP="-Xswiftc -file-prefix-map -Xswiftc $PWD=."
swift build -c "$CONFIG" $MAP --product Zvod 2>&1 | grep -v "^\[" | grep -v "warning: 'zvod'" || true
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Zvod"
test -x "$BIN" || { echo "бінаря немає: $BIN"; exit 1; }
APP=".build/Lebase.app"
rm -rf "$APP" .build/Zvod.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Lebase"
# lebase-mcp: MCP-сервер аппки для агента (docs/specs/lebase-mcp.md) — поруч з бінарем, аппка дає його `claude -p`.
swift build -c "$CONFIG" $MAP --product LebaseMCP 2>&1 | grep -v "^\[" || true
cp "$(swift build -c "$CONFIG" --show-bin-path)/LebaseMCP" "$APP/Contents/MacOS/lebase-mcp"
# lebase-script: помічник скриптів синку модулів (docs/specs/module-scripts.md) — JavaScriptCore, виклики виконує аппка.
swift build -c "$CONFIG" $MAP --product LebaseScript 2>&1 | grep -v "^\[" || true
cp "$(swift build -c "$CONFIG" --show-bin-path)/LebaseScript" "$APP/Contents/MacOS/lebase-script"
[ "$CONFIG" = "release" ] && strip -S "$APP"/Contents/MacOS/*
cp Support/Info.plist "$APP/Contents/Info.plist"
# Версія — з файлу VERSION, номер збірки — 600 + кількість комітів (лише зростає; Sparkle порівнює саме його).
# 600 — бо історію до відкриття коду не перенесено, а остання збірка звідти — 582. versioning.md.
PL="$APP/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$(tr -d ' \n' < VERSION)" "$PL"
plutil -replace CFBundleVersion -string "$((600 + $(git rev-list --count HEAD 2>/dev/null || echo 0)))" "$PL"
if [ "$CONFIG" = "debug" ]; then plutil -replace LebaseBuildLabel -string "$(tr -d ' \n' < VERSION)-dev · $(git rev-parse --short HEAD 2>/dev/null)" "$PL"; fi
# «Що нового» (MAIN-11b) — розділ CHANGELOG.md цієї версії; ще не випущена — «Наступна».
V="$(tr -d ' \n' < VERSION)"
python3 -I scripts/changelog.py json "$V" "$APP/Contents/Resources/whatsnew.json" 2>/dev/null \
    || python3 -I scripts/changelog.py json Наступна "$APP/Contents/Resources/whatsnew.json"
# Бекенд відгуків і статистики (DevSender): адреса й ключ — з Support/backend.local (не в git). Немає файлу — відгук іде issue в браузері.
if [ -f Support/backend.local ]; then
    . ./Support/backend.local
    [ -n "$LEBASE_BACKEND_URL" ] && plutil -replace LebaseBackendURL -string "$LEBASE_BACKEND_URL" "$PL"
    [ -n "$LEBASE_INGEST_KEY" ] && plutil -replace LebaseIngestKey -string "$LEBASE_INGEST_KEY" "$PL"
fi
# Sparkle (оновлення, updates.md): фреймворк поруч у Contents/Frameworks, rpath — @executable_path/../Frameworks.
mkdir -p "$APP/Contents/Frameworks"
ditto "$(swift build -c "$CONFIG" --show-bin-path)/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# SET-03e: помічник входу в Telegram (Telethon), запускається через uv run / python3 -I.
cp Support/telegram-login.py "$APP/Contents/Resources/telegram-login.py"
if [ -d Support/Fonts ]; then cp -R Support/Fonts "$APP/Contents/Resources/Fonts"; fi
printf 'APPL????' > "$APP/Contents/PkgInfo"
codesign --force --sign - --identifier dev.letrams.lebase.mcp "$APP/Contents/MacOS/lebase-mcp" 2>/dev/null
codesign --force --sign - --identifier dev.letrams.lebase.script "$APP/Contents/MacOS/lebase-script" 2>/dev/null
codesign --force --sign - "$APP/Contents/Frameworks/Sparkle.framework" 2>/dev/null
codesign --force --sign - --identifier dev.letrams.lebase "$APP" 2>/dev/null
echo "$APP"
