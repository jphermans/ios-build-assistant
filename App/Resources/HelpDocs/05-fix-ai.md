---
id: fix-ai
title: Fix with AI
subtitle: When the compiler has notes, let your model read them and repair the code.
icon: wrench.and.screwdriver
category: AI tools
order: 5
---

## When the button appears

Build an app and, if `xcodebuild` fails with Swift compiler errors, the Build Log shows **Fix with AI…** with a count of the errors it found. The button only appears for Swift compiler errors it can explain to a model, or a genuine xcodebuild failure without parsed Swift diagnostics. It is **not** shown for signing/provisioning trouble, missing SDKs, broken project files, Simulator install/launch failures or device-install connection errors — those are setup or connectivity problems and the Build Log status tells you which step to revisit. In particular, when the archive and IPA export succeeded but installing on the connected iPhone failed with a CoreDevice / “Connection reset by peer” error, no Swift file needs changing: reconnect and unlock the iPhone, trust this Mac and build again.

## Live agent console

While Fix with AI runs (and after it finishes), the Build Log shows a dark live console with more context:

- **Header:** title, a **LIVE** (or **DONE** / **ISSUES** / **STOPPED**) status pill, provider · model · app context, elapsed time, event count, error and warning badges, and a **Click to enlarge** / **Click to normalize** hint.
- **Status row:** the current activity (for example “Streaming output from the model…”), the selected model or external agent, and counts of error and warning lines.
- **Log area:** numbered, timestamped agent events with live auto-scroll, syntax and result color coding, and selectable text.

**Click the console header or the log area once to enlarge it; click it again to normalize the size.** The same works with the arrow button in the header, and the enlarged console is outlined in blue so you can see it is active. While Fix with AI works, the console automatically scrolls to the newest line at the bottom of the window as each event arrives.

![The live agent console with status, model context, elapsed time, error/warning counts and the click-to-enlarge hint.](help-live-agent)

## What gets sent

Fix with AI sends the compiler diagnostics, the referenced Swift sources and your project context to the provider and model chosen beside the button. That is the same **Provider & model for this prompt** picker used elsewhere; switching it for one repair doesn't change your saved choices.

The model returns corrected complete files. As with Edit with AI, every path is checked, Swift files are parsed with `swiftc -parse`, and the fix is applied through the same backup system. If the response is malformed, the app retries once with a correction prompt before giving up.

## Reviewing and rebuilding

When a fix has been applied, Build & Install shows a short summary of what changed. From there you can:

- Press **Rebuild Now** to archive again with the repaired files.
- Press **View Diff** to inspect line-by-line changes before rebuilding.
- Press **Revert AI Fix** to put the previous files back and return to the original build log.

Each applied fix creates a local Git commit named `Fix with AI` when Git is available, and bumps the project version MINOR.

## Workspace tools during repairs

Fix with AI has the same workspace tools as Edit with AI, confined to the loaded project folder. Read-only `list_directory`, `read_file` and `search_files` calls inspect the workspace automatically; `create_folder`, `write_file`, `move_path` and `delete_path` require the **Allow Once / Always Allow in This Project / Deny** approval sheet, are logged in the live console, and are backed up through the same `Backups/<project-hash>/<timestamp>/` system so **Revert Last AI Fix** restores them. Opt-in MCP agent tools enabled in Settings → MCP are also available here, with read-only tools automatic and mutating/shell-like tools requiring approval. The optional **Agent Terminal** is available too when enabled in Settings → Terminal: the project folder must be approved once with Trust This Folder, which saves `.iosbuildassistant/terminal-approvals.json` in the project so that project runs terminal commands without asking again; a new project needs fresh approval. Closing the run or pressing Stop kills the shell process group. It also shows an **Agent Terminal** transcript panel (commands, output, exit codes, approval waits, background Stop) and records terminal file changes in the Revert AI Fix backup so a revert also restores or removes files changed through the terminal. After the fix applies, **Verify with Terminal** runs swiftc -parse and then an approved iOS Simulator xcodebuild build on the changed files, with one AI correction turn for syntax or compiler errors. Swift compiler fixes are still returned as `===FILE:` blocks and validated with `swiftc -parse` as before. External Agents use their own tools; Codex CLI and Codex OAuth use the same text tool protocol and execute the approval-gated workspace tools inside the app.

## Good to know

- Repairing compiler errors is usually cheap and fast. If you are on a free tier that has run out of credits, the app offers to switch to another saved tier before running.
- **Stop** cancels a repair in progress and applies nothing.
- Fix with AI repairs code; it does not add new features. If you want different behaviour rather than a compiler fix, use **Edit with AI…** instead.
- If the same error survives two attempts, read the diagnostics. Missing `import` statements, deployment target mismatches and removed SwiftUI APIs often need a small prompt change rather than another automated loop.

## MCP context during repairs

**Fix with AI** also uses enabled MCP servers, including local **Local Command (stdio)** servers. A local server is started on demand for the repair context lookup and terminated immediately afterwards — no background process is left running. If a local command is missing, times out or returns no usable tool result, the repair continues without it and the reason is shown in the agent output. File/test changes made by Fix with AI remain backed up and revertible with **Revert Last AI Fix**.

## Automation in Fix with AI

Fix with AI uses the same coding agent infrastructure:

- **Project instruction files** (`AGENTS.md`, `CLAUDE.md`, `.cursorrules`, `.claude/CLAUDE.md`, `.github/copilot-instructions.md`, plus nested AGENTS.md/CLAUDE.md) are included when Settings → Automation → Load project instruction files is on, so the repair follows your project conventions.
- **Agent hooks** run around workspace/MCP/terminal tools and when the run finishes; a PreToolUse hook exiting with code 2 blocks a tool call and sends stderr back to the agent.
- **Token usage** from every provider API turn is recorded in Settings → Automation → Token usage & context and added to the per-project totals in SQLite (`project_usage`). Fix with AI repair rounds do not show the plan approval dialog so build-error repair stays automatic; use Revert Last AI Fix to undo applied fixes.

## Verify with Terminal — quick check after a fix

After a fix is applied, the green **AI fix applied** card has **Verify with Terminal**. Pressing it runs a quick read-only `swiftc -parse` syntax check on the changed Swift files, then an approved quiet `xcodebuild` Debug build for the iOS Simulator, with one AI correction turn by default if syntax or compiler errors remain. It uses the Agent Terminal engine, so **Settings → Terminal → Agent Terminal** must be enabled and the project folder trusted (the first call asks **Trust This Folder**). Setup problems such as a missing scheme, simulator or Xcode are reported without sending code to the AI. Use it to catch a quick typo/compiler error without leaving Fix with AI; use **Rebuild Now** or the normal **Build** button for a full build. See **Agent Terminal → Verify with Terminal — what it does and when to use** for stage switches, timeout, repair attempts and cache controls.

## Steering and stopping a fix

While Fix with AI is running, the **Steer Fix with AI** field lets you queue a follow-up instruction; it is passed to the agent at its next tool/model step when workspace tools are active. Press **Stop** to cancel the in-flight request; the status changes to **Stopping Fix with AI — cancelling the in-flight request…** and then **AI fix stopped by user**, with no further models tried. The fix output keeps everything already streamed so you can see where it stopped.

**Pause** (next to Stop) holds the repair between model steps and opens the **Task paused — choose a model** sheet: pick another saved provider/model to continue the same fix with it, or resume with the current model. The diagnostics and files sent so far are kept; an in-flight request finishes first and Stop still cancels immediately. It is offered for provider-based fixes, not External Agents.
