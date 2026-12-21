import Foundation

struct ProjectFileOpenResult {
    let folder: URL
    let project: URL
    let createdScaffold: Bool
    let generatedXcodeProject: Bool
    let messages: [String]
}

enum ProjectFileOpenError: LocalizedError {
    case unsupportedFile(String)
    case folderNeedsAttention(URL)

    var errorDescription: String? {
        switch self {
        case .unsupportedFile(let ext):
            let shown = ext.isEmpty ? "file" : ".\(ext) file"
            return "Choose an .iosproject project file, a .xcodeproj or a .xcworkspace. The selected \(shown) cannot be opened here."
        case .folderNeedsAttention(let folder):
            return "The folder \(folder.path) already exists and has no project.yml or Xcode project. It was left untouched — add a project.yml there or choose a different destination in the project file."
        }
    }
}

/// Opens an Xcode project, workspace or saved `.iosproject` project file from
/// Build & Install. When a `.iosproject` is loaded and no `.xcodeproj` exists,
/// the project is created (scaffold + XcodeGen) or regenerated from project.yml
/// so building can continue without opening Xcode or New Project.
struct ProjectFileLoader {
    var log: (String) -> Void = { _ in }

    func open(_ url: URL, fileManager fm: FileManager = .default) throws -> ProjectFileOpenResult {
        let file = url.standardizedFileURL
        switch file.pathExtension.lowercased() {
        case "xcodeproj", "xcworkspace":
            let folder = file.deletingLastPathComponent()
            return ProjectFileOpenResult(
                folder: folder,
                project: file,
                createdScaffold: false,
                generatedXcodeProject: false,
                messages: ["Opened Xcode project \(file.lastPathComponent)."]
            )
        case ProjectDraft.fileExtension:
            let draft = try ProjectDraft.decode(contentsOf: file)
            return try materialize(draft, from: file, fileManager: fm)
        default:
            throw ProjectFileOpenError.unsupportedFile(file.pathExtension)
        }
    }

    func materialize(_ draft: ProjectDraft, from draftURL: URL, fileManager fm: FileManager = .default) throws -> ProjectFileOpenResult {
        let name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let organization = draft.organization.trimmingCharacters(in: .whitespacesAndNewlines)
        let minimum = draft.minimum.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = draft.version.trimmingCharacters(in: .whitespacesAndNewlines)
        // Validate the saved fields with the same rules as New Project.
        let probe = NewProjectRequest(
            name: name,
            organization: organization,
            minimum: minimum,
            version: version,
            devices: draft.devices,
            destination: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        )
        if let issue = probe.validationError(fileManager: fm, allowExistingFolder: true) {
            throw BuildError("The project file cannot be used: \(issue)")
        }

        let parent = draftURL.deletingLastPathComponent().standardizedFileURL

        // 1. The project file may be saved inside an existing Xcode project folder.
        if let existing = findXcodeProject(in: parent) {
            return ProjectFileOpenResult(
                folder: parent,
                project: existing,
                createdScaffold: false,
                generatedXcodeProject: false,
                messages: ["Opened existing Xcode project \(existing.lastPathComponent) next to \(draftURL.lastPathComponent)."]
            )
        }

        // 2. A project.yml next to the project file: recreate only the missing .xcodeproj.
        if fm.fileExists(atPath: parent.appendingPathComponent("project.yml").path) {
            let project = try generateWithXcodegen(in: parent, expectedName: name, fileManager: fm)
            var messages = ["Found project.yml without an Xcode project — XcodeGen created \(project.lastPathComponent)."]
            if !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages.append("The saved AI prompt stays available in \(draftURL.lastPathComponent); it is not run automatically.")
            }
            return ProjectFileOpenResult(
                folder: parent,
                project: project,
                createdScaffold: false,
                generatedXcodeProject: true,
                messages: messages
            )
        }

        // 3. Otherwise use the saved destination (or the folder around the project file).
        let destination: URL
        let trimmedDestination = draft.destinationPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedDestination.isEmpty {
            destination = URL(fileURLWithPath: trimmedDestination, isDirectory: true).standardizedFileURL
        } else if parent.lastPathComponent.caseInsensitiveCompare(name) == .orderedSame {
            destination = parent.deletingLastPathComponent()
        } else {
            destination = parent
        }
        let selectedDraftCapabilities = Set((draft.capabilities ?? []).compactMap { AppleCapability(rawValue: $0) })
        let inferredExtraSigning = draft.extraSigning ?? !AppleCapability.expanded(selected: selectedDraftCapabilities).filter(\.requiresExtraSigning).isEmpty
        let request = NewProjectRequest(name: name, organization: organization, minimum: minimum, version: version, devices: draft.devices, destination: destination, extraSigning: inferredExtraSigning, teamID: draft.extraSigningTeam ?? "")
        let folder = request.folder

