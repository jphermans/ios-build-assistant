import Foundation
import AppKit
import SwiftUI
@preconcurrency import UserNotifications

enum BackgroundSessionKind: String, Codable, CaseIterable {
    case build
    case aiCreate
    case aiEdit
    case aiFix
    case verify
    case other

    var displayName: String {
        switch self {
        case .build: return "Build"
        case .aiCreate: return "Create with AI"
        case .aiEdit: return "Edit with AI"
        case .aiFix: return "Fix with AI"
        case .verify: return "Verify"
        case .other: return "Task"
        }
    }

    var icon: String {
        switch self {
        case .build: return "hammer.fill"
        case .aiCreate: return "wand.and.stars"
        case .aiEdit: return "square.and.pencil"
        case .aiFix: return "wrench.and.screwdriver.fill"
        case .verify: return "checkmark.shield.fill"
        case .other: return "gearshape.fill"
        }
    }
}

enum BackgroundSessionStatus: String, Codable {
    case running
    case completed
    case failed
    case cancelled

    var displayName: String {
        switch self {
        case .running: return "Running"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }

    var icon: String {
        switch self {
        case .running: return "arrow.triangle.2.circlepath"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "stop.circle.fill"
        }
    }
}

struct BackgroundTaskSession: Codable, Identifiable, Equatable {
    var id: UUID = UUID()
    var kind: BackgroundSessionKind
    var title: String
    var projectName: String = ""
    var projectFolder: String = ""
    var startedAt: Date = Date()
    var endedAt: Date?
    var status: BackgroundSessionStatus = .running
    var summary: String = ""
    var outputTail: String = ""
}

/// Persists tracked long-running AI/edit/build sessions so results and status
/// survive page switches, window closes and app restarts (SQLite settings).
enum BackgroundSessionStore {
    static let storageKey = "agent.backgroundSessions.v1"
    static let maxCount = 40

    static func load() -> [BackgroundTaskSession] {
        guard let data = SettingsDatabase.data(forKey: storageKey) else { return [] }
        return (try? JSONDecoder().decode([BackgroundTaskSession].self, from: data)) ?? []
    }

    static func save(_ sessions: [BackgroundTaskSession]) {
        let trimmed = Array(sessions.sorted { $0.startedAt > $1.startedAt }.prefix(maxCount))
        if let data = try? JSONEncoder().encode(trimmed) {
            SettingsDatabase.set(data, forKey: storageKey)
        }
    }

    static func reset() {
        SettingsDatabase.remove(forKey: storageKey)
    }
}

final class BackgroundNotificationDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = BackgroundNotificationDelegate()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        let idString = response.notification.request.content.userInfo["sessionID"] as? String
        Task { @MainActor in
            NSApp.activate(ignoringOtherApps: true)
            if let window = NSApp.windows.first(where: { $0.title == "iOS Build Assistant" && !($0 is NSPanel) }) {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
            }
            if let idString, let id = UUID(uuidString: idString) {
                BackgroundSessionCenter.shared.reopen(id: id)
            }
            completionHandler()
        }
    }
}

@MainActor
final class BackgroundSessionCenter: ObservableObject {
    static let shared = BackgroundSessionCenter()
    static let notificationsKey = "agent.backgroundNotifications.v1"

    @Published private(set) var sessions: [BackgroundTaskSession] = []
    @Published var presentedSession: BackgroundTaskSession?

    private var configured = false
    private var lastPersistAt = Date.distantPast

    init() {
        sessions = BackgroundSessionStore.load()
    }

    static var notificationsEnabled: Bool {
        get { SettingsDatabase.bool(forKey: notificationsKey, default: true) }
        set { SettingsDatabase.set(newValue, forKey: notificationsKey) }
    }

    func configure() {
        guard !configured else { return }
        configured = true
        if Bundle.main.bundleURL.pathExtension == "app" {
            UNUserNotificationCenter.current().delegate = BackgroundNotificationDelegate.shared
        }
        recoverInterrupted()
    }

    private func recoverInterrupted() {
        var changed = false
        for index in sessions.indices where sessions[index].status == .running {
            sessions[index].status = .failed
            sessions[index].endedAt = Date()
            sessions[index].summary = "Interrupted — the app quit before this task finished."
            changed = true
        }
        if changed { persist() }
    }

    private func persist() {
        BackgroundSessionStore.save(sessions)
        lastPersistAt = Date()
    }

    @discardableResult
    func begin(kind: BackgroundSessionKind, title: String, projectName: String = "", projectFolder: String = "") -> UUID {
        let session = BackgroundTaskSession(kind: kind, title: title, projectName: projectName, projectFolder: projectFolder)
        sessions.insert(session, at: 0)
        if sessions.count > BackgroundSessionStore.maxCount { sessions.removeLast(sessions.count - BackgroundSessionStore.maxCount) }
        persist()
        return session.id
    }

