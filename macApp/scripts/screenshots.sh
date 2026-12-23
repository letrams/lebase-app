#!/bin/bash
# Знімки для README (`make screenshots`): демо-база, світла тема, одна ширина вікна → docs/screenshots/.
# Закриває запущену Lebase: dev-збірка і звичайна аппка ділять налаштування (UserDefaults dev.letrams.lebase).
# Тему і розмір головного вікна повертає як були; якщо до запуску працювала /Applications/Lebase.app — відкриває її знову.
set -euo pipefail
cd "$(dirname "$0")/.."

SANDBOX="${SANDBOX:-$HOME/Projects/lebase-sandbox}"
OUT="$(cd .. && pwd)/docs/screenshots"
APP="$PWD/.build/Lebase.app"
DOM=dev.letrams.lebase
W=1280; H=780

[ -d "$APP" ] || { echo "Немає $APP — спершу make app"; exit 1; }
mkdir -p "$OUT"

was_running=0; pgrep -x Lebase >/dev/null && was_running=1
theme=$(defaults read $DOM appTheme 2>/dev/null || true)
frame=$(defaults read $DOM "NSWindow Frame ZvodMain" 2>/dev/null || true)

quit() {
    pkill -x Lebase 2>/dev/null || true
    for _ in $(seq 1 30); do pgrep -x Lebase >/dev/null || break; sleep 0.3; done
    sleep 0.5
}
restore() {
    quit
    if [ -n "$theme" ]; then defaults write $DOM appTheme "$theme"; else defaults delete $DOM appTheme 2>/dev/null || true; fi
    if [ -n "$frame" ]; then defaults write $DOM "NSWindow Frame ZvodMain" "$frame"; fi
    if [ "$was_running" = 1 ] && [ -d /Applications/Lebase.app ]; then env -u CLAUDE_CONFIG_DIR -u CLAUDECODE open -g /Applications/Lebase.app; fi
}
trap restore EXIT

# Без CLAUDE_CONFIG_DIR / CLAUDECODE сесії, з якої запускаємо (див. make run-sandbox).
launch() { env -u CLAUDE_CONFIG_DIR -u CLAUDECODE open "$@"; }
# lebase:// — саме в цю збірку, не в /Applications.
go() { launch -g -a "$APP" "$1"; sleep "${2:-1.5}"; }
enc() { python3 -I -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$1"; }
shot() {
    rm -f "$OUT/$2.png"
    go "lebase://debug/snapshot?view=$1&out=$(enc "$OUT/$2.png")" 2
    [ -s "$OUT/$2.png" ] || { echo "Не знявся: $2"; exit 1; }
    echo "✓ $2.png"
}

python3 -I scripts/make-sandbox.py --path "$SANDBOX" --reset >/dev/null
quit
defaults write $DOM appTheme light
launch "$APP" --args --lebase "$SANDBOX" --window
sleep 5
go "lebase://debug/size?w=$W&h=$H" 2

go "lebase://open/today" 2;     shot window today
go "lebase://zvodka" 2;         shot window collection
go "lebase://open/tails" 2;     shot window tails
go "lebase://thread?task=$(enc "ревʼю архітектури модуля")" 3; shot window tail-thread
go "lebase://settings/sources" 3; shot settings sources
go "lebase://debug/notch?state=asks&expand=1" 2; shot notch notch
