<p align="center">
  <img src="docs/banner.png" alt="iOS Build Assistant — build, sign, export and install iOS and iPadOS apps from a native macOS app" width="100%">
</p>

<p align="center">
  <a href="https://jphermans.github.io/ios-build-assistant/">
    <img src="https://img.shields.io/badge/Website-Live-22d3ee?style=for-the-badge&logo=safari&logoColor=white" alt="iOS Build Assistant website">
  </a>
  <a href="https://github.com/jphermans/ios-build-assistant/releases/latest">
    <img src="https://img.shields.io/badge/Download-DMG-2f81f7?style=for-the-badge&logo=apple&logoColor=white" alt="Download the latest DMG">
  </a>
  <img src="https://img.shields.io/badge/macOS-14%2B-111827?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 14 or newer">
  <img src="https://img.shields.io/badge/SwiftUI-native-14b8a6?style=for-the-badge&logo=swift&logoColor=white" alt="Native SwiftUI app">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-8b5cf6?style=for-the-badge&logo=apple&logoColor=white" alt="Apple Silicon arm64">
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-f59e0b?style=for-the-badge" alt="MIT License"></a>
</p>

<p align="center">
  <b>Create, archive, sign, export and install iOS / iPadOS apps from a clean macOS window — without opening Xcode.</b><br>
  A native SwiftUI front end for <code>xcodebuild</code>, <code>simctl</code> and <code>devicectl</code>, with a prompt-to-app coding agent and bring-your-own-key AI settings.
</p>

---

## ⬇️ Download & install

