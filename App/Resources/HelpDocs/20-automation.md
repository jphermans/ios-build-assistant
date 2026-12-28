---
id: automation
title: Automation, hooks, commands & usage
subtitle: Approve AI plans, hook into agent tools, define slash commands, load project instructions and track token usage per project.
icon: gearshape.2
category: AI tools
order: 20
---

## Overview

**Settings → Automation** collects features inspired by modern terminal coding agents:

1. **Plan approval gate** — review the agent's plan before any file is written.
2. **Workspace tool rounds** — set the maximum tool-call turns before the app asks for a final answer.
3. **Agent hooks** — custom shell commands around tool calls (validate, format, block, log).
4. **Custom slash commands** — reusable prompts such as `/review` or `/localize`.
5. **Project instruction files** — `AGENTS.md`, `CLAUDE.md`, `.cursorrules` loaded into Edit/Fix with AI.
6. **Session memory** — local lessons learned between sessions, with a Memory Center, pin/edit/search and export/import.
7. **Token usage & context tracking** — tokens, estimated cost and a context-window meter, including **total tokens used per project saved in SQLite**.

All settings live in `settings.sqlite3` and apply to the next AI run.

## Workspace tool rounds

When the coding agent runs with workspace tools (native tool calling, the text tool protocol, or Codex OAuth), it can take several rounds of terminal, read, search and write calls before returning its final answer. The **Workspace tool rounds** card sets the maximum number of those tool turns (default **32**, range **4–200**, step 4) before the app stops the loop and reports how many rounds were used.

- Increase it for very large `/review` or multi-file edit requests that need many inspection and edit commands.
- Decrease it if you want long agent runs to stop sooner.
- **Reset to 32** restores the default. The value is saved immediately in SQLite (`agent.workspaceToolMaxRounds.v1`) and applies to the next AI run for every workspace-tool provider, including Codex OAuth and Codex CLI text-tool runs. External Agents manage their own tool loops and are not affected.
- The limit only counts tool-call turns; a final answer without tool calls always finishes the run. When the limit is reached, the message suggests continuing the task or splitting a very large request.

## Plan approval gate

### What it does

When enabled, **Create with AI** and **Edit with AI** do not write files immediately. The coding agent first returns its `<plan>` and the files it wants to write; the app opens an approval dialog listing the plan and file names. You choose:

- **Approve & Write Files / Approve & Apply Changes** — the normal flow continues (scaffold, validation, XcodeGen, backups, version bump, project database).
- **Cancel** — nothing is written or changed. The agent output keeps the plan for reference and your prompt stays in the editor so you can adjust it and try again.

### How to use it

- Toggle **Review plan before writing files** under the prompt in New Project or Edit with AI, or set the default in **Settings → Automation**.
- The setting is saved immediately as `agent.planApproval.v1` and remembered for future runs.
- **Icon-only edits** skip the gate because no AI plan is generated.
- **Fix with AI** and **Verify with Terminal** repair turns skip the gate so compiler-error repair stays automatic.
- The stored plan is still saved to the project's verification plan after approval and is used by **Verify UI**.

### When to use it

Turn it on for large Create/Edit prompts or unfamiliar models. Turn it off when you want the fastest loop for small changes and already rely on **Revert Last AI Edit** backups.

## Custom slash commands

### Built-in commands

Open the **Commands…** menu beside **Mention…** above the prompt, or type a command as the first word of the prompt:

| Command | What it does |
| --- | --- |
| `/review` | Review for bugs, reliability, accessibility and edge cases; fix concrete problems without changing the concept/design. |
| `/tests` | Add or update focused Swift Testing unit tests without changing app behaviour. |
| `/fix-build` | Diagnose compiler/build errors at the root cause and apply minimal correct fixes. |
| `/polish-ui` | Improve spacing, hierarchy, contrast, typography and adaptive layout while keeping every feature. |
| `/commit` | Inspect git status/diff and create clean logical commits; never commit secrets. |
| `/app-store` | Review App Store readiness: title, subtitle, description, keywords, screenshots guidance, privacy/category fit. |

### How invocation works

- A command expands only when it is the **first token** of the prompt: `/review focus on dark mode`.
- Everything after the command is passed as **arguments**:
  - If the template contains `$ARGUMENTS`, each `$ARGUMENTS` is replaced with the arguments.
  - If the template has no `$ARGUMENTS` and arguments were typed, they are appended under **Additional instructions:**.
