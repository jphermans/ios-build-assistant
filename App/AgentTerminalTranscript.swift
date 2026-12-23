import SwiftUI
import Combine

/// Phase 4: user-visible transcript of the optional agent terminal. Events are
/// recorded by AgentTerminalSession and shown next to Live agent output so the
/// user can see folder-trust waits, commands, output, exit codes, background
/// jobs and terminal-created backups without opening a separate terminal.
enum AgentTerminalEventKind: String {
    case session
    case trustRequired
    case trustResolved
    case commandApprovalRequired
    case commandStarted
    case commandFinished
    case commandDenied
    case backgroundStarted
    case backgroundStopped
    case filesChanged
    case info
}

struct AgentTerminalEvent: Identifiable, Equatable {
    let id: UUID
    let timestamp: Date
    let kind: AgentTerminalEventKind
    let title: String
    let command: String?
    let detail: String?
    let output: String?
    let exitCode: Int32?
    let duration: TimeInterval?
    let sessionID: String?
    let folder: String?
    let isError: Bool

    init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        kind: AgentTerminalEventKind,
        title: String,
        command: String? = nil,
        detail: String? = nil,
        output: String? = nil,
        exitCode: Int32? = nil,
        duration: TimeInterval? = nil,
        sessionID: String? = nil,
        folder: String? = nil,
        isError: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.kind = kind
        self.title = title
        self.command = command
        self.detail = detail
        self.output = output
        self.exitCode = exitCode
        self.duration = duration
        self.sessionID = sessionID
        self.folder = folder
        self.isError = isError
    }
}

@MainActor final class AgentTerminalTranscript: ObservableObject {
    @Published private(set) var events: [AgentTerminalEvent] = []
    private var stopHandler: ((String) -> Void)?

    func reset() {
        events = []
        stopHandler = nil
    }

    func append(_ event: AgentTerminalEvent) {
        events.append(event)
        if events.count > 160 {
            events.removeFirst(events.count - 160)
        }
    }

    func setStopHandler(_ handler: @escaping (String) -> Void) {
        stopHandler = handler
    }

    func clearStopHandler() {
        stopHandler = nil
    }

    func stopBackground(id: String) {
        stopHandler?(id)
    }

    /// Background ids that have started and not yet been reported stopped.
    var activeBackgroundIDs: [String] {
        var active: [String] = []
        var stopped = Set<String>()
        for event in events {
            if event.kind == .backgroundStopped, let id = event.sessionID {
                stopped.insert(id)
            }
        }
        for event in events where event.kind == .backgroundStarted {
            if let id = event.sessionID, !stopped.contains(id), !active.contains(id) {
                active.append(id)
            }
        }
        return active
    }

    var hasUnresolvedTrustPrompt: Bool {
        guard let lastTrust = events.last(where: { $0.kind == .trustRequired || $0.kind == .trustResolved }) else { return false }
        return lastTrust.kind == .trustRequired
    }
}

struct AgentTerminalTranscriptPanel: View {
    @ObservedObject var transcript: AgentTerminalTranscript
    let busy: Bool
    @State private var expanded = true

    private var statusText: String {
        if transcript.events.isEmpty { return "IDLE" }
        if transcript.hasUnresolvedTrustPrompt { return "WAITING FOR TRUST" }
        if busy { return "LIVE" }
        if transcript.events.last?.isError == true { return "ATTENTION" }
        return "DONE"
    }

