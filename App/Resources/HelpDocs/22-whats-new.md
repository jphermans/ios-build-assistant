---
id: whats-new
title: What's New — visual tour
subtitle: Recent improvements explained in plain words, with hand-drawn guide pages in the PDF manual.
icon: sparkles
category: What's new
order: 22
---

## The visual guide

The Complete Help PDF includes a hand-drawn Excalidraw-style visual guide page before this topic (and before every other diagrammed topic). It shows recent improvements on one page. Press **Save Complete Help as PDF…** in the Help sidebar or footer to get it.

## Code quality: Apple-grade structure (1.19.0)

An internal-quality release with no visible UI changes — the codebase was restructured the way Apple organizes its own apps:
- **The six largest files were split** into focused, single-topic files (CodingAgent into engine + Parsing + Validation + Prompts; SettingsView into core + App tab + AI models; MCPServers into store + clients + context provider; ProjectCreator into core + Versioning + Capabilities + Templates; the New Project view extensions into Icons, Adapt, Create/Adapt/Icon panels).
- **Subprocess tool probes are safer**: output pipes are drained while the tool runs (more than 64 KB of output can no longer make a tool look "missing") and timeouts escalate SIGTERM → SIGKILL so nothing is leaked.
- **Unified logging**: the app now logs to the system log (Console.app, subsystem `io.jphsystems.iosbuildassistant`) — app launch, build starts, bridge starts, tool-probe failures and SQLite write issues are traceable in the field.
- **Concurrency modernized**: 88 Grand-Central-Dispatch hops were converted to structured concurrency (`Task` / `@MainActor` / `Task.detached`); serial dispatch queues remain only where they are the right synchronization tool.
- **The 8,100-line test suite was split** into eight topical test files with an ordered runner — the same 2,070 checks, now navigable per feature.

## Nano Banana icons (1.18.3)

- **The app icon can now be generated with Nano Banana** — Google's Gemini image model — using the **free** Google AI Studio tier. Create a free key at aistudio.google.com (no credit card) and save it in Settings → AI under the Google Gemini provider. A picker next to **Preview icon** chooses the generator: **Auto** uses Nano Banana when a key is saved (it follows icon descriptions much more closely than the free alternatives), **Nano Banana** forces it, **Pollinations (free)** stays keyless. If Nano Banana fails or its free quota is exhausted, the app automatically falls back to Pollinations and then AI Horde.

## Agent Zero: chats cleaned up, file contents inlined (1.18.2)

