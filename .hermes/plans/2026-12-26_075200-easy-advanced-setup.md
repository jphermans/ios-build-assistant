# Easy & Advanced Setup in One App — Implementation Plan

> **Status:** PLAN ONLY — no code has been changed. Ready to execute after approval.
> **For Hermes:** Use `subagent-driven-development` when implementing, task by task.

**Goal:** Add a single, switchable **Easy (Beginner)** / **Advanced (Experienced)** experience mode to iOS Build Assistant: Easy hides technical options and uses safe defaults, Advanced exposes the complete existing toolset plus extra build/agent tweaks.

**Architecture:** One app binary, one project library, one `settings.sqlite3`. The mode is a UI/policy lens (`AppExperienceMode`) that shows or hides existing controls through a tested policy object; it never deletes data, settings, or model/agent configuration. Advanced mode adds a new **Build** settings area for extra build knobs.

**Tech Stack:** SwiftUI (macOS), SQLite settings database, existing `AppPreferencesHost`, `SettingsView`, `NewProjectView`, `BuilderView`, `Pipeline`/`BuildRequest`, `App/Theme` model.

---

## 1. Current state (what was inspected)

- The app already follows “Simple by Default, Pro When Needed”:
  - `NewProjectView` has a collapsed **Advanced options — optional** section with summary pills for Skills, MCP Servers, Capabilities and Swift Packages (`App/NewProjectView.swift:922`).
  - `SettingsView` has nine tabs: **App, AI, MCP, Terminal, Skills, External Agents, Automation, Tools, Publish** (`App/SettingsView.swift:8`).
  - App settings already tuck text/log font size and reset controls inside a collapsed **Text, display & reset** drawer (`SettingsView.swift:456`).
  - `BuilderView` has a 3–4 step wizard (Open project, Choose the build, Sign/Export for devices, Review/Build) with many advanced controls in the header and quick-action row.
  - Help already has a plain-language manual and visual-guide pages; `00-start-here.md` is written for non-programmers.
- There is **no global Easy/Advanced mode**: settings, tabs, drawers and build controls are either always visible or only locally collapsed.
- 83 `SettingsDatabase` reads/writes exist across the app, so the underlying data model is already reusable for both modes.
- No existing functionality or accessibility identifiers/labels may be removed (project invariant).

## 2. Recommended UX

### 2.1 First-run / Mode chooser
- On first launch after this update (and on fresh installs), show a one-time **“How do you want to start?”** card in Build & Install (or sheet):
  - **Easy — Beginner** (recommended for new users): “Only the essentials. I’ll pick good defaults for signing, schemes and advanced build options.”
  - **Advanced — Experienced**: “Show every setting, build override, agent tool and integration.”
  - Footer: “You can switch anytime in Settings → App → Setup mode.”
- Until the user chooses, keep **all existing controls visible** (safe upgrade for existing users); after choosing, persist the mode. Choosing Advanced keeps today’s UI exactly.
- Persist in SQLite: key `app.experience.mode.v1`, values `easy` / `advanced`. No new settings file in Application Support.

### 2.2 Easy mode (beginner lens)
**Header / navigation**
- Keep primary actions: **Start**, **New Project…**, **Pull from GitHub…**, **Settings & Help**, **Edit with AI…**, **Push to GitHub…** when a project is loaded.
- Hide clutter in toolbars and quick-action rows; keep **Save Build Log…**, **Fix with AI** (when available), **Change setup**, **Run Tests** only when tests are enabled, and essential Simulator actions (Screenshot, Simulate Event, Reset App).
- **Settings & Help** menu only shows App Settings, AI Settings, Help, update notice.

