import Foundation

/// Persistent app identity defaults shared by Settings and New Project.
/// Stored in settings.sqlite3 so the organization identifier (Bundle ID prefix)
/// can be set once and reused for every future app.
enum AppIdentityStore {
    static let organizationKey = "app.organizationIdentifier.v1"
    static let defaultOrganization = "com.example"

    static func isValidOrganization(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.range(of: #"^[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)+$"#, options: .regularExpression) != nil
    }

    static func loadOrganizationIdentifier() -> String {
        guard let raw = SettingsDatabase.string(forKey: organizationKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty, isValidOrganization(raw) else {
            return defaultOrganization
        }
        return raw
    }

    /// Saves a valid organization identifier. Invalid/empty input is ignored so
    /// a typo never replaces the last good prefix.
    @discardableResult
    static func saveOrganizationIdentifier(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, isValidOrganization(trimmed) else { return false }
        SettingsDatabase.set(trimmed, forKey: organizationKey)
        return true
    }

    static func resetOrganizationIdentifier() {
        SettingsDatabase.remove(forKey: organizationKey)
    }
}