- Typing only `/review` leaves `$ARGUMENTS` empty; the rest of the template still applies.
- **Agent Skills keep working:** `/skill-id` or `@skill-id` mentions in the middle of a prompt are not treated as slash commands. A command name only matches when it is the first token and matches an enabled command.
- Unknown `/name` tokens are left untouched.
- Slash commands work in both **New Project / Create with AI** and **Edit with AI**, with API providers and External Agents.

### Create your own

In **Settings → Automation → Custom slash commands**:

1. Press **Add Command**. A `/my-command` entry is added.
2. Edit the name (lowercase letters, digits and hyphens; max 32 characters), description and template.
3. Press **Reset Built-ins** to restore the default commands; delete any command with the trash button; toggle commands on/off with the switch.

Useful custom examples:

- `/localize` — "Audit all user-facing strings, add missing `Localizable.xcstrings` keys for the project's languages, keep placeholders identical across languages and check Right-to-Left layout for Arabic."
- `/privacy` — "Add a clear privacy policy screen and App Store privacy notes for the data this app uses; never add trackers or analytics."
- `/design` — "Refactor spacing, typography and colour tokens into one `Theme` file; keep the visual concept and all features."
- `/release` — "Bump version and build number, update What's New/README text, verify the build and summarize release notes."
- `/darkmode` — "Check every screen in light and dark mode, fix hardcoded colours and verify text contrast."

Templates are stored in SQLite under `agent.slashCommands.v1`. The prompt panel shows a preview line when a command will expand, including the expanded character count.

## Permission rules & auto mode

The **Permission rules & auto mode** card defines allow / ask / deny policies checked before workspace file tools, terminal commands, MCP tools and web tools. Rules are evaluated in order; the first matching enabled rule wins. Patterns support `*` and `?` wildcards (anchored, case-insensitive) or plain case-insensitive text. A rule can target **Any tool**, **Shell command**, **Read path**, **Write / edit / delete**, **MCP tool** or **Web access** and matches the action name, target path/command/URL or both.

- **Allow** runs the matching operation without asking (for example `git status*`).
- **Ask** always prompts for approval, even if the folder is trusted or a workspace tool was previously always allowed.
- **Deny** blocks the operation before hooks or execution and returns an error to the agent (for example `rm -rf*` or `*.env`).
- Built-in presets add block rules for destructive `rm -rf`, secret `.env` writes and `.ssh` paths, ask before `git push`, and allow read-only `git status`. Rules persist in `agent.permissionRules.v1`.

**Auto mode** (`agent.autoMode.v1`) runs unlisted safe operations automatically: read-only path operations and ordinary in-project `write_file`/`create_folder` work without a prompt. Risky operations still ask unless a rule explicitly allows them: `delete_path`, `move_path`, non-read-only shell commands, MCP and web calls, and paths containing secrets or credentials (`.env`, `.ssh`, `.aws`, `.git/`, `AuthKey`, `.p8`, keychain, `settings.sqlite3`). Folder trust for the Agent Terminal is still required, and explicit Deny rules always win. With auto mode off, the app's existing approvals and project trust behavior apply.

## Agent hooks

### What hooks are

Hooks are shell commands (`/bin/zsh -lc`) that run around the coding agent's tools. They are **opt-in**: nothing runs unless a hook is enabled in **Settings → Automation → Agent hooks**. Hooks apply to the built-in agent's workspace, MCP and Agent Terminal tools (and the Stop event after a completed generation); External Agents use their own tools.

### Events

- **PreToolUse** — before a tool runs. Exit code **2** blocks the tool call and returns stderr to the agent as an error result. Other non-zero exits are logged but do not block.
- **PostToolUse** — after a tool returns. Output/exit status is logged; non-empty stdout/stderr or non-zero exit is appended to the tool result as a warning for the model.
- **Stop** — when the agent finishes a generation (after files are validated). Output is logged; exit code 2 flags an issue in the Agent output but does not discard files. Useful for notifications, logging or running a quick final check.

### Tool matching

The **Tools** field supports:

