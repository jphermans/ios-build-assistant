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

External Agents let you run a different agent backend from the same New Project and Edit with AI flows — Agent Zero, Hermes, a local CLI like Claude Code, an ACP agent, or your own server. An external agent stores only connection metadata — name, transport, URL or executable, arguments, optional model override and working directory. Any token for it lives in the SQLite `tokens` table, never in drafts or project files.

From the External Agents card in AI Settings you can add, edit, test and remove agents, then pick one where you would normally pick a provider — in the **Provider & model for this prompt** picker of Create with AI, Edit with AI and Fix with AI. Only **enabled** agents appear there; **saving an agent enables it automatically**, and the picker says in orange when agents exist but are still disabled. Output still has to arrive as `===FILE: path===` blocks, so validation, syntax checks, backup, revert, local Git commits and database sync work exactly the same way as with built-in providers.

### Connect Agent Zero — two fields, nothing to install

Agent Zero does not speak the OpenAI chat format the app uses, so iOS Build Assistant runs a small bridge program for you:

1. Open Settings → AI → External Agents and open the **Agent Zero (Local / VPS)** agent (or press Add agent… and choose Transport **Agent Zero (bridge started by the app)**).
2. Paste your Agent Zero address into **Agent Zero URL** — for example `http://192.168.188.110:30080` on your network, or `https://a0.example.com` for a server on a VPS. A copied `…/v1/chat/completions` link also works; it is trimmed automatically.
3. Paste your Agent Zero API token (Agent Zero web UI → Settings → the MCP/API token) into **Agent Zero API token** and press Save.
4. Press **Test Connection**. You should see `OK - Agent Zero <version> reachable via bridge`.

That is all. When a prompt runs, the app starts the bridge automatically, streams the answer into Live agent output and stops everything when the app quits. **The bridge deletes each Agent Zero chat it creates as soon as the answer is delivered** — a task with file requests (NEED_FILES) and repair rounds opens several chats, and they are all cleaned up automatically, so your Agent Zero chat list stays uncluttered (the app's Agent output keeps the full transcript). Set `AGENT_ZERO_DELETE_CHATS=0` in the bridge environment to keep the chats. **More than one Agent Zero?** Add one agent per instance — each Agent Zero server gets its own bridge on its own local port, and each agent can point at a different machine (one in the kitchen, one on a VPS). Only python3 (already on your Mac with Xcode's command line tools) is required.

If Test Connection fails: `Agent Zero unreachable` means the address is wrong or the machine is off; `HTTP 401` means the API token is missing or wrong; a **self-signed certificate** on a VPS still works — the bridge accepts it.

**During a run:** Agent Zero answers can take several minutes (it works with its own tools and subagents); the app keeps the stream alive with keepalives for up to 60 minutes. If a run fails with *connection failed — is the Agent Zero server still running?*, the Agent Zero server stopped mid-run (host reachable, port closed): restart Agent Zero on that machine and run the prompt again. A run that ends with *returned no text in the HTTP stream* means the stream closed before any answer arrived — the same remedy applies.

### Connect Hermes — no bridge needed

Hermes ships its own OpenAI-compatible API server, so it connects directly: choose Transport **HTTP / SSE agent (local server or remote VPS)**, set the URL to your Hermes API server (default `http://127.0.0.1:8642/v1/chat/completions`) and save your Hermes `API_SERVER_KEY` as the token. Press Test Connection and pick Hermes in the prompt picker like any other agent. A second Hermes instance is just a second agent with a different URL and port.

### Connect A0 Lite — local or over SSH

A0 Lite (github.com/agent0ai/a0lite) is a small standalone terminal agent — Agent Zero's extension system and code execution rebuilt as a tiny local agent. It speaks the Agent Client Protocol natively, so the app's ACP transport drives it directly.

1. Install A0 Lite on this Mac: `curl -LsSf https://a0lite.agent-zero.ai/install.sh | sh` (or `pip install a0lite`), then configure its model once by running `a0lite` and choosing a provider.
2. Open Settings → AI → External Agents → the **A0 Lite (Local / Remote)** agent — executable `a0lite`, argument `acp` are already filled in — and press Save.
3. Press **Test Connection**; you should see `ACP initialize OK — … · protocol 1`.

