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

### Edit with AI and local MCP context

**Edit with AI** uses the same MCP context pipeline as Create with AI. Enabled **Local Command (stdio)** servers — Apple Xcode (`xcrun mcpbridge`), Local Filesystem, Local Git — are started only while gathering context for the edit, then terminated immediately. Mention a specific server with `@mcp:<server-id>` to use it for one edit even if it is disabled, or @mention it from the **Mention…** menu. Local tool errors or a missing command are logged and never block the edit.

### Plan approval, custom commands and project instructions

- **Plan approval:** with **Review plan before writing files** on (default; toggle under the prompt or in Settings → Automation), Edit with AI shows the agent's plan and the files it wants to change before applying anything. **Approve & Apply Changes** continues normally; **Cancel** leaves the project untouched (Lottie uploads already copied into Resources/Lottie before the run remain) and keeps your change request for editing.
- **Slash commands:** put `/review`, `/tests`, `/fix-build`, `/polish-ui`, `/commit`, `/app-store` or a custom command as the first token of the change request — for example `/polish-ui keep the current colour palette but tighten spacing`. The template is expanded before the request is sent; create commands in Settings → Automation.
- **Project instruction files:** when enabled (default), `AGENTS.md`, `CLAUDE.md`, `.cursorrules`, `.claude/CLAUDE.md` and `.github/copilot-instructions.md` (plus nested `AGENTS.md`/`CLAUDE.md`) in the project folder are loaded into the agent prompt for Edit and Fix with AI. Limits: 12,000 characters per file, 24,000 total, 8 files. The Agent output lists loaded files and warns about truncation. See **Automation, hooks, commands & usage** for examples.

### Lottie animation updates

If the project uses the Lottie SPM package, **Swift Packages (SPM) → Lottie animations** lists the existing animations from `Resources/Lottie`. Upload a replacement `.json` or `.lottie` file to update one: the file is copied into the project's `Resources/Lottie` folder immediately for the iOS app, the change is synced to the project draft/database, and the coding-agent prompt includes the updated resource list plus instructions to use the latest animation with `LottieView`/`LottieAnimation.named` (or the dotLottie API). Removing an animation deletes it from the project's `Resources/Lottie` folder.

### Developer-style self-repair and live working status

- **Acts like a developer on errors:** an under-indented Swift multiline string literal is repaired automatically before `swiftc -parse` (the closing `"""` indentation is added so the runtime string value is unchanged), and the log reports **Developer auto-fix**. Any other syntax or response problem is sent back to the same provider/model with the exact diagnostic, source lines around the reported line and a directive to act as a self-directed senior developer — fix the root cause and return corrected complete files. Edit with AI allows up to three attempts (initial response plus two correction rounds) instead of stopping at the first failure.
- **Self-directed reasoning:** create, edit, Fix with AI and verification-repair prompts instruct the agent to reason privately like an experienced human developer, decide the next concrete step itself, take ownership of errors and never stop with “no solution” on a syntax or compiler error. Internal deliberation stays private; only the concise `<plan>` and file blocks are shown.
- **Live working text:** while the agent runs, the Live agent output shows an animated spinner and a Claude/Hermes-style plain-language status such as “Thinking like a senior developer…”, “Inspecting the project with tools…”, “Reviewing and validating Swift files…” or “Acting as developer — diagnosing and fixing the error…”, together with the latest activity detail, elapsed time, event count and output size.
- **Save or copy the log:** Live agent output and Agent output now have **Copy** and **Save** buttons in the header. All log text is selectable, up to 600 lines are retained for the run, and secret redaction is applied before copying or writing a text file for later debugging.

### Workspace tools

When you run **Edit with AI** or **Fix with AI** on an existing project with a built-in OpenAI, Anthropic or Gemini provider, the agent also gets a small set of optional workspace tools confined to the project folder:

- **Read-only:** `list_directory`, `read_file` and `search_files` inspect the workspace without extra prompts.
- **Mutating:** `create_folder`, `write_file`, `move_path` and `delete_path` always ask first with an approval sheet: **Allow Once**, **Always Allow in This Project** or **Deny**. Always-allow is remembered per project in the SQLite settings database.
- Every tool call is logged in the Live agent output with its arguments, duration and result, and **Stop** cancels the run.
- Paths are checked after resolving symlinks: `..`, absolute paths outside the project, symlinks escaping the project, `.git`, `.ssh`, Keychain data, `settings.sqlite3` and `.env` are blocked.
- Existing files are snapshotted in the existing `Backups/<project-hash>/<timestamp>/` system before overwrite, move or delete, so **Revert Last AI Edit** / **Revert Last AI Fix** restores them and removes files the tools created. Backup retention keeps only the **5 newest snapshots per project** (existing projects are pruned too), and deleting the project deletes all of its backups, checkpoints and local backup folders.

