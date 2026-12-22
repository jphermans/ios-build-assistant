---
id: capabilities
title: Capabilities & permissions
subtitle: Turn on the iOS services your app really needs, and nothing more.
icon: checkmark.shield
category: Ship & share
order: 10
---

## Capabilities & Services

The **Capabilities & Services** panel on the New Project App step is where you enable platform features before the project is generated. Options cover Apple services and entitlements (for example Sign in with Apple, HealthKit, CloudKit and push notifications), WidgetKit and Live Activities extensions, and privacy permissions.

Selections are saved in `settings.sqlite3` with the project so editing the project later shows the same choices. Enabled capabilities are written into `project.yml` before XcodeGen runs, which means entitlements, Info.plist keys and extension targets are part of the generated project rather than something to add by hand afterwards.

## Permissions that follow your prompt

When you describe an app, the app scans the prompt against an iOS permission catalog — Camera, Microphone, Photos, Location, Contacts, Calendars, Reminders, Health, Bluetooth, Motion, Speech, Face ID, Tracking, Local Network, Siri, NFC, HomeKit, Apple Music, Focus, and more.

Two things are checked:

- **Declarations.** Matching `NS…UsageDescription` strings with clear purpose text are written into `project.yml`, including paired keys where iOS expects them (both location keys for background location, read and update for Health, and so on).
- **Actual API use.** The generated Swift is checked for protected APIs such as `AVCaptureSession`, `PHPhotoLibrary`, `CLLocationManager`, `CNContactStore`, `EKEventStore`, `HKHealthStore`, `CoreBluetooth`, `CoreMotion`, `SFSpeechRecognizer`, `LAContext` and `ATTrackingManager`. Any missing usage description is added automatically.

The coding agent is also told to request permission at the point of use, handle denied and restricted states gracefully, and offer a Settings link. Prompts that need no permissions produce a local, permission-free app.

![Capabilities & Services: entitlements, extensions and permissions saved with the project.](help-capabilities)

## Choosing permissions by hand

In the AI panel on New Project or Edit with AI, press **Choose…** beside **Permissions to implement** to open the permission picker. Permissions detected from your prompt are marked with a sparkle; tick anything else the app needs. The combined selection is saved immediately in the SQLite database and in the project draft.

When you run an AI action, the selected permissions are appended to the prompt with short API hints and their Info.plist keys, so the model knows which APIs to use and how to request access.

Applying an AI edit, replacing an icon, or applying permissions with an empty prompt all refresh the declared permissions for the project. That empty-prompt route is the quickest way to fix a missing usage description after the code already exists: load the project, tick what's missing, and press **Apply Changes** — no AI request is made.

## Good habits

Apple rejects apps that declare permissions they never use, and crashes apps that use protected APIs without a description. It is worth keeping both directions tidy:

- If your prompt mentions a feature you later remove, untick the permission before applying.
- If you add a protected API in code by hand inside Xcode, run a build and check the project's permissions in Edit with AI, or add the matching key yourself.
- Permission strings included by the app are deliberately plain and specific. Adjust the wording to match your app's actual use before submitting to the App Store.
