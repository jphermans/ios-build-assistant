<p align="center">
  <img src="docs/banner.png" alt="iOS Build Assistant — build, sign, export and install iOS and iPadOS apps from a native macOS app" width="100%">
</p>

<p align="center">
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

## ✨ At a glance

| 🧰 Tool check | 🏗 Build | 🔐 Sign | 📤 Export | 📲 Install |
| :--- | :--- | :--- | :--- | :--- |
| Required vs optional tools, with inline install actions | Release / Debug, configurable minimum iOS version | Automatic team signing or manual `.mobileprovision` profiles | Development, Ad Hoc or App Store Connect `.ipa` | Simulator with `simctl`, paired devices with `devicectl` |

- **New Project…** creates a SwiftUI scaffold — `App/`, `Models/`, `Views/`, `Components/`, `Store/`, `Resources/` — and an `.xcodeproj` in a full-window page over Build & Install, then loads it for building. New Project, App Settings, AI Settings, Help and About all open in the one main window, so Command-Tab always shows a single iOS Build Assistant window.
- **AI builder (BYOK):** add an app idea and a coding agent writes a multi-file SwiftUI app using your own provider, model and API key. The workflow is plan-then-build: the model first returns a short `<plan>` checklist (shown in Agent output), then the app files; the files are validated and checked with `swiftc -parse`, and syntax errors are sent back to the model for repair. **Agent memory** in AI Settings stores your project notes/preferences and short summaries of recent successful apps (never source files or tokens) and injects them into later prompts. Tokens live in a protected owner-only file. Model lists come live from the provider after a valid token is entered — OpenAI, Anthropic, Google Gemini, OpenRouter, xAI, Groq, NVIDIA NIM, Mistral AI, DeepSeek, Together AI, Cerebras, SambaNova, Fireworks AI, Nebius, Moonshot, Alibaba Qwen, Zhipu AI (Z.ai), Cloudflare Workers AI, Cohere, Hugging Face Inference, SiliconFlow or a custom endpoint — never from a hardcoded list, and only coding-capable models are shown.
- **Free model quota switching:** when a free model runs out of tokens (OpenRouter `:free` daily/minute pool, Retry-After/X-RateLimit-Reset, 402 credits, daily quota), the app records the reset time, shows a warning icon before exhausted model names, and automatically switches to the next free model with tokens. Google Gemini is included as a free-tier provider (save its API key in AI Settings) and is checked before any paid tier. When the current provider has no free tokens left, it switches to another free-tier provider with a saved API key (Google Gemini, Groq, Cerebras, Mistral, NVIDIA NIM, SambaNova, Nebius, Qwen, Zhipu AI (Z.ai), Cloudflare Workers AI, Cohere, Hugging Face Inference, SiliconFlow or OpenRouter) — and this other-provider free sweep always runs before a paid tier is offered, even when automatic cross-provider switching is off.
- **Paid tiers with consent:** if every free model and other free-tier provider is out of tokens, an alert asks whether a paid tier may be used and a picker lets you choose. Add one or more paid provider/model tiers in **AI Settings › Paid tiers** (choose provider, type or load a model ID, Add; reorder with arrows; remove). The picker offers configured tiers in order; tiers without a saved API key are skipped and logged. Without configured tiers the app falls back to detecting paid models from providers with saved keys. Paid models are never used silently and the choice applies only to that generation; paid tiers store no API tokens.
- **MCP servers (Context7 and DeepWiki built in):** the **MCP** tab in Settings includes two built-in servers, each with an enable/disable switch (both start off, opt-in): **Context7** (`https://mcp.context7.com/mcp`, optional API key) and **DeepWiki** (`https://mcp.deepwiki.com/mcp`, free and keyless). DeepWiki asks `ask_wiki_question` (falling back to `read_wiki_contents`/`read_wiki_structure`) about a GitHub repository mentioned in your prompt as `owner/repo` or a github.com URL. You can also add more remote Streamable HTTP MCP servers with their own optional tokens. Enabled servers are queried automatically during Create with AI and added to the agent prompt as reference context; mention `@mcp:deepwiki` or `@mcp:context7` to use one server for a single run.
- **Agent Skills (`SKILL.md`):** a **Skills** tab in Settings manages reusable `SKILL.md` files (YAML frontmatter + Markdown instructions) stored in `~/Library/Application Support/iOS Build Assistant/Skills/<id>/SKILL.md`. Create, edit, import and delete skills; toggle them on or mention one with `/skill-id` or `@skill-id` in the app prompt. Enabled skills are injected into the coding agent's system prompt and logged in Agent output. Three built-in starter skills ship: **iPhone Duo & Adaptive Layout** and **Accessibility & VoiceOver** (enabled) and **SwiftData Persistence** (opt-in). MCP servers can also be chosen per run with `@mcp:server-id` (or `/mcp:server-id`); a **Mention…** menu in the AI builder inserts both kinds of mentions and the prompt panel shows the active ones.
- **iPhone Duo ready generated apps:** every generated app is instructed to use adaptive SwiftUI layouts for Apple's foldable iPhone Duo and all iPhone/iPad sizes — no hard-coded screen dimensions, size-class/geometry-driven compact and multi-column layouts, preserved state across folding/unfolding/resizing/rotation, safe-area and hinge-safe controls, and adaptive navigation. The core rules are always in the system prompt; the **iPhone Duo & Adaptive Layout** skill adds the detailed checklist.
- **Free iOS 26 app icon generator with preview & approval:** New Project has an **App icon description** field and **Generate app icon with free image generator** toggle. Press **Preview icon** to generate a 1024×1024 opaque sRGB PNG with the free, keyless Pollinations image service and inspect it with the iOS squircle mask on dark and light backgrounds. If Pollinations is unavailable, fails or is rate-limited, the app automatically falls back to the free anonymous **AI Horde** image service — still no account, no provider key and no AI tokens; Agent output names the service used. Nothing is saved until you explicitly choose **Use icon**; choose **Regenerate** for a new variation or **Keep current** to skip the custom icon. **When no icon is selected, generated or supplied (Keep current, generator off, or an invalid icon file), the app bundles and writes the standard app icon `App/Resources/DefaultAppIcon.png` (dark-slate iOS device with terminal prompt, same artwork as `Tools/icon-master-1024.png`) as `AppIcon-1024.png` with `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`** — so every created project still gets a proper iOS 26 icon. The clean asset catalog fallback is kept only if that bundled resource is missing.
- **Saved app icons for later use:** choosing **Use icon** also saves the accepted icon (PNG + app name, description, variation, date) under `~/Library/Application Support/iOS Build Assistant/SavedIcons/<id>/`. Press **Saved icons** in the App icon preview header to browse, apply, or delete saved icons without regenerating them. Once an icon is accepted it stays selected when the app name, icon description, or any other setting changes; press **Preview icon** or **Regenerate** only when you want a fresh icon.
- **Continuous autosave of New Project work:** the New Project page autosaves to `~/Library/Application Support/iOS Build Assistant/Autosave.iosproject` about a second after every change (header shows the autosave time). It restores fields, destination, debug devices, AI prompt, icon description, generated icon preview/decision, used Agent Skills (full skill snapshots), enabled MCP servers and MCP master switch, the AI provider/model selection and the Developer identity snapshot (name + logo PNG; never API tokens) when you reopen New Project or relaunch the app. The autosave clears after a project is created successfully; named `.iosproject` Save/Load files remain available.
- **Configurable initial version:** New Project has an **Initial version** field (default `0.1.0`, with `0.1.0` / `0.5.0` / `1.0.0` presets). It validates `MAJOR.MINOR` or `MAJOR.MINOR.PATCH`, writes `MARKETING_VERSION` in `project.yml` and keeps `CURRENT_PROJECT_VERSION: 1`; CLI create hooks accept an optional `--version` while staying backward compatible.
- **Save / Load project drafts (`.iosproject`):** **Save** in the New Project header writes the whole draft — app name, organization, minimum iOS, initial version, device support, destination, AI prompt, icon description, icon generator setting, any generated icon preview with its Use icon / Keep current decision, used Agent Skills snapshots, enabled MCP servers, the MCP master switch, the AI provider/model selection (never API tokens) and Developer identity (name + logo PNG snapshot) — to a versioned JSON `.iosproject` file. **Load** restores every field, the embedded preview, used skills, MCP servers, AI provider/model selection and Developer identity (writing the logo back to Application Support) so you can resume the project later. Files from a newer format version or with invalid values are rejected with a clear message.
- **Icon-preview persistence and safe fallback:** accepted icons are saved for later use and are never cleared just because another field changed; changing the app name, icon description or other settings keeps the accepted icon selected, and **Saved icons** lets you reuse a previous icon in later drafts without regenerating it.
- **Appearance:** System, Light or Dark from App Settings, applied immediately to every page and remembered.
- **Developer identity:** App Settings has a compact **Developer** name field and **Developer logo** picker (PNG/JPG) with preview, Replace and Remove. Both persist across launches; the logo is normalized to PNG (max 1024 px) and stored in `~/Library/Application Support/iOS Build Assistant/Developer/DeveloperLogo.png` — never in UserDefaults, generated project files or logs. Both are included in named `.iosproject` drafts and the New Project auto-save.
- **Step-by-step Build setup:** Build & Install opens with a calm **progress wizard**: Environment status at the top, then Project → Build → Signing & export (skipped for Simulator) → Output, install and build. One large card asks only the current step, Back/Continue moves through the flow, the last card shows your choices and the Build button, and the Build Log takes over after starting with a **Change setup** button.
- **Step-by-step New Project & Adapt wizards:** the New Project page now opens as a calm step wizard with a progress bar, Back / Continue and a final review card, matching Build & Install. **Create New:** 1 App (name, organization, bundle ID, optional free icon generator) → 2 AI (idea prompt, skills, MCP, provider/model) → 3 Target (device support, iOS target, initial version, folder) → 4 Review & create (summary + Create Project / Create with AI). **Adapt Existing:** 1 Project → 2 Change → 3 Icon → 4 Review & apply (summary + Apply Changes). The live project preview stays alongside each screen.
- **Edit with AI — iterative project edits (in place):** Build & Install has an **Edit with AI…** button in the header and next to the loaded project in the wizard. It opens the single-window Edit with AI overlay (⌘W / Cancel closes back to Build & Install). New Project also has a **Create New / Edit with AI** switch. Load an existing `.iosproject`, `.xcodeproj` or `.xcworkspace`, then ask for a change — for example “Add a Leaderboard screen with local high scores” — and the agent receives the existing Swift sources with instructions to keep the original concept, screens and features. It returns only new or changed complete files; every path is validated, `swiftc -parse` runs before writing, overwritten originals are snapshotted under `~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/`, XcodeGen refreshes the project and a failed refresh rolls everything back. **Revert Last AI Edit** restores overwritten files, removes newly created files, refreshes the Xcode project and marks the backup reverted. You can also generate and accept a replacement icon and press **Apply Changes** without a prompt to change only the icon; the Builder reloads schemes after an edit. Use **Open in Build & Install** afterwards. Re-enter Edit with AI with another prompt to refine the app iteratively.
- **Readable Help with screenshots:** Help keeps the sidebar titles compact while topic body text is larger (14.5 pt, extra line spacing) and includes illustrative screenshots under Quick start, New project, AI Settings, Free quota, App icon generator, MCP, Skills and Signing. Topics were reviewed against the current app: Edit with AI terminology, Fix with AI guidance, deduplicated Signing, accurate Privacy wording and icon repair notes.
- **Clear Build call to action:** on the final Build & Install review step a prominent “Ready to build” banner appears with a large pulsing hammer icon and **Build Now** button; the footer **Build** button is larger with a hammer icon, bold label, accent glow and default Return shortcut when the project and options are ready (for example right after Create with AI).
- **App icon repair for existing projects:** generated projects from older versions could have `ASSETCATALOG_COMPILER_APPICON_NAME: ""` in `project.yml` (and sometimes no `AppIcon.appiconset`), so the generated or standard icon was written but never shipped. Loading a project in Build & Install, or applying an Edit with AI, now repairs this automatically: `ProjectCreator.repairAppIconSetup` writes the bundled `DefaultAppIcon.png` into the catalog's `AppIcon.appiconset` when missing/invalid and `enableAppIconSetting` restores `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`; XcodeGen then refreshes the project. Valid custom/generated icons are untouched. Verified on repaired copies of existing projects (compiled app Info.plist now has `CFBundleIconName = AppIcon`). Headless check: `--repair-app-icon <folder>`; `Tests/new_project.py` covers it.

