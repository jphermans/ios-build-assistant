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

- **App name** — letters and numbers, starting with a letter. It becomes the folder name, project name and app name.
- **Organization identifier** — reverse-DNS style, for example `com.example`. The bundle ID is built as `organization.appname`.
- **Minimum iOS** and **Initial version** — deployment target and `MARKETING_VERSION`. Version presets are 0.1.0, 0.5.0 and 1.0.0.
- **Destination** — the parent folder for the new project. The app refuses to overwrite an existing folder.

When a Developer name or logo is saved in App Settings, you can tick **Use developer identity in an About screen**. The builder adds an About screen with your name and logo to the prompt; unticked, it adds nothing.

## The AI builder

Write what you want in the app idea field. If you attach a screenshot, you can leave the prompt empty and the app will ask for a faithful SwiftUI recreation of the image.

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

Each run uses exactly the provider and model selected in **Provider & model for this prompt**. There is no automatic routing or silent fallback.

## Reviewing and creating

The wizard ends with a summary. **Create Project** builds the starter; **Create with AI** runs the model first. Returned files are validated (Swift paths only, safe relative paths, `App/ContentView.swift` present, syntax checked with `swiftc -parse`) before anything is written. XcodeGen generates the `.xcodeproj` and a shared scheme, the project is saved to SQLite, and it opens in Build & Install.

The plain starter writes `App/<AppName>App.swift`, `App/ContentView.swift`, empty feature folders, `Assets.xcassets`, `project.yml` and `.gitignore`. XcodeGen is required for this step; the preview panel can install it with Homebrew if it is missing.

## Swift Packages (SPM)

The collapsible **Swift Packages (SPM)** panel adds third-party dependencies. Tick a preset (swift-markdown, Lottie, Kingfisher, Alamofire, KeychainAccess, SQLite.swift) or add your own HTTPS GitHub repository, a semantic version and a product name. Packages are written into `project.yml` before XcodeGen runs, so they link into the app target and compile into the app. The coding agent can also request packages during a run by emitting a `===PACKAGE: url | version | product===` line.

## Autosave, drafts and starting over

Fields, icon preview, selected skills and MCP servers, and the prompt autosave in SQLite as you type. They come back when you reopen New Project or relaunch the app. **Save** writes a portable `.iosproject` draft; **Load** opens one. **Clean Project…** clears the New Project fields, autosave, saved icons and AI edit backups after asking for confirmation. App Settings, AI Settings, tokens, skills and MCP settings are kept.

![New iOS Project: details, AI builder, icon preview and the live project preview on one page.](help-new-project)

## A small tip

Hover over almost any field or switch on this page to see a short explanation. **HelloWorld example** fills a small demo prompt, icon description and generator setting if you want to see the whole flow quickly.
