import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Settings → Backup & Sync. Moves the complete local setup (settings,
/// projects/library, skills, MCP/agents, identity, optional tokens) between
/// Macs with an encrypted backup file or iCloud Drive.
@MainActor struct BackupSyncSettingsView: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @State private var passphrase = ""
    @State private var confirmPassphrase = ""
    @State private var showPassphrase = false
    @State private var includeSecrets = false
    @State private var busy = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var iCloudStatus = SetupSync.iCloudStatusLine()
    @State private var iCloudAvailable = SetupSync.iCloudDriveRoot() != nil
    @State private var maintenanceBusy = false
    @State private var maintenanceMessage: String?
    @State private var maintenanceIsError = false
    @State private var showingSnapshots = false
    @State private var showingStorage = false
    @State private var showingCopies = false
    @State private var snapshots: [BackupSnapshot] = []
    @State private var storageItems: [DataUsageItem] = []
    @State private var settingsCopies: [URL] = []
    @State private var toolsMessage: String?

    private var canvas: Color { appTheme.canvas(for: appearance) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                guide
                if let statusMessage {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(statusIsError ? Color.orange : Color.green)
                            .appFont(.callout)
                        Text(statusMessage)
                            .appFont(.caption)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background((statusIsError ? Color.orange : Color.green).opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder((statusIsError ? Color.orange : Color.green).opacity(0.28)))
                }
                localDatabasePanel
                databaseMaintenancePanel
                toolsPanel
                backupOptionsPanel
                backupActionsPanel
                iCloudPanel
                notesPanel
            }
            .padding(18)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background(canvas)
        .task { refreshICloudStatus() }
        .sheet(isPresented: $showingSnapshots) {
            snapshotBrowserSheet
        }
        .sheet(isPresented: $showingStorage) {
            storageCleanupSheet
        }
        .sheet(isPresented: $showingCopies) {
            settingsCopiesSheet
        }
    }

    private var toolsPanel: some View {
        panel("Snapshots, storage & diagnostics", icon: "shippingbox.fill") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Restore any AI-edit snapshot (not just the latest), manage automatic settings copies, see what uses disk space, save a diagnostics bundle for bug reports, or move AI/MCP/automation preferences between Macs as a JSON settings bundle (no tokens or API keys).")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button {
                        snapshots = ProjectBackupBrowser.snapshots()
                        showingSnapshots = true
                    } label: { Label("Browse AI Snapshots…", systemImage: "clock.arrow.circlepath") }
                        .controlSize(.small)
                    Button {
                        settingsCopies = SettingsDatabase.settingsCopies()
                        showingCopies = true
                    } label: { Label("Settings Copies…", systemImage: "doc.on.doc") }
                        .controlSize(.small)
                    Button {
                        storageItems = DataUsageReport.items()
                        showingStorage = true
                    } label: { Label("Disk Usage & Cleanup…", systemImage: "internaldrive") }
                        .controlSize(.small)
                }
                HStack(spacing: 8) {
                    Button { exportDiagnostics() } label: { Label("Export Diagnostics…", systemImage: "stethoscope") }
                        .controlSize(.small)
                        .help("Save a zip with diagnostics.txt and a copy of settings.sqlite3 (never contains tokens or API keys in the text report)")
                    Button { exportSettingsBundle() } label: { Label("Export Settings Bundle…", systemImage: "square.and.arrow.up") }
                        .controlSize(.small)
                        .help("Portable JSON: AI preferences, profiles, MCP servers, hooks, slash commands, permission rules, automations, budgets and foldable-card layout — secrets excluded")
                    Button { importSettingsBundle() } label: { Label("Import Settings Bundle…", systemImage: "square.and.arrow.down") }
                        .controlSize(.small)
                    Spacer(minLength: 0)
                }
                if let toolsMessage {
                    Text(toolsMessage)
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                Text("Bundle summary: \(SettingsPortability.summaryText())")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var snapshotBrowserSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("AI edit snapshots", systemImage: "clock.arrow.circlepath").appFont(.headline)
                Spacer()
                Button("Close") { showingSnapshots = false }.controlSize(.small)
            }
            Text("Newest first. Restore copies the snapshot's files back into the project folder and marks the snapshot restored; delete removes the snapshot from disk.")
                .appFont(.caption2).foregroundStyle(.secondary)
            if snapshots.isEmpty {
                Text("No AI edit snapshots yet.").appFont(.caption).foregroundStyle(.secondary).padding(.vertical, 20)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(snapshots) { snapshot in
                            HStack(alignment: .top, spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(snapshot.label).appFont(.caption, weight: .semibold)
                                    Text(snapshot.manifest.summary).appFont(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                    Text(snapshot.manifest.projectFolder).appFont(.caption2, design: .monospaced).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                                }
                                Spacer(minLength: 4)
                                Button("Restore") {
                                    do {
                                        let result = try ProjectBackupBrowser.restore(snapshot)
                                        toolsMessage = "Restored \(result.restoredFiles.count) file\(result.restoredFiles.count == 1 ? "" : "s") and removed \(result.removedFiles.count) from \(snapshot.projectName)."
                                        snapshots = ProjectBackupBrowser.snapshots()
                                    } catch {
                                        toolsMessage = "Restore failed: \(error.localizedDescription)"
                                    }
                                }
                                .controlSize(.small)
                                Button(role: .destructive) {
                                    do {
                                        try ProjectBackupBrowser.delete(snapshot)
                                        snapshots = ProjectBackupBrowser.snapshots()
                                        toolsMessage = "Deleted snapshot \(snapshot.id)."
                                    } catch {
                                        toolsMessage = "Delete failed: \(error.localizedDescription)"
                                    }
                                } label: { Image(systemName: "trash") }
                                .controlSize(.small)
                            }
                            .padding(8)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                .frame(height: 340)
            }
            if let toolsMessage { Text(toolsMessage).appFont(.caption2).foregroundStyle(.secondary) }
        }
        .padding(18).frame(width: 640)
    }

    private var storageCleanupSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Disk usage & cleanup", systemImage: "internaldrive").appFont(.headline)
                Spacer()
                Button("Close") { showingStorage = false }.controlSize(.small)
            }
            Text("Total shown: \(ByteCountFormatter.string(fromByteCount: DataUsageReport.totalBytes(storageItems), countStyle: .file)). Only cache/backup folders are cleanable; settings.sqlite3 and managed toolchains are never touched.")
                .appFont(.caption2).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(storageItems) { item in
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(item.title) — \(item.sizeText)").appFont(.caption, weight: .semibold)
                                Text(item.detail).appFont(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                Text(item.url.path).appFont(.caption2, design: .monospaced).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: 4)
                            if item.cleanable {
                                Button("Clean") {
                                    let freed = DataUsageReport.clean(item)
                                    toolsMessage = "Freed \(ByteCountFormatter.string(fromByteCount: freed, countStyle: .file)) from \(item.title)."
                                    storageItems = DataUsageReport.items()
                                }
                                .controlSize(.small)
                                .help(item.cleanHint)
                            } else {
                                Text("keep").appFont(.caption2).foregroundStyle(.tertiary)
                            }
                        }
                        .padding(8)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
            .frame(height: 330)
            if let toolsMessage { Text(toolsMessage).appFont(.caption2).foregroundStyle(.secondary) }
        }
        .padding(18).frame(width: 660)
    }

    private var settingsCopiesSheet: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Automatic settings copies", systemImage: "doc.on.doc").appFont(.headline)
                Spacer()
                Button("Close") { showingCopies = false }.controlSize(.small)
            }
            Text("Copies are made automatically before Reset App Settings and whenever you press Save Copy. Restoring replaces the live database (a safety copy of the current database is made first) — restart the app afterwards.")
                .appFont(.caption2).foregroundStyle(.secondary)
            HStack {
                Button {
                    if let url = SettingsDatabase.createSettingsCopy(tag: "manual") {
                        toolsMessage = "Saved settings copy: \(url.lastPathComponent)."
                    }
                    settingsCopies = SettingsDatabase.settingsCopies()
                } label: { Label("Save Copy Now", systemImage: "plus") }
                    .controlSize(.small)
                Spacer()
            }
            if settingsCopies.isEmpty {
                Text("No settings copies yet.").appFont(.caption).foregroundStyle(.secondary).padding(.vertical, 18)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(settingsCopies, id: \.path) { url in
                            HStack(spacing: 8) {
                                Text(url.lastPathComponent).appFont(.caption, design: .monospaced).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(ByteCountFormatter.string(fromByteCount: DataUsageReport.directorySize(url), countStyle: .file))
                                    .appFont(.caption2).foregroundStyle(.secondary)
                                Button("Restore") {
                                    do {
                                        _ = try SettingsDatabase.restoreSettingsCopy(from: url)
                                        toolsMessage = "Restored \(url.lastPathComponent). Restart the app to load it."
                                    } catch {
                                        toolsMessage = "Restore failed: \(error.localizedDescription)"
                                    }
                                }
                                .controlSize(.small)
                            }
                            .padding(7)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
                .frame(height: 260)
            }
            if let toolsMessage { Text(toolsMessage).appFont(.caption2).foregroundStyle(.secondary) }
        }
        .padding(18).frame(width: 600)
    }

    private func exportDiagnostics() {
        let panel = NSSavePanel()
        panel.title = "Export Diagnostics"
        panel.prompt = "Export"
        panel.nameFieldStringValue = "ios-build-assistant-diagnostics.zip"
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let written = DiagnosticsReport.exportZip(to: url) {
            toolsMessage = "Diagnostics saved to \(written.path)."
            setStatus("Diagnostics saved to \(written.path).")
        } else {
            toolsMessage = "Could not save diagnostics zip."
        }
    }

    private func exportSettingsBundle() {
        guard let data = SettingsPortability.exportData() else {
            toolsMessage = "Could not build the settings bundle."
            return
        }
        let panel = NSSavePanel()
        panel.title = "Export Settings Bundle"
        panel.prompt = "Export"
        panel.nameFieldStringValue = "ios-build-assistant-settings.json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try data.write(to: url, options: .atomic)
            toolsMessage = "Settings bundle saved to \(url.path) (\(SettingsPortability.summaryText())). Tokens and API keys are never included."
        } catch {
            toolsMessage = "Could not save bundle: \(error.localizedDescription)"
        }
    }

    private func importSettingsBundle() {
        let panel = NSOpenPanel()
        panel.title = "Import Settings Bundle"
        panel.prompt = "Import"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        do {
            let result = try SettingsPortability.importData(data)
            toolsMessage = result.summary
            setStatus(result.summary + " Restart the app to apply everything.")
        } catch {
            toolsMessage = "Import failed: \(error.localizedDescription)"
        }
    }

    private var guide: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .foregroundStyle(appAccent)
                .font(.system(size: 18 * appFontScale, weight: .semibold))
                .frame(width: 30, height: 30)
                .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text("Move your setup to another Mac")
                    .appFont(.callout, weight: .semibold)
                Text("Export one backup from this Mac and import it on your MacBook or other Apple computer. The backup contains your settings, Easy/Advanced mode, App identity, developer name/logo, AI providers and models, saved profiles, Skills, MCP servers, external agents, automation/hooks/slash commands, native SwiftUI project library and build history. API keys and tokens are optional and always passphrase-encrypted. Capacitor/WebView/Tauri framework projects and their www/ + dist/ + ios/App shells, node_modules, Cargo build output and the private Node.js and Rust runtimes are deliberately excluded so backups stay small — sync those projects through Git/GitHub and install Xcode/XcodeGen on each Mac.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
    }

    private var localDatabasePanel: some View {
        panel("This Mac’s setup database", icon: "internaldrive.fill") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(SettingsDatabase.fileURL.path)
                            .appFont(.caption, design: .monospaced)
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)
                        Text("\(databaseSizeText) · \(SettingsDatabase.tokenCount) saved token\(SettingsDatabase.tokenCount == 1 ? "" : "s") · stored only on this Mac")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([SettingsDatabase.fileURL])
                    }
                    .controlSize(.small)
                    .help("Reveal settings.sqlite3 in Finder (contains your tokens — keep it private)")
                }
            }
        }
    }

    private var databaseMaintenancePanel: some View {
        panel("Database maintenance", icon: "wrench.and.screwdriver.fill") {
            VStack(alignment: .leading, spacing: 9) {
                Text("Compacts settings.sqlite3, verifies it with SQLite’s integrity check, refreshes the query planner statistics and flushes the WAL journal. Only free pages are removed — settings, tokens, projects, skills and history stay untouched.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button { runDatabaseMaintenance() } label: {
                        Label("Compact & Verify Database", systemImage: "internaldrive")
                    }
                    .disabled(maintenanceBusy || busy)
                    .help("Run VACUUM, PRAGMA integrity_check, ANALYZE and a WAL checkpoint on settings.sqlite3 and show the space reclaimed, page counts and row counts per table")
                    if maintenanceBusy { ProgressView().controlSize(.small) }
                }
                if let maintenanceMessage {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: maintenanceIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(maintenanceIsError ? Color.orange : Color.green)
                            .appFont(.caption)
                        Text(maintenanceMessage)
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
            }
        }
    }

    private func runDatabaseMaintenance() {
        guard !maintenanceBusy else { return }
        maintenanceBusy = true
        maintenanceMessage = nil
        maintenanceIsError = false
        clearStatus()
        Task.detached(priority: .userInitiated) {
            let report = SettingsDatabase.runMaintenance()
            await MainActor.run {
                maintenanceBusy = false
                if let report {
                    maintenanceMessage = report.summaryText
                    maintenanceIsError = !report.integrityOK
                } else {
                    maintenanceMessage = "Could not open settings.sqlite3 for maintenance."
                    maintenanceIsError = true
                }
            }
        }
    }

    private var backupOptionsPanel: some View {
        panel("Backup options", icon: "lock.shield.fill") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Include API keys and tokens (requires a passphrase)", isOn: $includeSecrets)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .help("Includes AI provider keys, GitHub token, App Store Connect key, MCP tokens, External Agent tokens and Codex OAuth tokens. Requires a passphrase; the whole backup payload is encrypted with AES-GCM (PBKDF2-HMAC-SHA256).")
                    .onChange(of: includeSecrets) { _, _ in clearStatus() }
                Text(includeSecrets
                     ? "The backup will include your saved tokens/API keys and is encrypted with your passphrase. You will need the same passphrase on the other Mac."
                     : "Tokens and API keys are removed securely from the backup (secure_delete + VACUUM). Set them up again on the other Mac, or turn this on and choose a passphrase.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(alignment: .center, spacing: 8) {
                    fieldLabel("Backup passphrase")
                    if showPassphrase {
                        TextField("Passphrase (optional unless tokens are included)", text: $passphrase)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 360)
                            .accessibilityLabel("Backup passphrase")
                            .onChange(of: passphrase) { _, _ in clearStatus() }
                    } else {
                        SecureField("Passphrase (optional unless tokens are included)", text: $passphrase)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 360)
                            .accessibilityLabel("Backup passphrase")
                            .onChange(of: passphrase) { _, _ in clearStatus() }
                    }
                    Button { showPassphrase.toggle() } label: {
                        Image(systemName: showPassphrase ? "eye.slash" : "eye")
                    }
                    .buttonStyle(.borderless)
                    .help(showPassphrase ? "Hide passphrase" : "Show passphrase")
                }
                if !passphrase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(alignment: .center, spacing: 8) {
                        fieldLabel("Confirm passphrase")
                        SecureField("Repeat passphrase for export", text: $confirmPassphrase)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 360)
                            .accessibilityLabel("Confirm backup passphrase")
                            .onChange(of: confirmPassphrase) { _, _ in clearStatus() }
                    }
                }
                Text("Leave the passphrase empty to export an unencrypted settings backup with no tokens. Enter 6+ characters to encrypt the whole backup (required when including tokens); the same passphrase is needed to import it on the other Mac.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var backupActionsPanel: some View {
        panel("Export / import backup file", icon: "doc.badge.arrow.up") {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Button { exportBackupFile() } label: {
                        Label("Export Setup Backup…", systemImage: "square.and.arrow.up")
                    }
                    .disabled(busy)
                    .help("Save a .iosbasetup backup file to move to another Mac (AirDrop, external disk, encrypted iCloud Drive copy)")
                    Button { importBackupFile() } label: {
                        Label("Import Setup Backup…", systemImage: "square.and.arrow.down")
                    }
                    .disabled(busy)
                    .help("Choose a .iosbasetup backup from another Mac; preview what it contains, then replace this Mac’s setup after an automatic safety backup.")
                    if busy { ProgressView().controlSize(.small) }
                }
                Text("Import replaces this Mac’s local settings database. A safety copy of the current database is saved under SetupBackups next to settings.sqlite3 first; the app then asks you to restart.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var iCloudPanel: some View {
        panel("iCloud Drive sync", icon: "icloud.fill") {
            VStack(alignment: .leading, spacing: 9) {
                Text(iCloudAvailable
                     ? "Saves the same backup to iCloud Drive → iOS Build Assistant → \(SetupSync.iCloudFileName). On your other Mac press “Import Setup from iCloud Drive” after iCloud finishes syncing. This is a one-click snapshot transfer (not a live database sync), so two Macs never open the same SQLite file at once."
                     : SetupSyncError.iCloudUnavailable.localizedDescription)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(iCloudStatus)
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    Button { saveToICloud() } label: {
                        Label("Save Backup to iCloud Drive", systemImage: "icloud.and.arrow.up")
                    }
                    .disabled(busy || !iCloudAvailable)
                    .help("Write the encrypted/plain setup backup into iCloud Drive so another Mac signed into the same Apple ID can import it")
                    Button { importFromICloud() } label: {
                        Label("Import Setup from iCloud Drive", systemImage: "icloud.and.arrow.down")
                    }
                    .disabled(busy || !iCloudAvailable)
                    .help("Open the latest iCloud Drive setup backup and preview/replace this Mac’s setup")
                    Button("Open iCloud Folder") {
                        if let folder = SetupSync.iCloudSetupFolder() {
                            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(folder)
                        }
                    }
                    .controlSize(.small)
                    .disabled(!iCloudAvailable)
                    .help("Open the iOS Build Assistant folder in iCloud Drive")
                    Button("Refresh") { refreshICloudStatus() }
                        .controlSize(.small)
                        .help("Recheck whether iCloud Drive and a setup backup are available")
                    if busy { ProgressView().controlSize(.small) }
                }
            }
        }
    }

    private var notesPanel: some View {
        panel("Permissions and security", icon: "lock.fill") {
            VStack(alignment: .leading, spacing: 6) {
                noteLine("Unsandboxed local database: settings.sqlite3 is owner-only (0600). Backups without tokens contain no credentials.")
                noteLine("With “Include API keys and tokens” the whole SQLite payload is encrypted using AES-GCM with a PBKDF2-HMAC-SHA256 key derived from your passphrase (210,000 rounds). There is no passphrase recovery.")
                noteLine("iCloud Drive privacy depends on your Apple ID settings (Advanced Data Protection). Even encrypted, keep the passphrase separate from the backup file.")
                noteLine("Not included: Capacitor/WebView/Tauri framework projects and framework runtimes (too large — skipped from backup and sync; transfer via Git/GitHub or recreate), generated app folders on disk (sync via Git/GitHub), Xcode signing certificates/profiles (sign in to the same Apple ID in Xcode on each Mac), XcodeGen/Homebrew/Xcode installs, and the application itself (download the DMG on the other Mac).")
            }
        }
    }

    private func noteLine(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "checkmark.circle").foregroundStyle(appAccent).appFont(.caption2)
            Text(text).appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
    }

    private var databaseSizeText: String {
        ByteCountFormatter.string(fromByteCount: SettingsDatabase.totalFileBytes, countStyle: .file)
    }

    private func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Label(title, systemImage: icon).appFont(.headline)
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.042), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.09)))
    }

    private func clearStatus() {
        statusMessage = nil
        statusIsError = false
    }

    private func setStatus(_ message: String, error: Bool = false) {
        statusMessage = message
        statusIsError = error
    }

    private func refreshICloudStatus() {
        iCloudAvailable = SetupSync.iCloudDriveRoot() != nil
        iCloudStatus = SetupSync.iCloudStatusLine()
    }

    private func validatedPassphrase() -> String? {
        let trimmed = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        if includeSecrets && trimmed.isEmpty {
            setStatus("Enter a backup passphrase of at least 6 characters to include API keys and tokens.", error: true)
            return nil
        }
        if !trimmed.isEmpty {
            guard trimmed.count >= 6 else {
                setStatus("Use a backup passphrase of at least 6 characters.", error: true)
                return nil
            }
            if trimmed != confirmPassphrase.trimmingCharacters(in: .whitespacesAndNewlines) {
                setStatus("The passphrase and confirmation do not match.", error: true)
                return nil
            }
        }
        return trimmed
    }

    private func exportBackupFile() {
        guard let pass = validatedPassphrase() else { return }
        let panel = NSSavePanel()
        panel.title = "Export Setup Backup"
        panel.prompt = "Export"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = SetupSync.suggestedExportFileName()
        panel.allowedContentTypes = [UTType(filenameExtension: SetupSync.backupExtension) ?? .data, .data]
        guard panel.runModal() == .OK, let chosen = panel.url else { return }
        let url = chosen.pathExtension.lowercased() == SetupSync.backupExtension ? chosen : chosen.appendingPathExtension(SetupSync.backupExtension)
        busy = true
        clearStatus()
        Task { @MainActor in

            do {
                let data = try SetupSync.makeBackup(includeSecrets: includeSecrets, passphrase: pass)
                try data.write(to: url, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
                setStatus("Exported setup backup (\(size)) to \(url.path)")
            } catch {
                setStatus(error.localizedDescription, error: true)
            }
            busy = false
        }
    }

    private func importBackupFile() {
        let panel = NSOpenPanel()
        panel.title = "Import Setup Backup"
        panel.prompt = "Choose Backup"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = [UTType(filenameExtension: SetupSync.backupExtension) ?? .data, .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url)
            importData(data, source: url.lastPathComponent)
        } catch {
            setStatus(error.localizedDescription, error: true)
        }
    }

    private func saveToICloud() {
        guard let pass = validatedPassphrase() else { return }
        busy = true
        clearStatus()
        Task { @MainActor in

            do {
                let url = try SetupSync.saveToICloudDrive(includeSecrets: includeSecrets, passphrase: pass)
                setStatus("Saved setup backup to iCloud Drive: \(url.path). Wait for iCloud to finish syncing, then import on the other Mac.")
                refreshICloudStatus()
            } catch {
                setStatus(error.localizedDescription, error: true)
            }
            busy = false
        }
    }

    private func importFromICloud() {
        busy = true
        clearStatus()
        Task { @MainActor in

            do {
                let data = try SetupSync.loadBackupFromICloudDrive()
                busy = false
                importData(data, source: "iCloud Drive · \(SetupSync.iCloudFileName)")
            } catch {
                setStatus(error.localizedDescription, error: true)
                busy = false
            }
        }
    }

    private func importData(_ data: Data, source: String) {
        let pass = passphrase.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true
        clearStatus()
        Task { @MainActor in

            do {
                let contents = try SetupSync.inspectBackup(data: data, passphrase: pass)
                let confirm = NSAlert()
                confirm.messageText = "Import setup backup?"
                confirm.informativeText = "Source: \(source)\n\n\(contents.summaryText)\n\nThis replaces this Mac’s settings, project library, skills, MCP servers, external agents, developer identity and (if included) tokens. A safety copy of the current database is saved under SetupBackups first."
                confirm.addButton(withTitle: "Replace Local Setup")
                confirm.addButton(withTitle: "Cancel")
                if confirm.runModal() == .alertFirstButtonReturn {
                    let safety = try SetupSync.replaceLocalDatabase(with: contents)
                    setStatus("Setup imported. Previous database saved at \(safety.path). Restart the app to load the imported setup.")
                    let done = NSAlert()
                    done.messageText = "Setup imported"
                    done.informativeText = "Restart iOS Build Assistant to load the imported settings, projects and keys."
                    done.addButton(withTitle: "Restart Now")
                    done.addButton(withTitle: "Later")
                    if done.runModal() == .alertFirstButtonReturn { restartApp() }
                }
            } catch {
                setStatus(error.localizedDescription, error: true)
            }
            busy = false
        }
    }

    private func restartApp() {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        task.arguments = ["-n", Bundle.main.bundlePath]
        try? task.run()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64((0.7) * 1_000_000_000))

            NSApp.terminate(nil)
        }
    }
}
