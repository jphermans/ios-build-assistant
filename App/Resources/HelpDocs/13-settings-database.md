---
id: settings
title: Settings & database
subtitle: One SQLite file holds your preferences, projects and protected tokens.
icon: cylinder.split.1x2
category: Reference
order: 13
---

## What lives where

Most things live in a single database: `~/Library/Application Support/iOS Build Assistant/settings.sqlite3`, created with mode `0600`. It contains:

- **`tokens`** — API keys for AI providers, MCP tokens and your GitHub PAT (`mcp.github`).
- **`settings`** — appearance, AI profiles, the model cache, New Project autosave, selected permissions, SPM packages, MCP server list, developer identity, linked GitHub repositories and similar preferences.
- **`projects` and `project_files`** — project snapshots created in the app, stored as file rows with SHA-256 hashes and byte counts.
- **`saved_icons`** — icons you generated or uploaded, ready to reuse.
- **`profiles`** — your saved provider/model choices and endpoints.

No loose settings JSON or plist files are left in Application Support. Older folders from previous versions (autosave drafts, saved icons, model cache) are imported into the database and removed the first time the app runs.

Project source files also exist on disk in the folder you chose. The database snapshot is what makes Open Project… fast and lets an imported project reopen even if you move the folder. Backups of applied AI edits live under `Application Support/iOS Build Assistant/Backups/`, outside project folders. Only the newest 5 snapshots per project are kept; existing projects are pruned at launch, and deleting a project removes its backup folder, checkpoints and local `.iosbuildassistant-backups` to save space.

## Tokens and privacy

API keys and the GitHub PAT are stored only in the `tokens` table. They are not written into project files, `.iosproject` drafts, build logs, diagnostics, Git remotes or commit messages. The UI shows at most the last four characters of a saved key or token.

Only the endpoints you configure are contacted: your selected AI provider when you list models, test a token or run an AI action, and GitHub when you push, pull or use the GitHub MCP server. There is no account system and no analytics.

If you want to remove a key, open AI Settings (or MCP settings for MCP tokens) and use **Clear**. Deleting a token does not affect your projects.

## Publishing credentials

**Settings › Publish** stores App Store Connect API credentials only in the `tokens` table (`asc.issuerID`, `asc.keyID`, `asc.privateKey`). The database stays owner-only (0600); the private key is masked in Settings and is never written to logs, project files or drafts. See **Publish to TestFlight & App Store** for the upload flow.

## Appearance and identity

**App Settings › Appearance** switches the whole app between System, Light and Dark. The single window stays in the same place; pages don't bounce around.

