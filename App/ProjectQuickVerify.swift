import Foundation

/// Fast post-edit verification: parses the changed (or all) Swift sources with
/// `swiftc -parse` right after the AI writes them and reports a one-line
/// result the UI can show, so broken syntax is caught before the next build.
enum ProjectQuickVerify {
    struct Outcome: Equatable {
        let ok: Bool
        let checked: Int
        let message: String
        let errors: [String]
    }

    static let settingKey = "agent.autoVerifyAfterEdit.v1"

    static var isEnabled: Bool {
        SettingsDatabase.bool(forKey: settingKey, default: true)
    }

    static func swiftFiles(root: URL, changed: [String] = []) -> [URL] {
        let fm = FileManager.default
        let rootURL = root.standardizedFileURL
        if !changed.isEmpty {
            let direct = changed
                .filter { $0.lowercased().hasSuffix(".swift") }
                .map { rootURL.appendingPathComponent($0).standardizedFileURL }
                .filter { fm.fileExists(atPath: $0.path) }
            if !direct.isEmpty { return direct }
        }
        guard let enumerator = fm.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        var result: [URL] = []
        for case let url as URL in enumerator {
            let path = url.path
            if url.pathExtension.lowercased() != "swift" { continue }
            if path.contains("/.build/") || path.contains("/DerivedData/") || path.contains("/.iosbuildassistant-backups/") { continue }
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { continue }
            result.append(url)
        }
        return result.sorted { $0.path < $1.path }
    }

    static func runSwiftcParse(paths: [URL], timeout: TimeInterval = 25) -> Outcome {
        guard !paths.isEmpty else {
            return Outcome(ok: true, checked: 0, message: "Auto-verify: no Swift files to check.", errors: [])
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/swiftc")
        process.arguments = ["-parse"] + paths.map(\.path)
        let errPipe = Pipe()
        let outPipe = Pipe()
        process.standardError = errPipe
        process.standardOutput = outPipe
        let finish = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in finish.signal() }
        do {
            try process.run()
        } catch {
            return Outcome(ok: false, checked: paths.count, message: "Auto-verify: could not run swiftc -parse (\(error.localizedDescription)).", errors: [])
        }
        if finish.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return Outcome(ok: false, checked: paths.count, message: "Auto-verify: swiftc -parse timed out.", errors: [])
        }
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: errData, encoding: .utf8) ?? ""
        let errors = errText
            .split(separator: "\n")
            .map(String.init)
            .filter { $0.contains("error:") }
        if errors.isEmpty && process.terminationStatus == 0 {
            return Outcome(ok: true, checked: paths.count, message: "Auto-verify: parsed \(paths.count) Swift file\(paths.count == 1 ? "" : "s") — no syntax errors.", errors: [])
        }
        let sample = errors.prefix(5).joined(separator: "\n")
        let message = "Auto-verify: \(max(errors.count, 1)) syntax issue\(errors.count == 1 ? "" : "s") after the edit — use Fix with AI or ask the agent to repair it."
        return Outcome(ok: false, checked: paths.count, message: message, errors: Array(errors.prefix(10)))
    }

    /// Runs the syntax check (when enabled) and logs a compact result. The
    /// outcome is also stored under `agent.lastAutoVerify.v1` for diagnostics.
    @discardableResult
    static func verifyAndLog(root: URL, changed: [String], log: ((String) -> Void)? = nil) -> Outcome {
        guard isEnabled else {
            return Outcome(ok: true, checked: 0, message: "Auto-verify skipped (disabled in Settings → Automation).", errors: [])
        }
        let files = swiftFiles(root: root, changed: changed)
        let outcome = runSwiftcParse(paths: files)
        log?(outcome.message)
        for line in outcome.errors.prefix(3) { log?("  " + line) }
        SettingsDatabase.set(ISO8601DateFormatter().string(from: Date()) + " · " + outcome.message, forKey: "agent.lastAutoVerify.v1")
        if !outcome.ok, let data = try? JSONEncoder().encode(outcome.errors) {
            SettingsDatabase.set(data, forKey: "agent.lastAutoVerifyErrors.v1")
        }
        return outcome
    }
}
