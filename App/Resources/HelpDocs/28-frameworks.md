---
id: frameworks
title: Framework Plugins — WebView, Capacitor, Tauri & Godot 4
subtitle: Build web or Godot 4 apps with Vanilla WebView, Capacitor 9, Tauri v2 or Godot 4 — with a per-app device plugin picker, requirement Doctor and private tools that uninstall cleanly.
icon: puzzlepiece.extension.fill
category: Getting started
order: 28
---

## What framework plugins are

Framework plugins let iOS Build Assistant create **web apps inside a native iOS app** instead of a pure SwiftUI app. The AI still plans, writes and verifies the project, but for a framework project it writes HTML, CSS and JavaScript into the app's web folder and keeps only a thin native Swift shell around it.

Four built-in plugins ship with the app. All are **Off by default** and can be switched on in **Settings → Frameworks** (Advanced mode only — Easy mode keeps the simple SwiftUI flow). You can open it from the app menu (**iOS Build Assistant → Frameworks Settings…**) or from the **Settings & Help** menu in Build & Install, next to App Settings, AI Settings, Terminal Settings and Publish Settings:

- **Vanilla WebView — Zero Dependency:** Apple's built-in `WKWebView` with a lightweight `WKScriptMessageHandler` bridge (`App/WebViewBridge.swift`). It needs no external tools, npm packages or Swift packages, so it is ideal for fast smoke tests and simple offline pages.
- **Capacitor — Web / HTML / JS:** Ionic Capacitor 9 (Swift Package Manager) with `CAPBridgeViewController` and **per-app selectable native device plugins**. This is the right choice when the web app needs the camera, location, haptics, files or other native features.
- **Tauri v2 — Rust Core + Web UI:** Tauri v2 builds a **lightweight native iOS app from two halves** — a `WKWebView` frontend in `dist/` (plain HTML/CSS/JS, no bundler needed) and a **Rust core** in `src-tauri/` that Cargo compiles into a static library the app links. Choose it when you want Tauri's small native footprint and Rust-grade native logic.
- **Godot 4 — GDScript & Scene Engine:** builds a **Godot 4 mobile app** whose whole project lives in `godot/` (`project.godot`, scenes `.tscn`, scripts `.gd`, resources `.tres`). Builds run `godot --headless --export-debug/--export-release "iOS"` into `ios-export/<AppName>.xcodeproj` and then xcodebuild. Requires **Godot 4.3+ (Standard edition)** and the **Godot iOS export templates**.

## Requirements (Doctor)

When you choose a framework — or at build time — the app checks its requirements like a **doctor** and lists every item that is missing with an **Install** button:

- **Vanilla WebView:** nothing extra required. It uses the Xcode you already have.
- **Capacitor 9:** **Node.js 24+**, **npm**, **Xcode 27+**, and **iOS 16.0 or newer** as the app's minimum iOS version. For iPhone Duo foldable support, Xcode 27.1+ is recommended for the full iPhone Duo display and vertical bars (fold state itself requires iOS 27.1 on the device/simulator).
- **Tauri v2:** **Rust** and **Cargo** (from the app's private toolchain), the **iOS targets** `aarch64-apple-ios` and `aarch64-apple-ios-sim`, the private **tauri-cli**, the **llvm-tools** component, **Xcode 27+**, and **iOS 16.0 or newer** as the app's minimum iOS version. The `llvm-tools` component provides the `llvm-objcopy` that exports the Swift symbols of a device plugin with a Swift side (Camera); without it that plugin fails to link on Xcode 27 with an undefined `_init_plugin_…` symbol.
- **Godot 4:** the **godot binary** (checked as `godot4`, `godot` in PATH, `/Applications/Godot.app/Contents/MacOS/Godot`, or Homebrew) and the **Godot iOS export templates** in `~/Library/Application Support/Godot/export_templates/<version>.stable/ios.zip` (or an `ios.xcframework`/`ios` folder), plus **Xcode 16+** and **iOS 15.0 or newer**. Install templates once in Godot via **Editor → Manage Export Templates → Download and Install**. Both settings → Frameworks and `--doctor godot` report exactly what is missing with a download/templates link.

You can also run the check outside the app:

    iOS Build Assistant --framework-check capacitor
    iOS Build Assistant --framework-check tauri
    iOS Build Assistant --doctor

In New Project the check runs in the background with a **Checking requirements…** indicator so choosing Capacitor or Tauri never blocks the window; **Recheck** reruns it on demand. The Environment panel and Build & Install show the same framework toolchain status. The Doctor runs again after installation and before every build so a missing tool is reported before Xcode fails.

## Private runtime folders — no admin installs, easy uninstall

The **Install** button for Node.js does **not** use Homebrew and does **not** write into system folders. It downloads the official Node.js 24+ runtime and extracts it into your own user Library folder:

    ~/Library/Application Support/iOS Build Assistant/Frameworks/node

Everything stays under your account — no `sudo`, no administrator password, no system-wide changes. The download is checked with SHA-256 and extracts to a temporary folder before being moved into place.

To uninstall it cleanly, open **Settings → Frameworks** and press **Remove private Node.js** (or drag that `node` folder to the Trash). Existing projects then fall back to another Node.js installation if you have one, or can reinstall the private runtime later. Nothing is left behind in `/usr/local`, Homebrew or your shell profile.

npm packages (Capacitor core and the selected device plugins) are **never installed globally**: `npm install` runs inside the selected project folder and writes only to its own `node_modules` folder and `package-lock.json`. Deleting the project folder — or its `node_modules` folder — completely removes those packages.

## Tauri v2 — the private Rust toolchain

Tauri v2 needs a Rust toolchain, but the app never installs one system-wide. The **Install** button downloads Rust, Cargo, the stable toolchain, the two iOS targets and `tauri-cli` into the app's own Library folder:

    ~/Library/Application Support/iOS Build Assistant/Frameworks/rust

Inside it, `RUSTUP_HOME` points at `Frameworks/rust/rustup` and `CARGO_HOME` at `Frameworks/rust/cargo`, so **both are scoped strictly to this app**. Your own `~/.rustup` and `~/.cargo` are never read or written, and nothing is installed into Homebrew, `/usr/local` or any system path. Rust, Cargo and the iOS targets are only used for the Tauri framework, so a project built with Capacitor or a plain SwiftUI app never touches Rust at all.

### Transactional rollback

The Tauri toolchain install is **transactional**. Every file is downloaded and built in a temporary staging folder first, and the staged folders are only moved into `Frameworks/rust` once the toolchain, the iOS targets and `tauri-cli` have all succeeded. If any step fails — or you cancel — the staging folder is deleted and `Frameworks/rust` is left exactly as it was. **A failed or cancelled install therefore leaves zero partial files behind**: there is no half-installed toolchain, no orphaned `rustup` folder and no stray `cargo` cache.

The install also pulls in the `llvm-tools` component. It provides `llvm-objcopy`, which the Tauri build uses to export the Swift symbols of a device plugin that has a Swift side — the Camera plugin for instance. Without that component the plugin compiles but fails to link on Xcode 27 with an undefined `_init_plugin_…` symbol, so the component is part of the private toolchain and appears as its own line in the Doctor.

### Install progress

Both installs show a **floating progress bar** with a percentage and the current step while they run. The card hovers above every page at the bottom of the window, so it stays visible while you scroll or switch pages — no matter where you started the install:

- **Capacitor — Node.js:** preparing the folder, downloading `node-v24…-darwin-arm64.tar.gz` with real byte progress, verifying the SHA-256 checksum, extracting, and installing into `Frameworks/node`, ending at 100 %.
- **Tauri — Rust toolchain:** downloading the rustup installer, installing the stable toolchain and the iOS targets, building `tauri-cli` from source (the bar shows the number of crates compiled), and moving the staged folders into place, ending at 100 %.

The bar is determinate — it advances with the installer's own output, so a multi-minute install never looks frozen. The **Install output** panel below it shows the raw installer lines.

### Remove private Rust & Tauri

When you no longer need Rust — for example because you stopped using the Tauri framework — open **Settings → Frameworks** and press **Remove private Rust & Tauri** on the Tauri card. That single button deletes `Frameworks/rust` (Rust, Cargo, the iOS targets and `tauri-cli`) and reports the freed size. Your existing Tauri projects keep their `src-tauri/` sources and Cargo caches in their own folders; they simply need the toolchain reinstalled the next time you build one.

Cargo crates for a project live only in that project's own `src-tauri/target` folder, so deleting the project folder removes them completely.

## Creating a framework project

1. Switch to **Advanced mode** and open **Settings → Frameworks**. Enable **Vanilla WebView**, **Capacitor** and/or **Tauri v2**. Each card shows its requirement checklist; fix anything marked missing with the Install button.
2. Click **New Project**. In the App step, a **Framework** picker appears once at least one plugin is enabled: **SwiftUI (Native)** (the default) or the enabled framework(s). Existing SwiftUI projects are unchanged.
3. Choose **Capacitor**, **Tauri v2** or **Vanilla WebView**. The **Native Device Plugins** checklist appears below it. Tick only the native features this app needs — for example Camera or Geolocation with Capacitor, Camera or Biometrics with Tauri, or Haptics/Share with WebView.
4. Checked device plugins automatically add the required `Info.plist` privacy keys and permissions to the project (for example `NSCameraUsageDescription`, `NSPhotoLibraryAddUsageDescription` or `NSLocationWhenInUseUsageDescription`). Plugins that need no key add nothing. For web framework projects the SwiftUI-only **Capabilities & Permissions**, **Swift Packages** and **Swift Testing** options are hidden, so the **Native Device Plugins** checklist is the single place to choose what native features this app uses; each project keeps its own choices.
5. Write your prompt as usual and press **Create with AI**. For a framework project the AI creates the web files (`www/index.html`, `www/styles.css` and `www/app.js` for WebView and Capacitor; `dist/index.html`, `dist/styles.css` and `dist/app.js` for Tauri — more files are allowed in that folder) and only edits the native shell when needed. The web prompt omits SwiftUI-only permission/capability/package/Lottie/test instructions and ends with highest-priority **WEB FRAMEWORK RULES**; if a reply still returns SwiftUI files the automatic correction asks for web files, not SwiftUI files. For Capacitor the generated `www/` is also mirrored into `ios/App/App/public` at creation. For Tauri the `src-tauri/` Rust core is generated too (Cargo.toml, build.rs, tauri.conf.json, the capability file and the Rust sources) and the XcodeGen project links the compiled Rust library. The project is saved in the database with its framework and device plugins.
6. **Edit with AI** keeps the same framework rules: the prompt asks for web files in the framework's web folder, so the app screens stay HTML/CSS/JS instead of being rewritten as SwiftUI views. Changing the device plugin checklist updates `package.json` (Capacitor) or the Rust crates and capability file (Tauri), the project permissions and requirements at the next build.

## No accidental zoom in web apps

Every web project created by the app — **Vanilla WebView**, **Capacitor 9** and **Tauri v2** — keeps the page scale locked so tapping a few times never enlarges the screen:

- `index.html` (in `www/` or `dist/`) ships `<meta name="viewport" content="width=device-width, initial-scale=1, maximum-scale=1, minimum-scale=1, user-scalable=no, viewport-fit=cover">` and `styles.css` starts with `html, body { touch-action: manipulation; -webkit-text-size-adjust: 100%; }`.
- The generated `App/WebViewBridge.swift` (Vanilla WebView) and `App/TauriBridgeView.swift` (Tauri v2) set `minimumZoomScale = 1`, `maximumZoomScale = 1`, `bouncesZoom = false` and turn off `pinchGestureRecognizer` on the `WKWebView`, and inject a user script at document end that rewrites the viewport meta, adds `touch-action: manipulation` and calls `preventDefault()` on `gesturestart`, `gesturechange` and `dblclick`.
- Capacitor projects get `"zoomEnabled": false` (and `ios.zoomEnabled: false`) in `capacitor.config.json`, which Capacitor's bridge honours for its own `WKWebView`.
- The framework prompts tell the AI to keep the same viewport meta and `touch-action: manipulation` rules on every screen it writes, including after **Edit with AI**.

## Device plugins and their Info.plist keys

**Vanilla WebView** ships lightweight handlers implemented directly in `WebViewBridge.swift` (only the handlers you tick are compiled into the bridge):

- **Haptics**, **Share**, **Device Info**, **Clipboard** — callable from JavaScript with `window.webkit.messageHandlers.nativeBridge.postMessage({ action: "haptics", ... })`. None requires an `Info.plist` usage string.

**Capacitor** maps to the official npm packages (`@capacitor/camera`, `@capacitor/geolocation`, `@capacitor/haptics`, `@capacitor/filesystem`, `@capacitor/preferences`, `@capacitor/share`, `@capacitor/local-notifications`). Camera adds `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription` and `NSPhotoLibraryAddUsageDescription`; Geolocation adds `NSLocationWhenInUseUsageDescription`; the other plugins add no privacy key. If you enable Capacitor in Advanced **Edit with AI**, adding or removing a device plugin updates the project's `package.json` dependencies before applying the changes.

**Tauri v2** maps to the official Tauri v2 plugin crates. Only plugins that work on **iOS** are offered — each one ships as its own folder inside the app (`App/Resources/TauriPlugins.bundle/<id>/manifest.json` + `register.rs`), so the catalog is data, not code, and the plugin files are **imported into a project only when you tick them**:

- **Camera** — `tauri-plugin-nativecamera` — live camera preview and photo capture. Adds `NSCameraUsageDescription`, `NSPhotoLibraryUsageDescription` and `NSPhotoLibraryAddUsageDescription`.
- **Geolocation** — `tauri-plugin-geolocation` — current position and watch location. Adds `NSLocationWhenInUseUsageDescription`.
- **Haptics** — `tauri-plugin-haptics` — impact and notification haptic feedback. No privacy key.
- **Filesystem** — `tauri-plugin-fs` — read and write files in the app's storage. No privacy key. The official Tauri support table lists iOS as *untested* for this crate.
- **Notifications** — `tauri-plugin-notification` — native notifications; permission is asked at runtime. No privacy key.
- **Share** — `tauri-plugin-share` — native share sheet for text, links and files. No privacy key.
- **Biometrics** — `tauri-plugin-biometric` — Face ID / Touch ID authentication. Adds `NSFaceIDUsageDescription`.
- **Clipboard** — `tauri-plugin-clipboard-manager` — read and write plain-text clipboard content. No privacy key.
- **Dialog** — `tauri-plugin-dialog` — native open/save and message dialogs (the folder picker is not supported on iOS). No privacy key.
- **Persistent store** — `tauri-plugin-store` — persistent JSON key-value store saved to an app file. No privacy key.
- **SQL database** — `tauri-plugin-sql` — SQLite from the web layer; the crate's `sqlite` feature is enabled automatically. No privacy key.
- **HTTP client** — `tauri-plugin-http` — Rust HTTP client that bypasses browser CORS. `http:default` still needs an allowed URL scope in `capabilities/default.json`. No privacy key.
- **Logging** — `tauri-plugin-log` — Rust logging to stdout and a rotating log file, callable from JavaScript. No privacy key.
- **Opener** — `tauri-plugin-opener` — open `https`/`http`/`mailto`/`tel` links in the system browser or app. No privacy key.
- **Upload & download** — `tauri-plugin-upload` — upload files over HTTP and download files with progress callbacks. No privacy key.
- **Barcode scanner** — `tauri-plugin-barcode-scanner` — scan QR codes and barcodes with the camera. Adds `NSCameraUsageDescription`. This crate is mobile-only, so it is added under an iOS/Android Cargo target section.

Plugins that do **not** work on iOS (autostart, CLI, positioner, single-instance, updater, window-state) and the ones the official support table lists as unknown (shell, process, stronghold, websocket, localhost, global-shortcut, persisted-scope) are never offered.

### Bundled plugin modules — loaded only when a plugin is selected

Each bundled plugin folder holds two files: a `manifest.json` (crate name and version, Cargo features or mobile target, Tauri capability permissions, `Info.plist` keys, JS example, iOS support level) and a `register.rs` with the tiny Rust glue that registers the plugin. When you create or edit a Tauri project, the app copies **only the selected plugins** into it:

- `src-tauri/src/plugins/<plugin>.rs` — one file per selected plugin, copied from its `register.rs` (for example `tauri_plugin_clipboard_manager::init()`); plugins with hyphens use an underscore module name (`barcode_scanner.rs`).
- `src-tauri/src/plugins/mod.rs` — a generated list with just the selected modules.
- `src-tauri/src/lib.rs` — builds the Tauri app and calls `plugins::<plugin>::register(builder)` for each selected module (no `mod plugins;` when nothing is ticked).
- `src-tauri/Cargo.toml` — one dependency per selected plugin, plus the crate's Cargo features (`tauri-plugin-sql = { version = "2", features = ["sqlite"] }`) and the mobile-only target section when needed.
- `src-tauri/capabilities/default.json` — the selected plugins' permissions.

Unticking a plugin in **Edit with AI** removes its module and its `mod.rs` entry again, so a project never carries plugins it does not use. The crate sources themselves are still downloaded by Cargo from crates.io on the first build through the private Rust toolchain — only the manifests and Rust glue live in the app package, which keeps the download small.

**Tauri v2** maps to the official Tauri v2 plugin crates. The plugin catalog is also readable from a terminal with `--tauri-plugins`.

For Tauri the required **`Info.plist` privacy keys and capabilities are synced automatically**: each checked plugin adds its Rust crate to `src-tauri/Cargo.toml`, its permissions to `src-tauri/capabilities/default.json` (for example `nativecamera:default`, `geolocation:default`, `biometric:default`, `clipboard-manager:allow-read-text`) and its `Info.plist` usage strings to the project. The frontend calls them through the Tauri v2 API (`invoke('plugin:<name>|<command>', payload)`).

## iPhone Duo foldable support (Capacitor)

For a Capacitor 9 project you can tick **iPhone Duo foldable support** in the Framework panel of New Project (or Advanced **Edit with AI** for an existing Capacitor project). It uses the open-source [`@erkamyaman/capacitor-foldable`](https://github.com/erkamyaman/capacitor-foldable) 9.x plugin (`npm` package, Swift Package iOS 16+) and adds everything a foldable web app needs:

- **package.json:** adds `"@erkamyaman/capacitor-foldable": "^9.2.0"`; `npm install` and `npx cap sync ios` then add its Swift package (`ErkamyamanCapacitorFoldable`) and `FoldablePlugin` module to `CapApp-SPM`.
- **Native bridge:** `App/CapacitorBridgeView.swift` imports `FoldablePlugin` and returns `FoldableBridgeViewController()` instead of `CAPBridgeViewController()` — the plugin's drop-in controller that lets JavaScript choose vertical-bar behaviour (`setVerticalBarBehavior`).
- **www/foldable.css:** generated fold layout rules. The flat layout stays first; when a fold is reported the starter uses a two-pane grid that splits exactly on `var(--fold-left)` / `var(--fold-top)` with the keep-clear band as the middle track (`max(12px, var(--fold-width, 0px))`), supports both vertical (landscape) and horizontal (upright) creases, respects safe areas and `.vertical-bars-leading` / `.vertical-bars-trailing`, pauses animations while `.folding`, keeps 44 pt targets and hides fold-only panes on the outer display.
- **www/foldable.js:** loads `Capacitor.Plugins.Foldable` (no bundler needed), reads `getFoldState()`, `getBarPlacement()`, `getHingeAngle()` and `getSizeClass()`, listens to `foldStateChange`, `layoutChange`, `barPlacementChange`, `hingeAngleChange`, `sizeClassChange` and `foldingChange`, and writes `--fold-left`, `--fold-top`, `--fold-width`, `--fold-height`, `--fold-margin-*`, `.fold-vertical`/`.fold-horizontal`, `.tabletop`/`.book`/`.flat`, `.vertical-bars-*` and `.folding` onto `<html>`. It also exposes `window.iPhoneDuo.foldable` and `window.iPhoneDuo.refresh()`. The starter footer shows the current fold/posture/angle/bar placement.
- **starter `www/index.html`:** links `foldable.css`, loads `foldable.js`, uses the `.duo-layout` two-pane helper and includes a `#fold-status` readout.
- **AI prompt:** the coding agent gets a dedicated **IPHONE DUO FOLDABLE (ACTIVE)** section: build one responsive layout that expands (no per-pose screens), split on fold variables never 50%, handle both orientations, keep content and targets out of the crease, keep source order, do not use `screen.width`/fixed heights/orientation media queries, do not poll, and leave bar placement automatic except for immersive bar-less layouts. It may call `Capacitor.Plugins.Foldable` (`isDeviceFoldable`, `getFoldState`, `getHingeAngle`, `getReservedRegions`, `getBarPlacement`, `getSizeClass`, `setVerticalBarBehavior`, `addListener`) directly.

The choice is stored per project (`iphone_duo` in `settings.sqlite3`, `.iosproject` draft and project context cache). It is only available for **Capacitor** (the plugin is Capacitor-only; Vanilla WebView and Tauri show a hint instead). The CLI supports `--create-project … --framework capacitor --iphone-duo` (and rejects `--iphone-duo` with WebView or Tauri). In Advanced **Edit with AI**, toggling the checkbox on an existing Capacitor project rewrites `package.json`, the thin bridge and writes the foldable web files before the changes are applied.

To test on the **iPhone Duo simulator**: install Xcode 27.1 or later with the iOS 27.1+ simulator, build with that Xcode, run on an iPhone Duo simulator and open/close/half-fold/rotate it in DeviceHub. On the outer display the app gets no fold classes (flat single-column); open flat or half-open the inner display to see `--fold-*` and the two-pane layout. In a terminal use `xcrun simctl io <device> screenshot --display=1` (outer) and `--display=3` (inner). Xcode 27.1+ is also needed for Apple's full-display, vertical-bar "optimized for iPhone Duo" behaviour; older SDKs still run the app in a centered window. A desktop browser preview shows the flat layout only (the plugin is native).

## How the coding agent uses your selected device plugins

Each project's checked device plugins are written to the project database (`device_plugins`), the `.iosproject` draft, `package.json` (Capacitor npm packages) or `src-tauri/Cargo.toml` + `src-tauri/capabilities/default.json` (Tauri Rust crates and permissions), `project.yml` (`Info.plist` privacy keys) and the generated native bridge. The coding agent receives only the checked plugins, with their Capacitor/WebView/Tauri JavaScript API examples, and is told not to call unselected plugins or browser `getUserMedia` fallbacks. For web frameworks the prompt excludes SwiftUI permission, capability, Swift Package, Lottie and Swift Testing sections; if the model replies with SwiftUI files the automatic correction prompt asks for a complete web app instead. Developer credit (name and optional `www/DeveloperLogo.png`) is rendered in the web UI.

## What happens during a build

Before Xcode builds a framework project, the pipeline runs the required steps and shows their output in the Build Log — never silently:

**Capacitor**

1. `npm install --no-audit --no-fund` (installs Capacitor core, iOS and the selected plugin packages into this project's `node_modules`);
2. `npm run build` only when the project's `package.json` defines a `build` script;
3. `npx cap sync ios` (copies `www/` into the iOS app's `public` folder and writes `ios/App/CapApp-SPM/Package.swift`, including one local package entry per selected plugin).

**Tauri v2**

1. `cargo build --release --target aarch64-apple-ios` (or `aarch64-apple-ios-sim` for a Simulator build) inside `src-tauri/`, using the app's private Rust toolchain with `RUSTUP_HOME` and `CARGO_HOME` scoped to the app's own folder;
2. the compiled static library is copied to `RustLib/` in the project so the Xcode app target links it (`-lapp_core`).

Then XcodeGen generates the project and Xcode builds it normally. The `CapApp-SPM` package uses swift-tools-version 5.9 and `.iOS(.v16)`, while your app target keeps the minimum iOS version you chose. A build stops with a clear Doctor message and Install button if Node.js, npm, Rust, Cargo, the iOS targets, tauri-cli or Xcode is missing or too old.

## CLI diagnostics

Both framework plugins can be checked and prepared from a terminal, which is the quickest way to see what a build is missing:

    iOS Build Assistant --framework-check capacitor
    iOS Build Assistant --framework-check tauri
    iOS Build Assistant --prepare-framework /path/to/MyTauriApp
    iOS Build Assistant --doctor

`--framework-check` prints the requirement checklist for the chosen framework and exits non-zero when something is missing. `--prepare-framework` detects the framework in a project folder and runs its preparation steps (npm install / cap sync ios for Capacitor, the Cargo build for Tauri) so you can verify the toolchain without starting a full Xcode build.

## Notes and limits

- Framework plugins are **Advanced-only**: Easy mode hides the Frameworks settings tab and the framework picker in New Project, and always creates SwiftUI projects.
- The framework choice and device plugins are stored per project in `settings.sqlite3` (`framework_plugin_id`, `device_plugins`) and in the `.iosproject` draft file. Existing SwiftUI projects and older drafts keep their default behavior.
- **Deselecting Capacitor asks before deleting the framework:** turning off the Capacitor switch in **Settings → Frameworks** opens a confirmation with **Cancel**, **Disable — Keep Framework** and **Disable & Delete Framework**. Deleting removes the local framework runtime from `~/Library/Application Support/iOS Build Assistant/Frameworks` (private Node.js and framework files) and reports the freed size; existing Capacitor project folders and their `node_modules` on disk are never touched and must be deleted separately if no longer wanted. The private Rust toolchain has its own **Remove private Rust & Tauri** button and is never deleted by the Capacitor cleanup.
- **Framework content is excluded from Backup & Sync:** Capacitor/WebView/Tauri projects, their `www/`/`dist/` + `ios/App`/`CapApp-SPM`/`src-tauri` shells, `node_modules`, Cargo build output and the private Node.js and Rust runtimes are not copied or exported into `.iosbasetup` backups or iCloud Drive sync because they can be very large. The backup preview reports how many framework projects were skipped; native SwiftUI projects are still backed up normally. Transfer framework projects via Git/GitHub or recreate them on the other Mac.
- WebView, Capacitor and Tauri apps are native iOS shells around web content; App Store review guideline 4.2 asks that such apps offer more than a repackaged website, so add real value and native integration.
- Without a Mac's Node.js installed, the private runtime in your user Library folder is the only Node.js the app installs; you can remove it at any time in **Settings → Frameworks**. The same is true for Rust: the private Rust toolchain is only installed when you ask for it, and **Remove private Rust & Tauri** deletes it in one click when you no longer need it.

The Complete Help PDF includes a hand-drawn visual guide page for this topic before this topic.

## Related Help topics

- **Easy and Advanced setup** for where the Frameworks tab and framework picker appear.
- **Environment & Setup** for Xcode, XcodeGen and Node.js toolchain checks.
- **Settings Database** for where framework and device plugin choices are stored.

## Framework badges across the app

Projects created with a framework plugin are labelled everywhere a project list appears — **Open Project from Database**, **Recent Projects**, project pickers and wizard summaries. Native projects show the SwiftUI badge; each `FrameworkPlugin` declares `badgeTitle` (short label such as Capacitor, Tauri or WebView) and `iconName` (SF Symbol, such as `square.stack.3d.up.fill`, `gearshape.2.fill` or `safari.fill`) in `FrameworkCatalog`. Adding a future plugin to the catalog with those two fields automatically gives it the correct icon and label in every project list and picker, with no changes to the list views.


## Godot 4 projects

- **iOS-only:** every Godot 4 project created with this app is an iOS app for iPhone/iPad. Only the `"iOS"` export preset is generated in `godot/export_presets.cfg` — no Android, web, macOS, Windows or Linux presets — and the coding agent is told to keep the project iOS-only.
- **Project layout:** `<AppName>/godot/project.godot` (mobile renderer, portrait 393×852 viewport, `stretch/mode="canvas_items"`, `stretch/aspect="expand"`, touch emulation), `godot/export_presets.cfg` with the `"iOS"` preset (`platform="iOS"`, bundle identifier, `short_version`, `version`, `signature`, `export_path="../ios-export/<AppName>.xcodeproj"` and privacy usage keys/flags for the selected plugins), starter `godot/scenes/Main.tscn`, `godot/scripts/Main.gd` and `godot/icon.svg`. `.gitignore` excludes `godot/.godot/` and `ios-export/`.
- **Export icons in their own folder:** Godot 4.8 checks every iOS icon slot of the export preset and fails the whole export when one is missing or empty. The app owns that set for you: `godot/icons/` holds one PNG per required slot (App Store 1024, iPhone 120/180, iPad 152/167, iOS 128/136/192, notification 40/60/76/114, settings 58/87, spotlight 80/120) — all generated from your project's own 1024 app icon — and every `icons/<slot>` entry in the preset points at those files. The folder is written/refreshed before every export (identical files are skipped, so changing the app icon in Edit with AI is carried into the next export) and it can be deleted with the project; if it ever goes missing, the next build recreates it from the app icon.
- **Native device plugins:** Game Center, Haptics, Camera, In-App Purchase, Push Notifications and Microphone. Checked plugins sync their Info.plist privacy keys (NSCameraUsageDescription, NSMicrophoneUsageDescription, NSPhotoLibraryUsageDescription, NSPhotoLibraryAddUsageDescription) and export flags into `godot/export_presets.cfg`; the device plugin checklist in New Project / Edit with AI stays per app.
- **AI editing:** the coding agent writes GDScript 2.0 (`.gd`), scenes (`.tscn`), resources (`.tres`), `project.godot`/`.cfg` and `.json`/`.svg`/`.png` files **inside `godot/` only**; Swift files are rejected for Godot projects. `swiftc -parse` is skipped for `.gd`/`.tscn`; instead, when the `godot` binary is available, the app runs a lightweight headless check (`godot --headless --path godot --quit`) and reports script/scene errors. Auto-verify after edit does the same.
- **Builds:** before xcodebuild, the app runs `godot --headless --path "<AppName>/godot" --export-debug "iOS" "<AppName>/ios-export/<AppName>.xcodeproj"` for Debug/Simulator (or `--export-release` for Release/Device), streaming Godot's output into the Build Log, then points xcodebuild at the exported Xcode project. Missing Godot binary/templates/preset are classified as **framework setup errors** — Fix with AI is not offered for them.
- **CLI:** `iOS Build Assistant --doctor godot` (or `--framework-check godot4`) checks the binary and templates; `--prepare-framework <project-folder>` also works for Godot projects.
- **Godot MCP:** a built-in stdio MCP server ("Godot MCP", id `godot`, `npx -y @coding-solo/godot-mcp`, `GODOT_PATH` auto-detected) is seeded for every installation, **off by default**. Enable it (and optionally Allow agent to call tools) in Settings → MCP, or mention `@mcp:godot` in a prompt. When a Godot 4 project is selected, the prompt bar suggests `@mcp:godot`. It requires Node.js/`npx` and needs no iOS export templates.

## Godot 4 example game — OrbTap

A complete, tiny Godot 4 game ships as the reference example in `Examples/OrbTap` in the repository (with its README). It uses the same files the Godot 4 scaffold and AI agent produce:

- **How to create it:** Advanced mode → **New Project** → Framework **Godot 4** (always iOS) → press the **Godot game** quick-start chip (it fills the name `OrbTap`, a portrait iPhone target, the prompt and an icon description), then **Create with AI**. The agent returns `godot/project.godot`, `godot/scenes/Main.tscn`, `godot/scripts/Main.gd` and `godot/icon.svg`.
- **What the game does:** glowing orbs appear at random positions; tap them before they fade. Each tap scores 10 points plus a combo bonus, three missed orbs cost the three hearts, and the round lasts 30 seconds. It has a start screen, an in-game HUD (score, combo, countdown ring, hearts, best), a game-over screen with best score saved under `user://orbtap.cfg`, a dark starfield with drawn primitives (no external assets), touch + Simulator click input, and safe-area-aware layout via `DisplayServer.get_display_safe_area()`.
- **Build:** the app runs `godot --headless --export-debug "iOS"` (Simulator) or `--export-release "iOS"` (Device) to `ios-export/OrbTap.xcodeproj` and then xcodebuild. The example project uses the Haptics device plugin (`device_plugins="haptics"`).
- **Templates note:** if the installed Godot iOS export templates ship an x86_64-only simulator `libgodot.a` (seen with Godot 4.8.0 official templates), Apple Silicon Simulator builds cannot link. The app reports that as a framework setup error and offers no Fix with AI; install templates with arm64 Simulator support or build for a real Device.

![OrbTap start screen: ORBTAP title, instructions, 30 SECONDS card, TAP TO START button and decorative glowing orbs on a dark starfield.](help-godot-orbtap-start)

![OrbTap gameplay: HUD with SCORE 10, TIME 28.4 inside a ring, three lives hearts and BEST 32, a blue glowing orb with a lifetime ring, a purple orb and a +10 flash ring.](help-godot-orbtap-play)

