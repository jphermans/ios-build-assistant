import Foundation

enum ProjectDeviceSupport: String, CaseIterable, Identifiable {
    case phone = "iPhone"
    case pad = "iPad"
    case universal = "iPhone + iPad"

    var id: String { rawValue }

    var family: String {
        switch self {
        case .phone: return "1"
        case .pad: return "2"
        case .universal: return "1,2"
        }
    }
}

enum ProjectDraftError: LocalizedError {
    case tooLarge(Int)
    case unsupportedSchema(Int)
    case invalidSchema(Int)
    case invalidField(String, String)
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .tooLarge(let bytes):
            return "The project file is too large to be a saved draft (\(bytes) bytes; the limit is \(ProjectDraft.maxFileSize) bytes)."
        case .unsupportedSchema(let version):
            return "This project file was saved by a newer version of iOS Build Assistant (format \(version); this app supports format \(ProjectDraft.currentSchemaVersion))."
        case .invalidSchema(let version):
            return "The project file has an unsupported format version (\(version))."
        case .invalidField(let field, let value):
            return "The project file has an invalid value for \(field): \(value)."
        case .unreadable(let detail):
            return "The project file could not be read: \(detail)"
        }
    }
}

/// Codable snapshot of the New iOS Project page, saved as a `.iosproject` file.
/// It stores the form fields plus any app-icon preview so a draft can be resumed later.
struct ProjectDraft: Codable, Equatable {
    static let currentSchemaVersion = 1
    static let fileExtension = "iosproject"
    static let maxFileSize = 16 * 1024 * 1024

    enum IconChoice: String, Codable {
        case pending
        case accepted
        case keepCurrent
    }

    /// Where the custom icon preview came from: the free AI image generator or
    /// an image uploaded by the user. Uploaded images are auto-accepted.
    enum IconSource: String, Codable {
        case generator
        case upload
    }

    struct SkillSnapshot: Codable, Equatable {
        var id: String
        var name: String
        var description: String
        var instructions: String
        var enabled: Bool
        var builtIn: Bool
    }

    struct MCPServerSnapshot: Codable, Equatable {
        var id: String
        var name: String
        var url: String
        var enabled: Bool
        var builtIn: Bool
        /// Optional transport metadata for local stdio servers. Older drafts
        /// omit these fields and decode as remote HTTP servers.
        var transport: String? = nil
        var command: String? = nil
        var arguments: [String]? = nil
        /// Non-secret environment values only; sensitive keys are stripped.
        var environment: [String: String]? = nil
    }

    /// Non-secret metadata for the External Agent selected for this draft.
    /// API/bearer tokens are never stored in drafts or autosave — they stay in
    /// the SQLite tokens table under agent.<id>.
    struct ExternalAgentSnapshot: Codable, Equatable {
        var id: String
        var name: String
        var transport: String
        var executableOrURL: String
        var arguments: [String]
        var modelOverride: String?
        var workingDirMode: String

        init(agent: ExternalAgent) {
            self.id = agent.id
            self.name = agent.name
            self.transport = agent.transport.rawValue
            self.executableOrURL = agent.executableOrURL
            self.arguments = agent.arguments
            self.modelOverride = agent.modelOverride
            self.workingDirMode = agent.workingDirMode.rawValue
        }
    }

    /// One in-place adaptation applied to an existing project. The original
    /// creation prompt stays in `prompt`; every adaptation prompt is appended
    /// here so overwriting the project file never loses earlier prompts.
    struct AdaptationSnapshot: Codable, Equatable {
        var prompt: String
        var date: String
        var files: [String]?
        var iconChanged: Bool?
        var iconDescription: String?
        var provider: String?
        var model: String?
        var summary: String?
    }

