---
id: environment
title: Environment & troubleshooting
subtitle: Check your toolchain, learn the shortcuts, and get past the usual blockers.
icon: wrench.and.screwdriver
category: Reference
order: 14
---

## The Environment check

The **Environment** panel at the top of Build & Install checks your toolchain on launch and whenever you press **Recheck**. It stays collapsed until you open it.

**Required to build**

- **Xcode 16 or newer** — selected as the active developer directory, not just installed.
- **iOS SDK** — installed through Xcode, including `simctl` and `devicectl`.

**Optional**

- **XcodeGen** — needed to create new projects and to regenerate this app's own project from `project.yml`. Not needed to build existing apps. If Homebrew is available, the environment panel and New Project both offer **Install** (`brew install xcodegen`).
- **Homebrew** — only used for source tools like XcodeGen.
- **GitHub CLI (gh)** — checked for GitHub workflows such as `gh auth login` and `gh repo`. Push to GitHub and Pull from GitHub don't need it; they use `git` and the GitHub REST API directly. If `gh` is installed you'll see its version. If it's missing and Homebrew is available, **Install** runs `brew install gh`.

![Environment check: required Xcode + iOS SDK, plus optional XcodeGen, Homebrew and GitHub CLI (gh).](help-environment)

When Xcode is installed but not selected, the panel offers **Use Xcode** and asks for administrator approval. When Xcode is outdated, it links to the Mac App Store. The app never installs Xcode or Homebrew silently.

## Keyboard shortcuts

- **⌘N** — New iOS Project
- **⌘,** — App Settings
- **⇧⌘,** — AI Settings
- **⌘?** — Help
- **⌘W** — Close the current page, then the window
- **⌘Q** — Quit

Escape closes the current page or sheet. Standard macOS editing shortcuts work in text fields, including ⌘V for pasting a reference image into the focused image box. While an AI run is active, the footer's **Stop** or Escape cancels it.

## Troubleshooting

### Xcode is installed but the environment says it isn't ready

Open Xcode once to finish its first-run setup, then press **Recheck**. If you have more than one Xcode, use **Use Xcode** in the environment panel to select the right one — `xcode-select` must point at its `Contents/Developer` folder.

### Creating a project fails because XcodeGen is missing

Install XcodeGen from the New Project preview panel or the environment panel (`brew install xcodegen`), or install it yourself and press Recheck. Building existing `.xcodeproj` projects does not need XcodeGen.

### A build fails before compiling

Check the step badge in the Build Log. Signing errors belong in the Signing step; missing SDK or destination errors usually mean Xcode or a device needs attention. **Change setup** takes you back without losing your choices.

### Fix with AI doesn't appear

It only shows when `xcodebuild` reported Swift compiler errors. Signing, provisioning, SDK and project-configuration errors are not code problems a model should guess at; the log tells you which setup step to revisit.

### AI requests fail

Most failures are one of three things: a missing or expired key (check AI Settings and press **Test Token**), no credits left on a free tier (the app offers another saved tier), or a model that isn't chat-capable. You can switch the provider/model for that prompt without editing your saved profiles.

### GitHub Push or Pull fails

- **401** — the saved PAT is invalid or expired. Save a new classic token from the push or pull sheet.
- **403 / 404 while creating or pushing** — the token lacks repository permission. It needs `repo` scope for private repositories, or `public_repo` for public ones.
- **422 on create** — a repository with that name already exists where your token can't reach it. Pick another name.
- **Clone says the folder isn't empty** — Pull refuses to mix a fresh clone with unrelated files. Choose a different parent folder.
- **"Authentication failed" on pull** — the repository is private and no token is saved, or the token's account doesn't have access. Turn on **Use saved GitHub Personal Access Token** and save a token with access.

### A device won't install

Unlock the device, make sure it's trusted on this Mac and that Developer Mode is on (Settings › Privacy & Security › Developer Mode on iOS 16 and later). Then reconnect and refresh the device list in Build & Install. If automatic signing is selected, try once more after signing in to Xcode with the team's Apple ID.

### I need to undo an AI edit

Use **Revert Last AI Edit** in Build & Install or the Edit with AI project card. For a specific file, open **View Diff** first to see what changed. Local Git history also holds the commits if you prefer working with `git` yourself.

## Privacy and local tools

The app runs local command-line tools (`xcodebuild`, `simctl`, `devicectl`, `security`, `git`) and only contacts the AI provider or GitHub endpoint you configured. Project paths, team IDs and log text stay on this Mac. It never touches certificates, provisioning profiles or your Apple account.

The app writes project files only when you create a project, apply an Edit with AI change, apply a Fix with AI, save a draft, or when repairing an AppIcon setup or `project.yml` while loading a project. Files overwritten by AI edits are backed up first.
