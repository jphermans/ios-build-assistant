import SwiftUI
import AppKit

/// One fixed window size shared by every page: Builder, New Project, Settings
/// (App/AI/MCP/Skills), Help and About. Keeping a single content size prevents
/// the main window from jumping between different sizes when switching functions.
enum AppWindowMetrics {
    static let width: CGFloat = 1220
    static let height: CGFloat = 880
}

enum AppWindows {
    static let marketingVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.85.0"
    static let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "126"

    @MainActor private static func focusMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.title == "iOS Build Assistant" && $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    @MainActor static func showStartScreen() {
        AppRouter.shared.goToStartScreen()
        focusMainWindow()
    }

    @MainActor static func showHelp() {
        AppRouter.shared.showHelp()
        focusMainWindow()
    }

    @MainActor static func showNewProject() {
        AppRouter.shared.showNewProject()
        focusMainWindow()
    }

    @MainActor static func showAdaptProject(url: URL, referenceImageURL: URL? = nil, initialPrompt: String? = nil, focusPrompt: Bool = false) {
        AppRouter.shared.showAdaptProject(url: url, referenceImageURL: referenceImageURL, initialPrompt: initialPrompt, focusPrompt: focusPrompt)
        focusMainWindow()
    }

    @MainActor static func showSettings(tab: SettingsTab = .app) {
        AppRouter.shared.showSettings(tab: tab)
        focusMainWindow()
    }

    @MainActor static func closeWindow(_ id: String) {
        AppRouter.shared.close(id)
    }

    @MainActor static func closeCurrentPage() {
        if AppRouter.shared.page != nil {
            AppRouter.shared.closeCurrentPage()
        } else {
            NSApp.keyWindow?.performClose(nil)
        }
    }

    @MainActor static func showAbout() {
        AppRouter.shared.showAbout()
        focusMainWindow()
    }

    @MainActor static func showDevicesSimulators(preferredBundleID: String? = nil, preferredSimulatorUDID: String? = nil) {
        AppRouter.shared.showDevicesSimulators(preferredBundleID: preferredBundleID, preferredSimulatorUDID: preferredSimulatorUDID)
        focusMainWindow()
    }
}
struct AboutView: View {
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    var body: some View {
        VStack(spacing: 11) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon).resizable().frame(width: 82, height: 82)
            }
            Text("iOS Build Assistant").appFont(.title2, weight: .bold)
            Text("Version \(AppWindows.marketingVersion) (build \(AppWindows.buildNumber))").foregroundStyle(.secondary)
            Text("Compiler + AI app builder")
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(appAccent)
            Text("Generate a multi-file SwiftUI app from a prompt with your own AI provider, then archive, sign, export and install iOS and iPadOS projects with Xcode’s command-line tools.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            VStack(spacing: 4) {
                Text("JPHsystems").appFont(.headline)
                Text("Made for developers who build from the terminal.").appFont(.callout).foregroundStyle(.secondary)
            }.accessibilityElement(children: .combine)
            if let hero = aboutHeroImage {
                Image(nsImage: hero)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.28), radius: 18, x: 0, y: 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.vertical, 4)
                    .accessibilityLabel("Futuristic iOS Build Assistant artwork")
            } else {
                Spacer(minLength: 0)
            }
            HStack {
                Text("© 2026 JPHsystems").appFont(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Close") { AppWindows.closeWindow("about") }.keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var aboutHeroImage: NSImage? {
        guard let url = Bundle.main.url(forResource: "AboutHero", withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }
}
