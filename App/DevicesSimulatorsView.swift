import SwiftUI
import AppKit

/// Single-window Devices & Simulators utility: inspect simulators and paired
/// devices, boot/shut down/erase simulators, manage installed apps and stream
/// live simulator console logs without opening Xcode or Terminal.
@MainActor
struct DevicesSimulatorsView: View {
    private enum DeviceFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case booted = "Booted"
        case physical = "Physical Devices"

        var id: String { rawValue }
    }

    private enum Confirmation: Identifiable {
        case erase(ManagedSimulator)
        case uninstall(InstalledSimulatorApp, ManagedSimulator)
        case removePhysical(ManagedPhysicalDevice)

        var id: String {
            switch self {
            case .erase(let sim): return "erase-\(sim.udid)"
            case .uninstall(let app, let sim): return "uninstall-\(sim.udid)-\(app.bundleID)"
            case .removePhysical(let device): return "remove-\(device.udid)"
            }
        }
    }

    private let preferredBundleID: String?
    private let preferredSimulatorUDID: String?

    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale

    @State private var simulators: [ManagedSimulator] = []
    @State private var physicalDevices: [ManagedPhysicalDevice] = []
    @State private var filter: DeviceFilter = .all
    @State private var selectedSimulatorUDID: String?
    @State private var refreshing = false
    @State private var loading = true
    @State private var busyAction: String?
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var confirmation: Confirmation?

    @State private var installedApps: [InstalledSimulatorApp] = []
    @State private var selectedAppBundleID: String?
    @State private var appsLoading = false
    @State private var appsLoadToken = UUID()

    @State private var processFilter = ""
    @State private var searchText = ""
    @State private var rawLogLines: [String] = []
    @State private var logBatcher: LogLineBatcher?
    @State private var logStream: SimulatorLogStream?
    @State private var logStreaming = false
    @State private var logStartedAt: Date?
    @State private var autoFollow = true

    init(preferredBundleID: String? = nil, preferredSimulatorUDID: String? = nil) {
        self.preferredBundleID = preferredBundleID
        self.preferredSimulatorUDID = preferredSimulatorUDID
    }

    private var isDemo: Bool { ProcessInfo.processInfo.environment["IOSBA_DEMO_DEVICES"] == "1" }
    private var projectBundleID: String? { isDemo ? "com.example.PulseNotes" : preferredBundleID }
    private var canvas: Color { appTheme.canvas(for: appearance) }
    private var selectedSimulator: ManagedSimulator? { simulators.first(where: { $0.udid == selectedSimulatorUDID }) }
    private var selectedApp: InstalledSimulatorApp? { installedApps.first(where: { $0.bundleID == selectedAppBundleID }) }
    private var isSelectedSimulatorBooted: Bool { selectedSimulator?.isBooted ?? false }

    private var displayedSimulators: [ManagedSimulator] {
        switch filter {
        case .booted: return simulators.filter(\.isBooted)
        case .physical: return []
        case .all: return simulators
        }
    }

    private var displayedPhysicalDevices: [ManagedPhysicalDevice] {
        switch filter {
        case .physical, .all: return physicalDevices
        case .booted: return []
        }
    }

    private var visibleLogLines: [String] {
        rawLogLines.filter { DeviceLogFilter.matches($0, searchText: searchText) }
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            VStack(spacing: 12) {
                devicesCard
                    .frame(height: 348)
                HStack(alignment: .top, spacing: 12) {
                    appsCard
                        .frame(width: 390)
                    logCard
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(canvas)
        .task {
            if isDemo {
                seedDemoData()
            } else {
                await reloadDevices(initial: true)
            }
        }
        .onDisappear {
            stopLogStream()
        }
        .onChange(of: filter) { _, _ in
            // Re-read the device list when switching filters so a simulator that
            // was booted or stopped in Simulator / Device Hub shows up in Booted
            // (or disappears from it) without pressing Refresh first.
            guard !isDemo, !loading, !refreshing, busyAction == nil else { return }
            Task { await reloadDevices() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            // Returning from Simulator or Device Hub should reflect devices that
            // were booted or stopped outside this window.
            guard !isDemo, !loading, !refreshing, busyAction == nil, !logStreaming else { return }
            Task { await reloadDevices() }
        }
        .alert(item: $confirmation) { item in
            switch item {
            case .erase(let sim):
                return Alert(
                    title: Text("Erase \(sim.name)?"),
                    message: Text("This shuts the simulator down if needed and permanently erases all of its content, settings and installed apps. Other simulators are not touched. This cannot be undone."),
                    primaryButton: .destructive(Text("Erase Content & Settings")) { eraseSimulator(sim) },
                    secondaryButton: .cancel()
                )
            case .uninstall(let app, let sim):
                return Alert(
                    title: Text("Uninstall \(app.name)?"),
                    message: Text("This removes \(app.name) (\(app.bundleID)) from \(sim.name) and deletes its app data. Reinstall it to get a clean app state and refresh SpringBoard icon caches. This cannot be undone."),
                    primaryButton: .destructive(Text("Uninstall")) { uninstallApp(app, from: sim) },
                    secondaryButton: .cancel()
                )
            case .removePhysical(let device):
                return Alert(
                    title: Text("Remove \(device.name)?"),
                    message: Text("This removes the pairing record for \(device.name) from this Mac using xcrun devicectl manage unpair. It does not erase the device itself. Reconnect and trust it to pair again later. Use this when a stale or unavailable device keeps appearing in the list."),
                    primaryButton: .destructive(Text("Remove Device")) { removePhysicalDevice(device) },
                    secondaryButton: .cancel()
                )
            }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(appAccent.opacity(0.14))
                Image(systemName: "iphone.gen3")
                    .font(.system(size: 19 * appFontScale, weight: .semibold))
                    .foregroundStyle(appAccent)
            }
            .frame(width: 44, height: 44)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Devices & Simulators").appFont(.title2, weight: .bold).foregroundStyle(appAccent)
                Text("Inspect simulators and paired devices, boot or erase them, manage installed apps and follow live console logs.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button { AppWindows.showStartScreen() } label: { Label("Start", systemImage: "house") }
                .controlSize(.small)
                .fixedSize(horizontal: true, vertical: false)
                .help("Close Devices & Simulators and return to the Start Here screen")
            Button("Close") { AppWindows.closeWindow("devices") }
                .keyboardShortcut(.cancelAction)
                .help("Close Devices & Simulators (Esc)")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 13)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if refreshing || loading { ProgressView().controlSize(.small) }
            if let errorMessage {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).appFont(.caption)
                Text(errorMessage).appFont(.caption).foregroundStyle(.orange).lineLimit(2).help(errorMessage)
                Button { self.errorMessage = nil } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .help("Dismiss message")
            } else {
                Image(systemName: "info.circle").foregroundStyle(.secondary).appFont(.caption)
                Text(statusMessage ?? "Ready.").appFont(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 8)
            Text("\(simulators.count) simulators · \(physicalDevices.count) paired device\(physicalDevices.count == 1 ? "" : "s")")
                .appFont(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    // MARK: - Devices card

    private var devicesCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Label("Simulators & Paired Devices", systemImage: "desktopcomputer")
                    .appFont(.headline, weight: .semibold)
                Spacer(minLength: 8)
                Picker("Filter", selection: $filter) {
                    ForEach(DeviceFilter.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)
                .tint(appTheme.accentColor)
                .labelsHidden()
                .frame(width: 310)
                .controlSize(.small)
                .help("Show all devices, only booted simulators, or only paired physical devices")
                Button {
                    Task { await reloadDevices() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .controlSize(.small)
                .disabled(refreshing || busyAction != nil || logStreaming)
                .help("Run xcrun simctl list devices and xcrun devicectl list devices again")
            }
            Divider().opacity(0.5)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if loading || (refreshing && displayedSimulators.isEmpty && displayedPhysicalDevices.isEmpty) {
                        HStack(spacing: 7) {
                            ProgressView().controlSize(.small)
                            Text("Looking for simulators and paired devices…").appFont(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 16)
                    }
                    if !displayedSimulators.isEmpty {
                        sectionLabel("iOS SIMULATORS · \(displayedSimulators.count)")
                        ForEach(displayedSimulators) { sim in
                            simulatorRow(sim)
                        }
                    }
                    if !displayedPhysicalDevices.isEmpty {
                        sectionLabel("PAIRED PHYSICAL DEVICES · \(displayedPhysicalDevices.count)")
                        ForEach(displayedPhysicalDevices) { device in
                            physicalDeviceRow(device)
                        }
                    }
                    if !loading && !refreshing && displayedSimulators.isEmpty && displayedPhysicalDevices.isEmpty {
                        emptyDevicesMessage
                    }
                }
            }
            .frame(maxHeight: .infinity)
            // A new identity per filter resets the scroll offset to the top.
            // Without this, switching from All (scrolled down to the physical
            // device rows) to Physical Devices kept the old deep offset and the
            // shorter list appeared blank.
            .id(filter)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08)))
    }

    private var emptyDevicesMessage: some View {
        let text: String
        switch filter {
        case .booted: text = "No simulators are booted. Switch to All and press Boot on one, or open a project and build for Simulator."
        case .physical: text = "No paired physical iPhones or iPads were found. Connect and trust a device, enable Developer Mode, then press Refresh."
        case .all: text = "No available iOS Simulators were found. Install an iOS Simulator runtime in Xcode › Settings › Components."
        }
        return HStack(alignment: .top, spacing: 8) {
            Image(systemName: "info.circle").foregroundStyle(.secondary).appFont(.caption)
            Text(text).appFont(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 10)
    }

    private func sectionLabel(_ text: String) -> some View {
        Text(text)
            .appFont(.caption2, weight: .semibold)
            .foregroundStyle(.tertiary)
            .padding(.top, 2)
    }

    private func simulatorRow(_ sim: ManagedSimulator) -> some View {
        let selected = sim.udid == selectedSimulatorUDID
        let busy = busyAction != nil && busyAction?.hasSuffix(sim.udid) == true
        return HStack(spacing: 9) {
            Circle()
                .fill(sim.isBooted ? Color.green : Color.secondary.opacity(0.45))
                .frame(width: 8, height: 8)
                .accessibilityLabel(sim.isBooted ? "Booted" : "Shut down")
            Button { selectSimulator(sim) } label: {
                HStack(spacing: 8) {
                    Image(systemName: sim.isiPhone ? "iphone" : "ipad")
                        .font(.system(size: 14 * appFontScale, weight: .medium))
                        .foregroundStyle(selected ? appAccent : Color.secondary)
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(sim.name)
                            .appFont(.callout, weight: selected ? .semibold : .medium)
                            .lineLimit(1)
                        HStack(spacing: 5) {
                            Text(sim.runtime)
                            Text("·")
                            Text(sim.udidSuffix)
                                .monospaced()
                        }
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Select \(sim.name) to list its installed apps and stream its logs")
            .accessibilityLabel("\(sim.name), \(sim.runtime), \(sim.isBooted ? "booted" : "shutdown"), \(sim.udid)")

            Text(sim.isBooted ? "Booted" : "Shutdown")
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(sim.isBooted ? Color.green : Color.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background((sim.isBooted ? Color.green : Color.secondary).opacity(0.12), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)

            simulatorActionButtons(sim, busy: busy)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            selected ? appAccent.opacity(0.10) : Color.primary.opacity(0.025),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(selected ? appAccent.opacity(0.35) : Color.primary.opacity(0.06))
        )
    }

    @ViewBuilder
    private func simulatorActionButtons(_ sim: ManagedSimulator, busy: Bool) -> some View {
        HStack(spacing: 5) {
            if busy {
                ProgressView().controlSize(.small).frame(width: 20)
            }
            if sim.isBooted {
                Button("Shutdown") { shutdownSimulator(sim) }
                    .buttonStyle(.bordered)
                    .tint(appAccent)
                    .controlSize(.small)
                    .disabled(busyAction != nil)
                    .help("Shut down \(sim.name) (xcrun simctl shutdown)")
                Button("Screenshot") { captureScreenshot(sim) }
                    .buttonStyle(.bordered)
                    .tint(appAccent)
                    .controlSize(.small)
                    .disabled(busyAction != nil)
                    .help("Save a PNG screenshot of \(sim.name) to ~/Downloads/iOS Build Assistant/Screenshots and reveal it in Finder")
                Button("App Data") { revealAppData(sim) }
                    .buttonStyle(.bordered)
                    .tint(appAccent)
                    .controlSize(.small)
                    .disabled(busyAction != nil)
                    .help("Open the selected app's sandbox data container on this simulator in Finder")
            } else {
                Button("Boot") { bootSimulator(sim) }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .disabled(busyAction != nil)
                    .help("Boot \(sim.name) and open it in Simulator / Device Hub")
            }
            Button("Erase…") { confirmation = .erase(sim) }
                .buttonStyle(.bordered)
                .tint(appAccent)
                .controlSize(.small)
                .disabled(busyAction != nil)
                .help("Shut down if needed and erase all content and settings on \(sim.name) (xcrun simctl erase)")
        }
    }

    private func physicalDeviceRow(_ device: ManagedPhysicalDevice) -> some View {
        HStack(spacing: 9) {
            Circle()
                .fill(device.isConnected ? Color.green : Color.orange)
                .frame(width: 8, height: 8)
                .accessibilityLabel(device.connectionStatus)
            Image(systemName: device.deviceType == "iPad" ? "ipad" : "iphone")
                .font(.system(size: 14 * appFontScale, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name).appFont(.callout, weight: .medium).lineLimit(1)
                HStack(spacing: 5) {
                    Text(device.modelLabel)
                    Text("·")
                    Text(device.udidSuffix).monospaced()
                }
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(device.connectionStatus)
                .appFont(.caption2, weight: .semibold)
                .foregroundStyle(device.isConnected ? Color.green : Color.orange)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background((device.isConnected ? Color.green : Color.orange).opacity(0.12), in: Capsule())
                .fixedSize(horizontal: true, vertical: false)
            Button("Remove…") { confirmation = .removePhysical(device) }
                .buttonStyle(.bordered)
                .tint(appAccent)
                .controlSize(.small)
                .disabled(busyAction != nil)
                .help("Remove the pairing record for this device from this Mac (xcrun devicectl manage unpair). It does not erase the device. Use this for a stale or unavailable device.")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }

    // MARK: - Installed Apps card

    private var appsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Label("Installed Apps", systemImage: "square.stack.3d.up")
                    .appFont(.headline, weight: .semibold)
                Spacer(minLength: 4)
                if let sim = selectedSimulator {
                    Text(sim.name)
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help("Installed apps on \(sim.name)")
                }
            }
            HStack(spacing: 6) {
                if let sim = selectedSimulator {
                    Text(sim.isBooted
                         ? "Select an app, then uninstall it to clear stale data or SpringBoard icon caches."
                         : "\(sim.name) is shut down. You can still list and remove its installed apps.")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Select a Simulator above to see its installed user apps.")
                        .appFont(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button("App Data") {
                    if let sim = selectedSimulator { revealAppData(sim) }
                }
                .controlSize(.small)
                .disabled(selectedSimulator == nil || selectedApp == nil || !isSelectedSimulatorBooted || busyAction != nil)
                .help("Open the selected app's sandbox data container in Finder (requires a booted Simulator and an installed app)")
            }
            Divider().opacity(0.5)
            if appsLoading {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text("Reading installed apps…").appFont(.caption).foregroundStyle(.secondary)
                }
                .padding(.vertical, 10)
                Spacer(minLength: 0)
            } else if installedApps.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Image(systemName: "shippingbox")
                        .foregroundStyle(.secondary)
                    Text("No user apps installed on this simulator. Build and install an app in Build & Install, then press Refresh.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.vertical, 12)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 5) {
                        ForEach(installedApps) { app in
                            installedAppRow(app)
                        }
                    }
                }
            }
        }
        .padding(12)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08)))
    }

    private func installedAppRow(_ app: InstalledSimulatorApp) -> some View {
        let selected = app.bundleID == selectedAppBundleID
        let isProject = projectBundleID == app.bundleID
        return HStack(spacing: 7) {
            Button {
                selectedAppBundleID = app.bundleID
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "app.fill")
                        .font(.system(size: 12 * appFontScale, weight: .medium))
                        .foregroundStyle(selected ? appAccent : Color.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(app.name).appFont(.callout, weight: selected ? .semibold : .medium).lineLimit(1)
                            if isProject {
                                Text("PROJECT")
                                    .font(.system(size: 8 * appFontScale, weight: .heavy))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(appAccent.opacity(0.16), in: Capsule())
                                    .foregroundStyle(appAccent)
                            }
                        }
                        Text(app.subtitle)
                            .appFont(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Select \(app.name) for App Data")
            Button("Uninstall") {
                if let sim = selectedSimulator { confirmation = .uninstall(app, sim) }
            }
            .buttonStyle(.bordered)
            .tint(appAccent)
            .controlSize(.small)
            .disabled(selectedSimulator == nil || busyAction != nil)
            .help("Remove \(app.name) from this simulator to clear its data or refresh its SpringBoard icon cache")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(selected ? appAccent.opacity(0.10) : Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(selected ? appAccent.opacity(0.32) : Color.primary.opacity(0.05)))
    }

    // MARK: - Live Log card

    private var logCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Label("Live Log Stream", systemImage: "terminal")
                    .appFont(.headline, weight: .semibold)
                logStatusPill
                Spacer(minLength: 4)
                Toggle("Follow", isOn: $autoFollow)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
                    .help("Automatically scroll to the newest log line")
                Button("Clear") { rawLogLines.removeAll() }
                    .controlSize(.small)
                    .disabled(rawLogLines.isEmpty)
                    .help("Clear the console lines")
                Button("Copy") { copyLogs() }
                    .controlSize(.small)
                    .disabled(visibleLogLines.isEmpty)
                    .help("Copy the visible log lines to the clipboard")
            }
            HStack(spacing: 6) {
                TextField("Process / Bundle ID", text: $processFilter)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .disabled(logStreaming)
                    .help("Optional unified-log predicate filter: process name (for example MyApp) or bundle ID (for example com.example.MyApp). Stop the stream to change it.")
                TextField("Search text", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .help("Client-side filter over incoming lines. Multiple words must all match; matching is case-insensitive.")
                if logStreaming {
                    Button("Stop Stream") {
                        stopLogStream()
                        statusMessage = "Log stream stopped."
                    }
                    .controlSize(.small)
                    .help("Terminate the log stream process")
                } else {
                    Button {
                        startLogStream()
                    } label: {
                        Label("Start Stream", systemImage: "play.fill")
                    }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .tint(Color.accentColor)
                    .disabled(!isSelectedSimulatorBooted)
                    .help(isSelectedSimulatorBooted ? "Run xcrun simctl spawn <udid> log stream --style compact" : "Boot and select a simulator first")
                }
            }
            logConsole
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.primary.opacity(0.08)))
    }

    private var logStatusPill: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(logStreaming ? Color.green : Color.secondary.opacity(0.6))
                .frame(width: 6, height: 6)
            Text(logStreaming ? "LIVE" : "IDLE")
                .font(.system(size: 8.5 * appFontScale, weight: .heavy))
                .foregroundStyle(logStreaming ? Color.green : Color.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background((logStreaming ? Color.green : Color.secondary).opacity(0.12), in: Capsule())
        .accessibilityLabel(logStreaming ? "Log stream live" : "Log stream idle")
    }

    private var logConsole: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if visibleLogLines.isEmpty {
                        Text(emptyLogPlaceholder)
                            .font(.system(size: 11 * appFontScale, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.72))
                            .padding(6)
                    } else {
                        ForEach(Array(visibleLogLines.enumerated()), id: \.offset) { index, line in
                            Text(line)
                                .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                                .foregroundStyle(logLineColor(line))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .id(index)
                        }
                    }
                }
                .padding(8)
            }
            .background(Color(red: 0.067, green: 0.090, blue: 0.122))
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.08)))
            .onChange(of: visibleLogLines.count) { _, count in
                guard autoFollow, count > 0 else { return }
                withAnimation(.linear(duration: 0.08)) {
                    proxy.scrollTo(count - 1, anchor: .bottom)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityLabel("Live simulator log output")
    }

    private var emptyLogPlaceholder: String {
        if let sim = selectedSimulator {
            if !sim.isBooted { return "\(sim.name) is shut down. Select a booted simulator to stream unified logs." }
            if !rawLogLines.isEmpty { return "No log lines match “\(searchText)”. Clear or change Search text." }
            return "Press Start Stream to follow unified logs from \(sim.name).\nOptional: filter by Process / Bundle ID on the simulator side, then search text in the console."
        }
        return "Select a booted simulator above, then press Start Stream."
    }

    private func logLineColor(_ line: String) -> Color {
        let lower = line.lowercased()
        if lower.contains(" error") || lower.contains("fault") || lower.contains("fatal") {
            return Color(red: 1.0, green: 0.63, blue: 0.55)
        }
        if lower.contains(" warn") || lower.contains("warning") {
            return Color(red: 1.0, green: 0.82, blue: 0.48)
        }
        if lower.contains("pulsenotes") || lower.contains("springboard") {
            return Color(red: 0.72, green: 0.88, blue: 1.0)
        }
        return Color.white.opacity(0.82)
    }

    // MARK: - Loading and selection

    @MainActor
    private func reloadDevices(initial: Bool = false) async {
        if refreshing && !initial { return }
        refreshing = true
        var problems: [String] = []
        do {
            simulators = try await Task.detached(priority: .userInitiated) { try DeviceManager.loadSimulators() }.value
        } catch {
            problems.append("Simulators: \(error.localizedDescription)")
        }
        do {
            physicalDevices = try await Task.detached(priority: .userInitiated) { try DeviceManager.loadPhysicalDevices() }.value
        } catch {
            problems.append("Paired devices: \(error.localizedDescription)")
        }

        let previous = selectedSimulatorUDID
        let nextUDID: String?
        if let previous, simulators.contains(where: { $0.udid == previous }) {
            nextUDID = previous
        } else if let preferred = preferredSimulatorUDID, simulators.contains(where: { $0.udid == preferred }) {
            nextUDID = preferred
        } else if let booted = simulators.first(where: \.isBooted) {
            nextUDID = booted.udid
        } else {
            nextUDID = simulators.first?.udid
        }
        if nextUDID != previous {
            stopLogStream()
            rawLogLines = []
            selectedSimulatorUDID = nextUDID
            selectedAppBundleID = nil
        }
        if let nextUDID {
            await loadInstalledApps(for: nextUDID)
        } else {
            installedApps = []
            selectedAppBundleID = nil
        }
        loading = false
        refreshing = false
        if problems.isEmpty {
            if initial || statusMessage == nil {
                statusMessage = "\(simulators.count) simulator\(simulators.count == 1 ? "" : "s") · \(physicalDevices.count) paired device\(physicalDevices.count == 1 ? "" : "s")"
            }
        } else {
            errorMessage = problems.joined(separator: "\n")
        }
    }

    private func selectSimulator(_ sim: ManagedSimulator) {
        guard selectedSimulatorUDID != sim.udid else { return }
        stopLogStream()
        rawLogLines = []
        selectedSimulatorUDID = sim.udid
        selectedAppBundleID = nil
        Task { await loadInstalledApps(for: sim.udid) }
    }

    @MainActor
    private func loadInstalledApps(for udid: String) async {
        appsLoading = true
        let token = UUID()
        appsLoadToken = token
        let apps = await Task.detached(priority: .userInitiated) {
            DeviceManager.installedApps(udid: udid)
        }.value
        guard appsLoadToken == token, selectedSimulatorUDID == udid else { return }
        installedApps = apps
        if let preferred = projectBundleID, apps.contains(where: { $0.bundleID == preferred }) {
            selectedAppBundleID = preferred
        } else if let current = selectedAppBundleID, apps.contains(where: { $0.bundleID == current }) {
            selectedAppBundleID = current
        } else {
            selectedAppBundleID = apps.first?.bundleID
        }
        appsLoading = false
    }

    // MARK: - Simulator actions

    private func bootSimulator(_ sim: ManagedSimulator) {
        guard busyAction == nil else { return }
        busyAction = "boot-\(sim.udid)"
        errorMessage = nil
        statusMessage = "Booting \(sim.name)…"
        Task {
            do {
                try await Task.detached(priority: .userInitiated) { try DeviceManager.boot(udid: sim.udid) }.value
                statusMessage = "Booted \(sim.name) and opened its Simulator window."
                await reloadDevices()
            } catch {
                errorMessage = "Could not boot \(sim.name): \(error.localizedDescription)"
            }
            busyAction = nil
        }
    }

    private func shutdownSimulator(_ sim: ManagedSimulator) {
        guard busyAction == nil else { return }
        busyAction = "shutdown-\(sim.udid)"
        errorMessage = nil
        statusMessage = "Shutting down \(sim.name)…"
        Task {
            do {
                if selectedSimulatorUDID == sim.udid { stopLogStream() }
                try await Task.detached(priority: .userInitiated) { try DeviceManager.shutdown(udid: sim.udid) }.value
                statusMessage = "Shut down \(sim.name)."
                await reloadDevices()
            } catch {
                errorMessage = "Could not shut down \(sim.name): \(error.localizedDescription)"
            }
            busyAction = nil
        }
    }

    private func eraseSimulator(_ sim: ManagedSimulator) {
        guard busyAction == nil else { return }
        busyAction = "erase-\(sim.udid)"
        errorMessage = nil
        statusMessage = "Erasing \(sim.name)…"
        Task {
            do {
                if selectedSimulatorUDID == sim.udid {
                    stopLogStream()
                    rawLogLines = []
                }
                try await Task.detached(priority: .userInitiated) {
                    try DeviceManager.erase(udid: sim.udid, wasBooted: sim.isBooted)
                }.value
                statusMessage = "Erased \(sim.name) — content, settings and installed apps were reset."
                await reloadDevices()
            } catch {
                errorMessage = "Could not erase \(sim.name): \(error.localizedDescription)"
            }
            busyAction = nil
        }
    }

    private func removePhysicalDevice(_ device: ManagedPhysicalDevice) {
        guard busyAction == nil else { return }
        busyAction = "unpair-\(device.udid)"
        errorMessage = nil
        statusMessage = "Removing \(device.name) from paired devices…"
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try DeviceManager.removePhysicalDevice(udid: device.udid)
                }.value
                statusMessage = "Removed \(device.name) from this Mac's paired devices. It was not erased."
                await reloadDevices()
            } catch {
                errorMessage = "Could not remove \(device.name): \(error.localizedDescription)"
            }
            busyAction = nil
        }
    }

    private func uninstallApp(_ app: InstalledSimulatorApp, from sim: ManagedSimulator) {
        guard busyAction == nil else { return }
        busyAction = "uninstall-\(sim.udid)-\(app.bundleID)"
        errorMessage = nil
        statusMessage = "Uninstalling \(app.name) from \(sim.name)…"
        Task {
            do {
                try await Task.detached(priority: .userInitiated) {
                    try DeviceManager.uninstall(udid: sim.udid, bundleID: app.bundleID)
                }.value
                statusMessage = "Uninstalled \(app.name) from \(sim.name). Reinstall the app to refresh its state and SpringBoard icon."
                await loadInstalledApps(for: sim.udid)
            } catch {
                errorMessage = "Could not uninstall \(app.name): \(error.localizedDescription)"
            }
            busyAction = nil
        }
    }

    private func captureScreenshot(_ sim: ManagedSimulator) {
        guard busyAction == nil else { return }
        busyAction = "screenshot-\(sim.udid)"
        errorMessage = nil
        statusMessage = "Capturing screenshot of \(sim.name)…"
        let folder = DeviceManager.screenshotOutputFolder()
        Task {
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try SimulatorQuickActions.screenshot(udid: sim.udid, outputFolder: folder)
                }.value
                statusMessage = "Screenshot saved: \(url.lastPathComponent)"
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                errorMessage = "Could not capture a screenshot: \(error.localizedDescription)"
            }
            busyAction = nil
        }
    }

    private func revealAppData(_ sim: ManagedSimulator) {
        guard busyAction == nil else { return }
        guard let bundle = appDataBundleID(for: sim), !bundle.isEmpty else {
            errorMessage = "Select an installed app in Installed Apps first, then try App Data again."
            return
        }
        busyAction = "appdata-\(sim.udid)"
        errorMessage = nil
        statusMessage = "Opening app data for \(bundle) on \(sim.name)…"
        Task {
            do {
                let url = try await Task.detached(priority: .userInitiated) {
                    try SimulatorQuickActions.dataContainerURL(udid: sim.udid, bundleID: bundle)
                }.value
                statusMessage = "Opened app data for \(bundle)."
                NSWorkspace.shared.open(url)
            } catch {
                errorMessage = "Could not open app data: \(error.localizedDescription)"
            }
            busyAction = nil
        }
    }

    private func appDataBundleID(for sim: ManagedSimulator) -> String? {
        if selectedSimulatorUDID == sim.udid,
           let selected = selectedAppBundleID,
           installedApps.contains(where: { $0.bundleID == selected }) {
            return selected
        }
        if let preferred = projectBundleID, !preferred.isEmpty { return preferred }
        if selectedSimulatorUDID == sim.udid { return installedApps.first?.bundleID }
        return nil
    }

    // MARK: - Log stream

    private func startLogStream() {
        guard let sim = selectedSimulator else {
            errorMessage = "Select a simulator before starting the live log stream."
            return
        }
        guard sim.isBooted else {
            errorMessage = "Boot \(sim.name) first — live logs need a booted simulator."
            return
        }
        stopLogStream()
        errorMessage = nil
        rawLogLines = []
        logStreaming = true
        logStartedAt = Date()
        statusMessage = "Streaming unified logs from \(sim.name)…"
        let batcher = LogLineBatcher()
        batcher.onFlush = { batch in appendLogLines(batch) }
        logBatcher = batcher
        let stream = SimulatorLogStream(
            udid: sim.udid,
            processFilter: processFilter,
            onLine: { line in
                batcher.append(line)
            },
            onExit: { status in
                handleLogStreamExit(status)
            }
        )
        if let stream {
            logStream = stream
        } else {
            logStreaming = false
            logStartedAt = nil
            errorMessage = "Could not start the live log stream for \(sim.name)."
        }
    }

    private func stopLogStream() {
        logStream?.stop()
        logStream = nil
        logBatcher?.cancel()
        logBatcher = nil
        logStreaming = false
        logStartedAt = nil
    }

    private func appendLogLines(_ lines: [String]) {
        guard !lines.isEmpty else { return }
        rawLogLines.append(contentsOf: lines)
        if rawLogLines.count > 2500 {
            rawLogLines.removeFirst(rawLogLines.count - 2500)
        }
    }

    private func handleLogStreamExit(_ status: Int32) {
        guard logStreaming else { return }
        logBatcher?.flushNow()
        logBatcher = nil
        logStreaming = false
        logStream = nil
        logStartedAt = nil
        statusMessage = status == 0 ? "Log stream ended." : "Log stream ended (exit \(status))."
    }

    private func copyLogs() {
        let lines = visibleLogLines
        guard !lines.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(lines.joined(separator: "\n"), forType: .string)
        statusMessage = "Copied \(lines.count) log line\(lines.count == 1 ? "" : "s") to the clipboard."
    }

    // MARK: - Demo fixture (screenshots and UI preview)

    private func seedDemoData() {
        let first = ManagedSimulator(udid: "DEMO-SIM-PHONE-0001", name: "PulseNotes iPhone", runtime: "iOS 27.2", state: "Booted")
        let second = ManagedSimulator(udid: "DEMO-SIM-IPAD-0002", name: "PulseNotes iPad", runtime: "iOS 27.2", state: "Shutdown")
        let third = ManagedSimulator(udid: "DEMO-SIM-SE-0003", name: "iPhone SE (3rd generation)", runtime: "iOS 26.5", state: "Shutdown")
        simulators = [first, second, third]
        physicalDevices = [
            ManagedPhysicalDevice(udid: "DEMO-DEVICE-000001", name: "Example iPhone", deviceType: "iPhone", osVersion: "27.3", connectionStatus: "Connected · USB", isConnected: true, tunnelState: "connected", transportType: "wired"),
            ManagedPhysicalDevice(udid: "DEMO-DEVICE-000002", name: "Example iPad", deviceType: "iPad", osVersion: "27.3", connectionStatus: "Paired · Wi-Fi", isConnected: false, tunnelState: "disconnected", transportType: "localNetwork")
        ]
        selectedSimulatorUDID = first.udid
        installedApps = [
            InstalledSimulatorApp(bundleID: "com.example.PulseNotes", name: "PulseNotes", version: "0.2.0", bundlePath: "/Simulator/PulseNotes.app"),
            InstalledSimulatorApp(bundleID: "com.example.HabitTracker", name: "Habit Tracker", version: "1.0.0", bundlePath: "/Simulator/HabitTracker.app")
        ]
        selectedAppBundleID = "com.example.PulseNotes"
        rawLogLines = [
            "2026-12-22 14:32:08.114000+0100 PulseNotes[4218:9a21] App launched — PulseNotes 0.2.0 (build 3)",
            "2026-12-22 14:32:08.182000+0100 PulseNotes[4218:9a21] Store loaded 12 notes from SwiftData",
            "2026-12-22 14:32:08.310000+0100 SpringBoard[72:5b10] Registering app icon com.example.PulseNotes",
            "2026-12-22 14:32:08.411000+0100 PulseNotes[4218:9a21] Warning: cache miss for tag index — rebuilding",
            "2026-12-22 14:32:08.510000+0100 PulseNotes[4218:9a21] Search index ready with 12 notes",
            "2026-12-22 14:32:08.561000+0100 PulseNotes[4218:9a21] Error: preview thumbnail request failed (not fatal)"
        ]
        statusMessage = "Demo data — synthetic simulators, paired devices and sample log lines."
        loading = false
    }
}


/// Coalesces high-rate unified-log lines into small batches so SwiftUI updates
/// the console a few times per second instead of once per line.
final class LogLineBatcher: @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [String] = []
    private var scheduled = false
    var onFlush: (([String]) -> Void)?

    func append(_ line: String) {
        lock.lock()
        pending.append(line)
        let shouldSchedule = !scheduled
        if shouldSchedule { scheduled = true }
        lock.unlock()
        if shouldSchedule {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(0.12 * 1_000_000_000))
                self?.flush()
            }
        }
    }

    func flushNow() {
        flush()
    }

    private func flush() {
        lock.lock()
        let batch = pending
        pending.removeAll(keepingCapacity: true)
        scheduled = false
        lock.unlock()
        guard !batch.isEmpty else { return }
        let callback = onFlush
        Task { @MainActor in

            callback?(batch)
        }
    }

    func cancel() {
        lock.lock()
        pending.removeAll(keepingCapacity: true)
        scheduled = false
        lock.unlock()
    }
}
