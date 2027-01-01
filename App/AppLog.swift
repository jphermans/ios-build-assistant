import Foundation
import os

/// Unified logging for the whole app. Everything written here lands in the
/// system log and is viewable in Console.app (subsystem filter
/// `io.jphsystems.iosbuildassistant`) or via `log show`, without spamming
/// stdout — the app's own UI keeps its user-facing diagnostics; these
/// categories are for field debugging and crash triage.
///
/// Usage: `AppLog.build.info("…")`, `AppLog.agent.error("…")`.
/// Never log secrets or tokens — redaction-safe placeholders only.
enum AppLog {
    static let subsystem = "io.jphsystems.iosbuildassistant"

    /// General app lifecycle: startup, settings, migrations.
    static let general = Logger(subsystem: subsystem, category: "general")
    /// AI agent requests, external agents, bridges and SSE streams.
    static let agent = Logger(subsystem: subsystem, category: "agent")
    /// Build pipeline: xcodegen, xcodebuild, device install, cancellation.
    static let build = Logger(subsystem: subsystem, category: "build")
    /// Subprocess tool probes (node, npm, rustc, lipo, …).
    static let tools = Logger(subsystem: subsystem, category: "tools")
    /// SQLite persistence, backups and sync.
    static let store = Logger(subsystem: subsystem, category: "store")
    /// Devices and simulators.
    static let devices = Logger(subsystem: subsystem, category: "devices")
    /// Publishing: GitHub, App Store Connect, website.
    static let publish = Logger(subsystem: subsystem, category: "publish")
}