    func appendOutput(id: UUID, line: String) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        var output = sessions[index].outputTail
        if !output.isEmpty && !output.hasSuffix("\n") { output += "\n" }
        output += line + "\n"
        if output.count > 6000 { output = String(output.suffix(6000)) }
        sessions[index].outputTail = output
        if Date().timeIntervalSince(lastPersistAt) > 2.0 { persist() }
    }

    func finish(id: UUID, status: BackgroundSessionStatus, summary: String, outputTail: String? = nil) {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[index].status = status
        sessions[index].endedAt = Date()
        sessions[index].summary = summary
        if let outputTail {
            sessions[index].outputTail = String(outputTail.suffix(6000))
        }
        let finished = sessions[index]
        persist()
        SessionHistorySearch.index(
            kind: "session",
            sourceID: "session:\(finished.id.uuidString)",
            title: AgentSessionTitle.suggest(prompt: finished.title, projectName: finished.projectName),
            body: [finished.summary, finished.outputTail].filter { !$0.isEmpty }.joined(separator: "\n")
        )
        if status != .running && Self.notificationsEnabled {
            deliverNotification(for: finished)
        }
    }

    func cancel(id: UUID) {
        finish(id: id, status: .cancelled, summary: "Cancelled by the user.")
    }

    func reopen(id: UUID) {
        guard let session = sessions.first(where: { $0.id == id }) else { return }
        presentedSession = session
        NotificationCenter.default.post(name: .backgroundSessionReopen, object: session)
    }

    func clearFinished() {
        sessions.removeAll { $0.status != .running }
        persist()
    }

    func remove(id: UUID) {
        sessions.removeAll { $0.id == id }
        persist()
    }

    private struct UncheckedNotificationCenter: @unchecked Sendable {
        let center: UNUserNotificationCenter
    }

    private nonisolated static func scheduleNotification(for session: BackgroundTaskSession, center: UNUserNotificationCenter) {
        let content = UNMutableNotificationContent()
        let name = session.projectName.isEmpty ? session.title : session.projectName
        switch session.status {
        case .completed:
            content.title = "\(session.kind.displayName) finished — \(name)"
        case .failed:
            content.title = "\(session.kind.displayName) failed — \(name)"
        case .cancelled:
            content.title = "\(session.kind.displayName) cancelled — \(name)"
        case .running:
            return
        }
        content.body = session.summary.isEmpty ? session.title : String(session.summary.prefix(240))
        content.sound = .default
        content.userInfo = ["sessionID": session.id.uuidString]
        let request = UNNotificationRequest(identifier: "iosba-background-\(session.id.uuidString)", content: content, trigger: nil)
        center.add(request, withCompletionHandler: nil)
    }

    private func deliverNotification(for session: BackgroundTaskSession) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let centerBox = UncheckedNotificationCenter(center: UNUserNotificationCenter.current())
        centerBox.center.getNotificationSettings { settings in
            let status = settings.authorizationStatus
            if status == .authorized || status == .provisional {
                Self.scheduleNotification(for: session, center: centerBox.center)
            } else if status == .notDetermined {
                centerBox.center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    guard granted else { return }
                    Self.scheduleNotification(for: session, center: centerBox.center)
                }
            }
        }
    }
}

extension Notification.Name {
    static let backgroundSessionReopen = Notification.Name("io.jphsystems.IOSBuildAssistant.backgroundSessionReopen")
}

/// Sheet shown when opening a background session result (for example from a
/// completion notification or Settings → Automation).
@MainActor
struct BackgroundSessionResultSheet: View {
    let session: BackgroundTaskSession
    @Environment(\.appTheme) private var appTheme
    @Environment(\.colorScheme) private var appearance
    @Environment(\.dismiss) private var dismiss
    @State private var exportNotice: String?

    private var canvas: Color { appTheme.canvas(for: appearance) }

    private func exportMarkdown() {
        let panel = NSSavePanel()
        panel.title = "Export Session as Markdown"
        panel.nameFieldStringValue = "Session-\(session.projectName.isEmpty ? "Task" : session.projectName).md"
        panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var lines: [String] = [
            "# \(session.title)",
            "",
            "- Kind: \(session.kind.displayName)",
            "- Status: \(session.status.displayName)",
            "- Project: \(session.projectName.isEmpty ? "—" : session.projectName)",
            "- Started: \(session.startedAt.formatted(date: .abbreviated, time: .shortened))",
            "- Ended: \(session.endedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")",
            "",
            "## Summary",
            "",
            session.summary.isEmpty ? "_No summary._" : session.summary,
            "",
            "## Output",
            "",
            "```text",
            session.outputTail.isEmpty ? "(no output)" : session.outputTail,
            "```",
            "",
        ]
        lines = lines.map { SecretRedactor.redactAppText($0) }
        try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        exportNotice = "Exported to \(url.lastPathComponent)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: session.kind.icon)
                    .font(.system(size: 22))
                    .foregroundStyle(session.status == .completed ? .green : (session.status == .failed ? .orange : appTheme.accentColor))
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.title).appFont(.title3, weight: .bold)
                    Text("\(session.kind.displayName) · \(session.status.displayName)" + (session.projectName.isEmpty ? "" : " · \(session.projectName)") + " · started \(session.startedAt.formatted(date: .abbreviated, time: .shortened))")
                        .appFont(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }.controlSize(.small).keyboardShortcut(.cancelAction)
            }
            if !session.summary.isEmpty {
                Text(session.summary)
                    .appFont(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !session.outputTail.isEmpty {
                ScrollView {
                    Text(session.outputTail)
                        .font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.10)))
            }
            HStack {
                if !session.outputTail.isEmpty {
                    Button("Copy Output") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(session.outputTail, forType: .string)
                    }
                    .controlSize(.small)
                    Button("Export Markdown…") { exportMarkdown() }
                        .controlSize(.small)
                        .help("Save this session as a Markdown file with summary and output")
                }
                if let exportNotice {
                    Text(exportNotice).appFont(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }.controlSize(.small)
            }
        }
        .padding(18)
        .frame(width: 700, height: 500)
        .background(canvas)
    }
}
