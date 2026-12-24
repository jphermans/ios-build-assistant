import Foundation

extension Notification.Name {
    static let appStoreConnectChanged = Notification.Name("io.jphsystems.IOSBuildAssistant.appStoreConnectChanged")
}

enum AppStoreConnectError: LocalizedError {
    case invalid(String)
    case keyFile(String)

    var errorDescription: String? {
        switch self {
        case .invalid(let message): return message
        case .keyFile(let message): return message
        }
    }
}

/// App Store Connect API credentials. Values are stored only in the owner-only
/// SQLite `tokens` table (accounts `asc.issuerID`, `asc.keyID`, `asc.privateKey`)
/// and are never written to project files, drafts, UserDefaults or logs.
struct AppStoreConnectCredentials: Equatable {
    /// PEM markers are assembled at runtime so repository secret scanners do
    /// not mistake validation checks for embedded private-key material.
    static let pemBeginMarker = ["-----BEGIN", "PRIVATE KEY-----"].joined(separator: " ")
    static let pemEndMarker = ["-----END", "PRIVATE KEY-----"].joined(separator: " ")

    var issuerID: String
    var keyID: String
    var privateKey: String

    var trimmedIssuerID: String { issuerID.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedKeyID: String { keyID.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedPrivateKey: String { privateKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Human-readable problem with the entered values, or nil when they look valid.
    var validationError: String? {
        let issuer = trimmedIssuerID
        if issuer.isEmpty { return "Enter the Issuer ID from App Store Connect." }
        let uuid = #"^[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}$"#
        if issuer.range(of: uuid, options: .regularExpression) == nil {
            return "Issuer ID should be the UUID shown above your API keys in App Store Connect, for example 12345678-1234-1234-1234-123456789012."
        }
        let key = trimmedKeyID
        if key.isEmpty { return "Enter the Key ID printed in the name of your AuthKey_XXXXXXXXXX.p8 file." }
        if key.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) == nil {
            return "Key ID must be 10 uppercase letters or digits, for example ABCDE12345."
        }
        let pem = trimmedPrivateKey
        if pem.isEmpty { return "Paste or import the private key from the AuthKey_XXXXXXXXXX.p8 file." }
        if !pem.contains(Self.pemBeginMarker) || !pem.contains(Self.pemEndMarker) {
            return "The private key must be the complete .p8 file contents, including the BEGIN PRIVATE KEY and END PRIVATE KEY lines."
        }
        return nil
    }
}

/// Owner-only SQLite storage for App Store Connect API credentials.
enum AppStoreConnectTokenStore {
    static let issuerAccount = "asc.issuerID"
    static let keyIDAccount = "asc.keyID"
    static let privateKeyAccount = "asc.privateKey"

    static func load() -> AppStoreConnectCredentials {
        AppStoreConnectCredentials(
            issuerID: SettingsDatabase.token(account: issuerAccount) ?? "",
            keyID: SettingsDatabase.token(account: keyIDAccount) ?? "",
            privateKey: SettingsDatabase.token(account: privateKeyAccount) ?? ""
        )
    }

    static func isConfigured() -> Bool {
        load().validationError == nil
    }

    static func hasStoredPrivateKey() -> Bool {
        !(SettingsDatabase.token(account: privateKeyAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    static func privateKeyCharacterCount() -> Int {
        (SettingsDatabase.token(account: privateKeyAccount) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    /// Saves the credentials into the protected SQLite `tokens` table.
    static func save(_ credentials: AppStoreConnectCredentials) throws {
        if let problem = credentials.validationError {
            throw AppStoreConnectError.invalid(problem)
        }
        let savedIssuer = SettingsDatabase.saveToken(credentials.trimmedIssuerID, account: issuerAccount)
        let savedKeyID = SettingsDatabase.saveToken(credentials.trimmedKeyID, account: keyIDAccount)
        let savedKey = SettingsDatabase.saveToken(credentials.trimmedPrivateKey, account: privateKeyAccount)
        guard savedIssuer, savedKeyID, savedKey else {
            throw AppStoreConnectError.invalid("Could not save the App Store Connect key to the protected SQLite tokens table.")
        }
    }

    static func remove() {
        SettingsDatabase.deleteToken(account: issuerAccount)
        SettingsDatabase.deleteToken(account: keyIDAccount)
        SettingsDatabase.deleteToken(account: privateKeyAccount)
    }
}

/// Writes the API key to `~/.private_keys/AuthKey_<KEYID>.p8` with 0600
/// permissions for the duration of an upload and restores the folder afterwards.
/// An existing user key file with the same Key ID is backed up in memory and
/// restored on cleanup, so the app never clobbers a key the user already has.
final class TemporaryAppStoreConnectKey {
    let keyID: String
    let fileURL: URL
    private let directoryURL: URL
    private let directoryAlreadyExisted: Bool
    private let existingFileData: Data?
    private let existingFilePermissions: NSNumber?
    private var cleaned = false

    init(keyID: String, privateKey: String, homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) throws {
        let trimmedKeyID = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedKeyID.range(of: #"^[A-Z0-9]{10}$"#, options: .regularExpression) != nil else {
            throw AppStoreConnectError.keyFile("Key ID must be 10 uppercase letters or digits.")
        }
        let key = privateKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.contains(AppStoreConnectCredentials.pemBeginMarker), key.contains(AppStoreConnectCredentials.pemEndMarker) else {
            throw AppStoreConnectError.keyFile("The private key is not a valid .p8 file.")
        }
        let fm = FileManager.default
        self.keyID = trimmedKeyID
        self.directoryURL = homeDirectory.appendingPathComponent(".private_keys", isDirectory: true)
        self.directoryAlreadyExisted = fm.fileExists(atPath: directoryURL.path)
        if !directoryAlreadyExisted {
            try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        self.fileURL = directoryURL.appendingPathComponent("AuthKey_\(trimmedKeyID).p8")
        if fm.fileExists(atPath: fileURL.path) {
            self.existingFileData = try Data(contentsOf: fileURL)
            self.existingFilePermissions = (try? fm.attributesOfItem(atPath: fileURL.path)[.posixPermissions]) as? NSNumber
        } else {
            self.existingFileData = nil
            self.existingFilePermissions = nil
        }
        let contents = key.hasSuffix("\n") ? key : key + "\n"
        try contents.write(to: fileURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    func cleanup() {
        guard !cleaned else { return }
        cleaned = true
        let fm = FileManager.default
        if let existingFileData {
            try? existingFileData.write(to: fileURL, options: .atomic)
            if let existingFilePermissions {
                try? fm.setAttributes([.posixPermissions: existingFilePermissions], ofItemAtPath: fileURL.path)
            }
        } else {
            try? fm.removeItem(at: fileURL)
        }
        if !directoryAlreadyExisted, let remaining = try? fm.contentsOfDirectory(atPath: directoryURL.path), remaining.isEmpty {
            try? fm.removeItem(at: directoryURL)
        }
    }

    deinit { cleanup() }
}

/// Builds the altool arguments separately so tests can assert that secrets are
/// never placed on the command line.
enum TestFlightUploadCommand {
    static func arguments(ipa: URL, credentials: AppStoreConnectCredentials) -> [String] {
        ["altool", "--upload-app", "--type", "ios", "-f", ipa.path, "--apiKey", credentials.trimmedKeyID, "--apiIssuer", credentials.trimmedIssuerID]
    }
}
