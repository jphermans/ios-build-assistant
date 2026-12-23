import Foundation
import CryptoKit

struct AppStoreListingLocale: Codable, Equatable {
    let name: String
    let subtitle: String
    let promotionalText: String
    let keywords: String
    let description: String
    let whatsNew: String

    enum CodingKeys: String, CodingKey {
        case name, subtitle, description, keywords
        case promotionalText = "promotional_text"
        case whatsNew = "whats_new"
    }
}

enum AppStoreListingError: LocalizedError {
    case invalid(String)
    case api(status: Int, message: String)
    case missing(String)
    case invalidResponse(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        case .api(let status, let message): return "App Store Connect API error (\(status)): \(message)"
        case .missing(let message): return message
        case .invalidResponse(let message): return message
        }
    }
}

struct AppStoreListingPackage: Equatable {
    let rootURL: URL
    let bundleID: String
    let primaryLanguage: String
    let appStoreIcon: String?
    let locales: [String: AppStoreListingLocale]
    let screenshotFiles: [String]
    let screenshotSize: [Int]?

    static let nameLimit = 30
    static let subtitleLimit = 30
    static let promotionalTextLimit = 170
    static let keywordsLimit = 100
    static let descriptionLimit = 4000
    static let whatsNewLimit = 4000

    private struct MetadataFile: Decodable {
        struct AppInfo: Decodable {
            let bundle_id: String
            let primary_language: String?
            let app_store_icon: String?
        }
        struct ScreenshotInfo: Decodable {
            let files: [String]?
            let size: [Int]?
        }
        let app: AppInfo
        let locales: [String: AppStoreListingLocale]
        let screenshots: ScreenshotInfo?
    }

    static func load(from folder: URL) throws -> AppStoreListingPackage {
        let metadataURL = folder.appendingPathComponent("metadata.json")
        guard FileManager.default.fileExists(atPath: metadataURL.path) else {
            throw AppStoreListingError.invalid("Choose a folder containing metadata.json (for example docs/app-store).")
        }
        let data: Data
        do { data = try Data(contentsOf: metadataURL) } catch {
            throw AppStoreListingError.invalid("Could not read metadata.json: \(error.localizedDescription)")
        }
        let metadata: MetadataFile
        do { metadata = try JSONDecoder().decode(MetadataFile.self, from: data) } catch {
            throw AppStoreListingError.invalid("metadata.json is not valid listing metadata: \(error.localizedDescription)")
        }
        let screenshotsFolder = folder.appendingPathComponent("screenshots", isDirectory: true)
        var files = metadata.screenshots?.files ?? []
        if files.isEmpty {
            let found = (try? FileManager.default.contentsOfDirectory(at: screenshotsFolder, includingPropertiesForKeys: nil)) ?? []
            files = found.filter { $0.pathExtension.lowercased() == "png" }.map(\.lastPathComponent).sorted()
        }
        return AppStoreListingPackage(
            rootURL: folder,
            bundleID: metadata.app.bundle_id.trimmingCharacters(in: .whitespacesAndNewlines),
            primaryLanguage: (metadata.app.primary_language ?? "en-US").trimmingCharacters(in: .whitespacesAndNewlines),
            appStoreIcon: metadata.app.app_store_icon,
            locales: metadata.locales,
            screenshotFiles: files,
            screenshotSize: metadata.screenshots?.size
        )
    }

    func screenshotURLs() -> [URL] {
        let folder = rootURL.appendingPathComponent("screenshots", isDirectory: true)
        return screenshotFiles.map { folder.appendingPathComponent($0) }
    }

    func iconURL() -> URL? {
        guard let appStoreIcon, !appStoreIcon.isEmpty else { return nil }
        return rootURL.appendingPathComponent("screenshots", isDirectory: true).appendingPathComponent(appStoreIcon)
    }

