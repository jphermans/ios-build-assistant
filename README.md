<p align="center">
  <img src="docs/banner.png" alt="iOS Build Assistant — build, sign, export and install iOS and iPadOS apps from a native macOS app" width="100%">
</p>

<p align="center">
  <a href="https://github.com/jphermans/ios-build-assistant/releases/latest">
    <img src="https://img.shields.io/badge/Download-DMG-2f81f7?style=for-the-badge&logo=apple&logoColor=white" alt="Download the latest DMG">
  </a>
  <img src="https://img.shields.io/badge/macOS-14%2B-111827?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 14 or newer">
  <img src="https://img.shields.io/badge/SwiftUI-native-14b8a6?style=for-the-badge&logo=swift&logoColor=white" alt="Native SwiftUI app">
  <img src="https://img.shields.io/badge/universal-arm64%20%2B%20x86__64-8b5cf6?style=for-the-badge&logo=apple&logoColor=white" alt="Universal binary">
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

> **Requirements:** macOS 14+ and full **Xcode 16+** selected with `xcode-select`. The standalone Command Line Tools do not include the iOS SDK.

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
- **AI builder (BYOK):** add an app idea and a coding agent writes a multi-file SwiftUI app using your own provider, model and API key. Tokens live in a protected owner-only file. Model lists come live from the provider after a valid token is entered — OpenAI, Anthropic, Google Gemini, OpenRouter, xAI, Groq, NVIDIA NIM, Mistral AI, DeepSeek, Together AI, Cerebras, SambaNova, Fireworks AI, Nebius, Moonshot, Alibaba Qwen or a custom endpoint — never from a hardcoded list, and only coding-capable models are shown.
- **Free model quota switching:** when a free model runs out of tokens (OpenRouter `:free` daily/minute pool, Retry-After/X-RateLimit-Reset, 402 credits, daily quota), the app records the reset time, shows a warning icon before exhausted model names, and automatically switches to the next free model with tokens. When the current provider has no free tokens left, it can switch to another free-tier provider with a saved API key (Google Gemini, Groq, Cerebras, Mistral, NVIDIA NIM, SambaNova, Nebius, Qwen or OpenRouter).
- **Paid tiers with consent:** if every free model and fallback provider is out of tokens, an alert asks whether a paid tier may be used and a picker lets you choose which provider and model to continue with. Paid models are never used silently and the choice applies only to that generation.
- **MCP servers (Context7 built in):** the **MCP** tab in Settings includes a built-in Context7 server with an optional API-key field and supports adding more remote Streamable HTTP MCP servers with their own optional tokens. Enabled servers are queried automatically during Create with AI for current framework docs and added to the agent prompt as reference context.
- **Free iOS 26 app icon generator:** New Project has an **App icon description** field and **Generate app icon with free image generator** toggle. The free, keyless Pollinations image service creates artwork that the app normalizes to a 1024×1024 opaque sRGB PNG — full-bleed, no text, no rounded corners, no transparency, and with the free service's corner wordmark blended away from the surrounding artwork — written into `AppIcon.appiconset` with the project's app-icon build setting enabled.
- **Appearance:** System, Light or Dark from App Settings, applied immediately to every page and remembered.
- **Font size &amp; app preferences:** App Settings includes **Font size** (Small, Default, Large, Extra Large) for all interface text, a separate **Build log &amp; Agent output** font size, **Confirm before starting a build**, **Reveal output folder after a successful build** and **Reset App Settings** — all applied immediately and remembered.
- **Signing from Xcode settings:** Team IDs are read from Xcode’s saved Accounts teams and installed provisioning profiles when available, and Manual signing lists installed Xcode profiles — so signing can be configured without opening Xcode.
- **One-click example:** **TipSplit example** fills a short, low-token tip-calculator prompt and app name ready for the AI builder.
- **Live agent output:** while the agent works, an animated sparkle icon and an **Agent output** log show each step — provider/model, request, response size and time, validation results, file list, writes and XcodeGen — with a running timer.
- **Compiler + AI in About:** the About page states that the app is both a compiler workbench and an AI app builder.
- Opens `.xcodeproj` or `.xcworkspace`, or scans a folder for projects.
- Lists shared schemes with `xcodebuild -list -json`.
- Supports **iPhone**, **iPad** and **Simulator** destinations.
- Shows every command and line of tool output in a live build log; **Save Log…** writes it to disk.
- Keeps each run in a timestamped output folder with the archive, IPA and generated `ExportOptions.plist`.
- No account, no telemetry, no background service.