**New Project**
- Show only the main steps: App details and prompt → AI key/provider → Target (simple choices) → Review.
- Keep: app name, prompt, icon generation/upload, reference image if it is already simple, core AI provider/key/model.
- Hide/collapse with an “Advanced options” link to switch mode:
  - organization/bundle prefix (keep under identity drawer with default `com.example`),
  - minimum iOS version, initial version (use defaults 18.0 / 0.1.0),
  - unit-test toggle (default off for Easy),
  - review-plan/plan-only toggles (defaults: plan review on, plan-only off),
  - steering field,
  - Skills, MCP Servers, Swift Packages, capabilities/permission checklist, Extra signing,
  - custom slash-command expansion details.
- Device support: default to **iPhone** (or iPhone + iPad if the prompt implies iPad); show the simple picker only if advanced.
- Review screen shows a short plain-language checklist; technical “YOUR CHOICES” facts hidden in Easy.

**Build & Install**
- Project step: keep project picker, scheme auto-selected via `SchemeResolver`; hide manual scheme picker/reload unless the user opens “Advanced build options”.
- Build settings step in Easy:
  - one simple choice: **Run on Simulator** or **Install on my iPhone/iPad**;
  - configuration forced to Release for device and Debug for Simulator when fast build is appropriate;
  - minimum iOS version, manual profiles, export method, extra signing, fast-debug toggle hidden;
  - “Show advanced build options” button switches to Advanced or reveals the existing panels temporarily (recommend switching mode with a confirmation).
- Keep Build, Fix with AI, Save Build Log, error classification, completion card’s main actions and Help.
- Hide Diagnostics/Verify UI/Timeline/Agent Data/Initialize Git from Easy unless they are needed for the current result (Fix with AI failure flow stays).

**Settings**
- Visible tabs in Easy: **App**, **AI**, **Publish** (optional decision below).
- App tab: keep **Appearance**, **Theme**, **Developer identity**, **simple behavior toggles**, and a compact **Text size** picker; hide log font size and reset advanced controls behind a drawer only in Advanced.
- AI tab: keep **Provider**, **API key**, **Model**, **Test**, **Save**; hide OpenAI-compatible providers, fallback chain, multi-profile management, Codex advanced login/usage details and model-type filters unless Advanced (Codex CLI provider can remain as a simple provider if configured).
- Publish tab: keep a single guided **App Store Connect API key** card and “Upload finished IPA to TestFlight” explanation; hide metadata.json/screenshot listing upload and advanced export details unless Advanced.
- Hide **MCP, Terminal, Skills, External Agents, Automation, Tools** tabs in Easy. Replace the tab bar with a small info card: “Advanced settings are hidden in Easy mode. Switch to Advanced to configure MCP servers, terminal access, hooks, permission rules and agent tools.”
- Footer has a persistent **“Switch to Advanced…”** link.

### 2.3 Advanced mode (experienced lens)
- Keep **every current screen/control and accessibility label/identifier unchanged**.
- Show all nine Settings tabs and the full New Project advanced drawer.
- Add a new **Settings → Build** tab (Advanced only) with extra tweaks that are currently hard-coded or scattered, for example:
  - **Build behavior:** default configuration, clean build before build, parallel jobs / `-jobs` count, `-quiet` xcodebuild output, keep `.xcresult`, build timeout.
  - **DerivedData:** per-run managed (current) / shared Xcode DerivedData / custom path; keep existing isolation default.
  - **Extra xcodebuild settings:** per-project non-secret `KEY=VALUE` overrides and extra arguments, stored in SQLite keyed by project path (never written into `project.yml` without explicit opt-in); sanitized argument array, no shell interpolation.
  - **Environment:** non-secret build environment variables; secret-looking keys rejected/omitted and never logged.
  - **Project defaults:** preferred scheme resolver behavior, default simulator device, keep Simulator open after build, auto-reload project files from disk.
  - **Advanced agent/automation shortcuts:** deep links to existing Automation (permission rules, hooks, slash commands), Tools (Doctor, presets, MCP prompts, source cleanup) and verification settings; no duplication of existing controls.
- This satisfies “more settings to tweak” without breaking the simple path.

