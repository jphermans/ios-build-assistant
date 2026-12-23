---
id: devices-simulators
title: Devices & Simulators
subtitle: Inspect iOS Simulators and paired devices, boot or erase a Simulator, clean up installed apps and follow live console logs.
icon: iphone.gen3
category: Reference
order: 17
---

## What Devices & Simulators is for

**Devices & Simulators** is a single-window utility that wraps `xcrun simctl` and `xcrun devicectl` so you can look after your test simulators without opening Xcode or Terminal. Use it to see which simulators exist and which ones are booted, start or stop them, reset a simulator that is behaving oddly, erase an app to fix stale data or a wrong Home Screen icon, open an app's sandbox folder, and read the simulator's live unified log while the app runs.

Open it from:

- **Build & Install → Environment** bar: press **Devices & Simulators…** beside the Recheck button (available whether or not a project is loaded).
- **Start Here** hub: press the **Devices & Simulators…** card when no project is loaded.

It opens in the one main window, like Help and Settings. Press **Start** (house) or **Close** (also **Esc** / **⌘W**) to leave it. Nothing on your simulators is changed until you confirm an action such as Boot, Erase or Uninstall.

![Devices & Simulators: simulator and paired-device list, Installed Apps card and Live Log Stream console.](help-devices-simulators)

## Simulators & paired devices

The top card lists iOS/iPadOS Simulators and paired physical iPhones/iPads. Use the filter to focus the list:

- **All** — every available iOS Simulator plus any paired physical iPhones/iPads.
- **Booted** — only simulators that are currently running.
- **Physical Devices** — only paired iPhones/iPads.

Changing the filter re-reads the device list and returns the list to the top so the matching devices are immediately visible, and returning to iOS Build Assistant from Simulator or Device Hub refreshes it too. If you boot or stop a simulator outside this window, select **Booted** (or come back to the app) and it appears there without pressing **Refresh** first.

**Refresh** reads both lists again (`xcrun simctl list devices available` and `xcrun devicectl list devices`). A green dot and **Booted** mean the simulator is running; a grey dot and **Shutdown** mean it is stopped. Click a simulator's name to select it — the Installed Apps and Live Log Stream cards always work on the selected simulator.

### Boot

**Boot** is shown on shut-down simulators. It runs `xcrun simctl boot <udid>` (an "already booted" result is treated as success) and then opens the simulator's GUI: **Simulator.app** on Xcode 26 and earlier, or **Device Hub** with `devices://device/open?id=<udid>` on Xcode 27 and later. Use it when you want to start a simulator before building or to bring an existing simulator window back. Booting can take a few seconds; the list refreshes automatically when it is ready.

### Shutdown

**Shutdown** runs `xcrun simctl shutdown <udid>`. It stops the running simulator and frees memory and CPU, but keeps all of its apps, data and settings. Use it when you are finished testing. Booting the same simulator later restores its state exactly as it was.

### Erase Content & Settings

**Erase…** resets a simulator completely. It always asks for confirmation first because it cannot be undone:

1. If the simulator is booted, it is shut down first (`xcrun simctl shutdown <udid>`).
2. `xcrun simctl erase <udid>` erases all content, settings and installed apps.
3. The device list and Installed Apps card refresh.

Use **Erase** when a simulator itself is unhealthy — for example SpringBoard keeps showing a stale app icon, the simulator will not boot properly, or you want a completely clean test run. Only the chosen simulator is reset; other simulators and your Mac are untouched. If you only want to clear one app, use **Uninstall** in Installed Apps instead — it is much faster and keeps the simulator's other apps and settings.

### Screenshot and App Data (booted simulators only)

When a simulator is **Booted**, its row offers two quick actions:

- **Screenshot** captures a clean PNG using `xcrun simctl io <udid> screenshot` (foldable or multi-display simulators automatically retry with `--display=primary`). The image is saved in `~/Downloads/iOS Build Assistant/Screenshots` and revealed in Finder. Use it for App Store images, bug reports or release notes.
- **App Data** opens the selected app's sandbox data container (`xcrun simctl get_app_container <udid> <bundleID> data`) in Finder. It needs an installed app selected in the Installed Apps card, or the loaded project's bundle ID installed on that simulator. Inside you can inspect or remove SwiftData stores, UserDefaults plists, caches, logs and downloaded files. Quit the app in the simulator before editing files underneath it.

The Build & Install **Build Log** header/bottom bar adds app-specific Simulator quick actions after a Simulator build: **Reset App** (uninstall/reinstall/launch a clean copy), **Simulate Event…** (send a test push notification with title/body/badge/custom JSON via `simctl push`, or open a deep link / Universal Link via `simctl openurl`, with per-project saved presets for one-click resend and a recent-events history) and **Verify UI** (compact numbered OCR snapshot + crash check sent to the AI verifier against the last `<plan>`, never uploading the screenshot). See **Build & Install** for the Simulator quick actions and Verify UI details.

## Installed Apps

The **Installed Apps** card lists the user apps installed on the selected simulator by reading the app bundles in `~/Library/Developer/CoreSimulator/Devices/<udid>/data/Containers/Bundle/Application`. It works for booted and shut-down simulators. Each row shows the app name, bundle ID and version.

