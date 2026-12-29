import SwiftUI
import AppKit

/// One fixed window size shared by every page: Builder, New Project, Settings
/// (App/AI/MCP/Skills), Help, About and the Kanban board. Keeping a single
/// content size prevents the main window from jumping between different sizes
/// when switching functions. Wide enough for the four Kanban columns and the
/// Build & Install header buttons to fit side by side.
enum AppWindowMetrics {
    static let width: CGFloat = 1400
    static let height: CGFloat = 880
}

enum AppWindows {
    static let marketingVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.14.0"
    static let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "178"

    @MainActor private static func focusMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.title == "iOS Build Assistant" && !($0 is NSPanel) }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }

    @MainActor static func showStartScreen() {
        AppRouter.shared.goToStartScreen()
        focusMainWindow()
    }

    @MainActor static func showHelp() {
        AppRouter.shared.showHelp()
        if let window = NSApp.windows.first(where: { $0.title == HelpWindowController.shared.windowTitle }) {
            window.makeKeyAndOrderFront(nil)
        }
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
        if HelpWindowController.shared.isKeyWindow {
            HelpWindowController.shared.close()
        } else if AppRouter.shared.page != nil {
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

    @MainActor static func showKanban(projectURL: URL) {
        AppRouter.shared.showKanban(projectURL: projectURL)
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
            Text("iOS Build Assistant").appFont(.title2, weight: .bold).foregroundStyle(appAccent)
            Text("Version \(AppWindows.marketingVersion) (build \(AppWindows.buildNumber))").foregroundStyle(.secondary)
            Text("Compiler + AI app builder")
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(appAccent)
            Text("Generate a multi-file SwiftUI app from a prompt with your own AI provider, then archive, sign, export and install iOS and iPadOS projects with Xcode’s command-line tools.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                aboutPill("Free & open source · MIT", icon: "checkmark.seal.fill")
                aboutPill("Bring your own AI key", icon: "key.fill")
                aboutPill("No account · no telemetry", icon: "hand.raised.fill")
            }
            .accessibilityElement(children: .combine)
            Text("iOS Build Assistant is free to use and open source under the MIT license — there is no subscription, no account and no telemetry. Bring your own AI provider key, a local Apple Foundation Models model, Codex or an external agent. Projects, tokens, skills, MCP servers, build history and settings stay in an owner-only SQLite database on your Mac. Built natively with SwiftUI for Apple Silicon by JPHsystems, with updates published on GitHub.")
                .appFont(.callout)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 760)
            Divider()
            if let hero = aboutHeroImage {
                Image(nsImage: hero)
                    .resizable()
                    .scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(.primary.opacity(0.12), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.24), radius: 14, x: 0, y: 6)
                    .frame(maxWidth: 460, maxHeight: 300)
                    .padding(.vertical, 2)
                    .accessibilityLabel("Futuristic iOS Build Assistant artwork")
            }
            VStack(spacing: 4) {
                Text("JPHsystems").appFont(.headline)
                Text("Made for developers who build from the terminal.").appFont(.callout).foregroundStyle(.secondary)
                Link("@jphermans1966 on X", destination: URL(string: "https://x.com/jphermans1966")!)
                    .appFont(.caption, weight: .semibold)
            }.accessibilityElement(children: .combine)
            HStack(spacing: 14) {
                Text("© 2026 JPHsystems").appFont(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Website") { openAboutLink("https://jphermans.github.io/ios-build-assistant/") }
                    .buttonStyle(.link)
                    .help("Open the iOS Build Assistant website")
                Button("GitHub") { openAboutLink("https://github.com/jphermans/ios-build-assistant") }
                    .buttonStyle(.link)
                    .help("Open the source repository")
                Button("X (Twitter)") { openAboutLink("https://x.com/jphermans1966") }
                    .buttonStyle(.link)
                    .help("Follow @jphermans1966 on X (x.com/jphermans1966)")
                Button("Help") { AppWindows.showHelp() }
                    .buttonStyle(.link)
                    .help("Open the in-app Help Center")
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

    private func aboutPill(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .appFont(.caption, weight: .semibold)
            .foregroundStyle(appAccent)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(appAccent.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(appAccent.opacity(0.20)))
    }

    private func openAboutLink(_ string: String) {
        guard let url = URL(string: string) else { return }
        NSWorkspace.shared.open(url)
    }
}