    /// Apple App Store Connect character limits and asset checks. Returns
    /// human-readable problems; an empty array means the package is uploadable.
    var validationIssues: [String] {
        var issues: [String] = []
        if bundleID.isEmpty { issues.append("metadata.json is missing app.bundle_id.") }
        if locales.isEmpty { issues.append("metadata.json has no locales.") }
        if !locales.keys.contains(primaryLanguage) {
            issues.append("Primary language \(primaryLanguage) is not present in locales.")
        }
        let knownLocales = Set(["en-US", "en-GB", "en-AU", "en-CA", "nl-NL", "fr-FR", "de-DE", "es-ES", "es-MX", "it", "pt-PT", "pt-BR", "zh-Hans", "zh-Hant", "ja", "ko", "ar-SA", "ar", "da", "fi", "nb", "sv", "pl", "ru", "tr", "th", "vi", "id", "ms", "cs", "el", "he", "hi", "hu", "ro", "sk", "uk"])
        for (locale, copy) in locales.sorted(by: { $0.key < $1.key }) {
            if !knownLocales.contains(locale) {
                issues.append("Unrecognized App Store locale: \(locale).")
            }
            if copy.name.count > Self.nameLimit { issues.append("\(locale) name is \(copy.name.count) chars (max \(Self.nameLimit)).") }
            if copy.subtitle.count > Self.subtitleLimit { issues.append("\(locale) subtitle is \(copy.subtitle.count) chars (max \(Self.subtitleLimit)).") }
            if copy.promotionalText.count > Self.promotionalTextLimit { issues.append("\(locale) promotional text is \(copy.promotionalText.count) chars (max \(Self.promotionalTextLimit)).") }
            if copy.keywords.count > Self.keywordsLimit { issues.append("\(locale) keywords are \(copy.keywords.count) chars (max \(Self.keywordsLimit)).") }
            if copy.keywords.contains(" ") { issues.append("\(locale) keywords contain spaces.") }
            if copy.description.count > Self.descriptionLimit { issues.append("\(locale) description is \(copy.description.count) chars (max \(Self.descriptionLimit)).") }
            if copy.whatsNew.count > Self.whatsNewLimit { issues.append("\(locale) whats_new is \(copy.whatsNew.count) chars (max \(Self.whatsNewLimit)).") }
            if copy.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append("\(locale) name is empty.") }
            if copy.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append("\(locale) description is empty.") }
        }
        let urls = screenshotURLs()
        if urls.isEmpty { issues.append("No screenshots were listed in metadata.json.") }
        for url in urls {
            guard FileManager.default.fileExists(atPath: url.path) else {
                issues.append("Missing screenshot: screenshots/\(url.lastPathComponent).")
                continue
            }
            if let png = Self.pngInfo(at: url) {
                if png.colorType == 6 { issues.append("\(url.lastPathComponent) has an alpha channel; App Store screenshots must be opaque RGB.") }
                if let expected = screenshotSize, expected.count == 2, (png.width != expected[0] || png.height != expected[1]) {
                    issues.append("\(url.lastPathComponent) is \(png.width)x\(png.height), expected \(expected[0])x\(expected[1]).")
                }
            } else {
                issues.append("\(url.lastPathComponent) is not a readable PNG.")
            }
        }
        if let iconURL = iconURL() {
            if !FileManager.default.fileExists(atPath: iconURL.path) {
                issues.append("Missing app icon: screenshots/\(iconURL.lastPathComponent).")
            } else if let png = Self.pngInfo(at: iconURL) {
                if png.width != 1024 || png.height != 1024 { issues.append("App icon is \(png.width)x\(png.height), expected 1024x1024.") }
                if png.colorType == 6 { issues.append("App icon has an alpha channel; use opaque RGB.") }
            } else {
                issues.append("App icon is not a readable PNG.")
            }
        }
        return issues
    }

    private struct PNGInfo {
        let width: Int
        let height: Int
        let colorType: Int
    }

    private static func pngInfo(at url: URL) -> PNGInfo? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let header = try? handle.read(upToCount: 33), header.count >= 33 else { return nil }
        let bytes = [UInt8](header)
        guard bytes[0] == 0x89, bytes[1] == 0x50, bytes[2] == 0x4E, bytes[3] == 0x47 else { return nil }
        guard String(bytes: bytes[12..<16], encoding: .ascii) == "IHDR" else { return nil }
        let width = (Int(bytes[16]) << 24) | (Int(bytes[17]) << 16) | (Int(bytes[18]) << 8) | Int(bytes[19])
        let height = (Int(bytes[20]) << 24) | (Int(bytes[21]) << 16) | (Int(bytes[22]) << 8) | Int(bytes[23])
        return PNGInfo(width: width, height: height, colorType: Int(bytes[25]))
    }
}

