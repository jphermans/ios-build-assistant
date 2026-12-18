import SwiftUI
import AppKit

enum AppWindows {
    static let marketingVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.9.0"
    static let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "19"

    @MainActor private static func focusMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.title == "iOS Build Assistant" && $0.isVisible }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    @MainActor static func showHelp() {
        AppRouter.shared.showHelp()
        focusMainWindow()
    }

    @MainActor static func showNewProject() {
        AppRouter.shared.showNewProject()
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
}
struct AboutView: View {
    @Environment(\.appFontScale) private var appFontScale
    var body: some View {
        VStack(spacing: 11) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon).resizable().frame(width: 82, height: 82)
            }
            Text("iOS Build Assistant").appFont(.title2, weight: .bold)
            Text("Version \(AppWindows.marketingVersion) (build \(AppWindows.buildNumber))").foregroundStyle(.secondary)
            Text("Compiler + AI app builder")
                .appFont(.caption, weight: .semibold)
                .foregroundStyle(Color.accentColor)
            Text("Generate a multi-file SwiftUI app from a prompt with your own AI provider, then archive, sign, export and install iOS and iPadOS projects with Xcode’s command-line tools.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            VStack(spacing: 4) {
                Text("JPHsystems").appFont(.headline)
                Text("Made for developers who build from the terminal.").appFont(.callout).foregroundStyle(.secondary)
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            HStack {
                Text("© 2026 JPHsystems").appFont(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Close") { AppWindows.closeWindow("about") }.keyboardShortcut(.cancelAction)
            }
        }.padding(24).frame(width: 510, height: 402)
    }
}
