# Other iOS Frameworks via Plugins — Feasibility & Implementation Plan

> **Status:** RESEARCH + PLAN ONLY — no app code changed.
> **Scope:** Check whether other iOS app frameworks can be added to iOS Build Assistant as importable plugins, what is possible today (research read December 2026), what the plugin contract must cover, and a phased plan.
> **For Hermes:** Use `subagent-driven-development` when implementing, task by task.

**Goal:** Add framework support through a **Framework Plugin** system: built-in framework plugins first, then user-importable declarative plugins, so iOS Build Assistant can build/run/edit projects made with Flutter, React Native/Expo, Capacitor/Ionic and possibly Kotlin Multiplatform, .NET MAUI and Tauri — without shipping a new app release for every toolchain.

**Architecture:** Declarative plugin manifests (`*.iosbaframework`) + an in-app `FrameworkPluginRegistry` + a `ToolchainAdapter` refactor that turns the current Swift/XcodeGen-only pipeline into a generic recipe pipeline (detect → prepare → build/archive → locate artifact → install → export). No arbitrary native dylib loading in v1.

**Tech Stack:** Swift, SQLite, `Process` argv execution (no shell interpolation), existing `Pipeline`/`BuildRequest`, `ProjectAdapter`, `CodingAgent`, `SchemeResolver`, `AppPermissions`, `AppIconGenerator`, `HelpDiagrams`.

---

## 1. Bottom line: is it possible?

**Yes — as declarative toolchain plugins for frameworks that can build headlessly on macOS.**

The current app has **no generic plugin loader** (only MCP servers, External Agents, Skills and preset bundles). But most of the heavy lifting already exists:
- `xcodebuild` archive/export + IPA/TestFlight upload (`App/Pipeline.swift`, `AppStoreConnect`).
- Simulator install/launch/screenshot/data container/push (`SimulatorQuickActions`, `DeviceManager`).
- Scheme resolver that picks the `.app` scheme instead of package schemes (`App/SchemeResolver.swift`).
- AI provider/agent runtime with workspace tools and file validation (`CodingAgent`, `AgentToolRuntime`).
- SQLite settings and migrations.

What is still Swift/XcodeGen-specific and must be abstracted:
- Project creation (`ProjectCreator` generates `project.yml` and SwiftUI templates).
- Project loading/editing (`ProjectAdapter` expects Swift files, `project.yml`, app icon set).
- Permission/capability editing (`AppPermissions`, `AppleCapabilities`, `UnitTestSupport`).
- Source scanner/pruner (`SwiftSourcePruner`, Swift syntax checks).
- AI prompts/skills and Fix-with-AI error parsing (Swift compiler oriented).
- Build pipeline assumes an Xcode project/workspace and an `xcodebuild archive` that produces `Products/Applications/*.app`.

**Recommended plugin strategy:**
1. **Built-in framework plugins** shipped in the app (same manifest schema, Swift implementation where needed) for the initial supported frameworks.
2. **External declarative plugins** imported via a `.iosbaframework` package (JSON manifest + templates/scripts), validated and approved by the user.
3. Only later consider native plugin bundles; avoid loading unsigned Swift dylibs entirely (hardened runtime, code signing, malware risk).

## 2. Web research — what is possible (December 2026)