/// App Store Connect API JWT (ES256) signed with the P-256 .p8 private key.
enum AppStoreConnectJWT {
    static func make(credentials: AppStoreConnectCredentials, now: Date = Date(), lifetime: TimeInterval = 1200) throws -> String {
        if let problem = credentials.validationError {
            throw AppStoreListingError.invalid(problem)
        }
        let key: P256.Signing.PrivateKey
        do { key = try P256.Signing.PrivateKey(pemRepresentation: credentials.trimmedPrivateKey) } catch {
            throw AppStoreListingError.invalid("The App Store Connect private key could not be parsed: \(error.localizedDescription)")
        }
        let header: [String: Any] = ["alg": "ES256", "kid": credentials.trimmedKeyID, "typ": "JWT"]
        let payload: [String: Any] = [
            "iss": credentials.trimmedIssuerID,
            "iat": Int(now.timeIntervalSince1970),
            "exp": Int(now.addingTimeInterval(lifetime).timeIntervalSince1970),
            "aud": "appstoreconnect-v1"
        ]
        let headerData = try JSONSerialization.data(withJSONObject: header, options: [.sortedKeys])
        let payloadData = try JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys])
        let signingInput = base64URL(headerData) + "." + base64URL(payloadData)
        let signature = try key.signature(for: Data(signingInput.utf8))
        return signingInput + "." + base64URL(signature.rawRepresentation)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

protocol AppStoreConnectTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

final class URLSessionAppStoreConnectTransport: AppStoreConnectTransport {
    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppStoreListingError.invalidResponse("App Store Connect returned a non-HTTP response.")
        }
        return (data, http)
    }
}

struct AppStoreListingUploadSummary: Equatable {
    let appID: String
    let appName: String
    let versionID: String
    let versionString: String
    let versionState: String
    let localesUpdated: [String]
    let localesCreated: [String]
    let screenshotsDeleted: Int
    let screenshotsUploaded: Int

    var message: String {
        "Uploaded App Store listing for \(appName) (\(versionString) · \(versionState)): \(localesUpdated.count) locale(s) updated, \(localesCreated.count) created, \(screenshotsUploaded) screenshot(s) uploaded\(screenshotsDeleted > 0 ? ", \(screenshotsDeleted) old screenshot(s) replaced" : "")."
    }
}

/// Uploads listing metadata (names, subtitles, descriptions, keywords,
/// promotional text, What's New) and macOS APP_DESKTOP screenshots to an
/// existing App Store Connect app version using the App Store Connect API.
/// The API cannot create a new app record; create the app in App Store
/// Connect first and save a key in Settings → Publish.
final class AppStoreListingUploader {
    let credentials: AppStoreConnectCredentials
    let transport: AppStoreConnectTransport
    let baseURL: URL

    init(
        credentials: AppStoreConnectCredentials,
        transport: AppStoreConnectTransport = URLSessionAppStoreConnectTransport(),
        baseURL: URL = URL(string: "https://api.appstoreconnect.apple.com")!
    ) {
        self.credentials = credentials
        self.transport = transport
        self.baseURL = baseURL
    }

