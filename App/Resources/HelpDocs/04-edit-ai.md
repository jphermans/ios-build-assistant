---
id: edit-ai
title: Edit with AI
subtitle: Change an existing app in plain language, with a proper undo.
icon: square.and.pencil
category: AI tools
order: 4
---

## Loading a project

Open **Edit with AI…** from the Build & Install header, from the loaded project card, or switch the New Project page from **Create New** to **Edit with AI**. Press **Open Project…** to choose a project from the database, or point at an `.iosproject`, `.xcodeproj` or `.xcworkspace` file.

The right hand side shows the app icon, bundle ID, minimum iOS, version, device support and the Swift files that will be sent to the model.

![Edit with AI: open an existing project, then describe the change you want.](help-edit-ai)

## Writing the request

You don't have to type the change request either: **Load Prompt…** above the field reads a `.txt` or `.md` file. Plain text is used as-is; Markdown is stripped to plain instructions before the edit run starts, with a notice under the editor. The same file picker works for both New Project and Edit with AI.

Describe the change the way you would explain it to a colleague:

> Add a leaderboard screen with local high scores and a reset button.

A few things that make edits go well:

- Keep the request focused. Small, specific changes are easier for the model to get right and easier to review.
- The agent is told to keep the existing concept, screens and features intact and to return only new or changed complete files.
- The provider and model come from **Provider & model for this prompt**. If you switch the picker for one request, it does not change your saved defaults.

### Changing only the icon

Turn on **Generate a replacement icon with the free image generator** and describe the new icon, or press **Upload Icon Image…** and pick a PNG, JPEG, HEIC, WebP or TIFF file. Preview it, choose **Use icon**, then press **Apply Changes** with an empty prompt. **Keep current** leaves the icon alone.

## Applying changes

Nothing on disk changes until you press **Apply Changes**. When you do:

1. Every returned file is validated: Swift files only, safe relative paths, `App/ContentView.swift` present, syntax checked with `swiftc -parse`.
2. Existing files are copied to a backup first. The backup lives outside the project, under `~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/`.
3. Files are written, XcodeGen refreshes the `.xcodeproj`, and the project is synced back into SQLite.
4. A local Git commit records the edit when Git is available.
5. The project version bumps according to the size of the task: small edits and icon changes bump MINOR, larger multi-file or new-screen edits bump MAJOR.

If XcodeGen fails, the change is rolled back from the backup and the error is shown.

## Undo: Revert Last AI Edit

After any successful edit, **Revert Last AI Edit** appears in Build & Install and on the Edit with AI project card. One click restores overwritten files, removes files that the edit created, refreshes the Xcode project and marks the backup as reverted. Revert is available for Fix with AI changes too.

## Faster repeat edits

The first edit on a large project sends all Swift sources and stores a compact digest at `.iosbuildassistant/project-context.md` in the project folder. On the next edit, if the sources haven't changed, the agent gets the digest plus the files that matter: `App/ContentView.swift`, recently changed files and files matching keywords in your request. If it needs another file it can ask with `NEED_FILES:` and the app includes it on the next round.

Small projects and compiler repairs still send everything, which keeps behaviour predictable.

## Live agent output

While Create with AI or Edit with AI works, the right-hand preview shows the live agent output panel. Its header reports the current status (LIVE, DONE, ISSUES or STOPPED), provider · model context, elapsed time or total duration, event count, and error/warning badges. The status row below shows the current activity and model or external agent.

Click the live log panel once to enlarge it (taller log area); click it again to normalize the size. You can also use the expand arrow in the header or click the collapsed last-line strip to expand it. **Stop** cancels the request from the header, and **Clear** removes the output after a run finishes.

While the agent is working, the log automatically scrolls to the end of the panel as each new line arrives, both in the normal and enlarged sizes — you do not need to chase the output.

If the AI returns files identical to the current project, Edit with AI writes nothing: the app version is not bumped, no backup is created and no local Git commit is added. You see a clear “No changes were made” message instead.

## When a run takes a while

- **Stop** is always in the footer while the agent works. It cancels the request right away and applies nothing.
- The app holds a display-sleep assertion during AI work, so your Mac won't dim mid-generation.
- On a free tier, after ten minutes the app offers to retry the same edit on a paid tier with a saved key. You can decline and keep waiting.
- If a free tier runs out of credits or hits a rate limit, the app shows the same switch-tier choice instead of simply failing.

## Keep the prompt around

Tick **Keep prompt after Apply Changes** in the change request panel if you want to run the same prompt again. With it off, the request clears after a successful apply so you don't accidentally resubmit it.

## View the diff

After an apply, press **View Diff** in the success banner to see exactly which Swift files changed. See **Local Git history & Code Diff** for what the sheet shows.

## Token budget and safety

Only the selected provider's base URL is contacted. Existing sources, your prompt and — when attached — the reference image are sent to that provider. API tokens remain in the SQLite database and are never included in project files, drafts or logs.
