---
id: agent-terminal
title: Agent Terminal
subtitle: An optional a0lite-style persistent shell with folder trust, approval rules and process-group cleanup.
icon: terminal
category: AI tools
order: 19
---

![Help Center: Agent Terminal topic with approval rules, tools, persistent session and environment safety, and Version 1.2.0 (154) footer.](help-agent-terminal)

## What it is

The Agent Terminal adds an **optional** terminal tool to the built-in coding agent, inspired by a0lite. It is **off by default**. When you turn it on in **Settings → Terminal**, the agent can run shell commands in a folder you explicitly trust during **Create with AI**, **Edit with AI** and **Fix with AI**.

It is available for built-in API providers (OpenAI-compatible, Anthropic, Gemini) and Codex CLI / Codex OAuth. External Agents use their own tools and are not affected. With the switch off, nothing changes.


## Enable and trust a folder

1. Open **Settings → Terminal**.
2. Turn on **Enable agent terminal**.
3. Under **Trusted folders**, press **Add Trusted Folder…** and choose a folder. Explicit folder trust is required before any command can run.
4. For **Edit with AI** and **Fix with AI**, the terminal works in the loaded project folder. If that folder is not in the trusted list yet, the agent's first `terminal` call shows an approval sheet:
   - **Allow Once** — trust the folder for this run only (not saved; a new project or later run asks again);
   - **Trust This Folder** — save the project approval to `.iosbuildassistant/terminal-approvals.json` inside the project folder (and mark it trusted in SQLite); the agent will not ask again for this project;
   - **Deny** — no command runs.
5. For **Create with AI**, the terminal runs inside the new project's own folder. The app creates that (still empty) folder before the agent starts and binds the Agent Terminal panel to it, so the terminal and its transcript always belong to the project being created — it never falls back to a different trusted project. If the create is cancelled or fails, the empty folder is removed again. When no folder is trusted yet, the first `terminal` call asks to trust the new project folder just like Edit/Fix with AI.

## See it work: Test Terminal

There is no separate terminal window or manual REPL. To verify the terminal engine from Settings → Terminal, press **Test Terminal**: it runs the safe read-only commands `pwd` and `ls` through the same persistent bash terminal in the first trusted folder and shows the output directly under Trusted folders. After that, use it through the AI agent in Create/Edit/Fix with AI — its command, output and exit code appear in Live agent output.

## Visible transcript, Codex native tools and backup/revert

- **Agent Terminal transcript panel:** during Create, Edit and Fix with AI, a dark **Agent Terminal** panel appears next to Live agent output. It shows the folder-trust wait, command approval waits, each command with output and exit code, background sessions with a **Stop** button, and backup notices. It is still a read-only transcript — the agent remains the one running commands.
- **More debugging detail and selectable text:** every row now shows a timestamp, event number, kind badge, project folder path, session id, full untruncated command output and error status; all transcript text is selectable. The panel header has direct **Copy** and **Save** buttons (and the existing **…** menu) that export the complete secret-redacted transcript to a `.txt` file for debugging later. The transcript always auto-scrolls to the newest line as events and background output arrive.
- **Codex OAuth native tool calling:** Codex OAuth now sends Responses API function tool definitions and parses native `function_call` / `function_call_output` events, with the previous text `<tool_call>` protocol as automatic fallback if native tools are unavailable. This avoids the usage-policy rejection caused by long text-protocol prompts.
- **Terminal file changes in Revert Last AI Edit / Fix:** before any non-read-only terminal command runs, the workspace is snapshotted outside the project. After the command, overwritten/deleted originals and newly created files are merged into the same backup manifest as workspace tools, so **Revert Last AI Edit** / **Revert AI Fix** also restores or removes files changed through the terminal. Commands that change nothing create no backup. `.git`, build folders, `DerivedData`, `node_modules`, Xcode projects and SwiftPM caches are skipped.
- **Verification prompt:** when terminal tools are enabled, the agent is guided to verify changed Swift files with `swiftc -parse` through the terminal and fix any errors before finishing.
- **Secret redaction:** Agent Terminal transcripts, Live agent output, Build Logs and Copy/Export/Save log scrub credentials before they are shown or stored. Built-in patterns redact Bearer/Basic Authorization values, PEM private key blocks, provider keys (`sk-…`, `sk-ant-…`, `sk-proj-…`, `ghp_…`, `github_pat_…`, `xox…`, `AIza…`, `AKIA…`/`ASIA…`), JWTs, URL-embedded `user:password@` credentials, API-key query values and `api_key=`, `token=`, `secret=`, `password=`, `private_key=` style assignments. Known token values stored in the SQLite `tokens` table are also scrubbed verbatim; secret values are never printed or written back into saved transcripts.

