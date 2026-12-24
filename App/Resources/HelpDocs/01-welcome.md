---
id: welcome
title: Welcome to iOS Build Assistant
subtitle: Build, sign and install iOS apps without living inside Xcode.
icon: sparkles
category: Getting started
order: 1
---

## A calmer way to build

iOS Build Assistant puts the parts of shipping an app you actually repeat every day in one window: creating a project, editing it with AI, archiving it with Xcode's command-line tools, signing it and installing it on a device.

Under the hood the app is a thin, careful layer over tools you already trust: `xcodebuild`, `xcodegen`, `simctl`, `devicectl`, `git` and the GitHub REST API. Nothing is uploaded to us. Your keys stay on this Mac, and your projects remain ordinary Xcode projects you can open anywhere.

## What you can do here

- **Build & Install** — the main window. With no project loaded it shows a simple **Start Here** hub: create a new app with AI, open an existing project (with your most recent projects one click away), or pull from GitHub.
- **New Project** — a four-step guided wizard. Describe an app and let your own AI provider write it, or start from a plain SwiftUI starter. Optional extras such as capabilities, Swift packages and MCP servers sit in collapsed drawers so the first steps stay simple.
- **Edit with AI** — keep an existing app and change it in small steps. Every edit is backed up and committed locally, so you can undo it.
- **Fix with AI** — when the compiler complains, send the errors and the relevant source back to your model for a repair.
- **Push & Pull on GitHub** — publish a project to a new or existing repository, or clone and pull one straight into Build & Install.
- **Per-project terminal approvals:** the first terminal command in a project asks Trust This Folder; choosing it writes `.iosbuildassistant/terminal-approvals.json` inside the project, so that project runs terminal commands without asking again. A new project needs new approval; removing trust deletes the file.
- **Help Center in its own window** — Help opens as a separate macOS window that can stay open beside Build & Install while an app is building or an AI task is running; move or resize it without interrupting the task, and close it when done.
- **Menu bar Agent icon** — while the app is open, a small Agent icon lives in the macOS menu bar. It animates only while the app is actually working (building/installing, AI Create/Edit/Fix, verifying, generating an icon or loading a project); when the app is just open and idle the icon is static. Left-click it to bring the app window to the front. Right-click it for **Show iOS Build Assistant**, **New iOS Project…**, **Choose Agent Icon Image…**, **Reset to Default Agent Icon** and **Quit iOS Build Assistant**. A custom icon image (PNG, JPEG, HEIC, TIFF, GIF or WebP) is normalized to 256×256 and stored in `settings.sqlite3`; reset restores the default sparkles icon. There is no floating window on the desktop.
## What you need

A Mac with full Xcode 16 or newer selected, plus its iOS SDK. That is enough to build. XcodeGen is only needed to create new projects or regenerate a project from `project.yml`; Homebrew is handy for installing it. The GitHub CLI (`gh`) is optional and checked for convenience — Push and Pull work without it.

Open **Environment & tools** in Help for the full checklist.

Tip: in this Help window the left sidebar can be hidden to read longer pages more comfortably. Click the **sidebar.left** button in the Help Center header (or the divider handle) to hide/show it, and drag the divider handle left or right to resize it. Your choice is remembered next time.

## Where your work lives

Project files stay in the folder you choose. App settings, AI profiles, the model cache, agent skills, MCP configuration and API tokens sit in one SQLite database, `settings.sqlite3`, inside `~/Library/Application Support/iOS Build Assistant/`. API keys are stored only in that database's `tokens` table. They are never written into project files, README files, Git remotes or logs.

The first screen is deliberately small: a Start Here card with a primary **Create a New iOS App with AI** action, cards for opening an existing project, pulling from GitHub and **Devices & Simulators**, plus a short hint that Simulator builds need no Apple Developer account. Use **Devices & Simulators** when you need to boot or erase a Simulator, uninstall an app or stream live console logs. Once a project is loaded, the hub becomes the four-step Project → Build → Signing → Output & Install wizard.

![Build & Install Start Here hub: create a new app with AI, open an existing project, or pull from GitHub, with recent projects listed below.](help-main)

## A good first run

1. On the Start Here hub press **Create a New iOS App with AI** (or **New Project…** in the header).
2. Give the app a name. The Bundle ID is generated for you; open **Bundle ID & Identifier details** only if you want your own organization prefix.
3. On the **AI** step type a prompt, load one from `.txt`/`.md`, or click a starter chip like **HelloWorld**, **Habit Tracker** or **Photo Journal**. If no AI key is saved yet, press **Set up AI Key…** right where the warning appears.
4. On **Target** choose the device support, minimum iOS and save location — the exact folder that will be created is shown. On **Review** a **What will happen next** card summarises the steps before you press **Create with AI**.
5. The new app opens in Build & Install with a **Your project is ready — what's next?** card. Leave Destination on **Simulator** for a quick test on this Mac with no signing, or pick a real iPhone/iPad and a team.
6. After a successful build the Build Log shows a **Build complete** card with **Test Changes with Edit with AI…**, **Push Update to GitHub…**, **Reveal App / IPA in Finder** and **View Build Log**. At any time, press **Start** (house) in the header — it is always visible, including on the Start Here hub — or in New Project, Settings or Help to return to the Start Here hub without deleting the project.