    private var statusColor: Color {
        if transcript.hasUnresolvedTrustPrompt { return Color(red: 1.0, green: 0.72, blue: 0.32) }
        if busy { return Color(red: 0.42, green: 0.96, blue: 0.64) }
        if transcript.events.last?.isError == true { return Color(red: 1.0, green: 0.58, blue: 0.50) }
        return Color(red: 0.62, green: 0.80, blue: 0.98)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.white.opacity(0.72))
                            .rotationEffect(.degrees(expanded ? 90 : 0))
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color(red: 0.56, green: 0.80, blue: 1.0))
                        Text("Agent Terminal")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.94))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Agent Terminal transcript")
                .accessibilityHint(expanded ? "Collapse Agent Terminal transcript" : "Expand Agent Terminal transcript")

                Text(statusText)
                    .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(statusColor.opacity(0.12), in: Capsule())
                    .overlay(Capsule().strokeBorder(statusColor.opacity(0.26)))

                Spacer(minLength: 4)

                Text("\(transcript.events.count) event\(transcript.events.count == 1 ? "" : "s")")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.60))
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { expanded.toggle() }
                } label: {
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)

            if expanded {
                Divider().overlay(Color.white.opacity(0.08))
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(transcript.events) { event in
                            eventRow(event)
                        }
                    }
                    .padding(10)
                }
                .frame(height: 220)
            }
        }
        .background(
            LinearGradient(
                colors: [Color(red: 0.075, green: 0.095, blue: 0.13), Color(red: 0.055, green: 0.070, blue: 0.095)],
                startPoint: .top,
                endPoint: .bottom
            ),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(statusColor.opacity(busy || transcript.hasUnresolvedTrustPrompt ? 0.36 : 0.18))
        )
        .shadow(color: Color.black.opacity(0.22), radius: 10, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent Terminal transcript")
    }

    @ViewBuilder
    private func eventRow(_ event: AgentTerminalEvent) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon(for: event))
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(color(for: event))
                .frame(width: 14)
                .padding(.top, 1)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(event.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.92))
                    if let exitCode = event.exitCode, event.kind == .commandFinished {
                        Text("exit \(exitCode)")
                            .font(.system(size: 9, weight: .semibold, design: .monospaced))
                            .foregroundStyle(exitCode == 0 ? Color(red: 0.42, green: 0.96, blue: 0.64) : Color(red: 1.0, green: 0.60, blue: 0.48))
                    }
                    if let duration = event.duration, event.kind == .commandFinished {
                        Text(String(format: "%.2fs", duration))
                            .font(.system(size: 9, design: .monospaced))
                            .foregroundStyle(Color.white.opacity(0.45))
                    }
                    Spacer(minLength: 0)
                    if let sid = event.sessionID, event.kind == .backgroundStarted, transcript.activeBackgroundIDs.contains(sid) {
                        Button("Stop") {
                            transcript.stopBackground(id: sid)
                        }
                        .buttonStyle(.borderless)
                        .controlSize(.mini)
                        .foregroundStyle(Color(red: 1.0, green: 0.62, blue: 0.52))
                        .help("Stop background session \(sid)")
                    }
                }
                if let folder = event.folder, !folder.isEmpty {
                    Text(folder)
                        .font(.system(size: 9.5, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.54))
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                if let command = event.command, !command.isEmpty {
                    Text(command)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(Color(red: 0.86, green: 0.93, blue: 1.0))
                        .lineLimit(4)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                if let detail = event.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.66))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                if let output = event.output, !output.isEmpty {
                    Text(output.count > 1800 ? String(output.prefix(1800)) + "\n… truncated in transcript; see Live agent output for full result." : output)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.80))
                        .lineLimit(16)
                        .padding(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func icon(for event: AgentTerminalEvent) -> String {
        switch event.kind {
        case .session: return "terminal"
        case .trustRequired: return "folder.badge.questionmark"
        case .trustResolved: return event.isError ? "folder.badge.minus" : "folder.badge.checkmark"
        case .commandApprovalRequired: return "hand.raised.fill"
        case .commandStarted: return "play.fill"
        case .commandFinished: return event.isError ? "xmark.octagon.fill" : "checkmark.circle.fill"
        case .commandDenied: return "nosign"
        case .backgroundStarted: return "clock.arrow.circlepath"
        case .backgroundStopped: return "stop.circle.fill"
        case .filesChanged: return "arrow.uturn.backward.circle.fill"
        case .info: return "info.circle.fill"
        }
    }

    private func color(for event: AgentTerminalEvent) -> Color {
        if event.kind == .trustRequired || event.kind == .commandApprovalRequired { return Color(red: 1.0, green: 0.72, blue: 0.32) }
        if event.isError { return Color(red: 1.0, green: 0.58, blue: 0.50) }
        switch event.kind {
        case .commandFinished: return Color(red: 0.42, green: 0.96, blue: 0.64)
        case .filesChanged: return Color(red: 0.70, green: 0.82, blue: 1.0)
        default: return Color(red: 0.56, green: 0.80, blue: 1.0)
        }
    }
}
