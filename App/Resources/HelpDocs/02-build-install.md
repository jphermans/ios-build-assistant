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
2. **Open an Existing Project** — **Open Project Library…** lists projects saved in `settings.sqlite3`; **Open File…** opens an `.iosproject`, `.xcodeproj` or `.xcworkspace`; **Import Folder…** adds a folder or project from disk. The **Recent Projects** list below shows up to three recently used apps for one-click resume.
3. **Pull from GitHub** — clone a public repository or pull a private one you can access, then open it in Build & Install.
4. **Devices & Simulators** — inspect simulators and paired devices, boot or erase a Simulator, uninstall an app or stream live logs.

The header stays small too: **New Project…**, **Pull from GitHub…** and a single **Settings & Help** menu (App Settings, AI Settings, Help, and an update when one is available). With a project loaded, **Edit with AI…** and **Push to GitHub…** join the project row.

The working folder is only materialized on disk when XcodeGen or xcodebuild need real files. Closing the app does not delete your database copy. Deleting a project from the library asks whether to also delete the working folder on disk — choose **Remove from Database Only** to keep the files or **Delete Project and Folder** to remove both.

## Shipping a build

When the destination is a real device and the export method is **App Store Connect**, the Output & Install step offers **Upload to TestFlight after export** (once your App Store Connect API key is saved in Settings › Publish). After a successful Simulator install, the Build Log header and bottom bar show **Screenshot**, **Edit with AI from Screenshot…** and **App Data** quick actions next to **Show Output**. See **Publish to TestFlight & App Store** for the full walkthrough.

### Send a Simulator screenshot to Edit with AI

After a Simulator build, press **Edit with AI from Screenshot…** next to **Screenshot** in the Build Log header or bottom bar — or in the **Build complete — your app is ready** card. The app:

1. Captures a fresh PNG from the active Simulator into the build's output folder (with the existing multi-display `--display=primary` fallback). If the simulator was shut down, it reuses the last captured screenshot in that folder.
2. Opens **Edit with AI** for the loaded project.
3. Loads the normalized screenshot (max 1568 px) into the **Reference screenshot** slot on the **Change** step and focuses the **AI change request** field so you can type the visual adjustment — for example “Make the cards more compact and improve contrast in dark mode”.

Leave the prompt empty to use the default visual-polish instruction, or edit/remove the screenshot in the Change step. The screenshot is sent to a vision-capable model as multimodal input together with the existing Swift source files; existing features are preserved and only changed files are written. See **Edit with AI** for the full screenshot workflow and model requirements.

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

When everything succeeds, the Build Log shows a green **Build complete — your app is ready** card with logical next actions: **Test Changes with Edit with AI…**, **Edit with AI from Screenshot…** (Simulator builds), **Push Update to GitHub…**, **Reveal App / IPA in Finder** and **View Build Log**. Returning to the Project step shows the same completion banner: **New iOS App**, **Edit with AI…**, **Push to GitHub…**, **Show Output** and **View Build Log**. When a build fails you stay on the Build Log with **Change setup** beside you — and **Fix with AI** whenever Xcode reported Swift compiler errors.

## The header, briefly

**New Project…**, **Pull from GitHub…**, **Edit with AI…** and **Push to GitHub…** are project actions. When a project is loaded, **Start** (the house button) unloads it and returns to the Start Here screen — the project stays saved in your library and on disk, and your current build is cancelled visually only (it is disabled while a build or AI operation is running). **Start** is also available in the New Project header and in the footer of Settings and Help, so you can always get back to the hub in one click. Secondary tools are grouped in one **Settings & Help** menu (App Settings, AI Settings, Help and any available update) so there are never eight competing buttons at once. **Environment** at the top shows whether Xcode, the iOS SDK and optional tools are ready; open it when you want the details.

![Build & Install with a loaded project: the Start house button sits in the header next to New Project and Pull from GitHub.](help-start-button)
