#!/bin/sh
# DIST-01 (docs/specs/installer-dmg.md): Lebase-<версія>.dmg для першого встановлення — вікно 660 × 420, фон з
# Support/dmg, Lebase.app і посилання на «Програми» в підкладках, підпис Developer ID, нотаризація, staple.
# Викликає `make release` після підпису й нотаризації .app (або окремо `make dmg`). Zip для Sparkle — як був.
#
# Розкладку вікна пише dmgbuild (.DS_Store без Finder і AppleScript) — через `uv run`, нічого не встановлює глобально.
#   SIGN_ID         відбиток Developer ID (як у release-sign.sh)
#   NOTARY_PROFILE  профіль notarytool у Keychain
#   NOTARIZE=0      лише зібрати й підписати
set -e
cd "$(dirname "$0")/.."
APP=".build/Lebase.app"
OUTDIR=".build/dmg"
ASSETS="Support/dmg"
: "${SIGN_ID:?SIGN_ID не задано — відбиток Developer ID}"
: "${NOTARY_PROFILE:=lebase}"
test -d "$APP" || { echo "немає $APP — спершу make release"; exit 1; }
command -v uv >/dev/null || { echo "немає uv (brew install uv) — dmgbuild запускаємо через uv run"; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
DMG=".build/Lebase-$VERSION.dmg"
rm -rf "$OUTDIR"; mkdir -p "$OUTDIR"; rm -f "$DMG"

echo "→ 1/5 фон: light + @2x → background.tiff"
tiffutil -cathidpicheck "$ASSETS/dmg-background-light.png" "$ASSETS/dmg-background-light@2x.png" -out "$OUTDIR/background.tiff" >/dev/null

echo "→ 2/5 DMG (dmgbuild)"
cat > "$OUTDIR/settings.py" <<EOF
import os.path
app = "$PWD/$APP"
files = [app]
symlinks = {"Applications": "/Applications"}
hide_extensions = ["Lebase.app"]
icon_locations = {"Lebase.app": (165, 215), "Applications": (495, 215)}
background = "$PWD/$OUTDIR/background.tiff"
window_rect = ((200, 120), (660, 448))   # 420 вмісту + ≈ 28 заголовок (installer-dmg.md)
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
icon_size = 128
text_size = 13
format = "UDZO"
EOF
uv run --quiet --with dmgbuild dmgbuild -s "$OUTDIR/settings.py" "Lebase" "$DMG"

echo "→ 3/5 підпис DMG"
codesign --force --timestamp --sign "$SIGN_ID" "$DMG"
codesign --verify --verbose=2 "$DMG"

if [ "${NOTARIZE:-1}" = "0" ]; then echo "NOTARIZE=0 — $DMG підписано, без нотаризації"; exit 0; fi

echo "→ 4/5 notarytool submit --wait"
OUT="$(xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)" || true
echo "$OUT"
if ! echo "$OUT" | grep -q "status: Accepted"; then
    ID="$(echo "$OUT" | awk '/^ *id:/ {print $2; exit}')"
    [ -n "$ID" ] && xcrun notarytool log "$ID" --keychain-profile "$NOTARY_PROFILE" || true
    echo "нотаризація DMG не пройшла"; exit 1
fi
xcrun stapler staple "$DMG"

echo "→ 5/5 spctl"
CHECK="$(spctl -a -t open --context context:primary-signature -vv "$DMG" 2>&1)"
echo "$CHECK"
echo "$CHECK" | grep -q "source=Notarized Developer ID" || { echo "Gatekeeper не приймає DMG"; exit 1; }
echo "$DMG"
