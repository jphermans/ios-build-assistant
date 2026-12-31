# OpenCode → iOS Build Assistant: improvement & feature proposals

> Proposal only — no code, no docs, no version bump. Reference source read at
> `/Users/jphermans/.hermes/cache/scratch/opencode` (anomalyco/opencode, v2.6.7, commit `9d176241`).

**Goal:** Take concrete, proven ideas from the opencode source (agent tools, reliability,
session UX, MCP, autonomy) and turn them into a prioritized backlog for iOS Build Assistant
without copying the whole product or adding third-party dependencies.

**Architecture constraint:** SwiftUI, single window, no third-party dependencies; keep
`SettingsDatabase` SQLite storage, `ProjectBackupStore` snapshots, `AgentToolRuntime`,
`AgentPermissionRules` and the existing BYOK provider layer.

---

## 0. Where we already match or beat opencode (do NOT re-implement)

| Area | Ours | opencode |
|---|---|---|
| Permission rules with wildcards + per-project overrides | `AgentPermissionRules.swift` (`*`/`?` glob, scopes shell/path/writeEdit/mcp/web/any, project folder rules, "Allow always in project" in `AgentToolApprovalPrompt.swift:27`) | `permission/policy.ts`, `permission/saved.ts` |
| Hooks | `AgentHooks.swift` (PreToolUse, PostToolUse, Stop with project folder/name) | `plugin/hooks.ts` (many domains) |
| Fallback chain + Retry-After parsing | `AIFallbackChain.swift`, `AIProvider.swift:743,1203,1250` (HTTP 429 + `Retry-After` + Gemini `retryDelay`) | `variant.ts`, provider plugins |
| Verification repair loop | `AgentVerificationWorkflow.swift:135-224` (`maxRepairAttempts` 1–3, `swiftc -parse` + `xcodebuild`) | "Persistent" variant, goal judge |
| Snapshots, revert, fork from checkpoint | `AgentCheckpoint.swift`, `AgentTimelineSheet.swift` (restore / fork) | `session/revert.ts`, `snapshot.ts` |
| Slash commands, project instructions (AGENTS.md/CLAUDE.md/.cursorrules), usage+context window tracking, background notifications, plan approval, mid-run steering | `AgentSlashCommands.swift`, `ProjectInstructionStore.swift`, `AgentUsageStore.swift`, `BackgroundSessions.swift`, `AgentPlanApproval.swift`, `AgentSteering.swift` | `/commands`, `instruction-discovery.ts`, `session/usage.ts`, `push/`, plan agent, steering |

---

## P0 — Highest value, lowest risk (copy the idea, keep it small)

### 1. `edit` tool — exact string replace instead of whole-file rewrite
**Problem in ours:** the workspace agent can only change a file with `write_file`
(`App/AgentWorkspaceTools.swift:189`), which rewrites the entire file, costs many output
tokens on large Swift files, and can silently drop content when the model truncates.
**opencode:** `tool/plugin/edit.ts` — `{ path, oldString, newString, replaceAll? }`;
`oldString` must match **exactly once** unless `replaceAll: true`; rejects no-op; returns a
unified diff summary; goes through the same permission + snapshot path as write.
**Proposal:**
- Add `edit_file` tool: `path`, `old_string`, `new_string`, `replace_all` (default false).
- Rules: fail with a clear message on 0 or >1 matches (include nearby line hints); CRLF
  tolerant like opencode; strip nothing; write atomically; create `ProjectBackupStore`
  snapshot on first successful edit in a run (same as write_file today).
- Approval prompt shows the small diff (`CodeDiff.swift` already exists).
- Keep `write_file` for new files; tool description tells the model: "prefer edit_file for
  existing files; write_file only for new files or full rewrites".
**Files:** `App/AgentWorkspaceTools.swift` (toolSpecs + handler), `App/AgentToolRuntime.swift`
(approval title), `App/AgentPermissionRules.swift` (scope `.writeEdit`), tests in
`Tests/quota_tests.swift` (match 0/1/N, replace_all, CRLF, permission deny `*.env`).
**Effort:** ~0.5–1 day. **Risk:** low.

