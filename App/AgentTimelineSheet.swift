import SwiftUI

struct AgentTimelinePresentation: Identifiable {
    let id = UUID()
    let folder: URL
}

/// Checkpoint timeline sheet: every AI prompt and mutating tool step for a
/// project with preview diff, restore (code + `.iosproject` + transcript) and
/// fork from an earlier prompt.
@MainActor
struct AgentTimelineSheet: View {
    let projectFolder: URL
    var onRestored: (AgentCheckpoint) -> Void = { _ in }
    var onFork: ((AgentCheckpoint) -> Void)? = nil

    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.dismiss) private var dismiss

    @State private var checkpoints: [AgentCheckpoint] = []
    @State private var selectedID: UUID?
    @State private var diffs: [CodeDiffFile] = []
    @State private var showDiff = false
    @State private var busy = false
    @State private var statusMessage: String?
    @State private var statusIsError = false

    private var canvas: Color { appTheme.canvas(for: appearance) }
    private var selected: AgentCheckpoint? {
        checkpoints.first { $0.id == selectedID } ?? checkpoints.first
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 24))
                    .foregroundStyle(appAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("AI Checkpoints & Rewind Timeline").appFont(.title3, weight: .bold)
                    Text("\(checkpoints.count) checkpoint\(checkpoints.count == 1 ? "" : "s") · \(projectFolder.lastPathComponent)")
                        .appFont(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .controlSize(.small)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            Divider()
            if checkpoints.isEmpty {
                ContentUnavailableView("No checkpoints yet", systemImage: "clock", description: Text("Checkpoints are recorded after each Edit/Fix with AI prompt and after mutating agent tool steps for this project."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(checkpoints) { checkpoint in
                                Button { selectedID = checkpoint.id } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Image(systemName: checkpoint.kind.icon)
                                                .font(.system(size: 11))
                                                .foregroundStyle(checkpoint.kind == .prompt ? appAccent : .orange)
                                            Text(checkpoint.title)
                                                .font(.system(size: 12, weight: .semibold))
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                        }
                                        HStack(spacing: 5) {
                                            Text(checkpoint.kind.displayName)
                                            Text("·")
                                            Text(checkpoint.createdAt.formatted(date: .abbreviated, time: .shortened))
                                            if checkpoint.totalChangedFileCount > 0 {
                                                Text("· \(checkpoint.totalChangedFileCount) file\(checkpoint.totalChangedFileCount == 1 ? "" : "s")")
                                            }
                                        }
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        if !checkpoint.profileName.isEmpty {
                                            Text(checkpoint.profileName)
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(selected?.id == checkpoint.id ? appAccent.opacity(0.16) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(12)
                    }
                    .frame(width: 300)
                    Divider()
                    VStack(alignment: .leading, spacing: 10) {
                        if let checkpoint = selected {
                            HStack(spacing: 8) {
                                Image(systemName: checkpoint.kind.icon).foregroundStyle(checkpoint.kind == .prompt ? appAccent : .orange)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(checkpoint.title).appFont(.headline)
                                    Text("\(checkpoint.kind.displayName) · \(checkpoint.createdAt.formatted(date: .abbreviated, time: .shortened))" + (checkpoint.profileName.isEmpty ? "" : " · \(checkpoint.profileName)"))
                                        .appFont(.caption2).foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            if let statusMessage {
                                Label(statusMessage, systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle")
                                    .appFont(.caption)
                                    .foregroundStyle(statusIsError ? .orange : .green)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            ScrollView {
                                VStack(alignment: .leading, spacing: 10) {
                                    if !checkpoint.prompt.isEmpty {
                                        checkpointSection("Prompt", text: checkpoint.prompt)
                                    }
                                    if !checkpoint.response.isEmpty {
                                        checkpointSection("Result / transcript", text: checkpoint.response)
                                    }
                                    if !checkpoint.transcript.isEmpty && checkpoint.transcript != checkpoint.prompt && checkpoint.transcript != checkpoint.response {
                                        checkpointSection("Transcript", text: checkpoint.transcript)
                                    }
                                    if !checkpoint.changedFiles.isEmpty {
                                        checkpointSection("Changed files (\(checkpoint.changedFiles.count))", text: checkpoint.changedFiles.joined(separator: "\n"))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            Divider()
                            HStack(spacing: 8) {
                                Button {
                                    diffs = AgentCheckpointStore.previewDiffs(for: checkpoint, projectFolder: projectFolder)
                                    showDiff = true
                                } label: { Label("Preview Diff", systemImage: "plus.forwardslash.minus") }
                                    .controlSize(.small)
                                    .disabled(checkpoint.changedFiles.isEmpty)
                                    .help("Preview the file changes recorded in this checkpoint (backup original → current)")
                                Button {
                                    restore(checkpoint, fork: false)
                                } label: { Label("Restore to Here", systemImage: "arrow.uturn.backward.circle") }
                                    .controlSize(.small)
                                    .disabled(busy)
                                    .help("Revert AI backups newer than this checkpoint, restore the .iosproject snapshot and transcript, and refresh the Xcode project")
                                if onFork != nil {
                                    Button {
                                        restore(checkpoint, fork: true)
                                    } label: { Label("Restore & Fork Prompt", systemImage: "arrow.triangle.branch") }
                                        .controlSize(.small)
                                        .disabled(busy)
                                        .help("Restore to this checkpoint and place its prompt back in the editor to start a new attempt")
                                }
                                if busy { ProgressView().controlSize(.small) }
                                Spacer()
                                Button("Clear Timeline") {
                                    AgentCheckpointStore.clear(projectFolder: projectFolder)
                                    checkpoints = []
                                    statusMessage = "Cleared timeline records for this project. File backups are kept."
                                    statusIsError = false
                                }
                                .controlSize(.small)
                                .help("Remove checkpoint records for this project; file backups remain available to Revert Last AI Edit")
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .frame(width: 1000, height: 700)
        .background(canvas)
        .sheet(isPresented: $showDiff) { CodeDiffSheet(diffs: diffs) }
        .onAppear { reload() }
        .onReceive(NotificationCenter.default.publisher(for: .agentCheckpointAdded)) { _ in reload() }
    }

    private func checkpointSection(_ title: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12 * appFontScale, weight: .semibold)).foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12 * appFontScale, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func reload() {
        checkpoints = AgentCheckpointStore.list(projectFolder: projectFolder)
        if let selectedID, !checkpoints.contains(where: { $0.id == selectedID }) {
            self.selectedID = checkpoints.first?.id
        } else if selectedID == nil {
            selectedID = checkpoints.first?.id
        }
    }

    private func restore(_ checkpoint: AgentCheckpoint, fork: Bool) {
        guard !busy else { return }
        busy = true
        statusMessage = nil
        statusIsError = false
        let folder = projectFolder
        let id = checkpoint.id
        Task {
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try AgentCheckpointStore.restore(id: id, projectFolder: folder)
                }.value
                busy = false
                let changed = result.revertedBackups.count
                statusMessage = "Restored to “\(checkpoint.title)”" + (changed > 0 ? " — reverted \(changed) newer backup\(changed == 1 ? "" : "s")" : "") + (result.restoredProjectFile.map { " and \($0)" } ?? "") + "."
                statusIsError = false
                reload()
                onRestored(checkpoint)
                if fork { onFork?(checkpoint) }
            } catch {
                busy = false
                statusMessage = "Restore failed: \(error.localizedDescription)"
                statusIsError = true
            }
        }
    }
}
