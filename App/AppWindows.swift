import SwiftUI
import AppKit

enum AppWindows {
    static let marketingVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.3.3"
    static let buildNumber = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "7"
    private static var windows: [String: NSWindowController] = [:]

    @MainActor
    static func present(_ id: String, title: String, size: NSSize, resizable: Bool = true, @ViewBuilder content: () -> some View) {
        if let existing = windows[id] {
            existing.window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        let host = NSHostingController(rootView: content())
        let window = NSWindow(contentViewController: host)
        window.title = title
        window.setContentSize(size)
        window.styleMask = resizable ? [.titled, .closable, .resizable, .miniaturizable] : [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.center()
        let controller = NSWindowController(window: window)
        windows[id] = controller
        controller.showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
        AppearanceStore.applyCurrent()
    }

    @MainActor static func showHelp() {
        present("help", title: "iOS Build Assistant Help", size: NSSize(width: 760, height: 680)) { HelpView() }
    }

    @MainActor static func showNewProject() {
        present("newProject", title: "New iOS Project", size: NSSize(width: 900, height: 720)) { NewProjectView() }
    }

    @MainActor static func showSettings() {
        present("settings", title: "Settings", size: NSSize(width: 760, height: 800)) { SettingsView() }
    }

    @MainActor static func closeWindow(_ id: String) {
        windows[id]?.close()
        windows[id] = nil
    }

    @MainActor static func showAbout() {
        present("about", title: "About iOS Build Assistant", size: NSSize(width: 510, height: 402), resizable: false) { AboutView() }
    }
}
struct AboutView: View {
    var body: some View {
        VStack(spacing: 11) {
            if let icon = NSApp.applicationIconImage {
                Image(nsImage: icon).resizable().frame(width: 82, height: 82)
            }
            Text("iOS Build Assistant").font(.title2.bold())
            Text("Version \(AppWindows.marketingVersion) (build \(AppWindows.buildNumber))").foregroundStyle(.secondary)
            Text("Compiler + AI app builder")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Color.accentColor)
            Text("Generate a multi-file SwiftUI app from a prompt with your own AI provider, then archive, sign, export and install iOS and iPadOS projects with Xcode’s command-line tools.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            VStack(spacing: 4) {
                Text("JPHsystems").font(.headline)
                Text("Made for developers who build from the terminal.").font(.callout).foregroundStyle(.secondary)
            }.accessibilityElement(children: .combine)
            Spacer(minLength: 0)
            Text("© 2026 JPHsystems").font(.caption).foregroundStyle(.secondary)
        }.padding(24).frame(width: 510, height: 402)
    }
}
