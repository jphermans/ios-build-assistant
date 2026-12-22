import AppKit

/// Modal approval sheet used when the built-in agent calls a workspace tool
/// that can create, overwrite, move or delete files.
enum AgentToolApprovalPrompt {
    @MainActor
    static func request(_ request: AgentToolApprovalRequest) -> AgentToolApprovalDecision {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Allow the AI agent to use “\(request.toolName)”?"
        var lines: [String] = []
        if !request.source.isEmpty { lines.append(request.source) }
        lines.append("Target: \(request.path)")
        lines.append("")
        lines.append(request.details)
        lines.append("")
        lines.append("Only allow this if you trust the requested change. Existing files are backed up so you can revert with Revert Last AI Edit.")
        alert.informativeText = lines.joined(separator: "\n")
        alert.addButton(withTitle: "Allow Once")
        alert.addButton(withTitle: request.alwaysAllowTitle)
        alert.addButton(withTitle: "Deny")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return .allowOnce
        case .alertSecondButtonReturn:
            return .allowAlwaysInProject
        default:
            return .deny
        }
    }
}
