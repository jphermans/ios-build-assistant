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

### 🆕 Version 1.0.0 — Complete agent workflow: subagents, live steering, plan-only, presets, Doctor, MCP prompts, safer cleanup and a printable plain-language Help manual

- **Subagents:** workspace-tool runs now expose a read-only `delegate_subagent` tool. The main agent can hand a focused investigation or planning question to a child agent with a fresh, bounded context; the child cannot edit files and returns concise findings. Works with API providers using native/text tool calling; external agents and Codex manage their own tools.
- **Live steering / queued messages:** while Create with AI, Edit with AI or Fix with AI is running, type a follow-up in the new **Steer the agent while it works** field and press **Queue**. The update is injected at the next model step in workspace-tool runs without restarting the request; Fix with AI also shows a clearer Stopping status.
- **Plan-only mode & editable plans:** **Plan only — show the plan and don't write files** (below the prompt and in Settings → Automation) previews the agent's plan and prepared files without writing. The plan approval dialog's plan box is now **editable**; edited plans are saved for verification and logged.
- **Project slash commands on disk:** custom commands can live in `.iosbuildassistant/commands/<name>.md` inside a project. New **Save to Project Folder…** / **Load from Project Folder…** buttons in Automation write/read them with simple front matter, and project commands load automatically with priority over global commands of the same name.
- **Active instructions & context:** Edit with AI shows an **Active instructions & context** panel listing every `AGENTS.md` / `CLAUDE.md` / `.cursorrules` file with sizes and truncation, plus estimated Swift context. A **Context warning** appears in the live output when prompt plus sources exceed about 180,000 characters.
- **Preset bundles:** **Settings → Tools → Preset bundles** saves, exports, imports and applies portable bundles of slash commands, hooks and permission rules (no tokens or machine paths). Built-in bundles include **Require build/test before finishing** (a Stop syntax check plus `/build-test` command) and **Safe diff review**.
- **Doctor & diagnostics:** **Settings → Tools → Doctor & diagnostics** checks Xcode, xcodebuild, Swift, XcodeGen, Git, optional Node/uv tools, SQLite/permissions, stored key account names (never values), MCP servers, skills, Agent Terminal, automation and memory. Save or copy a redacted support report.
- **MCP prompts & skill discovery:** **Settings → Tools** discovers `prompts/list` entries from enabled remote HTTP or on-demand local stdio MCP servers and imports any prompt as a `/mcp-<server>-<prompt>` slash command.
- **Safe unused Swift cleanup:** **Settings → Tools** offers dry-run analysis, moving unused files into `.iosbuildassistant-backups/unused-swift-<timestamp>/` and **Undo Last Cleanup** that restores them. **Project library** now also filters by App Store category; **Lottie** uploads get an eye-button preview sheet (Lottie/dotLottie web player when online).
- **Plain-language Help + complete Help PDF:** new **Start Here — Plain-Language Guide** topic explains every feature for non-programmers; new **Tools — Doctor, presets, MCP prompts & cleanup** topic covers the Tools tab; Edit with AI, Fix with AI and Automation Help updated. A new **Save Complete Help as PDF…** button in the Help footer exports every Help topic into one printable A4 PDF manual. README and website updated. **1203 tests pass.** Version 1.0.0 (146).

### 🆕 Version 0.99.0 — Configurable workspace tool rounds in Settings → Automation

- **Workspace tool rounds setting:** the maximum number of workspace tool turns the coding agent may execute before it must return a final answer is now editable in **Settings → Automation → Workspace tool rounds**. Default **32**, range **4–200** (step 4), with a **Reset to 32** button. The value is stored in SQLite under `agent.workspaceToolMaxRounds.v1` and applies to the next Create/Edit/Fix with AI run for native tool-calling providers, the text tool protocol and Codex OAuth/CLI text-tool runs; External Agents manage their own tool loops. Large `/review` or multi-file edits can be given a higher budget, while smaller values stop long tool runs sooner.
- **Help, README and website:** Automation Help has a full **Workspace tool rounds** section; README and website release highlights updated. **1173 tests pass.** Version 0.99.0 (145).

### 🆕 Version 0.98.0 — Icon generator that follows your request, larger workspace-tool runs, accurate GitHub access errors