| Framework | Language / UI | iOS build path on a Mac | Headless CLI? | App Store / TestFlight | Fit as a plugin |
|---|---|---|---|---|---|
| **Native SwiftUI / UIKit / ObjC** | Swift / ObjC / SwiftUI / UIKit | `xcodebuild -project/-workspace ... archive` | Yes | Yes, current pipeline | Already supported (native SwiftUI/XcodeGen); ObjC/native Xcode projects can be a simple plugin/later extension |
| **Flutter** | Dart, own renderer (Impeller/Skia) | `flutter pub get`, then `flutter build ipa` or `xcodebuild` on generated `ios/Runner.xcworkspace`/project scheme `Runner` | Yes (Flutter SDK required) | Yes, `flutter build ipa` / archive + export | **High** — plugin manifest can run `flutter` + `xcodebuild`; needs Flutter SDK detection |
| **React Native / Expo** | JS/TS + React; native components; Hermes; New Architecture default | `npm ci`, `npx expo prebuild --platform ios`, `pod install`, `xcodebuild -workspace ios/*.xcworkspace -scheme ... archive`; Metro for dev | Mostly (Node, npm, CocoaPods; prebuild generated `ios/`) | Yes, archive/export or EAS (optional) | **Medium-High** — plugin can declare prebuild/sync + xcodebuild; generation and native config are complex |
| **Capacitor / Ionic (web)** | HTML/CSS/JS inside WKWebView + native plugins | `npm run build`, `npx cap sync ios`, then `xcodebuild -project ios/App/App.xcodeproj -scheme App` or `cap build ios` | Yes (Node; Capacitor 8+ uses SwiftPM; Capacitor 9 requires Node 24 / Xcode 27 per docs) | Yes, archive/export (`cap build ios` supports export methods) | **High / easiest** — generated Xcode project is static-ish; plugins cover native permissions; pure web wrappers face App Store 4.2 minimum-functionality risk |
| **Kotlin Multiplatform / Compose Multiplatform** | Kotlin; Compose or native SwiftUI UI | Xcode project with Gradle build phase using `:shared:embedAndSignAppleFrameworkForXcode`; build with `xcodebuild` | Yes, but needs JDK 17 + Gradle + Kotlin toolchain; Xcode drives Gradle | Yes via archive/export | **Medium** — manifest can call xcodebuild after tool checks; creation/toolchain complexity high |
| **.NET MAUI** | C# / XAML; native controls | `dotnet build -f net10.0-ios`; `dotnet publish -f net10.0-ios -c Release -p:ArchiveOnBuild=true -p:RuntimeIdentifier=ios-arm64 -p:CodesignKey=... -p:CodesignProvision=...` (no xcodebuild archive step) | Yes, needs .NET SDK + MAUI workload on macOS | Yes, signed IPA from `dotnet publish` | **Medium/Low** — needs arbitrary custom build adapter (not just xcodebuild), heavy SDK/workload, no `.xcodeproj`/scheme, app artifact under `bin/.../publish` |
| **Tauri 2** | Rust backend + web frontend | `npm/cargo install @tauri-apps/cli`; `tauri ios init` then `tauri ios build` (release IPA) | Yes, needs Rust + Xcode + Node; CLI 2.13.1 (Dec 2026) supports `tauri ios build` with export methods | Yes via CLI/IPA export | **Medium/Low** — custom command adapter; Rust compile time; fewer iOS users; CLI moves fast |
| **Skip (Swift → Android)** | Swift + SwiftUI on iOS; Kotlin/Compose on Android | iOS side is **pure native SwiftUI** — current xcodebuild pipeline works unchanged; Android is the extra target | iOS yes; Android via Skip toolchain | iOS yes (native); Android separate | **Not a new iOS build plugin** — useful only as an “Export to Android” feature later |
| **Unity / Unreal / Godot** | C#/C++/GDScript engines | Export Xcode project via GUI/CLI templates, then xcodebuild; Unity/Unreal need editors/licenses; Godot needs export templates | Partial (batchmode/export CLI) | Possible but heavy | **Low for initial plugin wave** — huge binaries, editor licenses/templates, poor fit for file-based AI edits |
| **PWA / pure web** | HTML/CSS/JS | No native build; optional Capacitor wrapper | N/A | Not a native App Store app (unless wrapped) | Out of scope directly; use Capacitor plugin |
| **Xamarin** | C# | End of support May 2024; successor is .NET MAUI | — | — | Exclude |

