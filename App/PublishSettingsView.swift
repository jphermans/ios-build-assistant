import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Publishing settings tab: one-time App Store Connect API key setup used for
/// TestFlight / App Store uploads. Credentials live only in the protected
/// SQLite tokens table (`asc.issuerID`, `asc.keyID`, `asc.privateKey`).
@MainActor struct PublishSettingsView: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appExperienceMode) private var experienceMode
    @State private var issuerID = ""
    @State private var keyID = ""
    @State private var privateKeyInput = ""
    @State private var hasStoredPrivateKey = false
    @State private var storedKeyLength = 0
    @State private var loaded = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var showPublishHelp = false
    @State private var confirmRemove = false
    @State private var listingFolder: URL?
    @State private var listingPackage: AppStoreListingPackage?
    @State private var listingIssues: [String] = []
    @State private var listingLog: [String] = []
    @State private var listingStatus: String?
    @State private var listingStatusIsError = false
    @State private var uploadingListing = false
    @State private var listingTask: Task<Void, Never>?

    private var canvas: Color { .clear }
    private var configured: Bool { AppStoreConnectTokenStore.isConfigured() }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                publishGuide
                credentialsPanel
                if AppExperiencePolicy(experienceMode).showsPublishListingUpload {
                    listingUploadPanel
                } else {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "info.circle").foregroundStyle(appAccent).appFont(.caption)
                        Text("The App Store listing (ASO) upload is hidden in Easy mode. Switch to Advanced in Settings → App → Setup mode to upload metadata.json and screenshots.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .padding(10)
                    .background(appAccent.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                afterUploadPanel
            }
            .padding(18)
            .frame(maxWidth: 1000, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .task { load() }
        .alert("Remove App Store Connect key?", isPresented: $confirmRemove) {
            Button("Cancel", role: .cancel) {}
            Button("Remove Key", role: .destructive) { removeKey() }
        } message: {
            Text("This removes the Issuer ID, Key ID and private key from the protected SQLite tokens table. TestFlight uploads will stop working until you add a key again. Existing IPAs and TestFlight builds are not affected.")
        }
    }

    private var publishGuide: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "paperplane.circle.fill")
                    .foregroundStyle(appAccent)
                    .font(.system(size: 18 * appFontScale, weight: .semibold))
                    .frame(width: 30, height: 30)
                    .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Publish to TestFlight and the App Store")
                        .appFont(.callout, weight: .semibold)
                    Text("Set up one App Store Connect API key here, then build an App Store Connect export and upload it straight from Build & Install — no Transporter, no command line.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Label(configured ? "Key saved" : "No key yet", systemImage: configured ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .appFont(.caption2, weight: .semibold)
                    .foregroundStyle(configured ? Color.green : Color.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background((configured ? Color.green : Color.orange).opacity(0.12), in: Capsule())
            }
            HStack(alignment: .top, spacing: 10) {
                publishStep("1", "Create an API key", "App Store Connect › Users and Access › Integrations › App Store Connect API. Give it App Manager access, then download the AuthKey_XXXXXXXXXX.p8 file. Apple only lets you download it once.")
                publishStep("2", "Paste it here and save", "The Issuer ID sits above the key list; the Key ID is in the .p8 filename. Everything is stored only in the protected SQLite tokens table — never in projects, drafts or logs.")
                publishStep("3", "Build and upload", "In Build & Install choose Export method App Store Connect, then turn on Upload to TestFlight after export (or press Upload to TestFlight… on the finished build).")
            }
            DisclosureGroup(isExpanded: $showPublishHelp) {
                Text("iOS Build Assistant runs Apple’s `xcrun altool --upload-app` with your API key. The .p8 key is written temporarily to ~/.private_keys/AuthKey_<KEYID>.p8 with owner-only 0600 permissions during the upload and is restored or removed right afterwards. An exported IPA is validated and uploaded to App Store Connect; after Apple processes it (usually a few minutes) the build appears in TestFlight for testers and in App Store Connect for submission to App Store review. Submitting for review, pricing, privacy answers and release remain in App Store Connect.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 5)
            } label: {
                Label("How uploads and the API key stay safe", systemImage: "lock.shield")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(appAccent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(appAccent.opacity(0.18)))
    }

    private func publishStep(_ number: String, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text(number)
                    .font(.system(size: 9 * appFontScale, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 16, height: 16)
                    .background(Color.accentColor, in: Circle())
                Text(title).appFont(.caption, weight: .semibold)
            }
            Text(detail)
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var credentialsPanel: some View {
        panel("App Store Connect API key", icon: "key.fill") {
            VStack(alignment: .leading, spacing: 11) {
                fieldLabel("Issuer ID")
                TextField("12345678-1234-1234-1234-123456789012", text: $issuerID)
                    .textFieldStyle(.roundedBorder)
                    .help("The Issuer ID shown above your API keys in App Store Connect › Users and Access › Integrations.")
                fieldLabel("Key ID")
                TextField("ABCDE12345", text: $keyID)
                    .textFieldStyle(.roundedBorder)
                    .help("The 10-character Key ID from the name of the .p8 file: AuthKey_ABCDE12345.p8")
                HStack(spacing: 8) {
                    fieldLabel("Private key (.p8 contents)")
                    Spacer(minLength: 4)
                    if hasStoredPrivateKey {
                        Label("Private key stored (\(storedKeyLength) characters) — paste a new one only to replace it", systemImage: "checkmark.shield.fill")
                            .appFont(.caption2, weight: .semibold)
                            .foregroundStyle(Color.green)
                    }
                }
                ZStack(alignment: .topLeading) {
                    if privateKeyInput.isEmpty {
                        Text(hasStoredPrivateKey ? "Private key is saved. Paste a new .p8 key here to replace it, or use Import .p8 File…" : "Paste the complete contents of AuthKey_XXXXXXXXXX.p8, or use Import .p8 File…")
                            .appFont(.caption)
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 8)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $privateKeyInput)
                        .font(.system(size: 11 * appFontScale, design: .monospaced))
                        .scrollContentBackground(.hidden)
                        .padding(4)
                        .frame(minHeight: 86, maxHeight: 120)
                        .privacySensitive()
                }
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.12)))
                HStack(spacing: 8) {
                    Button { importP8File() } label: { Label("Import .p8 File…", systemImage: "doc.badge.plus") }
                        .controlSize(.small)
                    Button { openAppStoreConnectKeys() } label: { Label("Open App Store Connect API Keys…", systemImage: "safari") }
                        .controlSize(.small)
                    Spacer(minLength: 4)
                    if hasStoredPrivateKey {
                        Button("Remove Key…", role: .destructive) { confirmRemove = true }
                            .controlSize(.small)
                    }
                    Button("Save App Store Connect Key") { saveCredentials() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        .controlSize(.small)
                        .help("Save Issuer ID, Key ID and private key in the protected SQLite tokens table")
                }
                if let statusMessage {
                    Label(statusMessage, systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .appFont(.caption)
                        .foregroundStyle(statusIsError ? Color.orange : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Stored under asc.issuerID, asc.keyID and asc.privateKey in settings.sqlite3 (owner-only 0600). The key is never shown again, written to project files or included in logs; the API key ID and Issuer ID are only used for altool upload commands.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var listingUploadPanel: some View {
        panel("App Store listing (ASO) upload", icon: "text.badge.checkmark") {
            VStack(alignment: .leading, spacing: 10) {
                Text("Push a metadata.json + screenshots package (for example docs/app-store) to an existing App Store Connect app version: app name, subtitle, description, keywords, promotional text, What's New and macOS APP_DESKTOP screenshots. The API cannot create a new app record — create the app in App Store Connect first.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Image(systemName: listingPackage == nil ? "folder" : "folder.fill")
                        .foregroundStyle(listingPackage == nil ? .secondary : appAccent)
                    Text(listingFolder?.path ?? "No listing package selected")
                        .font(.system(size: 11 * appFontScale, design: .monospaced))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Spacer(minLength: 4)
                    Button("Choose Package Folder…") { chooseListingFolder() }
                        .controlSize(.small)
                }
                if let pkg = listingPackage {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Bundle ID: \(pkg.bundleID) · \(pkg.locales.count) locale\(pkg.locales.count == 1 ? "" : "s") · \(pkg.screenshotFiles.count) screenshot\(pkg.screenshotFiles.count == 1 ? "" : "s")")
                            .appFont(.caption, weight: .semibold)
                            .textSelection(.enabled)
                        Text("Locales: \(pkg.locales.keys.sorted().joined(separator: ", ")) · primary: \(pkg.primaryLanguage)")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if !listingIssues.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Label("Fix these package issues before uploading:", systemImage: "exclamationmark.triangle.fill")
                                .appFont(.caption, weight: .semibold)
                                .foregroundStyle(.orange)
                            ForEach(listingIssues, id: \.self) { issue in
                                Text("• \(issue)")
                                    .appFont(.caption2)
                                    .foregroundStyle(.orange)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Button {
                            startListingUpload()
                        } label: {
                            Label(uploadingListing ? "Uploading Listing…" : "Upload Listing to App Store Connect", systemImage: "arrow.up.circle.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color.accentColor)
                        .controlSize(.small)
                        .disabled(uploadingListing || !configured || !listingIssues.isEmpty || listingPackage == nil)
                        .help(configured ? "Update app info/version localizations and replace APP_DESKTOP screenshots on the latest editable app version" : "Save an App Store Connect API key above first")
                        if uploadingListing {
                            ProgressView().controlSize(.small)
                            Button("Cancel") {
                                listingTask?.cancel()
                                listingStatus = "Upload cancelled."
                                listingStatusIsError = true
                                uploadingListing = false
                            }
                            .controlSize(.small)
                        }
                        if !configured {
                            Text("Save an API key above to enable upload.")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                if let listingStatus {
                    Label(listingStatus, systemImage: listingStatusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .appFont(.caption)
                        .foregroundStyle(listingStatusIsError ? Color.orange : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if !listingLog.isEmpty {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(listingLog.enumerated()), id: \.offset) { _, line in
                                Text(line)
                                    .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 160)
                    .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                Text("Uses the App Store Connect API with a short-lived ES256 token signed locally from your saved .p8 key. Nothing is uploaded until you press Upload Listing. The app record must already exist and have an editable app version in App Store Connect.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var afterUploadPanel: some View {
        panel("What happens after an upload", icon: "checkmark.seal.fill") {
            VStack(alignment: .leading, spacing: 7) {
                bullet("Apple validates the IPA and uploads it to App Store Connect. The Build Log streams altool output live.")
                bullet("Processing usually takes a few minutes; the build then appears in TestFlight for testers and under App Store Connect for App Store review.")
                bullet("To ship the app on the App Store, complete the app record details (screenshots, privacy, pricing and compliance) and submit the processed build for review in App Store Connect.")
                bullet("If you only want a TestFlight build, add internal or external testers in App Store Connect — no App Store review is needed for internal testers.")
            }
        }
    }

    private func chooseListingFolder() {
        let panel = NSOpenPanel()
        panel.title = "Choose App Store Listing Package"
        panel.message = "Choose a folder containing metadata.json and the screenshots folder (for example docs/app-store)."
        panel.prompt = "Use Package"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        loadListingFolder(url)
    }

    private func loadListingFolder(_ url: URL) {
        listingStatus = nil
        listingStatusIsError = false
        listingLog = []
        do {
            let package = try AppStoreListingPackage.load(from: url)
            listingFolder = url
            listingPackage = package
            listingIssues = package.validationIssues
            if listingIssues.isEmpty {
                listingStatus = "Package ready — \(package.locales.count) locale(s), \(package.screenshotFiles.count) screenshot(s)."
                listingStatusIsError = false
            } else {
                listingStatus = "\(listingIssues.count) package issue\(listingIssues.count == 1 ? "" : "s") found."
                listingStatusIsError = true
            }
        } catch {
            listingFolder = url
            listingPackage = nil
            listingIssues = []
            listingStatus = error.localizedDescription
            listingStatusIsError = true
        }
    }

    private func startListingUpload() {
        guard let package = listingPackage, !uploadingListing else { return }
        guard configured else {
            listingStatus = "Save an App Store Connect API key first."
            listingStatusIsError = true
            return
        }
        uploadingListing = true
        listingStatus = "Uploading listing to App Store Connect…"
        listingStatusIsError = false
        listingLog = []
        let credentials = AppStoreConnectTokenStore.load()
        listingTask = Task { @MainActor in
            let uploader = AppStoreListingUploader(credentials: credentials)
            do {
                let summary = try await uploader.upload(package: package) { line in
                    listingLog.append(line)
                    if listingLog.count > 300 { listingLog.removeFirst(listingLog.count - 300) }
                }
                listingStatus = summary.message
                listingStatusIsError = false
                listingLog.append(summary.message)
            } catch is CancellationError {
                listingStatus = "Upload cancelled."
                listingStatusIsError = true
            } catch {
                listingStatus = error.localizedDescription
                listingStatusIsError = true
                listingLog.append("Error: \(error.localizedDescription)")
            }
            uploadingListing = false
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let credentials = AppStoreConnectTokenStore.load()
        issuerID = credentials.trimmedIssuerID
        keyID = credentials.trimmedKeyID
        hasStoredPrivateKey = AppStoreConnectTokenStore.hasStoredPrivateKey()
        storedKeyLength = AppStoreConnectTokenStore.privateKeyCharacterCount()
    }

    private func saveCredentials() {
        let existingKey = hasStoredPrivateKey ? AppStoreConnectTokenStore.load().privateKey : ""
        let keyToStore = privateKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? existingKey : privateKeyInput
        let credentials = AppStoreConnectCredentials(issuerID: issuerID, keyID: keyID, privateKey: keyToStore)
        do {
            try AppStoreConnectTokenStore.save(credentials)
            NotificationCenter.default.post(name: .appStoreConnectChanged, object: nil)
            privateKeyInput = ""
            loadAfterSave()
            statusMessage = "App Store Connect key saved in the protected SQLite tokens table. You can now upload to TestFlight from Build & Install."
            statusIsError = false
        } catch {
            statusMessage = error.localizedDescription
            statusIsError = true
        }
    }

    private func loadAfterSave() {
        let credentials = AppStoreConnectTokenStore.load()
        issuerID = credentials.trimmedIssuerID
        keyID = credentials.trimmedKeyID
        hasStoredPrivateKey = AppStoreConnectTokenStore.hasStoredPrivateKey()
        storedKeyLength = AppStoreConnectTokenStore.privateKeyCharacterCount()
    }

    private func removeKey() {
        AppStoreConnectTokenStore.remove()
        NotificationCenter.default.post(name: .appStoreConnectChanged, object: nil)
        issuerID = ""
        keyID = ""
        privateKeyInput = ""
        hasStoredPrivateKey = false
        storedKeyLength = 0
        statusMessage = "App Store Connect key removed from the SQLite tokens table."
        statusIsError = false
        loaded = false
        load()
    }

    private func importP8File() {
        let panel = NSOpenPanel()
        panel.title = "Import App Store Connect API Key"
        panel.message = "Choose the AuthKey_XXXXXXXXXX.p8 file you downloaded from App Store Connect."
        panel.prompt = "Import Key"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        var types: [UTType] = [.data]
        if let p8 = UTType(filenameExtension: "p8") { types.insert(p8, at: 0) }
        panel.allowedContentTypes = types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let text = try String(contentsOf: url, encoding: .utf8)
            guard text.contains(AppStoreConnectCredentials.pemBeginMarker), text.contains(AppStoreConnectCredentials.pemEndMarker) else {
                statusMessage = "That file does not look like an App Store Connect .p8 private key (missing BEGIN/END PRIVATE KEY lines)."
                statusIsError = true
                return
            }
            privateKeyInput = text.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = url.deletingPathExtension().lastPathComponent
            if name.hasPrefix("AuthKey_") {
                let candidate = String(name.dropFirst("AuthKey_".count))
                if candidate.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil, keyID != candidate {
                    keyID = candidate
                }
            }
            statusMessage = "Loaded \(url.lastPathComponent) (\(privateKeyInput.count) characters). Press Save App Store Connect Key to store it securely."
            statusIsError = false
        } catch {
            statusMessage = "Could not read \(url.lastPathComponent): \(error.localizedDescription)"
            statusIsError = true
        }
    }

    private func openAppStoreConnectKeys() {
        if let url = URL(string: "https://appstoreconnect.apple.com/access/integrations/api") {
            NSWorkspace.shared.open(url)
        }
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

    private func fieldLabel(_ title: String) -> some View {
        Text(title).appFont(.caption, weight: .semibold).foregroundStyle(.secondary)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text("•").foregroundStyle(.secondary)
            Text(text).appFont(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
