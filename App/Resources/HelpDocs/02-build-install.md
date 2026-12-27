---
id: build-install
title: Build & Install
subtitle: From project folder to installed app in four short steps.
icon: hammer
category: Getting started
order: 2
---

## Start Here — clear paths from the first screen

When no project is loaded, Build & Install shows a welcoming **Start Here** hub instead of an empty wizard:

1. **Create a New iOS App with AI** — the highlighted action. Opens the New Project wizard with the AI builder.
2. **Open an Existing Project** — **Open Project Library…** lists projects saved in `settings.sqlite3`; **Open File…** opens an `.iosproject`, `.xcodeproj` or `.xcworkspace`; **Import Folder…** adds a folder or project from disk. The **Recent Projects** list below shows up to three recently used apps for one-click resume, each with a framework badge (SwiftUI, WebView or Capacitor). Deleting, duplicating, archiving, pinning or retagging a project in the picker refreshes Recent Projects immediately (and when the picker closes), so removed projects disappear without relaunching.
3. **Pull from GitHub** — clone a public repository or pull a private one you can access, then open it in Build & Install.
4. **Devices & Simulators** — inspect simulators and paired devices, boot or erase a Simulator, uninstall an app or stream live logs.

The header stays small too: **New Project…**, **Pull from GitHub…** and a single **Settings & Help** menu (App Settings, AI Settings, Help, and an update when one is available). With a project loaded, **Edit with AI…** and **Push to GitHub…** join the project row.

The working folder is only materialized on disk when XcodeGen or xcodebuild need real files. Closing the app does not delete your database copy. Deleting a project from the library asks whether to also delete the working folder on disk — choose **Remove from Database Only** to keep the files or **Delete Project and Folder** to remove both.

## Shipping a build

When the destination is a real device and the export method is **App Store Connect**, the Output & Install step offers **Upload to TestFlight after export** (once your App Store Connect API key is saved in Settings › Publish). After a successful Simulator install, the Build Log header and bottom bar show **Screenshot**, **Edit with AI from Screenshot…**, **App Data**, **Reset App**, **Simulate Event…** and **Verify UI** quick actions next to **Show Output**. See **Publish to TestFlight & App Store** for the full walkthrough.

### Send a Simulator screenshot to Edit with AI

After a Simulator build, press **Edit with AI from Screenshot…** next to **Screenshot** in the Build Log header or bottom bar — or in the **Build complete — your app is ready** card. The app:

1. Captures a fresh PNG from the active Simulator into the build's output folder (with the existing multi-display `--display=primary` fallback). If the simulator was shut down, it reuses the last captured screenshot in that folder.
2. Opens **Edit with AI** for the loaded project.
3. Loads the normalized screenshot (max 1568 px) into the **Reference screenshot** slot on the **Change** step and focuses the **AI change request** field so you can type the visual adjustment — for example “Make the cards more compact and improve contrast in dark mode”.

Leave the prompt empty to use the default visual-polish instruction, or edit/remove the screenshot in the Change step. The screenshot is sent to a vision-capable model as multimodal input together with the existing Swift source files; existing features are preserved and only changed files are written. See **Edit with AI** for the full screenshot workflow and model requirements.

### Swift source check before building

Before each build, iOS Build Assistant checks which Swift source files the app actually needs. Entry points (`@main` / `<AppName>App.swift`), files in `App/` and `Capabilities/`, extension files, files with top-level helper functions/values and files whose types are referenced from `project.yml`, `Info.plist` or entitlements are always kept. Type references between Swift files build a dependency graph; files not reachable from any kept root are considered unused. Unused Swift files are moved into `.iosbuildassistant-backups/unused-swift-<timestamp>/` inside the project folder and removed from the source folder, then XcodeGen regenerates the `.xcodeproj` and the project database is synced. The Build Log lists every removed file and how many were kept; if nothing is unused it reports that all Swift files are needed.

### Fast Simulator Debug builds

When **Destination** is **Simulator** and **Configuration** is **Debug**, the Build step shows **Fast Simulator Debug build (skip archive)** (on by default, saved in SQLite as `build.fastSimulatorDebug`). It runs `xcodebuild build -destination 'generic/platform=iOS Simulator' -derivedDataPath <run>/DerivedData CODE_SIGNING_ALLOWED=NO`, finds the built `.app` in `DerivedData/Build/Products/*-iphonesimulator`, then boots/installs/launches it with `simctl` — skipping `.xcarchive` creation and IPA/export packaging. Turn it off when you need an `.xcarchive` for inspection; the normal **Release** simulator path still archives as before.

