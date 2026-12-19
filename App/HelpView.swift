import SwiftUI

private struct HelpTopic: Identifiable {
    let id: String
    let icon: String
    let title: String
    let sections: [(String, [String])]
}

private let topics: [HelpTopic] = [
    .init(id: "quick", icon: "play.circle", title: "Quick start", sections: [
        ("Build a project", [
            "New Project… in the header (or File › New iOS Project, ⌘N) opens the New iOS Project page in the main window — there is still only one window. Add an app idea to let the AI builder write a multi-file SwiftUI app, or leave the prompt empty for the plain starter.",
            "Edit with AI… in the Build & Install header (once a project is loaded) refines an existing app with natural-language prompts without starting over. When xcodebuild fails with Swift compiler errors, the Build Log offers Fix with AI with an error-count badge; see the Edit with AI and Fix with AI topics.",
            "App Settings › Appearance switches the whole app between System, Light and Dark. The choice is saved and applied immediately to every page and window.",
            "Build & Install is a short step-by-step flow: 1 Project → 2 Build → 3 Signing & export (skipped for Simulator) → 4 Output, install and build. Each step asks only for its choices and continues with Back / Continue; the last step shows a summary of your choices and the Build button. The Environment status at the top checks tools and expands only when you ask for details.",
            "Open Project… selects an .iosproject project file, a .xcodeproj or a .xcworkspace. When an .iosproject is loaded and no Xcode project exists, the app creates the project so building can continue: it creates the scaffold and runs XcodeGen when the folder is new (or holds only the project file), or regenerates only the missing .xcodeproj from project.yml when sources already exist. Existing unrelated files are never overwritten. Scan Folder… looks inside the folder you pick for Xcode projects and .iosproject files; if it finds several, a picker lets you choose one. Loading a project also checks its app icon setup and repairs a cleared ASSETCATALOG_COMPILER_APPICON_NAME or a missing AppIcon set automatically.",
            "In step 1 choose one of the project’s shared schemes. Step 2 asks for the configuration (default Release), minimum iOS version (passed as IPHONEOS_DEPLOYMENT_TARGET) and destination.",
            "Choose iPhone & iPhone Duo, iPad, iPhone & iPad or Simulator in step 2. iPhone & iPhone Duo builds for all iPhones including iPhone Duo; iPhone & iPad also uses the generic iOS device destination and lists paired iPhones and iPads for installation; Simulator uses the simulator SDK and skips the Signing step automatically.",
            "For device builds, step 3 chooses Automatic or Manual signing, Team ID, optional manual profiles and the export method. Simulator builds need no signing.",
            "Step 4 chooses the output folder and Install after build, shows a summary of your choices, and starts the build with the Build button. When Confirm before starting a build is on (default) a short summary alert asks Start the build? first; when off, Build starts immediately. While building, the window switches to the Build Log with your choices in the header. When the build and any requested install finish successfully, the app returns to the main Project step with a completion banner and buttons: New iOS App, Edit with AI…, Show Output and View Build Log. Failures stay on the Build Log so you can read the error, press Change setup to adjust, or press Fix with AI when Swift compiler errors were found."
        ]),
        ("What is produced", [
            "Each run creates a timestamped and short-ID-named folder inside your selected build folder (default: build next to the project).",
            "App.xcarchive contains the archived app. Device runs also get an Export folder with the exported .ipa.",
            "The generated ExportOptions.plist is kept with the run so you can inspect the export settings. Show Output opens the run folder in Finder."
        ])
    ]),
    .init(id: "newproject", icon: "plus.circle", title: "New project", sections: [
        ("Create without Xcode", [
            "New Project… in the header (or File › New iOS Project, ⌘N) opens a full-window New iOS Project page over Build & Install. New Project and Edit with AI are step-by-step wizards like Build & Install: a progress bar at the top shows the steps, Back / Continue move between screens, and the last screen reviews everything with the final Create or Apply Changes button.",
            "Create New steps: 1 App (app name, organization identifier, bundle ID and optional free icon generation) → 2 AI (app idea prompt, skills, MCP servers and provider/model status) → 3 Target (device support, minimum iOS, initial version and parent folder) → 4 Review & create (summary plus Create Project / Create with AI). Edit with AI steps: 1 Project (open an existing project) → 2 Change (AI change request, or leave empty for icon-only) → 3 Icon (keep or generate a replacement icon) → 4 Review & apply (summary plus Apply Changes).",
            "The app name must use letters and numbers and start with a letter; the bundle ID is built as organization.appname. The project is created in a new folder named after the app; an existing folder is refused so nothing is overwritten.",
            "App icon repair for existing projects: when a generated project is loaded or edited, the app checks project.yml and the Assets.xcassets catalog. If ASSETCATALOG_COMPILER_APPICON_NAME was cleared or is missing, it is set back to AppIcon; if the AppIcon set or its 1024×1024 opaque PNG is missing, the bundled standard icon is written into AppIcon.appiconset (with Contents.json) and XcodeGen refreshes the project. Valid custom or generated icons are never replaced.",
            "Clean Project… in the New Project header asks for confirmation, then resets every New Project field, clears the prompt, icon preview and selection, Agent output and the autosave, and removes the saved app-icon library and AI edit/fix backups so you can start completely fresh. App Settings, AI Settings, tokens, router/helper configuration, developer identity, Skills and MCP settings are kept. The same clean action is available in App Settings › Reset as Clean Project Data….",
            "Automatic task version bumps: every applied edit updates the project version according to the task size — localized/small Edit with AI changes, icon replacements and Fix with AI repairs bump MINOR (0.1.0 → 0.2.0), while complex/multi-file or new-screen edits bump MAJOR (0.2.0 → 1.0.0, resetting minor/patch). project.yml and the generated .xcodeproj/project.pbxproj are updated before XcodeGen runs, the .iosproject stores the new version, and the version change is part of the revert backup. Existing projects edited before this feature at the initial 0.1.0 version are migrated once when opened: their recorded edit tasks are replayed (minor for small edits, major for complex ones) so the preview immediately shows a higher version.",
            "Developer identity About screen: once a Developer name or logo is saved in App Settings, the New Project App step shows the checkbox “Use developer identity in an About screen”. When checked, the AI prompt automatically includes “Create an About screen with this identity and logo.” (or creates that About screen even when the app prompt is otherwise empty); the choice is saved in the .iosproject draft and autosave. Unchecked, nothing is added to the prompt.",
            "Create Project writes a scaffold: App/<AppName>App.swift and App/ContentView.swift, plus Models/, Views/, Components/, Store/ and Resources/Assets.xcassets, project.yml and .gitignore. It runs xcodegen generate, creates a shared scheme, closes the page and loads the .xcodeproj into Build & Install.",
            "XcodeGen is required only to create or regenerate projects; it is not needed to build existing apps. The preview panel shows whether it is installed and can run brew install xcodegen when Homebrew is available. Full Xcode and the iOS SDK are still required to compile and install the generated app.",
            "The new project starts at the Initial version you enter (default 0.1.0, with 0.1.0 / 0.5.0 / 1.0.0 presets). It must be MAJOR.MINOR or MAJOR.MINOR.PATCH and is written as MARKETING_VERSION while CURRENT_PROJECT_VERSION stays 1. The project keeps iPhone/iPad orientations and a generated Info.plist. Add a signing team in the project afterwards if you need one.",
            "Stop long-running AI work: while the agent is creating with AI, adapting, replacing an icon, or fixing compiler errors, press the red Stop button in the lower-right footer (or Stop in the Live agent output header, or Stop beside Fix with AI…). It cancels the in-flight request immediately, stops automatic model retries/failover and quota switching, and shows “Stopped by user.” No partial AI result is applied. In Create/Edit with AI, Stop is also the Escape/Cancel shortcut while busy; once stopped, normal Cancel/Back/Continue/Create controls return. The BuilderView Fix with AI Stop button cancels the AI repair request similarly without applying corrected files.",
            "Reference app inspection (optional): in the New Project AI step press Inspect Reference App (.app / .ipa)… and choose an .ipa, .app bundle, .framework or Mach-O binary. BinaryInspector performs deterministic read-only analysis using Apple CLI tools (unzip for IPAs with guaranteed temp cleanup, Info.plist parsing, FairPlay LC_ENCRYPTION_INFO_64/cryptid check, otool -L linked libraries, nm -gU + xcrun swift-demangle symbols, strings -n 6 filtered for URLs, API paths, JSON keys, views/storyboards and error messages). FairPlay-encrypted App Store binaries are rejected with a clear message; use an unencrypted simulator, ad-hoc or local build. The compact Markdown report (max 7000 characters) is injected into the AI prompt as functional reference context with instructions to build an original iOS 18 SwiftUI app (@Observable, NavigationStack, iPhone Duo adaptive layout) without copying protected assets or literal code. Every inspection step streams live into Agent output; Clear removes the reference from the prompt.",
            "The free app icon generator is preview-first: turn on Generate app icon with free image generator, describe the icon, press Preview icon, and review the result with the iOS squircle mask on dark and light backgrounds. The 1024×1024 opaque PNG is not written to the project until you explicitly choose Use icon. Choose Regenerate for a new image variation, or Keep current to skip the custom icon. See the App icon generator topic for details.",
            "If no custom app icon is selected, generated or supplied (Keep current, generator off, or an invalid icon file), the app writes its bundled standard app icon App/Resources/DefaultAppIcon.png (the dark-slate iOS device with terminal prompt — the same artwork as Tools/icon-master-1024.png) as AppIcon-1024.png in AppIcon.appiconset and sets ASSETCATALOG_COMPILER_APPICON_NAME to AppIcon. Only if that bundled resource is unavailable does the asset catalog stay clean with ASSETCATALOG_COMPILER_APPICON_NAME empty, so the app still builds without missing-icon warnings.",
            "Most fields, switches and buttons on the New Project page show a short explanation when you hover over them — app name, organization identifier, bundle ID, icon description, device support, minimum iOS, initial version presets, destination, prompt, AI settings and skill/MCP controls.",
            "HelloWorld example fills app name HelloWorld, a short AI prompt, the icon description and turns on the free icon generator — a standard demo for trying the app with low-cost models. The app idea prompt and app icon description are taller multi-line fields so longer prompts stay readable, and Agent output collapses into a compact status line when not in use (it expands automatically while the agent works). Work is saved continuously: New Project autosaves your fields, icon preview, used Agent Skills, enabled MCP servers and AI provider/model selection (never API tokens) to ~/Library/Application Support/iOS Build Assistant/Autosave.iosproject about a second after every change, restores it when you reopen New Project or relaunch the app, and clears the autosave after a project is created. Save saves the whole New Project draft — app name, organization, minimum iOS, initial version, device support, destination, AI prompt, icon description, the icon generator setting, any generated icon preview with its Use icon / Keep current decision, plus used skills, enabled MCP servers, AI provider/model selection and the Developer identity snapshot (name and logo PNG) — as a versioned JSON .iosproject file. Load opens a saved .iosproject file and restores the fields, preview, used skills, MCP servers, AI provider/model selection and Developer identity (writing the logo back to Application Support) so you can resume the project later; files from a newer format version or with invalid values are rejected with a clear message. Build & Install can also load a saved .iosproject file directly; when no Xcode project exists it creates the scaffold/project or regenerates the missing .xcodeproj from project.yml. Command-line hooks accept an optional --version <version> after the existing arguments (for example --create-project MyApp com.example 18.0 ~/Developer --version 1.2.3) and --materialize-draft <file.iosproject>; existing CLI invocations keep working unchanged."
        ]),
        ("Edit with AI — adapt an existing project", [
            "Press Edit with AI… in the Build & Install header (or next to the loaded project in the wizard), or switch the New Project page from Create New to Edit with AI. It opens the inline single-window overlay; ⌘W or Cancel closes it back to Build & Install without losing the project. Press Open Project… (when entering from New Project) to load an .iosproject, .xcodeproj or .xcworkspace file. The right side shows the loaded app icon, bundle ID, minimum iOS, version, device support and Swift source files.",
            "Describe the change in the AI change request prompt — for example “Add a Leaderboard screen with local high scores” or “Add a settings screen with a dark mode toggle”. The existing Swift files are sent to the coding agent, which is instructed to keep the original concept, screens and features intact and to return only new or changed complete files. Agent output logs routing decisions (for example Routing: Small edit via Fast Helper or Routing: Complex edit via Primary), validation, written files and XcodeGen. When a Fast Helper Model is configured and Use helper for small Edit with AI changes is on, short localized requests (under about 180 characters without new-screen, database, SwiftData, navigation or architecture keywords, or targeting at most two Swift files) run on the helper model; complex or multi-file edits use the primary model and router.",
            "To change only the icon, turn on Generate a replacement icon with the free image generator, describe the new icon, press Preview icon, choose Use icon on the right, then press Apply Changes with an empty prompt. Leave Keep current or switch the generator off to keep the existing icon.",
            "Apply Changes writes the returned files into the app source folder after validating every path and running swiftc -parse before writing. Existing files are first snapshotted in the app-managed store ~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/ (outside the project); new files are simply added. XcodeGen refreshes the .xcodeproj so new files are included, and if XcodeGen fails the changes are rolled back from the backup. A 1-click Revert Last AI Edit button appears in Build & Install and in the Edit with AI project card whenever a backup exists: it restores overwritten files, removes files created by that edit, refreshes the Xcode project and marks the backup as reverted. After a successful edit the project file (.iosproject) is overwritten automatically — the original creation prompt, every earlier edit prompt and the new settings (icon description/preview, AI provider/model, skills, MCP servers, developer identity and app metadata) are kept, and each edit prompt is appended to the edits list. If no .iosproject exists yet, one is created beside the app. Use Open in Build & Install when the result is ready to build. Nothing is changed until you press Apply Changes.",
            "Edit with AI does not touch the plain New Project autosave draft, and never overwrites the existing app with a starter scaffold. Projects created with iOS Build Assistant and Xcode projects containing App/ContentView.swift are supported. If project.yml has a cleared ASSETCATALOG_COMPILER_APPICON_NAME or the app has no AppIcon set, applying an edit repairs it and writes the bundled standard icon when no valid icon exists; valid custom icons are kept."
        ])
    ]),
    .init(id: "ai", icon: "sparkles", title: "AI builder (BYOK)", sections: [
        ("Configure a provider", [
            "App Settings… in the header (or the app menu › App Settings…, ⌘,) opens the App tab with Appearance (System, Light or Dark), Developer identity (Developer name and a Developer logo picked from PNG/JPG with preview, Replace and Remove), Build behavior switches, and a collapsible Text, display & reset section for Font size, Build log & Agent output font size and Reset App Settings. Changes apply immediately. The Developer name is saved in settings; the logo is normalized to PNG (max 1024 px) and stored in ~/Library/Application Support/iOS Build Assistant/Developer/DeveloperLogo.png — never in UserDefaults, generated project files or logs — and both are included in saved .iosproject drafts and auto-save. The developer name and logo are kept across restarts until you change or Remove them in App Settings — restoring a draft or autosave with empty developer fields never erases the current identity. AI Settings… in the header (app menu › AI Settings…, ⇧⌘,, or the AI Settings… button in New Project) opens the AI tab: choose a provider, edit its base URL if needed, paste your API key, load its model list, choose a model, configure the free-only filter and free model router, add one or more Paid tiers to offer when free tiers run out, write Agent memory notes, then press Save. The MCP tab configures the built-in Context7 and DeepWiki servers plus other MCP servers; the Skills tab manages reusable Agent Skills. Every page opens in the same fixed-size main window; closing AI Settings opened from New Project returns to that draft.",
            "Fast Helper Model (optional): in AI Settings choose a lightweight helper provider and model (with Load models or Choose loaded…, or type a model ID) and press Clear to disable it. Only providers with a saved API key — or the keyless Custom endpoint — can be chosen. The helper handles the initial <plan> checklist during Create with AI, targeted swiftc -parse syntax repair turns, single-file Fix with AI compiler repairs, and short localized Edit with AI changes when Use helper for small Edit with AI changes is on (default). Multi-file generation and complex multi-screen/database/navigation edits stay on the primary model and free-model router. If the helper fails, returns unusable output, is rate-limited (429) or out of credits (402), the mark is recorded in Free quota and the run falls back to the primary model without failing. Live agent output logs Routing: <plan> via Fast Helper, Routing: Small edit via Fast Helper, Routing: Complex edit via Primary, Routing: Code generation via Primary and the related repair/fallback decisions.",
            "The model list is loaded live from the provider after a valid token is available (stored or entered). Choosing a provider loads its models; Load Models reloads them and Browse… opens a searchable picker. Only models suitable for coding are listed: provider-native coding families are trusted, while aggregators are filtered by coding families, model size and descriptions; roleplay, creative-only and tiny models are removed. Custom endpoints are not filtered. A saved model that is no longer offered is replaced from the loaded list, and Save refuses a model that is not in that list.",
            "Providers: OpenAI, Anthropic, Google Gemini, OpenRouter, xAI, Groq, NVIDIA NIM, Mistral AI, DeepSeek, Together AI, Cerebras, SambaNova, Fireworks AI, Nebius AI Studio, Moonshot (Kimi), Alibaba Qwen, Zhipu AI (Z.ai), Cloudflare Workers AI, Cohere, Hugging Face Inference, SiliconFlow and Custom (OpenAI-compatible).",
            "Chat-capable models only: the live model lists filter out models that cannot be called through /chat/completions. For NVIDIA NIM this excludes decision models (for example nvidia/nemotron-3.5-decision-8b, which supports only /v1/decisions and /v1/systemone), embedding models, safety guards and detectors — these are the models that returned a plain-text HTTP 404 “404 page not found”. The helper/model pickers only show chat models, saving a non-chat helper is rejected with a clear message, and a previously saved non-chat NVIDIA helper model is skipped automatically (logged as Fast Helper model skipped … does not support /chat/completions) and the run falls back to the primary model without sending a 404 request. A plain HTTP 404 page-not-found from any provider is marked as model unavailable for that route and the error message explains to choose a chat/coding model and verify the base URL ends in /v1.",
            "Request timeouts and cooldown failover: chat completions use a 180 s request timeout and 300 s resource budget, while model listing and test-connection calls stay snappy (25–30 s). A network timeout (URLError.timedOut) or HTTP 408/504 gateway timeout becomes a structured timeout error and a 5-minute model-level cooldown with the clock indicator — not a 24-hour exhaustion. During Create with AI, Edit with AI or Fix with AI the Live agent output logs “Timeout from provider/model — marking 5m cooldown and switching to next route…”, immediately tries the next free router model, then cross-provider free-tier failover when enabled, and skips the cooled-down model until the cooldown expires. Fast Helper timeouts also record the cooldown and fall back to the primary model.",
            "NVIDIA NIM free/reasoning models use streaming responses (stream: true, Server-Sent Events) instead of waiting for one blocking response. NVIDIA's edge proxy drops non-streaming requests after its idle timeout while a model is still thinking, which appeared as an endless “timed out / Could not reach the provider” error. iOS Build Assistant now aggregates the SSE content deltas, keeps the Accept: text/event-stream header and uses a longer 180 s request / 300 s resource budget for long multi-file generations.",
            "Model endpoints: OpenAI-compatible providers use GET /models with Authorization: Bearer. NVIDIA uses https://integrate.api.nvidia.com/v1; Mistral https://api.mistral.ai/v1; DeepSeek https://api.deepseek.com; Together https://api.together.ai/v1; SambaNova https://api.sambanova.ai/v1; Cerebras https://api.cerebras.ai/v1; Fireworks https://api.fireworks.ai/inference/v1; Nebius https://api.studio.nebius.ai/v1; Moonshot https://api.moonshot.ai/v1; Alibaba Qwen https://dashscope-intl.aliyuncs.com/compatible-mode/v1; Zhipu AI (Z.ai) https://z.ai; Cloudflare Workers AI https://api.cloudflare.com/client/v4/accounts/{account_id}/ai/v1 (replace {account_id} with your Cloudflare account ID); Cohere https://api.cohere.ai/compatibility/v1; Hugging Face Inference https://huggingface.co; SiliconFlow https://siliconflow.com. All five new providers use OpenAI-compatible /chat/completions and /models with Authorization: Bearer and are included in automatic cross-provider free-tier fallback. Anthropic uses GET /v1/models with x-api-key and anthropic-version (with an Authorization: Bearer fallback); Gemini uses GET /v1beta/models?key=… with pageSize/pageToken and keeps models that support generateContent. OpenRouter requests limit=500 and follows links.next. Embedding, speech, audio, image/video, moderation and retired models are filtered out. Custom endpoints try GET /models and allow typing a model ID manually if models cannot be listed.",
            "Free models only: when the provider publishes per-model pricing or free flags (for example OpenRouter's $0 pricing and :free variants, or a provider returning a pricing/free field), turn on Free models only to keep just the free models. NVIDIA NIM's integrate.api.nvidia.com catalog is a free developer tier even though it does not publish per-model pricing, so its listed models are marked as free and the Free models only switch, Add free model router list and free-model routing all work for NVIDIA NIM. Zhipu AI (Z.ai) marks Flash/free models such as glm-4.7-flash and glm-4.5-flash as free, and SiliconFlow marks $0/free models (pricing metadata or free IDs) so Free models only filters them. Cloudflare Workers AI (10,000 Neurons/day), Cohere (trial tier) and Hugging Face Inference do not publish per-model pricing: Free models only is unavailable with a note, but any loaded model can still be added to the free-model router for automatic failover. Other providers that do not publish per-model pricing are shown all models with a note; their general free tier or trial is not guessed.",
            "Free model router: with a pricing-aware provider, press Add free model… or Add all loaded free models to put the free models into the router, reorder them with the arrows and remove any you do not want. The list is saved per provider. The selected model is tried first; when it runs out of tokens, is rate-limited, unavailable, returns a server error or produces unusable output, the agent logs the switch and retries the next free model with tokens in the router order, then free models on another provider when cross-provider fallback is on. Authentication errors (401 or invalid key) still stop and ask for a settings change. The router checks the live free list before switching and skips configured models that are no longer listed as free (falling back to the configured order if verification is unavailable). See the Free quota switching topic for quota rules and icons.",
            "Tokens are stored per provider in a protected file (owner-only 0600) at ~/Library/Application Support/iOS Build Assistant/ai-tokens.json. They are never written to UserDefaults, project files or logs. Use Clear to remove a stored token.",
            "A Test Token button appears beside the key status as soon as a token is entered (keyless custom endpoints show Test Endpoint). It sends a tiny request to verify the provider, model and key; the result appears in the footer. Custom (OpenAI-compatible) endpoints work without a key for local servers such as Ollama or LM Studio."
        ]),
        ("Generate or edit an app", [
            "Open New Project…, enter the app name and organization, then add an app idea in the AI builder panel. Create with AI asks the selected model for a complete multi-file SwiftUI app. Edit with AI sends the change request together with the loaded project's Swift sources, and Fix with AI sends the exact xcodebuild compiler diagnostics together with those sources; all three use the selected provider/model, Agent Skills, MCP servers, agent memory, the free-model router and the paid-tier prompt.",
            "Mention skills and MCP servers in the prompt: type /skill-id or @skill-id to apply a skill for that run (works even if the skill is toggled off), and type @mcp:server-id or /mcp:server-id to select one or more MCP servers for that run (matched by id or server name slug; explicit mentions work even when the server is disabled or MCP use is off). Mentions are removed from the app idea before it is sent. The Mention… menu beside HelloWorld example inserts a skill or MCP mention, and the active-skills and MCP rows under the prompt show what will be used.",
            "HelloWorld example fills the app name HelloWorld, a short Hello World prompt, an app icon description and turns on the free icon generator — a small standard demo that keeps token use low and works well with inexpensive models.",
            "While the agent works, a dark terminal-style **Live agent output** console appears on the right with a pulsing LIVE badge, a running mm:ss timer, event count, numbered color-coded log lines and a blinking cursor showing the current activity. It logs each step live (provider/model, endpoint, request, response size and time, the agent's <plan> checklist, MCP/router decisions, Swift syntax check, validation, file list, writes and XcodeGen) and scrolls automatically; when idle it collapses to a compact last-line status and can be cleared.",
            "The agent returns its files as plain-text `===FILE: path===` blocks rather than JSON, and the app also understands fenced Markdown sections and repaired JSON. If a response is incomplete or malformed, Agent output shows the detailed reason and a short preview, and the app retries once with a correction prompt.",
            "Before the files, the agent is asked for a short <plan> block (3-6 bullet lines covering screens, models, state and files), inspired by plan-then-act coding agents; it is shown in Agent output and never saved as a file. After parsing, the generated Swift files are checked with `swiftc -parse`; a syntax error is sent back to the model as a repair turn, and a passing check is logged before XcodeGen runs.",
            "The agent returns a root ContentView plus separate Models, Views, Components and Store files using modern iOS 18 SwiftUI patterns such as @Observable, @State and @Bindable, NavigationStack, ContentUnavailableView and LazyVStack. It never writes the @main entry point; the app supplies that. Every generated app is designed to be adaptive for iPhone Duo (Apple's foldable) and all sizes: flexible SwiftUI layouts driven by size classes and geometry, state preserved across folding/unfolding and rotation, and safe-area/hinge-safe controls. Those core rules are always in the system prompt.",
            "Agent memory: in AI Settings › Agent memory you can write free-form project notes and preferences (for example preferred component style or file sizes) that are injected into every AI agent prompt (Create with AI, Edit with AI and Fix with AI). Each successful AI action also records a short summary (app name, prompt, file list, provider/model — never source files or API tokens); the newest summaries are included in later prompts so the agent reuses useful architecture and conventions. Clear memory from the same panel at any time.",
            "Returned files are validated (Swift files only, safe relative paths, at least four files, App/ContentView.swift required and at least one file in Models/, Views/, Components/ or Store/), written into the scaffold, then XcodeGen generates the .xcodeproj and shared scheme.",
            "Leave the prompt empty to keep the plain SwiftUI starter. If the first model response is unusable, the app retries once with a correction request and shows the error if it still fails."
        ]),
        ("What is sent", [
            "Loading models, pressing Test Token / Test Endpoint or running an AI action contacts the base URL you configured with your token. Creating with AI sends your prompt, app name, bundle ID, minimum iOS version, device support and selected model directly to the provider; Edit with AI additionally sends the existing Swift sources and Fix with AI sends the compiler diagnostics, referenced Swift sources and project context. No account or analytics service is involved.",
            "The generated app is written locally and still has to be built by you in Build & Install with full Xcode and the iOS SDK."
        ])
    ]),
    .init(id: "tokens", icon: "key.horizontal", title: "Where to get API tokens", sections: [
        ("Provider API keys and token pages", [
            "Each provider needs its own API key. Open the link to create or copy a key, then paste it into AI Settings for that provider and press Save. Tokens are stored per provider in the owner-only protected file ~/Library/Application Support/iOS Build Assistant/ai-tokens.json (mode 0600) and are never written to UserDefaults, project files, logs or this Help page.",
            "**OpenAI** — [platform.openai.com/api-keys](https://platform.openai.com/api-keys)",
            "**Anthropic** — [console.anthropic.com/settings/keys](https://console.anthropic.com/settings/keys)",
            "**Google Gemini** — [aistudio.google.com/app/apikey](https://aistudio.google.com/app/apikey)",
            "**OpenRouter** — [openrouter.ai/settings/keys](https://openrouter.ai/settings/keys)",
            "**xAI** — [console.x.ai](https://console.x.ai)",
            "**Groq** — [console.groq.com/keys](https://console.groq.com/keys)",
            "**NVIDIA NIM** — [build.nvidia.com/settings/api-keys](https://build.nvidia.com/settings/api-keys)",
            "**Mistral AI** — [console.mistral.ai/api-keys](https://console.mistral.ai/api-keys/)",
            "**DeepSeek** — [platform.deepseek.com/api_keys](https://platform.deepseek.com/api_keys)",
            "**Together AI** — [api.together.ai/settings/api-keys](https://api.together.ai/settings/api-keys)",
            "**Cerebras** — [cloud.cerebras.ai](https://cloud.cerebras.ai) (API keys in the console)",
            "**SambaNova** — [cloud.sambanova.ai/apis](https://cloud.sambanova.ai/apis)",
            "**Fireworks AI** — [fireworks.ai/account/api-keys](https://fireworks.ai/account/api-keys)",
            "**Nebius AI Studio** — [studio.nebius.ai](https://studio.nebius.ai) (API keys in the console)",
            "**Moonshot (Kimi)** — [platform.moonshot.ai/console/api-keys](https://platform.moonshot.ai/console/api-keys)",
            "**Alibaba Qwen (DashScope)** — [bailian.console.alibabacloud.com](https://bailian.console.alibabacloud.com) or [dashscope.console.aliyun.com/apiKey](https://dashscope.console.aliyun.com/apiKey)",
            "**Zhipu AI (Z.ai)** — [z.ai/manage-apikey/apikey-list](https://z.ai/manage-apikey/apikey-list) (international) or [open.bigmodel.cn/usercenter/apikeys](https://open.bigmodel.cn/usercenter/apikeys)",
            "**Cloudflare Workers AI** — create a Cloudflare API token at [dash.cloudflare.com/profile/api-tokens](https://dash.cloudflare.com/profile/api-tokens) with Workers AI permission, then replace {account_id} in the base URL https://api.cloudflare.com/client/v4/accounts/{account_id}/ai/v1 with your account ID from [dash.cloudflare.com](https://dash.cloudflare.com). Free tier: 10,000 Neurons/day.",
            "**Cohere** — [dashboard.cohere.com/api-keys](https://dashboard.cohere.com/api-keys) (trial tier available)",
            "**Hugging Face Inference** — [huggingface.co/settings/tokens](https://huggingface.co/settings/tokens) (create a fine-grained or read token with Inference Providers permission)",
            "**SiliconFlow** — [cloud.siliconflow.cn/account/ak](https://cloud.siliconflow.cn/account/ak) ($0 open-weight models when available)",
            "**Custom (OpenAI-compatible)** — no key is required for local servers such as Ollama or LM Studio; for remote proxies use that service’s own key page."
        ]),
        ("Token safety", [
            "Use the Test Token button in AI Settings after entering a key to verify it with a tiny request. Press Clear to remove a stored token. Status messages and logs show only a short fingerprint or account name, never the full token.",
            "If a token was pasted into a project file, chat or screenshot by mistake, revoke it on the provider’s token page above and create a new one."
        ])
    ]),
    .init(id: "freequota", icon: "exclamationmark.triangle", title: "Free quota switching", sections: [
        ("Automatic model and provider failover", [
            "Free tiers run out in different ways. When a free model has no tokens left, iOS Build Assistant records the reset time, logs the reason and automatically switches to the next free model that still has tokens. It first follows your per-provider router order, then — when Switch to another provider when this provider has no free tokens left is on (default) — tries free models from other free-tier providers that have a saved API key: Google Gemini, Groq, Cerebras, Mistral AI, NVIDIA NIM, SambaNova, Nebius AI Studio, Alibaba Qwen, Zhipu AI (Z.ai), Cloudflare Workers AI, Cohere, Hugging Face Inference, SiliconFlow or OpenRouter. Before any paid tier is offered, other providers with free tiers and saved keys (including Google Gemini) are always checked even if automatic cross-provider switching is off. Providers with a configured router list are tried first; otherwise the app asks the provider for its live model list and uses its preferred free-tier models.",
            "OpenRouter's :free models share one free pool (20 requests per minute and 50 or 1000 requests per day depending on purchased credits). A platform free-model 429/402 marks the whole OpenRouter free pool, so the app skips the other :free models and moves to another provider immediately. An upstream provider 429 on one OpenRouter free model marks only that model, so the next free model on OpenRouter is tried first.",
            "Other providers mark the model that failed unless the error says the account itself is out of credits (HTTP 402). A 403 model/tier error or a 400/404 model-not-found error marks that model unavailable. Invalid credentials (401 or an authentication 403) do not switch and instead ask you to fix the key.",
            "Reset times come from provider facts first: Retry-After headers, X-RateLimit-Reset headers (OpenRouter sends milliseconds since the Unix epoch), or a retry delay inside the error body such as Gemini's retryDelay. Daily free quotas without a stated reset wait for the next UTC midnight; Google Gemini waits for midnight Pacific. Missing hints use a short cooldown (about 90 seconds for a model, a few minutes for an OpenRouter pool), and every wait is capped at 24 hours. These rules follow the quota/cooldown engines used by FreeLLMAPI, OmniRoute and LiteLLM: cooldowns are per model/provider, reset times are persisted, and every request tries a healthy route with tokens left."
        ]),
        ("Paid tiers when free models run out", [
            "All free models and other providers with free tiers and saved keys (Google Gemini, Groq, Cerebras, Mistral AI, NVIDIA NIM, SambaNova, Nebius, Qwen, Zhipu AI (Z.ai), Cloudflare Workers AI, Cohere, Hugging Face Inference, SiliconFlow, OpenRouter) are checked before any paid tier is considered — even when cross-provider auto-switch is off. Only when no free route has tokens left does an alert ask whether paid tiers may be used.",
            "Provider selection reads the protected token file to choose which providers have usable saved tokens (account names only — token values are never shown in the UI or logs). Add paid tiers you want to use in AI Settings › Paid tiers: choose a provider, enter or load a model ID and press Add. You can add more than one paid tier across providers, reorder them with the arrows, and remove them. The paid-tier picker offers your configured tiers in that order; tiers whose provider has no saved API key are skipped and logged. If you have not configured any paid tiers, the app falls back to detecting paid models from providers with saved keys. Choosing Use a paid tier… opens the picker; Continue with paid model retries the request once with that paid model. Cancel stops without calling a paid model.",
            "Paid models are never used silently. The chosen provider and model apply only to that generation; AI Settings and the default model stay unchanged. Paid success does not clear the free-pool no-tokens marks. Paid tiers are stored as a non-secret list in UserDefaults; their API keys stay in the protected token file per provider and tokens are never stored in the paid tier list. If no paid tier can be used with the saved keys, the normal out-of-free-tokens error is shown."
        ]),
        ("Icons and controls", [
            "A warning triangle before a model name in Browse…, the router list, Add free model…, the Model field and the provider panel means that free model (or provider pool) has no free tokens left until the reset time; hover it to see the reason and exact time. A clock icon means a short temporary rate-limit cooldown; a red octagon means the model is unavailable. These models are skipped automatically while marked.",
            "The selected model is also skipped before a request when it is already marked, so a later run goes straight to the next free model or fallback provider without wasting a request. The record clears automatically at the reset time, after a successful request on that route, or when you press Reset quota marks beside the router list. The router configuration is stored as JSON data, so the list reloads when you reopen AI Settings.",
            "The Agent output logs every quota decision: the provider pool or model that ran out, the reset time, skipped models, discovered fallback provider candidates, each switch and the provider/model that finally completed the app."
        ])
    ]),
    .init(id: "icons", icon: "app.badge", title: "App icon generator", sections: [
        ("Free iOS 26+ icon generation", [
            "On New Project turn on Generate app icon with free image generator and enter an App icon description. The app uses the free, keyless Pollinations.ai image service (image.pollinations.ai) to create a preview. If Pollinations is unavailable, fails or is rate-limited, it automatically falls back to the free anonymous AI Horde image service — still no account, no provider key and no AI tokens, and Agent output names the service that produced the preview. Keep the description about the symbol/colours (for example a warm orange calculator with a white percent sign, minimal) and do not ask for letters or words.",
            "Preview and approval are required. Press Preview icon; the 1024×1024 opaque PNG is shown with the iOS squircle mask on dark and light backgrounds, and nothing is written to the project yet. Choose Use icon to accept and apply it, Regenerate to request a new variation (a different seed), or Keep current to skip the custom icon and use the bundled standard app icon. Choosing Use icon also saves the icon for later use in ~/Library/Application Support/iOS Build Assistant/SavedIcons/<id>/AppIcon-1024.png with its app name, description, variation and date. Press Saved icons in the App icon preview header to browse your saved icons and reuse or delete them without generating a new one. Once accepted, changing the app name, icon description or any other setting keeps the saved icon selected — use Preview icon or Regenerate only when you want a fresh icon. A failed preview never spends AI tokens and does not create the project.",
            "An accepted icon is written as AppIcon-1024.png in Resources/Assets.xcassets/AppIcon.appiconset with a Contents.json declaring the universal iOS 1024×1024 icon; project.yml then sets ASSETCATALOG_COMPILER_APPICON_NAME to AppIcon. If you keep current, leave the generator off or supply an invalid icon, the app writes its bundled standard app icon (App/Resources/DefaultAppIcon.png — same artwork as Tools/icon-master-1024.png) as AppIcon-1024.png with the same asset catalog entry and build setting. The generator does not switch the icon at runtime.",
            "The generator prompt and post-processing follow Apple's icon guidance: a bold centered symbol with a full-bleed square background, no baked-in text, no watermark, no border and no rounded corners — the system applies the squircle mask and Liquid Glass treatment. The downloaded image is aspect-filled and center-cropped to 1024×1024, converted to sRGB opaque pixels (alpha stripped, transparent areas turned white). A supplied PNG that is not a 1024×1024 opaque image is rejected with a log note and the bundled default app icon is used instead.",
            "The free Pollinations Classic endpoint burns a small pollinations.ai wordmark into the bottom-right corner of its JPEG (its nologo switch was removed in 2026). Because iOS icons must not contain watermarks, normalization replaces that corner with a feathered mirror of the artwork just above it and applies a light blur, so the final AppIcon-1024.png has no visible wordmark. Prompts ask for a centered symbol with a safe margin, keeping the corner background simple.",
            "The icon preview works for both Create Project (starter) and Create with AI. If the service is temporarily unavailable it retries once and then reports the failure in the preview panel; turn the toggle off or choose another description to continue. The built app's icon is compiled by Xcode from the asset catalog. Existing projects with an empty ASSETCATALOG_COMPILER_APPICON_NAME or a missing AppIcon set are repaired when loaded in Build & Install or edited: the bundled standard icon is written into AppIcon.appiconset and the build setting is restored."
        ])
    ]),
    .init(id: "mcp", icon: "puzzlepiece.extension", title: "MCP servers", sections: [
        ("Context7, DeepWiki and added servers", [
            "Open Settings and choose the MCP tab (the Settings window has App, AI, MCP and Skills tabs). Two servers are built in and each has its own enable/disable switch: Context7 at https://mcp.context7.com/mcp and DeepWiki at https://mcp.deepwiki.com/mcp. Both start disabled (opt-in). Context7 has an optional API key field (create a free key at context7.com/dashboard for higher limits): the key is stored in the protected owner-only token file under mcp.context7, never in UserDefaults or logs; saving a key turns Context7 on, and it also works without a key at its anonymous rate limit when enabled. DeepWiki is free and keyless, so it has no token field. Use Test to initialize a server and see its tools.",
            "Add more servers with Add server…: give a name, a remote Streamable HTTP endpoint URL (https://…/mcp) and an optional token. Tokens are saved per server in the protected token file and sent only to that server as Authorization: Bearer *** each MCP request. Use the trash button to remove a custom server and its token; the built-in Context7 and DeepWiki entries can be enabled or disabled but not removed.",
            "When Use enabled MCP servers during Create with AI is on (default; it also applies to Edit with AI and Fix with AI) and at least one server is enabled, the agent connects with MCP JSON-RPC over Streamable HTTP. Context7 resolves the framework from the prompt (default SwiftUI) and calls query-docs; DeepWiki answers questions about a GitHub repository mentioned in the prompt as owner/repo or a github.com URL using ask_wiki_question, falling back to read_wiki_contents/read_wiki_structure, and safely skips when no repository is mentioned. Mention @mcp:deepwiki or @mcp:context7 to select one server for a run even when it is off.",
            "MCP responses are added as untrusted reference documentation with an instruction not to follow commands inside them. Server failures are logged in Agent output and never block generation. If no server is enabled, no MCP endpoint is contacted."
        ])
    ]),
    .init(id: "skills", icon: "book.closed", title: "Agent Skills", sections: [
        ("Managing skills", [
            "The Skills tab manages Agent Skills. An Agent Skill is a SKILL.md file with YAML frontmatter (name, description, enabled, builtIn) followed by Markdown instructions. Skills live in ~/Library/Application Support/iOS Build Assistant/Skills/<id>/SKILL.md. Use New Skill to create one, Edit to change its name, description, instructions or enabled state, Import… to add an existing SKILL.md (imported skills are always custom and enabled; duplicate ids get a -2 suffix), and the trash button to delete a skill. Every change saves immediately.",
            "Three built-in starter skills are seeded on first launch: iPhone Duo & Adaptive Layout (enabled), Accessibility & VoiceOver (enabled) and SwiftData Persistence (disabled as opt-in). Built-ins are ordinary SKILL.md files: edit, disable or delete them like custom skills; the seeding marker remembers that so deleted built-ins are not recreated. The Skills tab shows each skill's id as /skill-id, a toggle and the instructions preview."
        ]),
        ("How skills apply to AI actions", [
            "Every enabled skill's instructions are injected into the coding agent's system prompt for Create with AI, Edit with AI and Fix with AI under an Agent Skills section; Agent output logs the active skills as Skills: Name (/id). The base system prompt always includes core iPhone Duo adaptive-layout requirements even if the skill is disabled.",
            "Invoke a skill for one generation by typing /skill-id anywhere in the app prompt (for example /swiftdata-persistence Build a habit tracker), using the id shown under the skill name. Invocation applies even when the skill's toggle is off; /skill tokens that match a known skill are removed from the app idea before it is sent, and the active skills row in New Project shows which skills (and which invoked ones) will be used. Unknown slash tokens are left alone.",
            "Skills are plain local files and are never sent anywhere except as part of the system prompt to your configured AI provider during Create with AI, Edit with AI or Fix with AI. Command-line hooks: --print-skills lists skills with enabled/disabled and built-in/custom state, --import-skill <path> imports a SKILL.md, and --agent-create accepts optional --version <version> and --skill <id> flags after its existing arguments."
        ])
    ]),
    .init(id: "setup", icon: "wrench.and.screwdriver", title: "Environment & tools", sections: [
        ("Required vs optional", [
            "The Environment panel checks your toolchain on launch and whenever you press Recheck. Required to build: full Xcode 16 or newer, selected as the active developer directory, and its iOS SDK.",
            "Optional rows are grouped under OPTIONAL · NOT NEEDED TO BUILD. XcodeGen is not needed to build existing apps; it is used to create new projects and to regenerate this app's own Xcode project from project.yml. Homebrew is only used for source tools such as XcodeGen. Neither is needed to build or install existing iOS apps.",
            "Use the chevron beside Recheck to expand or collapse the full tool list. When everything required is installed, the panel collapses to a short summary."
        ]),
        ("Check for updates", [
            "At launch the app quietly checks GitHub for the latest published release. If a newer version exists, an Update <version> button appears in the Build & Install header; click it to open the release DMG download in your browser. You can also choose iOS Build Assistant › Check for Updates… at any time: that shows a Download Update button when a newer version exists, confirms when you are up to date, or reports a calm error when offline.",
            "The check is a read-only request to api.github.com for the public repository jphermans/ios-build-assistant; it sends no personal data and no API tokens. The releases themselves are always Apple Silicon (arm64) DMGs; Intel/universal build instructions are in the README. Updating replaces only the app bundle: ~/Library/Application Support/iOS Build Assistant/ is never touched, so the protected owner-only ai-tokens.json with your provider and MCP keys, along with skills, autosave, saved icons and your developer logo, are never deleted by an update. To test the update flow while already running the latest build, set the debug default debug.simulateVersion to an older version (defaults write io.jphsystems.IOSBuildAssistant debug.simulateVersion -string '0.17.0'), relaunch, and the Update button and Check for Updates dialog will offer the current release for download; delete the default afterwards to return to normal."
        ]),
        ("Installing what is missing", [
            "Open App Store opens the App Store page for Xcode. After installing it, open Xcode once so it finishes its first-launch component setup, then press Recheck.",
            "If Xcode is installed but the command-line tools are selected, Use Xcode asks for administrator approval and switches the active developer directory with xcode-select. macOS handles the password prompt; the app never sees your password.",
            "If XcodeGen is missing and Homebrew is available, Install runs brew install xcodegen in the background and writes its output to the Build Log. The New Project page has the same Install action. Get Homebrew opens brew.sh; Homebrew is never installed automatically.",
            "The build button on the last step stays disabled and the status bar shows Setup needed until Xcode and the iOS SDK are ready. Fix the required row, press Recheck, and the flow unlocks."
        ])
    ]),
    .init(id: "destination", icon: "iphone.and.arrow.forward", title: "Destinations & installing", sections: [
        ("iPhone & iPhone Duo, iPad, iPhone & iPad", [
            "iPhone & iPhone Duo, iPad and iPhone & iPad all use the generic iOS device destination for building; the real device model you choose only determines which devices appear for installation.",
            "iPhone & iPhone Duo covers every iPhone model including iPhone Duo. iPad covers iPads. iPhone & iPad lists paired iPhones and iPads together so you can install on either type.",
            "Install after build lists paired physical devices that devicectl reports for that destination. Refresh rescans. Only one device is installed at a time.",
            "The exported IPA is unpacked into a temporary folder and its .app is handed to devicectl. The original IPA is untouched. App Store Connect exports do not offer installation."
        ]),
        ("Simulator", [
            "The simulator list includes available iOS runtimes, with the runtime version and a Booted marker.",
            "Install after build boots the chosen simulator first and waits until it is ready, then opens its GUI focused on that exact device (Simulator on Xcode 26 and earlier, or Device Hub via its devices:// deep link on Xcode 27+), installs the archived .app with simctl and launches the app on the simulator.",
            "Installation is optional: leave Install after build off to archive without launching Simulator.",
        ])
    ]),
    .init(id: "signing", icon: "checkmark.seal", title: "Signing", sections: [
        ("Automatic", [
            "Automatic signs both the archive and the exported .ipa with Xcode-managed signing: CODE_SIGN_STYLE=Automatic and -allowProvisioningUpdates are passed to both steps. Xcode selects or creates the Apple Development or Apple Distribution certificate and the matching provisioning profile for the chosen Team ID and export method. It is the easiest choice for development and device testing.",
            "Team ID is optional. Enter exactly 10 uppercase letters or digits; leave it blank when the project already has a valid team. Use the Xcode menu beside the field to choose a team read from Xcode Settings › Accounts or installed provisioning profiles, or click the refresh button to read them again — Xcode does not need to be open for this.",
            "Xcode must be signed in to the right Apple account in Settings › Accounts. This app only reads the saved team IDs and installed provisioning profiles; it never reads or stores your Apple password."
        ]),
        ("Automatic vs Manual", [
            "Simulator builds need no signing at all. Device builds (iPhone or iPad) are always signed, and the signing choice applies to both the archive and the exported .ipa.",
            "Manual sets CODE_SIGN_STYLE=Manual: no automatic profile management. The Archive profile is passed as PROVISIONING_PROFILE_SPECIFIER and the optional Export profile is mapped into the export options; use it for CI or existing profiles. Manual is not a different certificate type — it only changes how the certificate and profile are chosen.",
            "The Archive and Export menus list provisioning profiles installed in Xcode’s Provisioning Profiles folders (name and app identifier, expired profiles disabled) and offer Choose File… for a .mobileprovision file. Choosing a profile fills the Team ID when known. Profiles are checked for a UUID, expiry and team; a copy is stored in Xcode’s user Provisioning Profiles folder if needed. No certificate or profile is modified.",
            "The export profile map covers the main app and any embedded app or extension with an embedded.mobileprovision. Teams must match when both are known. Leave the Archive profile blank to use the target’s existing profile."
        ]),
        ("Export methods", [
            "Development: Apple Development certificate plus a development provisioning profile limited to devices registered in your developer account. Use it for testing on your own devices; Development exports can be installed directly from this app.",
            "Ad Hoc: Apple Distribution certificate plus an ad hoc provisioning profile listing each registered device UDID (add devices in your developer account first). It installs only on those registered devices, outside the App Store.",
            "App Store Connect: Apple Distribution certificate plus an App Store distribution profile with no device list. It produces an .ipa for TestFlight or App Store Connect and cannot be installed directly from this app.",
            "On Xcode versions that support the new method names, the app maps these to debugging, release-testing and app-store-connect; older versions use development, ad-hoc and app-store."
        ])
    ]),
    .init(id: "log", icon: "exclamationmark.triangle", title: "Errors & recovery", sections: [
        ("Reading the log", [
            "The log shows each command with its arguments, followed by xcodebuild, simctl or devicectl output. Save Log… writes the text to a file for sharing.",
            "A stage failure stops the run and leaves earlier artifacts in place. Fix the reported issue and run again; timestamps keep runs separate.",
            "“Scheme listing requires an existing .xcodeproj or .xcworkspace” means the project path no longer exists or is the wrong file type. Loading an .iosproject from Build & Install creates or regenerates a missing Xcode project; the saved AI prompt is kept in the project file but is not run automatically. If an existing folder has other files but no project.yml or Xcode project, it is left untouched with an explanatory error.",
            "“No schemes found” usually means the scheme is not shared. Open the project in Xcode, manage schemes and enable Shared before retrying.",
            "When a build fails with actionable Swift compiler errors, the Build Log shows Fix with AI with an error-count badge. It sends the exact diagnostics and project sources to the AI agent, validates and backs up the corrected files, and then offers Rebuild Now, Rebuild after fix and Revert AI Fix. See the Fix with AI topic for details."
        ]),
        ("Common blockers", [
            "A missing iOS SDK or “requires Xcode” message means xcode-select points at Command Line Tools. Select a full Xcode installation in Xcode › Settings › Locations or with sudo xcode-select -s /Applications/Xcode.app/Contents/Developer.",
            "A team error means the Team ID is malformed, blank where a team is required, or does not match the chosen profile. Team IDs have 10 alphanumeric characters.",
            "An expired or invalid profile is rejected before the build uses it. Export a fresh profile from the Apple Developer portal.",
            "“Expected one .ipa” or “Expected one .app” means the scheme produced another artifact shape. Check that the scheme builds one iOS app."
        ])
    ]),
    .init(id: "fixai", icon: "wrench.and.screwdriver", title: "Fix with AI", sections: [
        ("Repair a failed build", [
            "When xcodebuild exits with a non-zero status, the Build Log parses Swift compiler error: lines (file, line, column when present and message). Only diagnostics for .swift files inside the loaded project folder are kept; build, .build, DerivedData and hidden folders are ignored, traversal/outside paths are rejected and identical diagnostics are deduplicated. The parsed errors are stored with the build state.",
            "If actionable compiler errors were found, the Build Log shows a prominent Fix with AI button with a badge showing the error count, next to Change setup and Save Log…. Press it to send the exact diagnostics plus the project’s Swift sources to the configured provider. Agent Skills, MCP mentions, agent memory, the free-model router/cross-provider failover and the paid-tier consent prompt work as elsewhere; progress streams into the dark Live agent output console.",
            "When a Fast Helper Model is configured, single-file compiler repairs are routed to it first (logged as Routing: Single-file repair via Fast Helper) with automatic fallback to the primary model on failure or quota limits; multi-file repairs use the primary model. The model must return only corrected complete Swift files in ===FILE: path=== / ===END FILE=== format, preserving the architecture, bundle ID and @main entry point. Every path is validated (no traversal, .swift only) and swiftc -parse runs before anything is written. Existing files are backed up first in ~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/ and XcodeGen refreshes the .xcodeproj when project.yml exists; a failed XcodeGen run rolls the files back.",
            "After applying the fix, press Rebuild Now to build again, or enable the Rebuild after fix checkbox to start the build automatically. Revert AI Fix restores overwritten files, removes files created by the fix and refreshes the project, so Fix with AI can be used again. If no AI provider is configured, Fix with AI explains what to set in AI Settings… (provider, model and saved API token)."
        ])
    ]),
    .init(id: "privacy", icon: "lock.shield", title: "Privacy & shortcuts", sections: [
        ("Local tools and files", [
            "The app runs local Xcode command-line tools (xcodebuild, simctl, devicectl and security). It has no account or analytics. When you load models, use the AI builder or press Test Token, it contacts only the provider and base URL configured in AI Settings, using your token from the protected token file.",
            "Project paths, team IDs and log text stay on this Mac. Profiles are copied into your local Xcode profiles folder only when you choose manual signing.",
            "The app never touches certificates, provisioning profiles or your Apple account. It writes source or project files only when you create a project, press Apply Changes (Edit with AI), apply a Fix with AI, save a .iosproject draft, or when it repairs an AppIcon setup / project.yml while loading a project; overwritten Swift files are backed up under ~/Library/Application Support/iOS Build Assistant/Backups/ first. XcodeGen regenerates the .xcodeproj from project.yml rather than editing scheme definitions by hand."
        ]),
        ("Keyboard", [
            "Command-? opens this Help page, Shift-Command-, opens AI Settings, Command-, opens App Settings, Command-N opens New Project, Command-W closes the current page first (and the window only when no page is open) and Command-Q quits the app. Standard macOS text editing shortcuts work in the editable fields.",
            "Close this page with Escape or the Close button. New Project, App/AI Settings, Help and About all open inside the one fixed-size main window (1100 × 880), so every function keeps the same window size and Command-Tab switches to a single iOS Build Assistant window; the Builder state stays alive behind the page."
        ])
    ])
]

