import AppKit
import CoreText
import Foundation

/// Hand-drawn Excalidraw-style vector diagrams included as visual guide pages
/// in the exported Complete Help PDF. Everything is drawn with CoreGraphics so
/// the PDF stays self-contained, searchable and crisp at any zoom level.
enum SketchColor: String {
    case yellow, blue, green, red, purple, orange, gray

    var fill: NSColor {
        switch self {
        case .yellow: return NSColor(hex: 0xFFF3BF)
        case .blue: return NSColor(hex: 0xD0EBFF)
        case .green: return NSColor(hex: 0xD3F9D8)
        case .red: return NSColor(hex: 0xFFC9C9)
        case .purple: return NSColor(hex: 0xE5DBFF)
        case .orange: return NSColor(hex: 0xFFD8A8)
        case .gray: return NSColor(hex: 0xE9ECEF)
        }
    }
}

extension NSColor {
    convenience init(hex: Int, alpha: CGFloat = 1) {
        let r = CGFloat((hex >> 16) & 0xFF) / 255
        let g = CGFloat((hex >> 8) & 0xFF) / 255
        let b = CGFloat(hex & 0xFF) / 255
        self.init(srgbRed: r, green: g, blue: b, alpha: alpha)
    }
}

enum SketchShape {
    case box
    case diamond
    case note
}

struct HelpDiagramNode {
    let id: String
    let x: CGFloat
    let y: CGFloat
    let width: CGFloat
    let height: CGFloat
    let text: String
    let color: SketchColor
    var shape: SketchShape = .box
    var fontSize: CGFloat = 9.5
    var bold: Bool = true
}

struct HelpDiagramArrow {
    let from: String
    let to: String
    var dashed: Bool = false
}

struct HelpDiagramDefinition {
    let docID: String
    let title: String
    let caption: String
    let nodes: [HelpDiagramNode]
    let arrows: [HelpDiagramArrow]
}

enum HelpDiagramCatalog {
    static let ink = NSColor(hex: 0x1E1E1E)
    static let accent = NSColor(hex: 0x1971C2)

    static func diagram(for docID: String) -> HelpDiagramDefinition? {
        all.first(where: { $0.docID == docID })
    }