## Verify with Terminal — what it does and when to use

**Verify with Terminal** is a quick, terminal-backed check of the Swift code that was just changed or generated, before you run a full local build. It is available in three places:

- **Edit with AI result card** — checks the Swift files that the edit changed.
- **Fix with AI result card** — checks the Swift files that the fix changed.
- **Build & Install header and “Your project is ready — what's next?” card** — checks every Swift file in the loaded project, so newly created or opened projects can be checked before building.

What happens when you press it:

1. **Syntax check first:** a read-only `swiftc -parse` runs through the Agent Terminal over the target Swift files (in batches of 24 if there are many). It does not build or produce app output; it only catches syntax errors quickly.
2. **Full build check second:** if the syntax step passes, an approved, quiet `xcodebuild build` runs for the project's scheme and configuration **Debug** on the generic **iOS Simulator** destination with code signing disabled. It uses its own cache under `~/Library/Caches/iOS Build Assistant/VerifyDerivedData` and does not replace your normal build in Build & Install.
3. **One AI correction turn (configurable):** if either stage reports Swift syntax or compiler errors, those diagnostics are sent back to the same provider/model that made the change. The corrected files are applied with a backup (Revert Last AI Edit / Fix still restores them), then both stages are verified again. By default there is 1 correction turn; set 1–3 in **Settings → Terminal → Verify with Terminal settings**.
4. **Setup failures are not sent to the AI:** a missing scheme, no iOS Simulator destination, unavailable Xcode/xcodebuild, a project that cannot be opened, a timeout or denied approval is reported as a verification setup failure, so the AI is not asked to “fix” a toolchain or permission problem.
5. **Nested source folders work too:** for projects whose Swift sources live in their own folder beside the Xcode project (for example `StorySpark/App/…` next to `StorySpark.xcodeproj`), changed-file paths are resolved from the app source folder to the project folder automatically before `swiftc -parse` and `xcodebuild` run.

Requirements and controls:
- Enable **Agent Terminal** in **Settings → Terminal** and trust the project folder on the first terminal call (**Trust This Folder** saves `.iosbuildassistant/terminal-approvals.json` for that project). If the terminal folder is not trusted/denied, the syntax check result is kept and the build check is skipped and reported.
- **Settings → Terminal → Verify with Terminal settings** has independent switches for **Syntax check** and **Full build check**, a **Build check timeout** stepper (60–1200 seconds, default 300), an **AI repair attempts** stepper (1–3, default 1), **Reset Verification Settings**, and the **Verification cache** management panel.
- A full build check needs an `.xcodeproj` or `.xcworkspace` in the project folder; without one, only the syntax stage runs. If both stages are switched off, Verify with Terminal reports that verification is disabled instead of running anything.

When to use it: right after **Edit with AI** or **Fix with AI** to catch a typo or compiler error without leaving the AI workflow, or on a newly created/opened project before running a normal build. For a full device/archive/TestFlight build, use the normal **Build** button in Build & Install. Everything Verify with Terminal runs is shown live in the **Agent Terminal** transcript and can be stopped with Stop.

## Allowed-command manager, Verify with Terminal, live background output and saved history

