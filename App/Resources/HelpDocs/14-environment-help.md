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

## Managing your simulators

Press **Devices & Simulators…** in the Environment bar to open the simulator and device utility inside the same window. It is the quickest way to:

- **See what is available:** available iOS Simulators with their runtime and Booted/Shutdown state, plus paired physical iPhones/iPads and whether they are connected or offline.
- **Boot a simulator:** runs `xcrun simctl boot <udid>` (ignoring an already-booted result) and opens Simulator or Device Hub focused on that device.
- **Shut down a simulator:** keeps its apps and settings but frees memory and CPU.
- **Erase a simulator:** shuts it down if needed, then runs `xcrun simctl erase <udid>`. Use this for a broken simulator or a completely clean test; only the selected simulator is reset.
- **Uninstall one app:** select the simulator, pick the app in Installed Apps and press **Uninstall**. This clears stale SwiftData/UserDefaults or a cached SpringBoard icon without wiping the rest of the simulator.
- **Open app data or take a screenshot:** use **App Data** to open the app's sandbox in Finder, or **Screenshot** to save a PNG to `~/Downloads/iOS Build Assistant/Screenshots`.
- **Read live logs:** start a unified log stream from the selected booted simulator, filter by Process / Bundle ID or search text, then Copy the lines you need.
- **Remove a stale paired device:** press **Remove…** on a physical device that is unavailable or no longer used to forget its pairing record on this Mac (`xcrun devicectl manage unpair`) without erasing the device.

For step-by-step scenarios — fixing a stale Home Screen icon, resetting a simulator, reading crash logs and what each destructive action affects — see **Devices & Simulators** in the Help sidebar.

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
- **403 while creating or pushing** — check the GitHub message: `Resource not accessible` / missing permission means the token lacks repository permission. A classic token needs `repo` scope for private repositories (or `public_repo` for public ones); a fine-grained token needs access to that repository plus **Contents: Read and write** (and **Administration: Read and write** to create repositories). If the message says rate limit, wait a few minutes and retry instead of changing the token.
- **404 while accessing an existing repository** — the repository may not exist under that owner, or a private repository is not visible to the token. Grant the token access to the repository (or choose another repository name); this is not always a scope problem.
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