- **App icon generator fixes:** the keyless Pollinations endpoint is served by the small Sana model, which frequently ignored the prompt and produced a generic glossy 3D image. The generator now writes your description first in a concise app-icon prompt and never includes the app name (image models tend to render app names as unwanted text). If you save a **Pollinations API key in Settings → AI**, icon generation automatically uses **Flux** at `gen.pollinations.ai` with Bearer auth for much closer prompt adherence. Keyless requests use the real `sana` model, wait once for the server's Retry-After hint (up to 50 s), and the anonymous **AI Horde** fallback now uses its low-kudos 512×512 / 10-step SDXL/SD request (upscaled to 1024×1024) instead of a 1024×1024 Flux request that failed with `KudosUpfront`.
- **Workspace tool runs are no longer cut off at 8 rounds:** large reviews and edits can use up to **32 tool rounds** before the app asks for a final answer, removing the premature “The agent used too many workspace tool rounds (8) without finishing” stop.
- **Accurate GitHub token and repository errors:** the app no longer maps every 403/404 to “token lacks repo scope”. HTTP 403 rate limits are reported as rate limits; 403 permission errors explain both classic PAT (`repo`/`public_repo`) and fine-grained PAT (`Contents: Read and write`, plus `Administration: Read and write` for creation/pushes) options; a 404 on an existing repository now explains that the repository may not exist or may be private/invisible to the token, and suggests granting access or choosing another name.
- **Help & tests:** App Icons Help explains Sana vs Flux and the new retry/fallback behaviour; GitHub and Environment Help explain fine-grained tokens, rate limits and repository access. README and website updated. **1169 tests pass.** Version 0.98.0 (144).

### 🆕 Version 0.97.0 — Session memory that learns across runs, safer build repair, nested Verify paths

- **Session memory:** the agent now learns durable local lessons between sessions from real runs — project conventions (`@Observable`, `NavigationStack`, SwiftData, Swift Testing, localization, AppTheme), task records, build results and compiler fixes. Before Create / Edit / Fix with AI it recalls the most relevant project and technology memories as a `LEARNED SESSION MEMORY` prompt section and logs `Recalled N session memories: “…”`; project memories never leak to other projects and everything is secret-redacted in SQLite.
- **Higher-level lesson distillation:** an optional end-of-run pass, using the **same provider, model and token as the run**, turns each successful Create/Edit/Fix into up to 5 structured lessons (title, text, scope, tags, confidence). Similar lower-confidence memories are rejected and older similar ones are marked **SUPERSEDED**; pinned memories are protected. Failures never affect the AI task.
- **Memory Center (Settings → Automation):** a complete local memory manager with keyword + semantic search (NaturalLanguage sentence embeddings with lexical fallback), scope filters, Show superseded, pin/unpin, Add/Edit/Delete, manual facts, export/import JSON merging, and clear all — with separate toggles for learning/recall and lesson distillation.
- **Safer Fix with AI:** device-install failures (CoreDevice connection reset/invalidated), Simulator install/launch failures, signing/provisioning failures and post-export failures are no longer sent to Fix with AI as Swift repairs. Archive + IPA export success followed by a device connection error now shows a clear reconnect/unlock/rebuild message instead of failing with “The response contained neither file blocks nor a JSON object.” Swift compiler errors still repair normally.
- **Verify with Terminal nested source folders:** projects whose Swift sources live beside the Xcode project (for example `StorySpark/App/…` next to `StorySpark.xcodeproj`) now resolve changed-file paths correctly before `swiftc -parse` and the Simulator `xcodebuild` check, instead of failing with “Verification failed before swiftc reported a syntax error”.
- **Help, website and docs:** Automation Help has a full Session memory topic with a Memory Center screenshot; Fix with AI and Build & Install Help explain when AI repair is skipped; Agent Terminal Help documents nested source folders. README and website updated. **1157 tests pass.** Version 0.97.0 (143).

<p align="center">
  <img src="docs/screenshots/session-memory.png" alt="Session memory Memory Center in Settings → Automation showing learning and lesson-distillation toggles, search and scope filters, Semantic and Show superseded checkboxes, Add/Export/Import buttons, stored/pinned counts and project memory cards with pin, Edit and Delete controls" width="760">
</p>

### 🆕 Version 0.96.0 — Permission rules & auto mode, fallback chain, checkpoints timeline, background sessions

