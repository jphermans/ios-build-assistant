---
id: new-project
title: New Project
subtitle: Start with a SwiftUI starter, or describe the app and let AI write it.
icon: plus.circle
category: Getting started
order: 3
---

## Two ways to begin

Use **Create New** for a fresh app. Leave the prompt empty and you get a clean SwiftUI starter. Write a prompt and your chosen AI provider writes a multi-file app instead.

Use **Edit with AI** in the same header picker when you want to change an existing project. That flow is covered in **Edit with AI** and **Fix with AI**.

## App details

The four steps are **1. App → 2. AI → 3. Target → 4. Review**. Simple choices come first; professional controls stay one click away.

- **App name** — letters and numbers, starting with a letter. It becomes the folder name, project name and app name.
- **Bundle ID** — shown right under the app name and generated automatically as `organization.appname`. The **Bundle ID & Identifier details** disclosure opens the **Organization identifier** field (reverse-DNS style, for example `com.example`); it stays collapsed while the derived Bundle ID looks valid, and opens by itself if it does not.
- **App icon** — the preview panel on the right shows the standard icon, a generated icon preview or an uploaded image, with clear **Standard** / accepted / current badges. **Upload Icon Image…**, **Preview icon** and **Saved icons** remain on the App step.
- **Minimum iOS** and **Initial version** — deployment target and `MARKETING_VERSION`. Version presets are 0.1.0, 0.5.0 and 1.0.0. Both have plain-language explanations on the Target step.
- **Destination** — the parent folder for the new app; the Target step shows the exact folder that will be created and marks whether it already exists. The app refuses to overwrite an existing folder.

When a Developer name or logo is saved in App Settings, it is included automatically in every new app — there is no checkbox to remember. Every created project gets:
- `Components/DeveloperAboutView.swift` — a ready-made SwiftUI About view with the exact developer name (canonical **JPHsystems**, never “JPH systems”) and a placeholder or the saved logo.
- `Resources/Assets.xcassets/DeveloperLogo.imageset` — your saved logo PNG when one is set in App Settings.
- a prompt instruction telling the AI to show `DeveloperAboutView()` from a reachable About screen, keeping the exact name and logo.
- for a plain SwiftUI starter (no AI prompt), an **About** button and sheet that presents `DeveloperAboutView()`.

Change the name or logo in **App Settings › App**; every later app uses the new values.

## The AI builder

Write what you want in the app idea field — it is the main focus of the AI step. If you attach a screenshot, you can leave the prompt empty and the app will ask for a faithful SwiftUI recreation of the image.

### MCP mentions (HTTP and local stdio)

The **Mention…** menu lists every configured MCP server. Use `@mcp:server-id` (or insert it from the menu) to pull reference context for one run from either a remote HTTP server or an on-demand local stdio server such as Apple Xcode (`xcrun mcpbridge`), Local Filesystem or Local Git. Local commands start only while gathering that prompt's context and stop immediately afterwards; see **MCP, Skills & External Agents**.

### Generate unit tests (Swift Testing)

Tick **Generate unit tests (Swift Testing)** in the AI step to include an optional `<AppName>Tests` unit-test target. With an AI prompt the agent returns 1–3 focused Swift Testing files (`import Testing`, `@Suite`, `@Test`, `#expect(...)`) testing models, `@Observable` store mutations, edge cases and data transformations; they are checked with `swiftc -parse` and saved inside `<AppName>Tests/`. With an empty prompt (plain starter) the project gets a starter `<AppName>Tests/<AppName>Tests.swift` and the XcodeGen target plus shared-scheme Test action, ready for **Run Tests** in Build & Install. The checkbox is off by default and turns on automatically when the agent returns test files. See **Unit Tests & Simulator Test Runner**.

### Starter ideas and advanced drawers

