---
id: frameworks
title: Framework Plugins — WebView & Capacitor
subtitle: Build web apps inside a native iOS shell with Vanilla WebView or Capacitor 9 — with a per-app device plugin picker, requirement Doctor and private tools that uninstall cleanly.
icon: puzzlepiece.extension.fill
category: Getting started
order: 28
---

## What framework plugins are

Framework plugins let iOS Build Assistant create **web apps inside a native iOS app** instead of a pure SwiftUI app. The AI still plans, writes and verifies the project, but for a framework project it writes HTML, CSS and JavaScript into the app's `www/` folder and keeps only a thin native Swift shell around it.

Two built-in plugins ship with the app. Both are **Off by default** and can be switched on in **Settings → Frameworks** (Advanced mode only — Easy mode keeps the simple SwiftUI flow):

- **Vanilla WebView — Zero Dependency:** Apple's built-in `WKWebView` with a lightweight `WKScriptMessageHandler` bridge (`App/WebViewBridge.swift`). It needs no external tools, npm packages or Swift packages, so it is ideal for fast smoke tests and simple offline pages.
- **Capacitor — Web / HTML / JS:** Ionic Capacitor 9 (Swift Package Manager) with `CAPBridgeViewController` and **per-app selectable native device plugins**. This is the right choice when the web app needs the camera, location, haptics, files or other native features.

## Requirements (Doctor)

When you choose a framework — or at build time — the app checks its requirements like a **doctor** and lists every item that is missing with an **Install** button:

- **Vanilla WebView:** nothing extra required. It uses the Xcode you already have.
- **Capacitor 9:** **Node.js 24+**, **npm**, **Xcode 27+**, and **iOS 16.0 or newer** as the app's minimum iOS version. For iPhone Duo foldable support, Xcode 27.1+ is recommended for the full iPhone Duo display and vertical bars (fold state itself requires iOS 27.1 on the device/simulator).

You can also run the check outside the app:

    iOS Build Assistant --framework-check capacitor
    iOS Build Assistant --doctor

In New Project the check runs in the background with a **Checking requirements…** indicator so choosing Capacitor never blocks the window; **Recheck** reruns it on demand. The Environment panel and Build & Install show the same framework toolchain status. The Doctor runs again after installation and before every build so a missing tool is reported before Xcode fails.

## Private runtime folder — no admin installs, easy uninstall

The **Install** button for Node.js does **not** use Homebrew and does **not** write into system folders. It downloads the official Node.js 24+ runtime and extracts it into your own user Library folder:

    ~/Library/Application Support/iOS Build Assistant/Frameworks/node

Everything stays under your account — no `sudo`, no administrator password, no system-wide changes. The download is checked with SHA-256 and extracts to a temporary folder before being moved into place.

To uninstall it cleanly, open **Settings → Frameworks** and press **Remove private Node.js** (or drag that `node` folder to the Trash). Existing projects then fall back to another Node.js installation if you have one, or can reinstall the private runtime later. Nothing is left behind in `/usr/local`, Homebrew or your shell profile.

npm packages (Capacitor core and the selected device plugins) are **never installed globally**: `npm install` runs inside the selected project folder and writes only to its own `node_modules` folder and `package-lock.json`. Deleting the project folder — or its `node_modules` folder — completely removes those packages.

## Creating a framework project

1. Switch to **Advanced mode** and open **Settings → Frameworks**. Enable **Vanilla WebView** and/or **Capacitor**. Each card shows its requirement checklist; fix anything marked missing with the Install button.
2. Click **New Project**. In the App step, a **Framework** picker appears once at least one plugin is enabled: **SwiftUI (Native)** (the default) or the enabled framework(s). Existing SwiftUI projects are unchanged.
3. Choose **Capacitor** or **Vanilla WebView**. The **Native Device Plugins** checklist appears below it. Tick only the native features this app needs — for example Camera or Geolocation with Capacitor, or Haptics/Share with WebView.
4. Checked device plugins automatically add the required `Info.plist` privacy keys and permissions to the project (for example `NSCameraUsageDescription`, `NSPhotoLibraryAddUsageDescription` or `NSLocationWhenInUseUsageDescription`). Plugins that need no key add nothing. For web framework projects the SwiftUI-only **Capabilities & Permissions**, **Swift Packages** and **Swift Testing** options are hidden, so the **Native Device Plugins** checklist is the single place to choose what native features this app uses; each project keeps its own choices.
5. Write your prompt as usual and press **Create with AI**. For a framework project the AI creates `www/index.html`, `www/styles.css` and `www/app.js` (more files are allowed under `www/`) and only edits the native shell when needed. The web prompt omits SwiftUI-only permission/capability/package/Lottie/test instructions and ends with highest-priority **WEB FRAMEWORK RULES**; if a reply still returns SwiftUI files the automatic correction asks for `www/` files, not SwiftUI files. For Capacitor the generated `www/` is also mirrored into `ios/App/App/public` at creation. The XcodeGen project is generated, `project.yml` already contains the `CapApp-SPM` local Swift package and the `www/` folder reference, and the project is saved in the database with its framework and device plugins.
6. **Edit with AI** keeps the same framework rules: the prompt asks for web files under `www/`, so the app screens stay HTML/CSS/JS instead of being rewritten as SwiftUI views. Changing the device plugin checklist updates `package.json`, the project permissions and requirements at the next build.