### Clear run DerivedData

After a successful build, the completion card shows **Run DerivedData: …** with **Clear Run DerivedData** when that run created a `DerivedData` folder. Clearing it frees disk space without removing the installed app, `.xcarchive` or `.ipa` in the run folder; the next build recompiles. Verify with Terminal caches are managed separately in **Settings → Terminal → Verification cache**.

### Build History

Press **History** in the Build Log header to open the project's recent builds from SQLite (up to 30, newest first, 90-day/50-project retention). Each entry shows scheme, configuration, destination, export method, date, duration, success/failure, a secret-redacted log excerpt and its output folder. Select a build to compare it with the previous one (duration delta and result change); **Reuse Settings** loads its scheme, configuration, destination, minimum iOS and export method into the form, **Rerun Build** restores those settings and starts a build, **Output** opens the run folder, and **Clear History** removes the project's history. History also powers the “Last build passed/failed” stat and sort in the project library.

### Reset App

After a Simulator install, press **Reset App** in the Build Log header/bottom bar. It terminates the running app, uninstalls it (`simctl uninstall`), reinstalls the built `.app` from the last build folder, and launches it — a clean sandbox for testing onboarding, first-run screens, UserDefaults, SwiftData stores and permission prompts.

### Simulate Event: push notifications and deep links

Press **Simulate Event…** after a Simulator install to open a sheet with the installed bundle ID and any Associated Domains detected in the project's entitlements/project.yml:

- **Push notification** — enter a title and body, optional badge (non-negative whole number) and optional custom top-level JSON fields (for example `{"route":"home"}`; an `aps` key is not allowed). The sheet writes a temporary `.apns` file (validated as JSON and ≤ 4096 bytes) and runs `xcrun simctl push <udid> <bundleID> <payload>`. If the Simulator was closed after the build, it is booted automatically first (`xcrun simctl bootstatus <udid> -b`) and the last built app is reinstalled if missing; readable errors replace raw CoreSimulator messages.

- **Deep Link / Universal Link** — enter a custom URL scheme such as `myapp://home` or an associated `https://example.com/path` link and press **Open URL**; it runs `xcrun simctl openurl <udid> <url>`. The URL field is pre-filled from the project's `CFBundleURLSchemes` when found, otherwise from the first Associated Domain, otherwise `<app-name>://`.
- Custom URL schemes are detected from `Info.plist`/`project.yml` (`CFBundleURLSchemes`) and domains from entitlements (`applinks:`, `webcredentials:`, `activitycontinuation:`). Use **Use Suggested** to restore the detected URL. Results and errors are shown in the sheet and appended to the Build Log.
- **Saved presets and recent history:** with a project loaded, use **Save Preset…** in either section to store the current push payload (title, body, badge, custom JSON) or URL for that project in SQLite (up to 20 presets). The **Saved presets** panel lists them newest-first with **Use** (load into the fields), **Send** (one-click resend to the booted Simulator) and delete. Each successful or failed send is added to **Recent events** (newest first, capped at 12) with a timestamp and status; **Clear History** removes it. Presets need a loaded project; the demo window explains that and disables saving.

### Verify UI in Simulator (optional AI check)

After a Simulator install, press **Verify UI** to run an optional AI UI check:

1. The app is launched/activated on the Simulator and a local screenshot is captured into the build folder for **local Vision OCR** — the image itself is never uploaded to the AI.
2. Visible text/controls are converted into a compact numbered snapshot (reading order, max 80 elements), and recent Simulator/host crash reports for the app are checked.
3. The compact text snapshot is sent with the project's latest stored AI `<plan>` checklist to the selected AI provider/model (or enabled External Agent) in **Live agent output**. The verifier returns **VERDICT: PASS/FAIL**, a one-line summary and issue bullets.
4. The pass/fail report appears as a card in the Build Log with **Copy Report**, **Dismiss** and a disclosure showing the compact snapshot; the report is also appended to the Build Log and agent output. Use **Stop** in the Build Log header to cancel while it runs.

### UI baseline comparison

Verify UI also runs a local visual regression check: the screenshot is reduced to a deterministic 64×64 RGB fingerprint (never uploaded) and compared with a per-project baseline stored in SQLite under `verify.ui.baseline.<folder-hash>`. When a baseline exists, the report card shows “Visual comparison with baseline: X% changed (threshold 8%)”; changes above 8% are flagged orange as a possible regression for review. Use **Save as Baseline** after a report (or **Update Baseline** / **Clear Baseline**) to set the reference screen; a saved baseline stores only the tiny signature and snapshot text, not the full screenshot.