- **Quick start chips** sit under the prompt: **HelloWorld**, **Habit Tracker** and **Photo Journal**. Click one to fill the prompt with a complete starter idea (and an icon description if that field is empty), then edit it freely. The **HelloWorld example** button in the header fills the full hello-world demo as before. When the framework **Godot 4** is selected, a **Godot game** chip also appears: it fills the OrbTap example (name, iPhone target, prompt and icon description) for the Godot 4 game in `Examples/OrbTap`.
- **Advanced options — optional** sits below the prompt. Four summary pills show the current state at a glance — **Skills (N active)**, **MCP Servers (N enabled)**, **Capabilities (N selected)** and **Swift Packages (N selected)** — and the capability/privacy checklist and Swift Packages drawers stay folded until you open them. Everything works with the defaults; professionals can expand every drawer and reach all existing controls.
- If you type a prompt without an AI key, an orange **Add an AI key to run Create with AI** callout appears with a direct **Set up AI Key…** button (and the footer shows the same shortcut), instead of leaving you guessing why Continue or Create is disabled.

![New Project AI step: starter chips under the prompt, reference image drawer, AI key callout with Set up AI Key, and the collapsed Advanced options summary below.](help-new-ai)

### Loading a prompt from a file

Instead of typing, press **Load Prompt…** and choose a `.txt` or Markdown (`.md`, `.markdown`) file. Its text replaces the prompt field, is autosaved and saved in drafts like typed text.

- **`.txt` files** are used as-is (trimmed of leading and trailing whitespace).
- **Markdown files** have their formatting stripped before the prompt is used: YAML front matter, headings (`#`), bold/italic markers, inline code backticks, link syntax (the URL is kept in parentheses), blockquotes (`>`), table pipes and separator rows, task-list checkboxes and horizontal rules are removed. Wording, list items, numbered steps and code inside fenced blocks are preserved; underscores in identifiers like `snake_case_name` are left alone.
- The editor shows the cleaned text and a note such as **Loaded idea.md — Markdown formatting removed.**, so what you see is exactly what the coding agent receives.
- Unsupported file types and empty files show a clear error without changing your prompt. Allowed types are `.txt`, `.md` and `.markdown`.

![Load Prompt: a Markdown file loaded into the app idea field with its formatting stripped and the notice shown below the editor.](help-load-prompt)

Things you can attach to a run:

- **Skills and MCP servers** — type `/skill-id` or `@skill-id`, and `@mcp:server-id` in the prompt, or use the **Mention…** menu. Mentions are removed from the app idea before it is sent.
- **Reference image** — attach a screenshot or mockup with **Attach Reference Image…**, drag and drop, or paste with ⌘V. The image is resized to a 1568 px longest edge, flattened and sent as real multimodal input. Text-only models get a warning.
- **Reference app** — inspect an `.ipa`, `.app`, `.framework` or Mach-O binary to produce a compact feature summary that guides the prompt. FairPlay-encrypted App Store binaries are rejected; use an unencrypted simulator, ad-hoc or local build.
- **App icon** — preview and accept a generated icon or upload your own. Nothing is written into the project until you choose **Use icon** or upload an image.

Each run uses exactly the provider and model selected in **Provider & model for this prompt**. There is no automatic routing or silent fallback. The choice is remembered for the project: when you later continue the same project in **Edit with AI** or **Fix with AI**, that provider/model (or External Agent) is preselected again instead of the global AI Settings default.

The AI step has a **MCP & skills for this project** card: configure global MCP servers and Agent Skills for this new app only, without changing Settings → MCP or Skills. The choices are saved in the draft and applied to the created project.

## Reviewing and creating

The wizard ends with a **What will happen next** card before the summary: 1) AI writes your app (or the starter is written), 2) XcodeGen creates the `.xcodeproj` with a shared scheme in the shown folder, and 3) Build & Install opens so you can test on Simulator (no Apple account needed) or install on a real device. **Create Project** builds the starter; **Create with AI** runs the model first. Returned files are validated (Swift paths only, safe relative paths, `App/ContentView.swift` present, syntax checked with `swiftc -parse`) before anything is written.

After creation, Build & Install opens the new project with a green **Your project is ready — what's next?** card: **1. Build & Run on Simulator / iPhone** is the primary button, with **Edit with AI…** and **Push to GitHub…** beside it.

The plain starter writes `App/<AppName>App.swift`, `App/ContentView.swift`, empty feature folders, `Assets.xcassets`, `project.yml` and `.gitignore`. XcodeGen is required for this step; the preview panel can install it with Homebrew if it is missing.

## Plan approval and slash commands

**Review plan before writing files** sits below the prompt and is on by default. The coding agent still works normally, but before the generated files are written the app shows its `<plan>` and file list with **Approve & Write Files** or **Cancel**. Cancel writes nothing and keeps your prompt for another try; approvals continue through file validation, XcodeGen and SQLite save. Change the default in **Settings → Automation**. See **Automation, hooks, commands & usage**.

