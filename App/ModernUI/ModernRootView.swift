import SwiftUI
import AppKit

/// The modern UI shell (modern-ui branch). One resizable window with a
/// sidebar workspace around the unchanged engine: models, agent, pipeline,
/// project store and the feature pages themselves stay exactly as they are —
/// only the chrome around them is new, in a single neutral light/dark theme
/// with the system accent (no theme colours).
///
/// The Builder (Build & Install) stays mounted at all times, exactly like the
/// classic root: a running build or AI task survives every page switch.
@MainActor
struct ModernRootView: View {
    @ObservedObject private var router = AppRouter.shared
    @ObservedObject private var backgroundCenter = BackgroundSessionCenter.shared
    @Environment(\.colorScheme) private var systemScheme
    /// Appearance drives the whole window directly on every click. The
    /// `--modern-appearance dark|light|auto` launch argument overrides the
    /// stored choice once, for testing and screenshots.
    @State private var appearance = ModernRootView.initialAppearance()

    static func initialAppearance() -> ModernAppearance {
        if let index = CommandLine.arguments.firstIndex(of: "--modern-appearance"),
           index + 1 < CommandLine.arguments.count {
            let raw = CommandLine.arguments[index + 1]
            if let forced = ModernAppearance(rawValue: raw.capitalized) { return forced }
            if raw.lowercased() == "system" { return .system }
        }
        return ModernAppearanceStore.load()
    }

    private var scheme: ColorScheme { appearance.colorScheme ?? systemScheme }
    private var canvas: Color { ModernTheme.canvas(for: scheme) }

    var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sidebar
                .navigationSplitViewColumnWidth(min: 228, ideal: 246, max: 320)
        } detail: {
            detail
        }
        .frame(minWidth: 1080, minHeight: 680)
        // React directly: the chosen scheme is injected into the whole subtree
        // (every embedded page recolors immediately) and pushed onto the
        // NSWindow so the title bar, materials and popovers follow too.
        .environment(\.colorScheme, scheme)
        .preferredColorScheme(appearance.colorScheme)
        .background(ModernWindowAppearance(scheme: scheme))
        // Neutral palette for every embedded page: the midnight canvases are
        // exactly the neutral dark-slate / gray-blue pair, and the accent is
        // the system accent — theme colours no longer reach the modern UI.
        .environment(\.appTheme, .midnight)
        .environment(\.appAccent, Color.accentColor)
        .tint(Color.accentColor)
        .background { ModernTheme.canvasBackground(for: scheme) }
        .frameworkInstallFloatingBar()
        .onAppear {
            MenuBarAgentIconController.shared.start()
            backgroundCenter.configure()
            AgentAutomationScheduler.shared.start()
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
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("iOS Build Assistant")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(Color.primary)
                    Text("Version \(AppWindows.marketingVersion) (\(AppWindows.buildNumber))")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.secondary)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 16)
            .padding(.bottom, 14)
            .accessibilityElement(children: .combine)

            sidebarButton("Start Here", icon: "hammer.fill", selected: router.page == nil && router.kanbanProjectURL == nil) {
                if router.page != nil { router.closeCurrentPage() }
            }
            sidebarButton("New Project", icon: "plus.rectangle.on.folder.fill", selected: router.page == .newProject) {
                router.showNewProject()
            }
            sidebarButton("Settings", icon: "gearshape.fill", selected: router.page == .settings) {
                router.showSettings(tab: router.settingsTab == .app ? .app : router.settingsTab)
            }
            sidebarButton("Devices & Simulators", icon: "iphone.gen3.radiowaves.left.and.right", selected: router.page == .devices) {
                router.showDevicesSimulators()
            }
            if router.page == .kanban, router.kanbanProjectURL != nil {
                sidebarButton("Kanban Board", icon: "square.grid.3x3.square.fill", selected: true) {
                    // The Kanban board belongs to its project; closing it
                    // returns to the Builder.
                    router.close("kanban")
                }
            }
            sidebarButton("Help Center", icon: "questionmark.circle.fill", selected: false) {
                AppWindows.showHelp()
            }
            sidebarButton("About", icon: "info.circle.fill", selected: router.page == .about) {
                router.showAbout()
            }

            Spacer(minLength: 8)

            VStack(alignment: .leading, spacing: 6) {
                Text("APPEARANCE")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 6)
                Picker("Appearance", selection: $appearance) {
                    ForEach(ModernAppearance.allCases) { value in
                        Text(value.rawValue).tag(value)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 4)
                .onChange(of: appearance) { value in
                    ModernAppearanceStore.save(value)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { ModernTheme.panelBackground(for: scheme) }
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(ModernTheme.hairline(for: scheme))
                .frame(width: 1)
        }
    }

    private func sidebarButton(_ title: String, icon: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .frame(width: 20)
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                Text(title)
                    .font(.system(size: 13.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Color.primary : Color.secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                selected
                    ? Color.primary.opacity(0.09)
                    : Color.clear,
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: Detail

    /// Keep-alive page mounting, exactly like the classic root: BuilderView
    /// never unmounts, so builds, AI tasks and the loaded project survive
    /// every sidebar switch; the overlay pages mount only while shown.
    private var detail: some View {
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

            if router.page == .devices {
                DevicesSimulatorsView(
                    preferredBundleID: router.devicesPreferredBundleID,
                    preferredSimulatorUDID: router.devicesPreferredSimulatorUDID
                )
            }

            if router.page == .about {
                ScrollView {
                    AboutView()
                        .padding(.vertical, 18)
                }
                .background { ModernTheme.canvasBackground(for: scheme) }
            }

            if router.page == .kanban, let kanbanURL = router.kanbanProjectURL {
                KanbanBoardView(project: kanbanURL) {
                    AppRouter.shared.close("kanban")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { ModernTheme.canvasBackground(for: scheme) }
    }
}

/// Pushes the chosen scheme onto the hosting NSWindow — the title bar,
/// materials and AppKit popovers follow Light/Dark/Auto immediately instead
/// of waiting for SwiftUI's preference round-trip.
private struct ModernWindowAppearance: NSViewRepresentable {
    let scheme: ColorScheme

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { Self.apply(scheme, to: view.window) }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        Self.apply(scheme, to: view.window)
    }

    private static func apply(_ scheme: ColorScheme, to window: NSWindow?) {
        guard let window else { return }
        let name: NSAppearance.Name = scheme == .dark ? .darkAqua : .aqua
        if window.appearance?.name != name {
            window.appearance = NSAppearance(named: name)
        }
    }
}
