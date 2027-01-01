import Foundation

// Moved from ProjectCreator.swift — same type, split for maintainability.
extension ProjectCreator {
    /// Generates the Swift capability integration starter files written into
    /// `<AppName>/Capabilities/`. They make the selected Apple capabilities
    /// visible in the generated project code and compile out of the box.
    func capabilityStarterFiles(_ request: NewProjectRequest, capabilities: [AppleCapability]) -> [(name: String, contents: String)] {
        let expanded = AppleCapability.expanded(selected: Set(capabilities))
        guard !expanded.isEmpty else { return [] }
        var files: [(name: String, contents: String)] = [
            ("AppCapabilities.swift", capabilityManifestStarter(request, capabilities: expanded))
        ]
        for capability in AppleCapability.allCases where expanded.contains(capability) {
            switch capability {
            case .iCloud:
                files.append(("CloudSyncService.swift", cloudSyncServiceStarter(request)))
            case .pushNotifications:
                files.append(("PushNotificationService.swift", pushNotificationServiceStarter(request)))
            case .appGroups:
                files.append(("SharedGroupStore.swift", sharedGroupStoreStarter(request)))
            case .signInWithApple:
                files.append(("AppleSignInService.swift", appleSignInServiceStarter(request)))
            case .healthKit:
                files.append(("HealthKitService.swift", healthKitServiceStarter(request)))
            case .associatedDomains:
                files.append(("UniversalLinkService.swift", universalLinkServiceStarter(request)))
            case .inAppPurchase:
                files.append(("StoreKitService.swift", storeKitServiceStarter(request)))
            case .widgets:
                files.append(("WidgetRefreshService.swift", widgetRefreshServiceStarter(request)))
            case .liveActivities:
                files.append(("LiveActivityController.swift", liveActivityControllerStarter(request)))
            case .camera:
                files.append(("CameraAccessService.swift", cameraAccessServiceStarter(request)))
            case .photoLibrary:
                files.append(("PhotoLibraryAccessService.swift", photoLibraryAccessServiceStarter(request)))
            case .location:
                files.append(("LocationAccessService.swift", locationAccessServiceStarter(request)))
            case .notifications:
                files.append(("NotificationPermissionService.swift", notificationPermissionServiceStarter(request)))
            case .faceID:
                files.append(("FaceIDAccessService.swift", faceIDAccessServiceStarter(request)))
            }
        }
        return files
    }

    struct CapabilityInstallFile {
        let relativePath: String
        let contents: Data
    }

    /// Capability files to install into an existing project when Edit with AI
    /// adds capabilities. Existing service files are preserved by the caller;
    /// the manifest and missing files are generated from the current set.
    func capabilityInstallFiles(request: NewProjectRequest, capabilities: [AppleCapability], appFolderRelativePath: String, existingWidget: Bool) -> [CapabilityInstallFile] {
        let expanded = AppleCapability.expanded(selected: Set(capabilities))
        guard !expanded.isEmpty else { return [] }
        var files: [CapabilityInstallFile] = []
        let base = appFolderRelativePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        for file in capabilityStarterFiles(request, capabilities: expanded) {
            let prefix = base.isEmpty ? "" : base + "/"
            files.append(CapabilityInstallFile(relativePath: prefix + "Capabilities/" + file.name, contents: Data(file.contents.utf8)))
        }
        let widgetName = AppleCapability.widgetTargetName(for: request.name)
        let live = expanded.contains(.liveActivities)
        if !existingWidget {
            files.append(CapabilityInstallFile(relativePath: "\(widgetName)/\(widgetName).swift", contents: Data(widgetStarter(request, liveActivities: live).utf8)))
            let assetsBase = "\(widgetName)/Assets.xcassets"
            files.append(CapabilityInstallFile(relativePath: "\(assetsBase)/Contents.json", contents: Data(assetsContents.utf8)))
            files.append(CapabilityInstallFile(relativePath: "\(assetsBase)/AccentColor.colorset/Contents.json", contents: Data(emptyColorSetContents.utf8)))
            files.append(CapabilityInstallFile(relativePath: "\(assetsBase)/WidgetBackground.colorset/Contents.json", contents: Data(emptyColorSetContents.utf8)))
        }
        if live {
            files.append(CapabilityInstallFile(relativePath: "Shared/\(request.name)LiveActivityAttributes.swift", contents: Data(liveActivityAttributesStarter(request).utf8)))
            files.append(CapabilityInstallFile(relativePath: "\(widgetName)/\(widgetName)LiveActivity.swift", contents: Data(liveActivityWidgetStarter(request).utf8)))
        }
        return files
    }

