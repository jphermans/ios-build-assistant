import SwiftUI
import AppKit

/// Floating desktop Agent badge shown only while iOS Build Assistant is open.
/// The badge lives in a borderless, always-on-top panel owned by this process,
/// so quitting the app removes it automatically. It can be dragged anywhere on
/// any screen; double-clicking brings the main app window forward.
@MainActor
final class FloatingAgentIconController {
    static let shared = FloatingAgentIconController()

    private var panel: NSPanel?
    private var moveObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var lastSavedOrigin: NSPoint?
    private static let panelSize = NSSize(width: 72, height: 72)
    private static let positionKey = "ui.floatingAgentIcon.position.v1"
    private static let margin: CGFloat = 22

    func start() {
        guard panel == nil else { return }
        let saved = Self.savedOrigin()
        let origin = Self.validOrigin(saved) ?? Self.defaultOrigin()
        let panel = NSPanel(
            contentRect: NSRect(origin: origin, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.animationBehavior = .none
        panel.setAccessibilityLabel("iOS Build Assistant Agent icon")

        let host = NSHostingView(rootView: FloatingAgentBadge())
        host.frame = NSRect(origin: .zero, size: Self.panelSize)
        host.autoresizingMask = [.width, .height]
        let container = FloatingAgentDragView(onBringForward: { [weak self] in self?.bringAppForward() })
        container.frame = NSRect(origin: .zero, size: Self.panelSize)
        container.autoresizingMask = [.width, .height]
        container.addSubview(host)
        panel.contentView = container
        container.toolTip = "iOS Build Assistant is open — drag to move the Agent icon anywhere on the screen, double-click to bring the app forward. It disappears when the app quits."
        panel.setFrameOrigin(origin)
        panel.orderFrontRegardless()
        self.panel = panel

        moveObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMoveNotification, object: panel, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.persistOrigin() }
        }
        terminateObserver = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
    }

    func stop() {
        if let moveObserver { NotificationCenter.default.removeObserver(moveObserver) }
        if let terminateObserver { NotificationCenter.default.removeObserver(terminateObserver) }
        moveObserver = nil
        terminateObserver = nil
        panel?.orderOut(nil)
        panel = nil
        lastSavedOrigin = nil
    }

    func bringAppForward() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.title == "iOS Build Assistant" && !($0 is NSPanel) }) {
            window.makeKeyAndOrderFront(nil)
        }
        if let panel { panel.orderFrontRegardless() }
    }

    private func persistOrigin() {
        guard let panel else { return }
        let origin = panel.frame.origin
        if let last = lastSavedOrigin, abs(last.x - origin.x) < 2 && abs(last.y - origin.y) < 2 { return }
        lastSavedOrigin = origin
        SettingsDatabase.set(String(format: "%.1f,%.1f", origin.x, origin.y), forKey: Self.positionKey)
    }

    private static func defaultOrigin() -> NSPoint {
        let visible = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSPoint(x: visible.maxX - panelSize.width - margin, y: visible.minY + margin)
    }

    private static func savedOrigin() -> NSPoint? {
        guard let raw = SettingsDatabase.string(forKey: positionKey) else { return nil }
        let parts = raw.split(separator: ",")
        guard parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]) else { return nil }
        return NSPoint(x: x, y: y)
    }

    /// Keeps a restored position usable even if displays were disconnected:
    /// the badge must overlap a visible screen area, otherwise fall back to the
    /// default bottom-right position.
    private static func validOrigin(_ origin: NSPoint?) -> NSPoint? {
        guard let origin else { return nil }
        let frame = NSRect(origin: origin, size: panelSize)
        let screen = NSScreen.screens.first { $0.frame.intersects(frame.insetBy(dx: panelSize.width / 3, dy: panelSize.height / 3)) }
        guard let visible = screen?.visibleFrame else { return nil }
        return NSPoint(
            x: min(max(origin.x, visible.minX), visible.maxX - panelSize.width),
            y: min(max(origin.y, visible.minY), visible.maxY - panelSize.height)
        )
    }
}

/// Transparent container that owns mouse input for the borderless panel:
/// drag anywhere to move the badge across the screen, double-click to bring the
/// main app window forward.
private final class FloatingAgentDragView: NSView {
    private let onBringForward: () -> Void

    init(onBringForward: @escaping () -> Void) {
        self.onBringForward = onBringForward
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        return bounds.contains(local) ? self : nil
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            onBringForward()
            return
        }
        window?.performDrag(with: event)
    }
}

private struct FloatingAgentBadge: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let breathe = reduceMotion ? 1.0 : 1.0 + 0.035 * sin(time * 2.0 * .pi / 1.8)
            let ringTurn = reduceMotion ? 0.0 : (time.truncatingRemainder(dividingBy: 4.0) / 4.0) * 360.0
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.17, green: 0.22, blue: 0.38), Color(red: 0.07, green: 0.10, blue: 0.19)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 56, height: 56)
                    .overlay(
                        Circle().stroke(
                            AngularGradient(
                                colors: [
                                    Color(red: 0.45, green: 0.78, blue: 1.0),
                                    Color(red: 0.68, green: 0.55, blue: 1.0),
                                    Color(red: 0.45, green: 0.78, blue: 1.0)
                                ],
                                center: .center,
                                angle: .degrees(ringTurn)
                            ),
                            lineWidth: 2.2
                        )
                    )
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
                    .shadow(color: Color(red: 0.35, green: 0.60, blue: 1.0).opacity(0.35), radius: 9, x: 0, y: 3)
                AgentIcon(active: true, size: 24, overrideColor: Color(red: 0.70, green: 0.86, blue: 1.0))
            }
            .scaleEffect(breathe)
        }
        .frame(width: 72, height: 72)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
