# Lebase

[Українською](README.uk.md)

Lebase is a macOS menu-bar app on top of a personal knowledge base: a git repository of plain Markdown files. The app has no database of its own; the files are the source of truth, and the app reads, edits and commits them. The agent is the Claude Code CLI, which the app launches inside the base. Several times a day it runs a collection pass over Slack, mail, meetings, Jira and Telegram and turns what it finds into proposals: promises you made, things you are waiting for, questions, updates. You accept or reject each one, and accepted items land in the task list.

**Status: development stopped on 20 December 2026. The code is published as a finished project, as is.** No new features are planned, and issues may go unanswered.

The UI, code comments and specifications are in Ukrainian.

![Today](docs/screenshots/today.png)

## Repository layout

| Folder | What it is |
|---|---|
| `macApp/` | the app: a SwiftPM package, tests, scripts, `Makefile`, changelog |
| `backend/` | Cloudflare Worker for in-app feedback and anonymous stats |
| `releases/` | the Sparkle update feed, served by GitHub Pages |
| `docs/` | [what the app does](docs/features.md), module API, specifications, screenshots |
| `design/` | HTML mockups of the screens |
| `CLAUDE.md` | guide to the code for Claude Code (in Ukrainian), useful for people too |

**Full feature description: [docs/features.md](docs/features.md).**

## What's inside

- **Its own MCP server**: `lebase-mcp` (`macApp/Sources/LebaseMCP`, logic in `macApp/Sources/ZvodCore/LebaseMCP.swift`). It gives the agent tools scoped to one module (read, write, check) and a read-only "where is what in the app" tool. The same binary also acts as a hook that blocks a source's tools that write outward during collection.
- **Collecting from Telegram**: an in-app login (QR code, phone and code, cloud password) through a small helper, `macApp/Support/telegram-login.py` (Telethon, run with `uv`). The session is stored only in the Keychain, and reading is limited to an allowlist of chats.
- **Apple's on-device model**: `FoundationModels` (macOS 26+) handles small local jobs, such as tidying the task list and guessing a task's sphere. The framework is weak-linked, so the app still runs on macOS 14. See `docs/specs/local-model.md`.
- **A line next to the camera**: a strip at the notch shows that the agent is working or has a question, and you can answer without switching windows. See `docs/specs/notch.md`.
- **Modules**: small user apps. Each is an HTML panel in a `WKWebView` with a `window.lebase` bridge and can only read and write the paths it declares. A module can also have a sync script that runs in JavaScriptCore with HTTPS only to the domains it lists. The agent writes new modules, and proposes changes from a git worktree as "before → after". API: `docs/modules-api.md`.

The core logic (parsers, editors, git, agent records) lives in `macApp/Sources/ZvodCore` and has about 1,100 tests. `macApp/Sources/Zvod` is the SwiftUI shell. The detailed specifications are in `docs/specs/`.

## Build and run

You need macOS 14 or later and a Swift toolchain; the Command Line Tools are enough, because it is a SwiftPM package with no Xcode project. The agent features also need the [Claude Code](https://docs.claude.com/en/docs/claude-code/setup) CLI, installed and logged in.

```bash
cd macApp
swift build
make test     # core tests (Swift Testing)
make app      # .build/Lebase.app, debug build, ad-hoc signed
make run      # rebuild the bundle and restart the app
```

Run the `.app` bundle, not the bare binary. Without the bundle there is no bundle id, so hotkeys that need Accessibility access, notifications and launch at login don't work.

## Demo base

The app needs a base to show anything. `macApp/scripts/make-sandbox.py` builds a fictional one: made-up projects, people, meetings, inbox notes and collection results, with dates relative to today.

```bash
cd macApp
make sandbox       # creates ~/Projects/lebase-sandbox (change it with SANDBOX=…)
make run-sandbox   # opens the app on it; a yellow "test base" chip marks it
```

`make run-sandbox` quits a running Lebase first. The sandbox shares app preferences with a normal run.

## Screenshots

| | |
|---|---|
| ![Today](docs/screenshots/today.png) | ![Collection](docs/screenshots/collection.png) |
| ![Tails](docs/screenshots/tails.png) | ![A task opened with its thread](docs/screenshots/tail-thread.png) |
| ![Sources](docs/screenshots/sources.png) | |

All screenshots are taken on the demo base, in the light theme. `make screenshots` retakes them (it quits a running Lebase and restores the theme and window size afterwards).

## Feedback backend

In-app feedback and weekly anonymous usage stats go to a small Cloudflare Worker in `backend/`. The app takes its URL and key from `macApp/Support/backend.local`, which is not in the repository. Without that file the app builds and runs normally, but it sends no feedback and no stats; the feedback window opens a new GitHub issue page instead (the repository is set in `Feedback.repo`).

Update checks (Sparkle) read `releases/appcast.xml` from this repository through GitHub Pages. Debug builds from `.build/` don't check for updates.

## Third-party material

- `docs/specs/assets/skills/devils-advocate/`: the "devils-advocate" skill by Hainrixz / tododeia, MIT License (see `LICENSE` in that folder).
- Fonts in `macApp/Support/Fonts/`: [Inter](https://github.com/rsms/inter) and [JetBrains Mono](https://github.com/JetBrains/JetBrainsMono), both under the SIL Open Font License 1.1 (license files next to the fonts).
- [Sparkle](https://github.com/sparkle-project/Sparkle) for updates, through SwiftPM.

## License

[MIT](LICENSE)