**Remote (A0 Lite on a server or VPS):** install A0 Lite there, make sure you can log in with an SSH key (`ssh user@your-server` must not ask for a password), then duplicate the A0 Lite agent and set the executable to `ssh` and the arguments to `user@your-server a0lite acp`. The app starts `a0lite acp` on the server through SSH and streams the answers back exactly like the local variant. A0 Lite keeps its own provider and model settings on the machine it runs on.

### What to do on the Agent Zero or Hermes machine

- **Agent Zero: nothing to install — one setting to copy.** The app uses Agent Zero's built-in API routes (`/api/api_message` with an API key, `/api/health`), which ship with Agent Zero (verified with v2.16) and work independently of the web login. The only thing to do on the Agent Zero machine: open its web UI → Settings, make sure the **MCP / API token** is set, and copy that token into the app's **Agent Zero API token** field. The machine must be reachable from your Mac: on your network use its IP and the web-UI port (for example `http://192.168.188.110:30080`); on a VPS put it behind https (a self-signed certificate is accepted) or forward a port with SSH (`ssh -L 50002:127.0.0.1:50001 user@vps`, then use `http://127.0.0.1:50002`). If the port is firewalled, allow it inbound.
- **Hermes: enable its API server once.** In the Hermes gateway config, turn on the `api_server` platform (default `http://127.0.0.1:8642/v1`) and set a real `API_SERVER_KEY`, then restart Hermes — that key is the token you save in the app. Optional: with `direct_model_requests: true` Hermes also honors the model name the app sends; without it Hermes uses its gateway default model, which is fine. For a second Hermes instance or a remote one, the same recipe: its own port, reachable from the Mac, its own key — one external agent per URL.

### CLI, ACP and other servers

- **CLI subprocess (Claude Code, Gemini CLI, Aider…):** enter the executable (it must be installed and on your PATH) and arguments; the combined prompt is written to stdin and output streams back.
- **ACP (stdio):** JSON-RPC 2.0 agent such as OpenCode (`opencode acp`) or **A0 Lite** (`a0lite acp` — install A0 Lite with `curl -LsSf https://a0lite.agent-zero.ai/install.sh | sh` or `pip install a0lite`, configure its model once inside A0 Lite, then add it here with executable `a0lite` and argument `acp`). A0 Lite is a small standalone terminal agent; it runs locally with its own model settings, so no Agent Zero server is needed for it.
- **HTTP / SSE (your own server or VPS):** any OpenAI-compatible `https://host/v1/chat/completions` endpoint, with an optional bearer token and extra headers. For a server that only listens on its VPS loopback, forward a port first (`ssh -L 50002:127.0.0.1:50001 user@vps`) and use the local URL.

This is handy when your team already standardizes on a particular local coding agent or wraps a model behind an internal endpoint. The app stays the place where projects, builds, signing and GitHub live.


## Built-in Godot MCP server

Every installation seeds a built-in **Godot MCP** local stdio server (id `godot`), **off by default**:

- **Command:** `npx -y @coding-solo/godot-mcp`
- **Environment:** `GODOT_PATH` is resolved automatically to the detected Godot 4 binary (`godot4`/`godot` in PATH, `/Applications/Godot.app/Contents/MacOS/Godot` or Homebrew), falling back to `/Applications/Godot.app/Contents/MacOS/Godot` (or `godot` when absent). It refreshes when Godot is installed later; a custom value you set is kept.
- **Defaults:** Enable **off**, Allow agent to call tools **off** (safe). Existing databases receive the row once without overwriting customizations.
- **Using it:** enable the switch in Settings → MCP (Advanced) and optionally **Allow agent to call Godot MCP tools**, then mention `@mcp:godot` in a Create/Edit prompt for a one-run opt-in — the prompt bar shows a suggested **Add @mcp:godot** button when a Godot 4 project is selected. Press **Test** to run MCP `initialize` + `tools/list` and see its tools (the process starts on demand and stops immediately).
- **Requirements:** Node.js/`npx` to launch the server and Godot 4 for the server to work. The card shows the resolved `GODOT_PATH` and warns when the binary is missing. iOS export templates are only needed for building, not for the MCP server. Godot MCP is context/reference and project automation; actual app exports still use the Godot framework build pipeline.

Godot projects created by the app are always iOS apps, so Godot MCP is mainly useful while composing/exporting for iOS; it does not change the iOS-only export preset or build pipeline.
