import Foundation

/// A bootable iOS/iPadOS Simulator shown in Devices & Simulators.
struct ManagedSimulator: Identifiable, Equatable, Hashable {
    let udid: String
    let name: String
    /// Display runtime such as "iOS 27.2".
    let runtime: String
    /// simctl state, for example "Booted" or "Shutdown".
    let state: String

    var id: String { udid }
    var isBooted: Bool { state.caseInsensitiveCompare("Booted") == .orderedSame }
    var udidSuffix: String { String(udid.suffix(6)) }
    var isiPhone: Bool { name.localizedCaseInsensitiveContains("ipad") == false }
}

/// A paired physical iPhone/iPad discovered through `xcrun devicectl list devices`.
struct ManagedPhysicalDevice: Identifiable, Equatable, Hashable {
    let udid: String
    let name: String
    /// "iPhone" or "iPad".
    let deviceType: String
    let osVersion: String
    let connectionStatus: String
    let isConnected: Bool
    let tunnelState: String
    let transportType: String

    var id: String { udid }
    var udidSuffix: String { String(udid.suffix(6)) }
    var modelLabel: String { osVersion.isEmpty ? deviceType : "\(deviceType) · iOS \(osVersion)" }
}

/// A user-facing app installed in a Simulator's bundle container.
struct InstalledSimulatorApp: Identifiable, Equatable, Hashable {
    let bundleID: String
    let name: String
    let version: String
    let bundlePath: String

    var id: String { bundleID }
    var subtitle: String { version.isEmpty ? bundleID : "\(bundleID) · \(version)" }
}

/// Client-side search filter for streamed unified log lines.
enum DeviceLogFilter {
    /// Case-insensitive match where every whitespace-separated token in
    /// `searchText` must appear in the line. An empty query matches everything.
    static func matches(_ line: String, searchText: String) -> Bool {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return query.split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
            .allSatisfy { line.localizedCaseInsensitiveContains($0) }
    }
}

enum DeviceManagerError: LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

/// Wraps `xcrun simctl` / `xcrun devicectl` for the Devices & Simulators view.
/// All command argument builders and JSON parsers are pure and testable without
/// booting a simulator or touching a real device.
enum DeviceManager {
    static let simulatorListCommand = ["simctl", "list", "devices", "available", "-j"]

    // MARK: - Command construction

    static func simulatorListArguments() -> [String] { simulatorListCommand }

    static func bootArguments(udid: String) -> [String] {
        ["simctl", "boot", udid]
    }

    static func shutdownArguments(udid: String) -> [String] {
        ["simctl", "shutdown", udid]
    }

    static func eraseArguments(udid: String) -> [String] {
        ["simctl", "erase", udid]
    }

    static func uninstallArguments(udid: String, bundleID: String) -> [String] {
        ["simctl", "uninstall", udid, bundleID]
    }

    static func listAppsArguments(udid: String) -> [String] {
        ["simctl", "listapps", udid]
    }

    /// `xcrun devicectl manage unpair` removes the pairing record for a paired
    /// physical device from this Mac without erasing the device.
    static func unpairArguments(udid: String) -> [String] {
        ["devicectl", "manage", "unpair", "--device", udid]
    }

    /// Builds the `log stream` command. A non-empty Process / Bundle ID filter
    /// becomes a log predicate matching the process name, its image path or its
    /// subsystem (which is where reverse-DNS bundle identifiers usually appear).
    static func logStreamArguments(udid: String, processFilter: String = "") -> [String] {
        var args = ["simctl", "spawn", udid, "log", "stream", "--style", "compact"]
        let filter = processFilter.trimmingCharacters(in: .whitespacesAndNewlines)
        if !filter.isEmpty {
            let escaped = filter
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            args += [
                "--predicate",
                "process == \"\(escaped)\" OR processImagePath CONTAINS[c] \"\(escaped)\" OR subsystem CONTAINS[c] \"\(escaped)\""
            ]
        }
        return args
    }

    /// Replaces anything unsafe in a process filter and returns the predicate
    /// string for display/tests.
    static func logPredicate(processFilter: String) -> String? {
        guard let predicateIndex = logStreamArguments(udid: "UDID", processFilter: processFilter).firstIndex(of: "--predicate") else { return nil }
        let args = logStreamArguments(udid: "UDID", processFilter: processFilter)
        let next = args.index(after: predicateIndex)
        return next < args.endIndex ? args[next] : nil
    }

    // MARK: - Parsing

