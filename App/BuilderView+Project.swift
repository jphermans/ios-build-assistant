import SwiftUI
import AppKit
import UniformTypeIdentifiers

extension BuilderView {
    var wizardSteps: [WizardStep] {
        if target == .simulator || !experiencePolicy.showsSigningStep {
            return [.project, .settings, .review]
        }
        return [.project, .settings, .signing, .review]
    }

    var wizardIndex: Int {
        wizardSteps.firstIndex(of: wizardStep) ?? 0
    }

    var canContinue: Bool {
        switch wizardStep {
        case .project:
            return project != nil && !materializingProjectFile && !loadingSchemes && schemes.contains(scheme)
        case .settings:
            return !configuration.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                !minimum.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .signing:
            return true
        case .review:
            return canStart
        }
    }

    func stepTitle(_ step: WizardStep) -> String {
        switch step {
        case .project: return "Open your project"
        case .settings: return "Choose the build"
        case .signing: return "Sign and export"
        case .review: return "Output, install and build"
        }
    }

    func stepQuestion(_ step: WizardStep) -> String {
        switch step {
        case .project: return "Pick an .xcodeproj, .xcworkspace or .iosproject, and choose its shared scheme."
        case .settings: return "Choose configuration, minimum iOS version and where the app will run."
        case .signing: return "Automatic signing or manual profiles, team and export method."
        case .review: return "Choose the output folder and whether to install after building, then start the build."
        }
    }

    func stepIcon(_ step: WizardStep) -> String {
        switch step {
        case .project: return "folder"
        case .settings: return "hammer"
        case .signing: return "signature"
        case .review: return "arrow.down.to.line"
        }
    }

    func refreshRecentProjects() {
        recentProjects = Array(ProjectFileStore.projects().sorted { $0.updatedAt > $1.updatedAt }.prefix(3))
    }

