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

- **Build & Install** — open an existing project, pick a scheme and destination, archive, export and install.
- **New Project** — start from a plain SwiftUI starter, or describe an app and let your own AI provider write it.
- **Edit with AI** — keep an existing app and change it in small steps. Every edit is backed up and committed locally, so you can undo it.
- **Fix with AI** — when the compiler complains, send the errors and the relevant source back to your model for a repair.
- **Push & Pull on GitHub** — publish a project to a new or existing repository, or clone and pull one straight into Build & Install.

## What you need

A Mac with full Xcode 16 or newer selected, plus its iOS SDK. That is enough to build. XcodeGen is only needed to create new projects or regenerate a project from `project.yml`; Homebrew is handy for installing it. The GitHub CLI (`gh`) is optional and checked for convenience — Push and Pull work without it.

Open **Environment & tools** in Help for the full checklist.

## Where your work lives

Project files stay in the folder you choose. App settings, AI profiles, the model cache, agent skills, MCP configuration and API tokens sit in one SQLite database, `settings.sqlite3`, inside `~/Library/Application Support/iOS Build Assistant/`. API keys are stored only in that database's `tokens` table. They are never written into project files, README files, Git remotes or logs.

![Build & Install: load a project, choose its scheme and options, and press Build.](help-main)

## A good first run

1. Press **New Project…**, give the app a name and organization identifier, and either write a prompt or leave it empty for the starter.
2. Choose your AI provider and model if you are using AI. Tokens live in **AI Settings**.
3. Create the project. It opens in Build & Install ready to archive.
4. Pick **Simulator** for a quick, signing-free build, or a connected device if you have a signing team.
5. When you are happy with the build, use **Push to GitHub…** to publish it.
