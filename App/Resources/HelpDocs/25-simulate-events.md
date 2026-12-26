---
id: simulate-events
title: Simulate a push notification or deep link reliably
subtitle: Why test pushes failed with "An error was encountered… Unable to lookup in current state: Shutdown" and how Simulate Event recovers automatically.
icon: bell.badge.fill
category: Build & Install
order: 25
---

## Why the test push failed

After a build you can close the Simulator window (or the app's simulator is shut down later). `xcrun simctl push` and `simctl openurl` require a **booted** simulator and, for a push, an installed app with the matching bundle identifier. When the simulator was shut down, macOS returned:

`An error was encountered processing the command (domain=com.apple.CoreSimulator.SimError, code=405): Unable to lookup in current state: Shutdown`

The status bar truncated that raw error after “An error was encounter…” and still showed a green check because the last build itself had succeeded.

## What Simulate Event does now

- **Boots the Simulator automatically:** before sending a push or opening a URL it runs `xcrun simctl bootstatus <udid> -b`, which boots a shut-down simulator and waits until it is ready. The Simulator window is then brought to the front so you can see the notification or deep link.
- **Reinstalls the app if needed:** if `simctl get_app_container` says the app is missing (for example after erasing/resetting the Simulator), it installs the last built `.app` from the build output folder automatically.
- **Readable errors:** shutdown, busy/booting, invalid device and missing app errors become short, actionable messages; unknown failures show the action plus the first two detail lines instead of a raw CoreSimulator domain dump.
- **Honest status bar:** a failed simulator event now shows the warning icon and message instead of a green checkmark; the full message is also appended to the Build Log.
- **Deep links benefit too:** Open URL uses the same auto-boot and app-install checks, so custom URL schemes and Universal Links work even after the Simulator was closed.

The Complete Help PDF includes a visual guide page for this topic before this topic.

## Related Help topics

- **Build & Install** for the Simulator quick actions and Reset App.
- **App scheme, build errors & saving the build log** for the Save Build Log… button.
