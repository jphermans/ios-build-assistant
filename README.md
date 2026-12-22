<p align="center">
  <img src="docs/banner.png" alt="iOS Build Assistant — build, sign, export and install iOS and iPadOS apps from a native macOS app" width="100%">
</p>

<p align="center">
  <a href="https://github.com/jphermans/ios-build-assistant/releases/latest">
    <img src="https://img.shields.io/badge/Download-DMG-2f81f7?style=for-the-badge&logo=apple&logoColor=white" alt="Download the latest DMG">
  </a>
  <img src="https://img.shields.io/badge/macOS-14%2B-111827?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 14 or newer">
  <img src="https://img.shields.io/badge/SwiftUI-native-14b8a6?style=for-the-badge&logo=swift&logoColor=white" alt="Native SwiftUI app">
  <img src="https://img.shields.io/badge/Apple%20Silicon-arm64-8b5cf6?style=for-the-badge&logo=apple&logoColor=white" alt="Apple Silicon arm64">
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

> **Requirements:** Apple Silicon Mac (arm64 — releases are Apple Silicon only), macOS 14+ and full **Xcode 16+** selected with `xcode-select`. The standalone Command Line Tools do not include the iOS SDK.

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

## 🆕 Version 0.72.0 — developer identity always bundled (exact JPHsystems name + saved logo)

- **Developer identity is included automatically in every created app:** removed the opt-in checkbox flow. New Project now always passes the saved **Developer name** and **logo** from App Settings into the AI prompt and the generated project.
- **Correct credentials, no space:** `DeveloperIdentityStore.canonicalName` normalizes the known spelling typo `JPH systems` / `JPH Systems` to the exact brand **JPHsystems** on load, save, draft restore and project creation; arbitrary other names are preserved exactly.
- **Actual logo bundled:** `ProjectCreator` writes the saved logo PNG as `Resources/Assets.xcassets/DeveloperLogo.imageset` (with `Contents.json`) and generates `Components/DeveloperAboutView.swift` showing the exact developer name and `Image("DeveloperLogo")`. OAuth-independent of what the model writes: this file is always created (and overwritten deterministically if returned by AI).
- **AI and starter integration:** the creation system prompt requires an About screen presenting `DeveloperAboutView()` and forbids changing the spelling or using another developer; plain SwiftUI starters get an **About** button/sheet showing the same view.
- **CLI/test support:** `--developer-name` and `--developer-logo <png>` options for create hooks; `Tests/new_project.py` verifies `JPH systems` canonicalizes to `JPHsystems`, the saved logo bytes are bundled unchanged, `DeveloperAboutView`/starter About sheet are generated and the generated app builds. Help/README copy updated; version 0.72.0 (111).

## 🆕 Version 0.71.0 — live log tail-follow and no empty commit for unchanged Edit with AI

- **Auto-scroll live logs line by line:** while a build is running, the Build Log follows the newest output automatically even if you scrolled elsewhere, keeping the latest lines at the end of the window. The New Project / Edit with AI live agent panel and the Fix with AI console also scroll to the newest line as each event arrives (including after the 240-line ring buffer trims old lines and when enlarged/normalized).
- **No empty commits from Edit with AI:** `ProjectAdapter.apply` now skips files whose content is byte-for-byte identical, suppresses the task-sized version bump when no files, icon, permissions, capabilities or packages actually changed, avoids creating a backup/XcodeGen pass for a no-op, and raises a clear “No changes were made” message. No local Git commit is created when nothing changed.
- **Regression coverage:** `Tests/new_project.py` adds `--apply-edit-same` verification on a git-initialized project: unchanged Edit with AI returns a no-change error, leaves `HEAD` unchanged, keeps `MARKETING_VERSION`, and leaves `git status --porcelain` empty. Existing `LocalGitHistory` no-change commit tests remain green.
- **Help & version:** Help → Build & Install, Edit with AI, Fix with AI and Local Git history document auto-follow and the no-change rule. Version 0.71.0 (110); banner/About/Help refreshed.

## 🆕 Version 0.70.0 — richer live agent log with click-to-enlarge and click-to-normalize

- **More information in the live agent window:** both the New Project / Edit with AI live output panel and the Fix with AI Build Log console now show a status pill (LIVE / DONE / ISSUES / STOPPED), provider · model (and app name for Fix) context, elapsed time while running or total duration after finishing, event count, live current-activity row, and error/warning badges. Warning lines are highlighted separately from errors and successes.
- **Click to enlarge, click again to normalize:** clicking the live log window (header or log area) once enlarges it to a taller reading view; clicking it again restores the normal height. An expand/collapse arrow button, a **Click to enlarge** / **Click to normalize** hint, a blue outline and shadow make the active state clear. The collapsed strip still expands on click, and accessibility actions expose enlarge/normalize.
- **Fix with AI context:** the Build Log console now receives the provider · model · project context and lets you enlarge the console over the compact build log. The New Project / Edit with AI panel keeps its Stop, Clear and auto-scroll controls.
- **Help & screenshots:** Help → Edit with AI and Help → Fix with AI document the richer live console and click-to-enlarge behavior with a new live-agent screenshot; README/build-version/help/about images refreshed for 0.70.0 (109). Tests: existing Swift profile suite, smoke, new-project and Release DMG checks pass.

## 🆕 Version 0.69.0 — quick version & build number bump in the Build wizard (issue 18) and multi-language Help

- **Version reader & writer (issue 18):** `ProjectVersionResolver.read` detects `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` from `project.yml`, then the generated `.xcodeproj/project.pbxproj`, with `xcodebuild -showBuildSettings` as a fallback. `ProjectCreator.bumpBuildNumber` increments the build (1 → 2), updates `project.yml` and regenerates the Xcode project with XcodeGen; `bumpMarketingVersion` supports patch and minor bumps. Plain `.xcodeproj` projects without `project.yml` update `project.pbxproj` directly, and a direct `project.pbxproj` patch still runs when XcodeGen is unavailable.
- **Build wizard Step 2 UI:** shows the detected version and build number (for example `1.4.2 (build 3)`) with a compact **Bump Build (+1)** button and a **⋯** version menu (Patch +0.0.1, Minor +0.1.0). While updating, the wizard shows progress and reports the new version; the Output & Install review repeats it. CLI hooks `--project-version`, `--bump-build` and `--bump-version <folder> patch|minor|major` exercise the same reader/writer.
- **Tests:** `Tests/quota_tests.swift` covers project.yml/pbxproj/`-showBuildSettings` parsing and patch/minor/major bumps; `Tests/new_project.py` verifies build increments (project.yml + regenerated pbxproj), repeat bumps, plain `.xcodeproj` fallback and patch/minor marketing version updates.
- **Multi-language Help topic:** new **Help → Multi-language iOS apps** explains how iOS Build Assistant creates localizable apps through the protected built-in `ios-localization` skill: the 10 locales, String Catalog rules, in-app language switching with `LanguageManager`/`@AppStorage("selectedLanguage")`, RTL layout safety, example Create with AI and Edit with AI prompts, and how to confirm the skill in Settings › Skills.
- **Version/build:** 0.69.0 (108); docs/banner/about/help/build-version screenshots refreshed.

## 🆕 Version 0.68.0 — fixed built-in iOS Localization skill

- **New protected built-in Agent Skill `ios-localization` — iOS Localization:** permanently bundled in `SkillsStore.builtIns` (enabled = true, builtIn = true, protected = true). It ships enabled, can never be deleted, is restored automatically when its SQLite row is missing (fresh install, upgrade or Reinstall Built-ins) and can still be edited or toggled. It joins iPhone Duo & Adaptive Layout, iPad Layout and Swift & SwiftUI Architecture as the fourth protected built-in.
- **Instructions:** the full **System Standard: Mandatory Multi-Language Localization** — every user-facing string in `Localizable.xcstrings` across all 10 locales (`en`, `nl`, `fr`, `de`, `es`, `it`, `pt-PT`, `zh-Hans`, `ja`, `ar` with Right-to-Left support); no raw text in `Text`, `Button`, `Label`, `TextField`, `Alert` or `navigationTitle`; natural translations for all 10 languages added together with each key; `LanguageManager` backed by `@AppStorage("selectedLanguage")` updating `.environment(\.locale, ...)` and `.environment(\.layoutDirection, ...)` at the root for instant in-app switching; flexible text containers and `.leading`/`.trailing` for German/Dutch expansion and Arabic RTL; and a Pre-Completion Check confirming new keys, complete translations and matching `%@`/`%lld` placeholders. Debug logs, API keys, analytics event names and SF Symbol names stay in English.
- **Setup and verification:** `SkillsSettingsView` copy, Skills help tooltip/usage notes and Help → MCP, Skills & External Agents document all four protected built-ins and the new localization rules; tests updated to 6 core + 4 DeepSeek = 10 built-ins and cover seeded defaults, exact description/instructions, protection error, automatic restoration, forced `builtIn`, preserved edits, upgrade/fresh seeding, prompt injection and the four protected IDs. The repository-level `.claude/skills/ios-localization/SKILL.md` and `CLAUDE.md` always-on rule remain in place. README/banner/about/help/skills screenshots refreshed for 0.68.0 (107).

## 🆕 Version 0.67.0 — Simulator screenshot & app data quick actions (issue 17) and one-click TestFlight / App Store upload (issue 24)

- **Issue 17 — Simulator quick actions:** after a build installs and launches on a Simulator, the Build Log header and bottom bar show **Screenshot** and **App Data** next to **Show Output**. `SimulatorQuickActions` in `App/Pipeline.swift` runs `xcrun simctl io <udid> screenshot` (timestamped PNG saved in the current `Build-…` folder, revealed in Finder, and multi-display/foldable simulators such as iPhone Duo automatically fall back to `--display=primary`) and `xcrun simctl get_app_container <udid> <bundleID> data` to open the app sandbox in Finder. Both write their result paths into the Build Log.
- **Issue 24 — TestFlight / App Store upload:** new **Settings › Publish** tab (`App/PublishSettingsView.swift`) with a three-step guide, Issuer ID, Key ID and `.p8` import/paste. Credentials live exclusively in the protected owner-only SQLite `tokens` table (`asc.issuerID`, `asc.keyID`, `asc.privateKey`) and are never shown again, logged or put on a command line.
- **Easy publish flow in Build & Install:** with destination iPhone/iPad and **Export method › App Store Connect**, Output & Install offers **Upload to TestFlight after export** (or a one-click **Set Up App Store Connect Key…** callout when no key is saved). The finished-build card also shows **Upload to TestFlight…** for any exported App Store IPA, streaming live `altool` output to the Build Log and reporting success/failure without losing the IPA. `BuildTools.uploadToTestFlight` writes the `.p8` temporarily to `~/.private_keys/AuthKey_<KEYID>.p8` with 0600 permissions, restores any existing file at that path, removes the temporary file/folder in a `defer`, and runs `xcrun altool --upload-app --type ios -f <ipa> --apiKey <keyID> --apiIssuer <issuerID>`.
- **Help & README:** new Help topic **Publish to TestFlight & App Store** (`15-publish-app-store.md`) with `help-publish-settings.png`, plus updates to Build & Install and Settings & Database; README/banner/about/help images refreshed for 0.67.0 (106). Tests cover credential validation, SQLite token storage, altool arguments (no private key on the command line), 0600 temporary key handling, cleanup and restore of an existing key.
- **Also included:** Start button from 0.65.0 and the six persisted themes from 0.66.0 (available in the same build).

## 🆕 Version 0.66.0 — colour themes in App Settings, saved to SQLite and restored on restart

- **Six app themes (`AppTheme`):** Midnight (default deep slate + calm blue), Ocean (navy-teal + aqua), Forest (green slate + sage), Sunrise (warm charcoal + terracotta), Lavender (indigo slate + violet) and Graphite (neutral graphite + steel). Each supplies a dark canvas, a light canvas and an accent colour; the existing System/Light/Dark Appearance control decides which canvas is shown. Theme applies across every window — Builder, New Project, Settings, Help and all sheets/overlays (canvas + accent tint) — immediately on click.
- **Persisted in settings.sqlite3:** `AppThemeStore` writes the selected theme to key `app.theme.v1` and `AppThemeModel.shared` loads it at launch through `AppPreferencesHost`, so restarting the app restores the last used theme. Unknown stored values fall back to Midnight; Reset App Settings resets theme to Midnight as well.
- **App Settings › Theme panel:** visual cards with dark/light swatch, accent dot, name, description and selected checkmark; footer shows confirmation (“Theme set to Ocean and saved.”); Start and Close buttons remain in the footer. Help → Settings & Database documents all themes with a new `help-themes.png` screenshot; README/banner/about/help images refreshed for 0.66.0 (105).
- **Tests:** added `AppThemeStore` coverage for the Midnight default, saving/loading Ocean and Sunrise from SQLite, unknown-value fallback and distinct palettes. Start button changes from 0.65.0 are included in this release.

## 🆕 Version 0.65.0 — one-click Start button to return to the Start Here hub

- **Start button** (house icon) added to the Build & Install header when a project is loaded. It unloads the project from the screen, clears build/fix transient state and shows the Start Here hub again; the project remains saved in `settings.sqlite3` and on disk, and the Recent Projects list is refreshed for one-click resume. Disabled while a build, import or AI operation is running.
- **Start button in every overlay:** New Project header, Settings footer and Help footer also offer **Start**, which closes the overlay and returns directly to the Start Here hub (New Project autosaves its draft first). Implemented through `AppRouter.goToStartScreen()` + `.returnToStartScreen` notification so Builder remains the single source of truth and all CLI hooks, project storage and workflows are unchanged.
- **Help/README updated:** Build & Install header section and Welcome first-run guide explain the Start button with a new screenshot `help-start-button.png`; README/banner/about/help images refreshed for 0.65.0 (104).

## 🆕 Version 0.64.0 — beginner-friendly Start Here hub, progressive disclosure and guided build flow

- **Start Here 3-path hub (BuilderView):** with no project loaded, the main card shows a welcoming hub instead of a dense wizard: (1) highlighted **Create a New iOS App with AI** primary action, (2) **Open an Existing Project** with **Open Project Library…**, **Open File…** and **Import Folder…**, plus a **Recent Projects** list of up to three saved projects for one-click resume, and (3) **Pull from GitHub…**. Header secondary tools (App Settings, AI Settings, Help, Update) are grouped into one **Settings & Help** menu; project actions stay in a clean row.
- **Progressive disclosure in New Project:** Step 1 focuses on app name, icon preview and Bundle ID, with Organization Identifier in a **Bundle ID & Identifier details** disclosure (auto-opens when invalid). Step 2 puts the prompt first with **HelloWorld / Habit Tracker / Photo Journal** starter chips; **Advanced options — optional** shows live summary pills for Skills, MCP Servers, Capabilities and Swift Packages above collapsed drawers (all controls still one click away). A missing AI key shows an inline **Add an AI key** callout with **Set up AI Key…** plus a footer shortcut.
- **Friendly Target and Review steps:** plain-language device support descriptions, minimum-iOS/version explanations, and a **Save Location** panel showing the exact folder to be created plus a “New folder / Already exists” badge. Review starts with a **What will happen next** card (AI/starter → Xcode project → Build & Install).
- **Guided Build & Install flow:** progress labels read **Project → Build → Signing → Output & Install** with short hints under each step and a friendly helper line in the card. Simulator shows a green **no signing or Apple Developer account needed** callout, skips Signing automatically and offers **Switch to Simulator** for device choices. Signing shows an inline **Choose Xcode Team…** callout when no team is selected. Newly created projects show **Your project is ready — what's next?** with **1. Build & Run on Simulator / iPhone**, **Edit with AI…** and **Push to GitHub…**. A successful build shows a **Build complete — your app is ready** card with **Test Changes with Edit with AI…**, **Push Update to GitHub…**, **Reveal App / IPA in Finder** and **View Build Log**. Edit with AI completion highlights **1. Build & Test in Build & Install**.
- **All Settings tabs get the same calm treatment:** App Settings and AI Settings open with a short step-by-step guide card; MCP Servers, Agent Skills and External Agents each open with a plain-language lead, live summary pills (enabled counts, protected skills, token safety) and a collapsed “How … work” drawer holding the detailed explanation. All buttons, fields, toggles and tests remain in place and unchanged.
- **Help and screenshots updated** for the Start Here hub, New Project steps, guided wizard and completion cards; README/banner/about/help images refreshed for 0.64.0 (103). All existing workflows, CLI hooks, accessibility labels and the 1220×880 single-window architecture are preserved.

## 🆕 Version 0.63.0 — Load a prompt from a .txt or .md file (Markdown stripped before use)

- **Load Prompt… button** in the New Project AI builder and Edit with AI change-request panel opens a file picker for `.txt`, `.md` and `.markdown` files and replaces the editor text with the loaded prompt. Layout keeps all buttons fully visible; a notice shows which file was loaded.
- **Markdown stripping (`PromptFileLoader.stripMarkdown`):** `.txt` content is trimmed only. `.md`/`.markdown` has YAML front matter, headings, bold/italic markers, inline backticks, link syntax (URL kept in parentheses), blockquotes, table pipes/separator rows, task-list checkboxes and horizontal rules removed while keeping wording, lists, numbered steps and fenced-code content; underscore identifiers like `snake_case_name` survive. The cleaned text is shown in the editor and is what the app sends to the coding agent; empty files and unsupported extensions show clear errors.
- **Help updated:** New Project and Edit with AI pages document the feature with a new `help-load-prompt.png` screenshot. README/banner/about/help screenshots updated for 0.63.0 (102).
- **Tests:** added `PromptFileLoader` coverage for `.txt` trimming, `.md` formatting removal (headings, emphasis, inline code, links, quotes, tables, checkboxes, front matter, fences, code preservation, underscores), `.markdown` extension, unsupported file types and empty files.

## 🆕 Version 0.62.0 — protected built-in Agent Skill: Swift & SwiftUI Architecture

- **New protected built-in skill `swift-swiftui-standards` — Swift & SwiftUI Architecture:** description and full Markdown instructions bundled in `SkillsStore.builtIns` (enabled = true, builtIn = true, protected = true). It joins iPhone Duo & Adaptive Layout and iPad Layout as the third protected built-in.
  - Enforces modern Swift state and data flow (`@Observable` with `Observation`, `@State`/`@Bindable` ownership, single source of truth), Swift concurrency and safety (`@MainActor` UI stores, `.task`/`.task(id:)`, zero force unwraps or `try!`/`as!`), modern navigation and view composition (`NavigationStack`, small views in `Views/` and `Components/`, native SwiftUI controls, adaptive layouts with `ViewThatFits`/`Layout`/size classes, no `UIScreen.main.bounds`) and complete compilable code only (no TODOs, placeholders or dead buttons; realistic sample data; explicit imports).
  - Seeded enabled on fresh installs and upgrades regardless of the one-time core seed marker; recreates itself with default instructions whenever its SQLite row is missing, without overwriting existing user edits or enabled state. `delete` throws the same protected built-in error; `save` always forces `builtIn = true`; **Reinstall Built-ins** restores it; deleted/edited rows work like the other protected skills.
  - Skills settings shows **Built-in · Protected** with the lock icon (no delete button) and still allows Edit and the enable toggle; header/usage/help-tooltip copy updated. Help → MCP, Skills & External Agents documents all three protected built-ins and what Swift & SwiftUI Architecture enforces. README/banner/about/help screenshots updated for 0.62.0 (101).
  - Tests updated to 5 core + 4 DeepSeek = 9 built-ins and added coverage for seeded defaults, exact description/instructions, protection error, automatic row restoration, forced `builtIn`, preserved edits, upgrade/fresh seeding, Reinstall Built-ins, prompt-section injection for non-DeepSeek models and three protected IDs.

## 🆕 Version 0.61.0 — Push button “New commit ready” badge + diff help

- **Push badge (`GitPushStatus`, `LocalGitHistory.pushStatus`):** when a loaded project is a local Git repository, the **Push to GitHub…** button in the Build & Install header, loaded project actions and completion banner shows an orange **New commit ready** badge whenever there is local work GitHub doesn't have: unpushed commits (including automatic Edit with AI / Fix with AI commits), uncommitted working-tree changes, or a local repo with no GitHub remote yet. Tooltip explains the exact state (`1 local commit not pushed`, `2 files changed since the last commit`); badge clears after a successful push. Status refreshes automatically every 4 seconds, when the app becomes active, after AI edits/fixes, Initialize Git and Push.
- **Header fit fix:** with a loaded project the categorized two-row header keeps full button text and the badge (`fixedSize` button column; truncation resolved).
- **Help documentation:** GitHub page explains how the badge works and when it appears (with new screenshot `help-push-badge.png`); Git/Diff page adds a step-by-step “Checking a specific file for diff” section (View Diff workflow + `git diff` / `git show` commands) with the Code Diff image. README/banner/about/help screenshots updated for 0.61.0 (100).
- **Tests:** quota tests cover local repo status (no remote, dirty working tree, clean push with tracking branch, new unpushed commit after push) and badge/tooltip text.

## 🆕 Version 0.60.1 — Help screenshots refreshed against the current app + more images

- **Every Help screenshot audited and refreshed** against the current app: Build & Install (current header with Pull from GitHub, Import Folder…), New Project, Capabilities & Services, Saved app icons sheet, MCP settings (now including built-in GitHub), Skills, AI Settings (current provider/model chooser — the outdated free-tier router and paid-tier screenshots were removed), Signing & export, GitHub Push and Pull sheets.
- **More images in Help (15 total):** added Edit with AI, AI Settings saved choices/Codex sign-in, Code Diff, App Settings and the expanded Environment check with GitHub CLI (gh). Removed obsolete `help-free-quota.png` and `help-paid-tiers.png`.
- **Demo-only screenshot hooks:** `IOSBA_OPEN_PROJECT`, `IOSBA_EXPAND_ENVIRONMENT`, `IOSBA_DEMO_SIGNING` and `--show-demo-diff` make reproducible documentation captures with synthetic team data (DEMO123456) and no real tokens.
- README/banner/about/help screenshots updated for 0.60.1 (99); profile tests, smoke, new-project, OCR privacy and version checks pass.