    var schemaVersion: Int
    var name: String
    var organization: String
    var minimum: String
    var version: String
    var versionBumpedForTasks: Bool?
    var devices: ProjectDeviceSupport
    var destinationPath: String
    var prompt: String
    var iconDescription: String
    var generateIcon: Bool
    var iconPreviewPNG: Data?
    var iconPreviewAppName: String?
    var iconPreviewDescription: String?
    var iconPreviewVariation: Int?
    var iconChoice: IconChoice?
    var iconSource: IconSource?
    var usedSkills: [SkillSnapshot]?
    var usedMCPServers: [MCPServerSnapshot]?
    var useMCPServers: Bool?
    var aiProvider: String?
    var aiBaseURL: String?
    var aiModel: String?
    var externalAgent: ExternalAgentSnapshot?
    var developerName: String?
    var developerLogoPNG: Data?
    var useDeveloperIdentityInAbout: Bool?
    var selectedPermissions: [String]?
    var capabilities: [String]?
    /// Optional App Store categories selected for the app. Always persisted as a
    /// sorted unique array; an empty array means no categories selected.
    var appCategories: [String]?
    /// Extra signing choice made at project creation: include entitlement-backed
    /// capabilities (iCloud, Push, App Groups, …) and keep them for device builds.
    var extraSigning: Bool?
    var extraSigningTeam: String?
    /// Normalized reference image attached in New Project (opaque PNG/JPEG,
    /// longest edge <= 1568 px), plus its media type and original file name.
    /// Stored as base64 inside the JSON `.iosproject` / autosave format.
    var referenceImageData: Data?
    var referenceImageMediaType: String?
    var referenceImageName: String?
    var adaptations: [AdaptationSnapshot]?
    /// Swift Package Manager dependencies selected in New Project or requested
    /// by the AI agent. Written into project.yml when the project is created.
    var packages: [SwiftPackageDependency]?
    /// Uploaded Lottie animations attached to the Lottie SPM preset. Stored as
    /// base64 in the `.iosproject` draft/autosave and copied into
    /// `Resources/Lottie/` when the project is created or updated.
    var lottieFiles: [LottieAnimationUpload]?
    /// Linked GitHub repository (`owner/repo`) recorded after Push to GitHub so
    /// subsequent pushes default to updating the same repository. Never holds a token.
    var githubRepository: String?
    /// Generate Swift Testing unit tests (`<AppName>Tests` target) in New Project/Edit with AI.
    var includeTests: Bool?
    /// Per-project MCP and Agent Skills activation overrides. Global settings
    /// remain the defaults; omitted when the project follows them.
    var projectAgentOverrides: ProjectAgentOverrides?
    /// Framework plugin selected for this app (`webview`, `capacitor` or nil for native SwiftUI).
    var frameworkPluginID: String?
    /// Selected native device plugin IDs for the framework plugin.
    var selectedDevicePluginIDs: [String]?
    /// iPhone Duo foldable support through @erkamyaman/capacitor-foldable (Capacitor only).
    var iphoneDuo: Bool?