---

## 📸 Screenshots

<p align="center">
  <img src="docs/screenshots/main.png" alt="iOS Build Assistant main window with Environment ready, project, build settings, signing auto-filled from Xcode and separate New Project…, App Settings…, AI Settings… and Help buttons" width="900">
</p>

<p align="center"><sub><b>One window, ready to build.</b> Environment check, project, build settings, signing from Xcode and output in a single window — with separate <b>App Settings…</b> and <b>AI Settings…</b> pages and everything else opening in place.</sub></p>

### 🆕 New iOS Project

<p align="center">
  <img src="docs/screenshots/new-project.png" alt="New iOS Project page with the app icon description and free image generator toggle, TipSplit example button, AI builder prompt, AI multi-file app preview, scaffold folders and XcodeGen status" width="860">
</p>

<p align="center"><sub><b>Create a project without Xcode.</b> Press <b>TipSplit example</b> for a short, low-token demo prompt, or type your own. The preview shows the generated app screen, bundle ID and scaffold folders before a single file is written.</sub></p>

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
  <img src="docs/screenshots/app-settings.png" alt="App Settings page in the single main window showing Appearance, Text & display font sizes, Build behavior toggles and Reset" width="520">
</p>

<p align="center"><sub><b>App Settings.</b> Appearance, a font-size scale for the whole interface, a separate Build log &amp; Agent output font size, build confirmation and reveal-output behaviour, plus Reset. Changes apply immediately and stay out of the way.</sub></p>

<p align="center">
  <img src="docs/screenshots/settings.png" alt="AI Settings page in dark mode showing loaded coding models from OpenRouter, Free models only enabled, the Free model router list and the API key panel" width="388">
  <img src="docs/screenshots/settings-light.png" alt="AI Settings page in light mode showing the live model list, free-only filter, free model router and API key panel" width="388">
</p>

<p align="center"><sub><b>AI Settings: live coding models, free-only filter and free model router.</b> Choose a provider; load its real coding-capable model list with your token; filter to <code>$0</code> models where the provider publishes pricing; and put the free models you want into the router in your own order for automatic failover. App Settings and AI Settings are separate tabs in the same single window.</sub></p>

<p align="center">
  <img src="docs/screenshots/free-quota.png" alt="AI Settings showing a warning icon before a free model with no free tokens left, the cross-provider fallback toggle and a router list with a warning icon before the exhausted model" width="760">
</p>

<p align="center"><sub><b>Free quota switching &amp; cross-provider fallback.</b> The warning triangle before a model name means no free tokens are left until its reset time; exhausted models are skipped automatically and the agent can switch to another free-tier provider with a saved API key.</sub></p>

<p align="center">
  <img src="docs/screenshots/mcp.png" alt="MCP Servers settings tab showing the built-in Context7 server enabled with an API key field, Test/Save buttons, Add server panel and how MCP is used" width="760">
</p>

<p align="center"><sub><b>MCP servers.</b> The MCP tab includes Context7 with an optional API-key field stored in the protected token file, plus user-added remote Streamable HTTP servers with their own tokens. Enabled servers supply current framework docs to Create with AI.</sub></p>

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
  <img src="docs/screenshots/help.png" alt="Built-in Help page showing the MCP servers topic in the single main window" width="620">
  <br>
  <sub>Help → iOS Build Assistant Help (⌘?) opens in the same window and covers new projects, the tool check, destinations, signing, export methods and troubleshooting.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/about.png" alt="About iOS Build Assistant showing Compiler + AI app builder and version" width="360">
  <br>
  <sub>About makes it clear this is a compiler workbench <b>and</b> an AI app builder.</sub>
</p>

---

## 🚀 How to use

### 1. App Settings and AI Settings

All pages open in the **same single main window**: New Project, App/AI Settings, Help and About overlay Build & Install (which stays alive underneath), so Command-Tab shows one iOS Build Assistant window. Open settings from the header or the app menu (**App Settings… ⌘,**, **AI Settings… ⇧⌘,**). The **AI Settings…** button on the New Project page opens the AI tab; closing settings returns to the New Project draft. **⌘W** closes the current page before the window, and Escape closes a page from its Close/Cancel button.