**Key takeaways**
- Flutter, React Native/Expo, Capacitor/Ionic and Kotlin Multiplatform all finish with `xcodebuild` (or a CLI that produces `.app`/`.ipa`), so they fit a generic “prepare → xcodebuild archive/export → locate `.app`/`.ipa`” recipe.
- .NET MAUI and Tauri need a **custom build command adapter** (not xcodebuild archive), so the plugin contract must allow non-Xcodebuild recipes; this is feasible later.
- Game engines add editor licenses/templates, huge binaries and slow iteration; defer and keep as research-only.
- Skip is not a new iOS framework — iOS stays native SwiftUI; only Android export differs.
- App Store Connect/TestFlight upload through the existing IPA pipeline can work for every framework that outputs a standard IPA, as long as signing/export options are supplied correctly.

Sources read:
- Flutter iOS deployment: https://docs.flutter.dev/deployment/ios
- Expo/React Native release build via prebuild + xcodebuild: https://github.com/expo/expo (prebuild docs) and community example https://macbuildcloud.com/docs/expo
- Capacitor CLI `cap build`: https://capacitorjs.com/docs/cli/commands/build ; Capacitor simulator/SPM build guide: https://docs.codemagic.io/yaml-code-signing/ios-simulator-builds/
- Kotlin Multiplatform direct integration (`embedAndSignAppleFrameworkForXcode`): https://kotlinlang.org/docs/multiplatform/multiplatform-direct-integration.html
- .NET MAUI publish CLI: https://learn.microsoft.com/en-us/dotnet/maui/ios/deployment/publish-cli?view=net-maui-11.0
- Tauri CLI iOS commands and releases: https://v2.tauri.app/reference/cli/ and https://v2.tauri.app/release/@tauri-apps/cli/
- Skip comparison/modes: https://skip.tools/compare/ and https://skip.tools/docs/modes
- 2026 cross-platform comparison: https://dtnova.net/en/guides/mobile-app-development-frameworks

## 3. Plugin contract — what a Framework Plugin must describe

A declarative plugin bundle (`<id>.iosbaframework`, a folder or zip) contains `manifest.json` (schema version 1) plus optional templates/skills/scripts:

```json
{
  "schemaVersion": 1,
  "id": "com.example.framework.capacitor",
  "name": "Capacitor / Ionic",
  "version": "1.0.0",
  "minimumAppVersion": "2.0.0",
  "maturity": "builtin",
  "description": "Web apps wrapped in a native iOS shell.",
  "detect": {
    "markers": ["capacitor.config.ts", "capacitor.config.json", "package.json"],
    "packageJSONDependencies": ["@capacitor/core", "@capacitor/ios"],
    "preferredContainers": ["ios/App/App.xcodeproj", "ios/App/App.xcworkspace"]
  },
  "languages": ["TypeScript", "JavaScript", "HTML", "CSS", "Swift"],
  "sourceGlobs": ["src/**/*", "app/**/*", "ios/App/App/**/*.swift"],
  "excludeGlobs": ["node_modules/**", "ios/App/Pods/**", "build/**", "dist/**"],
  "tools": [
    { "name": "node", "versionCommand": ["node", "--version"], "minVersion": "24.0.0", "installHint": "Install Node.js or use Homebrew: brew install node" },
    { "name": "npm", "versionCommand": ["npm", "--version"], "minVersion": "10.0.0" }
  ],
  "prepare": [
    { "name": "Install JS dependencies", "argv": ["npm", "ci"], "cwd": "{projectRoot}", "approval": "network" },
    { "name": "Build web assets", "argv": ["npm", "run", "build"], "cwd": "{projectRoot}" },
    { "name": "Sync Capacitor iOS", "argv": ["npx", "cap", "sync", "ios"], "cwd": "{projectRoot}" }
  ],
  "containers": {
    "select": "preferredContainers",
    "schemeStrategy": "xcscheme-app"   // reuse SchemeResolver; do not pick package schemes
  },
  "build": {
    "kind": "xcodebuildArchive",       // or "customCommand" for MAUI/Tauri
    "extraSettings": [],
    "artifact": { "extension": "app", "search": "Products/Applications" },
    "ipaArtifact": { "extension": "ipa", "search": "Export" }
  },
  "run": { "installWith": "simctl", "bundleIDFrom": "builtAppInfoPlist" },
  "bundleID": { "source": "builtAppInfoPlist" },
  "icon": {
    "assetCandidates": ["ios/App/App/Assets.xcassets/AppIcon.appiconset"],
    "writeMode": "normalize1024AppIconSet"   // reuse AppIconGenerator
  },
  "permissions": {
    "editable": false,
    "notes": "Configure native permissions through Capacitor plugins and ios/App/App/Info.plist."
  },
  "tests": { "argv": ["npm", "test"], "cwd": "{projectRoot}", "optional": true },
  "ai": {
    "systemPromptFragment": "This is a Capacitor app... Edit web sources for UI; edit ios/App for native plugins.",
    "skills": ["capacitor-ios"],
    "verifyCommands": [["npm", "run", "build"]],
    "fixErrorParsers": ["xcodebuild", "eslint"]
  },
  "creation": {
    "supported": false,
    "notes": "Open an existing project first; template creation in a later phase."
  },
  "safety": {
    "executesCommands": true,
    "requiresNetwork": true,
    "approvalSummary": "Runs npm ci, npm run build and npx cap sync ios from package.json in the project folder."
  }
}
```