### 2.4 Switching behavior
- Switching is immediate and non-destructive. Hidden settings keep their stored values and continue to apply (e.g. a manual scheme or export method set in Advanced stays active when switching to Easy until changed or auto-defaulted).
- In Easy, advanced-only values that affect a build are surfaced in plain language only if they differ from defaults (e.g. “Custom build options are active — switch to Advanced to review”).
- Mode is app-wide, not per project.
- Optional: `Advanced` indicator in Settings header; no visual redesign of existing screens.

## 3. Implementation approach

### 3.1 New experience model
Create `App/AppExperience.swift`:

```swift
enum AppExperienceMode: String, Codable, CaseIterable, Identifiable {
    case easy
    case advanced
}

@MainActor final class AppExperienceModel: ObservableObject {
    static let shared = AppExperienceModel()
    static let storageKey = "app.experience.mode.v1"
    @Published var mode: AppExperienceMode
    @Published var hasChosenMode: Bool
    // load/save via SettingsDatabase; hasChosenMode = SettingsDatabase.string(forKey:) != nil
}

struct AppExperiencePolicy {
    let mode: AppExperienceMode
    var isAdvanced: Bool { mode == .advanced }
    var settingsTabs: [SettingsTab] { ... }
    var showsNewProjectAdvancedOptions: Bool { ... }
    var showsManualSchemePicker: Bool { ... }
    var showsSigningStep: Bool { ... }
    var showsBuildAdvancedFields: Bool { ... }
    var showsQuickAction: (QuickActionKind) -> Bool { ... }
}
```

- Inject `.appExperienceMode` and `.isAdvancedExperience` through `AppPreferencesHost` (or a sibling host) so every view can read it without globals in view state.
- Keep policy pure/unit-testable; views ask the policy rather than scattering `if mode == .advanced` checks.

### 3.2 Files likely to change
- Create: `App/AppExperience.swift`, `App/ExperienceModeChooserView.swift` (or inline card), `App/BuildAdvancedSettings.swift`, `App/BuildSettingsView.swift`, `App/Resources/HelpDocs/26-easy-and-advanced.md`, diagram entry in `App/HelpDiagrams.swift`.
- Modify:
  - `App/AppPreferences.swift` — inject experience environment values in `AppPreferencesHost`.
  - `App/SettingsView.swift` — filtered tab bar, Easy panels, mode switch card, chooser trigger; new `.build` tab if added to `SettingsTab`.
  - `App/BuilderView.swift` — gate wizard steps/fields/quick actions via `AppExperiencePolicy`; pass advanced build settings into `BuildRequest`; plain-language summary adjustments.
  - `App/NewProjectView.swift` — hide advanced drawers/fields in Easy; defaults; “Advanced options” switch link.
  - `App/Pipeline.swift` — add optional advanced build settings fields to `BuildRequest`; apply sanitized extra xcodebuild args/settings, clean build, jobs/quiet, DerivedData strategy; never shell-inject.
  - `App/Main.swift` / launch hooks if a CLI/demo flag is useful for screenshots (`--show-experience-mode` etc.; optional).
  - `App/HelpView.swift` / `HelpDiagrams.swift` / HelpDocs — new topic + visual guide page per the standing PDF rule.
  - `README.md`, `CHANGELOG.md`, `docs/index.html`, `docs/banner.png`, `docs/screenshots/*` — version/notes/screenshots.
  - `Tests/quota_tests.swift` — targeted tests only (do not run the full suite unless requested): mode persistence, policy visibility matrix, tab filtering, build advanced argument sanitization, default values.
- Likely `project.yml` + `AppWindows.swift` + `AppIconGenerator.swift` + `Tools/make_banner.py` for the release version bump: **1.1.0 (152)** (minor feature).

### 3.3 Task breakdown
1. **Model + policy**
   - Add `AppExperienceMode`, `AppExperienceModel`, `AppExperiencePolicy`, environment values.
   - Persist `app.experience.mode.v1`; preserve database when absent.
   - Unit tests: default with no key, save/load roundtrip, policy lists tabs/fields for easy vs advanced.
