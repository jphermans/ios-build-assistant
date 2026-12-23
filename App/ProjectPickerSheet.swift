import SwiftUI

/// Database-backed project picker. Lists projects stored in settings.sqlite3;
/// opening a project always loads its files from SQLite (materialized to the
/// working folder for Xcode build tools). Import from Disk is the explicit path
/// to add an existing folder/.xcodeproj/.iosproject into the database.
struct ProjectPickerSheet: View {
    let title: String
    let subtitle: String
    let onOpen: (StoredProject) -> Void
    let onImport: () -> Void
    let onClose: () -> Void

    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale
    @State private var projects: [StoredProject] = []
    @State private var selectedID: String?
    @State private var pendingDelete: StoredProject?
    @State private var errorMessage: String?

    private var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    private var selectedProject: StoredProject? {
        guard let selectedID else { return nil }
        return projects.first(where: { $0.id == selectedID })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "cylinder.split.1x2.fill")
                    .foregroundStyle(.tint)
                    .font(.system(size: 20 * appFontScale, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).appFont(.title3, weight: .bold)
                    Text(subtitle).appFont(.caption).foregroundStyle(.secondary)
                }
            }
            if projects.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "tray").font(.system(size: 28 * appFontScale)).foregroundStyle(.secondary)
                    Text("No projects in the database yet").appFont(.headline)
                    Text("Create a project with New Project, or import an existing project folder/.xcodeproj/.iosproject once. After that, projects are loaded from settings.sqlite3.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(projects) { project in
                            projectRow(project)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .frame(maxHeight: 300)
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle.fill")
                    .appFont(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Button {
                    onImport()
                } label: {
                    Label("Import from Disk…", systemImage: "square.and.arrow.down")
                }
                .help("Import an existing project folder, .xcodeproj, .xcworkspace or .iosproject into settings.sqlite3 once")
                Spacer()
                Button("Cancel") { onClose() }.keyboardShortcut(.cancelAction)
                Button("Open") {
                    if let selectedProject { onOpen(selectedProject) }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentColor)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedProject == nil)
            }
        }
        .padding(20)
        .frame(width: 620)
        .background(canvas)
        .onAppear { reload() }
        .alert("Delete project?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
            Button("Cancel", role: .cancel) { pendingDelete = nil }
            Button("Remove from Database Only") {
                if let project = pendingDelete { removeProject(project, deleteFolder: false) }
            }
            Button("Delete Project and Folder", role: .destructive) {
                if let project = pendingDelete { removeProject(project, deleteFolder: true) }
            }
        } message: {
            Text(pendingDelete.map { "\($0.name) and its \($0.fileCount) files will be deleted from settings.sqlite3.\n\nDelete the working folder on disk too?\n\($0.folderPath)" } ?? "")
        }
    }

    private func projectRow(_ project: StoredProject) -> some View {
        let isSelected = selectedID == project.id
        return HStack(spacing: 10) {
            Image(systemName: "app.badge.checkmark")
                .font(.system(size: 18 * appFontScale, weight: .semibold))
                .foregroundStyle(isSelected ? appAccent : Color.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(project.name).appFont(.callout, weight: .semibold)
                    if !project.version.isEmpty {
                        Text("v\(project.version)").appFont(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(project.bundleID.isEmpty ? project.folderPath : "\(project.bundleID) · \(project.folderPath)")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(project.fileCount) files · \(project.sizeLabel) · updated \(project.updatedLabel)")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 6)
            Button {
                pendingDelete = project
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("Delete this project — choose whether to also delete the working folder on disk")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(isSelected ? appAccent.opacity(0.14) : Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .onTapGesture { selectedID = project.id }
        .onTapGesture(count: 2) { onOpen(project) }
        .contextMenu {
            Button("Open") { onOpen(project) }
            Button("Delete Project…", role: .destructive) { pendingDelete = project }
        }
    }

    private func removeProject(_ project: StoredProject, deleteFolder: Bool) {
        let result = ProjectFileStore.deleteProject(id: project.id, deletingFolder: deleteFolder)
        if result.databaseRemoved {
            errorMessage = result.errorMessage
        } else {
            errorMessage = result.errorMessage ?? "Could not remove \(project.name) from the database."
        }
        pendingDelete = nil
        reload()
    }

    private func reload() {
        projects = ProjectFileStore.projects()
        if let selectedID, !projects.contains(where: { $0.id == selectedID }) {
            self.selectedID = projects.first?.id
        } else if selectedID == nil {
            selectedID = projects.first?.id
        }
    }
}