    func capabilityManifestStarter(_ request: NewProjectRequest, capabilities: [AppleCapability]) -> String {
        let allCases = AppleCapability.allCases
        let caseLines = allCases.map { "    case \($0.rawValue)" }.joined(separator: "\n")
        let titleLines = allCases.map { "        case .\($0.rawValue): return \(swiftLiteral($0.displayName))" }.joined(separator: "\n")
        let enabledLine = allCases.filter { capabilities.contains($0) }.map { ".\($0.rawValue)" }.joined(separator: ", ")
        let appGroup = capabilities.contains(.appGroups) ? swiftLiteral("group.\(request.bundleID)") : "nil"
        let iCloudContainer = "nil"
        let usesICloudKeyValue = capabilities.contains(.iCloud) ? "true" : "false"
        let associatedDomain = capabilities.contains(.associatedDomains)
            ? swiftLiteral(AppleCapability.associatedDomainPlaceholder(organization: request.organization))
            : "nil"
        return """
        import Foundation

        /// Apple capabilities selected in New Project → Capabilities & Services for \(request.name).
        /// Service wrappers in this folder show where each enabled capability is integrated.
        enum AppCapability: String, CaseIterable, Identifiable, Codable {
        \(caseLines)

            var id: String { rawValue }

            var title: String {
                switch self {
        \(titleLines)
                }
            }
        }

        enum AppCapabilityConfiguration {
            /// Capabilities enabled when this project was created.
            static let enabled: [AppCapability] = [\(enabledLine)]
            static let appBundleIdentifier = \(swiftLiteral(request.bundleID))
            static let appGroupIdentifier: String? = \(appGroup)
            static let iCloudContainerIdentifier: String? = \(iCloudContainer)
            static let usesICloudKeyValueStore: Bool = \(usesICloudKeyValue)
            static let associatedDomain: String? = \(associatedDomain)
        }
        """
        + "\n"
    }

    func cloudSyncServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import Foundation

        /// iCloud Key-Value sync for \(request.name) using NSUbiquitousKeyValueStore.
        /// This works with the ubiquity-kvstore-identifier entitlement only and
        /// needs no CloudKit container or Developer portal container setup.
        final class CloudSyncService {
            static let shared = CloudSyncService()
            let store = NSUbiquitousKeyValueStore.default

            var isAvailable: Bool {
                FileManager.default.ubiquityIdentityToken != nil
            }

            @discardableResult
            func synchronize() -> Bool {
                store.synchronize()
            }

            func save(_ value: String, forKey key: String) {
                store.set(value, forKey: key)
                store.synchronize()
            }

            func save(_ data: Data, forKey key: String) {
                store.set(data, forKey: key)
                store.synchronize()
            }

            func string(forKey key: String) -> String? {
                store.string(forKey: key)
            }

            func data(forKey key: String) -> Data? {
                store.data(forKey: key)
            }