    func upload(package: AppStoreListingPackage, log: @escaping (String) -> Void = { _ in }) async throws -> AppStoreListingUploadSummary {
        try Task.checkCancellation()
        let issues = package.validationIssues
        guard issues.isEmpty else {
            throw AppStoreListingError.invalid(issues.joined(separator: "\n"))
        }
        let token = try AppStoreConnectJWT.make(credentials: credentials)
        log("Connecting to App Store Connect for \(package.bundleID)…")
        let app = try await findApp(bundleID: package.bundleID, token: token)
        let appID = app.id
        let appName = (app.attributes["name"] as? String) ?? package.bundleID
        log("Found app: \(appName) (\(appID))")

        let version = try await findEditableVersion(appID: appID, token: token)
        log("Using version \(version.versionString) (\(version.state))")

        let appInfoID = try await findAppInfo(appID: appID, token: token)
        let appInfoLocalizations = try await fetchLocalizations(path: "v1/appInfos/\(appInfoID)/appInfoLocalizations", token: token)
        var appInfoByLocale: [String: String] = [:]
        for item in appInfoLocalizations {
            if let locale = item.attributes["locale"] as? String { appInfoByLocale[locale] = item.id }
        }
        let versionLocalizations = try await fetchLocalizations(path: "v1/appStoreVersions/\(version.id)/appStoreVersionLocalizations", token: token)
        var versionByLocale: [String: String] = [:]
        for item in versionLocalizations {
            if let locale = item.attributes["locale"] as? String { versionByLocale[locale] = item.id }
        }

        var updated: [String] = []
        var created: [String] = []
        var versionLocIDs: [String: String] = [:]

        for (locale, copy) in package.locales.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            // App info: name + subtitle
            let infoAttributes: [String: Any] = ["name": copy.name, "subtitle": copy.subtitle]
            if let id = appInfoByLocale[locale] {
                let body: [String: Any] = ["data": ["type": "appInfoLocalizations", "id": id, "attributes": infoAttributes]]
                _ = try await sendJSON(method: "PATCH", path: "v1/appInfoLocalizations/\(id)", body: body, token: token)
                log("Updated app name and subtitle for \(locale)")
            } else {
                let body: [String: Any] = [
                    "data": [
                        "type": "appInfoLocalizations",
                        "attributes": ["locale": locale, "name": copy.name, "subtitle": copy.subtitle],
                        "relationships": ["appInfo": ["data": ["type": "appInfos", "id": appInfoID]]]
                    ]
                ]
                let result = try await sendJSON(method: "POST", path: "v1/appInfoLocalizations", body: body, token: token)
                if let id = (result["data"] as? [String: Any])?["id"] as? String, !id.isEmpty {
                    appInfoByLocale[locale] = id
                }
                created.append(locale)
                log("Created app name and subtitle for \(locale)")
            }

            // Version localization: description, keywords, promotional text, What's New
            let versionAttributes: [String: Any] = [
                "description": copy.description,
                "keywords": copy.keywords,
                "promotionalText": copy.promotionalText,
                "whatsNew": copy.whatsNew
            ]
            let versionLocID: String
            if let id = versionByLocale[locale] {
                let body: [String: Any] = ["data": ["type": "appStoreVersionLocalizations", "id": id, "attributes": versionAttributes]]
                _ = try await sendJSON(method: "PATCH", path: "v1/appStoreVersionLocalizations/\(id)", body: body, token: token)
                versionLocID = id
                if !created.contains(locale) { updated.append(locale) }
                log("Updated version metadata for \(locale)")
            } else {
                var attrs = versionAttributes
                attrs["locale"] = locale
                let body: [String: Any] = [
                    "data": [
                        "type": "appStoreVersionLocalizations",
                        "attributes": attrs,
                        "relationships": ["appStoreVersion": ["data": ["type": "appStoreVersions", "id": version.id]]]
                    ]
                ]
                let result = try await sendJSON(method: "POST", path: "v1/appStoreVersionLocalizations", body: body, token: token)
                guard let id = (result["data"] as? [String: Any])?["id"] as? String, !id.isEmpty else {
                    throw AppStoreListingError.invalidResponse("App Store Connect did not return a localization ID for \(locale).")
                }
                versionByLocale[locale] = id
                if !created.contains(locale) { created.append(locale) }
                versionLocID = id
                log("Created version metadata for \(locale)")
            }
            versionLocIDs[locale] = versionLocID
        }