## 🆕 Version 0.60.0 — Help rewritten as a Markdown Help Center

- **Markdown-powered Help (`App/HelpMarkdown.swift`, `App/HelpView.swift`):** every Help page is now an editable Markdown file in `App/Resources/HelpDocs/` with simple front matter (`id`, `title`, `subtitle`, `icon`, `category`, `order`). The renderer supports `##`/`###` headings, paragraphs with inline bold/italic/code/links, bullet and numbered lists, `>` callouts, fenced code blocks, `---` rules and `![caption](resource)` screenshots from `Resources/Help`.
- **Help Center design:** grouped sidebar (Getting started, AI tools, Ship & share, Reference), page headers with category pill/icon/title/subtitle, comfortable reading column, styled callouts/code blocks/captioned screenshots, live full-text search across titles and body, empty state with Clear Search, scroll-to-top on page change, and the release version footer.
- **Rewritten content:** 14 humanized pages covering Welcome, Build & Install, New Project, Edit with AI, Fix with AI, AI providers & keys, MCP/Skills/External Agents, GitHub Push & Pull (with both sheet screenshots), Local Git & Code Diff, Capabilities, Signing, Icons, Settings & database, and Environment/troubleshooting/shortcuts. The GitHub pages explain plainly what Push and Pull do and what they mean for your project.
- **Tests/docs:** quota tests cover front-matter parsing, headings, paragraphs, bullet/numbered lists, quotes, code fences, images and fallback titles. README/banner/about/help screenshots updated for 0.60.0 (98).

## 🆕 Version 0.59.0 — Help search + illustrated GitHub Push & Pull guide

- **Help search:** the Help sidebar now has a search field (magnifying glass, clear button) that filters topics by title, section heading or paragraph text (case-insensitive). Selecting a result shows the full topic; when no topics match, a clear empty-state with Clear search is shown. A search that matches the currently selected topic keeps it; otherwise the first matching topic opens.
- **GitHub Push & Pull help topic with images:** new Help topic **GitHub: Push & Pull** explains in plain language what Push to GitHub and Pull from GitHub do, what each step means (authentication/token scopes, owner/repository, privacy, GIT_ASKPASS safety, clean remotes, auto-close, opening the project), plus a typical workflow and requirements. Two embedded screenshots illustrate the Push sheet and Pull sheet; Help recaptures show the new search and topic.
- **Screenshot demo hooks:** `--show-push-sheet` and `--show-pull-sheet` launch Build & Install with the respective GitHub sheet open for documentation captures (no real token or network request needed).
- Docs/README/banner/screenshots updated for 0.59.0 (97); version guard, smoke and OCR checks pass.

## 🆕 Version 0.58.1 — auto-close Push/Pull sheets + grouped two-row Build & Install header

- **Auto-close on success:** GitHubPublishSheet dismisses itself after a successful push (after opening the repository URL and updating Build & Install status); GitHubPullSheet dismisses itself after a successful clone/pull and opens the project in Build & Install. Errors still stay in the sheet with progress.
- **Two-row categorized header:** when Build & Install has more than five header buttons, they wrap into two rows grouped by category: project actions (New Project…, Pull from GitHub…, Edit with AI…, Push to GitHub…) and app/help actions (App Settings…, AI Settings…, Help, Update).
- **GitHub CLI environment check:** SetupChecker now checks `gh --version` and reports **GitHub CLI (gh)** in the Environment panel as an optional tool (shown with version when installed, or optional-missing with an Install button running `brew install gh` when Homebrew is available). Help → Environment documents it; Push/Pull still work without gh.

## 🆕 Version 0.58.0 — automatic local Git history + Code Diff viewer for AI edits

- **Automatic local Git history (`App/LocalGitHistory.swift`):** `ProjectCreator` runs `git init -b main`, configures local user.name/user.email only when git has no identity, stages all files and creates the initial commit (`Create with AI` for AI-generated projects, `Create Project` for the plain starter) after verified writes/XcodeGen. `ProjectAdapter.apply` commits verified edits (`Edit with AI: <prompt summary>`, `Fix with AI` for fixes) and initializes existing projects when missing; no empty commits; no remote or credentials ever added.
- **Code Diff (`App/CodeDiff.swift`, `App/CodeDiffSheet.swift`):** lightweight LCS line-diff engine computes added/removed counts and context-limited rows; `AdaptApplyResult.diffs` captures old/new Swift contents before writes. A Code Diff sheet shows changed files with +/− counts, NEW badges, old/new line numbers, green added, red removed and gray 3-line context with ⋯ gaps. **View Diff** buttons appear in the Edit with AI success banner and the Fix with AI applied banner.
- **Initialize Git for existing projects:** when a loaded project has no `.git`, Build & Install and the Edit with AI project panel show an **Initialize Git Repository** button that adds standard `.gitignore` entries, runs `git init -b main`, sets a local fallback identity only when needed and commits the current files (`Initial commit from iOS Build Assistant`) — no remote or credentials.
- **Tests:** quota tests cover diff added/removed counts, identical-file nil, new-file diff, context/added/removed rows, prompt summary commit messages, real local `git init`/`Create with AI`/`Edit with AI: …`/`Fix with AI` commits, no empty commit, and no remote/credentials in `.git/config`. Help/README/banner/screenshots updated for 0.58.0 (95).

## 🆕 Version 0.57.0 — Push to GitHub (new or existing repository)

- **GitHubPublisher (`App/GitHubPublisher.swift`):** dedicated `URLSession` GitHub REST API client (`https://api.github.com`) + local `/usr/bin/git` workflow. Reuses/saves the existing `mcp.github` PAT in the SQLite `tokens` table; verifies the token via `GET /user` and loads owned organizations via `GET /user/orgs` for the owner picker. Creates repositories with `POST /user/repos` or `POST /orgs/{org}/repos` (name, description, `private`, `auto_init: false`) and maps 401 (invalid token), 403/404 on create/push (actionable repo/public_repo scope error) and 422 name-already-exists. When the repository already exists and the token can access it, the push updates that existing repository.
- **Clean project preparation:** ensures `.gitignore` contains `build/`, `.build/`, `DerivedData/`, `*.ipa`, `*.xcarchive`, `.DS_Store`, `xcuserdata/`, `.iosbuildassistant/`, `.iosbuildassistant-backups/` and `.swiftpm/` (preserving custom entries), and generates `README.md` with app name, summary, bundle ID, minimum iOS, devices, capabilities and SPM dependencies only when missing/empty. `ProjectCreator`'s generated `.gitignore` now includes the same Xcode/build exclusions.
- **Safe Git push:** `git init -b main` when needed, local user.name/user.email fallback only when unset, `git add -A`, `Initial commit from iOS Build Assistant` / `Update from iOS Build Assistant` commit, and a clean `https://github.com/<owner>/<repo>.git` origin — the PAT is never embedded in remote URLs or `.git/config`. Authentication uses a temporary `GIT_ASKPASS` helper (private temp dir, removed immediately) with the token passed transiently via the git process environment; never written to the helper, remotes, config, project files, drafts or logs. Progress is streamed and token text is redacted.
- **UI (`App/GitHubPublishSheet.swift`):** sheet shows connected username + masked token status, links to github.com and github.com/settings/tokens, owner picker (personal/org), repository name (sanitized prefill), description, Private/Public toggle, commit message, live progress log, Cancel, Open on GitHub button and auto-opens the repository URL on success. **Push to GitHub…** buttons are wired into Build & Install (header, loaded project actions, completion banner), Create completion (opens in Build & Install) and the Edit with AI success banner. Linked `owner/repo` is persisted in `.iosproject` draft metadata and SQLite (`github.linkedRepos.v1`) so later pushes default to updating the same repository.
- **Tests:** quota tests cover repo-name sanitization, `.gitignore` merge/generation, README generation and non-overwrite, private/public payload and `/user/repos` vs `/orgs/{org}/repos` URLs, 401/403/404/422 error mapping, redaction, `mcp.github` token reuse/masking, real local git preparation asserting `.git/config` and `remote.origin.url` never contain the PAT or auth headers, initial/update/no-change commits, `.iosproject` linked repo persistence without secrets, and mocked API identity/orgs/create requests with Bearer auth.
- **Pull from GitHub:** `GitHubPullSheet` (Build & Install header → Pull from GitHub…) clones public repositories without a token or clones/pulls public/private accessible repositories with the saved `mcp.github` PAT. Existing checkouts get `git pull --ff-only`; missing destinations get `git clone --branch … --single-branch` into `<parent>/<repo>` (refuses to overwrite unrelated files). Remote stays the clean HTTPS GitHub URL and authentication uses the same temporary GIT_ASKPASS helper. After success Open Project loads the repository in Build & Install. Verified with a public clone + second pull of octocat/Hello-World (clean remote, fast-forward update).',
- **Docs:** Help includes detailed Push to GitHub and Pull from GitHub documentation; README/screenshots/banner updated for 0.57.0 (94).

## 🆕 Version 0.56.0 — Swift Package Manager (SPM) dependencies in project.yml and AI prompts

- **Curated SPM packages + custom entries:** `App/SwiftPackages.swift` adds `SwiftPackageDependency` (`name`, `url`, `fromVersion`, `productName`) with curated presets (swift-markdown/Markdown 0.4.0, Lottie 4.5.0, Kingfisher 7.10.0, Alamofire 5.9.0, KeychainAccess 4.2.2, SQLite.swift/SQLite 0.15.3) and validation requiring HTTPS github.com repository URLs, semantic versions (MAJOR.MINOR.PATCH) and valid Swift product names. Selections persist in SQLite (`project.spmPackages.v1`) and in `.iosproject` drafts/autosave (`ProjectDraft.packages`).
- **project.yml generation:** `ProjectCreator` writes a top-level `packages:` block (`url` + `from`) and the app target `dependencies:` block (`- package: <name>` + `product: <productName>`) before `xcodegen generate`, alongside any widget target dependency. `ProjectAdapter.apply` inserts packages into an existing project.yml (backed up for Revert) and `ProjectFileLoader.materialize` restores them from a draft.
- **Agent-driven SPM:** the coding agent may request packages with validated `===PACKAGE: https://github.com/owner/repo.git | 1.2.3 | ProductName===` declarations. `CodingAgent` parses them from the response, rejects non-HTTPS/non-GitHub URLs, non-semantic versions and invalid product names, logs accepted packages and ignored declarations clearly in live Agent output, and returns them in `AgentGenerationResult.packages`. Create with AI writes them into the new project.yml; Edit with AI appends them to the existing project.yml. Selected/curated packages are included in the system prompt with import product names (plus a swift-markdown `SwiftUI.Text` disambiguation note).
- **UI:** New Project and Edit with AI show a collapsible Swift Packages (SPM) panel (curated checkboxes, custom URL/version/product fields with validation, selected list and Remove, persistence). Existing packages are detected from project.yml when editing. Help → New project documents the feature. CLI: `--package '<https-github-url>|<version>|<product>'` on the create hooks.
- **Tests:** quota tests cover curated presets, valid/invalid `===PACKAGE:===` parsing, merge/dedupe, prompt content, YAML block generation and idempotent insertion into existing/widget project.yml, `.iosproject` draft round-trip and legacy drafts, and SQLite selection persistence. `Tests/new_project.py` verifies `--package` project.yml packages/dependencies, XcodeGen `XCRemoteSwiftPackageReference`/`XCSwiftPackageProductDependency` and Frameworks linkage, and invalid `--package` rejection.
- **Verified compile into an iOS app:** test app `SpmApp` created with `--package 'https://github.com/apple/swift-markdown.git|0.4.0|Markdown'` and `ContentView` importing `Markdown` (`Document(parsing:).format()`) resolved swift-markdown + swift-cmark, compiled the Markdown target and archived successfully for the iOS Simulator (`** ARCHIVE SUCCEEDED **`).

## 🆕 Version 0.55.1 — fix GitHub MCP TLS connection (correct remote endpoint)

- **Issue:** pressing **Test** on GitHub MCP failed with “Could not reach GitHub: A TLS error caused the secure connection to fail.” The built-in preset pointed at `https://githubcopilot.com`, a host whose TLS certificate does not cover that name. GitHub’s actual remote Streamable HTTP MCP server is `https://api.githubcopilot.com/mcp/` (confirmed: it answers HTTP 401 with `www-authenticate: Bearer ... resource_metadata="https://api.githubcopilot.com/.well-known/oauth-protected-resource/mcp/"` when no token is sent).
- **Fix:** built-in GitHub MCP URL is now `https://api.githubcopilot.com/mcp/`; `X-MCP-Readonly: true` and `Authorization: Bearer <token>` are still sent on every request, and `MCPHTTPClient` detects any `githubcopilot.com` host for the read-only header.
- **Upgrade migration:** existing installations that already seeded the GitHub preset with `https://githubcopilot.com` (or `https://api.githubcopilot.com/mcp` without the trailing slash) are migrated automatically on `MCPStore.load()` to `https://api.githubcopilot.com/mcp/`, preserving the enabled toggle, other built-in rows, custom servers and the stored `mcp.github` token.
- **Tests:** added a legacy URL migration check (old URL → new URL, enabled state preserved, existing rows intact); fresh endpoint assertion and mocked MCP endpoint assertion updated. Profile tests, Xcode Debug/Release build, smoke, OCR/version guard 0.55.1 (92) and new-project tests pass.

## 🆕 Version 0.55.0 — built-in GitHub MCP server (Personal Access Token)

- **Built-in GitHub MCP preset (read-only):** added ID `github`, name `GitHub`, endpoint `https://api.githubcopilot.com/mcp/`, `enabled = false` (opt-in) and `builtIn = true` to `MCPStore.defaultServers`. It is seeded once on fresh installs and upgrades using the dedicated SQLite setting marker `ai.mcpServers.seededGitHub.v1`, inserted after Context7/DeepWiki without overwriting existing enabled states, custom servers or tokens, and it cannot be deleted from the MCP tab (matching Context7 and DeepWiki).
- **PAT auth & read-only safety:** GitHub Personal Access Token saved only in the SQLite `tokens` table under account `mcp.github` (`AITokenStore` / `tokens` API; never in project files, `.iosproject` drafts or autosave), sent as `Authorization: Bearer <token>` **and `X-MCP-Readonly: true` on every MCP request** (initialize, notifications, tools/list, tools/call) to `https://api.githubcopilot.com/mcp/`, restricting the server to read/search tools so it cannot mutate repositories, issues or PRs. Saving a token in Settings → MCP turns GitHub on automatically; Clear removes it. Masked label shows only `••••` + last 4 characters. Without a saved token the row shows an orange “GitHub Personal Access Token required” notice and **Test** explains that a PAT is required instead of connecting (also enforced in `MCPDiagnostics.test`).
- **Settings → MCP UI:** GitHub row now has an enable toggle, masked **GitHub Personal Access Token** SecureField (eye reveal), Save/Clear buttons, a direct link to `https://github.com/settings/tokens` to create a token, Test (`initialize` + `tools/list`), and a stored-token masked status line. `@mcp:github` appears automatically in the AI builder **Mention…** menu (via `MCPStore.load()`); `/mcp:github` also works.
- **Two-mode context retrieval (`MCPContextProvider`):** enabled GitHub MCP or explicit `@mcp:github`/`/mcp:github` triggers GitHub context. **Mode A — specific repository** (`owner/repo` or `https://github.com` in the prompt): calls `search_code` scoped to `repo:owner/repo` for implementation details and/or `get_file_contents` (README.md or path from a `github.com/.../blob/...` URL) to inspect repository structure/README. **Mode B — global public Swift/iOS search** (no repo reference): derives concise technical keywords from the app idea excluding filler words, queries public code/repositories with `language:swift` via `search_code` and/or `search_repositories`, and skips cleanly when no meaningful technical query exists. Results are clipped to 4,500 characters inside the shared 9,000-character MCP budget and injected as `### GitHub` under the existing untrusted-reference-documentation prompt section. Without a saved PAT GitHub is skipped with a short log note (`MCP: GitHub skipped — no GitHub Personal Access Token saved.`) without blocking generation; no query/results are skipped quietly. Bare `@mcp:github` never leaks into the search query.
- **Tests (`Tests/quota_tests.swift`):** fresh seeding (`ai.mcpServers.seededGitHub.v1`), upgrade seeding preserving Context7/DeepWiki/custom servers and tokens, `mcp.github` token isolation + fingerprint/masking + settings JSON leak check, `@mcp:github`/`/mcp:github` parsing, request headers `Authorization: Bearer ...` and `X-MCP-Readonly: true` on every request, Mode A `repo:owner/repo` search_code, Mode B global `language:swift` query building, get_file_contents fallback, graceful no-token skip (0 network requests + short log note), no-query skip, Test-required message, and a mocked MCP round trip proving `### GitHub` context injection. Profile test binary includes `App/MCPServers.swift`; all checks pass.
- **Docs:** Help → MCP topic and screenshot caption document GitHub MCP, seeding marker, PAT storage/auth, tools and skip rules; README/screenshots/banner refreshed for 0.55.0 (91).

## 🆕 Version 0.54.0 — keep the Edit with AI prompt after applying; quiet DeepWiki skip

- **Keep prompt after Apply Changes checkbox (Edit with AI → Change step):** tick “Keep prompt after Apply Changes — allow the agent to run again without changing anything” to stop the prompt being cleared after a successful edit. The change request stays in the text box and **Apply Changes** remains enabled, so pressing it again lets the agent run the same request again without editing or changing anything first. When unticked (default) the prompt is cleared after applying and a new/changed request is required. The preference is saved in SQLite (`adapt.keepPromptAfterApply`) and restored on launch; Help topic “Edit with AI — adapt an existing project” documents it.
- **DeepWiki no longer logs a skipped warning during generation:** when the enabled DeepWiki MCP server has no GitHub `owner/repo` or `github.com` URL in the prompt, `MCPContextProvider` now skips it before connecting and prints nothing — the “MCP: DeepWiki needs a GitHub repository as owner/repo (or a github.com URL) in the prompt — skipped.” line is gone from the live Agent output for Create with AI, Edit with AI and Fix with AI. Context7 and other MCP servers are unaffected; DeepWiki still runs when a repository is mentioned.
- **Verified:** Debug/Release build, smoke, OCR, version guard 0.54.0 (90), new-project tests; UI test opened Edit with AI for a project, Change step showed the checkbox, ticking it wrote `adapt.keepPromptAfterApply = 1` to settings.sqlite3. Help screenshots/banner refreshed.

## 🆕 Version 0.53.0 — iCloud Key-Value sync works out of the box (no CloudKit container required)

- **Root cause found with a small real-device probe app (`iCloudProbe`):** the generated iCloud entitlement requested `com.apple.developer.icloud-services = CloudKit` and `com.apple.developer.icloud-container-identifiers = ["iCloud.<bundleID>"]`. Xcode’s automatic signing (`xcodebuild -allowProvisioningUpdates`) creates the App ID and Team provisioning profile with an **empty** `icloud-container-identifiers` array — the command line cannot create a CloudKit container. Result: real-device archive fails with the provisioning-profile mismatch (or the 0.51.2 repair strips the container), and calling `CKContainer(identifier:)` without a provisioned container crashed the probe on device (signal 5, SIGTRAP).
- **Key-Value store works with the Xcode-managed profile:** an entitlements file containing only `com.apple.developer.ubiquity-kvstore-identifier = $(TeamIdentifierPrefix)$(CFBundleIdentifier)` archived successfully with automatic signing on team 8E97UZ2JBF without any Developer portal setup. Inspected profile: `ubiquity-kvstore-identifier = 8E97UZ2JBF.*`, signed app entitlement resolves to `8E97UZ2JBF.io.jphsystems.iCloudProbe`.
- **Real-device proof:** `iCloudProbe` built, exported (Development) and installed on the paired iPhone Duo (`00008160-000C492E3E68000A`). It reported `ubiquityIdentityToken=present`, `NSUbiquitousKeyValueStore.synchronize=true`, wrote `probe.value` / `probe.data`, then after uninstall + reinstall still read the previous `probe.value` and `probe.data=hello` first — iCloud key-value sync persisted across app container removal.
- **Builder fix:** iCloud capability now generates **iCloud Key-Value Sync** by default:
  - Entitlements only request `com.apple.developer.ubiquity-kvstore-identifier` (no CloudKit container/service keys).
  - Generated `CloudSyncService.swift` uses `NSUbiquitousKeyValueStore.default` (save/read string or Data, `synchronize()`, `removeValue`, `isAvailable` via `ubiquityIdentityToken`) and no `CKContainer`/`import CloudKit`.
  - Generated `AppCapabilities.swift` sets `iCloudContainerIdentifier = nil` and `usesICloudKeyValueStore = true`.
  - AI prompts/hints tell agents to use NSUbiquitousKeyValueStore and avoid CKContainer unless a container is explicitly configured; iCloud display/subtitle/help explain the 1 MB / 1024-key Key-Value limits and that CloudKit containers must be created manually in Xcode › Signing & Capabilities or the Developer portal.
- **Fresh generated test app:** `iCloudSyncTest` created via `--create-project … --capability iCloud` (extra signing ON) emitted only the kvstore entitlement, archived with automatic signing (`** ARCHIVE SUCCEEDED **`, no mismatch, no repair), exported and installed on the device with signed entitlement `8E97UZ2JBF.io.jphsystems.iCloudSyncTest`. (Launch was blocked because the device locked; the identical Key-Value probe already verified sync on that device.)
- Profile tests, new-project build/archive tests, smoke, version guard 0.53.0 (89), OCR and Help updates pass.