**App Settings** — applied immediately and remembered; nothing is sent over the network:

- **Appearance** — System, Light or Dark.
- **Font size** — Small, Default, Large or Extra Large; scales interface text across the whole app.
- **Build log &amp; Agent output** — Small, Default or Large for the monospaced Build Log and Agent output panels.
- **Build behavior** — **Confirm before starting a build** (show the Review Build summary alert; when off, Review Build/Start Build starts immediately) and **Reveal output folder after a successful build** (open the timestamped run folder in Finder).
- **Reset App Settings** — restore appearance, font sizes and build behaviour to defaults; AI provider, models, router and keys are not changed.

**AI Settings:**

- **Provider** — OpenAI, Anthropic, Google Gemini, OpenRouter, xAI, Groq, NVIDIA NIM, Mistral AI, DeepSeek, Together AI, Cerebras, SambaNova, Fireworks AI, Nebius AI Studio, Moonshot (Kimi), Alibaba Qwen or **Custom (OpenAI-compatible)** for local servers / proxies.
- **Base URL** — prefilled for the selected provider and editable; for custom endpoints it accepts any OpenAI-compatible URL.
- **Model** — loaded live from the provider, not guessed from a hardcoded list. Selecting a provider fetches its current models as soon as a valid token is available (stored or typed); **Load Models** reloads them and **Browse…** opens a searchable list. Only coding-capable models are listed: provider-native coding families are trusted, aggregators are filtered by known coding families, model size and catalogue descriptions, and roleplay/creative-only, tiny and non-chat models are removed (custom endpoints are not filtered). A saved model that is no longer offered is replaced from the live list with a note, and **Save** refuses a model that is not in the loaded list for built-in providers.
- **Where models come from** — OpenAI, xAI, Groq, NVIDIA NIM, Mistral AI, DeepSeek, Together AI, Cerebras, SambaNova, Fireworks AI, Nebius AI Studio, Moonshot and Alibaba Qwen use their OpenAI-compatible `GET /models` with `Authorization: Bearer` (base URLs are pre-filled for each provider). OpenRouter uses `GET /api/v1/models?limit=500` with Bearer and follows `links.next`; Anthropic uses `GET /v1/models` with `limit=1000`, `after_id` pagination and `x-api-key` (falling back to `Authorization: Bearer` per the current Models API reference); Google Gemini uses `GET /v1beta/models?key=…&pageSize=1000` with `pageToken` pagination and keeps only `generateContent` models. Embedding, speech, audio, image/video, moderation, `:batch` and retired models are filtered out.
- **Free models only** — when the provider publishes per-model pricing or free flags (OpenRouter's `$0` pricing and `:free` variants, or providers such as SambaNova/Together that return a pricing field), turn on **Free models only** to show only the free coding models. Providers without per-model pricing are shown all models with a note explaining that the filter is unavailable; a general free tier or trial is never guessed.
- **Free model router** — add the free models you want the router to switch between using **Add free model…** or **Add all loaded free models**, reorder them with the up/down arrows and remove any you do not want. The list is saved per provider as JSON data and reloads when Settings is reopened. The selected model is tried first; when a free model runs out of tokens, is rate-limited, unavailable, returns a server error or produces unusable output, the agent logs the switch and retries the next free model with tokens in router order. The router verifies the live free list before switching (falling back to the configured order if verification fails) and skips entries no longer listed as free. Authentication errors (401 or an invalid-key 403) still stop and ask for a settings change.
- **Free quota switching &amp; cross-provider fallback** — quota/cooldown rules are modelled on FreeLLMAPI, OmniRoute and LiteLLM. A model- or provider-level quota mark stores the reset time and is shown as an **orange warning triangle before the model name** in Browse…, the router list, Add free model…, the Model field and the provider panel (hover for reason and time); short rate-limits use a clock icon and unavailable models a red octagon. OpenRouter’s shared `:free` pool marks all `:free` routes on a platform 429/402, while an upstream 429 marks only that model. Reset hints are parsed from `Retry-After`, `X-RateLimit-Reset` (milliseconds on OpenRouter), and body fields such as Gemini’s `retryDelay`; daily quotas fall back to next UTC midnight (Google: midnight Pacific), with all waits capped at 24 hours. **Switch to another provider when this provider has no free tokens left** is on by default: when no free model on the current provider has tokens, the agent checks other free-tier providers with a saved API key (configured routers first, then their live preferred free models, up to three per provider). An already-marked selected model is skipped before a request. **Reset quota marks** clears the marks immediately; marks also expire at their reset time or clear after a successful request.
- **Paid tiers when free models run out** — when the last free route is exhausted during Create with AI, the app lists paid-capable models from the providers that already have saved keys. If there are any, an alert asks **Use a paid tier…** or **Cancel**; Use opens a sheet listing **Provider · Model**, shows the provider/model and a warning that paid credits may be charged, and retries once with that model. Paid models are never used silently; the decision is per generation and does not change AI Settings or clear free-pool quota marks.
- **MCP tab** — Context7 (`https://mcp.context7.com/mcp`) is built in with a **Context7 API key (optional)** field; saving a key stores it in the protected token file under `mcp.context7` and turns Context7 on. **Add server…** adds any remote Streamable HTTP MCP endpoint with a name, URL and optional token (stored as `mcp.<id>` and sent only to that server). **Test** runs MCP `initialize` + `tools/list` and reports the tools. A master toggle controls use during Create with AI. When enabled, Context7 resolves the framework from the prompt (default SwiftUI) and calls `query-docs`/`get-library-docs`; other servers are queried through their first search/docs/query tool that accepts a prompt. MCP results go into the system prompt as untrusted reference documentation; failures are logged in Agent output and never block generation.
- **API key** — paste your own key. It is stored per provider in a **protected token file** (`~/Library/Application Support/iOS Build Assistant/ai-tokens.json`, owner-only permissions `0600`, directory `0700`), never in UserDefaults, project files or logs. Once a token is entered, a **Test Token** button appears in the API Key panel (keyless custom endpoints show **Test Endpoint**). Use the eye button to reveal and **Clear** to remove a stored token.
- **Save** stores the non-secret provider/model/base URL and posts a change notification so an open New Project page updates immediately.

Custom endpoints work without a key for local servers such as Ollama or LM Studio. No token is needed until you actually use the AI builder or press Test Token / Test Endpoint.

### 2. Create a new project (optional)

Click **New Project…** in the header, or press **⌘N** (File › New iOS Project). This opens the New iOS Project page over Build & Install inside the same single window:

- **App name** — letters and numbers, starting with a letter, such as `MyApp`.
- **Organization identifier** — reverse-DNS, such as `com.example`; the bundle ID is derived as `com.example.MyApp`.
- **AI builder prompt** — describe the app you want, or press **TipSplit example** to fill the name and a short, low-token tip-calculator prompt. With a configured provider the button becomes **Create with AI**; the agent returns a multi-file SwiftUI app and the app validates and writes it into the scaffold. Leave the prompt empty for the plain starter.
- **App icon description / free icon generator** — turn on **Generate app icon with free image generator** and describe the icon (symbol/colours, no text). Before anything is written the app asks the free, keyless Pollinations.ai image service for artwork, normalizes it to a 1024×1024 sRGB opaque PNG (alpha stripped, aspect-filled, no rounded corners or baked-in text) and writes `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` + `Contents.json`; `project.yml` sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`. The free service burns a small corner wordmark into its JPEG; normalization masks that corner with a feathered mirror of the artwork above it and a light blur so the final icon has no visible watermark. Works for both plain Create Project and Create with AI; a failed icon request stops before spending AI tokens.
- **Agent output** — while the agent works, an animated sparkle icon and a live **Agent output** panel show provider/model, endpoint, request, response size and timing, MCP context retrieval, validation, the file list, writes and XcodeGen, plus a running timer. If every free model/provider runs out of tokens, an alert asks whether to use a paid tier and which provider/model to continue with.
- **Device support** — iPhone, iPad or iPhone + iPad (`TARGETED_DEVICE_FAMILY` 1, 2 or `1,2`).
- **Minimum iOS** — deployment target for the generated app (default `18.0`).
- **Location** — parent folder; the project is created in `<location>/<AppName>`. Existing folders are refused so nothing is overwritten.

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

With **Create with AI**, the agent returns a root `App/ContentView.swift` plus separate files in `Models/`, `Views/`, `Components/` and `Store/` using modern iOS 18 SwiftUI (`@Observable`, `@State`/`@Bindable`, `NavigationStack`, `ContentUnavailableView`, etc.). Model lists are live from the provider and limited to coding-capable models; the agent is asked for plain-text `===FILE: path===` / `===END FILE===` blocks rather than JSON, so Swift quotes and newlines need no escaping. The parser also accepts fenced Markdown file sections and JSON (with control-character, trailing-comma, alternate-key and fenced/prose repairs) as fallbacks. The app validates every path (Swift files only, no traversal, no second `@main`, at least four files and uses the scaffold folders), writes the files, runs `xcodegen generate` and loads the new project. If the selected model runs out of free tokens, is unavailable, rate-limited, returns a server error or keeps producing unusable output, the **free quota router** logs the failure, marks the exhausted model/provider with a reset time, and automatically retries the next free model with tokens — then free models on another free-tier provider with a saved key when the current provider has no free tokens left. If a response is still unusable, the Agent output records the detailed reason and a short preview and the app retries once with a correction prompt requesting the file-block format. AI-generated code is model output — review it and build it in Build & Install.

The plain starter begins at version `0.1.0` (build 1). **Create Project** writes the scaffold, `project.yml` and `.gitignore`, runs `xcodegen generate`, creates a shared scheme, closes the page and loads the new `.xcodeproj` into Build & Install.

XcodeGen is required only to create or regenerate projects — it is not needed to build existing apps. If it is missing, the preview panel shows an **Install** action when Homebrew is available. Full Xcode and the iOS SDK are still required to compile the generated app.

### 3. Check the Environment panel

The first panel at the top lists what your Mac has:

- **REQUIRED TO BUILD:** full Xcode 16+ and its iOS SDK.
- **OPTIONAL · NOT NEEDED TO BUILD:** XcodeGen and Homebrew.

When everything required is ready, the panel collapses to a short summary. Click the chevron to see versions and optional-tool status. If Xcode is missing, use **Open App Store**; if Xcode is installed but the command-line tools are selected, **Use Xcode** asks macOS for administrator approval and switches it with `xcode-select`. **Review Build…** stays disabled until the required tools are ready.

### 4. Open a project

- **Open Project…** — choose a `.xcodeproj` or `.xcworkspace`.
- **Scan Folder…** — choose a folder; if it contains several projects, pick one from the sheet.
- Pick a shared scheme once the scheme list loads.

### 5. Set up the build

- **Configuration:** Release (default) or Debug.
- **Minimum iOS:** passed as `IPHONEOS_DEPLOYMENT_TARGET` (default `18.0`).
- **Destination:** iPhone, iPad or Simulator.
  - iPhone and iPad use `generic/platform=iOS`.
  - Simulator uses `generic/platform=iOS Simulator` and needs no signing.

### 6. Choose signing and export options (device builds)

- **Automatic:** uses the project team, adds `-allowProvisioningUpdates`. When the Team ID field is empty, it is filled from the teams saved in **Xcode Settings › Accounts** (the last used team when available) so Xcode does not need to be open to get the team. Use the **Xcode** menu beside the field to choose another team read from Xcode or installed profiles, or the refresh button to re-read. You can always type or clear it.
- **Manual:** The Archive and Export menus list the provisioning profiles installed in Xcode’s `Provisioning Profiles` folders (name, app ID, expired profiles disabled) as well as **Choose File…** for an external `.mobileprovision`. Choosing a profile also fills the Team ID from the profile. Profiles are validated for UUID, expiry and team, and copied into Xcode's user profiles folder if needed.
- **Export method:** Development, Ad Hoc or App Store Connect. The app maps these to the export methods supported by your Xcode version and shows a reminder under the picker for the selected method.

**What signing changes with the export method.** Simulator builds need no signing; iPhone/iPad builds are always signed, and the same signing choice is used for the archive and the exported `.ipa`. **Automatic** is not a certificate type — it lets Xcode pick and, with `-allowProvisioningUpdates`, create or update the certificate and provisioning profile for your Team ID and the chosen export method. **Manual** only changes how they are selected: your Archive profile is passed as `PROVISIONING_PROFILE_SPECIFIER` and your Export profile is mapped into the export options.

| Export method | Certificate | Provisioning profile | Device list | Use it for |
| :--- | :--- | :--- | :--- | :--- |
| **Development** | Apple Development | Development profile | Only devices registered in your developer account | Testing directly on your own registered devices (installs directly from this app) |
| **Ad Hoc** | Apple Distribution | Ad hoc profile | Must include each device’s UDID | Distributing to a limited set of registered devices outside the App Store |
| **App Store Connect** | Apple Distribution | App Store distribution profile | None | TestFlight / App Store submission; produces an `.ipa` and cannot be installed directly from this app |

### 7. Optionally install after build

- **Simulator:** pick an available simulator; the app boots it, opens Simulator and installs with `simctl`.
- **iPhone / iPad:** pick a paired device detected by `devicectl`; after exporting the `.ipa`, the app installs its app bundle with `devicectl`.
- **App Store Connect** exports do not offer direct installation.

### 8. Review and build

Click **Review Build…**, confirm the summary, and watch the **Build Log**:

- Every `xcodebuild`, `simctl` and `devicectl` command is shown with its arguments.
- **Save Log…** exports the log text.
- **Show Output** opens the run folder in Finder.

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
    E -->|Simulator| F[simctl install]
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

The script regenerates the project, builds a universal Release app, verifies the ad-hoc signature, stages the app with an Applications symlink and volume icon, and creates and verifies:

```text
dist/iOS-Build-Assistant-0.6.1.dmg
```

### Regenerate artwork

```bash
python3 Tools/make_icon.py      # app icon (tool icon + macOS iconset)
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

The quota/router test is a standalone Swift executable with a mock HTTP layer; it verifies router JSON persistence and legacy migration, quota classification/reset times, same-provider free model failover, OpenRouter pool exhaustion switching to Google Gemini, preflight skipping of an already exhausted model, the paid-tier consent/cancel flow, MCP Context7 store/handshake/docs context, and free icon generation/normalization:

```bash
swiftc -swift-version 5 -O -o "$TMPDIR/quota_tests" \
  Tests/quota_tests.swift App/AIProvider.swift App/FreeModelRouter.swift App/FreeQuota.swift App/ModelCatalog.swift App/CodingAgent.swift App/MCPServers.swift App/PaidTier.swift App/AppIconGenerator.swift
"$TMPDIR/quota_tests"
```

The new-project test creates a starter through the same headless hook, checks validation, shared scheme and files, builds the generated app, then creates a second project with a generated 1024 PNG icon and verifies `AppIcon.appiconset` and its asset-catalog compile:

```bash
python3 Tests/new_project.py '.build/Build/Products/Debug/iOS Build Assistant.app'
```

You can also create a project directly from Terminal using the app's hook:

```bash
APP='.build/Build/Products/Debug/iOS Build Assistant.app'
"$APP/Contents/MacOS/iOS Build Assistant" --create-project MyApp com.example 18.0 ~/Developer 'iPhone + iPad'
```

To test the app-icon write path from Terminal, pass an opaque 1024×1024 PNG with `--create-project-icon`; it writes `AppIcon.appiconset` and sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`:

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --create-project-icon MyApp com.example 18.0 ~/Developer 'iPhone + iPad' ~/icon.png
```

After configuring a provider in Settings, use the coding agent from Terminal:

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --agent-create MyApp com.example 18.0 ~/Developer 'iPhone + iPad' \
  'A modern tip calculator with bill, tip percentage, people and a summary card.'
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
  AIProvider.swift    provider catalog, AI settings store, token file, HTTP client
  ModelCatalog.swift  live provider model lists, auth/pagination, filters/defaults
  FreeModelRouter.swift per-provider free router JSON list, cross-provider flag and routing plan
  FreeQuota.swift     free quota/cooldown store, reset-time parser/classifier and quota icons data
  PaidTier.swift      paid-tier prompt/option types for the consent flow
  MCPServers.swift    MCP config store, Streamable HTTP JSON-RPC/SSE client, Context7 docs context provider
  MCPSettingsView.swift MCP Servers tab: Context7 API-key field, add/test/remove servers
  AppIconGenerator.swift free Pollinations icon generation, iOS 26 opaque 1024 PNG normalization, AppIcon Contents.json
  CodingAgent.swift   system prompt, file-block/JSON parsing, validation, multi-file output
  SettingsView.swift  App/AI Settings page (appearance, fonts, behaviour, provider, model, BYOK key)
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
  quota_tests.swift   quota/router/cooldown + mock cross-provider failover + MCP + paid-tier + icon tests
  new_project.py      project creation + generated starter/icon build test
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
