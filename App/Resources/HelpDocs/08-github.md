---
id: github
title: GitHub: Push & Pull
subtitle: Publish a project to GitHub, or clone and pull a repository into the app.
icon: arrow.up.arrow.down.circle
category: Ship & share
order: 8
---

## Push to GitHub

**Push to GitHub…** takes your local iOS project — Swift sources, `project.yml`, assets, `README.md` and `.gitignore` — and publishes it as a Git repository on your GitHub account or an organization you belong to. You can create a new repository or update one that already exists and that your token can access.

Press it from the Build & Install header, from the loaded project actions, from the success banner after a build, or from the Edit with AI success banner.

### What Push actually does

1. Makes sure `.gitignore` excludes the things that should never be committed: `build/`, `.build/`, `DerivedData/`, `*.ipa`, `*.xcarchive`, `.DS_Store`, `xcuserdata/`, `.iosbuildassistant/`, `.iosbuildassistant-backups/` and `.swiftpm/`. Existing custom entries are kept.
2. Writes a `README.md` with the app name, description, bundle ID, minimum iOS, devices, capabilities and SPM dependencies — but only if you don't already have a non-empty one.
3. Initializes Git with `git init -b main` if the folder isn't a repository yet, sets a local identity fallback if Git has none, stages everything and commits with your message.
4. Creates the repository through the GitHub REST API when needed, sets `origin` to the clean URL `https://github.com/<owner>/<repo>.git` and pushes the branch.
5. Opens the repository in your browser. The sheet closes itself when the push succeeds.

If a repository with that name already exists and your token can access it, Push updates that repository instead of complaining. If the name is taken by someone else, the API's name-conflict message is shown clearly.

### What it means for your project

After a push, your project is a normal Git repository with a normal GitHub remote. Anyone with access can clone it, and you can keep working with command-line Git or Xcode without the app. The app remembers the linked `owner/repo` for later pushes — only the repository reference is stored, never a token.

![Push to GitHub: authenticate, choose the owner, name and visibility, and follow the redacted progress log. The sheet closes automatically on success.](help-github-push)

## Knowing when there is something new to push

When the project is a local Git repository — created here, initialized with **Initialize Git Repository**, or pulled from GitHub — the **Push to GitHub…** button (in the header, loaded project actions and completion banner) gets a small orange **New commit ready** badge whenever there is local work that GitHub does not have yet:

- a commit made by **Edit with AI** or **Fix with AI** that hasn't been pushed,
- edits or new files made outside the app that haven't been committed yet,
- or a local repository that has commits but no GitHub remote configured yet.

Hover the button and the tooltip tells you exactly what is waiting — for example “1 local commit not pushed” or “2 files changed since the last commit”. After a successful push the badge disappears. If everything is already on GitHub and the working tree is clean, the button is plain. The app refreshes this automatically every few seconds and when the app becomes active, so you can edit a file in Xcode or another editor and see that a push is due without reopening the project.

If you edited files outside the app, you don't need to run `git add` or `git commit` yourself: **Push to GitHub…** stages and commits the current project files with the update message before pushing.

![Push to GitHub with the orange New commit ready badge on the header button and loaded project actions.](help-push-badge)

## Pull from GitHub

**Pull from GitHub…** in the Build & Install header does the reverse. The quickest way is the **Repository link** field at the top of the sheet: paste a GitHub link such as `https://github.com/owner/repo.git` (or `https://github.com/owner/repo`, a `/tree/<branch>` link, or an SSH `git@github.com:owner/repo.git` link) and press **Use Link** or just continue. The owner, repository and branch fields are filled in automatically.

- If `<parent>/<repo>` doesn't exist, the app clones the repository there. Public repositories clone without a token; private repositories use your saved `mcp.github` token.
- If `<parent>/<repo>` is already a Git checkout, the app checks that the remote is the clean GitHub URL and runs `git pull --ff-only`. It never force-merges or rewrites your history, and it refuses to drop a clone into a folder containing unrelated files.
- When the clone or pull finishes, the checkout is imported into the project database (so the latest repository files replace any older database copy) and the sheet closes; the project opens in Build & Install. An `.xcworkspace` is opened if one exists, otherwise the `.xcodeproj`.