## Device plugins and their Info.plist keys

**Vanilla WebView** ships lightweight handlers implemented directly in `WebViewBridge.swift` (only the handlers you tick are compiled into the bridge):

- **Haptics**, **Share**, **Device Info**, **Clipboard** — callable from JavaScript with `window.webkit.messageHandlers.nativeBridge.postMessage({ action: "haptics", ... })`. None requires an `Info.plist` usage string.

**Capacitor** maps to the official npm packages (`@capacitor/camera`, `@capacitor/geolocation`, `@capacitor/haptics`, `@capacitor/filesystem`, `@capacitor/preferences`, `@capacitor/share`, `@capacitor/local-notifications`). Camera adds `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription` and `NSPhotoLibraryAddUsageDescription`; Geolocation adds `NSLocationWhenInUseUsageDescription`; the other plugins add no privacy key. If you enable Capacitor in Advanced **Edit with AI**, adding or removing a device plugin updates the project's `package.json` dependencies before applying the changes.

## iPhone Duo foldable support (Capacitor)

For a Capacitor 9 project you can tick **iPhone Duo foldable support** in the Framework panel of New Project (or Advanced **Edit with AI** for an existing Capacitor project). It uses the open-source [`@erkamyaman/capacitor-foldable`](https://github.com/erkamyaman/capacitor-foldable) 9.x plugin (`npm` package, Swift Package iOS 16+) and adds everything a foldable web app needs:

- **package.json:** adds `"@erkamyaman/capacitor-foldable": "^9.2.0"`; `npm install` and `npx cap sync ios` then add its Swift package (`ErkamyamanCapacitorFoldable`) and `FoldablePlugin` module to `CapApp-SPM`.
- **Native bridge:** `App/CapacitorBridgeView.swift` imports `FoldablePlugin` and returns `FoldableBridgeViewController()` instead of `CAPBridgeViewController()` — the plugin's drop-in controller that lets JavaScript choose vertical-bar behaviour (`setVerticalBarBehavior`).
- **www/foldable.css:** generated fold layout rules. The flat layout stays first; when a fold is reported the starter uses a two-pane grid that splits exactly on `var(--fold-left)` / `var(--fold-top)` with the keep-clear band as the middle track (`max(12px, var(--fold-width, 0px))`), supports both vertical (landscape) and horizontal (upright) creases, respects safe areas and `.vertical-bars-leading` / `.vertical-bars-trailing`, pauses animations while `.folding`, keeps 44 pt targets and hides fold-only panes on the outer display.
- **www/foldable.js:** loads `Capacitor.Plugins.Foldable` (no bundler needed), reads `getFoldState()`, `getBarPlacement()`, `getHingeAngle()` and `getSizeClass()`, listens to `foldStateChange`, `layoutChange`, `barPlacementChange`, `hingeAngleChange`, `sizeClassChange` and `foldingChange`, and writes `--fold-left`, `--fold-top`, `--fold-width`, `--fold-height`, `--fold-margin-*`, `.fold-vertical`/`.fold-horizontal`, `.tabletop`/`.book`/`.flat`, `.vertical-bars-*` and `.folding` onto `<html>`. It also exposes `window.iPhoneDuo.foldable` and `window.iPhoneDuo.refresh()`. The starter footer shows the current fold/posture/angle/bar placement.
- **starter `www/index.html`:** links `foldable.css`, loads `foldable.js`, uses the `.duo-layout` two-pane helper and includes a `#fold-status` readout.
- **AI prompt:** the coding agent gets a dedicated **IPHONE DUO FOLDABLE (ACTIVE)** section: build one responsive layout that expands (no per-pose screens), split on fold variables never 50%, handle both orientations, keep content and targets out of the crease, keep source order, do not use `screen.width`/fixed heights/orientation media queries, do not poll, and leave bar placement automatic except for immersive bar-less layouts. It may call `Capacitor.Plugins.Foldable` (`isDeviceFoldable`, `getFoldState`, `getHingeAngle`, `getReservedRegions`, `getBarPlacement`, `getSizeClass`, `setVerticalBarBehavior`, `addListener`) directly.

The choice is stored per project (`iphone_duo` in `settings.sqlite3`, `.iosproject` draft and project context cache). It is only available for **Capacitor** (the plugin is Capacitor-only; Vanilla WebView shows a hint instead). The CLI supports `--create-project … --framework capacitor --iphone-duo` (and rejects `--iphone-duo` with WebView). In Advanced **Edit with AI**, toggling the checkbox on an existing Capacitor project rewrites `package.json`, the thin bridge and writes the foldable web files before the changes are applied.

To test on the **iPhone Duo simulator**: install Xcode 27.1 or later with the iOS 27.1+ simulator, build with that Xcode, run on an iPhone Duo simulator and open/close/half-fold/rotate it in DeviceHub. On the outer display the app gets no fold classes (flat single-column); open flat or half-open the inner display to see `--fold-*` and the two-pane layout. In a terminal use `xcrun simctl io <device> screenshot --display=1` (outer) and `--display=3` (inner). Xcode 27.1+ is also needed for Apple's full-display, vertical-bar "optimized for iPhone Duo" behaviour; older SDKs still run the app in a centered window. A desktop browser preview shows the flat layout only (the plugin is native).

## How the coding agent uses your selected device plugins

Each project's checked device plugins are written to the project database (`device_plugins`), the `.iosproject` draft, `package.json` (Capacitor npm packages), `project.yml` (`Info.plist` privacy keys) and the generated native bridge. The coding agent receives only the checked plugins, with their Capacitor/WebView JavaScript API examples, and is told not to call unselected plugins or browser `getUserMedia` fallbacks. For web frameworks the prompt excludes SwiftUI permission, capability, Swift Package, Lottie and Swift Testing sections; if the model replies with SwiftUI files the automatic correction prompt asks for a complete `www/` web app instead. Developer credit (name and optional `www/DeveloperLogo.png`) is rendered in the web UI.

## What happens during a build

Before Xcode builds a framework project, the pipeline runs the required JavaScript steps and shows their output in the Build Log — never silently:

1. `npm install --no-audit --no-fund` (installs Capacitor core, iOS and the selected plugin packages into this project's `node_modules`);
2. `npm run build` only when the project's `package.json` defines a `build` script;
3. `npx cap sync ios` (copies `www/` into the iOS app's `public` folder and writes `ios/App/CapApp-SPM/Package.swift`, including one local package entry per selected plugin).

Then XcodeGen generates the project and Xcode builds it normally. The `CapApp-SPM` package uses swift-tools-version 5.9 and `.iOS(.v16)`, while your app target keeps the minimum iOS version you chose. A build stops with a clear Doctor message and Install button if Node.js, npm or Xcode is missing or too old.

## Notes and limits

- Framework plugins are **Advanced-only**: Easy mode hides the Frameworks settings tab and the framework picker in New Project, and always creates SwiftUI projects.
- The framework choice and device plugins are stored per project in `settings.sqlite3` (`framework_plugin_id`, `device_plugins`) and in the `.iosproject` draft file. Existing SwiftUI projects and older drafts keep their default behavior.
- **Deselecting Capacitor asks before deleting the framework:** turning off the Capacitor switch in **Settings → Frameworks** opens a confirmation with **Cancel**, **Disable — Keep Framework** and **Disable & Delete Framework**. Deleting removes the local framework runtime from `~/Library/Application Support/iOS Build Assistant/Frameworks` (private Node.js and framework files) and reports the freed size; existing Capacitor project folders and their `node_modules` on disk are never touched and must be deleted separately if no longer wanted.
- **Framework content is excluded from Backup & Sync:** Capacitor/WebView projects, their `www/` + `ios/App`/`CapApp-SPM` shells, `node_modules` and the private Node.js runtime are not copied or exported into `.iosbasetup` backups or iCloud Drive sync because they can be very large. The backup preview reports how many framework projects were skipped; native SwiftUI projects are still backed up normally. Transfer framework projects via Git/GitHub or recreate them on the other Mac.
- WebView and Capacitor apps are native iOS shells around web content; App Store review guideline 4.2 asks that such apps offer more than a repackaged website, so add real value and native integration.
- Without a Mac's Node.js installed, the private runtime in your user Library folder is the only Node.js the app installs; you can remove it at any time in **Settings → Frameworks**.

The Complete Help PDF includes a hand-drawn visual guide page for this topic before this topic.

## Related Help topics

- **Easy and Advanced setup** for where the Frameworks tab and framework picker appear.
- **Environment & Setup** for Xcode, XcodeGen and Node.js toolchain checks.
- **Settings Database** for where framework and device plugin choices are stored.

## Framework badges across the app

Projects created with a framework plugin are labelled everywhere a project list appears — **Open Project from Database**, **Recent Projects**, project pickers and wizard summaries. Native projects show the SwiftUI badge; each `FrameworkPlugin` declares `badgeTitle` (short label such as Capacitor or WebView) and `iconName` (SF Symbol, such as `square.stack.3d.up.fill` or `safari.fill`) in `FrameworkCatalog`. Adding a future plugin to the catalog with those two fields automatically gives it the correct icon and label in every project list and picker, with no changes to the list views.
