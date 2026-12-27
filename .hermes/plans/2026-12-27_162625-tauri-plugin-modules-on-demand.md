# Tauri iOS plugin modules — bundled in the app, imported per project on demand

> **For Hermes:** Use subagent-driven-development skill to implement this plan task-by-task.

**Goal:** Ship each iOS-capable Tauri v2 plugin as its own data + source file inside the iOS Build Assistant app bundle, and copy/import only the selected plugins into a generated Tauri project when it is created or edited.

**Architecture:** A `TauriPlugins.bundle` (folder reference in `project.yml`, so the layout survives in `Contents/Resources/TauriPlugins/`) holds one folder per plugin with `manifest.json` (crate, version, permissions, Info.plist keys, iOS support) and an optional `register.rs`. `TauriPluginCatalog` reads it at runtime and feeds `FrameworkCatalog`, `TauriProjectFiles` and `FrameworkSupport.updateTauriProjectFiles`, which write a per-plugin Rust module into `src-tauri/src/plugins/<id>.rs` and a generated `plugins/mod.rs` that lists only the selected plugins. Cargo still downloads the crates from crates.io through the private toolchain (no crate sources in the DMG); only metadata and the small Rust glue live in the app package.

**Tech Stack:** Swift 5 / SwiftUI (app), Rust + Tauri v2 (generated project), XcodeGen (`project.yml`), Cargo private toolchain, SQLite-backed settings.

---

## Standing rules (already recorded in the skill)

- After every batch: build Debug **and** Release, run focused tests, commit on `test`, fast-forward `main`, push both.
- Keep README, CHANGELOG, in-app Help (`App/Resources/HelpDocs`), `docs/index.html` and a matching Help diagram in sync.
- Rebuild the DMG (`./scripts/make_dmg.sh`), copy it to `~/Downloads/` and install the Release app to `/Applications`, then verify `CFBundleShortVersionString`/`CFBundleVersion`.

## Current state (verified in the repo)

- `App/FrameworkPlugins.swift`: `FrameworkDevicePlugin` has `id, name, summary, npmPackage, requiredPermissions, jsExample, rustCrate, rustCrateVersion, tauriPermissions`. The Tauri list is hardcoded in `FrameworkCatalog.tauri.devicePlugins` (camera, geolocation, haptics, filesystem, notifications, share, biometrics).
- `App/TauriPlugin.swift` → `TauriProjectFiles.cargoTOML / capabilityJSON / libRS` build `Cargo.toml`, `capabilities/default.json` and `src/lib.rs` from `devicePluginIDs`; `FrameworkSupport.updateTauriProjectFiles(in:appName:devicePluginIDs:)` rewrites them when the selection changes.
- `project.yml` has `sources: [App]`; `App/Resources/HelpDocs` and `App/Resources/Help` are bundled and `HelpMarkdown` already handles nested-then-flat lookup (`Bundle.main.urls(forResourcesWithExtension:subdirectory:)`).
- Tauri camera uses the community crate `tauri-plugin-nativecamera` (official `tauri-plugin-camera` is Android only), with `llvm-tools` installed for its Swift export.

## iOS-capable Tauri plugin catalog (from tauri-apps/plugins-workspace README support table)

Only these official plugins are ✅ or partially supported on iOS and may appear in the catalog:

| id | crate | JS package | iOS | Info.plist / entitlements |
|---|---|---|---|---|
| barcode-scanner | tauri-plugin-barcode-scanner | @tauri-apps/plugin-barcode-scanner | ✅ | NSCameraUsageDescription |
| biometric | tauri-plugin-biometric | @tauri-apps/plugin-biometric | ✅ | NSFaceIDUsageDescription |
| clipboard-manager | tauri-plugin-clipboard-manager | @tauri-apps/plugin-clipboard-manager | ✅ | — |
| deep-link | tauri-plugin-deep-link | @tauri-apps/plugin-deep-link | ✅ | URL scheme in Info.plist |
| dialog | tauri-plugin-dialog | @tauri-apps/plugin-dialog | ✅ | — |
| geolocation | tauri-plugin-geolocation | @tauri-apps/plugin-geolocation | ✅ | NSLocationWhenInUseUsageDescription |
| haptics | tauri-plugin-haptics | @tauri-apps/plugin-haptics | ✅ | — |
| http | tauri-plugin-http | @tauri-apps/plugin-http | ✅ | — |
| log | tauri-plugin-log | @tauri-apps/plugin-log | ✅ | — |
| nfc | tauri-plugin-nfc | @tauri-apps/plugin-nfc | ✅ | NFCReaderUsageDescription + NFC entitlement (extra signing) |
| notification | tauri-plugin-notification | @tauri-apps/plugin-notification | ✅ | — |
| opener | tauri-plugin-opener | @tauri-apps/plugin-opener | ✅ | — |
| os | tauri-plugin-os | @tauri-apps/plugin-os | ✅ | — (always included) |
| sql | tauri-plugin-sql | @tauri-apps/plugin-sql | ✅ | — |
| store | tauri-plugin-store | @tauri-apps/plugin-store | ✅ | — |
| upload | tauri-plugin-upload | @tauri-apps/plugin-upload | ✅ | — |
| camera (community, existing) | tauri-plugin-nativecamera | — | ✅ | NSCameraUsageDescription + photo library |
| share (community, existing) | tauri-plugin-share | — | ✅ | — |
| filesystem (existing, official table shows “?”) | tauri-plugin-fs | @tauri-apps/plugin-fs | ? | keep, marked “untested on iOS” |

Never list (not supported on iOS): autostart, cli, positioner, single-instance, updater, window-state.
Do not add (unknown on iOS): global-shortcut, localhost, persisted-scope, process, shell, stronghold, websocket.

## Proposed bundle layout

```
App/Resources/TauriPlugins.bundle/
  haptics/
    manifest.json
    register.rs
  clipboard-manager/
    manifest.json
    register.rs
  ...
```

`manifest.json`:

```json
{
  "id": "haptics",
  "name": "Haptics",
  "summary": "Impact and notification haptic feedback.",
  "iosSupport": "supported",
  "crate": "tauri-plugin-haptics",
  "crateVersion": "2",
  "tauriPermissions": ["haptics:default"],
  "infoPlistKeys": [],
  "entitlements": [],
  "jsUsage": "window.__TAURI__.haptics.impactFeedback('medium')"
}
```

`register.rs` (small, plugin specific where needed):

```rust
// Tauri plugin: Haptics (tauri-plugin-haptics)
pub fn register<R: tauri::Runtime>(builder: tauri::Builder<R>) -> tauri::Builder<R> {
    builder.plugin(tauri_plugin_haptics::init())
}
```

## Step-by-step plan

### Task 1 — Bundle folder + XcodeGen folder reference

**Objective:** Make `App/Resources/TauriPlugins.bundle` land in `Contents/Resources/TauriPlugins.bundle` with its subfolders intact.

**Files:**
- Create: `App/Resources/TauriPlugins.bundle/<id>/manifest.json`, `register.rs` (one per plugin above)
- Modify: `project.yml` (add the bundle as a resource with `type: folder` / `buildPhase: resources`)

**Step 1:** Create `haptics` + `clipboard-manager` folders with the two files above.
**Step 2:** Add to `project.yml`:

```yaml
    sources:
      - App
        excludes:
          - "Resources/TauriPlugins.bundle"
      - path: App/Resources/TauriPlugins.bundle
        type: folder
        buildPhase: resources
```
**Step 3:** Run `/opt/homebrew/bin/xcodegen generate`, build Debug, then `ls ".build-dev/Build/Products/Debug/iOS Build Assistant.app/Contents/Resources/TauriPlugins.bundle"` — expected: the plugin folders listed with their files.
**Step 4:** Commit (`feat(tauri): bundle plugin manifest folders`).

### Task 2 — Runtime catalog loader

**Objective:** Read the bundle into Swift at launch and expose it to the existing catalog.