- **Allowed-commands manager:** Settings → Terminal has an **Always-allowed commands** panel for legacy exact-command entries grouped by trusted folder. Each folder row is foldable (chevron, folder path and command-count badge) and starts collapsed to keep the page clean; expand it to use **Remove** on one command, or **Remove All** to clear that folder, or **Clear Always-Allowed Commands** for every folder. Project-level approval saved in `.iosbuildassistant/terminal-approvals.json` is what stops repeat terminal approval prompts for an approved project.
- **Missing trusted folders are removed automatically:** a trusted folder whose folder no longer exists on disk (deleted in Finder, moved, or removed together with its project) is dropped from **Trusted folders** when the settings open, and deleting a project re-checks the list immediately. Its saved Always-Allow command list is cleared at the same time. Folders kept for safety on project deletion stay trusted because they still exist.
- **Interactive PTY terminal:** **Settings → Terminal → Interactive PTY terminal → Open Interactive PTY…** opens a real interactive bash shell over a pseudo-terminal (`openpty`/`posix_spawn`) in a trusted folder. Commands are still approval-gated: safe read-only commands run after folder trust, always-allowed commands run directly, and every other submitted command asks **Run Once / Always Allow in This Folder / Cancel** before being written to the shell. The sheet supports **Ctrl-C**, **Stop Shell**, **Restart**, **Clear**, streaming output with secret redaction, and transcript events retained per project (20 projects / 30 days); stopping kills the shell process group.
- **Verify with Terminal settings and cache:** **Settings → Terminal → Verify with Terminal settings** has independent switches for the **Syntax check** (`swiftc -parse`, batched at 24 files) and **Full xcodebuild iOS Simulator build check**, plus a **Build check timeout** stepper (60–1200 seconds, default 300), an **AI repair attempts** stepper (1–3 sequential correction turns, default 1) and **Reset Verification Settings**. Turning one stage off skips it; turning both off makes Verify with Terminal report that verification is disabled in Settings without running anything. The **Verification cache** panel shows the size of `~/Library/Caches/iOS Build Assistant/VerifyDerivedData` per project with **Refresh**, per-entry **Clear**, and **Clear All Verify Caches**; the next verification build recompiles from scratch. After a build, the completion card also shows **Run DerivedData** for that fast/Simulator run with **Clear Run DerivedData** (the installed app and IPA/archive stay in the run folder).
- **Verify with Terminal:** after **Edit with AI** or **Fix with AI** applies changes, press **Verify with Terminal** in the result card. It is also available for any loaded project from the **Build & Install header** and the **Your project is ready — what's next?** card (it checks every project Swift file there, so Create/Open projects can be verified before building). Verification has two stages, both through the same persistent terminal engine, folder trust and Agent Terminal transcript:
  1. **Syntax check** — read-only `swiftc -parse` over the changed Swift files (or all project Swift files for a header/project-ready check). This runs automatically after folder trust.
  2. **Full build check** — an approved, quiet `xcodebuild build` for the project's scheme on the generic iOS Simulator destination with code signing disabled (default 300-second timeout, configurable 60–1200 seconds in Settings → Terminal). If the project has no `.iosbuildassistant/terminal-approvals.json` yet, the first terminal call asks **Trust This Folder / Allow Once / Deny**; once the project is approved the build check runs without asking again for that project. If you deny or the project remains untrusted, the syntax check result is kept and the build check is reported as skipped — run Verify with Terminal again after approving it.
  If either stage reports Swift syntax or compiler errors, those diagnostics are sent back to the same AI provider/model for the configured number of AI correction turns (default one). Corrected files are applied with a backup (Revert Last AI Edit / Revert AI Fix still restores them), then both stages are verified once more. If verification still fails, the exact errors remain in the transcript and Agent output so you can fix them before building. Build setup problems — the selected scheme not being found (schemes are discovered from the project before building), no matching iOS Simulator destination, Xcode/xcodebuild not available, a project that cannot be opened, a timeout, or denied approval — are reported as verification setup failures and are **not** sent to the AI for code repair. The full build check uses an isolated DerivedData cache under `~/Library/Caches/iOS Build Assistant/VerifyDerivedData` and skips workspace snapshotting because it only reads and compiles project sources. A full build check needs an `.xcodeproj` or `.xcworkspace` in the project folder; when none exists, only the syntax stage runs. Syntax verification covers every changed Swift file, in batches of 24 when an edit changes more than 24 files.
- **Background transcript:** background sessions now show a live **RUNNING / EXITED** badge, elapsed time, live output preview and a **Stop All** button in the Agent Terminal panel header while any background process is running. Individual background rows keep their **Stop** button.
- **Transcript history:** the latest Agent Terminal transcript is saved per project in SQLite as you go, so it survives closing and reopening the app. Use the direct **Copy** / **Save** buttons or the **…** menu in the Agent Terminal panel header for **Copy Transcript**, **Export Transcript…**, **Restore Last Run** and **Clear Transcript**; exported text includes timestamps with milliseconds, event kind, session id, folder, command, detail, error status and output. When a project has a saved transcript, the panel appears with **Restore Last Run**; loading a project exposes its previous run without running the agent again.
- **Help Center reading room:** in the Help window, click the **sidebar.left** button in the Help Center header or click the divider handle to hide the left sidebar for a wider reading area. Drag the divider handle left/right to resize the sidebar from 220 to 480 points; the width and hidden state are remembered between launches. Click the handle again (or the toolbar-style chevron) to bring the sidebar back.