- **Permission rules & auto mode:** new Settings → Automation card with ordered Allow / Ask / Deny rules for Any tool, Shell command, Read path, Write/edit/delete, MCP tool and Web access, wildcard patterns, presets (block `rm -rf`, block `.env` writes, block `.ssh`, ask `git push`, allow `git status`) and an auto mode that runs safe/read and ordinary workspace writes while still prompting for deletes, moves, risky shell commands, MCP/web calls and secret paths. Deny wins, Ask forces a prompt, folder trust still applies.
- **Fallback model & provider chain:** Settings → AI ordered chain of saved profiles tried on timeouts, rate limits, context overflow, provider/API and network errors with a visible `Fallback model: switching from … to …` log line and last-switch display; cancellation and invalid prompts never switch and the working fallback stays for the rest of the run.
- **Checkpoints & rewind timeline:** **Timeline…** next to Revert opens per-project checkpoints recorded after each Edit/Fix prompt and each mutating workspace tool step, with Preview Diff, Restore to Here (reverts newer backups, keeps checkpoint changes, restores `.iosproject` snapshot, transcript and Xcode project) and Restore & Fork Prompt (puts the earlier prompt back in the editor / clipboard).
- **Background sessions & notifications:** builds and Create/Edit/Fix with AI are tracked in SQLite with status, summary and secret-redacted output tail; macOS notifications on completion/failure/cancel open the session result sheet on click; Settings → Automation lists sessions with View Result/Clear Finished, interrupted tasks are marked on next launch, and tasks keep going while pages switch or the main window closes.
- **Help & docs:** Automation Help covers permission rules/auto mode and background sessions; AI Settings Help covers the fallback chain; Edit with AI Help covers the checkpoint timeline. **1112 tests pass.** Version 0.96.0 (142).

### 🆕 Version 0.95.0 — OpenAI-compatible provider setup and live Codex usage refresh

- **OpenAI-compatible providers card:** new section in **Settings → AI** to add any OpenAI-compatible server or gateway (LM Studio, Ollama, vLLM, llama.cpp, LiteLLM, Azure-style proxies, hosted gateways) with a Display name, Base URL and optional API key.
- **Retrieve Models:** one button calls `GET {Base URL}/models` with the endpoint Bearer key, shows how many models were returned, caches the list per endpoint URL in SQLite and fills the Model picker (you can also type a model ID). **Add Provider / Save Changes**, **Edit**, **Delete** and **Use with AI** manage saved endpoints; **Use with AI** activates the provider/model, saves it to **Saved provider & model choices** and refreshes the model list.
- **Separate keys per endpoint:** OpenAI-compatible keys are stored in the protected SQLite `tokens` table under `custom|<Base URL>`, so multiple compatible servers can keep different keys even when they share model IDs. The legacy Custom key still works as a fallback.
- **Custom profile names:** saved profiles for custom endpoints now show the provider name (for example `LM Studio · llama3.2`) in AI Settings and prompt pickers.
- **Codex usage refresh on open:** opening Settings → AI (or invoking AI Settings again) refreshes Codex sign-in status and live-fetches the 5-hour session and weekly usage windows automatically; cached bars show immediately, Refresh usage and Sign out stay available, and failed refreshes keep the last known values with an error message.
- **Help & docs:** AI providers help now covers the OpenAI-compatible setup step by step, per-endpoint keys, model retrieval/caching and Codex auto-refresh. **1079 tests pass.** Version 0.95.0 (141).

### 🆕 Version 0.93.1 — Return to a running build from Help or About without UI corruption

- **Open Help/About during a build:** the running build, Fix with AI or verification keeps going while Help/About covers Build & Install; closing Help/About (Close or Start) returns to the same running task instead of resetting it.
- **Fixed title-bar overlap:** removed the `.ignoresSafeArea()` window background from About and stopped stripping the window styleMask/toolbar in the size lock. The window now explicitly restores a visible, opaque title bar and fixed content size after page switches, so “iOS Build Assistant” no longer overlaps the Build & Install header or leaves content under the title bar.
- **Help updated:** Build & Install Help explains what happens when opening Help or About while a build is running.
- **Tests:** 1067 tests pass. Version 0.93.1 (139).

### 🆕 Version 0.87.0 — Per-project MCP servers and Agent Skills (New Project & Edit with AI)