- empty, `any` or `*` — every tool;
- exact names such as `terminal`, `terminal_control`, `write_file`, `move_path`, `delete_path`, `read_file`, `search_files`, `create_folder`, `list_directory`, or `mcp_` qualified MCP tool names;
- comma-separated lists: `write_file,move_path,delete_path`;
- prefixes by omitting the suffix (`write` matches `write_file`) or with a wildcard (`mcp_*` matches every MCP tool).

### Input available to hooks

Hooks receive JSON on **stdin** and the same information in environment variables:

| Environment variable | Meaning |
| --- | --- |
| `IOSBA_HOOK_EVENT` | `PreToolUse`, `PostToolUse` or `Stop` |
| `IOSBA_HOOK_NAME` | Hook name |
| `IOSBA_TOOL_NAME` | Tool being called (empty for Stop) |
| `IOSBA_TOOL_ARGUMENTS` | Raw JSON arguments string of the tool call |
| `IOSBA_TOOL_PATH` | Best-effort path extracted from arguments (`path`, `file_path`, `target`, `source`, `destination`, `relative_path`) |
| `IOSBA_TOOL_RESULT` | Tool result text (truncated to 8,000 characters; PostToolUse/Stop) |
| `IOSBA_PROJECT_FOLDER` | Current project working folder |
| `IOSBA_PROJECT_NAME` | Current app/project name |

Stdin JSON looks like:

```json
{
  "hook_event_name": "PreToolUse",
  "hook_name": "Block destructive rm -rf commands",
  "project_name": "DemoApp",
  "cwd": "/Users/you/Developer/DemoApp",
  "tool_name": "terminal",
  "tool_arguments": "{\"command\":\"rm -rf build\"}",
  "tool_input": { "command": "rm -rf build" },
  "timestamp": "2026-12-24T12:00:00Z"
}
```

### Exit codes, timeouts and safety

- **0** — success; stdout is logged as hook output.
- **2** — block (PreToolUse only); stderr is shown to the agent as `Blocked by PreToolUse hook “name”: …`.
- Any other non-zero exit or timeout — logged as a warning, never blocks the tool.
- Default timeout is **30 seconds**, adjustable per hook from 2 to 120 seconds; timed-out hooks are terminated (`SIGTERM`, then `SIGKILL`).
- Hooks run with your normal user permissions and are **not sandboxed**. Only enable hooks you trust and review commands before enabling them.

### Built-in presets

Use **Add Preset…** to add any of these (existing presets are not duplicated):

- **Format written Swift files (swift-format)** — PostToolUse on `write_file`: runs `swift-format format --in-place` on `.swift` files when `swift-format` or `xcrun swift-format` is installed.
- **Block destructive rm -rf commands** — PreToolUse on `terminal`/`terminal_control`: blocks `rm -rf` patterns.
- **Block writes to secret files** — PreToolUse on `write_file`, `move_path`, `delete_path`: blocks `.env`, `*.pem`, `*.p12`, `*.key`, `*id_rsa*`, `*token*`, `*secret*` paths.
- **Validate Swift syntax after write** — PostToolUse: runs `xcrun swiftc -parse` on a written Swift file (disabled by default).
- **Log finished agent run** — Stop: writes a timestamped line to Agent output.

### Custom hook examples

Block dangerous package manager commands and Windows/Unix destructive commands:

```sh
if printf '%s' "$IOSBA_TOOL_ARGUMENTS" | grep -Eiq 'rm[[:space:]]+-rf|sudo[[:space:]]+rm|git[[:space:]]+clean[[:space:]]+-[a-z]*f'; then
  echo "Blocked: destructive command requires a manual run." >&2
  exit 2
fi
```

Run SwiftLint after a Swift file write (only if installed):

```sh
if [ "${IOSBA_TOOL_PATH##*.}" = "swift" ] && command -v swiftlint >/dev/null 2>&1; then
  swiftlint lint --path "$IOSBA_PROJECT_FOLDER/$IOSBA_TOOL_PATH" --quiet || true
fi
```

Protect a project file:

```sh
case "$IOSBA_TOOL_PATH" in
  project.yml|*.xcodeproj/*|Info.plist|*.entitlements)
    echo "Blocked by project hook: $IOSBA_TOOL_PATH is protected." >&2
    exit 2
    ;;
esac
```