Contract rules:
- **Commands are argv arrays**, never shell strings. Placeholders are substituted from a fixed allowlist (`{projectRoot}`, `{container}`, `{scheme}`, `{configuration}`, `{outputFolder}`, `{derivedData}`, `{destination}`), then executed with `Process` directly.
- **Approval gate:** any plugin command that runs scripts, installs packages, or touches network requires explicit per-project approval (reuse the Agent Terminal folder-trust/approval UX and `safety.approvalSummary`). Built-in plugins use the same UI; no silent third-party execution.
- **Tools check first:** `Doctor` shows missing tools/versions and install hints; no automatic installs without user consent.
- **No arbitrary dylibs/bundled binaries in v1:** plugin packages contain JSON, text templates, skills and docs only. Scripts, if supported later, must be markdown/JSON-declared argv commands shown to the user. This avoids code-signing, hardened-runtime and malware issues.
- **Versioned schema:** `schemaVersion` check; unknown fields ignored; incompatible plugins refused with a clear message. `minimumAppVersion`.
- **No secrets in manifests/plugins:** tokens never stored in plugin files; never logged. Project paths not embedded in exported plugin packages.
- **Storage:** plugin registry/manifests/enabled state in `settings.sqlite3` tables (`framework_plugins`), templates extracted to a plugin cache dir only if needed; no settings files in Application Support.
- **Per-project override:** a project can choose its framework plugin; auto-detection suggests one; user can override; stored per project in SQLite.

## 4. Architecture refactor required

Create a `Toolchain` abstraction and move framework-specific behavior behind it:

- `App/FrameworkPlugin.swift` — Codable manifest models, placeholders, validation (schema, allowed argv, globs, safety flags).
- `App/FrameworkPluginRegistry.swift` — built-in plugin catalog, installed plugin loading, detection (`detectProject(at:) -> PluginMatch`), enable/disable, schema versioning.
- `App/FrameworkPluginStore.swift` — SQLite `framework_plugins` table; per-project framework selection keyed by project path/id; import/remove; export built-in boilerplate.
- `App/FrameworkPluginInstaller.swift` — `.iosbaframework` zip/folder validation; preview screen (id, version, commands, network/script flags, tools); import/update/uninstall.
- `App/ToolchainRecipe.swift` — resolved build plan: prepare commands, container selection, build args, artifact search, test command, bundle ID/icon/permissions rules.
- Refactor existing services to consult the plugin:
  - `App/ProjectLibraryStore` / `ProjectFileStore` / `ProjectAdapter` — project kind, source globs, file extensions, manifest handling; stop assuming Swift-only in `swiftFiles`/`sourceRoot` and Swift syntax checks (keep Swift path for native SwiftUI projects unchanged).
  - `App/ProjectCreator` — native SwiftUI/XcodeGen stays; other frameworks only for `creation.supported` plugins in later phase.
  - `App/Pipeline.swift` — `BuildRequest` + `Pipeline.build` run plugin prepare commands, choose container/workspace vs project, run archive/export or custom command, locate `.app`/`.ipa` via plugin artifact rules; keep current error handling/logging; `SchemeResolver` handles Xcode containers.
  - `App/AppPermissions.swift`, `App/AppleCapabilities.swift`, `App/UnitTestSupport.swift` — plugin-declared support; for frameworks where editing is unsafe, show clear guidance instead of silently writing Swift-only `project.yml` keys. Native plist/entitlements edits only if plugin opts in.
  - `App/AppIconGenerator.swift` / icon setup — plugin asset candidates + normalize existing AppIcon set; otherwise warn/skip.
  - `App/CodingAgent.swift` / `AgentToolRuntime` / prompts — inject plugin `ai.systemPromptFragment`, plugin skills, source globs, test/fix commands; keep SwiftUI defaults for native projects. `SwiftSourcePruner` only runs on Swift projects.
  - `App/WorkspaceToolsSettingsView.swift` (`AgentDoctor`) — tool checks from enabled plugins; show missing tools with install hints.
  - `App/BuilderView.swift` / `NewProjectView.swift` / `SettingsView.swift` — framework badge/picker, plugin settings tab (Advanced), Easy mode shows only native SwiftUI + perhaps “Capacitor (web)” when plugin enabled; plugin import UI; build controls adapt to recipe (scheme picker only for Xcode containers).
  - `App/HelpDiagrams.swift` + HelpDocs — “Framework plugins”, “Capacitor”, “Flutter” topics and visual guide pages per standing PDF rule.
- Add a `SettingsTab.frameworks` (or inside **Tools** → **Frameworks**) in Advanced mode; plugin import/export, tool detection, enable/disable, safety review.
- Keep current native project path 100% preserved and default; plugin changes must not regress SwiftUI/XcodeGen projects or existing accessibility identifiers/labels.

### Plugin detection examples
- **Capacitor:** `package.json` contains `@capacitor/core` or `@capacitor/ios`, or `capacitor.config.*`; container `ios/App/App.xcodeproj` (Capacitor 8+ SwiftPM) or `ios/App/App.xcworkspace` (CocoaPods); scheme `App`.
- **Flutter:** `pubspec.yaml` + `.dart_tool/package_config.json` or `ios/Runner.xcworkspace`/`Runner.xcodeproj`; tools `flutter`, `dart`; scheme `Runner`.
- **React Native / Expo:** `package.json` with `react-native`/`expo`; `ios/*.xcworkspace`/`*.xcodeproj`; prebuild if `ios/` missing; tools `node`, `npm`, `pod`.
- **Kotlin Multiplatform:** `settings.gradle.kts`/`build.gradle.kts` + `iosApp/iosApp.xcodeproj`; tools `java` (17), Gradle wrapper; Xcode build phase runs `embedAndSignAppleFrameworkForXcode`.
- **.NET MAUI:** `.csproj` with `<UseMaui>true</UseMaui>`; custom `dotnet publish` build recipe; tools `dotnet`; no Xcode scheme; artifact under `bin/.../publish`.
- **Tauri:** `tauri.conf.json` + `src-tauri/`; tools `cargo`, `node`, `tauri`; custom `tauri ios build` recipe.
- **Unity/Unreal/Godot:** editors/export templates not installed normally; detect for information only; unsupported for now.

## 5. Phased implementation plan (no implementation yet)