- **Per-project MCP & Skills activation:** global Settings → MCP and Settings → Skills stay the defaults, but every project can override them. Open the **MCP & skills for this project** card in New Project and Edit with AI and press **Configure for This Project…**.
- **MCP servers per project:** toggle **Use MCP servers in this project** and each server independently — enable a server disabled globally, disable one enabled globally, or press **Use global** to follow the global setting again. The project master switch makes automatic MCP context, MCP agent tools and `@mcp:` mentions skip MCP for that project; a server turned off for the project is skipped even if mentioned. Global MCP settings are never changed.
- **Skills per project:** toggle each Agent Skill for the project — globally disabled skills can be turned on for one app and globally enabled skills can be turned off. A project-off skill is excluded from automatic injection and `/skill-id` / `@skill-id` mentions for that project; project-on skills apply automatically (DeepSeek-only skills still follow the provider/model rule). **Use global** per row and **Reset to Global Settings** clear overrides.
- **Persistence:** overrides live in SQLite under `project.agentOverrides.<folder-hash>` for existing projects, are saved immediately by the sheet, stored with New Project drafts/autosave until creation, restored on Edit with AI/Fix with AI, and copied when duplicating a project. Agent output logs project-disabled skills/servers and MCP master state before each run; Fix with AI and Verify with Terminal use the same project switches.
- **Sequential Thinking built-in:** added the official Sequential Thinking local stdio MCP server (`npx --yes --package @modelcontextprotocol/server-sequential-thinking mcp-server-sequential-thinking`) as a built-in disabled preset, seeded once on existing installations without touching other servers or tokens, plus a **Sequential Thinking** one-click local preset. It appears in Settings → MCP with an `HTTP`/`Local stdio` badge, starts only on demand and can be toggled globally or per project.
- **About screen refresh:** the artwork is smaller so more room goes to the product story — Free & open source · MIT, Bring your own AI key and No account · no telemetry pills, a fuller description of the free MIT license, local owner-only data and native SwiftUI Apple Silicon build, plus Website, GitHub and Help links.
- **Docs and tests:** Help topic MCP, Skills & External Agents gained a Per-project MCP & Skills section with a screenshot; New Project, Edit with AI and Settings & Database topics, README and website updated. 978 tests pass including per-project override round-trip, global isolation, MCP tool eligibility, skill filtering/invocation, draft persistence and duplicate copying; Debug/Release builds have zero source warnings. Version 0.87.0 (129).

[Full release history in CHANGELOG.md](CHANGELOG.md)

---

## ✨ At a glance

| 🧰 Tool check | 🏗 Build | 🔐 Sign | 📤 Export | 📲 Install |
| :--- | :--- | :--- | :--- | :--- |
| Required vs optional tools, with inline install actions | Release / Debug, configurable minimum iOS version | Automatic team signing or manual `.mobileprovision` profiles | Development, Ad Hoc or App Store Connect `.ipa` | Simulator with `simctl`, paired devices with `devicectl` |