Notify when an agent run finishes (macOS):

```sh
osascript -e "display notification \"Agent finished $IOSBA_PROJECT_NAME\" with title \"iOS Build Assistant\""
```

Hooks are stored in SQLite under `agent.hooks.v1`. Edits save immediately.

## Project instruction files

When **Load project instruction files** is enabled (default: on), **Edit with AI** and **Fix with AI** read standard instruction files from the project folder and add them to the coding agent's system prompt.

### Which files are loaded

Root files, in this order:

1. `AGENTS.md`
2. `CLAUDE.md`
3. `.cursorrules`
4. `.claude/CLAUDE.md`
5. `.github/copilot-instructions.md`

Then nested `AGENTS.md` and `CLAUDE.md` files up to three path components deep (shallowest first), skipping hidden/build/dependency folders such as `.git`, `build`, `.build`, `DerivedData`, `Pods`, `node_modules` and `.iosbuildassistant-backups`.

### Limits

- Up to **8 files**.
- **12,000 characters per file**.
- **24,000 characters total**.

When a file or the total is truncated, the Agent output reports a warning and the prompt notes the truncation. The loaded file names and character count are logged at the start of every Edit/Fix run so you can confirm what was applied.

### How to use it

Add an `AGENTS.md` (or `CLAUDE.md`) at the project root for project-wide conventions, and nested `AGENTS.md` in feature folders for local rules. Example:

```markdown
# Project instructions

- SwiftUI iOS 18+, @Observable stores, NavigationStack.
- Keep every existing screen and feature when editing.
- UI text goes through Localizable.xcstrings for all supported languages.
- Use the project's Theme tokens; support light and dark mode.
- Never hardcode secrets or API keys.
- Run swiftc -parse on changed Swift files before reporting done.
```

- Project instruction files are only read for existing projects (Edit with AI / Fix with AI); New Project has no project folder yet, so put creation rules in a **Skill** or your prompt.
- All loaded files are combined in the order above; if two instructions conflict, the more specific nested file appears later and should win, but avoid contradictions.
- Toggle off in **Settings → Automation** (stored as `agent.projectInstructions.v1`) to ignore these files.

## Session memory

The **Session memory** card in Settings → Automation makes the agent smarter between sessions without changing the model itself. It combines automatic capture, optional end-of-run lesson distillation and a Memory Center, all stored locally in SQLite (`agent.sessionLessons.v1`, max 200) with secrets redacted.

![Session memory Memory Center in Settings → Automation: learning and lesson-distillation toggles, search and scope filters, Semantic and Show superseded checkboxes, Add/Export/Import buttons, stored/pinned/superseded counts, and memory cards with pin, Edit and Delete controls.](help-session-memory)

### What is captured automatically
- **Project conventions** detected from applied Swift files: `@Observable` state, `NavigationStack` navigation, SwiftData (`@Model`/`ModelContainer`), Swift Testing (`import Testing`), `Localizable.xcstrings` / `String(localized:)`, `App/` source layout and AppTheme usage.
- **Task records** after an AI apply/create: prompt summary, files touched and provider/model (no full response bodies).
- **Build results** after Build & Install: scheme, configuration, target, success/failure, compiler error count/summary.
- **Compiler-fix lessons** after successful Fix with AI: error signatures, changed files and model.
Project lessons stay tied to the project folder and are never returned for other projects. Toggle **Learn and recall from AI sessions** off (`agent.sessionMemory.enabled.v1`) to stop capture, distillation and recall.

### Optional: distill higher-level lessons after AI runs
The **Distill higher-level lessons after AI runs** toggle (`agent.sessionMemory.distiller.v1`, default on) runs fire-and-forget after a successful Create/Edit/Fix with AI (HTTP/OpenAI-compatible/Anthropic/Google/Codex provider runs; external agents are skipped). It uses the **same provider/model/token as the run** to turn the session (prompt, changed files, selected file excerpts, outcome) into at most 5 structured JSON lessons: title, text, scope (`project`, `technology` or `global`), tags and confidence 0–1. Failures are ignored and never affect the AI task.