**Files:**
- Create: `App/TauriPluginCatalog.swift`
- Test: `Tests/quota_tests.swift` (new `tauriCatalog` block)

**Step 1: Write the failing test**

```swift
let modules = TauriPluginCatalog.iosModules(bundle: .main)
check(!modules.isEmpty, "the Tauri plugin catalog loads iOS-capable modules from the app bundle")
check(modules.allSatisfy { $0.iosSupported }, "the Tauri plugin catalog only lists iOS-capable plugins")
check(modules.contains { $0.id == "haptics" && $0.crate == "tauri-plugin-haptics" }, "haptics module is present with its crate")
```

**Step 2:** Run the test — expected FAIL (symbol missing).

**Step 3: Implement**

```swift
struct TauriPluginModule: Codable, Identifiable, Hashable {
    let id: String
    let name: String
    let summary: String
    let iosSupport: String          // "supported" | "untested"
    let crate: String
    let crateVersion: String?
    let tauriPermissions: [String]
    let infoPlistKeys: [String]
    let entitlements: [String]
    let jsUsage: String?
    var iosSupported: Bool { iosSupport == "supported" || iosSupport == "untested" }

    var registerSource: String? {
        // register.rs next to manifest.json, read lazily by TauriPluginCatalog
    }
}

enum TauriPluginCatalog {
    static func modules(in bundle: Bundle = .main) -> [TauriPluginModule]
    static func iosModules(bundle: Bundle = .main) -> [TauriPluginModule]
    static func module(id: String, bundle: Bundle = .main) -> TauriPluginModule?
    static func registerSnippet(id: String, bundle: Bundle = .main) -> String?
}
```

Resolution order in `modules(in:)`: `bundle.urls(forResourcesWithExtension: "json", subdirectory: "TauriPlugins")`, then `bundle.url(forResource: "TauriPlugins", withExtension: "bundle")` → `Bundle(url:)`, then flat lookup (unit-test binaries have no bundle — tests pass an explicit `Bundle` or a `TauriPluginCatalog.resetForTesting()` seam). Cache in a `nonisolated(unsafe) static var cache`.

**Step 4:** Run the test — expected PASS. **Step 5:** Commit.

### Task 3 — Feed `FrameworkCatalog` from the bundle

**Objective:** `FrameworkCatalog.tauri.devicePlugins` comes from the bundled manifests, mapping onto the existing `FrameworkDevicePlugin` fields, with the hardcoded list kept only as a fallback when the bundle is missing.

**Files:**
- Modify: `App/FrameworkPlugins.swift`
- Test: `Tests/quota_tests.swift`

**Step 1:** Test:

```swift
let tauriIDs = Set(FrameworkCatalog.tauri.devicePlugins.map(\.id))
check(tauriIDs.contains("clipboard-manager") && tauriIDs.contains("haptics"), "Tauri device plugins come from the bundled manifests")
check(!tauriIDs.contains("autostart") && !tauriIDs.contains("updater"), "non-iOS Tauri plugins are never offered")
```

**Step 2:** Implement `FrameworkCatalog.tauriDevicePlugins()` reading `TauriPluginCatalog.iosModules()` and mapping:
`rustCrate = crate`, `rustCrateVersion = crateVersion`, `tauriPermissions`, `requiredPermissions = AppPermission` from `infoPlistKeys`, `summary`, `jsExample = jsUsage ?? ""`, `npmPackage = nil` (or the `@tauri-apps/plugin-*` JS package stored in the manifest).

**Step 3:** Keep `FrameworkSupport.updateTauriProjectFiles` and the prompts (`FrameworkSupport.tauriPromptSection`) reading the same catalog so nothing hardcodes plugin names.

**Step 4:** Run tests + build; commit.

### Task 4 — Per-project plugin modules (`src/plugins/<id>.rs`)

**Objective:** When a project selects plugins, only those Rust modules are written into its `src-tauri/`, so the project contains just what it uses.

