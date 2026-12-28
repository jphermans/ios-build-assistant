import SwiftUI
import AppKit
import Combine

/// Menu bar icon shown while iOS Build Assistant is running. It stays a normal
/// static menu bar item when the app is idle and animates only while the app is
/// actually working (building/installing, AI runs, verification, icon
/// generation or loading a project). Left-click brings the app window forward;
/// right-click opens a small menu with custom-icon and quit actions.
@MainActor
final class MenuBarAgentIconController: NSObject, NSMenuDelegate {
    static let shared = MenuBarAgentIconController()

    private var statusItem: NSStatusItem?
    private var animationTimer: Timer?
    private var frameIndex = 0
    private var workSink: AnyCancellable?
    private var iconSink: AnyCancellable?
    private let frameCount = 12

    func start() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.imagePosition = .imageOnly
            button.isBordered = false
            button.target = self
            button.action = #selector(statusButtonClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.setAccessibilityLabel("iOS Build Assistant Agent icon")
        }
        statusItem = item
        workSink = AppWorkState.shared.$isWorking
            .receive(on: RunLoop.main)
            .sink { [weak self] working in
                Task { @MainActor in self?.workStateChanged(working) }
            }
        iconSink = FloatingAgentIconCustomization.shared.$customPNG
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.refreshIconAfterCustomizationChange() }
            }
        updateStaticIcon()
        if AppWorkState.shared.isWorking { startAnimating() }
    }

    private func workStateChanged(_ working: Bool) {
        if working {
            startAnimating()
            statusItem?.button?.toolTip = "iOS Build Assistant is working…"
        } else {
            stopAnimating()
            statusItem?.button?.toolTip = "iOS Build Assistant — click to show the app; right-click for Agent icon options."
        }
    }

    private func refreshIconAfterCustomizationChange() {
        if animationTimer != nil {
            applyFrame()
        } else {
            updateStaticIcon()
        }
    }

    private func startAnimating() {
        guard animationTimer == nil, !NSApp.isHidden else { return }
        frameIndex = 0
        applyFrame()
        let timer = Timer(timeInterval: 0.11, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.advanceFrame() }
        }
        RunLoop.main.add(timer, forMode: .common)
        animationTimer = timer
    }

    private func stopAnimating() {
        animationTimer?.invalidate()
        animationTimer = nil
        frameIndex = 0
        updateStaticIcon()
    }

    private func advanceFrame() {
        guard AppWorkState.shared.isWorking else {
            stopAnimating()
            return
        }
        frameIndex = (frameIndex + 1) % frameCount
        applyFrame()
    }

    private func applyFrame() {
        statusItem?.button?.image = renderIcon(frame: frameIndex, animated: true)
    }

    private func updateStaticIcon() {
        if FloatingAgentIconCustomization.shared.customImage == nil {
            let config = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "iOS Build Assistant")?.withSymbolConfiguration(config) ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: "iOS Build Assistant")
            symbol?.isTemplate = true
            statusItem?.button?.image = symbol
        } else {
            statusItem?.button?.image = renderIcon(frame: nil, animated: false)
        }
        statusItem?.button?.toolTip = AppWorkState.shared.isWorking ? "iOS Build Assistant is working…" : "iOS Build Assistant — click to show the app; right-click for Agent icon options."
    }

    /// Renders a 18×18 menu bar image. The default icon is a template SF Symbol
    /// (sparkles) that follows the menu bar light/dark appearance; a custom
    /// image stored in SQLite is drawn in its own colors. Animation rotates and
    /// gently pulses the artwork while the app is working.
    private func renderIcon(frame: Int?, animated: Bool) -> NSImage {
        let side: CGFloat = 18
        let progress = animated ? Double(frame ?? 0) / Double(frameCount) : 0
        let angle = animated ? sin(progress * 2 * Double.pi) * 0.24 : 0
        let scale = animated ? 0.92 + 0.08 * abs(sin(progress * 2 * Double.pi)) : 1.0
        if let custom = FloatingAgentIconCustomization.shared.customImage {
            let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
                ctx.translateBy(x: rect.midX, y: rect.midY)
                ctx.rotate(by: CGFloat(angle))
                ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
                let drawRect = NSRect(x: -side / 2 + 1.5, y: -side / 2 + 1.5, width: side - 3, height: side - 3)
                custom.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                return true
            }
            image.isTemplate = false
            return image
        }
        let config = NSImage.SymbolConfiguration(pointSize: 14.5, weight: .semibold)
        let symbol = NSImage(systemSymbolName: "sparkles", accessibilityDescription: "iOS Build Assistant")?.withSymbolConfiguration(config)
        let base = symbol ?? NSImage(systemSymbolName: "sparkles", accessibilityDescription: "iOS Build Assistant") ?? NSImage()
        if !animated {
            let staticImage = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
                let size = base.size
                let drawRect = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
                base.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
                return true
            }
            staticImage.isTemplate = true
            return staticImage
        }
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.rotate(by: CGFloat(angle))
            ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            let size = base.size
            let drawRect = NSRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            base.draw(in: drawRect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        image.isTemplate = true
        return image
    }

    private func bringAppForward() {
        if #available(macOS 14.0, *) {
            NSApp.activate(ignoringOtherApps: true)
        } else {
            NSApp.activate(ignoringOtherApps: true)
        }
        if let window = NSApp.windows.first(where: { $0.title == "iOS Build Assistant" && !($0 is NSPanel) }) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func statusButtonClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            bringAppForward()
        }
    }

    private func showMenu() {
        guard let statusItem else { return }
        let menu = NSMenu()
        menu.delegate = self
        let status = NSMenuItem(title: AppWorkState.shared.isWorking ? "Status: working…" : "Status: idle", action: nil, keyEquivalent: "")
        status.isEnabled = false
        menu.addItem(status)
        let show = NSMenuItem(title: "Show iOS Build Assistant", action: #selector(menuBringForward), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
        let newProject = NSMenuItem(title: "New iOS Project…", action: #selector(menuNewProject), keyEquivalent: "")
        newProject.target = self
        menu.addItem(newProject)
        let palette = NSMenuItem(title: "Command Palette…", action: #selector(menuCommandPalette), keyEquivalent: "k")
        palette.target = self
        menu.addItem(palette)
        let kanban = NSMenuItem(title: "Open Kanban", action: #selector(menuOpenKanban), keyEquivalent: "")
        kanban.target = self
        menu.addItem(kanban)
        let pause = NSMenuItem(title: "Pause Scheduled Automations", action: #selector(menuToggleAutomationsPaused), keyEquivalent: "")
        pause.target = self
        pause.state = AgentAutomationStore.isPaused ? .on : .off
        menu.addItem(pause)
        menu.addItem(.separator())
        let choose = NSMenuItem(title: "Choose Agent Icon Image…", action: #selector(menuChooseIcon), keyEquivalent: "")
        choose.target = self
        menu.addItem(choose)
        let reset = NSMenuItem(title: "Reset to Default Agent Icon", action: #selector(menuResetIcon), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit iOS Build Assistant", action: #selector(menuQuit), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
        statusItem.button?.performClick(nil)
    }

    func menuDidClose(_ menu: NSMenu) {
        statusItem?.menu = nil
    }

    @objc private func menuBringForward() {
        bringAppForward()
    }

    @objc private func menuNewProject() {
        bringAppForward()
        AppWindows.showNewProject()
    }

    @objc private func menuCommandPalette() {
        bringAppForward()
        NotificationCenter.default.post(name: .toggleCommandPalette, object: nil)
    }

    @objc private func menuOpenKanban() {
        bringAppForward()
        NotificationCenter.default.post(name: .paletteAction, object: "kanban")
    }

    @objc private func menuToggleAutomationsPaused() {
        AgentAutomationStore.isPaused.toggle()
    }

    @objc private func menuChooseIcon() {
        let panel = NSOpenPanel()
        panel.title = "Choose Agent Icon Image"
        panel.message = "Choose an image for the menu bar Agent icon (PNG, JPEG, HEIC, TIFF, GIF or WebP)."
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .gif, .heic, .image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try FloatingAgentIconCustomization.shared.replace(withFileAt: url)
        } catch {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not replace the Agent icon"
            alert.informativeText = error.localizedDescription
            alert.addButton(withTitle: "OK")
            alert.runModal()
        }
    }

    @objc private func menuResetIcon() {
        FloatingAgentIconCustomization.shared.resetToDefault()
    }

    @objc private func menuQuit() {
        NSApp.terminate(nil)
    }
}
