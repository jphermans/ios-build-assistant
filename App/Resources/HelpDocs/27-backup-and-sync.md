---
id: backup-and-sync
title: Backup & Sync across Macs
subtitle: Move your complete setup to a MacBook or another Apple computer with a backup file or iCloud Drive — optionally including encrypted API keys and tokens.
icon: arrow.triangle.2.circlepath.icloud.fill
category: Getting started
order: 27
---

## What can be synced

Everything stored in the local SQLite database (`~/Library/Application Support/iOS Build Assistant/settings.sqlite3`) is included in a setup backup:

- App preferences, appearance/theme, **Easy or Advanced mode**, **App identity** (organization identifier), **Developer identity** (name and logo) and the developer-include toggle;
- AI providers/models, saved provider/model profiles, Skills, MCP server configuration, External Agents, automation hooks, slash commands, permission rules and presets;
- Native SwiftUI project library, project file snapshots, saved icons and build history. Framework projects (Capacitor/WebView) are skipped — the backup preview reports how many framework projects were skipped.

**Optional:** API keys and tokens — AI provider keys, GitHub token, App Store Connect key, MCP tokens, External Agent tokens and Codex OAuth tokens. They are never included unless you turn on **Include API keys and tokens** and enter a passphrase.

**Not included:** Capacitor/WebView framework projects (their `www/`, `ios/App`, `CapApp-SPM`, `node_modules`, generated shells and private Node.js framework runtime can be very large) — the backup snapshot deliberately skips framework projects and their stored files so backup and sync stay small; transfer them through Git/GitHub or recreate them on the other Mac. Also not included: generated app folders on disk (sync those through Git/GitHub), Xcode signing certificates/profiles (sign in to the same Apple ID in Xcode on each Mac), Xcode/XcodeGen/Homebrew installations, and the application itself (download the DMG on the other Mac).

## Export from the first Mac

1. Open **Settings → Backup & Sync** (also available from **Settings & Help → Backup & Sync…**).
2. Choose whether to include API keys and tokens:
   - **Off:** tokens are removed securely from the snapshot (SQLite secure_delete + VACUUM). Set them up again on the other Mac.
   - **On:** enter a passphrase of at least 6 characters and confirm it. The whole snapshot is encrypted with AES-GCM using a key derived from the passphrase (PBKDF2-HMAC-SHA256, 210,000 rounds). There is no passphrase recovery.
3. Click **Export Setup Backup…** to save a `.iosbasetup` file anywhere (AirDrop it, copy it to an encrypted disk, or put it in iCloud Drive).

### iCloud Drive transfer

If iCloud Drive is enabled on this Mac, click **Save Backup to iCloud Drive**. The same snapshot is written to:

`iCloud Drive → iOS Build Assistant → iOS Build Assistant Setup.iosbasetup`

Wait for iCloud to finish syncing. On the other Mac, sign into the same Apple ID and open **Settings → Backup & Sync → Import Setup from iCloud Drive**.

This is a deliberate one-click snapshot transfer, not a live database sync: two Macs never open the same SQLite file at the same time, so there is no corruption or lock conflict.

## Import on the second Mac

1. Open **Settings → Backup & Sync**.
2. If the backup was encrypted, enter the same passphrase in **Backup passphrase**. Leave it empty for an unencrypted backup.
3. Click **Import Setup Backup…** (or **Import Setup from iCloud Drive**), choose the file, and review the preview: number of settings, skills, projects, external agents, saved icons, tokens included, encryption status and creation time.
4. Click **Replace Local Setup**. A safety copy of the current database is saved automatically in `SetupBackups/settings-before-import-<timestamp>.sqlite3` next to `settings.sqlite3`.
5. Click **Restart Now** (or restart the app later) so every window reloads the imported data.

If the passphrase is wrong or the file is damaged, the app reports it and changes nothing.

## Compact and verify the database

**Settings → Backup & Sync → Database maintenance → Compact & Verify Database** compacts `settings.sqlite3` and checks it:

1. Flushes the WAL journal (`PRAGMA wal_checkpoint(TRUNCATE)`).
2. Runs SQLite's `PRAGMA integrity_check` — the report shows **Integrity check passed** or the failure details.
3. Runs `ANALYZE` and `VACUUM`, which rebuild the file and remove free pages, then flushes the WAL again.
4. Prints the result under the button: size before → after, reclaimed space, page counts and free pages, row counts for settings, tokens, skills, projects, project_files, saved_icons, external_agents and project_usage, and how long it took.

It only removes free pages and refreshes the query planner statistics — settings, tokens, projects, skills and history stay untouched. The last run time is stored as `db.lastMaintenance.v1`. The maintenance check runs off the main thread, so the window stays responsive on large databases.

## What stays local per Mac

- Projects on disk in `~/Developer/...` — sync via Git/GitHub (Push to GitHub / Pull from GitHub).
- Xcode signing teams, certificates and provisioning profiles — sign in to the same Apple ID in Xcode on each Mac.
- Installed tools (Xcode, XcodeGen, Homebrew), the private Node.js runtime in `~/Library/Application Support/iOS Build Assistant/Frameworks` and Capacitor `node_modules` packages — none of these framework files are copied or exported into a backup or iCloud sync.

The Complete Help PDF includes a hand-drawn visual guide page for this topic before this topic.

## Related Help topics

- **Easy and Advanced setup** for the mode, App identity and developer identity options.
- **GitHub: Push & Pull** for syncing project folders.