1. Grab the latest **DMG** from the [Releases page](https://github.com/jphermans/ios-build-assistant/releases/latest).
2. Open it and drag **iOS Build Assistant.app** onto **Applications**.
3. Launch the app. The **Environment** panel checks your toolchain and tells you what is required and what is optional.

> The DMG is ad-hoc signed but not notarized, so macOS may block the first launch. See **If macOS blocks the app** below for exact steps.

> **Requirements:** Apple Silicon Mac (arm64 — releases are Apple Silicon only), macOS 14+ and full **Xcode 16+** selected with `xcode-select`. The standalone Command Line Tools do not include the iOS SDK.

> **Release retention:** the Releases page keeps the **latest 5 releases** plus **every 10th release** counted in version order from `v0.1.1` (#10 `v0.6.0`, #20 `v0.13.0`, … #140 `v1.0.2`). All git tags stay in the repository. Run `python3 scripts/prune_releases.py` for a dry run (add `--apply` to delete) after publishing a batch of releases.

---

## 🚧 If macOS blocks the app (not signed / not notarized)

The app is **ad-hoc signed** ("Sign to Run Locally"), not signed with an Apple Developer ID and not notarized. Gatekeeper can therefore block a downloaded copy with messages such as:

- “iOS Build Assistant” can’t be opened because Apple cannot check it for malicious software.
- “iOS Build Assistant” can’t be opened because it is from an unidentified developer.
- “iOS Build Assistant” is damaged and can’t be opened. You should move it to the Trash.

That is macOS quarantine, not a corrupted app. After dragging **iOS Build Assistant.app** to **Applications**:

1. Open **System Settings → Privacy & Security**, scroll to **Security**, click **Open Anyway**, authenticate, then click **Open**.
2. Or, in Finder, Control-click **iOS Build Assistant** in Applications → **Open** → confirm **Open**.
3. If macOS still says “damaged” or refuses to open it, remove the quarantine flag from the installed copy and try again:

   ```bash
   xattr -dr com.apple.quarantine "/Applications/iOS Build Assistant.app"
   open "/Applications/iOS Build Assistant.app"
   ```

   If `xattr` reports a permission error, run it with `sudo`.

4. Check that the bundle itself is intact:

   ```bash
   codesign --verify --deep --strict "/Applications/iOS Build Assistant.app"
   codesign -dvv "/Applications/iOS Build Assistant.app" 2>&1 | grep -E 'Identifier|Signature'
   ```

   A release from this repo reports `Signature=adhoc`: that is the expected local signature, not Apple notarization.

5. Prefer not to bypass Gatekeeper? [Build from source](#-build-from-source) instead — the public source is in this repository, and the release DMG is built from the same code.

**Only approve or de-quarantine a DMG downloaded from this repository's official [Releases](https://github.com/jphermans/ios-build-assistant/releases) page.** Do not disable Gatekeeper system-wide.

---

## 🆕 What's New

### 🆕 Version 1.19.0 — Apple-grade code structure (internal quality)

- **Six god files split into 22 focused files** (CodingAgent, SettingsView, MCPServers, ProjectCreator and the New Project extensions) — no behaviour change, Debug/Release builds and the full suite verify it.
- **Safer tool probes**: `ProcessOutput` drains pipes concurrently and kills timeouts with SIGTERM → 1 s → SIGKILL.
- **Unified `os.Logger` logging** (subsystem `io.jphsystems.iosbuildassistant`, 7 categories) for launch, builds, bridges, probes and store writes — viewable in Console.app.
- **88 GCD dispatch sites converted** to structured concurrency; 199+ Task sites and actor isolation unchanged.
- **Test suite split** from one 8,111-line file into 8 topical files + an ordered runner (same 2,070 checks).
- **Version 1.19.0 (196).**

### 🆕 Version 1.18.3 — Nano Banana app icons

- **App icon generation with Nano Banana** (Google's Gemini image model) on the **free** Google AI Studio tier: save a free key from aistudio.google.com in Settings → AI under Google Gemini, and the icon picker's **Auto** mode uses Nano Banana — it follows icon descriptions much more closely than the keyless alternatives. Force it with **Nano Banana (Gemini)** or stay keyless with **Pollinations (free)**; the fallback chain is Nano Banana → Pollinations → AI Horde. The key travels in the `x-goog-api-key` header only.
- **Version 1.18.3 (195).**

### 🆕 Version 1.18.2 — Agent Zero chats cleaned up, file contents inlined

- **Bridge auto-deletes the Agent Zero chat it created** right after the answer is delivered. One app task can use several Agent Zero rounds (NEED_FILES retry, syntax repair), and each round previously left a chat in the Agent Zero UI — the chat list stays clean now (opt out with `AGENT_ZERO_DELETE_CHATS=0` on the bridge). Verified live: chat created, answered, deleted.
- **File-reference replies fixed:** Agent Zero answered with `§§include(...)` paths into its own workspace instead of pasted source, which the app rejected as "unsafe file path". The create/edit/repair contracts now demand the complete Swift source inside each `===FILE:` block, and a file-reference reply is rejected with an actionable paste-the-contents message so the repair round fixes it.
- **Version 1.18.2 (194).**

### 🆕 Version 1.18.1 — Agent Zero long-run fix

- **The bug:** an Agent Zero run that takes a few minutes failed with "Agent Zero returned no text in the HTTP stream" even though Agent Zero had answered (e.g. with `NEED_FILES: …`). Root cause: the app's SSE reader relied on blank separator lines between events, which `URLSession.bytes.lines` does not deliver on the bridge's stream — the reply arrived but was merged into one unparseable payload and dropped. Fixed by completing events on the next `data:` line and recovering merged payloads (`ExternalAgentRunner.parseSSEEvent`), verified end-to-end against a replayed 200-second bridge run.
- **External-agent HTTP runs now allow 60 minutes** (was 300 s) — long agentic tasks no longer hit the cap; the bridge's 15-second keepalives keep the stream open.
- **Bridge errors made readable:** a stopped or unreachable Agent Zero server now says "connection failed … is the Agent Zero server still running? Restart it and retry." instead of "Agent Zero HTTP 0:".
- **Version 1.18.1 (193).**

### 🆕 Version 1.18.0 — A0 Lite as a built-in external agent, local or remote

- **A0 Lite joins the agent list:** Settings → AI → External Agents now ships an **A0 Lite (Local / Remote)** preset — A0 Lite is the small standalone terminal agent from the Agent Zero project (github.com/agent0ai/a0lite), and it speaks the Agent Client Protocol natively. Install it (`curl -LsSf https://a0lite.agent-zero.ai/install.sh | sh` or `pip install a0lite`), configure its model once, press Save and Test Connection — executable `a0lite` and argument `acp` are already filled in. Existing installations get the new preset automatically.
- **Remote over SSH:** install A0 Lite on your server, duplicate the preset, set the executable to `ssh` and the arguments to `user@your-server a0lite acp` — the app then runs the agent on the server and streams answers back through SSH (key login required). One agent per machine, picked per prompt like every other external agent.
- **Version 1.18.0 (192).**

### 🆕 Version 1.17.1 — live model chip while the agent runs, external agents easier to find

- **See the model the app is calling with:** the live agent output header now shows a **model chip** (provider · model, or External Agent · name) for every running Create with AI / Edit with AI task, and the Fix with AI row shows the same while a fix runs. When you **pause a task and switch to another saved model**, the chip — and the app itself — switch to the new model from that moment on: the per-prompt picker, the next prompt and the pause sheet all use the new choice.
- **External agents are easier to find:** in the **Provider & model for this prompt** picker of Create with AI, Edit with AI and Fix with AI, an orange hint now says when external agents exist but are disabled and where to enable them. And **saving an agent in Settings → AI → External Agents enables it automatically**, so a configured Agent Zero or Hermes shows up in the picker right away instead of staying hidden.
- **Version 1.17.1 (191).**

### 🆕 Version 1.17.0 — Agent Zero and Hermes as external agents, the simple way

- **Connect Agent Zero with two fields:** Settings → AI → External Agents → the **Agent Zero (Local / VPS)** agent now asks for exactly two things — your Agent Zero address (e.g. `http://192.168.188.110:30080`, or `https://a0.example.com` for a VPS) and its API token (the MCP/API token from Agent Zero's settings). No terminal, no config file: iOS Build Assistant starts a small bridge program (bundled with the app) the moment a prompt or Test Connection needs it, streams the agent's answer into Live agent output, and stops the bridge when the app quits. A pasted `…/v1/chat/completions` link is trimmed automatically; a VPS with a self-signed certificate works too.
- **More than one Agent Zero instance:** add one agent per Agent Zero server — each gets its own bridge on its own local port, so a second machine in the kitchen and a VPS instance can be selected per prompt. The Agent Zero transport replaced the old "Agent Zero / Hermes (Local HTTP)" preset; existing Agent Zero profiles migrate automatically.
- **Hermes connects directly — no bridge:** Hermes ships an OpenAI-compatible API server, so it plugs into the existing HTTP/SSE transport: URL `http://127.0.0.1:8642/v1/chat/completions`, token = your Hermes `API_SERVER_KEY`. Multiple Hermes instances work the same way (one agent per URL). On the instance side there is almost nothing to do: Agent Zero needs no install — just copy its MCP/API token from Agent Zero's Settings (its built-in `/api/api_message` + `/api/health` routes are used, independent of the web login); Hermes needs its `api_server` platform enabled once with a real `API_SERVER_KEY`. Both machines just have to be reachable from the Mac.
- **Verified end to end:** Test Connection against a live Agent Zero v2.16 answers `OK - Agent Zero <version> reachable via bridge`; bridge errors surface with their real cause (unreachable host, HTTP 401 wrong token). Unit tests cover the transport, URL normalization, the legacy-profile migration and multi-instance port management (ports 50001+, reuse by upstream, foreign ports skipped, quit cleanup). Version 1.17.0 (190).

### 🆕 Version 1.16.0 — compatible providers list with standard LM Studio / Ollama endpoints

- **Choose compatible providers from a saved list:** AI Settings now has a **Compatible providers** chooser right under the Provider dropdown. Picking **LM Studio** fills in its standard endpoint `http://localhost:1234/v1`, picking **Ollama** fills in `http://localhost:11434/v1` — no URL typing needed. Local picks immediately get the localhost tag, the running-server check and the memory-matched settings.
- **The app starts and stops the local server according to the need:** when a prompt, Test Connection or Refresh Models runs against a stopped LM Studio or Ollama server, iOS Build Assistant starts it itself (LM Studio via its `lms server start` CLI, Ollama via the Ollama app or `ollama serve`) and waits until it answers. AI Settings shows **Start LM Studio / Start Ollama** next to the not-running warning, and **Stop LM Studio / Stop Ollama** while it runs — stopping frees its memory when local models are not needed. Unknown ports and remote providers are never touched automatically.
- **Saved into the list, choosable afterwards:** every choice is saved into the compatible-providers list (the same list as *OpenAI-compatible providers*), so it appears in the chooser — with its Base URL, default model and saved API key — the next time you open AI Settings, and can be activated with **Use with AI**. Saving a Custom (OpenAI-compatible) endpoint in AI Settings adds it to the list automatically, named after its host (standard local ports get the LM Studio / Ollama names).
- **More compatible providers can be added:** the list keeps growing — add any OpenAI-compatible server or gateway (vLLM, LiteLLM, llama.cpp, hosted gateways) under *OpenAI-compatible providers*, and it shows up in the AI Settings chooser too. Existing entries can be renamed or deleted without affecting the presets.
- **Version 1.16.0 (189).**

### 🆕 Version 1.15.2 — localhost tag after local model names, local server check and memory-matched settings in AI Settings

- **See at a glance which models run on this Mac:** in AI Settings, models served by a local endpoint — localhost, 127.x, ::1 or 0.0.0.0, such as an Ollama or LM Studio server — now show a blue **localhost** tag after the model name. It appears on every row of the model picker (whose header then reads “Models from … · localhost”) and next to each entry under **Saved provider & model choices**; hover the tag to see the exact local endpoint. Remote providers are never tagged.
- **The local server is checked when you select a local model:** whenever a localhost endpoint is active (or a local model is chosen from the picker), AI Settings probes the server and reports the state live under the model field — “Local server running at http://localhost:11434 — ready to use”, or an orange warning “Local server not running — start Ollama or LM Studio first, then press Refresh Models” instead of a connection error at the next AI request. Any HTTP response counts as running; the check is re-run whenever the endpoint changes.
- **Correct local-server settings for this Mac's memory:** below the server state, AI Settings shows the recommended configuration for the memory this Mac actually has — “This Mac has 32 GB memory — comfortable with quantized (q4) models up to 14B; 32B fits when the Mac is otherwise idle. Set the context to 8k or less (Ollama: num_ctx; LM Studio: context length), run one request at a time (OLLAMA_NUM_PARALLEL=1), and close large apps such as Xcode while the model works.” The tiers cover 4 GB up to 128 GB+.
- **Version 1.15.2 (188).**

### 🆕 Version 1.15.1 — Godot builds: export icons in their own folder, export never fails on icons again

- **Fixed the Godot build failing with “Export Icons: Invalid icon (icons/settings_58x58)” and “Project export for preset ‘iOS’ failed”:** Godot 4.8 validates every iOS icon slot of the export preset — a missing or empty slot fails the whole export, even in export-project-only mode. The app's generated presets had no icon entries at all, so every Godot build stopped at the export step.
- **Export icons in their own folder (like the frameworks):** the app now writes a complete 16-slot iOS icon set into `godot/icons/` — one PNG per slot (App Store 1024, iPhone 120/180, iPad 152/167, iOS 128/136/192, notification 40/60/76/114, settings 58/87, spotlight 80/120) — derived from the project's own 1024 app icon, and wires every `icons/<slot>` preset entry to the files. The icons live in their own folder: installed (written/refreshed) before every export, deletable with the project.
- **Works always:** the repair runs on every build right before the Godot export (and at project creation), so existing projects — including ones whose preset was written by an older version or hand-edited with empty icon entries — are fixed automatically; the source icon falls back from the project's AppIcon asset to the saved icon to the bundled default, so the export can never fail on icons again. The project's app icon stays the single source of truth (an Edit with AI icon change is carried into the next export). Your current project folder was repaired the same way, so it builds right now.
- **Version 1.15.1 (187).**

### 🆕 Version 1.15.0 — Pause an AI task and continue with another model

- **Pause & model switch (Create with AI, Edit with AI, Fix with AI):** a **Pause** button now sits next to **Stop** while an AI task runs — in the New Project footer, in the live agent output header and in the Fix with AI row. Press it and the task holds at its next safe checkpoint between model requests (an in-flight request is never torn down mid-stream; **Stop** still cancels immediately, even while paused) and the live log shows a **PAUSED** badge. The **Task paused — choose a model** sheet lists your saved provider/model choices (with a “token ready” hint) plus “Keep the current model”: pick one and press **Continue with …** and the *same* task continues with the new model — the conversation, tool history and every file produced so far are kept, and the next model request uses the new choice (workspace-tool rounds, correction turns, retries and free-tier failover all re-read it). Resume without changing, or just close the sheet, and the task continues with the current model — a pause can never leave a task hanging invisibly. Typical use: the model is slow, ran out of quota or produces poor output mid-task — pause, choose a better saved model, continue. Pause is offered for provider-based runs (OpenAI-compatible providers, Codex OAuth/CLI); External Agent runs keep their agent and transport for the whole task.
- **Fixed “A folder named … already exists there and contains other files” stopping Create with AI at the project-creation step:** the app itself prepares the working folder before the agent starts (Agent Terminal session, transcript, approvals live in `.iosbuildassistant/` inside it) and the agent writes framework files — `godot/`, `export_presets.cfg`, `www/`, `src-tauri/` — directly into that folder while it works. The final `ProjectCreator.create` call then re-validated the folder and rejected the app's *own* prepared folder (now filled with the agent's output) as a foreign existing folder, so the task stopped right before the Xcode project was generated — even though no folder existed before the task started. The create-with-AI call now reuses the prepared folder (pre-validation at the start of Create with AI still refuses a folder that existed before with real user files), so the task completes. The refusal message now also points to **Clean Folder…** for leftovers from a run that was interrupted by quitting the app.
- **Version 1.15.0 (186).**

### 🆕 Version 1.14.7 — App version is now always the version you created or edited

- **One version for every framework:** `project.yml` is now the single source of truth for an app's version. When you create or edit an app, the version you see in **Build & Install → Step 2** is the version that gets built and shipped. Before this, a framework kept its own copy of the version (Godot's export preset and `project.godot`, Capacitor's `package.json`, Tauri's `Cargo.toml` and `tauri.conf.json`), and those copies could drift from the project — so the app you installed could report a different version than the one the build log showed.
- **Framework files are synced automatically:** every build now writes the project's version into each framework file it finds (Godot export preset + `project.godot`, Capacitor `package.json`, Tauri `Cargo.toml` + `tauri.conf.json`) and into the Xcode project that is about to be archived. The build log names each synced file. Files are only rewritten when they actually change, and the sync runs again after **Edit with AI** so a version bump during an edit is carried into the framework files.
- **The built app is verified against the project:** after archiving, the app's own `Info.plist` is read back and compared with the project version. The build log confirms `the built app reports <version> (build <n>) — matches the project`, or warns plainly when the two disagree, instead of leaving you to spot the difference yourself.
- **Fixed: the app version was read with a broken pattern.** The helper that reads `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` from `project.yml` used an escaped backslash where Swift interpolation was meant, so its regular expression never compiled and every lookup silently returned nothing. As a result a Godot project's export preset could keep the placeholder `0.1.0`/`1` while the project said `2.3.0`. The same helper read the bundle identifier, so it also fell back to `com.example.<AppName>`. Both are fixed and covered by tests.
- **Fixed: a framework version file could get a duplicate key.** The Godot export preset helper silently *added* a second `application/short_version` line instead of replacing the existing one, leaving a file with two conflicting versions.
- **Fixed: a Kanban card could forget its provider/model after a restart.** The stored card override was encoded with Foundation's default JSON key order, which is not stable between launches, so the saved choice no longer matched its dropdown entry and the card fell back to the project default. The override id is now encoded with sorted keys, and overrides saved by an earlier version are re-encoded so they keep working.
- **Version 1.14.7 (185).**

### 🆕 Version 1.14.6 — Kanban card provider & model override actually switches provider and model

- **Kanban card override now switches both provider and model:** previously the card dropdown showed “Provider · model” choices but stored only the model id; the queue kept the provider, endpoint and API key from when the project was created, so choosing another provider/model appeared to still use the project's standard provider/model (and could even fail against the wrong provider). Each choice now stores a compact provider + endpoint + model selection (`KanbanCardModelOverride`, encoded in `modelOverride`); running a card resolves that provider's settings and its own saved API key, so choosing OpenAI/Codex CLI/DeepSeek etc. on a card uses exactly that provider and model for that card only — the project's remembered provider/model stays unchanged for Standard and other cards.
- **Accurate logs:** the queue log and activity line show `Provider: <chosen provider> · model: <chosen model> (card override)` and CodingAgent logs the same effective provider/model (`Using your selected provider and model: … — no automatic routing or fallback`), instead of the project standard. Auto-fix retries and backups use the same overridden provider/model.
- **Backward compatible & legacy cards repaired:** cards saved before 1.14.6 with a plain model id (for example `deepseek-flash` chosen from the old “DeepSeek · deepseek-flash” option on a Codex project) now infer the provider from saved AI profiles/settings or the cached model catalogs, so the card runs on DeepSeek instead of sending that model to Codex OAuth (which returned HTTP 400 “The deepseek-flash model is not supported when using Codex with a ChatGPT account”). If no saved/cached provider lists the model, it falls back to a model-only override on the project provider/key. Reopening the editor shows the provider hint with the legacy “current card override” entry. Same model id under two providers is now two distinct choices. Local Codex has a “Codex CLI (local) · default model” choice, and auxiliary `codex-auto-review` models are hidden from the cached catalog.
- **Editor copy:** “Provider & model” picker explains that Standard uses the project's remembered provider and model while a chosen provider & model overrides both for that card only, using that provider's endpoint and saved key.
- **Version 1.14.6 (184).**

### 🆕 Version 1.14.5 — Godot exported Xcode signing conflict fixed (automatic signing archive succeeds)

- **Conflicting provisioning settings fixed:** Godot’s iOS export template writes hardcoded signing settings into the generated Xcode project — `CODE_SIGN_IDENTITY = "Apple Distribution"` in Release, `"Apple Development"` in Debug, and `DEVELOPMENT_TEAM = XXXXXXXXXX`. Archiving that project with `CODE_SIGN_STYLE=Automatic` and the real team produced “OrbTap has conflicting provisioning settings. OrbTap is automatically signed for development, but a conflicting code signing identity Apple Distribution has been manually specified.”
- **Exported project repair:** after Godot exports the Xcode project, `Pipeline.prepareGodotExport` now runs `GodotProjectFiles.repairedExportedXcodeProjectSettings` on `ios-export/<AppName>.xcodeproj/project.pbxproj`: it removes the hardcoded `CODE_SIGN_IDENTITY` lines and the placeholder `DEVELOPMENT_TEAM = XXXXXXXXXX` (keeping real team IDs, `CODE_SIGN_STYLE`, entitlements and other settings), logs the repair, and leaves signing to `xcodebuild` automatic/manual settings with the user’s team and profile — exactly like normal SwiftUI projects. This only rewrites the project when it changes, and Godot re-exports the project on every build before the repair runs.
- **Verified on the reported OrbTap project:** after removing those lines, `xcodebuild -configuration Release -destination generic/platform=iOS archive CODE_SIGN_STYLE=Automatic DEVELOPMENT_TEAM=8E97UZ2JBF` succeeded (`** ARCHIVE SUCCEEDED **`, development provisioning profile applied). The local exported project was repaired the same way.
- **Version 1.14.5 (183).**

### 🆕 Version 1.14.4 — Godot iOS export repair: ETC2/ASTC compression and valid touch-emulation settings

- **ETC2/ASTC fix (fatal iOS export error):** AI-generated Godot `project.godot` files could omit `rendering/textures/vram_compression/import_etc2_astc=true`, causing Godot 4.8 to fail with “ETC2/ASTC texture compression is required for iOS export”. Before running the Godot iOS export, `Pipeline.prepareGodotExport` now repairs `godot/project.godot` (`GodotProjectFiles.enforcedIOSProjectSettings`): it ensures `textures/vram_compression/import_etc2_astc=true` under `[rendering]`, replacing `false` or inserting the key/section when missing, and logs the repair in the Build Log.
- **Invalid `[input]/emulate_touch_from_mouse` warning fixed:** AI projects that put `emulate_touch_from_mouse` / `emulate_mouse_from_touch` under `[input]` triggered Godot’s “Attempted to load invalid input action from setting at input/emulate_touch_from_mouse” warning. The export repair removes those invalid lines (dropping an empty `[input]` section but keeping real input actions) and ensures `[input_devices]` has `pointing/emulate_touch_from_mouse=true`.
- **Guidance for new Godot projects:** the Godot framework prompt and the OrbTap quick-start prompt now explicitly require `import_etc2_astc=true` under `[rendering]` and `pointing/emulate_touch_from_mouse=true` under `[input_devices]`, so fresh AI projects are export-ready even before the pipeline repair; the Godot export error message mentions ETC2/ASTC too.
- **Existing projects:** the repair runs on every Godot build (and only rewrites `project.godot` when a key changes), so existing OrbTap/Godot projects export without manual project-setting edits. Verified on the reported OrbTap project: Godot 4.8 `--export-debug "iOS"` succeeds and writes `ios-export/OrbTap.xcodeproj` with no ETC2/input warnings.
- **Version 1.14.4 (182).**

### 🆕 Version 1.14.3 — Working Codex fallback when DeepSeek returns 500; retry primary if fallback is unusable

- **Real Codex CLI/OAuth fallback while DeepSeek is primary:** the AI fallback chain could switch from DeepSeek to a saved Codex CLI profile (e.g. Codex CLI (local) · codex-auto-review), but `AIProvider` only knew HTTP endpoints and tried to POST to `codex-cli://local`, which failed instantly and re-threw the DeepSeek 500. `AIProvider` now executes `.codex` fallback attempts itself: Codex OAuth uses the Responses API (native tools) or the text tool protocol, local Codex CLI runs `codex exec` with a transcript that includes prior workspace tool calls and tool results, and the text tool protocol `<tool_call>` blocks keep the workspace tool loop running after the switch.
- **Codex fallback model is normalised:** saved auxiliary `codex-auto-review` / reserve models on a fallback profile are treated as the Codex default model (blank model → your Codex default), and the log now says `Codex CLI (local) · default model` instead of `codex-auto-review`.
- **No lost primary retries when fallback cannot run:** when the saved fallback chain has no executable attempt (for example Codex CLI is not installed/signed in and holds no key), `AIProvider.send` now retries the primary in-place with the configured retry budget instead of skipping retries and failing on the broken fallback. Fallback attempts that fail also log `Fallback model … failed — …`, so the reason is visible before the primary error is reported.
- **DeepSeek 500 during long workspace tool loops:** a transient `Provider error (500): Internal Server Error (request_id: …)` from DeepSeek now switches to the saved fallback (Codex default model) instead of failing creation; if no usable fallback exists, the primary retries with exponential backoff (HTTP 500 is already classified retryable).
- **Failed create is retryable:** cleanup after a failed or cancelled create (all frameworks) leaves the Create with AI button ready; an empty/leftover folder is accepted or removed with Clean Folder…, and the original incomplete OrbTap is backed up at `~/Developer/OrbTap-unfinished-backup-20261229`.
- **Version 1.14.3 (181).**

### 🆕 Version 1.14.2 — Reliable Codex creation after transient 500s and review-model fallback

- **Codex auto-review model fallback:** `codex-auto-review` (and reserve models) are Codex's auxiliary review models, not generation models, and could fail sample generation with a backend 500. AI Settings now hides review/reserve models from the Codex picker (`ModelCatalog`), and Codex CLI/OAuth requests treat them like "default" — falling back to the Codex default/automatic generation model (e.g. gpt-5.5 / user's Codex default). Log lines show the effective model.
- **Transient provider 500 retry for Codex CLI/OAuth:** `CodexCLI.complete` and `CodexOAuth.completeWithTools` now retry transient backend errors (HTTP 500/502/503/504/429, "Internal Server Error", stream errors, request_id 5xx) with the configured retry budget and exponential backoff, logging each retry; auth, usage-policy, configuration and 400 errors are never retried. `AgentRequestRetry.isRetryableHTTPMessage` extends the same classification to wrapped HTTP errors and adds `AgentRequestRetry.run`.
- **Restart after a failed create:** a failed or cancelled Create with AI still cleans up its prepared folder for every framework (removing agent-written godot/, www/, dist/ or src-tauri/ files on a fresh attempt, keeping drafts/bookkeeping in an existing folder), leaves the Create with AI button ready to retry, and an older incomplete folder can be removed with **Clean Folder…** after confirmation. Sample Godot creation no longer gets stuck with "Codex Auto Review" or a one-off 500.
- **Version 1.14.2 (180).**

### 🆕 Version 1.14.1 — Framework-aware New Project UI (all frameworks) and failed-create folder cleanup

- **Framework-aware New Project / Edit with AI preview:** selecting Godot 4 (or WebView, Capacitor 9, Tauri v2) now updates the whole UI instead of showing SwiftUI wording: header subtitle ("Create a Godot 4 game and an Xcode project without opening Xcode."), top-right starter badge, preview facts (e.g. "AI multi-file Godot 4 game" / "Godot 4 starter"), mini phone icon and "Built with Godot 4", framework-specific **Files to create** tree (godot/project.godot, export_presets.cfg, icon.svg, scenes/Main.tscn, scripts/Main.gd for Godot; www/ for WebView/Capacitor; dist/ + src-tauri/ for Tauri), frame-specific AI hint under the tree, prompt placeholder/detail text, create button tooltip, review step (Framework row, Device plugins row, Info.plist keys row instead of Apple capabilities, starter/AI wording), and Edit with AI preview/file icons/safety wording per framework. New `FrameworkPreviewSummary` centralises all wording; tests cover every framework.
- **Quick starts adapt to the selected framework:** Godot 4 shows the **Godot game** chip (OrbTap example); WebView/Capacitor/Tauri keep HelloWorld, Habit Tracker and Photo Journal with web-worded prompts targeting www//dist/ instead of SwiftUI; SwiftUI keeps the original chips. Target step device-plugin help/labels are Godot-aware.
- **Failed or cancelled Create no longer blocks retries (all frameworks):** a folder the app created for Create with AI is removed entirely on failure/cancel even when the coding agent already wrote godot/, www/, dist/ or src-tauri/ files; an existing draft/bookkeeping folder loses only files added during the attempt and keeps its `.iosproject` draft and `.iosbuildassistant` data. New `NewProjectRequest.cleanupFailedCreate` (tested). If an old incomplete folder already exists, the footer shows **Clean Folder…** with a destructive confirmation to remove it safely, and the folder note explains draft-only reuse vs leftover files. Creator log wording is framework-correct (Godot host + godot/, Tauri bridge + dist/ + src-tauri/).
- **Version 1.14.1 (179).**

### 🆕 Version 1.14.0 (feature branch feat/godot4-framework-mcp) — Godot 4 framework plugin and built-in Godot MCP server

- **Godot 4 framework plugin** (`.godot4`, off by default in Settings → Frameworks → enabled → New Project/Edit with AI; Godot projects created here are **always iOS-only** — only the iOS export preset is generated): generates `godot/project.godot` (mobile renderer, portrait 393×852 viewport, `stretch/mode="canvas_items"`, `stretch/aspect="expand"`, touch emulation), `godot/export_presets.cfg` with the `"iOS"` preset (`platform="iOS"`, bundle identifier, versions, signature, `export_path="../ios-export/<AppName>.xcodeproj"`), starter `godot/scenes/Main.tscn`, `godot/scripts/Main.gd` (GDScript 2.0 with `DisplayServer.get_display_safe_area()`), `godot/icon.svg`; `.gitignore` ignores `godot/.godot/` and `ios-export/`.
- **Device plugins** for Godot 4: Game Center, Haptics, Camera, In-App Purchase, Push Notifications and Microphone. Their Info.plist privacy keys (camera/photo library/microphone) and export flags sync into `godot/export_presets.cfg` and `project.godot`; per-app checklist in New Project and Edit with AI.
- **AI editing and validation:** GDScript 2.0 (`.gd`), scenes (`.tscn`), resources (`.tres`), `.godot`, `.cfg`, `.json`, `.svg`, `.png` allowed inside `godot/` only; Swift files, traversal and other paths rejected. `swiftc -parse` is skipped for Godot; when the `godot` binary is available a lightweight headless check (`godot --headless --path godot --quit`) runs during Create/Edit/Fix with AI and after-edit auto-verify. Godot-specific create/adapt/correction/override prompts (mobile viewport, touch, safe areas, no Godot 3 APIs).
- **Build pipeline:** before xcodebuild the app runs `godot --headless --path godot --export-debug "iOS"` (Debug/Simulator) or `--export-release "iOS"` (Release/Device) to `ios-export/<AppName>.xcodeproj`, streams Godot's output into the Build Log, then points xcodebuild (and scheme resolution) at the generated Xcode project. Godot export/setup failures (missing binary, templates, preset) are classified as framework setup errors and never sent to Fix with AI.
- **Doctor & toolchain:** `--doctor godot` and `--framework-check godot` / `godot4`; Godot target in the Doctor picker; Settings → Frameworks card checks the `godot`/`godot4` binary (PATH, `/Applications/Godot.app/Contents/MacOS/Godot`, Homebrew) and iOS export templates (`~/Library/Application Support/Godot/export_templates/<version>.stable/ios.zip` or `ios.xcframework`), with download/template-guide actions.
- **Built-in Godot MCP server:** seeded as `id: "godot"`, name **Godot MCP**, stdio, `npx -y @coding-solo/godot-mcp`, `GODOT_PATH` auto-resolved to the detected Godot binary (fallback `/Applications/Godot.app/Contents/MacOS/Godot` or `godot`), enabled **off**, Allow agent to call tools **off**, built-in and not removable; existing databases receive it once without duplicating or overwriting a customised row. Settings → MCP shows the stdio command preview, `GODOT_PATH` status, Enable / Allow agent to call tools switches and Test. Prompts for Godot 4 projects suggest **Add @mcp:godot** and the Mention menu marks it Suggested; `@mcp:godot` mention resolution works.
- **Godot 4 example game — OrbTap:** `Examples/OrbTap/` ships a complete tiny Godot 4 tap game (`godot/project.godot`, `export_presets.cfg`, `scenes/Main.tscn`, `scripts/Main.gd`, `icon.svg`) with start/gameplay screenshots (`docs/screenshots/godot-orbtap-start.png`, `godot-orbtap-play.png`). New Project shows a **Godot game** quick-start chip when Godot 4 is selected (fills the OrbTap prompt, name, iPhone target and icon description). Start screen, HUD with score/combo/timer ring/lives/best, 30-second round, game-over with saved best score, safe-area aware, haptics plugin, drawn primitives only. Also guards against Godot export templates whose simulator `libgodot.a` lacks arm64. Version 1.14.0 (178).
- Tests: Godot catalog/plugin metadata, requirement checks, scaffold file generation, export preset privacy keys/flags/versions, plugin update sync, framework detection, path validation (accept/reject), prompts, export template detection, Godot setup failure classification, MCP seeding/idempotency/mentions, Doctor Godot target. Version 1.14.0 (178).

### 🆕 Version 1.13.0 — AI empty-response retry, Kanban card outcome summary and Duplicate

- **Empty assistant replies are retried automatically.** Some providers and reasoning models occasionally stop without any text (an empty message or empty tool response). `AgentClient.complete` and `completeWithTools` now catch that specific error and retry once with a short user turn — “You ended without a message — continue the task or say you're done.” — instead of failing the run. Other errors (unexpected response, HTTP, configuration) behave exactly as before, and the Live Log notes the retry.
- **Done cards keep their outcome:** the Kanban queue stores the last run's summary (e.g. “Applied 2 files”) and the list of changed files in SQLite (`kanban_tasks.last_summary` / `changed_files`). Done cards show a green check line with the summary; hover shows the changed file list. Re-running a card or pressing Revert clears it.
- **Duplicate card:** right-click a card → **Duplicate** creates “<title> (copy)” in the same column with the same prompt, priority and model override (no error, snapshot or branch carried over).
- Tests: empty-response detection and continue prompt, outcome persistence across reload, Duplicate fields, clearRunOutcome, and the queue storing summary/files on Done cards. Version 1.13.0 (177).

### 🆕 Version 1.12.0 — Kanban resilience and control: continue on failure, stuck-card recovery, Clear Done and card timestamps

- **Continue on failure** (new checkbox in the Kanban queue controls, persisted, off by default so the classic halt behaviour is unchanged): when on, a failing card returns to **Ready for AI** with its error badge and Revert button and the queue carries on with the next card. The final banner reports e.g. `Queue finished: 2 of 3 tasks done, 1 failed (left in Ready for AI with the error).`
- **Stuck In Progress cards recover automatically.** If the app quit or crashed while a card was running, the card used to stay in **In Progress** forever. Opening the board now moves orphaned cards back to **Ready for AI** with the note “Moved back to Ready for AI — the app quit before this card finished.” and shows how many were recovered.
- **Clear Done:** the Done column header has a trash button (with confirmation) that removes finished cards from the board. Their AI snapshots stay under **Backup & Sync → Browse AI Snapshots** and git branches are not deleted.
- **Card timestamps:** every card shows when it was last touched (time for today, date for earlier days, year when different) with a full-date tooltip.
- Tests: continue-on-failure queue run (failed card kept with error, next card runs, summary counts), orphan recovery on runner start, `clearDone` scoping, and compact timestamp formats. Version 1.12.0 (176).

### 🆕 Version 1.11.0 — Kanban drag & drop works, model dropdown on cards, clearer columns

- **Fixed dragging cards in Kanban.** The custom drag type (`io.jphsystems.IOSBuildAssistant.kanban-task`) was not declared in the app's Info.plist (`UTExportedTypeDeclarations`), so macOS never delivered drops and cards could not be dragged between columns or reordered. The generated `Support/Info.plist` now declares the exported type, and cards also get a full-card `contentShape`. Verified by dragging a Backlog card into Ready for AI.
- **Model dropdown when adding or editing a task.** The free-text model override is replaced by a **Model** picker: **Standard (project model)** is the default, followed by the project's saved provider/model, every saved AI profile's model and the cached live model lists from Settings → AI → Refresh Models (alphabetical, deduplicated). An existing hand-typed override stays selectable as `… (current card override)`. The card override still changes only the model; provider, endpoint and key stay the project's.
- **Clearer columns.** Column titles now show tooltips explaining the workflow: **Backlog** = tasks not queued (Run Queue ignores them, Run Now still runs that one card); **Ready for AI** = queued for Run Queue (top to bottom); **In Progress** = the card being worked on; **Done** = finished cards (Revert / Merge). Run Now moves its card to In Progress and then Done exactly as before.
- **Info.plist moved to `Support/Info.plist`** (generated by XcodeGen from `project.yml`) so app metadata and the exported drag type live in source control; version keys still come from `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION`.
- Tests: Kanban model option building (Standard first, dedupe, labels, current override, sorting, empty state). Version 1.11.0 (175).

### 🆕 Version 1.10.2 — Kanban verification build runs inside the project folder (fix for "'WebView.xcodeproj' does not exist")

- **Fixed:** after a Kanban card finished, the verification build could fail with `xcodebuild: error: 'WebView.xcodeproj' does not exist` (seen on a WebView Vanilla project). The verification command was launched without changing directory, so the relative `-project App.xcodeproj` argument was resolved against the app's working directory (for example `/`) instead of the project folder.
- `KanbanQueueRunner` now wraps the verification command with `cd '<project folder>' && …` (single-quote safe) and also sets the process `currentDirectoryURL`, so every framework — Native SwiftUI, WebView Vanilla, Capacitor and Tauri — verifies from its own folder. The live log line also shows `(in <folder>)`.
- **Infrastructure failures are no longer sent to the AI:** a verification failure that xcodebuild could not actually run (missing project/workspace, bad scheme, no Simulator destination) is reported as “Verification build could not run — …” and ends the card immediately instead of spending auto-fix attempts asking the model to repair source code. Compiler errors still trigger Auto-fix as before.
- Tests: shell command wrapping/quoting, infrastructure classification for the missing `.xcodeproj` output, and compiler-error classification with the first Swift error. Version 1.10.2 (174).

### 🆕 Version 1.10.1 — Create with AI no longer rejects the folder it prepared for the Agent Terminal

- **Fixed "A folder named … already exists there and contains other files. Choose another name or location."** when creating an app with **Create with AI** (all frameworks: Native SwiftUI, WebView Vanilla, Capacitor, Tauri). Create with AI prepares the new project folder for the Agent Terminal before scaffolding, and the transcript/approval files in `.iosbuildassistant/` (plus `.DS_Store`) made the final validation think the folder was a foreign existing folder.
- `NewProjectRequest.meaningfulContents(of:)` now ignores app-managed bookkeeping (`.iosbuildassistant`, `.iosbuildassistant-backups`, `.DS_Store`), so a folder holding only our draft (`.iosproject`) and/or that bookkeeping is accepted and reused; real user files are still rejected with the same clear message.
- Failed or cancelled creates now remove a prepared folder even when it contains `.iosbuildassistant` (previously the empty-folder check skipped it, leaving a stale folder that blocked retries). A folder with real user files or drafts is still kept on failure, and `ProjectCreator` rollbacks use the same rule.
- Tests: validation accepts prepared folders for WebView/Capacitor/Tauri, draft+bookkeeping folders, rejects real files, and checks `meaningfulContents` cleanup semantics. Version 1.10.1 (173).

### 🆕 Version 1.10.0 — Review AI changes, auto-verify, snapshots, ⌘K palette, budgets, WIP limits and backups

- **Review AI changes before writing:** Edit with AI and Fix with AI show a per-file diff sheet (checkbox list + unified diff preview + +/− counts); **Apply Selected** writes only ticked files, **Cancel** writes nothing. Toggle in Settings → Automation → *Change review, auto-verify & notifications* (`agent.reviewChanges.v1`, on by default). Kanban queue runs and automation cards apply directly.
- **Auto-verify after every AI edit:** `ProjectQuickVerify` runs `swiftc -parse` on the changed Swift files right after apply and logs one line (up to 3 errors) with a nudge to Fix with AI; result stored in `agent.lastAutoVerify.v1` (`agent.autoVerifyAfterEdit.v1`, on by default).
- **Backup & Sync tools** (new *Snapshots, storage & diagnostics* card):
  - **Browse AI Snapshots…** — every snapshot across projects, Restore any one or Delete (`ProjectBackupBrowser`), not just the latest.
  - **Settings Copies…** — automatic timestamped copies of `settings.sqlite3` (made before Reset and by Save Copy Now) with Restore, plus **Save Copy Now**.
  - **Disk Usage & Cleanup…** — per-folder sizes with safe cleanup for backups/copies/caches/DerivedData; `settings.sqlite3` and managed toolchains are never deleted.
  - **Export Diagnostics…** — zip with `diagnostics.txt` (versions, DB health, schema, counts, last verify/maintenance) + database copy.
  - **Export/Import Settings Bundle…** — portable JSON of AI settings, profiles, MCP servers, hooks, slash commands, permission rules, automations, budgets and layout; tokens/API keys are never exported.
- **Database resilience:** schema version (`schema_migrations` + `PRAGMA user_version`), `PRAGMA quick_check` on open; a corrupt file is quarantined as `settings.sqlite3.corrupt-<timestamp>` and a clean database starts; Reset App Settings writes a safety copy first (`SettingsCopies/`, `db.lastResetBackup.v1`).
- **⌘K Command Palette** (File → Command Palette…, also in the menu bar menu): search every page, action and settings tab; ⌘R Run Build, ⌘. Stop Build. Menu bar right-click now shows working status, palette, Kanban and Pause Scheduled Automations.
- **Budgets & cost:** per-run USD session budget with an 80% warning and an optional stop mode that refuses the next provider call; **Export Usage CSV…** and per-project totals in Settings → Automation.
- **Kanban:** per-column **WIP limits** (header WIP popover, `count/limit` chips, over-limit drops blocked, stored in `kanban.wipLimits.v1`) and a **per-card model override** used by the AI Queue (`kanban_tasks.model_override`).
- **Automations:** **Pause all** switch, next-three-runs preview, run history (newest 60, SQLite) with macOS notifications on each run.
- **AI run notifications:** builds, automation runs and once-daily update checks send macOS notifications (`ui.notifications.enabled.v1`), toast toggled in Automation.
- **Live output:** compact-mode button shortens lines over 200 characters; copy still returns full text.
- **Settings & accessibility:** filter bar on every Settings page (hides non-matching cards, auto-expands matches), Expand All / Collapse All (`settings.fold.v1.*`), **Reduce motion** toggle (`ui.reduceMotion.v1`).
- **Agent terminal:** ↑/↓ history recall, Read-only toggle and extra `KEY=value` environment variables for new shells (`agent.terminal.env.v1`, protected keys ignored).
- **Help:** new *Review changes, budgets, palette and backups — 1.10.0* topic (order 31) with an Excalidraw-style visual guide page; Help Center deep links to topics.
- **About:** links to **@jphermans1966 on X** — https://x.com/jphermans1966.

### 🆕 Version 1.9.1 — Trusted-folder cleanup and foldable settings cards

- **Missing trusted folders are removed automatically:** Settings → Terminal → Trusted folders prunes entries whose folder no longer exists on disk (deleted in Finder, moved, or removed with a project) and clears their saved Always-Allow command lists; the cleaned list is persisted to `settings.sqlite3`. `trustedFolders()` never returns folders that are gone, so Create with AI and Test Terminal always use an existing folder.
- **Deleting a project cleans trust:** deleting a project (with or without its folder) re-checks the trusted folders right afterwards, so a deleted project folder disappears from the trusted list immediately; folders kept for safety stay trusted.
- **Foldable settings cards:** every settings card can now be folded from its header (chevron, keyboard/VoiceOver labelled, state remembered in `settings.fold.v1.*`). Always-allowed commands fold per folder with a folder + command-count badge and Remove All; long help cards such as Command approval rules, MCP Add server/How MCP is used, Agent hooks, Custom slash commands, Token usage, Scheduled automations and History search start collapsed so the pages stay clean.
- **Tests:** new tests cover pruning missing trusted folders (returned paths, persistence, always-allow cleanup, idempotence), trusted-folder cleanup after project+folder deletion, hidden missing folders in `trustedFolders()`, and `SettingsFold` defaults/persistence/slugging. Version 1.9.1 (171).

### 🆕 Version 1.9.0 — Agent toolbox: safer edits, questions, plans, compaction, retries, automations and MCP OAuth

- **Better file edits:** new **edit_file** tool replaces exact text (one match required unless `replace_all`, CRLF preserved) and **apply_patch** applies a multi-file `*** Begin Patch` (Update / Add / Delete / Move, `@@` hints) as one all-or-nothing approved call. Both snapshot through `ProjectBackupStore` and can be reverted.
- **Search & multimodal read:** **glob_files** (`**/*.swift`), `search_files` with `regex: true` and `include`/`exclude` globs (up to 400 results over 2,000 files), and `read_file` attaches PNG/JPEG/WebP/GIF/HEIC images and PDFs (text or rendered page 1) as multimodal input.
- **Agent asks and plans:** **ask_user** (1–3 multiple-choice questions with a free-form field, disabled in the autonomous Kanban queue) and **update_todos** (visible working plan per project).
- **On-demand skills:** a compact skill index in the system prompt plus a `skill` tool that loads the full instructions when needed — fewer tokens than inlining every skill.
- **Reliability:** in-profile provider retries (429/5xx/timeouts/unreachable, 2s→10s backoff with jitter, `Retry-After` capped at 15 min, never auth/bad-request/cert failures), schema-guided tool-argument repair for local/weak models (numeric strings, stringified JSON, fenced JSON, aliases like bash → terminal), one automatic retry after an empty model turn, context compaction with a "Context N% of M tokens" meter and a `/compact` slash command.
- **Kanban auto-fix & git branches:** **Auto-fix** stepper (0–3, default 1) feeds verification build errors back to the AI before the queue halts; **Git branch per task** runs each card on its own `kanban/<slug>` branch (clean trees only) with a **Merge** button on Done cards and automatic branch cleanup on failure/Stop.
- **Subagents:** `delegate_subagent` gains the read-only workspace tools (list_directory, read_file, search_files, glob_files) and `background: true` — findings arrive later as `<background-result>` messages.
- **History & export:** SQLite FTS5 full-text history search over transcripts, sessions and lessons (Settings → Automation) plus the agent's `search_past_sessions` tool, auto session titles, **Export Markdown…** and **Export JSON…** for transcripts and background sessions.
- **Scheduled automations:** cron-based Kanban card creation (Backlog or Ready for AI) while the app is open, with Run Now, pause and last outcome; automations never call an AI provider themselves.
- **MCP resources & OAuth 2.1:** `list_mcp_resources` / `read_mcp_resource` tools, and **Sign in with OAuth…** in Settings → MCP (metadata discovery, dynamic client registration, PKCE S256 with loopback redirect, token refresh, Sign Out). Static Bearer tokens keep working.
- **Docs:** new Help topic **Agent toolbox — better edits, questions, plans and search**, updated Kanban/Automation topics, refreshed Help/About screenshots and website. Version 1.9.0 (170).

### 🆕 Version 1.8.2 — Kanban works on new projects too, refreshed website screenshots

- **Kanban for new projects:** the Kanban board and the Autonomous AI Queue work on **new projects** exactly like on existing ones — the board belongs to the project and the **Kanban** button appears in the Build & Install header as soon as a newly created app opens (Advanced mode). A brand-new board starts empty: add cards with **+ New Task** or press **Import from Last AI Plan** to import the checklist the AI returned while creating the app, and Run Queue uses the provider and model remembered at creation. The Help topic **Kanban board and Autonomous AI Queue** now says so explicitly (verified end to end: created a new Notes app from the New Project wizard, opened Kanban from its header, added a card and checked it in `settings.sqlite3`).
- **Website and README screenshots refreshed against 1.8.2:** the Start Here hub (1400pt wide with the Advanced mode chip and a Recent project row), New Project, Edit with AI, Signing & export (step 3 with the Xcode team picker), Devices & Simulators, MCP Servers, App Settings/Theme picker (seven themes) and the Kanban board/entry screenshots were recaptured from the current app, replacing images from the older 1100–1220pt window. The website feature grid gains a **Kanban board &amp; AI queue** card, and the gallery keeps the Kanban board item.
- **Tests: 1509 tests pass.** Version 1.8.2 (169).

### 🆕 Version 1.8.1 — Wider window (1400pt), Notes app Kanban walkthrough and Kanban screenshots

- **Wider window so everything fits:** the single window is now **1400pt** wide (was 1220pt; height unchanged at 880pt). Every page still shares the one fixed size, and the Build & Install header now fits **New Project…, Start, Pull from GitHub…, Edit with AI…, Verify with Terminal, Push to GitHub…** and **Kanban** on one row, while the Kanban board's four columns (Backlog, Ready for AI, In Progress, Done) show full card titles, prompts and Run Now / Revert buttons without truncation or horizontal scrolling.
- **Worked example — build a Notes app with the Kanban board:** Help topic **Kanban board and Autonomous AI Queue** now walks a notes app from the AI prompt to verified Done cards: the Notes prompt to paste into New Project, the `<plan>` checklist to import, the two cards to drag into Ready for AI (Add search to the notes list, Pin notes to the top), Run Queue with Verify build after each task, Revert, halt on error and Stop Queue — illustrated with a screenshot of the Kanban header button with its Ready for AI badge and a screenshot of the Notes board (Backlog 3, Ready for AI 2, Done 2).
- **Docs and website:** `docs/screenshots/kanban-board.png` and `kanban-entry.png` are new; the website screenshot gallery gains the Kanban board; README and Help What's New updated.
- **Tests: 1509 tests pass.** Version 1.8.1 (168).

### 🆕 Version 1.8.0 — Per-project Kanban board and Autonomous AI Queue (Advanced mode)

- **Kanban board per project (Advanced only):** the Build & Install header now has a **Kanban** button (with a badge showing the cards Ready for AI) when a project is loaded in Advanced mode; Easy mode hides it completely. The board has four compact columns — **Backlog**, **Ready for AI**, **In Progress** and **Done** — that fit the window without horizontal scrolling. Cards show a title, a priority or bug badge, a prompt preview and any error from the previous run. Drag cards between columns or reorder them inside a column (disabled while the queue runs), edit / move / delete from the context menu, close with **Close** (Esc) to return to Build & Install. **+ New Task** and the small **+** on each column open an editor with title, prompt for the AI agent, column and priority. Cards are stored in the new `kanban_tasks` table of `settings.sqlite3` (indexed on `project_id`, written through the WAL retry helpers), so Backup & Sync snapshots include the board and deleting a project removes its cards.
- **Autonomous AI Queue:** **Run Queue (N ready)** processes every Ready for AI card in board order (sort order, then creation). Each card moves to In Progress, runs the project's remembered provider & model (the same per-project choice Edit with AI uses) with the active per-project Skills/MCP settings, applies the validated changes through `ProjectAdapter` — every overwritten file is snapshotted by `ProjectBackupStore` and the snapshot timestamp is saved on the card — syncs the project database, and, with **Verify build after each task** enabled (default, remembered in SQLite), runs a fast Simulator Debug `xcodebuild` check (`generic/platform=iOS Simulator`, shared Verify DerivedData). Only then does the card move to Done. A progress banner shows **Running task X of Y: <Title>…**, a collapsible **Live Log** streams the AI output, apply step and build result, and `ScreenAwake` keeps the display on while the queue runs.
- **Halt on error, error badge and Revert:** when the AI request, the validation or the verification build fails, the active card returns to Ready for AI with the failure attached as an error badge (plus its backup snapshot when files were already applied), every later card is skipped and the queue stops with a **Queue halted at …** message, so the next card never builds on broken code. **Revert** on a card with a snapshot restores that card's files from `ProjectBackupStore`, clears the error and returns the card to Ready for AI. **Stop Queue** (⌘.) cancels the active AI request and terminates xcodebuild (SIGTERM, then SIGKILL after one second) and returns the active card to Ready for AI without a partial write.
- **Plan import and build errors as cards:** **Import from Last AI Plan** converts the checklist items of the last `<plan>` into Backlog cards in one click — duplicates are skipped and a plain markdown checklist (`- [ ]`, `- [x]`, `*`, numbered) works too (`KanbanPlanParser`). On a failed build in the Build Log header, **Add to Kanban** (Advanced only, next to Fix with AI) creates a **bug** card in Ready for AI titled `Fix build: <first error>` with the parsed Swift compiler diagnostics as the prompt.
- **Tests:** **1509 tests pass.** New coverage: `kanban_tasks` SQLite CRUD / reordering / delete, WAL mode with kanban writes, project scoping, `<plan>` checklist parsing and import dedupe, sequential queue execution order, backup timestamp storage, halt-on-error (later cards skipped, error badge, message), Stop Queue cancellation cleanup (no In Progress card, no error badge), verification build failure summary. Version 1.8.0 (167).

### 🆕 Version 1.7.0 — Stop a running build, responsive Build pre-flight, WAL database, release-note guard and split view files

- **Stop a running build:** While a build runs the bottom bar shows **Stop Build** (⌘.). It terminates xcodebuild, cargo, npm/npx and the other build tools — including the shell-script build phases xcodebuild spawns — with SIGTERM, then SIGKILL one second later for anything still alive. The build ends with **Build stopped**, a cancelled background session and a Build History entry, and the Build Log shows a **Build stopped** card with a **Back to Setup** button (⌘B) that returns to the build settings to try again. **Quit** cancels every tracked build so no orphaned xcodebuild keeps running.
- **Choosing Build never freezes the window:** The framework requirements check (Node, npm, Rust, tauri-cli probes) and the Swift source check now run in the background instead of on the main thread. When the framework pre-flight blocks the build, that attempt is recorded in Build History and the background session too.
- **SQLite in WAL mode with write retries:** `settings.sqlite3` now uses the WAL journal so the UI, the agent transcript writer and Build History read and write at the same time. Every write retries briefly on `SQLITE_BUSY`/`SQLITE_LOCKED` instead of silently dropping the row.
- **Release-note guard:** `scripts/check_readme_versions.swift` now also fails when `App/Resources/HelpDocs/22-whats-new.md` has no `## … (version)` heading or when README / CHANGELOG are missing the current `Version X` entry.
- **Split view files:** `BuilderView.swift` (4,401 lines) and `NewProjectView.swift` (6,721 lines) are split into focused extension files: `BuilderView+Build/Agent/Setup/Project/Sections.swift` and `NewProjectView+AI/Framework/Panels/Lifecycle.swift`. No behaviour or layout changes.
- **Compact & Verify Database:** **Settings → Backup & Sync → Database maintenance** has a new **Compact & Verify Database** button that flushes the WAL, runs `PRAGMA integrity_check`, `ANALYZE` and `VACUUM` in the background and reports the space reclaimed, page counts and row counts per table (`settings.sqlite3` size in the panel now includes the WAL file).
- **Build reliability batch:** **1489 tests pass.** Version 1.7.0 (166).

### 🆕 Version 1.6.1 — Doctor runs in the background and shows the chosen app type's checks first

- **Doctor feedback while it runs:** **Settings → Tools → Run Doctor** now runs the checks off the main thread, so the window never freezes. A spinner appears next to the buttons with **Checking Tauri v2…** (or SwiftUI app, Vanilla WebView, Capacitor 9), the buttons are disabled until the run finishes and the notice changes to **Doctor check completed (…)**.
- **The chosen app type's checks come first:** a focused report now lists the Doctor target, the framework plugin state and the framework toolchain at the top of the report card, before Xcode, xcodebuild, Swift and the other environment checks — so picking a target or switching between them visibly changes what you see. The report scrolls back to the top after every run.
- **No accidental zoom in web apps:** every generated web project — Vanilla WebView, Capacitor 9 and Tauri v2 — locks the screen scale so tapping a few times can no longer enlarge the page. The starter `index.html` uses `width=device-width, initial-scale=1, maximum-scale=1, minimum-scale=1, user-scalable=no, viewport-fit=cover`, the starter `styles.css` sets `touch-action: manipulation` and `-webkit-text-size-adjust: 100%`, the generated WKWebView bridges (WebView and Tauri) disable pinch zoom (`pinchGestureRecognizer`, `minimumZoomScale`/`maximumZoomScale = 1`, `bouncesZoom = false`) and inject a user script at document end that enforces the viewport meta, `touch-action: manipulation` and `preventDefault()` on `gesturestart`/`gesturechange`/`dblclick`, Capacitor gets `"zoomEnabled": false` in `capacitor.config.json`, and the framework prompts now ask for the same viewport/CSS rules on every screen the AI writes.
- **WebView project with no device plugins now builds:** an empty Native Device Plugins selection used to leave a bare statement inside the generated `switch action { … }` in `WebViewBridge.swift`, which does not compile once you press Build. The placeholder is gone, so a plain Vanilla WebView project compiles cleanly.
- **All four targets behave the same:** SwiftUI app, Vanilla WebView, Capacitor 9 and Tauri v2, in the GUI and in `--doctor <target>`. **1471 tests pass.** Version 1.6.1 (165).

### 🆕 Version 1.6.0 — Tauri plugin modules imported per project, Doctor chooser and floating install progress

- **Doctor asks what to check:** in Advanced mode, **Settings → Tools → Run Doctor** first opens a small sheet asking whether to check a **SwiftUI app** or one of the framework plugins (**Vanilla WebView**, **Capacitor 9**, **Tauri v2**). A focused run only reports the framework toolchain and plugin state for the type you pick (SwiftUI has neither) and names the target in the report header; **Check Everything** runs the full report. From a terminal: `--doctor swiftui`, `--doctor webview`, `--doctor capacitor`, `--doctor tauri` or `--doctor all`.
- **Tauri plugins ship as separate files and are imported only when you tick them:** each iOS-capable Tauri v2 plugin now lives in the app bundle as `App/Resources/TauriPlugins.bundle/<plugin>/manifest.json` + `register.rs` (crate, version, Cargo features, capability permissions, Info.plist keys, JS example, iOS support level), so the catalog is data instead of a Swift list and plugins that do not work on iOS are never offered. Creating or editing a Tauri project copies just the selected plugins into `src-tauri/src/plugins/<plugin>.rs` with a generated `plugins/mod.rs`, registers them through `plugins::<name>::register(builder)` in `src-tauri/src/lib.rs`, writes the crate's Cargo features (`sqlite` for SQL) and the mobile-only Cargo target section (barcode scanner), and unticking a plugin removes its module again. Nine new iOS plugins join Camera, Geolocation, Haptics, Filesystem, Notifications, Share and Biometrics: **Clipboard**, **Dialog**, **Persistent store**, **SQL database**, **HTTP client**, **Logging**, **Opener**, **Upload & download** and **Barcode scanner**. The catalog is readable from a terminal with `--tauri-plugins`. **1461 tests pass.** Version 1.6.0 (164).
- **Progress bar while a framework installs:** installing the private Node.js runtime for **Capacitor 9** or the private Rust toolchain for **Tauri v2** now shows a determinate progress bar with a percentage and the current step — downloading Node.js (real byte progress), verifying the checksum, extracting, installing the Rust toolchain and iOS targets, building `tauri-cli` from source (with the crate count). The bar **floats above every page** (a card at the bottom of the window), so it stays in view while you scroll or switch pages during the multi-minute install. It advances with the installer's own output and finishes at 100 %.
- **Tauri creation, Agent Terminal, capabilities and per-project model fixes:** a Tauri v2 project is now always created — a model that still answers with `www/` instead of `dist/` is remapped to `dist/` in the prompt, the file-block parser, validation and the project writer, so the "unsafe file path: www/index.html" error is gone. The **Agent Terminal** now runs inside the project the agent is working on (Create with AI, Edit with AI and Fix with AI) instead of the last trusted folder. **Web framework projects** take their native permissions only from the per-app device plugin checklist, so an unselected plugin no longer appears as a Camera capability. The **model you pick when creating a project is remembered for that project** and preselected when you continue it later in Edit with AI or Fix with AI. **Frameworks Settings…** is now in the app menu and in the Settings & Help menu, next to App Settings, AI Settings, Terminal Settings and Publish Settings.

### 🆕 Version 1.5.0 — Tauri v2 framework plugin with a private Rust toolchain

- **Tauri v2 joins the framework plugins:** **Settings → Frameworks** now offers **Tauri v2** alongside **Vanilla WebView** and **Capacitor 9**. Tauri builds a lightweight native iOS app from two halves — a `WKWebView` frontend in `dist/` (plain HTML/CSS/JS, no bundler) and a **Rust core** in `src-tauri/` that Cargo compiles into a static library the app links. New Project writes the Rust core (`Cargo.toml`, `build.rs`, `tauri.conf.json`, the capability file and the Rust sources) next to the frontend and links it into the Xcode target.
- **The Rust toolchain stays private and uninstalls in one click:** the toolchain, Cargo, the iOS targets `aarch64-apple-ios` and `aarch64-apple-ios-sim` and `tauri-cli` install into `~/Library/Application Support/iOS Build Assistant/Frameworks/rust` with `RUSTUP_HOME` and `CARGO_HOME` scoped strictly to the app — `~/.rustup`, `~/.cargo`, Homebrew and `/usr/local` are never touched. **Remove private Rust & Tauri** in **Settings → Frameworks** deletes it all again and reports the freed size.
- **Transactional rollback:** the install is staged in a temporary folder and only moved into place once every step succeeded, so a failed or cancelled install leaves **zero partial files** behind.
- **Per-project native device plugins:** Camera, Geolocation, Haptics, Filesystem, Notifications, Share and Biometrics are selectable per app. Each checked plugin adds its Rust crate to `src-tauri/Cargo.toml`, its permissions to `src-tauri/capabilities/default.json` and its required `Info.plist` privacy keys to the project — automatically.
- **No lag when a framework is activated:** the requirement checks for Capacitor and Tauri now run off the main thread and are cached, so the window never stutters while the toolchain is probed. `--framework-check tauri` and `--prepare-framework` give the same diagnostics from a terminal.
- **The `llvm-tools` component is included:** Tauri device plugins that have a Swift side (Camera) need `llvm-objcopy` to export their Swift symbols on Xcode 27 — without it the plugin fails to link with an undefined `_init_plugin_…` symbol. The private toolchain therefore installs the `llvm-tools` component too, and the Doctor lists it as its own requirement.

## ✨ At a glance

| 🧰 Tool check | 🏗 Build | 🔐 Sign | 📤 Export | 📲 Install |
| :--- | :--- | :--- | :--- | :--- |
| Required vs optional tools, with inline install actions | Release / Debug, configurable minimum iOS version | Automatic team signing or manual `.mobileprovision` profiles | Development, Ad Hoc or App Store Connect `.ipa` | Simulator with `simctl`, paired devices with `devicectl` |

- **Framework plugins (1.3.0, Advanced):** **Settings → Frameworks** enables three opt-in web-bridge presets — **Vanilla WebView** (zero dependency `WKWebView` + `WKScriptMessageHandler` bridge), **Capacitor 9** (Swift Package Manager with per-app native device plugins: camera, geolocation, haptics, filesystem, preferences, share, local notifications) and **Tauri v2** (a `WKWebView` frontend in `dist/` plus a Rust core in `src-tauri/` compiled by Cargo and linked into the app, with per-app native device plugins: camera, geolocation, haptics, filesystem, notifications, share, biometrics). New Project gains a Framework picker and a Native Device Plugins checklist whose required `Info.plist` privacy keys sync automatically — for Tauri the Rust crate, the capability permissions and the privacy keys are synced too. The checklist is per project: tick Camera, Geolocation, Haptics, Filesystem, Preferences, Share or Local Notifications (Capacitor), Camera, Geolocation, Haptics, Filesystem, Notifications, Share or Biometrics (Tauri), or Haptics, Share, Device Info and Clipboard (WebView); web projects hide SwiftUI-only Capabilities/Swift Packages/unit-test options and the agent is told to use only the checked plugins. The web agent prompt overrides SwiftUI guidance (including web-specific correction retries), requirement checks run asynchronously so choosing Capacitor or Tauri never freezes the window, and deleting a project immediately refreshes Recent Projects. A requirement **Doctor** checks Node.js 24+, npm, Xcode 27+ and iOS 16+ before creation and at build time (and Rust, Cargo, the iOS targets and `tauri-cli` for Tauri), installing Node.js privately into `~/Library/Application Support/iOS Build Assistant/Frameworks/node` with a one-click **Remove private Node.js** button (no admin/Homebrew/system folders). The **Tauri v2** toolchain installs privately into `~/Library/Application Support/iOS Build Assistant/Frameworks/rust` with `RUSTUP_HOME` and `CARGO_HOME` scoped strictly to the app — nothing is written to `~/.rustup`, `~/.cargo`, Homebrew or `/usr/local` — and uninstalls with one click via **Remove private Rust & Tauri**. The install is transactional: it is staged in a temporary folder and only moved into place when every step succeeded, so a failed or cancelled install leaves zero partial files. A **floating progress bar** hovers above every page with the percentage and current step while the private Node.js runtime or Rust toolchain installs, and **Frameworks Settings…** is reachable from the app menu and the Build & Install Settings & Help menu. The provider/model chosen when creating a project is remembered per project and preselected when continuing it in Edit with AI or Fix with AI, and the Agent Terminal always runs in the project the agent is working on. Capacitor npm packages stay in each project's `node_modules`; Cargo crates stay in each project's `src-tauri/target`. Builds run `npm install` / optional build / `npx cap sync ios` (Capacitor) or `cargo build --release --target aarch64-apple-ios(-sim)` (Tauri) with visible output before Xcode; the AI writes `www/` or `dist/` HTML/CSS/JS and a thin Swift shell. See `--framework-check`, `--prepare-framework` and Help → Framework Plugins.
- **Easy & Advanced setup mode:** one app for beginners and experienced users. First launch asks **Easy — Beginner** or **Advanced — Experienced**; switch anytime in **Settings → App → Setup mode** or **Settings & Help → Setup Mode…**. Easy shows only App, AI, Publish and Backup settings tabs, safe New Project defaults and Simulator-first builds; Advanced exposes every tab/control plus a **Settings → Build** tab (clean, quiet output, parallel jobs, `.xcresult`). Projects, keys and saved settings are shared; nothing is deleted when switching. App identity (organization identifier), developer name/logo include toggle and a prominent mode badge live in the headers.
- **Backup & Sync across Macs:** **Settings → Backup & Sync** exports/imports a `.iosbasetup` snapshot of the complete local SQLite setup (settings, mode, identity, developer name/logo, AI profiles, Skills, MCP, external agents, project library and history) or saves/loads it through iCloud Drive. Tokens are optional and always passphrase-encrypted (AES-GCM + PBKDF2-HMAC-SHA256, 210,000 rounds); without a passphrase they are securely stripped (`secure_delete` + `VACUUM`). Import previews contents, keeps an automatic safety copy under `SetupBackups/`, then offers **Restart Now**.
- **Devices & Simulators:** open **Devices & Simulators…** from the Environment bar or Start Here hub to inspect available iOS Simulators and paired devices, boot or shut down simulators, erase a simulator after confirmation, uninstall an installed app to clear stale data or SpringBoard icon caches, open its App Data or capture a screenshot, and follow live unified console logs with optional process/bundle and text filters.
- **Fast Simulator Debug builds:** with Destination **Simulator** and Configuration **Debug**, tick **Fast Simulator Debug build (skip archive)** (on by default, saved in SQLite) to run `xcodebuild build` directly into a per-run `DerivedData` folder and install the built `.app` with `simctl` — no `.xcarchive` or IPA/export packaging. Turn it off when you need an archive for inspection; Release Simulator builds still archive normally.
- **Simulator quick actions after install:** the Build Log header and bottom bar offer **Screenshot**, **Edit with AI from Screenshot…**, **App Data**, **Reset App** (uninstall/reinstall/launch a clean sandbox for onboarding and permission tests), **Simulate Event…** and **Verify UI**. **Simulate Event…** sends a test push notification (`xcrun simctl push` with title, body, optional badge and merged custom top-level JSON; `.apns` file ≤ 4096 bytes) or opens a deep link / Universal Link (`xcrun simctl openurl`) with the URL pre-filled from detected `CFBundleURLSchemes` or Associated Domains.
- **Optional AI Verify UI in Simulator:** launches the installed app on the Simulator, captures a local screenshot for on-device Vision OCR (the screenshot is never uploaded), converts visible text/controls into a compact numbered snapshot (max 80 elements), checks recent crash logs and asks the selected AI provider/model or External Agent to judge the snapshot against the project's stored `<plan>` checklist (from Create/Edit with AI). A pass/fail report card with summary, issues, **Copy Report** and the compact snapshot appears in the Build Log and agent output; **Stop** cancels.
- **App Store ASO package and uploader:** `docs/app-store/` contains ready-to-paste App Store Connect copy for en-US and nl-NL (`ASO.md`, `metadata.json`), six 2880×1800 RGB macOS marketing screenshots, a 1024×1024 RGB app icon and `scripts/check_app_store_assets.py` to validate character limits, opaque RGB PNGs and dimensions. **Settings › Publish → App Store listing (ASO) upload** validates that package and pushes app name/subtitle, description/keywords/promotional text/What's New and `APP_DESKTOP` screenshots to the latest editable version of an existing App Store Connect app record using the saved API key; the same flow is available via `--check-app-store-listing <folder>` and `--upload-app-store-listing <folder>`.
- **Session memory across runs:** Settings → Automation → Session memory captures project conventions, tasks, build results and compiler fixes locally, optionally distills up to 5 higher-level lessons after each AI run with the same provider/model, and recalls the most relevant memories into the next prompt with a visible `Recalled N session memories` log line. The Memory Center supports semantic + keyword search, scope filters, pin/add/edit/delete, superseded history, JSON export/import and clear all; secrets are redacted and project lessons stay project-scoped.
- **Subagents & live steering:** workspace-tool runs expose a read-only `delegate_subagent` child agent and a **Steer the agent while it works** queue in Create/Edit/Fix with AI; follow-ups are injected at the next tool/model step without restarting.
- **Plan-only and editable plans:** optional Plan-only mode previews the plan and files without writing; the approval dialog lets you edit the plan before approving.
- **Tools tab (Settings → Tools):** Doctor diagnostics, portable preset bundles (commands + hooks + rules, built-in build/test-before-finishing preset), MCP prompts discovery importing `/mcp-…` commands, active instructions/context inspection, unused Swift dry-run/backup/undo cleanup, and project slash commands saved under `.iosbuildassistant/commands/*.md`.
- **Plain-language Help + PDF with drawn guides:** Start Here guide for non-programmers, Tools, Easy/Advanced, Backup & Sync and What's New Help topics, and **Save Complete Help as PDF…** exporting every Help topic into one A4 PDF with **18 hand-drawn Excalidraw-style visual guide pages**.
- **Configurable workspace tool budget:** Settings → Automation → Workspace tool rounds sets how many tool-call turns the coding agent may take (default 32, range 4–200, saved in SQLite as `agent.workspaceToolMaxRounds.v1`) before it must return a final answer; applies to native/text tool calling and Codex OAuth/CLI runs.
- **Safe build repair classification:** Fix with AI is offered for Swift compiler errors and genuine source/build failures — never for device-install/CoreDevice connection resets after a successful archive + export, Simulator install/launch problems, signing/provisioning failures or post-export handoffs. Those show an actionable next step instead of asking a model to change Swift files.
- **Verify with Terminal for nested app folders:** changed Swift paths relative to a nested app source folder (for example `StorySpark/App/...`) are resolved to the Xcode project folder automatically for `swiftc -parse` and the Simulator build check.
- **Secret redaction:** Agent Terminal transcripts, Live agent output, Build Logs and Copy/Export/Save Log scrub Authorization headers, PEM keys, common provider tokens, JWTs, URL credentials, key/value assignments and known stored token values before anything is shown or saved.
- **Verification settings + cache manager:** Settings → Terminal lets you switch the syntax and full xcodebuild stages on/off, set the build timeout (60–1200 s), and view/clear per-project `VerifyDerivedData` caches; build completion cards show run `DerivedData` size with **Clear Run DerivedData**.
- **Simulator event presets:** Simulate Event… saves push payloads and deep links per project in SQLite with Use/one-click Send/Delete plus recent-event history (success/failure + time).
- **Build history + UI baselines:** Build Log **History** lists recent builds per project with compare-with-previous duration/result deltas, Reuse Settings, Rerun Build and Output; Verify UI optionally stores a 64×64 layout baseline and flags >8% visual changes.
- **Interactive PTY + configurable AI repair attempts + local Foundation Models:** approval-gated interactive bash PTY in trusted folders; Verify repair turns configurable 1–3; optional keyless Apple Foundation Models (local) provider on macOS 26+ with Apple Intelligence.
- **Project library:** search name/bundle/tags, tag filter chips, pin, archive, sort Last Opened/Updated/Name, last-opened tracking, quick stats and Duplicate from SQLite.
- **Per-project MCP & Skills:** override each globally configured MCP server and Agent Skill per project from New Project and Edit with AI — enable, disable or follow global; choices persist in SQLite and travel with drafts/duplicates.
- **New Project…** creates a SwiftUI scaffold — `App/`, `Models/`, `Views/`, `Components/`, `Store/`, `Resources/` — and an `.xcodeproj` in a full-window page over Build & Install, then loads it for building. New Project, App Settings, AI Settings, Help and About all open in the one main window, so Command-Tab always shows a single iOS Build Assistant window.
- **Delete project with folder choice:** deleting a project from the project library asks whether to also delete its working folder on disk — **Remove from Database Only** keeps files, **Delete Project and Folder** removes both. Protected locations (home, Desktop, Documents, Downloads, system folders) and folders containing another stored project are kept for safety.
- **AI builder (BYOK) with explicit per-prompt provider/model choice:** add an app idea and a coding agent writes a multi-file SwiftUI app using the provider and model you choose for that prompt. In **AI Settings** fill in any of the 92 providers and models, save your API key, and press **Save** to add each provider/model combination to your saved choices. The New Project prompt and Build & Install's **Fix with AI** each show a **Provider & model for this prompt** picker; the prompt is sent to exactly that provider and model. There is no automatic routing, failover, FreeLLMAPI catalog, Fast Helper or paid-approval flow. Free-tier models are marked FREE and can be selected with the Free only filter if you want them. The workflow is plan-then-build: the model returns a short `<plan>` checklist, then the files; files are validated and checked with `swiftc -parse`, and errors are sent back to the same model for one correction turn. Tokens live in a protected owner-only file; model lists come live from the provider and are cached owner-only for instant AI Settings opening.
- **MCP servers (Context7 and DeepWiki built in):** the **MCP** tab in Settings includes two built-in servers, each with an enable/disable switch (both start off, opt-in): **Context7** (`https://mcp.context7.com/mcp`, optional API key) and **DeepWiki** (`https://mcp.deepwiki.com/mcp`, free and keyless). DeepWiki asks `ask_wiki_question` (falling back to `read_wiki_contents`/`read_wiki_structure`) about a GitHub repository mentioned in your prompt as `owner/repo` or a github.com URL. You can also add more remote Streamable HTTP MCP servers with their own optional tokens. Enabled servers are queried automatically during Create with AI and added to the agent prompt as reference context; mention `@mcp:deepwiki` or `@mcp:context7` to use one server for a single run.
- **Agent Skills (SQLite from 0.35.2):** a **Skills** tab in Settings manages reusable skills stored in the `skills` table of `settings.sqlite3` (name, description, Markdown instructions, enabled, built-in). YAML frontmatter `SKILL.md` files are still accepted for importing/editing. Create, edit, import and delete skills; toggle them on or mention one with `/skill-id` or `@skill-id` in the app prompt. Enabled skills are injected into the coding agent's system prompt and logged in Agent output. Ten built-in skills ship: core **iPhone Duo & Adaptive Layout** (enabled, protected, never deletable, restored when missing), **Accessibility & VoiceOver** (enabled), **SwiftData Persistence** (opt-in), protected **iPad Layout** (enabled, never deletable, restored when missing), protected **Swift & SwiftUI Architecture** (enabled, never deletable, restored when missing) and protected **iOS Localization** (enabled, never deletable, restored when missing), plus the deletable DeepSeek pack **DeepSeek Mode** (`/ds-mode`), **DeepSeek Engineering Principles** (`/ds-principles`), **DeepSeek Design Direction** (`/ds-design`, all enabled) and **DeepSeek Unslop** (`/ds-unslop`, opt-in), which apply only when a DeepSeek model is selected. Reinstall Built-ins in the Skills tab restores deleted built-ins. MCP servers can also be chosen per run with `@mcp:server-id` (or `/mcp:server-id`); a **Mention…** menu in the AI builder inserts both kinds of mentions and the prompt panel shows the active ones.
- **iPhone Duo ready generated apps:** every generated app is instructed to use adaptive SwiftUI layouts for Apple's foldable iPhone Duo and all iPhone/iPad sizes — no hard-coded screen dimensions, size-class/geometry-driven compact and multi-column layouts, preserved state across folding/unfolding/resizing/rotation, safe-area and hinge-safe controls, and adaptive navigation. The core rules are always in the system prompt; the **iPhone Duo & Adaptive Layout** skill adds the detailed checklist.
- **AI iOS 26 app icon generator with preview & approval:** New Project has an **App icon description** field and **Generate app icon with free image generator** toggle. Press **Preview icon** to generate a 1024×1024 opaque sRGB PNG with the free, keyless Pollinations image service and inspect it with the iOS squircle mask on dark and light backgrounds. If Pollinations is unavailable, fails or is rate-limited, the app automatically falls back to the free anonymous **AI Horde** image service — still no account, no provider key and no AI tokens; Agent output names the service used. Nothing is saved until you explicitly choose **Use icon**; choose **Regenerate** for a new variation or **Keep current** to skip the custom icon. **When no icon is selected, generated or supplied (Keep current, generator off, or an invalid icon file), the app bundles and writes the standard app icon `App/Resources/DefaultAppIcon.png` (dark-slate iOS device with terminal prompt, same artwork as `Tools/icon-master-1024.png`) as `AppIcon-1024.png` with `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`** — so every created project still gets a proper iOS 26 icon. The clean asset catalog fallback is kept only if that bundled resource is missing.
- **Saved app icons for later use:** choosing **Use icon** also saves the accepted icon (PNG + app name, description, variation, date) under `~/Library/Application Support/iOS Build Assistant/SavedIcons/<id>/`. Press **Saved icons** in the App icon preview header to browse, apply, or delete saved icons without regenerating them. Once an icon is accepted it stays selected when the app name, icon description, or any other setting changes; press **Preview icon** or **Regenerate** only when you want a fresh icon.
- **Continuous autosave of New Project work:** the New Project page autosaves to `~/Library/Application Support/iOS Build Assistant/Autosave.iosproject` about a second after every change (header shows the autosave time). It restores fields, destination, debug devices, AI prompt, icon description, generated icon preview/decision, used Agent Skills (full skill snapshots), enabled MCP servers and MCP master switch, the AI provider/model selection and the Developer identity snapshot (name + logo PNG; never API tokens) when you reopen New Project or relaunch the app. The autosave clears after a project is created successfully; named `.iosproject` Save/Load files remain available.
- **Swift Package Manager (SPM):** New Project includes a collapsible **Swift Packages (SPM)** panel with curated presets (swift-markdown, Lottie, Kingfisher, Alamofire, KeychainAccess, SQLite.swift) and custom HTTPS GitHub packages with a semantic version and product name. Packages are validated, written into `project.yml` (`packages:` + target `dependencies:`) before XcodeGen and passed to the AI builder; the agent can also request validated packages with `===PACKAGE: url | version | product===` declarations. Selected packages persist in SQLite and `.iosproject` drafts. When Lottie is selected, **Upload Lottie File…** accepts `.json`/`.lottie` animations, bundles them in `Resources/Lottie`, and instructs the AI to display them with the Lottie SwiftUI API; in Edit with AI updated Lottie files are copied straight into the project folder and the prompt points the agent at the latest file.
- **Configurable initial version:** New Project has an **Initial version** field (default `0.1.0`, with `0.1.0` / `0.5.0` / `1.0.0` presets). It validates `MAJOR.MINOR` or `MAJOR.MINOR.PATCH`, writes `MARKETING_VERSION` in `project.yml` and keeps `CURRENT_PROJECT_VERSION: 1`; CLI create hooks accept an optional `--version` while staying backward compatible.
- **Save / Load project drafts (`.iosproject`):** **Save** in the New Project header writes the whole draft — app name, organization, minimum iOS, initial version, device support, destination, AI prompt, icon description, icon generator setting, any generated icon preview with its Use icon / Keep current decision, used Agent Skills snapshots, enabled MCP servers, the MCP master switch, the AI provider/model selection (never API tokens) and Developer identity (name + logo PNG snapshot) — to a versioned JSON `.iosproject` file. **Load** restores every field, the embedded preview, used skills, MCP servers, AI provider/model selection and Developer identity (writing the logo back to Application Support) so you can resume the project later. Files from a newer format version or with invalid values are rejected with a clear message.
- **Icon-preview persistence and safe fallback:** accepted icons are saved for later use and are never cleared just because another field changed; changing the app name, icon description or other settings keeps the accepted icon selected, and **Saved icons** lets you reuse a previous icon in later drafts without regenerating it.
- **Appearance:** System, Light or Dark from App Settings, applied immediately to every page and remembered.
- **Developer identity:** App Settings has a compact **Developer** name field and **Developer logo** picker (PNG/JPG) with preview, Replace and Remove. Both persist across launches in the SQLite settings database (logo PNG BLOB only; no PNG file mirror) — never in generated project files or logs. Both are included in named `.iosproject` drafts and the New Project auto-save.
- **Step-by-step Build setup:** Build & Install opens with a calm **progress wizard**: Environment status at the top, then Project → Build → Signing & export (skipped for Simulator) → Output, install and build. One large card asks only the current step, Back/Continue moves through the flow, the last card shows your choices and the Build button, and the Build Log takes over after starting with a **Change setup** button.
- **Step-by-step New Project & Adapt wizards:** the New Project page now opens as a calm step wizard with a progress bar, Back / Continue and a final review card, matching Build & Install. **Create New:** 1 App (name, organization, bundle ID, optional free icon generator) → 2 AI (idea prompt, skills, MCP, provider/model) → 3 Target (device support, iOS target, initial version, folder) → 4 Review & create (summary + Create Project / Create with AI). **Adapt Existing:** 1 Project → 2 Change → 3 Icon → 4 Review & apply (summary + Apply Changes). The live project preview stays alongside each screen.
- **Edit with AI — iterative project edits (in place):** Build & Install has an **Edit with AI…** button in the header and next to the loaded project in the wizard. It opens the single-window Edit with AI overlay (⌘W / Cancel closes back to Build & Install). New Project also has a **Create New / Edit with AI** switch. Load an existing `.iosproject`, `.xcodeproj` or `.xcworkspace`, then ask for a change — for example “Add a Leaderboard screen with local high scores” — and the agent receives the existing Swift sources with instructions to keep the original concept, screens and features. It returns only new or changed complete files; every path is validated, `swiftc -parse` runs before writing, overwritten originals are snapshotted under `~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/`, XcodeGen refreshes the project and a failed refresh rolls everything back. **Revert Last AI Edit** restores overwritten files, removes newly created files, refreshes the Xcode project and marks the backup reverted. You can also generate and accept a replacement icon and press **Apply Changes** without a prompt to change only the icon; the Builder reloads schemes after an edit. Use **Open in Build & Install** afterwards. Re-enter Edit with AI with another prompt to refine the app iteratively.
- **Agent Terminal visibility, native Codex tools and backup integration (Phase 4):** new **Agent Terminal** transcript panel beside Live agent output in Create/Edit/Fix with AI showing folder-trust waits, command approval waits, each command with output/exit code/duration, background sessions with a **Stop** button, and backup notices; Codex OAuth now uses native Responses API function tool calls (`tools` + `function_call`/`function_call_output` SSE parsing) with automatic fallback to the text `<tool_call>` protocol when tools are unsupported; terminal non-read-only commands snapshot the workspace to a temp staging area before running and merge overwritten/deleted originals + created files into the **same** `ProjectEditBackup` manifest as workspace tools (so Revert Last AI Edit / Revert AI Fix also undoes terminal changes, with no empty backups and `.git`/build/DerivedData/node_modules skipped); terminal prompt now guides `swiftc -parse` verification of changed Swift files before finishing. Tests cover transcript events, folder-trust/command-denial events, shared terminal/workspace backup + revert, native Codex request body and SSE function-call parsing.
- **Optional persistent Agent Terminal (Phase 3):** new **Settings → Terminal** tab with an off-by-default **Enable agent terminal (Phase 3)** switch, explicit **Trusted folders** (choose/trust/remove; persisted in SQLite), and **Clear Always-Allowed Commands**. When enabled and the folder is trusted, the built-in agent (API providers plus Codex CLI/OAuth) gets an a0lite-style persistent bash `terminal` tool: foreground commands share one session (`cd`/env persist), `background: true` starts a detached background process group controlled by `terminal_control` (`list` / `output` / `stop`), timeout defaults to 30s (max 300s) and kills the shell process group before a clean restart, and output is capped at 20,000 characters. Safe read-only single commands (`pwd`, `ls`, `cat`, `head`, `tail`, `wc`, `grep`, `rg`, `git status/diff/log/show`, `swift --version`, `xcodebuild -version`, etc.) run automatically after trust; any shell operator/pipe/redirection or mutating command requires approval with **Allow Once / Always Allow This Command in This Folder / Deny**. The shell gets a clean sanitized environment (no app tokens), the first command in an untrusted project folder asks **Trust This Folder** — choosing it saves `.iosbuildassistant/terminal-approvals.json` in that project so the project is not asked again, while a new project needs its own approval — and closing the run/Stop kills the shell and all background process groups. External Agents use their own tools; off keeps behavior unchanged. Settings → Terminal also has **Test Terminal** (runs safe `pwd`/`ls` through the same bash engine in the first trusted folder and shows output in the page). Launch hook: `--show-terminal-settings`.
- **Opt-in MCP agent tools (Phase 2):** each MCP server card has an **Allow agent to call <server> tools** switch (default off, context-only). When enabled, the built-in agent can call that server's read-only tools (list/read/search/status/docs) automatically and mutating/shell-like tools (write/edit/delete/move/run/command/commit/etc.) only after approval: **Allow Once / Always Allow This Server in This Project / Deny**. Tools are namespaced `mcp_<server>_<tool>`, logged in Live agent output with server/tool/arguments/duration/result, and `Always Allow` persists per project in SQLite. Local stdio servers still start on demand during the run and close immediately at the end or on Stop; failures are logged and skipped. Works in Create, Edit and Fix with AI for API providers and Codex CLI/OAuth; External Agents use their own tools. Default behavior with the switch off is unchanged.
- **Agent workspace tools (Phase 1):** Edit with AI and Fix with AI with built-in OpenAI-compatible, Anthropic or Gemini providers now get approval-gated workspace tools confined to the project folder: read-only `list_directory`, `read_file` and `search_files`; approval-required `create_folder`, `write_file`, `move_path` and `delete_path` with **Allow Once / Always Allow in This Project / Deny**. Paths are canonicalized to block `..`, outside absolute paths and symlink escapes, and `.git`, `.ssh`, Keychain data, `settings.sqlite3` and `.env` are blocked. Every call is logged in Live agent output; changes are snapshotted through `ProjectBackupStore` so Revert Last AI Edit / Revert Last AI Fix restores overwritten, moved and deleted files and removes created files. Native tool calling is implemented for OpenAI-compatible, Anthropic and Gemini formats with a text `<tool_call>` fallback when a provider rejects tools; External Agents use their own tools; Codex CLI and Codex OAuth use the text `<tool_call>` protocol and execute the same approval-gated workspace tools inside the app. Create with AI is unchanged.
- **Readable Help with screenshots:** Help keeps the sidebar titles compact while topic body text is larger (14.5 pt, extra line spacing) and includes illustrative screenshots under Quick start, New project, AI Settings, App icon generator, MCP, Skills and Signing. Topics were reviewed against the current app: Edit with AI terminology, Fix with AI guidance, deduplicated Signing, accurate Privacy wording and icon repair notes.
- **Clear Build call to action:** on the final Build & Install review step a prominent “Ready to build” banner appears with a large pulsing hammer icon and **Build Now** button; the footer **Build** button is larger with a hammer icon, bold label, accent glow and default Return shortcut when the project and options are ready (for example right after Create with AI).
- **App icon repair for existing projects:** generated projects from older versions could have `ASSETCATALOG_COMPILER_APPICON_NAME: ""` in `project.yml` (and sometimes no `AppIcon.appiconset`), so the generated or standard icon was written but never shipped. Loading a project in Build & Install, or applying an Edit with AI, now repairs this automatically: `ProjectCreator.repairAppIconSetup` writes the bundled `DefaultAppIcon.png` into the catalog's `AppIcon.appiconset` when missing/invalid and `enableAppIconSetting` restores `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`; XcodeGen then refreshes the project. Valid custom/generated icons are untouched. Verified on repaired copies of existing projects (compiled app Info.plist now has `CFBundleIconName = AppIcon`). Headless check: `--repair-app-icon <folder>`; `Tests/new_project.py` covers it.

- **NVIDIA NIM non-chat models filtered:** NVIDIA's `/models` catalog lists non-chat models such as decision/embedding/safety entries; model listing drops entries whose model ID is not callable through `/chat/completions`.
- **Stop long-running AI requests:** a red **Stop** button appears in the New Project footer (replacing disabled Cancel while busy), in the **Live agent output** header, and beside **Fixing with AI…** in Build & Install. Pressing it cancels the in-flight request immediately (CancellationError) and shows “Stopped by user.”; no partial AI files are applied and no other model is tried. Action buttons return after stopping.
- **Built-in reference app inspector:** `App/BinaryInspector.swift` provides deterministic, read-only analysis of `.ipa`, `.app`, `.framework` or Mach-O inputs using Foundation.Process (unzip IPA to a temporary folder with guaranteed cleanup, Info.plist parsing, FairPlay `LC_ENCRYPTION_INFO_64`/`cryptid` check, `otool -L`, `nm -gU | xcrun swift-demangle`, `strings -n 6` filtered for URLs/API paths/JSON keys/views/error messages; non-Mach-O inputs are rejected with a clear unsupported-input error). `BinaryInspectionReport.formattedContext(maxCharacters: 7000)` produces a compact `=== REFERENCE BINARY ANALYSIS ===` Markdown block; the New Project AI step gains **Inspect Reference App (.app / .ipa)…** with status (app name + bundle ID), Clear button and live Agent output logs. `CodingAgent.generate/referenceAnalysisContext` injects the block with clean-room instructions (“functional reference only … @Observable, NavigationStack, iPhone Duo adaptive layout; do not copy protected assets or literal code”). Tests cover strict context budgeting, real `.app` Info.plist/linked frameworks/FairPlay cryptid 0, cryptid 1 parsing, reference prompt injection and logs.
- **Help: Where to get API tokens:** a separate Help sidebar page lists every provider’s name with a clickable link to its API-key/token page (OpenAI, Anthropic, Gemini, OpenRouter, xAI, Groq, NVIDIA NIM, Mistral, DeepSeek, Together, Cerebras, SambaNova, Fireworks, Nebius, Moonshot, Qwen/DashScope, Zhipu/Z.ai, Cloudflare Workers AI with `{account_id}` guidance, Cohere, Hugging Face, SiliconFlow, Custom) plus token-safety notes about the owner-only `ai-tokens.json` file and revoking leaked keys.
- **Free-tier-capable providers:** Zhipu AI (Z.ai), Cloudflare Workers AI, Cohere, Hugging Face Inference and SiliconFlow use OpenAI-compatible `/chat/completions` + live `GET /models` with Bearer auth. Zhipu AI marks Flash/free models, SiliconFlow marks $0/free models, and NVIDIA NIM’s free developer catalog marks its models FREE in the picker; the provider picker and validation explain `{account_id}` for Cloudflare.
- **Structured request timeouts:** `AgentClient` configures 180 s request / 300 s resource timeouts for chat completions, while model listing and Test Token use 25 s / 30 s. A timeout or error from the selected provider/model is shown directly; there is no automatic failover to another model.
- **NVIDIA NIM timeout fix:** NVIDIA's edge proxy drops non-streaming chat completion requests after its idle timeout while free/reasoning models are still thinking (no bytes flow before the final answer), which surfaced as “The request timed out / Could not reach the provider” for every NVIDIA free model. `AgentClient.completeOpenAI` now sends `"stream": true` with `Accept: text/event-stream` for `NVIDIA NIM` and aggregates SSE `choices[].delta.content` chunks (`parseOpenAIStream`) instead of waiting for a single JSON response; non-NVIDIA providers keep the existing non-streaming path. The default session timeout was raised to 180 s per request and 600 s per resource for long multi-file generations. Tests verify NVIDIA requests send `stream: true` and parse SSE deltas, while DeepSeek/OpenAI-style providers still use normal JSON.
- **Automatic task-sized version bumps:** each applied Edit with AI task updates the project version: small/localized edits, icon replacements and Fix with AI repairs bump **MINOR** (e.g. 0.1.0 → 0.2.0); complex/multi-file or new-screen edits bump **MAJOR** (e.g. 0.2.0 → 1.0.0, resetting minor and patch). `ProjectVersionResolver.bump` computes the version; `ProjectAdapter.apply` writes it to `project.yml` (or `project.pbxproj` when there is no `project.yml`) before XcodeGen regenerates, so the preview and generated app use the new version; the `.iosproject` stores it (`versionBumpedForTasks`) and the change is backed up/revertible. Existing projects at the initial 0.1.0 with recorded adaptations are migrated once on open by replaying each task (minor for small edits, major for complex ones); tested with unit tests plus a real XcodeGen project fixture (0.1.0 → 0.2.0 migration, then major task → 1.0.0).
- **Editing keeps the current app version:** `ProjectAdapter.load` now reads `MARKETING_VERSION` from both `project.yml` and the generated `.xcodeproj/project.pbxproj`, choosing the newest valid version (for example 0.1.1 rather than a stale 0.1.0). When an existing `.iosproject` draft is loaded for Edit with AI, the live project version overrides the draft version, and `ProjectCreator.syncMarketingVersion` writes that current version back to `project.yml` before XcodeGen regenerates the project so the version is never downgraded.
- **Clean Project for a completely fresh start:** **Clean Project…** in the New Project header (with confirmation) resets all New Project fields, prompt, icon preview/selection and Agent output, clears `Autosave.iosproject`, and removes the saved app-icon library (`SavedIcons/`) and AI edit/fix backups (`Backups/`). App Settings (appearance, fonts, build behavior, developer identity), AI Settings/tokens, MCP/Skills and router/helper configuration are kept. The same action is available as **Clean Project Data…** in App Settings › Reset. Implemented in `App/ProjectDataCleaner.swift`.
- **Developer identity persistence & About-screen checkbox:** the Developer name (SQLite settings database) and logo (database BLOB only; legacy PNG imported and removed) persist across restarts until explicitly changed/removed in App Settings; restoring a draft/autosave with empty developer fields no longer erases them (`DeveloperIdentityStore.restoreFromDraft`). When an identity is saved, New Project shows a **Use developer identity in an About screen** checkbox; checked it automatically appends “Create an About screen with this identity and logo.” to the AI prompt (and works even with an empty app idea), persisted in the project draft/autosave. Tests cover empty-draft preservation and draft checkbox persistence.
- **Build destinations:** the Build & Install Destination picker offers **iPhone & iPhone Duo**, **iPad**, **iPhone & iPad** and **Simulator**; the first three use the generic iOS device destination (iPhone covers iPhone Duo; iPhone & iPad lists paired devices of both families for install) and Simulator skips signing. New Project device support uses the same labels.
- **Fix with AI when a build fails:** `xcodebuild` logs are parsed for Swift compiler `error:` diagnostics (file, line, optional column, message), filtered strictly to `.swift` files inside the loaded project (traversal and outside paths rejected, duplicates deduplicated) and shown in the Build Log. The Fix with AI button sends the diagnostics plus the project’s Swift sources to the provider/model picked in the prompt picker; Agent Skills, MCP mentions and agent memory are reused. Returned complete files (`===FILE: paths===`) are path-validated and checked with `swiftc -parse` before anything is written; overwritten files go to `Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/` for Revert AI Fix. If the fix fails again, new compiler errors are parsed and shown; nothing is applied unless all files parse cleanly.

- **Update check:** on launch the app quietly checks GitHub’s latest public release and shows an **Update x.y.z** button in the Build & Install header when a newer version exists; clicking it opens the release DMG download. **iOS Build Assistant › Check for Updates…** shows the same check interactively (Download Update / You’re up to date / offline error). No tokens or personal data are sent. **Updating never deletes your keys:** replacing the app in Applications touches only the app bundle — `~/Library/Application Support/iOS Build Assistant/` stays intact, including the protected owner-only `ai-tokens.json` (provider and MCP keys), skills, autosave, saved icons and developer logo.

**Testing the update function while you already run the latest version:** simulate an older version with a debug default (or the `IOS_BUILD_ASSISTANT_SIMULATE_VERSION` environment variable), relaunch the app, and the header / Check for Updates… offer the current release:

```bash
defaults write io.jphsystems.IOSBuildAssistant debug.simulateVersion -string "0.17.0"
open -na "/Applications/iOS Build Assistant.app"
# The header shows Update 0.18.1 and Check for Updates… offers Download Update.
defaults delete io.jphsystems.IOSBuildAssistant debug.simulateVersion
```
- **Build starts with Build:** the last wizard step’s primary button is **Build** (no “Review Build…” label). When **Confirm before starting a build** is on, a short **Start the build?** summary alert confirms first; when off, Build starts immediately.
- **Font size &amp; app preferences:** App Settings keeps **Build behavior** visible and folds **Font size** (Small, Default, Large, Extra Large), **Build log &amp; Agent output** font size and **Reset App Settings** into a collapsible **Text, display & reset** section — all applied immediately and remembered.
- **Signing from Xcode settings:** Team IDs are read from Xcode’s saved Accounts teams and installed provisioning profiles when available, and Manual signing lists installed Xcode profiles — so signing can be configured without opening Xcode.
- **One-click HelloWorld example:** **HelloWorld example** fills the app name `HelloWorld`, a short Hello World prompt, the app icon description and turns on the free icon generator — a standard low-token demo ready for the AI builder.
- **Live agent output console:** while the agent works, a dark terminal-style **Live agent output** console appears with a pulsing LIVE badge, running mm:ss timer, event count, numbered color-coded lines and a blinking cursor showing the current activity. It streams provider/model, endpoint, request, MCP activity, the agent’s `<plan>` checklist, response size/time, Swift syntax check, validation, file list, writes and XcodeGen, and auto-scrolls; when idle it collapses to a compact last-line status and can be cleared.
- **Compiler + AI in About:** the About page states that the app is both a compiler workbench and an AI app builder, with the futuristic robot-and-Xcode artwork (`App/Resources/AboutHero.png`) fitted under the credits text.
- Opens `.xcodeproj` or `.xcworkspace`, or loads an `.iosproject` project file — creating the scaffold and Xcode project (or regenerating only a missing `.xcodeproj` from `project.yml`) when no Xcode project exists — or scans a folder for projects and `.iosproject` files.
- Lists shared schemes with `xcodebuild -list -json`.
- Supports **iPhone**, **iPad** and **Simulator** destinations.
- Shows every command and line of tool output in a live build log; **Save Log…** writes it to disk.
- Keeps each run in a timestamped output folder with the archive, IPA and generated `ExportOptions.plist`.
- No account, no telemetry, no background service.

---

## 📸 Screenshots

<p align="center">
  <img src="docs/screenshots/main.png" alt="iOS Build Assistant Start Here hub with Create a New iOS App with AI, Open an Existing Project, Pull from GitHub and Devices &amp; Simulators cards" width="900">
</p>

<p align="center"><sub><b>One window, one simple flow.</b> Build & Install asks one thing at a time — Project → Build → Signing → Review — with a progress indicator and a summary before building. <b>App Settings…</b>, <b>AI Settings…</b> and everything else open in place.</sub></p>

### 🆕 New iOS Project

<p align="center">
  <img src="docs/screenshots/new-project.png" alt="New iOS Project page at 1400pt wide: App name field, bundle ID, organization identifier, Generate app icon with the image generator, Upload icon, app icon preview on dark and light backgrounds, Files to create tree, and Start / Create New / Edit with AI / Auto-saved / Save / Load / Clean Project / SwiftUI starter header buttons" width="860">
</p>

<p align="center"><sub><b>Create a project without Xcode.</b> Press <b>HelloWorld example</b> to fill the app name, a short HelloWorld prompt, the icon description and the free icon generator, or type your own. Set the initial version, preview and accept the app icon, and check the preview, bundle ID and scaffold folders before a single file is written. Work autosaves continuously (header shows the save time) and restores when you return or relaunch; <b>Save</b>/<b>Load</b> add named <code>.iosproject</code> files.</sub></p>

<p align="center">
  <img src="docs/screenshots/adapt-project.png" alt="Edit with AI page (step 2 Change) for the Notes project: AI change request prompt, Review plan before writing files, reference screenshot panel, unit tests toggle, provider and model picker, and the Project preview with the app icon, bundle ID, iOS 18+, iPhone, version 0.1.0 and Swift source files" width="900">
</p>

<p align="center"><sub><b>Adapt an existing app without starting over.</b> Switch to <b>Adapt Existing</b> (or press <b>Adapt with AI…</b> in Build &amp; Install), open the project, and describe what to add — for example a Leaderboard — or generate a replacement icon. Only new or changed Swift files are returned; originals are backed up and XcodeGen refreshes the project. <b>Apply Changes</b> writes the update, then <b>Open in Build &amp; Install</b> builds it.</sub></p>

<p align="center">
  <img src="docs/screenshots/saved-icons.png" alt="Saved app icons sheet showing a saved HelloWorld icon card with app name, description, save date and Use and delete buttons" width="760">
</p>

<p align="center"><sub><b>Accepted icons are saved for later use.</b> Choosing <b>Use icon</b> stores the icon under <code>Application Support/iOS Build Assistant/SavedIcons</code>; changing the app name, description or other settings no longer clears it, and <b>Saved icons</b> lets you reuse or delete any saved icon without generating a new one.</sub></p>

<p align="center">
  <img src="docs/screenshots/agent-working.png" alt="New iOS Project page while the AI agent is working, with an animated AI agent badge, running timer, live Agent output log and spinner" width="860">
</p>

<p align="center"><sub><b>Follow the agent while it works.</b> The sparkle icon animates, the badge shows <b>AI agent working</b>, and the <b>Agent output</b> panel logs each step with timestamps: provider/model, endpoint, prompt size, response bytes and time, validation, file list, writes and XcodeGen.</sub></p>

### 📱 Devices & Simulators

<p align="center">
  <img src="docs/screenshots/devices-simulators.png" alt="Devices & Simulators window with simulator and paired-device list, Installed Apps card and Live Log Stream console" width="900">
</p>

<p align="center"><sub><b>One calm place for simulators and paired devices.</b> Boot, shut down or erase a Simulator, uninstall an app to clear stale state or SpringBoard icon caches, open its App Data or screenshot, and follow live unified console logs without opening Xcode or Terminal. The new Help topic explains every workflow.</sub></p>

### 🧪 Example: HelloWorld

<p align="center">
  <img src="docs/screenshots/hello-world-icon.png" alt="HelloWorld app icon generated by the free iOS 26 icon generator: glossy sky-blue orb with a bright highlight, 1024×1024 opaque PNG, no watermark" width="140">
  <img src="docs/screenshots/hello-world.png" alt="HelloWorld app running in the iPhone simulator with a purple-blue-pink gradient, waving hand badge, Hello, World! heading, language greeting and Another greeting button" width="280">
  <img src="docs/screenshots/hello-world-home.png" alt="iPhone simulator home screen showing the installed HelloWorld icon without any watermark" width="330">
</p>

<p align="center"><sub><b>HelloWorld built from the New Project page</b> with the free icon generator and Create with AI, then archived, installed and launched on an iPhone simulator and a real iPhone. Left: the generated 1024×1024 opaque AppIcon. Middle: the running app. Right: the installed icon on the simulator home screen, with no watermark. The design varies with the chosen model and image seed.</sub></p>

**Example prompts used for this HelloWorld demo**

- **App idea (AI builder):** `A cheerful Hello World app with a colorful gradient, a waving hand symbol and a friendly greeting that cycles through languages.`
- **App icon description (free image generator):** `A joyful glossy sky-blue sun with a friendly waving hand and tiny sparkles, soft gradient, bold centered symbol`
- **New Project settings:** App name `HelloWorld`, Organization identifier `com.example`, Minimum iOS `18.0`, Device support `iPhone + iPad`, **Generate app icon with free image generator** on.

The demo app uses five SwiftUI files — `App/ContentView.swift`, `Models/Greeting.swift`, `Store/GreetingStore.swift`, `Components/SparkleBadge.swift` and `Views/HelloView.swift` — with a greeting that cycles through six languages. The free generator wrote `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` and `project.yml` set `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`.

### ⚙️ App Settings &amp; AI Settings (BYOK)

<p align="center">
  <img src="docs/screenshots/app-settings.png" alt="App Settings page in the single main window showing Appearance, Developer identity with developer name and logo preview, Build behavior toggles and a collapsed Text, display and reset section" width="520">
</p>

<p align="center"><sub><b>App Settings.</b> Appearance, Developer identity (name and logo), Build behavior, and a collapsible Text, display &amp; reset section. Changes apply immediately and stay out of the way.</sub></p>

<p align="center">
  <img src="docs/screenshots/settings.png" alt="AI Settings page in dark mode showing the AI provider and model card with API key link, cached models list and saved provider/model choices" width="388">
  <img src="docs/screenshots/settings-light.png" alt="AI Settings page in light mode showing the AI provider and model card and saved provider/model choices" width="388">
</p>

<p align="center"><sub><b>AI Settings: explicit provider/model editor, cached model list with FREE/PAID badges and saved per-prompt choices.</b> Choose any provider, enter or pick a model, save its API key and press Save to add the choice to your saved list; the per-prompt picker then lets you pick exactly which provider and model each prompt uses.</sub></p>
<p align="center">
  <img src="docs/screenshots/mcp.png" alt="MCP Servers settings tab showing the built-in Context7, DeepWiki, GitHub and Sequential Thinking servers with enable switches, masked token fields and Test buttons, Add server panel and how MCP is used" width="760">
</p>

<p align="center"><sub><b>MCP servers.</b> The MCP tab includes built-in Context7 (optional API key stored in the SQLite tokens table) and keyless DeepWiki (GitHub repository wiki Q&amp;A), each independently enabled or disabled, plus user-added remote Streamable HTTP servers with their own tokens. Enabled servers supply current docs to Create with AI.</sub></p>

<p align="center">
  <img src="docs/screenshots/skills.png" alt="Agent Skills settings tab showing the Reinstall Built-ins button, 6 of 8 enabled, DeepSeek Design Direction, DeepSeek Mode, DeepSeek Engineering Principles and DeepSeek Unslop with Built-in and DeepSeek only badges and Delete buttons, plus New Skill, Import and Edit actions" width="760">
</p>

<p align="center"><sub><b>Agent Skills.</b> The Skills tab manages reusable <code>SKILL.md</code> files (YAML frontmatter + Markdown instructions) stored in the <code>skills</code> table of <code>settings.sqlite3</code>. Built-in starters cover iPhone Duo &amp; Adaptive Layout, Accessibility &amp; VoiceOver and opt-in SwiftData Persistence; create, edit, import, toggle or delete skills, or invoke one with <code>/skill-id</code> in the app prompt. Agent output logs the active skills.</sub></p>

### 🔐 Signing from Xcode settings

<p align="center">
  <img src="docs/screenshots/signing.png" alt="Signing & export panel with Team ID auto-filled from Xcode Settings, an Xcode team menu and the count of installed profiles" width="700">
</p>

<p align="center"><sub><b>Team and profiles read from Xcode.</b> When Xcode’s saved Accounts teams are available, the Team ID is filled automatically so Xcode does not have to be open to get the team. In Manual mode, Archive and Export list the provisioning profiles installed in Xcode’s profiles folders, with expired profiles marked.</sub></p>

### 🧰 Environment check

| All clear | Missing something |
| :---: | :---: |
| <img src="docs/screenshots/environment.png" alt="Environment panel with all required and optional tools ready" width="100%"> | <img src="docs/screenshots/missing-tools.png" alt="Environment panel showing Xcode not selected and a Use Xcode action" width="100%"> |
| Required tools (Xcode + iOS SDK) and optional tools (XcodeGen, Homebrew) are clearly separated. | Missing required tools are highlighted with an inline fix: **Open App Store**, **Use Xcode**, **Install** or **Get Homebrew**. |

### 📖 Built-in Help & About

<p align="center">
  <img src="docs/screenshots/help.png" alt="Built-in Help Center showing the Start Here topic with navigation, search and the Version 1.6.1 footer" width="620">
  <br>
  <sub>Help → iOS Build Assistant Help (⌘?) opens in the same window and covers new projects, the tool check, destinations, signing, export methods and troubleshooting.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/about.png" alt="About iOS Build Assistant showing Compiler + AI app builder, version and futuristic robot artwork" width="360">
  <br>
  <sub>About makes it clear this is a compiler workbench <b>and</b> an AI app builder, with the robot-at-Xcode artwork under the credits.</sub>
</p>

---

## 🚀 How to use

### 1. App Settings and AI Settings

**AI Settings › AI:** choose a provider (all 91 are available), optionally override the Base URL, enter or pick a model (type it, or press **Refresh Models** and use **Browse…**), enter the API key (the official **Get a … API key link** sits above the key field), optionally press **Test Token**, then press **Save**. Every saved provider/model combination appears under **Saved provider & model choices** and in the per-prompt picker. Use **All providers & API keys…** to enter keys for many providers at once; each row has a **Get key ↗** link and its own Save/Clear buttons. There is no automatic routing, no FreeLLMAPI catalog and no paid-approval flow — the model you choose for a prompt is the model that is called. Free-tier models are labelled FREE in the picker and can be filtered with **Free only** if you want to use them.

All pages open in the **same single fixed-size main window** (1100 × 880): New Project, App/AI/MCP/Skills Settings, Help and About overlay Build & Install (which stays alive underneath), so every function keeps the same window size and Command-Tab shows one iOS Build Assistant window. Open settings from the header or the app menu (**App Settings… ⌘,**, **AI Settings… ⇧⌘,**). The **AI Settings…** button on the New Project page opens the AI tab; closing settings returns to the New Project draft. **⌘W** closes the current page before the window, and Escape closes a page from its Close/Cancel button.

### Adapting an existing app

1. Open the New Project page and switch the header control from **Create New** to **Adapt Existing** — or, in Build & Install after opening a project, press **Adapt with AI…**. With a saved `.iosproject` in Build & Install, that same project is handed over.
2. Press **Open Project…** and choose an `.iosproject`, `.xcodeproj` or `.xcworkspace`. The page reads `project.yml`/the project name, the Swift files under the app source folder (the folder containing `App/ContentView.swift`) and the current `AppIcon-1024.png`. The right preview lists the app icon, bundle ID, minimum iOS, version, device support and every Swift source file.
3. Type the change in **AI change request** — for example *Add a Leaderboard screen with local high scores, keeping the existing game unchanged*. The agent gets the existing Swift sources and a strict adaptation prompt: keep the original concept and features, return only new/changed **complete** Swift files (1–8), never the `@main` entry point or project configuration, and follow the same modern SwiftUI + iPhone Duo adaptive rules. Skills, MCP mentions (`@mcp:deepwiki` etc.) and the per-prompt provider/model picker work exactly as in Create with AI.
4. Optionally change the icon: turn on **Generate a replacement icon with the free image generator**, describe it, press **Preview icon**, review it and choose **Use icon**. You can leave the prompt empty to change only the icon.
5. Press **Apply Changes**. Validation runs `swiftc -parse` on the returned files before any write; paths are checked to stay inside the app source folder. Existing files are backed up to `~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/` before being replaced; new files are added. **Revert Last AI Edit** restores them and removes files created by that edit. `xcodegen generate` refreshes the `.xcodeproj` when `project.yml` exists (if it fails, all changes are rolled back from the backup). The project file (`<Name>.iosproject` in the project folder or next to it, or the file you opened) is then overwritten automatically: the original creation prompt and earlier adaptation prompts stay, the new prompt is appended to `adaptations`, and the new settings (icon, AI provider/model, skills, MCP servers, developer identity) are saved. After success the project reloads with the new file list and an **Open in Build & Install** button appears.
6. Adapt mode never touches the New Project autosave draft and never overwrites the app with a starter scaffold. Only files returned by the agent (and an accepted icon) change; everything else stays untouched.
**App Settings** — applied immediately and remembered; nothing is sent over the network:

- **Appearance** — System, Light or Dark.
- **Developer identity** — a **Developer** name field and a **Developer logo** image picker (PNG/JPG) with a square preview plus **Replace…** and **Remove** buttons. The name and normalized PNG logo (max 1024 px, transparency preserved) are stored in the SQLite settings database (logo BLOB only; no file mirror). Never in generated project files or logs. Both survive relaunch and are included in `.iosproject` drafts and the New Project auto-save.
- **Build behavior** — **Confirm before starting a build** (show the Start the build? summary alert when pressing Build; when off, Build starts immediately) and **Reveal output folder after a successful build** (open the timestamped run folder in Finder). Explanations live in hover tooltips instead of extra paragraphs.
- **Text, display &amp; reset** (collapsed by default) — **Font size** (Small, Default, Large, Extra Large) scales interface text; **Build log &amp; Agent output** sets Small/Default/Large for monospaced logs; **Reset App Settings** restores appearance, font sizes and build behaviour only — Developer identity and AI providers/models/profiles/keys are kept.

**AI Settings:**

- **Provider** — OpenAI, Anthropic, Google Gemini, OpenRouter, xAI, Groq, NVIDIA NIM, Mistral AI, DeepSeek, Together AI, Cerebras, SambaNova, Fireworks AI, Nebius AI Studio, Moonshot (Kimi), Alibaba Qwen, **Zhipu AI (Z.ai)**, **Cloudflare Workers AI**, **Cohere**, **Hugging Face Inference**, **SiliconFlow** or **Custom (OpenAI-compatible)** for local servers / proxies.
- **Base URL** — prefilled for the selected provider and editable; for custom endpoints it accepts any OpenAI-compatible URL.
- **Model** — loaded live from the provider, not guessed from a hardcoded list. Selecting a provider fetches its current models as soon as a valid token is available (stored or typed); **Load Models** reloads them and **Browse…** opens a searchable list. Only coding-capable models are listed: provider-native coding families are trusted, aggregators are filtered by known coding families, model size and catalogue descriptions, and roleplay/creative-only, tiny and non-chat models are removed (custom endpoints are not filtered). A saved model that is no longer offered is replaced from the live list with a note, and **Save** refuses a model that is not in the loaded list for built-in providers.
- **Where models come from** — clicking **Refresh Models** calls the selected provider's live `/models` endpoint (OpenAI-compatible GET /models with Bearer auth; Anthropic GET /v1/models; Google GET /v1beta/models?key=…; OpenRouter follows links.next). All returned chat/coding models are listed with FREE/PAID flags where the provider publishes them and a Code/Image/Other badge; nothing is guessed. Results are cached per provider + base URL in the SQLite settings database (settings key cache.modelCatalog.v1, mode 0600).
- **Free models** — FREE/PAID badges are shown when the provider publishes pricing/flags (OpenRouter `$0` / `:free`, NVIDIA NIM free developer catalog, Zhipu Flash/free models, SiliconFlow $0). The model picker has a **Free only** checkbox if you want to filter to free models; there is no forced free-only mode.
- **MCP tab** — two built-in servers are listed with independent enable/disable switches, both off by default (opt-in):
  - **Context7** (`https://mcp.context7.com/mcp`) with a **Context7 API key (optional)** field; saving a key stores it in the SQLite tokens table under `mcp.context7` and turns Context7 on. It also works keyless at its anonymous rate limit when enabled. When enabled it resolves the framework from the prompt (default SwiftUI) and calls `query-docs`/`get-library-docs`.
  - **DeepWiki** (`https://mcp.deepwiki.com/mcp`), free and keyless (no token field). When enabled (or mentioned with `@mcp:deepwiki`) it looks for a GitHub repository in your prompt as `owner/repo` or a `github.com/owner/repo` URL and calls `ask_wiki_question`, falling back to `read_wiki_contents`/`read_wiki_structure`; without a repository it logs a skip and continues. Requests carry no Authorization header.
  **Add server…** adds any remote Streamable HTTP MCP endpoint with a name, URL and optional token (stored as `mcp.<id>` and sent only to that server). **Test** runs MCP `initialize` + `tools/list` and reports the tools. A master toggle controls use during Create with AI. You can also select MCP servers per prompt with `@mcp:context7`, `@mcp:deepwiki` or `@mcp:<server-id>` (matched by id or name slug; explicit mentions work even when the server is off or the master toggle is off). Other servers are queried through their first search/docs/query tool that accepts a prompt. MCP results go into the system prompt as untrusted reference documentation; failures are logged in Agent output and never block generation.
- **Skills tab** — manages reusable skills in the `skills` table of `settings.sqlite3`. A skill is YAML frontmatter (`name`, `description`, `enabled`, `builtIn`) plus Markdown instructions; use **New Skill**, **Edit**, **Import…**, toggle or delete. Changes save immediately. Built-in starter skills are seeded automatically: **iPhone Duo & Adaptive Layout** (enabled, protected), **Accessibility & VoiceOver** (enabled), **SwiftData Persistence** (disabled, opt-in), **iPad Layout** (enabled, protected), **Swift & SwiftUI Architecture** (enabled, protected) and **iOS Localization** (enabled, protected). Enabled skills are injected into the agent prompt during Create with AI; invoke a skill for one generation by typing `/skill-id` in the app prompt (works even when the skill is toggled off; the `/skill-id` token is removed from the app idea). Agent output logs active skills; the New Project active-skills row shows what applies.
- **API key** — paste your own key. It is stored per provider in the `tokens` table of the protected SQLite settings database (`~/Library/Application Support/iOS Build Assistant/settings.sqlite3`, owner-only `0600`, directory `0700`), never in project files or logs. Once a token is entered, a **Test Token** button appears in the API Key panel (keyless custom endpoints show **Test Endpoint**). Use the eye button to reveal and **Clear** to remove a stored token.
- **Save** stores the non-secret provider/model/base URL and posts a change notification so an open New Project page updates immediately.

Custom endpoints work without a key for local servers such as Ollama or LM Studio. No token is needed until you actually use the AI builder or press Test Token / Test Endpoint.

### 2. Create a new project (optional)

Click **New Project…** in the header, or press **⌘N** (File › New iOS Project). This opens the New iOS Project page over Build & Install inside the same single window:

- **App name** — letters and numbers, starting with a letter, such as `MyApp`.
- **Organization identifier** — reverse-DNS, such as `com.example`; the bundle ID is derived as `com.example.MyApp`.
- **AI builder prompt** — describe the app you want, or press **HelloWorld example** to fill `HelloWorld`, a short Hello World prompt, the icon description and the free icon generator. With a configured provider the button becomes **Create with AI**; the agent returns a multi-file SwiftUI app and the app validates and writes it into the scaffold. Leave the prompt empty for the plain starter. Mention skills with `/skill-id` or `@skill-id` to apply a skill for that generation (for example `/swiftdata-persistence`), even if its Skills toggle is off. Mention MCP servers with `@mcp:server-id` or `/mcp:server-id` (for example `@mcp:context7`, `@mcp:deepwiki`, or a server's name slug) to use only those servers for that run — an explicit mention works even when the server is disabled or MCP use is off. Mentions are stripped from the app idea; the **Mention…** menu beside HelloWorld example inserts them, and the rows under the prompt show the active skills and MCP servers.
- **Agent Skills** — the **Skills** tab in Settings manages skills stored in the `skills` table of `settings.sqlite3` with YAML frontmatter (`name`, `description`, `enabled`, `builtIn`) and Markdown instructions. Create with **New Skill**, **Edit**, **Import…** an existing `SKILL.md`, toggle or delete. Ten built-ins are seeded: core **iPhone Duo & Adaptive Layout** (on, protected — cannot be deleted, always restored when missing), **Accessibility & VoiceOver** (on), **SwiftData Persistence** (off, opt-in), **iPad Layout** (on, protected — cannot be deleted, always restored when missing), **Swift & SwiftUI Architecture** (on, protected — cannot be deleted, always restored when missing) and **iOS Localization** (on, protected — cannot be deleted, always restored when missing), plus the deletable DeepSeek pack **DeepSeek Mode** (on), **DeepSeek Engineering Principles** (on), **DeepSeek Design Direction** (on) and **DeepSeek Unslop** (off, opt-in). DeepSeek pack skills carry a DeepSeek only badge and apply only when the selected provider/model is DeepSeek; Reinstall Built-ins restores deleted built-ins without overwriting edits. Enabled skills are injected into the agent system prompt; Agent output logs the active skills. The active-skills row in New Project shows which skills (and which invoked ones) apply. Core iPhone Duo adaptive rules are always in the base system prompt: no hard-coded screen sizes, size-class/geometry-driven compact and multi-column layouts, state preserved across folding/unfolding/resizing/rotation, safe-area and hinge-safe controls, adaptive navigation.
- **App icon description / free icon generator** — turn on **Generate app icon with free image generator** and describe the icon (symbol/colours, no text). Press **Preview icon**; the free, keyless Pollinations.ai image service returns artwork that is normalized to a 1024×1024 sRGB opaque PNG (alpha stripped, aspect-filled, no rounded corners or baked-in text, wordmark corner blended away) and displayed with the iOS squircle mask on dark and light backgrounds. If Pollinations fails or is rate-limited, the app automatically falls back to the free anonymous AI Horde image service — still no account, no provider key and no AI tokens; Agent output names the service used. Nothing is written yet. Choose **Use icon** to accept it and save it for later use, **Regenerate** for a new variation, or **Keep current** to skip the custom icon. Once accepted, changing the app name, icon description or any other setting keeps the icon selected; **Saved icons** in the App icon preview header lets you browse, apply or delete icons saved earlier without recreating them. Only an accepted icon is written to `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` + `Contents.json`, and `project.yml` sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`. If no custom icon is selected, generated or supplied, the app writes its bundled standard icon (`App/Resources/DefaultAppIcon.png`, installed from `Tools/icon-master-1024.png` with `python3 Tools/make_placeholder_icon.py`) as `AppIcon-1024.png` and sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`; the clean asset-catalog fallback is used only if that bundled resource is missing. Works for both plain Create Project and Create with AI; a failed preview stops before spending AI tokens. The CLI `--create-project-icon` path validates a supplied 1024×1024 opaque PNG and falls back to the bundled default app icon with a log note if the file is not usable.
- **Agent output** — while the agent works, an animated sparkle icon and a live **Agent output** panel show the agent's `<plan>` checklist, active skills, memory context, provider/model, endpoint, syntax check/repair, validation, file list, writes and XcodeGen, plus a running timer. The prompt uses the provider and model chosen in the prompt picker; errors are shown directly with no automatic failover.
- **Device support** — iPhone, iPad or iPhone + iPad (`TARGETED_DEVICE_FAMILY` 1, 2 or `1,2`).
- **Minimum iOS** — deployment target for the generated app (default `18.0`).
- **Initial version** — semantic/Apple version string (`MAJOR.MINOR` or `MAJOR.MINOR.PATCH`, default `0.1.0`, presets `0.1.0`, `0.5.0`, `1.0.0`). Written to `MARKETING_VERSION` in `project.yml`; `CURRENT_PROJECT_VERSION` stays `1`. Invalid values block creation with a clear message.
- **Location** — parent folder; the project is created in `<location>/<AppName>`. Existing folders are refused so nothing is overwritten.
- **Save / Load** — the header buttons save the current New Project draft as a `.iosproject` JSON file (including the embedded icon preview or decision, used skills, MCP servers and AI provider/model selection — never API tokens) and load it back into the form later, restoring every field and the preview. Invalid files, unsupported values and drafts from a newer app format version are rejected with a clear message.
- **Autosave** — the header shows the continuous autosave status; work is written to `Application Support/iOS Build Assistant/Autosave.iosproject` after each change and restored when you return to New Project or relaunch the app, so you can continue later. It is cleared after a successful project creation.

Every project is created with this scaffold:

```text
MyApp/
├── project.yml
├── .gitignore
└── MyApp/
    ├── App/
    │   ├── MyAppApp.swift       # entry point (provided by the app)
    │   └── ContentView.swift    # root view
    ├── Models/                  # value types, enums, sample data
    ├── Views/                   # feature screens
    ├── Components/              # reusable rows, cards, chips
    ├── Store/                   # @Observable state holders
    └── Resources/
        └── Assets.xcassets/     # AccentColor
```

With **Create with AI**, the agent returns a root `App/ContentView.swift` plus separate files in `Models/`, `Views/`, `Components/` and `Store/` using modern iOS 18 SwiftUI (`@Observable`, `@State`/`@Bindable`, `NavigationStack`, `ContentUnavailableView`, etc.). Model lists are live from the provider and limited to coding-capable models; the agent is asked for plain-text `===FILE: path===` / `===END FILE===` blocks rather than JSON, so Swift quotes and newlines need no escaping. The parser also accepts fenced Markdown file sections and JSON (with control-character, trailing-comma, alternate-key and fenced/prose repairs) as fallbacks. The app validates every path (Swift files only, no traversal, no second `@main`, at least four files and uses the scaffold folders), runs a `swiftc -parse` syntax check (a syntax error becomes a repair turn with the compiler message, and a pass is logged), writes the files, runs `xcodegen generate` and loads the new project. The system prompt asks for a short `<plan>…</plan>` checklist before the files (screens, models, state and files); it is shown in Agent output and never saved. **Agent memory** (AI Settings › Agent memory) adds your free-form preferences/notes plus short summaries of recent successful apps to the prompt while never sending source files or API tokens. If the selected model runs out of free tokens, is unavailable, rate-limited, returns a server error or keeps producing unusable output, the **free quota router** logs the failure, marks the exhausted model/provider with a reset time, and automatically retries the next free model with tokens — then free models on another free-tier provider with a saved key when the current provider has no free tokens left. If a response is still unusable, the Agent output records the detailed reason and a short preview and the app retries once with a correction prompt requesting the file-block format. AI-generated code is model output — review it and build it in Build & Install.

The plain starter begins at version `0.1.0` (build 1). **Create Project** writes the scaffold, `project.yml` and `.gitignore`, runs `xcodegen generate`, creates a shared scheme, closes the page and loads the new `.xcodeproj` into Build & Install.

XcodeGen is required only to create or regenerate projects — it is not needed to build existing apps. If it is missing, the preview panel shows an **Install** action when Homebrew is available. Full Xcode and the iOS SDK are still required to compile the generated app.

### 3. Build setup wizard

Build & Install opens with a calm, single-card **progress wizard**. The Environment status line at the top shows **Environment ready** (green check) or **Setup needed**; use the chevron to expand required/optional tool details and the refresh button to recheck. Below it a progress indicator shows the steps: **Project → Build → Signing → Review** (Simulator skips Signing and shows three steps). Only the current step is shown; **Back** and **Continue** move through the flow.

1. **Project** — **Open Project…** chooses an `.iosproject`, `.xcodeproj` or `.xcworkspace`; **Scan Folder…** finds projects and `.iosproject` files in a folder and lets you pick one when there are several. Loading an `.iosproject` when no Xcode project exists creates the scaffold/approved icon and Xcode project, regenerates only a missing `.xcodeproj` when `project.yml` and sources exist, and refuses an unrelated folder untouched. The saved AI prompt is never run automatically. Pick the shared scheme; once schemes load the wizard continues to Build.
2. **Build** — **Configuration** (Release default, or Debug), **Minimum iOS** (passed as `IPHONEOS_DEPLOYMENT_TARGET`, default `18.0`) and **Destination**: iPhone or iPad (`generic/platform=iOS`) or Simulator (`generic/platform=iOS Simulator`, no signing).
3. **Signing & export** (device builds only; skipped for Simulator) — **Automatic** uses the project team and adds `-allowProvisioningUpdates`; when Team ID is blank it fills from teams saved in **Xcode Settings › Accounts** and installed profiles, and the **Xcode** menu lets you choose another team. **Manual** lists installed profiles and offers **Choose File…** for an external `.mobileprovision`; choosing a profile fills the Team ID. **Export method** is Development, Ad Hoc or App Store Connect with a one-line reminder under the picker.

   **What signing changes with the export method.** Simulator builds need no signing; iPhone/iPad builds are always signed, and the same signing choice is used for the archive and the exported `.ipa`. **Automatic** is not a certificate type — it lets Xcode pick and, with `-allowProvisioningUpdates`, create or update the certificate and provisioning profile for your Team ID and the chosen export method. **Manual** only changes how they are selected: your Archive profile is passed as `PROVISIONING_PROFILE_SPECIFIER` and your Export profile is mapped into the export options.

   | Export method | Certificate | Provisioning profile | Device list | Use it for |
   | :--- | :--- | :--- | :--- | :--- |
   | **Development** | Apple Development | Development profile | Only devices registered in your developer account | Testing directly on your own registered devices (installs directly from this app) |
   | **Ad Hoc** | Apple Distribution | Ad hoc profile | Must include each device's UDID | Distributing to a limited set of registered devices outside the App Store |
   | **App Store Connect** | Apple Distribution | App Store distribution profile | None | TestFlight / App Store submission; produces an `.ipa` and cannot be installed directly from this app |
4. **Output, install and build** — choose the **output folder** (default `build/` next to the project), toggle **Install after build** and pick the device/simulator, then review the **YOUR CHOICES** summary (Project, Build, Signing, Output) and press **Build**. When Confirm before starting a build is on a short summary alert confirms first; when off, Build starts immediately.
   - **Simulator:** pick an available simulator; after building the app boots the chosen simulator first, opens Simulator (Xcode 26 and earlier) or Device Hub focused on that device via `devices://device/open?id=<udid>` (Xcode 27+), installs with `simctl` and launches the app.
   - **iPhone / iPad:** pick a paired device detected by `devicectl`; after exporting the `.ipa`, the app installs its app bundle with `devicectl`.
   - **App Store Connect** exports do not offer direct installation.

### 4. Build log and results

After starting, the window switches to the **Build Log** (with your choices in the header and a **Change setup** button to return to the wizard). Every `xcodebuild`, `simctl` and `devicectl` command is shown with its arguments; **Save Log…** exports the text and **Show Output** opens the run folder in Finder. When the build and any requested install finish successfully, the app automatically returns to the main Project step with a completion banner offering **New iOS App**, **Adapt this App**, **Show Output** and **View Build Log**; failures stay on the log for review.

Each run creates a folder next to your project by default:

```text
build/
└── Build-2026-12-17T16-02-46Z-181F1393/
    ├── App.xcarchive
    ├── ExportOptions.plist
    └── Export/                  # device builds only
        └── *.ipa
```

---

## 🧭 Build pipeline

```mermaid
flowchart TD
    A[Project or folder] --> B[Environment check]
    B --> C[Scheme and settings]
    C --> D[xcodebuild archive]
    D --> E{Destination?}
    E -->|Simulator| F[simctl boot · open Simulator / Device Hub · install · launch]
    E -->|iPhone or iPad| G[xcodebuild -exportArchive]
    G --> H[devicectl install]
    G --> I[Export IPA]

    classDef blue fill:#1e3a5f,stroke:#4aa3f0,color:#ffffff
    classDef teal fill:#134e4a,stroke:#2dd4bf,color:#ffffff
    classDef purple fill:#3b2a66,stroke:#a78bfa,color:#ffffff
    classDef amber fill:#5a3b12,stroke:#fbbf24,color:#ffffff
    class B,C blue
    class D purple
    class E amber
    class F,G,H,I teal
```

---

## 🧰 What gets installed — and what does not

| Tool | Needed to build apps? | Used for | What the app can do |
| :--- | :--- | :--- | :--- |
| **Xcode 16+** | ✅ Required | `xcodebuild`, `simctl`, `devicectl`, iOS SDK | Open the App Store page, or switch to an installed Xcode with admin approval |
| **iOS SDK** | ✅ Required | Compiling for iPhone/iPad and Simulator | Open Xcode once if its components are missing |
| **XcodeGen** | Optional for building | Creating new SwiftUI projects and regenerating this app's own project from `project.yml` | Offer `brew install xcodegen` from the Environment panel or the New Project page when Homebrew is present |
| **Homebrew** | Optional | Installing source tools such as XcodeGen | Open [brew.sh](https://brew.sh) |

The app never silently downloads Xcode, Homebrew or package managers. Framework plugin extras stay inside your user account: the optional Node.js 24+ runtime for Capacitor installs privately into `~/Library/Application Support/iOS Build Assistant/Frameworks/node` (SHA-256 verified, no admin rights, with a **Remove private Node.js** button); the optional **Rust toolchain for Tauri v2** installs privately into `~/Library/Application Support/iOS Build Assistant/Frameworks/rust` with `RUSTUP_HOME` and `CARGO_HOME` scoped strictly to the app — so `~/.rustup`, `~/.cargo`, Homebrew and `/usr/local` stay untouched — and uninstalls with one click via **Remove private Rust & Tauri**. The Rust install is transactional: every file is staged in a temporary folder first and only moved into place once the toolchain, the iOS targets and `tauri-cli` have all succeeded, so a failed or cancelled install leaves zero partial files. Capacitor npm packages install only into each framework project's own `node_modules` folder and Cargo crates only into each Tauri project's own `src-tauri/target` folder — nothing goes into `/usr/local`, Homebrew or global npm/cargo.

The app never silently downloads Xcode, Homebrew or package managers. It installs XcodeGen through Homebrew only when you press **Install**, and asks for administrator approval only when you press **Use Xcode**. Creating a new project requires XcodeGen; building an existing project does not.

---

## 🛠 Build from source

Requirements for working on the app itself: Xcode 16+, [XcodeGen](https://github.com/yonaskolb/XcodeGen), and Python 3 with Pillow + NumPy only if you regenerate the icon/banner.

```bash
git clone https://github.com/jphermans/ios-build-assistant.git
cd ios-build-assistant

xcodegen generate
xcodebuild -project IOSBuildAssistant.xcodeproj \
  -scheme IOSBuildAssistant -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath .build CODE_SIGN_IDENTITY=- build
```

The built app is at `.build/Build/Products/Release/iOS Build Assistant.app`. You can also open `IOSBuildAssistant.xcodeproj` in Xcode and run it.

### Create the DMG

```bash
./scripts/make_dmg.sh
```

The script regenerates the project, builds an Apple Silicon (arm64) Release app (`ARCHS=arm64`, verified arm64-only with `lipo`), ad-hoc signs and verifies the app, stages it with an Applications symlink and volume icon, and creates and verifies:

```text
dist/iOS-Build-Assistant-1.19.0.dmg
```

For a Gatekeeper-clean release, sign with your **Developer ID Application** certificate and notarize the DMG (first store a notarytool profile once with `xcrun notarytool store-credentials AC_PASSWORD`):

```bash
IOS_BUILD_ASSISTANT_SIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)" \
IOS_BUILD_ASSISTANT_NOTARY_PROFILE="AC_PASSWORD" \
./scripts/make_dmg.sh
```

When `IOS_BUILD_ASSISTANT_SIGN_IDENTITY` (or `SIGN_IDENTITY`) is set, the script signs nested executables/helpers first, signs the app with hardened runtime and a secure timestamp, signs the DMG, submits it with `xcrun notarytool submit --wait`, staples the ticket and checks it with `spctl`. Pass `IOS_BUILD_ASSISTANT_SKIP_NOTARIZE=1` to sign with Developer ID without submitting to Apple; leave the variables unset for the default local ad-hoc build.

### Build an Intel (x86_64) or universal version

The checked-in project sets `ARCHS: arm64`, so `make_dmg.sh` and normal Xcode builds produce **Apple Silicon only** by default. On a toolchain whose macOS SDK still includes x86_64 (verified with Xcode 27.2) you can build an Intel or universal app locally by overriding `ARCHS` — command-line build settings take precedence over `project.yml`.

**One-off Intel app build with `xcodebuild`:**

```bash
xcodegen generate
xcodebuild -project IOSBuildAssistant.xcodeproj \
  -scheme IOSBuildAssistant -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath .build-intel \
  ARCHS=x86_64 ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- build
lipo -archs ".build-intel/Build/Products/Release/iOS Build Assistant.app/Contents/MacOS/iOS Build Assistant"
# → x86_64
```

**Intel DMG (keeps the Apple Silicon DMG untouched):**

```bash
IOS_BUILD_ASSISTANT_ARCHS=x86_64 \
IOS_BUILD_ASSISTANT_DMG_SUFFIX=-intel \
./scripts/make_dmg.sh
# → dist/iOS-Build-Assistant-0.20.0-intel.dmg (Intel x86_64 only)
```

**Universal DMG (Apple Silicon + Intel in one app):**

```bash
IOS_BUILD_ASSISTANT_ARCHS="arm64 x86_64" \
IOS_BUILD_ASSISTANT_DMG_SUFFIX=-universal \
./scripts/make_dmg.sh
# → dist/iOS-Build-Assistant-0.20.0-universal.dmg
```

`make_dmg.sh` still regenerates the project, verifies the ad-hoc signature and checks with `lipo -archs` that the app contains exactly the requested architecture(s) before packaging. Intel builds need an Xcode/SDK version that still ships the x86_64 macOS slices; on Xcode versions that dropped Intel support, only arm64 is available. Intel Macs need macOS 14 or newer to run the app. In Xcode’s GUI you can do the same by setting **Build Settings → Architectures → ARCHS** to `x86_64` (or `arm64 x86_64`) before archiving.

### Regenerate artwork

```bash
python3 Tools/make_icon.py      # app icon (tool icon + macOS iconset)
python3 Tools/make_placeholder_icon.py  # install the standard fallback icon from Tools/icon-master-1024.png (App/Resources/DefaultAppIcon.png)
python3 Tools/make_banner.py    # docs/banner.png
```

### Release preflight (run before every push)

The README banner, **About** screenshot, **Help** footer, README DMG path and the GitHub Pages website (`docs/index.html`) all display or reference the app version. Whenever app code or `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` changes, regenerate the banner, recapture **About** and **Help** from the new build, update the README DMG path, update the website (`docs/index.html` version fallbacks and release-notes/feature/benefit copy), and then run the check before committing or pushing:

```bash
python3 Tools/make_banner.py
swift scripts/check_readme_versions.swift
```

The script OCR-verifies that `docs/banner.png`, `docs/screenshots/about.png` and `docs/screenshots/help.png` show the version and build from `project.yml`, verifies that the `AppWindows.swift` fallbacks match, that the README references the matching DMG filename, and that every `data-release-version` fallback in `docs/index.html` matches the app version. The website also pulls the latest GitHub release tag, DMG download and release notes at runtime once a release is published.

---

## 🧪 Tests & headless checks

The smoke test builds a tiny SwiftUI fixture through the same `BuildTools` pipeline the GUI uses:

```bash
python3 Tests/smoke.py '.build/Build/Products/Debug/iOS Build Assistant.app'
```

It verifies scheme discovery, rejection of an invalid scheme, simulator archiving and the built app's bundle ID/platform. Pass a simulator UDID to install and verify the app container too:

```bash
python3 Tests/smoke.py '.build/Build/Products/Debug/iOS Build Assistant.app' \
  --simulator <SIMULATOR-UDID>
```

The profile/model-cache/tier test is a standalone Swift executable with a mock HTTP layer; it verifies the SQLite settings database (owner-only 0600 permissions, string/bool/BLOB round-trips, remove/keys, AISettingsStore persistence), saved provider/model profiles (load/seed/upsert/dedupe/remove, key status and validation, free and paid choices coexisting), SQLite tokens table (save/read/clear, legacy ai-tokens.json import/verify/removal, no legacy file recreated), SQLite skills table (built-ins, legacy SKILL.md import and folder removal, create/toggle/delete/import), SQLite model-list cache (provider + base URL, all models with free flags/category, stale age, reset, legacy model-cache.json import/removal), free-tier token alert policy, tier-switch options/exhaustion classification (402/429 vs 401, paid/free/keyless tiers, no-token and already-tried exclusions), mock `/models` fetch saving to cache, model categories, settings validation and API key links for all 90 non-Custom providers, plus Phase 1 workspace tools (path/symlink/protected-file safety, approvals, backups/revert for write/move/delete, always-allow persistence), Phase 2 opt-in MCP agent tools (server eligibility, read-only vs mutating classification, approval/denial/always-allow, connection cleanup, schema cleaning, runtime composition), Phase 3 agent terminal (off-by-default flag, command policy classification, folder trust, approval/denial/always-allow, persistent bash session, timeout/restart, background process start/list/output/stop, process-group cleanup, runtime composition), Phase 4 terminal transcript events + shared workspace/terminal backup + revert, Codex OAuth native tools request/SSE parsing, and OpenAI/Anthropic/Gemini tool-calling adapters:

```bash
swiftc -swift-version 5 -O -lsqlite3 -o "$TMPDIR/profile_tests" \
  Tests/quota_tests.swift $(ls App/*.swift | grep -v "App/Main.swift")
"$TMPDIR/profile_tests"
```

The new-project test creates a starter through the same headless hook, checks validation, shared scheme and files, verifies the bundled default app icon is written when no custom icon is supplied and builds the generated app, then creates a second project with a generated 1024 PNG icon and verifies `AppIcon.appiconset` and its asset-catalog compile. It also creates a project with a custom `--version`, and verifies project-file loading: an `.iosproject` with no Xcode project creates the scaffold/icon/project, a project file inside an existing folder is kept, a `project.yml` folder with a deleted `.xcodeproj` is regenerated without overwriting sources, an unrelated existing folder is refused, and direct `.xcodeproj` loading works:

```bash
python3 Tests/new_project.py '.build/Build/Products/Debug/iOS Build Assistant.app'
```

You can also create a project directly from Terminal using the app's hook:

```bash
APP='.build/Build/Products/Debug/iOS Build Assistant.app'
"$APP/Contents/MacOS/iOS Build Assistant" --create-project MyApp com.example 18.0 ~/Developer 'iPhone + iPad'
```

Add an optional initial version after the existing arguments (existing calls are unchanged) — `--version 1.2.3` writes `MARKETING_VERSION` and keeps build 1:

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --create-project MyApp com.example 18.0 ~/Developer 'iPhone + iPad' --version 1.2.3
```

Open or materialize a saved `.iosproject` file headlessly too (creates the scaffold and Xcode project, or regenerates a missing `.xcodeproj` from `project.yml`):

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --materialize-draft ~/Developer/MyApp.iosproject
```

To test the app-icon write path from Terminal, pass an opaque 1024×1024 PNG with `--create-project-icon`; it writes `AppIcon.appiconset` and sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` (an invalid supplied file falls back to the bundled default app icon):

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --create-project-icon MyApp com.example 18.0 ~/Developer 'iPhone + iPad' ~/icon.png --version 1.0.0
```

Apple capabilities can be added from the CLI with repeatable `--capability <id>` flags; run `--list-capabilities` to see ids such as `iCloud`, `appGroups`, `healthKit`, `widgets`, `liveActivities`, `camera` and `faceID`:

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --list-capabilities
"$APP/Contents/MacOS/iOS Build Assistant" --create-project MyApp com.example 18.0 ~/Developer 'iPhone + iPad' --capability iCloud --capability appGroups --capability widgets
```

After configuring a provider in Settings, use the coding agent from Terminal. It reads the same saved provider/model, SQLite tokens table and SQLite skills table as the GUI; enabled skills are injected automatically. Append `--skill <id>` to apply a specific skill and `--version` to set the project version:

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --agent-create MyApp com.example 18.0 ~/Developer 'iPhone + iPad' \
  'A cheerful Hello World app with a colorful gradient, a waving hand symbol and a friendly greeting that cycles through languages.' \
  --version 1.0.0 --skill accessibility-voiceover
```

Manage Agent Skills from Terminal too: `--print-skills` lists each skill's id, enabled state, built-in/custom origin, name and description; `--import-skill <path>` imports a `SKILL.md` into `~/Library/Application Support/iOS Build Assistant/Skills/`:

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --print-skills
"$APP/Contents/MacOS/iOS Build Assistant" --import-skill ~/Downloads/my-skill/SKILL.md
```

The agent reads the same saved provider/model and SQLite tokens table as the GUI, writes the multi-file SwiftUI app into the scaffold folders, prints live progress lines as it works and prints the generated file list. `--print-ai` shows the configured provider, base URL, model, token fingerprint, token-file path and permissions (never the key itself). The **Test Token** / **Test Endpoint** button and the agent are verified against a local mock OpenAI-compatible server; real calls go only to the provider you configure.

Check the Environment logic without opening the UI:

```bash
APP='.build/Build/Products/Debug/iOS Build Assistant.app'
"$APP/Contents/MacOS/iOS Build Assistant" --print-setup

# Simulate a Mac where full Xcode exists but is not the selected toolchain:
DEVELOPER_DIR=/Library/Developer/CommandLineTools \
  "$APP/Contents/MacOS/iOS Build Assistant" --print-setup
```

---

## 🗂 Project layout

```text
App/
  Main.swift          app entry point + headless setup/smoke/create/agent hooks
  BuilderView.swift   main window, Environment panel, form, build log
  NewProjectView.swift New iOS Project page (overlaid in the main window), prompt, live preview
  AppRouter.swift     single-window page router: New Project, Settings, Help, About overlays
  AppPreferences.swift font size, log size, build behaviour preferences and host
  AppFont.swift       scalable app font styles used across every view
  ProjectCreator.swift scaffold template, validation and XcodeGen run
  FrameworkPlugins.swift built-in framework catalog (Vanilla WebView, Capacitor 9, Tauri v2), per-app device plugins, requirement checks and web-framework prompt rules
  FrameworkScaffold.swift web starter files, thin Swift bridges and the Capacitor/Tauri project layouts
  TauriPlugin.swift private Rust toolchain (scoped RUSTUP_HOME/CARGO_HOME, transactional install, one-click removal) and the Tauri v2 Rust core / capability / config generators
  FrameworksSettingsView.swift Settings → Frameworks: enable plugins, requirement checklist, Remove private Node.js / Remove private Rust & Tauri
  FrameworkInstallCenter.swift shared install state and the floating progress bar that hovers above every page while Node.js or Rust installs
  Resources/DefaultAppIcon.png bundled standard 1024×1024 app icon (same artwork as Tools/icon-master-1024.png) used when no custom icon is supplied
  Resources/AboutHero.png futuristic About page artwork shown under the credits text
  ProjectDraft.swift  .iosproject save/load model (fields, icon preview, skills/MCP/AI snapshots, schema validation) and continuous autosave store
  ProjectFileLoader.swift opens .xcodeproj/.xcworkspace or materializes a missing Xcode project from an .iosproject file
  AIProvider.swift    provider catalog, AI settings store, token store, HTTP client
  SettingsDatabase.swift SQLite3 settings database (settings + tokens tables, 0600, legacy migration)
  ScreenAwake.swift   IOKit no-display-sleep power assertion while an AI run is in progress
  TierSwitch.swift    free-tier exhaustion detection + valid tier switch options/tier labels
  AppPermissions.swift 34-type iOS SDK permission catalog, prompt + Swift source API detection, Info.plist usage descriptions, project inspection and agent guidance
  ProjectFileStore.swift projects + project_files BLOB storage, save/update/delete/sync/materialize, scan and import
  ProjectPickerSheet.swift database-backed Open Project picker with delete and Import from Disk
  ProjectContextCache.swift project-context.md digest cache, compact source selection, NEED_FILES parsing
  CodexCLI.swift Codex CLI detection/status + read-only codex exec runner (Codex CLI local provider)
  ExternalAgents.swift External Agent profiles (CLI/ACP/HTTP), external_agents SQLite CRUD, built-in seeding and agent.<id> token helpers
  ExternalAgentRunner.swift CLI subprocess, ACP JSON-RPC stdio and HTTP/SSE runner + Test Connection
  ExternalAgentsSettingsView.swift Settings → External Agents tab (create/edit/duplicate/toggle/test/delete)
  CodexOAuth.swift Agent Zero-style ChatGPT subscription device-code OAuth, token refresh, Codex Responses API client, model list and 5h/weekly usage parser
  PermissionPickerView.swift checkbox grid for selecting permissions to implement; persisted in SQLite
  TierSwitchSheet.swift dropdown sheet asking which tier to switch to when a free tier runs out
  LegacySettingsMigration.swift startup migration/removal of legacy setting files into SQLite
  ModelCatalog.swift  live provider model lists, auth/pagination, filters/defaults
  ModelCatalogCache.swift model-list cache stored in SQLite settings table key cache.modelCatalog.v1
  AIProfiles.swift    saved provider/model choices (AIProfile, AIProfileStore) used by the per-prompt picker
  SkillsStore.swift   skills table in SQLite, legacy SKILL.md import, built-in starter skills, /skill invocation, agent prompt section
  SkillsSettingsView.swift Skills tab: create, edit, import, toggle and delete Agent Skills
  MCPServers.swift    MCP config store (built-in Context7 + DeepWiki + GitHub + Sequential Thinking), Streamable HTTP JSON-RPC/SSE client, Context7 + DeepWiki context providers
  MCPSettingsView.swift MCP Servers tab: built-in Context7/DeepWiki enable switches, Context7 API-key field, add/test/remove servers
  AppIconGenerator.swift free Pollinations icon generation, AI Horde free fallback, iOS 26 opaque 1024 PNG normalization, AppIcon validation, Contents.json
  SavedIconStore.swift used app icons saved for later reuse (browse/apply/delete)
  AgentMemoryStore.swift user notes + recent successful app summaries stored in SQLite for the coding agent
  DeveloperIdentityStore.swift developer name + Developer logo BLOB in SQLite settings (legacy PNG imported/removed) and draft snapshots
  ProjectBackupStore.swift app-managed Edit with AI / Fix with AI backups (Application Support/Backups/<project-hash>/<timestamp>/) + 1-click revert
  AgentLiveConsoleView.swift dark terminal-style live agent console used by Fix with AI
  ProjectAdapter.swift loads an existing project, applies incremental AI Swift changes + icon with backups/rollback
  UpdateChecker.swift GitHub latest-release check, version comparison, DMG download link and Check for Updates menu flow
  CodingAgent.swift   system prompt (incl. iPhone Duo adaptive rules + skills), file-block/JSON parsing, validation, multi-file output
  SettingsView.swift  App/AI/MCP/Skills settings page (appearance, fonts, behaviour, provider, model, BYOK key)
  Pipeline.swift      BuildTools: schemes, devices, archive, export, install
  Setup.swift         required/optional tool checks and install actions
  AppWindows.swift    Help/About/Settings/New Project routing, version info and attribution
  Appearance.swift    System/Light/Dark appearance store and app-wide application
  AgentIcon.swift     animated sparkle icon shown while the coding agent works
  XcodeSigning.swift  reads Xcode account teams and installed provisioning profiles
  HelpView.swift      built-in Help topics
  Resources/          AppIcon, AccentColor
Tests/
  smoke.py            real-Xcode pipeline smoke test
  quota_tests.swift   SQLite settings/tokens + profile/model-cache/key-link/validation tests
  new_project.py      project creation + standard-icon fallback + generated starter/icon build + custom --version test
  Fixture/            minimal SwiftUI project used by the smoke test
Tools/
  make_icon.py        reproducible app icon generator
  make_banner.py      reproducible README banner generator
scripts/
  make_dmg.sh         Release build + DMG packaging
  check_readme_versions.swift  pre-push OCR check of version-bearing README images/docs
docs/
  banner.png
  screenshots/
```

---

## ⚠️ Notes

- **Device signing** requires an Apple account in Xcode's Settings › Accounts, or a valid manual profile and certificate.
- App Store Connect export prepares an `.ipa`; uploading to App Store Connect is not part of this app.
- The app is sandbox-disabled so it can read projects anywhere in your home folder and invoke Xcode tools. It has no account or analytics. Local Xcode tools stay on this Mac; the AI builder contacts only the provider and base URL configured in AI Settings, sending your prompt, project details and chosen model with your token from the protected file.
- **BYOK tokens are stored per provider in the protected settings SQLite database** (`settings.sqlite3`, tokens table, owner-only `0600`, directory `0700`) at `~/Library/Application Support/iOS Build Assistant/`. No separate token file is kept; the database is readable and writable by this app, never written to project files, logs or the README, and is not encrypted at rest. Custom OpenAI-compatible endpoints may be used without a token for local servers.
- **AI-generated apps are model output.** The app validates paths, file types, file count, `App/ContentView.swift` and the scaffold folders, but you should review generated Swift before shipping and build it in Build & Install.
- Built-in Help is also available with **⌘?** or the **Help** button.

---

## 🤝 Contributing

Issues and pull requests are welcome. If you hit a toolchain or signing edge case, include the app version, Xcode version and the relevant Build Log excerpt.

## 📄 License

[MIT](LICENSE) © 2026 JPHsystems

<p align="center">
  <sub>Made with ❤️ for people who ship iOS apps from the terminal.</sub>
</p>