        // 3a. The destination folder already contains an Xcode project.
        if let existing = findXcodeProject(in: folder) {
            return ProjectFileOpenResult(
                folder: folder,
                project: existing,
                createdScaffold: false,
                generatedXcodeProject: false,
                messages: ["Opened existing Xcode project \(existing.lastPathComponent) at \(folder.path)."]
            )
        }

        // 3b. The destination folder has project.yml: regenerate the missing Xcode project.
        if fm.fileExists(atPath: folder.appendingPathComponent("project.yml").path) {
            let project = try generateWithXcodegen(in: folder, expectedName: name, fileManager: fm)
            var messages = ["Found project.yml without an Xcode project — XcodeGen created \(project.lastPathComponent)."]
            if !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                messages.append("Saved sources in the folder were kept; the saved AI prompt is not run automatically.")
            }
            return ProjectFileOpenResult(
                folder: folder,
                project: project,
                createdScaffold: false,
                generatedXcodeProject: true,
                messages: messages
            )
        }

        // 3c. An existing folder is only reusable when it holds nothing but the
        // saved project file (or hidden metadata) — never overwrite user sources.
        var folderIsDirectory: ObjCBool = false
        let folderExists = fm.fileExists(atPath: folder.path, isDirectory: &folderIsDirectory)
        if folderExists {
            guard folderIsDirectory.boolValue else {
                throw ProjectFileOpenError.folderNeedsAttention(folder)
            }
            let entries = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [])) ?? []
            let onlyDraftFiles = entries.allSatisfy { entry in
                entry.lastPathComponent.hasPrefix(".") || entry.pathExtension.lowercased() == ProjectDraft.fileExtension
            }
            guard onlyDraftFiles else {
                throw ProjectFileOpenError.folderNeedsAttention(folder)
            }
        }

        // 3d. Create the scaffold and Xcode project so building can continue.
        let acceptedIcon: Data?
        if draft.iconChoice == .accepted, let png = draft.iconPreviewPNG, AppIconGenerator.isUsableIconPNG(png) {
            acceptedIcon = png
        } else {
            acceptedIcon = nil
        }
        let draftPermissions = (draft.selectedPermissions ?? []).compactMap { AppPermission(rawValue: $0) }
        let draftCapabilities = (draft.capabilities ?? []).compactMap { AppleCapability(rawValue: $0) }
        let created = try ProjectCreator(log: log).create(request, appIconPNG: acceptedIcon, allowExistingFolder: folderExists, permissions: draftPermissions, capabilities: draftCapabilities, packages: draft.packages ?? [])
        var messages = ["Created project scaffold from \(draftURL.lastPathComponent) at \(created.folder.path)."]
        if acceptedIcon != nil {
            messages.append("Applied the approved app icon from the project file (AppIcon-1024.png).")
        } else {
            messages.append("No approved custom icon in the project file — using the bundled default app icon (AppIcon-1024.png).")
        }
        messages.append("XcodeGen created \(created.project.lastPathComponent) · scheme \(created.scheme).")
        if !draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            messages.append("The saved AI prompt is kept in \(draftURL.lastPathComponent) but is not run automatically.")
        }
        // Starter scaffold only; the approved icon in the draft was used above.
        return ProjectFileOpenResult(
            folder: created.folder,
            project: created.project,
            createdScaffold: true,
            generatedXcodeProject: true,
            messages: messages
        )
    }

    private func findXcodeProject(in folder: URL, fileManager fm: FileManager = .default) -> URL? {
        guard let entries = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
            return nil
        }
        let workspaces = entries.filter { $0.pathExtension.lowercased() == "xcworkspace" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let projects = entries.filter { $0.pathExtension.lowercased() == "xcodeproj" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        return workspaces.first ?? projects.first
    }

    private func generateWithXcodegen(in folder: URL, expectedName: String, fileManager fm: FileManager = .default) throws -> URL {
        guard SetupChecker.xcodegenVersion() != nil else {
            throw BuildError("XcodeGen is required to create the missing Xcode project. Install it from the Environment panel (or run brew install xcodegen), then try again.")
        }
        log("$ xcodegen generate\n")
        let result = SetupChecker.runCommand("/usr/bin/env", ["xcodegen", "generate"], currentDirectory: folder)
        if !result.output.isEmpty { log(result.output + "\n") }
        guard result.succeeded else {
            let reason = result.output.split(whereSeparator: \.isNewline).last.map(String.init) ?? "XcodeGen failed."
            throw BuildError("XcodeGen could not create the Xcode project from project.yml: \(reason).")
        }
        let expected = folder.appendingPathComponent("\(expectedName).xcodeproj", isDirectory: true)
        if fm.fileExists(atPath: expected.path) { return expected }
        if let found = findXcodeProject(in: folder, fileManager: fm) { return found }
        throw BuildError("XcodeGen finished but no .xcodeproj was created in \(folder.path).")
    }
}
