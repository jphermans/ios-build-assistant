---
id: start-here
title: Start Here — Plain-Language Guide
subtitle: What iOS Build Assistant does and how to use every main feature without being a programmer.
icon: hand.wave.fill
category: Getting started
order: 0
---

## What this app is

iOS Build Assistant helps you create and improve iPhone and iPad apps on your Mac. You describe what you want in normal words, and an AI helper writes the SwiftUI code, creates the Xcode project, draws an app icon and builds the app. You stay in control: nothing is written until you can review it, every AI change is backed up, and you can undo it with **Revert Last AI Edit**.

You do **not** need to know how to code to use it. You only need a clear idea of the app you want, and an AI provider (your own API key, a local Codex login, or an external agent such as Claude Code).

## Easy mode or Advanced mode

On first launch the app asks whether you are a beginner or an experienced user:

- **Easy — Beginner** keeps things simple. You see only the App, AI, Publish and Backup settings tabs, New Project uses safe defaults, and Build & Install chooses the Simulator and app scheme for you. Technical controls such as schemes, signing details, build settings and history are hidden.
- **Advanced — Experienced** shows every settings tab and every build option, plus **Settings → Build** for clean builds, quiet xcodebuild output, parallel jobs and keeping `.xcresult` bundles.

You can switch at any time from the coloured **Easy mode / Advanced mode** badge in the header, **Settings → App → Setup mode**, or **Settings & Help → Setup Mode…**. Switching never deletes anything: both modes share the same projects, settings and saved keys. In Settings → App you can also save your **App identity** (organization/Bundle ID prefix) and decide in **Developer identity** whether new apps include your developer name and logo.

## Move your setup to another Mac (Backup & Sync)

**Settings → Backup & Sync** (available in both Easy and Advanced, also from the Settings & Help menu) lets you carry your whole setup to a MacBook or another Apple computer:

1. Choose whether to **Include API keys and tokens**. Off is safest: tokens are removed securely from the backup. On requires a passphrase of at least 6 characters; the whole backup is then encrypted with AES-GCM and PBKDF2-HMAC-SHA256.
2. Press **Export Setup Backup…** to save a `.iosbasetup` file, or **Save Backup to iCloud Drive** to put the same file in **iCloud Drive → iOS Build Assistant**. Wait for iCloud to sync before using the other Mac.
3. On the other Mac open **Settings → Backup & Sync**, enter the same passphrase if the backup was encrypted, and press **Import Setup Backup…** or **Import Setup from iCloud Drive**.
4. Review the preview (how many settings, skills, projects, agents and tokens are inside) and press **Replace Local Setup**. The app automatically saves a safety copy of the current database under `SetupBackups/`, then offers **Restart Now** so all windows load the imported setup.

**Included:** settings, appearance, Easy/Advanced mode, App identity, developer name/logo, AI providers/models/profiles, Skills, MCP servers, External Agents, automation/hooks/slash commands, project library, saved icons and build history. **Not included:** generated app folders on disk (sync those with Git/GitHub), Xcode signing certificates/profiles (sign in with the same Apple ID in Xcode on each Mac), Xcode/XcodeGen installs and the app itself. This is a snapshot hand-off, not a live shared database, so two Macs never open the same database at once.

## Framework plugins (WebView and Capacitor)

Advanced users can build a web app inside a native iOS shell. Open **Settings → Frameworks** (Advanced only), switch on **Vanilla WebView** (zero dependencies) or **Capacitor 9**, and press **Install** if the Doctor reports that Node.js 24+, npm or Xcode 27+ is missing. Node.js is installed privately in your own Library folder — no admin rights — and can be removed again with one button; Capacitor npm packages are installed only inside each project's `node_modules` folder. In **New Project**, choose the framework and tick the native device plugins the app needs; their privacy keys are added automatically. The AI writes HTML/CSS/JS under `www/`, and the build runs `npm install` and `npx cap sync ios` with visible output before Xcode builds. See **Framework Plugins — WebView & Capacitor** in Settings & Help.

## The basic flow