    init(
        name: String,
        organization: String,
        minimum: String,
        version: String = "0.1.0",
        versionBumpedForTasks: Bool? = nil,
        devices: ProjectDeviceSupport,
        destinationPath: String,
        prompt: String = "",
        iconDescription: String = "",
        generateIcon: Bool = false,
        iconPreviewPNG: Data? = nil,
        iconPreviewAppName: String? = nil,
        iconPreviewDescription: String? = nil,
        iconPreviewVariation: Int? = nil,
        iconChoice: IconChoice? = nil,
        iconSource: IconSource? = nil,
        usedSkills: [SkillSnapshot]? = nil,
        usedMCPServers: [MCPServerSnapshot]? = nil,
        useMCPServers: Bool? = nil,
        aiProvider: String? = nil,
        aiBaseURL: String? = nil,
        aiModel: String? = nil,
        externalAgent: ExternalAgentSnapshot? = nil,
        developerName: String? = nil,
        developerLogoPNG: Data? = nil,
        useDeveloperIdentityInAbout: Bool? = nil,
        selectedPermissions: [String]? = nil,
        capabilities: [String]? = nil,
        appCategories: [String]? = nil,
        extraSigning: Bool? = nil,
        extraSigningTeam: String? = nil,
        referenceImageData: Data? = nil,
        referenceImageMediaType: String? = nil,
        referenceImageName: String? = nil,
        adaptations: [AdaptationSnapshot]? = nil,
        packages: [SwiftPackageDependency]? = nil,
        lottieFiles: [LottieAnimationUpload]? = nil,
        githubRepository: String? = nil,
        includeTests: Bool? = nil,
        projectAgentOverrides: ProjectAgentOverrides? = nil,
        frameworkPluginID: String? = nil,
        selectedDevicePluginIDs: [String]? = nil,
        iphoneDuo: Bool? = nil
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.name = name
        self.organization = organization
        self.minimum = minimum
        self.version = version
        self.versionBumpedForTasks = versionBumpedForTasks
        self.devices = devices
        self.destinationPath = destinationPath
        self.prompt = prompt
        self.iconDescription = iconDescription
        self.generateIcon = generateIcon
        self.iconPreviewPNG = iconPreviewPNG
        self.iconPreviewAppName = iconPreviewAppName
        self.iconPreviewDescription = iconPreviewDescription
        self.iconPreviewVariation = iconPreviewVariation
        self.iconChoice = iconChoice
        self.iconSource = iconSource
        self.usedSkills = usedSkills
        self.usedMCPServers = usedMCPServers
        self.useMCPServers = useMCPServers
        self.aiProvider = aiProvider
        self.aiBaseURL = aiBaseURL
        self.aiModel = aiModel
        self.externalAgent = externalAgent
        self.developerName = developerName
        self.developerLogoPNG = developerLogoPNG
        self.useDeveloperIdentityInAbout = useDeveloperIdentityInAbout
        self.selectedPermissions = selectedPermissions
        self.capabilities = capabilities
        self.appCategories = appCategories
        self.extraSigning = extraSigning
        self.extraSigningTeam = extraSigningTeam
        self.referenceImageData = referenceImageData
        self.referenceImageMediaType = referenceImageMediaType
        self.referenceImageName = referenceImageName
        self.adaptations = adaptations
        self.packages = packages
        self.lottieFiles = lottieFiles
        self.githubRepository = githubRepository
        self.includeTests = includeTests
        self.projectAgentOverrides = projectAgentOverrides
        self.frameworkPluginID = frameworkPluginID
        self.selectedDevicePluginIDs = selectedDevicePluginIDs
        self.iphoneDuo = iphoneDuo
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case name
        case organization
        case minimum
        case version
        case versionBumpedForTasks
        case devices
        case destinationPath
        case prompt
        case iconDescription
        case generateIcon
        case iconPreviewPNG
        case iconPreviewAppName
        case iconPreviewDescription
        case iconPreviewVariation
        case iconChoice
        case iconSource
        case usedSkills
        case usedMCPServers
        case useMCPServers
        case aiProvider
        case aiBaseURL
        case aiModel
        case externalAgent
        case developerName
        case developerLogoPNG
        case useDeveloperIdentityInAbout
        case selectedPermissions
        case capabilities
        case appCategories
        case extraSigning
        case extraSigningTeam
        case referenceImageData
        case referenceImageMediaType
        case referenceImageName
        case adaptations
        case packages
        case lottieFiles
        case githubRepository
        case includeTests
        case projectAgentOverrides
        case frameworkPluginID
        case selectedDevicePluginIDs
        case iphoneDuo
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.currentSchemaVersion, forKey: .schemaVersion)
        try container.encode(name, forKey: .name)
        try container.encode(organization, forKey: .organization)
        try container.encode(minimum, forKey: .minimum)
        try container.encode(version, forKey: .version)
        try container.encodeIfPresent(versionBumpedForTasks, forKey: .versionBumpedForTasks)
        try container.encode(devices.rawValue, forKey: .devices)
        try container.encode(destinationPath, forKey: .destinationPath)
        try container.encode(prompt, forKey: .prompt)
        try container.encode(iconDescription, forKey: .iconDescription)
        try container.encode(generateIcon, forKey: .generateIcon)
        try container.encodeIfPresent(iconPreviewPNG, forKey: .iconPreviewPNG)
        try container.encodeIfPresent(iconPreviewAppName, forKey: .iconPreviewAppName)
        try container.encodeIfPresent(iconPreviewDescription, forKey: .iconPreviewDescription)
        try container.encodeIfPresent(iconPreviewVariation, forKey: .iconPreviewVariation)
        try container.encodeIfPresent(iconChoice?.rawValue, forKey: .iconChoice)
        try container.encodeIfPresent(iconSource?.rawValue, forKey: .iconSource)
        try container.encodeIfPresent(usedSkills, forKey: .usedSkills)
        try container.encodeIfPresent(usedMCPServers, forKey: .usedMCPServers)
        try container.encodeIfPresent(useMCPServers, forKey: .useMCPServers)
        try container.encodeIfPresent(aiProvider, forKey: .aiProvider)
        try container.encodeIfPresent(aiBaseURL, forKey: .aiBaseURL)
        try container.encodeIfPresent(aiModel, forKey: .aiModel)
        try container.encodeIfPresent(externalAgent, forKey: .externalAgent)
        try container.encodeIfPresent(developerName, forKey: .developerName)
        try container.encodeIfPresent(developerLogoPNG, forKey: .developerLogoPNG)
        try container.encodeIfPresent(useDeveloperIdentityInAbout, forKey: .useDeveloperIdentityInAbout)
        try container.encodeIfPresent(selectedPermissions, forKey: .selectedPermissions)
        try container.encodeIfPresent(capabilities, forKey: .capabilities)
        try container.encodeIfPresent(appCategories, forKey: .appCategories)
        try container.encodeIfPresent(extraSigning, forKey: .extraSigning)
        try container.encodeIfPresent(extraSigningTeam, forKey: .extraSigningTeam)
        try container.encodeIfPresent(referenceImageData, forKey: .referenceImageData)
        try container.encodeIfPresent(referenceImageMediaType, forKey: .referenceImageMediaType)
        try container.encodeIfPresent(referenceImageName, forKey: .referenceImageName)
        try container.encodeIfPresent(adaptations, forKey: .adaptations)
        try container.encodeIfPresent(packages, forKey: .packages)
        try container.encodeIfPresent(lottieFiles, forKey: .lottieFiles)
        try container.encodeIfPresent(githubRepository, forKey: .githubRepository)
        try container.encodeIfPresent(includeTests, forKey: .includeTests)
        try container.encodeIfPresent(projectAgentOverrides, forKey: .projectAgentOverrides)
        try container.encodeIfPresent(frameworkPluginID, forKey: .frameworkPluginID)
        try container.encodeIfPresent(selectedDevicePluginIDs, forKey: .selectedDevicePluginIDs)
        try container.encodeIfPresent(iphoneDuo, forKey: .iphoneDuo)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> ProjectDraft {
        guard data.count <= maxFileSize else {
            throw ProjectDraftError.tooLarge(data.count)
        }
        do {
            return try JSONDecoder().decode(ProjectDraft.self, from: data)
        } catch let error as ProjectDraftError {
            throw error
        } catch let error as DecodingError {
            throw ProjectDraftError.unreadable(describe(error))
        } catch {
            throw ProjectDraftError.unreadable(error.localizedDescription)
        }
    }