The verifier only judges what the snapshot/crash report proves: it fails on crashes, blank/loading/error/placeholder screens or missing expected plan screens, and passes coherent screens consistent with the last plan. If no plan was stored (for example an older project), it checks for real app UI rather than a specific planned screen. Plan checklists come from Create with AI and Edit with AI and are stored per project in SQLite under `agent.uiplan.<project-hash>`.

Need to boot, shut down or erase a Simulator, uninstall an app to clear its icon cache or follow live Simulator logs? Press **Devices & Simulators…** in the **Environment** bar. See **Devices & Simulators** for the full guide.

![Simulator build log: Screenshot, Edit with AI from Screenshot… and App Data quick actions next to Show Output.](help-simulator-actions)

## Run unit tests on a Simulator

Projects that include a `<AppName>Tests` target get a **Run Tests** button in the **Project** step, the **Review** step, the **Build Log** header and the **Build complete** card. It boots the selected Simulator, runs `xcodebuild test -project … -scheme … -destination 'platform=iOS Simulator,id=<udid>' CODE_SIGNING_ALLOWED=NO`, streams the full transcript into the Build Log and shows a pass/fail banner (**All 8 tests passed** or **2 of 8 tests failed**). Tick **Run unit tests after building** in Output & Install to start the run automatically after a Simulator build. Failing tests offer **Fix Failing Tests with AI…**, which opens Edit with AI prefilled with the failure diagnostics and the project's source and test files. See **Unit Tests & Simulator Test Runner** for generating tests, Swift Testing rules and the full workflow.

## The four steps

Each step has a one-line helper subtitle next to its title explaining why you are making that choice:

1. **Project** — open or create the app and choose one of its shared schemes. If no shared schemes are listed, open the project in Xcode once and make sure its scheme is shared.
2. **Build** — choose the configuration (Release by default), minimum iOS version and destination. The Destination panel explains in plain language: choose **Simulator** to test immediately on this Mac without an Apple Developer account, or iPhone/iPad to install on a real device.
3. **Signing** — only needed for real devices, and skipped automatically for Simulator. If no team is selected yet, an inline callout offers **Choose Xcode Team…**; you can still type a Team ID or use manual profiles.
4. **Output & Install** — choose the build folder, whether to install when the build finishes, review the summary and press **Build**.

If **Confirm before starting a build** is on, a short alert asks you to confirm. Turn it off once you know your way around.

## Bumping the version or build number before an upload

Step 2 (**Build**) shows the project's detected app version and build number — for example **1.4.2 (build 3)**. The values are read from `project.yml`, then from the generated Xcode project (`project.pbxproj`), with `xcodebuild -showBuildSettings` as a fallback for projects that only expose their version there.

- **Bump Build (+1)** increments `CURRENT_PROJECT_VERSION` (for example 1 → 2). Do this before every TestFlight or App Store Connect upload so each upload has a new build number.
- The **⋯** menu offers **Bump Patch Version (+0.0.1)** (0.1.0 → 0.1.1) and **Bump Minor Version (+0.1.0)** (0.1.0 → 0.2.0) for `MARKETING_VERSION`.
- With a `project.yml`, the new values are written there and XcodeGen regenerates the `.xcodeproj` before you archive. For a plain `.xcodeproj` without `project.yml`, `project.pbxproj` is updated directly. If XcodeGen is not installed, the builder still patches `project.pbxproj` so the archive uses the new number.
- The **Output & Install** summary repeats the detected version and build number, and the change is saved back to your project library in `settings.sqlite3`.

![Build step showing the detected Version (Build) with the compact Bump Build (+1) button and version menu.](help-version-bump)

## Choosing a destination

- **iPhone & iPhone Duo** — all iPhone hardware, including folding Duo layouts.
- **iPad** — iPad-only apps.
- **iPhone & iPad** — universal apps; also lists paired iPhones and iPads for install.
- **Simulator** — fast iteration, runs on this Mac. A green callout confirms **no signing or Apple Developer account needed** and the Signing step disappears from the progress bar. The iPhone/iPad choices show a **Switch to Simulator** shortcut if you change your mind.

Device builds use the generic iOS device destination and can install to a connected, paired device at the end.

## Signing without the guesswork

Automatic signing reads your teams from Xcode, so most people never touch a profile. Choose a team, leave the rest alone and build. If you prefer manual signing, pick the team and the provisioning profiles you want to use. **Extra signing** lets you add additional teams or profiles when a project needs more than one.

