import Foundation
import Darwin

/// Cooperative cancellation for a running build. Every child process the
/// pipeline starts registers here, so pressing Stop — or quitting the app —
/// terminates xcodebuild, cargo and the other tools instead of leaving them
/// running in the background.
final class BuildCancellation: @unchecked Sendable {
    /// Message of the `BuildError` thrown when the user stops a build.
    static let cancelledMessage = "Build cancelled by the user."

    private let lock = NSLock()
    private var cancelled = false
    private var processes: [Process] = []

    init() {
        BuildProcessRegistry.shared.add(self)
    }

    deinit {
        BuildProcessRegistry.shared.remove(self)
    }

    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return cancelled
    }

    /// Registers a spawned process. When the build was already cancelled the
    /// process is terminated straight away.
    func register(_ process: Process) {
        lock.lock()
        let alreadyCancelled = cancelled
        if !alreadyCancelled { processes.append(process) }
        lock.unlock()
        if alreadyCancelled { BuildCancellation.terminate(process) }
    }

    func unregister(_ process: Process) {
        lock.lock()
        processes.removeAll { $0 === process }
        lock.unlock()
    }

    /// Marks the build cancelled and terminates every registered process.
    func cancel() {
        lock.lock()
        if cancelled { lock.unlock(); return }
        cancelled = true
        let running = processes
        lock.unlock()
        for process in running { BuildCancellation.terminate(process) }
    }

    /// Throws `BuildError` when the user stopped the build so the pipeline
    /// unwinds at the next stage boundary.
    func check() throws {
        if isCancelled { throw BuildError(BuildCancellation.cancelledMessage) }
    }

    /// True for the error a stopped build throws.
    static func isCancellation(_ error: Error) -> Bool {
        (error as? BuildError)?.message == cancelledMessage
    }

    /// Sends SIGTERM to the process and its descendants and escalates to
    /// SIGKILL one second later when they are still alive — xcodebuild can
    /// ignore SIGTERM while linking, and shell-script build phases (SwiftLint,
    /// codegen, sleep, …) are children of xcodebuild that would otherwise
    /// survive the stop.
    static func terminate(_ process: Process) {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        let descendants = descendantPIDs(of: pid)
        process.terminate()
        for child in descendants { kill(child, SIGTERM) }
        Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: UInt64((1.0) * 1_000_000_000))

            if process.isRunning, pid > 0 { kill(pid, SIGKILL) }
            for child in descendants where child > 0 {
                if kill(child, 0) == 0 { kill(child, SIGKILL) }
            }
        }
    }

    /// Every descendant PID of `pid`, found breadth-first with `pgrep -P`.
    /// Must be called before the parent is terminated: once xcodebuild exits
    /// its children are reparented to launchd and can no longer be traced.
    static func descendantPIDs(of pid: Int32) -> [Int32] {
        guard pid > 0 else { return [] }
        var result: [Int32] = []
        var frontier: [Int32] = [pid]
        var visited = Set<Int32>([pid])
        while let current = frontier.popLast() {
            guard let output = toolOutput("/usr/bin/pgrep", ["-P", String(current)]) else { continue }
            for token in output.split(whereSeparator: { $0.isWhitespace || $0.isNewline }) {
                guard let child = Int32(token), child > 0, visited.insert(child).inserted else { continue }
                result.append(child)
                frontier.append(child)
            }
        }
        return result
    }

    private static func toolOutput(_ tool: String, _ args: [String]) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = args
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self)
    }
}

/// Tracks the live `BuildCancellation` tokens so quitting the app terminates
/// every build child process before the window closes.
final class BuildProcessRegistry: @unchecked Sendable {
    static let shared = BuildProcessRegistry()

    private let lock = NSLock()
    private var tokens: [ObjectIdentifier: BuildCancellation] = [:]

    private init() {}

    func add(_ token: BuildCancellation) {
        lock.lock()
        tokens[ObjectIdentifier(token)] = token
        lock.unlock()
    }

    func remove(_ token: BuildCancellation) {
        lock.lock()
        tokens.removeValue(forKey: ObjectIdentifier(token))
        lock.unlock()
    }

    var activeCount: Int {
        lock.lock(); defer { lock.unlock() }
        return tokens.count
    }

    /// Cancels every running build, used when the app is about to quit.
    func cancelAll() {
        lock.lock()
        let active = Array(tokens.values)
        lock.unlock()
        for token in active { token.cancel() }
    }
}
