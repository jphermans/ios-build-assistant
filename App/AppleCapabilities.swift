import Foundation

/// Apple platform capabilities and services that can be enabled while creating
/// a new project. Each capability knows which entitlement keys, Info.plist
/// entries, privacy permissions and XcodeGen target additions it needs.
enum AppleCapabilityCategory: String, CaseIterable {
    case entitlement
    case extensionService
    case privacy

    var title: String {
        switch self {
        case .entitlement: return "Entitlements & services"
        case .extensionService: return "Extensions"
        case .privacy: return "Privacy permissions"
        }
    }
}

enum AppleCapability: String, CaseIterable, Codable, Hashable, Identifiable {
    case iCloud
    case pushNotifications
    case appGroups
    case signInWithApple
    case healthKit
    case associatedDomains
    case inAppPurchase
    case widgets
    case liveActivities
    case camera
    case photoLibrary
    case location
    case notifications
    case faceID

    var id: String { rawValue }

    // MARK: - Display metadata

    var displayName: String {
        switch self {
        case .iCloud: return "iCloud Key-Value Sync"
        case .pushNotifications: return "Push Notifications"
        case .appGroups: return "App Groups"
        case .signInWithApple: return "Sign in with Apple"
        case .healthKit: return "HealthKit"
        case .associatedDomains: return "Associated Domains"
        case .inAppPurchase: return "In-App Purchase / StoreKit"
        case .widgets: return "Home & Lock Screen Widgets"
        case .liveActivities: return "Live Activities"
        case .camera: return "Camera"
        case .photoLibrary: return "Photo Library"
        case .location: return "Location Services"
        case .notifications: return "Notifications"
        case .faceID: return "Face ID / Biometrics"
        }
    }

    var shortName: String {
        switch self {
        case .iCloud: return "iCloud"
        case .pushNotifications: return "Push Notifications"
        case .appGroups: return "App Groups"
        case .signInWithApple: return "Sign in with Apple"
        case .healthKit: return "HealthKit"
        case .associatedDomains: return "Associated Domains"
        case .inAppPurchase: return "In-App Purchase"
        case .widgets: return "Widgets"
        case .liveActivities: return "Live Activities"
        case .camera: return "Camera"
        case .photoLibrary: return "Photo Library"
        case .location: return "Location"
        case .notifications: return "Notifications"
        case .faceID: return "Face ID"
        }
    }

    var subtitle: String {
        switch self {
        case .iCloud: return "NSUbiquitousKeyValueStore sync across the user’s devices. Uses key-value storage only, so no CloudKit container or Developer portal setup is required."
        case .pushNotifications: return "Remote notifications through Apple Push Notification service."
        case .appGroups: return "Share data and files with your widgets and extensions."
        case .signInWithApple: return "AuthenticationServices Sign in with Apple."
        case .healthKit: return "HealthKit entitlement plus Health share and update usage descriptions."
        case .associatedDomains: return "Universal links and web credentials (replace the placeholder domain in the entitlements file)."
        case .inAppPurchase: return "StoreKit in-app purchases and subscriptions. StoreKit needs no entitlement; configure products in App Store Connect."
        case .widgets: return "Adds a WidgetKit app-extension target with a starter timeline provider."
        case .liveActivities: return "NSSupportsLiveActivities in Info.plist alongside the WidgetKit extension."
        case .camera: return "Adds NSCameraUsageDescription to Info.plist."
        case .photoLibrary: return "Adds NSPhotoLibraryUsageDescription to Info.plist."
        case .location: return "Adds NSLocationWhenInUseUsageDescription to Info.plist."
        case .notifications: return "UserNotifications support (no Info.plist key required)."
        case .faceID: return "Adds NSFaceIDUsageDescription to Info.plist."
        }
    }

    var symbolName: String {
        switch self {
        case .iCloud: return "icloud"
        case .pushNotifications: return "bell.badge"
        case .appGroups: return "square.stack.3d.up"
        case .signInWithApple: return "person.badge.key"
        case .healthKit: return "heart.text.square"
        case .associatedDomains: return "link"
        case .inAppPurchase: return "cart"
        case .widgets: return "square.grid.2x2"
        case .liveActivities: return "bolt.horizontal.circle"
        case .camera: return "camera"
        case .photoLibrary: return "photo.on.rectangle"
        case .location: return "location"
        case .notifications: return "bell"
        case .faceID: return "faceid"
        }
    }

