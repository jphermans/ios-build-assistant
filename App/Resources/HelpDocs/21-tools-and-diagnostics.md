---
id: tools
title: Tools — Doctor, presets, MCP prompts & cleanup
subtitle: Support diagnostics, portable presets, MCP prompt discovery, instruction/context inspection and safe unused-source cleanup.
icon: wrench.and.screwdriver.fill
category: AI tools
order: 21
---

## Where Tools lives

Open **Settings → Tools**. This tab collects support and power features that do not fit in the daily build flow. Nothing here changes your app unless you press a button; every destructive action has a confirmation, dry-run or undo.

## Doctor & diagnostics

Press **Run Doctor** and a small sheet first asks **what to check**:

- **SwiftUI app** — a native SwiftUI project: Xcode, `xcodebuild`, `swift`, XcodeGen and Git, with no framework plugin or Node.js/Rust runtime
- **Vanilla WebView** — HTML/CSS/JS inside `WKWebView` (no Node.js, no Rust)
- **Capacitor 9** — adds the Capacitor framework toolchain: Node.js 24+, npm and Xcode 27+
- **Tauri v2** — adds the Tauri framework toolchain: Rust, Cargo, the iOS targets and `tauri-cli`

Choose **Check Everything** in the sheet to run the full report (every enabled framework plugin). A focused run only reports the toolchain and plugin check for the app type you picked, and the report header names the target (for example `Target: Tauri v2`).

The Doctor runs in the background: while it works a spinner shows next to the buttons with **Checking Tauri v2…** (or SwiftUI app, Vanilla WebView, Capacitor 9), the buttons are disabled, and when it finishes the notice changes to **Doctor check completed (…)**. The checks for the chosen app type — the Doctor target, the framework plugin state and the framework toolchain — are listed first at the top of the report, before Xcode, xcodebuild, Swift and the other environment checks, and the report scrolls back to the top after every run.

Every run checks this Mac and the app's own state:

- Xcode developer directory, `xcodebuild` and `swift` versions
- optional tools such as XcodeGen, Git, Node/`npx` and `uv`/`uvx`
- the settings database path and its permissions
- how many API keys are stored (account names only, never values)
- MCP servers, skills, Agent Terminal status, automation settings, workspace tool rounds and session memory counts
- the framework plugin and toolchain for the chosen target (or every enabled plugin in a full run)

From a terminal the same targeted check is available as `--doctor swiftui`, `--doctor webview`, `--doctor capacitor`, `--doctor tauri` or `--doctor all`.

Press **Save Report…** to save a plain text file or **Copy** to put it on the clipboard. The report never contains passwords, API keys or full prompts, and secret-looking text is automatically redacted. Share the saved report when reporting a problem or asking for support.

## Project instructions, context & source cleanup

Press **Choose Project Folder…** and pick a folder containing an `.xcodeproj`, `.xcworkspace`, `.iosproject` or `project.yml`.

- **Active instructions** shows every instruction file the agent will load for that project (`AGENTS.md`, `CLAUDE.md`, `.cursorrules`, `.claude/CLAUDE.md`, `.github/copilot-instructions.md`), how many characters each contains and whether a file was truncated. It also shows the estimated Swift source context size. If prompt plus sources are very large (over about 180,000 characters), the agent writes a **Context warning** in its output before sending.
- **Unused Swift file cleanup** starts with **Analyze (Dry Run)**. It reads the project's Swift files and lists which appear needed and which appear unused; nothing is moved. Review the list carefully. If you agree, press **Move Unused to Backup**: files are moved (not deleted) into `.iosbuildassistant-backups/unused-swift-<timestamp>/` inside the project. Only the 2 newest prune snapshots are kept per project; older ones are pruned automatically, and deleting the project removes the folder. Press **Undo Last Cleanup** to copy them back from that folder. Always check that the project still builds after a cleanup.

## Preset bundles

A preset bundle is a small JSON file containing slash commands, hooks and permission rules — no API keys, no tokens and no machine-specific paths. Use it to move settings between Macs, keep a favourite setup, or share a team recipe.

- **Save Current Settings as Preset** captures the current commands, hooks, permission rules and Auto mode setting into the list.
- **Export…** saves a preset as a `.json` file.
- **Import Preset…** reads one or more exported files. Imported presets appear in the list.
- **Apply** merges the preset into your current settings: matching command names or rule/hook ids are replaced, everything else is left untouched. Applying does not run any hooks or commands; it only updates settings.
- **Restore Built-ins** brings back the two starter bundles:
  - **Require build/test before finishing** adds a built-in `/build-test` command and a **Stop** hook that checks Swift syntax when an agent run finishes. If the check fails, fix the errors before finishing.
  - **Safe diff review** adds a `/safe-review` command and a rule that asks before deleting or moving files.

Bundles are stored locally in SQLite under `agent.presets.v1`.

## MCP prompts & skill discovery

MCP servers can offer reusable prompts in addition to tools. In **MCP prompts & skill discovery**:

1. Choose an enabled MCP server with a valid endpoint (remote HTTP or local stdio).
2. Press **Discover Prompts**. Local stdio servers start only for the discovery request and close immediately afterwards.
3. Discovered prompts are listed with their description and any arguments (`*` means required).
4. Press **Import as Command** beside a prompt. It is added to **Settings → Automation → Custom slash commands** as `/mcp-<server>-<prompt>` so you can use it from any prompt like other slash commands.

If a server does not support prompts, the message says it connected but exposes no prompts; tools still work as before.

## Slash commands stored with a project

Custom commands can live in the project itself under `.iosbuildassistant/commands/<name>.md`, so they travel with git and are shared with collaborators. A file may start with simple front matter:

```
---
name: localize
description: Add missing translations
---

Check every user-facing string and add missing Localizable.xcstrings entries across all languages. Focus: $ARGUMENTS
```

In **Settings → Automation → Custom slash commands**:

- **Save to Project Folder…** writes your custom (non built-in) SQLite commands as Markdown files in that folder.
- **Load from Project Folder…** imports Markdown commands from a project into the global list.
- Project folder commands are also loaded automatically when you use that project; a project file with the same name takes priority over the global command.

## Related Help topics

- **Automation, hooks, commands & usage** for plan approval, plan-only mode, permission rules, hooks, slash commands, session memory and token usage.
- **Edit with AI** for steering messages, subagents, active instructions and Lottie previews.
- **Start Here — Plain-Language Guide** for a complete overview in everyday language.
- **What's New — visual tour of 1.0** for the recent feature tour and its hand-drawn PDF guide.