**Commands…** beside **Mention…** inserts a custom slash command such as `/review`, `/tests`, `/fix-build`, `/polish-ui`, `/commit` or `/app-store` at the start of the prompt. Type arguments after the command (`/review focus on accessibility`); `$ARGUMENTS` is substituted into the template, or arguments are appended when no placeholder exists. Define and edit your own commands in **Settings → Automation → Custom slash commands**. Mid-prompt `/skill-id` mentions keep working as Agent Skills.

## App categories

In the **Target** step an **App categories** dropdown lets you select any App Store categories that fit the app (Books, Business, Developer Tools, Education, Entertainment, Finance, Food & Drink, Games, Graphics & Design, Health & Fitness, Lifestyle, Magazines & Newspapers, Medical, Music, Navigation, News, Photo & Video, Productivity, Reference, Shopping, Social Networking, Sports, Travel, Utilities, Weather). Click categories to toggle them; chosen ones show a checkmark, and **Clear Categories** removes all. The selection — including "none selected" — is saved in the `.iosproject` draft/autosave and in the SQLite `projects.app_categories` column (sorted unique list; empty list when none). In Edit with AI the stored categories load for the project and every toggle updates both the project draft file and the database row immediately.

## Swift Packages (SPM)

The collapsible **Swift Packages (SPM)** panel adds third-party dependencies. Tick a preset (swift-markdown, Lottie, Kingfisher, Alamofire, KeychainAccess, SQLite.swift) or add your own HTTPS GitHub repository, a semantic version and a product name. Packages are written into `project.yml` before XcodeGen runs, so they link into the app target and compile into the app. The coding agent can also request packages during a run by emitting a `===PACKAGE: url | version | product===` line.

When the **Lottie** preset is ticked, a **Lottie animations** section appears in the SPM panel with **Upload Lottie File…**. Upload up to 6 `.json` Lottie animations or `.lottie` dotLottie archives (12 MB each); each is validated and saved in the project's `Resources/Lottie/` folder, bundled as an app resource and listed in the coding-agent prompt with instructions to display it using the Lottie SwiftUI API (`LottieView(animation: LottieAnimation.named("…"))`, or the dotLottie API for `.lottie`). Uploads are stored in the `.iosproject` draft/autosave, can be removed individually, and are included only while the Lottie package is selected. In **Edit with AI**, the project's existing `Resources/Lottie` animations are loaded so you can replace one with an updated file; the new file is copied into `Resources/Lottie` immediately for the iOS app and the prompt tells the agent to use the latest file.

## Autosave, drafts and starting over

Fields, icon preview, selected skills and MCP servers, and the prompt autosave in SQLite as you type. They come back when you reopen New Project or relaunch the app. **Save** writes a portable `.iosproject` draft; **Load** opens one. **Clean Project…** clears the New Project fields, autosave, saved icons and AI edit backups after asking for confirmation. App Settings, AI Settings, tokens, skills and MCP settings are kept.

![New iOS Project: details, AI builder, icon preview and the live project preview on one page.](help-new-project)

## A small tip

Hover over almost any field or switch on this page to see a short explanation. **HelloWorld example** fills a small demo prompt, icon description and generator setting if you want to see the whole flow quickly. When a framework is selected, the preview, file tree, review and quick-start chips switch to that framework (Godot shows the Godot game chip; web frameworks get web-worded prompts). If Create fails or is cancelled, the folder it prepared is cleaned up automatically so you can retry; an older incomplete folder can be removed with **Clean Folder…** next to the folder error (a confirmation is shown first). While the AI designs the app, **Pause** (next to Stop) holds the task between model steps so you can pick another saved provider/model and continue the same create with it.

The app prepares the working folder itself before the agent starts (so the Agent Terminal, transcript and approvals can live in it), and the agent may write framework files — `godot/`, `export_presets.cfg`, `www/`, `src-tauri/` — directly into it while it works. Those files are the task's own output: the final project-creation step reuses the prepared folder instead of stopping with “a folder named … already exists there and contains other files”. Only a folder that existed **before** you pressed Create with real files of yours is refused (with **Clean Folder…** offered).
