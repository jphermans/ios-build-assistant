---
id: agents
title: MCP, Skills & External Agents
subtitle: Give the coding agent better context, or hand the work to another CLI.
icon: puzzlepiece.extension
category: AI tools
order: 7
---

Each AI Settings tab starts with a short plain-language guide and live summary pills; the detailed explanation sits in a collapsed **How … work** drawer so the controls stay easy to scan.

## MCP servers

MCP (Model Context Protocol) lets the coding agent pull in live documentation and code context before it answers. Four servers are built in:

- **Context7** — library and framework documentation.
- **DeepWiki** — repository documentation for a GitHub project.
- **GitHub** — read-only code and repository lookups using your GitHub PAT. Every request sends `X-MCP-Readonly: true`.
- **Sequential Thinking** — the official `@modelcontextprotocol/server-sequential-thinking` local stdio server (`npx --yes --package @modelcontextprotocol/server-sequential-thinking mcp-server-sequential-thinking`), for structured step-by-step reasoning. It is disabled by default, needs no token, starts on demand only during an AI run or Test, and stops immediately afterwards.

Built-in servers are opt-in. Save a token where one is needed and the server can be toggled on. Built-ins cannot be deleted, only switched off.

You can also add your own remote **Streamable HTTP** MCP server with a custom endpoint and optional token, or a **Local Command (stdio)** server that runs a command on this Mac using newline-delimited JSON-RPC 2.0 over stdin/stdout. Each server card shows an `HTTP` or `Local stdio` badge; custom servers have a pencil button to edit them and a trash button to remove them. Saving a token for a built-in server enables it, which is usually what you want.

### Local Command (stdio) servers

Local stdio servers are **on demand**: the command is launched with `Foundation.Process` only while gathering reference context for an AI run (**Create with AI**, **Edit with AI** or **Fix with AI**) or when you press **Test**, and is terminated as soon as that query finishes (pressing **Stop** also terminates it). Nothing is left running in the background between runs. A 20-second timeout guards every JSON-RPC request, and stderr is captured for clear error diagnostics.

In **Settings → MCP → Add server…** choose **Transport → Local Command (stdio)** and fill in:

- **Name** — how the server appears in cards and the Mention menu.
- **Command** — `xcrun`, `npx`, `uvx`, `node`, `python3` or an absolute path. The app resolves `/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `/bin`, `~/.local/bin`, `~/.npm-global/bin`, `~/.bun/bin` and `~/.cargo/bin` so GUI launches find tools reliably.
- **Arguments** — one argument per line (best for paths with spaces) or space-separated with optional quotes.
- **Environment Variables (optional)** — `KEY=VALUE` per line. Values are passed only to the local process and are never logged; secret-looking keys (token, key, secret, password, auth, credential, cookie, bearer, PAT) are omitted from `.iosproject` drafts and autosave.

**1-Click Local Presets** fill the form for you:

1. **Apple Xcode (`xcrun mcpbridge`)** — pre-fills `xcrun` + `mcpbridge` and checks that `xcrun --find mcpbridge` resolves (Xcode 26 or newer). During an AI run it asks Xcode's documentation, symbol, project-search and read tools for context matching keywords in your prompt.
2. **Local Filesystem** — pre-fills `npx` + `-y @modelcontextprotocol/server-filesystem <folder>`. Press **Choose Folder…** to point it at an existing reference project or design-system folder.
3. **Local Git** — pre-fills `uvx` + `mcp-server-git --repository <folder>`. Press **Choose Folder…** to choose the repository.
4. **Sequential Thinking** — pre-fills `npx --yes --package @modelcontextprotocol/server-sequential-thinking mcp-server-sequential-thinking`. No folder is needed.

For Filesystem, Git and other generic stdio servers the app calls the first read-only search/docs/list/read tool that accepts the prompt or the configured folder/repository. Mutating, write, build and run tools are never called automatically — only read-only documentation/search/list/read tools are considered. **Test** starts the command, completes the MCP lifecycle (`initialize` → `notifications/initialized` → `tools/list`), lists the discovered tools and terminates the process immediately. Returned text is injected into the AI system prompt as untrusted reference documentation within the shared 9,000-character budget; a missing command, timeout or tool failure is logged in **Live agent output** and never blocks generation.

### Opt-in agent tools

Each MCP server card has an **Allow agent to call <server> tools** switch (off by default). When it is on and the server is enabled, the built-in coding agent can call that server's tools during **Create with AI**, **Edit with AI** and **Fix with AI** — the master **Use enabled MCP servers during AI runs** switch must also be on:
- **Read-only tools** (list, read, search, status, docs, diff) run automatically.
- **Mutating or shell-like tools** (write, edit, delete, move, create, run, command, commit, push, install, etc.) show the approval sheet: **Allow Once**, **Always Allow This Server in This Project** or **Deny**. Always-allow is remembered per project in the SQLite settings database; a denial returns an error to the agent and the tool is not called.
- Tool calls are namespaced as `mcp_<server>_<tool>` and every call is logged in Live agent output with its server, tool name, argument summary, duration and result. Argument values for token/key/secret-like keys are redacted; long values are truncated.
- Local stdio servers still start only on demand during the run (or Test) and are terminated immediately when the run finishes or **Stop** is pressed. A failed or unavailable server is logged and skipped without blocking generation.
- When the opt-in is off, the server stays context-only exactly as before. Existing context retrieval never calls mutating tools.

Mentions select a server for a single prompt: type `@mcp:server-id` or `/mcp:server-id` — this works for both HTTP and stdio servers, and an explicit mention selects even a disabled server for that run. The mention is removed from your app idea before it is sent. If a server has no token or there is no useful context to retrieve, the run simply skips it. The **Mention…** menu lists every configured server with a terminal icon for local stdio servers.

![MCP servers: HTTP and Local stdio badges, local presets and the Add server form with transport picker.](help-mcp)

## Agent Skills

Skills are reusable instruction sets stored as `SKILL.md` files — house style rules, framework notes, checklists, whatever you find yourself repeating in prompts. The app ships a few essentials and you can add your own from **AI Settings › Skills**.

Four built-ins are protected so they are always available: **iPhone Duo & Adaptive Layout**, **iPad Layout**, **Swift & SwiftUI Architecture** (`/swift-swiftui-standards`) and **iOS Localization** (`/ios-localization`). They ship enabled, can never be deleted, and are restored automatically if their rows go missing — including after a fresh install or an upgrade. You can still edit their instructions or toggle them off.

**Swift & SwiftUI Architecture** is the engineering baseline injected into every Create with AI, Edit with AI and Fix with AI run. It asks the agent to use `@Observable` stores with `@MainActor`, `@State`/`@Bindable` ownership rules, `.task` structured concurrency, zero force unwraps on external data, `NavigationStack` with type-safe destinations, small focused views and native SwiftUI controls, adaptive layouts without hard-coded `UIScreen.main.bounds`, and complete compilable code with realistic sample data — no TODOs or placeholder buttons.

**iOS Localization** is the built-in **System Standard: Mandatory Multi-Language Localization** injected into every generation. It requires every user-facing string to live in `Localizable.xcstrings` across all 10 locales (`en`, `nl`, `fr`, `de`, `es`, `it`, `pt-PT`, `zh-Hans`, `ja`, `ar` — Arabic needs RTL support); forbids raw text in `Text`, `Button`, `Label`, `TextField`, `Alert` and `navigationTitle`; requires natural translations for all 10 languages in the same step as each new key; preserves `LanguageManager` (`@AppStorage("selectedLanguage")`) with root `.environment(\.locale, ...)` and `.environment(\.layoutDirection, ...)` for instant in-app switching; requires flexible text containers for longer German/Dutch text and `.leading`/`.trailing` instead of `.left`/`.right`; and keeps debug logs, API keys, analytics event names and SF Symbol names in English. Before finishing any UI task, confirm every new string is in `Localizable.xcstrings`, all 10 translations are complete, and placeholders such as `%@` and `%lld` match across all languages.

Use a skill by mentioning it in the prompt with `/skill-id` or `@skill-id`. Mentioning a skill applies it for that run even if it is switched off by default. Skills you leave enabled are included automatically. The **Mention…** menu beside the example prompt inserts both skills and MCP mentions if you don't want to type them.

![Agent Skills: reusable instructions you can include automatically or mention in a prompt.](help-skills)

## Per-project MCP & Skills

Global **Settings → MCP** and **Settings → Skills** are the defaults, but any project can activate or deactivate individual MCP servers and Agent Skills without changing those global settings. In **New Project** and **Edit with AI**, open the **MCP & skills for this project** card in the AI panel and press **Configure for This Project…**.

- **MCP servers** — toggle **Use MCP servers in this project** and each server separately. A project can enable a server that is disabled globally, disable one that is enabled globally, or keep following the global value with **Use global**. If MCP is turned off for the project, automatic MCP context, MCP agent tools and `@mcp:` mentions are skipped for that project.
- **Agent Skills** — toggle each skill for this project. A project can enable a globally disabled skill, disable a globally enabled skill, or follow the global value. A skill turned **off** for the project is excluded from automatic injection and from `/skill-id` or `@skill-id` mentions in that project; a skill turned **on** for the project is included automatically even when it is disabled globally. DeepSeek-only skills still require the DeepSeek provider/model.
- Overrides are stored in `settings.sqlite3` per project folder (`project.agentOverrides.<folder-hash>`), saved immediately for an existing project, and stored with a New Project draft/autosave until the project is created. Loading a New Project draft or opening the project later restores the same per-project choices; duplicating a project copies them. **Reset to Global Settings** removes every override and the project follows Settings → MCP and Skills again. Global settings are never modified by these switches.

Global agent output lists any skills or servers disabled by the project before the run starts, so it is clear what was skipped.

![Per-project MCP & Skills: override globally configured MCP servers and Agent Skills for one app without changing global settings.](help-project-mcp-skills)

## Token budget

Context pulled from MCP is shared across servers and clipped to a modest budget (around 9,000 characters in total) so it informs the prompt without crowding out your app idea or existing source files. Skills are injected according to their own instructions and size.

## External Agents

External Agents let you run a different CLI or agent backend from the same New Project and Edit with AI flows. An external agent stores only connection metadata — name, transport, executable or URL, arguments, optional model override and working directory. Any token for it lives in the SQLite `tokens` table, never in drafts or project files.

From the External Agents card in AI Settings you can add, edit, test and remove agents, then pick one where you would normally pick a provider. Output still has to arrive as `===FILE: path===` blocks, so validation, syntax checks, backup, revert, local Git commits and database sync work exactly the same way as with built-in providers.

This is handy when your team already standardizes on a particular local coding agent or wraps a model behind an internal endpoint. The app stays the place where projects, builds, signing and GitHub live.


## Built-in Godot MCP server

Every installation seeds a built-in **Godot MCP** local stdio server (id `godot`), **off by default**:

- **Command:** `npx -y @coding-solo/godot-mcp`
- **Environment:** `GODOT_PATH` is resolved automatically to the detected Godot 4 binary (`godot4`/`godot` in PATH, `/Applications/Godot.app/Contents/MacOS/Godot` or Homebrew), falling back to `/Applications/Godot.app/Contents/MacOS/Godot` (or `godot` when absent). It refreshes when Godot is installed later; a custom value you set is kept.
- **Defaults:** Enable **off**, Allow agent to call tools **off** (safe). Existing databases receive the row once without overwriting customizations.
- **Using it:** enable the switch in Settings → MCP (Advanced) and optionally **Allow agent to call Godot MCP tools**, then mention `@mcp:godot` in a Create/Edit prompt for a one-run opt-in — the prompt bar shows a suggested **Add @mcp:godot** button when a Godot 4 project is selected. Press **Test** to run MCP `initialize` + `tools/list` and see its tools (the process starts on demand and stops immediately).
- **Requirements:** Node.js/`npx` to launch the server and Godot 4 for the server to work. The card shows the resolved `GODOT_PATH` and warns when the binary is missing. iOS export templates are only needed for building, not for the MCP server. Godot MCP is context/reference and project automation; actual app exports still use the Godot framework build pipeline.

Godot projects created by the app are always iOS apps, so Godot MCP is mainly useful while composing/exporting for iOS; it does not change the iOS-only export preset or build pipeline.