- **The bridge now deletes the Agent Zero chat it created** as soon as the answer is delivered — every request to Agent Zero opens a fresh chat, and one app task can use several rounds (NEED_FILES retry, repair rounds), which previously left one chat per round in the Agent Zero UI. After this release the chat list stays clean; the app's Agent output keeps the full transcript. Disable with `AGENT_ZERO_DELETE_CHATS=0` on the bridge if you want to keep the chats.
- **File-reference replies are fixed.** Agent Zero answered with `§§include(...)` references to files in its own workspace instead of pasted source, and the run failed with "must define struct ContentView" / "unsafe file path". The create, edit and repair contracts now explicitly require the complete Swift source INSIDE each `===FILE:` block (never include directives, never files written only to the agent's own workspace), and a file-reference reply is rejected with a concrete paste-the-contents instruction so the automatic repair round can fix it.

## Agent Zero long runs fixed (1.18.1)

- **Long Agent Zero answers no longer fail with "returned no text in the HTTP stream".** The app's SSE reader assumed the server's blank lines between events always arrive; on the Agent Zero bridge stream they don't, so the agent's whole reply (arriving after several minutes of agent work) was merged into one unparseable payload and silently dropped. The reader now completes each event when the next `data:` line starts and recovers merged events — the reply, including a `NEED_FILES:` request, arrives and the automatic include-and-retry runs.
- **External-agent runs get 60 minutes** instead of the previous 300-second cap (Agent Zero tasks routinely take 3–10+ minutes; keepalives keep the stream alive meanwhile).
- **Clearer bridge errors:** an unreachable or stopped Agent Zero server now reports "connection failed … is the Agent Zero server still running? Restart it and retry." instead of the empty "Agent Zero HTTP 0:".

## A0 Lite as a built-in external agent (1.18.0)

- Settings → AI → External Agents now ships an **A0 Lite (Local / Remote)** preset: A0 Lite is the small standalone terminal agent from the Agent Zero project, and it speaks the Agent Client Protocol natively — executable `a0lite`, argument `acp` are already filled in. Install A0 Lite (`curl -LsSf https://a0lite.agent-zero.ai/install.sh | sh` or `pip install a0lite`), configure its model once, press Save and Test Connection.
- **Remote:** duplicate the A0 Lite agent, set the executable to `ssh` and the arguments to `user@your-server a0lite acp` — the agent then runs on your server and streams back through SSH (SSH key login required). See Help → External Agents for the full recipe.

## Live model chip and easier external-agent picking (1.17.1)

- The live agent output header shows a **model chip** — provider · model, or External Agent · name — for every running Create with AI / Edit with AI task, and the Fix with AI row shows the same while a fix runs. Hover it to see what it means.
- **Pause and switch a model, and the app follows:** when you pause a task, choose another saved model and continue, the chip switches to the new model from that moment on — and so do the **Provider & model for this prompt** picker, the next prompt and the pause sheet.
- External agents are easier to find: the **Provider & model for this prompt** picker (in the prompt panel of Create with AI, Edit with AI and Fix with AI) lists every **enabled** external agent — and it now says in orange when agents exist but are disabled and where to enable them. **Saving an agent in Settings → AI → External Agents enables it automatically**, so a configured Agent Zero or Hermes appears in the picker right away.

## Agent Zero and Hermes as external agents, the simple way (1.17.0)

- Connecting **Agent Zero** now takes two fields: open Settings → AI → External Agents → the **Agent Zero (Local / VPS)** agent, paste your Agent Zero address (for example `http://192.168.188.110:30080`, or `https://a0.example.com` for a VPS) and its API token, press Test Connection — done. The app starts and stops a small bridge program itself; there is nothing to install, and no terminal or config file. A copied `…/v1/chat/completions` link is trimmed automatically.
- **More than one Agent Zero?** Add one agent per instance — each Agent Zero server gets its own bridge, so a second machine and a VPS instance can be picked per prompt. Errors say exactly what is wrong (unreachable address, wrong token).
- **Hermes connects without a bridge:** its OpenAI-compatible API server plugs straight into the HTTP/SSE transport — URL `http://127.0.0.1:8642/v1/chat/completions`, token = your Hermes `API_SERVER_KEY`. On the instances themselves almost nothing is needed: Agent Zero only asks you to copy its MCP/API token from its Settings; Hermes needs its API server enabled once.

## Compatible providers list with standard LM Studio / Ollama endpoints (1.16.0)

- AI Settings has a **Compatible providers** chooser under the Provider dropdown: picking **LM Studio** fills in the standard endpoint `http://localhost:1234/v1`, picking **Ollama** fills in `http://localhost:11434/v1` — and saves the choice into the compatible-providers list, so it can be chosen again afterwards (with its Base URL, default model and saved API key) and activated with **Use with AI**.
- The app **starts and stops the local server according to the need**: prompts, Test Connection and Refresh Models start a stopped LM Studio or Ollama server themselves (and wait until it answers), AI Settings has Start/Stop buttons next to the server state, and stopping the server frees its memory for Xcode when local models are not needed.
- Every compatible endpoint you save joins the list, and more compatible providers can be added under *OpenAI-compatible providers* (vLLM, LiteLLM, llama.cpp, hosted gateways); renaming or deleting an entry never removes the LM Studio and Ollama presets. Local picks automatically get the localhost tag, the server-running check and the memory-matched settings. Version 1.16.0 (189).

## localhost tag, server check and memory-matched settings (1.15.2)

- In AI Settings, models served by a local endpoint — localhost, 127.x, ::1 or 0.0.0.0, such as an Ollama or LM Studio server — show a blue **localhost** tag after the model name: on every row of the model picker (the header then reads “Models from … · localhost”) and next to each entry under **Saved provider & model choices**. Hover the tag to see the exact local endpoint. Remote providers are never tagged.
- Selecting a local model checks that the server is actually running: the state appears live under the model field (green when running, orange with a “start Ollama or LM Studio first” warning when not), and below it the recommended local-server settings for this Mac's memory — the largest quantized model size that fits, the context to set (Ollama `num_ctx` / LM Studio context length), one request at a time, and closing large apps while the model works. Version 1.15.2 (188).

## Godot builds: export icons in their own folder (1.15.1)

- Godot 4.8 checks every iOS icon slot of the export preset and stops the whole build with “Export Icons: Invalid icon” when a slot is missing or empty. The app's presets had no icon entries at all, so Godot builds failed at the export step.
- The icons now live in their own folder — `godot/icons/` — with one PNG per required slot (16 in total, from App Store 1024 down to settings 58×58), all generated from your project's own 1024 app icon, and the preset points every slot at those files. Like a framework folder it can be installed (written/refreshed) and deleted: before every export the app recreates anything missing, so the build cannot fail on icons again.
- An icon change in Edit with AI is carried into the next export; projects created by older versions are repaired automatically on the next build. Version 1.15.1 (187).

## Pause an AI task and continue with another model (1.15.0)

- While Create with AI, Edit with AI or Fix with AI works, a **Pause** button sits next to **Stop** (in the footer, in the live agent output header and in the Fix with AI row). Press it to hold the task between model steps: nothing is cancelled, and a **PAUSED** badge replaces the **LIVE** badge.
- The **Task paused — choose a model** sheet lists your saved provider/model choices (with a “token ready” hint) plus “Keep the current model”. Pick one and press **Continue with …** — the same task continues with the new model; the conversation and every file the agent produced so far are kept, and the next model request uses the new choice.
- Resume without changing (or just close the sheet) and the task continues with the current model — a pause never leaves the task hanging. **Stop** still cancels immediately, even while paused. Pause works for provider-based runs (OpenAI-compatible, Codex OAuth/CLI); External Agent runs keep their agent for the whole task.
- Typical use: the model is slow, ran out of quota or produces poor output — pause, choose a better saved model, continue. Version 1.15.0 (186).

## Create with AI no longer stops on its own prepared folder (1.15.0)

- Fixed “A folder named … already exists there and contains other files” stopping a Create with AI task at the project-creation step. The app itself prepares the working folder before the agent starts (Agent Terminal, transcript, approvals), and the agent writes framework files such as `godot/` or `www/` directly into it while it works. The final step used to treat that folder as a foreign existing folder and refused; it now reuses it — the task completes and the Xcode project is generated.
- A folder that already existed before you pressed Create with real files of yours is still refused, and the message now points to **Clean Folder…** as the way to clear leftovers from an unfinished run. Version 1.15.0 (186).

## App version is always the version you created or edited (1.14.7)

- The version you see in **Build & Install → Step 2** is now the version your app actually ships with. `project.yml` — written when you create the app and updated when you edit it — is the single source of truth.
- Every framework keeps its own copy of the version (Godot’s export preset and `project.godot`, Capacitor’s `package.json`, Tauri’s `Cargo.toml` and `tauri.conf.json`). Those copies used to be able to drift away from the project, so the app you installed could report a different version than the build log showed. Every build now writes the project version into each of those files and into the Xcode project it is about to archive, and the build log names every file it synced.
- After the archive, the finished app’s own `Info.plist` is read back and compared with the project version. The log says `the built app reports <version> (build <n>) — matches the project`, or warns you plainly when they differ.
- Three fixes came with this: the version lookup used a broken pattern and silently found nothing (a Godot project could keep the placeholder `0.1.0` and the fallback bundle identifier `com.example.<AppName>`); the Godot export preset could get a second, conflicting version line instead of an updated one; and a Kanban card could forget its provider/model after a restart because the saved choice was encoded with an unstable key order.
- Version 1.14.7 (185).


## Kanban card provider & model override (1.14.6)

- The Kanban task editor’s **Provider & model** dropdown now overrides both the provider and model for that card. Previously it listed provider-qualified choices but stored only the model id and kept the project’s provider, endpoint and key, so another provider/model appeared to use the project standard.
- Each choice stores provider + endpoint + model; running the card uses that provider’s settings and saved API key (or local Codex CLI/OAuth) for that card only, and logs `Provider: <provider> · model: <model> (card override)`. Standard leaves the project’s remembered provider/model untouched.
- Legacy cards with a plain model id (e.g. deepseek-flash chosen from the old DeepSeek option on a Codex project) now infer their provider from saved AI profiles/settings or cached catalogs, fixing “Codex OAuth request failed (400): The deepseek-flash model is not supported when using Codex with a ChatGPT account”; if nothing lists that model it stays a model-only override on the project provider. Same model id under two providers is two choices; Codex default model is selectable and auto-review models are hidden. Version 1.14.6 (184).


## Godot exported Xcode signing conflict fixed (1.14.5)

- Godot’s iOS export writes hardcoded `CODE_SIGN_IDENTITY = "Apple Distribution"` (Release), `"Apple Development"` (Debug) and `DEVELOPMENT_TEAM = XXXXXXXXXX` into the generated Xcode project. Archiving with automatic signing and your real team then fails with “conflicting provisioning settings … automatically signed for development, but a conflicting code signing identity Apple Distribution has been manually specified”.
- After the Godot export, the pipeline now removes those hardcoded identity lines and the placeholder team from `ios-export/<AppName>.xcodeproj/project.pbxproj` (keeping `CODE_SIGN_STYLE`, entitlements, real team IDs and all other settings) and logs the repair. Automatic signing uses your team/profile; manual signing uses its profile specifier — matching SwiftUI projects. Verified archive succeeds on the reported OrbTap project. Version 1.14.5 (183).


## Godot iOS export repair: ETC2/ASTC and touch-emulation settings (1.14.4)

- Godot 4.8 requires `rendering/textures/vram_compression/import_etc2_astc=true` in `project.godot` for iOS export. The Build pipeline now repairs `godot/project.godot` before every Godot export: it adds or enables `textures/vram_compression/import_etc2_astc=true` under `[rendering]` (and logs the repair), fixing “ETC2/ASTC texture compression is required for iOS export”.
- Invalid `emulate_touch_from_mouse` / `emulate_mouse_from_touch` lines under `[input]` (the source of Godot’s “Attempted to load invalid input action” warning) are removed; an empty `[input]` section is dropped, real input actions are kept, and `[input_devices]` gets `pointing/emulate_touch_from_mouse=true`.
- The Godot framework prompt and the OrbTap quick-start prompt now request those canonical settings in new projects, and the Godot export error text mentions ETC2/ASTC. Existing Godot projects are repaired automatically at build time. Version 1.14.4 (182).


## Working Codex fallback when DeepSeek returns 500 (1.14.3)

- A saved Codex CLI / Codex OAuth fallback profile now actually runs inside the AI fallback chain: Codex OAuth uses the Responses API (native or text tool protocol), local Codex CLI runs `codex exec` with the workspace conversation (including earlier tool calls and results), and the workspace tool loop continues after the switch. Previously `AIProvider` posted to `codex-cli://local` for a Codex fallback, failed immediately, and re-threw the primary error.
- Codex fallback profiles saved with `codex-auto-review` or another reserve model use the Codex default model instead; the log shows `Codex CLI (local) · default model`.
- If the saved fallback chain has no executable attempt, the primary request retries in place with the configured retry budget instead of skipping retries; failed fallback attempts log `Fallback model … failed — …`.
- A DeepSeek HTTP 500 during a long workspace tool loop now switches to the working Codex fallback; a failed create remains retryable (cleanup and Clean Folder…). Version 1.14.3 (181).


## Reliable Codex creation after transient 500s and review-model fallback (1.14.2)

- Codex's auxiliary `codex-auto-review` / reserve models are hidden from the Codex model picker and never used for generation: Codex CLI and Codex OAuth fall back to the Codex default/automatic model (for example gpt-5.5) when the saved model is one of those review models — this removes a cause of backend 500 errors when creating the Godot sample app.
- Transient Codex CLI/OAuth backend errors (HTTP 500/502/503/504/429, "Internal Server Error", request_id stream errors) now retry automatically with the configured retry budget and exponential backoff; auth, usage-policy, configuration and 400 errors are not retried. Logs show "Transient Codex backend error — retrying in … (attempt X of Y)" and the effective model.
- If creation still fails, the prepared folder is cleaned up (all frameworks) and Create with AI/Project stays ready to retry; an older incomplete folder can be removed with **Clean Folder…** after confirmation. Version 1.14.2 (180).


## Framework-aware New Project UI and failed-create folder cleanup (1.14.1)

- Selecting Godot 4 (or WebView, Capacitor 9, Tauri v2) now updates the entire New Project / Edit with AI UI: header subtitle, starter badge, preview facts ("Built with Godot 4"), mini phone icon, framework-specific Files to create tree (godot/ project files for Godot, www/ for web shells, dist/ + src-tauri/ for Tauri), AI hint, prompt placeholder, create button tooltip, review rows (Framework, Device plugins, Info.plist keys) and Edit with AI file icons/safety wording. Quick-start chips adapt: Godot shows the Godot game (OrbTap) chip; web frameworks use web-worded HelloWorld/Habit Tracker/Photo Journal prompts.
- Failed or cancelled Create with AI removes the folder it prepared entirely (even if the agent already wrote godot/www/dist/src-tauri files); an existing draft/bookkeeping folder keeps its draft and loses only files written during the attempt, so retrying never fails with "folder already exists and contains other files". Existing incomplete folders can be removed from the footer with **Clean Folder…** (confirmation required). Version 1.14.1 (179).


## Godot 4 framework plugin & Godot MCP (1.14.0)

- **Godot 4 framework plugin:** create Godot 4 apps (GDScript 2.0, scenes, resources in `godot/`) with a mobile project.godot, iOS export preset, per-app device plugins (Game Center, Haptics, Camera, In-App Purchase, Push Notifications, Microphone), Godot-specific AI prompts/validation and a headless Godot syntax check. Builds export with `godot --headless --export-debug/--export-release "iOS"` into `ios-export/<AppName>.xcodeproj` before xcodebuild; missing Godot/templates are setup errors (never Fix with AI). Doctor: `--doctor godot`, `--framework-check godot`.
- **Built-in Godot MCP server:** seeded once as **Godot MCP** (`npx -y @coding-solo/godot-mcp`, `GODOT_PATH` auto-detected), off by default with agent tool calls off; Test runs initialize + tools/list; Godot projects suggest `Add @mcp:godot` in the prompt bar.
- **Godot 4 example game — OrbTap:** `Examples/OrbTap` contains a complete tiny Godot 4 tap game (scenes/Main.tscn, scripts/Main.gd, project.godot, export_presets.cfg, icon.svg) with screenshots; when Godot 4 is selected, New Project shows a **Godot game** quick-start chip that fills the OrbTap example prompt. Version 1.14.0 (178).


## Empty-response retry, card outcomes and Duplicate (1.13.0)

- **Automatic retry on empty replies:** when a provider answers with an empty assistant message or empty tool response, the app retries once with “You ended without a message — continue the task or say you're done.” instead of failing the run; the Live Log records the retry. Other errors are unchanged.
- **Done cards show their result:** the queue saves the run summary and changed files, shown as a green check line on the card (hover lists the files). Re-running or Reverting clears it.
- **Duplicate cards:** right-click a card → **Duplicate** adds “<title> (copy)” in the same column with the same prompt, priority and model override; error, snapshot and branch are not copied. Version 1.13.0 (177).


## Kanban resilience and control (1.12.0)

- **Continue on failure:** a new queue checkbox lets Run Queue keep going when one card fails — the failed card stays in Ready for AI with its error and Revert button, later cards still run, and the summary reports how many failed. Off by default (the queue halts on the first failure).
- **Stuck-card recovery:** cards left In Progress by a quit or crash are moved back to Ready for AI with a note when the board opens, so a card can never stay trapped In Progress.
- **Clear Done:** trash button in the Done column header (asks first) removes finished cards from the board; their snapshots remain under Backup & Sync → Browse AI Snapshots and branches are kept.
- **Card timestamps:** each card shows its last update time/date, with a full timestamp on hover.
- **Model dropdown reminder:** the task editor's Model picker (1.11.0) offers Standard (project model), saved provider/profile models and cached model catalogs. Version 1.12.0 (176).


## Kanban drag & drop, model dropdown and column meanings (1.11.0)

- **Drag and drop works:** cards can be dragged between columns and reordered within a column again. The exported drag type is now declared in `Support/Info.plist` (`UTExportedTypeDeclarations`), which macOS requires for drops to arrive. Dragging is disabled while the AI Queue runs.
- **Model dropdown:** adding or editing a card shows a **Model** picker instead of a text field — **Standard (project model)** by default, plus the project's saved model, saved AI profiles and cached provider catalogs (refresh them in Settings → AI). Existing custom values stay selectable. A card override changes only the model; provider, endpoint and key remain the project's.
- **What the columns mean:** **Backlog** holds tasks you have not queued; **Run Queue** never touches them, while **Run Now** on a card runs that one card anyway and moves it to In Progress → Done. **Ready for AI** is the queue: Run Queue runs those cards top to bottom. **In Progress** shows the active card, **Done** keeps finished cards with Revert and Merge. Hover a column title for the same explanation. Version 1.11.0 (175).


## Kanban verification runs inside the project folder (1.10.2)

- **Fixed `xcodebuild: error: 'WebView.xcodeproj' does not exist`** after a Kanban card finished (reported on a WebView Vanilla project, but the same applied to every framework): the verification build now runs with `cd '<project folder>'` and the shell's working directory set to the project folder, so the relative `-project` argument always resolves.
- **No pointless auto-fix for setup problems:** when xcodebuild could not run at all (missing project/workspace, unknown scheme, no Simulator destination) the card stops with “Verification build could not run — …” instead of asking the AI to repair source code. Real compiler errors still go through Auto-fix. Version 1.10.2 (174).


## Create with AI reuses the folder it prepared (1.10.1)

- **Fixed a false “folder already exists” error.** Create with AI (Native SwiftUI, WebView Vanilla, Capacitor and Tauri) briefly prepares the new project folder for the Agent Terminal before writing the app. Files in `.iosbuildassistant/` (transcript, approvals) and `.DS_Store` no longer count as “other files”, so **Create** succeeds and the `.iosbuildassistant/` history is kept in the new project.
- **Clean retries:** a failed or cancelled create now deletes the prepared folder even when `.iosbuildassistant` is inside it, so the next attempt starts fresh. A folder with your own files or a saved `.iosproject` draft is still protected (never deleted) and a folder with other real files is still refused. Version 1.10.1 (173).


## Review, verify, budget, palette and backups (1.10.0)

Everything from the 1.10.0 improvement pass, in one place — see the **Review changes, budgets, palette and backups** topic for details:

- **Review AI changes before applying:** Edit with AI and Fix with AI show a per-file diff sheet with checkboxes; Apply Selected writes only ticked files, Cancel writes nothing. Kanban/automation runs apply directly.
- **Auto-verify after every AI edit:** `swiftc -parse` runs on changed Swift files and logs one result line (up to 3 errors).
- **Backup & Sync tools:** browse/restore/delete any AI snapshot (not just the latest), manage automatic settings copies (Reset now saves one first), disk usage report with safe cleanup, **Export Diagnostics…** zip, and JSON **Export/Import Settings Bundle** (secrets excluded).
- **Database resilience:** schema version in `schema_migrations` + `PRAGMA user_version`, quick integrity check on open, corrupt files moved to `settings.sqlite3.corrupt-<timestamp>` and a clean database started.
- **⌘K Command Palette** for every page/action and settings tab, plus ⌘R Run Build and ⌘. Stop Build; menu bar shows working status, palette, Kanban and Pause Scheduled Automations.
- **Budgets & cost:** per-run session budget in USD (warn 80%, optional stop mode that refuses the next provider call), **Export Usage CSV…**, per-project totals.
- **Kanban:** per-column WIP limits (header WIP popover, blocks over-limit drops, `2/3` chips) and a per-card model override used by the AI Queue.
- **Automations:** pause-all switch, next three run times, run history (newest 60) in SQLite.
- **Live output & notifications:** compact-mode toggle for long lines; macOS notifications for build finish/fail, automation runs and updates (throttled daily check).
- **Settings & accessibility:** filter bar on every Settings page (hides non-matching cards, auto-expands matches), Expand All / Collapse All, Reduce motion toggle; terminal interactive sheet gains ↑/↓ history, Read-only toggle and extra env vars; Help deep links to topics.
- **About:** links to @jphermans1966 on X → https://x.com/jphermans1966. Version 1.10.0 (172).


## Trusted-folder cleanup and foldable settings cards (1.9.1)

- **Trusted folders that no longer exist are removed automatically.** Settings → Terminal → Trusted folders prunes entries whose folder is gone from disk (deleted in Finder, moved, or removed with its project) and clears the saved Always-Allow commands for those folders. The cleaned list is saved to `settings.sqlite3`, and missing folders are never offered to Create with AI or Test Terminal.
- **Deleting a project re-checks trust:** when a project is deleted with its folder, the folder is removed from Trusted folders in the same step; folders kept for safety stay trusted.
- **Foldable settings cards:** each settings card folds from its header with a chevron and remembers its state (`settings.fold.v1.*`). **Always-allowed commands** fold per folder (folder path plus a command-count badge, Remove All still on the header); long cards — Command approval rules, Add MCP server, How MCP is used, Agent hooks, Custom slash commands, Token usage & context, Scheduled automations and History search & provider resilience — start collapsed so the pages stay compact. Version 1.9.1 (171).


## Agent toolbox, retries, compaction, automations and MCP OAuth (1.9.0)

- **Safer, cheaper edits:** new **edit_file** tool replaces exact text (single match required unless `replace_all`), and **apply_patch** applies a multi-file `*** Begin Patch` (Update / Add / Delete / Move, `@@` hints) as one all-or-nothing approved call. Both are backed up by `ProjectBackupStore` and can be reverted.
- **Search & read:** **glob_files** finds files by pattern (`**/*.swift`), `search_files` adds regex plus `include`/`exclude` globs and a 400-match limit, and `read_file` now attaches **images** (PNG/JPEG/WebP/GIF/HEIC) and **PDFs** (text or page 1 image) as multimodal input.
- **Agent asks and plans:** **ask_user** lets the agent ask 1–3 multiple-choice questions with a free-form answer mid-run (off in the autonomous Kanban queue); **update_todos** keeps a visible working plan per project.
- **On-demand skills:** the system prompt lists a compact skill index and the model loads a skill's full instructions through the `skill` tool instead of inlining every skill every time. `/skill-name` still works.
- **Reliability:** in-profile request retries with exponential backoff, jitter and `Retry-After` (never retries auth, bad request or certificate failures); schema-guided tool-argument repair for local models (`"limit": "20"`, stringified JSON, fenced JSON, aliases like bash → terminal); one retry after an empty model turn; context compaction with a visible "Context N% of M tokens" meter and a `/compact` slash command.
- **Kanban:** **Auto-fix** stepper (0–3, default 1) sends verification build errors back to the AI before halting, and **Git branch per task** runs each card on its own `kanban/<slug>` branch with a **Merge** button on Done cards.
- **Subagents:** `delegate_subagent` may use the read-only workspace tools and can run in the background, delivering `<background-result>` messages when it finishes.
- **History & export:** FTS5 full-text history search (Settings → Automation) and the agent's `search_past_sessions` tool, automatic short session titles, and **Export Markdown…** / **Export JSON…** for transcripts and background sessions.
- **Automations:** cron-scheduled Kanban card creation while the app is open, with Run Now, pause and last outcome.
- **MCP:** `list_mcp_resources` / `read_mcp_resource` tools and **OAuth 2.1 + PKCE sign-in** with dynamic client registration, loopback redirect and token refresh in Settings → MCP.
- **Docs:** new Help topic **Agent toolbox — better edits, questions, plans and search**, updated Kanban and Automation topics, refreshed Help/About screenshots and website. Version 1.9.0 (170).


## Kanban for new projects, refreshed 1.8.2 screenshots and website (1.8.2)

- **Kanban on new projects too:** topic **Kanban board and Autonomous AI Queue** now states explicitly that the board belongs to the project — right after **Create Project** the new app opens in Build & Install with the **Kanban** button in the header, the board starts empty (or import the `<plan>` the AI returned), and **Run Queue** uses the provider and model remembered at creation.
- **Fresh website and README screenshots:** the Start Here hub, New Project, Edit with AI, Signing & export, Devices & Simulators, MCP Servers and App Settings screenshots were recaptured from the 1400pt wide app with the Kanban button, the current theme picker and the current New Project layout.


## Wider window and a Notes app Kanban walkthrough (1.8.1)

- **1400pt wide window:** the single window is wider now, so the Build & Install header buttons (including **Kanban**) fit on one row and the four Kanban columns show complete card titles, prompts and buttons without truncating or scrolling sideways.
- **Notes app example:** topic **Kanban board and Autonomous AI Queue** now includes a complete worked example — create a Notes app with AI, open its Kanban board, import the plan checklist, move Add search to the notes list and Pin notes to the top to **Ready for AI**, run the queue with build verification and watch the cards finish in **Done**, with screenshots of the header badge and the notes board.


## Kanban board and Autonomous AI Queue (1.8.0)

- **Open Kanban from the Build & Install header (Advanced mode):** load a project, switch to **Advanced mode** and press **Kanban** — the badge shows how many cards are Ready for AI. Easy mode hides the board completely. Four columns — **Backlog**, **Ready for AI**, **In Progress**, **Done** — fit the window without horizontal scrolling.
- **Cards:** **+ New Task** (or the **+** in a column header) adds a card with a title, a prompt for the AI agent, a column and a priority (Low, Normal, High, Bug). Drag cards between columns or reorder them inside a column; while the queue runs drag-and-drop is disabled. Right-click a card for **Edit…**, **Move to …** and **Delete**. Cards are stored in `settings.sqlite3` (`kanban_tasks` table), so Backup & Sync includes them.
- **Run one card:** **Run Now** on a Backlog or Ready for AI card runs just that card: the project's remembered provider/model implements the prompt in Edit with AI, the changes are applied with a `ProjectBackupStore` snapshot, and the card moves to Done (or back to Ready for AI with an error badge).
- **Run the queue:** **Run Queue (N ready)** runs every Ready for AI card one after another in board order. With **Verify build after each task** on (the default) a Simulator Debug build check runs after each card; a card only reaches Done when it passes. A banner shows **Running task X of Y**, the **Live Log** shows the AI output and build result, and the screen stays awake.
- **Stop Queue (⌘.):** cancels the active AI request and stops xcodebuild (SIGTERM, then SIGKILL), returning the active card to Ready for AI unchanged. A failed task halts the queue and returns its card to Ready for AI with the error so the next card never builds on broken code.
- **Revert:** a card that ran has a **Revert** button; it restores the files from that card's backup snapshot, clears the error and puts the card back in Ready for AI.
- **Import from Last AI Plan:** turns the checklist of the last AI `<plan>` into Backlog cards (duplicates are skipped).
- **Add to Kanban on a failed build:** in the Build Log header next to **Fix with AI**, **Add to Kanban** (Advanced only) creates a **bug** card in Ready for AI pre-filled with the parsed Swift compiler errors, ready for the queue to fix.


## Stop a build and keep the window responsive (1.7.0)

- **Stop Build:** while a build runs, the bottom bar shows **Stop Build** (⌘.). It terminates xcodebuild, cargo, npm/npx and the other build tools — plus the shell-script build phases xcodebuild starts — with SIGTERM, then SIGKILL one second later for anything still alive. The run ends with **Build stopped**, a cancelled background session and a Build History entry, and the Build Log shows a **Build stopped** card with a **Back to Setup** button (⌘B) that returns to the build settings. Quitting the app cancels every tracked build so no orphaned xcodebuild keeps running.
- **Pre-flight in the background:** the framework requirements check (Node, npm, Rust, tauri-cli) and the Swift source check now run off the main thread, so choosing Build never freezes the window. A framework pre-flight that blocks the build is also recorded in Build History and the background session.
- **Safer database writes:** `settings.sqlite3` now runs in WAL mode and every write retries briefly when the database is busy, so UI settings, agent transcripts and Build History no longer drop rows when they write at the same time.
- **Release-note guard:** the version check script now also fails when this What's New topic has no heading for the current version, or when README / CHANGELOG lack the release notes for it.
- **Compact & Verify Database:** **Settings → Backup & Sync → Database maintenance** has a new **Compact & Verify Database** button that flushes the WAL, runs SQLite's integrity check, ANALYZE and VACUUM in the background and reports the space reclaimed, page counts and row counts per table.


## Doctor updates for every app type (1.6.1)

- **Running in the background:** pressing **Run Doctor** and picking a target now shows a spinner and **Checking Tauri v2…** (or SwiftUI app, Vanilla WebView, Capacitor 9) next to the buttons, disables the buttons while it works and then reports **Doctor check completed (…)** — the window never freezes.
- **Target checks first:** the Doctor target, the framework plugin state and the framework toolchain are listed at the top of the report before Xcode, xcodebuild, Swift and the other environment checks, so switching between SwiftUI app, Vanilla WebView, Capacitor 9 and Tauri v2 visibly changes the report. The report scrolls back to the top after every run.

## WebView apps no longer zoom (1.6.1)

- **Screen stays put when tapping:** every new web project (Vanilla WebView, Capacitor 9, Tauri v2) disables page zoom. The starter `index.html` sets `maximum-scale=1, minimum-scale=1, user-scalable=no`, the starter `styles.css` sets `touch-action: manipulation`, the generated WebView/Tauri bridges turn off pinching and zooming on the `WKWebView` and inject a user script that keeps the viewport locked, Capacitor gets `"zoomEnabled": false` in `capacitor.config.json`, and the framework prompts ask the AI to keep the same rules on every screen.
- **Vanilla WebView with no device plugins builds again:** the empty Native Device Plugins selection no longer leaves an invalid placeholder inside the generated `switch` in `WebViewBridge.swift`.

## Tauri plugin modules, Doctor chooser and floating install progress (1.6.0)

- **Tauri plugins ship as separate files and are imported only when you tick them:** the iOS-capable Tauri v2 plugins now live in the app as `App/Resources/TauriPlugins.bundle/<plugin>/manifest.json` + `register.rs`. Creating or editing a Tauri project copies just the selected plugins into `src-tauri/src/plugins/<plugin>.rs` (plus a generated `mod.rs` and `plugins::<name>::register(builder)` calls in `lib.rs`), and unticking a plugin removes its module again. Nine new iOS plugins are available: Clipboard, Dialog, Persistent store, SQL database, HTTP client, Logging, Opener, Upload & download and Barcode scanner. Plugins that do not support iOS are never offered. Read the catalog from a terminal with `--tauri-plugins`.
- **Doctor asks what to check:** in **Settings → Tools**, pressing **Run Doctor** first asks whether to check a **SwiftUI app** or one of the framework plugins (**Vanilla WebView**, **Capacitor 9**, **Tauri v2**). Only the chosen framework's toolchain and plugin state are reported (SwiftUI reports none); **Check Everything** runs the full report. Terminal: `--doctor swiftui|webview|capacitor|tauri|all`.
- **Floating progress bar while installing:** the progress bar now floats above every page (a card at the bottom of the window), so it stays visible while you scroll or switch pages. Installing the private Node.js runtime (Capacitor) or the private Rust toolchain (Tauri) shows the percentage and the current step — downloading Node.js, verifying the checksum, extracting, installing the Rust toolchain and the iOS targets, building `tauri-cli` from source. You always know what the installer is doing and how far along it is.
- **Tauri creation always works:** a model that still returns `www/` files for a Tauri project is remapped to `dist/` instead of failing with "unsafe file path: www/index.html".
- **Agent Terminal shows the right project:** the terminal runs inside the project the agent is working on (Create with AI, Edit with AI and Fix with AI) instead of the last trusted folder.
- **No phantom capabilities:** web framework projects take their native permissions only from the per-app device plugin checklist, so an unselected plugin no longer shows up as Camera.
- **The chosen model is remembered per project:** the provider and model you pick when creating a project are saved with it and preselected when you continue the project in Edit with AI or Fix with AI.
- **Frameworks Settings… shortcut:** **Settings → Frameworks** is now in the app menu and in the Settings & Help menu, next to App Settings, AI Settings, Terminal Settings and Publish Settings.

## Tauri v2 framework plugin with a private Rust toolchain (1.5.0)

- **Tauri v2 is now a framework plugin:** enable it in **Settings → Frameworks** and pick it in **New Project**. The app writes a `WKWebView` frontend in `dist/` and a Rust core in `src-tauri/` (Cargo.toml, build.rs, tauri.conf.json, the capability file and the Rust sources), then compiles the Rust core with Cargo and links it into the app.
- **The Rust toolchain stays private:** it installs into `~/Library/Application Support/iOS Build Assistant/Frameworks/rust` with `RUSTUP_HOME` and `CARGO_HOME` scoped strictly to the app — `~/.rustup`, `~/.cargo`, Homebrew and `/usr/local` are untouched. **Remove private Rust & Tauri** deletes it again in one click when you no longer need Rust.
- **Transactional rollback:** the install is staged in a temporary folder and only moved into place once every step succeeded, so a failed or cancelled install leaves zero partial files.
- **Per-app native device plugins:** Camera, Geolocation, Haptics, Filesystem, Notifications, Share and Biometrics. Each checked plugin syncs its Rust crate, its capability permissions and its required `Info.plist` privacy keys automatically.
- **No lag:** the requirement checks for Capacitor and Tauri now run in the background, so activating a framework never freezes the window.

## Delete project backups and cap backup history (1.4.3)

- **Deleting a project also deletes its backups:** AI edit backups (`~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/`), checkpoint history and local `.iosbuildassistant-backups` are removed with the project.
- **Backup retention for every project:** only the newest **5 AI backup snapshots per project**, **20 checkpoints per project** and **2 local unused-Swift prune snapshots** are kept. Existing projects are pruned automatically at app launch, and orphan backup folders for projects that no longer exist are removed.

## One combined Gruvbox theme (1.4.2)

**Gruvbox** is now a single theme with a dark and a light variant: the dark canvas is Gruvbox Dark (`#282828` warm charcoal, gruvbox amber foregrounds) and the light canvas is Gruvbox Light (`#fbf1c7` warm parchment, gruvbox dark-red foregrounds), with a shared burnt-orange accent. Appearance (Light/Dark/System) selects the matching canvas. Previously saved **Gruvbox Dark** or **Gruvbox Light** choices migrate automatically to **Gruvbox**; the theme picker now lists 7 themes.

## Theme-coloured titles (1.4.1)

The main page titles now use your chosen theme colour (its readable accent foreground) instead of plain black/white: **Build & Install**, **What would you like to do?** on Start Here, wizard step titles, **New iOS Project / Edit with AI**, **Settings**, **Devices & Simulators**, **About** and **Help Center**. Pick any of the 8 themes — including Gruvbox Dark and Gruvbox Light — and the titles recolour immediately with readable contrast on both light and dark canvases.

## Gruvbox themes, framework cleanup and lean Backup & Sync (1.4.0)

- **Gruvbox Dark and Gruvbox Light themes:** choose them in **Settings → App → Theme**. Gruvbox Dark uses warm retro charcoal `#282828` with gruvbox amber/orange accents; Gruvbox Light uses warm parchment `#fbf1c7` with gruvbox dark-red/orange accents. The app now ships **8 themes**, all with distinct canvases, button accents and readable accent foregrounds.
- **Deselecting Capacitor asks about deleting the framework:** turning Capacitor off in **Settings → Frameworks** shows **Cancel**, **Disable — Keep Framework** and **Disable & Delete Framework**. Deleting removes `~/Library/Application Support/iOS Build Assistant/Frameworks` (private Node.js/framework runtime) and reports the freed size; project folders and their `node_modules` are never touched.
- **Backup & Sync excludes framework content:** framework projects (Capacitor/WebView), their `www/`, `ios/App`/`CapApp-SPM`, `node_modules` and framework runtimes are skipped from `.iosbasetup` exports and iCloud Drive sync so backups stay small and fast. The preview reports skipped framework projects; native SwiftUI projects remain included.

## Capacitor agent, device plugins, responsive checks and Recent Projects refresh (1.3.3)

- **The coding agent now follows the Capacitor/WebView prompt.** Web projects no longer receive SwiftUI-only instructions (AVFoundation/PhotosUI permission code, Swift Packages, Lottie, Swift Unit tests, SwiftUI developer view or capability scaffolds). The developer credit is rendered in the web UI (with `www/DeveloperLogo.png` when a logo is saved), the user prompt reminds the agent this is a `www/` web app, and a highest-priority **WEB FRAMEWORK RULES** section is appended at the end of the system prompt. If a reply still contains SwiftUI files, the automatic correction asks for `www/index.html`, `www/styles.css` and `www/app.js` instead of SwiftUI files. Generated `www/` is copied into `ios/App/App/public` right after creation so the Capacitor app shows the generated app immediately.
- **Choose native device plugins per project.** In **New Project → Framework → Native Device Plugins** tick Camera, Geolocation, Haptics, Filesystem, Preferences, Share or Local Notifications for Capacitor, or Haptics, Share, Device Info and Clipboard for WebView. Checked plugins add their npm package, Swift bridge handlers, `Info.plist` keys and permissions, and the agent may use only those checked plugins. For web projects the SwiftUI-only **Capabilities & Permissions**, **Swift Packages** and **Swift Testing** options are hidden so the Framework panel is the single place for native features.
- **No lag when choosing Capacitor:** Node.js, npm and Xcode requirement checks now run in the background with a **Checking requirements…** indicator; **Recheck** reruns them on demand.
- **Deleting a project refreshes Recent Projects immediately** — including duplicate, archive, pin and tag changes — and again when the picker closes.

## Framework badges and a clean Build & Install header (1.3.2)

Every project in **Open Project from Database** and **Recent Projects** now shows a small framework badge next to its name: orange Swift bird for SwiftUI, teal Safari icon for WebView, and the stack icon for Capacitor. The badge reads `badgeTitle` and `iconName` from `FrameworkCatalog`, so future framework plugins get their own icon and label everywhere automatically. The **Build & Install** header no longer squeezes the title, subtitle and Easy/Advanced pill into vertical letter stacks: the brand row holds the app icon, one-line title/subtitle, fixed-width mode pill and Settings & Help menu, with the project action buttons on their own row beneath.

## Capacitor requirements fixed (1.3.1)

After installing the private Node.js runtime, requirement checks and builds now run `npm --version`, `npm install` and `npx cap sync ios` with the app's own managed Node.js `bin` directory on PATH. This fixes “Requirements not met: npm: Not found” on Macs where the app launched from Finder had no `node` on its minimal PATH — no login shell, Homebrew or global npm dependency is needed. **Settings → Frameworks** still shows the private runtime under `~/Library/Application Support/iOS Build Assistant/Frameworks/node` with **Remove private Node.js**.

## Build web apps with Framework Plugins

**Settings → Frameworks** (Advanced mode only) switches on two opt-in framework plugins, both off by default: **Vanilla WebView — Zero Dependency** (`WKWebView` with a tiny native Swift bridge) and **Capacitor 9** (Swift Package Manager with per-app native device plugins such as Camera, Geolocation, Haptics, Filesystem, Preferences, Share and Local Notifications). New Project then shows a **Framework** picker and a **Native Device Plugins** checklist; checked plugins automatically add their `Info.plist` privacy keys. For Capacitor 9 projects an **iPhone Duo foldable support** checkbox adds `@erkamyaman/capacitor-foldable`, a fold-aware `FoldableBridgeViewController`, and `www/foldable.css` + `www/foldable.js` (CSS variables/classes, both creases, posture, vertical bars, reserved regions and a fold status readout). A **Doctor** checks Node.js 24+, npm, Xcode 27+ and iOS 16+ when you choose a framework and before every build. The Install button downloads Node.js into your own user Library folder (`~/Library/Application Support/iOS Build Assistant/Frameworks/node`) — no admin rights, no Homebrew or `/usr/local` files — and **Remove private Node.js** uninstalls it cleanly; Capacitor npm packages stay only inside each project's `node_modules`. The AI writes HTML/CSS/JS under `www/`, and builds run `npm install` / optional build / `npx cap sync ios` with visible output before Xcode. See the **Framework Plugins — WebView & Capacitor** topic and its visual guide page.

## Carry your whole setup to another Mac

**Settings → Backup & Sync** exports a `.iosbasetup` snapshot of the complete local setup — settings, Easy/Advanced mode, App identity, developer name/logo, AI providers and profiles, Skills, MCP, external agents, automation, project library, icons and history — and imports it on another Mac. You can also save and load the same snapshot through **iCloud Drive → iOS Build Assistant**. Tokens are optional and always passphrase-encrypted (AES-GCM + PBKDF2-HMAC-SHA256); without a passphrase they are removed securely from the backup. Import shows a preview, saves an automatic safety copy under `SetupBackups/`, then offers **Restart Now**. See the **Backup & Sync across Macs** topic and its visual guide page.

## Easy mode and Advanced mode in one app

On first launch choose **Easy — Beginner** or **Advanced — Experienced**; switch anytime from the coloured mode badge, **Settings → App → Setup mode** or **Settings & Help → Setup Mode…**. Easy shows only App, AI, Publish and Backup settings, uses safe New Project defaults and Simulator-first builds; Advanced keeps every existing control and adds **Settings → Build** (clean, quiet output, parallel jobs, `.xcresult`). Both modes share projects, keys and settings and nothing is deleted when switching. **Settings → App** also stores your **App identity** (Bundle ID prefix) and lets you include or omit your developer name and logo in new apps. See the **Easy and Advanced setup** topic and its visual guide page.

## Review before writing

- **Plan only — show the plan and don't write files** below the prompt and in **Settings → Automation** shows the plan and prepared files without writing anything. Turn it off and run the same prompt to apply.
- **Edit the plan before approving:** in the approval dialog the plan box is editable. Press **Approve & Apply Changes** to keep your edited steps (saved for verification and shown in the log) or **Plan Only — Don't Write** to stop without changes.

## Steer and delegate while the AI works

- **Steer the agent while it works** appears under the plan toggles while a Create/Edit run is active and as **Steer Fix with AI** during a fix. Type a correction and press **Queue**; it is passed to the agent at its next tool/model step in workspace-tool runs.
- **Subagent:** the agent can call `delegate_subagent` to ask a read-only helper with a fresh, bounded view of the project for findings. The helper cannot edit files; the main agent still makes every change.
- **Stopping** Fix with AI now says **Stopping Fix with AI — cancelling the in-flight request…** so it is clear the request is being cancelled.

## See what the AI is using

- **Active instructions & context** in Edit with AI lists every `AGENTS.md`, `CLAUDE.md`, `.cursorrules` and similar file that will be loaded, its size and whether it was truncated. It also estimates the Swift context sent.
- A **Context warning** line appears in the live output when prompt plus project sources exceed about 180,000 characters.

## Carry your setup with preset bundles

**Settings → Tools → Preset bundles** packages custom slash commands, hooks and permission rules into a JSON file you can save, export, import and apply on another Mac. Built-in bundles include **Require build/test before finishing** (a Stop Swift syntax check and a `/build-test` command) and **Safe diff review**. Bundles contain no keys, tokens or machine paths.

## Check your setup with Doctor

**Settings → Tools → Doctor & diagnostics** checks Xcode, xcodebuild, Swift, XcodeGen, Git, optional Node/uv tools, framework plugin requirements (WebView, Capacitor 9), the SQLite database and permissions, saved key account names (never values), MCP servers, skills, Agent Terminal, automation and memory. Press **Save Report…** or **Copy** to share it when asking for help.

## Discover MCP prompts and project commands

- **Settings → Tools → MCP prompts & skills** connects to an enabled MCP server (remote HTTP or on-demand local stdio), lists its `prompts/list` entries and lets you press **Import as Command** to create a `/mcp-<server>-<prompt>` slash command.
- **Project slash commands** live in `.iosbuildassistant/commands/<name>.md` inside a project and load automatically when that project is used, taking priority over a global command with the same name. **Settings → Automation → Custom slash commands** has **Save to Project Folder…** and **Load from Project Folder…** buttons.

## Clean up safely and preview more

- **Unused Swift cleanup** in **Settings → Tools**: **Analyze (Dry Run)** lists possibly unused Swift files without touching them; **Move Unused to Backup** moves them into `.iosbuildassistant-backups/unused-swift-<timestamp>/`; **Undo Last Cleanup** restores them. Always build after a cleanup.
- **Lottie preview:** beside an uploaded animation, press the **eye** button to play it in a preview sheet (the web player needs the internet; the bundled file is unchanged).
- **Project library category filter:** the project picker now has App Store category chips alongside tag chips, search, sort and Archived.

## Complete Help manual with drawings

- **Start Here — Plain-Language Guide** explains every feature without assuming programming knowledge.
- **Tools — Doctor, presets, MCP prompts & cleanup** explains the Tools tab step by step.
- **Save Complete Help as PDF…** in the Help sidebar and footer exports every topic — now with hand-drawn Excalidraw-style visual guide pages before the key topics, including this tour.