    var category: AppleCapabilityCategory {
        switch self {
        case .iCloud, .pushNotifications, .appGroups, .signInWithApple, .healthKit, .associatedDomains, .inAppPurchase:
            return .entitlement
        case .widgets, .liveActivities:
            return .extensionService
        case .camera, .photoLibrary, .location, .notifications, .faceID:
            return .privacy
        }
    }

    /// Capabilities shown in the main "Capabilities & Services" toggle list.
    /// Privacy permissions are shown in their own compact list below it.
    static var serviceCases: [AppleCapability] {
        allCases.filter { $0.category != .privacy }
    }

    static var privacyCases: [AppleCapability] {
        allCases.filter { $0.category == .privacy }
    }

    /// Capabilities backed by a privacy permission (shared with PermissionPickerView).
    var associatedPermission: AppPermission? {
        switch self {
        case .camera: return .camera
        case .photoLibrary: return .photoLibrary
        case .location: return .locationWhenInUse
        case .notifications: return .notifications
        case .faceID: return .faceID
        case .healthKit: return .health
        default: return nil
        }
    }

    /// True for capabilities that need a matching Apple Developer Team ID and
    /// provisioning profile when signing for a real device.
    var requiresTeamSigning: Bool {
        category != .privacy || self == .healthKit
    }

    /// True when the capability needs extra signing for real-device builds:
    /// an Apple Developer entitlement in the App ID and provisioning profile
    /// (iCloud, Push Notifications, App Groups, Sign in with Apple, HealthKit,
    /// Associated Domains) or an embedded WidgetKit extension target (Widgets,
    /// Live Activities). StoreKit / In-App Purchase needs no entitlement and
    /// is configured in App Store Connect, so it is not extra signing; privacy
    /// permissions only add Info.plist usage descriptions.
    var requiresExtraSigning: Bool {
        requiresTeamSigning && self != .inAppPurchase
    }

    /// A WidgetKit extension target is generated for Widgets (and Live Activities
    /// because Live Activities are rendered by a WidgetKit extension).
    var requiresWidgetExtension: Bool {
        self == .widgets || self == .liveActivities
    }

    var entitlementKeys: [String] {
        switch self {
        case .iCloud:
            // Key-Value sync needs only the ubiquity key-value store
            // entitlement. CloudKit container identifiers cannot be created by
            // xcodebuild automatic signing (the generated profile has an empty
            // container array), so requesting a container made real-device
            // builds fail and CloudKit unavailable. NSUbiquitousKeyValueStore
            // works with the Xcode-managed profile and syncs on device.
            return ["com.apple.developer.ubiquity-kvstore-identifier"]
        case .pushNotifications:
            return ["aps-environment", "com.apple.developer.aps-environment"]
        case .appGroups:
            return ["com.apple.security.application-groups"]
        case .signInWithApple:
            return ["com.apple.developer.applesignin"]
        case .healthKit:
            return ["com.apple.developer.healthkit"]
        case .inAppPurchase:
            // StoreKit in-app purchases need no entitlement in the latest SDK
            // (com.apple.developer.in-app-payments is Apple Pay, not StoreKit).
            return []
        case .associatedDomains:
            return ["com.apple.developer.associated-domains"]
        default:
            return []
        }
    }

    var infoPlistKeys: [String] {
        switch self {
        case .healthKit:
            return AppPermission.health.infoPlistKeys
        case .liveActivities:
            return ["NSSupportsLiveActivities"]
        case .camera, .photoLibrary, .location, .notifications, .faceID:
            return associatedPermission?.infoPlistKeys ?? []
        default:
            return []
        }
    }

