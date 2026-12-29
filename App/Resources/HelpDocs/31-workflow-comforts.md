---
id: workflow-comforts
title: Review changes, budgets, palette and backups — 1.10.0
subtitle: Safer AI edits with a diff review and automatic syntax check, browsable snapshots, settings copies, disk cleanup, diagnostics, ⌘K command palette, session budgets, CSV usage export, WIP limits, per-card models, pause-all automations, run history, terminal history and environment variables, notifications, menu bar extras, Help deep links, a settings filter and reduce-motion.
icon: slider.horizontal.3
category: AI tools
order: 31
---

## Review AI changes before they are written

Edit with AI and Fix with AI now stop before writing files and show a **Review AI changes** sheet: each proposed file is listed with +/− line counts, a unified diff preview on the right, and a checkbox. **Apply Selected** writes only the ticked files (still backed up by ProjectBackupStore first); **Cancel** writes nothing. Turn it off in Settings → Automation → **Change review, auto-verify & notifications**. The Kanban AI Queue and scheduled automation cards apply directly because they run unattended.

## Auto-verify after every AI edit

Right after files land, the app runs `swiftc -parse` on the changed Swift files and logs one line in the live output — `Auto-verify: parsed N Swift files — no syntax errors.` or `syntax issue(s) … use Fix with AI`. The last result is stored under `agent.lastAutoVerify.v1` and appears in diagnostics. Toggle it in the same Settings card.

## Snapshots, copies, cleanup and diagnostics

Settings → Backup & Sync → **Snapshots, storage & diagnostics**:

- **Browse AI Snapshots…** lists every AI-edit snapshot across projects (newest first) with Restore and Delete — you are no longer limited to reverting only the latest edit.
- **Settings Copies…** lists the automatic timestamped copies of `settings.sqlite3` made before Reset App Settings and by **Save Copy Now**; Restore swaps one back (a safety copy of the current database is made first).
- **Disk Usage & Cleanup…** shows what uses space (AI snapshots, settings copies, setup safety copies, transcripts, caches, managed framework toolchains, Xcode DerivedData) and can clean the safe folders; `settings.sqlite3` and managed toolchains are never deleted.
- **Export Diagnostics…** saves a zip with `diagnostics.txt` (versions, database health, schema version, feature counts, last maintenance/auto-verify) plus a database copy — no tokens or API keys in the report.
- **Export / Import Settings Bundle…** moves AI preferences, saved profiles, MCP servers (secrets excluded), hooks, slash commands, permission rules, automations, budgets and foldable-card layout between Macs as JSON.

## Provider resilience

- **Empty-response retry:** when a provider returns an empty assistant message (or empty tool response — common with reasoning models that stop without output), the request is retried once with “You ended without a message — continue the task or say you're done.” before any error is shown. Other provider errors keep their existing retry/fallback handling, and the Live Log notes when the retry happens.

## Database resilience

Settings now keeps a schema version (`schema_migrations` + `PRAGMA user_version`), runs a quick integrity check when opening an existing database, and if the file is damaged moves it aside as `settings.sqlite3.corrupt-<timestamp>` and starts clean instead of failing to launch. Reset App Settings always writes a safety copy under `SettingsCopies/` first.

## ⌘K Command Palette and shortcuts

Press **⌘K** (menu: File → Command Palette…) for a searchable list of every page and action: New Project, Start Here, Build/Run (⌘R), Stop Build (⌘.), Kanban, Doctor, Devices & Simulators, Help, About, Check for Updates and all 12 Settings tabs. Arrow keys move, Return runs, Esc closes. The right-click menu bar menu now shows the working status, opens the palette and Kanban, and has **Pause Scheduled Automations**.

## Budgets, CSV export and per-project cost

Settings → Automation → **Token usage & context** gains a **Session budget** in USD per AI run. A warning is logged at 80%; with **Stop the run when the budget is reached** on, the next provider call is refused with a clear error until the run restarts or you raise the budget. **Export Usage CSV…** writes every usage record (date, project, provider, model, tokens, cost) for spreadsheets, and per-project totals are shown above it.

## Kanban and automations

- **WIP limits:** the Kanban header has a **WIP** button with per-column limits (0 = no limit; Done is never limited). Column headers show `2/3` (orange at the limit) and drops that would exceed the limit are blocked with a notice.
- **Per-card model override:** the task editor has a **Model** dropdown — Standard (project model) by default, plus the project's saved model, saved AI profiles and cached provider catalogs (1.11.0). The AI Queue uses the chosen model for that card only while keeping the project's provider, endpoint and key.
- **Pause all automations:** a switch in Settings → Automation stops the scheduler without touching individual switches; Run Now still works.
- **Next runs preview:** each automation shows its next three run times.
- **Run history:** the newest 60 automation runs (time, name, outcome) are stored in SQLite and listed in the card.

## Live output, notifications and menu bar

- The live agent console has a **compact mode** button that shortens lines longer than 200 characters (copy still returns full lines).
- macOS notifications announce finished or failed builds, automation runs and available updates (checked at most once a day).
- Help Center keeps its search field and now supports deep links to a topic.

## Settings filter, foldable cards and reduce motion

Every Settings page has a filter bar: type to hide cards whose title does not match (matching cards expand automatically), and use **Expand All / Collapse All** to fold or unfold the whole page — the state is remembered (`settings.fold.v1.*`). **Reduce motion** in Settings → App turns off card and palette animations.

## Agent terminal extras

The Interactive PTY sheet supports **↑/↓ shell history recall**, a **Read-only** toggle (watch output without typing) and extra environment variables (`KEY=value` per line) saved in Settings → Terminal → Interactive PTY terminal. Protected keys (PATH, HOME, SHELL, …) are ignored and values are stored in `settings.sqlite3`, so keep secrets out.

## About the author

The About screen now links to **@jphermans1966 on X** (https://x.com/jphermans1966) alongside the website and GitHub.