    static func decode(data: Data) throws -> ProjectDraft {
        do {
            return try JSONDecoder().decode(ProjectDraft.self, from: data)
        } catch let error as ProjectDraftError {
            throw error
        } catch {
            throw ProjectDraftError.unreadable(error.localizedDescription)
        }
    }

    static func decode(contentsOf url: URL) throws -> ProjectDraft {
        let data = try Data(contentsOf: url)
        return try decode(data)
    }

    static func baseName(for appName: String) -> String {
        let trimmed = appName.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "MyApp" : trimmed
        let safe = base.map { character -> Character in
            if character.isLetter || character.isNumber || character == "-" || character == "_" { return character }
            return "-"
        }
        let cleaned = String(safe).trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return cleaned.isEmpty ? "MyApp" : cleaned
    }

    static func fileName(for appName: String) -> String {
        "\(baseName(for: appName)).\(fileExtension)"
    }

    private static func describe(_ error: DecodingError) -> String {
        switch error {
        case .keyNotFound(let key, _):
            return "the required field '\(key.stringValue)' is missing."
        case .typeMismatch(_, let context):
            let field = context.codingPath.last?.stringValue ?? "a value"
            return "the field '\(field)' has the wrong type."
        case .valueNotFound(_, let context):
            let field = context.codingPath.last?.stringValue ?? "a value"
            return "the field '\(field)' is missing a value."
        case .dataCorrupted(let context):
            return context.debugDescription
        @unknown default:
            return error.localizedDescription
        }
    }
}