    private static func jsonObject(_ data: Data) throws -> [String: Any] {
        let start = data.firstIndex(of: 123) ?? data.startIndex
        let end = data.lastIndex(of: 125) ?? data.endIndex
        guard start < end,
              let root = try JSONSerialization.jsonObject(with: Data(data[start...end])) as? [String: Any] else {
            throw DeviceManagerError.message("Could not read the simulator or device list JSON.")
        }
        return root
    }

    /// Converts a CoreSimulator runtime identifier into a readable label.
    /// `com.apple.CoreSimulator.SimRuntime.iOS-27-2-iPhone19-4` → `iOS 27.2`.
    /// Non-iOS runtimes return nil (Devices & Simulators focuses on iOS/iPadOS).
    static func runtimeDisplay(for identifier: String) -> String? {
        let marker = "SimRuntime."
        let tail = identifier.contains(marker) ? String(identifier.components(separatedBy: marker).last ?? identifier) : identifier
        let parts = tail.split(separator: "-").map(String.init)
        guard let platform = parts.first, platform.caseInsensitiveCompare("iOS") == .orderedSame else { return nil }
        let numbers = parts.dropFirst().prefix(2).filter { Int($0) != nil }
        return numbers.isEmpty ? "iOS" : "iOS \(numbers.joined(separator: "."))"
    }