        var screenshotsDeleted = 0
        var screenshotsUploaded = 0
        let screenshots = package.screenshotURLs()
        for (locale, locID) in versionLocIDs.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            let setID = try await screenshotSetID(localizationID: locID, token: token)
            screenshotsDeleted += try await deleteExistingScreenshots(setID: setID, token: token, log: log)
            for url in screenshots {
                try Task.checkCancellation()
                try await uploadScreenshot(url, setID: setID, token: token, log: log)
                screenshotsUploaded += 1
            }
            log("Uploaded \(screenshots.count) screenshot(s) for \(locale)")
        }

        return AppStoreListingUploadSummary(
            appID: appID,
            appName: appName,
            versionID: version.id,
            versionString: version.versionString,
            versionState: version.state,
            localesUpdated: updated,
            localesCreated: created,
            screenshotsDeleted: screenshotsDeleted,
            screenshotsUploaded: screenshotsUploaded
        )
    }

    // MARK: - Lookup helpers

    private func findApp(bundleID: String, token: String) async throws -> (id: String, attributes: [String: Any]) {
        let result = try await sendJSON(
            method: "GET",
            path: "v1/apps",
            query: [URLQueryItem(name: "filter[bundleId]", value: bundleID), URLQueryItem(name: "limit", value: "1")],
            token: token
        )
        guard let data = result["data"] as? [[String: Any]], let first = data.first, let id = first["id"] as? String else {
            throw AppStoreListingError.missing("No App Store Connect app record was found for bundle ID \(bundleID). Create the app record in App Store Connect first; the API cannot create new app records.")
        }
        return (id, (first["attributes"] as? [String: Any]) ?? [:])
    }

    private struct VersionChoice {
        let id: String
        let versionString: String
        let state: String
    }

    private func findEditableVersion(appID: String, token: String) async throws -> VersionChoice {
        let result = try await sendJSON(
            method: "GET",
            path: "v1/apps/\(appID)/appStoreVersions",
            query: [URLQueryItem(name: "limit", value: "50")],
            token: token
        )
        let versions = (result["data"] as? [[String: Any]]) ?? []
        let editableStates: Set<String> = ["PREPARE_FOR_SUBMISSION", "REJECTED", "METADATA_REJECTED", "DEVELOPER_REJECTED", "READY_FOR_REVIEW", "WAITING_FOR_REVIEW", "INVALID_BINARY"]
        let candidates: [VersionChoice] = versions.compactMap { item in
            guard let id = item["id"] as? String,
                  let attrs = item["attributes"] as? [String: Any] else { return nil }
            let state = (attrs["appStoreState"] as? String) ?? (attrs["state"] as? String) ?? ""
            return VersionChoice(id: id, versionString: (attrs["versionString"] as? String) ?? "unknown", state: state)
        }.sorted { a, b in
            a.versionString.localizedStandardCompare(b.versionString) == .orderedDescending
        }
        if let editable = candidates.first(where: { editableStates.contains($0.state) }) {
            return editable
        }
        if let first = candidates.first {
            throw AppStoreListingError.invalid("App Store version \(first.versionString) is in state \(first.state); create or open a version in Prepare for Submission in App Store Connect before uploading metadata and screenshots.")
        }
        throw AppStoreListingError.missing("No App Store versions were found for this app. Create a version in App Store Connect first.")
    }

    private func findAppInfo(appID: String, token: String) async throws -> String {
        let result = try await sendJSON(
            method: "GET",
            path: "v1/apps/\(appID)/appInfos",
            query: [URLQueryItem(name: "limit", value: "50")],
            token: token
        )
        let infos = (result["data"] as? [[String: Any]]) ?? []
        let editableStates: Set<String> = ["PREPARE_FOR_SUBMISSION", "REJECTED", "METADATA_REJECTED", "DEVELOPER_REJECTED", "READY_FOR_REVIEW", "WAITING_FOR_REVIEW", "INVALID_BINARY"]
        let sorted = infos.sorted { a, b in
            let stateA = ((a["attributes"] as? [String: Any])?["appStoreState"] as? String) ?? ""
            let stateB = ((b["attributes"] as? [String: Any])?["appStoreState"] as? String) ?? ""
            return editableStates.contains(stateA) && !editableStates.contains(stateB)
        }
        guard let id = sorted.compactMap({ $0["id"] as? String }).first else {
            throw AppStoreListingError.missing("No App Info record was found for this app. Open the app version in App Store Connect once, then retry.")
        }
        return id
    }

    private func fetchLocalizations(path: String, token: String) async throws -> [(id: String, attributes: [String: Any])] {
        let result = try await sendJSON(method: "GET", path: path, query: [URLQueryItem(name: "limit", value: "50")], token: token)
        let items = (result["data"] as? [[String: Any]]) ?? []
        return items.compactMap { item in
            guard let id = item["id"] as? String else { return nil }
            return (id, (item["attributes"] as? [String: Any]) ?? [:])
        }
    }

    // MARK: - Screenshots

    private func screenshotSetID(localizationID: String, token: String) async throws -> String {
        let result = try await sendJSON(
            method: "GET",
            path: "v1/appStoreVersionLocalizations/\(localizationID)/appScreenshotSets",
            query: [URLQueryItem(name: "limit", value: "50")],
            token: token
        )
        let sets = (result["data"] as? [[String: Any]]) ?? []
        for set in sets {
            guard let id = set["id"] as? String,
                  let attrs = set["attributes"] as? [String: Any],
                  let displayType = attrs["screenshotDisplayType"] as? String else { continue }
            if displayType == "APP_DESKTOP" { return id }
        }
        let body: [String: Any] = [
            "data": [
                "type": "appScreenshotSets",
                "attributes": ["screenshotDisplayType": "APP_DESKTOP"],
                "relationships": ["appStoreVersionLocalization": ["data": ["type": "appStoreVersionLocalizations", "id": localizationID]]]
            ]
        ]
        let created = try await sendJSON(method: "POST", path: "v1/appScreenshotSets", body: body, token: token)
        guard let id = (created["data"] as? [String: Any])?["id"] as? String, !id.isEmpty else {
            throw AppStoreListingError.invalidResponse("App Store Connect did not return an app screenshot set ID.")
        }
        return id
    }

    private func deleteExistingScreenshots(setID: String, token: String, log: (String) -> Void) async throws -> Int {
        let result = try await sendJSON(
            method: "GET",
            path: "v1/appScreenshotSets/\(setID)/appScreenshots",
            query: [URLQueryItem(name: "limit", value: "50")],
            token: token
        )
        let screenshots = (result["data"] as? [[String: Any]]) ?? []
        var deleted = 0
        for shot in screenshots {
            guard let id = shot["id"] as? String else { continue }
            _ = try await sendJSON(method: "DELETE", path: "v1/appScreenshots/\(id)", expectedEmpty: true, token: token)
            deleted += 1
        }
        if deleted > 0 { log("Replaced \(deleted) existing macOS screenshot(s)") }
        return deleted
    }

    private func uploadScreenshot(_ url: URL, setID: String, token: String, log: (String) -> Void) async throws {
        let data = try Data(contentsOf: url)
        let md5 = Insecure.MD5.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let reserveBody: [String: Any] = [
            "data": [
                "type": "appScreenshots",
                "attributes": ["fileName": url.lastPathComponent, "fileSize": data.count],
                "relationships": ["appScreenshotSet": ["data": ["type": "appScreenshotSets", "id": setID]]]
            ]
        ]
        let reserved = try await sendJSON(method: "POST", path: "v1/appScreenshots", body: reserveBody, token: token)
        guard let shot = reserved["data"] as? [String: Any],
              let shotID = shot["id"] as? String,
              let attrs = shot["attributes"] as? [String: Any],
              let operations = attrs["uploadOperations"] as? [[String: Any]], !operations.isEmpty else {
            throw AppStoreListingError.invalidResponse("App Store Connect did not return upload operations for \(url.lastPathComponent).")
        }
        for operation in operations {
            guard let method = operation["method"] as? String,
                  let urlString = operation["url"] as? String,
                  let uploadURL = URL(string: urlString),
                  let offset = operation["offset"] as? Int,
                  let length = operation["length"] as? Int,
                  offset >= 0, length >= 0, offset + length <= data.count else {
                throw AppStoreListingError.invalidResponse("Invalid upload operation for \(url.lastPathComponent).")
            }
            var request = URLRequest(url: uploadURL)
            request.httpMethod = method
            request.httpBody = data.subdata(in: offset..<(offset + length))
            if let headers = operation["requestHeaders"] as? [[String: Any]] {
                for header in headers {
                    if let name = header["name"] as? String, let value = header["value"] as? String {
                        request.setValue(value, forHTTPHeaderField: name)
                    }
                }
            }
            let (_, response) = try await transport.send(request)
            guard (200...299).contains(response.statusCode) else {
                throw AppStoreListingError.api(status: response.statusCode, message: "Asset upload failed for \(url.lastPathComponent).")
            }
        }
        let commitBody: [String: Any] = [
            "data": [
                "type": "appScreenshots",
                "id": shotID,
                "attributes": ["uploaded": true, "sourceFileChecksum": md5]
            ]
        ]
        _ = try await sendJSON(method: "PATCH", path: "v1/appScreenshots/\(shotID)", body: commitBody, token: token)
        log("Uploaded \(url.lastPathComponent)")
    }

    // MARK: - Requests

    private func sendJSON(
        method: String,
        path: String,
        query: [URLQueryItem] = [],
        body: [String: Any]? = nil,
        expectedEmpty: Bool = false,
        token: String
    ) async throws -> [String: Any] {
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else {
            throw AppStoreListingError.invalidResponse("Could not build App Store Connect URL for \(path).")
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [])
        }
        let (data, response) = try await transport.send(request)
        guard (200...299).contains(response.statusCode) else {
            let detail = parseAPIError(data: data)
            throw AppStoreListingError.api(status: response.statusCode, message: detail ?? "Request failed for \(method) \(path).")
        }
        if expectedEmpty || data.isEmpty { return [:] }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw AppStoreListingError.invalidResponse("App Store Connect returned invalid JSON for \(method) \(path).")
        }
        return json
    }

    private func parseAPIError(data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let errors = json["errors"] as? [[String: Any]] else { return nil }
        let messages = errors.compactMap { error -> String? in
            let detail = error["detail"] as? String
            let title = error["title"] as? String
            if let detail, !detail.isEmpty { return detail }
            return title
        }
        return messages.isEmpty ? nil : messages.joined(separator: " · ")
    }
}