**App Settings › Theme** adds seven distinct colour themes: **Midnight** (deep slate with a bright azure accent, the default), **Ocean** (deep ocean blue with a bright aqua accent), **Forest** (deep pine green with a bright emerald accent), **Sunrise** (warm espresso with a bright orange accent), **Lavender** (deep aubergine with a bright violet accent), **Graphite** (neutral graphite with a crimson accent) and **Gruvbox** (retro gruvbox: warm charcoal #282828 dark canvas from Gruvbox Dark with gruvbox amber accents, and warm parchment #fbf1c7 light canvas from Gruvbox Light with gruvbox dark-red accents, sharing a burnt-orange button accent). Each theme provides its own clearly tinted dark canvas, light canvas, a saturated button fill accent (at least 4.8:1 against white labels) and appearance-aware accent foreground colours for text, icons, links and selected labels — bright on dark pages and deeper on light pages, each at least 4.8:1 against its canvas. Appearance above decides whether the light or dark palette is used. The selected theme colour is also used for the main page titles (Build & Install, Start Here, New iOS Project / Edit with AI, Settings, Devices & Simulators, About and Help Center) so every title matches your chosen palette. Clicking a theme applies it to every window immediately, writes the choice to `settings.sqlite3` under the `app.theme.v1` key and restores it the next time the app launches. **Reset App Settings** returns the theme to Midnight.

![App Settings Theme panel with Midnight, Ocean, Forest, Sunrise, Lavender, Graphite and Gruvbox theme cards, each showing its dark/light swatches and accent colour.](help-themes)

Under App Settings you can also store a **Developer name** and **logo**. Every newly created app automatically includes `Components/DeveloperAboutView.swift` and — when a logo is saved — a `DeveloperLogo.imageset` in its asset catalog, credits the exact saved name (canonical **JPHsystems**) and presents the About view from the prompt or starter screen. There is no checkbox: the identity is kept for every created app.

![App Settings: appearance, developer identity, build behaviour and reset options.](help-app-settings)

## iCloud sync

If you turn on iCloud sync, preferences are mirrored through iCloud key-value storage so your app settings can follow you between Macs signed in to the same account. Tokens are deliberately not part of this: secrets stay local to each Mac in the SQLite database. Sync is optional and off until you enable it.

## Reset options

Two levels of cleanup are available:

- **Clean Project…** in New Project (or App Settings › Reset) clears the New Project fields, autosave, prompt, icon preview, agent output, saved icons and AI edit/fix backups. App Settings, AI Settings, tokens, saved provider/model choices, developer identity, skills and MCP settings stay.
- Deleting a project from the project picker asks whether the working folder on disk should be deleted too. **Remove from Database Only** removes its `projects` and `project_files` rows and leaves the folder untouched; **Delete Project and Folder** removes both. Protected locations (home, Desktop, Documents, Downloads, system folders) and folders that contain another stored project are kept for safety, with a clear message.

If you ever need a completely clean slate, quit the app and remove `settings.sqlite3` from Application Support. You will be asked for keys again and existing project folders remain where they are.

## Light mode, dark consoles and unit-test data

Appearance and Theme are independent: **Appearance** chooses Light, Dark or System for the whole app, while **Theme** chooses the tinted canvases (Midnight, Ocean, Forest, Sunrise, Lavender, Graphite, Gruvbox), button fill accent and readable accent foreground colours. In Light mode the fixed dark agent **Live agent output** and **Fix with AI** consoles and the Devices **live log** keep light text and a bright sparkles icon (they never inherit dark theme accent text on the dark console), while all normal pages use the light canvas with dark text. Theme-aware accent text uses a brighter variant on dark pages and a deeper variant on light pages, so both appearances stay readable.

Unit-test generation and the simulator test runner add optional `<AppName>Tests/` data to the project: `project.yml` gets a `bundle.unit-test` target and scheme Test action, and the generated Swift Testing files live in the SQLite `project_files` table like every other project source. Those test files are included in **Revert Last AI Edit** backups. Per-server MCP configuration (including local stdio command/arguments/environment and the Allow agent to call tools flag) is stored in the `settings` table under `ai.mcpServers.v1`; `.iosproject` drafts and autosave keep only non-secret stdio metadata and omit secret-looking environment values. HTTP MCP tokens stay in the SQLite `tokens` table under `mcp.<id>`. Agent Terminal state is also in `settings`: `agent.terminal.enabled.v1`, trusted folder paths in `agent.terminal.trustedFolders.v1` (entries whose folder no longer exists are pruned automatically when Settings → Terminal opens and after a project is deleted; their `allowedCommands` keys are removed too), and per-folder always-allowed commands under `agent.terminal.allowedCommands.<folder-hash>`. Foldable settings-card states are stored as `"1"`/`"0"` under `settings.fold.v1.<card-id>`. 1.10.0 adds `schema_migrations`/`PRAGMA user_version` (schema version 1), automatic copies under `SettingsCopies/` before Reset App Settings (`db.lastResetBackup.v1`), corrupt-file quarantine (`settings.sqlite3.corrupt-<timestamp>`, key `db.recoveredFromCorrupt.v1`), the session budget keys `agent.budgetUSD.v1`/`agent.budgetStop.v1`, automation pause/history keys `agent.automations.paused.v1`/`agent.automations.history.v1`, `kanban.wipLimits.v1`, `kanban_tasks.model_override`, `agent.terminal.env.v1`/`agent.terminal.readOnly.v1`, `agent.autoVerifyAfterEdit.v1`/`agent.reviewChanges.v1`, `ui.notifications.enabled.v1`, `ui.reduceMotion.v1` and `update.lastCheck.v1`. Each project approved with Trust This Folder also has its own `.iosbuildassistant/terminal-approvals.json` file inside the project folder (version, canonical project path, terminalApproved, approvedAt/updatedAt); it is read back on every run and is not synced into SQLite or GitHub. It also stores the latest saved Agent Terminal transcript per project under `agent.terminal.transcript.<folder-hash>` (at most 80 recent events, long fields clipped; Copy/Export/Restore/Clear live in the transcript panel menu; retention keeps 20 projects / 30 days and Settings → Terminal can clear all saved transcripts) and Help reads/saves the sidebar layout in `help.sidebar.width.v1` and `help.sidebar.collapsed.v1`. The latest AI `<plan>` per project is stored for optional Verify UI checks under `agent.uiplan.<folder-hash>`, and the Fast Simulator Debug build checkbox is saved as `build.fastSimulatorDebug`. Verify with Terminal preferences use `verify.syntaxEnabled`, `verify.buildEnabled`, `verify.buildTimeoutSeconds` (default 300, clamped 60–1200) and `verify.maxRepairAttempts` (default 1, clamped 1–3). Build history is stored per project under `build.history.<folder-hash>` (max 30 entries, redacted 1500-character log excerpts, 50-project/90-day retention). The optional Verify UI baseline uses `verify.ui.baseline.<folder-hash>` (64×64 layout signature + snapshot text). Project library metadata (pin, archive, tags, last opened) lives under `project.library.v1`. Per-project MCP and Agent Skills activation overrides live under `project.agentOverrides.<folder-hash>` (server/skill id → boolean plus optional MCP master switch); clearing all switches removes the key. Simulator event presets and recent event history are stored per project under `sim.events.presets.<folder-hash>` (max 20 presets) and `sim.events.history.<folder-hash>` (max 12 entries); summaries are secret-redacted and older/untouched project records are pruned (max 50 projects, 90 days). Transcript and log redaction uses the protected `tokens` table values only in memory and never writes them to output.

Project rows also keep the optional App categories selection in `projects.app_categories` as a JSON array (empty list when no categories are selected); it is updated whenever categories are toggled in New Project / Edit with AI and when a project is saved.

Automation settings live in `settings`: plan approval `agent.planApproval.v1` (default true), project instruction loading `agent.projectInstructions.v1` (default true), hooks `agent.hooks.v1`, custom slash commands `agent.slashCommands.v1`, and recent usage records `agent.usage.v1` (max 500). Per-project token totals are stored in the SQLite table `project_usage` (`project`, `requests`, `input_tokens`, `output_tokens`, `cost_usd`, `updated_at`); every recorded AI request adds to the active project's row and Reset Usage History clears records and totals. Usage stores only counts/metadata, never prompt or response content.