### 2. `patch` tool — one call, many files (opencode's `*** Begin Patch` grammar)
**Problem in ours:** multi-file refactors return full files or one tool call per file; a
Kanban card currently re-sends complete files.
**opencode:** `tool/patch-grammar.txt` + `tool/plugin/patch.ts`:
`*** Begin Patch` / `*** Add File: p`, `*** Delete File: p`, `*** Update File: p`
`*** Move to: p2`, hunks with `@@`, `+`/`-`/` ` lines, `*** End of File`, `*** End Patch`.
**Proposal:** implement the same grammar (or a strict subset: Update/Add/Delete + Move)
in Swift as a pure function `PatchParser.apply(files:)` that is atomic (all-or-nothing) and
reports per-file `changed/created/deleted/moved` + a combined diff for the approval sheet.
Wire as `apply_patch` tool. Reuse `CodeDiff.swift` for preview.
**Files:** new `App/AgentPatch.swift`, `App/AgentWorkspaceTools.swift`,
`App/AgentToolApprovalPrompt.swift`; tests: grammar round-trip, context mismatch rejection,
move, add/delete, atomicity.
**Effort:** ~1–1.5 days. **Risk:** medium (parser edge cases; mitigate with strict tests and
"fall back to edit_file / write_file" errors).

### 3. Tool-input repair for BYOK / local models
**Problem in ours:** `AIProvider` + `CodingAgent.runWorkspaceToolLoop` pass tool arguments
straight to `JSONDecoder`; small/local models (Ollama, LM Studio, Apple Foundation Models,
cheap gateways) frequently emit `"limit": "20"`, stringified objects, empty-object
placeholders, wrong aliases (`bash` for `terminal`) or fenced JSON, and the run fails.
**opencode:** `plugin/tool-input-repair.ts` — repairs only when the JSON Schema makes the
intent unambiguous: stringified root/nested object, numeric/boolean strings for schema
number/boolean, null → optional omitted, closed objects drop unknown keys, aliases
(`bash`→`shell`) applied only when no tool has that name, and records a note so the model
can be told how to call it correctly next time.
**Proposal:** write a small schema-guided `AgentToolArgumentRepair.normalize(raw, schema)`
for our 7 workspace tools + terminal + MCP tools (best effort with `[String: Any]`):
- strip markdown fences around JSON; parse outer-quoted JSON strings;
- coerce `"true"/"false"`, numeric strings for integer fields (`offset`, `limit`);
- drop unknown keys when `additionalProperties: false`; omit null optionals;
- alias map `bash|shell|execute|run_command → terminal`, `search|grep → search_files`,
  `read → read_file`, `write → write_file`, `ls → list_directory` when the target exists;
- log a one-line "Repaired tool arguments for X" in the Live Log and append a note in the
  tool result ("next time pass an integer for limit").
**Files:** new `App/AgentToolArgumentRepair.swift`; hook in `CodingAgent.swift` before
`executeToolCall` and in text-protocol parser; tests for each coercion case.
**Effort:** ~1 day. **Risk:** low (never invent required fields; on failure return the
original error).

