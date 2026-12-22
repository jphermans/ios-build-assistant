---
id: unit-tests
title: Unit Tests & Simulator Test Runner
subtitle: Let the AI write Swift Testing unit tests for models and stores, then run them on a Simulator from Build & Install.
icon: checkmark.diamond
category: Reference
order: 18
---

## What this feature does

iOS Build Assistant can add an optional **`<AppName>Tests`** unit-test target to a project and run it on an iOS Simulator without opening Xcode. Tests use Apple's modern **Swift Testing** framework — `import Testing`, `@testable import <AppName>`, `@Suite`, `@Test` and `#expect(...)` — and are compiled by `swiftc -parse` together with the app sources before they are written.

Three pieces work together:

1. **Project scaffold** — a `<AppName>Tests` `bundle.unit-test` target that depends on the app target, with a starter `<AppName>Tests.swift` test file when you create a project without AI.
2. **AI generation** — an opt-in checkbox in New Project and Edit with AI asks the coding agent for 1–3 focused test files covering core business logic, state mutations on `@Observable` stores, edge cases and data transformations.
3. **Run Tests** — a one-click `xcodebuild test` runner in Build & Install with a live Build Log and a pass/fail summary banner.

## Creating a project with a test target

In **New Project → AI**, tick **Generate unit tests (Swift Testing)**.

- **No AI prompt (plain starter):** the project includes `<AppName>Tests/<AppName>Tests.swift` with a starter test and the XcodeGen target is wired into the shared scheme, so `xcodebuild test` works out of the box.
- **With an AI prompt:** the agent is asked to return the app files plus 1–3 Swift Testing files in `<AppName>Tests/`. If it returns none, the app writes the starter test file instead. Generating a test file always turns the target on automatically, even if the checkbox was off.
- **Tests cross over Edit with AI:** switching to **Edit with AI** loads existing `<AppName>Tests/` files into the project context and the checkbox is already on when the project has a test target.

The checkbox uses Swift Testing only (never XCTest, never UI automation tests that need accessibility permissions). Paths are restricted to `.swift` files inside `<AppName>Tests/`: path traversal, absolute paths, files outside the project and any `@main` entry point in tests are rejected. Test files go through the same `swiftc -parse` syntax check and one automatic repair turn as the app files.

## Generating or updating tests in Edit with AI

In **Edit with AI → Change**, tick **Generate / update unit tests (Swift Testing)**.

- With a change request the agent updates or adds tests for the files it changes, keeping existing passing coverage.
- Leave the change request empty and the app uses a focused unit-test prompt: *“Generate or update focused Swift Testing unit tests for this app's models and @Observable stores without changing the app's behaviour.”*
- Test files are written inside `<AppName>Tests/` and are included in the **Revert Last AI Edit** backup snapshot, so reverting an edit restores changed test files and removes new ones.
- When tests are added later to an existing project, the `bundle.unit-test` target and the scheme's Test action are added to `project.yml` automatically (the same repair is available from the command line as `--repair-test-target <folder>`).

## Running tests from Build & Install

When a project has a unit-test target (detected from `project.yml` or a `<AppName>Tests/` Swift folder), a **Run Tests** button appears in:

- the **Project** step next to Edit with AI,
- the **Review** step next to Build Now and in the bottom bar,
- the **Build Log** header, and
- the **Build complete** card.

Click **Run Tests** to run:

`xcodebuild test -project <project> -scheme <scheme> -destination 'platform=iOS Simulator,id=<udid>' CODE_SIGNING_ALLOWED=NO`

The app boots the chosen Simulator first if needed, streams every line of `xcodebuild test` into the live **Build Log**, and parses both XCTest `Test Case ... passed/failed` lines and Swift Testing `✔ Test ... passed` / `✘ Test ... failed` lines.

![Build Log after running unit tests: Run Tests button in the header, live Swift Testing transcript and a green “All 3 tests passed” summary banner.](help-unit-tests) A banner then shows **All 8 tests passed** or **2 of 8 tests failed**, with failing test names. Tests run on the Simulator selected in the Build step; if you are building for a device, the first booted or available Simulator is used.

For Simulator builds you can also tick **Run unit tests after building** in the Output & Install section. After the build (and optional install) completes, the test run starts automatically and appends its output to the Build Log.

## Fixing failing tests with AI

When tests fail, the red summary banner offers **Fix Failing Tests with AI…**. It opens **Edit with AI** for the same project with the change request already filled in:

- the pass/fail summary and failing test names,
- the parsed failure diagnostics and a bounded excerpt of the `xcodebuild test` transcript, and
- the project's source **and** test files (loaded from `<AppName>Tests/`),
- instructions to decide whether the test expectation or the app code is wrong, update only what is needed, keep Swift Testing conventions and preserve existing behaviour.

Review the request on the Change step and press **Apply Changes** as usual. Edits are backed up and can be undone with **Revert Last AI Edit**.
