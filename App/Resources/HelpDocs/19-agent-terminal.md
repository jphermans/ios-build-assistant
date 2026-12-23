---
id: agent-terminal
title: Agent Terminal (Phase 3)
subtitle: An optional a0lite-style persistent shell with folder trust, approval rules and process-group cleanup.
icon: terminal
category: AI tools
order: 19
---

## What it is

Phase 3 adds an **optional** terminal tool to the built-in coding agent, inspired by a0lite. It is **off by default**. When you turn it on in **Settings → Terminal**, the agent can run shell commands in a folder you explicitly trust during **Create with AI**, **Edit with AI** and **Fix with AI**.

It is available for built-in API providers (OpenAI-compatible, Anthropic, Gemini) and Codex CLI / Codex OAuth. External Agents use their own tools and are not affected. With the switch off, nothing changes.


## Enable and trust a folder

1. Open **Settings → Terminal**.
2. Turn on **Enable agent terminal (Phase 3)**.
3. Under **Trusted folders**, press **Add Trusted Folder…** and choose a folder. Explicit folder trust is required before any command can run.
4. For **Edit with AI** and **Fix with AI**, the terminal works in the loaded project folder. If that folder is not in the trusted list yet, the agent's first `terminal` call shows an approval sheet:
   - **Allow Once** — trust the folder for this run only;
   - **Trust This Folder** — save the folder as trusted in SQLite;
   - **Deny** — no command runs.
5. For **Create with AI**, the project folder does not exist yet, so the terminal uses the first trusted folder listed in Settings → Terminal. If no folder is trusted, the terminal tool is skipped for that run and the Agent output explains why.

## See it work: Test Terminal

There is no separate terminal window or manual REPL. To verify the terminal engine from Settings → Terminal, press **Test Terminal**: it runs the safe read-only commands `pwd` and `ls` through the same persistent bash terminal in the first trusted folder and shows the output directly under Trusted folders. After that, use it through the AI agent in Create/Edit/Fix with AI — its command, output and exit code appear in Live agent output.

## Approval rules

After the folder is trusted:

- **Safe read-only commands run automatically.** The safe set is intentionally narrow: `pwd`, `ls`, `cat`, `head`, `tail`, `wc`, `grep`, `rg`, `which`, `uname`, `date`, `git status`, `git diff`, `git log`, `git show`, `git rev-parse`, `git ls-files`, `git branch --list` (and read-only flags), `swift --version`, `xcodebuild -version` and `xcrun --find`.
- **Any shell operator, pipe, redirection or command substitution requires approval.** Commands containing `;`, `|`, `&`, `<`, `>`, backticks, `$`, parentheses, braces, newlines or `~` are never auto-run.
- **Everything else asks for approval**: **Allow Once**, **Always Allow This Command in This Folder**, or **Deny**. The always-allow entry stores that exact command for that folder in SQLite; remove all of them with **Clear Always-Allowed Commands**.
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
- Trusted folders, enabled state and always-allowed commands live in the SQLite settings database (`settings.sqlite3`), not in project drafts or files.
- The terminal is not a security sandbox for code you explicitly approve — it is a guardrail against unreviewed automatic commands. Deny commands you do not understand.