## 🆕 Version 0.52.0 — choose extra signing (iCloud, Push, App Groups, Sign in with Apple, HealthKit, Associated Domains, Widgets, Live Activities) when creating a project

- **Extra signing choice at project creation:** ticking any capability that needs real-device signing (iCloud, Push Notifications, App Groups, Sign in with Apple, HealthKit, Associated Domains, Widgets, Live Activities) shows an **Extra signing needed** panel with an **Add extra signing** switch (auto-enabled) and a Team picker read from Xcode accounts/profiles. Widgets and Live Activities qualify because they add an embedded signed WidgetKit extension; **In-App Purchase / StoreKit** needs no entitlement (App Store Connect only) and privacy permissions only add Info.plist keys, so neither is extra signing.
- **On:** project.yml records `IOSBA_EXTRA_SIGNING: YES` (and `DEVELOPMENT_TEAM` / `CODE_SIGN_STYLE: Automatic` when a team is selected); entitlements and any widget extension are generated; Build & Install pre-checks **Extra signing — keep iCloud & other entitlements** and pre-fills the team. If the provisioning profile lacks an entitlement, the build stops with “Extra signing needed for <key>” and guidance plus an **Open in Xcode to set up capabilities…** button instead of silently removing the capability.
- **Off:** turning Add extra signing off clears the extra-signing capabilities; project creation skips them (no extra entitlements or extension target) and writes `IOSBA_EXTRA_SIGNING: NO`, so the app builds on a device with standard signing. In the Build wizard the toggle can still be switched off per build to let the 0.51.2 deterministic entitlement repair strip an unsupported key (backed up under SigningBackups/) and finish the archive.
- **Drafts and saved projects:** `extraSigning` and `extraSigningTeam` persist in `.iosproject` drafts/autosave; older drafts infer extra signing from their capabilities; draft materialization carries the choice into project creation and project.yml.
- **Verified:** profile tests cover the extra-signing capability set, draft round-trip and legacy drafts; `Tests/new_project.py` verifies `IOSBA_EXTRA_SIGNING: YES` for extra-signing capability projects and full build/archive; UI verified New Project shows the Extra signing panel with Team picker when iCloud is ticked, project.yml carries `IOSBA_EXTRA_SIGNING: YES`, and Build & Install loads the toggle checked with the Open in Xcode button; a real archive harness confirmed extra signing on keeps `com.apple.developer.icloud-container-identifiers` and stops with “Extra signing needed for …” while extra signing off still repairs and archives. Build, smoke, version guard and OCR pass.

## 🆕 Version 0.51.2 — real-device signing repair for provisioning-profile entitlement mismatches

- **Simulator vs real device:** Simulator archives disable signing (`CODE_SIGNING_ALLOWED=NO`), so they can succeed while a real-device archive fails with `Provisioning profile "…" doesn't match the entitlements file's value for the <key> entitlement`. The reported Journal log showed the Xcode-managed profile had an empty `com.apple.developer.icloud-container-identifiers` array while `Journal.entitlements` requested `iCloud.io.jphsystems.Journal`; Fix with AI could only edit Swift files (it made the code local-only) and could never remove the stale entitlement key.
- **Deterministic signing repair inside the build pipeline:** when archive fails with that mismatch, `BuildEntitlementRepair` extracts the conflicting entitlement key from the xcodebuild error, removes it from the project's source `.entitlements` files only (skipping `build`, `DerivedData`, `.build`, hidden folders and archives), backs up each original under `<build output>/SigningBackups/`, syncs the project database, clears the partial archive and retries the archive automatically — up to 8 distinct keys, logging every step as “Signing repair: …”.
- **Verified end-to-end on a copy of Journal** (`Journal.xcodeproj`, `io.jphsystems.Journal`, team 8E97UZ2JBF, real-device Release archive): first archive failed with the exact iCloud container mismatch; the pipeline removed `com.apple.developer.icloud-container-identifiers` from `Journal/Journal.entitlements`, backed it up, retried, and `** ARCHIVE SUCCEEDED **` plus `** EXPORT SUCCEEDED **` (IPA exported). Profile harness also verified regex matching, source-only edits, backup creation, preserving unrelated entitlements, skipping build folders and idempotence.
- Help (Capabilities & Services, Errors & recovery, Fix with AI), README, About/Help screenshots and banner refreshed for 0.51.2 (87); build, smoke, version guard and OCR pass. If the capability is needed at runtime, enable it for the App ID in Xcode/developer portal and restore the backed-up entitlements file.

## 🆕 Version 0.51.1 — Fix with AI for every build failure (including non-Swift and unparsed failures)

- **Fix with AI now appears for any failed build**, not only when Swift compiler `file:line: error:` diagnostics are parsed. If xcodebuild fails without parsed Swift diagnostics — linker errors, asset catalog problems, signing/destination failures, or simulator/device install failures such as “the app is still open / in use” — the Build Log shows Fix with AI with a **Log** badge instead of hiding it.
- **Build failure excerpt for the agent:** `BuildCompilerError.failureExcerpt` collects error/failure/unable/could-not lines plus the final log tail (bounded to 100 lines / 6000 characters). Fix with AI sends that excerpt together with the project’s Swift sources using a dedicated repair prompt branch; Agent output shows “Build failure excerpt sent to the agent…” and the memory entry records the failure.
- **Swift compiler path unchanged:** parsed Swift diagnostics still show Fix with AI with the error-count badge and send the exact diagnostics; Build failure status now explains when no Swift diagnostics were parsed and that Fix with AI will inspect the build log.
- Help (Errors & recovery and Fix with AI topics), README, About/Help screenshots and banner refreshed for 0.51.1 (86).
- **Verified:** profile tests cover Swift diagnostic parsing, non-Swift failure (no fake Swift errors), bounded asset-catalog excerpt, empty log and install/failure excerpt; UI verified with a real linker failure (undefined symbol) — Build Log showed the orange “Fix with AI Log” button, status “Build failed — no Swift compiler diagnostics were parsed. Use Fix with AI to inspect the build log and repair it.”, and clicking it opened the AI provider configuration alert. Build, smoke, version guard and OCR pass.

## 🆕 Version 0.51.0 — change the app icon directly from Edit with AI

- **Change App Icon… button on the Edit with AI Project step:** as soon as an existing project is loaded, a new Change App Icon… button appears next to Open Project… and jumps straight to the App icon step — no change prompt needed. From there you can generate an AI replacement, upload your own image (converted to the iOS 26+ spec), reuse a Saved icon, then press Apply Changes to write Light, Dark and Tinted variants.
- **Clickable step bar in Edit with AI:** the Project / Change / Icon / Apply steps are now buttons in edit mode (disabled until a project is loaded), so you can jump directly to Icon (or any step) at any time. Accessibility containment keeps each step reachable.
- Footer/status hints and the App icon step copy now point to Change App Icon… / the Icon step; Help Edit with AI topic updated. The Edit with AI preview panel shows the current icon until a replacement preview exists.
- **Verified in the app UI:** loaded a test project through Edit with AI → Project shows Change App Icon… → clicking it lands on step 3 Icon with Upload Icon Image…, generator toggle, current icon preview and Apply Changes flow; step chips are AXButtons (1 Project, 2 Change, 3 Icon, 4 Apply).
- Help, README, About/Help screenshots and banner refreshed for 0.51.0 (85); build, smoke, version guard and privacy OCR pass.

## 🆕 Version 0.50.0 — upload your own app icon image (converted to the iOS 26+ icon spec)

- **Upload Icon Image…** is now available next to the standard icon and the AI-generated icon in New Project → App and in Edit with AI → App icon. Choose a PNG, JPEG, HEIC, WebP or TIFF image; square artwork works best.
- **Converted to Apple iOS 26+ icon specs automatically:** any input image is resized and center-cropped to 1024×1024, rendered in sRGB as an **opaque PNG** (alpha removed, transparent pixels flattened to white) and never runs the Pollinations wordmark cleanup. The result is validated as a usable Light app icon (1024×1024, no alpha) and accepted automatically; preview shows it on dark and light squircle tiles.
- **Light, Dark and Tinted appearances:** when the icon is written (New Project create or Edit with AI Apply Changes), `AppIconGenerator.writeIconSet` produces `AppIcon-1024.png` (Light, opaque), `AppIcon-1024-dark.png` (derived subdued artwork on transparent background where the background can be cleanly keyed) and `AppIcon-1024-tinted.png` (derived grayscale luminance mask) plus `Contents.json` declaring all three iOS 26 luminosity appearances. Existing project icon replacement uses the same path and backs up old icon files.
- **Icon library + replace flow:** uploaded icons are saved in Saved icons as “Uploaded image: <filename>” and can be reused; use **Upload another image…** to replace the uploaded icon, or **Use standard icon** / **Keep current icon** to return to the bundled default. Upload state persists in `.iosproject` drafts and autosave via `iconSource` (generator/upload); the preview panel swaps Regenerate for Upload another… for uploaded icons, and empty/unreadable images fail cleanly without changing the current icon.
- **Tests/UI:** profile tests cover `normalizeUploadedIcon`, non-square center-crop, opaque 1024×1024 output, derived Dark/Tinted appearances, `writeIconSet` + `Contents.json`, invalid uploads and draft round-trip; UI verified with a real 600×300 upload in an isolated database; Help, README, About/Help screenshots and banner refreshed for 0.50.0 (84).

## 🆕 Version 0.49.0 — iPhone Duo & Adaptive Layout is now a protected built-in skill

- **iPhone Duo & Adaptive Layout (`/iphone-duo-adaptive-layout`) is now protected** alongside iPad Layout: it can never be deleted. The Skills tab shows **Built-in · Protected** with a lock instead of the trash button, `SkillsStore.delete` rejects deletion with a clear message, and saving it always keeps `builtIn = true`.
- **Always restored:** protected built-ins are ensured on every load/seed regardless of the one-time seeding marker. Fresh installs seed it enabled; existing installations restore it if missing; if its row disappears from SQLite it is recreated with its default enabled instructions. It can still be edited or disabled.
- Non-protected built-ins (Accessibility & VoiceOver, SwiftData Persistence, DeepSeek pack) remain deletable; Reinstall Built-ins restores any deleted built-ins without overwriting edits.
- UI text, Help topic, README and profile tests updated (protected delete rejection, automatic restore, upgrade/fresh-install counts); About/Help/banner refreshed for 0.49.0 (83).

## 🆕 Version 0.48.0 — DeepSeek pack skills (DeepSeek models only), deletable built-ins and Reinstall Built-ins button

- **Checked aicodeking/deepseek-stack for app compatibility** (its agent workflows assume terminal/tests/git/PRs/subagents/multi-turn interaction, which the single-response SwiftUI coding agent cannot run). Four skills were selected and adapted for this app's SwiftUI file-block workflow:
  - **`/ds-mode` — DeepSeek Mode** (enabled): restate the goal and plan inside `<plan>`, work in small verified SwiftUI steps, use only supplied context, keep context lean, no unsupported build/test claims, no TODO/dead buttons.
  - **`/ds-principles` — DeepSeek Engineering Principles** (enabled): subtract before adding, data shape first, model the domain, one owner per state, guards at boundaries, root causes, evidence available in Fix with AI, comments explain why and Swift-native types (enums/structs/Codable/@Observable, no force unwraps).
  - **`/ds-design` — DeepSeek Design Direction** (enabled): direction note, tokens, all states, accessibility floor, banned defaults and adaptive self-check, adapted to SwiftUI/SF Symbols/Dynamic Type/light+dark with no external assets or screenshot claims.
  - **`/ds-unslop` — DeepSeek Unslop** (disabled opt-in): strips AI writing tells from code comments, in-app copy, accessibility labels and plan text.
- **DeepSeek models only:** all four carry a “DeepSeek only” badge and are injected only when the selected provider is DeepSeek or the selected model ID contains `deepseek` (including OpenRouter/custom endpoints). For other providers/models they are skipped — even when explicitly invoked — and Agent output logs the skipped skills. The New Project active-skills row and per-prompt model picker follow the same gate.
- **Standard, deletable, fresh-install restore:** seeded as ordinary built-in skills with their own one-time marker `skills.seededDeepSeekStack.v1` (existing installations receive them on the next load; fresh first runs seed them again after deletion; deletions persist within the same install). Edited rows are never overwritten.
- **New “Reinstall Built-ins” button** in Settings → Skills restores any deleted built-in skills (core and DeepSeek packs) to defaults without touching existing edited, enabled or disabled rows, and reports how many were restored (or that all are installed).
- **Excluded from deepseek-stack (25):** workflow/terminal/CI skills that cannot work in this app's agent — `ds-plan-loop`, `ds-verify-loop`, `ds-unstick`, `ds-context-reset`, `ds-ledger`, `ds-review-loop`, `ds-jury`, `ds-best-of-n`, `ds-swarm`, `ds-sharpen`, `ds-blueprint`, `ds-tdd`, `ds-blast-radius`, `ds-design-audit`, `ds-explain`, `ds-catchup`, `ds-lessons`, `ds-pr`, `ds-watch-pr`, `ds-ship`, `ds-ready`, `ds-adopt`, `ds-revive`, `ds-pr-comments`, `ds-help` (they need shell/file edits, test runs, PR/git tooling, multiple models/subagents, interactive user approval, UI rendering/screenshots or read-only report turns; `ds-help` indexes that excluded pack).
- **Tests/UI:** profile tests cover seeding counts (4 core + 4 DeepSeek = 8), DeepSeek content/adaptation, DeepSeek-only gating (provider, gateway model ID, explicit invocation), deletable semantics, fresh-run restore, Reinstall Built-ins count/idempotence and preserving edited skills; Help/README/Skills screenshot updated for 0.48.0 (82).

## 🆕 Version 0.47.0 — built-in iPad Layout skill that can never be deleted

- **New protected built-in skill: iPad Layout (`/ipad-layout`)** — seeded enabled with the full guidelines for adaptive iPad layout and size classes, Split View / Slide Over / Stage Manager windows, dynamic safe areas, pointer/trackpad hover and focus feedback, hardware keyboard shortcuts and a verification checklist. Enabled by default so Create with AI, Edit with AI and Fix with AI include it automatically; it can also be invoked per run with `/ipad-layout`.
- **Can never be deleted:** the Skills tab shows a **Built-in · Protected** badge and a lock instead of the trash button, and `SkillsStore.delete` rejects deletion with a clear message. Saving the skill always keeps `builtIn = true`.
- **Always back on fresh install and after upgrades:** protected built-ins are ensured on every load/seed regardless of the one-time `skills.seededBuiltIns.v1` marker. A new install on a new Mac seeds it, an existing installation receives it on next load even with the marker already set, and if its SQLite row ever disappears it is recreated with its default enabled instructions — without touching edited rows or other skills. Non-protected built-ins keep their previous edit/disable/delete behaviour.
- **UI, Help, README and tests:** Skills settings text, badge/lock help, Help topic and README updated; profile tests cover seeding, content, delete rejection, forced built-in flag, automatic restore, existing-install marker upgrade and fresh-install counts; Skills screenshot refreshed for 0.47.0 (81).

## 🆕 Version 0.46.0 — Reference Image Upload (Vision-to-SwiftUI) working together with reference-app inspection

- **Attach a screenshot, mockup or wireframe in New Project → AI**: press **Attach Reference Image…**, drag & drop an image onto the Reference image box, or press **⌘V** while it is focused. Supports PNG, JPEG, HEIC and WebP; images are EXIF-oriented, resized to max **1568 px** longest edge, flattened opaque and encoded PNG (JPEG if the PNG would exceed 3 MB). A compact thumbnail with dimensions/format/name (never base64) appears with **Change Image…** and **Remove** buttons.
- **Vision-to-SwiftUI:** leave the prompt empty to use the built-in “Recreate the attached reference screenshot…” instruction, or write e.g. “Build an app like the attached image”. The agent receives detailed visual-extraction instructions (screen inventory, layout hierarchy/spacing, adaptive iPhone/iPhone Duo/iPad layouts, color palette, typography, SF Symbols, interactive controls, realistic data) and asks for an original working SwiftUI app matching the reference's layout, palette, components and navigation rather than a static mockup.
- **Real multimodal provider payloads:** OpenAI-compatible endpoints get `text` + `image_url` data-URI content parts; Anthropic gets `image` base64 source blocks; Google Gemini gets `inlineData` parts. Text-only turns stay plain strings. A vision-model warning flags models/agents that look text-only (GPT-4o/4.1/5, Claude, Gemini and vision-tagged models are recognized; External Agents and Codex CLI receive text only) — Agent output logs only dimensions/format/name/size, never base64.
- **Works with Leanrea / reference-app inspection:** the existing **Inspect Reference App (.app / .ipa)…** binary analysis stays in the system prompt while the screenshot is attached to the same request, so the agent combines the reverse-engineered feature inventory with the screenshot's visual design; both are listed on Review.
- **Drafts & CLI:** the normalized image is persisted in `.iosproject` and `Autosave.iosproject` (base64 data fields), restored by Load/reopen, cleared by Clean Project…, and supported by `--agent-create … --reference-image <path>` plus `--reference-image-info <path>`.
- **Tests:** profile tests verify normalization/resizing, data URI/summary without base64, draft encode/decode, OpenAI/Anthropic/Gemini multimodal payload shapes, text-only compatibility and vision detection; `Tests/new_project.py` verifies CLI normalization (1024×1024 and 2048×1024 → 1568×784) and `--reference-image` validation; an end-to-end local mock provider confirmed the uploaded screenshot arrives as multimodal content and a SwiftUI project is generated. Help, README and About/Help screenshots updated for 0.46.0 (80).

<img src="docs/screenshots/reference-image.png" alt="New Project AI step with a reference screenshot thumbnail, dimensions and format summary, Change Image and Remove buttons, and the Inspect Reference App button for analysing another app binary alongside the screenshot" width="860">

## 🆕 Version 0.45.0 — iOS 26 app icons with Light, Dark and Tinted (color) appearances

- Every app icon written by iOS Build Assistant now follows the iOS 26+ rules with **three appearances** in `AppIcon.appiconset`:
  - **Light** — `AppIcon-1024.png`, the opaque 1024×1024 full-bleed App Store icon.
  - **Dark** — `AppIcon-1024-dark.png`, foreground artwork on a **transparent background** with a subdued palette so the system's dark glass backdrop shows through.
  - **Tinted / color** — `AppIcon-1024-tinted.png`, a high-contrast **grayscale luminance mask** that the system colors with the user's tint.
- `AppIcon.appiconset/Contents.json` now matches Xcode 27.2's Single Size App Icon template: the default entry plus `luminosity: dark` and `luminosity: tinted` entries and filenames. `xcrun assetutil` confirms the compiled `Assets.car` contains `UIAppearanceDark` and `ISAppearanceTintable` AppIcon renditions.
- Applies to **all** icon paths: the free generated icon, a supplied 1024 PNG, the bundled **standard icon** (`DefaultAppIcon.png` — its blue device artwork is cleanly keyed out for Dark/Tinted), repaired projects, replaced icons in Edit with AI and materialized drafts. Existing projects with only a Light icon get missing Dark/Tinted variants and updated `Contents.json` when repaired/loaded; valid custom variants are preserved and Edit with AI backs up every changed icon file.
- Help → App icon/AI generation and New Project preview/review text updated; About/Help/banner refreshed for 0.45.0 (79).
- **Tests:** profile tests cover appearance-set derivation, PNG validity, distinct variants and Contents.json; `Tests/new_project.py` checks standard/generated/repaired icon sets, transparent Dark/Tinted alpha, incremental appearance repair and compiled `Assets.car` renditions; smoke, version guard 0.45.0 (79) and OCR pass.

## 🆕 Version 0.44.3 — add Apple capabilities when editing an existing app or project

- **Edit with AI now shows Capabilities & Services** on both the Project and Change steps, just like New Project. Existing capabilities are detected from the entitlements plist, `project.yml`, `Capabilities/AppCapabilities.swift` and declared privacy permissions, and shown ticked.
- Tick additional capabilities while editing and press **Apply Changes** (with an AI prompt, or with no prompt for a settings-only update): the existing project gets merged entitlements, `CODE_SIGN_ENTITLEMENTS` and Info.plist keys in `project.yml`, a new WidgetKit app-extension target when Widgets/Live Activities are added (embedded into the app, with Shared Live Activity attributes and Dynamic Island widget), missing `Capabilities/` Swift integration helpers and refreshed Xcode project. Existing helper files edited by you are preserved, existing capabilities are never removed, overwrites are backed up, and everything rolls back if applying fails.
- Capabilities ticked in Edit with AI are saved in the project's `.iosproject` draft and the `settings.sqlite3` project database; the capabilities are also passed to the Edit with AI coding agent prompt so it wires them into the app UI.
- Help → Capabilities & Services, README and About/Help screenshots updated for 0.44.3 (78). Optional automation hooks: `--list-project-capabilities <project>` and `--add-capabilities <project> <capability...>`.
- **Tests:** property/settings detection tests, `Tests/new_project.py` existing-project capability add/detect/preserve test (including incremental adds and a full archive with widget extension), smoke, version guard 0.44.3 (78) and private-screen OCR pass.

<img src="docs/screenshots/edit-capabilities.png" alt="Edit with AI Project step showing the Capabilities &amp; Services panel expanded with entitlement, WidgetKit/Live Activities and privacy toggles, and a hint that existing capabilities are detected and can be added when applying changes" width="860">

## 🆕 Version 0.44.2 — Capabilities & Services visible immediately on the New Project App step

- The **Capabilities & Services** panel now appears expanded by default on the first **App** step of New Project (directly under the App panel) instead of being hidden on the Target step — open New Project and the entitlement, WidgetKit/Live Activities and privacy checkboxes are immediately visible. It remains collapsed/expanded by your disclosure toggle and is saved in SQLite as before.
- Help and README screenshots updated to show the panel on the App step; version images refreshed for 0.44.2 (77).

