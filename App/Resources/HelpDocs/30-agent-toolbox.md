---
id: agent-toolbox
title: Agent toolbox — better edits, questions, plans and search
subtitle: The workspace and local tools the coding agent can use: exact string edits, multi-file patches, glob/regex search, image reading, ask_user, working plans, on-demand skills, background subagents, context compaction, request retries, history search and optional web search.
icon: wrench.and.screwdriver
category: AI tools
order: 30
---

## Why this toolbox

The built-in coding agent (Create with AI, Edit with AI, Fix with AI, Kanban cards) now has a much richer, safer toolset. Every workspace mutation still runs inside the approved project folder, asks for approval and is snapshotted by `ProjectBackupStore` so **Revert** restores the pre-run state. These tools work with every provider and model; the local helper tools are listed in the *Agent toolbox* footer of the system prompt only when they apply.

## File editing tools

- **edit_file** — replaces exact text inside an existing UTF-8 file (`path`, `old_string`, `new_string`, optional `replace_all`). `old_string` must match **exactly once** unless `replace_all` is true, and `new_string` must differ. This is far cheaper and safer than rewriting a whole file: the model sends only the changed lines. CRLF files stay CRLF. The approval sheet shows the affected file and line counts; the file is backed up first.
- **apply_patch** — one approved call can touch several files using the `*** Begin Patch` format:

  ```text
  *** Begin Patch
  *** Update File: Notes/Notes/ContentView.swift
  @@ struct ContentView
       VStack {
  -        Text("Hello")
  +        Text("Notes")
  *** Add File: Notes/Notes/NoteStore.swift
  +import Foundation
  *** Update File: Notes/Notes/Old.swift
  *** Move to: Notes/Notes/Renamed.swift
  ...
  *** Delete File: Notes/Notes/Unused.swift
  *** End Patch
  ```

  Context lines start with a space, removals with `-`, additions with `+`; an `@@` line is an optional section hint. Every hunk is validated in memory before **anything** is written — a missing context line or an ambiguous match rejects the whole patch and leaves the files untouched. Affected files (and move destinations) are backed up first.
- **write_file** stays for new files and complete rewrites; **move_path** and **delete_path** work as before.

## Reading and searching

- **read_file** returns numbered text lines as before, and now also reads **images** (PNG, JPEG, WebP, GIF, HEIC) and **PDFs**. An image is attached to the next model message as multimodal input (providers that support vision can inspect simulator screenshots, design references or assets); a PDF returns its text when it has a text layer, otherwise page 1 is rendered as an image.
- **search_files** accepts `regex: true` for regular-expression search, `include` / `exclude` glob lists such as `["*.swift"]` or `["*Tests*"]`, and `max_results` up to 400 (file scan raised to 2,000 files, 1 MB each).
- **glob_files** finds files by path pattern: `**/*.swift`, `Notes/**/*View.swift`, `Model?.swift`.

## Asking, planning and skills

- **ask_user** — when a requirement is genuinely ambiguous or a design decision would change the app, the agent can ask 1–3 concise multiple-choice questions (with a free-form field, your recommended option first). Pick an option or type an answer in the modal dialog; **Skip** returns "dismissed" and the agent continues with sensible defaults. `ask_user` is disabled automatically in the Autonomous AI Queue so background cards never block.
- **update_todos** — for tasks with 3+ steps the agent maintains a working plan (pending / in_progress / completed), shown in the Live Log ("Working plan: 2/5 done — now: …"), stored per project and returned to the agent as a checklist.
- **On-demand skills** — instead of pasting every enabled skill's full instructions into every prompt, the system prompt lists a compact index (id, name, description) and the model calls `skill` to load the full instructions of the skills it actually applies. Fewer tokens, sharper instructions; `/skill-name` mentions in the prompt still work.

## Reliability

- **Provider request retries** — each request is retried up to N attempts (default 4, set in **Settings → Automation → History search & provider resilience**): 429 rate limits, 5xx, timeouts and unreachable-network errors wait with exponential backoff (2s → 10s, capped) and jitter, honouring `Retry-After` up to 15 minutes. 400/401/403/404, certificate failures and cancellations are never retried. The Live Log shows "Retrying in 12s — attempt 2 of 4". After retries are exhausted the existing fallback chain still switches profile.
- **Tool-argument repair** — local or smaller models sometimes send `"limit": "20"`, stringified objects, `null` optionals, unknown keys, markdown-fenced JSON or tool names from other harnesses (`bash`, `grep`, `ls`, `read`, `edit`). The runtime repairs only what the tool schema makes unambiguous, renames known aliases, logs the repair and tells the model how to call the tool correctly next time. Required fields are never invented.
- **Empty-stop retry** — if a model ends its turn with no text and no tool call, the loop asks it once to continue instead of failing the run.
- **Context compaction** — before each step the estimated prompt size is compared to the model's context window; above `window − max(15%, 16k tokens)` older assistant/tool turns are replaced by a compact summary while the system prompt, the task and the latest turns stay verbatim. The Live Log shows "Context compacted: 12 earlier messages summarized (78% → 31%)" and a "Context: N% of M tokens" meter from 50%. The `/compact` slash command asks the model to write a dense state note you can paste into a fresh run.
- **Kanban auto-fix** — when *Verify build after each task* fails, the queue asks the AI to repair the reported compiler errors up to the **Auto-fix** count (0–3, default 1). Each fix is applied with its own backup snapshot, re-verified, and the card keeps the snapshot from before it ran so **Revert** still restores the pre-card state.

## Subagents

`delegate_subagent` sends a focused read-only investigation to a child agent with a fresh context. The child can use the workspace read tools (`list_directory`, `read_file`, `search_files`, `glob_files`) inside the same sandbox but cannot modify anything. Set `background: true` and the main agent keeps working while the child runs; when it finishes the findings arrive automatically as a `<background-result kind="subagent">` message. Cancel or Stop cancels running subagents.

## Memory, history and export

- **History full-text search (SQLite FTS5)** — saved Agent Terminal transcripts, finished background sessions and lessons are indexed. Search them in **Settings → Automation → Search past sessions and transcripts**; the agent can also call `search_past_sessions` itself.
- **Auto session titles** — history rows get a short title derived from the first prompt and project name.
- **Export transcripts** — the Agent Terminal menu offers **Export Transcript…** (plain text), **Export Markdown…** (headings, commands and output in fenced blocks) and **Export JSON…**. Finished background sessions have **Export Markdown…** too.
- **Scheduled automations** — see the Automation topic: cron-scheduled Kanban card creation while the app is open.

## Optional web search

Turn on **Settings → Automation → Web search tool (websearch)** to let the agent search the web (DuckDuckGo HTML, no API key) for current documentation. Results are title/URL/snippet only, treated as untrusted reference, and the tool is still gated by the `.web` permission rules.

## MCP resources and OAuth

- MCP servers can expose **resources**: the agent lists them with `list_mcp_resources` and reads one with `read_mcp_resource` (URI templates included).
- Remote HTTP MCP servers that use OAuth 2.1 can be signed in directly from **Settings → MCP → Sign in with OAuth…**: discovery of the protected-resource and authorization-server metadata, dynamic client registration, PKCE S256 in the browser with a loopback redirect, token exchange, and automatic refresh of expired access tokens. **Sign Out** removes the stored tokens. Static Bearer tokens keep working as before.
- Local stdio servers stay on-demand only and are unaffected.