    var implementationHint: String {
        switch self {
        case .iCloud:
            return "Use NSUbiquitousKeyValueStore (ubiquity key-value storage) to sync small settings/state across the user's devices — do not create a CKContainer or use CloudKit unless the user explicitly configures a CloudKit container in the Developer portal. Read existing values, write with synchronize(), observe NSUbiquitousKeyValueStore.didChangeExternallyNotification, check FileManager.default.ubiquityIdentityToken for availability and handle nil/unavailable iCloud accounts gracefully."
        case .pushNotifications:
            return "Register with UNUserNotificationCenter and UIApplication.shared.registerForRemoteNotifications(); request authorization at the right moment and handle denial or missing device tokens."
        case .appGroups:
            return "Store shared data in UserDefaults(suiteName:) or a shared container URL for the App Group so the app, widgets and extensions see the same state."
        case .signInWithApple:
            return "Use AuthenticationServices (SignInWithAppleButton / ASAuthorizationAppleIDProvider); handle cancellation, credential revocation and the signed-out state."
        case .healthKit:
            return "Use HKHealthStore.requestAuthorization(toShare:read:) only for the Health types you actually use; guard HKHealthStore.isHealthDataAvailable() and handle denied/unavailable gracefully."
        case .associatedDomains:
            return "Use the configured Associated Domains entitlement for universal links or web credentials; handle incoming links and NSUserActivity(NSUserActivityTypeBrowsingWeb) without assuming a domain is reachable in development."
        case .inAppPurchase:
            return "Use StoreKit 2 (Product.products(for:), product.purchase(), Transaction.updates) for purchases; never hard-code prices and handle unavailable products or cancelled purchases gracefully."
        case .widgets:
            return "The WidgetKit app-extension target and starter TimelineProvider/WidgetBundle are generated; keep the widget compiling, show real shared data (use the App Group when enabled) and call WidgetCenter.shared.reloadAllTimelines() when app data changes."
        case .liveActivities:
            return "NSSupportsLiveActivities is enabled and a WidgetKit extension target is generated; implement ActivityKit with ActivityAttributes shared with the widget extension, Activity.request/update/end, and handle Live Activities being disabled."
        case .camera, .photoLibrary, .location, .notifications, .faceID:
            return associatedPermission?.implementationHint ?? "Request this permission at point of use and handle denial gracefully."
        }
    }

    // MARK: - Selection helpers

    /// Expands implied capabilities: Live Activities are rendered by a WidgetKit
    /// extension, so selecting Live Activities also adds the Widgets extension.
    static func expanded(selected: Set<AppleCapability>) -> [AppleCapability] {
        var result = selected
        if result.contains(.liveActivities) { result.insert(.widgets) }
        return allCases.filter { result.contains($0) }
    }

    /// Capabilities shown to the AI/prompt: explicit capabilities plus privacy
    /// capabilities implied by the selected (or detected) permissions.
    static func effective(selected: Set<AppleCapability>, permissions: [AppPermission]) -> [AppleCapability] {
        var result = Set(selected)
        for permission in permissions {
            switch permission {
            case .camera: result.insert(.camera)
            case .photoLibrary, .photoLibraryAdd: result.insert(.photoLibrary)
            case .locationWhenInUse, .locationAlways, .locationTemporary: result.insert(.location)
            case .notifications: result.insert(.notifications)
            case .faceID: result.insert(.faceID)
            default: break
            }
        }
        return expanded(selected: result)
    }

    /// Permissions implied by the selected capabilities (HealthKit also needs
    /// the Health privacy keys; privacy capabilities map to their permission).
    static func requiredPermissions(for capabilities: [AppleCapability]) -> [AppPermission] {
        var found = Set<AppPermission>()
        for capability in expanded(selected: Set(capabilities)) {
            if let permission = capability.associatedPermission { found.insert(permission) }
        }
        return AppPermission.allCases.filter { found.contains($0) }
    }

    // MARK: - Entitlements

    /// Entitlement dictionary written to `<AppName>/<AppName>.entitlements`.
    /// Keys and values use standard Apple capability placeholders where a real
    /// team/account value is supplied by Xcode during device signing.
    static func entitlementDictionary(for capabilities: [AppleCapability], bundleID: String, organization: String) -> [String: Any] {
        let expanded = expanded(selected: Set(capabilities))
        let selected = Set(expanded)
        var result: [String: Any] = [:]
        if selected.contains(.iCloud) {
            // Key-Value only: no com.apple.developer.icloud-container-identifiers
            // here, because xcodebuild automatic signing cannot create a
            // CloudKit container and its profile would have an empty container
            // list (breaking archive). NSUbiquitousKeyValueStore syncs with
            // this single entitlement on real devices.
            result["com.apple.developer.ubiquity-kvstore-identifier"] = "$(TeamIdentifierPrefix)$(CFBundleIdentifier)"
        }
        if selected.contains(.pushNotifications) {
            result["aps-environment"] = "development"
            result["com.apple.developer.aps-environment"] = "development"
        }
        if selected.contains(.appGroups) {
            result["com.apple.security.application-groups"] = ["group.\(bundleID)"]
        }
        if selected.contains(.signInWithApple) {
            result["com.apple.developer.applesignin"] = ["Default"]
        }
        if selected.contains(.healthKit) {
            result["com.apple.developer.healthkit"] = true
        }
        if selected.contains(.associatedDomains) {
            result["com.apple.developer.associated-domains"] = [associatedDomainPlaceholder(organization: organization)]
        }
        return result
    }