    /// Bundle ID of the loaded project (or last Simulator build) so Devices &
    /// Simulators can pre-select it in Installed Apps and App Data.
    var devicesManagerPreferredBundleID: String? {
        if let build = lastBuild, build.target == .simulator, let bundle = build.bundleID, !bundle.isEmpty {
            return bundle
        }
        guard let project else { return nil }
        let fm = FileManager.default
        let ext = project.pathExtension.lowercased()
        let folder = (ext == "xcodeproj" || ext == "xcworkspace" || ext == ProjectDraft.fileExtension)
            ? project.deletingLastPathComponent()
            : project
        let yml = folder.appendingPathComponent("project.yml")
        let hasDraft = ((try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .contains { $0.pathExtension.lowercased() == ProjectDraft.fileExtension }
        guard fm.fileExists(atPath: yml.path) || hasDraft else { return nil }
        return GitHubPublisher.projectInfo(in: folder).bundleID
    }

    /// Unloads the current project from the screen (never deletes it) and shows
    /// the Start Here hub again.
    func returnToStartScreen() {
        guard !busy, !materializingProjectFile, !fixingWithAI else { return }
        publishTarget = nil
        showingPullSheet = false
        showingProjectPicker = false
        project = nil
        schemes = []
        scheme = ""
        result = nil
        failure = false
        output = nil
        log = ""
        buildErrors = []
        buildFailureExcerpt = ""
        buildFailureSummary = ""
        fixAppliedSummary = nil
        fixError = nil
        fixDiffs = []
        fixOutput = []
        fixTask = nil
        fixingWithAI = false
        projectVersion = nil
        bumpingVersion = false
        versionMessage = nil
        versionError = nil
        recentlyCreatedProject = nil
        wizardStep = .project
        showingWizard = true
        refreshBackupState()
        refreshRecentProjects()
        refreshLocalGitState()
        setIdleStatus()
        status = "Ready — choose how to start."
    }

    func openFilePanelForBuilder() {
        let panel = NSOpenPanel()
        panel.title = "Open Project"
        panel.message = "Choose an .iosproject, .xcodeproj or .xcworkspace to open in Build & Install"
        panel.prompt = "Open"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.treatsFilePackagesAsDirectories = false
        let draftType = UTType(filenameExtension: ProjectDraft.fileExtension) ?? .data
        let projectType = UTType(filenameExtension: "xcodeproj") ?? .data
        let workspaceType = UTType(filenameExtension: "xcworkspace") ?? .data
        panel.allowedContentTypes = [draftType, projectType, workspaceType]
        if panel.runModal() == .OK, let url = panel.url { openProjectURL(url) }
    }

    func wizardProgressLabel(_ step: WizardStep) -> String {
        switch step {
        case .project: return "Project"
        case .settings: return "Build"
        case .signing: return "Signing"
        case .review: return "Output & Install"
        }
    }

    func wizardProgressHint(_ step: WizardStep) -> String {
        switch step {
        case .project: return "Open or create"
        case .settings: return "Simulator or device"
        case .signing: return "Only for devices"
        case .review: return "Where & build"
        }
    }

    func stepHelper(_ step: WizardStep) -> String {
        switch step {
        case .project: return "Pick the app you want to build — create a new one, resume from your library, or open an existing Xcode project."
        case .settings: return "Choose Simulator to test immediately on this Mac without an Apple Developer account, or iPhone/iPad to install on a real device. Simulator builds skip signing."
        case .signing: return "Signing is only needed for real devices. Pick your Apple team or profiles; Simulator builds never ask for this."
        case .review: return "Choose where the build is saved and whether to install or upload it automatically, then press Build. App Store Connect IPAs are only uploaded when you turn on Upload to TestFlight or press the upload button afterwards."
        }
    }

    func projectFolderURL(_ projectURL: URL) -> URL {
        let ext = projectURL.pathExtension.lowercased()
        if ext == "xcodeproj" || ext == "xcworkspace" || ext == ProjectDraft.fileExtension {
            return projectURL.deletingLastPathComponent()
        }
        return projectURL
    }

    func refreshLocalGitState() {
        guard let project else {
            localGitAvailable = false
            gitPushStatus = .empty
            return
        }
        let folder = projectFolderURL(project)
        localGitAvailable = LocalGitHistory.hasGitRepository(folder)
        gitPushStatus = LocalGitHistory.pushStatus(for: folder)
    }

    var pushButtonHelp: String {
        let base = "Publish this project folder to a new or existing GitHub repository using your stored GitHub Personal Access Token (never stored in git remotes or logs)."
        guard gitPushStatus.hasRepository else { return base + " Push can initialize Git for you." }
        if gitPushStatus.needsPush { return gitPushStatus.tooltip + " " + base }
        return base + " " + gitPushStatus.tooltip
    }

    func pushButtonLabel(badgeFontSize: CGFloat = 9.5) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.up.to.line.circle")
            Text("Push to GitHub…")
            if let badge = gitPushStatus.badgeText {
                Text(badge)
                    .font(.system(size: badgeFontSize, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(red: 180 / 255.0, green: 83 / 255.0, blue: 9 / 255.0), in: Capsule())
                    .fixedSize()
            }
        }
    }

    func initializeLocalGitRepository() {
        guard let project, !initializingGit else { return }
        let folder = projectFolderURL(project)
        initializingGit = true
        Task {
            let message = await Task.detached(priority: .userInitiated) { () -> String in
                _ = try? GitHubPublisher.ensureGitignore(in: folder)
                if LocalGitHistory.initializeAndCommit(folder: folder, message: "Initial commit from iOS Build Assistant") {
                    return "Initialized local Git repository (branch main) and committed the current project files."
                }
                if LocalGitHistory.hasGitRepository(folder) {
                    return "Local Git repository already exists."
                }
                return "Could not initialize a local Git repository (git is unavailable or there are no files to commit)."
            }.value
            initializingGit = false
            localGitAvailable = LocalGitHistory.hasGitRepository(folder)
            log += "\n" + message + "\n"
            status = message
        }
    }

    func bumpBuildNumber() {
        bumpProjectVersion(nil)
    }

    func bumpProjectVersion(_ bump: ProjectVersionBump?) {
        guard let project, !bumpingVersion, !busy else { return }
        let folder = projectFolderURL(project)
        let xcodeProject: URL? = project.pathExtension.lowercased() == "xcodeproj" ? project : nil
        bumpingVersion = true
        versionMessage = nil
        versionError = nil
        struct VersionBumpOutcome: Sendable {
            let update: ProjectVersionUpdate
            let log: String
        }
        Task {
            let outcome: Result<VersionBumpOutcome, Error> = await Task.detached(priority: .userInitiated) { () -> Result<VersionBumpOutcome, Error> in
                var bumpLog = ""
                do {
                    let update: ProjectVersionUpdate
                    if let bump {
                        update = try ProjectCreator.bumpMarketingVersion(in: folder, xcodeProject: xcodeProject, bump: bump, log: { bumpLog += $0 })
                    } else {
                        update = try ProjectCreator.bumpBuildNumber(in: folder, xcodeProject: xcodeProject, log: { bumpLog += $0 })
                    }
                    _ = try? ProjectFileStore.syncProject(folder: folder)
                    return .success(VersionBumpOutcome(update: update, log: bumpLog))
                } catch {
                    return .failure(error)
                }
            }.value
            bumpingVersion = false
            switch outcome {
            case .success(let outcome):
                let update = outcome.update
                let output = outcome.log
                projectVersion = update.updated
                versionMessage = "\(update.updated.display) — ready to archive."
                status = "Version updated: \(update.updated.display)"
                if !output.isEmpty {
                    if !log.isEmpty, !log.hasSuffix("\n") { log += "\n" }
                    log += output
                }
            case .failure(let error):
                versionError = error.localizedDescription
                status = "Could not update version: \(error.localizedDescription)"
            }
        }
    }

    func openPublishSheet(for projectURL: URL) {
        let folder: URL
        let ext = projectURL.pathExtension.lowercased()
        if ext == "xcodeproj" || ext == "xcworkspace" || ext == ProjectDraft.fileExtension {
            folder = projectURL.deletingLastPathComponent()
        } else {
            folder = projectURL
        }
        let info = GitHubPublisher.projectInfo(in: folder)
        let description = GitHubPublisher.suggestedDescription(in: folder)
        publishTarget = GitHubPublishTarget(
            folder: folder,
            appName: info.appName,
            initialDescription: description.isEmpty ? nil : description,
            linkedRepo: GitHubPublisher.linkedRepository(forFolder: folder)
        )
    }

    func goBack() {
        guard wizardIndex > 0 else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            wizardStep = wizardSteps[wizardIndex - 1]
        }
    }