If you enabled **Allow agent to call <server> tools** on an MCP server in Settings → MCP, the agent also gets that server's tools with the same approval rules (see **MCP, Skills & External Agents**). If **Agent Terminal** is enabled in Settings → Terminal, the agent also gets the optional persistent `terminal` and `terminal_control` tools: the project folder needs Trust This Folder approval on first use; choosing Trust This Folder saves the approval in `.iosbuildassistant/terminal-approvals.json` inside the project, and that project then runs terminal commands without asking again (a new project asks for its own approval). It also adds a visible **Agent Terminal** transcript panel beside Live agent output (commands, output, exit codes, folder/command approval waits, background Stop buttons), native Codex OAuth tool calling with text-protocol fallback, and terminal file changes merged into Revert Last AI Edit/Fix backups. **Verify with Terminal** (stage switches, timeout and cache are configurable in Settings → Terminal; transcripts/logs are secret-redacted) after applying checks the changed Swift files with swiftc -parse and then an approved iOS Simulator xcodebuild build, sending syntax or compiler errors back for one AI correction turn. See **Agent Terminal**. The agent is still instructed to return Swift app source changes as `===FILE: path===` blocks so the normal validation, syntax check, XcodeGen, version bump and backup flow applies. Workspace tools are for inspecting and for supporting files/folders. External Agents use their own tools; Codex CLI and Codex OAuth use a text tool protocol and execute the same approval-gated workspace tools inside the app. Create with AI does not use a workspace yet because the project folder does not exist before creation.

### Generating or updating unit tests

Tick **Generate / update unit tests (Swift Testing)** on the Change step to have the agent add or update 1–3 Swift Testing files inside `<AppName>Tests/` alongside the requested change. Swift Testing conventions are enforced (`import Testing`, `@testable import <AppName>`, `@Suite`, `@Test`, `#expect(...)`, `@MainActor` for `@MainActor` stores; never XCTest or UI automation tests). With an empty change request the agent generates unit tests only; existing `<AppName>Tests/` files are loaded into the project context and remain editable and revertible through **Revert Last AI Edit**. The app also ensures the `bundle.unit-test` target and scheme Test action exist in `project.yml` when tests are added. See **Unit Tests & Simulator Test Runner**.

### Editing from a Simulator screenshot

Edit with AI can take a screenshot of the currently running app as a **visual reference**. This is the fastest way to fix layout, spacing, contrast or polish without describing every pixel in words.

There are two ways to attach a screenshot on the **Change** step:

1. **One-click from Build & Install:** run the app on a Simulator. In the Build Log header or bottom bar, press **Edit with AI from Screenshot…** next to **Screenshot** (the same button is in the **Build complete** card). The app captures a fresh PNG from the active Simulator, opens Edit with AI for the same project on the **Change** step, loads the screenshot into the **Reference screenshot** slot and places the cursor in **AI change request** so you can type what to adjust. If the simulator was just shut down, the last captured screenshot in the build folder is reused automatically.
2. **Manually on the Change step:** use **Attach Screenshot…** in the **Reference image** panel, drag & drop a PNG/JPEG/HEIC/WebP image, or press ⌘V. The thumbnail shows the dimensions and format; **Remove** detaches it.

Type the visual change you want, for example:

> Make the cards more compact and improve contrast in dark mode.

If you leave the change request empty while a screenshot is attached, Edit with AI uses this default prompt: *“Review the attached screenshot of the current app and improve layout alignment, spacing, contrast, and visual polish while keeping all existing features.”* Press **Continue**, check the summary on the Review & apply step (it shows the change prompt and the attached reference), then press **Apply Changes**.

The screenshot is normalized to at most 1568 px on its longest edge and sent as multimodal image input using the same OpenAI, Anthropic and Gemini request format as Create New. The agent is instructed to compare the screenshot with the existing SwiftUI source, preserve all existing screens, data, navigation and behavior, and return only the files that visually change. Choose a vision-capable model in AI Settings (for example GPT-4o/4.1/5, Claude or Gemini); text-only providers and External Agents do not receive the image binary and the app warns you when the selected model may not support images.