## Approval rules

After the folder is trusted, that project is approved: terminal commands run without further approval prompts for the same project. The approval is read from `.iosbuildassistant/terminal-approvals.json` inside the project folder (the file is ignored by project SQLite sync and GitHub publishing). A new project has its own folder and starts with fresh approvals. Untrust the folder in Settings → Terminal or delete the approval file to ask again.

- **Safe read-only commands run automatically.** The safe set is intentionally narrow: `pwd`, `ls`, `cat`, `head`, `tail`, `wc`, `grep`, `rg`, `which`, `uname`, `date`, `git status`, `git diff`, `git log`, `git show`, `git rev-parse`, `git ls-files`, `git branch --list` (and read-only flags), `swift --version`, `swiftc -parse` with plain relative workspace paths only (no flags, absolute paths or `..`), `xcodebuild -version` and `xcrun --find`.
- **Project-level approval:** choosing Trust This Folder saves project approval and non-safe commands (shell operators, pipes, redirections, mutating commands) run without asking again for that project. The exact-command Always Allow list remains available in Settings for legacy entries and can be cleared with **Clear Always-Allowed Commands**.
- A denial returns an error to the agent and the command is not run.

## Tools exposed to the agent

- `terminal` — run a foreground command in one persistent bash session rooted at the trusted folder, or set `background: true` to start a detached background process.
  - `command` (required), `timeout` in seconds (default 30, max 300), `background` (optional boolean).
- `terminal_control` — inspect or stop background sessions:
  - `{"action":"list"}`
  - `{"action":"output","id":"bg-1"}`
  - `{"action":"stop","id":"bg-1"}`

## Persistent session and background processes

- Foreground commands share **one persistent bash session**, so `cd`, exports and other shell state persist between commands in the same run.
- Background commands start in a **separate process group**. Use `terminal_control` to read output or stop them. Closing the run (or pressing **Stop**) kills the shell and every background process group.
- Each foreground command has a timeout. On timeout the whole shell process group is killed and the next command starts a clean shell; partial output and a clear timeout notice are returned.
- Output is capped at 20,000 characters and returned to the agent; Live agent output logs each call with the command summary, duration and result.

## Environment and safety

- The terminal runs with a clean environment: `PATH`, `HOME`, `USER`, `LOGNAME`, `SHELL`, `TMPDIR`, `LANG`, `LC_ALL`, `TERM` and `NO_COLOR`. App tokens, API keys and other secrets from iOS Build Assistant's SQLite `tokens` table are never passed to the shell.
- The tool runs in the trusted folder; use a folder you are comfortable letting the agent inspect or modify after approval. Always review mutating commands before approving them.
- Trusted folders, enabled state, always-allowed commands and the latest saved Agent Terminal transcript per project live in the SQLite settings database (`settings.sqlite3`). In addition, each approved project stores its own `.iosbuildassistant/terminal-approvals.json` file inside the project folder; that file is read back on every run and is what makes a new project require new approvals. Transcript history sits under `agent.terminal.transcript.<folder-hash>` and keeps at most 80 recent events with clipped long fields; events are secret-redacted before display, storage, copy and export. Retention keeps only the 20 most recently used project transcripts and prunes any transcript not updated for 30 days; **Settings → Terminal → Saved terminal transcripts** shows the count and provides **Clear All Saved Transcripts**.
- The terminal is not a security sandbox for code you explicitly approve — it is a guardrail against unreviewed automatic commands. Deny commands you do not understand.


## Terminal extras (1.10.0)

- **History recall:** press ↑ / ↓ in the Interactive PTY command field to step through the commands you already sent this session (up to 100).
- **Read-only mode:** the Read-only toggle in the PTY sheet (and Settings → Terminal → Interactive PTY terminal) disables typing and sending while output keeps streaming.
- **Extra environment variables:** Settings → Terminal → Interactive PTY terminal → *Extra environment variables* accepts `KEY=value` per line. They are merged into new interactive shells and persistent terminal sessions; protected keys (PATH, HOME, USER, LOGNAME, SHELL, TERM, TMPDIR, LANG, LC_ALL, PS1) and malformed keys are ignored. Values live in `settings.sqlite3` (`agent.terminal.env.v1`) — do not store secrets there.