    func goNext() {
        guard canContinue, wizardIndex + 1 < wizardSteps.count else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            wizardStep = wizardSteps[wizardIndex + 1]
        }
    }

    var reviewText: String {
        var lines = [project?.lastPathComponent ?? "", "Scheme: \(scheme) • \(configuration)", "Destination: \(target.title) • iOS \(minimum)+"]
        if let projectVersion { lines.append(projectVersion.display) }
        if target != .simulator { lines += ["Signing: \(signing.rawValue) • Export: \(export.rawValue)"] }
        if install, let selected = devices.first(where: { $0.id == device }) { lines += ["Install on: \(selected.label)"] }
        if target != .simulator, export == .appStore, uploadAfterExport, ascConfigured { lines += ["TestFlight: upload after export"] }
        return lines.joined(separator: "\n")
    }

    func openProject() {
        showingProjectPicker = true
    }

    /// Explicit one-time import of an existing project from disk into SQLite,
    /// then opening it from the database.
    func importProjectFromDisk() {
        let panel = NSOpenPanel()
        panel.message = "Import an existing project folder, .xcodeproj, .xcworkspace or .iosproject into settings.sqlite3"
        panel.prompt = "Import"
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.treatsFilePackagesAsDirectories = false
        if panel.runModal() == .OK, let url = panel.url { importProject(url) }
    }

    func importProject(_ url: URL) {
        importingProject = true
        failure = false
        status = "Importing \(url.lastPathComponent) into the database…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try ProjectFileStore.importProject(from: url) }
            DispatchQueue.main.async {
                importingProject = false
                switch result {
                case .success(let sync):
                    log += "Imported \(sync.project.name): \(sync.inserted) new, \(sync.updated) updated, \(sync.unchanged) unchanged files into settings.sqlite3 (project \(sync.project.id)).\n"
                    openStoredProject(id: sync.project.id)
                case .failure(let error):
                    setError(error.localizedDescription)
                }
            }
        }
    }

    /// Resolves a project URL/folder to its database row (importing once when
    /// it is a newly created or external project) and loads it from SQLite.
    func openProjectURL(_ url: URL) {
        if recentlyCreatedProject != url { recentlyCreatedProject = nil }
        let ext = url.pathExtension.lowercased()
        let folder: URL
        if ext == "xcodeproj" || ext == "xcworkspace" {
            folder = url.deletingLastPathComponent()
        } else if ext == ProjectDraft.fileExtension {
            folder = url.deletingLastPathComponent()
        } else {
            folder = url
        }
        if let stored = ProjectFileStore.project(folder: folder) {
            openStoredProject(id: stored.id)
        } else {
            importProject(url)
        }
    }

    /// Loads a project from the SQLite project library: files are read from
    /// settings.sqlite3 and materialized into the working folder, then schemes
    /// are read from the restored Xcode project.
    func openStoredProject(id: String) {
        materializingProjectFile = true
        failure = false
        status = "Loading project from database…"
        DispatchQueue.global(qos: .userInitiated).async {
            let opened = Result { try ProjectFileStore.materialize(projectID: id, log: { text in DispatchQueue.main.async { if !log.isEmpty, !log.hasSuffix("\n") { log += "\n" }; log += text } }) }
            DispatchQueue.main.async {
                materializingProjectFile = false
                switch opened {
                case .success(let details):
                    let note = details.messages.joined(separator: "\n")
                    if !log.isEmpty, !log.hasSuffix("\n") { log += "\n" }
                    log += note + "\n"
                    guard let xcode = details.xcodeProject else {
                        setError("The project \(details.project.name) has no .xcodeproj in the database. Use Repair or Edit with AI / XcodeGen to regenerate it.")
                        return
                    }
                    status = "Loaded \(details.project.name) from database — reading schemes…"
                    refreshRecentProjects()
                    loadSchemes(xcode)
                case .failure(let error):
                    setError(error.localizedDescription)
                }
            }
        }
    }

    func folderPanel(message: String) -> URL? {
        let panel = NSOpenPanel()
        panel.message = message
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    func scanFolder() {
        guard let directory = folderPanel(message: "Import a project folder into the database") else { return }
        importProject(directory)
    }

    func loadSchemes(_ url: URL) {
        project = url; schemes = []; scheme = ""; loadingSchemes = true
        terminalTranscript.bind(to: url.deletingLastPathComponent().standardizedFileURL)
        projectVersion = nil; versionMessage = nil; versionError = nil
        status = "Reading schemes…"; failure = false
        let root = url.deletingLastPathComponent()
        loadProjectSigningSettings(root: root)
        DispatchQueue.global(qos: .userInitiated).async {
            var repairLog = ""
            let repaired = (try? ProjectCreator.repairAppIconSetup(in: root, log: { repairLog += $0 })) ?? false
            if repaired {
                _ = try? ProjectCreator.regenerateXcodeProject(in: root, log: { repairLog += $0 })
                _ = try? ProjectFileStore.syncProject(folder: root)
            }
            // Show the version the build will actually ship (project.yml is
            // the source of truth), not a stale value from another file.
            let versionInfo = ProjectVersionSync.canonical(in: root, xcodeProject: url).map {
                ProjectVersionInfo(marketingVersion: $0.marketing, buildNumber: $0.build)
            } ?? ProjectVersionResolver.read(in: root, xcodeProject: url)
            let hasTests = UnitTestSupport.hasTestTarget(in: root)
            let details = Result { try tools().schemes(url) }
            DispatchQueue.main.async {
                guard project == url else { return }
                loadingSchemes = false
                projectVersion = versionInfo
                projectHasTests = hasTests
                if !repairLog.isEmpty { log += "\n" + repairLog + (repairLog.hasSuffix("\n") ? "" : "\n") }
                switch details {
                case .success(let list):
                    schemes = list
                    scheme = SchemeResolver.preferredScheme(from: list, project: url)
                    if list.isEmpty { setError("No schemes found. Make sure the scheme is shared.") } else {
                        setIdleStatus()
                        if wizardStep == .project { wizardStep = .settings }
                        showingWizard = true
                    }
                case .failure(let error): setError(error.localizedDescription)
                }
            }
        }
    }

    /// Reads the extra-signing choice and team saved by New Project in project.yml.
    func loadProjectSigningSettings(root: URL) {
        guard let yml = try? String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8) else {
            extraSigning = false
            return
        }
        extraSigning = yml.range(of: #"(?m)^\s*IOSBA_EXTRA_SIGNING:\s*YES\s*$"#, options: .regularExpression) != nil
        if team.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           let regex = try? NSRegularExpression(pattern: #"(?m)^\s*DEVELOPMENT_TEAM:\s*"?([A-Z0-9]{10})"?\s*$"#),
           let match = regex.firstMatch(in: yml, range: NSRange(yml.startIndex..., in: yml)),
           let range = Range(match.range(at: 1), in: yml) {
            team = String(yml[range])
        }
    }

    func loadDevices() {
        let destination = target
        let previous = device
        device = ""; devices = []; loadingDevices = true
        DispatchQueue.global(qos: .userInitiated).async {
            let details = Result { try tools().devices(destination) }
            DispatchQueue.main.async {
                guard target == destination else { return }
                loadingDevices = false
                switch details {
                case .success(let list):
                    devices = list; device = list.contains { $0.id == previous } ? previous : ""
                case .failure(let error): setError(error.localizedDescription)
                }
            }
        }
    }
}
