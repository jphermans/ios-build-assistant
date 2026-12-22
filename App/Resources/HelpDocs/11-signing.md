---
id: signing
title: Signing & installing
subtitle: Pick a team, let Xcode choose profiles, or bring your own.
icon: checkmark.seal
category: Ship & share
order: 11
---

## Simulator or device

Simulator builds skip signing completely. You can archive, install and run without a developer account, which makes Simulator the best way to check an idea before touching a provisioning profile.

Device builds need a Development Team. Build & Install asks for signing details in step 3 and installs to a paired device in step 4 when you tick **Install after build**.

![Signing & export: Automatic signing with a team read from Xcode, or Manual with provisioning profiles.](help-signing)

## Automatic signing

This is the easy path and what most people should use.

1. Connect a device with a Development Team, or press **Refresh** after signing in to Xcode on this Mac.
2. Choose your team in the Team ID picker. The app reads your teams from Xcode.
3. Leave the export method at its default (development for a connected device) and continue.

Automatic signing lets Xcode manage App IDs and provisioning profiles during the archive and export. If the device isn't trusted or developer mode is off, the install step tells you; unlock the device and follow the on-screen prompt, then try again.

## Manual signing

Choose **Manual** if your team manages profiles explicitly. Pick a team, then select the provisioning profiles you want for the app. Downloaded profiles live in your local Xcode profiles folder; Build & Install never creates or revokes certificates or touches your Apple account.

Manual signing is useful when you need a profile with specific entitlements, or when an ad-hoc team setup can't use automatic signing. Keep the profile and the device UDID in sync, or installation will fail at the export step.

## Extra signing and entitlement repair

Some projects legitimately need more than one signing identity — for example an app plus an extension owned by a different team, or a build that must be signed with a second profile. **Extra signing** lets you add those extra team/profile choices and passes them through to the archive and export.

If a project's entitlements file has been broken by earlier experiments, the app can repair it before building. The repair is deterministic and limited in scope: it restores missing app identifier and team values from the selected signing choice and backs up what it replaces under `SigningBackups/` next to the project files. You can always revert by restoring that backup.

## What a device run produces

A device run writes an `.xcarchive` and, after export, an `.ipa` inside the run folder. The generated `ExportOptions.plist` is kept alongside them so you can see exactly which method, team and signing style were used. Use **Show Output** in the completion banner to inspect the result in Finder.

## Common hiccups

- **"No signing certificate" / "No profiles"** — automatic signing usually clears this on a second attempt. Make sure you are signed in to Xcode with the right Apple ID and the device is registered with the team.
- **Install fails with an untrusted developer** — on the device, trust the developer certificate under Settings › General › VPN & Device Management, then install again.
- **"The requested device wasn't found"** — reconnect the cable, unlock the phone and refresh the device list.
- **Extension signing errors** — add an Extra signing entry for the extension's team/profile instead of changing the main app's team.
