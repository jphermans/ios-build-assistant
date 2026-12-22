---
id: build-install
title: Build & Install
subtitle: From project folder to installed app in four short steps.
icon: hammer
category: Getting started
order: 2
---

## Opening a project

There are three ways to bring a project into Build & Install:

- **Open Project…** opens the project database picker. Projects created in the app are saved there automatically and their files are loaded from SQLite when you need them.
- **Import from Disk…** adds an existing folder, `.xcodeproj`, `.xcworkspace` or `.iosproject` to the database once. After that it opens from the database like any other project.
- **Pull from GitHub…** clones a repository into a folder and opens it for you.

The working folder is only materialized on disk when XcodeGen or xcodebuild need real files. Closing the app does not delete your database copy.

## The four steps

The wizard keeps things short, showing only what matters for the choice you made.

1. **Project** — choose one of the project's shared schemes. If no shared schemes are listed, open the project in Xcode once and make sure its scheme is shared.
2. **Build** — choose the configuration (Release by default), minimum iOS version, output folder and destination.
3. **Signing & export** — skipped for Simulator builds. For devices choose a team and sign automatically or manually, then pick the export method.
4. **Output** — choose the build folder and whether to install when the build finishes. Review the summary and press **Build**.

If **Confirm before starting a build** is on, a short alert asks you to confirm. Turn it off once you know your way around.

## Choosing a destination

- **iPhone & iPhone Duo** — all iPhone hardware, including folding Duo layouts.
- **iPad** — iPad-only apps.
- **iPhone & iPad** — universal apps; also lists paired iPhones and iPads for install.
- **Simulator** — fast iteration, no signing, runs in the iOS Simulator.

Device builds use the generic iOS device destination and can install to a connected, paired device at the end.

## Signing without the guesswork

Automatic signing reads your teams from Xcode, so most people never touch a profile. Choose a team, leave the rest alone and build. If you prefer manual signing, pick the team and the provisioning profiles you want to use. **Extra signing** lets you add additional teams or profiles when a project needs more than one.

If a project carries broken entitlements from earlier experiments, the app can repair them deterministically before archiving and keeps a backup under `SigningBackups/`. See **Signing & installing** for the details.

## Output and installation

Each run gets its own timestamped folder inside your build folder. Device builds contain `App.xcarchive` and an `Export` folder with the `.ipa`; simulator builds produce an `.app`. **Show Output** opens the run folder in Finder. The generated `ExportOptions.plist` stays with the run so you can inspect exactly what was exported.

When everything succeeds, Build & Install returns to the Project step with a completion banner: **New iOS App**, **Edit with AI…**, **Show Output** and **View Build Log**. When a build fails you stay on the Build Log with **Change setup** beside you — and **Fix with AI** whenever Xcode reported Swift compiler errors.

## The header, briefly

**New Project…**, **Pull from GitHub…**, **Edit with AI…** and **Push to GitHub…** are project actions. **App Settings…**, **AI Settings…**, **Help** and any available **Update** sit beside them. When there are more than five buttons, the header wraps into two tidy rows grouped that way. **Environment** at the top shows whether Xcode, the iOS SDK and optional tools are ready; open it when you want the details.