- **Fast/Heavy Model Task Routing:** AI Settings gains an optional **Fast Helper Model** (provider + model picked from live loaded coding models, or type a model ID; Clear disables it; validated against saved API keys or keyless Custom endpoints and shown with FreeQuota marks). Helper tasks: initial `<plan>` checklist during Create with AI, targeted `swiftc -parse` syntax repairs, single-file Fix with AI compiler repairs, and small localized Edit with AI changes when **Use helper for small Edit with AI changes** (default on) is enabled — prompts under ~180 chars without multi-screen/database/SwiftData/navigation/architecture keywords, or targeting ≤2 small Swift files. Full multi-file generation and complex edits stay on the primary model / free-model router / paid tiers. Helper 429/402/unusable-output failures are marked in FreeQuota and fall back seamlessly to the primary model. Live agent output logs `Routing: <plan> via Fast Helper`, `Routing: Small edit via Fast Helper`, `Routing: Complex edit via Primary`, `Routing: Code generation via Primary`, single-file repair and fallback lines; `--print-ai` prints the helper configuration. Settings persisted in non-secret `AISettings` JSON (`helperProvider`, `helperModelID`, `helperBaseURL`, `routeSmallEditsToHelper`; tokens stay in `ai-tokens.json`). Tests cover persistence, classification, `<plan>`/syntax-repair/small-edit/single-file routing and 429 fallback.
- **Free-only AI Settings, separate Paid Models view, strict paid approval (0.29.0):**
  - Creating, editing or fixing an app now uses only free providers and free models automatically. `FreeModelRouterStore.freeFirstEnabled` is enforced for free providers/models; auto candidates contain only free routes; `nextRoute` and `freeFallbackBeforePaid` skip non-free candidates. A paid selected primary model is never used silently: after the free pool is exhausted, `CodingAgent.offerPaidTier` must show the approval prompt with the selected paid primary option prepended (note “Selected primary model (paid — requires your approval)”) and all configured paid tiers after it. Paid approval is required every time; the old automatic paid fallback branch was removed (setting ignored), and no approval UI means no paid call. Fast Helper resolution rejects non-free helper models with a clear reason.
  - AI Settings is now free-only: provider picker lists only free-tier providers (+ Custom local endpoint); model lists, model picker, router list and helper model list only include free models (FreeLLMAPI catalog/provider pricing flags); opening with an older saved paid primary provider migrates the draft to a free provider (preferring one with a saved key) and free model; Save refuses non-free models.
  - `App/PaidModelsView.swift`: complete separate **Paid Providers & Models** view opened from AI Settings (Open Paid Models…) and described in Help — ordered paid tiers manager, add provider/model (type or load paid models using saved key), reorder/remove, missing-key warning, explicit note that paid models always require approval and that AI Settings has no paid providers/models.
  - Free Router view: automatic paid toggle removed; replaced by an explicit "Paid models always require approval" notice. Help/README updated.
  - Model type labels (`ModelCategory` Code/Image/Other): `ProviderModel.category` set by `ModelCatalog.classifyCategory(id:name:description:)` (image signals take precedence over chat-family names; coding families/coder-tuned models = Code; unknown = Other). AI Settings model picker shows CODE/IMAGE/OTHER badges plus an All types / Code / Image / Other segmented filter; helper model menu appends the type; Free Router ranked pool shows the badge; AI Settings refuses to save Image models for coding (clear message), helper and coding lists exclude Image models.
  - Tests updated: configured paid tier requires approval even when old auto-paid preference is on; paid selected primary requires approval after free candidates fail; approval prompt lists the selected paid primary first; free-only helper rejection; Code/Image/Other classification and ProviderModel category default.
