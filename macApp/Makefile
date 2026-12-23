.PHONY: build test coverage app run clean icon sandbox run-sandbox screenshots module-api agent-usage release publish bump dmg

build:
	swift build

# Окрема папка збірки для тестів + одна повторна спроба: нова система збірки SwiftPM (CLT, Swift 6.4) через раз
# губить плагін TestingMacros на інкрементальній збірці тестів; наступний прогін проходить.
# Тести — у фіксованому поясі (аппка бере системний, `Calendar.local`): очікувані «13:00» не залежать від того, де Mac.
test: export TZ = Europe/Kyiv
test:
	@swift test --scratch-path .build/tests $(ARGS) || { echo "↻ повтор (TestingMacros)"; swift test --scratch-path .build/tests $(ARGS); } \
		|| { echo "↻ чиста збірка тестів"; rm -rf .build/tests; swift test --scratch-path .build/tests $(ARGS); }

# Покриття рядків ZvodCore: тести з --enable-code-coverage (вивід тестів ховається, якщо пройшли), далі таблиця
# найменш покритих файлів. ARGS=--all — усі файли.
coverage:
	@$(MAKE) --no-print-directory test ARGS="--enable-code-coverage" > .build/coverage-test.log 2>&1 || { cat .build/coverage-test.log; exit 1; }
	@python3 -I scripts/coverage.py "$$(swift test --scratch-path .build/tests --show-codecov-path)" $(ARGS)

app:
	./scripts/make-app.sh debug

# Реліз: збірка -c release, підпис Developer ID, нотаризація, staple, перевірка spctl (scripts/release-sign.sh).
# Інша машина підставляє свої: make release SIGN_ID=<відбиток> NOTARY_PROFILE=<профіль>; NOTARIZE=0 — лише підпис.
# Свій відбиток — у Support/signing.local (не в git): SIGN_ID = <відбиток>.
-include Support/signing.local
SIGN_ID ?=
NOTARY_PROFILE ?= lebase
# Нова версія у VERSION: make bump PART=minor (помітна функція, «Що нового») | patch (лише виправлення).
bump:
	@python3 -I -c 'import sys; p=sys.argv[1]; a=[int(x) for x in open("VERSION").read().split(".")]; a=[a[0],a[1]+1,0] if p=="minor" else [a[0],a[1],a[2]+1] if p=="patch" else sys.exit("PART=minor|patch"); open("VERSION","w").write(".".join(map(str,a))+"\n"); print(".".join(map(str,a)))' "$(PART)"

# Оновлення для Sparkle після make release: zip у GitHub Release, ../releases/appcast.xml і release-<build>.json (updates.md).
# CHANNEL=beta — бета-канал.
publish:   # MAIN-11c: make publish CRITICAL=1 REASON="…" — критичне оновлення
	CRITICAL="$(CRITICAL)" REASON="$(REASON)" ./scripts/publish-release.sh

release:
	./scripts/release-prep.sh
	./scripts/make-app.sh release
	SIGN_ID="$(SIGN_ID)" NOTARY_PROFILE="$(NOTARY_PROFILE)" NOTARIZE="$(NOTARIZE)" ./scripts/release-sign.sh
	SIGN_ID="$(SIGN_ID)" NOTARY_PROFILE="$(NOTARY_PROFILE)" NOTARIZE="$(NOTARIZE)" ./scripts/make-dmg.sh

# DIST-01: лише DMG з уже підписаної й нотаризованої .build/Lebase.app (docs/specs/installer-dmg.md).
dmg:
	SIGN_ID="$(SIGN_ID)" NOTARY_PROFILE="$(NOTARY_PROFILE)" NOTARIZE="$(NOTARIZE)" ./scripts/make-dmg.sh

run: app
	pkill -x Lebase 2>/dev/null || true
	pkill -x Zvod 2>/dev/null || true
	@# Без паузи open ловить процес, що ще закривається (-600).
	@for i in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Lebase >/dev/null || pgrep -x Zvod >/dev/null || break; sleep 0.3; done
	@# Без CLAUDE_CONFIG_DIR / CLAUDECODE сесії, з якої запускаємо: інакше аппка вважає її профіль основним.
	env -u CLAUDE_CONFIG_DIR -u CLAUDECODE open .build/Lebase.app

icon:
	swift scripts/make-icon.swift Support/AppIcon.icns

# docs/modules-api.md → Sources/ZvodCore/ModuleAPIDocText.swift (ModuleAPI.spec і скіл lebase-module беруться з документа).
module-api:
	python3 -I scripts/gen-module-api.py

# Контекст і вартість запусків агента за видами (з .lebase/runs бази); ARGS="--days 7 --base <шлях>"
agent-usage:
	@python3 -I scripts/agent-usage.py $(ARGS)

clean:
	rm -rf .build

# Пісочниця: вигадана база в ~/Projects/lebase-sandbox (+ bare-репо .remote.git як origin). Дані — від сьогодні.
SANDBOX ?= $(HOME)/Projects/lebase-sandbox
sandbox:
	python3 -I scripts/make-sandbox.py --path "$(SANDBOX)" --reset

# Знімки для README у docs/screenshots/: демо-база, світла тема, одна ширина. Закриває запущену Lebase, тему й розмір вікна повертає.
screenshots: app
	./scripts/screenshots.sh

run-sandbox: app
	@test -e "$(SANDBOX)/.sandbox" || python3 -I scripts/make-sandbox.py --path "$(SANDBOX)"
	pkill -x Lebase 2>/dev/null || true
	@for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30; do pgrep -x Lebase >/dev/null || break; sleep 0.3; done
	@sleep 0.5
	@# Без CLAUDE_CONFIG_DIR / CLAUDECODE сесії, з якої запускаємо: інакше аппка вважає її профіль основним.
	env -u CLAUDE_CONFIG_DIR -u CLAUDECODE open .build/Lebase.app --args --lebase "$(SANDBOX)" --window
