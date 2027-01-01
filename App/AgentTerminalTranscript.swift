import SwiftUI
import Combine
import AppKit
import UniformTypeIdentifiers

/// Phase 4/5: user-visible transcript of the optional agent terminal. Events
/// are recorded by AgentTerminalSession and shown next to Live agent output so
/// the user can see folder-trust waits, commands, output, exit codes,
/// background jobs with live state/output and terminal-created backups.
enum AgentTerminalEventKind: String, Codable {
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

struct AgentTerminalEvent: Identifiable, Equatable, Codable {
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

/// Phase 5: persists the latest transcript per project in SQLite so it
/// survives closing the app. Only the most recent events are kept and long
/// fields are clipped to keep the settings database compact.
enum AgentTerminalTranscriptHistory {
    static let keyPrefix = "agent.terminal.transcript."
    static let maxEvents = 80
    static let maxFieldCharacters = 4_000
    /// Retention: keep the 20 most recently used project transcripts and prune
    /// any transcript that has not been updated for 30 days.
    static let maxSavedFolders = 20
    static let retentionInterval: TimeInterval = 30 * 24 * 60 * 60
    private static let saveQueue = DispatchQueue(label: "io.jphsystems.IOSBuildAssistant.transcript-history", qos: .utility)

    static func key(for folder: URL) -> String {
        keyPrefix + ProjectBackupStore.projectHash(for: AgentTerminalSettings.canonicalFolder(folder))
    }

    static func load(folder: URL) -> [AgentTerminalEvent] {
        saveQueue.sync {
            guard let raw = SettingsDatabase.string(forKey: key(for: folder)),
                  let data = raw.data(using: .utf8),
                  let events = try? JSONDecoder().decode([AgentTerminalEvent].self, from: data) else {
                return []
            }
            let secrets = SettingsDatabase.tokenValues()
            return events.map { SecretRedactor.redact($0, extraSecrets: secrets) }
        }
    }

    /// Applies the saved-transcript retention policy. `keepingKey` protects the
    /// transcript currently being written/loaded. Older rows and rows beyond
    /// `maxSavedFolders` are removed; transcript output holds project paths and
    /// command results, so it should not accumulate indefinitely.
    static func enforceRetention(keepingKey: String? = nil, now: Date = Date()) {
        let cutoff = now.timeIntervalSince1970 - retentionInterval
        var kept = 0
        for entry in SettingsDatabase.entries(withPrefix: keyPrefix) {
            if entry.key == keepingKey {
                kept += 1
                continue
            }
            if entry.updatedAt < cutoff || kept >= maxSavedFolders {
                SettingsDatabase.remove(forKey: entry.key)
            } else {
                kept += 1
            }
        }
    }

    static func savedCount() -> Int {
        saveQueue.sync {
            enforceRetention(keepingKey: nil)
            return SettingsDatabase.entries(withPrefix: keyPrefix).count
        }
    }

    private static func persistNow(_ events: [AgentTerminalEvent], folder: URL) {
        let secrets = SettingsDatabase.tokenValues()
        let clipped = events.suffix(maxEvents).map { event -> AgentTerminalEvent in
            let safe = SecretRedactor.redact(event, extraSecrets: secrets)
            return AgentTerminalEvent(
                id: safe.id,
                timestamp: safe.timestamp,
                kind: safe.kind,
                title: clip(safe.title),
                command: safe.command.map(clip),
                detail: safe.detail.map(clip),
                output: safe.output.map(clip),
                exitCode: safe.exitCode,
                duration: safe.duration,
                sessionID: safe.sessionID,
                folder: safe.folder,
                isError: safe.isError
            )
        }
        guard let data = try? JSONEncoder().encode(clipped),
              let json = String(data: data, encoding: .utf8) else { return }
        let currentKey = key(for: folder)
        _ = SettingsDatabase.set(json, forKey: currentKey)
        enforceRetention(keepingKey: currentKey)
        SessionHistorySearch.indexTranscript(events: clipped, folder: folder)
    }

    /// Synchronous save used by tests or callers that need immediate durability.
    static func save(_ events: [AgentTerminalEvent], folder: URL) {
        saveQueue.sync { persistNow(events, folder: folder) }
    }

    /// Serializes clipboard/text saves off the main actor so appending terminal
    /// events never blocks SwiftUI or the terminal reader on SQLite I/O.
    static func saveAsync(_ events: [AgentTerminalEvent], folder: URL) {
        saveQueue.async { persistNow(events, folder: folder) }
    }

    /// Waits for all queued transcript saves to finish.
    static func flush() {
        saveQueue.sync {}
    }

    static func clear(folder: URL) {
        saveQueue.sync { SettingsDatabase.remove(forKey: key(for: folder)) }
    }

