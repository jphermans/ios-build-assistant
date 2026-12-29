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

The Kanban board belongs to the project, so it works the same for a **new project** and for an **existing project**: as soon as a project is open in **Build & Install** (for a new one, right after **Create Project** finishes and the project opens automatically), the **Kanban** button is in the project header. With a brand-new project the board starts empty — add cards with **+ New Task** or, when the AI returned a `<plan>` while creating the app, press **Import from Last AI Plan**. The queue also uses the provider and model that were remembered when the project was created, so Run Queue works straight away on a new app too.

1. Load a project in **Build & Install** — create a new app with AI or open an existing one — and make sure the header shows **Advanced mode**.
2. Press **Kanban** in the project header row. The badge next to the button shows how many cards are **Ready for AI**.
3. Press **Close** (or Esc) to return to Build & Install. Closing is disabled while the queue is running — press **Stop Queue** first.

## Worked example — build a Notes app with the Kanban board

Here is a complete run from an idea to verified cards using a small Notes app. Everything happens in Advanced mode.

### Step 1 — create the Notes app with AI

1. Press **New Project…** in the Build & Install header.
2. Describe the app in the prompt — for example:

   ```text
   Create a SwiftUI notes app. A list of notes with a compose button, an editor with
   title and body, swipe-to-delete with confirmation, and notes saved to a JSON file
   in Application Support so they survive relaunch. Use @Observable state, NavigationStack
   and a clean empty state when there are no notes yet.
   ```