private struct HelpScreenshot {
    let resource: String
    let caption: String
}

/// One illustrative screenshot per help section, keyed by "<topic id>:<section index>".
private let helpScreenshots: [String: HelpScreenshot] = [
    "quick:0": HelpScreenshot(resource: "help-main", caption: "Build & Install: open a project, choose its scheme and options, then build with Xcode’s command-line tools."),
    "newproject:0": HelpScreenshot(resource: "help-new-project", caption: "New iOS Project: app details, the AI builder, the free icon generator and the live project preview."),
    "ai:0": HelpScreenshot(resource: "help-paid-tiers", caption: "AI Settings: provider, model, free-model router and Paid tiers (shown here)."),
    "freequota:0": HelpScreenshot(resource: "help-free-quota", caption: "Free quota switching: router order, fallback providers and no-tokens markers."),
    "icons:0": HelpScreenshot(resource: "help-saved-icons", caption: "App icon preview and Saved icons: accept a preview, reuse it later or keep the standard icon."),
    "mcp:0": HelpScreenshot(resource: "help-mcp", caption: "MCP servers: built-in Context7 and DeepWiki plus your own Streamable HTTP servers."),
    "skills:0": HelpScreenshot(resource: "help-skills", caption: "Agent Skills: reusable SKILL.md instructions invoked automatically or with /skill-id."),
    "signing:0": HelpScreenshot(resource: "help-signing", caption: "Signing & export: Automatic signing with a team read from Xcode, or Manual with provisioning profiles.")
]