Leave **Branch** empty to use the repository's standard default branch for a clone (or the current branch for an existing checkout). If the link contains `/tree/<branch>`, that branch is filled in automatically. You can still enter or edit the owner, repository and branch manually; manually edited owner/repository fields win over the link. Turn off **Use saved GitHub Personal Access Token for private repositories** when cloning something public; it's a handy way to fetch a repository without involving a token at all.

### Editing a pulled repository

Pulled repos keep their own `project.yml` layout (local packages, extra targets, explicit schemes, quoted versions). Add / Edit with AI updates permissions, unit-test targets and version numbers in a structure-aware way, preserves each line's indentation and inserts test targets before `schemes:`. If XcodeGen still reports a problem, the readable parser error and offending YAML line are shown instead of a blank banner and all files are rolled back. See **Editing a pulled repo safely** for details and the visual guide page in the Complete Help PDF.

### The repository app icon is loaded automatically

When a pulled project opens, the app reads its `AppIcon.appiconset` and uses the icon that is actually in the repository — even when it has another filename such as `AppIcon.png`, `Icon-1024.png` or an older multi-size Xcode icon set. Images listed in `Contents.json` are preferred and the largest pixel size wins. The artwork is copied/normalized to `AppIcon-1024.png` and gets the full `AppIcon-1024-dark.png` and `AppIcon-1024-tinted.png` variants with an updated `Contents.json`; the original file is left in place. The standard JPHsystems fallback icon is used only when the repository contains no icon image at all. The same icon is shown in Edit with AI as the project's current app icon and is used for the next build.

![Pull from GitHub: clone a public repository without a token, or use the saved PAT for private repositories. The project opens in Build & Install when it finishes.](help-github-pull)

## Tokens and permissions

Push and Pull share the GitHub Personal Access Token stored in `settings.sqlite3` under `mcp.github` — the same token the built-in GitHub MCP server uses. You can save it from either sheet or from MCP settings.

For private repositories you need a classic PAT with **repo** scope. For public-only work, **public_repo** is enough. A **fine-grained PAT** also works when it is granted access to the target repository with **Contents: Read and write**; to create repositories or push a brand-new repository, also allow **Administration: Read and write**. Fine-grained tokens do not send the classic `X-OAuth-Scopes` header, so the app never rejects them just because that header is missing — it reports the actual GitHub response instead. To create or replace a token, use the **Create a PAT…** link in the sheet or open `github.com/settings/tokens`. The token is checked with `GET /user`, your owned organizations are loaded for the owner picker, and only the last four characters of the token are ever displayed.

If the token has expired or lacks scope you get a specific message rather than a generic failure: 401 means the token is invalid; 403 with `Resource not accessible` or missing permission points at the token's repository permissions; 403 rate-limit messages ask you to wait and retry; 404 while accessing an existing repository means the repository does not exist or is private/invisible to the token (grant access or choose another name); 422 explains a name conflict.

## Safety

This is the part worth knowing by heart:

- The PAT is never written into the remote URL, `.git/config`, commit messages, project files, `.iosproject` drafts or logs.
- Git authentication happens through a short-lived `GIT_ASKPASS` helper in a private temporary directory. The token is passed through the environment and the helper is deleted immediately afterwards.
- Progress output in the sheet is redacted before it is shown.

## A typical workflow

Create or open a project, push it as a private repository, keep editing locally with Edit with AI, then press **Push to GitHub…** again to update the same repository. On another Mac, use **Pull from GitHub…** to bring it down; later pulls fast-forward it to the latest commit.

## Requirements and the GitHub CLI

Push and Pull use `/usr/bin/git` (installed with Xcode) and `api.github.com`. No extra tooling is required. The GitHub CLI (`gh`) is still checked in **Environment & tools** for people who use `gh auth login` or `gh repo` from the terminal: when it's installed you'll see its version, and if it's missing you can install it with Homebrew from the same panel.