## 🆕 Version 0.44.1 — capability integration code in generated projects

- Generated projects with selected capabilities now include a real `Capabilities/` Swift folder inside the app target: `AppCapabilities.swift` (the `AppCapability` enum and `AppCapabilityConfiguration.enabled`, bundle ID, App Group identifier, iCloud container identifier and associated domain) plus one compiling integration helper for every selected capability (`CloudSyncService.swift`, `PushNotificationService.swift`, `SharedGroupStore.swift`, `AppleSignInService.swift`, `HealthKitService.swift`, `UniversalLinkService.swift`, `StoreKitService.swift`, `WidgetRefreshService.swift`, `LiveActivityController.swift`, `CameraAccessService.swift`, `PhotoLibraryAccessService.swift`, `LocationAccessService.swift`, `NotificationPermissionService.swift`, `FaceIDAccessService.swift`). The selected capabilities are therefore visible in Xcode and in the generated Swift code, not only in entitlements/project.yml and the AI prompt; `Tests/new_project.py` builds and archives a project with all 14 capabilities, so all generated helpers compile against the latest iOS 27.2 SDK. The coding agent is told to reuse or extend these files.
- The enabled capabilities are automatically appended to the Create with AI, Edit with AI and Fix with AI prompt with a clear sentence (“This app must integrate the following Apple capabilities and services, which are already configured for the project: …”) plus per-service guidance, and the coding agent is told to reuse or extend these files. Help → Capabilities & Services and README document the generated `Capabilities/` folder; version images refreshed for 0.44.1 (76).
- **Tests:** all profile/settings, smoke, new_project (including generated capability code assertions and full archive), version guard 0.44.1 (76) and privacy OCR pass.
- Apple Silicon (arm64), 0.44.1 build 76.

## 🆕 Version 0.44.0 — Apple Capabilities & Services: entitlements, WidgetKit extensions and privacy toggles

- **Capabilities & Services panel (issue 13):** New Project’s **Target** step now has a collapsible **Capabilities & Services** section with checkboxes for iCloud (CloudKit + key-value), Push Notifications, App Groups, Sign in with Apple, HealthKit, Associated Domains, In-App Purchase / StoreKit, WidgetKit Home & Lock Screen Widgets and Live Activities, plus privacy permissions for Camera, Photo Library, Location, Notifications and Face ID. Device-signed capabilities show a note that they need a matching Apple Developer Team ID when signing for a real device.
- **Project generation (aligned with Xcode 27.2 / iOS 27.2 SDK templates and Xcode capability definitions):** selected entitlement capabilities write `<AppName>/<AppName>.entitlements` and wire `CODE_SIGN_ENTITLEMENTS` in `project.yml` (iCloud services/containers and key-value identifier, both `aps-environment` and `com.apple.developer.aps-environment`, App Group `group.<bundleID>`, Sign in with Apple, HealthKit, Associated Domains placeholder). HealthKit adds `NSHealthShareUsageDescription` and `NSHealthUpdateUsageDescription`; privacy toggles add their Info.plist usage keys; Live Activities adds `NSSupportsLiveActivities = YES`. StoreKit / In-App Purchase correctly needs **no entitlement** in the latest SDK (`com.apple.developer.in-app-payments` is Apple Pay, not StoreKit). Widgets and Live Activities generate a `<AppName>Widget` `app-extension` target (bundle ID `<bundleID>.widget`, `NSExtensionPointIdentifier: com.apple.widgetkit-extension`, embedded into the app) using the latest WidgetKit templates: `Assets.xcassets` with `AccentColor` and `WidgetBackground` color sets, `ASSETCATALOG_COMPILER_WIDGET_BACKGROUND_COLOR_NAME: WidgetBackground`, a starter `TimelineProvider` / `WidgetBundle` with `containerBackground(.fill.tertiary, for: .widget)`, and when Live Activities is selected a shared `Shared/<AppName>LiveActivityAttributes.swift` (`ActivityAttributes`) plus an ActivityKit `ActivityConfiguration` / Dynamic Island widget wired into the WidgetBundle. The extension shares the App Group entitlement when enabled.
- **Fix with AI live console & build console:** when Fix with AI starts in the Build window, the dark Live agent output console expands to fill the remaining window height (instead of a short 190 pt panel) and the build log collapses to a compact 66 pt preview labelled “Build log — compact while Fix with AI is shown”, so live agent progress gets the space and less build text is visible. The normal Build Log console also now stretches to fill all remaining window width and height instead of sizing to its intrinsic content height. After the fix finishes the AI fix output stays prominent until you start another build or leave the log.
- **Drafts, DB, AI & CLI:** capability selections are saved immediately in the SQLite settings database under `project.capabilities.selected.v1` (owner-only `settings.sqlite3`), restored when New Project opens, and reset by Clean Project; they also persist in `.iosproject` drafts and the continuous SQLite autosave, are restored by `--materialize-draft`, and are added to the coding-agent prompt/system prompt with native-framework instructions (CloudKit, AuthenticationServices, HealthKit, StoreKit, WidgetKit/WidgetCenter, ActivityKit, etc.). Everything is selectable from the New Project UI — no terminal commands are needed. New CLI `--list-capabilities` prints the catalog; `--create-project`, `--create-project-icon` and `--agent-create` accept repeatable `--capability <id>` flags for automation.
- **Tests:** profile/settings tests cover capability metadata, entitlement dictionaries and plist XML, privacy/Info.plist mappings, WidgetKit target metadata, prompt sections and SQLite capability persistence (`project.capabilities.selected.v1`); `Tests/new_project.py` creates a project with all capabilities, verifies entitlements, `project.yml`, widget assets/starter/Live Activity Dynamic Island files, simulates an archive that embeds `CapAppWidget.appex` with the WidgetKit extension point and Live Activities/Health/Camera/Face ID Info.plist keys, checks invalid capability rejection, and materializes a saved draft with capabilities. Smoke, new_project, version guard 0.44.0 (75) and privacy OCR pass.
- Apple Silicon (arm64), 0.44.0 build 75.

<img src="docs/screenshots/capabilities.png" alt="new project App step with the Capabilities &amp; Services panel expanded, showing iCloud, Push Notifications, App Groups, Sign in with Apple, HealthKit, Associated Domains, In-App Purchase / StoreKit, Widgets, Live Activities and Camera, Photo Library, Location, Notifications and Face ID privacy toggles" width="860">

## 🆕 Version 0.43.3 — standard app icon always previewed (never blank when no icon is generated)

- **Why nothing showed as icon:** the New Project “Project preview” only rendered the App icon preview panel while the AI icon generator toggle was on. With the generator off (or no custom icon preview), the preview area showed no icon at all even though the bundled fallback icon was written on creation. The preview now always includes an **App icon preview**: when no custom icon is generated it shows the bundled standard icon on dark and light tiles with a “Standard” badge and explains that this 1024×1024 opaque image (your `icon-master-1024.png`) is written as `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` and `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` is set.
- **Fallback already in place and verified:** the bundled resource `App/Resources/DefaultAppIcon.png` is byte-identical to `/Users/jphermans/Downloads/png/icon-master-1024.png` and `Tools/icon-master-1024.png` (SHA-256 592037863a0e2a6d6eb41421ca636d335214586db429e41d804228dfa3240c4c). A fresh headless project and the ZakenKaart project both contain `AppIcon-1024.png` with that exact hash and `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`; the archived ZakenKaart.app contains `AppIcon60x60@2x.png` and `Assets.car` with the artwork. If the Simulator still shows a blank icon, delete the app from the Simulator and rebuild/reinstall to refresh SpringBoard's icon cache.
- **Tests:** all profile/settings/Codex/External Agents tests, smoke, new_project (default icon written into AppIcon.appiconset), version guard 0.43.3 (74) and privacy OCR pass.
- Apple Silicon (arm64), 0.43.3 build 74.

## 🆕 Version 0.43.2 — Create with AI works when the saved draft folder already exists

- **Fixed disabled “Create with AI” (folder already exists):** saving a New Project draft into the destination (for example `/Users/you/Developer/ZakenKaart/ZakenKaart.iosproject`) created a folder with that app name; `NewProjectRequest.validationError()` then refused creation with “A folder named ZakenKaart already exists there”, disabling Create with AI/Create Project. Validation now allows an existing folder that is empty or contains only `.iosproject` draft files — the draft is preserved and the app files/XcodeGen project are written alongside it. Folders containing any other files are still refused with a clearer message (“…and contains other files. Choose another name or location.”).
- **Tests:** headless `--create-project` regression creates a project inside a folder that already contains its `.iosproject` draft, verifies the Xcode project is generated and the draft is preserved; duplicate non-draft folders still fail. Smoke, new_project, version guard 0.43.2 (73), privacy OCR pass.
- Apple Silicon (arm64), 0.43.2 build 73.

## 🆕 Version 0.43.1 — Codex responses stream parser fixed (a0lite-compatible request shape)

- **Fixed “Codex OAuth returned no text response” when using a Codex model:** the Codex Responses stream parser depended on blank separator lines that URLSession's `AsyncBytes.lines` can drop, merging every `event:`/`data:` line into one unparseable JSON block. It now flushes each data event on the next `event:` line and on blank lines, extracts `response.output_text.delta` / `.done` / `response.completed` output text and surfaces `response.failed`/error messages. Live verified with the signed-in ChatGPT account and model `gpt-6.3-astra` — returns `OK` end-to-end through `CodexOAuth.complete`.
- **Request shape now matches a0lite's Codex provider:** non-system messages use Responses content-part arrays (`input_text` / `output_text`), the system prompt is inserted as a `developer` input item instead of an `instructions` field (GPT-6.2+ appends instructions after the cacheable input), plus a0lite-style leading-whitespace trimming of the first delta, `store:false`, `stream:true`, reasoning summary auto, encrypted reasoning include, prompt cache key and client_metadata.
- **Tests:** new regression tests for the a0lite-shaped request body (no instructions, developer system item, content parts), SSE delta parsing, completed output parsing and failed-response error parsing; all profile/settings/external-agent/Codex OAuth tests pass. Smoke, new_project, version guard 0.43.1 (72), privacy OCR pass.
- Apple Silicon (arm64), 0.43.1 build 72.

## 🆕 Version 0.43.0 — connect remote agents on a server or VPS

- **Remote server / VPS built-in preset:** External Agents now seeds a fourth opt-in (disabled) preset **Remote Agent (Server / VPS)** — transport `http_endpoint`, URL `https://your-server.example/v1/chat/completions`, built-in, disabled — via its own one-time flag `externalAgents.seededRemoteBuiltIn.v1` so existing installations receive it without disturbing the original three presets or re-seeding deleted ones.
- **Remote URL normalization:** HTTP/SSE agents accept a base server URL (`https://host` or `https://host:port`), a `/v1` base, or a full `/v1/chat/completions` URL; `ExternalAgentStore.normalizedHTTPEndpoint` fills in `/v1/chat/completions` when needed and is used by validation, Test Connection, the runner and Live agent output. This makes pointing at an Agent Zero/Hermes/custom OpenAI-compatible agent running on a VPS or server one field.
- **Remote auth/headers:** optional bearer/API token continues to live only in the SQLite `tokens` table under `agent.<id>` and is sent as `Authorization: Bearer <token>`; additional headers (e.g. `X-API-Key: …`) go one per line as `Name: Value` in the arguments field. The UI masks tokens to the last 4 characters; no files are written outside `settings.sqlite3`.
- **UI/Help guidance:** External Agents tab labels the HTTP transport as “HTTP / SSE agent (local server or remote VPS)”, shows remote URL placeholders and explains base-URL normalization, custom headers, tokens, and using an SSH local port forward (`ssh -L 50001:127.0.0.1:50001 user@vps`) for an agent that only listens on the VPS loopback. The Help topic “External Agents (bring another agent)” now includes a remote server/VPS connection section with step-by-step instructions and troubleshooting (HTTPS, 401/403 token, Test Connection, SSH tunnel).
- **Tests:** seeding of the remote preset + one-time flags (4 built-ins disabled), normalization of base / `/v1` / full URL, and all previous external agent CRUD/token/CLI/ACP/cancellation tests pass; smoke, new_project, version guard 0.43.0 (71) and privacy OCR pass.
- Apple Silicon (arm64), 0.43.0 build 71.

## 🆕 Version 0.42.0 — External Agents: local CLI / ACP agents and local/remote HTTP agents

- **New External Agents settings tab** (`App/ExternalAgentsSettingsView.swift`): create, edit, duplicate, toggle, test (Test Connection) and delete connection profiles stored directly in a dedicated `external_agents` table in `settings.sqlite3` (id, name, transport, executable_or_url, arguments_json, model_override, working_dir_mode, enabled, built_in, updated_at). Three opt-in disabled built-in presets are seeded once via settings flag `externalAgents.seededBuiltIns.v1`: Claude Code (CLI) (`claude -p --output-format text`), Agent Client Protocol (ACP) (`opencode acp`), and Agent Zero / Hermes (Local HTTP) (`http://127.0.0.1:50001/v1/chat/completions`). Optional tokens/API keys live only in the existing `tokens` table under account `agent.<id>`; the UI masks them to the last 4 characters and never stores them in the profile row, drafts, autosave, project files or logs. No JSON/plist/auth files are created in Application Support.
- **Runner (`App/ExternalAgentRunner.swift`)**:
  - `cli_subprocess`: Foundation.Process with saved executable/arguments, optional token injected via environment variable `IOSBA_AGENT_TOKEN` (model via `IOSBA_AGENT_MODEL`, plus `--model` when no model flag exists), combined prompt (system contract, SkillsStore instructions, AppPermissions requirements, ===FILE=== output format and user request) on stdin, streamed output to Live agent output, clean termination + SIGKILL fallback on cancellation (Stop).
  - `acp_stdio`: lightweight JSON-RPC 2.0 over stdin/stdout (`initialize`, `session/new`, `session/prompt`), streamed `session/update` chunks/tool calls to Live agent output, auto-declines unsupported server requests, cancellation terminates the process.
  - `http_endpoint`: OpenAI-compatible POST `/chat/completions` with `stream: true`, optional `Authorization: Bearer <token>`, custom `Name: Value` headers from arguments, SSE delta parsing/streaming (non-stream JSON also accepted), 401/403 token guidance.
  - Test Connection for each transport (executable + `--version`, ACP initialize, tiny non-streaming HTTP completion).
- **Per-prompt selection, no failover:** enabled external agents are included in the “Provider & model for this prompt” picker (`PromptAgentChoice` / `PromptAgentCatalog` in `App/AIProfiles.swift`) across Create with AI, Edit with AI and Fix with AI. Selecting an external agent uses exactly that agent and model override; no automatic routing/failover/tier switch. Live logs show the selected agent, transport, endpoint and model.
- **Unified validation + SQLite sync:** external agent responses go through the same `===FILE: path===` parsing, path/Swift validation and `swiftc -parse` check with one correction turn on failures; files are written, XcodeGen regenerates the project, and project files sync to `projects`/`project_files` in `settings.sqlite3` (new project saveProject, Edit with AI syncProject, Fix with AI syncProject).
- **Drafts/autosave:** `.iosproject` drafts and `DraftAutosaveStore` (`project.autosave.v1`) store only non-secret `ExternalAgentSnapshot` metadata (id, name, transport, executable/URL, arguments, model override, working dir) for the selected agent — never `agent.<id>` tokens.
- **CLI + tests:** `--print-agents` lists saved external agents from SQLite (id, enabled/disabled, built-in/custom, transport, endpoint/command, masked token status, model). Unit tests cover external_agents CRUD/seeding, `agent.<id>` token isolation/masking, no extra Application Support files, prompt choice inclusion, mock CLI execution (stdin/system contract/token env/model arg), mock ACP initialize/session/new/session/prompt + Test Connection, and task cancellation (CancellationError).
- **Help:** new “External Agents (bring another agent)” topic explains step by step how to connect CLI/ACP/HTTP agents, where tokens live, how to enable and pick an agent per prompt, how validation/SQLite sync works, and troubleshooting.
- Apple Silicon (arm64), 0.42.0 build 70.

## 🆕 Version 0.41.2 — Codex model list fixed (real OpenAI Codex models, client_version required)

- **Fixed “Could not load Codex models (400): Field required client_version”:** the Codex `/backend-api/codex/models` request now always sends `client_version` — the installed codex CLI version (0.171.0 here) with a 1.0.0 fallback matching a0lite — like Agent Zero's fetch_model_catalog. Live verify with the signed-in ChatGPT account returned 13 real OpenAI Codex subscription models: codex-auto-review, gpt-5.6-luna/sol/terra, gpt-6-astra/luna/sol, gpt-6.1-sol/terra, gpt-6.2-astra/sol, gpt-6.3-astra, gpt-reserve — no third-party models.
- **Codex models cached:** `ModelCatalog.fetchModels` now stores the Codex list in SQLite `cache.modelCatalog.v1` keyed `.codex|codex-cli://local` so the picker opens from cache; loadModels only lists them when the provider is Codex CLI (local).
- **No stale other-provider models:** the Codex / ChatGPT card no longer reuses the shared model list while another provider (e.g. DeepSeek/OpenRouter/NVIDIA) is selected. When signed in but provider != Codex, the card shows “Use Codex CLI (local) as provider”; after switching, only the OpenAI Codex models are shown.
- **Automatic default:** when the model is empty, Codex picks the newest offered gpt model from the live/cached Codex catalog (skips auto-review/reserve); picker shows “Automatic (newest available)”. Explicit model choice still wins and is saved.
- **Tests:** models client_version always present, Codex models parser (slugs/ids alphabetical), automatic model selection; all previous tests pass. Smoke, new_project, version guard 0.41.2 (69), privacy OCR pass.
- Apple Silicon (arm64), 0.41.2 build 69. Help/README updated.

## 🆕 Version 0.41.1 — permission selections are saved with the project; Codex model picker in the ChatGPT card

- **Permissions persist with the project:** ticking permissions in Edit with AI now writes the selection immediately (debounced 300 ms) into the project's `.iosproject` draft `selectedPermissions`, updates `adaptBaseDraft`/`adaptations`, syncs the `.iosproject` into `project_files` in settings.sqlite3 and logs “Permissions selection saved in the project draft and database”. Loading the project from the database restores `declaredPermissions(inProject:)` **unioned with** the draft's saved `selectedPermissions`, writes the merged selection back to the draft and SQLite, so the checkboxes come back checked. `refreshDeclaredPermissions` merges instead of overwriting, and every adaptation/permission-only apply stores the current selection in the draft before writing. The project file is also persisted on view disappear.
- **Codex model selection made direct:** the Codex / ChatGPT subscription card now contains a **Model to use with Codex** picker. After signing in: press **Refresh Models** (loads `/backend-api/codex/models`, cached in SQLite), choose any Codex model or leave Default (gpt-5.5); selecting a model saves the AI settings immediately. If the provider is not yet Codex, a **Use Codex CLI (local) as provider** button switches it for you. Before models are loaded, a plain text field accepts Default gpt-5.5 or any Codex model ID. The shared Model field / Browse list and saved provider & model profiles work with Codex as well.
- **Tests:** permission selection round-trip in settings.sqlite3 (save/load/clear), plus all Codex OAuth/usage, provider, project store, context cache, permission tests; smoke, new_project, version guard 0.41.1 (68) and privacy OCR pass.
- Apple Silicon (arm64), 0.41.1 build 68. Help/README updated.

## 🆕 Version 0.41.0 — Codex OAuth (ChatGPT subscription) and usage progress from Agent Zero's setup

- **Agent Zero / a0lite Codex OAuth ported:** AI Settings has a **Codex / ChatGPT subscription** card. It implements the same device-code sign-in flow as Agent Zero's Codex OAuth provider: client id app_EMoamEEZ73f0CkXaXp7hrann, POST auth.openai.com/api/accounts/deviceauth/usercode, show https://auth.openai.com/codex/device + code, poll /api/accounts/deviceauth/token, exchange the authorization code at /oauth/token, derive chatgpt_account_id from the id_token claims, refresh tokens when the access token is near expiry (5-minute margin) or older than 55 minutes. Tokens (access/refresh/id) are stored only in the protected SQLite tokens table (settings.sqlite3, 0600); account email/plan metadata and a reconnect-required flag live in settings; no auth.json is written.
- **Codex Responses API:** when signed in with ChatGPT, the `Codex CLI (local)` provider calls `https://chatgpt.com/backend-api/codex/responses` directly (streaming SSE, Authorization Bearer, chatgpt-account-id, OpenAI-Beta responses=experimental, originator codex_cli_rs, session/thread ids, x-codex-installation-id/window-id, reasoning effort high + summary auto, encrypted reasoning include, store false) and parses response.output_text.delta, exactly following Agent Zero's request shape. If not signed in, it uses the installed codex CLI (with optional API key as before).
- **Choose a Codex model:** signed-in users can press **Refresh Models** to load the ChatGPT Codex model list from `/backend-api/codex/models` (through CodexOAuth.fetchModels, sorted alphabetically), browse and choose any model in the Model field; empty model defaults to gpt-5.5. Model browsing is cached in SQLite like other providers.
- **Usage progress (5 hours + per week):** the Codex card shows two progress bars — **Session (5h)** and **Weekly** — parsed from Codex's `/backend-api/codex/usage` (rate_limit.primary_window / secondary_window used_percent, limit_window_seconds, reset_at, with x-codex-primary/secondary header fallback). Each row shows % used, % left, window label (5h/7d), reset time and a green/orange/red progress bar; last fetched usage is cached in settings.sqlite3 (codex.oauth.usage.v1) and a Refresh usage button updates it. Buttons: Sign in with ChatGPT (device-code sheet with link, code, Copy, Cancel), Refresh usage, Sign out.
- **Tests:** Codex OAuth JWT claims/account id, client id/default model, usage parser for 5h/weekly body and headers, reset-date conversion, token-storage connected status/summary, disconnect clearing tokens; all existing Codex CLI/provider/permission/context/project tests pass. Help/README updated.
- Apple Silicon (arm64), 0.41.0 build 67. New file `App/CodexOAuth.swift`.