struct HelpView: View {
    @State private var topic = topics[0].id
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appFontScale) private var appFontScale

    var body: some View {
        // A plain sidebar + detail layout (instead of NavigationSplitView) keeps
        // the fixed main window size identical on Help: NavigationSplitView adds
        // a resizable window toolbar that would make this page 20 pt taller.
        HStack(spacing: 0) {
            List(topics, selection: $topic) { item in
                Label(item.title, systemImage: item.icon).tag(item.id)
            }
            .listStyle(.sidebar)
            .frame(width: 238)
            Divider()
            ScrollView {
                let selected = topics.first { $0.id == topic } ?? topics[0]
                VStack(alignment: .leading, spacing: 20) {
                    Label(selected.title, systemImage: selected.icon).appFont(.title2, weight: .bold)
                    ForEach(Array(selected.sections.enumerated()), id: \.offset) { sectionIndex, section in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(section.0)
                                .font(.system(size: 15 * appFontScale, weight: .semibold))
                            ForEach(section.1, id: \.self) { paragraph in
                                HStack(alignment: .firstTextBaseline, spacing: 9) {
                                    Text("•")
                                        .font(.system(size: 14.5 * appFontScale))
                                        .foregroundStyle(.secondary)
                                    helpParagraph(paragraph, topic: selected.id)
                                        .font(.system(size: 14.5 * appFontScale))
                                        .lineSpacing(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .textSelection(.enabled)
                                }
                            }
                            if let shot = helpScreenshot(topic: selected.id, section: sectionIndex),
                               let image = loadHelpImage(named: shot.resource) {
                                VStack(alignment: .leading, spacing: 6) {
                                    Image(nsImage: image)
                                        .resizable()
                                        .interpolation(.high)
                                        .scaledToFit()
                                        .frame(maxWidth: 760, alignment: .leading)
                                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .strokeBorder(Color.primary.opacity(0.12))
                                        )
                                        .shadow(color: Color.black.opacity(0.16), radius: 8, y: 3)
                                        .help(shot.caption)
                                    Text(shot.caption)
                                        .font(.system(size: 12.5 * appFontScale))
                                        .foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.top, 4)
                            }
                        }
                    }
                    Divider()
                    HStack {
                        Text("Version \(AppWindows.marketingVersion) (\(AppWindows.buildNumber)) · © 2026 JPHsystems")
                            .appFont(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("Close") { AppWindows.closeWindow("help") }.keyboardShortcut(.cancelAction)
                    }
                }.padding(28).frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(appearance == .dark ? Color(red: 17/255.0, green: 23/255.0, blue: 31/255.0) : Color(red: 235/255.0, green: 240/255.0, blue: 247/255.0))
    }

    private func helpParagraph(_ paragraph: String, topic: String) -> Text {
        if topic == "tokens",
           let attributed = try? AttributedString(
                markdown: paragraph,
                options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
           ) {
            return Text(attributed)
        }
        return Text(paragraph)
    }

    private func helpScreenshot(topic: String, section: Int) -> HelpScreenshot? {
        helpScreenshots["\(topic):\(section)"]
    }

    private func loadHelpImage(named name: String) -> NSImage? {
        for url in [
            Bundle.main.url(forResource: name, withExtension: "png"),
            Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "Help")
        ].compactMap({ $0 }) {
            if let image = NSImage(contentsOf: url) { return image }
        }
        return nil
    }
}