- A **PROJECT** badge marks the bundle ID of the project currently loaded in Build & Install (or the last Simulator build). When that app is installed on the simulator, it is selected automatically.
- Click an app row to select it; **App Data** and the row highlight follow the selection.
- **Uninstall** asks for confirmation and then runs `xcrun simctl uninstall <udid> <bundleID>`. This removes the app and its app data (SwiftData stores, UserDefaults, caches and documents). The simulator stays booted and all other apps remain installed.

### Fixing a stuck or wrong Home Screen icon

If an app's icon on the simulator Home Screen is blank, unchanged after you replaced it, or stale, SpringBoard is often serving a cached icon. Do this:

1. Select the simulator and find the app in **Installed Apps**.
2. Press **Uninstall** and confirm. This removes the app and its old state.
3. Return to **Build & Install** and build/install the app again on the same simulator.
4. If the icon is still stale, select the simulator and press **Erase…** (or **Shutdown** and then **Boot**) to force SpringBoard to rebuild its icon cache, then build/install once more.

Uninstalling is the right first step for stale app data or a corrupted store; erasing is the bigger hammer for a broken simulator state and wipes every app on that simulator.

## Live Log Stream

Select a **booted** simulator, then press **Start Stream** in the **Live Log Stream** card. The app runs:

```bash
xcrun simctl spawn <udid> log stream --style compact
```

New unified-log lines appear in the dark monospaced console as they are emitted. This is the simulator's own system and app log — the same information Console.app shows for that simulator, without leaving iOS Build Assistant.

### Filtering the stream

- **Process / Bundle ID** is an optional server-side filter sent as a unified-log predicate. Enter a process name such as `PulseNotes`, or a bundle ID such as `com.example.PulseNotes`. It matches `process == "…"`, the process image path and the subsystem. Stop the stream before changing this field, then start it again to apply the new predicate.
- **Search text** filters the visible lines in the app while the stream runs. Matching is case-insensitive, and every word in the field must appear in a line (for example `pulsenotes error`). Clear the field to see every captured line again. Search does not discard lines from the 2,500-line buffer, so you can widen the search later.

### Stream controls

- **Start Stream** runs `log stream` for the selected booted simulator. It is disabled when the selected simulator is shut down.
- **Stop Stream** terminates the `log stream` process cleanly. Switching to another simulator, erasing the selected simulator or closing Devices & Simulators also stops it.
- **Clear** removes the lines currently in the console (Search text is not changed).
- **Copy** copies the visible filtered lines to the clipboard as plain text, ready to paste into an issue, message or Fix with AI prompt.
- **Follow** keeps the console scrolled to the newest line. Turn it off to read earlier output without the view jumping; turn it back on to resume tail-follow.
- Text in the console can be selected and copied normally.

### Typical log workflows

- **App crashes or misbehaves after install:** select the booted simulator, enter the app name or bundle ID in **Process / Bundle ID**, press **Start Stream**, reproduce the problem in the simulator, then stop the stream. Search for `error`, `fault` or `fatal`, press **Copy**, and paste the relevant lines into a bug report or the Fix with AI prompt in Build & Install.
- **Check a launch sequence:** start with an empty filter to see SpringBoard and system messages around the app launch, then narrow to the app's process.
- **Verify a fix:** keep the stream running while you reinstall and launch the updated app; the new launch messages appear immediately before your eyes.

## Paired physical iPhones and iPads

The **Paired Physical Devices** section shows physical devices reported by `xcrun devicectl list devices`:

- A green dot and **Connected · USB** or **Connected · Wi-Fi** mean the device is reachable now.
- **Paired · Wi-Fi** or **Paired · offline** means the device is paired with this Mac but is not connected over a usable tunnel right now.
- **Paired · not connected** means it is paired but unavailable (for example locked, disconnected, or not on the same network).

Physical devices are listed for inspection here. Building, signing and installing to them stays in **Build & Install**; this window does not erase or uninstall apps on a real iPhone/iPad. If a device is missing, unlock it, make sure it is trusted on this Mac, enable Developer Mode (Settings › Privacy & Security on iOS 16 and later), connect it by USB or the same Wi-Fi network, then press **Refresh**.

### Removing a paired device that is no longer available

If a phone or iPad you no longer use still appears as **Paired · not connected**, **Paired · offline**, or **Paired · Wi-Fi**, press **Remove…** on its row and confirm **Remove Device**. This runs `xcrun devicectl manage unpair --device <udid>` to remove the pairing record from this Mac's CoreDevice list. It does **not** erase the device itself, and reconnecting and trusting the device later pairs it again. Use this to clean up stale entries that would otherwise keep appearing in device pickers. If CoreDevice reports that the device was paired automatically rather than manually, reconnect the device once and remove it again, or remove the pairing from Xcode's Devices and Simulators window.

## Safety and limitations

- **Erase** and **Uninstall** are destructive and cannot be undone. Erase affects every app, setting and file on that simulator; Uninstall affects one app and its data container.
- Simulator management uses local Xcode command-line tools (`xcrun simctl`). A full Xcode installation selected with `xcode-select` is required for booting, erasing, screenshots and log streaming. Physical device listing uses `xcrun devicectl`.
- The app never contacts a network service for these actions. Commands run locally; simulator names, UDIDs and log text stay on this Mac and are not written to project files, logs or analytics. Screenshots are saved only where you choose in the Screenshot action (`~/Downloads/iOS Build Assistant/Screenshots`).
- Closing the window stops a running log stream but never shuts down a simulator automatically. Use **Shutdown** explicitly when you want to stop one.
