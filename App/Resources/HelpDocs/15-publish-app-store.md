---
id: publish-app-store
title: Publish to TestFlight & App Store
subtitle: Save your App Store Connect key once, then export and upload an IPA without leaving the app.
icon: paperplane
category: Shipping
order: 15
---

## The short version

1. In **Settings › Publish**, paste your **Issuer ID**, **Key ID** and the contents of your `AuthKey_XXXXXXXXXX.p8` file, then press **Save App Store Connect Key**. The key is stored only in the protected SQLite `tokens` table.
2. In **Build & Install**, pick a real iPhone or iPad destination, choose **Export method › App Store Connect** on the Signing step, and continue to Output & Install.
3. Turn on **Upload to TestFlight after export** — or leave it off and press **Upload to TestFlight…** on the finished build. The Build Log streams live `altool` output.

![App Store Publishing settings: three-step guide, Issuer ID and Key ID fields, private key box, Import .p8 File and Save App Store Connect Key.](help-publish-settings)

## Creating the API key

Open **App Store Connect › Users and Access › Integrations › App Store Connect API** and create a key with **App Manager** access. Apple lets you download the `AuthKey_XXXXXXXXXX.p8` file only once; keep it safe. Copy the **Issuer ID** shown above the key list and the **Key ID** from the filename. The **Open App Store Connect API Keys…** button in Settings › Publish takes you straight there.

If you already have a key, use **Import .p8 File…**. The app fills the Key ID from the filename and checks that the file contains a complete private key before saving.

## Where the key lives

- The Issuer ID, Key ID and private key are stored only in the owner-only SQLite `tokens` table under `asc.issuerID`, `asc.keyID` and `asc.privateKey`.
- The private key is never shown again, never written to project files, drafts, logs or UserDefaults, and never placed on a command line.
- During an upload the key is written temporarily to `~/.private_keys/AuthKey_<KEYID>.p8` with owner-only **0600** permissions. When the upload ends the temporary file is removed, and if you already had a key file at that path it is restored.
- **Remove Key…** deletes all three token rows; existing IPAs and TestFlight builds are unaffected.

## Uploading after an App Store Connect export

With an App Store Connect export the IPA cannot be installed directly. In **Output & Install** you see one of these:

- **Upload to TestFlight after export** — a switch shown once your key is saved. When on, the IPA is uploaded immediately after the export finishes and the Build Log shows live progress.
- **Set Up App Store Connect Key…** — shown when no key is saved yet; it opens Settings › Publish in one click.

Every finished App Store Connect build also shows **Upload to TestFlight…** in the completion card, so you can upload a build you exported earlier without rebuilding. Failures appear in the card and in the log; the exported IPA is always kept in the build output folder.

![Finished App Store Connect build: the completion card offers Upload to TestFlight… (or Set Up App Store Connect Key… when no key is saved yet) and the Build Log stays available for the live altool output.](help-publish-upload)

## Uploading App Store listing copy and screenshots

**Settings › Publish → App Store listing (ASO) upload** pushes a prepared package folder (for example the repository's `docs/app-store`) to an existing App Store Connect app record:

1. Press **Choose Package Folder…** and pick the folder containing `metadata.json` and `screenshots/`. The panel validates Apple limits (name 30, subtitle 30, promotional text 170, keywords 100 with no spaces, description 4000, What's New 4000), PNG readability, opaque RGB (no alpha), screenshot dimensions from `screenshots.size` (2880×1800 for this Mac listing) and a 1024×1024 opaque app icon. Invalid packages list every issue and disable Upload.
2. Press **Upload Listing to App Store Connect**. The app signs a short-lived ES256 JWT locally from the saved `.p8` key, looks up the app by bundle ID, picks the latest editable App Store version, updates or creates app info localizations (name, subtitle) and version localizations (description, keywords, promotionalText, What's New) for every locale in `metadata.json`, then creates/finds the macOS `APP_DESKTOP` screenshot set per locale, replaces existing screenshots and uploads every file through App Store Connect's reserve → upload-operations → commit flow with MD5 checksums.
3. Progress and errors stream in the panel; **Cancel** stops the task between steps. The API cannot create a new app record or an app version, so create the app (bundle ID `io.jphsystems.IOSBuildAssistant` for this app) in App Store Connect first; submitting for review, pricing, privacy answers and release remain manual in App Store Connect.

The same uploader is available from Terminal once a key is saved in Settings › Publish:
- Validate a package: `iOS\ Build\ Assistant.app/Contents/MacOS/iOS\ Build\ Assistant --check-app-store-listing docs/app-store`
- Upload it: `iOS\ Build\ Assistant.app/Contents/MacOS/iOS\ Build\ Assistant --upload-app-store-listing docs/app-store`


## After the upload

Apple validates and processes the IPA before it appears in App Store Connect (usually a few minutes). Then:

- **TestFlight** — add internal or external testers. Internal testers do not need App Store review.
- **App Store** — complete the app record (screenshots, privacy answers, pricing, age rating) and submit the processed build for review. Submitting the review, release options and App Store metadata remain in App Store Connect.

## Simulator quick actions

After a build that installs and launches on a Simulator, the Build Log header and bottom bar show two extra buttons next to **Show Output**:

- **Screenshot** — saves a timestamped PNG into that build's `Build-…` folder using `xcrun simctl io <udid> screenshot` and reveals it in Finder. Foldable/multi-display simulators (for example iPhone Duo) automatically use the primary display.
- **App Data** — opens the app's sandbox data container in Finder using `xcrun simctl get_app_container <udid> <bundleID> data`, useful for inspecting SwiftData stores, UserDefaults and cached files.
- **Reset App**, **Simulate Event…** (saved push/deep-link presets and recent history) and **Verify UI** are described in **Build & Install**; **Verify with Terminal** settings and cache management are in **Settings → Terminal**.

The path of the saved screenshot or data container is also written to the Build Log.

![Simulator build log: Screenshot and App Data buttons next to Show Output in the Build Log header and the bottom status bar.](help-simulator-actions)