1. **Open the app** and choose **New Project** to create a new app, or **Open Project** to work on an existing one from the project library.
2. **Describe your app** in the prompt box — for example “a friendly habit tracker with daily check-ins, streaks and a calm design”. You can also attach a screenshot or image for reference.
3. **Pick an AI provider** and model in the prompt bar, or choose an External Agent. If you use a saved provider profile, it is selected automatically.
4. Press **Create with AI** (or **Apply Changes** when editing). The agent writes the files and shows its plan and progress in the live output panel.
5. Press **Build & Install** to build the app, choose a Simulator or connected iPhone/iPad, and install it. If anything fails, the log explains what happened.
6. When you are happy, use **Push to GitHub…** to save the project online or **Publish** to prepare App Store details.

## What the buttons mean in plain words

- **Plan** — the AI's short list of steps before it writes files. With **Review plan before writing files** on, you see this list first and can approve, edit the plan, or cancel.
- **Plan only** — turns the app into a preview mode: the AI prepares everything and shows the plan and file list, but writes nothing. Turn it off and run again when you are ready.
- **Steer the agent while it works** — type a follow-up instruction in the small box while the AI is still running. It is passed to the agent at its next step so you can correct the direction without starting over.
- **Pause & switch model** — press **Pause** while the AI works (Create with AI, Edit with AI, Fix with AI), pick another saved provider/model in the sheet and continue. The task waits between model steps — the conversation so far is kept, an in-flight request finishes first, and **Stop** still cancels immediately.
- **Subagent** — the AI can ask a focused helper with a fresh view to investigate part of the project and report back. You do not need to configure it; it is a tool the agent uses when useful.
- **Fix with AI** — if the build reports Swift compiler errors, this sends those errors to the AI and applies the corrected files. It is hidden for non-code problems such as a disconnected iPhone, signing/setup issues or Simulator launch failures, with a message telling you what to do instead.
- **Verify with Terminal** — checks the changed Swift files for syntax errors and runs a Simulator build using the Agent Terminal. If there are errors, the AI can correct them once. This is optional and needs the Agent Terminal enabled and the folder trusted.
- **Revert Last AI Edit** — undoes the most recent AI edit, including files created or changed by workspace tools or the terminal, using the automatic backup.
- **Timeline** — shows the history of AI changes so you can look back at checkpoints and restore an earlier state.
- **Change setup** — go back and change the app name, bundle ID, minimum iOS version, device support, signing team or other build options.

## Your project library

The Start screen keeps a library of every project in a small database on your Mac. You can search by name, bundle ID, tag or App Store category, sort by last opened, updated or name, filter by tags and categories, pin favourites, archive old ideas, duplicate a project and add your own tags. Deleting a project can remove only the database entry or the folder on disk too — you are always asked first.

## Icons, images and animations

- **App icon**: describe the icon in the App Icon step and press **Preview icon**. The free keyless option uses the small Sana image model, which is fine for quick attempts but may not follow style words closely. For faithful results, save a **Pollinations API key** in **Settings → AI → Pollinations**; the generator then uses Flux automatically. You can also upload your own PNG/JPEG/HEIC/WebP/TIFF image, and the app crops and converts it to a proper 1024×1024 opaque icon with Light, Dark and Tinted versions.
- **Reference image**: attach a screenshot or picture in the prompt to show the style or screen you mean. Vision-capable models can read it.
- **Lottie animations**: if you choose the Lottie package in Swift Package Manager, you can upload `.json` or `.lottie` animations. Press the **eye** button beside an uploaded animation to preview it, and the file is copied into the app's Resources/Lottie folder so the app can play it.

## Being in control: approvals, safety and history

- **Folder trust**: the Agent Terminal asks once per project before running commands. Approve once, always for that project, or deny. Approvals are remembered per project in that project's folder, so a new project asks again.
- **Tool approvals**: when the AI wants to change files or use tools, it asks with plain buttons: Allow Once, Always Allow in This Project, or Deny.
- **Permission rules and Auto mode** (**Settings → Automation**): rules let you always allow, always ask or block certain tools or commands. Auto mode lets safe read-only actions and ordinary in-project writes run without asking, while deletes, risky shell commands, web/MCP calls and secret paths still ask.
- **Backups and checkpoints**: before changing files, the app saves a backup. Revert Last AI Edit restores it. The Timeline lets you inspect earlier AI checkpoints and go back.
- **Secrets stay safe**: API keys and GitHub tokens live only in a protected local database, never in project files, logs or git. Logs and memory automatically hide anything that looks like a password, token or key.
- **Workspace tool rounds**: in **Settings → Automation** you can choose how many tool steps the AI may take before it must finish (default 32, range 4–200). Larger reviews can use more steps; smaller values stop sooner.

