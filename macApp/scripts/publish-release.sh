#!/bin/sh
# Публікація оновлення для Sparkle (docs/specs/updates.md, «Реліз»). Після `make release` (підпис + нотаризація → .build/Lebase.zip).
#
#   ./scripts/publish-release.sh            стабільний канал
#   CHANNEL=beta ./scripts/publish-release.sh
#   CRITICAL=1 REASON="Виправляє втрату задач у Хвостах…" ./scripts/publish-release.sh
#                                           MAIN-11c: критичне — ставиться без «Пізніше», і в режимі «вручну»
#
# Що робить: підписує zip ключем EdDSA з Keychain (generate_keys --account lebase; приватного ключа в репо немає),
# кладе zip у GitHub Release репо $RELEASES, дописує пункт в releases/appcast.xml і release-<build>.json (API модулів, «Що нового»
# з розділу версії в CHANGELOG.md) — їх роздає GitHub Pages: https://<owner>.github.io/<repo>/releases/appcast.xml (= SUFeedURL в Info.plist).
set -e
cd "$(dirname "$0")/.."
RELEASES="${RELEASES:-letrams/lebase-app}"
CHANNEL="${CHANNEL:-stable}"
CRITICAL="${CRITICAL:-0}"
REASON="${REASON:-}"
BIN=".build/artifacts/sparkle/Sparkle/bin"
WORK="../releases"

ZIP=".build/Lebase.zip"
APP=".build/Lebase.app"
test -f "$ZIP" || { echo "немає $ZIP — спершу make release"; exit 1; }
spctl -a -vv "$APP" 2>&1 | grep -q "source=Notarized Developer ID" || { echo "$APP не нотаризовано — make release"; exit 1; }
test -z "$(git status --porcelain)" || { echo "робоче дерево брудне — спершу коміт"; exit 1; }

VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$APP/Contents/Info.plist")"
MINOS="$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$APP/Contents/Info.plist")"
API="$(sed -n 's/.*public static let version = \([0-9]*\).*/\1/p' Sources/ZvodCore/Modules.swift | head -1)"
TAG="v$VERSION"; [ "$CHANNEL" = "beta" ] && TAG="v$VERSION-beta.$BUILD"
ASSET="Lebase-$VERSION-$BUILD.zip"
python3 -I scripts/changelog.py json "$VERSION" .build/release-notes.json || { echo "у CHANGELOG.md немає розділу $VERSION — make release"; exit 1; }

if [ "$CRITICAL" = "1" ] && [ -z "$REASON" ]; then echo "CRITICAL=1 без REASON — одним-двома реченнями, що виправляє"; exit 1; fi
echo "→ $VERSION ($BUILD), канал $CHANNEL, API модулів v$API$( [ "$CRITICAL" = "1" ] && echo ", КРИТИЧНЕ" )"
SIG="$("$BIN/sign_update" --account lebase "$ZIP")"    # sparkle:edSignature="…" length="…"
test -n "$SIG" || { echo "sign_update не підписав — ключа немає в Keychain?"; exit 1; }

test -f "$WORK/appcast.xml" || { echo "немає $WORK/appcast.xml"; exit 1; }
cp "$ZIP" ".build/$ASSET"
# DIST-01: DMG для першого встановлення — у той самий реліз (є, якщо make release його зібрав).
DMG=".build/Lebase-$VERSION.dmg"
[ -f "$DMG" ] || echo "увага: немає $DMG — реліз піде без DMG (make dmg)"
git push -q origin HEAD   # тег релізу — на коміті, з якого зібрано
gh release create "$TAG" ".build/$ASSET" $( [ -f "$DMG" ] && echo "$DMG" ) --repo "$RELEASES" --target "$(git rev-parse HEAD)" --title "Lebase $VERSION" --notes "$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("summary") or "")' .build/release-notes.json)" \
    $( [ "$CHANNEL" = "beta" ] && echo --prerelease )
URL="https://github.com/$RELEASES/releases/download/$TAG/$ASSET"

python3 -I - "$WORK" "$VERSION" "$BUILD" "$API" "$CHANNEL" "$URL" "$SIG" "$MINOS" .build/release-notes.json "$CRITICAL" "$REASON" <<'PY'
import json, sys, datetime, re, html
work, version, build, api, channel, url, sig, minos, src, critical, reason = sys.argv[1:]
rel = json.load(open(src))
today = datetime.date.today().isoformat()
out = {"version": version, "build": build, "released": rel.get("released") or today, "summary": rel.get("summary"),
       "module_api": int(api), "breaking": rel.get("breaking", []), "notes": rel.get("notes", []), "fixed": rel.get("fixed", []), "changed": rel.get("changed", [])}
if critical == "1":   # MAIN-11c: аппка вірить цьому лише з підписом (.sig нижче)
    out["critical"] = True
    out["reason"] = reason
json.dump(out, open(f"{work}/release-{build}.json", "w"), ensure_ascii=False, indent=2)
pub = datetime.datetime.now(datetime.timezone.utc).strftime("%a, %d %b %Y %H:%M:%S +0000")
chan = "\n      <sparkle:channel>beta</sparkle:channel>" if channel == "beta" else ""
if critical == "1": chan += "\n      <sparkle:criticalUpdate/>"
desc = html.escape(rel.get("summary") or "")
item = f"""    <item>
      <title>Lebase {version}</title>
      <pubDate>{pub}</pubDate>
      <sparkle:version>{build}</sparkle:version>
      <sparkle:shortVersionString>{version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>{minos}</sparkle:minimumSystemVersion>{chan}
      <description><![CDATA[{desc}]]></description>
      <enclosure url="{url}" {sig} type="application/octet-stream"/>
    </item>
"""
p = f"{work}/appcast.xml"
s = open(p).read()
s = re.sub(r"(<title>Lebase</title>\n)", lambda m: m.group(1) + item, s, count=1)
open(p, "w").write(s)
PY

# Опис релізу підписує той самий ключ, що й архів: аппка без підпису йому не вірить (Updates.swift, UpdateRelease.verified).
JSIG="$("$BIN/sign_update" --account lebase "$WORK/release-$BUILD.json" | sed -nE 's/.*sparkle:edSignature="([^"]+)".*/\1/p')"
test -n "$JSIG" || { echo "sign_update не підписав release-$BUILD.json"; exit 1; }
printf '%s' "$JSIG" > "$WORK/release-$BUILD.json.sig"

git add "$WORK" && git commit -qm "Lebase $VERSION ($BUILD, $CHANNEL)"
git push -q origin HEAD
echo "опубліковано: $URL"
