---
id: build-scheme-log
title: App scheme, build errors & saving the build log
subtitle: Why a pulled project with a local Swift package failed with "Expected one .app" and how Build & Install now picks the right scheme and saves the log.
icon: hammer.fill
category: Getting started
order: 24
---

## Why the build failed on a pulled repo

The pulled project contains a local Swift package at `.` with library products such as `A0Core`, `A0Realtime` and `A0GenerativeUI`, plus UI-test schemes. Xcode exposes those package products as schemes too. Build & Install used to pick the alphabetically first scheme (`A0Core`), archived that library (`A0Core.o`), and then reported:

`Expected one .app in .../Products/Applications, found 0. Check the scheme builds one iOS app.`

The failure classifier then saw `GatherProvisioningInputs` (a normal step in every archive) and incorrectly showed the signing/provisioning message. No Swift source was broken.

## What Build & Install does now

- **Automatic app scheme:** when a project opens, the app reads the shared and user `.xcscheme` files and finds schemes whose `BuildableName` ends in `.app`. It prefers the app scheme named after the project/workspace (for example `AgentZeroSpike`), then a non-test app scheme, and ignores Swift package product and library/framework schemes even when their names sort first.
- **Preflight check:** if you manually pick a scheme that does not build an iOS app, the build stops before archiving and tells you which app schemes are available.
- **Clearer archive check:** if an archive still produces no `.app`, the message now explains that the scheme builds a library/framework, lists app schemes when known, and does not blame signing or Swift code.
- **Correct failure classification:** normal archive lines such as `GatherProvisioningInputs` are no longer treated as signing failures. Real provisioning-profile errors are still classified as code signing, and wrong-scheme/product failures skip Fix with AI because no Swift edit can fix them.
- **Agent Terminal / Verify fallback** uses the same app-scheme resolver when no scheme was passed.

## Save Build Log…

The **Save Build Log…** button is now in two places:

- the **Build Log header** (replaces the small “Save Log…” button), and
- the **bottom status bar** of Build & Install, so it is always visible even when the header is crowded.

Pressing it opens a normal save panel with a default name like `<App>-build-2026-12-26-064512.log`. The file is secret-redacted and includes the project name/path, selected scheme, status, timestamp, the full build transcript, failure summary and parsed compiler errors. The button stays usable on a failed build even if no output was captured yet — it saves the failure details so you can share them.

The Complete Help PDF includes a hand-drawn visual guide page for this topic before this topic.

## Related Help topics

- **Build & Install** for destinations, signing and output folders.
- **Fix with AI** when a real Swift compiler error is reported.
- **Editing a pulled repo safely** for project.yml and XcodeGen handling on pulled repositories.