## Session memory — the app learns from earlier runs

**Settings → Automation → Session memory** stores useful facts learned while working, on your Mac only:

- **Automatic capture** records project conventions (for example that a project uses SwiftData), what was asked and changed, build results and compiler fixes.
- **Lesson distillation** is optional: after a successful AI run, the same provider and model can summarise the run into up to five short lessons with a confidence score. Newer, more confident similar lessons replace older ones; older ones are kept as “superseded” for history. Pinned memories are protected.
- **Memory Center** lets you search (including semantic search), filter by scope, pin, edit, add your own facts, delete, export to a JSON file and import again, or clear everything.
- Before the next AI run, the most relevant memories appear in the prompt as “LEARNED SESSION MEMORY” and in the log as “Recalled N session memories”. Project memories are only used for that project. This never changes your model or provider.

## Making the AI run well

- **Skills** are reusable instruction packs (for example a SwiftUI architecture baseline). Enable the ones you want in **Settings → Skills**; you can also override MCP and Skills per project so a global setup can be switched off for one project without changing global settings.
- **MCP servers** give the AI extra tools (for example GitHub, Xcode tools, filesystem or web context). You decide in **Settings → MCP** whether a server is just context or whether the agent may call its tools, and you can turn it on or off per project.
- **MCP prompts** (in **Settings → Tools**) lets you discover reusable prompts offered by an MCP server and import them as `/commands`.
- **Custom slash commands**: type `/review`, `/tests`, `/fix-build`, `/polish-ui`, `/commit` or `/app-store` at the start of a prompt, or create your own in **Settings → Automation**. Commands placed in a project's `.iosbuildassistant/commands/*.md` files are loaded automatically, and you can save or load commands from a project folder in Settings.
- **Project instructions**: files named `AGENTS.md`, `CLAUDE.md`, `.cursorrules`, `.claude/CLAUDE.md` or `.github/copilot-instructions.md` in a project tell the AI your rules. In Edit with AI, open **Active instructions & context** to see exactly which files are loaded, how large they are and how much Swift context is being sent.
- **Hooks** run small shell commands before or after AI tools, or when the agent finishes. Use a preset bundle in **Settings → Tools** such as “Require build/test before finishing” to add a Stop check and a `/build-test` command.
- **Preset bundles** (Settings → Tools) package slash commands, hooks and permission rules into a portable JSON file — export from one Mac, import on another, and press Apply to merge. No tokens or personal paths are included.

## Checking and repairing your Mac setup

- **Environment & tools** on the Start screen checks Xcode, Simulator, Git and other tools.
- **Doctor & diagnostics** in **Settings → Tools** checks Xcode, xcodebuild, Swift, XcodeGen, Git, Node/uv tools, the database, MCP servers, skills, Agent Terminal, automation and memory. Save the report or copy it when asking for help. It never includes token values or API keys.
- **Unused Swift cleanup** in **Settings → Tools** can analyze a project without changing anything, show which Swift files appear unused, move them into a timestamped backup folder, or undo that move.
- **Help PDF**: press **Save Complete Help as PDF…** in the Help sidebar header or footer to save every Help topic into one printable PDF manual. The PDF includes 18 hand-drawn Excalidraw-style visual guide pages before the key topics, including Easy vs Advanced, Backup & Sync and a What's New visual tour.

## GitHub, build and publishing

