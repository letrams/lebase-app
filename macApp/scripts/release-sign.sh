#!/bin/sh
# Підпис Developer ID і нотаризація .build/Lebase.app (docs/specs/versioning.md, «Підпис і нотаризація»).
# Викликає `make release` після збірки. Debug-збірки (`make app`) лишаються з ad-hoc підписом.
#
#   SIGN_ID         відбиток сертифіката «Developer ID Application» (за відбитком, бо сертифікат може лежати
#                   в кількох keychain — за назвою codesign каже «ambiguous»)
#   NOTARY_PROFILE  профіль notarytool у Keychain (`xcrun notarytool store-credentials <назва>`); секретів у репо немає
#   NOTARIZE=0      лише підписати й перевірити підпис, без відправки в Apple
set -e
cd "$(dirname "$0")/.."
APP=".build/Lebase.app"
ZIP=".build/Lebase.zip"
: "${SIGN_ID:?SIGN_ID не задано — відбиток Developer ID (security find-identity -v -p codesigning)}"
: "${NOTARY_PROFILE:=lebase}"
test -d "$APP" || { echo "немає $APP — спершу ./scripts/make-app.sh release"; exit 1; }

echo "→ 1/5 підпис ($SIGN_ID, hardened runtime)"
# Без розширених атрибутів (com.apple.provenance тощо): інакше zip несе їх як AppleDouble «._*», і «Утиліта архівів»
# на macOS 26 кладе «._Resources»… справжніми файлами в корінь Sparkle.framework → Gatekeeper: «unsealed contents
# present in the root directory of an embedded framework» (24.11, 0.9.5 не відкрився на чужому Mac).
xattr -cr "$APP"
# Вкладений бінар — lebase-mcp (MCP-сервер для агента): підписуємо його першим, потім бандл; без --deep.
codesign --force --options runtime --timestamp --identifier dev.letrams.lebase.mcp --sign "$SIGN_ID" "$APP/Contents/MacOS/lebase-mcp"
# lebase-script (помічник скриптів синку модулів) — так само, до бандла.
codesign --force --options runtime --timestamp --identifier dev.letrams.lebase.script --sign "$SIGN_ID" "$APP/Contents/MacOS/lebase-script"
# Sparkle (оновлення): вкладені частини фреймворку — знизу вгору, як радить Sparkle; Downloader.xpc — зі своїми entitlements.
SP="$APP/Contents/Frameworks/Sparkle.framework/Versions/B"
codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$SP/XPCServices/Installer.xpc"
codesign --force --options runtime --timestamp --preserve-metadata=entitlements --sign "$SIGN_ID" "$SP/XPCServices/Downloader.xpc"
codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$SP/Autoupdate"
codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$SP/Updater.app"
codesign --force --options runtime --timestamp --sign "$SIGN_ID" "$APP/Contents/Frameworks/Sparkle.framework"
# Застосунок — з entitlements (Календар macOS, SET-03p).
codesign --force --options runtime --timestamp --entitlements Support/Lebase.entitlements --identifier dev.letrams.lebase --sign "$SIGN_ID" "$APP"
codesign --verify --strict --verbose=2 "$APP"

if [ "${NOTARIZE:-1}" = "0" ]; then
    echo "NOTARIZE=0 — нотаризацію пропущено; $APP підписано, але Gatekeeper його ще не прийме"
    exit 0
fi

echo "→ 2/5 zip для notarytool"
rm -f "$ZIP"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$APP" "$ZIP"

echo "→ 3/5 notarytool submit --wait (профіль $NOTARY_PROFILE)"
OUT="$(xcrun notarytool submit "$ZIP" --keychain-profile "$NOTARY_PROFILE" --wait 2>&1)" || true
echo "$OUT"
if ! echo "$OUT" | grep -q "status: Accepted"; then
    ID="$(echo "$OUT" | awk '/^ *id:/ {print $2; exit}')"
    [ -n "$ID" ] && xcrun notarytool log "$ID" --keychain-profile "$NOTARY_PROFILE" || true
    echo "нотаризація не пройшла"
    exit 1
fi

echo "→ 4/5 stapler staple"
xcrun stapler staple "$APP"

echo "→ 5/5 spctl"
CHECK="$(spctl -a -vv "$APP" 2>&1)"
echo "$CHECK"
echo "$CHECK" | grep -q "source=Notarized Developer ID" || { echo "Gatekeeper не приймає аппку"; exit 1; }

# Фінальний zip — з уже «степлованої» аппки (його ж колись віддаємо Sparkle).
rm -f "$ZIP"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$APP" "$ZIP"
# Захист від повтору 24.11: у zip не має бути «._*» (AppleDouble).
if zipinfo -1 "$ZIP" | grep -q '/\._'; then echo "у $ZIP є файли «._*» — Gatekeeper на macOS 26 відхилить аппку"; exit 1; fi
echo "$ZIP"