**Confidence and superseding:** a new distilled lesson that is similar to an older memory (same scope/project, token-overlap ≥ 0.58) supersedes the old one when its confidence is not lower; the old memory is marked **SUPERSEDED**, hidden from recall/search (unless **Show superseded** is on) and kept for history. A lower-confidence similar lesson is rejected. **Pinned** memories are protected from superseding; a higher-confidence similar lesson only refreshes their confidence. Distilled text is redacted; prompts tell the model never to include secrets.

### Memory Center
The Session memory card is a full local Memory Center:
- **Search:** keywords plus local NaturalLanguage sentence-embedding similarity (**Semantic** checkbox), scope filter (Project/Technology/Global), **Show superseded**.
- **Pin:** the pin button gives a memory a recall boost and protects it from superseding.
- **Add / Edit:** Add Memory opens an editor for title, fact/rule, scope, tags, confidence slider, pinned and optional project name/folder; Edit changes an existing memory and marks it Manual. Delete removes a memory (and any older memory it superseded).
- **Export Memory… / Import Memory…:** export all memories to a JSON file; import merges an exported file, keeping the newer entry for matching keys, re-redacting text and clamping confidence.
- **Clear All Memory** removes all stored lessons; confirmation is shown in the card status line.

### How recall works every run
Before Create / Edit / Fix with AI, the app scores active (non-superseded) memories using the project folder, prompt/file keywords, recognized tags and local semantic similarity; pinned memories get a boost. Up to 6 memories (~1,600 characters) are injected into the system prompt as `=== LEARNED SESSION MEMORY (local, from earlier sessions; current request wins) ===`. The live output log shows `Recalled N session memories: “…”`, and each recalled entry increments its use count. Only this memory section and the short task/build/fix/summary text are stored — never API keys, tokens or full prompts/responses from the provider.

## Background sessions & notifications

Builds, Create/Edit/Fix with AI and tracked repairs are recorded as background sessions. Each session keeps its kind, project, start/end time, status (Running/Completed/Failed/Cancelled), summary and a secret-redacted output tail in SQLite (`agent.backgroundSessions.v1`, newest 40). Tasks keep running when you switch pages or close the main window while the app stays in the menu bar; task results are never tied to a particular screen.

- **Notifications:** a macOS notification is sent when a tracked task finishes, fails or is cancelled (first use asks for notification permission; toggle in **Settings → Automation → Background sessions & notifications**, key `agent.backgroundNotifications.v1`). Clicking a notification activates iOS Build Assistant and opens the session result sheet with its summary and output (Copy Output available).
- **Open Latest Result** or **View Result** in the card opens the same result sheet from inside the app. **Clear Finished** removes completed/failed/cancelled records while leaving running tasks.
- **Interrupted tasks:** if the app quits while a session is still running, the next launch marks it Failed with “Interrupted — the app quit before this task finished.” so stale Running entries never linger.

## Token usage, cost and context

### What is tracked

Every built-in provider API request records:

- timestamp, provider, model and current project name;
- input (prompt) tokens and output (completion) tokens;
- whether the numbers came from the provider or were estimated;
- estimated cost in USD.

**Actual usage** is read from provider response fields:

- OpenAI-compatible: `usage.prompt_tokens`, `usage.completion_tokens`;
- Anthropic: `usage.input_tokens`, `usage.output_tokens`;
- Google: `usageMetadata.promptTokenCount`, `usageMetadata.candidatesTokenCount`.

If a provider omits usage, the app estimates tokens from request/response size (4 bytes ≈ 1 token) and marks the request **est.** Local/free models cost $0. Codex CLI, External Agents and Apple Foundation Models on-device calls are not counted.

No prompt text, file contents or responses are stored in usage records — only counts and metadata.

### Dashboard

**Settings → Automation → Token usage & context** shows:

- total requests, input/output/total tokens and estimated cost;
- **Context window estimate** from the latest request's input tokens versus the model family's context window (4k on-device, 128k GPT-4/o/4.1 defaults, 200k Claude, 1M Gemini, 400k GPT-5/o3/o4; Claude 200k unless a 1m variant; other models default to 128k). This is an estimate from one request, not a live tokenizer count;
- totals **by provider · model**;
- **Total tokens per project (saved in SQLite)** — persistent per-project totals;
- the 12 most recent requests;
- **Reset Usage History** — clears both recent records and per-project totals.

### Cost estimates