/// Continuous autosave of the New Project page in
/// `~/Library/Application Support/iOS Build Assistant/Autosave.iosproject`.
/// Uses the same versioned `ProjectDraft` format as manual Save/Load so the
/// autosaved work can be restored now and migrated by later app versions.
struct DraftAutosaveStore {
    static let outputDirectoryName = "iOS Build Assistant"
    static let fileName = "Autosave.iosproject"
    static let storageKey = "project.autosave.v1"

    /// Legacy file path (imported once into SQLite and then removed).
    let fileURL: URL

    init(fileURL: URL = DraftAutosaveStore.defaultFileURL) {
        self.fileURL = fileURL.standardizedFileURL
    }

    static var defaultFileURL: URL {
        if ProcessInfo.processInfo.environment["IOSBA_SETTINGS_DB_PATH"] != nil || Bundle.main.bundleIdentifier == nil {
            return FileManager.default.temporaryDirectory.appendingPathComponent("iosba-autosave-tests-\(ProcessInfo.processInfo.processIdentifier).iosproject")
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent(outputDirectoryName, isDirectory: true)
            .appendingPathComponent(fileName)
    }

    /// Loads the autosaved draft from the settings SQLite database. A legacy
    /// Autosave.iosproject file is imported into SQLite and removed once stored.
    func load() -> ProjectDraft? {
        let fm = FileManager.default
        if let data = SettingsDatabase.data(forKey: Self.storageKey) {
            if fm.fileExists(atPath: fileURL.path) { try? fm.removeItem(at: fileURL) }
            return try? ProjectDraft.decode(data: data)
        }
        if let legacy = try? Data(contentsOf: fileURL) {
            if let draft = try? ProjectDraft.decode(data: legacy) {
                if SettingsDatabase.set(legacy, forKey: Self.storageKey) {
                    try? fm.removeItem(at: fileURL)
                }
                return draft
            }
        }
        return nil
    }

    func write(_ draft: ProjectDraft) throws {
        let data = try draft.encoded()
        guard SettingsDatabase.set(data, forKey: Self.storageKey) else {
            throw ProjectDraftError.unreadable("could not write the autosave to the settings database.")
        }
        try? FileManager.default.removeItem(at: fileURL)
    }

    func clear() {
        SettingsDatabase.remove(forKey: Self.storageKey)
        try? FileManager.default.removeItem(at: fileURL)
    }
}

extension ProjectDraft {
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        guard schemaVersion >= 1 else {
            throw ProjectDraftError.invalidSchema(schemaVersion)
        }
        guard schemaVersion <= Self.currentSchemaVersion else {
            throw ProjectDraftError.unsupportedSchema(schemaVersion)
        }
        name = try container.decode(String.self, forKey: .name)
        organization = try container.decode(String.self, forKey: .organization)
        minimum = try container.decode(String.self, forKey: .minimum)
        version = try container.decode(String.self, forKey: .version)
        versionBumpedForTasks = try container.decodeIfPresent(Bool.self, forKey: .versionBumpedForTasks)
        let rawDevices = try container.decode(String.self, forKey: .devices)
        guard let decodedDevices = ProjectDeviceSupport(rawValue: rawDevices) else {
            throw ProjectDraftError.invalidField("devices", rawDevices)
        }
        devices = decodedDevices
        destinationPath = try container.decode(String.self, forKey: .destinationPath)
        prompt = try container.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        iconDescription = try container.decodeIfPresent(String.self, forKey: .iconDescription) ?? ""
        generateIcon = try container.decodeIfPresent(Bool.self, forKey: .generateIcon) ?? false
        iconPreviewPNG = try container.decodeIfPresent(Data.self, forKey: .iconPreviewPNG)
        iconPreviewAppName = try container.decodeIfPresent(String.self, forKey: .iconPreviewAppName)
        iconPreviewDescription = try container.decodeIfPresent(String.self, forKey: .iconPreviewDescription)
        iconPreviewVariation = try container.decodeIfPresent(Int.self, forKey: .iconPreviewVariation)
        if let rawChoice = try container.decodeIfPresent(String.self, forKey: .iconChoice) {
            guard let decodedChoice = IconChoice(rawValue: rawChoice) else {
                throw ProjectDraftError.invalidField("iconChoice", rawChoice)
            }
            iconChoice = decodedChoice
        } else {
            iconChoice = nil
        }
        if let rawSource = try container.decodeIfPresent(String.self, forKey: .iconSource) {
            guard let decodedSource = IconSource(rawValue: rawSource) else {
                throw ProjectDraftError.invalidField("iconSource", rawSource)
            }
            iconSource = decodedSource
        } else {
            iconSource = nil
        }
        usedSkills = try container.decodeIfPresent([SkillSnapshot].self, forKey: .usedSkills)
        usedMCPServers = try container.decodeIfPresent([MCPServerSnapshot].self, forKey: .usedMCPServers)
        useMCPServers = try container.decodeIfPresent(Bool.self, forKey: .useMCPServers)
        aiProvider = try container.decodeIfPresent(String.self, forKey: .aiProvider)
        aiBaseURL = try container.decodeIfPresent(String.self, forKey: .aiBaseURL)
        aiModel = try container.decodeIfPresent(String.self, forKey: .aiModel)
        externalAgent = try container.decodeIfPresent(ExternalAgentSnapshot.self, forKey: .externalAgent)
        developerName = try container.decodeIfPresent(String.self, forKey: .developerName)
        developerLogoPNG = try container.decodeIfPresent(Data.self, forKey: .developerLogoPNG)
        useDeveloperIdentityInAbout = try container.decodeIfPresent(Bool.self, forKey: .useDeveloperIdentityInAbout)
        selectedPermissions = try container.decodeIfPresent([String].self, forKey: .selectedPermissions)
        capabilities = try container.decodeIfPresent([String].self, forKey: .capabilities)
        appCategories = try container.decodeIfPresent([String].self, forKey: .appCategories)
        extraSigning = try container.decodeIfPresent(Bool.self, forKey: .extraSigning)
        extraSigningTeam = try container.decodeIfPresent(String.self, forKey: .extraSigningTeam)
        referenceImageData = try container.decodeIfPresent(Data.self, forKey: .referenceImageData)
        referenceImageMediaType = try container.decodeIfPresent(String.self, forKey: .referenceImageMediaType)
        referenceImageName = try container.decodeIfPresent(String.self, forKey: .referenceImageName)
        adaptations = try container.decodeIfPresent([AdaptationSnapshot].self, forKey: .adaptations)
        packages = try container.decodeIfPresent([SwiftPackageDependency].self, forKey: .packages)
        lottieFiles = try container.decodeIfPresent([LottieAnimationUpload].self, forKey: .lottieFiles)
        githubRepository = try container.decodeIfPresent(String.self, forKey: .githubRepository)
        includeTests = try container.decodeIfPresent(Bool.self, forKey: .includeTests)
        projectAgentOverrides = try container.decodeIfPresent(ProjectAgentOverrides.self, forKey: .projectAgentOverrides)
        frameworkPluginID = try container.decodeIfPresent(String.self, forKey: .frameworkPluginID)
        selectedDevicePluginIDs = try container.decodeIfPresent([String].self, forKey: .selectedDevicePluginIDs)
        iphoneDuo = try container.decodeIfPresent(Bool.self, forKey: .iphoneDuo)
    }
}
