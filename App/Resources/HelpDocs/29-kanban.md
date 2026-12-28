---
id: kanban
title: Kanban board and Autonomous AI Queue
subtitle: Organize a project's work as cards and let the AI queue implement and build-verify them one by one — Advanced mode only.
icon: rectangle.3.group
category: AI tools
order: 29
---

## What the Kanban board is for

Every project has its own Kanban board in **Advanced** mode. It keeps the next improvements for that app as cards and can hand them to the AI agent one after another, verifying the build between tasks. Easy mode hides the board, the queue and the Run Queue controls completely; switch in **Settings → App → Setup mode** to use it.

## Opening the board

1. Load a project in **Build & Install** and make sure the header shows **Advanced mode**.
2. Press **Kanban** in the project header row. The badge next to the button shows how many cards are **Ready for AI**.
3. Press **Close** (or Esc) to return to Build & Install. Closing is disabled while the queue is running — press **Stop Queue** first.

## Columns and cards

| Column | Meaning |
| --- | --- |
| **Backlog** | Ideas and tasks not yet queued. |
| **Ready for AI** | Cards the queue will process, top to bottom. |
| **In Progress** | The single card the runner is working on right now. |
| **Done** | Cards whose changes were applied (and verified, when verification is on). |

- **+ New Task** in the header (or the **+** on a column) opens the editor: **Title**, **Prompt for the AI agent**, **Column** and **Priority** (Low, Normal, High, Bug).
- Drag a card to another column to change its stage, or drop it above another card to reorder. Drag-and-drop is disabled while the queue runs.
- Right-click a card for **Edit…**, **Move to Backlog / Ready for AI / Done** and **Delete**.
- Cards show a priority or bug badge, a two-line prompt preview and — after a failed run — a red error badge with the reason.

## Running one card — Run Now

**Run Now** on a Backlog or Ready for AI card processes just that card:

1. The card moves to In Progress and its old error is cleared.
2. The project's remembered provider and model (the same choice Edit with AI uses, stored per project) implements the prompt with the active per-project Skills and MCP settings.
3. The validated Swift files are applied through `ProjectAdapter`. Every overwritten file is first copied into a `ProjectBackupStore` snapshot ("Backup snapshot: …") and the snapshot timestamp is stored on the card.
4. When **Verify build after each task** is on, a fast Simulator Debug `xcodebuild` check runs (`generic/platform=iOS Simulator`, shared Verify DerivedData).
5. On success the card moves to Done. On failure it returns to Ready for AI with the error badge; nothing else runs.

## The Autonomous AI Queue

**Run Queue (N ready)** processes every card in **Ready for AI** in board order (sort order, then creation):

- The controls row changes into a live banner: **Running task X of Y: <Title>…** with the current phase, a spinner and a red **Stop Queue** button (⌘.).
- **Live Log** (next to the stop button while running, or in the row afterwards) shows a compact scroll of the AI output, the apply step, the backup folder and the verification build result.
- **Verify build after each task** (checkbox, on by default, saved in settings.sqlite3) decides whether the build check runs between cards. Turning it off accepts a card after the files are applied without compiling.
- The display stays awake while the queue runs (ScreenAwake).

### Halting on errors

If the AI request fails, the reply is rejected by validation, or the verification build fails, the active card returns to **Ready for AI** with the error attached (the backup snapshot stays on the card when files had already been applied) and the queue **stops immediately** — later cards are never run. The message reads **Queue halted at “<Title>”: <reason>**. Fix the cause (for example add an API key in AI Settings, or press **Revert** to undo the card's changes) and run the queue again.

### Stopping the queue — Stop Queue

**Stop Queue** cancels the active AI request and terminates xcodebuild (SIGTERM, then SIGKILL one second later for anything still alive). The active card returns to **Ready for AI** with no partial write and no error badge, and the queue halts. The message reads **Queue stopped — “<Title>” is back in Ready for AI.**

### Revert

A card with a backup snapshot shows **Revert**. It restores the overwritten files and removes the files that card created from its `ProjectBackupStore` snapshot, clears the error and moves the card back to **Ready for AI** so the task can be run again.

## Import from Last AI Plan

When the last Edit with AI in this project returned a `<plan>` checklist, **Import from Last AI Plan** adds each item to **Backlog** as a card (title and prompt). Items already on the board are skipped, so importing twice never duplicates cards. A plain markdown checklist (`- [ ]`, `- [x]`, `*`, numbered items) is parsed the same way.

## Add to Kanban on a failed build

In **Advanced** mode a failed build shows **Add to Kanban** next to **Fix with AI** in the Build Log header. It creates a **Bug** card in **Ready for AI** titled `Fix build: <first compiler error>` whose prompt lists the parsed Swift compiler diagnostics (or the failure excerpt when none were parsed). Move it in the queue or press **Run Now** to let the agent repair the build.

## Where the cards live

Cards are stored in the `kanban_tasks` table of `settings.sqlite3` (columns: `id`, `project_id`, `title`, `prompt`, `column_name`, `priority`, `sort_order`, `backup_timestamp`, `last_error`, `created_at`, `updated_at`; indexed on `project_id, column_name, sort_order`). The database runs in WAL mode with busy retries, so the board UI, the queue runner and background AI sessions never block each other. Because the table is inside `settings.sqlite3`, Backup & Sync snapshots carry the board to another Mac, and deleting a project also deletes its cards.