Costs use approximate public list prices per 1 million tokens and are estimates only — your provider plan, caching, reasoning tokens or custom endpoint pricing can differ. Known model families include GPT-4o/4.1/5/o3/o4-mini, Claude Opus/Sonnet/Haiku, Gemini Pro/Flash and DeepSeek; unknown models show `cost —`. Free models (`:free`, local, Horde) show $0.

### Saved in SQLite per project

- Recent request records: `settings` table under `agent.usage.v1` (up to 500 entries).
- **Per-project totals:** SQLite table `project_usage` with columns `project`, `requests`, `input_tokens`, `output_tokens`, `cost_usd`, `updated_at`. Every recorded request adds to the row for the active project name (from the running Create/Edit/Fix job), so totals survive app restarts and are independent of the recent-record cap.
- Earlier versions' project data remains untouched; the table is created automatically.

You can inspect totals directly:

```sh
sqlite3 "$HOME/Library/Application Support/iOS Build Assistant/settings.sqlite3" \
  "SELECT project, requests, input_tokens, output_tokens, (input_tokens + output_tokens) AS total_tokens FROM project_usage ORDER BY total_tokens DESC;"
```

## Settings keys quick reference

| Setting | SQLite key / table |
| --- | --- |
| Plan approval gate | `agent.planApproval.v1` |
| Project instruction files | `agent.projectInstructions.v1` |
| Agent hooks | `agent.hooks.v1` |
| Custom slash commands | `agent.slashCommands.v1` |
| Recent usage records | `agent.usage.v1` |
| Per-project token totals | `project_usage` table |
- `agent.permissionRules.v1` — ordered permission rules (effect, scope, pattern, enabled).
- `agent.autoMode.v1` — auto mode bool (default off).
- `agent.backgroundSessions.v1` — tracked background session records and output tails.
- `agent.backgroundNotifications.v1` — completion/failure notification toggle (default on).
- `agent.checkpoints.v1` — checkpoint timeline records per project.
- `ai.fallbackChain.v1` — ordered fallback saved-profile IDs.

## Scheduled automations

The **Scheduled automations** card adds Kanban cards on a cron schedule while the app is open (no background agent is installed). Press **Choose Project Folder…**, give the automation a name, a 5-field cron expression (minute hour day-of-month month day-of-week, for example `0 8 * * 1-5` for weekday mornings) and a card title/prompt, then choose whether the card lands in **Backlog** or **Ready for AI**. **Run Now** triggers it immediately; the toggle pauses it; the row shows the next run time and the last outcome. Automations never call an AI provider themselves — a Ready for AI card waits for your **Run Queue** on the board. Automations are stored as JSON under `agent.automations.v1`.

## Provider retries, web search and history search

- **Provider request attempts** (stepper, 1–8, default 4, key `agent.request.retryMaxAttempts.v1`): 429 rate limits, 5xx errors, timeouts and unreachable-network errors are retried with exponential backoff (2s → 10s, jitter) and `Retry-After` up to 15 minutes. 401/403/400/404, certificate failures and cancellation are never retried. After the attempts the fallback chain still applies.
- **Web search tool (websearch)** (toggle, default off, key `agent.webSearch.enabled.v1`): lets the coding agent search the web with DuckDuckGo (no API key) for current documentation; results are title/URL/snippet only and still gated by `.web` permission rules.
- **Search past sessions and transcripts:** full-text search (SQLite FTS5 table `agent_history_fts`) over saved Agent Terminal transcripts, finished background sessions and lessons; the same index powers the agent's `search_past_sessions` tool.

## Plan only and related tools

- **Plan only — never write files until this is turned off** (top card in Settings → Automation, and also available below the prompt) runs Create/Edit with AI in review mode: the plan and prepared files are shown, nothing is written. Turn it off and run again to apply.
- **Custom slash commands on disk:** use **Save to Project Folder…** to write custom commands to `.iosbuildassistant/commands/<name>.md`, or **Load from Project Folder…** to import them. When editing that project, folder commands load automatically and override global commands with the same name.
- **Preset bundles**, **Doctor & diagnostics**, **MCP prompts discovery**, **unused Swift cleanup** and the **active instructions/context inspector** live in **Settings → Tools**. See the **Tools — Doctor, presets, MCP prompts & cleanup** Help topic for plain-language steps.