    /// Entitlements for the WidgetKit extension itself. Only the shared App
    /// Group is copied to the extension so it can read/write shared data.
    static func widgetEntitlementDictionary(for capabilities: [AppleCapability], bundleID: String) -> [String: Any] {
        let selected = Set(expanded(selected: Set(capabilities)))
        guard selected.contains(.appGroups) else { return [:] }
        return ["com.apple.security.application-groups": ["group.\(bundleID)"]]
    }

    static func associatedDomainPlaceholder(organization: String) -> String {
        let parts = organization.split(separator: ".").dropFirst()
        if !parts.isEmpty {
            return "applinks:" + parts.joined(separator: ".") + ".com"
        }
        return "applinks:example.com"
    }

    static func entitlementPlistData(_ dictionary: [String: Any]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: dictionary, format: .xml, options: 0)
    }

    // MARK: - Info.plist / project.yml settings

    func infoPlistValues(appName: String) -> [String: String] {
        switch self {
        case .healthKit:
            let purpose = AppPermission.health.purpose(appName: appName)
            return Dictionary(uniqueKeysWithValues: AppPermission.health.infoPlistKeys.map { ($0, purpose) })
        case .liveActivities:
            return ["NSSupportsLiveActivities": "YES"]
        case .camera, .photoLibrary, .location, .notifications, .faceID:
            guard let permission = associatedPermission else { return [:] }
            let purpose = permission.purpose(appName: appName)
            return Dictionary(uniqueKeysWithValues: permission.infoPlistKeys.map { ($0, purpose) })
        default:
            return [:]
        }
    }

    /// Build-setting lines for project.yml. Boolean Info.plist keys such as
    /// NSSupportsLiveActivities stay unquoted so Xcode writes a Boolean true.
    static func projectYMLSettingsLines(for capabilities: [AppleCapability], appName: String) -> [String] {
        var lines: [String] = []
        var seen = Set<String>()
        for capability in capabilities {
            let values = capability.infoPlistValues(appName: appName)
            for key in capability.infoPlistKeys where seen.insert(key).inserted {
                guard let value = values[key] else { continue }
                if key == "NSSupportsLiveActivities" {
                    lines.append("        INFOPLIST_KEY_\(key): YES")
                } else {
                    let escaped = value.replacingOccurrences(of: "\"", with: "\\\"")
                    lines.append("        INFOPLIST_KEY_\(key): \"\(escaped)\"")
                }
            }
        }
        return lines
    }

    static func projectYMLSettingKeys(for capabilities: [AppleCapability]) -> Set<String> {
        var keys = Set<String>()
        for capability in capabilities {
            for key in capability.infoPlistKeys { keys.insert("INFOPLIST_KEY_\(key)") }
        }
        return keys
    }

    // MARK: - XcodeGen target metadata

    static func widgetTargetName(for appName: String) -> String {
        "\(appName)Widget"
    }

    static func widgetBundleIdentifier(for bundleID: String) -> String {
        "\(bundleID).widget"
    }

    // MARK: - AI prompt context

    static func promptSection(for capabilities: [AppleCapability], appName: String) -> String {
        let expanded = expanded(selected: Set(capabilities))
        guard !expanded.isEmpty else { return "" }
        let names = expanded.map(\.displayName).joined(separator: ", ")
        var text = "\n\nThis app must integrate the following Apple capabilities and services, which are already configured for the project: \(names). Implement them with their native Apple frameworks instead of leaving them unused."
        for capability in expanded {
            var notes: [String] = []
            if !capability.entitlementKeys.isEmpty {
                notes.append("entitlements already configured: \(capability.entitlementKeys.joined(separator: ", "))")
            }
            if !capability.infoPlistKeys.isEmpty {
                notes.append("Info.plist keys already added: \(capability.infoPlistKeys.joined(separator: ", "))")
            }
            if capability == .widgets {
                notes.append("WidgetKit app-extension target \(widgetTargetName(for: appName)) and starter WidgetBundle already generated")
            }
            let noteText = notes.isEmpty ? "no entitlement or Info.plist key is required" : notes.joined(separator: "; ")
            text += "\n- \(capability.displayName): \(capability.implementationHint) (\(noteText))."
        }
        text += "\nStarter integration files for the enabled capabilities already exist under Capabilities/ in the app target (AppCapabilities.swift plus service wrappers such as CloudSyncService.swift, AppleSignInService.swift, HealthKitService.swift, StoreKitService.swift, WidgetRefreshService.swift, LiveActivityController.swift and permission helpers); reuse or extend them rather than duplicating them."
        text += "\nImplement these real Apple capabilities with their native frameworks, handle unavailable/denied states gracefully, and do not add capabilities that are not listed here."
        return text
    }

    static func agentSection(for capabilities: [AppleCapability], appName: String) -> String? {
        let expanded = expanded(selected: Set(capabilities))
        guard !expanded.isEmpty else { return nil }
        var text = """

        Capabilities and services enabled for this project (already configured in entitlements, Info.plist and/or the Xcode project targets):
        """
        for capability in expanded {
            let entitlementNote = capability.entitlementKeys.isEmpty
                ? "no entitlement required"
                : "entitlement key(s) \(capability.entitlementKeys.joined(separator: ", ")) configured"
            let plistNote = capability.infoPlistKeys.isEmpty
                ? "no Info.plist key required"
                : "Info.plist key(s) \(capability.infoPlistKeys.joined(separator: ", ")) added"
            text += "\n        - \(capability.displayName): \(capability.implementationHint) (\(entitlementNote); \(plistNote).)"
        }
        if expanded.contains(.widgets) {
            text += "\n        - The WidgetKit app-extension target \(widgetTargetName(for: appName)) and its starter files already exist; keep them compiling and refresh timelines with WidgetCenter.shared.reloadAllTimelines() when app data changes."
        }
        if expanded.contains(.liveActivities) {
            text += "\n        - The Live Activity starter uses \(appName)LiveActivityAttributes in Shared/ (shared by the app and widget targets) and \(widgetTargetName(for: appName))LiveActivity in the widget extension; wire ActivityKit requests/updates in the app and keep both targets compiling."
        }
        text += "\n        - Starter integration files under the app target's Capabilities/ folder (AppCapabilities.swift and service wrappers for the enabled capabilities) already exist; reuse or extend them when wiring the capability into the UI and keep them compiling."
        text += "\n        Use only the enabled capabilities above; never fake entitlement-backed behaviour or claim access that is not configured. Handle permission denial, unavailable services and empty states with clear UI."
        return text
    }

    // MARK: - Existing project inspection

    /// Capabilities already configured in an existing project: entitlement
    /// plist keys, project.yml Info.plist/widget settings, the generated
    /// `Capabilities/AppCapabilities.swift` manifest and detected privacy
    /// permissions. Used by Edit with AI so existing capabilities are shown
    /// checked and newly ticked ones can be added.
    static func declaredCapabilities(inProject folder: URL, fileManager fm: FileManager = .default) -> Set<AppleCapability> {
        var found = Set<AppleCapability>()
        let ymlURL = folder.appendingPathComponent("project.yml")
        let yml = (try? String(contentsOf: ymlURL, encoding: .utf8)) ?? ""

        // 1. Entitlements plists (paths from project.yml plus any *.entitlements in the project).
        var entitlementURLs = Set<URL>()
        if let rel = firstCapture(in: yml, pattern: #"(?m)^[ \t]*CODE_SIGN_ENTITLEMENTS:[ \t]*"?([^"\n\r]+?)"?[ \t]*$"#) {
            let candidate = folder.appendingPathComponent(rel.trimmingCharacters(in: .whitespaces))
            if fm.fileExists(atPath: candidate.path) { entitlementURLs.insert(candidate.standardizedFileURL) }
        }
        if let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            var visited = 0
            for case let url as URL in enumerator {
                let last = url.lastPathComponent
                if ["build", ".build", ".build-release", "DerivedData", ".git", "Pods", "xcuserdata", ".iosbuildassistant-backups"].contains(last) {
                    enumerator.skipDescendants()
                    continue
                }
                visited += 1
                if visited > 4000 { break }
                if url.pathExtension.lowercased() == "entitlements" { entitlementURLs.insert(url.standardizedFileURL) }
            }
        }
        var entitlementKeys = Set<String>()
        for url in entitlementURLs {
            guard let data = try? Data(contentsOf: url),
                  let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else { continue }
            entitlementKeys.formUnion(plist.keys)
        }
        if entitlementKeys.contains("com.apple.developer.icloud-services")
            || entitlementKeys.contains("com.apple.developer.icloud-container-identifiers")
            || entitlementKeys.contains("com.apple.developer.ubiquity-kvstore-identifier") {
            found.insert(.iCloud)
        }
        if entitlementKeys.contains("aps-environment") || entitlementKeys.contains("com.apple.developer.aps-environment") {
            found.insert(.pushNotifications)
        }
        if entitlementKeys.contains("com.apple.security.application-groups") {
            found.insert(.appGroups)
        }
        if entitlementKeys.contains("com.apple.developer.applesignin") {
            found.insert(.signInWithApple)
        }
        if entitlementKeys.contains("com.apple.developer.healthkit") {
            found.insert(.healthKit)
        }
        if entitlementKeys.contains("com.apple.developer.associated-domains") {
            found.insert(.associatedDomains)
        }

        // 2. project.yml Info.plist / extension settings.
        if yml.contains("NSSupportsLiveActivities") {
            found.insert(.liveActivities)
            found.insert(.widgets)
        }
        if yml.contains("INFOPLIST_KEY_NSHealthShareUsageDescription")
            || yml.contains("INFOPLIST_KEY_NSHealthUpdateUsageDescription")
            || yml.contains("NSHealthShareUsageDescription") {
            found.insert(.healthKit)
        }
        if yml.contains("ASSETCATALOG_COMPILER_WIDGET_BACKGROUND_COLOR_NAME")
            || yml.range(of: #"(?m)^[ \t]*type:[ \t]*app-extension[ \t]*$"#, options: .regularExpression) != nil {
            found.insert(.widgets)
        }

        // 3. Generated Capabilities/AppCapabilities.swift manifest.
        if let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            for case let url as URL in enumerator {
                let last = url.lastPathComponent
                if ["build", ".build", ".build-release", "DerivedData", ".git", "Pods", "xcuserdata", ".iosbuildassistant-backups"].contains(last) {
                    enumerator.skipDescendants()
                    continue
                }
                if last == "AppCapabilities.swift", url.deletingLastPathComponent().lastPathComponent == "Capabilities",
                   let text = try? String(contentsOf: url, encoding: .utf8),
                   let list = firstCapture(in: text, pattern: #"static let enabled: \[AppCapability\] = \[([^\]]*)\]"#) {
                    for part in list.split(separator: ",") {
                        let raw = part.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ".", with: "")
                        if let capability = AppleCapability(rawValue: raw) { found.insert(capability) }
                    }
                    break
                }
            }
        }

        // 4. Declared privacy permissions in project.yml / Info.plist.
        for permission in AppPermission.declaredPermissions(inProject: folder, fileManager: fm) {
            switch permission {
            case .camera: found.insert(.camera)
            case .photoLibrary, .photoLibraryAdd: found.insert(.photoLibrary)
            case .locationWhenInUse, .locationAlways, .locationTemporary: found.insert(.location)
            case .notifications: found.insert(.notifications)
            case .faceID: found.insert(.faceID)
            case .health: found.insert(.healthKit)
            default: break
            }
        }

        // 5. StoreKit has no entitlement; detect it from Swift sources.
        if let enumerator = fm.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
            var visited = 0
            for case let url as URL in enumerator {
                let last = url.lastPathComponent
                if ["build", ".build", ".build-release", "DerivedData", ".git", "Pods", "xcuserdata", ".iosbuildassistant-backups"].contains(last) {
                    enumerator.skipDescendants()
                    continue
                }
                visited += 1
                if visited > 4000 { break }
                guard url.pathExtension.lowercased() == "swift",
                      let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                if text.contains("import StoreKit") || text.contains("Product.products(") {
                    found.insert(.inAppPurchase)
                    break
                }
            }
        }

        if found.contains(.liveActivities) { found.insert(.widgets) }
        return found
    }

    private static func firstCapture(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges >= 2,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

/// Persists the Capabilities & Services selection in the owner-only settings
/// SQLite database (`project.capabilities.selected.v1`). The same selection
/// is stored in `.iosproject` drafts and the New Project autosave.
enum AppleCapabilitySelectionStore {
    static let storageKey = "project.capabilities.selected.v1"

    static func load() -> Set<AppleCapability> {
        guard let data = SettingsDatabase.data(forKey: storageKey),
              let raw = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return Set(raw.compactMap { AppleCapability(rawValue: $0) })
    }

    @discardableResult
    static func save(_ selected: Set<AppleCapability>) -> Bool {
        let raw = AppleCapability.allCases.filter { selected.contains($0) }.map(\.rawValue)
        guard let data = try? JSONEncoder().encode(raw) else { return false }
        return SettingsDatabase.set(data, forKey: storageKey)
    }

    static func clear() {
        SettingsDatabase.remove(forKey: storageKey)
    }
}