- **Devices & Simulators:** open **Devices & Simulators…** from the Environment bar or Start Here hub to inspect available iOS Simulators and paired devices, boot or shut down simulators, erase a simulator after confirmation, uninstall an installed app to clear stale data or SpringBoard icon caches, open its App Data or capture a screenshot, and follow live unified console logs with optional process/bundle and text filters.
- **Fast Simulator Debug builds:** with Destination **Simulator** and Configuration **Debug**, tick **Fast Simulator Debug build (skip archive)** (on by default, saved in SQLite) to run `xcodebuild build` directly into a per-run `DerivedData` folder and install the built `.app` with `simctl` — no `.xcarchive` or IPA/export packaging. Turn it off when you need an archive for inspection; Release Simulator builds still archive normally.
- **Simulator quick actions after install:** the Build Log header and bottom bar offer **Screenshot**, **Edit with AI from Screenshot…**, **App Data**, **Reset App** (uninstall/reinstall/launch a clean sandbox for onboarding and permission tests), **Simulate Event…** and **Verify UI**. **Simulate Event…** sends a test push notification (`xcrun simctl push` with title, body, optional badge and merged custom top-level JSON; `.apns` file ≤ 4096 bytes) or opens a deep link / Universal Link (`xcrun simctl openurl`) with the URL pre-filled from detected `CFBundleURLSchemes` or Associated Domains.
- **Optional AI Verify UI in Simulator:** launches the installed app on the Simulator, captures a local screenshot for on-device Vision OCR (the screenshot is never uploaded), converts visible text/controls into a compact numbered snapshot (max 80 elements), checks recent crash logs and asks the selected AI provider/model or External Agent to judge the snapshot against the project's stored `<plan>` checklist (from Create/Edit with AI). A pass/fail report card with summary, issues, **Copy Report** and the compact snapshot appears in the Build Log and agent output; **Stop** cancels.
- **App Store ASO package and uploader:** `docs/app-store/` contains ready-to-paste App Store Connect copy for en-US and nl-NL (`ASO.md`, `metadata.json`), six 2880×1800 RGB macOS marketing screenshots, a 1024×1024 RGB app icon and `scripts/check_app_store_assets.py` to validate character limits, opaque RGB PNGs and dimensions. **Settings › Publish → App Store listing (ASO) upload** validates that package and pushes app name/subtitle, description/keywords/promotional text/What's New and `APP_DESKTOP` screenshots to the latest editable version of an existing App Store Connect app record using the saved API key; the same flow is available via `--check-app-store-listing <folder>` and `--upload-app-store-listing <folder>`.
- **Session memory across runs:** Settings → Automation → Session memory captures project conventions, tasks, build results and compiler fixes locally, optionally distills up to 5 higher-level lessons after each AI run with the same provider/model, and recalls the most relevant memories into the next prompt with a visible `Recalled N session memories` log line. The Memory Center supports semantic + keyword search, scope filters, pin/add/edit/delete, superseded history, JSON export/import and clear all; secrets are redacted and project lessons stay project-scoped.
- **Subagents & live steering:** workspace-tool runs expose a read-only `delegate_subagent` child agent and a **Steer the agent while it works** queue in Create/Edit/Fix with AI; follow-ups are injected at the next tool/model step without restarting.
- **Plan-only and editable plans:** optional Plan-only mode previews the plan and files without writing; the approval dialog lets you edit the plan before approving.
- **Tools tab (Settings → Tools):** Doctor diagnostics, portable preset bundles (commands + hooks + rules, built-in build/test-before-finishing preset), MCP prompts discovery importing `/mcp-…` commands, active instructions/context inspection, unused Swift dry-run/backup/undo cleanup, and project slash commands saved under `.iosbuildassistant/commands/*.md`.
- **Plain-language Help + PDF:** Start Here guide for non-programmers, Tools Help topic, and **Save Complete Help as PDF…** exporting every Help topic into one A4 PDF.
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
  <img src="docs/screenshots/new-project.png" alt="New iOS Project page with autosave status and Save/Load buttons, HelloWorld example filled in, Saved icons button, accepted app icon preview on dark and light backgrounds marked Accepted · saved, AI builder prompt, Agent output restoring skills/MCP and saving the icon, and Ready to create with AI status" width="860">
</p>

<p align="center"><sub><b>Create a project without Xcode.</b> Press <b>HelloWorld example</b> to fill the app name, a short HelloWorld prompt, the icon description and the free icon generator, or type your own. Set the initial version, preview and accept the app icon, and check the preview, bundle ID and scaffold folders before a single file is written. Work autosaves continuously (header shows the save time) and restores when you return or relaunch; <b>Save</b>/<b>Load</b> add named <code>.iosproject</code> files.</sub></p>

<p align="center">
  <img src="docs/screenshots/adapt-project.png" alt="Adapt Existing Project page with Create New / Adapt Existing switch, loaded AdaptDemo project showing its standard app icon, bundle ID, iOS 18+, iPhone + iPad, version 1.0.0, Swift source files and an AI change request prompt for adding a Leaderboard or changing the icon" width="900">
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
  <img src="docs/screenshots/help.png" alt="Built-in Help Center showing the Agent Terminal topic with approval rules, persistent session details and Version 0.84.0 (125) footer" width="620">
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
dist/iOS-Build-Assistant-1.0.0.dmg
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
  Tests/quota_tests.swift App/UnitTestSupport.swift App/AIProvider.swift App/SettingsDatabase.swift App/ModelCatalogCache.swift App/ModelCatalog.swift App/AIProfiles.swift App/SkillsStore.swift App/TierSwitch.swift App/AppPermissions.swift App/AppleCapabilities.swift App/AppIconGenerator.swift App/ReferenceImage.swift App/ProjectDraft.swift App/ProjectFileStore.swift App/SavedIconStore.swift App/ProjectContextCache.swift App/CodexCLI.swift App/CodexOAuth.swift App/ExternalAgents.swift App/ExternalAgentRunner.swift App/Pipeline.swift App/DeviceManager.swift App/BuildEntitlementRepair.swift App/MCPServers.swift App/SwiftPackages.swift App/GitHubPublisher.swift App/CodeDiff.swift App/LocalGitHistory.swift App/HelpMarkdown.swift App/PromptFileLoader.swift App/AppTheme.swift App/AppStoreConnect.swift App/ProjectBackupStore.swift App/AgentEditBackup.swift App/AgentWorkspaceTools.swift App/MCPAgentTools.swift App/AgentTerminal.swift App/AgentTerminalTranscript.swift App/AgentToolRuntime.swift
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
