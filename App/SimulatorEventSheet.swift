import SwiftUI
import AppKit

/// Simulate a push notification or open a deep link / Universal Link in the
/// booted Simulator for the app installed by the last Build & Install run.
@MainActor
struct SimulatorEventSheet: View {
    let udid: String
    let bundleID: String
    let associatedDomains: [String]
    let suggestedURL: String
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

    init(udid: String, bundleID: String, associatedDomains: [String], suggestedURL: String, onEvent: @escaping (String, Bool) -> Void) {
        self.udid = udid
        self.bundleID = bundleID
        self.associatedDomains = associatedDomains
        self.suggestedURL = suggestedURL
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
                            if suggestedURL != urlString, !suggestedURL.isEmpty {
                                Button("Use Suggested") { urlString = suggestedURL }
                                    .controlSize(.small)
                                    .help("Use the URL suggested from the project's custom URL schemes or Associated Domains.")
                            }
                        }
                    }
                }

                if let statusMessage {
                    Label(statusMessage, systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .appFont(.caption)
                        .foregroundStyle(statusIsError ? Color.orange : Color.green)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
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
        .frame(minWidth: 560, idealWidth: 600, minHeight: 480, idealHeight: 620)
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

    private func sendPush() {
        guard !sendingPush else { return }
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
        sendingPush = true
        statusMessage = nil
        statusIsError = false
        let title = pushTitle
        let body = pushBody
        let custom = customJSON
        let targetUDID = udid
        let targetBundle = bundleID
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try SimulatorQuickActions.sendPushNotification(udid: targetUDID, bundleID: targetBundle, title: title, body: body, badge: badge, customJSON: custom) }
            DispatchQueue.main.async {
                sendingPush = false
                switch outcome {
                case .success(let message):
                    statusIsError = false
                    statusMessage = message
                    onEvent(message, false)
                case .failure(let error):
                    statusIsError = true
                    statusMessage = error.localizedDescription
                    onEvent("Push notification failed: \(error.localizedDescription)", true)
                }
            }
        }
    }

    private func openURL() {
        guard !openingURL else { return }
        openingURL = true
        statusMessage = nil
        statusIsError = false
        let targetURL = urlString
        let targetUDID = udid
        DispatchQueue.global(qos: .userInitiated).async {
            let outcome = Result { try SimulatorQuickActions.openURL(udid: targetUDID, urlString: targetURL) }
            DispatchQueue.main.async {
                openingURL = false
                switch outcome {
                case .success(let message):
                    statusIsError = false
                    statusMessage = message
                    onEvent(message, false)
                case .failure(let error):
                    statusIsError = true
                    statusMessage = error.localizedDescription
                    onEvent("Open URL failed: \(error.localizedDescription)", true)
                }
            }
        }
    }
}
