import SwiftUI
import AppKit

/// Build history list with compare-with-previous statistics, Reuse Settings
/// and Rerun actions, plus Open Output and Clear History.
struct BuildHistorySheet: View {
    let projectName: String
    let entries: [BuildHistoryEntry]
    let onRerun: (BuildHistoryEntry) -> Void
    let onReuse: (BuildHistoryEntry) -> Void
    let onClear: () -> Void
    let onClose: () -> Void

    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale
    @State private var selectedID: UUID?

    private var selected: BuildHistoryEntry? {
        entries.first(where: { $0.id == selectedID })
    }

    private var previousForSelected: BuildHistoryEntry? {
        guard let selected, let index = entries.firstIndex(where: { $0.id == selected.id }) else { return nil }
        return entries.indices.contains(index + 1) ? entries[index + 1] : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 18 * appFontScale, weight: .semibold))
                    .foregroundStyle(appAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Build History — \(projectName)")
                        .appFont(.headline, weight: .semibold)
                    Text("Recent builds are stored per project in settings.sqlite3 with redacted log excerpts. Select a build to compare it with the previous one.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button("Done") { onClose() }
                    .controlSize(.small)
            }
            if entries.isEmpty {
                Text("No builds recorded yet. The next build run in this project will appear here.")
                    .appFont(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity, alignment: .center)
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(entries) { entry in
                            row(entry)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 300)
                if let selected {
                    comparisonPanel(selected)
                }
            }
            HStack(spacing: 8) {
                if !entries.isEmpty {
                    Button("Clear History", role: .destructive) {
                        onClear()
                    }
                    .controlSize(.small)
                    .help("Remove all recorded build history for this project")
                }
                Spacer()
                if let selected {
                    Button("Reuse Settings") { onReuse(selected) }
                        .controlSize(.small)
                        .help("Load this build's scheme, configuration, destination, minimum iOS version and export method into the Build form without starting a build")
                    Button {
                        onRerun(selected)
                    } label: {
                        Label("Rerun Build", systemImage: "play.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appAccent)
                    .controlSize(.small)
                    .help("Restore these settings and start a new build")
                }
                Button("Close") { onClose() }
                    .controlSize(.small)
            }
        }
        .padding(18)
        .frame(minWidth: 600, idealWidth: 660, minHeight: 360, maxHeight: 620)
        .onAppear {
            selectedID = entries.first?.id
        }
    }

    private func row(_ entry: BuildHistoryEntry) -> some View {
        let isSelected = selectedID == entry.id
        return HStack(spacing: 9) {
            Image(systemName: entry.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(entry.success ? Color.green : Color.red)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.configurationLabel)
                    .appFont(.callout, weight: .semibold)
                    .lineLimit(1)
                Text("\(entry.date.formatted(date: .abbreviated, time: .shortened)) · \(entry.durationLabel) · \(entry.success ? "Success" : "Failed")")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            if !entry.outputFolder.isEmpty, FileManager.default.fileExists(atPath: entry.outputFolder) {
                Button("Output") {
                    NSWorkspace.shared.open(URL(fileURLWithPath: entry.outputFolder, isDirectory: true))
                }
                .controlSize(.small)
                .help("Reveal this build's output folder in Finder")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(isSelected ? appAccent.opacity(0.14) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .onTapGesture { selectedID = entry.id }
    }

    private func comparisonPanel(_ entry: BuildHistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Label("Selected build", systemImage: "info.circle")
                    .appFont(.caption, weight: .semibold)
                    .foregroundStyle(appAccent)
                Spacer(minLength: 4)
                Text(entry.minimum.isEmpty ? "" : "Minimum iOS \(entry.minimum)")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let previous = previousForSelected {
                let delta = entry.durationSeconds - previous.durationSeconds
                let deltaLabel = String(format: "%+.1fs", delta)
                Text("Compared with previous build (\(previous.date.formatted(date: .abbreviated, time: .shortened))): duration \(deltaLabel)\(entry.success != previous.success ? " · result changed from \(previous.success ? "Success" : "Failed") to \(entry.success ? "Success" : "Failed")" : " · same result")")
                    .appFont(.caption)
                    .foregroundStyle(entry.success == previous.success ? Color.secondary : Color.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("No older build is recorded to compare with yet.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }
            if !entry.logExcerpt.isEmpty {
                ScrollView {
                    Text(entry.logExcerpt)
                        .font(.system(size: 10.5 * appFontScale, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(7)
                }
                .frame(maxHeight: 120)
                .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
        }
        .padding(10)
        .background(.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}
