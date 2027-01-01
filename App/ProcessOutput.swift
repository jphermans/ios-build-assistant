import Foundation

/// Runs a short-lived tool subprocess (version probes, arch checks) and
/// captures its combined stdout/stderr.
///
/// Two guarantees the previous inline helpers lacked:
/// 1. The pipe is drained concurrently with the poll loop, so a child that
///    writes more than the ~64 KB pipe buffer cannot block forever and get
///    misreported as "not found".
/// 2. Timeouts escalate SIGTERM → 1 s grace → SIGKILL (the same escalation
///    the build-cancellation path uses), so a stubborn child is never leaked.
enum ProcessOutput {
    static func run(
        executable: String,
        arguments: [String],
        timeout: TimeInterval = 10,
        environment: [String: String]? = nil
    ) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        if let environment { process.environment = environment }
        do { try process.run() } catch {
            AppLog.tools.error("Could not launch \(executable, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return nil
        }

        var collected = Data()
        let drainLock = NSLock()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
            } else {
                drainLock.lock()
                collected.append(chunk)
                drainLock.unlock()
            }
        }

        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        pipe.fileHandleForReading.readabilityHandler = nil
        if process.isRunning {
            AppLog.tools.error("Tool probe timed out after \(Int(timeout), privacy: .public)s and was killed: \(executable, privacy: .public) \(arguments, privacy: .public)")
            terminate(process)
            return nil
        }
        process.waitUntilExit()
        // The write end is closed now, so this never blocks; it flushes any
        // tail bytes the concurrent reader had not picked up yet.
        collected.append(pipe.fileHandleForReading.readDataToEndOfFile())
        drainLock.lock()
        let data = collected
        drainLock.unlock()
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func terminate(_ process: Process) {
        process.terminate()
        let grace = Date().addingTimeInterval(1.0)
        while process.isRunning && Date() < grace {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            kill(process.processIdentifier, SIGKILL)
        }
        process.waitUntilExit()
    }
}