2. **First-run chooser**
   - Show one-time chooser card when `hasChosenMode == false`; Easy recommended; Advanced available; no controls removed until selected.
   - Add “Setup mode” panel in Settings → App with two cards and accessibility labels.
3. **Settings gating**
   - Filter tabs in Easy; update `selectedTab` fallback when switching to Easy (e.g. if on MCP, switch to App/AI).
   - Wrap advanced panels; keep existing IDs/labels in Advanced unchanged.
   - Add Easy “Advanced settings hidden” card with switch link.
4. **New Project gating**
   - Wrap `advancedOptionsSection`, targetPanel fields, AI plan/tests/steering controls, packages/capabilities/extra signing.
   - Ensure Easy creates valid defaults (organization `com.example`, minimum `18.0`, version `0.1.0`, iPhone/Universal policy, tests off, plan review on).
5. **Builder gating**
   - Easy wizard hides scheme picker/config/minimum/signing/export details; default scheme via `SchemeResolver`, simulator/device simple choice, Release/Debug auto-selection.
   - Hide nonessential quick actions; keep Save Build Log, Simulate Event, Reset App, Screenshot, Edit with AI, Fix with AI, Change setup.
   - Ensure build failure flows and completion card still work in Easy.
6. **Advanced Build settings**
   - Add `BuildAdvancedSettings` Codable stored in SQLite (app defaults + per-project overrides).
   - New Settings → Build tab: clean build, quiet/jobs, extra args (`[String]` sanitized), extra settings lines (`KEY=VALUE`, validate key/value; reject secrets), DerivedData mode, timeout, default simulator, keep Simulator open.
   - Wire only when Advanced or non-default; values must be safely passed as argument arrays to `Process`/`xcodebuild`; no shell interpolation.
7. **Help / docs / diagram (standing rule)**
   - Add plain-language topic “Easy and Advanced setup” explaining the two modes, what is hidden, how to switch, and that nothing is lost.
   - Add Excalidraw-style visual guide page (16+/17th diagram) before the topic; verify PDF layout visually once.
   - Update README, CHANGELOG, website, screenshots; bump 1.1.0.
8. **Targeted verification**
   - Compile Debug; run only new/targeted tests (policy, persistence, sanitization) and one targeted build/smoke check—no full suite unless requested.
   - Screenshot Easy and Advanced modes; verify all advanced controls still present in Advanced and existing identifiers unchanged.
   - Reset/retain test: advanced values kept after Easy → Advanced switch.

## 4. Validation checklist
- Fresh launch shows chooser; choosing Easy hides advanced only; choosing Advanced matches current UI 1:1.
- Existing settings, API keys, MCP configs, projects and build results survive switching both directions.
- Easy can create a project, build on Simulator, edit with AI, fix an error and save a build log without seeing advanced controls.
- Advanced exposes every previous control plus the new Build tweaks; no accessibility identifier/label removed.
- Extra build args/settings are escaped as argv, not passed through a shell; secret-looking values rejected or redacted.
- Help topic + visual guide page render in Complete Help PDF; README/website/version guard pass.

## 5. Risks / tradeoffs / open questions
- **Hiding vs removing:** only hide in Easy; never delete settings or move data out of SQLite. Easy mode must not reset advanced choices.
- **Existing users:** show chooser once; default to Advanced if they do not choose, so nothing disappears unexpectedly.
- **Power-user escape hatch:** always show “Switch to Advanced…” in Settings and near hidden options; keep Easy honest about active non-default settings.
- **Open questions for approval:**
  1. Should Easy include **Publish** (App Store Connect key) or hide it until Advanced?
  2. Should Easy hide **GitHub Push/Pull** or keep both as primary actions?
  3. Should the chooser default to Easy for fresh installs and Advanced for existing settings databases, or use the one-time chooser for both?
  4. Is the new **Build** tab desired, or should extra tweaks live inside the existing Advanced panels?
  5. Should Easy auto-enable unit tests for new projects or default them off?