In **Push to GitHub** you can create a new repository or update an existing one. In **Pull from GitHub**, paste the repository link (for example `https://github.com/owner/repo.git`) — owner, repository and branch fill in automatically, and an empty branch uses the standard default branch. When the pulled project opens, its own app icon from the repository is loaded as the app icon automatically. A classic Personal Access Token with `repo` scope works for private repositories (`public_repo` for public-only); a fine-grained token needs access to the repository and Contents: Read and write (plus Administration: Read and write to create repositories or push new ones). If the app reports that it can't access `owner/repository`, the repository either doesn't exist yet or the token can't see it — check the name, grant access or choose another repository name. A rate-limit message means GitHub asked you to wait a few minutes, not that the token is broken.

**Build & Install** produces a Simulator build, a real-device build, an archive and an IPA for Development, Ad Hoc or App Store Connect. Signing teams and profiles are read from Xcode; you can pick a team or add one in Change setup. **Devices & Simulators** lists connected phones and simulators; you can install, launch, capture screenshots and view logs. **AI Simulator UI verification** looks at a screenshot and text snapshot to check the app matches your plan.

## Privacy

Everything important stays on your Mac: settings, tokens, projects, backups, memory, transcripts and screenshots are stored locally in SQLite and project folders. Network calls happen only when you ask the AI provider, GitHub, an MCP server, Pollinations/AI Horde for an icon, or the optional Lottie web preview. The app is native SwiftUI — no Electron, no background daemons, no analytics, no telemetry.

## If something goes wrong

- Read the **Build Log** or the **AI fix output**; errors are written in plain sentences.
- Try **Settings → Tools → Doctor & diagnostics** and save the report.
- **Settings → Automation → Session memory** can be turned off, cleared or exported at any time.
- **Revert Last AI Edit** and **Timeline** undo AI changes; **Backups** are stored inside the project's `.iosbuildassistant-backups` folder.
- Help topics are available for every area: click them in the sidebar on the left. The search field matches titles, headings and full text.

## Easy or Advanced?

On first launch choose **Easy** for a clutter-free beginner workflow or **Advanced** for every setting and build tweak. Switch anytime in Settings → App → Setup mode; projects, AI keys and saved settings are shared and nothing is deleted.


## What is new (short version)

**Agent Zero chats clean themselves up and file contents must be pasted inline.** The bridge now deletes each Agent Zero chat it created as soon as the answer is delivered (NEED_FILES and repair rounds used to leave one chat per round), and the create/edit/repair contracts require the complete Swift source inside each ===FILE: block — §§include workspace references are rejected with an actionable message and repaired automatically. **Agent Zero long runs are fixed.** An Agent Zero answer that takes a few minutes no longer fails with "returned no text in the HTTP stream" — the reply now arrives and the app's NEED_FILES file-request retry works with it; external-agent runs get 60 minutes instead of 300 seconds, and a stopped Agent Zero server reports a readable "connection failed — restart it" error. **A0 Lite is now a built-in external agent.** Settings → AI → External Agents ships an **A0 Lite (Local / Remote)** preset — install A0 Lite (its installer or `pip install a0lite`), configure its model once, press Save and it appears in the prompt picker; for a server, duplicate it with executable `ssh` and arguments `user@your-server a0lite acp`. **See the model your agent is calling with — and find the external agents easily.** While an AI task runs, the live agent output header shows a model chip (provider · model, or External Agent · name); pause the task, switch to another saved model, and the chip and the app follow from that moment on. The **Provider & model for this prompt** picker in Create with AI, Edit with AI and Fix with AI lists your enabled external agents, says when agents are disabled, and saving an agent in Settings → AI → External Agents now enables it automatically. **Agent Zero and Hermes as external agents, the simple way.** In Settings → AI → External Agents, the **Agent Zero (Local / VPS)** agent needs only your Agent Zero address and its API token — the app starts and stops a small bridge program itself, and one agent per instance supports several Agent Zero servers. Hermes connects directly through its own OpenAI-compatible API server (URL like `http://127.0.0.1:8642/v1/chat/completions`, token = your Hermes `API_SERVER_KEY`). Earlier releases brought the compatible-providers list with the standard LM Studio / Ollama endpoints, the local server check with memory-matched settings, pause & model switch, Godot export icons in their own folder and the review-AI-changes window — see **What's New** in the sidebar for the full tour.
