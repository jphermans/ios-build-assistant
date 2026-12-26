import SwiftUI
import AppKit

/// Simulate a push notification or open a deep link / Universal Link in the
/// booted Simulator for the app installed by the last Build & Install run.
/// Reusable presets and recent history are stored per project in SQLite.
@MainActor
struct SimulatorEventSheet: View {
    let udid: String
    let bundleID: String
    let associatedDomains: [String]
    let suggestedURL: String
    let projectFolder: URL?
    let buildFolder: URL?
    let onEvent: (String, Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale

    @State private var pushTitle = "Test Notification"
    @State private var pushBody = "Hello from iOS Build Assistant"
    @State private var badgeText = ""
    @State private var customJSON = ""
    @State private var urlString: String
    @State private var sendingPush = false
    @State private var openingURL = false
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var presets: [SimulatorEventPreset] = []
    @State private var history: [SimulatorEventHistoryEntry] = []
    @State private var savingKind: SimulatorEventKind?
    @State private var presetName = ""
    @State private var storeMessage: String?

    init(udid: String, bundleID: String, associatedDomains: [String], suggestedURL: String, projectFolder: URL? = nil, buildFolder: URL? = nil, onEvent: @escaping (String, Bool) -> Void) {
        self.udid = udid
        self.bundleID = bundleID
        self.associatedDomains = associatedDomains
        self.suggestedURL = suggestedURL
        self.projectFolder = projectFolder
        self.buildFolder = buildFolder
        self.onEvent = onEvent
        _urlString = State(initialValue: suggestedURL)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "bell.badge.fill")
                        .font(.system(size: 18 * appFontScale, weight: .semibold))
                        .foregroundStyle(appAccent)
                        .frame(width: 30, height: 30)
                        .background(appAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Simulate Event in Simulator")
                            .appFont(.headline, weight: .semibold)
                        Text("Send a test push notification or open a deep link / Universal Link in the app from the last Simulator build.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 4)
                    Button("Done") { dismiss() }
                        .controlSize(.small)
                }

                panel("Installed app", icon: "app.badge") {
                    VStack(alignment: .leading, spacing: 6) {
                        keyValue("Bundle ID", bundleID, mono: true)
                        keyValue("Simulator", String(udid.prefix(8)) + "…" + String(udid.suffix(6)), mono: true)
                        if associatedDomains.isEmpty {
                            Text("No Associated Domains were found in this project. Add applinks: entries in the entitlements/project.yml to test Universal Links.")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("Associated Domains detected: \(associatedDomains.map { "https://\($0)" }.joined(separator: ", "))")
                                .appFont(.caption2)
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                savedPresetsPanel

                panel("Push notification", icon: "bell.badge") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Title")
                            .appFont(.caption, weight: .semibold)
                        TextField("Test Notification", text: $pushTitle)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Push notification title")
                        Text("Body")
                            .appFont(.caption, weight: .semibold)
                        TextField("Hello from iOS Build Assistant", text: $pushBody)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel("Push notification body")
                        HStack(alignment: .top, spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Badge (optional)")
                                    .appFont(.caption, weight: .semibold)
                                TextField("e.g. 1", text: $badgeText)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 120)
                                    .accessibilityLabel("Push notification badge number")
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Custom JSON fields (optional)")
                                    .appFont(.caption, weight: .semibold)
                                TextEditor(text: $customJSON)
                                    .font(.system(size: 11 * appFontScale, design: .monospaced))
                                    .frame(height: 54)
                                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.primary.opacity(0.16)))
                                    .accessibilityLabel("Push custom JSON payload")
                                Text("Top-level object merged into the APNs payload, e.g. {\"route\":\"home\"}. Do not include aps.")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        HStack(spacing: 8) {
                            Button {
                                sendPush()
                            } label: {
                                Label(sendingPush ? "Sending Push…" : "Send Test Push", systemImage: "paperplane.fill")
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(appAccent)
                            .controlSize(.small)
                            .disabled(sendingPush || openingURL)
                            .help("Write a temporary .apns payload and run xcrun simctl push <udid> <bundleID> <payload>.")
                            Button {
                                beginSavePreset(.push)
                            } label: {
                                Label("Save Preset…", systemImage: "bookmark")
                            }
                            .controlSize(.small)
                            .disabled(projectFolder == nil || sendingPush || openingURL)
                            .help(projectFolder == nil ? "Presets are saved per loaded project." : "Save the current push title, body, badge and custom JSON as a reusable preset for this project.")
                        }
                    }
                }

                panel("Deep Link / Universal Link", icon: "link") {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("URL")
                            .appFont(.caption, weight: .semibold)
                        TextField("myapp://home", text: $urlString)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12 * appFontScale, design: .monospaced))
                            .accessibilityLabel("Deep link or Universal Link URL")
                        Text("Try a custom URL scheme like myapp://home or an associated https:// domain link. The app is opened with xcrun simctl openurl.")
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button {
                                openURL()
                            } label: {
                                Label(openingURL ? "Opening URL…" : "Open URL", systemImage: "arrow.up.right.square")
                            }
                            .controlSize(.small)
                            .disabled(openingURL || sendingPush)
                            .help("Open this URL or deep link in the booted Simulator with xcrun simctl openurl <udid> <url>.")
                            Button {
                                beginSavePreset(.link)
                            } label: {
                                Label("Save Preset…", systemImage: "bookmark")
                            }
                            .controlSize(.small)
                            .disabled(projectFolder == nil || openingURL || sendingPush)
                            .help(projectFolder == nil ? "Presets are saved per loaded project." : "Save this deep link or Universal Link as a reusable preset for this project.")
                            if suggestedURL != urlString, !suggestedURL.isEmpty {
                                Button("Use Suggested") { urlString = suggestedURL }
                                    .controlSize(.small)
                                    .help("Use the URL suggested from the project's custom URL schemes or Associated Domains.")
                            }
                        }
                    }
                }

                if !history.isEmpty {
                    recentHistoryPanel
                }

                if let statusMessage {
                    Label(statusMessage, systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .appFont(.caption)
                        .foregroundStyle(statusIsError ? Color.orange : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let storeMessage {
                    Label(storeMessage, systemImage: "checkmark.circle.fill")
                        .appFont(.caption)
                        .foregroundStyle(Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    Spacer()
                    Button("Close") { dismiss() }
                        .controlSize(.small)
                }
            }
            .padding(18)
            .frame(maxWidth: 620, alignment: .leading)
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 480, idealHeight: 680)
        .onAppear { reloadStore() }
        .alert(savingKind == .link ? "Save Link Preset" : "Save Push Preset", isPresented: Binding(
            get: { savingKind != nil },
            set: { if !$0 { savingKind = nil } }
        )) {
            TextField("Preset name", text: $presetName)
            Button("Save") { savePresetFromAlert() }
            Button("Cancel", role: .cancel) { savingKind = nil }
        } message: {
            Text("Saved per project in settings.sqlite3 so you can reuse it with one click.")
        }
    }

    private var savedPresetsPanel: some View {
        panel("Saved presets", icon: "bookmark") {
            VStack(alignment: .leading, spacing: 8) {
                if projectFolder == nil {
                    Text("Load a project in Build & Install to save push and deep-link presets per project.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                } else if presets.isEmpty {
                    Text("No presets yet. Use Save Preset… in the Push or Deep Link section to store one for this project.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ForEach(presets) { preset in
                        HStack(alignment: .center, spacing: 8) {
                            Image(systemName: preset.kind == .push ? "bell.badge" : "link")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(appAccent)
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(preset.name)
                                    .appFont(.caption, weight: .semibold)
                                Text("\(preset.kind.label) · \(preset.summary)")
                                    .appFont(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 4)
                            Button("Use") { applyPreset(preset) }
                                .controlSize(.small)
                                .help("Load this preset's values into the fields for editing")
                            Button("Send") {
                                sendPreset(preset)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(appAccent)
                            .controlSize(.small)
                            .disabled(sendingPush || openingURL)
                            .help("Send this preset to the booted Simulator with one click")
                            Button {
                                deletePreset(preset)
                            } label: {
                                Image(systemName: "trash")
                            }
                            .controlSize(.small)
                            .help("Delete this preset from this project")
                        }
                        .padding(7)
                        .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    }
                }
            }
        }
    }

    private var recentHistoryPanel: some View {
        panel("Recent events", icon: "clock.arrow.circlepath") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(history.prefix(6)) { entry in
                    HStack(spacing: 8) {
                        Image(systemName: entry.success ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(entry.success ? Color.green : Color.orange)
                        Text("\(entry.kind.label) · \(entry.summary)")
                            .appFont(.caption2)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(entry.timestamp.formatted(date: .omitted, time: .shortened))
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Button("Clear History") {
                    guard let folder = projectFolder else { return }
                    SimulatorEventStore.clearHistory(folder: folder)
                    history = []
                    storeMessage = "Cleared recent Simulator event history for this project."
                }
                .controlSize(.small)
            }
        }
    }

    private func keyValue(_ key: String, _ value: String, mono: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(key)
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(.secondary)
                .frame(width: 78, alignment: .leading)
            Text(value)
                .font(.system(size: (mono ? 11 : 12) * appFontScale, design: mono ? .monospaced : .default))
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
        }
    }

    private func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon)
                .appFont(.callout, weight: .semibold)
                .foregroundStyle(appAccent)
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.primary.opacity(0.08)))
    }

    private func reloadStore() {
        guard let folder = projectFolder else {
            presets = []
            history = []
            return
        }
        presets = SimulatorEventStore.loadPresets(folder: folder)
        history = SimulatorEventStore.loadHistory(folder: folder)
    }

    private func beginSavePreset(_ kind: SimulatorEventKind) {
        guard projectFolder != nil else {
            statusIsError = true
            statusMessage = "Load a project before saving Simulator event presets."
            return
        }
        switch kind {
        case .push:
            let title = pushTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            presetName = title.isEmpty ? "Push preset" : title
        case .link:
            presetName = urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Link preset" : urlString
        }
        savingKind = kind
    }

    private func savePresetFromAlert() {
        guard let kind = savingKind else { return }
        savingKind = nil
        savePreset(kind: kind)
    }

    private func savePreset(kind: SimulatorEventKind) {
        guard let folder = projectFolder else { return }
        let trimmedName = presetName.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackName = kind == .push ? "Push preset" : "Link preset"
        let name = trimmedName.isEmpty ? fallbackName : String(trimmedName.prefix(80))
        let preset: SimulatorEventPreset
        switch kind {
        case .push:
            let badge: Int?
            let trimmedBadge = badgeText.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmedBadge.isEmpty {
                badge = nil
            } else if let parsed = Int(trimmedBadge), parsed >= 0 {
                badge = parsed
            } else {
                statusIsError = true
                statusMessage = "Badge must be a non-negative whole number (or leave it empty)."
                return
            }
            do {
                _ = try SimulatorQuickActions.pushPayload(title: pushTitle, body: pushBody, badge: badge, customJSON: customJSON)
            } catch {
                statusIsError = true
                statusMessage = "Cannot save push preset: \(error.localizedDescription)"
                return
            }
            preset = SimulatorEventPreset(
                name: name,
                kind: .push,
                pushTitle: pushTitle,
                pushBody: pushBody,
                badge: badge,
                customJSON: customJSON
            )
        case .link:
            let validated: String
            do {
                validated = try SimulatorQuickActions.validateEventURL(urlString)
            } catch {
                statusIsError = true
                statusMessage = "Cannot save link preset: \(error.localizedDescription)"
                return
            }
            preset = SimulatorEventPreset(name: name, kind: .link, url: validated)
        }
        presets = SimulatorEventStore.addPreset(preset, folder: folder)
        statusIsError = false
        statusMessage = "Saved preset: \(name)"
        storeMessage = nil
    }

    private func applyPreset(_ preset: SimulatorEventPreset) {
        switch preset.kind {
        case .push:
            pushTitle = preset.pushTitle
            pushBody = preset.pushBody
            badgeText = preset.badge.map(String.init) ?? ""
            customJSON = preset.customJSON
        case .link:
            urlString = preset.url
        }
        statusIsError = false
        statusMessage = "Loaded preset: \(preset.name)"
        storeMessage = nil
    }

    private func sendPreset(_ preset: SimulatorEventPreset) {
        applyPreset(preset)
        switch preset.kind {
        case .push:
            sendPush(title: preset.pushTitle, body: preset.pushBody, badgeText: preset.badge.map(String.init) ?? "", customJSON: preset.customJSON, sourceName: preset.name)
        case .link:
            sendOpenURL(preset.url, sourceName: preset.name)
        }
    }

    private func deletePreset(_ preset: SimulatorEventPreset) {
        guard let folder = projectFolder else { return }
        presets = SimulatorEventStore.deletePreset(id: preset.id, folder: folder)
        statusIsError = false
        statusMessage = "Deleted preset: \(preset.name)"
    }

    private func parseBadge(_ badgeText: String) -> Int?? {
        let trimmedBadge = badgeText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedBadge.isEmpty { return .some(nil) }
        if let parsed = Int(trimmedBadge), parsed >= 0 { return .some(parsed) }
        return nil
    }

    private func sendPush() {
        sendPush(title: pushTitle, body: pushBody, badgeText: badgeText, customJSON: customJSON, sourceName: nil)
    }

    private func sendPush(title: String, body: String, badgeText: String, customJSON: String, sourceName: String?) {
        guard !sendingPush else { return }
        guard let badge = parseBadge(badgeText) else {
            statusIsError = true
            statusMessage = "Badge must be a non-negative whole number (or leave it empty)."
            return
        }
        sendingPush = true
        statusMessage = nil
        statusIsError = false
        let targetUDID = udid
        let targetBundle = bundleID
        let folder = projectFolder
        let buildFolder = buildFolder
        let pushTitle = title
        let pushBody = body
        let pushCustom = customJSON
        let label = sourceName ?? pushTitle
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try SimulatorQuickActions.sendPushNotification(udid: targetUDID, bundleID: targetBundle, title: pushTitle, body: pushBody, badge: badge, customJSON: pushCustom, buildFolder: buildFolder) }
            DispatchQueue.main.async {
                sendingPush = false
                switch outcome {
                case .success(let message):
                    statusIsError = false
                    statusMessage = message
                    onEvent(message, false)
                    if let folder {
                        history = SimulatorEventStore.recordHistory(
                            SimulatorEventHistoryEntry(kind: .push, summary: "\(label) — \(pushBody)", success: true),
                            folder: folder
                        )
                    }
                case .failure(let error):
                    statusIsError = true
                    statusMessage = error.localizedDescription
                    onEvent("Push notification failed: \(error.localizedDescription)", true)
                    if let folder {
                        history = SimulatorEventStore.recordHistory(
                            SimulatorEventHistoryEntry(kind: .push, summary: "\(label) — failed: \(error.localizedDescription)", success: false),
                            folder: folder
                        )
                    }
                }
            }
        }
    }

    private func openURL() {
        sendOpenURL(urlString, sourceName: nil)
    }

    private func sendOpenURL(_ targetURL: String, sourceName: String?) {
        guard !openingURL else { return }
        openingURL = true
        statusMessage = nil
        statusIsError = false
        let targetUDID = udid
        let folder = projectFolder
        let buildFolder = buildFolder
        let targetBundle = bundleID
        let label = sourceName ?? targetURL
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try SimulatorQuickActions.openURL(udid: targetUDID, urlString: targetURL, bundleID: targetBundle, buildFolder: buildFolder) }
            DispatchQueue.main.async {
                openingURL = false
                switch outcome {
                case .success(let message):
                    statusIsError = false
                    statusMessage = message
                    onEvent(message, false)
                    if let folder {
                        history = SimulatorEventStore.recordHistory(
                            SimulatorEventHistoryEntry(kind: .link, summary: label, success: true),
                            folder: folder
                        )
                    }
                case .failure(let error):
                    statusIsError = true
                    statusMessage = error.localizedDescription
                    onEvent("Open URL failed: \(error.localizedDescription)", true)
                    if let folder {
                        history = SimulatorEventStore.recordHistory(
                            SimulatorEventHistoryEntry(kind: .link, summary: "\(label) — failed: \(error.localizedDescription)", success: false),
                            folder: folder
                        )
                    }
                }
            }
        }
    }
}
