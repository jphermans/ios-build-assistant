---
id: fix-ai
title: Fix with AI
subtitle: When the compiler has notes, let your model read them and repair the code.
icon: wrench.and.screwdriver
category: AI tools
order: 5
---

## When the button appears

Build an app and, if `xcodebuild` fails with Swift compiler errors, the Build Log shows **Fix with AI…** with a count of the errors it found. The button only appears for Swift compiler errors it can explain to a model — not for signing trouble, missing SDKs or broken project files. Those are setup problems, and the log tells you which step to revisit.

## What gets sent

Fix with AI sends the compiler diagnostics, the referenced Swift sources and your project context to the provider and model chosen beside the button. That is the same **Provider & model for this prompt** picker used elsewhere; switching it for one repair doesn't change your saved choices.

The model returns corrected complete files. As with Edit with AI, every path is checked, Swift files are parsed with `swiftc -parse`, and the fix is applied through the same backup system. If the response is malformed, the app retries once with a correction prompt before giving up.

## Reviewing and rebuilding

When a fix has been applied, Build & Install shows a short summary of what changed. From there you can:

- Press **Rebuild Now** to archive again with the repaired files.
- Press **View Diff** to inspect line-by-line changes before rebuilding.
- Press **Revert AI Fix** to put the previous files back and return to the original build log.

Each applied fix creates a local Git commit named `Fix with AI` when Git is available, and bumps the project version MINOR.

## Good to know

- Repairing compiler errors is usually cheap and fast. If you are on a free tier that has run out of credits, the app offers to switch to another saved tier before running.
- **Stop** cancels a repair in progress and applies nothing.
- Fix with AI repairs code; it does not add new features. If you want different behaviour rather than a compiler fix, use **Edit with AI…** instead.
- If the same error survives two attempts, read the diagnostics. Missing `import` statements, deployment target mismatches and removed SwiftUI APIs often need a small prompt change rather than another automated loop.
