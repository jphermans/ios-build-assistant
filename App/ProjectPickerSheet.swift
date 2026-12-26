import SwiftUI

/// Database-backed project library. Lists projects stored in settings.sqlite3
/// with search, tags, pinning, archive, duplicate, sort and quick stats;
/// opening a project always loads its files from SQLite.
struct ProjectPickerSheet: View {
    let title: String
    let subtitle: String
    let onOpen: (StoredProject) -> Void
    let onImport: () -> Void
    let onClose: () -> Void
    /// Called after a project is deleted, duplicated, archived, pinned or retagged
    /// so the parent's Recent Projects list refreshes immediately.
    var onProjectsChanged: () -> Void = {}

    @Environment(\.colorScheme) private var appearance
    @Environment(\.appTheme) private var appTheme
    @Environment(\.appAccent) private var appAccent
    @Environment(\.appFontScale) private var appFontScale
    @State private var projects: [StoredProject] = []
    @State private var selectedID: String?
    @State private var pendingDelete: StoredProject?
    @State private var errorMessage: String?
    @State private var searchText = ""
    @State private var showArchived = false
    @State private var sort: ProjectLibrarySort = .lastOpened
    @State private var activeTags: Set<String> = []
    @State private var activeCategories: Set<String> = []
    @State private var editingTagsProject: StoredProject?
    @State private var tagDraft = ""

    private var canvas: Color {
        appTheme.canvas(for: appearance)
    }

    private var visibleProjects: [StoredProject] {
        ProjectLibraryStore.filtered(projects, search: searchText, showArchived: showArchived, tags: activeTags, categories: activeCategories, sort: sort)
    }

    private var selectedProject: StoredProject? {
        guard let selectedID else { return nil }
        return visibleProjects.first(where: { $0.id == selectedID })
    }

    private var allTags: [String] {
        ProjectLibraryStore.allTags(projects)
    }

