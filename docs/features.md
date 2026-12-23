# What Lebase does

[Українською](features.uk.md)

This describes version 0.10.2, the last one, from the user's point of view. How it works inside is covered by the [specifications](specs/README.md) (in Ukrainian); the IDs in parentheses are the screen IDs used there. The interface is in Ukrainian only, so its labels are translated here.

- [How it works](#how-it-works)
- [Today](#today)
- [Tails: tasks](#tails-tasks)
- [Collection](#collection)
- [Sources](#sources)
- [Agent](#agent)
- [Inbox](#inbox)
- [Meetings](#meetings)
- [Board](#board)
- [Base and private zone](#base-and-private-zone)
- [Outside the window](#outside-the-window)
- [Modules](#modules)
- [Spheres](#spheres)
- [Sync and history](#sync-and-history)
- [First launch](#first-launch)
- [Settings and Lab](#settings-and-lab)
- [Privacy: what goes where](#privacy-what-goes-where)
- [Keyboard](#keyboard)
- [What Lebase does not do](#what-lebase-does-not-do)

## How it works

The base is an ordinary folder of Markdown files in git: tasks in `tasks.md`, meeting notes in `meetings/`, unsorted notes in `inbox/`, and the rest however you like. You can edit it with any editor; the app notices the changes.

A typical day:

1. On a schedule, **Collection** reads what is new in chats, mail, meetings and the tracker, and suggests what became a task and what is already done.
2. You accept, edit or reject each suggestion.
3. Accepted items go to **Tails**, the list of open tasks.
4. The agent suggests where to start and helps with each task in its own conversation.
5. Everything is saved as versions: any change is visible in the history and can be reverted.

Lebase also works without the agent: tasks, notes, meetings, search and the Board do not need Claude Code. Collection, conversations and suggestions need [Claude Code](https://docs.claude.com/en/docs/claude-code/setup) with a subscription or an API key.

## Today

One screen that shows the day (MAIN-01), built from blocks:

- **Focus**: 3–5 items from `index.md`.
- **Now**: 3–5 tasks the agent suggests doing first, and why. Without a suggestion, it shows tasks that have a deadline, wait for a reply, or have a question from the agent.
- **Agent**: what is running, what is asking, what has just finished.
- **Calendar**: events from macOS Calendar or from Collection.
- **Inbox** and **Recent meetings**.
- **Module blocks**: your own.

Blocks can be moved, resized and hidden (MAIN-08). A field at the top sends a message straight to the agent. After a collection, a strip with the findings appears here too.

## Tails: tasks

All open tasks, grouped by sphere (MAIN-02).

- **One-line entry.** The app understands the sphere (`#work`), the deadline ("by Friday", "tomorrow") and what you are waiting for, from Ukrainian text. If a similar task exists, it offers to add a comment instead of a duplicate.
- **A tick you can take back:** the row stays in place for a moment.
- **Comments** in the task row, and **images** by ⌘V or drag and drop.
- **Moving between spheres** with a chip, by dragging, or several at once. Lebase offers to remember a rule, so that Collection files the next one correctly.
- **Filters:** with a deadline, for the agent, agent is asking, waiting, with a comment, by sphere. The order is your own or the agent's.
- **Task thread:** a conversation with the agent about that task, with its context.
- **"I can":** what the agent is ready to do for a task: a draft, gathering context, steps, an estimate.
- **Prepare in advance:** the agent prepares the top tasks in the background. Off by default.
- **Weekly review:** what looks already done, with evidence, and what has not moved for a long time.

## Collection

Reads new items from the enabled sources several times a day (MAIN-10). The default schedule is 9:00, 13:30 and 18:00 on weekdays; you can change it, turn it off, or run it by hand.

**There are six kinds of findings:** a new task, an update to an existing one, "this is done, close it", a question for you, an Inbox item, and a note. Each shows a quote, where it came from, and why Collection decided so.

**What happens to findings** is up to you:
- only suggest (default);
- add at once what it is sure about;
- add everything at once.

**Learning.** Rejected findings do not come back. A correction can become a rule: "from this channel, to Freelance", "ignore newsletters". There is also a field for your own instructions and, deeper, your own Collection skill.

**Saving money.** If the sources have nothing new, the agent does not start. Statistics show the cost, the duration, and which sources are noisy (SET-04a).

Collection only reads: source tools that write outward are blocked for it.

## Sources

There are three kinds (SET-03):

| Kind | What it is |
|---|---|
| **Through Claude** | claude.ai connectors and any Claude Code MCP server: Slack, Gmail, Granola, Notion, Linear, GitHub and others |
| **Built in** | Telegram, Jira, macOS Calendar, a folder of files |
| **Scripts** | modules that fetch data themselves |

- **Telegram:** log in with a QR code or phone number in the app. It reads only the chats and folders you choose, and cannot write.
- **Jira:** log in with the site, email and an API token. The app takes board snapshots itself, without the agent.
- **Folder:** transcripts, a mail export, an Obsidian vault.
- **Honest status.** "Collected" means the last collection really read the source, not just that it is connected. If it did not, you see why and what to press.
- **What goes where:** rules by channel, folder or mailbox.
- **Not in the catalogue?** Name the service: Lebase looks for a ready connector and, if there is none, offers to write a script.

## Agent

Claude Code, started in the base folder (MAIN-04).

- **Conversations** about a task, about a file, or on their own. Several run in parallel (up to three by default); the rest wait in a queue you can reorder. The queue survives a restart.
- **Visible work:** steps, changed files, duration and cost of each turn.
- **Questions with buttons:** answer in the thread, in a notification, or next to the camera.
- **Actions outside** (messages, mail, Jira changes): drafts only (default), with confirmation of the exact text, or on its own.
- **Access:** everything without asking, read and write the base only, or read only. **The default is everything without asking** (`--dangerously-skip-permissions`): the agent can run commands on your Mac. If that does not suit you, change it in Settings → Agent.
- **Accounts:** each sphere can use its own Claude profile, for example work and personal.
- **Limits:** a daily limit in turns or dollars. When the subscription limit runs out, the queue pauses and continues after the reset.
- **Models:** light jobs use a cheaper model; the Collection model is chosen separately.
- **Each run is one version** in the history. You can turn on review: the agent finishes, you look at the diff and decide whether to keep it.

## Inbox

A place for notes "for later" (MAIN-07), sorted from the keyboard: make a task, file a note into a sphere, hand it to the agent, put it off until tomorrow, delete. The agent can suggest what to do with each item in advance, so you only confirm.

## Meetings

A list of the notes in `meetings/`: summary, decisions, action items (MAIN-05).

- An action item becomes a task in one click; the ones already added are marked.
- "Today in the calendar" shows participants and a button to join the call.

Lebase does not record meetings. Collection brings the notes from Granola or another source, or you add a file yourself.

## Board

The team's Jira tasks by status and person (MAIN-03): several boards, search, hidden statuses, and how many days a task has been in its status. The snapshot refreshes every hour or every 15 minutes during working hours, or by hand. It is view only: Lebase changes nothing in Jira. The tab appears when there is a tracker.

## Base and private zone

- **Tree and viewer** for Markdown, recent files, who mentions a file and which tasks relate to it (MAIN-06).
- **Search** by name (⌘P) and by text (⌘⇧F).
- **Ask about a file:** start a conversation from an open document.
- **File changes:** who and when, the diff, and reverting that file only.
- **Private zone:** folders that open with Touch ID and close by themselves after a few minutes, after sleep, on screen lock, or with ⌘L. Their contents stay out of search, ⌘K and modules, and the agent is forbidden to read or change them. In the agent's "everything without asking" mode this is a rule, not a lock: keep the most sensitive files outside the base or choose another mode.

## Outside the window

- **⌥Space:** quick entry over any app: a task, a note or a job for the agent (OUT-01). Images can be pasted here too.
- **Right ⌘** shows and hides the window. You can choose right ⌥ or a double ⌘ instead.
- **Menu bar:** the dot on the icon shows the state: error, the agent is waiting for you, paused, working, offline. The menu shows what is going on, the next events, deadlines and module counters (OUT-02).
- **Next to the camera** (OUT-10): you see the agent's question beside the notch and can answer it there with ⌥1…⌥3. Screens without a notch get a pill at the top. It can show all activity or be turned off.
- **Notifications** with actions: answer the agent, open the thread, revert what was done.
- **⌘K:** commands, tasks, files and module actions from one field.

## Modules

Small apps of your own inside Lebase (MOD-01). Describe what you need; the agent asks questions, shows a plan and writes the module. Then it is checked, and you turn it on.

- **Where it shows:** a tab, a block on Today, a mode in ⌥Space, a row in the menu bar, a command in ⌘K.
- **Changes in words:** you see "before → after", and can try it for a day and reject it.
- **Data:** the module's own files, the base paths it declares, and tasks, meetings and calendar through Lebase.
- **Sync** by a script (no agent, no cost) or by the agent. The agent can repair a script that broke.
- **Included:** Daily, Week, Meetings.
- **Sharing:** export to a `.lebasemodule` file; import from a file, a folder or git. All permissions are shown before installing, and another person's script stays off until you turn it on.

**Security limits.** A panel has no network except the domains the module declares. It can read and write only the declared paths, and never the private zone, git or the agent's settings. To write a module by hand, see the [module API](modules-api.md) and the [specification](specs/modules.md) (both in Ukrainian).

## Spheres

Parts of life and work: Work, Freelance, Personal (SET-02). Each has a colour, a description for the agent, its sources and, if you want, its own Claude account. ⌘⇧S leaves only the sphere in focus on screen. A sphere can be archived without losing anything.

## Sync and history

- **Where the base lives:** this Mac only, iCloud Drive, or a private GitHub repository (SET-05). GitHub is connected with a code in the browser, without the command line.
- **Autosave:** your changes are saved as one version after a minute of quiet. They are sent after every change, once an hour, or by hand.
- **Change history** in plain language, with diffs and Revert (ST-01). A revert is a new version; the history is not rewritten.
- **Nothing is overwritten silently.** If another program changed the file, Lebase offers to re-read it and try again.
- **Offline,** everything works except the agent, Collection and sending; those wait and continue by themselves (ST-10).

## First launch

A wizard of 8 short steps, about 5 minutes (ONB): agent, about you, spheres, sources, base, rhythm, plan. You can also do it as a conversation. Nothing is created until you press Set up.

- **Base:** a new one or your own notes folder, including Obsidian. The app does not rework existing files.
- **Import:** Google Tasks, Google Keep, Notion, a folder of files. Later, from the empty task list, also Things, Todoist and Apple Reminders.
- **Files that look like passwords:** it offers to hide them in the private zone.
- After that come a short tour, explanations in empty sections, and a first-week checklist.

## Settings and Lab

Seven sections: General, Spheres and sources, Collection, Agent, Base, Updates, Lab.

- **App health** (ST-41): checks the base, git, Claude Code, permissions and the schedule, and fixes problems with a button.
- **Look:** dark, light or system theme; tabs, sidebar or icons; your own tab order.
- **Usage:** how much time you spent where, and what the agent cost.
- **Updates:** automatic, ask first, or by hand. Modules are checked after an update.
- **Lab:** experiments. The main one is **Apple's on-device model** (macOS 26+, a Mac with Apple Intelligence): it notices similar and stale tasks and guesses the sphere of a new entry, all on your Mac. It only suggests, and is off by default.

## Privacy: what goes where

- **The base** stays on your Mac until you choose iCloud or GitHub.
- **Claude.** What the agent reads, including base files and messages from sources, goes to Anthropic through your Claude Code. The agent is forbidden to read the private zone; the limits of that protection are described [above](#base-and-private-zone).
- **Tokens** you enter in Lebase are kept in the Keychain. They do not go into the base, conversations or the Claude config.
- **macOS Calendar** is read locally; the app does not change events.
- **The developer** gets nothing from the official 0.10.2 build: no statistics, no crash reports. Feedback opens a public GitHub issue page, and you are the one who submits it. In your own build you can connect your own backend from `backend/`.

## Keyboard

Shortcuts marked with an asterisk can be changed in Settings → General.

| Keys | Action |
|---|---|
| ⌥Space | quick entry (global) * |
| right ⌘ or ⌥⇧L | show or hide the window (global) * |
| ⌘1 … ⌘9 | sections in order * |
| ⌘K | commands and search * |
| ⌘⇧F | search the text of the base * |
| ⌘P | find a file by name |
| ⌘⇧S | only the sphere in focus * |
| ⌘⌥S | tabs, sidebar, icons * |
| ⌘N | new entry |
| ⌘L | close the private zone |
| ⌘E | change the open module |
| ⌘⇧/ | feedback |
| ⌘, | settings |
| ↑ ↓, Space, ↵ | list rows: select, tick, open |

For right ⌘, macOS asks for the Accessibility permission; ⌥Space and ⌥⇧L work without it.

## What Lebase does not do

- There is no mobile app and no Windows or Linux version. The mobile mockups in `design/idea-mobile/` are only an idea.
- The interface is in Ukrainian only.
- It does not record meetings.
- It does not change Jira tasks from its own screens.
- It is not designed for several people sharing one base.
- Development has stopped; no new features are planned.
