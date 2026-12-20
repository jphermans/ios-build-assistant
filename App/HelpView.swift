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
            "Open Project… opens the SQLite project database picker. Loading a stored project reads its files from settings.sqlite3 and materializes the working folder only for XcodeGen/xcodebuild. Import from Disk… is the explicit one-time way to add an existing project folder/.xcodeproj/.xcworkspace/.iosproject to the database. Terminal helpers: --db-import-project <folder>, --db-list-projects, --db-load-project <id> <destination>, --db-delete-project <id>.",
            "Open Project from the database: Open Project… in Build & Install and Open Project… in Edit with AI now show a database-backed picker listing every project stored in settings.sqlite3 (name, bundle ID, version, file count, size, updated time). Opening a project loads its files from SQLite and materializes the working folder on disk only because XcodeGen/xcodebuild need real files; the project is not read from project files on disk. Double-click or select and press Open. The trash button (or context menu Delete from Database) deletes the project row and all project_files BLOB rows from SQLite; the working folder on disk is left untouched. Import from Disk… (Build & Install) / Import Folder… imports an existing project folder, .xcodeproj, .xcworkspace or .iosproject into SQLite once; after that it opens from the database. New projects are saved to SQLite automatically after creation; Edit with AI, Fix with AI and Revert update the database rows (changed files update, new files insert, removed files delete).",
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
            "Clean Project… in the New Project header asks for confirmation, then resets every New Project field, clears the prompt, icon preview and selection, Agent output and the autosave, and removes the saved app-icon library and AI edit/fix backups so you can start completely fresh. App Settings, AI Settings, tokens, saved provider/model choices, developer identity, Skills and MCP settings are kept. The same clean action is available in App Settings › Reset as Clean Project Data….",
            "Automatic task version bumps: every applied edit updates the project version according to the task size — localized/small Edit with AI changes, icon replacements and Fix with AI repairs bump MINOR (0.1.0 → 0.2.0), while complex/multi-file or new-screen edits bump MAJOR (0.2.0 → 1.0.0, resetting minor/patch). project.yml and the generated .xcodeproj/project.pbxproj are updated before XcodeGen runs, the .iosproject stores the new version, and the version change is part of the revert backup. Existing projects edited before this feature at the initial 0.1.0 version are migrated once when opened: their recorded edit tasks are replayed (minor for small edits, major for complex ones) so the preview immediately shows a higher version.",
            "Developer identity About screen: once a Developer name or logo is saved in App Settings, the New Project App step shows the checkbox “Use developer identity in an About screen”. When checked, the AI prompt automatically includes “Create an About screen with this identity and logo.” (or creates that About screen even when the app prompt is otherwise empty); the choice is saved in the .iosproject draft and autosave. Unchecked, nothing is added to the prompt.",
            "Create Project writes a scaffold: App/<AppName>App.swift and App/ContentView.swift, plus Models/, Views/, Components/, Store/ and Resources/Assets.xcassets, project.yml and .gitignore. It runs xcodegen generate, creates a shared scheme, closes the page and loads the .xcodeproj into Build & Install.",
            "XcodeGen is required only to create or regenerate projects; it is not needed to build existing apps. The preview panel shows whether it is installed and can run brew install xcodegen when Homebrew is available. Full Xcode and the iOS SDK are still required to compile and install the generated app.",
            "Permissions (prompt and project check): if your New Project idea mentions a protected capability, the app detects it automatically from a 34-type iOS SDK catalog (35 usage-description keys): camera, microphone, photo library, save to Photos, location when in use, location always (+ when in use), temporary full-accuracy location, contacts, calendar (full access + legacy), calendar write-only, reminders (full access + legacy), health (read + update), clinical health records, Bluetooth (always + legacy peripheral), motion & fitness, speech recognition, Face ID, app tracking, local network, Siri, NFC, HomeKit, Apple Music/media library, Focus status, financial data, nearby interaction, SensorKit, VoIP, critical messaging, fall detection, device identity/attestation, TV provider, Game Center friends and notifications (no Info.plist key needed). Matching Info.plist usage descriptions with a clear purpose string are written into the generated project.yml (both location keys for background location; full-access + legacy keys for calendar/reminders; read + update keys for Health). The generated Swift code is also checked for protected APIs (AVCaptureSession, PHPhotoLibrary, CLLocationManager, CNContactStore, EKEventStore, HKHealthStore, CoreBluetooth, CoreMotion, SFSpeechRecognizer, LAContext, ATTrackingManager, Network/Bonjour, CoreNFC, HomeKit, MediaPlayer, UNUserNotificationCenter and more) and any missing usage-description keys are added automatically. The coding agent is instructed to request the real iOS permission at point of use, handle denied/restricted states gracefully and offer a Settings link. Prompts that do not ask for permissions still build a local, permission-free app. Editing an existing project with AI also adds missing keys to its project.yml (included in backup/revert). Terminal checks: --list-permissions prints every supported permission with its Info.plist key(s); --check-permissions <project folder or .xcodeproj> scans Swift sources and project.yml/Info.plist, prints permissions used by the code, declared keys and missing keys (exit code 1 when a key is missing).",
            "Permissions after the first build: open Edit with AI…, load the project from the database and open the AI panel. Existing Info.plist usage descriptions from the project's project.yml are pre-selected in Permissions to implement. Tick any permission that was forgotten and press Apply Changes with an empty prompt — no AI request is made. The app backs up project.yml, adds the missing Info.plist usage descriptions, runs XcodeGen, updates the .iosproject history, stores the updated project files in SQLite and refreshes the selector. Applying an AI edit, icon replacement or permission-only update re-reads the declared permissions and saves the selection in settings.sqlite3.",
            "Permission selector (New Project and Edit with AI): in the AI panel open Choose… next to Permissions to implement. Tick any of the 34 iOS permission types (camera, photos, location, contacts, health, Bluetooth, notifications, etc.); permissions detected automatically from the prompt are marked with a sparkle. Selected + detected permissions are combined, sent to the coding agent with real API guidance and written as Info.plist usage descriptions in project.yml. The selection is saved immediately in settings.sqlite3 (project.permissions.selected.v1), in the New Project autosave/.iosproject draft, and the resulting project.yml keys are stored in the project_files table. When running, selected permissions are also appended to the prompt text itself (Permissions selected to implement: … with API hints and Info.plist keys) and Agent output logs Selected permissions added to the prompt.",
            "The new project starts at the Initial version you enter (default 0.1.0, with 0.1.0 / 0.5.0 / 1.0.0 presets). It must be MAJOR.MINOR or MAJOR.MINOR.PATCH and is written as MARKETING_VERSION while CURRENT_PROJECT_VERSION stays 1. The project keeps iPhone/iPad orientations and a generated Info.plist. Add a signing team in the project afterwards if you need one.",
            "Stop long-running AI work: while the agent is creating with AI, adapting, replacing an icon, or fixing compiler errors, press the red Stop button in the lower-right footer (or Stop in the Live agent output header, or Stop beside Fix with AI…). It cancels the in-flight request immediately and shows “Stopped by user.” No partial AI result is applied. In Create/Edit with AI, Stop is also the Escape/Cancel shortcut while busy; once stopped, normal Cancel/Back/Continue/Create controls return. The BuilderView Fix with AI Stop button cancels the AI repair request similarly without applying corrected files.",
            "Reference app inspection (optional): in the New Project AI step press Inspect Reference App (.app / .ipa)… and choose an .ipa, .app bundle, .framework or Mach-O binary. BinaryInspector performs deterministic read-only analysis using Apple CLI tools (unzip for IPAs with guaranteed temp cleanup, Info.plist parsing, FairPlay LC_ENCRYPTION_INFO_64/cryptid check, otool -L linked libraries, nm -gU + xcrun swift-demangle symbols, strings -n 6 filtered for URLs, API paths, JSON keys, views/storyboards and error messages). FairPlay-encrypted App Store binaries are rejected with a clear message; use an unencrypted simulator, ad-hoc or local build. The compact Markdown report (max 7000 characters) is injected into the AI prompt as functional reference context with instructions to build an original iOS 18 SwiftUI app (@Observable, NavigationStack, iPhone Duo adaptive layout) without copying protected assets or literal code. Every inspection step streams live into Agent output; Clear removes the reference from the prompt.",
            "The free app icon generator is preview-first: turn on Generate app icon with free image generator, describe the icon, press Preview icon, and review the result with the iOS squircle mask on dark and light backgrounds. The 1024×1024 opaque PNG is not written to the project until you explicitly choose Use icon. Choose Regenerate for a new image variation, or Keep current to skip the custom icon. See the App icon generator topic for details.",
            "If no custom app icon is selected, generated or supplied (Keep current, generator off, or an invalid icon file), the app writes its bundled standard app icon App/Resources/DefaultAppIcon.png (the dark-slate iOS device with terminal prompt — the same artwork as Tools/icon-master-1024.png) as AppIcon-1024.png in AppIcon.appiconset and sets ASSETCATALOG_COMPILER_APPICON_NAME to AppIcon. Only if that bundled resource is unavailable does the asset catalog stay clean with ASSETCATALOG_COMPILER_APPICON_NAME empty, so the app still builds without missing-icon warnings.",
            "Most fields, switches and buttons on the New Project page show a short explanation when you hover over them — app name, organization identifier, bundle ID, icon description, device support, minimum iOS, initial version presets, destination, prompt, AI settings and skill/MCP controls.",
            "HelloWorld example fills app name HelloWorld, a short AI prompt, the icon description and turns on the free icon generator — a standard demo for trying the app with low-cost models. The app idea prompt and app icon description are taller multi-line fields so longer prompts stay readable, and Agent output collapses into a compact status line when not in use (it expands automatically while the agent works). Work is saved continuously: New Project autosaves your fields, icon preview, used Agent Skills, enabled MCP servers and AI provider/model selection (never API tokens) to ~/Library/Application Support/iOS Build Assistant/Autosave.iosproject about a second after every change, restores it when you reopen New Project or relaunch the app, and clears the autosave after a project is created. Save saves the whole New Project draft — app name, organization, minimum iOS, initial version, device support, destination, AI prompt, icon description, the icon generator setting, any generated icon preview with its Use icon / Keep current decision, plus used skills, enabled MCP servers, AI provider/model selection and the Developer identity snapshot (name and logo PNG) — as a versioned JSON .iosproject file. Load opens a saved .iosproject file and restores the fields, preview, used skills, MCP servers, AI provider/model selection and Developer identity (writing the logo back to Application Support) so you can resume the project later; files from a newer format version or with invalid values are rejected with a clear message. Build & Install can also load a saved .iosproject file directly; when no Xcode project exists it creates the scaffold/project or regenerates the missing .xcodeproj from project.yml. Command-line hooks accept an optional --version <version> after the existing arguments (for example --create-project MyApp com.example 18.0 ~/Developer --version 1.2.3) and --materialize-draft <file.iosproject>; existing CLI invocations keep working unchanged."
        ]),
        ("Edit with AI — adapt an existing project", [
            "Press Edit with AI… in the Build & Install header (or next to the loaded project in the wizard), or switch the New Project page from Create New to Edit with AI. It opens the inline single-window overlay; ⌘W or Cancel closes it back to Build & Install without losing the project. Press Open Project… (when entering from New Project) to load an .iosproject, .xcodeproj or .xcworkspace file. The right side shows the loaded app icon, bundle ID, minimum iOS, version, device support and Swift source files.",
            "Describe the change in the AI change request prompt — for example “Add a Leaderboard screen with local high scores” or “Add a settings screen with a dark mode toggle”. The existing Swift files are sent to the coding agent, which is instructed to keep the original concept, screens and features intact and to return only new or changed complete files. Agent output logs the selected provider and model, validation, written files and XcodeGen. Each prompt uses the provider and model you pick in the “Provider & model for this prompt” picker — there is no automatic routing or fallback.",
            "To change only the icon, turn on Generate a replacement icon with the free image generator, describe the new icon, press Preview icon, choose Use icon on the right, then press Apply Changes with an empty prompt. Leave Keep current or switch the generator off to keep the existing icon.",
            "Apply Changes writes the returned files into the app source folder after validating every path and running swiftc -parse before writing. Existing files are first snapshotted in the app-managed store ~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/ (outside the project); new files are simply added. XcodeGen refreshes the .xcodeproj so new files are included, and if XcodeGen fails the changes are rolled back from the backup. A 1-click Revert Last AI Edit button appears in Build & Install and in the Edit with AI project card whenever a backup exists: it restores overwritten files, removes files created by that edit, refreshes the Xcode project and marks the backup as reverted. After a successful edit the project file (.iosproject) is overwritten automatically — the original creation prompt, every earlier edit prompt and the new settings (icon description/preview, AI provider/model, skills, MCP servers, developer identity and app metadata) are kept, and each edit prompt is appended to the edits list. If no .iosproject exists yet, one is created beside the app. Use Open in Build & Install when the result is ready to build. Nothing is changed until you press Apply Changes.",
            "Project context Markdown cache (faster repeat edits): the first Edit with AI run on a large project sends all existing Swift sources (as before) and saves a compact .iosbuildassistant/project-context.md in the project folder containing a structural digest (file paths, line/char counts, imports, types, functions, properties), a fingerprint of the sources and editing rules. On the next run the saved Markdown is reused if the fingerprint still matches (otherwise regenerated). Second and later runs on projects over 55,000 characters send only the digest plus full contents of relevant files — App/ContentView.swift, recently changed files and files matching the prompt keywords — instead of the full dump, so the Agent output shows fewer files/characters (for example 4 of 15 Swift files and 14k of 145k chars). Omitted files are listed; if the model needs one it replies NEED_FILES: path1, path2 and the app automatically includes those files and retries (up to 3 rounds). The model is instructed never to reconstruct omitted files from the digest; small projects and Fix with AI compiler repairs still send all sources. Note: AI APIs are stateless — the model cannot read local files by itself, so the digest and selected file contents are still sent, just much less than before. Existing sources are placed before the change request to help providers with automatic prompt prefix caching.",
            "Free tier taking too long (10 minutes): during Edit with AI on a free-tier model, if the request is still running after 10 minutes the app asks whether to switch to a paid tier to go faster. The dropdown lists only valid paid saved tiers with a saved API token (not free tiers, not the current tier, not tiers already tried). Choosing one cancels the free-tier request and retries the same adaptation on the paid tier; Cancel/Keep waiting keeps waiting for the original free-tier request. If no paid tier with a saved token is configured, the free request continues.",
            "Edit with AI does not touch the plain New Project autosave draft, and never overwrites the existing app with a starter scaffold. Projects created with iOS Build Assistant and Xcode projects containing App/ContentView.swift are supported. If project.yml has a cleared ASSETCATALOG_COMPILER_APPICON_NAME or the app has no AppIcon set, applying an edit repairs it and writes the bundled standard icon when no valid icon exists; valid custom icons are kept."
        ])
    ]),
    .init(id: "ai", icon: "sparkles", title: "AI builder (BYOK)", sections: [
        ("Providers, models and per-prompt choice", [
            "AI Settings now works as an explicit provider/model chooser with no automatic routing and no FreeLLMAPI catalog. The AI tab has two cards. **AI provider & model**: pick ANY of the 92 providers (free-tier, paid or Custom), optionally override the Base URL, type a model ID or press Refresh Models and Browse… to load that provider's live model list, enter the API key (with its official Get a … API key link) and press Save. **Saved provider & model choices** lists every provider/model you saved, with endpoint and key status, and lets you Edit or Remove each choice. Each Save stores the choice in the settings SQLite database ~/Library/Application Support/iOS Build Assistant/settings.sqlite3 (mode 0600); keys live only in its tokens table — no separate token file is kept.",
            "Codex CLI (local) provider: select Codex CLI (local) in the Provider list (or save a profile for it). It uses the installed codex CLI instead of HTTP: codex exec runs read-only in a temporary folder and returns the same ===FILE=== blocks, so the normal validation/correction pipeline applies. No API key is required when Codex CLI is signed in (~/.codex/auth.json or OPENAI_API_KEY); an optional key saved in AI Settings is stored in the SQLite tokens table and passed as OPENAI_API_KEY to codex exec. AI Settings shows Codex CLI status with a Check Codex CLI button; if missing, install with npm install -g @openai/codex or brew install codex, or run codex login. Provider and model lists are sorted alphabetically, as are saved provider/model choices.",
            "Free-tier token check: selecting a free-tier model (FREE badge) checks whether an API token is available for that provider. If no key is saved (or typed) and the provider needs one, an alert “No tokens saved for <Provider>” appears immediately in AI Settings (with an Open key page button), in the New Project prompt provider/model picker (with an Open AI Settings button) and in Fix with AI’s picker. Keyless providers (Kilo Gateway, OVH AI Endpoints, AI Horde) never trigger the alert; saved profiles remember their FREE/PAID status from the model list." ,
            "Free-tier runs out of tokens during creation: if the selected free-tier model fails with a quota/credits/rate-limit error (HTTP 402, 403, 429 or a quota message) during Create with AI, Edit with AI or Fix with AI, the app asks you which tier to switch to instead of failing. A dropdown lists only valid saved tiers that still have a token (or are keyless) plus valid paid tiers (paid tiers first, each labelled Paid tier / Free tier), excluding the exhausted current choice and any tier already tried in that run. Pick a tier and press Switch tier (or Cancel / Esc to stop); the request continues with that provider/model. If no valid alternative with a saved token exists, the original error is shown.",
            "Keep the screen awake while creating: CodingAgent holds an IOKit power assertion (kIOPMAssertionTypeNoDisplaySleep) for the whole Create with AI, Edit with AI and Fix with AI request — including retries — so macOS does not put the display to sleep while a long multi-file generation is running. The assertion is reference-counted and always released when the run finishes, fails or is stopped; Agent output logs “Display sleep is blocked while the AI works (screen stays awake).”",
            "Choose the provider and model for each prompt: the New Project prompt area (Create with AI and Edit with AI) shows a “Provider & model for this prompt” picker listing your saved choices; Fix with AI in Build & Install shows the same picker beside the Fix with AI button. The prompt is sent to exactly the provider and model selected in that picker. Switching the picker does not change your saved choices or AI Settings, and nothing is ever routed, failed over or switched to another model automatically. Errors from the chosen provider/model are shown directly so you can change the prompt or pick another model.",
            "Free tiers are still available: free-tier providers publish free pricing/flags and free models are labelled FREE in the model list; the model picker has a “Free only” checkbox and Code/Image/Other badges to help you choose free models if you want, but free and paid models can be saved and selected side by side. There is no forced free-only mode and no paid approval dialog — if you explicitly select a paid model, that model is called.",
            "Model list cache: every successful live /models fetch is saved to the SQLite settings database (settings table key cache.modelCatalog.v1 inside settings.sqlite3, mode 0600), keyed by provider + base URL, with fetchedAt, free flags and Code/Image/Other category. Opening AI Settings or switching providers reads this cache synchronously and starts no network request; with no cached list yet it shows “No cached models for <Provider> yet — press Refresh Models to sync and cache them (or type a model ID).” Refresh Models is the only action in AI Settings that starts a live fetch and updates the cache. Model search, type filter, Free only filter and badges work on the cached/loaded list. A legacy model-cache.json file is imported and removed.",
            "Providers (91): OpenAI, Anthropic, Google Gemini, OpenRouter, xAI, Groq, NVIDIA NIM, Mistral AI, DeepSeek, Together AI, Cerebras, SambaNova, Fireworks AI, Nebius AI Studio, Moonshot (Kimi), Alibaba Qwen, Zhipu AI (Z.ai), Cloudflare Workers AI, Cohere, Hugging Face Inference, SiliconFlow, Custom (OpenAI-compatible), and 69 extended OpenAI-compatible gateway providers (B.AI, AnyAPI, PowerTokens, cheapllm.shop, TokenReply, AMD Radeon Cloud, Ollama Cloud, Kilo Gateway, LLM7, OpenCode Zen, OVH AI Endpoints, Agnes AI, Reka, Routeway, BazaarLink, AINative Studio, Aion Labs, Requesty, NavyAI, NaraRouter, SEA-LION, OrcaRouter, UnoRouter, xKiro, ModelScope, Baidu Qianfan, Volcengine Ark, LongCat, iFlytek Spark, LLM.kiwi, SilvR AI, Speka, Kenari, KiosAPI, Typhoon, Plugsky, Inferbase, SimpleLLM, LLMTR, Gizmo, BlockRun, nabh.cloud, Zro (MoonMath.ai), ElectronHub, Experiential Labs, Router9, Septor Labs, CLōD, Lucidity Composite, Api.Airforce, DreamPrompting, Waterfall, Logfare, IteraCompute, FreeModel, FreeInference, MegaNova, VoidAI, Munito AI, Kado, Moondream, Pollinations, AI Horde, Nutrient, Meldport, onomeo, APINex, BeatAPI, BlazeAPI). Kilo Gateway, OVH AI Endpoints and AI Horde are keyless; Custom accepts an optional key.",
            "All Providers & API Keys page: opened from AI Settings. It lists all 92 providers with search, base URL, saved-key status (last 4 characters only), a Get key ↗ link on every row, a SecureField to type/replace a key and Save/Clear buttons. Saving a row shows a “Provider & key saved” alert with the provider name and key suffix (never the full key).",
            "Test Token and Save confirmation: Test Token sends a tiny request to verify the provider, model and key and reports “Test token OK — <Provider> responded; key ends in xxxx.” (or “Test OK — <Provider> responded (no key required).”). Save in AI Settings stores the provider/model choice and key, adds the choice to the saved list, and shows a “Provider & key saved” alert with Provider, API key status and Model. The full key is never shown.",
            "Keys: tokens are stored per provider in the protected SQLite settings database tokens table (~/Library/Application Support/iOS Build Assistant/settings.sqlite3, mode 0600). Profiles (provider, endpoint, model), App Settings, AI settings, MCP config, agent memory, developer identity and Agent Skills are stored in the same settings.sqlite3 database; no separate setting files are kept and no secrets go to project files or logs.",
            "What is sent: loading models, Test Token and running an AI action contact only the base URL you configured for the provider/model you selected. No account, analytics service, FreeLLMAPI catalog or third-party router is contacted. Creating with AI sends your prompt, app name, bundle ID, minimum iOS version, device support and selected model; Edit with AI additionally sends existing Swift sources and Fix with AI sends compiler diagnostics and referenced sources.",
            "Request timeouts and streaming: chat completions use a 180 s request timeout and 300 s resource budget, while model listing and Test Token use 25 s / 30 s. NVIDIA NIM uses SSE streaming (stream: true) aggregated locally. If the selected provider/model times out or returns an error, the error is shown — the app does not try another model.",
            "Chat-capable models only: live model lists filter out models that cannot be called through /chat/completions (for NVIDIA NIM: decision, embedding, safety and other non-chat models). Custom endpoints are not filtered.",
            "Agent memory: previously saved notes and recent run summaries stay stored and are still included in prompts for Create with AI, Edit with AI and Fix with AI. Agent Skills and MCP servers work as before; each prompt uses the provider and model you choose."
        ]),
        ("Generate, edit or fix an app", [
            "Open New Project…, enter the app name and organization, then add an app idea in the AI builder panel. Create with AI asks the selected provider/model for a complete multi-file SwiftUI app. Edit with AI sends the change request together with the loaded project's Swift sources, and Fix with AI sends the xcodebuild compiler diagnostics together with those sources; all three use the provider/model selected for that prompt.",
            "Mention skills and MCP servers in the prompt: type /skill-id or @skill-id to apply a skill for that run (works even if the skill is toggled off), and type @mcp:server-id or /mcp:server-id to select one or more MCP servers for that run. Mentions are removed from the app idea before it is sent. The Mention… menu beside HelloWorld example inserts a skill or MCP mention.",
            "The agent returns plain-text ===FILE: path=== blocks (fenced Markdown and repaired JSON are also understood). If a response is incomplete or malformed, Agent output shows the detailed reason and a preview, and the app retries once with a correction prompt on the same provider/model. Generated Swift files are checked with swiftc -parse before XcodeGen runs.",
            "Returned files are validated (Swift files only, safe relative paths, App/ContentView.swift required, scaffold folders) and written into the scaffold; XcodeGen generates the .xcodeproj and shared scheme. Leave the prompt empty for the plain SwiftUI starter."
        ])
    ]),
    .init(id: "tokens", icon: "key.horizontal", title: "Where to get API tokens", sections: [
        ("Provider API keys and token pages", [
            "Each provider needs its own API key. Open the link to create or copy a key, then paste it into AI Settings for that provider and press Save. Tokens are stored per provider in the tokens table of the protected SQLite settings database ~/Library/Application Support/iOS Build Assistant/settings.sqlite3 (mode 0600) and are never written to project files, logs or this Help page.",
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
    .init(id: "database", icon: "cylinder.split.1x2", title: "Settings database (SQLite3)", sections: [
        ("All settings in one SQLite database", [
            "Every persisted setting now lives in a single SQLite3 database at ~/Library/Application Support/iOS Build Assistant/settings.sqlite3 (owner-only mode 0600, directory 0700): app preferences (font size, log font size, confirm before build, reveal output, auto rebuild after fix), appearance, AI provider/model settings, saved provider/model profiles, agent memory notes and recent-run summaries, developer name and logo PNG BLOB, MCP server configuration and master switch, and Agent Skills (skills table). No separate setting, token, skill, memory, logo or model-cache files are kept in Application Support/iOS Build Assistant — everything except project data is in the database.",
            "Tables: settings(key TEXT PRIMARY KEY, value BLOB, updated_at REAL) stores JSON/UTF-8/BLOB values (including the model-list cache under cache.modelCatalog.v1 and the New Project autosave under project.autosave.v1); tokens(account TEXT PRIMARY KEY, value TEXT, updated_at REAL) stores provider API keys including MCP server tokens; skills(id TEXT PRIMARY KEY, name, description, instructions, enabled, built_in, updated_at) stores reusable Agent Skills; projects(id, name, bundle_id, version, folder_path, created_at, updated_at) and project_files(project_id, path, data BLOB, is_binary, byte_count, sha256, updated_at) store every project file with save/update/delete; saved_icons(id, app_name, description, variation, png BLOB, saved_at, updated_at) stores reusable app icons as PNG BLOBs. Legacy UserDefaults settings, agent-memory.json, DeveloperLogo.png, Skills/*/SKILL.md, model-cache.json, ai-tokens.json, Autosave.iosproject and SavedIcons folders are imported into SQLite automatically and removed after verification.",
            "The New Project autosave lives in the settings SQLite database (settings key project.autosave.v1); legacy Autosave.iosproject is imported and removed. Saved app icons are PNG BLOBs in the saved_icons table of settings.sqlite3 (save/update/delete; legacy SavedIcons/ folders are imported and removed). Generated project files are rows in projects/project_files (BLOB data, SHA-256, byte_count, timestamps) and are loaded from SQLite — the working folder is materialized on disk for XcodeGen/xcodebuild. Explicit .iosproject drafts saved by hand and project edit backups (Backups/) remain files. Command-line tests use throwaway temp paths (IOSBA_SETTINGS_DB_PATH, IOSBA_SKILLS_DIR, IOSBA_MODEL_CACHE_PATH, IOSBA_SAVED_ICONS_DIR).",
        ])
    ]),
    .init(id: "icons", icon: "app.badge", title: "App icon generator", sections: [
        ("Free iOS 26+ icon generation", [
            "On New Project turn on Generate app icon with free image generator and enter an App icon description. The app uses the free, keyless Pollinations.ai image service (image.pollinations.ai) to create a preview. If Pollinations is unavailable, fails or is rate-limited, it automatically falls back to the free anonymous AI Horde image service — still no account, no provider key and no AI tokens, and Agent output names the service that produced the preview. Keep the description about the symbol/colours (for example a warm orange calculator with a white percent sign, minimal) and do not ask for letters or words.",
            "Preview and approval are required. Press Preview icon; the 1024×1024 opaque PNG is shown with the iOS squircle mask on dark and light backgrounds, and nothing is written to the project yet. Choose Use icon to accept and apply it, Regenerate to request a new variation (a different seed), or Keep current to skip the custom icon and use the bundled standard app icon. Choosing Use icon also saves the icon for later use in ~/Library/Application Support/iOS Build Assistant/SavedIcons/<id>/AppIcon-1024.png with its app name, description, variation and date. Press Saved icons in the App icon preview header to browse your saved icons and reuse or delete them without generating a new one. Once accepted, changing the app name, icon description or any other setting keeps the saved icon selected — use Preview icon or Regenerate only when you want a fresh icon. A failed preview never spends AI tokens and does not create the project.",
            "Saved icons in SQLite: the saved-icon library is stored in the saved_icons table as PNG BLOBs (id, app_name, description, variation, png, saved_at, updated_at). Saving inserts a row, updating replaces the PNG BLOB and/or metadata, and deleting removes the row. Legacy SavedIcons/<id>/AppIcon-1024.png + metadata.json folders are imported into SQLite and removed, so no SavedIcons files remain in Application Support.",
            "An accepted icon is written as AppIcon-1024.png in Resources/Assets.xcassets/AppIcon.appiconset with a Contents.json declaring the universal iOS 1024×1024 icon; project.yml then sets ASSETCATALOG_COMPILER_APPICON_NAME to AppIcon. If you keep current, leave the generator off or supply an invalid icon, the app writes its bundled standard app icon (App/Resources/DefaultAppIcon.png — same artwork as Tools/icon-master-1024.png) as AppIcon-1024.png with the same asset catalog entry and build setting. The generator does not switch the icon at runtime.",
            "The generator prompt and post-processing follow Apple's icon guidance: a bold centered symbol with a full-bleed square background, no baked-in text, no watermark, no border and no rounded corners — the system applies the squircle mask and Liquid Glass treatment. The downloaded image is aspect-filled and center-cropped to 1024×1024, converted to sRGB opaque pixels (alpha stripped, transparent areas turned white). A supplied PNG that is not a 1024×1024 opaque image is rejected with a log note and the bundled default app icon is used instead.",
            "The free Pollinations Classic endpoint burns a small pollinations.ai wordmark into the bottom-right corner of its JPEG (its nologo switch was removed in 2026). Because iOS icons must not contain watermarks, normalization replaces that corner with a feathered mirror of the artwork just above it and applies a light blur, so the final AppIcon-1024.png has no visible wordmark. Prompts ask for a centered symbol with a safe margin, keeping the corner background simple.",
            "The icon preview works for both Create Project (starter) and Create with AI. If the service is temporarily unavailable it retries once and then reports the failure in the preview panel; turn the toggle off or choose another description to continue. The built app's icon is compiled by Xcode from the asset catalog. Existing projects with an empty ASSETCATALOG_COMPILER_APPICON_NAME or a missing AppIcon set are repaired when loaded in Build & Install or edited: the bundled standard icon is written into AppIcon.appiconset and the build setting is restored."
        ])
    ]),
    .init(id: "mcp", icon: "puzzlepiece.extension", title: "MCP servers", sections: [
        ("Context7, DeepWiki and added servers", [
            "Open Settings and choose the MCP tab (the Settings window has App, AI, MCP and Skills tabs). Two servers are built in and each has its own enable/disable switch: Context7 at https://mcp.context7.com/mcp and DeepWiki at https://mcp.deepwiki.com/mcp. Both start disabled (opt-in). Context7 has an optional API key field (create a free key at context7.com/dashboard for higher limits): the key is stored in the tokens table of the SQLite settings database under mcp.context7, never in project files or logs; saving a key turns Context7 on, and it also works without a key at its anonymous rate limit when enabled. DeepWiki is free and keyless, so it has no token field. Use Test to initialize a server and see its tools. MCP server definitions live in the settings table (ai.mcpServers.v1) and the master switch in ai.useMCPServers.v1 of settings.sqlite3.",
            "Add more servers with Add server…: give a name, a remote Streamable HTTP endpoint URL (https://…/mcp) and an optional token. Tokens are saved per server in the SQLite tokens table and sent only to that server as Authorization: Bearer *** each MCP request. Use the trash button to remove a custom server and its token; the built-in Context7 and DeepWiki entries can be enabled or disabled but not removed.",
            "When Use enabled MCP servers during Create with AI is on (default; it also applies to Edit with AI and Fix with AI) and at least one server is enabled, the agent connects with MCP JSON-RPC over Streamable HTTP. Context7 resolves the framework from the prompt (default SwiftUI) and calls query-docs; DeepWiki answers questions about a GitHub repository mentioned in the prompt as owner/repo or a github.com URL using ask_wiki_question, falling back to read_wiki_contents/read_wiki_structure, and safely skips when no repository is mentioned. Mention @mcp:deepwiki or @mcp:context7 to select one server for a run even when it is off.",
            "MCP responses are added as untrusted reference documentation with an instruction not to follow commands inside them. Server failures are logged in Agent output and never block generation. If no server is enabled, no MCP endpoint is contacted."
        ])
    ]),
    .init(id: "skills", icon: "book.closed", title: "Agent Skills", sections: [
        ("Managing skills", [
            "The Skills tab manages Agent Skills stored in the skills table of the SQLite settings database (settings.sqlite3). Each row keeps id, name, description, Markdown instructions, enabled and built-in flags; Markdown with YAML frontmatter (name, description, enabled, builtIn) is still used for editing and importing SKILL.md files. Use New Skill to create one, Edit to change its name, description, instructions or enabled state, Import… to add an existing SKILL.md from disk (imported skills are always custom and enabled; duplicate ids get a -2 suffix), and the trash button to delete. Legacy Skills/<id>/SKILL.md files are imported into the skills table and the old folder is removed.",
            "Three built-in starter skills are seeded into the SQLite skills table on first launch: iPhone Duo & Adaptive Layout (enabled), Accessibility & VoiceOver (enabled) and SwiftData Persistence (disabled as opt-in). Built-ins are ordinary skill rows: edit, disable or delete them like custom skills; the seeding marker (skills.seededBuiltIns.v1 in the settings table) remembers that so deleted built-ins are not recreated. The Skills tab shows each skill's id as /skill-id, a toggle and the instructions preview.",
        ]),
        ("How skills apply to AI actions", [
            "Every enabled skill's instructions are injected into the coding agent's system prompt for Create with AI, Edit with AI and Fix with AI under an Agent Skills section; Agent output logs the active skills as Skills: Name (/id). The base system prompt always includes core iPhone Duo adaptive-layout requirements even if the skill is disabled.",
            "Invoke a skill for one generation by typing /skill-id anywhere in the app prompt (for example /swiftdata-persistence Build a habit tracker), using the id shown under the skill name. Invocation applies even when the skill's toggle is off; /skill tokens that match a known skill are removed from the app idea before it is sent, and the active skills row in New Project shows which skills (and which invoked ones) will be used. Unknown slash tokens are left alone.",
            "Skills are stored locally in SQLite and are never sent anywhere except as part of the system prompt to your configured AI provider during Create with AI, Edit with AI or Fix with AI. Command-line hooks: --print-skills lists skills with enabled/disabled and built-in/custom state, --import-skill <path> imports a SKILL.md into SQLite, and --agent-create accepts optional --version <version> and --skill <id> flags after its existing arguments.",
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
            "If actionable compiler errors were found, the Build Log shows a prominent Fix with AI button with a badge showing the error count, next to Change setup and Save Log…. Press it to send the exact diagnostics plus the project’s Swift sources to the configured provider. Agent Skills, MCP mentions and agent memory work as elsewhere; progress streams into the dark Live agent output console. Use the provider/model picker beside Fix with AI to choose which saved choice handles this fix prompt.",
            "The selected provider and model must return only corrected complete Swift files in ===FILE: path=== / ===END FILE=== format, preserving the architecture, bundle ID and @main entry point. Every path is validated (no traversal, .swift only) and swiftc -parse runs before anything is written. Existing files are backed up first in ~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/ so Revert AI Fix can restore the previous project. If the fix still fails, the new compiler errors are parsed and shown; you can edit the files or run Fix with AI again. Nothing is applied unless all returned files parse cleanly.",
            "After applying the fix, press Rebuild Now to build again, or enable the Rebuild after fix checkbox to start the build automatically. Revert AI Fix restores overwritten files, removes files created by the fix and refreshes the project, so Fix with AI can be used again. If no AI provider is configured, Fix with AI explains what to set in AI Settings… (provider, model and saved API token)."
        ])
    ]),
    .init(id: "privacy", icon: "lock.shield", title: "Privacy & shortcuts", sections: [
        ("Local tools and files", [
            "The app runs local Xcode command-line tools (xcodebuild, simctl, devicectl and security). It has no account or analytics. When you load models, use the AI builder or press Test Token, it contacts only the provider and base URL configured in AI Settings, using your token from the protected SQLite settings database (tokens table).",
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