**Files:**
- Modify: `App/TauriPlugin.swift` (`TauriProjectFiles`)
- Modify: `App/FrameworkPlugins.swift` (`updateTauriProjectFiles`)
- Modify: `App/FrameworkScaffold.swift` (Tauri starter files call the new writer)
- Test: `Tests/quota_tests.swift`

**Step 1:** Test:

```swift
let files = TauriProjectFiles.pluginFiles(devicePluginIDs: ["haptics", "clipboard-manager"])
check(files.keys.sorted() == ["src/plugins/clipboard-manager.rs", "src/plugins/haptics.rs", "src/plugins/mod.rs"], "only selected Tauri plugins get a Rust module")
check(files["src/plugins/mod.rs"]?.contains("pub mod haptics;") == true && files["src/plugins/mod.rs"]?.contains("biometric") != true, "the plugins/mod.rs lists only the selected modules")
check(TauriProjectFiles.libRS(appName: "Demo", devicePluginIDs: ["haptics"]).contains("plugins::haptics::register(builder)"), "lib.rs registers plugins through the generated modules")
```

**Step 2:** Implement:

```swift
static func pluginFiles(devicePluginIDs: [String], bundle: Bundle = .main) -> [String: String] {
    let selected = FrameworkSupport.normalizedDevicePluginIDs(devicePluginIDs, frameworkID: FrameworkSupport.tauriID)
    var files: [String: String] = [:]
    for id in selected {
        guard let module = TauriPluginCatalog.module(id: id, bundle: bundle) else { continue }
        let source = TauriPluginCatalog.registerSnippet(id: id, bundle: bundle) ?? defaultRegister(module)
        files["src/plugins/\(id).rs"] = source
    }
    if !files.isEmpty {
        let modLines = selected.filter { files["src/plugins/\($0).rs"] != nil }.map { "pub mod \($0);" }.joined(separator: "\n")
        files["src/plugins/mod.rs"] = "// Generated by iOS Build Assistant — only the plugins selected for this app.\n" + modLines + "\n"
    }
    return files
}
```

`libRS` becomes:

```rust
mod plugins;

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    let builder = tauri::Builder::default().plugin(tauri_plugin_os::init());
    let builder = plugins::haptics::register(builder);
    builder
        .run(tauri::generate_context!())
        .expect("error while running tauri application");
}
```
(with no `mod plugins;` line when nothing is selected — keep the plain chain form so an empty selection still compiles).

**Step 3:** `updateTauriProjectFiles` writes every file in `pluginFiles(...)` and deletes any `src/plugins/*.rs` + `mod.rs` not in the current selection (so unticking a plugin removes its module and leaves no dead code).

**Step 4:** Run tests; create a real Tauri project with two new plugins through the CLI (`--create-project … --framework tauri --device-plugin clipboard-manager --device-plugin haptics`) and run `cargo build --release --target aarch64-apple-ios-sim` with the private toolchain env. Expected: success and `src/plugins/` contains exactly the two modules.

**Step 5:** Commit.

### Task 5 — New iOS plugins in the catalog, prompts and Help

**Objective:** Users can tick the new iOS-capable plugins and the AI knows their JS API.

**Files:**
- Create: `App/Resources/TauriPlugins.bundle/<id>/{manifest.json,register.rs}` for clipboard-manager, dialog, store, sql, http, log, deep-link, opener, barcode-scanner, nfc, upload (+ clipboard etc. from Task 1)
- Modify: `App/FrameworkPlugins.swift` (Tauri prompt section lists modules from the catalog with `jsUsage`)
- Modify: `App/NewProjectView.swift` / `App/FrameworksSettingsView.swift` only if the plugin grid needs scrolling for the longer list
- Help: `App/Resources/HelpDocs/28-frameworks.md`

