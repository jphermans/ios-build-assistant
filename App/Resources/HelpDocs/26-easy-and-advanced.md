---
id: easy-and-advanced
title: Easy and Advanced setup
subtitle: One app with a simple beginner mode and a full experienced mode — switch anytime without losing anything.
icon: person.2.wave.2.fill
category: Getting started
order: 26
---

## Two modes, one app

iOS Build Assistant works the same way whether you are new to iOS development or an experienced developer. On first launch you choose:

- **Easy — Beginner (recommended):** only the essentials. The app picks good defaults for schemes, configuration, signing, version numbers, tests and build options. Create an app, run it on Simulator or your iPhone, edit with AI, fix errors, save the build log and publish.
- **Advanced — Experienced:** every setting and tool, including manual scheme and signing controls, version bumps, agent plan/slash-command/MCP options, Skills, External Agents, Automation, Tools and a new **Build** settings tab.

Nothing is implemented twice: both modes share the same projects, AI keys, developer identity and `settings.sqlite3` database. Switching modes never deletes your settings.

## See the current mode at a glance

The Build & Install header always shows a coloured **Easy mode** or **Advanced mode** badge on the left, next to the app icon; Settings also shows it in the header. Click the badge to open the mode chooser and switch.

## How to switch

Open **Settings → App → Setup mode** and click Easy or Advanced. You can also click the mode badge or open **Settings & Help → Setup Mode…** from the Build & Install header. The change applies immediately to every window.

## App identity saved in the database

**Settings → App → App identity** stores your **Organization identifier** (Bundle ID prefix, e.g. `io.yourname`) in `settings.sqlite3`. Every new app — Easy or Advanced — uses that prefix for its Bundle ID (`io.yourname.AppName`), and the Advanced New Project App step shows **Bundle ID & Identifier details** expanded with the saved prefix prefilled. Invalid prefixes are rejected and the last good value is kept; “Use com.example” resets it.

## Developer name and logo on/off

**Settings → App → Developer identity** now has a switch: **Include developer name and logo in new apps’ About screen**. Advanced New Project also shows the same switch in the App step, so you can choose per new app whether your saved developer name and logo appear on its About screen or not. Turning it off creates an app without developer branding and without the DeveloperLogo asset; turning it on restores the automatic About screen credit and logo.

Until you choose for the first time, the full Advanced interface stays visible so existing users do not lose controls unexpectedly.

## What Easy mode hides

- **Settings tabs:** only **App**, **AI**, **Publish** and **Backup** are shown. MCP, Terminal, Skills, External Agents, Automation, Build, Frameworks and Tools are hidden (your saved configuration is kept). App shows Appearance, Theme, Developer identity, Build behavior and a simple Text size picker.
- **Publish:** App Store Connect key and TestFlight upload instructions stay; the App Store listing/ASO metadata upload is hidden until Advanced.
- **AI Settings:** provider, API key, model, Test/Save stay; compatible provider endpoints, fallback chain, Codex CLI details and multiple saved profiles are hidden.
- **New Project:** app name, prompt, icon and target device stay. The framework picker, Organization/bundle identifier editing, minimum iOS/version, unit-test toggle, plan review/plan-only controls, steering, Skills/MCP menus, permission checklist, capabilities, Swift Packages and extra signing are hidden and use safe defaults (organization `com.example`, iOS 18.0, version 0.1.0, tests off, plan review on).
- **Build & Install:** Easy starts on **Simulator** with Debug and switches to Release automatically for a real device. Scheme selection is automatic (the app scheme is chosen for you), and the manual scheme picker, signing step, version bump controls, configuration field, minimum iOS row, fast-debug toggle, History, Verify UI, Timeline, Git initialization, App Data and output folder customization are hidden. Primary actions — Build, Fix with AI, Save Build Log, Screenshot, Reset App, Simulate Event, Edit with AI — remain.

## What Advanced mode adds

Every previous screen and control is still there, with the same accessibility labels and behavior. Advanced also adds **Settings → Frameworks** for the opt-in Vanilla WebView and Capacitor plugins (off by default; Doctor for Node.js, npm and Xcode 27+, private Node.js runtime in your user Library folder with a Remove button), and **Settings → Build** with:

- **Clean before building:** runs `xcodebuild clean` before build/archive to avoid stale objects.
- **Quiet xcodebuild output:** adds `-quiet` for a shorter Build Log while keeping errors and warnings.
- **Parallel jobs:** 0 = automatic, or 2–32 with `xcodebuild -jobs`.
- **Keep .xcresult bundle:** writes `Build.xcresult` into the run output folder for Xcode's result viewer.

These are stored in SQLite and applied only to builds started in Advanced; Easy ignores them and uses safe defaults. A hint appears in Easy if advanced values are saved.

The Complete Help PDF includes a hand-drawn visual guide page for this topic before this topic.

## Related Help topics

- **Start here — no coding needed** for the basic workflow.
- **What's New** for recent features.
