import AppKit

enum AgentPlanPolicy {
    static let planOnlyKey = "agent.planOnly.v1"

    static var planOnly: Bool {
        get { SettingsDatabase.bool(forKey: planOnlyKey, default: false) }
        set { SettingsDatabase.set(newValue, forKey: planOnlyKey) }
    }
}

struct AgentPlanApprovalRequest {
    let projectName: String
    let adapting: Bool
    let plan: [String]
    let files: [String]
}

enum AgentPlanApprovalDecision {
    case approve(plan: [String])
    case planOnly(plan: [String])
    case cancel
}

/// Modal plan approval gate shown after the coding agent returns its plan and
/// files, before any project file is written or changed. The plan text is
/// editable: changes are saved for verification and appear in the log.
enum AgentPlanApprovalPrompt {
    static func parsePlanText(_ text: String, fallback: [String]) -> [String] {
        let lines = text.components(separatedBy: .newlines)
            .map { line -> String in
                var value = line.trimmingCharacters(in: .whitespacesAndNewlines)
                for prefix in ["• ", "- ", "* "] {
                    while value.hasPrefix(prefix) { value = String(value.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces) }
                }
                if let dot = value.firstIndex(of: "."), value[..<dot].allSatisfy({ $0.isNumber }) {
                    value = String(value[value.index(after: dot)...]).trimmingCharacters(in: .whitespaces)
                }
                return value
            }
            .filter { !$0.isEmpty }
        return lines.isEmpty ? fallback : lines
    }

    @MainActor
    static func request(_ request: AgentPlanApprovalRequest) -> AgentPlanApprovalDecision {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = request.adapting
            ? "Approve the plan to change “\(request.projectName)”?"
            : "Approve the plan for “\(request.projectName)”?"
        var info = request.files.isEmpty
            ? "No files are listed."
            : "Files the agent will write/update (\(request.files.count)):\n"
        info += request.files.prefix(10).map { "  • \($0)" }.joined(separator: "\n")
        if request.files.count > 10 { info += "\n  … and \(request.files.count - 10) more" }
        info += "\n\nYou can edit the plan below before approving. Approve writes these files; Plan Only shows/keeps the edited plan without writing anything; Cancel discards the result and writes nothing."
        alert.informativeText = info
        let planText = request.plan.isEmpty ? "(The agent did not return a <plan> block — add notes here if you want.)" : request.plan.map { "• \($0)" }.joined(separator: "\n")
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 190))
        text.isEditable = true
        text.isSelectable = true
        text.drawsBackground = false
        text.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        text.string = planText
        text.textContainerInset = NSSize(width: 8, height: 8)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 520, height: 190))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = text
        alert.accessoryView = scroll
        alert.addButton(withTitle: request.adapting ? "Approve & Apply Changes" : "Approve & Write Files")
        alert.addButton(withTitle: "Plan Only — Don't Write")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        let edited = parsePlanText(text.string, fallback: request.plan)
        switch response {
        case .alertFirstButtonReturn: return .approve(plan: edited)
        case .alertSecondButtonReturn: return .planOnly(plan: edited)
        default: return .cancel
        }
    }
}
