import SwiftUI
import AppKit

/// Hosts the Help Center in its own normal macOS window so it can stay open
/// beside the main window and be read while a build, AI run or verification is
/// still running. Closing Help never touches the Builder state.
@MainActor final class HelpWindowController: NSObject, NSWindowDelegate {
    static let shared = HelpWindowController()
    private var window: NSWindow?
    private var hostingView: NSHostingView<AnyView>?

    var isVisible: Bool { window?.isVisible == true }
    var isKeyWindow: Bool { window?.isKeyWindow == true }
    var windowTitle: String { "iOS Build Assistant Help" }

    func show() {
        if let window {
            if window.isMiniaturized { window.deminiaturize(nil) }
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let size = NSSize(width: 1120, height: 780)
        let helpWindow = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        helpWindow.title = windowTitle
        helpWindow.minSize = NSSize(width: 760, height: 520)
        helpWindow.isReleasedWhenClosed = false
        helpWindow.delegate = self
        helpWindow.tabbingMode = .disallowed
        helpWindow.collectionBehavior = [.fullScreenPrimary]
        let root = AppPreferencesHost { HelpView() }
        let hosting = NSHostingView(rootView: AnyView(root))
        hostingView = hosting
        helpWindow.contentView = hosting
        helpWindow.setFrameAutosaveName("IOSBA.helpWindow.v1")
        if !helpWindow.setFrameUsingName("IOSBA.helpWindow.v1") {
            helpWindow.center()
        }
        window = helpWindow
        NSApp.activate(ignoringOtherApps: true)
        helpWindow.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }

    func focus() {
        guard let window else { return }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}
