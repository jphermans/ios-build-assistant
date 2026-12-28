import SwiftUI
import AppKit

/// Interactive PTY shell sheet for trusted folders. Every submitted command is
/// gated: safe read-only commands run after folder trust, always-allowed
/// commands run directly, and everything else asks for approval first. Output
/// is secret-redacted and the latest transcript is saved via
/// AgentTerminalTranscript retention.
@MainActor
struct InteractiveTerminalSheet: View {
    let initialFolder: URL?
    let onClose: () -> Void

    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale
    @StateObject private var transcript = AgentTerminalTranscript()
    @State private var trustedFolders: [URL] = []
    @State private var selectedFolderPath = ""
    @State private var session: AgentTerminalPTYSession?
    @State private var output = ""
    @State private var input = ""
    @State private var pendingCommand: String?
    @State private var errorMessage: String?
    @State private var infoMessage: String?
    @State private var shellRunning = false
    @State private var history: [String] = []
    @State private var historyIndex: Int?
    @State private var readOnly = AgentTerminalSettings.isReadOnly

    private var selectedFolder: URL? {
        trustedFolders.first(where: { $0.path == selectedFolderPath })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 18 * appFontScale, weight: .semibold))
                    .foregroundStyle(appAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Interactive PTY Terminal")
                        .appFont(.headline, weight: .semibold)
                    Text("A real bash shell over a pseudo-terminal for a trusted folder. Safe read-only commands run after folder trust; every other command asks for approval before it is sent.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button("Close") {
                    stopSession()
                    onClose()
                }
                .controlSize(.small)
            }

            if !AgentTerminalSettings.isEnabled {
                Label("Agent Terminal is off. Enable it in Settings → Terminal first.", systemImage: "exclamationmark.triangle.fill")
                    .appFont(.caption)
                    .foregroundStyle(.orange)
            } else if trustedFolders.isEmpty {
                Label("No trusted folders yet. Trust a project folder above before opening an interactive shell.", systemImage: "folder.badge.questionmark")
                    .appFont(.caption)
                    .foregroundStyle(.orange)
            } else {
                HStack(spacing: 8) {
                    Text("Folder")
                        .appFont(.caption, weight: .semibold)
                    Picker("Trusted folder", selection: $selectedFolderPath) {
                        ForEach(trustedFolders, id: \.path) { folder in
                            Text(folder.path).tag(folder.path)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(shellRunning)
                    Spacer(minLength: 4)
                    if shellRunning {
                        Button("Ctrl-C") { session?.sendInterrupt() }
                            .controlSize(.small)
                            .help("Send an interrupt character to the running foreground process")
                        Button("Stop Shell") { stopSession() }
                            .controlSize(.small)
                            .tint(.red)
                        Button("Restart") {
                            stopSession()
                            startSession()
                        }
                        .controlSize(.small)
                    } else {
                        Button {
                            startSession()
                        } label: {
                            Label("Start Shell", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(appAccent)
                        .controlSize(.small)
                        .disabled(selectedFolder == nil)
                    }
                }
                .onChange(of: selectedFolderPath) {
                    if let folder = selectedFolder {
                        transcript.bind(to: folder)
                    }
                }
                ScrollViewReader { proxy in
                    ScrollView {
                        Text(output.isEmpty ? (shellRunning ? "Starting shell…" : "Press Start Shell to open an interactive bash session.") : output)
                            .font(.system(size: 11.5 * appFontScale, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .id("pty-bottom")
                    }
                    .frame(minHeight: 260, maxHeight: 340)
                    .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .onChange(of: output) {
                        proxy.scrollTo("pty-bottom", anchor: .bottom)
                    }
                }
                HStack(spacing: 8) {
                    TextField(readOnly ? "Read-only mode — typing disabled" : "Enter a command for the PTY shell", text: $input)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12 * appFontScale, design: .monospaced))
                        .disabled(!shellRunning || readOnly)
                        .onSubmit { submitInput() }
                        .onKeyPress(.upArrow) { recallHistory(offset: -1); return .handled }
                        .onKeyPress(.downArrow) { recallHistory(offset: 1); return .handled }
                        .accessibilityLabel("Interactive terminal command")
                    Button("Send") { submitInput() }
                        .buttonStyle(.borderedProminent)
                        .tint(appAccent)
                        .controlSize(.small)
                        .disabled(!shellRunning || readOnly || input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Toggle(isOn: Binding(get: { readOnly }, set: { newValue in
                        readOnly = newValue
                        AgentTerminalSettings.isReadOnly = newValue
                    })) {
                        Label("Read-only", systemImage: "lock.fill")
                    }
                    .toggleStyle(.button)
                    .controlSize(.small)
                    .help("Watch output without sending new commands (also disables ↑/↓ history sending)")
                    Button("Clear") {
                        output = ""
                    }
                    .controlSize(.small)
                }
                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let infoMessage {
                    Label(infoMessage, systemImage: "info.circle.fill")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("Output is secret-redacted and the latest transcript is kept in SQLite retention (20 projects / 30 days).")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(minWidth: 680, idealWidth: 760, minHeight: 520, idealHeight: 620)
        .onAppear {
            reloadFolders()
            if session == nil, let folder = selectedFolder ?? initialFolder,
               AgentTerminalSettings.isEnabled, AgentTerminalSettings.isTrusted(folder: folder) {
                selectedFolderPath = folder.path
                startSession()
            }
        }
        .onDisappear { stopSession() }
        .alert("Run this command in the PTY shell?", isPresented: Binding(get: { pendingCommand != nil }, set: { if !$0 { pendingCommand = nil } })) {
            Button("Run Once") { approvePending(always: false) }
            Button("Always Allow in This Folder") { approvePending(always: true) }
            Button("Cancel", role: .cancel) { pendingCommand = nil }
        } message: {
            Text(pendingCommand.map { "\($0)\n\nThis command is not in the safe read-only set, so it needs your approval. It will run in the interactive PTY session for \(selectedFolder?.path ?? "this folder")." } ?? "")
        }
    }

    private func reloadFolders() {
        trustedFolders = AgentTerminalSettings.trustedFolders().map { URL(fileURLWithPath: $0, isDirectory: true) }
        if let initialFolder, trustedFolders.contains(where: { $0.path == initialFolder.standardizedFileURL.resolvingSymlinksInPath().path }) {
            selectedFolderPath = initialFolder.standardizedFileURL.resolvingSymlinksInPath().path
        } else if !trustedFolders.contains(where: { $0.path == selectedFolderPath }) {
            selectedFolderPath = trustedFolders.first?.path ?? ""
        }
    }

    private func startSession() {
        guard AgentTerminalSettings.isEnabled else { return }
        guard let folder = selectedFolder else { return }
        guard AgentTerminalSettings.isTrusted(folder: folder) else {
            errorMessage = "Trust this folder in Settings → Terminal before starting an interactive shell."
            return
        }
        stopSession()
        errorMessage = nil
        infoMessage = nil
        output = ""
        transcript.bind(to: folder)
        do {
            let newSession = try AgentTerminalPTYSession(folder: folder) { chunk in
                DispatchQueue.main.async {
                    let combined = SecretRedactor.redactAppText(output + chunk)
                    output = combined.count > 80_000 ? String(combined.suffix(80_000)) : combined
                }
            }
            session = newSession
            shellRunning = newSession.isRunning
            transcript.append(AgentTerminalEvent(kind: .session, title: "Interactive PTY started", detail: "Interactive bash shell over a pseudo-terminal", folder: folder.path))
            infoMessage = "Interactive PTY running in \(folder.path). Commands are approval-gated."
        } catch {
            errorMessage = error.localizedDescription
            shellRunning = false
        }
    }

    private func stopSession() {
        session?.stop()
        session = nil
        if shellRunning {
            transcript.append(AgentTerminalEvent(kind: .info, title: "Interactive PTY stopped", detail: "Shell process group stopped", folder: selectedFolder?.path))
        }
        shellRunning = false
    }

    private func recallHistory(offset: Int) {
        guard shellRunning, !readOnly, !history.isEmpty else { return }
        if let current = historyIndex {
            let next = current + offset
            if next < 0 || next >= history.count {
                historyIndex = nil
                input = ""
            } else {
                historyIndex = next
                input = history[next]
            }
        } else if offset < 0 {
            historyIndex = history.count - 1
            input = history[history.count - 1]
        }
    }

    private func submitInput() {
        let command = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !readOnly else { return }
        guard !command.isEmpty, shellRunning else { return }
        if history.last != command {
            history.append(command)
            if history.count > 100 { history.removeFirst(history.count - 100) }
        }
        historyIndex = nil
        guard let folder = selectedFolder else { return }
        if AgentTerminalSettings.isCommandAlwaysAllowed(command, folder: folder) || AgentTerminalPolicy.isSafeReadOnlyCommand(command) {
            sendApproved(command, folder: folder)
        } else {
            pendingCommand = command
        }
    }

    private func approvePending(always: Bool) {
        guard let command = pendingCommand, let folder = selectedFolder else { return }
        pendingCommand = nil
        if always {
            AgentTerminalSettings.allowCommand(command, folder: folder)
        }
        sendApproved(command, folder: folder)
    }

    private func sendApproved(_ command: String, folder: URL) {
        guard let session else { return }
        if session.write(command) {
            input = ""
            errorMessage = nil
            transcript.append(AgentTerminalEvent(kind: .commandStarted, title: "Interactive PTY command", command: command, detail: "Sent to the interactive PTY shell", folder: folder.path))
        } else {
            errorMessage = "The PTY shell is not accepting input. Restart the shell."
            shellRunning = false
        }
    }
}