### Phase 0 — Feasibility spikes (timeboxed, 1–2 days)
Run manual spikes on this Mac with minimal toy projects; record real command output, timings, artifact paths, signing/export behavior, icon/permission workflows, tool versions and disk usage. Do not modify app code.

1. **Capacitor spike (first, easiest):**
   - Check `node --version`, `npm --version`, Xcode.
   - Create minimal web app in scratch with Vite/Vanilla or Ionic template; `npm install @capacitor/core @capacitor/cli @capacitor/ios`; `npx cap add ios`; `npm run build`; `npx cap sync ios`.
   - Build Simulator app with xcodebuild (Capacitor 8+ SPM project, scheme `App`); install/launch with `simctl`; build archive + export IPA.
   - Verify app icon asset replacement, Info.plist permission edit, bundle ID extraction, simulator screenshot/UI verify compatibility, push simulation.
   - Record exact generated paths, minimum Node/Xcode versions (Capacitor 9 requires Node 24/Xcode 27 per docs), build time and pitfalls (SwiftPM vs Pods).
2. **Flutter spike:**
   - Check `flutter --version` (install temp via official tool if needed or mark unavailable); create minimal `flutter create` app in scratch; `flutter build ios --simulator --debug`; `flutter build ipa --release` or archive/export; measure sizes/timings; inspect Info.plist/AppIcon paths and `Runner.xcworkspace`/scheme `Runner`.
3. **Expo/React Native spike:**
   - Check `node`, `npm`, `npx`, `pod --version`; create minimal Expo app with `npx create-expo-app` (no network? use scratch; if network blocked, document); `npx expo prebuild --platform ios`; `pod install` if needed; xcodebuild simulator/archive; inspect icon/permission config via app.json/Info.plist.
4. **KMP spike (if JDK available):** detect `java -version`/Gradle; create JetBrains Compose Multiplatform template in scratch; build `iosApp` via xcodebuild; verify Gradle build phase works headlessly and if a missing JDK can be detected/install hinted.
5. **MAUI spike (if .NET available):** `dotnet --info`, workload check; try `dotnet new maui`, `dotnet build -f net10.0-ios -c Debug`, `dotnet publish ... -p:ArchiveOnBuild=true`; record if workload download/size/time makes it second-tier.
6. **Tauri spike (optional):** check `cargo --version`; create minimal Tauri 2 app; `tauri ios init`/`tauri ios build`; record requirements/time.
7. **Unity/Godot/Skip:** desktop assessment only; no build spike unless user requests.

**Deliverable of Phase 0:** a feasibility report saved under `.hermes/plans/` with the scorecard (matrix below) and recommendation of which plugins to ship first.

Scorecard per framework: tool availability/download size; headless build works; Simulator build/install/launch; archive + IPA + TestFlight path; AI editing fit (language, source globs, compile/error loop); permissions/capabilities editing; app icon workflow; localization/i18n; UI verification (simctl screenshot/OCR) compatibility; build time/binary size; security/approval burden; maintenance and user demand; plugin complexity (manifest-only vs needs custom adapter).

### Phase 1 — Plugin foundation (native path unchanged)
- Add manifest models, validator, registry, SQLite storage, built-in catalog metadata, detection service.
- Add `.iosbaframework` import/export format + preview/approval UI in Settings → Tools/Frameworks (Advanced).
- Add tool discovery to Doctor/Environment for Node, Flutter, Dart, CocoaPods, Java/Gradle, dotnet, Rust/Cargo, Tauri CLI, with install hints; never auto-install without consent.
- Add plugin injection points in AI prompts/paths (read-only for native projects; no behavior change if no plugin).
- Tests: manifest validation (invalid schema, missing fields, unsafe command forms rejected), detection fixtures per framework, registry enable/disable/persistence in SQLite, placeholder substitution escapes argv safely, no secrets in export.