3. Let the AI create the project (the plan it returns is saved as the project's last `<plan>`).

### Step 2 — open the project's Kanban board

Load the Notes project in **Build & Install**. In the header row the **Kanban** button shows a badge with the number of cards that are Ready for AI (here **2**). Press it.

![Build & Install header for the Notes project: the Kanban button with a Ready for AI badge sits next to Push to GitHub in the Advanced project header row.](help-kanban-entry)

### Step 3 — fill the board with notes tasks

Press **Import from Last AI Plan** to turn the plan checklist into Backlog cards, or add cards yourself with **+ New Task**. A notes backlog can look like this:

```text
- [ ] Add tags to notes
- [ ] Sort notes by date or title
- [ ] Share a note as text
```

Then drag the two cards you want the AI to do next into **Ready for AI** and give them clear prompts, for example:

- **Add search to the notes list** (High) — "Add a search field at the top of the notes list that filters notes by title and body text, case-insensitive, with a clear button and an empty-results message."
- **Pin notes to the top** (Normal) — "Let the user pin notes so they stay at the top of the list: add a Pin/Unpin swipe action, show a pin icon on pinned notes and persist the pinned state."

A finished board for the notes app looks like this — **Backlog** 3, **Ready for AI** 2, **In Progress** 0, **Done** 2:

![Notes project Kanban board: Backlog with Add tags to notes, Sort notes by date or title and Share a note as text; Ready for AI with Add search to the notes list and Pin notes to the top; Done with Create a notes list with add and delete and Save notes to local storage, each with a Revert button.](help-kanban-board)

### Step 4 — run the queue

1. Keep **Verify build after each task** ticked so every card must pass a Simulator Debug build before it reaches Done.
2. Press **Run Queue (2 ready)**. The banner shows **Running task 1 of 2: Add search to the notes list…**, the card moves to **In Progress**, and **Live Log** can be expanded to follow the AI output, the backup snapshot and the verification build.
3. When the first card passes it moves to **Done** and the queue continues with **Pin notes to the top**. **Done** cards keep their snapshot, so **Revert** can undo a card's files and send it back to **Ready for AI**.
4. If a card fails (AI error, rejected reply or a red verification build), the queue **halts** at that card: it returns to **Ready for AI** with an error badge and the later card is never started. Fix the cause — or press **Revert** — and press **Run Queue** again.
5. Press **Stop Queue** (⌘.) at any time to cancel the active request and terminate xcodebuild; the active card returns to **Ready for AI** unchanged.

### Why this workflow helps on a notes app

Each card is small enough for one reliable AI edit, the backup snapshot makes every card reversible, and the build check between cards keeps the Notes project compiling the whole way — you end up with search, pinning, tags, sorting and sharing done one verified step at a time.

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
- **Auto-fix (stepper, 0–3, default 1, saved in settings.sqlite3):** when the verification build fails, the queue sends the parsed compiler errors back to the same provider/model for a correction turn, applies the fix with its own backup snapshot, re-verifies, and only halts the queue after the last attempt. Revert still restores the snapshot from before the card ran. The Live Log shows "Auto-fix attempt 1 of 1: asking … to fix the verification errors…".
- **Git branch per task** (checkbox, off by default, saved in settings.sqlite3): for a git repository with a clean working tree each card is checked out on its own branch `kanban/<slug>-<shortid>` before the AI runs. Done keeps the branch and shows a **Merge** button on the card (merges it into the currently checked-out branch, then clears it); a failed or stopped card deletes the branch and returns to the branch that was active before. Non-git projects, dirty trees and detached HEAD fall back to the normal snapshot behaviour with a note in the Live Log.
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

Cards are stored in the `kanban_tasks` table of `settings.sqlite3` (columns: `id`, `project_id`, `title`, `prompt`, `column_name`, `priority`, `sort_order`, `backup_timestamp`, `last_error`, `branch`, `created_at`, `updated_at`; indexed on `project_id, column_name, sort_order`). The database runs in WAL mode with busy retries, so the board UI, the queue runner and background AI sessions never block each other. Because the table is inside `settings.sqlite3`, Backup & Sync snapshots carry the board to another Mac, and deleting a project also deletes its cards.


## WIP limits and per-card models (1.10.0)

- **WIP limits:** press **WIP** in the Kanban header to set a maximum number of cards per column (0 = no limit; Done is never limited). Column headers show `count/limit` (orange when full) and dropping a card into a full column is blocked with a notice. The limits are stored in `kanban.wipLimits.v1` and enforced by `KanbanStore.move`.
- **Per-card model override:** the task editor has an optional *Model override for this card* field. When the AI Queue runs that card it uses this model while keeping the project's provider and key; the log shows `model: <override> (card override)`.


## Verification build location (1.10.2)

After a card finishes, the verification build runs with its working directory set to the project folder (`cd '<project folder>' && xcodebuild …`), so the relative `-project` argument resolves for every framework including WebView Vanilla, Capacitor and Tauri. If xcodebuild cannot start at all — missing `.xcodeproj`, unknown scheme or no Simulator destination — the card stops with **“Verification build could not run — …”** and the error is not sent to the AI; only real compiler errors go through Auto-fix.


## Columns, dragging and the model dropdown (1.11.0)

- **Backlog:** ideas and tasks you are not ready to send to the AI yet. **Run Queue** ignores Backlog cards; **Run Now** on a Backlog card still runs that single card and moves it to **In Progress**, then **Done** when it succeeds.
- **Ready for AI:** the queue. **Run Queue** runs these cards from top to bottom (with verification build and optional auto-fix). Drag a card here to queue it.
- **In Progress:** the card the queue is working on right now.
- **Done:** finished cards (Revert restores the card's snapshot; Merge applies its git branch).
- **Drag and drop:** drag a card onto another column or onto another card to move/reorder it (blocked while the queue runs or when a WIP limit would be exceeded). This requires the app's exported drag type (`io.jphsystems.IOSBuildAssistant.kanban-task`) in `Support/Info.plist`; 1.11.0 added it, fixing drags that previously did nothing on macOS.
- **Model dropdown:** the task editor's **Model** picker lists **Standard (project model)**, the project's saved model, saved AI profiles' models and the cached model catalog for those providers (refresh in Settings → AI). The override applies to that card only; provider, endpoint and API key stay the project's remembered profile.


## Resilience: Continue on failure, recovery, Clear Done (1.12.0)

- **Continue on failure** (queue controls checkbox, off by default): a failed card returns to **Ready for AI** with its error badge and Revert button, and the queue continues with the next card. The finish banner reports how many cards failed. With it off, the queue halts at the first failure and leaves later Ready cards untouched. Stop Queue always halts.
- **Stuck In Progress cards:** when the board opens, any card left in **In Progress** by a quit or crash is moved back to **Ready for AI** with the note “Moved back to Ready for AI — the app quit before this card finished.” — nothing stays trapped in In Progress.
- **Clear Done:** the trash icon in the Done column header (with confirmation) deletes all Done cards from the board. Snapshots stay available under **Backup & Sync → Browse AI Snapshots**; git branches are not deleted.
- **Timestamps:** cards show when they were last updated (HH:mm today, MMM d earlier, with the year when different); hover for the full date and time.


## Card outcomes, Duplicate (1.13.0)

- **Done cards keep their result:** after a card succeeds the board stores the run summary (for example `Applied 2 files` or `1 source file`) and its changed files. Done cards show a green check line with the summary; hover to see the changed file paths. Running the card again or pressing Revert clears it.
- **Duplicate:** right-click a card → **Duplicate** creates `Title (copy)` in the same column with the same prompt, priority and model override. Error badge, snapshot and branch are not copied.
- **Empty replies:** if the AI provider stops without text, the run now retries once with a continue prompt before reporting an error (see Advanced → Agent notes).