    /// Parses `xcrun simctl list devices available -j` into simulators with
    /// boot state and a readable iOS runtime.
    static func parseSimulators(from data: Data) throws -> [ManagedSimulator] {
        let root = try jsonObject(data)
        let groups = root["devices"] as? [String: [[String: Any]]] ?? [:]
        var result: [ManagedSimulator] = []
        for (runtimeID, entries) in groups {
            guard let runtime = runtimeDisplay(for: runtimeID) else { continue }
            for item in entries {
                if let available = item["isAvailable"] as? Bool, available == false { continue }
                guard let udid = item["udid"] as? String, let name = item["name"] as? String else { continue }
                let state = item["state"] as? String ?? "Shutdown"
                result.append(ManagedSimulator(udid: udid, name: name, runtime: runtime, state: state))
            }
        }
        return result.sorted { lhs, rhs in
            if lhs.isBooted != rhs.isBooted { return lhs.isBooted }
            let runtimeOrder = lhs.runtime.localizedStandardCompare(rhs.runtime)
            if runtimeOrder != .orderedSame { return runtimeOrder == .orderedDescending }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    private static func transportLabel(_ transport: String) -> String {
        switch transport.lowercased() {
        case "wired": return "USB"
        case "localnetwork": return "Wi-Fi"
        case "": return ""
        default: return transport
        }
    }

    static func connectionStatus(tunnelState: String, transportType: String) -> String {
        switch tunnelState.lowercased() {
        case "connected":
            let label = transportLabel(transportType)
            return label.isEmpty ? "Connected" : "Connected · \(label)"
        case "disconnected":
            let label = transportLabel(transportType)
            return label.isEmpty ? "Paired · offline" : "Paired · \(label)"
        case "unavailable":
            return "Paired · not connected"
        case "":
            return "Paired"
        default:
            return "Paired · \(tunnelState)"
        }
    }

    /// Parses `xcrun devicectl list devices --json-output` into paired physical
    /// iPhones and iPads, including their connection status.
    static func parsePhysicalDevices(from data: Data) -> [ManagedPhysicalDevice] {
        guard let root = try? jsonObject(data),
              let entries = (root["result"] as? [String: Any])?["devices"] as? [[String: Any]] else { return [] }
        var result: [ManagedPhysicalDevice] = []
        for item in entries {
            let hardware = item["hardwareProperties"] as? [String: Any] ?? [:]
            let connection = item["connectionProperties"] as? [String: Any] ?? [:]
            let details = item["deviceProperties"] as? [String: Any] ?? [:]
            guard hardware["reality"] as? String == "physical",
                  let deviceType = hardware["deviceType"] as? String,
                  ["iPhone", "iPad"].contains(deviceType),
                  connection["pairingState"] as? String == "paired",
                  let udid = item["identifier"] as? String else { continue }
            let tunnel = connection["tunnelState"] as? String ?? ""
            let transport = connection["transportType"] as? String ?? ""
            let status = connectionStatus(tunnelState: tunnel, transportType: transport)
            result.append(ManagedPhysicalDevice(
                udid: udid,
                name: details["name"] as? String ?? "Paired \(deviceType)",
                deviceType: deviceType,
                osVersion: details["osVersionNumber"] as? String ?? "",
                connectionStatus: status,
                isConnected: tunnel.lowercased() == "connected",
                tunnelState: tunnel,
                transportType: transport
            ))
        }
        return result.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Installed apps

    static var defaultSimulatorDevicesRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Developer/CoreSimulator/Devices", isDirectory: true)
    }

    /// Parses an app bundle's Info.plist. System (com.apple.*) bundles are
    /// ignored so the list only contains user-facing apps.
    static func parseInstalledApp(infoPlistData: Data, bundlePath: String) -> InstalledSimulatorApp? {
        guard let plist = try? PropertyListSerialization.propertyList(from: infoPlistData, format: nil) as? [String: Any],
              let bundleID = plist["CFBundleIdentifier"] as? String,
              !bundleID.isEmpty,
              !bundleID.hasPrefix("com.apple.") else { return nil }
        let fallbackName = URL(fileURLWithPath: bundlePath).deletingPathExtension().lastPathComponent
        let name = (plist["CFBundleDisplayName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? (plist["CFBundleName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            ?? fallbackName
        let version = plist["CFBundleShortVersionString"] as? String
            ?? plist["CFBundleVersion"] as? String
            ?? ""
        return InstalledSimulatorApp(bundleID: bundleID, name: name, version: version, bundlePath: bundlePath)
    }

    /// Scans `~/Library/Developer/CoreSimulator/Devices/<udid>/data/Containers/
    /// Bundle/Application` for user apps. Works for booted and shut-down
    /// simulators and never requires launching the simulator.
    static func installedApps(udid: String, devicesRoot: URL? = nil) -> [InstalledSimulatorApp] {
        let fm = FileManager.default
        let root = devicesRoot ?? defaultSimulatorDevicesRoot
        let applicationRoot = root
            .appendingPathComponent(udid, isDirectory: true)
            .appendingPathComponent("data/Containers/Bundle/Application", isDirectory: true)
        guard let containers = try? fm.contentsOfDirectory(at: applicationRoot, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) else {
            return []
        }
        var found: [String: InstalledSimulatorApp] = [:]
        for container in containers {
            var candidates = [container]
            if container.pathExtension.lowercased() != "app",
               let children = try? fm.contentsOfDirectory(at: container, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                candidates = children.filter { $0.pathExtension.lowercased() == "app" }
            }
            for appBundle in candidates where appBundle.pathExtension.lowercased() == "app" {
                let plistURL = appBundle.appendingPathComponent("Info.plist")
                guard let data = try? Data(contentsOf: plistURL),
                      let app = parseInstalledApp(infoPlistData: data, bundlePath: appBundle.path) else { continue }
                found[app.bundleID] = app
            }
        }
        return found.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Running commands

    @discardableResult
    static func runSimctl(_ arguments: [String], timeout: TimeInterval = 120) throws -> String {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "SDKROOT")
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        process.environment = environment
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard process.terminationStatus == 0 else {
            throw DeviceManagerError.message(text.isEmpty
                ? "xcrun \(arguments.joined(separator: " ")) failed (exit \(process.terminationStatus))."
                : text)
        }
        return text
    }

    static func loadSimulators() throws -> [ManagedSimulator] {
        let data = try runData("/usr/bin/xcrun", simulatorListArguments())  // simctl list devices available -j
        return try parseSimulators(from: data)
    }

    static func loadPhysicalDevices() throws -> [ManagedPhysicalDevice] {
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("iosba-devices-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let file = folder.appendingPathComponent("devices.json")
        _ = try runSimctl(["devicectl", "list", "devices", "--timeout", "15", "--json-output", file.path])
        guard let data = try? Data(contentsOf: file) else { return [] }
        return parsePhysicalDevices(from: data)
    }

    private static func runData(_ executable: String, _ arguments: [String]) throws -> Data {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw DeviceManagerError.message(text.isEmpty ? "\(executable) \(arguments.joined(separator: " ")) failed." : text)
        }
        return data
    }

    // MARK: - Simulator actions

    static func isAlreadyBootedMessage(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("already booted") || lower.contains("current state: booted") || lower.contains("unable to boot device because it is already booted")
    }

    static func isAlreadyShutdownMessage(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("current state: shutdown") || lower.contains("already shutdown") || lower.contains("not booted")
    }

    /// Boots the simulator (ignoring the already-booted state) and opens its GUI.
    static func boot(udid: String) throws {
        do {
            _ = try runSimctl(bootArguments(udid: udid))
        } catch {
            if !isAlreadyBootedMessage(error.localizedDescription) { throw error }
        }
        openSimulatorGUI(udid: udid)
    }

    static func shutdown(udid: String) throws {
        do {
            _ = try runSimctl(shutdownArguments(udid: udid))
        } catch {
            if !isAlreadyShutdownMessage(error.localizedDescription) { throw error }
        }
    }

    /// Shuts down a booted simulator, then erases all content and settings.
    static func erase(udid: String, wasBooted: Bool) throws {
        if wasBooted {
            do { _ = try runSimctl(shutdownArguments(udid: udid)) }
            catch {
                if !isAlreadyShutdownMessage(error.localizedDescription) { throw error }
            }
        }
        _ = try runSimctl(eraseArguments(udid: udid))
    }

    static func uninstall(udid: String, bundleID: String) throws {
        _ = try runSimctl(uninstallArguments(udid: udid, bundleID: bundleID))
    }

    /// Forgets a paired physical device that is stale or unavailable.
    static func removePhysicalDevice(udid: String) throws {
        _ = try runSimctl(unpairArguments(udid: udid))
    }

    /// Opens Simulator.app (Xcode 26-) or Device Hub (Xcode 27+) focused on the
    /// exact simulator UDID. Never treats a missing GUI as a build error.
    static func openSimulatorGUI(udid: String, log: @escaping (String) -> Void = { _ in }) {
        let fm = FileManager.default
        let developerDir = (try? runData("/usr/bin/xcode-select", ["-p"]))
            .map { String(decoding: $0, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let contents: URL? = developerDir.isEmpty ? nil : URL(fileURLWithPath: developerDir).deletingLastPathComponent()

        func open(_ arguments: [String]) -> Bool {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
            process.arguments = arguments
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { return false }
            process.waitUntilExit()
            return process.terminationStatus == 0
        }

        let simulatorApp = contents?.appendingPathComponent("Developer/Applications/Simulator.app").path ?? ""
        if !simulatorApp.isEmpty, fm.fileExists(atPath: simulatorApp) {
            if open([simulatorApp, "--args", "-CurrentDeviceUDID", udid]) { return }
            log("Simulator.app could not be opened on the selected device.\n")
        }
        let deviceHub = contents?.appendingPathComponent("Applications/DeviceHub.app").path ?? ""
        if !deviceHub.isEmpty, fm.fileExists(atPath: deviceHub) {
            if open(["devices://device/open?id=\(udid)"]) { return }
            if open([deviceHub, "--args", "-CurrentDeviceUDID", udid]) { return }
            log("Device Hub could not be opened on the selected simulator.\n")
        }
        if !open(["-a", "Simulator", "--args", "-CurrentDeviceUDID", udid]) {
            log("Simulator GUI could not be opened for \(udid).\n")
        }
    }

    /// Default folder for Screenshot quick actions in Devices & Simulators.
    static func screenshotOutputFolder() -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let folder = base.appendingPathComponent("iOS Build Assistant/Screenshots", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}

/// Live `xcrun simctl spawn <udid> log stream --style compact` process wrapper.
/// `stop()` terminates the process; it is also terminated on deinit.
final class SimulatorLogStream {
    private let process = Process()
    private let pipe = Pipe()
    private let onLine: (String) -> Void
    private let onExit: (Int32) -> Void
    private let queue = DispatchQueue(label: "io.jphsystems.ios-build-assistant.simulator-log-stream")
    private var buffer = Data()
    private var stopped = false

    init?(udid: String, processFilter: String = "", onLine: @escaping (String) -> Void, onExit: @escaping (Int32) -> Void) {
        let trimmedUDID = udid.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedUDID.isEmpty else { return nil }
        self.onLine = onLine
        self.onExit = onExit
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = DeviceManager.logStreamArguments(udid: trimmedUDID, processFilter: processFilter)
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment.removeValue(forKey: "SDKROOT")
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:" + (environment["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin")
        process.environment = environment

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else { return }
            self.queue.async { self.consume(data) }
        }
        process.terminationHandler = { [weak self] proc in
            guard let self else { return }
            self.queue.async {
                self.flushBuffer()
                let wasStopped = self.stopped
                if !wasStopped {
                    DispatchQueue.main.async { self.onExit(proc.terminationStatus) }
                }
            }
        }
        do {
            try process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return nil
        }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 10) {
            let lineData = buffer[..<newline]
            let line = String(decoding: lineData, as: UTF8.self)
            buffer.removeSubrange(...newline)
            DispatchQueue.main.async { self.onLine(line) }
        }
    }

    private func flushBuffer() {
        guard !buffer.isEmpty else { return }
        let line = String(decoding: buffer, as: UTF8.self)
        buffer.removeAll(keepingCapacity: true)
        if !line.isEmpty {
            DispatchQueue.main.async { self.onLine(line) }
        }
    }

    /// Cleanly terminates the stream. Safe to call repeatedly and on deinit.
    func stop() {
        queue.sync {
            guard !stopped else { return }
            stopped = true
            pipe.fileHandleForReading.readabilityHandler = nil
            if process.isRunning { process.terminate() }
        }
    }

    deinit {
        stop()
    }
}
