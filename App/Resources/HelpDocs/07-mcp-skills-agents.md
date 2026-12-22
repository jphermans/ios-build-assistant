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

MCP (Model Context Protocol) lets the coding agent pull in live documentation and code context before it answers. Three servers are built in:

- **Context7** — library and framework documentation.
- **DeepWiki** — repository documentation for a GitHub project.
- **GitHub** — read-only code and repository lookups using your GitHub PAT. Every request sends `X-MCP-Readonly: true`.

Built-in servers are opt-in. Save a token where one is needed and the server can be toggled on. Built-ins cannot be deleted, only switched off.

You can also add your own Streamable HTTP MCP server with a custom endpoint, optional token and a short description of when the agent should use it. Saving a token for a built-in server enables it, which is usually what you want.

Mentions select a server for a single prompt: type `@mcp:server-id` or `/mcp:server-id`. The mention is removed from your app idea before it is sent. If a server has no token or there is no useful context to retrieve, the run simply skips it.

![MCP servers: Context7, DeepWiki and GitHub are built in; add your own HTTP servers too.](help-mcp)

## Agent Skills

Skills are reusable instruction sets stored as `SKILL.md` files — house style rules, framework notes, checklists, whatever you find yourself repeating in prompts. The app ships a few essentials and you can add your own from **AI Settings › Skills**.

Four built-ins are protected so they are always available: **iPhone Duo & Adaptive Layout**, **iPad Layout**, **Swift & SwiftUI Architecture** (`/swift-swiftui-standards`) and **iOS Localization** (`/ios-localization`). They ship enabled, can never be deleted, and are restored automatically if their rows go missing — including after a fresh install or an upgrade. You can still edit their instructions or toggle them off.

**Swift & SwiftUI Architecture** is the engineering baseline injected into every Create with AI, Edit with AI and Fix with AI run. It asks the agent to use `@Observable` stores with `@MainActor`, `@State`/`@Bindable` ownership rules, `.task` structured concurrency, zero force unwraps on external data, `NavigationStack` with type-safe destinations, small focused views and native SwiftUI controls, adaptive layouts without hard-coded `UIScreen.main.bounds`, and complete compilable code with realistic sample data — no TODOs or placeholder buttons.

**iOS Localization** is the built-in **System Standard: Mandatory Multi-Language Localization** injected into every generation. It requires every user-facing string to live in `Localizable.xcstrings` across all 10 locales (`en`, `nl`, `fr`, `de`, `es`, `it`, `pt-PT`, `zh-Hans`, `ja`, `ar` — Arabic needs RTL support); forbids raw text in `Text`, `Button`, `Label`, `TextField`, `Alert` and `navigationTitle`; requires natural translations for all 10 languages in the same step as each new key; preserves `LanguageManager` (`@AppStorage("selectedLanguage")`) with root `.environment(\.locale, ...)` and `.environment(\.layoutDirection, ...)` for instant in-app switching; requires flexible text containers for longer German/Dutch text and `.leading`/`.trailing` instead of `.left`/`.right`; and keeps debug logs, API keys, analytics event names and SF Symbol names in English. Before finishing any UI task, confirm every new string is in `Localizable.xcstrings`, all 10 translations are complete, and placeholders such as `%@` and `%lld` match across all languages.

Use a skill by mentioning it in the prompt with `/skill-id` or `@skill-id`. Mentioning a skill applies it for that run even if it is switched off by default. Skills you leave enabled are included automatically. The **Mention…** menu beside the example prompt inserts both skills and MCP mentions if you don't want to type them.

![Agent Skills: reusable instructions you can include automatically or mention in a prompt.](help-skills)

## Token budget

Context pulled from MCP is shared across servers and clipped to a modest budget (around 9,000 characters in total) so it informs the prompt without crowding out your app idea or existing source files. Skills are injected according to their own instructions and size.

## External Agents

External Agents let you run a different CLI or agent backend from the same New Project and Edit with AI flows. An external agent stores only connection metadata — name, transport, executable or URL, arguments, optional model override and working directory. Any token for it lives in the SQLite `tokens` table, never in drafts or project files.

From the External Agents card in AI Settings you can add, edit, test and remove agents, then pick one where you would normally pick a provider. Output still has to arrive as `===FILE: path===` blocks, so validation, syntax checks, backup, revert, local Git commits and database sync work exactly the same way as with built-in providers.

This is handy when your team already standardizes on a particular local coding agent or wraps a model behind an internal endpoint. The app stays the place where projects, builds, signing and GitHub live.
