import SwiftUI
import AppKit

extension Notification.Name {
    static let returnToStartScreen = Notification.Name("io.jphsystems.IOSBuildAssistant.returnToStartScreen")
}

enum AppPage: Equatable {
    case newProject
    case settings
    case help
    case about
    case devices
    case kanban
}

/// Single-window router: every helper page (New Project, App/AI Settings, Help and
/// About) appears over the main window instead of opening extra windows, so
/// Command-Tab always shows one iOS Build Assistant window and the Builder state
/// stays alive behind the page.
@MainActor final class AppRouter: ObservableObject {
    static let shared = AppRouter()

    @Published var page: AppPage?
    /// Existing project handed to New Project's Adapt mode (from Build & Install or New Project).
    @Published var adaptProjectURL: URL?
    /// Optional Simulator screenshot handed to Edit with AI as its Reference Image.
    @Published var adaptReferenceImageURL: URL?
    /// True when the hand-off should land on the Change step with the AI change request focused.
    @Published var adaptFocusPrompt = false
    /// Optional prefilled change request (for example failing unit-test diagnostics).
    @Published var adaptInitialPrompt: String?
    /// When AI/App Settings is opened from New Project, closing Settings returns
    /// to the still-mounted New Project draft.
    @Published var settingsReturnPage: AppPage?
    @Published var settingsTab: SettingsTab = .app
    /// Loaded project details handed to Devices & Simulators for pre-selection.
    @Published var devicesPreferredBundleID: String?
    @Published var devicesPreferredSimulatorUDID: String?
    /// Loaded project handed to the per-project Kanban board (Advanced mode).
    @Published var kanbanProjectURL: URL?
    /// ⌘K command palette overlay.
    @Published var showingCommandPalette = false

    private init() {}

    func toggleCommandPalette() {
        showingCommandPalette.toggle()
    }

    func openHelp(topic: String? = nil) {
        showHelp()
        if let topic {
            NotificationCenter.default.post(name: .helpOpenTopic, object: topic)
        }
    }

    var showsNewProject: Bool {
        page == .newProject || (page == .settings && settingsReturnPage == .newProject)
    }

    func showNewProject() {
        adaptProjectURL = nil
        adaptReferenceImageURL = nil
        adaptFocusPrompt = false
        adaptInitialPrompt = nil
        page = .newProject
        settingsReturnPage = nil
    }

    func showAdaptProject(url: URL, referenceImageURL: URL? = nil, initialPrompt: String? = nil, focusPrompt: Bool = false) {
        adaptProjectURL = url
        adaptReferenceImageURL = referenceImageURL
        adaptInitialPrompt = initialPrompt
        adaptFocusPrompt = focusPrompt
        page = .newProject
        settingsReturnPage = nil
    }

    func showSettings(tab: SettingsTab) {
        settingsTab = tab
        if page == .settings {
            NotificationCenter.default.post(name: .settingsTabRequested, object: tab.rawValue)
            return
        }
        settingsReturnPage = page == .newProject ? .newProject : nil
        page = .settings
        NotificationCenter.default.post(name: .settingsTabRequested, object: tab.rawValue)
    }

    func showHelp() {
        // Help is a separate window so it can be read beside the running
        // Build & Install / New Project page without covering it.
        HelpWindowController.shared.show()
    }

    func showAbout() {
        page = .about
        settingsReturnPage = nil
    }

    func showDevicesSimulators(preferredBundleID: String? = nil, preferredSimulatorUDID: String? = nil) {
        devicesPreferredBundleID = preferredBundleID
        devicesPreferredSimulatorUDID = preferredSimulatorUDID
        page = .devices
        settingsReturnPage = nil
    }

    /// Opens the per-project Kanban board over the Builder window (Advanced only).
    func showKanban(projectURL: URL) {
        kanbanProjectURL = projectURL
        page = .kanban
        settingsReturnPage = nil
    }

    /// Closes any overlay page and asks Build & Install to unload the current
    /// project so the Start Here hub is shown again. Project files in SQLite
    /// and on disk are untouched.
    func goToStartScreen() {
        adaptProjectURL = nil
        adaptReferenceImageURL = nil
        adaptInitialPrompt = nil
        adaptFocusPrompt = false
        settingsReturnPage = nil
        page = nil
        HelpWindowController.shared.close()
        NotificationCenter.default.post(name: .returnToStartScreen, object: nil)
    }

    func closeCurrentPage() {
        switch page {
        case .settings: close("settings")
        case .newProject: close("newProject")
        case .help: close("help")
        case .about: close("about")
        case .devices: close("devices")
        case .kanban: close("kanban")
        case nil: break
        }
    }