![Simulator build log with the Edit with AI from Screenshot quick action next to Screenshot and App Data.](help-simulator-actions)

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

## AI checkpoints & rewind timeline

Next to Revert on the project card and Build & Install header, **Timeline…** opens **AI Checkpoints & Rewind Timeline** for the current project. A checkpoint is recorded after every applied Edit/Fix with AI prompt (with the prompt, result, provider/model, changed file list and a `.iosproject` snapshot) and after each mutating agent workspace tool step (`create_folder`, `write_file`, `move_path`, `delete_path`).

- **Preview Diff** opens the normal Code Diff sheet for the files recorded in that checkpoint (backup original → current file).
- **Restore to Here** reverts every newer AI backup in reverse order, keeps the checkpoint's own changes, writes back its `.iosproject` snapshot, refreshes the Xcode project and restores the checkpoint transcript into the output log.
- **Restore & Fork Prompt** does the same restore and puts the earlier prompt back in the Edit with AI editor (in Build & Install the prompt is copied to the clipboard) so you can start a new attempt from that point.
- **Clear Timeline** removes checkpoint records for the project; the underlying file backups remain available for Revert.

Checkpoints are stored in SQLite (`agent.checkpoints.v1`, at most **20 per project** are kept; existing projects are pruned on launch) and never duplicate project files — they reference the existing app-managed backup snapshots. Deleting a project removes its checkpoints and its app-managed backup folder (`~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/`) together with any local `.iosbuildassistant-backups`.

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
- **Pause** appears next to **Stop** while the agent works. Press it to hold the task between model steps and pick another saved provider/model in the **Task paused — choose a model** sheet — useful when the current model is slow, out of quota or gives poor output. Continue with the selected model (the conversation so far is kept and the next model request uses the new choice) or resume without changing; closing the sheet resumes with the current model so the task never hangs. An in-flight request finishes first — Stop still cancels immediately. The live log shows a **PAUSED** badge, and the pause is offered only for provider-based runs, not External Agents.
- The app holds a display-sleep assertion during AI work, so your Mac won't dim mid-generation.
- On a free tier, after ten minutes the app offers to retry the same edit on a paid tier with a saved key. You can decline and keep waiting.
- If a free tier runs out of credits or hits a rate limit, the app shows the same switch-tier choice instead of simply failing.

## Keep the prompt around

Tick **Keep prompt after Apply Changes** in the change request panel if you want to run the same prompt again. With it off, the request clears after a successful apply so you don't accidentally resubmit it.

## View the diff

After an apply, press **View Diff** in the success banner to see exactly which Swift files changed. See **Local Git history & Code Diff** for what the sheet shows.

## Token budget and safety

Only the selected provider's base URL is contacted. Existing sources, your prompt and — when attached — the reference image are sent to that provider. API tokens remain in the SQLite database and are never included in project files, drafts or logs.

## Plan only, editing the plan and steering

- **Plan only — show the plan and don't write files** below the prompt (also in Settings → Automation) asks the coding agent for its plan and prepared files but writes nothing. The plan and file list appear in the live output so you can review or copy them first; turn Plan only off and run the same prompt when you are ready to apply.
- With **Review plan before writing files** on, the approval dialog's plan box is **editable**. Change the steps, then press **Approve & Apply Changes** (the edited plan is saved for verification and shown in the log) or **Plan Only — Don't Write** to stop without writing.
- **Steer the agent while it works:** while an AI run is active a follow-up field appears under the plan toggles. Type a correction and press **Queue**. The message is added at the next model step in workspace-tool runs so the agent can adjust without restarting; it does not interrupt an in-flight network request.
- **Subagent:** the built-in agent can call `delegate_subagent` with a focused question. A read-only child agent gets a fresh, bounded context and returns concise findings; it cannot edit files. The main agent still makes every change and writes the final answer. External Agents and Codex models manage their own tools.
- **Active instructions & context:** in Edit with AI the panel lists every `AGENTS.md` / `CLAUDE.md` / `.cursorrules` file loaded for the project with its size, and estimates the Swift context sent. A **Context warning** line appears in the live output if prompt plus sources are unusually large.

## Lottie previews

When a Lottie animation is uploaded with the Lottie package selected, press the **eye** button on its row to open a preview sheet. JSON animations play with the Lottie web player and `.lottie` archives use the dotLottie player when the internet is available; the bundled file itself is unchanged and still written to `Resources/Lottie`.