## 🆕 Version 0.40.1 — selected permissions are added to the prompt when running

- **Permissions in the prompt text:** when permissions are selected (or detected) for a New Project creation, Edit with AI or Fix with AI run, `AppPermission.promptSection` appends a `Permissions selected to implement: …` section directly to the prompt sent to the coding agent (New Project, Edit with AI, Fix with AI), listing each permission, its implementation hint and its Info.plist keys. Agent output logs `Selected permissions added to the prompt: …` before the request. The system prompt still carries the full permission guidance; this makes the selected permissions visible in the prompt itself for every provider including Codex CLI.
- **Fix:** declared-permission detection no longer marks Location Always as selected when only the When-In-Use key exists; tests for declared permissions from project.yml and adding permissions to an existing project.yml were corrected/reordered. All tests pass.
- Apple Silicon (arm64), 0.40.1 build 66.

## 🆕 Version 0.40.0 — add or change permissions after the first build (no AI prompt needed)

- **Existing project permissions are loaded into the selector:** when you open a project in Edit with AI (from the SQLite project picker), the **Permissions to implement** grid is pre-selected from the usage-description keys already declared in its project.yml/Info.plist (via `AppPermission.declaredPermissions(inProject:)`). Existing permissions show as selected; you can tick any missing permission the first build forgot.
- **Permission-only update without an AI prompt:** if the prompt field is empty and no new icon is accepted, **Apply Changes** is enabled whenever selected permissions would add missing Info.plist keys. `ProjectAdapter.apply` supports a permissions-only change (previously it required Swift files or an icon): it backs up project.yml, adds the missing `INFOPLIST_KEY_…` lines, runs XcodeGen, updates the .iosproject history, syncs project_files in SQLite and refreshes the selector. The footer/review show “Ready to update permissions” / “Not needed for a permissions update”; the agent is not called and no AI key is needed.
- **After any AI edit/icon update/permission-only apply** the declared permissions are re-read from the updated project.yml and saved in settings.sqlite3 (`project.permissions.selected.v1`) and the project draft.
- **Tests:** declared-permission detection from project.yml, adding permissions to an existing project.yml then re-detecting them, alongside all prior permission selector/store/combiner tests. All project store/icon/context cache/Codex/permission/tier/settings tests pass.
- Apple Silicon (arm64), 0.40.0 build 65. Help/README updated.

## 🆕 Version 0.39.0 — codex provider, permission selector, slow free-tier switch, alphabetical providers/models

- **Codex CLI registered as a provider + local runner:** `Codex CLI (local)` is now a selectable provider in AI Settings, All Providers & API Keys, and the per-prompt provider/model profile picker. It needs no HTTP base URL or API key: the optional API key field (stored in the SQLite tokens table) is passed to `codex exec` as `OPENAI_API_KEY`, otherwise the CLI's existing login (`~/.codex/auth.json`) is used. When selected, `CodingAgent` runs `codex exec --sandbox read-only --skip-git-repo-check --ephemeral --color never` in a fresh temporary folder (prompt via stdin, Codex output last-message file) and parses its `===FILE===` response with the same validation/correction pipeline as API providers. Codex availability/status is shown in AI Settings with a Check Codex CLI button; missing CLI/auth gives clear install (`npm install -g @openai/codex` or brew) or `codex login` guidance. Verified locally against codex-cli 0.171.0 (`CODEX_OK` smoke run).
- **Permissions selector in New Project + Edit with AI:** the AI panel now has a **Permissions to implement** checkbox grid (34 iOS permission types) with auto-detected prompt permissions marked with a sparkle. Selected + prompt-detected permissions are combined, passed to the coding agent and written as Info.plist keys in project.yml; the selection is saved in SQLite (`project.permissions.selected.v1`), in the New Project autosave/draft, and the resulting project.yml keys are stored in the project_files table. Clear button resets manual selection; caption shows exactly which permissions will be implemented.
- **Slow free tier → switch to paid after 10 minutes:** during an Edit with AI adaptation on a free-tier model, if the request is still running after 600 seconds the app asks via the tier-switch sheet/alert "Free tier is taking too long — switch to a paid tier to go faster". The dropdown lists only valid paid saved tiers with a saved API token (current/attempted/free tiers excluded). Choosing one cancels the free-tier request and retries the same request on the paid tier; Cancel/Keep waiting resumes waiting for the original free-tier request. `IOSBA_SLOW_FREE_TIER_SECONDS` overrides the threshold for tests; prompt/options helpers are unit tested.
- **Alphabetical sorting:** provider pickers (AI Settings, All Providers & API Keys) are sorted alphabetically ignoring case; model lists are sorted alphabetically by model id/name; saved provider/model profile pickers and the saved choices list are sorted by display name.
- **Tests:** Codex provider registration/profile/validation, alphabetical sorting, permission selection store + combined selection persistence, slow free-tier paid-only options + prompt wording/labels/default 600s; all earlier context cache/project store/icon/settings/permissions/tier tests pass. Smoke, new_project, README version guard 0.39.0 (64) and OCR pass.
- Apple Silicon (arm64), 0.39.0 build 64. New file `App/CodexCLI.swift`, `App/PermissionPickerView.swift`; Help/README updated (provider count now 92 including Codex CLI local).

## 🆕 Version 0.38.0 — project context Markdown cache; faster repeat Edit with AI runs

- **Project context saved as Markdown:** after an Edit with AI run, `.iosbuildassistant/project-context.md` is written in the project folder. It contains a compact structural digest of every Swift file (path, line/char count, imports, declared types, functions, properties), an `iosba-context-fingerprint` hash of the sources, and editing rules for omitted files. On the next run the saved Markdown is reused when its fingerprint still matches the current files; otherwise it is regenerated from the fresh sources and rewritten.
- **Second and later runs send far fewer characters:** the first Edit with AI on a large project still sends all existing sources (same as before) and creates `project-context.md`. From the second run on, if the project is larger than 55,000 characters, the agent receives the compact digest plus full contents only of relevant files — always `App/ContentView.swift`, files changed by recent adaptations, and files whose path/content matches the prompt keywords — within a 55k-character budget. Other files are listed by path/symbols as omitted; the agent can reply `NEED_FILES: path1, path2` and the app automatically includes them and retries (up to 3 rounds). The Agent output now shows e.g. `Existing sources sent to the agent: 4 of 15 Swift files (14200 of 145431 chars) — compact context from .../project-context.md; 11 omitted (NEED_FILES enabled).`
- **Prompt-cache friendly ordering:** existing sources now come before the change request in the adapt user message so providers with automatic prefix caching (DeepSeek/OpenAI-compatible/OpenRouter) can reuse the unchanged source prefix across runs.
- **Accuracy guard:** the model is told to only edit files included in full (plus new files) and never reconstruct omitted files from the digest; small projects (≤55k chars) still send all files as before; Fix with AI compiler-error repair still sends all sources.
- **Honest limit:** the AI API is stateless — the model cannot read local files directly, so whatever it needs must still be sent in the request. The Markdown cache makes repeat runs quicker by sending a compact digest + selected files instead of the full 145k-character source dump, and the NEED_FILES protocol preserves access to any omitted file.
- **Tests:** context digest size/content (types/properties), fingerprint invalidation, context Markdown write/reuse, compact selection (always ContentView, keyword/recent-relevant files, omission of unrelated large files, fewer chars than full dump), small-project full selection, NEED_FILES parsing. All existing project store/icon/settings permissions/tier tests still pass.
- Apple Silicon (arm64), 0.38.0 build 63. `App/ProjectContextCache.swift` added; Help/README updated.

## 🆕 Version 0.37.0 — project files and app icons in SQLite; projects load from the database

- **Project library in SQLite:** new `projects(id, name, bundle_id, version, folder_path, created_at, updated_at)` and `project_files(project_id, path, data BLOB, is_binary, byte_count, sha256, updated_at)` tables in `settings.sqlite3`. Every created project is saved to SQLite right after XcodeGen finishes (all Swift sources, project.yml, .gitignore, Assets.xcassets/JSON, AppIcon PNG BLOB, generated .xcodeproj files and .iosproject drafts; build/DerivedData/xcuserdata are excluded, files over 32 MB skipped).
- **Save / update / delete:** `ProjectFileStore.saveProject` inserts new files, updates changed files by SHA-256, deletes rows for files removed from disk (sync after Edit with AI, Fix with AI, revert and icon repair); `updateFile`/`deleteFile`/`deleteProject` operate directly on SQLite; `materialize` restores project files from SQLite into the working folder and removes stale managed files.
- **Loading a project loads from the database:** Build & Install **Open Project…** and New Project **Edit with AI → Open Project…** now open a database-backed project picker (`ProjectPickerSheet`) listing projects stored in SQLite with file count, size and update time. Opening materializes the files from `settings.sqlite3` (not from project files on disk) and reads schemes from the restored `.xcodeproj`. Projects can be removed from the database (trash/context menu; working folder untouched). **Import from Disk…** / **Import Folder…** is the explicit one-time path to bring an existing folder/.xcodeproj/.xcworkspace/.iosproject into SQLite; created projects open from DB automatically via the same materialize path.
- **App icons as BLOB in SQLite:** new `saved_icons(id, app_name, description, variation, png BLOB, saved_at, updated_at)` table; `SavedIconStore` now supports save, update (replace PNG BLOB and/or metadata), delete, deleteAll and list. Legacy `SavedIcons/<id>/AppIcon-1024.png` + metadata.json folders are imported into SQLite and the folder is removed. Generated project icons (AppIcon-1024.png) are also BLOB rows in `project_files`.
- **Autosave in SQLite:** `DraftAutosaveStore` now stores the New Project autosave under settings key `project.autosave.v1`; a legacy `Autosave.iosproject` is imported into SQLite and removed.
- **Application Support cleanup:** after launch/migration the folder contains only `settings.sqlite3` plus the user project backups folder; legacy `SavedIcons/` and `Autosave.iosproject` are gone. Saved app icons survive Clean Project only when not cleared; Clean Project clears autosave and saved-icons rows from SQLite and removes backups.
- **Tests:** project store SQLite tests (save/insert 4 files, metadata parse from project.yml, BLOB icon readback, update changed file + insert new + delete removed, direct updateFile/deleteFile, materialize from SQLite into a clean folder with deleted files not resurrected, deleteProject clears rows); saved icons tests (legacy folder import/removal, PNG BLOB readback, save, update PNG+metadata, delete, deleteAll); all existing settings/tokens/skills/permissions/tier tests still pass. Help/README/project layout updated.
- Apple Silicon (arm64), 0.37.0 build 62. `App/ProjectFileStore.swift`, `App/ProjectPickerSheet.swift` added; `SavedIconStore.swift` rewritten for SQLite BLOB storage.

## 🆕 Version 0.36.0 — permissions requested in the prompt are added to the created app

- **Prompt-aware privacy permissions:** when a New Project prompt asks for a permission-backed capability, the generated `project.yml` now gets the matching Info.plist usage descriptions (`INFOPLIST_KEY_NSCameraUsageDescription`, `INFOPLIST_KEY_NSLocationWhenInUseUsageDescription`, `INFOPLIST_KEY_NSMicrophoneUsageDescription`, photo library read/add, contacts, calendars, reminders, health, Bluetooth, motion, speech, Face ID, tracking, local network, Siri, NFC, HomeKit, Apple Music, etc.) with a clear app-specific purpose string. The coding agent is told exactly which permission was requested and which real API to use (for example `AVCaptureDevice.requestAccess(for: .video)` or `CLLocationManager.requestWhenInUseAuthorization()`) with denial handling and a Settings fallback; notifications get `UNUserNotificationCenter.requestAuthorization` guidance and need no Info.plist key.
- **Only requested permissions:** normal prompts still keep the app local/offline with no permissions; background-location prompts add both `NSLocationAlwaysAndWhenInUseUsageDescription` and `NSLocationWhenInUseUsageDescription`; existing projects edited with AI also gain missing usage-description keys in `project.yml` (backed up and rolled back with the rest of the edit). The New Project agent output logs the detected permissions and the permissions added to Info.plist.
- **iOS SDK permission catalog:** `AppPermission` now covers 34 iOS permission types / 35 usage-description keys from the Xcode iOS SDK build-setting list: Camera, Microphone, Photo Library, Save to Photos, Location (When In Use), Location (Always + When In Use), Location Temporary Full Accuracy, Contacts, Calendar (Full Access + legacy), Calendar Write Only, Reminders (Full Access + legacy), Health (Share + Update), Health Records, Bluetooth (Always + legacy Peripheral), Motion & Fitness, Speech Recognition, Face ID, App Tracking, Local Network, Siri, NFC, HomeKit, Apple Music/Media Library, Focus Status, Financial Data, Nearby Interaction, SensorKit, VoIP, Critical Messaging, Fall Detection, Device Identity/Attestation, TV Provider, Game Center Friends and Notifications (no key). Multi-key permissions write every required key.
- **Project permission check (source + Info.plist):** `AppPermission.requiredPermissions(inSource:)` scans Swift code for protected APIs (AVCaptureSession, PHPhotoLibrary, CLLocationManager, CNContactStore, EKEventStore, HKHealthStore, CoreBluetooth, CoreMotion, SFSpeechRecognizer, LAContext, ATTrackingManager, Network/Bonjour, CoreNFC, HomeKit, MediaPlayer, UNUserNotificationCenter, etc.). New projects union prompt-detected permissions with permissions detected in the generated Swift files before writing `project.yml`; Edit with AI does the same for changed files and adds missing keys to existing `project.yml`. CLI: `--list-permissions` prints the full SDK permission/key table; `--check-permissions <project folder or .xcodeproj>` prints permissions used by source, declared keys and missing keys (exit 1 when missing).
- **Tests:** SDK permission key coverage (35 keys, multi-key location/calendar/health), source API scanner (camera/location/notifications, plain SwiftUI none), project folder inspection (declared vs missing keys), plus prompt detection tests (camera + location, photo library + save to Photos, microphone-only, no-permission plain prompt, notifications no plist key, background location both keys), project.yml usage-description line generation, existing project.yml idempotent merge, and agent API-guidance checks. Help/README updated.

## 🆕 Version 0.35.2 — MCP, Skills and all settings in SQLite; no setting files left

- **Agent Skills now live in SQLite too:** new `skills(id, name, description, instructions, enabled, built_in, updated_at)` table in `settings.sqlite3`. The Skills tab creates, edits, toggles, imports and deletes rows directly in SQLite; `SKILL.md` with YAML frontmatter is still accepted when importing/editing, and legacy `Skills/<id>/SKILL.md` folders are imported into the skills table and removed after every valid file is saved.
- **MCP is fully in SQLite:** server definitions (`ai.mcpServers.v1`) and master switch (`ai.useMCPServers.v1`) are in the `settings` table; each MCP server token is a row in the `tokens` table (`mcp.<id>`). No MCP files exist in Application Support.
- **Model-list cache moved into SQLite:** the cache is stored under `settings` key `cache.modelCatalog.v1` inside `settings.sqlite3`; a legacy `model-cache.json` is imported and removed. `ModelCatalogCache` no longer writes cache files.
- **Token file retired:** tokens are read/written only in the SQLite `tokens` table. A legacy `ai-tokens.json` is imported, verified, and removed once every key is confirmed in the database; no mirror file is written anymore.
- **Other legacy files removed after verified migration:** `agent-memory.json`, `Developer/DeveloperLogo.png` (logo lives only as the `app.developerLogo.png` BLOB), legacy `Skills/` SKILL.md folders and `model-cache.json` are imported where needed and deleted. Developer logo writes no longer create a PNG mirror.
- **Clean Application Support folder:** after migration `~/Library/Application Support/iOS Build Assistant/` contains `settings.sqlite3` for all settings/keys/skills/memory/MCP/logo/cache and only user project data that is not settings: `Autosave.iosproject`, `Backups/` and `SavedIcons/`. Existing 0.35.x installs clean up the legacy files on first launch of 0.35.2; verified on this Mac that `ai-tokens.json`, `agent-memory.json`, `model-cache.json`, `Skills/` and `Developer/` are removed while the 6 provider/MCP tokens and settings remain in SQLite.
- **Free-tier token exhaustion → switch-tier dropdown:** during Create with AI / Edit with AI / Fix with AI, if a free-tier model fails with a quota/credits/rate-limit error (HTTP 402/403/429 or quota message), the app now shows a **Switch to tier** dropdown (New Project) or NSAlert popup (Fix with AI) instead of failing. It lists only valid saved provider/model tiers that have a saved API token (or are keyless) plus valid paid tiers, paid tiers first, labelled `Paid tier` / `Free tier`, excluding the exhausted choice and any tier already tried in that run. Choosing one continues the same request with that provider/model; Cancel/Esc stops and shows the original error when no alternative exists.
- **Smoother startup and UI polish (0.35.2):** `LegacySettingsMigration` runs at app launch so old `ai-tokens.json`, `agent-memory.json`, `model-cache.json`, `Skills/` and `Developer/` files are migrated/removed without needing to open a specific tab; saved-choice rows and prompt pickers show FREE badges + orange warning for free tiers without a token; picker/list changes animate smoothly; picker labels show `· FREE` and `· no token`.
- **Tests:** added tier-switch policy tests (402/429 exhaustion classification, 401 not exhaustion, valid paid/free/keyless options, no-token and already-tried exclusions, tier labels); added SQLite skills tests (seeded built-ins, legacy SKILL.md import with enabled/builtIn preserved, folder removal, create/toggle/delete/import rows), legacy `ai-tokens.json` import/verify/remove and no-file-recreated checks, legacy `model-cache.json` import/remove via SQLite, plus existing settings/token/profile/free-tier checks. Help/README updated.

## 🆕 Version 0.35.1 — free-tier token check, keep screen awake

- **Free-tier token check with alert:** when you select a free-tier model (a model marked **FREE** in the model picker or a saved choice that is free-tier), the app checks whether an API token is still available for that provider. If the provider needs a key and none is saved or typed, an alert **“No tokens saved for <Provider>”** appears right away:
  - in AI Settings when picking a FREE model or loading a saved free choice (alert has an **Open key page** button);
  - in the New Project **Provider & model for this prompt** picker when you select a saved free choice (alert has an **Open AI Settings** button);
  - in Build & Install’s Fix with AI provider/model picker (same alert with **Open AI Settings**).
  Keyless providers (Kilo Gateway, OVH AI Endpoints, AI Horde) never alert. Saved profiles now remember their FREE/PAID state from the model list (`AIProfile.isFree`), with a heuristic fallback for older profiles/typed IDs (NVIDIA NIM catalog, Zhipu Flash, SiliconFlow, `:free`/`-free`/`auto:free`).
- **Keep the screen awake while creating an iOS app:** `App/ScreenAwake.swift` holds a reference-counted IOKit `kIOPMAssertionTypeNoDisplaySleep` assertion for the whole `CodingAgent.generate` run (Create with AI, Edit with AI and Fix with AI, including retries). macOS will not sleep the display while the app is being generated; the assertion is always released on completion, failure, cancellation or Stop. Agent output notes “Display sleep is blocked while the AI works (screen stays awake).”
- Tests cover `AIProfile.isFreeTierModel` / `isFreeTierWithoutToken` for free/paid/keyless/saved-key/typed/legacy profiles. Help/README updated.

## 🆕 Version 0.35.0 — all settings in one SQLite3 database

Every persisted setting now lives in a single owner-only SQLite3 database: `~/Library/Application Support/iOS Build Assistant/settings.sqlite3` (mode `0600`, directory `0700`). The app links `libsqlite3` and uses `App/SettingsDatabase.swift` for all reads/writes.

- **Tables**
  - `settings(key TEXT PRIMARY KEY, value BLOB, updated_at REAL)` — JSON / UTF-8 / BLOB settings:
    - App Settings preferences (`app.preferences.v1`: font size, log font size, confirm before build, reveal output, auto rebuild after fix),
    - Appearance (`app.appearance.v1`),
    - AI Settings provider/model/key references (`ai.provider.settings.v1`),
    - Saved provider/model choices (`ai.profiles.v1` — provider + endpoint + model only, never a key),
    - Agent memory notes (`ai.agentMemoryNotes.v1`) and recent-run summaries (`ai.agentMemoryEntries.v1`),
    - Developer name (`app.developerName.v1`) and Developer logo PNG BLOB (`app.developerLogo.png`),
    - MCP server configuration and master switch (`ai.mcpServers.v1`, `ai.useMCPServers.v1`),
    - Skills built-in seed marker (`skills.seededBuiltIns.v1`) and Builder auto-rebuild (`build.autoRebuildAfterFix`).
  - `tokens(account TEXT PRIMARY KEY, value TEXT, updated_at REAL)` — provider API keys (including MCP server tokens).