    func close(_ id: String) {
        switch id {
        case "settings":
            if let returnPage = settingsReturnPage {
                settingsReturnPage = nil
                page = returnPage
            } else {
                page = nil
            }
        case "newProject":
            settingsReturnPage = nil
            adaptProjectURL = nil
            adaptReferenceImageURL = nil
            adaptInitialPrompt = nil
            adaptFocusPrompt = false
            if page == .newProject { page = nil }
        case "help":
            if page == .help { page = nil }
            HelpWindowController.shared.close()
        case "about":
            if page == .about { page = nil }
        case "devices":
            if page == .devices { page = nil }
        case "kanban":
            kanbanProjectURL = nil
            if page == .kanban { page = nil }
        default:
            page = nil
        }
    }
}

@MainActor struct AppRootView: View {
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var backgroundCenter = BackgroundSessionCenter.shared
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme

    private var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    var body: some View {
        ZStack {
            BuilderView()
                .opacity(router.page == nil ? 1 : 0)
                .allowsHitTesting(router.page == nil)
                .accessibilityHidden(router.page != nil)

            if router.showsNewProject {
                NewProjectView()
                    .opacity(router.page == .newProject ? 1 : 0)
                    .allowsHitTesting(router.page == .newProject)
                    .accessibilityHidden(router.page != .newProject)
            }

            if router.page == .settings {
                SettingsView(initialTab: router.settingsTab)
            }

            if router.page == .help {
                HelpView()
            }

            if router.page == .about {
                ZStack {
                    canvas
                    AboutView()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(canvas)
            }

            if router.page == .devices {
                DevicesSimulatorsView(
                    preferredBundleID: router.devicesPreferredBundleID,
                    preferredSimulatorUDID: router.devicesPreferredSimulatorUDID
                )
            }

            if router.page == .kanban, let kanbanURL = router.kanbanProjectURL {
                KanbanBoardView(project: kanbanURL) {
                    AppRouter.shared.close("kanban")
                }
            }
        }
        .frame(width: AppWindowMetrics.width, height: AppWindowMetrics.height)
        .background(canvas)
        .background(WindowSizeLock())
        .frameworkInstallFloatingBar()
        .onAppear {
            MenuBarAgentIconController.shared.start()
            backgroundCenter.configure()
            AgentAutomationScheduler.shared.start()
            // Demo/verification hook: pin the floating install bar at a sample
            // state so its layout can be screenshotted (`--demo-install-progress`).
            if CommandLine.arguments.contains("--demo-install-progress") {
                FrameworkInstallCenter.shared.begin(frameworkID: FrameworkSupport.tauriID)
                FrameworkInstallCenter.shared.update(FrameworkInstallProgress(
                    fraction: 0.62,
                    phase: "Building tauri-cli from source (183 crates)…",
                    frameworkID: FrameworkSupport.tauriID
                ))
            }
        }
        .sheet(item: $backgroundCenter.presentedSession) { session in
            BackgroundSessionResultSheet(session: session)
        }
        .overlay {
            if router.showingCommandPalette {
                ZStack {
                    Color.black.opacity(0.28)
                        .ignoresSafeArea()
                        .onTapGesture { router.showingCommandPalette = false }
                    CommandPaletteView(isPresented: $router.showingCommandPalette)
                        .padding(.top, 90)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                }
                .transition(.opacity)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleCommandPalette)) { _ in
            router.toggleCommandPalette()
        }
        .onReceive(NotificationCenter.default.publisher(for: .openUpdateAvailable)) { _ in
            // Update banner is rendered by BuilderView; nothing else to do here.
        }
    }
}

/// Keeps the single main window at exactly one content size for every page and
/// restores the standard opaque title bar after switching between Builder and
/// overlay pages (Help / About) while a build or AI task is running. It never
/// changes the window's styleMask or removes its title bar chrome, because
/// that made content slide under the title when returning to a running build.
private struct WindowSizeLock: NSViewRepresentable {
    private static let delays: [Double] = [0.0, 0.08, 0.2, 0.45, 0.9]

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        schedule(view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        schedule(nsView)
    }

    private func schedule(_ view: NSView) {
        for delay in Self.delays {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64((delay) * 1_000_000_000))

                apply(to: view.window)
            }
        }
    }

    private func apply(to window: NSWindow?) {
        guard let window else { return }
        let size = NSSize(width: AppWindowMetrics.width, height: AppWindowMetrics.height)
        // Restore normal title bar presentation. About used to call
        // .ignoresSafeArea() and older code stripped styleMask/toolbar; both
        // could leave the title bar drawn over the Build & Install header.
        if window.titleVisibility != .visible {
            window.titleVisibility = .visible
        }
        if window.titlebarAppearsTransparent {
            window.titlebarAppearsTransparent = false
        }
        if window.styleMask.contains(.fullSizeContentView) {
            window.styleMask.remove(.fullSizeContentView)
        }
        window.contentMinSize = size
        window.contentMaxSize = size
        let current = window.contentRect(forFrameRect: window.frame).size
        if abs(current.width - size.width) > 0.5 || abs(current.height - size.height) > 0.5 {
            window.setContentSize(size)
            window.contentView?.needsLayout = true
            window.contentView?.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
        }
    }
}