### Phase 2 — Generic recipe pipeline
- Refactor `Pipeline.build` into resolved recipe stages: prepare commands (with approvals) → select container/scheme → build/archive/export → locate artifacts → install/run/export IPA.
- Keep current native SwiftUI/XcodeGen path as the default recipe; snapshot existing behavior with targeted tests only.
- Add `customCommand` recipe support (for .NET MAUI/Tauri later) and artifact search by glob/extension, IPA path, bundle ID from built app Info.plist.
- Generalize `ProjectAdapter`/`ProjectFileStore` source globs/extensions and skip Swift-only checks for non-Swift projects; adapt icon/permission support flags; never corrupt foreign project files (e.g. do not edit Flutter/RN `project.yml`-less projects with XcodeGen).
- Ensure `Gemfile.lock`-style? no—only necessary; run plugin prepare commands in background with redacted logs; respect folder trust and per-project approvals (reuse existing approval persistence).

### Phase 3 — First-party built-in plugins (in shipped app, same manifest schema)
Recommended order, contingent on Phase 0 results:
1. **Capacitor / Ionic** — high fit, simplest; open existing GitHub-pulled or local project; build simulator/device/archive/export; icon/permissions guidance; AI prompt for web + native Swift bridge; localization standard adaptations.
2. **Flutter** — high user demand; `flutter pub get` + build/archive; templates and Dart prompts; tests; icon/Info.plist paths.
3. **React Native / Expo** — prebuild + pod + xcodebuild; JS/TS prompts; Metro optional (build uses prebuilt JS bundle in Release); icon/config generation via app.json/plugins.
4. **Kotlin Multiplatform** — xcodebuild driving Gradle; Java/Gradle detection; templates later.
5. **.NET MAUI** — custom command recipe; workload check; signed IPA; Android out of scope for now.
6. **Tauri 2** — custom command recipe; experimental badge; Rust toolchain check.
- Do not ship Unity/Unreal/Godot plugins in this wave; document why (licenses/export templates/heavy binaries) and revisit if requested.

### Phase 4 — Creation, AI generation & polish per framework
- `creation.supported` plugin templates: scaffold minimal project via CLI or bundled templates (Capacitor/Vite starter, Flutter template, Expo starter); only after open/build spikes pass.
- AI generation prompts, skills, source file validation, fix-error parsers, test commands, localization guidance per framework; never mix Swift-only XcodeGen steps into non-Swift projects.
- UI: framework badge on project cards; Easy mode shows only mature simple plugins (likely native + Capacitor), Advanced shows all enabled plugins; Help topics + Excalidraw visual guide pages for plugin system and each framework; README/website/PDF updates; version bump **2.0.0** (major cross-platform milestone).
- Per-project approvals and safety review; export/import plugin bundles so user can share custom framework definitions.

### Phase 5 — External plugin import hardening
- Plugin bundle signing/checksum (optional but recommended for sharing), update/version compatibility, uninstall cleanup, repository-free local import.
- Sandbox-review commands; cap number/length of commands; forbid privileged commands (`sudo`, `rm -rf`, `curl | sh` etc.) unless explicitly allowed? Safer: disallow `sudo`/network install commands in manifests; tool installation handled by app consent UI, not silent plugin commands.
- Security tests: path traversal in bundle, manifest symlinks, placeholder injection, command argv injection, secrets in export, malicious package scripts requiring approval.
- Only then consider optional native adapter hooks (compiled Swift plugins) if a framework truly cannot be expressed declaratively; that would require code signing/notarization and an explicit trust model, so keep out of initial scope.

## 6. Files likely to change (when implementation starts)