**Step 1:** For each plugin verify from `https://v2.tauri.app/plugin/<id>/` the exact permission identifiers (`<id>:default` vs allow-*) and the Rust init expression; put them in `manifest.json`/`register.rs`.
**Step 2:** Special cases to encode in the manifest (never silently):
- `nfc`: `NFCReaderUsageDescription` Info.plist key, entitlement `com.apple.developer.nfc.readersession.formats` → mark `requiresExtraSigning: true`; the New Project checklist must warn (extra signing = team + profile).
- `deep-link`: URL scheme goes into `project.yml` Info.plist under `CFBundleURLTypes`.
- `barcode-scanner`: reuse `NSCameraUsageDescription`; do not duplicate with Camera.
- `sql`: default feature uses SQLite; keep crate defaults (no extra plugin feature flag in the manifest).
**Step 3:** Update `28-frameworks.md` with a table of iOS-capable Tauri plugins and a sentence that only iOS-supported plugins are offered.
**Step 4:** Tests: prompt section mentions each bundled plugin id; no non-iOS id appears in prompts. **Step 5:** Build + commit.

### Task 6 — Docs, Help diagram, website, version batch

**Files:** `README.md` (1.5.0 section or a 1.6.0 bump), `CHANGELOG.md`, `App/Resources/HelpDocs/22-whats-new.md`, `App/Resources/HelpDocs/28-frameworks.md`, `App/HelpDiagrams.swift` (Tauri diagram node for "bundled plugin modules"), `docs/index.html`.

**Step 1:** Add bullets describing the bundled plugin bundle and "only iOS plugins, imported per project".
**Step 2:** Bump version per the task-sized rule (feature → minor, e.g. 1.6.0) in `project.yml`, `App/AppWindows.swift`, `App/AppIconGenerator.swift`, `Tools/make_banner.py`, `README.md`; regenerate banner; recapture About/Help; run `swift scripts/check_readme_versions.swift`.
**Step 3:** `./scripts/make_dmg.sh`, reinstall `/Applications`, copy the DMG to `~/Downloads`, commit on `test`, fast-forward `main`, push both.

## Files likely to change

- New: `App/TauriPluginCatalog.swift`, `App/Resources/TauriPlugins.bundle/**`
- Changed: `App/TauriPlugin.swift`, `App/FrameworkPlugins.swift`, `App/FrameworkScaffold.swift`, `project.yml`, `Tests/quota_tests.swift`, docs/Help/website files
- Optional: `App/WorkspaceToolsSettingsView.swift` (Doctor Tauri target lists bundled modules)

## Tests / validation

- `Tests/quota_tests.swift`: catalog loading, iOS-only filter, per-project `pluginFiles`, `libRS` shape, selection change removes files.
- Real build: generated Tauri project with `clipboard-manager` + `haptics` compiles for `aarch64-apple-ios-sim`, links `libapp_core.a`, and launches on a simulator.
- `make_dmg.sh` + mount: `Contents/Resources/TauriPlugins.bundle/<id>/manifest.json` present.
- `swift scripts/check_readme_versions.swift` passes.

## Risks, tradeoffs, open questions

1. **Crates still come from crates.io at first build.** Bundling only manifests and glue keeps the DMG at ~26 MB; an offline build would need `cargo vendor` per plugin (hundreds of MB). If offline is required later, cache vendored crates under `~/Library/Application Support/iOS Build Assistant/Frameworks/tauri-plugin-cache/<id>/` on first install instead of in the DMG.
2. **Plugin APIs drift.** Each `manifest.json` pins a crate version line; add a small `tauriPlugins.version.v1` check or bump manifest versions when Tauri 2.x changes.
3. **`tauri-plugin-fs` is “?” on iOS** in the official table — already shipped for Filesystem; mark it `iosSupport: "untested"` in its manifest and keep it selectable with the existing caveat.
4. **NFC and deep-link need project-level config** (entitlement / URL scheme) that the current Tauri generator does not write — either implement in Task 5 or leave both out of the first batch.
5. **`plugins::<id>::register` generic bound** — verify every bundled `register.rs` actually compiles with `tauri::Builder<R>` for a generic `R`; plugins whose `init()` is not generic need a concrete `tauri::Wry` signature (test with one plugin of each kind before adding the rest).
6. **Test binary has no app bundle** — unit tests must inject a bundle URL or a fake directory; never make `TauriPluginCatalog` depend on `Bundle.main` alone.
