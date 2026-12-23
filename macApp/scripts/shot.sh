#!/bin/sh
# Знімок лише вікна Lebase (не всього екрана): scripts/shot.sh <out.png> [назва вікна, типово «Lebase»]
OUT="$1"; TITLE="${2:-Lebase}"
ID=$(swift - "$TITLE" <<'SW' 2>/dev/null
import CoreGraphics
let title = CommandLine.arguments[1]
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
if let w = list.first(where: { ($0["kCGWindowOwnerName"] as? String) == "Lebase" && (($0["kCGWindowName"] as? String) ?? "") == title && ($0["kCGWindowLayer"] as? Int) == 0 }) {
    print(w["kCGWindowNumber"] as! Int)
}
SW
)
[ -n "$ID" ] || { echo "вікно «$TITLE» не знайдено"; exit 1; }
screencapture -x -o -l "$ID" "$OUT" && echo "$OUT"