    private var allCategories: [String] {
        ProjectLibraryStore.allCategories(projects)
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
                libraryControls
                if visibleProjects.isEmpty {
                    Text("No projects match the current search or filters.")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(visibleProjects) { project in
                                projectRow(project)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: 310)
                }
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
                    if let selectedProject { open(selectedProject) }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.accentColor)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedProject == nil)
            }
        }
        .padding(20)
        .frame(width: 760)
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
        .alert("Edit Tags", isPresented: Binding(get: { editingTagsProject != nil }, set: { if !$0 { editingTagsProject = nil } })) {
            TextField("Tags (comma separated)", text: $tagDraft)
            Button("Save") {
                if let project = editingTagsProject {
                    ProjectLibraryStore.setTags(tagDraft.split(separator: ",").map(String.init), folderPath: project.folderPath)
                    reload()
                    onProjectsChanged()
                }
                editingTagsProject = nil
            }
            Button("Cancel", role: .cancel) { editingTagsProject = nil }
        } message: {
            Text("Tags help search and filter projects. Example: client, game, local-only")
        }
    }

    private var libraryControls: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Search name, bundle ID or tags", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Search projects")
                Picker("Sort", selection: $sort) {
                    ForEach(ProjectLibrarySort.allCases) { option in
                        Text(option.rawValue).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 120)
                .controlSize(.small)
                Toggle("Archived", isOn: $showArchived)
                    .toggleStyle(.checkbox)
                    .controlSize(.small)
            }
            if !allCategories.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(allCategories, id: \.self) { category in
                            let active = activeCategories.contains(category)
                            Button {
                                if active { activeCategories.remove(category) } else { activeCategories.insert(category) }
                            } label: {
                                Text(category)
                                    .appFont(.caption2, weight: .semibold)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(active ? appAccent.opacity(0.22) : Color.primary.opacity(0.06), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("Filter projects by App Store category \(category)")
                        }
                    }
                }
            }
            if !allTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(allTags, id: \.self) { tag in
                            let active = activeTags.contains(tag)
                            Button {
                                if active { activeTags.remove(tag) } else { activeTags.insert(tag) }
                            } label: {
                                Text("#\(tag)")
                                    .appFont(.caption2, weight: .semibold)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(active ? appAccent.opacity(0.22) : Color.primary.opacity(0.06), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .help("Filter projects by tag \(tag)")
                        }
                    }
                }
            }
        }
    }

    private func projectRow(_ project: StoredProject) -> some View {
        let isSelected = selectedID == project.id
        let meta = ProjectLibraryStore.metadata(for: project)
        let latestBuild = BuildHistoryStore.latest(folder: project.folderURL)
        return HStack(spacing: 10) {
            Button {
                ProjectLibraryStore.setPinned(!meta.pinned, folderPath: project.folderPath)
                reload()
                onProjectsChanged()
            } label: {
                Image(systemName: meta.pinned ? "pin.fill" : "pin")
                    .font(.system(size: 12 * appFontScale, weight: .semibold))
                    .foregroundStyle(meta.pinned ? appAccent : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(meta.pinned ? "Unpin project" : "Pin project to the top")
            Image(systemName: meta.archived ? "archivebox.fill" : "app.badge.checkmark")
                .font(.system(size: 18 * appFontScale, weight: .semibold))
                .foregroundStyle(isSelected ? appAccent : Color.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(project.name).appFont(.callout, weight: .semibold)
                    if !project.version.isEmpty {
                        Text("v\(project.version)").appFont(.caption).foregroundStyle(.secondary)
                    }
                    ProjectFrameworkBadge(frameworkPluginID: project.frameworkPluginID, compact: true)
                    if meta.archived {
                        Text("ARCHIVED").font(.system(size: 8.5 * appFontScale, weight: .heavy)).foregroundStyle(.secondary)
                    }
                    ForEach(meta.tags, id: \.self) { tag in
                        Text("#\(tag)").appFont(.caption2).foregroundStyle(appAccent)
                    }
                }
                Text(project.bundleID.isEmpty ? project.folderPath : "\(project.bundleID) · \(project.folderPath)")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(project.fileCount) files · \(project.sizeLabel) · updated \(project.updatedLabel)\(meta.lastOpenedAt.map { " · opened \($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")")
                    .appFont(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if let latestBuild {
                    Label("Last build \(latestBuild.success ? "passed" : "failed") · \(latestBuild.durationLabel) · \(latestBuild.date.formatted(date: .abbreviated, time: .shortened))", systemImage: latestBuild.success ? "checkmark.circle.fill" : "xmark.octagon.fill")
                        .appFont(.caption2)
                        .foregroundStyle(latestBuild.success ? Color.green : Color.red)
                        .lineLimit(1)
                } else {
                    Text("No builds recorded yet")
                        .appFont(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 6)
            Button { editTags(project) } label: {
                Image(systemName: "tag")
            }
            .buttonStyle(.borderless)
            .help("Edit tags for this project")
            Button {
                ProjectLibraryStore.setArchived(!meta.archived, folderPath: project.folderPath)
                reload()
                onProjectsChanged()
            } label: {
                Image(systemName: meta.archived ? "archivebox" : "archivebox.fill")
            }
            .buttonStyle(.borderless)
            .help(meta.archived ? "Unarchive project" : "Archive project (hidden unless Archived is shown)")
            Button {
                duplicate(project)
            } label: {
                Image(systemName: "plus.square.on.square")
            }
            .buttonStyle(.borderless)
            .help("Duplicate this project in the library and next to its folder")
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
        .onTapGesture(count: 2) { open(project) }
        .contextMenu {
            Button("Open") { open(project) }
            Button(meta.pinned ? "Unpin" : "Pin") {
                ProjectLibraryStore.setPinned(!meta.pinned, folderPath: project.folderPath)
                reload()
            }
            Button(meta.archived ? "Unarchive" : "Archive") {
                ProjectLibraryStore.setArchived(!meta.archived, folderPath: project.folderPath)
                reload()
            }
            Button("Edit Tags…") { editTags(project) }
            Button("Duplicate") { duplicate(project) }
            Divider()
            Button("Delete Project…", role: .destructive) { pendingDelete = project }
        }
    }

    private func editTags(_ project: StoredProject) {
        tagDraft = ProjectLibraryStore.metadata(for: project.folderPath).tags.joined(separator: ", ")
        editingTagsProject = project
    }

    private func duplicate(_ project: StoredProject) {
        errorMessage = nil
        do {
            let result = try ProjectLibraryStore.duplicateProject(project)
            reload()
            selectedID = result.project.id
            onProjectsChanged()
            errorMessage = "Duplicated as \(result.project.name) (\(result.inserted) files)."
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func open(_ project: StoredProject) {
        ProjectLibraryStore.markOpened(folderPath: project.folderPath)
        onOpen(project)
    }

    private func removeProject(_ project: StoredProject, deleteFolder: Bool) {
        let result = ProjectFileStore.deleteProject(id: project.id, deletingFolder: deleteFolder)
        if result.databaseRemoved {
            ProjectLibraryStore.removeMetadata(folderPath: project.folderPath)
            errorMessage = result.errorMessage
            onProjectsChanged()
        } else {
            errorMessage = result.errorMessage ?? "Could not remove \(project.name) from the database."
        }
        pendingDelete = nil
        reload()
    }

    private func reload() {
        projects = ProjectFileStore.projects()
        let visible = visibleProjects
        if let selectedID, !visible.contains(where: { $0.id == selectedID }) {
            self.selectedID = visible.first?.id
        } else if selectedID == nil {
            selectedID = visible.first?.id
        }
    }
}
