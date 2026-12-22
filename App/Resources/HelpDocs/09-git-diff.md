---
id: git-diff
title: Local Git history & Code Diff
subtitle: Automatic local commits after AI work, and a readable diff of every change.
icon: arrow.triangle.branch
category: Ship & share
order: 9
---


## No commit when nothing changed

Edits that change nothing are not committed: if the AI returns files identical to the project, nothing is written, the version is not bumped and no local commit is created.

## Local history, without asking

Every project the app creates is initialized as a local Git repository with an initial commit once the files and Xcode project have been generated. AI-generated projects use the commit message `Create with AI`; plain starters use `Create Project`.

When you apply a verified Edit with AI change, the app commits the result locally as `Edit with AI: <prompt summary>`. Fix with AI commits as `Fix with AI`. Icon-only edits and capability changes get their own descriptive `Edit with AI: …` messages too. If nothing actually changed, no empty commit is created.

This is a safety net, not a publishing step: the app configures a local `user.name` and `user.email` only when Git has no identity, and never adds a remote or credentials. Your commits stay on this Mac until you choose to push.

## For projects without Git yet

Older projects, imported folders and projects created elsewhere might not be repositories. When Build & Install loads a folder without a `.git` directory, an **Initialize Git Repository** button appears in the loaded project actions. The same button shows in the Edit with AI project panel.

Pressing it ensures the standard `.gitignore` entries, runs `git init -b main`, sets a local identity fallback if needed, and commits the current files as `Initial commit from iOS Build Assistant`. From then on edits and fixes are committed automatically.

## Viewing a diff

After a successful Edit with AI or Fix with AI, press **View Diff** in the success banner. The Code Diff sheet has two panes:

- On the left, every changed Swift file, with a NEW badge for files that didn't exist before and `+added` / `−removed` line counts.
- On the right, a line-by-line diff with old and new line numbers. Green lines were added, red lines were removed, and gray lines give three lines of context around each change. Large gaps collapse to a `⋯` marker.

![Code Diff: changed files, +added/−removed counts, old and new line numbers, and green added / red removed rows with context.](help-code-diff)

The diff is computed locally between the file on disk before writing and the replacement. It isn't stored in the project draft or sent anywhere. Handy for a quick review before pressing **Rebuild Now**, or before reverting a change you don't like.

## Checking a specific file for diff

For a change made with Edit with AI or Fix with AI:

1. Apply the change, then press **View Diff** in the success banner (or in the Fix with AI applied banner).
2. Pick the file you care about in the left-hand list. Each entry shows a NEW badge for a new file and its `+added` / `−removed` counts.
3. Read the right-hand pane. Red lines are what was removed, green lines are what was added, and the two number columns show the old and new line numbers. Gray lines are three lines of matching context on either side of a change; a `⋯` row means unchanged lines were skipped between two changes.

The diff compares the file as it was before the write with the AI's replacement, so it shows exactly what changed in that edit — not the history of older edits.

For changes made by hand outside the app, open Terminal in the project folder and use Git directly:

```
git status --short
git diff -- App/ContentView.swift
git diff --stat
git show --stat HEAD
```

`git diff -- path` shows working-tree changes against the last commit. `git show HEAD -- path` shows what the latest commit changed in that file. Because Edit with AI and Fix with AI create local commits automatically, `git show HEAD --stat` is a quick way to review what the app changed last.

![Checking a file diff: choose a file on the left, read the colored rows and line numbers on the right.](help-code-diff)

## Working with backups

Git history and the app's backups solve different problems. Backups let you press **Revert Last AI Edit** or **Revert AI Fix** to undo exactly one applied change, even if you have made other commits since. Git history gives you a durable timeline of the project as it changed over time, and is what Push to GitHub uses.

The backup folder lives under `~/Library/Application Support/iOS Build Assistant/Backups/`, outside the project, so backups never end up in a commit. The generated `.gitignore` excludes `.iosbuildassistant/` and `.iosbuildassistant-backups/` for the same reason.
