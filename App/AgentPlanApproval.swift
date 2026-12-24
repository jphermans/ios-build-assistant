import AppKit

struct AgentPlanApprovalRequest {
    let projectName: String
    let adapting: Bool
    let plan: [String]
    let files: [String]
}

enum AgentPlanApprovalDecision {
    case approve
    case cancel
}

/// Modal plan approval gate shown after the coding agent returns its plan and
/// files, before any project file is written or changed.
enum AgentPlanApprovalPrompt {
    @MainActor
    static func request(_ request: AgentPlanApprovalRequest) -> AgentPlanApprovalDecision {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = request.adapting
            ? "Approve the plan to change “\(request.projectName)”?"
            : "Approve the plan for “\(request.projectName)”?"
        var lines: [String] = []
        if request.plan.isEmpty {
            lines.append("The agent did not return a <plan> block.")
        } else {
            lines.append("Agent plan:")
            lines.append(contentsOf: request.plan.map { "  • \($0)" })
        }
        lines.append("")
        lines.append(request.files.isEmpty
            ? "No files are listed."
            : "Files the agent will write/update (\(request.files.count)):")
        lines.append(contentsOf: request.files.prefix(12).map { "  • \($0)" })
        if request.files.count > 12 { lines.append("  … and \(request.files.count - 12) more") }
        lines.append("")
        lines.append("Approve writes these files. Cancel discards the generated result and writes nothing — your prompt stays editable so you can adjust it and try again.")
        alert.informativeText = lines.joined(separator: "\n")
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 220))
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        text.string = lines.joined(separator: "\n")
        text.textContainerInset = NSSize(width: 8, height: 8)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 220))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: request.adapting ? "Approve & Apply Changes" : "Approve & Write Files")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn ? .approve : .cancel
    }
}