            func removeValue(forKey key: String) {
                store.removeObject(forKey: key)
                store.synchronize()
            }
        }
        """
        + "\n"
    }

    func pushNotificationServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import UIKit
        import UserNotifications

        /// Push Notifications registration for \(request.name).
        final class PushNotificationService {
            static let shared = PushNotificationService()

            func requestAuthorization() async throws -> Bool {
                try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
            }

            @MainActor
            func registerForRemoteNotifications() {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        """
        + "\n"
    }

    func sharedGroupStoreStarter(_ request: NewProjectRequest) -> String {
        """
        import Foundation

        /// App Groups shared storage for \(request.name) (group.\(request.bundleID)).
        final class SharedGroupStore {
            static let shared = SharedGroupStore()
            let appGroupIdentifier: String
            let defaults: UserDefaults

            init(appGroupIdentifier: String = "group.\(request.bundleID)") {
                self.appGroupIdentifier = appGroupIdentifier
                self.defaults = UserDefaults(suiteName: appGroupIdentifier) ?? .standard
            }

            func set(_ value: String, forKey key: String) {
                defaults.set(value, forKey: key)
            }

            func string(forKey key: String) -> String? {
                defaults.string(forKey: key)
            }
        }
        """
        + "\n"
    }

    func appleSignInServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import AuthenticationServices
        import UIKit

        /// Sign in with Apple integration for \(request.name).
        final class AppleSignInService: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
            static let shared = AppleSignInService()
            var continuation: CheckedContinuation<ASAuthorizationAppleIDCredential, Error>?

            @MainActor
            func signIn() async throws -> ASAuthorizationAppleIDCredential {
                let request = ASAuthorizationAppleIDProvider().createRequest()
                request.requestedScopes = [.fullName, .email]
                let controller = ASAuthorizationController(authorizationRequests: [request])
                controller.delegate = self
                controller.presentationContextProvider = self
                return try await withCheckedThrowingContinuation { continuation in
                    self.continuation = continuation
                    controller.performRequests()
                }
            }

            func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
                defer { continuation = nil }
                guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential else {
                    continuation?.resume(throwing: NSError(domain: "AppleSignInService", code: -1, userInfo: [NSLocalizedDescriptionKey: "Unexpected authorization credential."]))
                    return
                }
                continuation?.resume(returning: credential)
            }

            func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
                defer { continuation = nil }
                continuation?.resume(throwing: error)
            }

            @MainActor
            func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
                UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .flatMap(\\.windows)
                    .first { $0.isKeyWindow } ?? ASPresentationAnchor()
            }
        }
        """
        + "\n"
    }

    func healthKitServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import Foundation
        import HealthKit

        /// HealthKit authorization and sample queries for \(request.name).
        final class HealthKitService {
            static let shared = HealthKitService()
            let store = HKHealthStore()

            var isAvailable: Bool { HKHealthStore.isHealthDataAvailable() }

            func requestAuthorization() async throws {
                guard HKHealthStore.isHealthDataAvailable(),
                      let stepCount = HKObjectType.quantityType(forIdentifier: .stepCount),
                      let heartRate = HKObjectType.quantityType(forIdentifier: .heartRate) else { return }
                let readTypes = Set<HKObjectType>([stepCount, heartRate])
                try await store.requestAuthorization(toShare: Set<HKSampleType>(), read: readTypes)
            }

            func latestStepCount() async throws -> Double? {
                guard let stepCount = HKObjectType.quantityType(forIdentifier: .stepCount) else { return nil }
                let predicate = HKQuery.predicateForSamples(withStart: Date().addingTimeInterval(-24 * 60 * 60), end: Date(), options: .strictStartDate)
                return try await withCheckedThrowingContinuation { continuation in
                    let query = HKStatisticsQuery(quantityType: stepCount, quantitySamplePredicate: predicate, options: .cumulativeSum) { _, statistics, error in
                        if let error {
                            continuation.resume(throwing: error)
                            return
                        }
                        continuation.resume(returning: statistics?.sumQuantity()?.doubleValue(for: .count()))
                    }
                    store.execute(query)
                }
            }
        }
        """
        + "\n"
    }

    func universalLinkServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import SwiftUI

        /// Associated Domains / universal link handling for \(request.name).
        final class UniversalLinkService: ObservableObject {
            static let shared = UniversalLinkService()
            @Published private(set) var lastOpenedURL: URL?

            @discardableResult
            func handle(_ url: URL) -> Bool {
                guard url.scheme == "https" else { return false }
                lastOpenedURL = url
                return true
            }
        }

        extension View {
            func onUniversalLink(_ handler: @escaping (URL) -> Bool) -> some View {
                onOpenURL { url in _ = handler(url) }
            }
        }
        """
        + "\n"
    }

    func storeKitServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import StoreKit

        /// StoreKit 2 in-app purchase integration for \(request.name). StoreKit needs no entitlement.
        final class StoreKitService {
            static let shared = StoreKitService()

            enum PurchaseOutcome {
                case purchased(String)
                case pending
                case cancelled
            }

            func products(for productIdentifiers: [String]) async throws -> [Product] {
                try await Product.products(for: productIdentifiers)
            }

            func purchase(_ product: Product) async throws -> PurchaseOutcome {
                let result = try await product.purchase()
                switch result {
                case .success(let verification):
                    switch verification {
                    case .verified(let transaction):
                        await transaction.finish()
                        return .purchased(product.id)
                    case .unverified(_, let error):
                        throw error
                    }
                case .userCancelled:
                    return .cancelled
                case .pending:
                    return .pending
                @unknown default:
                    return .pending
                }
            }

            func ownedProductIdentifiers() async -> [String] {
                var owned: [String] = []
                for await result in Transaction.currentEntitlements {
                    if case .verified(let transaction) = result {
                        owned.append(transaction.productID)
                    }
                }
                return owned
            }
        }
        """
        + "\n"
    }

    func widgetRefreshServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import WidgetKit

        /// WidgetKit timeline refresh helper for \(request.name). The widget extension lives in \(request.name)Widget.
        enum WidgetRefreshService {
            static func reloadAllTimelines() {
                WidgetCenter.shared.reloadAllTimelines()
            }

            static func reloadTimelines(ofKind kind: String) {
                WidgetCenter.shared.reloadTimelines(ofKind: kind)
            }
        }
        """
        + "\n"
    }

    func liveActivityControllerStarter(_ request: NewProjectRequest) -> String {
        """
        import ActivityKit

        /// Live Activities (ActivityKit) controller for \(request.name).
        @MainActor
        final class LiveActivityController {
            static let shared = LiveActivityController()
            typealias Attributes = \(request.name)LiveActivityAttributes

            @discardableResult
            func start(title: String, detail: String) throws -> Activity<Attributes>? {
                guard ActivityAuthorizationInfo().areActivitiesEnabled else { return nil }
                let content = ActivityContent(state: Attributes.ContentState(title: title, detail: detail), staleDate: nil)
                if #available(iOS 18.0, *) {
                    return try Activity.request(attributes: Attributes(name: "\(request.name)"), content: content, pushType: nil, style: .standard)
                } else {
                    return try Activity.request(attributes: Attributes(name: "\(request.name)"), content: content, pushType: nil)
                }
            }

            func update(_ activity: Activity<Attributes>, title: String, detail: String) async {
                let content = ActivityContent(state: Attributes.ContentState(title: title, detail: detail), staleDate: nil)
                await activity.update(content)
            }

            func end(_ activity: Activity<Attributes>, title: String, detail: String) async {
                let content = ActivityContent(state: Attributes.ContentState(title: title, detail: detail), staleDate: nil)
                await activity.end(content, dismissalPolicy: .default)
            }
        }
        """
        + "\n"
    }

    func cameraAccessServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import AVFoundation

        /// Camera permission helper for \(request.name).
        enum CameraAccessService {
            static func requestAccess() async -> Bool {
                switch AVCaptureDevice.authorizationStatus(for: .video) {
                case .authorized:
                    return true
                case .notDetermined:
                    return await AVCaptureDevice.requestAccess(for: .video)
                default:
                    return false
                }
            }
        }
        """
        + "\n"
    }

    func photoLibraryAccessServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import Photos

        /// Photo Library permission helper for \(request.name).
        enum PhotoLibraryAccessService {
            static func requestAccess() async -> PHAuthorizationStatus {
                await PHPhotoLibrary.requestAuthorization(for: .readWrite)
            }
        }
        """
        + "\n"
    }

    func locationAccessServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import CoreLocation

        /// Location permission helper for \(request.name).
        final class LocationAccessService: NSObject, CLLocationManagerDelegate {
            static let shared = LocationAccessService()
            let manager = CLLocationManager()
            var continuation: CheckedContinuation<CLAuthorizationStatus, Never>?

            @MainActor
            func requestWhenInUseAuthorization() async -> CLAuthorizationStatus {
                guard manager.authorizationStatus == .notDetermined else { return manager.authorizationStatus }
                return await withCheckedContinuation { continuation in
                    self.continuation = continuation
                    manager.delegate = self
                    manager.requestWhenInUseAuthorization()
                }
            }

            func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
                guard manager.authorizationStatus != .notDetermined else { return }
                continuation?.resume(returning: manager.authorizationStatus)
                continuation = nil
            }
        }
        """
        + "\n"
    }

    func notificationPermissionServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import UserNotifications

        /// Local notification permission helper for \(request.name).
        enum NotificationPermissionService {
            static func requestAuthorization() async throws -> Bool {
                try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
            }
        }
        """
        + "\n"
    }

    func faceIDAccessServiceStarter(_ request: NewProjectRequest) -> String {
        """
        import LocalAuthentication

        /// Face ID / biometric authentication helper for \(request.name).
        enum FaceIDAccessService {
            static func authenticate(reason: String) async throws -> Bool {
                let context = LAContext()
                var error: NSError?
                guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
                    if let error { throw error }
                    return false
                }
                return try await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason)
            }
        }
        """
        + "\n"
    }
}