    static let all: [HelpDiagramDefinition] = [
        HelpDiagramDefinition(
            docID: "backup-and-sync",
            title: "Backup & Sync across Macs",
            caption: "Export a .iosbasetup snapshot of settings.sqlite3 from this Mac and import it on another Mac, or save/load the same snapshot through iCloud Drive. Includes settings, Easy/Advanced mode, App identity, developer identity, projects, skills, MCP, external agents, automation and history. Tokens are optional and always encrypted with your passphrase.",
            nodes: [
                .init(id: "macA", x: 0.03, y: 0.06, width: 0.29, height: 0.18, text: "Mac A — your setup\nsettings.sqlite3 + projects + skills + MCP", color: .blue, fontSize: 8.4),
                .init(id: "snapshot", x: 0.36, y: 0.06, width: 0.28, height: 0.18, text: "Consistent snapshot\nSQLite backup; tokens stripped or encrypted", color: .yellow, fontSize: 8.4),
                .init(id: "transport", x: 0.69, y: 0.06, width: 0.29, height: 0.18, text: "Move the backup\n.iosbasetup file or iCloud Drive", color: .purple, fontSize: 8.4),
                .init(id: "macB", x: 0.69, y: 0.40, width: 0.29, height: 0.18, text: "Mac B — import\npreview · automatic safety backup · replace · restart", color: .green, fontSize: 8.3),
                .init(id: "secure", x: 0.36, y: 0.40, width: 0.28, height: 0.18, text: "Secrets optional\npassphrase → AES-GCM/PBKDF2; no passphrase → no tokens", color: .orange, fontSize: 8.2),
                .init(id: "notShared", x: 0.03, y: 0.40, width: 0.29, height: 0.18, text: "Not included\napp folders · Xcode tools/signing · the app DMG", color: .blue, fontSize: 8.4),
                .init(id: "note", x: 0.03, y: 0.70, width: 0.94, height: 0.18, text: "The live SQLite database is never synced directly between Macs: a snapshot prevents two computers opening the same database at once. Sync generated projects through Git/GitHub, sign into the same Apple ID in Xcode for signing, and install Xcode, XcodeGen and the app on each Mac.", color: .gray, shape: .note, fontSize: 8.4)
            ],
            arrows: []
        ),
        HelpDiagramDefinition(
            docID: "easy-and-advanced",
            title: "Easy vs Advanced setup in one app",
            caption: "One app, one shared project library and database. On first launch choose Easy (beginner) or Advanced (experienced); change it anytime in Settings → App → Setup mode. Easy hides technical controls and uses safe defaults; Advanced keeps every existing control and adds a Build tab with clean/quiet/jobs/.xcresult options. Switching never deletes settings or projects. The header always shows the current mode; Settings → App stores the organization identifier and toggles developer name/logo inclusion.",
            nodes: [
                .init(id: "chooser", x: 0.03, y: 0.06, width: 0.29, height: 0.18, text: "First launch\nPick Easy or Advanced once", color: .blue, fontSize: 8.8),
                .init(id: "easy", x: 0.36, y: 0.06, width: 0.28, height: 0.18, text: "Easy — beginner\nApp / AI / Publish · Simulator default · simple wizard", color: .green, fontSize: 8.4),
                .init(id: "advanced", x: 0.69, y: 0.06, width: 0.29, height: 0.18, text: "Advanced — experienced\nAll 10 tabs + Build: clean, quiet, jobs, .xcresult", color: .purple, fontSize: 8.4),
                .init(id: "shared", x: 0.36, y: 0.40, width: 0.28, height: 0.18, text: "Shared data\nSame projects, keys and SQLite — nothing deleted", color: .yellow, fontSize: 8.4),
                .init(id: "switch", x: 0.03, y: 0.40, width: 0.29, height: 0.18, text: "Switch anytime\nSettings → App → Setup mode", color: .orange, fontSize: 8.8),
                .init(id: "safe", x: 0.69, y: 0.40, width: 0.29, height: 0.18, text: "Safe defaults\nEasy ignores advanced tweaks; clear switch hints", color: .blue, fontSize: 8.4),
                .init(id: "note", x: 0.03, y: 0.70, width: 0.94, height: 0.18, text: "Easy hides advanced New Project drawers (Skills, MCP, capabilities, SPM, tests, plan controls), scheme picker, signing step, version bumps, History/Verify UI/Timeline, and MCP/Terminal/Skills/External Agents/Automation/Build/Tools settings. Advanced keeps every existing control unchanged.", color: .gray, shape: .note, fontSize: 8.4)
            ],
            arrows: []
        ),
        HelpDiagramDefinition(
            docID: "simulate-events",
            title: "Simulate a push or deep link reliably",
            caption: "The Simulator can be shut down after a build or its app uninstalled, which made xcrun simctl push fail with “Unable to lookup in current state: Shutdown”. Simulate Event now boots the recorded Simulator automatically, reinstalls the last built .app when needed, opens the Simulator window, and shows a short readable error instead of a raw CoreSimulator domain message.",
            nodes: [
                .init(id: "sheet", x: 0.03, y: 0.06, width: 0.29, height: 0.18, text: "Simulate Event…\nPush notification or deep link", color: .blue, fontSize: 8.7),
                .init(id: "boot", x: 0.36, y: 0.06, width: 0.28, height: 0.18, text: "Boot Simulator\nsimctl bootstatus -b (if shut down)", color: .yellow, fontSize: 8.5),
                .init(id: "install", x: 0.69, y: 0.06, width: 0.29, height: 0.18, text: "Check installed app\nreinstall last .app if missing", color: .purple, fontSize: 8.6),
                .init(id: "send", x: 0.69, y: 0.40, width: 0.29, height: 0.18, text: "Send\nsimctl push / openurl + open Simulator window", color: .green, fontSize: 8.5),
                .init(id: "error", x: 0.36, y: 0.40, width: 0.28, height: 0.18, text: "Readable error\n“Simulator was shut down…” not a domain 405 dump", color: .red, fontSize: 8.3),
                .init(id: "status", x: 0.03, y: 0.40, width: 0.29, height: 0.18, text: "Honest status bar\nerror shows a warning, not green check", color: .orange, fontSize: 8.6),
                .init(id: "note", x: 0.03, y: 0.70, width: 0.94, height: 0.18, text: "Common causes handled automatically: Simulator was closed after the build, app was deleted or the Simulator was reset. If the recorded Simulator no longer exists, build & run again to pick a valid device. Real failures show short guidance plus the first detail lines.", color: .gray, shape: .note, fontSize: 8.5)
            ],
            arrows: [
                .init(from: "sheet", to: "boot"), .init(from: "boot", to: "install"),
                .init(from: "install", to: "send"), .init(from: "send", to: "error"),
                .init(from: "error", to: "status")
            ]
        ),
        HelpDiagramDefinition(
            docID: "workflow-comforts",
            title: "Review, verify, budget and restore — 1.10.0",
            caption: "AI edits can be reviewed file by file and syntax-checked the moment they are written. Snapshots, automatic settings copies and diagnostics live in Backup & Sync; ⌘K jumps anywhere; a session budget warns or stops a run; Kanban gains WIP limits and per-card models; automations show next runs, pause globally and keep a run history.",
            nodes: [
                .init(id: "review", x: 0.03, y: 0.06, width: 0.30, height: 0.17, text: "Review changes\nper-file diff + checkboxes → Apply Selected", color: .blue, fontSize: 8.6),
                .init(id: "verify", x: 0.36, y: 0.06, width: 0.28, height: 0.17, text: "Auto-verify\nswiftc -parse result line in live output", color: .green, fontSize: 8.8),
                .init(id: "budget", x: 0.67, y: 0.06, width: 0.30, height: 0.17, text: "Session budget\nwarn at 80% · stop mode refuses next call", color: .orange, fontSize: 8.6),
                .init(id: "backup", x: 0.03, y: 0.35, width: 0.30, height: 0.18, text: "Backup & Sync tools\nBrowse snapshots · settings copies · disk cleanup · diagnostics zip", color: .purple, fontSize: 8.4),
                .init(id: "palette", x: 0.36, y: 0.35, width: 0.28, height: 0.18, text: "⌘K palette\npages, build/stop, settings tabs; ⌘R / ⌘.", color: .yellow, fontSize: 8.6),
                .init(id: "board", x: 0.67, y: 0.35, width: 0.30, height: 0.18, text: "Kanban & automations\nWIP limits · per-card model · pause all · next runs · history", color: .blue, fontSize: 8.4),
                .init(id: "ties", x: 0.03, y: 0.64, width: 0.94, height: 0.18, text: "Also new: settings filter + Expand/Collapse All + Reduce motion; terminal ↑/↓ history, read-only mode and extra env vars; compact live-log lines; build/automation/update notifications; menu bar status + Pause Automations; About links to @jphermans1966 on X; corrupt databases are moved aside and a schema version is tracked; Reset always keeps a safety copy.", color: .gray, shape: .note, fontSize: 8.6)
            ],
            arrows: [
                .init(from: "review", to: "verify"), .init(from: "verify", to: "budget"),
                .init(from: "budget", to: "palette"), .init(from: "palette", to: "board")
            ]
        ),
        HelpDiagramDefinition(
            docID: "build-scheme-log",
            title: "Building a pulled repo: app scheme & build log",
            caption: "A pulled project with a local Swift package lists package products as schemes (for example A0Core) plus the real app scheme. Build & Install now reads the .xcscheme files, prefers the scheme that builds a .app (matching the project name), and rejects library/product schemes with a clear message. Save Build Log… is available in the Build Log header and bottom status bar and writes a redacted .log with project, scheme, status, failure and compiler errors.",
            nodes: [
                .init(id: "open", x: 0.03, y: 0.06, width: 0.29, height: 0.18, text: "Project opened\n.xcschemes + local Swift package products", color: .blue, fontSize: 8.6),
                .init(id: "resolve", x: 0.36, y: 0.06, width: 0.28, height: 0.18, text: "Pick app scheme\n.xcscheme builds .app; prefer project name", color: .yellow, fontSize: 8.5),
                .init(id: "build", x: 0.69, y: 0.06, width: 0.29, height: 0.18, text: "App scheme runs\narchive contains the .app, not A0Core.o", color: .green, fontSize: 8.6),
                .init(id: "wrong", x: 0.69, y: 0.40, width: 0.29, height: 0.18, text: "Manually pick A0Core?\npreflight lists the app schemes", color: .red, fontSize: 8.6),
                .init(id: "classify", x: 0.36, y: 0.40, width: 0.28, height: 0.18, text: "Clear failure reason\nwrong scheme ≠ signing error; no AI fix", color: .purple, fontSize: 8.4),
                .init(id: "save", x: 0.03, y: 0.40, width: 0.29, height: 0.18, text: "Save Build Log…\nheader + bottom bar → redacted .log", color: .orange, fontSize: 8.6),
                .init(id: "note", x: 0.03, y: 0.70, width: 0.94, height: 0.18, text: "The saved log includes project path, scheme, status, timestamp, failure summary and compiler errors; saving also works when a failure happens before output was logged. Normal archive steps like GatherProvisioningInputs are no longer mistaken for signing failures.", color: .gray, shape: .note, fontSize: 8.6)
            ],
            arrows: [
                .init(from: "open", to: "resolve"), .init(from: "resolve", to: "build"),
                .init(from: "resolve", to: "wrong"), .init(from: "wrong", to: "classify"),
                .init(from: "classify", to: "save")
            ]
        ),
        HelpDiagramDefinition(
            docID: "pulled-repo-edits",
            title: "Editing a pulled repository safely",
            caption: "Pulled repositories keep their own project.yml layout: 4- or 8-space settings blocks, extra targets, explicit schemes, quoted versions and local packages. The app inserts permissions at the matching indentation, adds a unit-test target inside targets: (before schemes:) and to the app scheme's Test action, and updates every version/build line while preserving its own indentation. If XcodeGen still fails, the readable parser error and offending YAML line are shown and every file is restored.",
            nodes: [
                .init(id: "repo", x: 0.03, y: 0.06, width: 0.29, height: 0.18, text: "Pulled repository\nproject.yml, explicit schemes, local package", color: .blue, fontSize: 8.6),
                .init(id: "apply", x: 0.36, y: 0.06, width: 0.28, height: 0.18, text: "Apply AI edit\nnew / changed Swift files", color: .yellow, fontSize: 8.8),
                .init(id: "yaml", x: 0.69, y: 0.06, width: 0.29, height: 0.18, text: "YAML-aware updates\nsame indent · target before schemes · per-line version · scheme test action", color: .purple, fontSize: 8.2),
                .init(id: "xcodegen", x: 0.69, y: 0.42, width: 0.29, height: 0.16, text: "xcodegen generate\nreparse project", color: .orange, fontSize: 8.8),
                .init(id: "build", x: 0.36, y: 0.42, width: 0.28, height: 0.16, text: "Build & Run\nnew files included", color: .green, fontSize: 8.8),
                .init(id: "error", x: 0.03, y: 0.42, width: 0.29, height: 0.16, text: "XcodeGen error?\nreadable reason + YAML line, then rollback", color: .red, fontSize: 8.4),
                .init(id: "note", x: 0.03, y: 0.70, width: 0.94, height: 0.18, text: "Never blindly append to project.yml or reuse the first line's indentation. Pulled repos such as Agent Zero use 4-space global settings, quoted CURRENT_PROJECT_VERSION / MARKETING_VERSION lines and schemes after targets. Every edit is backed up before writing.", color: .gray, shape: .note, fontSize: 8.6)
            ],
            arrows: [
                .init(from: "repo", to: "apply"), .init(from: "apply", to: "yaml"),
                .init(from: "yaml", to: "xcodegen"), .init(from: "xcodegen", to: "build")
            ]
        ),
        HelpDiagramDefinition(
            docID: "whats-new",
            title: "What's new — a visual tour of 1.15",
            caption: "Pause any running AI task and continue it with another saved model: press Pause next to Stop, the task waits between model steps (a PAUSED badge replaces LIVE), pick a provider/model in the sheet and the same task continues with it — the conversation and files so far are kept. Create with AI also no longer stops on the folder it prepared itself for the Agent Terminal.",
            nodes: [
                .init(id: "run", x: 0.02, y: 0.05, width: 0.30, height: 0.16, text: "AI task running\nLIVE badge · Stop cancels", color: .green, fontSize: 8.8),
                .init(id: "pause", x: 0.35, y: 0.05, width: 0.30, height: 0.16, text: "Press Pause\nWaits between model steps · PAUSED badge", color: .blue, fontSize: 8.4),
                .init(id: "choose", x: 0.68, y: 0.05, width: 0.30, height: 0.16, text: "Choose a model\nSaved provider/model picker · token ready", color: .yellow, fontSize: 8.4),
                .init(id: "continue", x: 0.35, y: 0.34, width: 0.30, height: 0.16, text: "Same task continues\nConversation kept; next request uses the new model", color: .green, fontSize: 8.2),
                .init(id: "keep", x: 0.68, y: 0.34, width: 0.30, height: 0.16, text: "Or keep current\nResume / close sheet; never left hanging", color: .orange, fontSize: 8.4),
                .init(id: "folder", x: 0.02, y: 0.34, width: 0.30, height: 0.16, text: "Create with AI folder fix\nPrepared folder reused — no false \u{201C}already exists\u{201D} stop", color: .purple, fontSize: 8.2),
                .init(id: "note", x: 0.02, y: 0.63, width: 0.94, height: 0.20, text: "Pause works in Create with AI, Edit with AI and Fix with AI (footer, live output header, fix row). An in-flight request finishes first; Stop still cancels immediately, even while paused. Provider-based runs only — an External Agent keeps its agent for the whole task. Typical use: the model is slow, out of quota or poor — pause, pick a better saved model, continue.", color: .gray, shape: .note, fontSize: 8.4)
            ],
            arrows: [
                .init(from: "run", to: "pause"),
                .init(from: "pause", to: "choose"),
                .init(from: "choose", to: "continue"),
                .init(from: "pause", to: "keep")
            ]
        ),
        HelpDiagramDefinition(
            docID: "start-here",
            title: "From idea to app — in plain words",
            caption: "You describe what you want. The AI prepares files and a plan. You stay in control with approval, backups and undo. Then the app is built and installed on a Simulator or a real iPhone/iPad.",
            nodes: [
                .init(id: "idea", x: 0.03, y: 0.06, width: 0.28, height: 0.16, text: "1  You describe\nyour app idea", color: .blue),
                .init(id: "plan", x: 0.36, y: 0.06, width: 0.28, height: 0.16, text: "2  AI writes a plan\nand prepares files", color: .yellow),
                .init(id: "approve", x: 0.69, y: 0.06, width: 0.28, height: 0.16, text: "3  You review\nand approve", color: .green),
                .init(id: "files", x: 0.69, y: 0.40, width: 0.28, height: 0.16, text: "4  Files are written\nwith an automatic backup", color: .purple),
                .init(id: "build", x: 0.36, y: 0.40, width: 0.28, height: 0.16, text: "5  Build the app\nwith Xcode", color: .orange),
                .init(id: "install", x: 0.03, y: 0.40, width: 0.28, height: 0.16, text: "6  Install on Simulator\nor iPhone / iPad", color: .blue),
                .init(id: "note", x: 0.03, y: 0.72, width: 0.94, height: 0.18, text: "If the build fails: the log explains it in plain words, and Fix with AI can repair Swift compiler errors. Every AI edit can be undone with Revert Last AI Edit.", color: .gray, shape: .note, fontSize: 9)
            ],
            arrows: [
                .init(from: "idea", to: "plan"), .init(from: "plan", to: "approve"),
                .init(from: "approve", to: "files"), .init(from: "files", to: "build"),
                .init(from: "build", to: "install")
            ]
        ),
        HelpDiagramDefinition(
            docID: "new-project",
            title: "Creating a new app with AI",
            caption: "New Project turns your idea into a multi-file SwiftUI app. The icon and options (devices, capabilities, packages, tests) are collected before anything is written.",
            nodes: [
                .init(id: "prompt", x: 0.03, y: 0.08, width: 0.28, height: 0.17, text: "Describe the app\n(and attach a reference image)", color: .blue),
                .init(id: "provider", x: 0.36, y: 0.08, width: 0.28, height: 0.17, text: "Pick an AI provider\nor External Agent", color: .yellow),
                .init(id: "files", x: 0.69, y: 0.08, width: 0.28, height: 0.17, text: "AI returns SwiftUI files\nand its plan", color: .purple),
                .init(id: "review", x: 0.69, y: 0.44, width: 0.28, height: 0.16, text: "Review plan\n(Approve / Edit / Cancel)", color: .green),
                .init(id: "project", x: 0.36, y: 0.44, width: 0.28, height: 0.16, text: "Xcode project +\nAppIcon.appiconset created", color: .orange),
                .init(id: "build", x: 0.03, y: 0.44, width: 0.28, height: 0.16, text: "Build & Install\nSimulator or device", color: .blue),
                .init(id: "note", x: 0.03, y: 0.74, width: 0.94, height: 0.17, text: "Plain starter project? Leave the prompt empty. Plan only? Tick it to see the plan without writing files. Every project is saved in your local library.", color: .gray, shape: .note, fontSize: 9)
            ],
            arrows: [
                .init(from: "prompt", to: "provider"), .init(from: "provider", to: "files"),
                .init(from: "files", to: "review"), .init(from: "review", to: "project"),
                .init(from: "project", to: "build")
            ]
        ),
        HelpDiagramDefinition(
            docID: "edit-ai",
            title: "Edit with AI — the safe loop",
            caption: "The agent looks around, proposes a plan, writes files with a backup first, then verifies. You can steer it, ask a subagent to investigate, or undo with Revert / Timeline.",
            nodes: [
                .init(id: "ask", x: 0.03, y: 0.08, width: 0.28, height: 0.16, text: "You describe\nthe change", color: .blue),
                .init(id: "explore", x: 0.36, y: 0.08, width: 0.28, height: 0.16, text: "Agent explores:\nread / search / list", color: .yellow),
                .init(id: "plan", x: 0.69, y: 0.08, width: 0.28, height: 0.16, text: "Plan shown\nApprove or edit the plan", color: .green),
                .init(id: "write", x: 0.69, y: 0.42, width: 0.28, height: 0.16, text: "Files written\n+ automatic backup", color: .purple),
                .init(id: "verify", x: 0.36, y: 0.42, width: 0.28, height: 0.16, text: "Verify / build\nthe changed files", color: .orange),
                .init(id: "fix", x: 0.03, y: 0.42, width: 0.28, height: 0.16, text: "Errors?\nFix with AI repairs", color: .red),
                .init(id: "steer", x: 0.03, y: 0.70, width: 0.44, height: 0.19, text: "Steer while it works\nType a follow-up → Queue. It is passed at the next agent step.", color: .yellow, shape: .note, fontSize: 8.8),
                .init(id: "subagent", x: 0.53, y: 0.70, width: 0.44, height: 0.19, text: "Subagent — delegate_subagent\nA read-only helper with fresh context investigates; the main agent still edits files.", color: .blue, shape: .note, fontSize: 8.8)
            ],
            arrows: [
                .init(from: "ask", to: "explore"), .init(from: "explore", to: "plan"),
                .init(from: "plan", to: "write"), .init(from: "write", to: "verify"),
                .init(from: "verify", to: "fix")
            ]
        ),
        HelpDiagramDefinition(
            docID: "fix-ai",
            title: "Fix with AI — from error to working build",
            caption: "Fix with AI sends the exact compiler errors and affected Swift files to the AI, applies corrected files with a backup, then validates and rebuilds.",
            nodes: [
                .init(id: "fail", x: 0.03, y: 0.08, width: 0.28, height: 0.17, text: "Build fails\nred compiler errors", color: .red),
                .init(id: "ai", x: 0.36, y: 0.08, width: 0.28, height: 0.17, text: "AI reads the errors\nand the affected files", color: .yellow),
                .init(id: "fix", x: 0.69, y: 0.08, width: 0.28, height: 0.17, text: "Corrected Swift files\napplied + backup", color: .purple),
                .init(id: "verify", x: 0.69, y: 0.44, width: 0.28, height: 0.16, text: "Validate Swift syntax\nand rebuild", color: .orange, shape: .diamond),
                .init(id: "done", x: 0.36, y: 0.44, width: 0.28, height: 0.16, text: "Working app\nready to install", color: .green),
                .init(id: "note", x: 0.03, y: 0.44, width: 0.28, height: 0.16, text: "Stop button\ncancels the in-flight AI fix", color: .gray, shape: .note, fontSize: 8.8),
                .init(id: "warning", x: 0.03, y: 0.72, width: 0.94, height: 0.18, text: "Signing problems, a disconnected iPhone, CoreDevice errors or Simulator launch failures are shown as setup help — no AI repair is attempted. Steer messages can be queued while the fix runs.", color: .gray, shape: .note, fontSize: 8.8)
            ],
            arrows: [
                .init(from: "fail", to: "ai"), .init(from: "ai", to: "fix"),
                .init(from: "fix", to: "verify"), .init(from: "verify", to: "done")
            ]
        ),
        HelpDiagramDefinition(
            docID: "agents",
            title: "What the AI can use",
            caption: "Your prompt, skills, project rules and MCP servers give the agent knowledge and tools. Workspace tools, the Agent Terminal and MCP tools are approval-gated; the Agent can also delegate to a read-only subagent. External agents can replace the AI provider entirely: Agent Zero connects through a bridge the app starts and stops itself (URL + token only), Hermes connects directly through its OpenAI-compatible API server.",
            nodes: [
                .init(id: "prompt", x: 0.02, y: 0.10, width: 0.25, height: 0.15, text: "Your prompt\n+ reference image", color: .blue),
                .init(id: "skills", x: 0.02, y: 0.33, width: 0.25, height: 0.14, text: "Skills\nreusable instructions", color: .purple),
                .init(id: "rules", x: 0.02, y: 0.55, width: 0.25, height: 0.14, text: "Project rules\nAGENTS.md / CLAUDE.md", color: .green),
                .init(id: "mcp", x: 0.02, y: 0.77, width: 0.25, height: 0.14, text: "MCP servers\ncontext + prompts", color: .orange),
                .init(id: "agent", x: 0.37, y: 0.34, width: 0.26, height: 0.24, text: "AI coding agent\nplans, edits, verifies", color: .yellow, fontSize: 10.5),
                .init(id: "workspace", x: 0.73, y: 0.07, width: 0.25, height: 0.14, text: "Workspace tools\nread / write / search", color: .blue),
                .init(id: "terminal", x: 0.73, y: 0.28, width: 0.25, height: 0.14, text: "Agent Terminal\nfolder trust + approvals", color: .red),
                .init(id: "subagent", x: 0.73, y: 0.49, width: 0.25, height: 0.14, text: "Subagent\ndelegate_subagent", color: .purple),
                .init(id: "mcptools", x: 0.73, y: 0.70, width: 0.25, height: 0.14, text: "External agents\nA0 bridge · Hermes · CLI", color: .orange),
                .init(id: "note", x: 0.36, y: 0.86, width: 0.62, height: 0.10, text: "Agent Zero: the app starts one bridge per instance (URL + API token only, multiple servers supported) and stops them on quit. Hermes connects directly via its OpenAI-compatible API server; CLI/ACP agents run locally.", color: .gray, shape: .note, fontSize: 8.5)
            ],
            arrows: [
                .init(from: "prompt", to: "agent"), .init(from: "skills", to: "agent"),
                .init(from: "rules", to: "agent"), .init(from: "mcp", to: "agent"),
                .init(from: "agent", to: "workspace"), .init(from: "agent", to: "terminal"),
                .init(from: "agent", to: "subagent"), .init(from: "agent", to: "mcptools")
            ]
        ),
        HelpDiagramDefinition(
            docID: "github",
            title: "GitHub — push and pull",
            caption: "Push saves your local project to GitHub. Pull accepts a pasted repository link (e.g. https://github.com/owner/repo.git; empty branch = the repository's default branch), refreshes the project from the pulled checkout, and loads the repository's own AppIcon.appiconset artwork (any filename listed in Contents.json, such as AppIcon.png) as the app icon. Tokens never go into project files, remotes or logs.",
            nodes: [
                .init(id: "local", x: 0.03, y: 0.08, width: 0.28, height: 0.17, text: "Local project\non your Mac", color: .blue),
                .init(id: "push", x: 0.36, y: 0.08, width: 0.28, height: 0.17, text: "Push to GitHub\ncommit + upload", color: .yellow),
                .init(id: "repo", x: 0.69, y: 0.08, width: 0.28, height: 0.17, text: "GitHub repo\nyour project online", color: .green),
                .init(id: "pull", x: 0.36, y: 0.45, width: 0.28, height: 0.17, text: "Pull from GitHub\nclone or update", color: .orange),
                .init(id: "other", x: 0.03, y: 0.45, width: 0.28, height: 0.17, text: "Other Mac / this Mac\nopened in the app", color: .blue),
                .init(id: "token", x: 0.69, y: 0.45, width: 0.28, height: 0.17, text: "Token check\nclassic repo or fine-grained", color: .purple, shape: .note, fontSize: 8.7),
                .init(id: "note", x: 0.03, y: 0.70, width: 0.94, height: 0.22, text: "Paste a repository link to fill owner/repo (empty Branch = default branch). After pulling, the repo's own AppIcon (e.g. AppIcon.png listed in Contents.json) is loaded as AppIcon-1024.png with Dark/Tinted variants.\nFine-grained PAT: select the repository + Contents Read & write (Administration to create/push new repos). 404 = repo missing or hidden; 403 rate limit = wait.", color: .gray, shape: .note, fontSize: 8.2)
            ],
            arrows: [
                .init(from: "local", to: "push"), .init(from: "push", to: "repo"),
                .init(from: "repo", to: "pull"), .init(from: "pull", to: "other")
            ]
        ),
        HelpDiagramDefinition(
            docID: "icons",
            title: "Making the app icon",
            caption: "Describe or upload an icon, preview it with the iOS squircle mask, then Use icon. The app writes Light, Dark and Tinted 1024×1024 PNG variants plus Contents.json.",
            nodes: [
                .init(id: "desc", x: 0.03, y: 0.07, width: 0.28, height: 0.17, text: "Describe the icon\nflat vector, subject first", color: .blue),
                .init(id: "service", x: 0.36, y: 0.07, width: 0.28, height: 0.17, text: "Free image generator\nNano Banana / Pollinations", color: .yellow),
                .init(id: "preview", x: 0.69, y: 0.07, width: 0.28, height: 0.17, text: "Preview on dark\nand light tiles", color: .green),
                .init(id: "use", x: 0.69, y: 0.42, width: 0.28, height: 0.16, text: "Use icon\naccept + save", color: .purple),
                .init(id: "png", x: 0.36, y: 0.42, width: 0.28, height: 0.16, text: "Light / Dark / Tinted\n1024×1024 PNG set", color: .orange),
                .init(id: "upload", x: 0.03, y: 0.42, width: 0.28, height: 0.16, text: "Or upload your own\nPNG / JPG / HEIC", color: .blue, shape: .note, fontSize: 8.9),
                .init(id: "note", x: 0.03, y: 0.70, width: 0.94, height: 0.20, text: "Auto picks Nano Banana (Google's Gemini image model, best prompt adherence) when a free Google AI Studio key is saved in Settings → AI; otherwise keyless Pollinations Sana. Save a Pollinations key for Flux. If a service is busy, the app falls back: Nano Banana → Pollinations → AI Horde. Regenerate for a new variation.", color: .gray, shape: .note, fontSize: 8.7)
            ],
            arrows: [
                .init(from: "desc", to: "service"), .init(from: "service", to: "preview"),
                .init(from: "preview", to: "use"), .init(from: "use", to: "png"),
                .init(from: "upload", to: "png")
            ]
        ),
        HelpDiagramDefinition(
            docID: "build-install",
            title: "Build & Install",
            caption: "Your project files are turned into an Xcode project and built with xcodebuild. The result goes to a Simulator, a connected iPhone/iPad, or an archive/IPA for distribution.",
            nodes: [
                .init(id: "files", x: 0.03, y: 0.07, width: 0.28, height: 0.16, text: "SwiftUI project\n+ project.yml", color: .blue),
                .init(id: "gen", x: 0.36, y: 0.07, width: 0.28, height: 0.16, text: "XcodeGen\ncreates .xcodeproj", color: .yellow),
                .init(id: "build", x: 0.69, y: 0.07, width: 0.28, height: 0.16, text: "xcodebuild\ncompile + link", color: .orange),
                .init(id: "sim", x: 0.69, y: 0.42, width: 0.28, height: 0.15, text: "Simulator\ninstall + launch", color: .green),
                .init(id: "device", x: 0.36, y: 0.42, width: 0.28, height: 0.15, text: "Connected iPhone / iPad\ninstall + launch", color: .green),
                .init(id: "archive", x: 0.03, y: 0.42, width: 0.28, height: 0.15, text: "Archive + IPA\nZIP / export / upload", color: .purple),
                .init(id: "fix", x: 0.36, y: 0.67, width: 0.28, height: 0.15, text: "Compiler error?\nFix with AI", color: .red),
                .init(id: "note", x: 0.03, y: 0.67, width: 0.28, height: 0.15, text: "Verify with Terminal\ndry syntax + build check", color: .gray, shape: .note, fontSize: 8.7)
            ],
            arrows: [
                .init(from: "files", to: "gen"), .init(from: "gen", to: "build"),
                .init(from: "build", to: "sim"), .init(from: "build", to: "device"),
                .init(from: "build", to: "archive")
            ]
        ),
        HelpDiagramDefinition(
            docID: "agent-terminal",
            title: "Agent Terminal — trust & approvals",
            caption: "The Agent Terminal is off by default. A project must be trusted first; safe read-only commands run automatically, everything else asks. Every command is backed up and merged into Revert Last AI Edit.",
            nodes: [
                .init(id: "enabled", x: 0.02, y: 0.07, width: 0.27, height: 0.16, text: "Settings → Terminal\nEnable Agent Terminal", color: .yellow),
                .init(id: "trust", x: 0.32, y: 0.04, width: 0.36, height: 0.22, text: "Trust this folder?\nAllow Once\nAlways / Deny", color: .blue, shape: .diamond, fontSize: 8.1),
                .init(id: "safe", x: 0.70, y: 0.07, width: 0.28, height: 0.16, text: "Safe read-only commands\nrun automatically", color: .green),
                .init(id: "risky", x: 0.69, y: 0.42, width: 0.28, height: 0.16, text: "Risky / mutating command\nasks for approval", color: .red),
                .init(id: "backup", x: 0.36, y: 0.42, width: 0.28, height: 0.16, text: "Backup snapshot first\nthen run + log output", color: .purple),
                .init(id: "bg", x: 0.03, y: 0.42, width: 0.28, height: 0.16, text: "Background commands\nStop kills all on finish", color: .orange),
                .init(id: "note", x: 0.03, y: 0.70, width: 0.94, height: 0.18, text: "Closing the run or pressing Stop kills the shell and every background process group. Backups merge with workspace tool changes, so Revert Last AI Edit undoes both.", color: .gray, shape: .note, fontSize: 8.8)
            ],
            arrows: [
                .init(from: "enabled", to: "trust"), .init(from: "trust", to: "safe"),
                .init(from: "trust", to: "risky"), .init(from: "risky", to: "backup"),
                .init(from: "backup", to: "bg")
            ]
        ),
        HelpDiagramDefinition(
            docID: "automation",
            title: "Approvals, hooks & session memory",
            caption: "Permission rules and Auto mode decide what runs automatically, what asks you, and what is blocked. Hooks run around tools and at the finish. Session memory keeps useful facts for future runs.",
            nodes: [
                .init(id: "tool", x: 0.03, y: 0.07, width: 0.28, height: 0.16, text: "AI wants to use\na tool or command", color: .blue),
                .init(id: "rule", x: 0.36, y: 0.07, width: 0.28, height: 0.16, text: "Permission rule?\nAuto mode?", color: .yellow, shape: .diamond, fontSize: 8.9),
                .init(id: "deny", x: 0.69, y: 0.07, width: 0.28, height: 0.15, text: "Deny — blocked\nlogged as denied", color: .red),
                .init(id: "allow", x: 0.03, y: 0.38, width: 0.28, height: 0.14, text: "Allow — runs\nwithout asking", color: .green),
                .init(id: "ask", x: 0.36, y: 0.38, width: 0.28, height: 0.14, text: "Ask you\nAllow / Always / Deny", color: .blue),
                .init(id: "backup", x: 0.36, y: 0.64, width: 0.28, height: 0.15, text: "Backup checkpoint\nbefore changes", color: .purple),
                .init(id: "run", x: 0.69, y: 0.64, width: 0.28, height: 0.15, text: "Run + log\nPostToolUse hooks", color: .orange),
                .init(id: "note", x: 0.03, y: 0.64, width: 0.28, height: 0.15, text: "Session memory\nlearns from each run", color: .gray, shape: .note, fontSize: 8.8)
            ],
            arrows: [
                .init(from: "tool", to: "rule"), .init(from: "rule", to: "deny"),
                .init(from: "rule", to: "allow"), .init(from: "rule", to: "ask"),
                .init(from: "ask", to: "backup"), .init(from: "backup", to: "run")
            ]
        ),
        HelpDiagramDefinition(
            docID: "tools",
            title: "Settings → Tools at a glance",
            caption: "Each tool is safe by default: read-only inspection, dry runs, export/import files and undo. Nothing changes your app unless you press the action button.",
            nodes: [
                .init(id: "doctor", x: 0.03, y: 0.06, width: 0.45, height: 0.20, text: "Doctor & diagnostics\nRun checks → Save or Copy report\n(no keys or token values inside)", color: .green),
                .init(id: "inspect", x: 0.52, y: 0.06, width: 0.45, height: 0.20, text: "Active instructions & context\nSee AGENTS.md / CLAUDE.md files,\nsizes, truncation and Swift context", color: .blue),
                .init(id: "cleanup", x: 0.03, y: 0.33, width: 0.45, height: 0.20, text: "Unused Swift cleanup\nAnalyze (dry run) → Move to backup\n→ Undo last cleanup", color: .yellow),
                .init(id: "presets", x: 0.52, y: 0.33, width: 0.45, height: 0.20, text: "Preset bundles\nSave / Export / Import / Apply\ncommands + hooks + permission rules", color: .purple),
                .init(id: "prompts", x: 0.03, y: 0.60, width: 0.45, height: 0.20, text: "MCP prompts & skills\nDiscover prompts/list → Import as\n/mcp-<server>-<prompt> command", color: .orange),
                .init(id: "commands", x: 0.52, y: 0.60, width: 0.45, height: 0.20, text: "Project slash commands\n.iosbuildassistant/commands/*.md\nSave / Load with a project folder", color: .red, shape: .note)
            ],
            arrows: []
        ),
        HelpDiagramDefinition(
            docID: "frameworks",
            title: "Framework Plugins — WebView, Capacitor & Tauri",
            caption: "Enable a framework plugin in Advanced Settings, pick it in New Project together with its native device plugins (and the iPhone Duo foldable option for Capacitor 9 using @erkamyaman/capacitor-foldable), let the Doctor check the toolchain (Node.js, npm, Xcode — plus Rust, Cargo, the iOS targets and tauri-cli for Tauri v2), then build. The AI writes web files under www/ (or dist/ for Tauri) while the pipeline runs npm install and npx cap sync ios, or cargo build for the Rust core. Private Node.js and the private Rust toolchain live in your user Library folder and uninstall with one button; npm packages live only in each project's node_modules and Cargo crates in each project's src-tauri/target. Tauri device plugins ship as separate files in the app (App/Resources/TauriPlugins.bundle); only the iOS-capable plugins you tick are copied into the project as src-tauri/src/plugins/<plugin>.rs.",
            nodes: [
                .init(id: "settings", x: 0.03, y: 0.07, width: 0.29, height: 0.17, text: "Settings → Frameworks\nAdvanced only\nplugins off by default", color: .blue),
                .init(id: "doctor", x: 0.35, y: 0.07, width: 0.29, height: 0.17, text: "Doctor check\nNode.js 24+, npm, Xcode 27+\nRust + Cargo for Tauri", color: .yellow, shape: .diamond),
                .init(id: "newproj", x: 0.67, y: 0.07, width: 0.29, height: 0.17, text: "New Project\nFramework picker +\nDevice Plugins + iPhone Duo", color: .purple),
                .init(id: "ai", x: 0.67, y: 0.37, width: 0.29, height: 0.17, text: "AI writes web app\nwww/ or dist/ files\n+ thin Swift shell", color: .orange),
                .init(id: "pipeline", x: 0.35, y: 0.37, width: 0.29, height: 0.17, text: "Build pipeline\nnpm install + cap sync\nor cargo build", color: .red, shape: .diamond),
                .init(id: "build", x: 0.03, y: 0.37, width: 0.29, height: 0.17, text: "XcodeGen + Xcode\nCapApp-SPM / Rust lib\nSimulator or iPhone", color: .green),
                .init(id: "library", x: 0.03, y: 0.68, width: 0.46, height: 0.16, text: "Private runtimes (no admin):\nFrameworks/node and Frameworks/rust\nRemove with one button in Settings", color: .gray, shape: .note, fontSize: 8.6),
                .init(id: "npm", x: 0.51, y: 0.68, width: 0.46, height: 0.16, text: "Plugins stay per project:\napp-bundled modules → src-tauri/src/plugins\nnode_modules + src-tauri/target", color: .gray, shape: .note, fontSize: 8.6)
            ],
            arrows: [
                .init(from: "settings", to: "doctor"), .init(from: "doctor", to: "newproj"),
                .init(from: "newproj", to: "ai"), .init(from: "ai", to: "pipeline"),
                .init(from: "pipeline", to: "build"), .init(from: "doctor", to: "pipeline")
            ]
        ),
        HelpDiagramDefinition(
            docID: "publish-app-store",
            title: "Publishing to the App Store",
            caption: "An App Store Connect API key lets the app upload builds. Listing metadata and screenshots can be prepared locally and uploaded, then you submit in App Store Connect.",
            nodes: [
                .init(id: "key", x: 0.03, y: 0.08, width: 0.28, height: 0.17, text: "App Store Connect\nAPI key in Settings", color: .yellow),
                .init(id: "archive", x: 0.36, y: 0.08, width: 0.28, height: 0.17, text: "Archive & upload\nbuild to App Store Connect", color: .purple),
                .init(id: "testflight", x: 0.69, y: 0.08, width: 0.28, height: 0.17, text: "TestFlight\ninternal / external testers", color: .green),
                .init(id: "listing", x: 0.69, y: 0.44, width: 0.28, height: 0.17, text: "Listing & screenshots\nname, description, keywords", color: .blue),
                .init(id: "review", x: 0.36, y: 0.44, width: 0.28, height: 0.17, text: "App Store Connect\nfill remaining metadata", color: .orange),
                .init(id: "submit", x: 0.03, y: 0.44, width: 0.28, height: 0.17, text: "Submit for review\nand release", color: .green),
                .init(id: "note", x: 0.03, y: 0.72, width: 0.94, height: 0.18, text: "Credentials stay in the protected SQLite tokens table and never appear in project files, screenshots or logs. You control when a build is uploaded.", color: .gray, shape: .note, fontSize: 8.9)
            ],
            arrows: [
                .init(from: "key", to: "archive"), .init(from: "archive", to: "testflight"),
                .init(from: "testflight", to: "listing"), .init(from: "listing", to: "review"),
                .init(from: "review", to: "submit")
            ]
        )
    ]
}