- **All FreeLLMAPI chat providers + free-only catalog + All Providers & API Keys page (0.28.0):**
  - `AIProviderKind` expanded from 22 to 91 providers: 69 new OpenAI-compatible chat gateways ported from `server/src/providers/index.ts` (B.AI, AnyAPI, PowerTokens, cheapllm.shop, TokenReply, AMD Radeon Cloud, Ollama Cloud, Kilo Gateway keyless, LLM7, OpenCode Zen, OVH AI Endpoints keyless, Agnes AI, Reka, Routeway, BazaarLink, AINative Studio, Aion Labs, Requesty, NavyAI, NaraRouter, SEA-LION, OrcaRouter, UnoRouter, xKiro, ModelScope, Baidu Qianfan, Volcengine Ark, LongCat, iFlytek Spark, LLM.kiwi, SilvR AI, Speka, Kenari, KiosAPI, Typhoon, Plugsky, Inferbase, SimpleLLM, LLMTR, Gizmo, BlockRun, nabh.cloud, Zro, ElectronHub, Experiential Labs, Router9, Septor Labs, CLōD, Lucidity Composite, Api.Airforce, DreamPrompting, Waterfall, Logfare, IteraCompute, FreeModel, FreeInference, MegaNova, VoidAI, Munito AI, Kado, Moondream, Pollinations, AI Horde keyless anonymous, Nutrient, Meldport, onomeo, APINex, BeatAPI, BlazeAPI) with base URLs, keyless handling, anonymous AI Horde token, gateway-required headers (Routeway/Navy User-Agent, Meldport funding), free-tier flags and live `/models` loading. Non-chat FreeLLMAPI media/search/TTS/vision providers and non-OpenAI-protocol adapters (Puter, Aclide/Sail Responses API, JamAI, HF Spaces, Apify) are documented exclusions.
  - `App/FreeLLMCatalog.swift`: syncs FreeLLMAPI's signed monthly free catalog from `https://api.freellmapi.co/v1/latest` (Ed25519 signature verified with CryptoKit against the published key, cached 12h in UserDefaults `ai.freeLLMCatalog.v1`, force refresh on demand). Only catalog-listed free models are treated as free for mapped providers — model picker free flags (`ModelCatalog.freeInfo`), Free models only, helper resolution (`HelperModelResolver.looksFree`), configured router lists, same-provider auto discovery and cross-provider fallback all filter to catalog IDs. The catalog's monthly budget labels are parsed (`parseBudgetLabel`, ported from FreeLLMAPI's `parseBudget`: ranges, K/M, daily ×30, ignoring request counts/credits) and feed `FreeTierBudget`/headroom; limits and catalog version/counts are shown in the Free Router view. Fallback to provider pricing and explicit `:free`/`-free`/`auto:free` markers when a provider has no catalog rows; never auto-treats unknown models as free.
  - `App/ProviderKeysView.swift`: complete searchable **All Providers & API Keys** page (opened from AI Settings and Free Router) listing every provider with base URL, saved-key fingerprint (last 4 chars only; stored keys are never displayed), catalog free-model count and soft monthly budget, a SecureField to enter/replace a key, and Save/Clear writing only to the protected owner-only `ai-tokens.json`; keyless providers marked NO KEY. Settings and Free Router buttons added.
  - Tests: 91 providers metadata/keyless/headers, catalog budget parser, catalog free-ID mapping/headroom/catalog-managed free flags, helper catalog filtering, plus existing router/health/usage/cancellation suites. Quota tests compile list now includes `App/FreeLLMCatalog.swift`.
- **Free-first smart router + complete Free Router view + token usage dashboard (0.28.0):** ported core routing ideas from FreeLLMAPI into Swift/SwiftUI without external services.
  - `App/FreeSmartRouter.swift`: `FreeModelRouterStore.freeFirstEnabled` (default on), `FreeUsageStore` (monthly prompt/completion/total tokens, request counts, daily buckets, conservative soft monthly budgets per provider, headroom guardrail ramping from 75% usage to a 0.35 floor, `.freeUsageChanged` notifications, UTC month reset), `FreeModelHealthStore` (success/failure counts, average successful latency, failure/429 penalties with 2-minute decay ×1, max 10, success reduces penalty, neutral 0.5 prior for untried models, combined score `(0.65·reliability + 0.35·speed) × headroom × rateLimitFactor`), and priority-preserving candidate sorting.
  - `CodingAgent`: free-first preflight tries the ranked free pool across all saved-key free-tier providers before a paid primary; auto-discovers up to 6 free models per provider (configured router models first); appends a paid selected primary as last fallback after free candidates; logs `Router: smart free pool ranked N free candidates — #1 … (score, reliability, speed, headroom)` and `Router: free-first pool selected … before paid primary …`; records health, latency and estimated token usage after every successful request (including Fast Helper) and failure penalties on errors; paid tiers can be used automatically only when `PaidTierStore.autoAfterFreeEnabled` is on and configured tiers exist.
  - `App/FreeRouterView.swift` + **Open Free Router…** button in AI Settings: complete sheet with simple toggles (free-first pool, cross-provider, auto-switch, automatic paid fallback), live Token usage dashboard (used vs estimated free capacity, remaining, % bar, requests, input/output tokens, success rate, average reply, free models ready, last-7-days bar chart, per-provider usage/requests/success/latency), connected free provider pool, ranked free models with score/reliability/speed/latency/samples/month usage/cooldown status, ordered paid tiers with add/load/move/remove and missing-key warnings, reset health/usage and quota marks. Honest note: FreeLLMAPI's 10.1B tokens/month is aggregated across ~87 providers/1,313 endpoints; this app supports 21 providers, with conservative soft budget estimates.
  - Tests: health score prior/success/failure/429 penalty/decay/sorting, monthly usage tracking/headroom/month reset, paid selected model using free-first pool, and opt-in automatic paid fallback without prompting. Quota tests compile list now includes `App/FreeSmartRouter.swift`.
- **NVIDIA NIM 404 “page not found” fix (0.27.1):** NVIDIA's `/models` catalog lists non-chat models such as `nvidia/nemotron-3.5-decision-8b` (only `/v1/decisions` and `/v1/systemone`). Model listing now drops entries whose `supported_endpoints` lacks `/chat/completions` and NVIDIA decision/embedding/safety/calibration/detector/translate models, so they no longer appear in primary or Fast Helper pickers. `AISettings.helperValidationError` rejects a typed non-chat helper, `HelperModelResolver.resolve` skips a previously saved non-chat helper with a clear reason (no 404 request; primary fallback), and Settings refuses to save a typed non-chat primary model. `AgentClient.errorMessage` explains HTTP 404 page-not-found (choose chat model; base URL must end in `/v1`), and `FreeQuota` marks plain-text 404 page-not-found as model-unavailable so it is not retried forever. Tests cover NVIDIA endpoint filtering, helper validation/resolver skip and 404 categorisation.
- **Stop long-running AI requests:** a red **Stop** button appears in the New Project footer (replacing disabled Cancel while busy), in the **Live agent output** header, and beside **Fixing with AI…** in Build & Install. Stopping cancels the Task/URLSession request immediately, and CodingAgent/AgentClient treat cancellation as a first-class stop (`CancellationError`): no quota mark, no timeout cooldown, no routing/failover to another model or provider, and no partial AI files are applied. Status shows “Stopped by user.”; paid-tier prompts are dismissed when stopping New Project. Fast Helper and Fix with AI requests cancel the same way. Tests cover cancelled request stopping immediately without failover or quota marks.
- **Built-in reference app inspector:** `App/BinaryInspector.swift` provides deterministic, read-only analysis of `.ipa`, `.app`, `.framework` or Mach-O inputs using Foundation.Process (unzip IPA to a temporary folder with guaranteed cleanup, Info.plist parsing, FairPlay `LC_ENCRYPTION_INFO_64`/`cryptid` check, `otool -L`, `nm -gU | xcrun swift-demangle`, `strings -n 6` filtered for URLs/API paths/JSON keys/views/error messages; non-Mach-O inputs are rejected with a clear unsupported-input error). `BinaryInspectionReport.formattedContext(maxCharacters: 7000)` produces a compact `=== REFERENCE BINARY ANALYSIS ===` Markdown block; the New Project AI step gains **Inspect Reference App (.app / .ipa)…** with status (app name + bundle ID), Clear button and live Agent output logs. `CodingAgent.generate/referenceAnalysisContext` injects the block with clean-room instructions (“functional reference only … @Observable, NavigationStack, iPhone Duo adaptive layout; do not copy protected assets or literal code”). Tests cover strict context budgeting, real `.app` Info.plist/linked frameworks/FairPlay cryptid 0, cryptid 1 parsing, reference prompt injection and logs.
- **Reliability fixes (0.26.1):** loading a `.iosproject` draft or autosave now keeps the configured Fast Helper model instead of resetting it to defaults, and switching from Edit with AI to Create New restores the autosaved draft and re-enables autosave. Reference binary analysis is sent only for Create New (no stale reference context in Edit with AI). The MCP client rejects JSON/SSE replies whose JSON-RPC id does not match the request and actually follows 404 `Location` session-endpoint redirects with a retry. Non-Mach-O reference inputs are rejected with a clear unsupported-input error, AI Horde job ids are percent-encoded instead of force-unwrapped, and a failed project write removes the partially created new folder so a retry is not blocked. `swiftc -parse` and provisioning-profile helpers drain/discard child output to avoid pipe deadlocks; paid-tier model loading and helper base-URL defaults use the current provider base URL. The documented quota test command now includes `App/BinaryInspector.swift` and covers JSON-RPC id mismatches, the 404 session redirect and non-Mach-O rejection.
- **Help: Where to get API tokens:** a separate Help sidebar page lists every provider’s name with a clickable link to its API-key/token page (OpenAI, Anthropic, Gemini, OpenRouter, xAI, Groq, NVIDIA NIM, Mistral, DeepSeek, Together, Cerebras, SambaNova, Fireworks, Nebius, Moonshot, Qwen/DashScope, Zhipu/Z.ai, Cloudflare Workers AI with `{account_id}` guidance, Cohere, Hugging Face, SiliconFlow, Custom) plus token-safety notes about the owner-only `ai-tokens.json` file and revoking leaked keys.
- **Five additional free-tier-capable providers:** Zhipu AI (Z.ai), Cloudflare Workers AI, Cohere, Hugging Face Inference and SiliconFlow. All use OpenAI-compatible `/chat/completions` + live `GET /models` with Bearer auth and owner-only token storage (`ai-tokens.json` account = provider raw name), coding-model filtering (embedding/audio/speech/image/video/rerank excluded), and are included in the automatic cross-provider free-tier sweep (`supportsFreeTierFallback`) before paid-tier approval. Zhipu AI (https://z.ai) and SiliconFlow (https://siliconflow.com) support **Free models only** for `$0`/Flash/free models; Cloudflare Workers AI (base-URL `{account_id}` placeholder; 10,000 Neurons/day), Cohere (trial tier) and Hugging Face Inference publish no per-model pricing, so they show the helpful note while still allowing any loaded model to be added to the free-model router. Provider picker base-URL hints and validation explain `{account_id}` for Cloudflare; tests cover metadata/base URLs/token accounts, Zhipu/SiliconFlow free flags, unpriced-router eligibility, and cross-provider sweep inclusion.
- **NVIDIA NIM free models filter:** NVIDIA's `/models` catalog publishes no per-model pricing/free flag, so the Free models only switch and free-model router list were disabled/empty for NVIDIA NIM. `AIProviderKind.catalogModelsAreFree` now marks NVIDIA NIM's free developer catalog as free (`ModelCatalog.freeInfo` returns `true` for NVIDIA), enabling the Free models only switch, showing all listed models as free, enabling **Add free model…** and the auto-switch router, and logging `Free models only — selected …` as expected. Other providers without pricing keep the non-guessing behaviour.
- **Structured request timeouts + 5-minute cooldown failover:** `AgentClient` configures 180 s request / 300 s resource timeouts for chat completions (request timeout explicitly applied to every `URLRequest`), while `/models` listing and token test calls use 25–30 s limits. URLSession timeouts (`URLError.timedOut` / `NSURLErrorTimedOut`) surface as `AgentError.timeout(RequestTimeoutInfo(provider:model:seconds:))` instead of an opaque “Could not reach the provider” error. `FreeQuotaStore` records network timeouts and HTTP 408/504 as a temporary **model-level** `timeout` cooldown (300 s, clock indicator, not provider-wide/24h). `CodingAgent` treats timeouts as routable, logs `Timeout from <provider>/<model> — marking 5m cooldown and switching to next route…`, immediately retries the next free model in the router, then cross-provider free-tier failover (and paid consent if configured), and throws the structured timeout when routing is off. Fast Helper timeouts record the cooldown and fall back to the primary model. Unit tests cover URLError.timedOut / NSURLErrorTimedOut, HTTP 408/504 cooldown expiry, structured AgentError.timeout, same-provider timeout failover, cross-provider timeout failover, and helper timeout fallback.
- **NVIDIA NIM timeout fix:** NVIDIA's edge proxy drops non-streaming chat completion requests after its idle timeout while free/reasoning models are still thinking (no bytes flow before the final answer), which surfaced as “The request timed out / Could not reach the provider” for every NVIDIA free model. `AgentClient.completeOpenAI` now sends `"stream": true` with `Accept: text/event-stream` for `NVIDIA NIM` and aggregates SSE `choices[].delta.content` chunks (`parseOpenAIStream`) instead of waiting for a single JSON response; non-NVIDIA providers keep the existing non-streaming path. The default session timeout was raised to 180 s per request and 600 s per resource for long multi-file generations. Tests verify NVIDIA requests send `stream: true` and parse SSE deltas, while DeepSeek/OpenAI-style providers still use normal JSON.
- **Automatic task-sized version bumps:** each applied Edit with AI task updates the project version: small/localized edits, icon replacements and Fix with AI repairs bump **MINOR** (e.g. 0.1.0 → 0.2.0); complex/multi-file or new-screen edits bump **MAJOR** (e.g. 0.2.0 → 1.0.0, resetting minor and patch). `ProjectVersionResolver.bump` computes the version; `ProjectAdapter.apply` writes it to `project.yml` (or `project.pbxproj` when there is no `project.yml`) before XcodeGen regenerates, so the preview and generated app use the new version; the `.iosproject` stores it (`versionBumpedForTasks`) and the change is backed up/revertible. Existing projects at the initial 0.1.0 with recorded adaptations are migrated once on open by replaying each task (minor for small edits, major for complex ones); tested with unit tests plus a real XcodeGen project fixture (0.1.0 → 0.2.0 migration, then major task → 1.0.0).
- **Editing keeps the current app version:** `ProjectAdapter.load` now reads `MARKETING_VERSION` from both `project.yml` and the generated `.xcodeproj/project.pbxproj`, choosing the newest valid version (for example 0.1.1 rather than a stale 0.1.0). When an existing `.iosproject` draft is loaded for Edit with AI, the live project version overrides the draft version, and `ProjectCreator.syncMarketingVersion` writes that current version back to `project.yml` before XcodeGen regenerates the project so the version is never downgraded.
- **Clean Project for a completely fresh start:** **Clean Project…** in the New Project header (with confirmation) resets all New Project fields, prompt, icon preview/selection and Agent output, clears `Autosave.iosproject`, and removes the saved app-icon library (`SavedIcons/`) and AI edit/fix backups (`Backups/`). App Settings (appearance, fonts, build behavior, developer identity), AI Settings/tokens, MCP/Skills and router/helper configuration are kept. The same action is available as **Clean Project Data…** in App Settings › Reset. Implemented in `App/ProjectDataCleaner.swift`.
- **Developer identity persistence & About-screen checkbox:** the Developer name (UserDefaults) and logo (`Application Support/Developer/DeveloperLogo.png`) persist across restarts until explicitly changed/removed in App Settings; restoring a draft/autosave with empty developer fields no longer erases them (`DeveloperIdentityStore.restoreFromDraft`). When an identity is saved, New Project shows a **Use developer identity in an About screen** checkbox; checked it automatically appends “Create an About screen with this identity and logo.” to the AI prompt (and works even with an empty app idea), persisted in the project draft/autosave. Tests cover empty-draft preservation and draft checkbox persistence.
- **Build destinations:** the Build & Install Destination picker offers **iPhone & iPhone Duo**, **iPad**, **iPhone & iPad** and **Simulator**; the first three use the generic iOS device destination (iPhone covers iPhone Duo; iPhone & iPad lists paired devices of both families for install) and Simulator skips signing. New Project device support uses the same labels.
- **Fix with AI when a build fails:** `xcodebuild` logs are parsed for Swift compiler `error:` diagnostics (file, line, optional column, message), filtered strictly to `.swift` files inside the loaded project (traversal, non-Swift, `build/`, `.build/`, `DerivedData/` and hidden paths excluded) and deduplicated. When a build fails with actionable errors, the Build Log shows a prominent **Fix with AI** button with an error-count badge next to **Change setup** and **Save Log…**. `CodingAgent.repairBuildErrors(...)` sends the exact diagnostics plus the project's Swift sources to the provider, reusing Agent Skills, MCP, memory, FreeModelRouter failover and paid-tier consent; results stream into the dark **Live agent output** console. Returned complete files (`===FILE: path===`) are path-validated, checked with `swiftc -parse`, backed up in `~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/`, written, and `xcodegen generate` refreshes the project. After applying: **Rebuild Now**, optional **Rebuild after fix** auto-build toggle, and 1-click **Revert AI Fix**. Tests cover compiler-error parsing/filtering/dedupe, mock repair diagnostics/source sending, validation, traversal rejection and backup restoration.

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
- **Live agent output console:** while the agent works, a dark terminal-style **Live agent output** console appears with a pulsing LIVE badge, running mm:ss timer, event count, numbered color-coded lines and a blinking cursor showing the current activity. It streams each step live — provider/model, endpoint, request, router/free-quota and MCP decisions, the agent's <plan> checklist, response size and time, Swift syntax check, validation, file list, writes and XcodeGen — and auto-scrolls. When idle it collapses to a compact last-line status; the app idea prompt (148 pt) and app icon description (3–5 lines) are larger multi-line fields.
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
  <img src="docs/screenshots/main.png" alt="iOS Build Assistant Build & Install progress wizard with Environment ready, step indicator Project, Build, Signing, Review and Open Project controls" width="900">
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
  <img src="docs/screenshots/settings.png" alt="AI Settings page in dark mode with App, AI, MCP and Skills tabs, loaded coding models from OpenRouter, Free models only enabled, the Free model router list and the API key panel" width="388">
  <img src="docs/screenshots/settings-light.png" alt="AI Settings page in light mode with App, AI, MCP and Skills tabs, the live model list, free-only filter, free model router and API key panel" width="388">
</p>

<p align="center"><sub><b>AI Settings: live coding models, free-only filter and free model router.</b> Choose a provider; load its real coding-capable model list with your token; filter to <code>$0</code> models where the provider publishes pricing; and put the free models you want into the router in your own order for automatic failover. App Settings, AI Settings, MCP and Skills are separate tabs in the same single window.</sub></p>

<p align="center">
  <img src="docs/screenshots/free-quota.png" alt="AI Settings showing a warning icon before a free model with no free tokens left, the cross-provider fallback toggle and a router list with a warning icon before the exhausted model" width="760">
</p>

<p align="center"><sub><b>Free quota switching &amp; cross-provider fallback.</b> The warning triangle before a model name means no free tokens are left until its reset time; exhausted models are skipped automatically and the agent can switch to another free-tier provider with a saved API key.</sub></p>

<p align="center">
  <img src="docs/screenshots/paid-tiers.png" alt="AI Settings Paid tiers panel with two configured NVIDIA NIM paid tiers, reorder and remove buttons, Add paid tier provider and model row, and the explanation that free tiers including Google Gemini are checked first" width="760">
</p>

<p align="center"><sub><b>Paid tiers in AI Settings.</b> Add one or more paid provider/model tiers (choose a provider, type or load a model ID, Add), reorder them with the arrows and remove them. All free tiers — including Google Gemini when its API key is saved — are checked before any paid tier is offered; configured tiers appear in the picker in this order.</sub></p>

<p align="center">
  <img src="docs/screenshots/mcp.png" alt="MCP Servers settings tab showing the built-in Context7 and DeepWiki servers with enable switches and Test buttons, the keyless DeepWiki description, Add server panel and how MCP is used" width="760">
</p>

<p align="center"><sub><b>MCP servers.</b> The MCP tab includes built-in Context7 (optional API key in the protected token file) and keyless DeepWiki (GitHub repository wiki Q&amp;A), each independently enabled or disabled, plus user-added remote Streamable HTTP servers with their own tokens. Enabled servers supply current docs to Create with AI.</sub></p>

<p align="center">
  <img src="docs/screenshots/skills.png" alt="Agent Skills settings tab showing the three built-in SKILL.md skills with enable toggles, ids, descriptions and Edit/Delete buttons plus New Skill and Import actions" width="760">
</p>

<p align="center"><sub><b>Agent Skills.</b> The Skills tab manages reusable <code>SKILL.md</code> files (YAML frontmatter + Markdown instructions) saved under <code>~/Library/Application Support/iOS Build Assistant/Skills/&lt;id&gt;/SKILL.md</code>. Built-in starters cover iPhone Duo &amp; Adaptive Layout, Accessibility &amp; VoiceOver and opt-in SwiftData Persistence; create, edit, import, toggle or delete skills, or invoke one with <code>/skill-id</code> in the app prompt. Agent output logs the active skills.</sub></p>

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
  <img src="docs/screenshots/help.png" alt="Built-in Help page showing the Environment & tools topic in the single main window" width="620">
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

All pages open in the **same single fixed-size main window** (1100 × 880): New Project, App/AI/MCP/Skills Settings, Help and About overlay Build & Install (which stays alive underneath), so every function keeps the same window size and Command-Tab shows one iOS Build Assistant window. Open settings from the header or the app menu (**App Settings… ⌘,**, **AI Settings… ⇧⌘,**). The **AI Settings…** button on the New Project page opens the AI tab; closing settings returns to the New Project draft. **⌘W** closes the current page before the window, and Escape closes a page from its Close/Cancel button.



### Adapting an existing app

1. Open the New Project page and switch the header control from **Create New** to **Adapt Existing** — or, in Build & Install after opening a project, press **Adapt with AI…**. With a saved `.iosproject` in Build & Install, that same project is handed over.
2. Press **Open Project…** and choose an `.iosproject`, `.xcodeproj` or `.xcworkspace`. The page reads `project.yml`/the project name, the Swift files under the app source folder (the folder containing `App/ContentView.swift`) and the current `AppIcon-1024.png`. The right preview lists the app icon, bundle ID, minimum iOS, version, device support and every Swift source file.
3. Type the change in **AI change request** — for example *Add a Leaderboard screen with local high scores, keeping the existing game unchanged*. The agent gets the existing Swift sources and a strict adaptation prompt: keep the original concept and features, return only new/changed **complete** Swift files (1–8), never the `@main` entry point or project configuration, and follow the same modern SwiftUI + iPhone Duo adaptive rules. Skills, MCP mentions (`@mcp:deepwiki` etc.) and the free-model router work exactly as in Create with AI.
4. Optionally change the icon: turn on **Generate a replacement icon with the free image generator**, describe it, press **Preview icon**, review it and choose **Use icon**. You can leave the prompt empty to change only the icon.
5. Press **Apply Changes**. Validation runs `swiftc -parse` on the returned files before any write; paths are checked to stay inside the app source folder. Existing files are backed up to `~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/` before being replaced; new files are added. **Revert Last AI Edit** restores them and removes files created by that edit. `xcodegen generate` refreshes the `.xcodeproj` when `project.yml` exists (if it fails, all changes are rolled back from the backup). The project file (`<Name>.iosproject` in the project folder or next to it, or the file you opened) is then overwritten automatically: the original creation prompt and earlier adaptation prompts stay, the new prompt is appended to `adaptations`, and the new settings (icon, AI provider/model, skills, MCP servers, developer identity) are saved. After success the project reloads with the new file list and an **Open in Build & Install** button appears.
6. Adapt mode never touches the New Project autosave draft and never overwrites the app with a starter scaffold. Only files returned by the agent (and an accepted icon) change; everything else stays untouched.
**App Settings** — applied immediately and remembered; nothing is sent over the network:

- **Appearance** — System, Light or Dark.
- **Developer identity** — a **Developer** name field and a **Developer logo** image picker (PNG/JPG) with a square preview plus **Replace…** and **Remove** buttons. The name saves immediately in preferences; the logo is normalized to PNG (max 1024 px, transparency preserved) and stored at `~/Library/Application Support/iOS Build Assistant/Developer/DeveloperLogo.png`, never in UserDefaults, generated project files or logs. Both survive relaunch and are included in `.iosproject` drafts and the New Project auto-save.
- **Build behavior** — **Confirm before starting a build** (show the Start the build? summary alert when pressing Build; when off, Build starts immediately) and **Reveal output folder after a successful build** (open the timestamped run folder in Finder). Explanations live in hover tooltips instead of extra paragraphs.
- **Text, display &amp; reset** (collapsed by default) — **Font size** (Small, Default, Large, Extra Large) scales interface text; **Build log &amp; Agent output** sets Small/Default/Large for monospaced logs; **Reset App Settings** restores appearance, font sizes and build behaviour only — Developer identity and AI provider/models/router/keys are kept.

**AI Settings:**

- **Provider** — OpenAI, Anthropic, Google Gemini, OpenRouter, xAI, Groq, NVIDIA NIM, Mistral AI, DeepSeek, Together AI, Cerebras, SambaNova, Fireworks AI, Nebius AI Studio, Moonshot (Kimi), Alibaba Qwen, **Zhipu AI (Z.ai)**, **Cloudflare Workers AI**, **Cohere**, **Hugging Face Inference**, **SiliconFlow** or **Custom (OpenAI-compatible)** for local servers / proxies.
- **Base URL** — prefilled for the selected provider and editable; for custom endpoints it accepts any OpenAI-compatible URL.
- **Model** — loaded live from the provider, not guessed from a hardcoded list. Selecting a provider fetches its current models as soon as a valid token is available (stored or typed); **Load Models** reloads them and **Browse…** opens a searchable list. Only coding-capable models are listed: provider-native coding families are trusted, aggregators are filtered by known coding families, model size and catalogue descriptions, and roleplay/creative-only, tiny and non-chat models are removed (custom endpoints are not filtered). A saved model that is no longer offered is replaced from the live list with a note, and **Save** refuses a model that is not in the loaded list for built-in providers.
- **Where models come from** — OpenAI, xAI, Groq, NVIDIA NIM, Mistral AI, DeepSeek, Together AI, Cerebras, SambaNova, Fireworks AI, Nebius AI Studio, Moonshot, Alibaba Qwen, Zhipu AI (Z.ai) (`https://z.ai`), Cloudflare Workers AI (`https://api.cloudflare.com/client/v4/accounts/{account_id}/ai/v1` — replace `{account_id}`), Cohere (`https://api.cohere.ai/compatibility/v1`), Hugging Face Inference (`https://huggingface.co`) and SiliconFlow (`https://siliconflow.com`) use their OpenAI-compatible `GET /models` with `Authorization: Bearer` (base URLs are pre-filled for each provider). OpenRouter uses `GET /api/v1/models?limit=500` with Bearer and follows `links.next`; Anthropic uses `GET /v1/models` with `limit=1000`, `after_id` pagination and `x-api-key` (falling back to `Authorization: Bearer` per the current Models API reference); Google Gemini uses `GET /v1beta/models?key=…&pageSize=1000` with `pageToken` pagination and keeps only `generateContent` models. Embedding, speech, audio, image/video, moderation, `:batch` and retired models are filtered out.
- **Free models only** — when the provider publishes per-model pricing or free flags (OpenRouter's `$0` pricing and `:free` variants, or providers such as SambaNova/Together that return a pricing field), turn on **Free models only** to show only the free coding models. Providers without per-model pricing are shown all models with a note explaining that the filter is unavailable; a general free tier or trial is never guessed.
- **Free model router** — add the free models you want the router to switch between using **Add free model…** or **Add all loaded free models**, reorder them with the up/down arrows and remove any you do not want. The list is saved per provider as JSON data and reloads when Settings is reopened. The selected model is tried first; when a free model runs out of tokens, is rate-limited, unavailable, returns a server error or produces unusable output, the agent logs the switch and retries the next free model with tokens in router order. The router verifies the live free list before switching (falling back to the configured order if verification fails) and skips entries no longer listed as free. Authentication errors (401 or an invalid-key 403) still stop and ask for a settings change.
- **Free quota switching &amp; cross-provider fallback** — quota/cooldown rules are modelled on FreeLLMAPI, OmniRoute and LiteLLM. A model- or provider-level quota mark stores the reset time and is shown as an **orange warning triangle before the model name** in Browse…, the router list, Add free model…, the Model field and the provider panel (hover for reason and time); short rate-limits use a clock icon and unavailable models a red octagon. OpenRouter’s shared `:free` pool marks all `:free` routes on a platform 429/402, while an upstream 429 marks only that model. Reset hints are parsed from `Retry-After`, `X-RateLimit-Reset` (milliseconds on OpenRouter), and body fields such as Gemini’s `retryDelay`; daily quotas fall back to next UTC midnight (Google: midnight Pacific), with all waits capped at 24 hours. **Switch to another provider when this provider has no free tokens left** is on by default: when no free model on the current provider has tokens, the agent checks other free-tier providers with a saved API key (configured routers first, then their live preferred free models, up to three per provider). An already-marked selected model is skipped before a request. **Reset quota marks** clears the marks immediately; marks also expire at their reset time or clear after a successful request.
- **Paid tiers when free models run out** — other providers with free tiers and saved API keys (Google Gemini, Groq, Cerebras, Mistral, NVIDIA NIM, SambaNova, Nebius, Qwen, Zhipu AI (Z.ai), Cloudflare Workers AI, Cohere, Hugging Face Inference, SiliconFlow, OpenRouter) are always checked before paid tiers, even if cross-provider auto-switch is off. Only when no free route has tokens left does an alert ask **Use a paid tier…** or **Cancel**. Provider selection reads the protected token file (account names only, never token values in the UI or logs) to choose which providers have usable saved tokens for other free tiers and paid tiers. Configured paid tiers live in **AI Settings › Paid tiers**: add multiple provider/model tiers by choosing a provider and typing or loading a model ID, reorder them with up/down arrows, and remove them; the picker offers configured tiers in that order and skips tiers without a saved API key. Without configured tiers the app falls back to detecting paid models from providers with saved keys. The picker shows **Provider · Model** and a warning that paid credits may be charged, and retries once with the chosen model. Paid models are never used silently; the decision is per generation and does not change AI Settings or clear free-pool quota marks. Only the paid tier list (provider + model) is stored; API keys stay in the protected token file.
- **MCP tab** — two built-in servers are listed with independent enable/disable switches, both off by default (opt-in):
  - **Context7** (`https://mcp.context7.com/mcp`) with a **Context7 API key (optional)** field; saving a key stores it in the protected token file under `mcp.context7` and turns Context7 on. It also works keyless at its anonymous rate limit when enabled. When enabled it resolves the framework from the prompt (default SwiftUI) and calls `query-docs`/`get-library-docs`.
  - **DeepWiki** (`https://mcp.deepwiki.com/mcp`), free and keyless (no token field). When enabled (or mentioned with `@mcp:deepwiki`) it looks for a GitHub repository in your prompt as `owner/repo` or a `github.com/owner/repo` URL and calls `ask_wiki_question`, falling back to `read_wiki_contents`/`read_wiki_structure`; without a repository it logs a skip and continues. Requests carry no Authorization header.
  **Add server…** adds any remote Streamable HTTP MCP endpoint with a name, URL and optional token (stored as `mcp.<id>` and sent only to that server). **Test** runs MCP `initialize` + `tools/list` and reports the tools. A master toggle controls use during Create with AI. You can also select MCP servers per prompt with `@mcp:context7`, `@mcp:deepwiki` or `@mcp:<server-id>` (matched by id or name slug; explicit mentions work even when the server is off or the master toggle is off). Other servers are queried through their first search/docs/query tool that accepts a prompt. MCP results go into the system prompt as untrusted reference documentation; failures are logged in Agent output and never block generation.
- **Skills tab** — manages reusable `SKILL.md` files under `~/Library/Application Support/iOS Build Assistant/Skills/<id>/SKILL.md`. A skill is YAML frontmatter (`name`, `description`, `enabled`, `builtIn`) plus Markdown instructions; use **New Skill**, **Edit**, **Import…**, toggle or delete. Changes save immediately. Built-in starter skills are seeded once: **iPhone Duo & Adaptive Layout** (enabled), **Accessibility & VoiceOver** (enabled) and **SwiftData Persistence** (disabled, opt-in). Enabled skills are injected into the agent prompt during Create with AI; invoke a skill for one generation by typing `/skill-id` in the app prompt (works even when the skill is toggled off; the `/skill-id` token is removed from the app idea). Agent output logs active skills; the New Project active-skills row shows what applies.
- **API key** — paste your own key. It is stored per provider in a **protected token file** (`~/Library/Application Support/iOS Build Assistant/ai-tokens.json`, owner-only permissions `0600`, directory `0700`), never in UserDefaults, project files or logs. Once a token is entered, a **Test Token** button appears in the API Key panel (keyless custom endpoints show **Test Endpoint**). Use the eye button to reveal and **Clear** to remove a stored token.
- **Save** stores the non-secret provider/model/base URL and posts a change notification so an open New Project page updates immediately.

Custom endpoints work without a key for local servers such as Ollama or LM Studio. No token is needed until you actually use the AI builder or press Test Token / Test Endpoint.

### 2. Create a new project (optional)

Click **New Project…** in the header, or press **⌘N** (File › New iOS Project). This opens the New iOS Project page over Build & Install inside the same single window:

- **App name** — letters and numbers, starting with a letter, such as `MyApp`.
- **Organization identifier** — reverse-DNS, such as `com.example`; the bundle ID is derived as `com.example.MyApp`.
- **AI builder prompt** — describe the app you want, or press **HelloWorld example** to fill `HelloWorld`, a short Hello World prompt, the icon description and the free icon generator. With a configured provider the button becomes **Create with AI**; the agent returns a multi-file SwiftUI app and the app validates and writes it into the scaffold. Leave the prompt empty for the plain starter. Mention skills with `/skill-id` or `@skill-id` to apply a skill for that generation (for example `/swiftdata-persistence`), even if its Skills toggle is off. Mention MCP servers with `@mcp:server-id` or `/mcp:server-id` (for example `@mcp:context7`, `@mcp:deepwiki`, or a server's name slug) to use only those servers for that run — an explicit mention works even when the server is disabled or MCP use is off. Mentions are stripped from the app idea; the **Mention…** menu beside HelloWorld example inserts them, and the rows under the prompt show the active skills and MCP servers.
- **Agent Skills** — the **Skills** tab in Settings manages `SKILL.md` files (`~/Library/Application Support/iOS Build Assistant/Skills/<id>/SKILL.md`) with YAML frontmatter (`name`, `description`, `enabled`, `builtIn`) and Markdown instructions. Create with **New Skill**, **Edit**, **Import…** an existing `SKILL.md`, toggle or delete. Three built-ins are seeded once: **iPhone Duo & Adaptive Layout** (on), **Accessibility & VoiceOver** (on) and **SwiftData Persistence** (off, opt-in). Enabled skills are injected into the agent system prompt; Agent output logs the active skills. The active-skills row in New Project shows which skills (and which invoked ones) apply. Core iPhone Duo adaptive rules are always in the base system prompt: no hard-coded screen sizes, size-class/geometry-driven compact and multi-column layouts, state preserved across folding/unfolding/resizing/rotation, safe-area and hinge-safe controls, adaptive navigation.
- **App icon description / free icon generator** — turn on **Generate app icon with free image generator** and describe the icon (symbol/colours, no text). Press **Preview icon**; the free, keyless Pollinations.ai image service returns artwork that is normalized to a 1024×1024 sRGB opaque PNG (alpha stripped, aspect-filled, no rounded corners or baked-in text, wordmark corner blended away) and displayed with the iOS squircle mask on dark and light backgrounds. If Pollinations fails or is rate-limited, the app automatically falls back to the free anonymous AI Horde image service — still no account, no provider key and no AI tokens; Agent output names the service used. Nothing is written yet. Choose **Use icon** to accept it and save it for later use, **Regenerate** for a new variation, or **Keep current** to skip the custom icon. Once accepted, changing the app name, icon description or any other setting keeps the icon selected; **Saved icons** in the App icon preview header lets you browse, apply or delete icons saved earlier without recreating them. Only an accepted icon is written to `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` + `Contents.json`, and `project.yml` sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`. If no custom icon is selected, generated or supplied, the app writes its bundled standard icon (`App/Resources/DefaultAppIcon.png`, installed from `Tools/icon-master-1024.png` with `python3 Tools/make_placeholder_icon.py`) as `AppIcon-1024.png` and sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`; the clean asset-catalog fallback is used only if that bundled resource is missing. Works for both plain Create Project and Create with AI; a failed preview stops before spending AI tokens. The CLI `--create-project-icon` path validates a supplied 1024×1024 opaque PNG and falls back to the bundled default app icon with a log note if the file is not usable.
- **Agent output** — while the agent works, an animated sparkle icon and a live **Agent output** panel show the agent's `<plan>` checklist, active skills, memory context, provider/model, endpoint, request, response size and timing, MCP context retrieval, `swiftc -parse` syntax check/repair, validation, the file list, writes and XcodeGen, plus a running timer. If every free model/provider runs out of tokens, an alert asks whether to use a paid tier and which provider/model to continue with.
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

The script regenerates the project, builds an Apple Silicon (arm64) Release app (`ARCHS=arm64`, verified arm64-only with `lipo`), verifies the ad-hoc signature, stages the app with an Applications symlink and volume icon, and creates and verifies:

```text
dist/iOS-Build-Assistant-0.33.1.dmg
```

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

The README banner, **About** screenshot and **Help** footer all display the app version. Whenever `MARKETING_VERSION` / `CURRENT_PROJECT_VERSION` changes, regenerate the banner, recapture **About** and **Help** from the new build, update the README DMG path, and then run the check before committing or pushing:

```bash
python3 Tools/make_banner.py
swift scripts/check_readme_versions.swift
```

The script OCR-verifies that `docs/banner.png`, `docs/screenshots/about.png` and `docs/screenshots/help.png` show the version and build from `project.yml`, that the `AppWindows.swift` fallbacks match, and that the README references the matching DMG filename.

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

The quota/router test is a standalone Swift executable with a mock HTTP layer; it verifies router JSON persistence and legacy migration, quota classification/reset times, same-provider free model failover, OpenRouter pool exhaustion switching to Google Gemini, preflight skipping of an already exhausted model, the paid-tier consent/cancel flow, configured multiple paid tiers and free-provider (Gemini) sweep before paid tiers, MCP Context7 + DeepWiki store/migration/handshake/docs context, plan-block extraction, `swiftc -parse` syntax validation/repair, agent memory save/cap/prompt injection, `@skill-id` and `@mcp:server-id` mentions, free icon generation/normalization/corner cleanup, AppIcon validation, Agent Skills `SKILL.md` parsing, storage, `/skill` invocation, built-in starter skills and CodingAgent prompt injection, and `.iosproject` project-draft save/load round-trips, validation and error handling, the saved app icon library (save, reuse, delete, invalid PNG rejection), autosave restore/clear, and the free icon fallback to AI Horde when Pollinations is rate-limited:

```bash
swiftc -swift-version 5 -O -o "$TMPDIR/quota_tests" \
  Tests/quota_tests.swift App/AIProvider.swift App/FreeModelRouter.swift App/FreeSmartRouter.swift App/FreeLLMCatalog.swift App/ModelCatalogCache.swift App/FreeQuota.swift App/ModelCatalog.swift App/CodingAgent.swift App/MCPServers.swift App/PaidTier.swift App/AppIconGenerator.swift App/SkillsStore.swift App/ProjectDraft.swift App/SavedIconStore.swift App/AgentMemoryStore.swift App/DeveloperIdentityStore.swift App/UpdateChecker.swift App/ProjectBackupStore.swift App/Pipeline.swift App/BinaryInspector.swift
"$TMPDIR/quota_tests"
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

After configuring a provider in Settings, use the coding agent from Terminal. It reads the same saved provider/model, protected token file and Skills folder as the GUI; enabled skills are injected automatically. Append `--skill <id>` to apply a specific skill and `--version` to set the project version:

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

The agent reads the same saved provider/model and protected token file as the GUI, writes the multi-file SwiftUI app into the scaffold folders, prints live progress lines as it works and prints the generated file list. `--print-ai` shows the configured provider, base URL, model, token fingerprint, token-file path and permissions (never the key itself). The **Test Token** / **Test Endpoint** button and the agent are verified against a local mock OpenAI-compatible server; real calls go only to the provider you configure.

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
  AIProvider.swift    provider catalog, AI settings store, token file, HTTP client
  ModelCatalog.swift  live provider model lists, auth/pagination, filters/defaults
  FreeModelRouter.swift per-provider free router JSON list, cross-provider flag and routing plan
  FreeQuota.swift     free quota/cooldown store, reset-time parser/classifier and quota icons data
  PaidTier.swift      paid-tier prompt/option types, configured paid-tier list store (multiple provider/model entries)
  SkillsStore.swift   SKILL.md parser/store, built-in starter skills, /skill invocation, agent prompt section
  SkillsSettingsView.swift Skills tab: create, edit, import, toggle and delete Agent Skills
  MCPServers.swift    MCP config store (built-in Context7 + DeepWiki), Streamable HTTP JSON-RPC/SSE client, Context7 + DeepWiki context providers
  MCPSettingsView.swift MCP Servers tab: built-in Context7/DeepWiki enable switches, Context7 API-key field, add/test/remove servers
  AppIconGenerator.swift free Pollinations icon generation, AI Horde free fallback, iOS 26 opaque 1024 PNG normalization, AppIcon validation, Contents.json
  SavedIconStore.swift used app icons saved for later reuse (browse/apply/delete)
  AgentMemoryStore.swift user notes/preferences + recent successful app summaries for the coding agent
  DeveloperIdentityStore.swift developer name (preferences) + Developer logo (Application Support/Developer/DeveloperLogo.png) and draft snapshots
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
  quota_tests.swift   quota/router/cooldown + mock cross-provider failover + MCP + paid-tier + icon + Agent Skills + project draft + developer identity + update check + incremental edit validation + backup/revert + swiftc -parse tests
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
- **BYOK tokens are stored per provider in a protected file** with owner-only permissions (`0600`, directory `0700`) at `~/Library/Application Support/iOS Build Assistant/ai-tokens.json`. The file is readable and writable by this app, never written to UserDefaults, project files, logs or the README, and is not encrypted at rest. Custom OpenAI-compatible endpoints may be used without a token for local servers.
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