    static func clearAll() {
        saveQueue.sync {
            for key in SettingsDatabase.keys() where key.hasPrefix(keyPrefix) {
                SettingsDatabase.remove(forKey: key)
            }
        }
    }

    private static func clip(_ value: String) -> String {
        guard value.count > maxFieldCharacters else { return value }
        return String(value.prefix(maxFieldCharacters)) + "\n… clipped in saved transcript."
    }

    static func plainText(for events: [AgentTerminalEvent]) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        var lines: [String] = ["Agent Terminal transcript — \(events.count) event\(events.count == 1 ? "" : "s")", ""]
        for event in events {
            var header = "[\(formatter.string(from: event.timestamp))] [\(event.kind.rawValue.uppercased())] \(event.title)"
            if let exitCode = event.exitCode, event.kind == .commandFinished {
                header += " · exit \(exitCode)"
            }
            if let duration = event.duration, event.kind == .commandFinished {
                header += String(format: " · %.2fs", duration)
            }
            lines.append(header)
            if let folder = event.folder, !folder.isEmpty { lines.append("  folder: \(folder)") }
            if let sessionID = event.sessionID, !sessionID.isEmpty { lines.append("  session: \(sessionID)") }
            if let command = event.command, !command.isEmpty { lines.append("  $ \(command)") }
            if let detail = event.detail, !detail.isEmpty { lines.append("  \(detail)") }
            if event.isError { lines.append("  status: error") }
            if let output = event.output, !output.isEmpty {
                for line in output.split(whereSeparator: { $0.isNewline }) {
                    lines.append("  | \(line)")
                }
            }
            lines.append("")
        }
        return SecretRedactor.redactAppText(lines.joined(separator: "\n"))
    }
}

@MainActor final class AgentTerminalTranscript: ObservableObject {
    @Published private(set) var events: [AgentTerminalEvent] = []
    @Published private(set) var backgroundStatuses: [String: AgentTerminalBackgroundStatus] = [:]
    @Published private(set) var hasSavedHistory = false
    private var boundFolder: URL?
    private var stopHandler: ((String) -> Void)?
    private var backgroundStatusHandler: ((String) -> AgentTerminalBackgroundStatus?)?

    func bind(to folder: URL?) {
        boundFolder = folder.map { AgentTerminalSettings.canonicalFolder($0) }
        refreshSavedHistoryAvailability()
    }

    func refreshSavedHistoryAvailability() {
        guard let boundFolder else {
            hasSavedHistory = false
            return
        }
        hasSavedHistory = !AgentTerminalTranscriptHistory.load(folder: boundFolder).isEmpty
    }

    func reset() {
        events = []
        backgroundStatuses = [:]
        stopHandler = nil
        backgroundStatusHandler = nil
        refreshSavedHistoryAvailability()
    }

    func append(_ event: AgentTerminalEvent) {
        let safe = SecretRedactor.redact(event, extraSecrets: SettingsDatabase.tokenValues())
        events.append(safe)
        if events.count > 160 {
            events.removeFirst(events.count - 160)
        }
        persistCurrentEventsAsync()
    }

    private func persistCurrentEventsAsync() {
        guard let boundFolder, !events.isEmpty else { return }
        let snapshot = Array(events)
        AgentTerminalTranscriptHistory.saveAsync(snapshot, folder: boundFolder)
        hasSavedHistory = true
    }

    func restoreLastTranscript() {
        guard let boundFolder else { return }
        let saved = AgentTerminalTranscriptHistory.load(folder: boundFolder)
        guard !saved.isEmpty else {
            hasSavedHistory = false
            return
        }
        events = saved
        backgroundStatuses = [:]
        hasSavedHistory = true
    }