### 4. Kanban: reuse the verification repair loop + continue on empty stop
**Problem in ours:** `KanbanQueueRunner.swift:393-441` runs `xcodebuild` after a card and on
failure throws `failedAfterChanges` which halts the whole queue — no auto-fix attempt even
though `AgentVerificationWorkflow.swift` already implements N correction turns. Also
`AIProvider.swift:1022,1067,1115,1469` throws on an empty assistant message/stream.
**opencode:** "Persistent" behaviour and goal judge (`plugin/goal.ts` +
`goal/{kickoff,continuation,judge,reminder}.txt`) keep working until the objective is met
with evidence, and changelog v2.6.5 fixed "Continue model execution after an empty stop
response instead of prematurely ending the session".
**Proposal:**
- Option A (small): add `kanbanAutoFixAttempts` (0–2, default 1 when "Verify build after
  each task" is on): on verification failure, feed `buildFailureMessage` diagnostics back to
  the same card's agent for a correction turn, re-apply with an extra snapshot, re-verify;
  only throw `failedAfterChanges` after the last attempt. Surface "Auto-fix attempt 1/1" in
  Live Log + card notes. Ledger: one snapshot per attempt, Revert restores the pre-card state.
- Option B (later): per-card "Definition of done" + optional `goal judge` reviewer call
  (`{"verdict":"done|continue|blocked"}`) for cards without a compiler (UI polish, copy,
  assets) using only evidence in the transcript.
- Small fix: on an empty final response, retry once with "You ended without a message —
  continue or say you're done" instead of throwing.
**Files:** `App/KanbanQueueRunner.swift`, `App/AgentVerificationWorkflow.swift` (share the
repair helper), `App/AIProvider.swift`, `App/AgentWorkspaceTools.swift` (setting key),
`App/KanbanBoardView.swift` (card note); tests: queue continues after auto-fix success,
halts after N failures, snapshot integrity, empty-stop retry.
**Effort:** ~1–1.5 days. **Risk:** medium (queue state machine; needs paused/stop checks).

### 5. Storage-level retry/backoff around provider calls (not just profile fallback)
**Problem in ours:** `AIFallbackChain` switches profile on failure; there is no in-profile
retry schedule, and `Retry-After` is parsed but only used for the user message.
**opencode:** `model-retry.ts` — exponential 2s→capped 10s, 10 attempts, jittered, honours
provider `Retry-After` capped at 15 minutes, **separate 1-hour budget** for
unreachable-network errors (`ENOTFOUND`, `ENETUNREACH`, …), and **never retries certificate
failures**.
**Proposal:** wrap `AIProvider` requests in `AgentRequestRetry`:
- retry 429, 5xx, timeouts, stream interruptions; do not retry 400/401/403/404 or cert/TLS;
- delay = `max(backoff, Retry-After)` capped at 15 min; jitter ±20%; max 4–6 attempts per
  profile (UserDefaults/Settings key), then hand over to `AIFallbackChain`;
- report each wait in the Live Log + `AgentWorkingStatusView` ("Rate limited — retrying in
  12s (attempt 2/5)") and let Stop/cancel interrupt the sleep immediately.
**Files:** new `App/AgentRequestRetry.swift`, `App/AIProvider.swift`, `App/AIFallbackChain.swift`,
`App/CodingAgent.swift`; tests with fake HTTP responses (429 + Retry-After, 503, 401 no-retry,
cancellation).
**Effort:** ~1 day. **Risk:** low.

---

## P1 — Strong UX / capability wins

### 6. On-demand Skills (progressive disclosure) + `skill` tool
**Problem in ours:** `SkillsStore.promptSection` (`App/SkillsStore.swift:843-855`) inlines
every enabled skill's full instructions into the system prompt for every request — token
heavy and dilutes instructions as skills grow.
**opencode:** skills are discovered (local + MCP `plugin/mcp-skill.ts`) and listed by name +
description only; `tool/plugin/skill.ts` loads the full skill body on demand; MCP skill files
are verified by size/digest and cached.
**Proposal:** keep full inlining for the top N pinned skills (or when only 1 skill is on);
for the rest inject a compact index ("Available skills: name — description; call `skill`
to load") and add a `skill` tool returning the full instructions of one skill (cached in
the run). Slash `/skill-name` in the prompt keeps working (`Main.swift:467`).
**Files:** `App/SkillsStore.swift`, `App/CodingAgent.swift` (prompt builder + tool spec),
`App/AgentWorkspaceTools.swift`/runtime; tests: prompt size shrinks, skill tool returns body,
unknown skill error.
**Effort:** ~0.5–1 day. **Risk:** low (falls back to inline when small).

### 7. `question` tool — agent can ask the user mid-run (structured choices)
**Problem in ours:** the agent is told "do not ask clarifying questions"
(`App/CodingAgent.swift:2207`) and can only stop; ambiguous requests either guess or fail.
**opencode:** `tool/plugin/question.ts` + `form.ts`: 1–N questions, each with options
(`multiple: true` allowed), "Recommended" first, a free-form option added automatically,
answers returned as a compact `"question"="answer"` list; dismissing = cancelled error.
**Proposal:** add an optional `ask_user` tool (off in Kanban auto-queue, on in Edit with AI):
`questions: [{ question, options?, multiple? }]`. UI sheet reuses the approval-prompt layout
with radio/checkboxes + free-text field + Skip. Tool result goes back to the model; log in
transcript. Setting "Allow the AI to ask questions" (default on for interactive, forced off
for Autonomous AI Queue).
**Files:** new `App/AgentQuestionPrompt.swift`, `App/AgentWorkspaceTools.swift` (spec),
`App/CodingAgent.swift` (system prompt wording), `App/BuilderView+Agent.swift` (presenter).
**Effort:** ~1–1.5 days. **Risk:** medium (UI concurrency, cancellation, Kanban must never
block on a question).

### 8. `todo` tool — agent-maintained working plan, mapped to Kanban when available
**opencode:** `tool/plugin/todo.ts` + `todowrite.txt` — the model sends the full list each
time (replaces previous); items have `pending/in_progress/completed`; shown as the working
plan; only called when the list changes.
**Proposal:** add `update_todos` tool. In Edit with AI/New Project show a compact checklist
above the Live Log; in a Kanban run, either write subtasks into the card note or create
child cards in Backlog when the list is longer than 3 items (optional). Also makes long runs
resumable after "Stop".
**Files:** new `App/AgentTodoStore.swift` + small view, `App/AgentWorkspaceTools.swift`,
`App/CodingAgent.swift`; tests: replace semantics, status transitions, persistence per
session id.
**Effort:** ~1 day. **Risk:** low.

### 9. Faster, richer search: `glob` tool + regex/include in `search_files`
**Problem in ours:** `search_files` (`App/AgentWorkspaceTools.swift:496-560`) is a
case-insensitive substring scan, visits at most 600 files, skips files > 512 KB, has no
regex, no include/exclude patterns, no path glob; the model often resorts to `terminal`.
**opencode:** `tool/plugin/glob.ts` + `grep.ts` and `filesystem/search.ts` use ripgrep and a
fuzzy file index (`fuzzysort`/`fff`), glob file matching, regex grep with include/exclude and
head-limit.
**Proposal:**
- extend `search_files`: `pattern` (substring by default, regex when `regex: true`),
  `include` / `exclude` glob lists (e.g. `*.swift`, `**/*View*.swift`), `max_results`
  (default 100), return `path:line: text` trimmed to 400 chars, raise visited cap to
  2,000 files; keep skipping `.build`, `DerivedData`, symlinks;
- add `glob_files` tool (`pattern`, `path`) returning sorted relative paths (cap 500);
  implement glob→NSPredicate/NSRegularExpression translation, no external dependency.
**Files:** `App/AgentWorkspaceTools.swift` (+ tests for glob/regex/include/exclude).
**Effort:** ~0.5–1 day. **Risk:** low.

### 10. Multimodal `read_file` (images / PDF)
**Problem in ours:** `read_file` returns UTF-8 text only (`App/AgentWorkspaceTools.swift:461`);
the agent cannot inspect a simulator screenshot, reference image, PDF spec or an image asset.
**opencode:** `tool/plugin/read.ts` — text, images (png/jpeg/gif/webp) and PDFs are returned
as content parts attached to the tool result; text lines are `<line>: <content>`; 2000-line
/ size cap with `next` offset; directories list entries.
**Proposal:** when the path has an image/PDF extension (and size ≤ ~8 MB), return a
multimodal tool result (base64 image part for providers that accept tool images;
otherwise a short text note "image attached via user message" and attach it to the next
request); directories list entries. Respect `AgentPermissionRules` path rules.
**Files:** `App/AgentWorkspaceTools.swift`, `App/AIProvider.swift` (tool result content parts),
`App/AgentToolRuntime.swift`; tests for mime sniffing and fallback text.
**Effort:** ~1 day. **Risk:** medium (provider support differs; must degrade cleanly).

### 11. Session transcript export as Markdown/JSON + auto session titles + history search
**opencode:** v2.6.7 highlight "Export sessions as Markdown"; `session/title.ts` auto-titles
from bounded history (≤100 chars); `session/search.ts` + FTS index + `session-search` tool.
Ours: only "Export Transcript…" plain `.txt` (`App/AgentTerminalTranscript.swift:704`),
`BackgroundSessions.begin(kind:title:…)` needs a caller-supplied title
(`App/BackgroundSessions.swift:167`), memory is a small list (`AgentMemoryStore.swift`).
**Proposal (split):**
- (a) Export: add "Export Markdown…" (role headings, tool calls as fenced JSON blocks,
  timestamps) and "Export JSON" next to the existing `.txt`; same for Background Sessions
  and Kanban card runs.
- (b) Auto-title: after the first completed run, one cheap call (same model, low tokens,
  "give a 4–8 word title") or a local heuristic (project + first verb) fills the session
  title; editable.
- (c) Search: FTS5 virtual table in `settings.sqlite3` over transcripts/lessons; a "Search
  History" field in Background Sessions / Live Log and a `search_past_sessions` tool for the
  agent (reuses `AgentSessionMemory`/`AgentLessonStore`).
**Files:** `App/AgentTerminalTranscript.swift`, `App/BackgroundSessions.swift`,
`App/SettingsDatabase.swift` (FTS table + migration), new `App/SessionHistorySearch.swift`.
**Effort:** (a) 0.5 day, (b) 0.5 day, (c) 1–1.5 days. **Risk:** low/medium.

### 12. Context compaction for long runs (auto + `/compact`) and a visible context meter
**opencode:** `session/compaction.ts` — auto when estimated prompt reaches context window
minus a buffer (default 15%, min 16k tokens), keeps the most recent tokens verbatim
(`keep`), summarizes older history (optionally in background), also triggers on provider
"context overflow" errors and manually via `/compact`; `context-usage.ts` shows measured vs
estimated.
**Ours:** `AgentUsageStore` stores `contextTokens` and `contextWindow()`
(`App/AgentUsageStore.swift:12,77,133-145`), but there is no compaction and long runs just
hit the limit or max rounds (32 default, `CodingAgent.swift:105-123`).
**Proposal:** add a compaction step inside `runWorkspaceToolLoop` (and queue prompts):
when `promptTokens > contextWindow - max(15%, 16k)`, replace older assistant/tool messages
with a summary message ("Summary of earlier work: …"), keeping the last N tokens verbatim;
expose `/compact` slash command; show "Context 62% of 200k" in the Live Log header; on a
provider context-overflow error, compact once and retry the request.
**Files:** new `App/AgentContextCompactor.swift`, `App/CodingAgent.swift`, `App/AgentSlashCommands.swift`
(add builtin `compact`), `App/AgentWorkingStatusView.swift`; tests: trigger math, summary
preservation of last messages, overflow retry once.
**Effort:** ~1.5–2 days. **Risk:** medium (must not lose file paths/tool results needed for
===FILE blocks; keep deterministic).

---

## P2 — Bigger or longer-term ideas

### 13. Background subagents (parallel, follow-up-able) instead of one synchronous read-only child
**opencode:** `tool/plugin/subagent.ts` + `session/subagent-job.ts` + `session/background.ts`
+ `subagent-depth.ts`: subagent gets its own session, can run in the background; the parent
receives a `<background-result kind="subagent">` when it goes idle; follow-ups by session id;
depth limit; stop-tree cancellation.
**Ours:** `App/AgentSubagent.swift` is a single synchronous read-only call (48k char context
snippet, no tools).
**Proposal (phased):**
- Phase 1: let `delegate_subagent` run 2–3 calls concurrently (parallel `async let`) and
  optionally with the workspace read tools (`read_file`, `search_files`, `glob_files`) inside
  the same permission sandbox; return compact findings.
- Phase 2: background subagent job list in Live Log (reuse `BackgroundSessions`), a
  `<background-result>` message injected into the parent conversation, cancellation via the
  existing Stop path; depth limit 2.
**Files:** `App/AgentSubagent.swift`, `App/AgentToolRuntime.swift`, `App/CodingAgent.swift`,
`App/AgentLiveConsoleView.swift`. **Effort:** 1–2 days. **Risk:** medium.

### 14. MCP: OAuth 2.1 sign-in, resources, resilience
**opencode:** `mcp/oauth.ts` (PKCE + loopback callback, dynamic client registration,
metadata discovery, refresh, 401 invalidation, sign out); `tool/plugin/mcp-resource.ts`
(`list_mcp_resources` / `read_mcp_resource`, URI templates); changelog: auto-refresh lists on
status change, no retry storms for missing locations.
**Ours:** `MCPServers.swift` implements `initialize`, `tools/list`, `prompts/list`
(lines 606-636, 954-997), static `Bearer` header (line 688); no `resources/*`, no OAuth
token dance.
**Proposal:**
- Add `resources/list` + `resources/templates/list` + `resources/read`, exposed as the same
  pair of tools as opencode (server-scoped, permission scope `.mcp`).
- "Sign in…" for HTTP servers that answer 401 with `WWW-Authenticate: Bearer
  resource_metadata=…`: discovery, dynamic client registration, PKCE loopback
  (`ASWebAuthenticationSession` or a localhost listener), refresh token storage in Keychain,
  Sign out; tests with a stub HTTP server.
**Files:** `App/MCPServers.swift`, new `App/MCPOAuth.swift`, `App/MCPAgentTools.swift`,
`App/MCPSettingsView.swift`. **Effort:** 2–3 days. **Risk:** medium/high (auth flows, but no
new dependencies).

### 15. Git worktree (or branch) per Kanban task
**opencode:** `worktree/strategies.ts` + `worktree/git.ts` + settings "Worktree" per project;
each session can work in its own git worktree/branch.
**Ours:** snapshots in `.iosbuildassistant-backups` + `LocalGitHistory.swift` for history;
no isolation between cards.
**Proposal:** optional toggle "Run Kanban cards on a git branch" for git repositories:
before a card runs, `git checkout -b kanban/<slug>` (or `git worktree add`), run the card +
verify there, Done → keep branch (offer "Merge into <current>" / "Push & open PR" using
existing `GitHubPublisher`), Revert → delete branch. Fall back to snapshots when the project
is not a git repo. **Files:** new `App/ProjectGitIsolation.swift`, `App/KanbanQueueRunner.swift`,
`App/SettingsView.swift`. **Effort:** 2–3 days. **Risk:** high (user data, conflicts; must be
opt-in and never touch a dirty tree without asking).

### 16. Scheduled / triggered Automations (cron + event prompts)
**opencode:** `automation.ts` + `tool/plugin/automation.ts` — user or model-created
automations with cron trigger + tz, expiry, timeout, coalescing of unchanged timer prompts,
last outcome/output, pause/resume, manual "run now", SQLite lease so only one scheduler runs.
**Ours:** "Settings → Automation" (`App/AutomationSettingsView.swift`, 506 lines) is plan
approval, instructions, hooks, slash commands, usage, permission rules — no scheduled tasks.
**Proposal (optional, bigger):** per-project automations such as "Every weekday 08:00 —
run Doctor + unit tests and add failures to Kanban" or "When a build fails twice — open a
Kanban bug card". Store in `settings.sqlite3` (`automations` table), a lightweight in-app
scheduler on `Timer` while the window is open (no launchd agent), visible in Automation
settings with next run, last outcome, pause/run now. Reuse `KanbanStore` for created cards.
**Effort:** 3–4 days. **Risk:** medium (background timing, sleep/wake, tests).

### 17. `websearch` tool (optional, BYOK/zero-key providers)
**opencode:** `tool/plugin/websearch.ts` + `websearch.ts` (provider abstraction, MCP fallback).
**Proposal:** optional tool "Search the web" using a small pluggable backend (DuckDuckGo
HTML, Brave/Tavily key if set, or a user MCP search server); disabled by default, per-project
toggle + permission scope `.web` (already exists in `AgentPermissionRules`). Useful for
"latest SwiftUI API" questions. **Effort:** 1–2 days. **Risk:** medium (scraping reliability).

---

## Smaller polish worth noting (from the opencode desktop changelog)

- Model details card: show context window, max output, capabilities from `ModelCatalog`
  on hover in the model picker (context meter ties into #12).
- Unified quick search (Cmd+Shift+O): projects + background sessions + help topics +
  slash commands (`session/search.ts` + desktop "Unified search").
- Screen-reader/accessibility mode: announce agent thinking/stopping and approval prompts
  via `NSAccessibility.post(.announcementRequested)`; respect Reduce Motion in the Live Log.
- Continue after empty stop response (already folded into #4) and "retry once with a note"
  for tool-protocol text fallback when a model emits `<tool_call>` with invalid JSON.
- Per-model-family system prompt overlays (opencode `plugin/optimize.ts` has GPT/Claude/
  Kimi/Meta variants): keep our base prompt, add small append-only hints for known families
  (e.g. DeepSeek tool formatting) — low priority, easy A/B via settings.

---

## Suggested sequencing

1. Batch A (1 release, ~2–3 days): #1 edit_file, #3 tool-input repair, #5 request retry,
   #4 Kanban auto-fix + empty-stop retry, #9 glob/regex search. → biggest reliability jump
   for the AI builder and the queue; all low/medium risk; each independently testable.
2. Batch B (~2 days): #2 apply_patch, #6 on-demand skills, #7 ask_user, #8 todo list.
3. Batch C (~2–3 days): #11 export Markdown/JSON + titles + history search, #12 compaction
   + context meter, #10 multimodal read.
4. Batch D (bigger): #13 background subagents, #14 MCP OAuth + resources, #15 git branch per
   Kanban card, #16 automations, #17 web search.

## Validation & tests (per batch)

- Unit tests in `Tests/quota_tests.swift` follow the existing `check(...)` style; every
  new pure function (patch parser, argument repair, retry schedule, todo store, context
  compactor, glob translation, transcript Markdown/JSON encoder) gets its own tests.
- `swiftc -swift-version 5 -O -lsqlite3 -o "$TMP/pt" Tests/quota_tests.swift $(ls App/*.swift | grep -v 'App/Main.swift')`
  then run `"$TMP/pt"` — expect PASS≥1509, FAIL=0.
- UI check in the Debug build at 1400pt: new sheets/toggle copy in Help docs in the same
  batch; version bump + `check_readme_versions` + DMG + release as usual for shipped batches.

## Risks & open questions

- Patch/edit tools change the write path for every AI edit; keep snapshots on the first
  mutation per run and forbid mixing manual edits (existing `ensureNotProtected`) — verify
  Revert restores the pre-run state exactly.
- Tool-input repair must never invent required arguments; when unsure, keep the original
  error so the model can correct itself.
- `ask_user` inside Kanban/queue must never block: forced "off" or auto-skip.
- Auto-fix in Kanban multiplies AI spend per card; default 1 attempt, visible in card notes
  and the usage dashboard.
- MCP OAuth needs Keychain storage for tokens; never log secrets (`SecretRedactor`).
- Compaction is the most delicate change: never summarize away the file list / `===FILE`
  contract; keep the latest user prompt and last tool results verbatim.