- **Create:** `App/FrameworkPlugin.swift`, `App/FrameworkPluginRegistry.swift`, `App/FrameworkPluginStore.swift`, `App/FrameworkPluginInstaller.swift`, `App/ToolchainRecipe.swift`, `App/FrameworkPluginsSettingsView.swift`; built-in plugin resources under `App/Resources/Frameworks/` (manifests, prompts, templates); HelpDocs `26-framework-plugins.md` + per-framework topics; diagrams for plugin system/framework picker; `references/` docs for built-in plugin authoring.
- **Modify:** `App/Pipeline.swift`, `App/ProjectAdapter.swift`, `App/ProjectLibraryStore.swift`, `App/ProjectCreator.swift` (gated native-only creation), `App/AppPermissions.swift`, `App/UnitTestSupport.swift`, `App/AppIconGenerator.swift`, `App/CodingAgent.swift`, `App/AgentToolRuntime.swift`, `App/SwiftSourcePruner.swift` (Swift only), `App/WorkspaceToolsSettingsView.swift`/`AgentDoctor.swift`, `App/BuilderView.swift`, `App/NewProjectView.swift`, `App/SettingsView.swift`, `App/HelpView.swift`/`HelpDiagrams.swift`, `Tests/quota_tests.swift`, `README.md`, `CHANGELOG.md`, `docs/index.html`, version files.
- **Do not break:** native SwiftUI/XcodeGen project creation, native project editing, existing accessibility identifiers/labels, secret redaction, SQLite-only settings storage, local MCP lifecycle.

## 7. Validation strategy

- **Phase 0 spikes only:** real command transcripts, artifact paths, timings, signing/export outcomes in scratch; no app changes.
- **Per implementation phase (targeted tests only per user preference — avoid running the full suite every time):**
  - manifest schema validation + unsafe command rejection tests;
  - detection fixture tests for each framework marker;
  - registry import/export/enable/disable persistence tests;
  - placeholder/argv safety tests;
  - one targeted build of each supported framework toy project (Simulator install + archive/IPA where signing available);
  - screenshot/UI verification sanity for at least one non-Swift app;
  - release checklist: Debug/Release build, Help PDF export includes new topics/visual guide pages, README version/banner/screenshots guard, release notes/DMG.
- Check App Store upload compatibility with an exported IPA from each plugin using existing TestFlight pipeline when credentials/signing are available; document limitations honestly if not testable locally.

## 8. Risks / tradeoffs / open questions

- **Security:** plugins execute third-party commands and package manager scripts. Declarative argv-only commands, mandatory user approval, tool checks, no silent installs and no native dylib loading are non-negotiable for v1.
- **Toolchain burden:** Flutter SDK (~GBs), .NET MAUI workloads, Rust, JDK; app should clearly show missing tools and block with install hints rather than failing mid-build. Some users may lack disk/time; keep plugins optional.
- **Framework churn:** Capacitor 9 requires Node 24/Xcode 27; React Native 0.88/New Architecture; .NET MAUI yearly cadence; plugin manifests need version constraints and update path.
- **App Store rules:** pure web wrappers risk Guideline 4.2; app should warn in plugin description; native features/plugins needed for Capacitor.
- **Swift-only assumptions:** permissions/icon/test/capability automation cannot be equally deep initially; plugins must declare support flags and show clear “configure in Xcode/plugin config” guidance instead of corrupting files.
- **AI quality:** each framework needs tailored system prompts and file scope; generic AI edits will fail build checks; phase 3/4 must add prompts/skills/templates per plugin and verify with real builds.
- **Creation vs open existing:** start with opening existing projects (including GitHub Pull) and building them; creating new framework projects is a larger phase because each CLI/template/network flow differs.
- **Open questions for approval:**
  1. Which frameworks matter most to you first: Capacitor/Ionic, Flutter, React Native/Expo, Kotlin Multiplatform, .NET MAUI, Tauri?
  2. Should plugin import be local-only (`.iosbaframework` file) or also a built-in plugin browser/catalog fetched online? (Recommend local-only + bundled built-ins for trust.)
  3. Is it acceptable that v1 plugins are declarative (JSON manifests + commands/templates, no native code) and first-party plugins ship inside the app?
  4. Should new-project creation for frameworks be in scope for the first plugin release, or open/build existing projects first?
  5. Are non-iOS targets (Android/Web/Desktop) out of scope for iOS Build Assistant (recommended yes) — only the iOS build path is handled?
