---
id: pulled-repo-edits
title: Editing a pulled repo safely
subtitle: What the app now does when Add / Edit with AI changes code in a repository pulled from GitHub with its own project.yml layout.
icon: checkmark.seal.fill
category: AI tools
order: 23
---

## Why edits could roll back

Pulled repositories are not always structured like projects created in this app. For example, Agent Zero has a local Swift package at `.`, four-space global settings, quoted `CURRENT_PROJECT_VERSION` / `MARKETING_VERSION` lines, extra UI-test targets, and an explicit `schemes:` section after `targets:`. The app must add permissions, a unit-test target or a version bump to `project.yml` before running XcodeGen. Earlier it inserted those lines with fixed indentation or appended at the end of the file, so XcodeGen rejected the YAML. The app then rolled everything back and showed an almost blank “XcodeGen could not refresh the Xcode project:” message.

That is fixed. The Complete Help PDF includes a visual guide page for this topic before this topic.

## What is protected now

- **Permissions at the right indentation:** new Info.plist usage descriptions are inserted beside the existing settings keys at their exact indentation — 4 spaces for a global settings block or 8 spaces for a target settings block. Existing keys in `info.properties` are never duplicated.
- **Unit-test target inside `targets:`:** when the AI adds tests (or tests are toggled on), `<AppName>Tests` is inserted at the end of the top-level `targets:` section, before `schemes:`. If the repo defines explicit `schemes:`, the new test target is also added to the app scheme's `test.targets` list so it runs in Xcode and `xcodebuild test`. Insertion is idempotent.
- **Versions keep their own indentation:** bumping `MARKETING_VERSION` or `CURRENT_PROJECT_VERSION` updates every matching line in `project.yml` (global, target and test target, quoted or unquoted) with that line's own indentation. This used to reuse the first line's indentation and break YAML when a new test target was added.
- **Readable XcodeGen errors:** if XcodeGen still rejects the project spec, the banner and AI output show the real parser message and the offending YAML line instead of a bare caret (`^`). All changed files are restored from backup as before.
- **Repository specifics stay intact:** local packages (`path: .`), extra targets, custom schemes and existing Info.plist keys are not removed. Only the Swift files returned by the AI plus the minimal required keys/versions are changed, and everything is backed up for **Revert Last AI Edit**.

## How to use it

1. Pull the repository with **Pull from GitHub…** (paste the repository link; empty branch uses the default branch) and open the project.
2. Open **Edit with AI**, describe the new feature or change, and press **Apply Changes**. New files under the app source folder are picked up automatically by XcodeGen.
3. If the AI adds tests, keep them under `<AppName>Tests/`. The app creates the unit-test target and adds it to the app scheme.
4. If anything fails, read the banner/output; it now names the exact YAML line or Swift error. Use **Revert Last AI Edit** if you want to undo the last applied change.

## Related Help topics

- **GitHub: Push & Pull** for the repository link field and automatic repository app icon loading.
- **Edit with AI** for plans, steering, subagents and active instructions.
- **What's New — visual tour of 1.0** for the recent feature tour.