    func clearTranscript() {
        events = []
        backgroundStatuses = [:]
        if let boundFolder {
            AgentTerminalTranscriptHistory.clear(folder: boundFolder)
        }
        hasSavedHistory = false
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

    func stopAllBackground() {
        let ids = activeBackgroundIDs
        for id in ids {
            stopHandler?(id)
        }
    }

    func setBackgroundStatusHandler(_ handler: @escaping (String) -> AgentTerminalBackgroundStatus?) {
        backgroundStatusHandler = handler
    }

    func clearBackgroundStatusHandler() {
        backgroundStatusHandler = nil
    }

    func refreshBackgroundStatuses() {
        guard let backgroundStatusHandler else { return }
        var updated = backgroundStatuses
        let ids = events.filter { $0.kind == .backgroundStarted }.compactMap(\.sessionID)
        for id in ids {
            if let status = backgroundStatusHandler(id) {
                updated[id] = status
            }
        }
        if updated != backgroundStatuses {
            backgroundStatuses = updated
        }
    }

    var plainText: String {
        AgentTerminalTranscriptHistory.plainText(for: events)
    }

    /// Project folder the terminal transcript is bound to (shown in the panel
    /// and included in debugging exports).
    var boundFolderPath: String? {
        boundFolder?.path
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
    @State private var now = Date()
    private let refreshTimer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var statusText: String {
        if transcript.events.isEmpty { return transcript.hasSavedHistory ? "SAVED" : "IDLE" }
        if transcript.hasUnresolvedTrustPrompt { return "WAITING FOR TRUST" }
        if busy { return "LIVE" }
        if !transcript.activeBackgroundIDs.isEmpty { return "BACKGROUND" }
        if transcript.events.last?.isError == true { return "ATTENTION" }
        return "DONE"
    }

    private var statusColor: Color {
        if transcript.hasUnresolvedTrustPrompt { return Color(red: 1.0, green: 0.72, blue: 0.32) }
        if busy || !transcript.activeBackgroundIDs.isEmpty { return Color(red: 0.42, green: 0.96, blue: 0.64) }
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

                if !transcript.activeBackgroundIDs.isEmpty {
                    Button("Stop All") {
                        transcript.stopAllBackground()
                    }
                    .buttonStyle(.borderless)
                    .controlSize(.mini)
                    .foregroundStyle(Color(red: 1.0, green: 0.62, blue: 0.52))
                    .help("Stop every running background terminal session")
                    .accessibilityLabel("Stop all background terminal sessions")
                }

                Text("\(transcript.events.count) event\(transcript.events.count == 1 ? "" : "s")")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.60))

                Button { copyTranscript() } label: { Image(systemName: "doc.on.doc") }
                    .buttonStyle(.borderless)
                    .controlSize(.mini)
                    .foregroundStyle(Color.white.opacity(transcript.events.isEmpty ? 0.28 : 0.68))
                    .disabled(transcript.events.isEmpty)
                    .help("Copy the complete Agent Terminal transcript (selectable text) to the clipboard")
                    .accessibilityLabel("Copy Agent Terminal transcript")
                Button { exportTranscript() } label: { Image(systemName: "square.and.arrow.down") }
                    .buttonStyle(.borderless)
                    .controlSize(.mini)
                    .foregroundStyle(Color.white.opacity(transcript.events.isEmpty ? 0.28 : 0.68))
                    .disabled(transcript.events.isEmpty)
                    .help("Save the complete Agent Terminal transcript to a text file for debugging")
                    .accessibilityLabel("Save Agent Terminal transcript")
                Menu {
                    Button("Copy Transcript") { copyTranscript() }
                        .disabled(transcript.events.isEmpty)
                    Button("Export Transcript…") { exportTranscript() }
                        .disabled(transcript.events.isEmpty)
                    Button("Export Markdown…") { exportMarkdown() }
                        .disabled(transcript.events.isEmpty)
                    Button("Export JSON…") { exportJSON() }
                        .disabled(transcript.events.isEmpty)
                    Divider()
                    Button("Restore Last Run") { transcript.restoreLastTranscript() }
                        .disabled(!transcript.hasSavedHistory)
                    Button("Clear Transcript", role: .destructive) { transcript.clearTranscript() }
                        .disabled(transcript.events.isEmpty && !transcript.hasSavedHistory)
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.62))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Transcript actions — copy, export, restore the last saved run or clear")
                .accessibilityLabel("Agent Terminal transcript actions")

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
                if transcript.events.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(transcript.hasSavedHistory ? "A saved transcript from the last run is available for this project." : "No terminal events yet.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(Color.white.opacity(0.66))
                        if transcript.hasSavedHistory {
                            Button {
                                transcript.restoreLastTranscript()
                            } label: {
                                Label("Restore Last Run", systemImage: "clock.arrow.circlepath")
                            }
                            .controlSize(.small)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    if let folder = transcript.boundFolderPath, !folder.isEmpty {
                        HStack(spacing: 5) {
                            Image(systemName: "folder.fill").font(.system(size: 9))
                            Text(folder)
                                .lineLimit(1)
                                .truncationMode(.middle)
                                .textSelection(.enabled)
                                .help(folder)
                            Spacer(minLength: 4)
                            Text("selectable text · expands live")
                                .foregroundStyle(Color.white.opacity(0.38))
                        }
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.56))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Color.white.opacity(0.025))
                    }
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(alignment: .leading, spacing: 8) {
                                ForEach(Array(transcript.events.enumerated()), id: \.element.id) { index, event in
                                    eventRow(event, index: index)
                                        .id(event.id)
                                }
                                Color.clear.frame(height: 1).id("agentTerminalBottom")
                            }
                            .padding(10)
                        }
                        .frame(height: 240)
                        .onAppear { scrollTerminalToBottom(proxy) }
                        .onChange(of: transcript.events) { _, _ in scrollTerminalToBottom(proxy) }
                        .onChange(of: transcript.backgroundStatuses) { _, _ in scrollTerminalToBottom(proxy) }
                        .onChange(of: expanded) { _, _ in scrollTerminalToBottom(proxy, delay: 0.1) }
                        .onChange(of: busy) { _, _ in scrollTerminalToBottom(proxy) }
                        .onReceive(refreshTimer) { _ in
                            if busy || !transcript.activeBackgroundIDs.isEmpty {
                                scrollTerminalToBottom(proxy)
                            }
                        }
                    }
                }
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
        .onReceive(refreshTimer) { date in
            let hasActiveBackground = !transcript.activeBackgroundIDs.isEmpty
            guard busy || hasActiveBackground else { return }
            now = date
            if hasActiveBackground {
                transcript.refreshBackgroundStatuses()
            }
        }
    }

    @ViewBuilder
    private func eventRow(_ event: AgentTerminalEvent, index: Int) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(spacing: 2) {
                Image(systemName: icon(for: event))
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(color(for: event))
                    .frame(width: 14)
                    .padding(.top, 1)
                Text(String(format: "%02d", index + 1))
                    .font(.system(size: 8, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.30))
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(event.timestamp, format: .dateTime.hour().minute().second())
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.44))
                        .textSelection(.enabled)
                    Text(event.kind.rawValue.uppercased())
                        .font(.system(size: 8, weight: .heavy, design: .monospaced))
                        .foregroundStyle(color(for: event).opacity(0.92))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(color(for: event).opacity(0.10), in: RoundedRectangle(cornerRadius: 3))
                        .textSelection(.enabled)
                    Text(event.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .textSelection(.enabled)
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
                if event.kind == .backgroundStarted, let sid = event.sessionID {
                    backgroundStatusRow(event: event, sessionID: sid)
                }
                if let output = event.output, !output.isEmpty {
                    Text(output)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.vertical, 2)
    }

    @ViewBuilder
    private func backgroundStatusRow(event: AgentTerminalEvent, sessionID: String) -> some View {
        let running = transcript.activeBackgroundIDs.contains(sessionID)
        let status = transcript.backgroundStatuses[sessionID]
        let elapsed = max(0, now.timeIntervalSince(event.timestamp))
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(running ? "RUNNING" : "EXITED")
                    .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                    .foregroundStyle(running ? Color(red: 0.42, green: 0.96, blue: 0.64) : Color.white.opacity(0.56))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background((running ? Color(red: 0.42, green: 0.96, blue: 0.64) : Color.white).opacity(0.10), in: Capsule())
                    .overlay(Capsule().strokeBorder((running ? Color(red: 0.42, green: 0.96, blue: 0.64) : Color.white).opacity(0.24)))
                Text(running ? String(format: "%.0fs elapsed", elapsed) : "background session finished")
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.56))
                if running {
                    ProgressView().controlSize(.mini).scaleEffect(0.65)
                }
            }
            if let status, !status.output.isEmpty {
                Text(status.output)
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.80))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.black.opacity(0.24), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .textSelection(.enabled)
            } else if running {
                Text("Waiting for output…")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.52))
            }
        }
        .padding(.top, 2)
    }

    private func scrollTerminalToBottom(_ proxy: ScrollViewProxy, delay: Double = 0) {
        let work = {
            withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo("agentTerminalBottom", anchor: .bottom) }
        }
        Task { @MainActor in work() }
        if delay > 0 {
            Task { @MainActor in try? await Task.sleep(nanoseconds: UInt64((delay) * 1_000_000_000)); work() }
        }
    }

    private func copyTranscript() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript.plainText, forType: .string)
    }

    private func exportTranscript() {
        let panel = NSSavePanel()
        panel.title = "Export Agent Terminal Transcript"
        panel.nameFieldStringValue = "Agent-Terminal-Transcript.txt"
        panel.allowedContentTypes = [.plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? transcript.plainText.write(to: url, atomically: true, encoding: .utf8)
    }

    private func exportMarkdown() {
        let panel = NSSavePanel()
        panel.title = "Export Agent Terminal Transcript as Markdown"
        panel.nameFieldStringValue = "Agent-Terminal-Transcript.md"
        panel.allowedContentTypes = [.init(filenameExtension: "md") ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let markdown = SessionTranscriptExport.markdown(events: transcript.events)
        try? markdown.write(to: url, atomically: true, encoding: .utf8)
    }

    private func exportJSON() {
        let panel = NSSavePanel()
        panel.title = "Export Agent Terminal Transcript as JSON"
        panel.nameFieldStringValue = "Agent-Terminal-Transcript.json"
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let json = SessionTranscriptExport.json(events: transcript.events)
        try? json.write(to: url, atomically: true, encoding: .utf8)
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