/// Renders Excalidraw-like pastel cards, wobbly double strokes, diamond
/// decisions and hand-drawn arrows with CoreGraphics.
enum HelpDiagramRenderer {
    private struct RNG {
        var state: UInt64
        init(seed: UInt64) { state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
        mutating func nextUnit() -> CGFloat {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            let value = Double((state >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
            return CGFloat(value)
        }
        mutating func jitter(_ amplitude: CGFloat) -> CGFloat { (nextUnit() - 0.5) * 2 * amplitude }
    }

    static func handwrittenFont(size: CGFloat, bold: Bool = false) -> NSFont {
        let candidates = bold ? ["ChalkboardSE-Bold", "MarkerFelt-Wide", "Noteworthy-Bold"] : ["ChalkboardSE-Regular", "Noteworthy-Light"]
        for name in candidates {
            if let font = NSFont(name: name, size: size) { return font }
        }
        return NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
    }

    static func draw(_ diagram: HelpDiagramDefinition, in area: CGRect, context: CGContext) {
        let ink = HelpDiagramCatalog.ink
        // Soft paper card behind the drawing, like an Excalidraw canvas.
        let card = CGRect(x: area.minX - 10, y: area.minY - 10, width: area.width + 20, height: area.height + 20)
        context.setFillColor(NSColor(hex: 0xFDFCF8).cgColor)
        context.fill(card)
        roughRect(card, color: NSColor(hex: 0xD8D4C8), width: 1.1, context: context, seed: 11, fill: nil, wobble: 1.4)

        var rects: [String: CGRect] = [:]
        for (index, node) in diagram.nodes.enumerated() {
            let rect = pdfRect(node: node, area: area)
            rects[node.id] = rect
            let seed = UInt64(1000 + index * 97)
            switch node.shape {
            case .diamond:
                drawDiamond(rect, fill: node.color.fill, context: context, seed: seed)
            case .note:
                drawNote(rect, fill: node.color.fill, context: context, seed: seed)
            case .box:
                roughRect(rect, color: ink, width: 1.55, context: context, seed: seed, fill: node.color.fill, wobble: 1.6)
            }
            drawNodeText(node.text, in: rect.insetBy(dx: 7, dy: 5), fontSize: node.fontSize, bold: node.bold, color: ink, context: context, centered: true)
        }

        for (index, arrow) in diagram.arrows.enumerated() {
            guard let from = rects[arrow.from], let to = rects[arrow.to] else { continue }
            let start = edgePoint(of: from, toward: CGPoint(x: to.midX, y: to.midY), gap: 5)
            let end = edgePoint(of: to, toward: CGPoint(x: from.midX, y: from.midY), gap: 6)
            drawArrow(from: start, to: end, color: HelpDiagramCatalog.accent, width: 1.7, dashed: arrow.dashed, context: context, seed: UInt64(5000 + index * 131))
        }
    }

    private static func pdfRect(node: HelpDiagramNode, area: CGRect) -> CGRect {
        let width = node.width * area.width
        let height = node.height * area.height
        let x = area.minX + node.x * area.width
        // Normalized y is measured from the top; PDF coordinates go upward.
        let y = area.maxY - (node.y + node.height) * area.height
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func edgePoint(of rect: CGRect, toward point: CGPoint, gap: CGFloat) -> CGPoint {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let dx = point.x - center.x
        let dy = point.y - center.y
        guard abs(dx) > 0.001 || abs(dy) > 0.001 else { return center }
        let halfW = rect.width / 2
        let halfH = rect.height / 2
        let scaleX = abs(dx) > 0.001 ? halfW / abs(dx) : .greatestFiniteMagnitude
        let scaleY = abs(dy) > 0.001 ? halfH / abs(dy) : .greatestFiniteMagnitude
        let t = min(scaleX, scaleY)
        let length = sqrt(dx * dx + dy * dy)
        let inset = min(gap, length * 0.4)
        return CGPoint(x: center.x + dx * t - dx / length * inset, y: center.y + dy * t - dy / length * inset)
    }

    private static func roughRect(_ rect: CGRect, color: NSColor, width: CGFloat, context: CGContext, seed: UInt64, fill: NSColor?, wobble: CGFloat) {
        if let fill {
            let rounded = CGPath(roundedRect: rect, cornerWidth: 5, cornerHeight: 5, transform: nil)
            context.addPath(rounded)
            context.setFillColor(fill.cgColor)
            context.fillPath()
        }
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)
        ]
        var rng = RNG(seed: seed)
        for index in 0..<4 {
            let a = corners[index]
            let b = corners[(index + 1) % 4]
            sketchLine(from: a, to: b, color: color, width: width, wobble: wobble, context: context, rng: &rng, overshoot: 2.5)
        }
    }

    private static func drawDiamond(_ rect: CGRect, fill: NSColor, context: CGContext, seed: UInt64) {
        let ink = HelpDiagramCatalog.ink
        let points = [
            CGPoint(x: rect.midX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.midX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY)
        ]
        context.move(to: points[0])
        for point in points.dropFirst() { context.addLine(to: point) }
        context.closePath()
        context.setFillColor(fill.cgColor)
        context.fillPath()
        var rng = RNG(seed: seed)
        for index in 0..<4 {
            sketchLine(from: points[index], to: points[(index + 1) % 4], color: ink, width: 1.55, wobble: 1.5, context: context, rng: &rng, overshoot: 1.5)
        }
    }

    private static func drawNote(_ rect: CGRect, fill: NSColor, context: CGContext, seed: UInt64) {
        let ink = NSColor(hex: 0x495057)
        // Sticky note with a clipped top-right corner and a light wobbly border.
        let cut: CGFloat = 9
        let path = CGMutablePath()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - cut))
        path.addLine(to: CGPoint(x: rect.maxX - cut, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        context.addPath(path)
        context.setFillColor(fill.cgColor)
        context.fillPath()
        roughRect(rect, color: ink.withAlphaComponent(0.55), width: 1.1, context: context, seed: seed, fill: nil, wobble: 1.3)
    }

    private static func sketchLine(from a: CGPoint, to b: CGPoint, color: NSColor, width: CGFloat, wobble: CGFloat, context: CGContext, rng: inout RNG, overshoot: CGFloat = 0) {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let length = max(0.001, sqrt(dx * dx + dy * dy))
        let ux = dx / length, uy = dy / length
        for pass in 0..<2 {
            let j = pass == 0 ? wobble : wobble * 1.6
            let start = CGPoint(x: a.x - ux * overshoot * rng.nextUnit() + rng.jitter(j), y: a.y - uy * overshoot * rng.nextUnit() + rng.jitter(j))
            let end = CGPoint(x: b.x + ux * overshoot * rng.nextUnit() + rng.jitter(j), y: b.y + uy * overshoot * rng.nextUnit() + rng.jitter(j))
            let control = CGPoint(x: (start.x + end.x) / 2 + rng.jitter(j * 1.6), y: (start.y + end.y) / 2 + rng.jitter(j * 1.6))
            context.move(to: start)
            context.addQuadCurve(to: end, control: control)
            context.setStrokeColor((pass == 0 ? color : color.withAlphaComponent(0.55)).cgColor)
            context.setLineWidth(pass == 0 ? width : max(0.6, width * 0.55))
            context.setLineCap(.round)
            context.strokePath()
        }
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, color: NSColor, width: CGFloat, dashed: Bool, context: CGContext, seed: UInt64) {
        var rng = RNG(seed: seed)
        let dx = end.x - start.x
        let dy = end.y - start.y
        let length = max(0.001, sqrt(dx * dx + dy * dy))
        let angle = atan2(dy, dx)
        if dashed {
            context.setLineDash(phase: 0, lengths: [5, 4])
        }
        sketchLine(from: start, to: end, color: color, width: width, wobble: 1.2, context: context, rng: &rng, overshoot: 0)
        context.setLineDash(phase: 0, lengths: [])
        // Two rough arrow-head strokes.
        let headLength = min(11, length * 0.28)
        for sign in [-1.0, 1.0] as [CGFloat] {
            let a = angle + .pi + sign * 0.48
            let tip = CGPoint(x: end.x + cos(a) * headLength, y: end.y + sin(a) * headLength)
            sketchLine(from: end, to: tip, color: color, width: width * 0.9, wobble: 0.7, context: context, rng: &rng)
        }
    }

    private static func drawNodeText(_ text: String, in rect: CGRect, fontSize: CGFloat, bold: Bool, color: NSColor, context: CGContext, centered: Bool) {
        let font = handwrittenFont(size: fontSize, bold: bold)
        let style = NSMutableParagraphStyle()
        style.alignment = centered ? .center : .left
        style.lineSpacing = 1.5
        style.lineBreakMode = .byWordWrapping
        let attributed = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: style])
        let framesetter = CTFramesetterCreateWithAttributedString(attributed as CFAttributedString)
        let suggested = CTFramesetterSuggestFrameSizeWithConstraints(framesetter, CFRange(location: 0, length: 0), nil, CGSize(width: rect.width, height: .greatestFiniteMagnitude), nil)
        let drawHeight = min(rect.height, ceil(suggested.height) + 1)
        let y = centered ? rect.midY - drawHeight / 2 : rect.maxY - drawHeight
        let frameRect = CGRect(x: rect.minX, y: y, width: rect.width, height: drawHeight)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: 0), CGPath(rect: frameRect, transform: nil), nil)
        CTFrameDraw(frame, context)
    }

    // MARK: - Diagram page layout

    /// Draws a complete diagram page inside a PDF page context. Ordering is
    /// caller-provided so the page header/footer can share the same layout.
    static func drawPage(diagram: HelpDiagramDefinition, doc: HelpDoc, pageRect: CGRect, context: CGContext) {
        let ink = HelpDiagramCatalog.ink
        let accent = HelpDiagramCatalog.accent
        let left = pageRect.minX + 46
        let width = pageRect.width - 92
        // Category label
        let category = NSAttributedString(string: doc.category.uppercased(), attributes: [.font: NSFont.systemFont(ofSize: 8.5, weight: .bold), .foregroundColor: accent])
        context.textPosition = CGPoint(x: left, y: pageRect.maxY - 62)
        CTLineDraw(CTLineCreateWithAttributedString(category as CFAttributedString), context)

        let titleStyle = NSMutableParagraphStyle()
        titleStyle.lineSpacing = 2
        let title = NSAttributedString(string: diagram.title, attributes: [.font: handwrittenFont(size: 21, bold: true), .foregroundColor: ink, .paragraphStyle: titleStyle])
        let titleFrame = CTFramesetterCreateWithAttributedString(title as CFAttributedString)
        let titleRect = CGRect(x: left, y: pageRect.maxY - 106, width: width, height: 40)
        CTFrameDraw(CTFramesetterCreateFrame(titleFrame, CFRange(location: 0, length: 0), CGPath(rect: titleRect, transform: nil), nil), context)

        let subtitle = NSAttributedString(string: "Visual guide for: \(doc.title)", attributes: [.font: NSFont.systemFont(ofSize: 9.5, weight: .medium), .foregroundColor: NSColor(hex: 0x6C757D)])
        context.textPosition = CGPoint(x: left, y: pageRect.maxY - 114)
        CTLineDraw(CTLineCreateWithAttributedString(subtitle as CFAttributedString), context)

        // Diagram canvas
        let diagramRect = CGRect(x: left, y: pageRect.minY + 144, width: width, height: pageRect.height - 274)
        draw(diagram, in: diagramRect, context: context)

        // Caption under the drawing
        let captionStyle = NSMutableParagraphStyle()
        captionStyle.lineSpacing = 2.5
        let caption = NSAttributedString(string: diagram.caption, attributes: [.font: NSFont.systemFont(ofSize: 9.5, weight: .regular), .foregroundColor: NSColor(hex: 0x343A40), .paragraphStyle: captionStyle])
        let captionSetter = CTFramesetterCreateWithAttributedString(caption as CFAttributedString)
        let captionRect = CGRect(x: left, y: pageRect.minY + 46, width: width, height: 80)
        CTFrameDraw(CTFramesetterCreateFrame(captionSetter, CFRange(location: 0, length: 0), CGPath(rect: captionRect, transform: nil), nil), context)
    }
}