- **Tokens in SQLite (0.35.2):** keys are written only to the `tokens` table in `settings.sqlite3` (owner-only `0600`). Legacy `ai-tokens.json` keys are imported, verified against the table, and the file is removed; no mirror file is kept.
- **Automatic migration from the old storage:** on first launch of 0.35.0+ (and 0.35.2 for Skills/model cache/tokens/logo), existing `UserDefaults` settings (app preferences, appearance, AI settings, saved profiles, agent memory notes, developer name, MCP config, Skills seed marker, auto-rebuild) are copied into `settings.sqlite3` and removed from `UserDefaults`; legacy `agent-memory.json` and `DeveloperLogo.png` are imported and the token file is imported without deleting it.
- **What stays as files (0.37.0):** explicit `.iosproject` drafts saved by the user and project edit backups (`Backups/`) remain files; generated projects keep a materialized working folder on disk for XcodeGen/xcodebuild while their canonical project files, autosave, saved app icons, model-list cache, Skills, memory, logo, MCP configuration and tokens live in `settings.sqlite3`. Loading a project reads its files from SQLite.
- **Security:** the settings database is chmod `0600` with a `0700` folder and written through SQLite (`journal_mode=DELETE`, `synchronous=NORMAL`). API keys live only in the protected database tokens table; UI shows only the last 4 characters. Command-line tests use throwaway temp paths (`IOSBA_SETTINGS_DB_PATH`, `IOSBA_SKILLS_DIR`, `IOSBA_MODEL_CACHE_PATH` overrides).
- **New file:** `App/SettingsDatabase.swift`. Help has a new **Settings database (SQLite3)** topic; AI/App Settings captions and README are updated.

## 🆕 Version 0.34.0 — explicit providers, models and per-prompt choice

**The automatic router, FreeLLMAPI catalog, Free Router dashboard, Fast Helper routing and Paid Models approval flow were removed.** iOS Build Assistant now uses an explicit, user-controlled provider/model setup:

- **AI Settings has two cards:**
  1. **AI provider & model** — choose ANY of the 92 providers (free-tier, paid or Custom), optionally override the Base URL, enter or pick a model (type a model ID, or press **Refresh Models** and browse the cached/live list with search, **All types / Code / Image / Other**, and a **Free only** filter + FREE/PAID badges), enter the API key with the official **Get a … API key link**, test it with **Test Token**, and press **Save**.
  2. **Saved provider & model choices** — every saved provider/endpoint/model combination is listed with its key status; use **Edit** to load one into the editor or **Remove** to delete it.
- **For each prompt you choose the provider and model:** the New Project prompt area (Create with AI / Edit with AI) and Build & Install's **Fix with AI** show a **Provider & model for this prompt** picker listing your saved choices. The prompt goes to exactly the provider and model selected there. Switching the picker changes only that prompt; AI Settings and saved choices stay as they are.
- **No automatic routing or failover:** there is no free-first pool, cross-provider fallback, model health ranking, quota switching, cooldown failover or Fast Helper model. If the selected model fails, the error is shown directly.
- **No FreeLLMAPI dependency:** the app never contacts `api.freellmapi.co`, stores no FreeLLMAPI catalog, and contains no `FreeLLMCatalog`, `FreeSmartRouter`, `FreeRouterView`, `FreeModelRouter`, `FreeQuota`, `PaidTier` or `PaidModelsView` Swift files.
- **Free tiers still available:** providers that publish free pricing/flags mark free models with a FREE badge; the model picker has a **Free only** toggle, and free models can be saved and selected like any other model. There is no forced free-only mode and no paid-approval dialog — selecting a paid model explicitly calls that model.
- **Model-list cache (now in SQLite in 0.35.2):** `settings.sqlite3` key `cache.modelCatalog.v1` stores full model lists (free and paid, with Code/Image/Other category) per provider + base URL; opening AI Settings reads the cache instantly with no network; **Refresh Models** is the only sync action in AI Settings.
- **Protected keys (all in SQLite from 0.35.2):** tokens stay per provider in the protected owner-only settings database `settings.sqlite3` (0600, tokens table); no `ai-tokens.json` file is kept. Saved profiles store only provider + endpoint + model.
- **New file:** `App/AIProfiles.swift` (`AIProfile`, `AIProfileStore` upsert/remove/loadOrSeed). Removed files: `FreeLLMCatalog.swift`, `FreeSmartRouter.swift`, `FreeRouterView.swift`, `FreeModelRouter.swift`, `FreeQuota.swift`, `PaidTier.swift`, `PaidModelsView.swift`.

## ✨ At a glance

| 🧰 Tool check | 🏗 Build | 🔐 Sign | 📤 Export | 📲 Install |
| :--- | :--- | :--- | :--- | :--- |
| Required vs optional tools, with inline install actions | Release / Debug, configurable minimum iOS version | Automatic team signing or manual `.mobileprovision` profiles | Development, Ad Hoc or App Store Connect `.ipa` | Simulator with `simctl`, paired devices with `devicectl` |

- **New Project…** creates a SwiftUI scaffold — `App/`, `Models/`, `Views/`, `Components/`, `Store/`, `Resources/` — and an `.xcodeproj` in a full-window page over Build & Install, then loads it for building. New Project, App Settings, AI Settings, Help and About all open in the one main window, so Command-Tab always shows a single iOS Build Assistant window.
- **AI builder (BYOK) with explicit per-prompt provider/model choice:** add an app idea and a coding agent writes a multi-file SwiftUI app using the provider and model you choose for that prompt. In **AI Settings** fill in any of the 92 providers and models, save your API key, and press **Save** to add each provider/model combination to your saved choices. The New Project prompt and Build & Install's **Fix with AI** each show a **Provider & model for this prompt** picker; the prompt is sent to exactly that provider and model. There is no automatic routing, failover, FreeLLMAPI catalog, Fast Helper or paid-approval flow. Free-tier models are marked FREE and can be selected with the Free only filter if you want them. The workflow is plan-then-build: the model returns a short `<plan>` checklist, then the files; files are validated and checked with `swiftc -parse`, and errors are sent back to the same model for one correction turn. Tokens live in a protected owner-only file; model lists come live from the provider and are cached owner-only for instant AI Settings opening.
- **MCP servers (Context7 and DeepWiki built in):** the **MCP** tab in Settings includes two built-in servers, each with an enable/disable switch (both start off, opt-in): **Context7** (`https://mcp.context7.com/mcp`, optional API key) and **DeepWiki** (`https://mcp.deepwiki.com/mcp`, free and keyless). DeepWiki asks `ask_wiki_question` (falling back to `read_wiki_contents`/`read_wiki_structure`) about a GitHub repository mentioned in your prompt as `owner/repo` or a github.com URL. You can also add more remote Streamable HTTP MCP servers with their own optional tokens. Enabled servers are queried automatically during Create with AI and added to the agent prompt as reference context; mention `@mcp:deepwiki` or `@mcp:context7` to use one server for a single run.
- **Agent Skills (SQLite from 0.35.2):** a **Skills** tab in Settings manages reusable skills stored in the `skills` table of `settings.sqlite3` (name, description, Markdown instructions, enabled, built-in). YAML frontmatter `SKILL.md` files are still accepted for importing/editing. Create, edit, import and delete skills; toggle them on or mention one with `/skill-id` or `@skill-id` in the app prompt. Enabled skills are injected into the coding agent's system prompt and logged in Agent output. Ten built-in skills ship: core **iPhone Duo & Adaptive Layout** (enabled, protected, never deletable, restored when missing), **Accessibility & VoiceOver** (enabled), **SwiftData Persistence** (opt-in), protected **iPad Layout** (enabled, never deletable, restored when missing), protected **Swift & SwiftUI Architecture** (enabled, never deletable, restored when missing) and protected **iOS Localization** (enabled, never deletable, restored when missing), plus the deletable DeepSeek pack **DeepSeek Mode** (`/ds-mode`), **DeepSeek Engineering Principles** (`/ds-principles`), **DeepSeek Design Direction** (`/ds-design`, all enabled) and **DeepSeek Unslop** (`/ds-unslop`, opt-in), which apply only when a DeepSeek model is selected. Reinstall Built-ins in the Skills tab restores deleted built-ins. MCP servers can also be chosen per run with `@mcp:server-id` (or `/mcp:server-id`); a **Mention…** menu in the AI builder inserts both kinds of mentions and the prompt panel shows the active ones.
- **iPhone Duo ready generated apps:** every generated app is instructed to use adaptive SwiftUI layouts for Apple's foldable iPhone Duo and all iPhone/iPad sizes — no hard-coded screen dimensions, size-class/geometry-driven compact and multi-column layouts, preserved state across folding/unfolding/resizing/rotation, safe-area and hinge-safe controls, and adaptive navigation. The core rules are always in the system prompt; the **iPhone Duo & Adaptive Layout** skill adds the detailed checklist.
- **Free iOS 26 app icon generator with preview & approval:** New Project has an **App icon description** field and **Generate app icon with free image generator** toggle. Press **Preview icon** to generate a 1024×1024 opaque sRGB PNG with the free, keyless Pollinations image service and inspect it with the iOS squircle mask on dark and light backgrounds. If Pollinations is unavailable, fails or is rate-limited, the app automatically falls back to the free anonymous **AI Horde** image service — still no account, no provider key and no AI tokens; Agent output names the service used. Nothing is saved until you explicitly choose **Use icon**; choose **Regenerate** for a new variation or **Keep current** to skip the custom icon. **When no icon is selected, generated or supplied (Keep current, generator off, or an invalid icon file), the app bundles and writes the standard app icon `App/Resources/DefaultAppIcon.png` (dark-slate iOS device with terminal prompt, same artwork as `Tools/icon-master-1024.png`) as `AppIcon-1024.png` with `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`** — so every created project still gets a proper iOS 26 icon. The clean asset catalog fallback is kept only if that bundled resource is missing.
- **Saved app icons for later use:** choosing **Use icon** also saves the accepted icon (PNG + app name, description, variation, date) under `~/Library/Application Support/iOS Build Assistant/SavedIcons/<id>/`. Press **Saved icons** in the App icon preview header to browse, apply, or delete saved icons without regenerating them. Once an icon is accepted it stays selected when the app name, icon description, or any other setting changes; press **Preview icon** or **Regenerate** only when you want a fresh icon.
- **Continuous autosave of New Project work:** the New Project page autosaves to `~/Library/Application Support/iOS Build Assistant/Autosave.iosproject` about a second after every change (header shows the autosave time). It restores fields, destination, debug devices, AI prompt, icon description, generated icon preview/decision, used Agent Skills (full skill snapshots), enabled MCP servers and MCP master switch, the AI provider/model selection and the Developer identity snapshot (name + logo PNG; never API tokens) when you reopen New Project or relaunch the app. The autosave clears after a project is created successfully; named `.iosproject` Save/Load files remain available.
- **Configurable initial version:** New Project has an **Initial version** field (default `0.1.0`, with `0.1.0` / `0.5.0` / `1.0.0` presets). It validates `MAJOR.MINOR` or `MAJOR.MINOR.PATCH`, writes `MARKETING_VERSION` in `project.yml` and keeps `CURRENT_PROJECT_VERSION: 1`; CLI create hooks accept an optional `--version` while staying backward compatible.
- **Save / Load project drafts (`.iosproject`):** **Save** in the New Project header writes the whole draft — app name, organization, minimum iOS, initial version, device support, destination, AI prompt, icon description, icon generator setting, any generated icon preview with its Use icon / Keep current decision, used Agent Skills snapshots, enabled MCP servers, the MCP master switch, the AI provider/model selection (never API tokens) and Developer identity (name + logo PNG snapshot) — to a versioned JSON `.iosproject` file. **Load** restores every field, the embedded preview, used skills, MCP servers, AI provider/model selection and Developer identity (writing the logo back to Application Support) so you can resume the project later. Files from a newer format version or with invalid values are rejected with a clear message.
- **Icon-preview persistence and safe fallback:** accepted icons are saved for later use and are never cleared just because another field changed; changing the app name, icon description or other settings keeps the accepted icon selected, and **Saved icons** lets you reuse a previous icon in later drafts without regenerating it.
- **Appearance:** System, Light or Dark from App Settings, applied immediately to every page and remembered.
- **Developer identity:** App Settings has a compact **Developer** name field and **Developer logo** picker (PNG/JPG) with preview, Replace and Remove. Both persist across launches in the SQLite settings database (logo PNG BLOB only; no PNG file mirror) — never in generated project files or logs. Both are included in named `.iosproject` drafts and the New Project auto-save.
- **Step-by-step Build setup:** Build & Install opens with a calm **progress wizard**: Environment status at the top, then Project → Build → Signing & export (skipped for Simulator) → Output, install and build. One large card asks only the current step, Back/Continue moves through the flow, the last card shows your choices and the Build button, and the Build Log takes over after starting with a **Change setup** button.
- **Step-by-step New Project & Adapt wizards:** the New Project page now opens as a calm step wizard with a progress bar, Back / Continue and a final review card, matching Build & Install. **Create New:** 1 App (name, organization, bundle ID, optional free icon generator) → 2 AI (idea prompt, skills, MCP, provider/model) → 3 Target (device support, iOS target, initial version, folder) → 4 Review & create (summary + Create Project / Create with AI). **Adapt Existing:** 1 Project → 2 Change → 3 Icon → 4 Review & apply (summary + Apply Changes). The live project preview stays alongside each screen.
- **Edit with AI — iterative project edits (in place):** Build & Install has an **Edit with AI…** button in the header and next to the loaded project in the wizard. It opens the single-window Edit with AI overlay (⌘W / Cancel closes back to Build & Install). New Project also has a **Create New / Edit with AI** switch. Load an existing `.iosproject`, `.xcodeproj` or `.xcworkspace`, then ask for a change — for example “Add a Leaderboard screen with local high scores” — and the agent receives the existing Swift sources with instructions to keep the original concept, screens and features. It returns only new or changed complete files; every path is validated, `swiftc -parse` runs before writing, overwritten originals are snapshotted under `~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/`, XcodeGen refreshes the project and a failed refresh rolls everything back. **Revert Last AI Edit** restores overwritten files, removes newly created files, refreshes the Xcode project and marks the backup reverted. You can also generate and accept a replacement icon and press **Apply Changes** without a prompt to change only the icon; the Builder reloads schemes after an edit. Use **Open in Build & Install** afterwards. Re-enter Edit with AI with another prompt to refine the app iteratively.
- **Readable Help with screenshots:** Help keeps the sidebar titles compact while topic body text is larger (14.5 pt, extra line spacing) and includes illustrative screenshots under Quick start, New project, AI Settings, App icon generator, MCP, Skills and Signing. Topics were reviewed against the current app: Edit with AI terminology, Fix with AI guidance, deduplicated Signing, accurate Privacy wording and icon repair notes.
- **Clear Build call to action:** on the final Build & Install review step a prominent “Ready to build” banner appears with a large pulsing hammer icon and **Build Now** button; the footer **Build** button is larger with a hammer icon, bold label, accent glow and default Return shortcut when the project and options are ready (for example right after Create with AI).
- **App icon repair for existing projects:** generated projects from older versions could have `ASSETCATALOG_COMPILER_APPICON_NAME: ""` in `project.yml` (and sometimes no `AppIcon.appiconset`), so the generated or standard icon was written but never shipped. Loading a project in Build & Install, or applying an Edit with AI, now repairs this automatically: `ProjectCreator.repairAppIconSetup` writes the bundled `DefaultAppIcon.png` into the catalog's `AppIcon.appiconset` when missing/invalid and `enableAppIconSetting` restores `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`; XcodeGen then refreshes the project. Valid custom/generated icons are untouched. Verified on repaired copies of existing projects (compiled app Info.plist now has `CFBundleIconName = AppIcon`). Headless check: `--repair-app-icon <folder>`; `Tests/new_project.py` covers it.

- **NVIDIA NIM non-chat models filtered:** NVIDIA's `/models` catalog lists non-chat models such as decision/embedding/safety entries; model listing drops entries whose model ID is not callable through `/chat/completions`.
- **Stop long-running AI requests:** a red **Stop** button appears in the New Project footer (replacing disabled Cancel while busy), in the **Live agent output** header, and beside **Fixing with AI…** in Build & Install. Pressing it cancels the in-flight request immediately (CancellationError) and shows “Stopped by user.”; no partial AI files are applied and no other model is tried. Action buttons return after stopping.
- **Built-in reference app inspector:** `App/BinaryInspector.swift` provides deterministic, read-only analysis of `.ipa`, `.app`, `.framework` or Mach-O inputs using Foundation.Process (unzip IPA to a temporary folder with guaranteed cleanup, Info.plist parsing, FairPlay `LC_ENCRYPTION_INFO_64`/`cryptid` check, `otool -L`, `nm -gU | xcrun swift-demangle`, `strings -n 6` filtered for URLs/API paths/JSON keys/views/error messages; non-Mach-O inputs are rejected with a clear unsupported-input error). `BinaryInspectionReport.formattedContext(maxCharacters: 7000)` produces a compact `=== REFERENCE BINARY ANALYSIS ===` Markdown block; the New Project AI step gains **Inspect Reference App (.app / .ipa)…** with status (app name + bundle ID), Clear button and live Agent output logs. `CodingAgent.generate/referenceAnalysisContext` injects the block with clean-room instructions (“functional reference only … @Observable, NavigationStack, iPhone Duo adaptive layout; do not copy protected assets or literal code”). Tests cover strict context budgeting, real `.app` Info.plist/linked frameworks/FairPlay cryptid 0, cryptid 1 parsing, reference prompt injection and logs.
- **Help: Where to get API tokens:** a separate Help sidebar page lists every provider’s name with a clickable link to its API-key/token page (OpenAI, Anthropic, Gemini, OpenRouter, xAI, Groq, NVIDIA NIM, Mistral, DeepSeek, Together, Cerebras, SambaNova, Fireworks, Nebius, Moonshot, Qwen/DashScope, Zhipu/Z.ai, Cloudflare Workers AI with `{account_id}` guidance, Cohere, Hugging Face, SiliconFlow, Custom) plus token-safety notes about the owner-only `ai-tokens.json` file and revoking leaked keys.
- **Free-tier-capable providers:** Zhipu AI (Z.ai), Cloudflare Workers AI, Cohere, Hugging Face Inference and SiliconFlow use OpenAI-compatible `/chat/completions` + live `GET /models` with Bearer auth. Zhipu AI marks Flash/free models, SiliconFlow marks $0/free models, and NVIDIA NIM’s free developer catalog marks its models FREE in the picker; the provider picker and validation explain `{account_id}` for Cloudflare.
- **Structured request timeouts:** `AgentClient` configures 180 s request / 300 s resource timeouts for chat completions, while model listing and Test Token use 25 s / 30 s. A timeout or error from the selected provider/model is shown directly; there is no automatic failover to another model.
- **NVIDIA NIM timeout fix:** NVIDIA's edge proxy drops non-streaming chat completion requests after its idle timeout while free/reasoning models are still thinking (no bytes flow before the final answer), which surfaced as “The request timed out / Could not reach the provider” for every NVIDIA free model. `AgentClient.completeOpenAI` now sends `"stream": true` with `Accept: text/event-stream` for `NVIDIA NIM` and aggregates SSE `choices[].delta.content` chunks (`parseOpenAIStream`) instead of waiting for a single JSON response; non-NVIDIA providers keep the existing non-streaming path. The default session timeout was raised to 180 s per request and 600 s per resource for long multi-file generations. Tests verify NVIDIA requests send `stream: true` and parse SSE deltas, while DeepSeek/OpenAI-style providers still use normal JSON.
- **Automatic task-sized version bumps:** each applied Edit with AI task updates the project version: small/localized edits, icon replacements and Fix with AI repairs bump **MINOR** (e.g. 0.1.0 → 0.2.0); complex/multi-file or new-screen edits bump **MAJOR** (e.g. 0.2.0 → 1.0.0, resetting minor and patch). `ProjectVersionResolver.bump` computes the version; `ProjectAdapter.apply` writes it to `project.yml` (or `project.pbxproj` when there is no `project.yml`) before XcodeGen regenerates, so the preview and generated app use the new version; the `.iosproject` stores it (`versionBumpedForTasks`) and the change is backed up/revertible. Existing projects at the initial 0.1.0 with recorded adaptations are migrated once on open by replaying each task (minor for small edits, major for complex ones); tested with unit tests plus a real XcodeGen project fixture (0.1.0 → 0.2.0 migration, then major task → 1.0.0).
- **Editing keeps the current app version:** `ProjectAdapter.load` now reads `MARKETING_VERSION` from both `project.yml` and the generated `.xcodeproj/project.pbxproj`, choosing the newest valid version (for example 0.1.1 rather than a stale 0.1.0). When an existing `.iosproject` draft is loaded for Edit with AI, the live project version overrides the draft version, and `ProjectCreator.syncMarketingVersion` writes that current version back to `project.yml` before XcodeGen regenerates the project so the version is never downgraded.
- **Clean Project for a completely fresh start:** **Clean Project…** in the New Project header (with confirmation) resets all New Project fields, prompt, icon preview/selection and Agent output, clears `Autosave.iosproject`, and removes the saved app-icon library (`SavedIcons/`) and AI edit/fix backups (`Backups/`). App Settings (appearance, fonts, build behavior, developer identity), AI Settings/tokens, MCP/Skills and router/helper configuration are kept. The same action is available as **Clean Project Data…** in App Settings › Reset. Implemented in `App/ProjectDataCleaner.swift`.
- **Developer identity persistence & About-screen checkbox:** the Developer name (SQLite settings database) and logo (database BLOB only; legacy PNG imported and removed) persist across restarts until explicitly changed/removed in App Settings; restoring a draft/autosave with empty developer fields no longer erases them (`DeveloperIdentityStore.restoreFromDraft`). When an identity is saved, New Project shows a **Use developer identity in an About screen** checkbox; checked it automatically appends “Create an About screen with this identity and logo.” to the AI prompt (and works even with an empty app idea), persisted in the project draft/autosave. Tests cover empty-draft preservation and draft checkbox persistence.
- **Build destinations:** the Build & Install Destination picker offers **iPhone & iPhone Duo**, **iPad**, **iPhone & iPad** and **Simulator**; the first three use the generic iOS device destination (iPhone covers iPhone Duo; iPhone & iPad lists paired devices of both families for install) and Simulator skips signing. New Project device support uses the same labels.
- **Fix with AI when a build fails:** `xcodebuild` logs are parsed for Swift compiler `error:` diagnostics (file, line, optional column, message), filtered strictly to `.swift` files inside the loaded project (traversal and outside paths rejected, duplicates deduplicated) and shown in the Build Log. The Fix with AI button sends the diagnostics plus the project’s Swift sources to the provider/model picked in the prompt picker; Agent Skills, MCP mentions and agent memory are reused. Returned complete files (`===FILE: paths===`) are path-validated and checked with `swiftc -parse` before anything is written; overwritten files go to `Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/` for Revert AI Fix. If the fix fails again, new compiler errors are parsed and shown; nothing is applied unless all files parse cleanly.