If a project carries broken entitlements from earlier experiments, the app can repair them deterministically before archiving and keeps a backup under `SigningBackups/`. See **Signing & installing** for the details.

## Output and installation

Each run gets its own timestamped folder inside your build folder. Device builds contain `App.xcarchive` and an `Export` folder with the `.ipa`; simulator builds produce an `.app`. **Show Output** opens the run folder in Finder. The generated `ExportOptions.plist` stays with the run so you can inspect exactly what was exported.

While a build is running, the Build Log automatically follows the newest output line by line and keeps the end of the log visible at the bottom of the window — no scrolling needed. When the build finishes, normal scrolling is restored; new lines still auto-scroll if you are already near the bottom.

When everything succeeds, the Build Log shows a green **Build complete — your app is ready** card with logical next actions: **Test Changes with Edit with AI…**, **Edit with AI from Screenshot…** (Simulator builds), **Push Update to GitHub…**, **Reveal App / IPA in Finder** and **View Build Log**. Returning to the Project step shows the same completion banner: **New iOS App**, **Edit with AI…**, **Push to GitHub…**, **Show Output** and **View Build Log**. When a build fails you stay on the Build Log with **Change setup** beside you — and **Fix with AI** whenever Xcode reported Swift compiler errors. If the build itself succeeded but installing on the iPhone failed (for example a CoreDevice connection reset after `** ARCHIVE SUCCEEDED **` and `** EXPORT SUCCEEDED **`), Fix with AI is hidden and the status explains that you should reconnect and unlock the device and build again; no Swift source change can fix a device connection error.

## The header, briefly

**New Project…**, **Pull from GitHub…**, **Edit with AI…** and **Push to GitHub…** are project actions. When a project is loaded, **Start** (the house button) unloads it and returns to the Start Here screen — the project stays saved in your library and on disk, and your current build is cancelled visually only (it is disabled while a build or AI operation is running). **Start** is always visible in the Build & Install header (even on the Start Here hub) and is also available in the New Project header and in the footer of Settings and Help, so you can always get back to the hub in one click. Secondary tools are grouped in one **Settings & Help** menu (App Settings, AI Settings, Help and any available update) so there are never eight competing buttons at once. **Environment** at the top shows whether Xcode, the iOS SDK and optional tools are ready; open it when you want the details.

![Build & Install with a loaded project: the Start house button sits in the header next to New Project and Pull from GitHub.](help-start-button)

## Stop a running build

While a build (Simulator, device, archive, IPA export, TestFlight upload, npm/cap sync or cargo build) is running, the bar at the bottom of the window shows **Stop Build** with a spinner and the current stage text. Press it (or ⌘.) to stop: the app terminates xcodebuild, cargo, npm, npx and the other build tools it started — plus the child processes of shell-script build phases — with SIGTERM first, then SIGKILL one second later for anything still alive. The run ends with **Build stopped**, a cancelled entry in Background Sessions and a Build History entry marked as stopped. The Build Log then shows a **Build stopped** card with a **Back to Setup** button (⌘B) that goes back to the build settings so you can change choices and build again. The framework pre-flight and the Swift source check run before the build and cannot be stopped; quitting the app also cancels every tracked build so no orphaned xcodebuild keeps running in the background.

## Help or About while a build is running

**Help opens in its own separate window.** You can read Help side by side while Build & Install is building, fixing or verifying: the running task keeps going and its log stays live in the main window. Move or resize the Help window (minimum 760×520), keep it on another display/Space or close it at any time — closing Help does not touch the Builder state. The Help window remembers its size and position between launches.

**About** remains a page over the main window. Opening About while Build & Install works also keeps the build, AI fix or verification running in the background; **Close** returns to the same running task. **Start** in Help/About does not unload a project while a build, fix or project load is active. The main window keeps its standard opaque title bar and fixed size after page switches, so the window title never overlaps the Build & Install header.

## Which scheme is used?

Build & Install picks the app-building scheme automatically. For pulled projects with a local Swift package, product schemes such as `A0Core` appear in Xcode's scheme list but build a library, not an `.app` — the app now prefers the `.xcscheme` whose BuildableName ends in `.app` and matches the project name (for example `AgentZeroSpike`). Choosing a non-app scheme manually stops with a clear message listing the available app schemes instead of blaming signing.

**Save Build Log…** is in the Build Log header and in the bottom status bar. It saves a secret-redacted `.log` file containing the project, scheme, status, timestamp, full transcript, failure summary and parsed compiler errors, even when a failure happened before any output was logged.

