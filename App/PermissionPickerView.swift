import SwiftUI

/// Compact checkbox grid for selecting privacy permissions to implement in a
/// prompt. The selection is persisted in the settings SQLite database by the
/// parent view; permissions detected automatically from the prompt are shown too.
struct PermissionPickerView: View {
    @Binding var selected: Set<AppPermission>
    let autoDetected: [AppPermission]
    @Environment(\.colorScheme) private var appearance
    @Environment(\.appFontScale) private var appFontScale
    @Environment(\.appAccent) private var appAccent
    @State private var expanded = false

    private var effective: [AppPermission] {
        AppPermission.allCases.filter { selected.contains($0) || autoDetected.contains($0) }
    }

    private var summary: String {
        if selected.isEmpty && autoDetected.isEmpty { return "None selected" }
        var parts: [String] = []
        if !selected.isEmpty { parts.append("\(selected.count) selected") }
        if !autoDetected.isEmpty { parts.append("\(autoDetected.count) from prompt") }
        return parts.joined(separator: " · ")
    }

    private var effectiveText: String {
        if effective.isEmpty { return "No permissions will be implemented. Prompts that mention camera, photos, location, notifications, etc. are detected automatically." }
        let names = effective.map(\.displayName).joined(separator: ", ")
        return "Will implement: \(names) — Info.plist usage descriptions are added to project.yml and the coding agent receives the real API call guidance."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 12 * appFontScale, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("Permissions to implement").appFont(.caption, weight: .semibold)
                Text(summary).appFont(.caption2).foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if !selected.isEmpty {
                    Button("Clear") { selected.removeAll() }
                        .controlSize(.small)
                        .help("Clear the manually selected permissions")
                }
                Button(expanded ? "Hide" : "Choose…") { expanded.toggle() }
                    .controlSize(.small)
                    .help("Select permissions the created or edited app should implement")
            }
            Text(effectiveText)
                .appFont(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if expanded {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 8)], alignment: .leading, spacing: 4) {
                        ForEach(AppPermission.allCases) { permission in
                            Toggle(isOn: Binding(
                                get: { selected.contains(permission) },
                                set: { on in
                                    if on { selected.insert(permission) } else { selected.remove(permission) }
                                }
                            )) {
                                HStack(spacing: 4) {
                                    Text(permission.displayName).appFont(.caption2)
                                    if autoDetected.contains(permission) {
                                        Image(systemName: "sparkles")
                                            .font(.system(size: 8 * appFontScale))
                                            .foregroundStyle(appAccent)
                                            .help("Detected automatically from the prompt")
                                    }
                                }
                            }
                            .toggleStyle(.checkbox)
                        }
                    }
                    .padding(8)
                }
                .frame(maxHeight: 175)
                .background(.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text("Selection is saved in settings.sqlite3 (project.permissions.selected.v1) and in the New Project draft; the resulting Info.plist keys are stored in project.yml and the project_files table.")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }
}
