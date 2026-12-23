#!/bin/sh
# Перед збіркою релізу (make release; docs/specs/versioning.md): чисте дерево, CHANGELOG.md має що випускати.
# «## Наступна» з пунктами → «## <VERSION> — <дата>» і коміт «Release <VERSION>» (номер збірки — уже з ним).
# Розділ <VERSION> уже є (перезбірка тієї ж версії, напр. нотаризація впала) — нічого не міняє.
set -e
cd "$(dirname "$0")/.."
test -z "$(git status --porcelain)" || { echo "робоче дерево брудне — спершу коміт"; exit 1; }
V="$(tr -d ' \n' < VERSION)"
case "$(python3 -I scripts/changelog.py status "$V")" in
    next)
        python3 -I scripts/changelog.py cut "$V" "$(date +%F)"
        git add CHANGELOG.md
        git commit -q -m "Release $V"
        echo "CHANGELOG: ## Наступна → ## $V — $(date +%F), коміт «Release $V»" ;;
    next-no-summary) echo "у «## Наступна» немає підсумку — перший рядок під заголовком, одним реченням (його видно на картці версії)"; exit 1 ;;
    released) echo "CHANGELOG: $V уже випущено — перезбираю ту саму версію" ;;
    *) echo "у CHANGELOG.md порожня «## Наступна» — нічого випускати (або забули make bump?)"; exit 1 ;;
esac