- **Update check:** on launch the app quietly checks GitHub’s latest public release and shows an **Update x.y.z** button in the Build & Install header when a newer version exists; clicking it opens the release DMG download. **iOS Build Assistant › Check for Updates…** shows the same check interactively (Download Update / You’re up to date / offline error). No tokens or personal data are sent. **Updating never deletes your keys:** replacing the app in Applications touches only the app bundle — `~/Library/Application Support/iOS Build Assistant/` stays intact, including the protected owner-only `ai-tokens.json` (provider and MCP keys), skills, autosave, saved icons and developer logo.

**Testing the update function while you already run the latest version:** simulate an older version with a debug default (or the `IOS_BUILD_ASSISTANT_SIMULATE_VERSION` environment variable), relaunch the app, and the header / Check for Updates… offer the current release:

```bash
defaults write io.jphsystems.IOSBuildAssistant debug.simulateVersion -string "0.17.0"
open -na "/Applications/iOS Build Assistant.app"
# The header shows Update 0.18.1 and Check for Updates… offers Download Update.
defaults delete io.jphsystems.IOSBuildAssistant debug.simulateVersion
```
- **Build starts with Build:** the last wizard step’s primary button is **Build** (no “Review Build…” label). When **Confirm before starting a build** is on, a short **Start the build?** summary alert confirms first; when off, Build starts immediately.
- **Font size &amp; app preferences:** App Settings keeps **Build behavior** visible and folds **Font size** (Small, Default, Large, Extra Large), **Build log &amp; Agent output** font size and **Reset App Settings** into a collapsible **Text, display & reset** section — all applied immediately and remembered.
- **Signing from Xcode settings:** Team IDs are read from Xcode’s saved Accounts teams and installed provisioning profiles when available, and Manual signing lists installed Xcode profiles — so signing can be configured without opening Xcode.
- **One-click HelloWorld example:** **HelloWorld example** fills the app name `HelloWorld`, a short Hello World prompt, the app icon description and turns on the free icon generator — a standard low-token demo ready for the AI builder.
- **Live agent output console:** while the agent works, a dark terminal-style **Live agent output** console appears with a pulsing LIVE badge, running mm:ss timer, event count, numbered color-coded lines and a blinking cursor showing the current activity. It streams provider/model, endpoint, request, MCP activity, the agent’s `<plan>` checklist, response size/time, Swift syntax check, validation, file list, writes and XcodeGen, and auto-scrolls; when idle it collapses to a compact last-line status and can be cleared.
- **Compiler + AI in About:** the About page states that the app is both a compiler workbench and an AI app builder, with the futuristic robot-and-Xcode artwork (`App/Resources/AboutHero.png`) fitted under the credits text.
- Opens `.xcodeproj` or `.xcworkspace`, or loads an `.iosproject` project file — creating the scaffold and Xcode project (or regenerating only a missing `.xcodeproj` from `project.yml`) when no Xcode project exists — or scans a folder for projects and `.iosproject` files.
- Lists shared schemes with `xcodebuild -list -json`.
- Supports **iPhone**, **iPad** and **Simulator** destinations.
- Shows every command and line of tool output in a live build log; **Save Log…** writes it to disk.
- Keeps each run in a timestamped output folder with the archive, IPA and generated `ExportOptions.plist`.
- No account, no telemetry, no background service.

---

## 📸 Screenshots

<p align="center">
  <img src="docs/screenshots/main.png" alt="iOS Build Assistant Build & Install progress wizard with Environment ready, step indicator Project, Build, Signing, Review and Open Project controls" width="900">
</p>

<p align="center"><sub><b>One window, one simple flow.</b> Build & Install asks one thing at a time — Project → Build → Signing → Review — with a progress indicator and a summary before building. <b>App Settings…</b>, <b>AI Settings…</b> and everything else open in place.</sub></p>

### 🆕 New iOS Project

<p align="center">
  <img src="docs/screenshots/new-project.png" alt="New iOS Project page with autosave status and Save/Load buttons, HelloWorld example filled in, Saved icons button, accepted app icon preview on dark and light backgrounds marked Accepted · saved, AI builder prompt, Agent output restoring skills/MCP and saving the icon, and Ready to create with AI status" width="860">
</p>

<p align="center"><sub><b>Create a project without Xcode.</b> Press <b>HelloWorld example</b> to fill the app name, a short HelloWorld prompt, the icon description and the free icon generator, or type your own. Set the initial version, preview and accept the app icon, and check the preview, bundle ID and scaffold folders before a single file is written. Work autosaves continuously (header shows the save time) and restores when you return or relaunch; <b>Save</b>/<b>Load</b> add named <code>.iosproject</code> files.</sub></p>

<p align="center">
  <img src="docs/screenshots/adapt-project.png" alt="Adapt Existing Project page with Create New / Adapt Existing switch, loaded AdaptDemo project showing its standard app icon, bundle ID, iOS 18+, iPhone + iPad, version 1.0.0, Swift source files and an AI change request prompt for adding a Leaderboard or changing the icon" width="900">
</p>

<p align="center"><sub><b>Adapt an existing app without starting over.</b> Switch to <b>Adapt Existing</b> (or press <b>Adapt with AI…</b> in Build &amp; Install), open the project, and describe what to add — for example a Leaderboard — or generate a replacement icon. Only new or changed Swift files are returned; originals are backed up and XcodeGen refreshes the project. <b>Apply Changes</b> writes the update, then <b>Open in Build &amp; Install</b> builds it.</sub></p>

<p align="center">
  <img src="docs/screenshots/saved-icons.png" alt="Saved app icons sheet showing a saved HelloWorld icon card with app name, description, save date and Use and delete buttons" width="760">
</p>

<p align="center"><sub><b>Accepted icons are saved for later use.</b> Choosing <b>Use icon</b> stores the icon under <code>Application Support/iOS Build Assistant/SavedIcons</code>; changing the app name, description or other settings no longer clears it, and <b>Saved icons</b> lets you reuse or delete any saved icon without generating a new one.</sub></p>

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
  <img src="docs/screenshots/app-settings.png" alt="App Settings page in the single main window showing Appearance, Developer identity with developer name and logo preview, Build behavior toggles and a collapsed Text, display and reset section" width="520">
</p>

<p align="center"><sub><b>App Settings.</b> Appearance, Developer identity (name and logo), Build behavior, and a collapsible Text, display &amp; reset section. Changes apply immediately and stay out of the way.</sub></p>

<p align="center">
  <img src="docs/screenshots/settings.png" alt="AI Settings page in dark mode showing the AI provider and model card with API key link, cached models list and saved provider/model choices" width="388">
  <img src="docs/screenshots/settings-light.png" alt="AI Settings page in light mode showing the AI provider and model card and saved provider/model choices" width="388">
</p>

<p align="center"><sub><b>AI Settings: explicit provider/model editor, cached model list with FREE/PAID badges and saved per-prompt choices.</b> Choose any provider, enter or pick a model, save its API key and press Save to add the choice to your saved list; the per-prompt picker then lets you pick exactly which provider and model each prompt uses.</sub></p>
<p align="center">
  <img src="docs/screenshots/mcp.png" alt="MCP Servers settings tab showing the built-in Context7, DeepWiki and GitHub servers with enable switches, masked token fields and Test buttons, Add server panel and how MCP is used" width="760">
</p>

<p align="center"><sub><b>MCP servers.</b> The MCP tab includes built-in Context7 (optional API key stored in the SQLite tokens table) and keyless DeepWiki (GitHub repository wiki Q&amp;A), each independently enabled or disabled, plus user-added remote Streamable HTTP servers with their own tokens. Enabled servers supply current docs to Create with AI.</sub></p>

<p align="center">
  <img src="docs/screenshots/skills.png" alt="Agent Skills settings tab showing the Reinstall Built-ins button, 6 of 8 enabled, DeepSeek Design Direction, DeepSeek Mode, DeepSeek Engineering Principles and DeepSeek Unslop with Built-in and DeepSeek only badges and Delete buttons, plus New Skill, Import and Edit actions" width="760">
</p>

<p align="center"><sub><b>Agent Skills.</b> The Skills tab manages reusable <code>SKILL.md</code> files (YAML frontmatter + Markdown instructions) stored in the <code>skills</code> table of <code>settings.sqlite3</code>. Built-in starters cover iPhone Duo &amp; Adaptive Layout, Accessibility &amp; VoiceOver and opt-in SwiftData Persistence; create, edit, import, toggle or delete skills, or invoke one with <code>/skill-id</code> in the app prompt. Agent output logs the active skills.</sub></p>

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
  <img src="docs/screenshots/help.png" alt="Built-in Help page showing the Capabilities & Services topic with extra signing and real-device signing repair notes and Version 0.72.0 (111) footer" width="620">
  <br>
  <sub>Help → iOS Build Assistant Help (⌘?) opens in the same window and covers new projects, the tool check, destinations, signing, export methods and troubleshooting.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/about.png" alt="About iOS Build Assistant showing Compiler + AI app builder, version and futuristic robot artwork" width="360">
  <br>
  <sub>About makes it clear this is a compiler workbench <b>and</b> an AI app builder, with the robot-at-Xcode artwork under the credits.</sub>
</p>

---

## 🚀 How to use

### 1. App Settings and AI Settings

**AI Settings › AI:** choose a provider (all 91 are available), optionally override the Base URL, enter or pick a model (type it, or press **Refresh Models** and use **Browse…**), enter the API key (the official **Get a … API key link** sits above the key field), optionally press **Test Token**, then press **Save**. Every saved provider/model combination appears under **Saved provider & model choices** and in the per-prompt picker. Use **All providers & API keys…** to enter keys for many providers at once; each row has a **Get key ↗** link and its own Save/Clear buttons. There is no automatic routing, no FreeLLMAPI catalog and no paid-approval flow — the model you choose for a prompt is the model that is called. Free-tier models are labelled FREE in the picker and can be filtered with **Free only** if you want to use them.

All pages open in the **same single fixed-size main window** (1100 × 880): New Project, App/AI/MCP/Skills Settings, Help and About overlay Build & Install (which stays alive underneath), so every function keeps the same window size and Command-Tab shows one iOS Build Assistant window. Open settings from the header or the app menu (**App Settings… ⌘,**, **AI Settings… ⇧⌘,**). The **AI Settings…** button on the New Project page opens the AI tab; closing settings returns to the New Project draft. **⌘W** closes the current page before the window, and Escape closes a page from its Close/Cancel button.



### Adapting an existing app

1. Open the New Project page and switch the header control from **Create New** to **Adapt Existing** — or, in Build & Install after opening a project, press **Adapt with AI…**. With a saved `.iosproject` in Build & Install, that same project is handed over.
2. Press **Open Project…** and choose an `.iosproject`, `.xcodeproj` or `.xcworkspace`. The page reads `project.yml`/the project name, the Swift files under the app source folder (the folder containing `App/ContentView.swift`) and the current `AppIcon-1024.png`. The right preview lists the app icon, bundle ID, minimum iOS, version, device support and every Swift source file.
3. Type the change in **AI change request** — for example *Add a Leaderboard screen with local high scores, keeping the existing game unchanged*. The agent gets the existing Swift sources and a strict adaptation prompt: keep the original concept and features, return only new/changed **complete** Swift files (1–8), never the `@main` entry point or project configuration, and follow the same modern SwiftUI + iPhone Duo adaptive rules. Skills, MCP mentions (`@mcp:deepwiki` etc.) and the per-prompt provider/model picker work exactly as in Create with AI.
4. Optionally change the icon: turn on **Generate a replacement icon with the free image generator**, describe it, press **Preview icon**, review it and choose **Use icon**. You can leave the prompt empty to change only the icon.
5. Press **Apply Changes**. Validation runs `swiftc -parse` on the returned files before any write; paths are checked to stay inside the app source folder. Existing files are backed up to `~/Library/Application Support/iOS Build Assistant/Backups/<project-hash>/<timestamp>/` before being replaced; new files are added. **Revert Last AI Edit** restores them and removes files created by that edit. `xcodegen generate` refreshes the `.xcodeproj` when `project.yml` exists (if it fails, all changes are rolled back from the backup). The project file (`<Name>.iosproject` in the project folder or next to it, or the file you opened) is then overwritten automatically: the original creation prompt and earlier adaptation prompts stay, the new prompt is appended to `adaptations`, and the new settings (icon, AI provider/model, skills, MCP servers, developer identity) are saved. After success the project reloads with the new file list and an **Open in Build & Install** button appears.
6. Adapt mode never touches the New Project autosave draft and never overwrites the app with a starter scaffold. Only files returned by the agent (and an accepted icon) change; everything else stays untouched.
**App Settings** — applied immediately and remembered; nothing is sent over the network:

- **Appearance** — System, Light or Dark.
- **Developer identity** — a **Developer** name field and a **Developer logo** image picker (PNG/JPG) with a square preview plus **Replace…** and **Remove** buttons. The name and normalized PNG logo (max 1024 px, transparency preserved) are stored in the SQLite settings database (logo BLOB only; no file mirror). Never in generated project files or logs. Both survive relaunch and are included in `.iosproject` drafts and the New Project auto-save.
- **Build behavior** — **Confirm before starting a build** (show the Start the build? summary alert when pressing Build; when off, Build starts immediately) and **Reveal output folder after a successful build** (open the timestamped run folder in Finder). Explanations live in hover tooltips instead of extra paragraphs.
- **Text, display &amp; reset** (collapsed by default) — **Font size** (Small, Default, Large, Extra Large) scales interface text; **Build log &amp; Agent output** sets Small/Default/Large for monospaced logs; **Reset App Settings** restores appearance, font sizes and build behaviour only — Developer identity and AI providers/models/profiles/keys are kept.

**AI Settings:**

- **Provider** — OpenAI, Anthropic, Google Gemini, OpenRouter, xAI, Groq, NVIDIA NIM, Mistral AI, DeepSeek, Together AI, Cerebras, SambaNova, Fireworks AI, Nebius AI Studio, Moonshot (Kimi), Alibaba Qwen, **Zhipu AI (Z.ai)**, **Cloudflare Workers AI**, **Cohere**, **Hugging Face Inference**, **SiliconFlow** or **Custom (OpenAI-compatible)** for local servers / proxies.
- **Base URL** — prefilled for the selected provider and editable; for custom endpoints it accepts any OpenAI-compatible URL.
- **Model** — loaded live from the provider, not guessed from a hardcoded list. Selecting a provider fetches its current models as soon as a valid token is available (stored or typed); **Load Models** reloads them and **Browse…** opens a searchable list. Only coding-capable models are listed: provider-native coding families are trusted, aggregators are filtered by known coding families, model size and catalogue descriptions, and roleplay/creative-only, tiny and non-chat models are removed (custom endpoints are not filtered). A saved model that is no longer offered is replaced from the live list with a note, and **Save** refuses a model that is not in the loaded list for built-in providers.
- **Where models come from** — clicking **Refresh Models** calls the selected provider's live `/models` endpoint (OpenAI-compatible GET /models with Bearer auth; Anthropic GET /v1/models; Google GET /v1beta/models?key=…; OpenRouter follows links.next). All returned chat/coding models are listed with FREE/PAID flags where the provider publishes them and a Code/Image/Other badge; nothing is guessed. Results are cached per provider + base URL in the SQLite settings database (settings key cache.modelCatalog.v1, mode 0600).
- **Free models** — FREE/PAID badges are shown when the provider publishes pricing/flags (OpenRouter `$0` / `:free`, NVIDIA NIM free developer catalog, Zhipu Flash/free models, SiliconFlow $0). The model picker has a **Free only** checkbox if you want to filter to free models; there is no forced free-only mode.
- **MCP tab** — two built-in servers are listed with independent enable/disable switches, both off by default (opt-in):
  - **Context7** (`https://mcp.context7.com/mcp`) with a **Context7 API key (optional)** field; saving a key stores it in the SQLite tokens table under `mcp.context7` and turns Context7 on. It also works keyless at its anonymous rate limit when enabled. When enabled it resolves the framework from the prompt (default SwiftUI) and calls `query-docs`/`get-library-docs`.
  - **DeepWiki** (`https://mcp.deepwiki.com/mcp`), free and keyless (no token field). When enabled (or mentioned with `@mcp:deepwiki`) it looks for a GitHub repository in your prompt as `owner/repo` or a `github.com/owner/repo` URL and calls `ask_wiki_question`, falling back to `read_wiki_contents`/`read_wiki_structure`; without a repository it logs a skip and continues. Requests carry no Authorization header.
  **Add server…** adds any remote Streamable HTTP MCP endpoint with a name, URL and optional token (stored as `mcp.<id>` and sent only to that server). **Test** runs MCP `initialize` + `tools/list` and reports the tools. A master toggle controls use during Create with AI. You can also select MCP servers per prompt with `@mcp:context7`, `@mcp:deepwiki` or `@mcp:<server-id>` (matched by id or name slug; explicit mentions work even when the server is off or the master toggle is off). Other servers are queried through their first search/docs/query tool that accepts a prompt. MCP results go into the system prompt as untrusted reference documentation; failures are logged in Agent output and never block generation.
- **Skills tab** — manages reusable skills in the `skills` table of `settings.sqlite3`. A skill is YAML frontmatter (`name`, `description`, `enabled`, `builtIn`) plus Markdown instructions; use **New Skill**, **Edit**, **Import…**, toggle or delete. Changes save immediately. Built-in starter skills are seeded automatically: **iPhone Duo & Adaptive Layout** (enabled, protected), **Accessibility & VoiceOver** (enabled), **SwiftData Persistence** (disabled, opt-in), **iPad Layout** (enabled, protected), **Swift & SwiftUI Architecture** (enabled, protected) and **iOS Localization** (enabled, protected). Enabled skills are injected into the agent prompt during Create with AI; invoke a skill for one generation by typing `/skill-id` in the app prompt (works even when the skill is toggled off; the `/skill-id` token is removed from the app idea). Agent output logs active skills; the New Project active-skills row shows what applies.
- **API key** — paste your own key. It is stored per provider in the `tokens` table of the protected SQLite settings database (`~/Library/Application Support/iOS Build Assistant/settings.sqlite3`, owner-only `0600`, directory `0700`), never in project files or logs. Once a token is entered, a **Test Token** button appears in the API Key panel (keyless custom endpoints show **Test Endpoint**). Use the eye button to reveal and **Clear** to remove a stored token.
- **Save** stores the non-secret provider/model/base URL and posts a change notification so an open New Project page updates immediately.

Custom endpoints work without a key for local servers such as Ollama or LM Studio. No token is needed until you actually use the AI builder or press Test Token / Test Endpoint.

### 2. Create a new project (optional)

Click **New Project…** in the header, or press **⌘N** (File › New iOS Project). This opens the New iOS Project page over Build & Install inside the same single window:

- **App name** — letters and numbers, starting with a letter, such as `MyApp`.
- **Organization identifier** — reverse-DNS, such as `com.example`; the bundle ID is derived as `com.example.MyApp`.
- **AI builder prompt** — describe the app you want, or press **HelloWorld example** to fill `HelloWorld`, a short Hello World prompt, the icon description and the free icon generator. With a configured provider the button becomes **Create with AI**; the agent returns a multi-file SwiftUI app and the app validates and writes it into the scaffold. Leave the prompt empty for the plain starter. Mention skills with `/skill-id` or `@skill-id` to apply a skill for that generation (for example `/swiftdata-persistence`), even if its Skills toggle is off. Mention MCP servers with `@mcp:server-id` or `/mcp:server-id` (for example `@mcp:context7`, `@mcp:deepwiki`, or a server's name slug) to use only those servers for that run — an explicit mention works even when the server is disabled or MCP use is off. Mentions are stripped from the app idea; the **Mention…** menu beside HelloWorld example inserts them, and the rows under the prompt show the active skills and MCP servers.
- **Agent Skills** — the **Skills** tab in Settings manages skills stored in the `skills` table of `settings.sqlite3` with YAML frontmatter (`name`, `description`, `enabled`, `builtIn`) and Markdown instructions. Create with **New Skill**, **Edit**, **Import…** an existing `SKILL.md`, toggle or delete. Ten built-ins are seeded: core **iPhone Duo & Adaptive Layout** (on, protected — cannot be deleted, always restored when missing), **Accessibility & VoiceOver** (on), **SwiftData Persistence** (off, opt-in), **iPad Layout** (on, protected — cannot be deleted, always restored when missing), **Swift & SwiftUI Architecture** (on, protected — cannot be deleted, always restored when missing) and **iOS Localization** (on, protected — cannot be deleted, always restored when missing), plus the deletable DeepSeek pack **DeepSeek Mode** (on), **DeepSeek Engineering Principles** (on), **DeepSeek Design Direction** (on) and **DeepSeek Unslop** (off, opt-in). DeepSeek pack skills carry a DeepSeek only badge and apply only when the selected provider/model is DeepSeek; Reinstall Built-ins restores deleted built-ins without overwriting edits. Enabled skills are injected into the agent system prompt; Agent output logs the active skills. The active-skills row in New Project shows which skills (and which invoked ones) apply. Core iPhone Duo adaptive rules are always in the base system prompt: no hard-coded screen sizes, size-class/geometry-driven compact and multi-column layouts, state preserved across folding/unfolding/resizing/rotation, safe-area and hinge-safe controls, adaptive navigation.
- **App icon description / free icon generator** — turn on **Generate app icon with free image generator** and describe the icon (symbol/colours, no text). Press **Preview icon**; the free, keyless Pollinations.ai image service returns artwork that is normalized to a 1024×1024 sRGB opaque PNG (alpha stripped, aspect-filled, no rounded corners or baked-in text, wordmark corner blended away) and displayed with the iOS squircle mask on dark and light backgrounds. If Pollinations fails or is rate-limited, the app automatically falls back to the free anonymous AI Horde image service — still no account, no provider key and no AI tokens; Agent output names the service used. Nothing is written yet. Choose **Use icon** to accept it and save it for later use, **Regenerate** for a new variation, or **Keep current** to skip the custom icon. Once accepted, changing the app name, icon description or any other setting keeps the icon selected; **Saved icons** in the App icon preview header lets you browse, apply or delete icons saved earlier without recreating them. Only an accepted icon is written to `Resources/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png` + `Contents.json`, and `project.yml` sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`. If no custom icon is selected, generated or supplied, the app writes its bundled standard icon (`App/Resources/DefaultAppIcon.png`, installed from `Tools/icon-master-1024.png` with `python3 Tools/make_placeholder_icon.py`) as `AppIcon-1024.png` and sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`; the clean asset-catalog fallback is used only if that bundled resource is missing. Works for both plain Create Project and Create with AI; a failed preview stops before spending AI tokens. The CLI `--create-project-icon` path validates a supplied 1024×1024 opaque PNG and falls back to the bundled default app icon with a log note if the file is not usable.
- **Agent output** — while the agent works, an animated sparkle icon and a live **Agent output** panel show the agent's `<plan>` checklist, active skills, memory context, provider/model, endpoint, syntax check/repair, validation, file list, writes and XcodeGen, plus a running timer. The prompt uses the provider and model chosen in the prompt picker; errors are shown directly with no automatic failover.
- **Device support** — iPhone, iPad or iPhone + iPad (`TARGETED_DEVICE_FAMILY` 1, 2 or `1,2`).
- **Minimum iOS** — deployment target for the generated app (default `18.0`).
- **Initial version** — semantic/Apple version string (`MAJOR.MINOR` or `MAJOR.MINOR.PATCH`, default `0.1.0`, presets `0.1.0`, `0.5.0`, `1.0.0`). Written to `MARKETING_VERSION` in `project.yml`; `CURRENT_PROJECT_VERSION` stays `1`. Invalid values block creation with a clear message.
- **Location** — parent folder; the project is created in `<location>/<AppName>`. Existing folders are refused so nothing is overwritten.
- **Save / Load** — the header buttons save the current New Project draft as a `.iosproject` JSON file (including the embedded icon preview or decision, used skills, MCP servers and AI provider/model selection — never API tokens) and load it back into the form later, restoring every field and the preview. Invalid files, unsupported values and drafts from a newer app format version are rejected with a clear message.
- **Autosave** — the header shows the continuous autosave status; work is written to `Application Support/iOS Build Assistant/Autosave.iosproject` after each change and restored when you return to New Project or relaunch the app, so you can continue later. It is cleared after a successful project creation.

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

With **Create with AI**, the agent returns a root `App/ContentView.swift` plus separate files in `Models/`, `Views/`, `Components/` and `Store/` using modern iOS 18 SwiftUI (`@Observable`, `@State`/`@Bindable`, `NavigationStack`, `ContentUnavailableView`, etc.). Model lists are live from the provider and limited to coding-capable models; the agent is asked for plain-text `===FILE: path===` / `===END FILE===` blocks rather than JSON, so Swift quotes and newlines need no escaping. The parser also accepts fenced Markdown file sections and JSON (with control-character, trailing-comma, alternate-key and fenced/prose repairs) as fallbacks. The app validates every path (Swift files only, no traversal, no second `@main`, at least four files and uses the scaffold folders), runs a `swiftc -parse` syntax check (a syntax error becomes a repair turn with the compiler message, and a pass is logged), writes the files, runs `xcodegen generate` and loads the new project. The system prompt asks for a short `<plan>…</plan>` checklist before the files (screens, models, state and files); it is shown in Agent output and never saved. **Agent memory** (AI Settings › Agent memory) adds your free-form preferences/notes plus short summaries of recent successful apps to the prompt while never sending source files or API tokens. If the selected model runs out of free tokens, is unavailable, rate-limited, returns a server error or keeps producing unusable output, the **free quota router** logs the failure, marks the exhausted model/provider with a reset time, and automatically retries the next free model with tokens — then free models on another free-tier provider with a saved key when the current provider has no free tokens left. If a response is still unusable, the Agent output records the detailed reason and a short preview and the app retries once with a correction prompt requesting the file-block format. AI-generated code is model output — review it and build it in Build & Install.

The plain starter begins at version `0.1.0` (build 1). **Create Project** writes the scaffold, `project.yml` and `.gitignore`, runs `xcodegen generate`, creates a shared scheme, closes the page and loads the new `.xcodeproj` into Build & Install.

XcodeGen is required only to create or regenerate projects — it is not needed to build existing apps. If it is missing, the preview panel shows an **Install** action when Homebrew is available. Full Xcode and the iOS SDK are still required to compile the generated app.

### 3. Build setup wizard

Build & Install opens with a calm, single-card **progress wizard**. The Environment status line at the top shows **Environment ready** (green check) or **Setup needed**; use the chevron to expand required/optional tool details and the refresh button to recheck. Below it a progress indicator shows the steps: **Project → Build → Signing → Review** (Simulator skips Signing and shows three steps). Only the current step is shown; **Back** and **Continue** move through the flow.

1. **Project** — **Open Project…** chooses an `.iosproject`, `.xcodeproj` or `.xcworkspace`; **Scan Folder…** finds projects and `.iosproject` files in a folder and lets you pick one when there are several. Loading an `.iosproject` when no Xcode project exists creates the scaffold/approved icon and Xcode project, regenerates only a missing `.xcodeproj` when `project.yml` and sources exist, and refuses an unrelated folder untouched. The saved AI prompt is never run automatically. Pick the shared scheme; once schemes load the wizard continues to Build.
2. **Build** — **Configuration** (Release default, or Debug), **Minimum iOS** (passed as `IPHONEOS_DEPLOYMENT_TARGET`, default `18.0`) and **Destination**: iPhone or iPad (`generic/platform=iOS`) or Simulator (`generic/platform=iOS Simulator`, no signing).
3. **Signing & export** (device builds only; skipped for Simulator) — **Automatic** uses the project team and adds `-allowProvisioningUpdates`; when Team ID is blank it fills from teams saved in **Xcode Settings › Accounts** and installed profiles, and the **Xcode** menu lets you choose another team. **Manual** lists installed profiles and offers **Choose File…** for an external `.mobileprovision`; choosing a profile fills the Team ID. **Export method** is Development, Ad Hoc or App Store Connect with a one-line reminder under the picker.

   **What signing changes with the export method.** Simulator builds need no signing; iPhone/iPad builds are always signed, and the same signing choice is used for the archive and the exported `.ipa`. **Automatic** is not a certificate type — it lets Xcode pick and, with `-allowProvisioningUpdates`, create or update the certificate and provisioning profile for your Team ID and the chosen export method. **Manual** only changes how they are selected: your Archive profile is passed as `PROVISIONING_PROFILE_SPECIFIER` and your Export profile is mapped into the export options.

   | Export method | Certificate | Provisioning profile | Device list | Use it for |
   | :--- | :--- | :--- | :--- | :--- |
   | **Development** | Apple Development | Development profile | Only devices registered in your developer account | Testing directly on your own registered devices (installs directly from this app) |
   | **Ad Hoc** | Apple Distribution | Ad hoc profile | Must include each device's UDID | Distributing to a limited set of registered devices outside the App Store |
   | **App Store Connect** | Apple Distribution | App Store distribution profile | None | TestFlight / App Store submission; produces an `.ipa` and cannot be installed directly from this app |
4. **Output, install and build** — choose the **output folder** (default `build/` next to the project), toggle **Install after build** and pick the device/simulator, then review the **YOUR CHOICES** summary (Project, Build, Signing, Output) and press **Build**. When Confirm before starting a build is on a short summary alert confirms first; when off, Build starts immediately.
   - **Simulator:** pick an available simulator; after building the app boots the chosen simulator first, opens Simulator (Xcode 26 and earlier) or Device Hub focused on that device via `devices://device/open?id=<udid>` (Xcode 27+), installs with `simctl` and launches the app.
   - **iPhone / iPad:** pick a paired device detected by `devicectl`; after exporting the `.ipa`, the app installs its app bundle with `devicectl`.
   - **App Store Connect** exports do not offer direct installation.

### 4. Build log and results

After starting, the window switches to the **Build Log** (with your choices in the header and a **Change setup** button to return to the wizard). Every `xcodebuild`, `simctl` and `devicectl` command is shown with its arguments; **Save Log…** exports the text and **Show Output** opens the run folder in Finder. When the build and any requested install finish successfully, the app automatically returns to the main Project step with a completion banner offering **New iOS App**, **Adapt this App**, **Show Output** and **View Build Log**; failures stay on the log for review.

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
    E -->|Simulator| F[simctl boot · open Simulator / Device Hub · install · launch]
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

The script regenerates the project, builds an Apple Silicon (arm64) Release app (`ARCHS=arm64`, verified arm64-only with `lipo`), verifies the ad-hoc signature, stages the app with an Applications symlink and volume icon, and creates and verifies:

```text
dist/iOS-Build-Assistant-0.72.0.dmg
```

### Build an Intel (x86_64) or universal version

The checked-in project sets `ARCHS: arm64`, so `make_dmg.sh` and normal Xcode builds produce **Apple Silicon only** by default. On a toolchain whose macOS SDK still includes x86_64 (verified with Xcode 27.2) you can build an Intel or universal app locally by overriding `ARCHS` — command-line build settings take precedence over `project.yml`.

**One-off Intel app build with `xcodebuild`:**

```bash
xcodegen generate
xcodebuild -project IOSBuildAssistant.xcodeproj \
  -scheme IOSBuildAssistant -configuration Release \
  -destination 'generic/platform=macOS' \
  -derivedDataPath .build-intel \
  ARCHS=x86_64 ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY=- build
lipo -archs ".build-intel/Build/Products/Release/iOS Build Assistant.app/Contents/MacOS/iOS Build Assistant"
# → x86_64
```

**Intel DMG (keeps the Apple Silicon DMG untouched):**

```bash
IOS_BUILD_ASSISTANT_ARCHS=x86_64 \
IOS_BUILD_ASSISTANT_DMG_SUFFIX=-intel \
./scripts/make_dmg.sh
# → dist/iOS-Build-Assistant-0.20.0-intel.dmg (Intel x86_64 only)
```

**Universal DMG (Apple Silicon + Intel in one app):**

```bash
IOS_BUILD_ASSISTANT_ARCHS="arm64 x86_64" \
IOS_BUILD_ASSISTANT_DMG_SUFFIX=-universal \
./scripts/make_dmg.sh
# → dist/iOS-Build-Assistant-0.20.0-universal.dmg
```

`make_dmg.sh` still regenerates the project, verifies the ad-hoc signature and checks with `lipo -archs` that the app contains exactly the requested architecture(s) before packaging. Intel builds need an Xcode/SDK version that still ships the x86_64 macOS slices; on Xcode versions that dropped Intel support, only arm64 is available. Intel Macs need macOS 14 or newer to run the app. In Xcode’s GUI you can do the same by setting **Build Settings → Architectures → ARCHS** to `x86_64` (or `arm64 x86_64`) before archiving.

### Regenerate artwork

```bash
python3 Tools/make_icon.py      # app icon (tool icon + macOS iconset)
python3 Tools/make_placeholder_icon.py  # install the standard fallback icon from Tools/icon-master-1024.png (App/Resources/DefaultAppIcon.png)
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

The profile/model-cache/tier test is a standalone Swift executable with a mock HTTP layer; it verifies the SQLite settings database (owner-only 0600 permissions, string/bool/BLOB round-trips, remove/keys, AISettingsStore persistence), saved provider/model profiles (load/seed/upsert/dedupe/remove, key status and validation, free and paid choices coexisting), SQLite tokens table (save/read/clear, legacy ai-tokens.json import/verify/removal, no legacy file recreated), SQLite skills table (built-ins, legacy SKILL.md import and folder removal, create/toggle/delete/import), SQLite model-list cache (provider + base URL, all models with free flags/category, stale age, reset, legacy model-cache.json import/removal), free-tier token alert policy, tier-switch options/exhaustion classification (402/429 vs 401, paid/free/keyless tiers, no-token and already-tried exclusions), mock `/models` fetch saving to cache, model categories, settings validation and API key links for all 90 non-Custom providers:

```bash
swiftc -swift-version 5 -O -lsqlite3 -o "$TMPDIR/profile_tests" \
  Tests/quota_tests.swift App/AIProvider.swift App/SettingsDatabase.swift App/ModelCatalogCache.swift App/ModelCatalog.swift App/AIProfiles.swift App/SkillsStore.swift App/TierSwitch.swift App/AppPermissions.swift App/AppleCapabilities.swift App/AppIconGenerator.swift App/ProjectFileStore.swift App/SavedIconStore.swift App/ProjectContextCache.swift App/CodexCLI.swift App/CodexOAuth.swift App/ExternalAgents.swift App/ExternalAgentRunner.swift
"$TMPDIR/profile_tests"
```

The new-project test creates a starter through the same headless hook, checks validation, shared scheme and files, verifies the bundled default app icon is written when no custom icon is supplied and builds the generated app, then creates a second project with a generated 1024 PNG icon and verifies `AppIcon.appiconset` and its asset-catalog compile. It also creates a project with a custom `--version`, and verifies project-file loading: an `.iosproject` with no Xcode project creates the scaffold/icon/project, a project file inside an existing folder is kept, a `project.yml` folder with a deleted `.xcodeproj` is regenerated without overwriting sources, an unrelated existing folder is refused, and direct `.xcodeproj` loading works:

```bash
python3 Tests/new_project.py '.build/Build/Products/Debug/iOS Build Assistant.app'
```

You can also create a project directly from Terminal using the app's hook:

```bash
APP='.build/Build/Products/Debug/iOS Build Assistant.app'
"$APP/Contents/MacOS/iOS Build Assistant" --create-project MyApp com.example 18.0 ~/Developer 'iPhone + iPad'
```

Add an optional initial version after the existing arguments (existing calls are unchanged) — `--version 1.2.3` writes `MARKETING_VERSION` and keeps build 1:

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --create-project MyApp com.example 18.0 ~/Developer 'iPhone + iPad' --version 1.2.3
```

Open or materialize a saved `.iosproject` file headlessly too (creates the scaffold and Xcode project, or regenerates a missing `.xcodeproj` from `project.yml`):

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --materialize-draft ~/Developer/MyApp.iosproject
```

To test the app-icon write path from Terminal, pass an opaque 1024×1024 PNG with `--create-project-icon`; it writes `AppIcon.appiconset` and sets `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` (an invalid supplied file falls back to the bundled default app icon):

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --create-project-icon MyApp com.example 18.0 ~/Developer 'iPhone + iPad' ~/icon.png --version 1.0.0
```

Apple capabilities can be added from the CLI with repeatable `--capability <id>` flags; run `--list-capabilities` to see ids such as `iCloud`, `appGroups`, `healthKit`, `widgets`, `liveActivities`, `camera` and `faceID`:

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --list-capabilities
"$APP/Contents/MacOS/iOS Build Assistant" --create-project MyApp com.example 18.0 ~/Developer 'iPhone + iPad' --capability iCloud --capability appGroups --capability widgets
```

After configuring a provider in Settings, use the coding agent from Terminal. It reads the same saved provider/model, SQLite tokens table and SQLite skills table as the GUI; enabled skills are injected automatically. Append `--skill <id>` to apply a specific skill and `--version` to set the project version:

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --agent-create MyApp com.example 18.0 ~/Developer 'iPhone + iPad' \
  'A cheerful Hello World app with a colorful gradient, a waving hand symbol and a friendly greeting that cycles through languages.' \
  --version 1.0.0 --skill accessibility-voiceover
```

Manage Agent Skills from Terminal too: `--print-skills` lists each skill's id, enabled state, built-in/custom origin, name and description; `--import-skill <path>` imports a `SKILL.md` into `~/Library/Application Support/iOS Build Assistant/Skills/`:

```bash
"$APP/Contents/MacOS/iOS Build Assistant" --print-skills
"$APP/Contents/MacOS/iOS Build Assistant" --import-skill ~/Downloads/my-skill/SKILL.md
```

The agent reads the same saved provider/model and SQLite tokens table as the GUI, writes the multi-file SwiftUI app into the scaffold folders, prints live progress lines as it works and prints the generated file list. `--print-ai` shows the configured provider, base URL, model, token fingerprint, token-file path and permissions (never the key itself). The **Test Token** / **Test Endpoint** button and the agent are verified against a local mock OpenAI-compatible server; real calls go only to the provider you configure.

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
  Resources/DefaultAppIcon.png bundled standard 1024×1024 app icon (same artwork as Tools/icon-master-1024.png) used when no custom icon is supplied
  Resources/AboutHero.png futuristic About page artwork shown under the credits text
  ProjectDraft.swift  .iosproject save/load model (fields, icon preview, skills/MCP/AI snapshots, schema validation) and continuous autosave store
  ProjectFileLoader.swift opens .xcodeproj/.xcworkspace or materializes a missing Xcode project from an .iosproject file
  AIProvider.swift    provider catalog, AI settings store, token store, HTTP client
  SettingsDatabase.swift SQLite3 settings database (settings + tokens tables, 0600, legacy migration)
  ScreenAwake.swift   IOKit no-display-sleep power assertion while an AI run is in progress
  TierSwitch.swift    free-tier exhaustion detection + valid tier switch options/tier labels
  AppPermissions.swift 34-type iOS SDK permission catalog, prompt + Swift source API detection, Info.plist usage descriptions, project inspection and agent guidance
  ProjectFileStore.swift projects + project_files BLOB storage, save/update/delete/sync/materialize, scan and import
  ProjectPickerSheet.swift database-backed Open Project picker with delete and Import from Disk
  ProjectContextCache.swift project-context.md digest cache, compact source selection, NEED_FILES parsing
  CodexCLI.swift Codex CLI detection/status + read-only codex exec runner (Codex CLI local provider)
  ExternalAgents.swift External Agent profiles (CLI/ACP/HTTP), external_agents SQLite CRUD, built-in seeding and agent.<id> token helpers
  ExternalAgentRunner.swift CLI subprocess, ACP JSON-RPC stdio and HTTP/SSE runner + Test Connection
  ExternalAgentsSettingsView.swift Settings → External Agents tab (create/edit/duplicate/toggle/test/delete)
  CodexOAuth.swift Agent Zero-style ChatGPT subscription device-code OAuth, token refresh, Codex Responses API client, model list and 5h/weekly usage parser
  PermissionPickerView.swift checkbox grid for selecting permissions to implement; persisted in SQLite
  TierSwitchSheet.swift dropdown sheet asking which tier to switch to when a free tier runs out
  LegacySettingsMigration.swift startup migration/removal of legacy setting files into SQLite
  ModelCatalog.swift  live provider model lists, auth/pagination, filters/defaults
  ModelCatalogCache.swift model-list cache stored in SQLite settings table key cache.modelCatalog.v1
  AIProfiles.swift    saved provider/model choices (AIProfile, AIProfileStore) used by the per-prompt picker
  SkillsStore.swift   skills table in SQLite, legacy SKILL.md import, built-in starter skills, /skill invocation, agent prompt section
  SkillsSettingsView.swift Skills tab: create, edit, import, toggle and delete Agent Skills
  MCPServers.swift    MCP config store (built-in Context7 + DeepWiki), Streamable HTTP JSON-RPC/SSE client, Context7 + DeepWiki context providers
  MCPSettingsView.swift MCP Servers tab: built-in Context7/DeepWiki enable switches, Context7 API-key field, add/test/remove servers
  AppIconGenerator.swift free Pollinations icon generation, AI Horde free fallback, iOS 26 opaque 1024 PNG normalization, AppIcon validation, Contents.json
  SavedIconStore.swift used app icons saved for later reuse (browse/apply/delete)
  AgentMemoryStore.swift user notes + recent successful app summaries stored in SQLite for the coding agent
  DeveloperIdentityStore.swift developer name + Developer logo BLOB in SQLite settings (legacy PNG imported/removed) and draft snapshots
  ProjectBackupStore.swift app-managed Edit with AI / Fix with AI backups (Application Support/Backups/<project-hash>/<timestamp>/) + 1-click revert
  AgentLiveConsoleView.swift dark terminal-style live agent console used by Fix with AI
  ProjectAdapter.swift loads an existing project, applies incremental AI Swift changes + icon with backups/rollback
  UpdateChecker.swift GitHub latest-release check, version comparison, DMG download link and Check for Updates menu flow
  CodingAgent.swift   system prompt (incl. iPhone Duo adaptive rules + skills), file-block/JSON parsing, validation, multi-file output
  SettingsView.swift  App/AI/MCP/Skills settings page (appearance, fonts, behaviour, provider, model, BYOK key)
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
  quota_tests.swift   SQLite settings/tokens + profile/model-cache/key-link/validation tests
  new_project.py      project creation + standard-icon fallback + generated starter/icon build + custom --version test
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
- **BYOK tokens are stored per provider in the protected settings SQLite database** (`settings.sqlite3`, tokens table, owner-only `0600`, directory `0700`) at `~/Library/Application Support/iOS Build Assistant/`. No separate token file is kept; the database is readable and writable by this app, never written to project files, logs or the README, and is not encrypted at rest. Custom OpenAI-compatible endpoints may be used without a token for local servers.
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
